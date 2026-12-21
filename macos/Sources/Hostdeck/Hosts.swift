import Foundation

/// One machine Hostdeck controls.
struct HostConfig: Codable, Identifiable, Hashable {
    var id = UUID().uuidString
    /// What the user calls it ("Office PC").
    var name: String
    /// What `ssh` connects to: a Host from ~/.ssh/config, `user@address`, or `local` for this computer.
    var target: String
    /// Services the Control tab shows: systemd units (`user:name`, `system:name`) or launchd labels.
    var services: [String] = []
    /// Extra checks for the Health tab.
    var checks: [HealthCheck] = []
    var storage: StorageSettings?

    init(name: String, target: String, services: [String] = [], checks: [HealthCheck] = []) {
        self.name = name
        self.target = target
        self.services = services
        self.checks = checks
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        storage = try? c.decode(StorageSettings.self, forKey: .storage)
        target = try c.decode(String.self, forKey: .target)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? target
        services = try c.decodeIfPresent([String].self, forKey: .services) ?? []
        checks = try c.decodeIfPresent([HealthCheck].self, forKey: .checks) ?? []
    }

    var isLocal: Bool { target == "local" }
}

/// `url` is http(s)://…, tcp://host:port, systemd://unit, systemd-user://unit or launchd://label.
struct HealthCheck: Codable, Hashable {
    var name: String
    var url: String
}

/// Hosts live in ~/.config/hostdeck/hosts.json, shared with the web client.
/// HOSTDECK_CONFIG points it at another file.
struct HostsFile: Codable {
    var hosts: [HostConfig] = []
    var selected: String?

    static var url: URL {
        if let p = ProcessInfo.processInfo.environment["HOSTDECK_CONFIG"], !p.isEmpty {
            return URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/hostdeck/hosts.json")
    }

    static func load() -> HostsFile {
        guard let data = try? Data(contentsOf: url) else { return HostsFile() }
        return (try? JSONDecoder().decode(HostsFile.self, from: data)) ?? HostsFile()
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: .atomic)
    }
}

enum SSHConfig {
    /// Host aliases from ~/.ssh/config (and files it Includes), without wildcard patterns.
    static func hosts() -> [String] {
        var seen = Set<String>(), out: [String] = []
        func read(_ path: String, depth: Int) {
            guard depth < 4, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
            for raw in text.split(separator: "\n") {
                let parts = raw.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
                guard let key = parts.first?.lowercased() else { continue }
                if key == "include" {
                    for p in parts.dropFirst() {
                        var s = String(p)
                        if s.hasPrefix("~") { s = (s as NSString).expandingTildeInPath }
                        else if !s.hasPrefix("/") { s = NSHomeDirectory() + "/.ssh/" + s }
                        if s.contains("*") {
                            let dir = (s as NSString).deletingLastPathComponent
                            for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
                                read(dir + "/" + f, depth: depth + 1)
                            }
                        } else {
                            read(s, depth: depth + 1)
                        }
                    }
                } else if key == "host" {
                    for p in parts.dropFirst() {
                        let h = String(p)
                        if h.contains("*") || h.contains("?") || h.hasPrefix("!") || seen.contains(h) { continue }
                        seen.insert(h)
                        out.append(h)
                    }
                }
            }
        }
        read(NSHomeDirectory() + "/.ssh/config", depth: 0)
        return out
    }
}
