import CryptoKit
import Foundation
import Security

// MARK: - SSH Identity (Ed25519 & ECDSA P-256) + OpenSSH Private Key v1 PEM

public enum SSHIdentity: Sendable {
    case ed25519(Curve25519.Signing.PrivateKey, comment: String)
    case ecdsaP256(P256.Signing.PrivateKey, comment: String)

    public static func generateEd25519(comment: String = "hostdeck") -> SSHIdentity {
        .ed25519(Curve25519.Signing.PrivateKey(), comment: comment)
    }

    public var algorithmName: String {
        switch self {
        case .ed25519: return "ssh-ed25519"
        case .ecdsaP256: return "ecdsa-sha2-nistp256"
        }
    }

    public var comment: String {
        switch self {
        case .ed25519(_, let c), .ecdsaP256(_, let c):
            return c.isEmpty ? "hostdeck" : c
        }
    }

    /// Standard SSH wire public key blob (`string(type) || ...`).
    public var publicKeyBlob: Data {
        var w = SSHWriter()
        switch self {
        case .ed25519(let priv, _):
            w.writeString("ssh-ed25519")
            w.writeString(priv.publicKey.rawRepresentation)
        case .ecdsaP256(let priv, _):
            w.writeString("ecdsa-sha2-nistp256")
            w.writeString("nistp256")
            w.writeString(priv.publicKey.x963Representation)
        }
        return w.data
    }

    /// Single-line OpenSSH `authorized_keys` representation: `<algo> <base64> <comment>`.
    public var authorizedKeyLine: String {
        "\(algorithmName) \(publicKeyBlob.base64EncodedString()) \(comment)"
    }

    /// OpenSSH SHA-256 fingerprint (`SHA256:<base64-no-pad>`).
    public var fingerprintSHA256: String {
        Self.formatSHA256Fingerprint(Data(SHA256.hash(data: publicKeyBlob)))
    }

    public static func formatSHA256Fingerprint(_ sha256Bytes: Data) -> String {
        "SHA256:" + sha256Bytes.base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    /// Signs data for `SSH_MSG_USERAUTH_REQUEST` and returns the SSH `signature` wire blob.
    public func signSSH(_ message: Data) throws -> Data {
        var w = SSHWriter()
        switch self {
        case .ed25519(let priv, _):
            let sig = try priv.signature(for: message)
            w.writeString("ssh-ed25519")
            w.writeString(sig)
        case .ecdsaP256(let priv, _):
            let sig = try priv.signature(for: message)
            let raw = sig.rawRepresentation // 64 bytes: r(32) || s(32)
            var inner = SSHWriter(capacity: 74)
            inner.writeMpint(Data(raw.prefix(32)))
            inner.writeMpint(Data(raw.suffix(32)))
            w.writeString("ecdsa-sha2-nistp256")
            w.writeString(inner.data)
        }
        return w.data
    }

    // MARK: OpenSSH Private Key v1 Export & Import

    private static let openSSHMagic = Data("openssh-key-v1\0".utf8)

    public func exportOpenSSHPEM() -> String {
        var priv = SSHWriter(capacity: 160)
        var checkBytes = [UInt8](repeating: 0, count: 4)
        _ = SecRandomCopyBytes(kSecRandomDefault, 4, &checkBytes)
        let checkInt = (UInt32(checkBytes[0]) << 24)
            | (UInt32(checkBytes[1]) << 16)
            | (UInt32(checkBytes[2]) << 8)
            | UInt32(checkBytes[3])
        priv.writeUInt32(checkInt)
        priv.writeUInt32(checkInt)

        switch self {
        case .ed25519(let key, _):
            let seed = key.rawRepresentation
            let pub = key.publicKey.rawRepresentation
            var priv64 = Data(capacity: 64)
            priv64.append(seed)
            priv64.append(pub)
            priv.writeString("ssh-ed25519")
            priv.writeString(pub)
            priv.writeString(priv64)
            priv.writeString(comment)
        case .ecdsaP256(let key, _):
            let q = key.publicKey.x963Representation
            let d = key.rawRepresentation
            priv.writeString("ecdsa-sha2-nistp256")
            priv.writeString("nistp256")
            priv.writeString(q)
            priv.writeMpint(d)
            priv.writeString(comment)
        }

        // Pad private section with 1, 2, 3, ... to 8-byte block alignment
        let rem = priv.data.count % 8
        let padCount = (rem == 0) ? 0 : (8 - rem)
        if padCount > 0 {
            for i in 1...padCount {
                priv.writeByte(UInt8(i & 0xFF))
            }
        }

        var outer = SSHWriter(capacity: 256)
        outer.writeRawBytes(Self.openSSHMagic)
        outer.writeString("none")      // ciphername
        outer.writeString("none")      // kdfname
        outer.writeString(Data())      // kdfoptions
        outer.writeUInt32(1)           // number of keys
        outer.writeString(publicKeyBlob)
        outer.writeString(priv.data)

        let b64 = outer.data.base64EncodedString()
        var lines = ["-----BEGIN OPENSSH PRIVATE KEY-----"]
        var idx = b64.startIndex
        while idx < b64.endIndex {
            let next = b64.index(idx, offsetBy: 70, limitedBy: b64.endIndex) ?? b64.endIndex
            lines.append(String(b64[idx..<next]))
            idx = next
        }
        lines.append("-----END OPENSSH PRIVATE KEY-----")
        return lines.joined(separator: "\n") + "\n"
    }

    public static func importOpenSSHPEM(_ pem: String) throws -> SSHIdentity {
        let trimmed = pem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SSHError.keyFormatError("Paste an OpenSSH private key (`-----BEGIN OPENSSH PRIVATE KEY-----`).")
        }
        if trimmed.contains("ENCRYPTED") {
            throw SSHError.encryptedKeyUnsupported
        }
        guard let beginRange = trimmed.range(of: "-----BEGIN OPENSSH PRIVATE KEY-----"),
              let endRange = trimmed.range(of: "-----END OPENSSH PRIVATE KEY-----"),
              beginRange.upperBound < endRange.lowerBound
        else {
            throw SSHError.keyFormatError("Expected an OpenSSH private key (`-----BEGIN OPENSSH PRIVATE KEY-----`).")
        }

        let bodySlice = trimmed[beginRange.upperBound..<endRange.lowerBound]
        let cleanB64 = bodySlice.filter { !$0.isWhitespace }
        guard let raw = Data(base64Encoded: cleanB64) else {
            throw SSHError.keyFormatError("Invalid Base64 data in OpenSSH private key.")
        }

        var r = SSHReader(raw)
        let magic = try r.readBytes(openSSHMagic.count)
        guard magic == openSSHMagic else {
            throw SSHError.keyFormatError("Unrecognized OpenSSH key header.")
        }
        let cipherName = try r.readUTF8String()
        let kdfName = try r.readUTF8String()
        _ = try r.readString() // kdfoptions
        if cipherName != "none" || kdfName != "none" {
            throw SSHError.encryptedKeyUnsupported
        }

        let numKeys = try r.readUInt32()
        guard numKeys >= 1 else {
            throw SSHError.keyFormatError("OpenSSH key file contains no keys.")
        }
        for _ in 0..<numKeys {
            _ = try r.readString() // skip public key blob(s)
        }
        let privBlob = try r.readString()
        var pr = SSHReader(privBlob)
        let check1 = try pr.readUInt32()
        let check2 = try pr.readUInt32()
        guard check1 == check2 else {
            throw SSHError.keyFormatError("Corrupt OpenSSH private key checksum.")
        }

        let keyType = try pr.readUTF8String()
        switch keyType {
        case "ssh-ed25519":
            let pub32 = try pr.readString()
            let privField = try pr.readString()
            let comment = (try? pr.readUTF8String()) ?? "hostdeck"
            guard pub32.count == 32, privField.count == 64 || privField.count == 32 else {
                throw SSHError.keyFormatError("Invalid Ed25519 key length.")
            }
            let seed = Data(privField.prefix(32))
            let privKey = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
            guard privKey.publicKey.rawRepresentation == pub32 else {
                throw SSHError.keyFormatError("Ed25519 public/private key mismatch.")
            }
            return .ed25519(privKey, comment: comment.isEmpty ? "hostdeck" : comment)

        case "ecdsa-sha2-nistp256":
            let curve = try pr.readUTF8String()
            guard curve == "nistp256" else {
                throw SSHError.keyFormatError("Unsupported ECDSA curve \(curve) (supported: nistp256).")
            }
            let q = try pr.readString()
            let dMag = try pr.readPositiveMpint()
            let comment = (try? pr.readUTF8String()) ?? "hostdeck"
            guard dMag.count <= 32 else {
                throw SSHError.keyFormatError("Invalid P-256 scalar length.")
            }
            let scalar32 = Self.leftPad(dMag, to: 32)
            let privKey = try P256.Signing.PrivateKey(rawRepresentation: scalar32)
            guard privKey.publicKey.x963Representation == q else {
                throw SSHError.keyFormatError("ECDSA P-256 public/private key mismatch.")
            }
            return .ecdsaP256(privKey, comment: comment.isEmpty ? "hostdeck" : comment)

        default:
            throw SSHError.keyFormatError("Unsupported key algorithm \"\(keyType)\". Import an ssh-ed25519 or ecdsa-sha2-nistp256 key.")
        }
    }

    // MARK: Server Host Key Signature Verification

    public static func verifyHostKeySignature(
        hostKeyBlob: Data,
        signatureBlob: Data,
        exchangeHash: Data,
        expectedAlgorithm: String
    ) throws -> (keyType: String, sha256Bytes: Data) {
        var kr = SSHReader(hostKeyBlob)
        let keyType = try kr.readUTF8String()
        guard keyType == expectedAlgorithm else {
            throw SSHError.hostKeyInvalid("Expected \(expectedAlgorithm), server sent \(keyType)")
        }

        var sr = SSHReader(signatureBlob)
        let sigType = try sr.readUTF8String()
        guard sigType == expectedAlgorithm else {
            throw SSHError.hostKeyInvalid("Signature algorithm \(sigType) did not match \(expectedAlgorithm)")
        }
        let sigRaw = try sr.readString()

        switch keyType {
        case "ssh-ed25519":
            let pubBytes = try kr.readString()
            guard pubBytes.count == 32, sigRaw.count == 64 else {
                throw SSHError.hostKeyInvalid("Invalid Ed25519 host key or signature size")
            }
            let pubKey = try Curve25519.Signing.PublicKey(rawRepresentation: pubBytes)
            guard pubKey.isValidSignature(sigRaw, for: exchangeHash) else {
                throw SSHError.hostKeyInvalid("Ed25519 exchange hash signature invalid")
            }

        case "ecdsa-sha2-nistp256":
            let curve = try kr.readUTF8String()
            let qBytes = try kr.readString()
            guard curve == "nistp256", qBytes.count == 65 else {
                throw SSHError.hostKeyInvalid("Invalid nistp256 host key")
            }
            var inner = SSHReader(sigRaw)
            let rBytes = try inner.readPositiveMpint()
            let sBytes = try inner.readPositiveMpint()
            guard rBytes.count <= 32, sBytes.count <= 32 else {
                throw SSHError.hostKeyInvalid("Invalid ECDSA r/s length")
            }
            var raw64 = Data(capacity: 64)
            raw64.append(leftPad(rBytes, to: 32))
            raw64.append(leftPad(sBytes, to: 32))
            let pubKey = try P256.Signing.PublicKey(x963Representation: qBytes)
            let ecdsaSig = try P256.Signing.ECDSASignature(rawRepresentation: raw64)
            guard pubKey.isValidSignature(ecdsaSig, for: exchangeHash) else {
                throw SSHError.hostKeyInvalid("ECDSA P-256 exchange hash signature invalid")
            }

        default:
            throw SSHError.hostKeyInvalid("Unsupported host key type \(keyType)")
        }

        return (keyType, Data(SHA256.hash(data: hostKeyBlob)))
    }

    public static func leftPad(_ data: Data, to length: Int) -> Data {
        if data.count >= length { return Data(data.suffix(length)) }
        var padded = Data(repeating: 0, count: length - data.count)
        padded.append(data)
        return padded
    }
}

// MARK: - TOFU Trusted Host Entry

public struct KnownHostEntry: Codable, Identifiable, Equatable, Sendable {
    public var hostPort: String
    public var keyType: String
    public var fingerprintBase64: String
    public var addedAt: Double

    public var id: String { hostPort }

    public init(hostPort: String, keyType: String, fingerprintBase64: String, addedAt: Double = Date().timeIntervalSince1970) {
        self.hostPort = hostPort
        self.keyType = keyType
        self.fingerprintBase64 = fingerprintBase64
        self.addedAt = addedAt
    }

    public var displayFingerprint: String {
        "SHA256:" + fingerprintBase64.replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Keychain + TOFU Known Hosts Store

public final class SSHKeyStore: @unchecked Sendable {
    private static let keychainService = "io.github.openvibes.hostdeck.ssh"
    private static let keychainAccount = "default_identity_v1"
    private static let knownHostsDefaultsKey = "hostdeck_known_hosts_v1"

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let useKeychain: Bool

    private var _identity: SSHIdentity
    private var _known: [String: KnownHostEntry] = [:]

    public init(inMemoryOnly: Bool = false, defaults: UserDefaults? = .standard) {
        self.useKeychain = !inMemoryOnly
        self.defaults = inMemoryOnly ? nil : defaults

        if !inMemoryOnly, let defs = defaults,
           let raw = defs.data(forKey: Self.knownHostsDefaultsKey),
           let list = try? JSONDecoder().decode([KnownHostEntry].self, from: raw) {
            for entry in list {
                _known[entry.hostPort] = entry
            }
        }

        if !inMemoryOnly,
           let pem = Self.readKeychain(),
           let loaded = try? SSHIdentity.importOpenSSHPEM(pem) {
            _identity = loaded
        } else {
            let fresh = SSHIdentity.generateEd25519(comment: "hostdeck")
            _identity = fresh
            if !inMemoryOnly {
                Self.writeKeychain(fresh.exportOpenSSHPEM())
            }
        }
    }

    public var identity: SSHIdentity {
        lock.lock()
        defer { lock.unlock() }
        return _identity
    }

    public var publicKeyLine: String { identity.authorizedKeyLine }
    public var fingerprint: String { identity.fingerprintSHA256 }
    public var algorithmName: String { identity.algorithmName }

    /// Command the user can run on a Linux or macOS machine to authorize this device's public key.
    public var authorizedKeysCommand: String {
        let key = publicKeyLine
        return "mkdir -p ~/.ssh && chmod 700 ~/.ssh && printf '%s\\n' \(shq(key)) >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
    }

    @discardableResult
    public func regenerateEd25519(comment: String = "hostdeck") -> SSHIdentity {
        let fresh = SSHIdentity.generateEd25519(comment: comment)
        setIdentity(fresh)
        return fresh
    }

    @discardableResult
    public func importPrivateKeyPEM(_ pem: String) throws -> SSHIdentity {
        let imported = try SSHIdentity.importOpenSSHPEM(pem)
        setIdentity(imported)
        return imported
    }

    private func setIdentity(_ newIdentity: SSHIdentity) {
        lock.lock()
        _identity = newIdentity
        let pem = newIdentity.exportOpenSSHPEM()
        let saveToKC = useKeychain
        lock.unlock()
        if saveToKC {
            Self.writeKeychain(pem)
        }
    }

    // MARK: TOFU Host Verification

    public var knownHosts: [KnownHostEntry] {
        lock.lock()
        defer { lock.unlock() }
        return _known.values.sorted { $0.hostPort < $1.hostPort }
    }

    /// Trusts a host key on first connection; returns `false` if a previously trusted host key changed.
    public func verifyOrTrust(hostPort: String, keyType: String, sha256Bytes: Data) -> Bool {
        let fpB64 = sha256Bytes.base64EncodedString()
        lock.lock()
        defer { lock.unlock() }
        if let existing = _known[hostPort] {
            return existing.keyType == keyType && existing.fingerprintBase64 == fpB64
        }
        _known[hostPort] = KnownHostEntry(hostPort: hostPort, keyType: keyType, fingerprintBase64: fpB64)
        persistKnownLocked()
        return true
    }

    public func forgetHost(_ hostPort: String) {
        lock.lock()
        _known.removeValue(forKey: hostPort)
        persistKnownLocked()
        lock.unlock()
    }

    public func forgetAllHosts() {
        lock.lock()
        _known.removeAll()
        persistKnownLocked()
        lock.unlock()
    }

    private func persistKnownLocked() {
        guard let defaults else { return }
        let list = _known.values.sorted { $0.hostPort < $1.hostPort }
        if let encoded = try? JSONEncoder().encode(list) {
            defaults.set(encoded, forKey: Self.knownHostsDefaultsKey)
        }
    }

    // MARK: Keychain Helpers

    private static func readKeychain() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func writeKeychain(_ pem: String) {
        let data = Data(pem.utf8)
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(baseQuery as CFDictionary)

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        #if os(macOS)
        if status == errSecMissingEntitlement {
            // Fallback for unsigned macOS test runners lacking Data Protection Keychain entitlement
            var fallback = baseQuery
            fallback[kSecValueData as String] = data
            _ = SecItemAdd(fallback as CFDictionary, nil)
        }
        #else
        _ = status
        #endif
    }
}
