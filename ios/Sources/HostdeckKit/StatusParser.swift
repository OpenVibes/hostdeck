import Foundation

/// Result of running a remote command over SSH or against a demo host.
public struct SSHResult: Equatable, Sendable {
    public let out: String
    public let err: String
    public let code: Int32
    public var ok: Bool { code == 0 }

    public init(out: String, err: String, code: Int32) {
        self.out = out
        self.err = err
        self.code = code
    }
}

/// Single-quotes a value for the remote POSIX shell.
public func shq(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Builds the scripts sent to a host from the embedded `AgentFiles`.
public enum AgentScript {
    public static func env(_ host: HostConfig) -> String {
        var s = "export HOSTDECK_SERVICES=\(shq(host.services.joined(separator: " ")))\n"
        if let data = try? JSONEncoder().encode(host.checks), let json = String(data: data, encoding: .utf8) {
            s += "export HOSTDECK_CHECKS=\(shq(json))\n"
        }
        return s
    }

    /// `hd <command> <args…>` on the host's control agent.
    public static func control(_ host: HostConfig, os: String, _ command: [String]) -> String {
        env(host) + (AgentFiles.files["\(os)/control.sh"] ?? "") + "\nhd " + command.map(shq).joined(separator: " ") + "\n"
    }

    /// A monitoring view: `health`, `network`, or `usb`. Returns `nil` when unavailable on that OS.
    public static func monitor(_ host: HostConfig, os: String, _ name: String) -> String? {
        if let py = AgentFiles.files["\(os)/\(name).py"] {
            return env(host) + "python3 - <<'HOSTDECK_EOF'\n" + py + "\nHOSTDECK_EOF\n"
        }
        if let js = AgentFiles.files["\(os)/\(name).js"] {
            return env(host) + "osascript -l JavaScript - <<'HOSTDECK_EOF'\n" + js + "\nHOSTDECK_EOF\n"
        }
        return nil
    }

    public static let detect = "uname -s\n"
}

public struct Container: Identifiable, Equatable, Sendable {
    public let name: String
    public let state: String
    public let status: String
    public var id: String { name }
    public var running: Bool { state == "running" }

    public init(name: String, state: String, status: String) {
        self.name = name
        self.state = state
        self.status = status
    }
}

public struct ServiceItem: Identifiable, Equatable, Sendable {
    public let spec: String      // "user:name" or "system:name"
    public let state: String
    public var id: String { spec }
    public var name: String { spec.split(separator: ":", maxSplits: 1).last.map(String.init) ?? spec }
    public var isUser: Bool { !spec.hasPrefix("system:") }
    public var active: Bool { state == "active" }

    public init(spec: String, state: String) {
        self.spec = spec
        self.state = state
    }
}

public struct Proc: Identifiable, Equatable, Sendable {
    public let cpu: Double
    public let mem: Double
    public let name: String
    public var id: String { "\(name)-\(cpu)-\(mem)" }

    public init(cpu: Double, mem: Double, name: String) {
        self.cpu = cpu
        self.mem = mem
        self.name = name
    }
}

/// What a host reported in its last `hd status`.
public struct HostStatus: Equatable, Sendable {
    public var os = ""
    public var host = ""
    public var distro = "", kernel = "", arch = "", desktop = ""
    public var uptime = 0
    public var cpuPct: Double?
    public var load = ""
    public var ncpu = 0
    public var memTotalKB = 0.0, memAvailKB = 0.0
    public var swapTotalKB = 0.0, swapFreeKB = 0.0
    public var diskSize = 0.0, diskUsed = 0.0, diskAvail = 0.0
    public var gpuName = ""
    public var gpuUtil: Double?
    public var vramUsedMB = 0.0, vramTotalMB = 0.0
    public var gpuTemp: Double?
    public var gpuPower: Double?
    public var cpuTemp: Double?
    public var nvmeTemp: Double?
    public var fans: [Int] = []
    public var batPct: Int?
    public var batStatus = ""
    public var volume: Double?
    public var muted = false
    public var brightPct: Double?
    public var locked = false
    public var seat = ""
    public var loggedIn: Bool { seat == "user" }
    public var profile = ""
    public var awake = false
    public var night = false
    public var dnd = false
    public var ip = "", vpn = "", wifiSSID = "", wifiSignal = ""
    public var netRxBps = 0.0, netTxBps = 0.0
    public var player = "", playStatus = "", title = "", artist = ""
    public var containers: [Container] = []
    public var services: [ServiceItem] = []
    public var procs: [Proc] = []
    public var browsers: [String] = []
    public var caps: Set<String> = []

    public init() {}

    public func can(_ c: String) -> Bool { caps.contains(c) }
}

public enum HostStatusParser {
    public static func parse(
        _ text: String,
        previousStatus: HostStatus = HostStatus(),
        prevCPU: inout (total: Double, idle: Double)?,
        prevNet: inout (rx: Double, tx: Double, at: Date)?,
        now: Date = Date()
    ) -> HostStatus {
        var n = HostStatus()
        func nums(_ v: String) -> [Double] { v.split(separator: " ").compactMap { Double($0) } }

        for line in text.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq])
            let v = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            switch key {
            case "os": n.os = v
            case "host": n.host = v
            case "distro": n.distro = v
            case "kernel": n.kernel = v
            case "arch": n.arch = v
            case "desktop": n.desktop = v
            case "uptime": n.uptime = Int(v) ?? 0
            case "cpu":
                let p = nums(v)
                if p.count == 2 {
                    if let prev = prevCPU, p[0] > prev.total {
                        n.cpuPct = max(0, min(1, 1 - (p[1] - prev.idle) / (p[0] - prev.total)))
                    } else {
                        n.cpuPct = previousStatus.cpuPct
                    }
                    prevCPU = (p[0], p[1])
                }
            case "cpupct": n.cpuPct = Double(v)
            case "load": n.load = v
            case "ncpu": n.ncpu = Int(v) ?? 0
            case "mem":
                let p = nums(v)
                if p.count == 2 { n.memTotalKB = p[0]; n.memAvailKB = p[1] }
            case "swap":
                let p = nums(v)
                if p.count == 2 { n.swapTotalKB = p[0]; n.swapFreeKB = p[1] }
            case "disk":
                let p = nums(v)
                if p.count == 3 { n.diskSize = p[0]; n.diskUsed = p[1]; n.diskAvail = p[2] }
            case "gpu":
                let p = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                if p.count >= 6 {
                    n.gpuName = p[0].replacingOccurrences(of: "NVIDIA GeForce ", with: "")
                    n.gpuUtil = Double(p[1]).map { $0 / 100 }
                    n.vramUsedMB = Double(p[2]) ?? 0
                    n.vramTotalMB = Double(p[3]) ?? 0
                    n.gpuTemp = Double(p[4])
                    n.gpuPower = Double(p[5])
                }
            case "cputemp": n.cpuTemp = Double(v).map { $0 / 1000 }
            case "nvmetemp": if let t = Double(v) { n.nvmeTemp = max(n.nvmeTemp ?? 0, t / 1000) }
            case "fan": if let f = Int(v) { n.fans.append(f) }
            case "bat":
                let p = v.split(separator: " ", maxSplits: 1)
                if p.count == 2 { n.batPct = Int(p[0]); n.batStatus = String(p[1]) }
            case "volume": n.volume = Double(v)
            case "muted": n.muted = v == "true"
            case "bright":
                let p = nums(v)
                if p.count == 2, p[1] > 0 { n.brightPct = p[0] / p[1] * 100 }
            case "locked": n.locked = v == "yes"
            case "seat": n.seat = v
            case "profile": n.profile = v
            case "awake": n.awake = v == "true"
            case "night": n.night = v == "true"
            case "dnd": n.dnd = v == "true"
            case "ip": n.ip = v
            case "net":
                let p = nums(v)
                if p.count == 2 {
                    if let prev = prevNet {
                        let dt = max(0.5, now.timeIntervalSince(prev.at))
                        n.netRxBps = max(0, (p[0] - prev.rx) / dt)
                        n.netTxBps = max(0, (p[1] - prev.tx) / dt)
                    }
                    prevNet = (p[0], p[1], now)
                }
            case "vpn": n.vpn = v
            case "wifi":
                let p = v.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                if p.count == 2 { n.wifiSignal = String(p[0]); n.wifiSSID = String(p[1]) }
            case "player": n.player = v.split(separator: ".").first.map(String.init) ?? v
            case "pstatus": n.playStatus = v
            case "title": n.title = v
            case "artist": n.artist = v
            case "docker":
                let p = v.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                if p.count == 3 { n.containers.append(Container(name: p[0], state: p[1], status: p[2])) }
            case "svc":
                let p = v.split(separator: "|", maxSplits: 1).map(String.init)
                if p.count == 2 { n.services.append(ServiceItem(spec: p[0], state: p[1])) }
            case "proc":
                let p = v.split(separator: "|", maxSplits: 2).map(String.init)
                if p.count == 3 { n.procs.append(Proc(cpu: Double(p[0]) ?? 0, mem: Double(p[1]) ?? 0, name: p[2])) }
            case "browser": n.browsers.append(v)
            case "caps": n.caps = Set(v.split(separator: " ").map(String.init))
            default: break
            }
        }
        n.containers.sort { $0.name < $1.name }
        return n
    }
}

public enum LinkResolver {
    /// Turns user input into a URL: an HTTP(S) link or domain is opened directly; anything else searches YouTube.
    public static func resolve(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") {
            return URL(string: t) != nil ? t : nil
        }
        if !t.contains(" "), t.contains("."), URL(string: "https://" + t) != nil {
            return "https://" + t
        }
        var c = URLComponents(string: "https://www.youtube.com/results")
        c?.queryItems = [URLQueryItem(name: "search_query", value: t)]
        return c?.url?.absoluteString
    }

    public static func browserName(_ b: String) -> String {
        switch b {
        case "default": return "the default browser"
        case "brave": return "Brave"
        case "firefox": return "Firefox"
        case "chrome": return "Chrome"
        case "chromium": return "Chromium"
        case "edge": return "Edge"
        case "safari": return "Safari"
        default: return b
        }
    }
}
