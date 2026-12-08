import CryptoKit
import Darwin
import Foundation

// MARK: - POSIX Non-Blocking Socket with Deadlines (iOS + macOS)

final class POSIXSocket: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32

    private init(fd: Int32) {
        self.fd = fd
    }

    deinit {
        close()
    }

    var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fd >= 0
    }

    /// Quick non-blocking check whether the remote peer has sent FIN/RST while idle.
    var isAliveForReuse: Bool {
        lock.lock()
        let currentFD = fd
        lock.unlock()
        guard currentFD >= 0 else { return false }

        var pfd = pollfd(fd: currentFD, events: Int16(POLLIN), revents: 0)
        let r = Darwin.poll(&pfd, 1, 0)
        if r < 0 { return false }
        if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 {
            return false
        }
        if (pfd.revents & Int16(POLLIN)) != 0 {
            var byte: UInt8 = 0
            let n = Darwin.recv(currentFD, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
            if n == 0 { return false }
            if n < 0 && errno != EAGAIN && errno != EWOULDBLOCK { return false }
        }
        return true
    }

    static func connect(host: String, port: UInt16, timeout: TimeInterval) throws -> POSIXSocket {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var res: UnsafeMutablePointer<addrinfo>?
        let gai = getaddrinfo(host, String(port), &hints, &res)
        guard gai == 0, let firstAddr = res else {
            throw SSHError.networkUnreachable(host)
        }
        defer { freeaddrinfo(firstAddr) }

        let deadline = Date().addingTimeInterval(timeout)
        var lastErrno: Int32 = EHOSTUNREACH
        var ptr: UnsafeMutablePointer<addrinfo>? = firstAddr

        while let info = ptr?.pointee {
            let sock = Darwin.socket(info.ai_family, info.ai_socktype, info.ai_protocol)
            if sock >= 0 {
                var one: Int32 = 1
                _ = setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                _ = setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
                let flags = fcntl(sock, F_GETFL, 0)
                _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)

                let rc = Darwin.connect(sock, info.ai_addr, info.ai_addrlen)
                if rc == 0 {
                    return POSIXSocket(fd: sock)
                }
                if errno == EINPROGRESS {
                    let remainMs = max(50, Int32(deadline.timeIntervalSinceNow * 1000))
                    var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
                    let pr = Darwin.poll(&pfd, 1, remainMs)
                    if pr > 0 {
                        var soError: Int32 = 0
                        var len = socklen_t(MemoryLayout<Int32>.size)
                        if getsockopt(sock, SOL_SOCKET, SO_ERROR, &soError, &len) == 0, soError == 0 {
                            return POSIXSocket(fd: sock)
                        }
                        lastErrno = soError != 0 ? soError : ECONNREFUSED
                    } else if pr == 0 {
                        Darwin.close(sock)
                        throw SSHError.timedOut(max(1, Int(timeout.rounded())))
                    } else {
                        lastErrno = errno
                    }
                } else {
                    lastErrno = errno
                }
                Darwin.close(sock)
            }
            if Date() >= deadline {
                throw SSHError.timedOut(max(1, Int(timeout.rounded())))
            }
            ptr = info.ai_next
        }

        let hp = host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
        if lastErrno == ECONNREFUSED {
            throw SSHError.connectionRefused(hp)
        }
        if lastErrno == ENETUNREACH || lastErrno == EHOSTUNREACH || lastErrno == EHOSTDOWN {
            throw SSHError.networkUnreachable(host)
        }
        throw SSHError.connectionFailed("Could not connect to \(hp): \(String(cString: strerror(lastErrno)))")
    }

    func close() {
        lock.lock()
        let current = fd
        fd = -1
        lock.unlock()
        if current >= 0 {
            Darwin.close(current)
        }
    }

    func writeAll(_ data: Data, deadline: Date, timeoutSec: Int) throws {
        if data.isEmpty { return }
        let currentFD = try requireFD()
        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var sent = 0
            while sent < data.count {
                let remainMs = Int32(deadline.timeIntervalSinceNow * 1000)
                if remainMs <= 0 {
                    throw SSHError.timedOut(timeoutSec)
                }
                let n = Darwin.send(currentFD, base.advanced(by: sent), data.count - sent, 0)
                if n > 0 {
                    sent += n
                    continue
                }
                if n < 0 && errno == EINTR { continue }
                if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                    var pfd = pollfd(fd: currentFD, events: Int16(POLLOUT), revents: 0)
                    let pr = Darwin.poll(&pfd, 1, max(10, remainMs))
                    if pr == 0 { throw SSHError.timedOut(timeoutSec) }
                    if pr < 0 && errno == EINTR { continue }
                    if pr < 0 { throw SSHError.closed }
                    continue
                }
                throw SSHError.closed
            }
        }
    }

    func readExact(_ count: Int, deadline: Date, timeoutSec: Int) throws -> Data {
        if count == 0 { return Data() }
        let currentFD = try requireFD()
        var out = Data(count: count)
        var got = 0
        try out.withUnsafeMutableBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            while got < count {
                let remainMs = Int32(deadline.timeIntervalSinceNow * 1000)
                if remainMs <= 0 {
                    throw SSHError.timedOut(timeoutSec)
                }
                let n = Darwin.recv(currentFD, base.advanced(by: got), count - got, 0)
                if n > 0 {
                    got += n
                    continue
                }
                if n == 0 {
                    throw SSHError.closed
                }
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    var pfd = pollfd(fd: currentFD, events: Int16(POLLIN), revents: 0)
                    let pr = Darwin.poll(&pfd, 1, max(10, remainMs))
                    if pr == 0 { throw SSHError.timedOut(timeoutSec) }
                    if pr < 0 && errno == EINTR { continue }
                    if pr < 0 { throw SSHError.closed }
                    continue
                }
                throw SSHError.closed
            }
        }
        return out
    }

    /// Reads an ASCII/UTF-8 line ending in `\n` (stripping trailing `\r\n` or `\n`).
    func readBannerLine(maxLength: Int = 512, deadline: Date, timeoutSec: Int) throws -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(64)
        while bytes.count < maxLength {
            let one = try readExact(1, deadline: deadline, timeoutSec: timeoutSec)
            let b = one[0]
            if b == 0x0A { // \n
                if bytes.last == 0x0D { bytes.removeLast() }
                return String(decoding: bytes, as: UTF8.self)
            }
            bytes.append(b)
        }
        throw SSHError.protocolError("SSH server version banner exceeded \(maxLength) bytes")
    }

    private func requireFD() throws -> Int32 {
        lock.lock()
        let c = fd
        lock.unlock()
        guard c >= 0 else { throw SSHError.closed }
        return c
    }
}

// MARK: - Pure-Swift SSH-2 Client Connection (RFC 4253 + 4252 + 4254 + 8731)

public final class SSHConnection: @unchecked Sendable {
    public static let clientVersion = "SSH-2.0-Hostdeck_0.2.0"

    private let target: ParsedTarget
    private let socket: POSIXSocket
    private let codec = SSHPacketCodec()
    private let queue: DispatchQueue

    private var sessionID = Data()
    private var nextLocalChannel: UInt32 = 0
    private var closed = false

    private init(target: ParsedTarget, socket: POSIXSocket, queue: DispatchQueue) {
        self.target = target
        self.socket = socket
        self.queue = queue
    }

    public var isReusable: Bool {
        !closed && socket.isAliveForReuse
    }

    public func close() {
        closed = true
        socket.close()
    }

    /// Establishes TCP, completes Curve25519-SHA256 KEX + TOFU host key verification, and authenticates via `publickey`.
    public static func connectAndAuthenticate(
        target: ParsedTarget,
        identity: SSHIdentity,
        verifyHostKey: @escaping @Sendable (_ hostPort: String, _ keyType: String, _ sha256Bytes: Data) -> Bool,
        connectTimeout: TimeInterval = 7,
        handshakeTimeout: TimeInterval = 10
    ) async throws -> SSHConnection {
        let q = DispatchQueue(label: "io.github.openvibes.hostdeck.ssh.\(target.hostPort).\(UUID().uuidString)")
        return try await withCheckedThrowingContinuation { cont in
            q.async {
                do {
                    let sock = try POSIXSocket.connect(host: target.host, port: target.port, timeout: connectTimeout)
                    let conn = SSHConnection(target: target, socket: sock, queue: q)
                    do {
                        try conn.performHandshakeAndAuthSync(
                            identity: identity,
                            verifyHostKey: verifyHostKey,
                            timeout: handshakeTimeout
                        )
                        cont.resume(returning: conn)
                    } catch {
                        conn.close()
                        throw error
                    }
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Opens a fresh `session` channel on this authenticated connection, runs `command` (default `"bash -s"`),
    /// pipes `stdin` in flow-controlled chunks, and collects stdout, stderr, and exit code.
    public func exec(
        command: String = "bash -s",
        stdin: String = "",
        timeout: TimeInterval = 15
    ) async throws -> SSHResult {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                do {
                    let res = try self.execSync(command: command, stdin: stdin, timeout: timeout)
                    cont.resume(returning: res)
                } catch {
                    self.close()
                    cont.resume(throwing: error)
                }
            }
        }
    }

    // MARK: Synchronous Handshake & Userauth (runs on dedicated serial queue)

    private func performHandshakeAndAuthSync(
        identity: SSHIdentity,
        verifyHostKey: (_ hostPort: String, _ keyType: String, _ sha256Bytes: Data) -> Bool,
        timeout: TimeInterval
    ) throws {
        let timeoutSec = max(1, Int(timeout.rounded()))
        let deadline = Date().addingTimeInterval(timeout)

        // 1. Version exchange (RFC 4253 §4.2)
        try socket.writeAll(Data((Self.clientVersion + "\r\n").utf8), deadline: deadline, timeoutSec: timeoutSec)
        var serverVersion = ""
        for _ in 0..<32 {
            let line = try socket.readBannerLine(deadline: deadline, timeoutSec: timeoutSec)
            if line.hasPrefix("SSH-2.0-") || line.hasPrefix("SSH-1.99-") {
                serverVersion = line
                break
            }
        }
        guard !serverVersion.isEmpty else {
            throw SSHError.protocolError("Server did not send an SSH-2.0 banner")
        }

        // 2. KEXINIT exchange (RFC 4253 §7.1 + RFC 8308 ext-info-c)
        let clientKexAlgos = ["curve25519-sha256", "curve25519-sha256@libssh.org", "ext-info-c"]
        let clientHostKeyAlgos = ["ssh-ed25519", "ecdsa-sha2-nistp256"]
        let clientCiphers = ["aes128-ctr", "aes256-ctr"]
        let clientMacs = ["hmac-sha2-256"]
        let clientComp = ["none"]

        var kexInit = SSHWriter(capacity: 320)
        kexInit.writeByte(SSHMessageType.kexInit)
        kexInit.writeRawBytes(SSHKeyDerivation.randomBytes(16))
        kexInit.writeNameList(clientKexAlgos)
        kexInit.writeNameList(clientHostKeyAlgos)
        kexInit.writeNameList(clientCiphers)
        kexInit.writeNameList(clientCiphers)
        kexInit.writeNameList(clientMacs)
        kexInit.writeNameList(clientMacs)
        kexInit.writeNameList(clientComp)
        kexInit.writeNameList(clientComp)
        kexInit.writeNameList([])
        kexInit.writeNameList([])
        kexInit.writeBool(false) // first_kex_packet_follows
        kexInit.writeUInt32(0)

        let clientKexInitPayload = kexInit.data
        try sendPacket(clientKexInitPayload, deadline: deadline, timeoutSec: timeoutSec)

        let serverKexInitPayload = try readNextSignificantPacket(deadline: deadline, timeoutSec: timeoutSec)
        var kr = SSHReader(serverKexInitPayload)
        let kexMsg = try kr.readByte()
        guard kexMsg == SSHMessageType.kexInit else {
            throw SSHError.protocolError("Expected SSH_MSG_KEXINIT (20), got \(kexMsg)")
        }
        _ = try kr.readBytes(16) // server cookie
        let sKex = try kr.readNameList()
        let sHostKey = try kr.readNameList()
        let sCipherC2S = try kr.readNameList()
        let sCipherS2C = try kr.readNameList()
        let sMacC2S = try kr.readNameList()
        let sMacS2C = try kr.readNameList()
        let sCompC2S = try kr.readNameList()
        let sCompS2C = try kr.readNameList()
        _ = try kr.readNameList() // lang c2s
        _ = try kr.readNameList() // lang s2c
        let firstKexFollows = try kr.readBool()
        _ = try kr.readUInt32()

        guard let chosenKex = Self.negotiate(["curve25519-sha256", "curve25519-sha256@libssh.org"], server: sKex),
              let chosenHostKey = Self.negotiate(clientHostKeyAlgos, server: sHostKey),
              let chosenCipherC2S = Self.negotiate(clientCiphers, server: sCipherC2S),
              let chosenCipherS2C = Self.negotiate(clientCiphers, server: sCipherS2C),
              let _ = Self.negotiate(clientMacs, server: sMacC2S),
              let _ = Self.negotiate(clientMacs, server: sMacS2C),
              let _ = Self.negotiate(clientComp, server: sCompC2S),
              let _ = Self.negotiate(clientComp, server: sCompS2C)
        else {
            throw SSHError.algorithmNegotiationFailed("Server offered kex=\(sKex), hostkey=\(sHostKey), cipher=\(sCipherC2S), mac=\(sMacC2S)")
        }

        if firstKexFollows {
            let guessedRight = (sKex.first == chosenKex && sHostKey.first == chosenHostKey)
            if !guessedRight {
                // RFC 4253 §7.1: discard wrong guessed KEX packet
                _ = try readNextSignificantPacket(deadline: deadline, timeoutSec: timeoutSec)
            }
        }

        // 3. Curve25519-SHA256 ECDH (RFC 8731)
        let ephPriv = Curve25519.KeyAgreement.PrivateKey()
        let qC = ephPriv.publicKey.rawRepresentation

        var ecdhInit = SSHWriter(capacity: 40)
        ecdhInit.writeByte(SSHMessageType.kexECDHInit)
        ecdhInit.writeString(qC)
        try sendPacket(ecdhInit.data, deadline: deadline, timeoutSec: timeoutSec)

        let ecdhReplyPayload = try readNextSignificantPacket(deadline: deadline, timeoutSec: timeoutSec)
        var er = SSHReader(ecdhReplyPayload)
        let replyMsg = try er.readByte()
        guard replyMsg == SSHMessageType.kexECDHReply else {
            throw SSHError.protocolError("Expected SSH_MSG_KEX_ECDH_REPLY (31), got \(replyMsg)")
        }
        let kS = try er.readString()
        let qS = try er.readString()
        let sigOfH = try er.readString()
        guard qS.count == 32 else {
            throw SSHError.protocolError("Invalid server Curve25519 public key size \(qS.count)")
        }

        let serverEphPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: qS)
        let sharedSecret = try ephPriv.sharedSecretFromKeyAgreement(with: serverEphPub)
        let rawK = sharedSecret.withUnsafeBytes { Data($0) }
        guard rawK.contains(where: { $0 != 0 }) else {
            throw SSHError.protocolError("All-zero Curve25519 shared secret")
        }
        let mpintK = SSHWriter.encodeMpint(rawK)

        // Exchange hash H = SHA256(V_C || V_S || I_C || I_S || K_S || Q_C || Q_S || K)
        var hIn = SSHWriter(capacity: 1024)
        hIn.writeString(Self.clientVersion)
        hIn.writeString(serverVersion)
        hIn.writeString(clientKexInitPayload)
        hIn.writeString(serverKexInitPayload)
        hIn.writeString(kS)
        hIn.writeString(qC)
        hIn.writeString(qS)
        hIn.writeRawBytes(mpintK)
        let exchangeHash = Data(SHA256.hash(data: hIn.data))

        if sessionID.isEmpty {
            sessionID = exchangeHash
        }

        // Verify server host key cryptographic signature + TOFU check
        let verified = try SSHIdentity.verifyHostKeySignature(
            hostKeyBlob: kS,
            signatureBlob: sigOfH,
            exchangeHash: exchangeHash,
            expectedAlgorithm: chosenHostKey
        )
        guard verifyHostKey(target.hostPort, verified.keyType, verified.sha256Bytes) else {
            throw SSHError.hostKeyChanged(target.hostPort)
        }

        // 4. SSH_MSG_NEWKEYS & Key Derivation (RFC 4253 §7.2)
        try sendPacket(Data([SSHMessageType.newKeys]), deadline: deadline, timeoutSec: timeoutSec)

        let newKeysPayload = try readNextSignificantPacket(deadline: deadline, timeoutSec: timeoutSec)
        guard newKeysPayload.first == SSHMessageType.newKeys else {
            throw SSHError.protocolError("Expected SSH_MSG_NEWKEYS (21), got \(newKeysPayload.first ?? 0)")
        }

        let c2sKeyLen = (chosenCipherC2S == "aes256-ctr") ? 32 : 16
        let s2cKeyLen = (chosenCipherS2C == "aes256-ctr") ? 32 : 16

        let ivC2S = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: exchangeHash, letter: 0x41, sessionID: sessionID, length: 16)
        let ivS2C = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: exchangeHash, letter: 0x42, sessionID: sessionID, length: 16)
        let keyC2S = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: exchangeHash, letter: 0x43, sessionID: sessionID, length: c2sKeyLen)
        let keyS2C = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: exchangeHash, letter: 0x44, sessionID: sessionID, length: s2cKeyLen)
        let macC2S = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: exchangeHash, letter: 0x45, sessionID: sessionID, length: 32)
        let macS2C = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: exchangeHash, letter: 0x46, sessionID: sessionID, length: 32)

        codec.activateOutbound(cipher: try AESCTRStream(key: keyC2S, iv: ivC2S), macKey: macC2S)
        codec.activateInbound(cipher: try AESCTRStream(key: keyS2C, iv: ivS2C), macKey: macS2C)

        // 5. Request ssh-userauth service (RFC 4253 §10)
        var svcReq = SSHWriter(capacity: 24)
        svcReq.writeByte(SSHMessageType.serviceRequest)
        svcReq.writeString("ssh-userauth")
        try sendPacket(svcReq.data, deadline: deadline, timeoutSec: timeoutSec)

        let svcAcc = try readNextSignificantPacket(deadline: deadline, timeoutSec: timeoutSec)
        guard svcAcc.first == SSHMessageType.serviceAccept else {
            throw SSHError.protocolError("Expected SSH_MSG_SERVICE_ACCEPT (6), got \(svcAcc.first ?? 0)")
        }

        // 6. Publickey authentication (RFC 4252 §7)
        let algo = identity.algorithmName
        let pubBlob = identity.publicKeyBlob

        var signData = SSHWriter(capacity: 256)
        signData.writeString(sessionID)
        signData.writeByte(SSHMessageType.userauthRequest)
        signData.writeString(target.user)
        signData.writeString("ssh-connection")
        signData.writeString("publickey")
        signData.writeBool(true)
        signData.writeString(algo)
        signData.writeString(pubBlob)
        let sigBlob = try identity.signSSH(signData.data)

        var authReq = SSHWriter(capacity: 320)
        authReq.writeByte(SSHMessageType.userauthRequest)
        authReq.writeString(target.user)
        authReq.writeString("ssh-connection")
        authReq.writeString("publickey")
        authReq.writeBool(true)
        authReq.writeString(algo)
        authReq.writeString(pubBlob)
        authReq.writeString(sigBlob)
        try sendPacket(authReq.data, deadline: deadline, timeoutSec: timeoutSec)

        while true {
            let pkt = try readNextSignificantPacket(deadline: deadline, timeoutSec: timeoutSec)
            guard let msg = pkt.first else { continue }
            if msg == SSHMessageType.userauthBanner {
                continue
            }
            if msg == SSHMessageType.userauthSuccess {
                return
            }
            if msg == SSHMessageType.userauthFailure {
                throw SSHError.authenticationFailed(user: target.user, host: target.host)
            }
            throw SSHError.protocolError("Unexpected packet \(msg) during userauth")
        }
    }

    // MARK: Synchronous Session Channel Exec (RFC 4254 §6)

    private func execSync(command: String, stdin: String, timeout: TimeInterval) throws -> SSHResult {
        let timeoutSec = max(1, Int(timeout.rounded()))
        let deadline = Date().addingTimeInterval(timeout)

        let localChannel = nextLocalChannel
        nextLocalChannel &+= 1
        let initialWindow: UInt32 = 2 * 1024 * 1024
        let localMaxPacket: UInt32 = 32768

        // 1. Open session channel
        var openReq = SSHWriter(capacity: 32)
        openReq.writeByte(SSHMessageType.channelOpen)
        openReq.writeString("session")
        openReq.writeUInt32(localChannel)
        openReq.writeUInt32(initialWindow)
        openReq.writeUInt32(localMaxPacket)
        try sendPacket(openReq.data, deadline: deadline, timeoutSec: timeoutSec)

        var remoteChannel: UInt32 = 0
        var remoteWindow: UInt64 = 0
        var remoteMaxPacket: UInt32 = 16384

        while true {
            let pkt = try readNextSignificantPacket(deadline: deadline, timeoutSec: timeoutSec)
            var r = SSHReader(pkt)
            let msg = try r.readByte()
            if msg == SSHMessageType.channelOpenConfirmation {
                let recipient = try r.readUInt32()
                guard recipient == localChannel else { continue }
                remoteChannel = try r.readUInt32()
                remoteWindow = UInt64(try r.readUInt32())
                remoteMaxPacket = max(1024, try r.readUInt32())
                break
            } else if msg == SSHMessageType.channelOpenFailure {
                _ = try? r.readUInt32()
                _ = try? r.readUInt32()
                let reason = (try? r.readUTF8String()) ?? "channel open rejected"
                throw SSHError.channelOpenFailed(reason)
            }
        }

        // 2. Request "exec"
        var execReq = SSHWriter(capacity: 32 + command.utf8.count)
        execReq.writeByte(SSHMessageType.channelRequest)
        execReq.writeUInt32(remoteChannel)
        execReq.writeString("exec")
        execReq.writeBool(true)
        execReq.writeString(command)
        try sendPacket(execReq.data, deadline: deadline, timeoutSec: timeoutSec)

        while true {
            let pkt = try readNextSignificantPacket(deadline: deadline, timeoutSec: timeoutSec)
            var r = SSHReader(pkt)
            let msg = try r.readByte()
            if msg == SSHMessageType.channelWindowAdjust {
                let rec = try r.readUInt32()
                let add = try r.readUInt32()
                if rec == localChannel { remoteWindow += UInt64(add) }
                continue
            }
            if msg == SSHMessageType.channelSuccess {
                let rec = try r.readUInt32()
                if rec == localChannel { break }
            } else if msg == SSHMessageType.channelFailure {
                throw SSHError.channelExecFailed("Server rejected exec for \(command)")
            }
        }

        // 3. Stream stdin respecting remoteWindow, send EOF, and collect stdout/stderr + exit-status
        let stdinBytes = Data(stdin.utf8)
        var stdinOffset = 0
        var stdinEOFSent = false
        var closeSent = false
        var localWindowRemaining: UInt32 = initialWindow

        func flushStdin() throws {
            let chunkCap = Int(min(remoteMaxPacket, 16384))
            while stdinOffset < stdinBytes.count && remoteWindow > 0 {
                let allowed = min(stdinBytes.count - stdinOffset, chunkCap, Int(min(remoteWindow, UInt64(Int.max))))
                if allowed <= 0 { break }
                let chunk = stdinBytes[stdinOffset..<(stdinOffset + allowed)]
                var dw = SSHWriter(capacity: 9 + allowed)
                dw.writeByte(SSHMessageType.channelData)
                dw.writeUInt32(remoteChannel)
                dw.writeString(Data(chunk))
                try sendPacket(dw.data, deadline: deadline, timeoutSec: timeoutSec)
                stdinOffset += allowed
                remoteWindow -= UInt64(allowed)
            }
            if stdinOffset >= stdinBytes.count && !stdinEOFSent {
                var ew = SSHWriter(capacity: 5)
                ew.writeByte(SSHMessageType.channelEOF)
                ew.writeUInt32(remoteChannel)
                try sendPacket(ew.data, deadline: deadline, timeoutSec: timeoutSec)
                stdinEOFSent = true
            }
        }

        func replenishLocalWindowIfNeeded(consumed: Int) throws {
            let c = UInt32(min(Int(localWindowRemaining), max(0, consumed)))
            localWindowRemaining -= c
            if localWindowRemaining < 1024 * 1024 {
                let add: UInt32 = 2 * 1024 * 1024 - localWindowRemaining
                var ww = SSHWriter(capacity: 9)
                ww.writeByte(SSHMessageType.channelWindowAdjust)
                ww.writeUInt32(remoteChannel)
                ww.writeUInt32(add)
                try sendPacket(ww.data, deadline: deadline, timeoutSec: timeoutSec)
                localWindowRemaining += add
            }
        }

        try flushStdin()

        var stdout = Data()
        var stderr = Data()
        var exitCode: Int32 = 0

        while true {
            let pkt = try readNextSignificantPacket(deadline: deadline, timeoutSec: timeoutSec)
            var r = SSHReader(pkt)
            let msg = try r.readByte()

            switch msg {
            case SSHMessageType.channelWindowAdjust:
                let rec = try r.readUInt32()
                let add = try r.readUInt32()
                if rec == localChannel {
                    remoteWindow += UInt64(add)
                    try flushStdin()
                }

            case SSHMessageType.channelData:
                let rec = try r.readUInt32()
                let chunk = try r.readString()
                if rec == localChannel {
                    stdout.append(chunk)
                    try replenishLocalWindowIfNeeded(consumed: chunk.count)
                }

            case SSHMessageType.channelExtendedData:
                let rec = try r.readUInt32()
                _ = try r.readUInt32() // data_type_code (1 = stderr)
                let chunk = try r.readString()
                if rec == localChannel {
                    stderr.append(chunk)
                    try replenishLocalWindowIfNeeded(consumed: chunk.count)
                }

            case SSHMessageType.channelRequest:
                let rec = try r.readUInt32()
                let reqType = try r.readUTF8String()
                let wantReply = try r.readBool()
                if rec == localChannel {
                    if reqType == "exit-status", let code = try? r.readUInt32() {
                        exitCode = Int32(bitPattern: code)
                    } else if reqType == "exit-signal" {
                        exitCode = 128
                    }
                    if wantReply {
                        var reply = SSHWriter(capacity: 5)
                        reply.writeByte(SSHMessageType.channelSuccess)
                        reply.writeUInt32(remoteChannel)
                        try sendPacket(reply.data, deadline: deadline, timeoutSec: timeoutSec)
                    }
                }

            case SSHMessageType.channelEOF:
                _ = try? r.readUInt32()

            case SSHMessageType.channelClose:
                let rec = (try? r.readUInt32()) ?? localChannel
                if rec == localChannel {
                    if !closeSent {
                        var cw = SSHWriter(capacity: 5)
                        cw.writeByte(SSHMessageType.channelClose)
                        cw.writeUInt32(remoteChannel)
                        try? sendPacket(cw.data, deadline: deadline, timeoutSec: timeoutSec)
                        closeSent = true
                    }
                    let outStr = String(decoding: stdout, as: UTF8.self)
                    let errStr = String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    return SSHResult(out: outStr, err: errStr, code: exitCode)
                }

            default:
                break
            }
        }
    }

    // MARK: Low-Level Packet Send / Receive Helpers

    private func sendPacket(_ payload: Data, deadline: Date, timeoutSec: Int) throws {
        let wire = try codec.encodePacket(payload)
        try socket.writeAll(wire, deadline: deadline, timeoutSec: timeoutSec)
    }

    /// Reads packets while transparently handling transport-level `IGNORE`, `DEBUG`, `EXT_INFO`, `GLOBAL_REQUEST`, and `DISCONNECT`.
    private func readNextSignificantPacket(deadline: Date, timeoutSec: Int) throws -> Data {
        while true {
            let payload = try codec.decodePacket { count in
                try socket.readExact(count, deadline: deadline, timeoutSec: timeoutSec)
            }
            guard let msg = payload.first else { continue }
            switch msg {
            case SSHMessageType.ignore, SSHMessageType.debug, SSHMessageType.extInfo, SSHMessageType.unimplemented:
                continue
            case SSHMessageType.globalRequest:
                var r = SSHReader(payload)
                _ = try r.readByte()
                _ = try? r.readUTF8String()
                let wantReply = (try? r.readBool()) ?? false
                if wantReply {
                    try sendPacket(Data([SSHMessageType.requestFailure]), deadline: deadline, timeoutSec: timeoutSec)
                }
                continue
            case SSHMessageType.disconnect:
                var r = SSHReader(payload)
                _ = try? r.readByte()
                _ = try? r.readUInt32()
                let desc = (try? r.readUTF8String()) ?? "Server disconnected"
                closed = true
                socket.close()
                throw SSHError.connectionFailed(desc.isEmpty ? "Server disconnected." : desc)
            default:
                return payload
            }
        }
    }

    private static func negotiate(_ client: [String], server: [String]) -> String? {
        let sSet = Set(server)
        return client.first { sSet.contains($0) }
    }
}

// MARK: - Connection-Pooled SSH Runner (120s Idle Keep-Warm)

public actor SSHPool {
    private struct Entry {
        let connection: SSHConnection
        var lastUsed: Date
    }

    private let keys: SSHKeyStore
    private let idleTimeout: TimeInterval
    private var pool: [String: Entry] = [:]
    private var lockedKeys: Set<String> = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    public init(keys: SSHKeyStore, idleTimeout: TimeInterval = 120) {
        self.keys = keys
        self.idleTimeout = idleTimeout
    }

    public func run(target rawTarget: String, script: String, timeout: TimeInterval = 15) async -> SSHResult {
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if let demo = Demo.answer(target: trimmed, script: script) {
            return demo
        }
        if let problem = ParsedTarget.problem(trimmed) {
            return SSHResult(out: "", err: problem, code: 255)
        }
        guard let parsed = ParsedTarget.parse(trimmed) else {
            return SSHResult(out: "", err: "\"\(trimmed)\" is not a valid SSH target.", code: 255)
        }

        let key = "\(parsed.user)@\(parsed.hostPort)"
        await acquireLock(for: key)
        defer { releaseLock(for: key) }

        evictExpired()

        for attempt in 0..<2 {
            let hadPooled = pool[key] != nil
            let conn: SSHConnection
            do {
                conn = try await getOrConnect(key: key, parsed: parsed)
            } catch {
                return Self.errorResult(error)
            }

            do {
                let res = try await conn.exec(command: "bash -s", stdin: script, timeout: timeout)
                pool[key]?.lastUsed = Date()
                return res
            } catch let err as SSHError {
                evict(key)
                if attempt == 0 && hadPooled && Self.isRetryable(err) {
                    continue
                }
                return Self.errorResult(err)
            } catch {
                evict(key)
                if attempt == 0 && hadPooled {
                    continue
                }
                return Self.errorResult(error)
            }
        }
        return SSHResult(out: "", err: "SSH connection lost.", code: 255)
    }

    public func closeAll() {
        for (_, entry) in pool {
            entry.connection.close()
        }
        pool.removeAll()
    }

    private func getOrConnect(key: String, parsed: ParsedTarget) async throws -> SSHConnection {
        if let existing = pool[key] {
            if existing.connection.isReusable && Date().timeIntervalSince(existing.lastUsed) < idleTimeout {
                return existing.connection
            }
            existing.connection.close()
            pool.removeValue(forKey: key)
        }

        let identity = keys.identity
        let keyStore = keys
        let conn = try await SSHConnection.connectAndAuthenticate(
            target: parsed,
            identity: identity,
            verifyHostKey: { hostPort, keyType, sha256 in
                keyStore.verifyOrTrust(hostPort: hostPort, keyType: keyType, sha256Bytes: sha256)
            }
        )
        pool[key] = Entry(connection: conn, lastUsed: Date())
        return conn
    }

    private func acquireLock(for key: String) async {
        if !lockedKeys.contains(key) {
            lockedKeys.insert(key)
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            waiters[key, default: []].append(cont)
        }
    }

    private func releaseLock(for key: String) {
        if var list = waiters[key], !list.isEmpty {
            let next = list.removeFirst()
            if list.isEmpty {
                waiters.removeValue(forKey: key)
            } else {
                waiters[key] = list
            }
            next.resume()
        } else {
            waiters.removeValue(forKey: key)
            lockedKeys.remove(key)
        }
    }

    private func evict(_ key: String) {
        if let e = pool.removeValue(forKey: key) {
            e.connection.close()
        }
    }

    private func evictExpired() {
        let now = Date()
        for (k, e) in pool where !lockedKeys.contains(k) && now.timeIntervalSince(e.lastUsed) >= idleTimeout {
            e.connection.close()
            pool.removeValue(forKey: k)
        }
    }

    private static func isRetryable(_ err: SSHError) -> Bool {
        switch err {
        case .closed, .channelOpenFailed, .connectionFailed:
            return true
        default:
            return false
        }
    }

    private static func errorResult(_ error: Error) -> SSHResult {
        if let sshErr = error as? SSHError {
            if case .timedOut(let sec) = sshErr {
                return SSHResult(out: "", err: "Timed out after \(sec) seconds.", code: 124)
            }
            return SSHResult(out: "", err: sshErr.localizedDescription, code: 255)
        }
        return SSHResult(out: "", err: error.localizedDescription, code: 255)
    }
}
