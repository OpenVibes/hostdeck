import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import HostdeckKit

final class HostdeckKitTests: XCTestCase {

    // MARK: - RFC 4251 mpint & Wire Tests

    func testMpintEncodingRFC4251Vectors() throws {
        // RFC 4251 §5 examples:
        // zero -> 00 00 00 00
        XCTAssertEqual(SSHWriter.encodeMpint(Data()), Data([0, 0, 0, 0]))
        XCTAssertEqual(SSHWriter.encodeMpint(Data([0, 0, 0])), Data([0, 0, 0, 0]))

        // 09 a3 78 f9 b2 e3 32 a7 -> 00 00 00 08 09 a3 78 f9 b2 e3 32 a7
        let v1 = Data([0x09, 0xa3, 0x78, 0xf9, 0xb2, 0xe3, 0x32, 0xa7])
        XCTAssertEqual(
            SSHWriter.encodeMpint(v1),
            Data([0, 0, 0, 8, 0x09, 0xa3, 0x78, 0xf9, 0xb2, 0xe3, 0x32, 0xa7])
        )

        // 80 -> 00 00 00 02 00 80 (MSB >= 0x80 gets leading 0x00)
        XCTAssertEqual(
            SSHWriter.encodeMpint(Data([0x00, 0x00, 0x80])),
            Data([0, 0, 0, 2, 0x00, 0x80])
        )

        // Reader roundtrip
        var w = SSHWriter()
        w.writeMpint(Data([0xFF, 0x01]))
        w.writeNameList(["curve25519-sha256", "ext-info-c"])
        var r = SSHReader(w.data)
        let decoded = try r.readPositiveMpint()
        XCTAssertEqual(decoded, Data([0xFF, 0x01]))
        let list = try r.readNameList()
        XCTAssertEqual(list, ["curve25519-sha256", "ext-info-c"])
        XCTAssertTrue(r.isAtEnd)
    }

    // MARK: - NIST SP 800-38A F.5.1 AES-128-CTR Stream Vector

    func testAES128CTRNISTVector() throws {
        let key = hex("2b7e151628aed2a6abf7158809cf4f3c")
        let iv  = hex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
        let pt1 = hex("6bc1bee22e409f96e93d7e117393172a")
        let pt2 = hex("ae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411e5fbc1191a0a52ef")
        let ctExpected = hex(
            "874d6191b620e3261bef6864990db6ce" +
            "9806f66b7970fdff8617187bb9fffdff" +
            "5ae4df3edbd5d35e5b4f09020db03eab"
        )

        let enc = try AESCTRStream(key: key, iv: iv)
        let c1 = try enc.process(pt1)
        let c2 = try enc.process(pt2)
        XCTAssertEqual(c1 + c2, ctExpected)

        let dec = try AESCTRStream(key: key, iv: iv)
        let pAll = try dec.process(c1 + c2)
        XCTAssertEqual(pAll, pt1 + pt2)
    }

    // MARK: - Packet Framing + HMAC Tamper Detection + Key Extension

    func testPacketCodecAndHMACVerification() throws {
        let clientCodec = SSHPacketCodec()
        let serverCodec = SSHPacketCodec()

        // Plaintext packet first (seq 0)
        let plainMsg = Data("hello-kex".utf8)
        let wire0 = try clientCodec.encodePacket(plainMsg)
        var cursor0 = 0
        let dec0 = try serverCodec.decodePacket { n in
            defer { cursor0 += n }
            return Data(wire0[cursor0..<(cursor0 + n)])
        }
        XCTAssertEqual(dec0, plainMsg)

        // Activate AES-256-CTR + HMAC-SHA2-256 (seq 1+)
        let mpintK = SSHWriter.encodeMpint(Data(repeating: 0xAB, count: 32))
        let h = Data(repeating: 0xCD, count: 32)
        let key = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x43, sessionID: h, length: 32)
        let iv  = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x41, sessionID: h, length: 16)
        let mac = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x45, sessionID: h, length: 32)
        // Verify multi-block derivation works (>32 bytes)
        let longKey = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x43, sessionID: h, length: 64)
        XCTAssertEqual(longKey.count, 64)
        XCTAssertEqual(Data(longKey.prefix(32)), key)

        clientCodec.activateOutbound(cipher: try AESCTRStream(key: key, iv: iv), macKey: mac)
        serverCodec.activateInbound(cipher: try AESCTRStream(key: key, iv: iv), macKey: mac)

        let secretPayload = Data("hd 'status'\n".utf8)
        let wire1 = try clientCodec.encodePacket(secretPayload)
        var cursor1 = 0
        let dec1 = try serverCodec.decodePacket { n in
            defer { cursor1 += n }
            return Data(wire1[cursor1..<(cursor1 + n)])
        }
        XCTAssertEqual(dec1, secretPayload)

        // Tampered MAC on next packet must fail verification
        var wire2 = try clientCodec.encodePacket(Data("tamper".utf8))
        wire2[wire2.count - 1] ^= 0x01
        var cursor2 = 0
        XCTAssertThrowsError(try serverCodec.decodePacket { n in
            defer { cursor2 += n }
            return Data(wire2[cursor2..<(cursor2 + n)])
        })
    }

    // MARK: - OpenSSH Private Key PEM Export/Import & TOFU Store

    func testSSHKeysEd25519AndECDSAP256OpenSSHPEMRoundtrip() throws {
        // 1. Ed25519 roundtrip
        let ed = SSHIdentity.generateEd25519(comment: "iphone")
        XCTAssertTrue(ed.authorizedKeyLine.hasPrefix("ssh-ed25519 "))
        XCTAssertTrue(ed.authorizedKeyLine.hasSuffix(" iphone"))
        XCTAssertTrue(ed.fingerprintSHA256.hasPrefix("SHA256:"))

        let edPem = ed.exportOpenSSHPEM()
        let edLoaded = try SSHIdentity.importOpenSSHPEM(edPem)
        XCTAssertEqual(edLoaded.authorizedKeyLine, ed.authorizedKeyLine)
        XCTAssertEqual(edLoaded.fingerprintSHA256, ed.fingerprintSHA256)

        // Verify exported PEM is accepted by system ssh-keygen if present
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("hostdeck-test-\(UUID().uuidString).key")
        try edPem.write(to: tmpURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpURL.path)
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/ssh-keygen") {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            p.arguments = ["-l", "-f", tmpURL.path]
            let out = Pipe()
            p.standardOutput = out
            try p.run()
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0)
            let line = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            XCTAssertTrue(line.contains(ed.fingerprintSHA256), "ssh-keygen output '\(line)' did not contain '\(ed.fingerprintSHA256)'")
        }

        // 2. ECDSA P-256 roundtrip
        let p256 = SSHIdentity.ecdsaP256(P256.Signing.PrivateKey(), comment: "ipad")
        let p256Pem = p256.exportOpenSSHPEM()
        let p256Loaded = try SSHIdentity.importOpenSSHPEM(p256Pem)
        XCTAssertEqual(p256Loaded.authorizedKeyLine, p256.authorizedKeyLine)
        XCTAssertEqual(p256Loaded.fingerprintSHA256, p256.fingerprintSHA256)

        // 3. TOFU store behavior
        let store = SSHKeyStore(inMemoryOnly: true)
        let fpA = Data(repeating: 0x11, count: 32)
        let fpB = Data(repeating: 0x22, count: 32)
        XCTAssertTrue(store.verifyOrTrust(hostPort: "192.0.2.10:22", keyType: "ssh-ed25519", sha256Bytes: fpA))
        XCTAssertTrue(store.verifyOrTrust(hostPort: "192.0.2.10:22", keyType: "ssh-ed25519", sha256Bytes: fpA))
        XCTAssertFalse(store.verifyOrTrust(hostPort: "192.0.2.10:22", keyType: "ssh-ed25519", sha256Bytes: fpB))
        XCTAssertEqual(store.knownHosts.count, 1)
        store.forgetHost("192.0.2.10:22")
        XCTAssertTrue(store.verifyOrTrust(hostPort: "192.0.2.10:22", keyType: "ssh-ed25519", sha256Bytes: fpB))
    }

    // MARK: - Full End-to-End SSH-2 Transport, Auth, Flow Control & Pooling Test

    func testFullSSH2ClientHandshakeExecWindowAdjustAndPool() async throws {
        // Test with BOTH Ed25519 and ECDSA-P256 server host keys!
        for useECDSAHostKey in [false, true] {
            let keyStore = SSHKeyStore(inMemoryOnly: true)
            if useECDSAHostKey {
                // Also test ECDSA client userauth when useECDSAHostKey == true!
                let clientEC = SSHIdentity.ecdsaP256(P256.Signing.PrivateKey(), comment: "test-ecdsa")
                _ = try keyStore.importPrivateKeyPEM(clientEC.exportOpenSSHPEM())
            }
            let server = try MockSSH2Server(
                useECDSAHostKey: useECDSAHostKey,
                authorizedClientBlob: keyStore.identity.publicKeyBlob
            )
            defer { server.stop() }

            let pool = SSHPool(keys: keyStore, idleTimeout: 60)
            let target = "tester@127.0.0.1:\(server.port)"

            // 1. First exec: sends a 24 KB script, receives >2.3 MB output (exercises initial window=0 + mid-stream WINDOW_ADJUST!)
            let largeStdin = String(repeating: "echo hello\n", count: 2200)
            let r1 = await pool.run(target: target, script: "BIG_OUTPUT\n" + largeStdin, timeout: 10)
            XCTAssertTrue(r1.ok, "Expected ok, got err: \(r1.err)")
            XCTAssertEqual(r1.out.count, 2_350_000)
            XCTAssertEqual(server.acceptedConnections, 1)

            // 2. Second exec on the SAME pooled connection (verifies channel reuse & non-zero exit + stderr)
            let r2 = await pool.run(target: target, script: "FAIL_CMD\n", timeout: 10)
            XCTAssertFalse(r2.ok)
            XCTAssertEqual(r2.code, 42)
            XCTAssertEqual(r2.err, "simulated error")
            XCTAssertEqual(server.acceptedConnections, 1, "Second command should reuse pooled SSH connection")

            await pool.closeAll()

            // 3. TOFU host-key mismatch rejection when a different host key answers on a trusted host:port
            let swappedKey = Data(repeating: 0x99, count: 32)
            keyStore.forgetAllHosts()
            _ = keyStore.verifyOrTrust(hostPort: "127.0.0.1:\(server.port)", keyType: "ssh-ed25519", sha256Bytes: swappedKey)
            let rMismatch = await pool.run(target: target, script: "true\n", timeout: 10)
            XCTAssertFalse(rMismatch.ok)
            XCTAssertTrue(rMismatch.err.contains("Host key"), "Expected host key mismatch error, got: \(rMismatch.err)")
        }
    }

    func testRealOpenSSHServerIntegrationIfAvailable() async throws {
        let sshdPath = "/usr/sbin/sshd"
        let keygenPath = "/usr/bin/ssh-keygen"
        guard FileManager.default.isExecutableFile(atPath: sshdPath),
              FileManager.default.isExecutableFile(atPath: keygenPath)
        else {
            throw XCTSkip("sshd not installed on this runner")
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hd-sshd-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }

        // Pick an ephemeral free TCP port on 127.0.0.1
        let probeFD = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(probeFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(probeFD, $0, &len)
            }
        }
        let port = UInt16(bigEndian: bound.sin_port)
        Darwin.close(probeFD)

        // Generate temporary Ed25519 host key using ssh-keygen
        let hostKeyURL = dir.appendingPathComponent("ssh_host_ed25519_key")
        let kg = Process()
        kg.executableURL = URL(fileURLWithPath: keygenPath)
        kg.arguments = ["-q", "-t", "ed25519", "-N", "", "-f", hostKeyURL.path]
        try kg.run()
        kg.waitUntilExit()
        XCTAssertEqual(kg.terminationStatus, 0)

        let keyStore = SSHKeyStore(inMemoryOnly: true)
        let authKeysURL = dir.appendingPathComponent("authorized_keys")
        try (keyStore.publicKeyLine + "\n").write(to: authKeysURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: authKeysURL.path)

        let currentUser = NSUserName()
        let pidURL = dir.appendingPathComponent("sshd.pid")
        let cfgURL = dir.appendingPathComponent("sshd_config")
        let cfg = """
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey \(hostKeyURL.path)
        PidFile \(pidURL.path)
        AuthorizedKeysFile \(authKeysURL.path)
        StrictModes no
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        PubkeyAuthentication yes
        UsePAM no
        Subsystem sftp /usr/libexec/sftp-server
        """
        try cfg.write(to: cfgURL, atomically: true, encoding: .utf8)

        let sshd = Process()
        sshd.executableURL = URL(fileURLWithPath: sshdPath)
        sshd.arguments = ["-D", "-e", "-f", cfgURL.path]
        let errPipe = Pipe()
        sshd.standardError = errPipe
        try sshd.run()
        defer { if sshd.isRunning { sshd.terminate() } }

        // Wait briefly for sshd to bind
        for _ in 0..<25 {
            if let s = try? POSIXSocket.connect(host: "127.0.0.1", port: port, timeout: 0.2) {
                s.close()
                break
            }
            try? await Task.sleep(for: .milliseconds(60))
        }

        let pool = SSHPool(keys: keyStore, idleTimeout: 30)
        let target = "\(currentUser)@127.0.0.1:\(port)"

        let r1 = await pool.run(target: target, script: AgentScript.detect, timeout: 10)
        XCTAssertTrue(r1.ok, "Real OpenSSH sshd detect failed: \(r1.err)")
        XCTAssertEqual(r1.out.trimmingCharacters(in: .whitespacesAndNewlines), "Darwin")

        // Run a second command over the same pooled OpenSSH connection
        let hostCfg = HostConfig(name: "LocalTest", target: target)
        let r2 = await pool.run(target: target, script: AgentScript.control(hostCfg, os: "macos", ["status"]), timeout: 15)
        XCTAssertTrue(r2.ok, "Real OpenSSH sshd control status failed: \(r2.err)")
        XCTAssertTrue(r2.out.contains("end=1"), "Expected end=1 in status output")

        await pool.closeAll()
    }

    // MARK: - Target Validation, shq, Status Parser & Demo Tests

    func testTargetValidationAndShellQuoting() {
        XCTAssertEqual(ParsedTarget.parse("alice@192.168.1.40"), ParsedTarget(user: "alice", host: "192.168.1.40", port: 22))
        XCTAssertEqual(ParsedTarget.parse("dev_1@box.local:2222"), ParsedTarget(user: "dev_1", host: "box.local", port: 2222))
        XCTAssertEqual(ParsedTarget.parse("ops@[2001:db8::1]:2200"), ParsedTarget(user: "ops", host: "2001:db8::1", port: 2200))
        XCTAssertTrue(ParsedTarget.isValid("demo-linux"))
        XCTAssertTrue(ParsedTarget.isValid("demo-mac"))
        XCTAssertFalse(ParsedTarget.isValid("192.168.1.40"))
        XCTAssertFalse(ParsedTarget.isValid("-bad@host"))
        XCTAssertFalse(ParsedTarget.isValid("user@host:99999"))
        XCTAssertFalse(ParsedTarget.isValid("user@host;rm"))

        XCTAssertEqual(shq("simple"), "'simple'")
        XCTAssertEqual(shq("it's fine"), "'it'\\''s fine'")

        XCTAssertEqual(LinkResolver.resolve("https://example.com/a"), "https://example.com/a")
        XCTAssertEqual(LinkResolver.resolve("news.ycombinator.com"), "https://news.ycombinator.com")
        XCTAssertEqual(LinkResolver.resolve("lofi beats"), "https://www.youtube.com/results?search_query=lofi%20beats")
    }

    func testStatusParserAndDemoDecoding() throws {
        var prevCPU: (total: Double, idle: Double)? = (1000, 800)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var prevNet: (rx: Double, tx: Double, at: Date)? = (1_000_000, 500_000, t0)

        let sample = """
        os=linux
        host=workstation
        cpu=2000 1300
        mem=16000000 8000000
        gpu=NVIDIA GeForce RTX 4080, 75, 6144, 16384, 68, 210
        cputemp=64000
        net=3000000 1500000
        bright=128 256
        locked=yes
        seat=user
        docker=web|running|Up 2 hours
        svc=user:syncthing|active
        proc=42.5|3.1|swift-frontend
        caps=lock unlock volume brightness docker
        end=1
        """
        let status = HostStatusParser.parse(
            sample,
            prevCPU: &prevCPU,
            prevNet: &prevNet,
            now: t0.addingTimeInterval(2)
        )
        XCTAssertEqual(status.host, "workstation")
        XCTAssertEqual(status.cpuPct ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(status.gpuName, "RTX 4080")
        XCTAssertEqual(status.gpuUtil ?? -1, 0.75, accuracy: 0.001)
        XCTAssertEqual(status.cpuTemp ?? -1, 64.0, accuracy: 0.001)
        XCTAssertEqual(status.netRxBps, 1_000_000, accuracy: 1)
        XCTAssertEqual(status.netTxBps, 500_000, accuracy: 1)
        XCTAssertEqual(status.brightPct ?? -1, 50.0, accuracy: 0.01)
        XCTAssertTrue(status.locked)
        XCTAssertTrue(status.loggedIn)
        XCTAssertEqual(status.containers.first?.name, "web")
        XCTAssertEqual(status.services.first?.name, "syncthing")
        XCTAssertTrue(status.can("docker"))

        // Verify Demo JSON payloads decode cleanly into all monitoring models
        let linuxHost = Demo.sampleHosts[0]
        let macHost = Demo.sampleHosts[1]

        let healthLinux = try XCTUnwrap(Demo.answer(target: "demo-linux", script: AgentScript.monitor(linuxHost, os: "linux", "health")!))
        let scLinux = try JSONDecoder().decode(ServerCheckData.self, from: Data(healthLinux.out.utf8))
        XCTAssertTrue(scLinux.monitor.daemonRunning)
        XCTAssertEqual(scLinux.monitor.history.count, 288)
        XCTAssertNotNil(scLinux.monitor.battery)

        let healthMac = try XCTUnwrap(Demo.answer(target: "demo-mac", script: AgentScript.monitor(macHost, os: "macos", "health")!))
        let scMac = try JSONDecoder().decode(ServerCheckData.self, from: Data(healthMac.out.utf8))
        XCTAssertFalse(scMac.monitor.daemonRunning)
        XCTAssertFalse(scMac.services.isEmpty)

        let netLinux = try XCTUnwrap(Demo.answer(target: "demo-linux", script: AgentScript.monitor(linuxHost, os: "linux", "network")!))
        let pktData = try JSONDecoder().decode(PacketAnalyserData.self, from: Data(netLinux.out.utf8))
        XCTAssertNotNil(pktData.monitor.wifi)
        XCTAssertFalse(pktData.connections.isEmpty)

        let usbLinux = try XCTUnwrap(Demo.answer(target: "demo-linux", script: AgentScript.monitor(linuxHost, os: "linux", "usb")!))
        let usbData = try JSONDecoder().decode(USBData.self, from: Data(usbLinux.out.utf8))
        XCTAssertEqual(usbData.connected.count, 2)
        XCTAssertEqual(usbData.events24h.count, 1)
    }

    // MARK: - Helpers

    private func hex(_ s: String) -> Data {
        var data = Data()
        var idx = s.startIndex
        while idx < s.endIndex {
            let next = s.index(idx, offsetBy: 2)
            data.append(UInt8(s[idx..<next], radix: 16)!)
            idx = next
        }
        return data
    }
}

// MARK: - In-Process RFC 4253/4252/4254 Mock SSH-2 Server for Deterministic Loopback Testing

private final class MockSSH2Server: @unchecked Sendable {
    let port: UInt16
    private let listenFD: Int32
    private let hostIdentity: SSHIdentity
    private let authorizedClientBlob: Data
    private let lock = NSLock()
    private var _accepted = 0
    private var stopped = false

    var acceptedConnections: Int {
        lock.lock()
        defer { lock.unlock() }
        return _accepted
    }

    init(useECDSAHostKey: Bool, authorizedClientBlob: Data) throws {
        self.hostIdentity = useECDSAHostKey
            ? .ecdsaP256(P256.Signing.PrivateKey(), comment: "mock-host")
            : .generateEd25519(comment: "mock-host")
        self.authorizedClientBlob = authorizedClientBlob

        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw NSError(domain: "MockSSH2Server", code: 1) }
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindRC = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRC == 0, Darwin.listen(fd, 8) == 0 else {
            Darwin.close(fd)
            throw NSError(domain: "MockSSH2Server", code: 2)
        }

        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        self.listenFD = fd
        self.port = UInt16(bigEndian: bound.sin_port)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.acceptLoop()
        }
    }

    func stop() {
        lock.lock()
        let wasStopped = stopped
        stopped = true
        lock.unlock()
        if !wasStopped {
            Darwin.close(listenFD)
        }
    }

    private func acceptLoop() {
        while true {
            var clientAddr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFD, $0, &len)
                }
            }
            if clientFD < 0 { break }
            var one: Int32 = 1
            _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            lock.lock()
            _accepted += 1
            lock.unlock()
            DispatchQueue.global(qos: .userInitiated).async { [hostIdentity, authorizedClientBlob] in
                Self.serveClient(fd: clientFD, hostIdentity: hostIdentity, authorizedClientBlob: authorizedClientBlob)
            }
        }
    }

    private static func writeRaw(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { buf in
            var sent = 0
            while sent < data.count {
                let n = Darwin.send(fd, buf.baseAddress!.advanced(by: sent), data.count - sent, 0)
                if n <= 0 { throw SSHError.closed }
                sent += n
            }
        }
    }

    private static func readRaw(_ fd: Int32, _ count: Int) throws -> Data {
        var out = Data(count: count)
        var got = 0
        try out.withUnsafeMutableBytes { buf in
            while got < count {
                let n = Darwin.recv(fd, buf.baseAddress!.advanced(by: got), count - got, 0)
                if n <= 0 { throw SSHError.closed }
                got += n
            }
        }
        return out
    }

    private static func serveClient(fd: Int32, hostIdentity: SSHIdentity, authorizedClientBlob: Data) {
        defer { Darwin.close(fd) }
        do {
            // Pre-banner line + SSH-2.0 banner
            let serverBanner = "SSH-2.0-MockOpenSSH_9.6"
            try writeRaw(fd, Data(("Welcome before banner\r\n" + serverBanner + "\r\n").utf8))

            // Read client banner
            var lineBytes: [UInt8] = []
            while true {
                let b = try readRaw(fd, 1)[0]
                if b == 0x0A {
                    if lineBytes.last == 0x0D { lineBytes.removeLast() }
                    break
                }
                lineBytes.append(b)
            }
            let clientBanner = String(decoding: lineBytes, as: UTF8.self)

            let codec = SSHPacketCodec()
            func sendPkt(_ payload: Data) throws { try writeRaw(fd, try codec.encodePacket(payload)) }
            func recvPkt() throws -> Data { try codec.decodePacket { try readRaw(fd, $0) } }

            // KEXINIT
            let clientKexInit = try recvPkt()
            var sKex = SSHWriter()
            sKex.writeByte(SSHMessageType.kexInit)
            sKex.writeRawBytes(SSHKeyDerivation.randomBytes(16))
            sKex.writeNameList(["curve25519-sha256"])
            sKex.writeNameList([hostIdentity.algorithmName])
            sKex.writeNameList(["aes128-ctr"])
            sKex.writeNameList(["aes128-ctr"])
            sKex.writeNameList(["hmac-sha2-256"])
            sKex.writeNameList(["hmac-sha2-256"])
            sKex.writeNameList(["none"])
            sKex.writeNameList(["none"])
            sKex.writeNameList([])
            sKex.writeNameList([])
            sKex.writeBool(false)
            sKex.writeUInt32(0)
            let serverKexInit = sKex.data
            try sendPkt(serverKexInit)

            // ECDH
            let ecdhInit = try recvPkt()
            var er = SSHReader(ecdhInit)
            _ = try er.readByte()
            let qC = try er.readString()

            let sEph = Curve25519.KeyAgreement.PrivateKey()
            let qS = sEph.publicKey.rawRepresentation
            let cPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: qC)
            let rawK = try sEph.sharedSecretFromKeyAgreement(with: cPub).withUnsafeBytes { Data($0) }
            let mpintK = SSHWriter.encodeMpint(rawK)
            let kS = hostIdentity.publicKeyBlob

            var hIn = SSHWriter()
            hIn.writeString(clientBanner)
            hIn.writeString(serverBanner)
            hIn.writeString(clientKexInit)
            hIn.writeString(serverKexInit)
            hIn.writeString(kS)
            hIn.writeString(qC)
            hIn.writeString(qS)
            hIn.writeRawBytes(mpintK)
            let h = Data(SHA256.hash(data: hIn.data))
            let sigH = try hostIdentity.signSSH(h)

            var reply = SSHWriter()
            reply.writeByte(SSHMessageType.kexECDHReply)
            reply.writeString(kS)
            reply.writeString(qS)
            reply.writeString(sigH)
            try sendPkt(reply.data)

            _ = try recvPkt() // client NEWKEYS
            try sendPkt(Data([SSHMessageType.newKeys]))

            let ivC2S  = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x41, sessionID: h, length: 16)
            let ivS2C  = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x42, sessionID: h, length: 16)
            let keyC2S = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x43, sessionID: h, length: 16)
            let keyS2C = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x44, sessionID: h, length: 16)
            let macC2S = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x45, sessionID: h, length: 32)
            let macS2C = SSHKeyDerivation.deriveKey(sharedSecretMpint: mpintK, exchangeHash: h, letter: 0x46, sessionID: h, length: 32)

            codec.activateInbound(cipher: try AESCTRStream(key: keyC2S, iv: ivC2S), macKey: macC2S)
            codec.activateOutbound(cipher: try AESCTRStream(key: keyS2C, iv: ivS2C), macKey: macS2C)

            // Send SSH_MSG_EXT_INFO (7) like OpenSSH 9.x
            var ext = SSHWriter()
            ext.writeByte(SSHMessageType.extInfo)
            ext.writeUInt32(0)
            try sendPkt(ext.data)

            // SERVICE_REQUEST
            _ = try recvPkt()
            var svcAcc = SSHWriter()
            svcAcc.writeByte(SSHMessageType.serviceAccept)
            svcAcc.writeString("ssh-userauth")
            try sendPkt(svcAcc.data)

            // USERAUTH_REQUEST
            let authPkt = try recvPkt()
            var ar = SSHReader(authPkt)
            _ = try ar.readByte()
            let user = try ar.readUTF8String()
            let svc = try ar.readUTF8String()
            let method = try ar.readUTF8String()
            let hasSig = try ar.readBool()
            let algo = try ar.readUTF8String()
            let pubBlob = try ar.readString()
            let sigBlob = try ar.readString()

            var verifyData = SSHWriter()
            verifyData.writeString(h)
            verifyData.writeByte(SSHMessageType.userauthRequest)
            verifyData.writeString(user)
            verifyData.writeString(svc)
            verifyData.writeString(method)
            verifyData.writeBool(hasSig)
            verifyData.writeString(algo)
            verifyData.writeString(pubBlob)

            let sigValid = (pubBlob == authorizedClientBlob) && ((try? SSHIdentity.verifyHostKeySignature(
                hostKeyBlob: pubBlob,
                signatureBlob: sigBlob,
                exchangeHash: verifyData.data,
                expectedAlgorithm: algo
            )) != nil)

            if !sigValid {
                var fail = SSHWriter()
                fail.writeByte(SSHMessageType.userauthFailure)
                fail.writeNameList(["publickey"])
                fail.writeBool(false)
                try sendPkt(fail.data)
                return
            }

            try sendPkt(Data([SSHMessageType.userauthSuccess]))

            // Send a GLOBAL_REQUEST with want_reply = true to test client's REQUEST_FAILURE handling
            var greq = SSHWriter()
            greq.writeByte(SSHMessageType.globalRequest)
            greq.writeString("keepalive@openssh.com")
            greq.writeBool(true)
            try sendPkt(greq.data)

            func recvSignificantPkt() throws -> Data {
                while true {
                    let p = try recvPkt()
                    if p.first == SSHMessageType.requestFailure || p.first == SSHMessageType.ignore {
                        continue
                    }
                    return p
                }
            }

            // Serve multiple multiplexed/sequential session channels on this single connection
            while true {
                let pkt = try recvSignificantPkt()
                guard pkt.first == SSHMessageType.channelOpen else { continue }
                var or = SSHReader(pkt)
                _ = try or.readByte()
                _ = try or.readUTF8String()
                let clientChan = try or.readUInt32()
                var clientWindow = Int(try or.readUInt32())
                _ = try or.readUInt32()

                // Emulate OpenSSH: initial window = 0, followed by WINDOW_ADJUST after exec!
                var conf = SSHWriter()
                conf.writeByte(SSHMessageType.channelOpenConfirmation)
                conf.writeUInt32(clientChan)
                conf.writeUInt32(77)
                conf.writeUInt32(0) // initial window 0!
                conf.writeUInt32(16384)
                try sendPkt(conf.data)

                let execPkt = try recvSignificantPkt()
                var exr = SSHReader(execPkt)
                _ = try exr.readByte()
                _ = try exr.readUInt32()
                _ = try exr.readUTF8String()
                let wantReply = try exr.readBool()
                _ = try exr.readUTF8String()
                if wantReply {
                    var ok = SSHWriter()
                    ok.writeByte(SSHMessageType.channelSuccess)
                    ok.writeUInt32(clientChan)
                    try sendPkt(ok.data)
                }

                // Now grant 256 KB window so client flushes stdin
                var winAdj = SSHWriter()
                winAdj.writeByte(SSHMessageType.channelWindowAdjust)
                winAdj.writeUInt32(clientChan)
                winAdj.writeUInt32(256 * 1024)
                try sendPkt(winAdj.data)

                var stdinData = Data()
                while true {
                    let cp = try recvSignificantPkt()
                    if cp.first == SSHMessageType.channelData {
                        var dr = SSHReader(cp)
                        _ = try dr.readByte()
                        _ = try dr.readUInt32()
                        stdinData.append(try dr.readString())
                    } else if cp.first == SSHMessageType.channelEOF {
                        break
                    }
                }

                let script = String(decoding: stdinData, as: UTF8.self)
                if script.hasPrefix("BIG_OUTPUT") {
                    // Stream 2,350,000 bytes in 15 KB chunks, requiring mid-stream client WINDOW_ADJUST
                    var remaining = 2_350_000
                    let chunkBlock = Data(repeating: 0x41, count: 15_000)
                    while remaining > 0 {
                        let n = min(remaining, chunkBlock.count)
                        if clientWindow < n {
                            let wp = try recvSignificantPkt()
                            if wp.first == SSHMessageType.channelWindowAdjust {
                                var wr = SSHReader(wp)
                                _ = try wr.readByte()
                                _ = try wr.readUInt32()
                                clientWindow += Int(try wr.readUInt32())
                            }
                            continue
                        }
                        var dw = SSHWriter()
                        dw.writeByte(SSHMessageType.channelData)
                        dw.writeUInt32(clientChan)
                        dw.writeString(chunkBlock.prefix(n))
                        try sendPkt(dw.data)
                        clientWindow -= n
                        remaining -= n
                    }
                    var st = SSHWriter()
                    st.writeByte(SSHMessageType.channelRequest)
                    st.writeUInt32(clientChan)
                    st.writeString("exit-status")
                    st.writeBool(false)
                    st.writeUInt32(0)
                    try sendPkt(st.data)
                } else {
                    var extErr = SSHWriter()
                    extErr.writeByte(SSHMessageType.channelExtendedData)
                    extErr.writeUInt32(clientChan)
                    extErr.writeUInt32(1)
                    extErr.writeString("simulated error\n")
                    try sendPkt(extErr.data)

                    var st = SSHWriter()
                    st.writeByte(SSHMessageType.channelRequest)
                    st.writeUInt32(clientChan)
                    st.writeString("exit-status")
                    st.writeBool(false)
                    st.writeUInt32(42)
                    try sendPkt(st.data)
                }

                var eof = SSHWriter()
                eof.writeByte(SSHMessageType.channelEOF)
                eof.writeUInt32(clientChan)
                try sendPkt(eof.data)

                var cls = SSHWriter()
                cls.writeByte(SSHMessageType.channelClose)
                cls.writeUInt32(clientChan)
                try sendPkt(cls.data)

                // Wait for client's CHANNEL_CLOSE before accepting next channel
                while true {
                    let cp = try recvPkt()
                    if cp.first == SSHMessageType.channelWindowAdjust || cp.first == SSHMessageType.requestFailure {
                        continue
                    }
                    if cp.first == SSHMessageType.channelClose {
                        break
                    }
                }
            }
        } catch {
            // Connection closed cleanly
        }
    }
}
