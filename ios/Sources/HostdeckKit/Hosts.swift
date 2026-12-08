import Foundation

/// One machine Hostdeck controls from iOS / iPadOS.
public struct HostConfig: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    /// Friendly display name ("Studio PC", "MacBook").
    public var name: String
    /// `user@address`, `user@address:port`, `demo-linux`, or `demo-mac`.
    public var target: String
    /// Services the Control tab watches: systemd units (`user:name`, `system:name`) or launchd labels.
    public var services: [String]
    /// Extra health checks for the Health tab.
    public var checks: [HealthCheck]

    public init(
        id: String = UUID().uuidString,
        name: String,
        target: String,
        services: [String] = [],
        checks: [HealthCheck] = []
    ) {
        self.id = id
        self.name = name
        self.target = target
        self.services = services
        self.checks = checks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        target = try c.decode(String.self, forKey: .target)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? target
        services = try c.decodeIfPresent([String].self, forKey: .services) ?? []
        checks = try c.decodeIfPresent([HealthCheck].self, forKey: .checks) ?? []
    }

    public var isDemo: Bool { ParsedTarget.isDemo(target) }
}

/// `url` is `http(s)://...`, `tcp://host:port`, `systemd://unit`, `systemd-user://unit`, or `launchd://label`.
public struct HealthCheck: Codable, Hashable, Sendable {
    public var name: String
    public var url: String

    public init(name: String, url: String) {
        self.name = name
        self.url = url
    }

    public static func parseList(_ text: String) -> [HealthCheck] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, !parts[1].isEmpty {
                return HealthCheck(name: parts[0].isEmpty ? parts[1] : parts[0], url: parts[1])
            }
            let u = line.trimmingCharacters(in: .whitespaces)
            return u.isEmpty ? nil : HealthCheck(name: u, url: u)
        }
    }
}

/// Persists configured hosts inside Application Support (with optional custom URL for tests).
public struct HostsFile: Codable, Equatable, Sendable {
    public var hosts: [HostConfig]
    public var selected: String?

    public init(hosts: [HostConfig] = [], selected: String? = nil) {
        self.hosts = hosts
        self.selected = selected
    }

    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Hostdeck", isDirectory: true).appendingPathComponent("hosts.json")
    }

    public static func load(from url: URL = defaultURL) -> HostsFile {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(HostsFile.self, from: data)
        else { return HostsFile() }
        return decoded
    }

    public func save(to url: URL = defaultURL) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

/// Parses and validates an iOS SSH target (`user@host`, `user@host:port`, `user@[::1]:2222`, or `demo-*`).
public struct ParsedTarget: Equatable, Sendable {
    public let user: String
    public let host: String
    public let port: UInt16

    public init(user: String, host: String, port: UInt16 = 22) {
        self.user = user
        self.host = host
        self.port = port
    }

    public var hostPort: String {
        if host.contains(":") {
            return "[\(host)]:\(port)"
        }
        return "\(host):\(port)"
    }

    public var displayTarget: String {
        if port == 22 {
            return host.contains(":") ? "\(user)@[\(host)]" : "\(user)@\(host)"
        }
        return "\(user)@\(hostPort)"
    }

    public static func isDemo(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("demo-") && t.count > 5
    }

    public static func isValid(_ raw: String) -> Bool {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return isDemo(t) || problem(t) == nil
    }

    /// Returns a human-readable validation message if invalid, or `nil` when valid.
    public static func problem(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "Enter an SSH target like user@192.168.1.20." }
        if isDemo(t) { return nil }
        guard parse(t) != nil else {
            if !t.contains("@") {
                return "Include the SSH username, for example user@192.168.1.20 or user@host:2222."
            }
            return "\"\(t)\" is not a valid user@host or user@host:port target."
        }
        return nil
    }

    public static func parse(_ raw: String) -> ParsedTarget? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !isDemo(t) else { return nil }
        guard !t.contains(where: { $0.isWhitespace }) else { return nil }
        guard let atIdx = t.firstIndex(of: "@") else { return nil }

        let user = String(t[..<atIdx])
        let rest = String(t[t.index(after: atIdx)...])
        guard isValidUsername(user), !rest.isEmpty else { return nil }

        // Bracketed IPv6: [fe80::1] or [2001:db8::1]:2222
        if rest.hasPrefix("[") {
            guard let closeIdx = rest.firstIndex(of: "]") else { return nil }
            let ipv6 = String(rest[rest.index(after: rest.startIndex)..<closeIdx])
            guard !ipv6.isEmpty, isValidIPv6(ipv6) else { return nil }
            let afterBracket = String(rest[rest.index(after: closeIdx)...])
            if afterBracket.isEmpty {
                return ParsedTarget(user: user, host: ipv6, port: 22)
            }
            guard afterBracket.hasPrefix(":") else { return nil }
            let portStr = String(afterBracket.dropFirst())
            guard let p = UInt16(portStr), p >= 1 else { return nil }
            return ParsedTarget(user: user, host: ipv6, port: p)
        }

        // Standard host or host:port (reject unbracketed multi-colon IPv6)
        let colonParts = rest.split(separator: ":", omittingEmptySubsequences: false)
        if colonParts.count == 1 {
            let host = String(colonParts[0])
            guard isValidHostname(host) else { return nil }
            return ParsedTarget(user: user, host: host, port: 22)
        } else if colonParts.count == 2 {
            let host = String(colonParts[0])
            let portStr = String(colonParts[1])
            guard isValidHostname(host), let p = UInt16(portStr), p >= 1 else { return nil }
            return ParsedTarget(user: user, host: host, port: p)
        }
        return nil
    }

    private static func isValidUsername(_ u: String) -> Bool {
        guard !u.isEmpty, !u.hasPrefix("-") else { return false }
        return u.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil
    }

    private static func isValidHostname(_ h: String) -> Bool {
        guard !h.isEmpty, !h.hasPrefix("-"), !h.hasPrefix("."), !h.hasSuffix(".") else { return false }
        return h.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil
    }

    private static func isValidIPv6(_ h: String) -> Bool {
        h.contains(":") && h.range(of: #"^[0-9A-Fa-f:.%]+$"#, options: .regularExpression) != nil
    }
}
