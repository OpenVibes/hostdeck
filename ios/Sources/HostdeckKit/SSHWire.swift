import CommonCrypto
import CryptoKit
import Foundation
import Security

// MARK: - SSH Message Numbers (RFC 4253 / 4252 / 4254 / 8308 / 8731)

public enum SSHMessageType {
    public static let disconnect: UInt8 = 1
    public static let ignore: UInt8 = 2
    public static let unimplemented: UInt8 = 3
    public static let debug: UInt8 = 4
    public static let serviceRequest: UInt8 = 5
    public static let serviceAccept: UInt8 = 6
    public static let extInfo: UInt8 = 7
    public static let kexInit: UInt8 = 20
    public static let newKeys: UInt8 = 21
    public static let kexECDHInit: UInt8 = 30
    public static let kexECDHReply: UInt8 = 31

    public static let userauthRequest: UInt8 = 50
    public static let userauthFailure: UInt8 = 51
    public static let userauthSuccess: UInt8 = 52
    public static let userauthBanner: UInt8 = 53

    public static let globalRequest: UInt8 = 80
    public static let requestSuccess: UInt8 = 81
    public static let requestFailure: UInt8 = 82

    public static let channelOpen: UInt8 = 90
    public static let channelOpenConfirmation: UInt8 = 91
    public static let channelOpenFailure: UInt8 = 92
    public static let channelWindowAdjust: UInt8 = 93
    public static let channelData: UInt8 = 94
    public static let channelExtendedData: UInt8 = 95
    public static let channelEOF: UInt8 = 96
    public static let channelClose: UInt8 = 97
    public static let channelRequest: UInt8 = 98
    public static let channelSuccess: UInt8 = 99
    public static let channelFailure: UInt8 = 100
}

// MARK: - SSH Errors

public enum SSHError: LocalizedError, Equatable, Sendable {
    case invalidTarget(String)
    case connectionRefused(String)
    case networkUnreachable(String)
    case connectionFailed(String)
    case timedOut(Int)
    case closed
    case protocolError(String)
    case algorithmNegotiationFailed(String)
    case hostKeyInvalid(String)
    case hostKeyChanged(String)
    case authenticationFailed(user: String, host: String)
    case channelOpenFailed(String)
    case channelExecFailed(String)
    case keyFormatError(String)
    case encryptedKeyUnsupported

    public var errorDescription: String? {
        switch self {
        case .invalidTarget(let msg):
            return msg
        case .connectionRefused(let hp):
            return "Connection refused on \(hp). Check that sshd is running and reachable (turn on Tailscale if needed)."
        case .networkUnreachable(let h):
            return "Cannot reach \(h). Check Wi-Fi or turn on Tailscale."
        case .connectionFailed(let msg):
            return msg
        case .timedOut(let sec):
            return "Timed out after \(sec) seconds."
        case .closed:
            return "SSH connection closed."
        case .protocolError(let msg):
            return "SSH protocol error: \(msg)"
        case .algorithmNegotiationFailed(let msg):
            return "Incompatible SSH algorithms: \(msg)"
        case .hostKeyInvalid(let msg):
            return "Invalid server host key: \(msg)"
        case .hostKeyChanged(let hp):
            return "Host key for \(hp) changed! If you reinstalled this machine, open SSH Keys and forget the old trusted entry for \(hp)."
        case .authenticationFailed(let user, let host):
            return "Permission denied for \(user)@\(host). Tap the key icon at the top to copy this device's SSH public key into ~/.ssh/authorized_keys on \(host)."
        case .channelOpenFailed(let msg):
            return "Could not open SSH session: \(msg)"
        case .channelExecFailed(let msg):
            return "Could not start remote shell: \(msg)"
        case .keyFormatError(let msg):
            return msg
        case .encryptedKeyUnsupported:
            return "This private key is passphrase-encrypted. Remove its passphrase first (`ssh-keygen -p`) or use Hostdeck's generated Ed25519 key."
        }
    }
}

// MARK: - SSH Wire Buffer (RFC 4251 §5)

public struct SSHWriter: Sendable {
    public private(set) var data: Data

    public init(capacity: Int = 256) {
        self.data = Data()
        self.data.reserveCapacity(capacity)
    }

    public mutating func writeByte(_ b: UInt8) {
        data.append(b)
    }

    public mutating func writeBool(_ v: Bool) {
        data.append(v ? 1 : 0)
    }

    public mutating func writeUInt32(_ v: UInt32) {
        var be = v.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    public mutating func writeRawBytes(_ bytes: Data) {
        data.append(bytes)
    }

    public mutating func writeString(_ bytes: Data) {
        writeUInt32(UInt32(bytes.count))
        data.append(bytes)
    }

    public mutating func writeString(_ s: String) {
        writeString(Data(s.utf8))
    }

    public mutating func writeNameList(_ names: [String]) {
        writeString(names.joined(separator: ","))
    }

    /// Encodes an unsigned big-endian integer as SSH `mpint` (RFC 4251 §5).
    /// Strips leading zero bytes, returns length 0 for zero, and prepends 0x00 if MSB >= 0x80.
    public mutating func writeMpint(_ rawBigEndian: Data) {
        data.append(Self.encodeMpint(rawBigEndian))
    }

    public static func encodeMpint(_ rawBigEndian: Data) -> Data {
        var slice = rawBigEndian[...]
        while let first = slice.first, first == 0 {
            slice = slice.dropFirst()
        }
        var w = SSHWriter(capacity: slice.count + 5)
        if slice.isEmpty {
            w.writeUInt32(0)
            return w.data
        }
        let needsPad = (slice.first! & 0x80) != 0
        w.writeUInt32(UInt32(slice.count + (needsPad ? 1 : 0)))
        if needsPad {
            w.writeByte(0x00)
        }
        w.writeRawBytes(Data(slice))
        return w.data
    }
}

public struct SSHReader: Sendable {
    private let bytes: [UInt8]
    public private(set) var offset: Int = 0

    public init(_ data: Data) {
        self.bytes = Array(data)
    }

    public var remaining: Int { bytes.count - offset }
    public var isAtEnd: Bool { offset >= bytes.count }

    public mutating func readByte() throws -> UInt8 {
        guard offset < bytes.count else {
            throw SSHError.protocolError("Unexpected end of SSH packet (wanted 1 byte)")
        }
        let b = bytes[offset]
        offset += 1
        return b
    }

    public mutating func readBool() throws -> Bool {
        try readByte() != 0
    }

    public mutating func readUInt32() throws -> UInt32 {
        guard offset + 4 <= bytes.count else {
            throw SSHError.protocolError("Unexpected end of SSH packet (wanted uint32)")
        }
        let b0 = UInt32(bytes[offset]) << 24
        let b1 = UInt32(bytes[offset + 1]) << 16
        let b2 = UInt32(bytes[offset + 2]) << 8
        let b3 = UInt32(bytes[offset + 3])
        offset += 4
        return b0 | b1 | b2 | b3
    }

    public mutating func readBytes(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= bytes.count else {
            throw SSHError.protocolError("Unexpected end of SSH packet (wanted \(count) bytes, have \(remaining))")
        }
        let out = Data(bytes[offset..<(offset + count)])
        offset += count
        return out
    }

    public mutating func readString() throws -> Data {
        let len = Int(try readUInt32())
        return try readBytes(len)
    }

    public mutating func readUTF8String() throws -> String {
        let d = try readString()
        guard let s = String(data: d, encoding: .utf8) else {
            throw SSHError.protocolError("Invalid UTF-8 string in SSH packet")
        }
        return s
    }

    public mutating func readNameList() throws -> [String] {
        let s = try readUTF8String()
        if s.isEmpty { return [] }
        return s.split(separator: ",").map(String.init)
    }

    /// Reads a non-negative SSH `mpint`, returning big-endian magnitude bytes without any leading 0x00 sign pad.
    public mutating func readPositiveMpint() throws -> Data {
        let raw = try readString()
        if raw.isEmpty { return Data() }
        let arr = Array(raw)
        if (arr[0] & 0x80) != 0 {
            throw SSHError.protocolError("Negative mpint where positive integer expected")
        }
        var idx = 0
        while idx < arr.count && arr[idx] == 0 {
            idx += 1
        }
        return Data(arr[idx...])
    }
}

// MARK: - Stateful AES-CTR Stream Cipher (RFC 4344 via CommonCrypto)

public final class AESCTRStream {
    private var cryptor: CCCryptorRef?

    public init(key: Data, iv: Data) throws {
        guard key.count == kCCKeySizeAES128 || key.count == kCCKeySizeAES256 else {
            throw SSHError.protocolError("Invalid AES key length \(key.count)")
        }
        guard iv.count == kCCBlockSizeAES128 else {
            throw SSHError.protocolError("Invalid AES-CTR IV length \(iv.count)")
        }
        var ref: CCCryptorRef?
        let status = key.withUnsafeBytes { keyPtr in
            iv.withUnsafeBytes { ivPtr in
                CCCryptorCreateWithMode(
                    CCOperation(kCCEncrypt),
                    CCMode(kCCModeCTR),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCPadding(ccNoPadding),
                    ivPtr.baseAddress,
                    keyPtr.baseAddress,
                    key.count,
                    nil,
                    0,
                    0,
                    CCModeOptions(kCCModeOptionCTR_BE),
                    &ref
                )
            }
        }
        guard status == kCCSuccess, let ref else {
            throw SSHError.protocolError("CCCryptorCreateWithMode failed (\(status))")
        }
        self.cryptor = ref
    }

    deinit {
        if let cryptor {
            CCCryptorRelease(cryptor)
        }
    }

    public func process(_ input: Data) throws -> Data {
        if input.isEmpty { return Data() }
        guard let cryptor else {
            throw SSHError.protocolError("AES-CTR stream closed")
        }
        var out = Data(count: input.count)
        var moved: Int = 0
        let outCount = out.count
        let status = input.withUnsafeBytes { inPtr in
            out.withUnsafeMutableBytes { outPtr in
                CCCryptorUpdate(
                    cryptor,
                    inPtr.baseAddress,
                    input.count,
                    outPtr.baseAddress,
                    outCount,
                    &moved
                )
            }
        }
        guard status == kCCSuccess, moved == input.count else {
            throw SSHError.protocolError("CCCryptorUpdate failed (\(status))")
        }
        return out
    }
}

// MARK: - RFC 4253 §7.2 Key Derivation & §6 Binary Packet Framing

public enum SSHKeyDerivation {
    /// Derives `length` key bytes for letter `'A'`..`'F'` using SHA-256 (RFC 4253 §7.2).
    /// `sharedSecretMpint` MUST already be encoded as an SSH `mpint` (`uint32(len) || bytes`).
    public static func deriveKey(
        sharedSecretMpint: Data,
        exchangeHash: Data,
        letter: UInt8,
        sessionID: Data,
        length: Int
    ) -> Data {
        var seed = Data(capacity: sharedSecretMpint.count + exchangeHash.count + 1 + sessionID.count)
        seed.append(sharedSecretMpint)
        seed.append(exchangeHash)
        seed.append(letter)
        seed.append(sessionID)

        var out = Data(SHA256.hash(data: seed))
        while out.count < length {
            var nextInput = Data(capacity: sharedSecretMpint.count + exchangeHash.count + out.count)
            nextInput.append(sharedSecretMpint)
            nextInput.append(exchangeHash)
            nextInput.append(out)
            out.append(contentsOf: SHA256.hash(data: nextInput))
        }
        return Data(out.prefix(length))
    }

    public static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for i in 0..<count {
                bytes[i] = UInt8.random(in: 0...255, using: &rng)
            }
        }
        return Data(bytes)
    }
}

public final class SSHPacketCodec {
    public private(set) var sendSeq: UInt32 = 0
    public private(set) var recvSeq: UInt32 = 0

    private var outCipher: AESCTRStream?
    private var outMacKey: SymmetricKey?
    private var inCipher: AESCTRStream?
    private var inMacKey: SymmetricKey?

    public init() {}

    public func activateOutbound(cipher: AESCTRStream, macKey: Data) {
        self.outCipher = cipher
        self.outMacKey = SymmetricKey(data: macKey)
    }

    public func activateInbound(cipher: AESCTRStream, macKey: Data) {
        self.inCipher = cipher
        self.inMacKey = SymmetricKey(data: macKey)
    }

    public func encodePacket(_ payload: Data) throws -> Data {
        let blockSize = (outCipher == nil) ? 8 : 16
        let unpadded = 4 + 1 + payload.count
        let rem = unpadded % blockSize
        var padLen = (rem == 0) ? 0 : (blockSize - rem)
        if padLen < 4 {
            padLen += blockSize
        }
        let packetLen = UInt32(1 + payload.count + padLen)

        var w = SSHWriter(capacity: 4 + Int(packetLen))
        w.writeUInt32(packetLen)
        w.writeByte(UInt8(padLen))
        w.writeRawBytes(payload)
        w.writeRawBytes(SSHKeyDerivation.randomBytes(padLen))
        let plain = w.data

        let seq = sendSeq
        sendSeq &+= 1

        if let cipher = outCipher, let macKey = outMacKey {
            var macInput = SSHWriter(capacity: 4 + plain.count)
            macInput.writeUInt32(seq)
            macInput.writeRawBytes(plain)
            let mac = Data(HMAC<SHA256>.authenticationCode(for: macInput.data, using: macKey))
            let encrypted = try cipher.process(plain)
            var wire = Data(capacity: encrypted.count + mac.count)
            wire.append(encrypted)
            wire.append(mac)
            return wire
        } else {
            return plain
        }
    }

    public func decodePacket(readExact: (Int) throws -> Data) throws -> Data {
        let seq = recvSeq
        let plain: Data

        if let cipher = inCipher, let macKey = inMacKey {
            let firstEnc = try readExact(16)
            let firstDec = try cipher.process(firstEnc)
            let packetLen = Self.readUInt32BE(firstDec)
            guard packetLen >= 5, packetLen <= 4 * 1024 * 1024, (4 + Int(packetLen)) % 16 == 0 else {
                throw SSHError.protocolError("Invalid encrypted SSH packet length \(packetLen)")
            }
            let restCount = (4 + Int(packetLen)) - 16
            var fullPlain = Data(capacity: 4 + Int(packetLen))
            fullPlain.append(firstDec)
            if restCount > 0 {
                let restEnc = try readExact(restCount)
                fullPlain.append(try cipher.process(restEnc))
            }
            let wireMac = try readExact(32)
            var macInput = SSHWriter(capacity: 4 + fullPlain.count)
            macInput.writeUInt32(seq)
            macInput.writeRawBytes(fullPlain)
            guard HMAC<SHA256>.isValidAuthenticationCode(wireMac, authenticating: macInput.data, using: macKey) else {
                throw SSHError.protocolError("SSH packet HMAC verification failed")
            }
            plain = fullPlain
        } else {
            let first8 = try readExact(8)
            let packetLen = Self.readUInt32BE(first8)
            guard packetLen >= 5, packetLen <= 256 * 1024, (4 + Int(packetLen)) % 8 == 0 else {
                throw SSHError.protocolError("Invalid plaintext SSH packet length \(packetLen)")
            }
            let restCount = (4 + Int(packetLen)) - 8
            var fullPlain = Data(capacity: 4 + Int(packetLen))
            fullPlain.append(first8)
            if restCount > 0 {
                fullPlain.append(try readExact(restCount))
            }
            plain = fullPlain
        }

        recvSeq &+= 1
        let padLen = Int(plain[4])
        let payloadEnd = plain.count - padLen
        guard payloadEnd >= 5 else {
            throw SSHError.protocolError("Invalid SSH packet padding \(padLen)")
        }
        return Data(plain[5..<payloadEnd])
    }

    private static func readUInt32BE(_ d: Data) -> UInt32 {
        let i = d.startIndex
        return (UInt32(d[i]) << 24)
            | (UInt32(d[i + 1]) << 16)
            | (UInt32(d[i + 2]) << 8)
            | UInt32(d[i + 3])
    }
}
