import Foundation

// MARK: - App Navigation

public enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case control = "Control"
    case serverCheck = "Health"
    case packets = "Network"
    case usb = "USB"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .control: return "slider.horizontal.3"
        case .serverCheck: return "heart.text.square"
        case .packets: return "network"
        case .usb: return "cable.connector"
        }
    }
}

// MARK: - Formatting Helpers

public func formatDuration(_ seconds: Int) -> String {
    if seconds <= 0 { return "0s" }
    let d = seconds / 86400
    let h = (seconds % 86400) / 3600
    let m = (seconds % 3600) / 60
    let s = seconds % 60
    if d > 0 { return "\(d)d \(h)h \(m)m" }
    if h > 0 { return "\(h)h \(m)m \(s)s" }
    if m > 0 { return "\(m)m \(s)s" }
    return "\(s)s"
}

public func formatTime(_ ts: Double?) -> String {
    guard let ts, ts > 0 else { return "—" }
    let d = Date(timeIntervalSince1970: ts)
    let df = DateFormatter()
    df.dateFormat = Calendar.current.isDateInToday(d) ? "hh:mm:ss a" : "MMM d, hh:mm a"
    return df.string(from: d)
}

public func formatShortTime(_ ts: Double?) -> String {
    guard let ts, ts > 0 else { return "—" }
    let d = Date(timeIntervalSince1970: ts)
    let df = DateFormatter()
    df.dateFormat = "hh:mm a"
    return df.string(from: d)
}

public func formatSpeed(_ bytesPerSec: Double) -> String {
    if bytesPerSec >= 1_048_576 {
        return String(format: "%.1f MB/s", bytesPerSec / 1_048_576)
    } else if bytesPerSec >= 1024 {
        return String(format: "%.0f KB/s", bytesPerSec / 1024)
    }
    return String(format: "%.0f B/s", bytesPerSec)
}

public func formatMbps(_ bytesPerSec: Double) -> String {
    let mbps = (bytesPerSec * 8) / 1_000_000
    if mbps >= 100 { return String(format: "%.0f Mbps", mbps) }
    if mbps >= 1 { return String(format: "%.1f Mbps", mbps) }
    return String(format: "%.0f Kbps", (bytesPerSec * 8) / 1000)
}

public func formatBytes(_ bytes: Double) -> String {
    if bytes >= 1_073_741_824 {
        return String(format: "%.2f GB", bytes / 1_073_741_824)
    } else if bytes >= 1_048_576 {
        return String(format: "%.1f MB", bytes / 1_048_576)
    } else if bytes >= 1024 {
        return String(format: "%.0f KB", bytes / 1024)
    }
    return String(format: "%.0f B", bytes)
}

public func formatCount(_ n: Int64) -> String {
    if n >= 1_000_000_000 { return String(format: "%.2fB", Double(n) / 1e9) }
    if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1e6) }
    if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1e3) }
    return "\(n)"
}

public func gb(_ bytes: Double) -> String {
    String(format: bytes >= 100 * 1_073_741_824 ? "%.0f GB" : "%.1f GB", bytes / 1_073_741_824)
}

public func pct(_ f: Double?) -> String {
    f.map { "\(Int(($0 * 100).rounded()))%" } ?? "…"
}

public func deg(_ t: Double?) -> String {
    t.map { "\(Int($0.rounded()))°C" } ?? "…"
}

public func uptimeText(_ s: Int) -> String {
    let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
    if d > 0 { return "\(d)d \(h)h" }
    if h > 0 { return "\(h)h \(m)m" }
    return "\(m)m"
}

public func osIcon(_ os: String) -> String {
    switch os {
    case "macos": return "laptopcomputer"
    case "linux": return "server.rack"
    default: return "desktopcomputer"
    }
}

// MARK: - PC-Side Telemetry Daemon Dump

public struct MonitorDump: Codable, Equatable, Sendable {
    public var daemonRunning: Bool
    public var startedAt: Double?
    public var updatedAt: Double?
    public var primaryIface: String
    public var thermal: ThermalBundle
    public var net: NetBundle
    public var history: [HistoryPoint]
    public var wifi: WifiSummary?
    public var battery: BatterySummary?

    enum CodingKeys: String, CodingKey {
        case daemonRunning = "daemon_running"
        case startedAt = "started_at"
        case updatedAt = "updated_at"
        case primaryIface = "primary_iface"
        case thermal, net, history, wifi, battery
    }

    public init(
        daemonRunning: Bool,
        startedAt: Double?,
        updatedAt: Double?,
        primaryIface: String,
        thermal: ThermalBundle,
        net: NetBundle,
        history: [HistoryPoint],
        wifi: WifiSummary? = nil,
        battery: BatterySummary? = nil
    ) {
        self.daemonRunning = daemonRunning
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.primaryIface = primaryIface
        self.thermal = thermal
        self.net = net
        self.history = history
        self.wifi = wifi
        self.battery = battery
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        daemonRunning = try c.decodeIfPresent(Bool.self, forKey: .daemonRunning) ?? false
        startedAt = try c.decodeIfPresent(Double.self, forKey: .startedAt)
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt)
        primaryIface = try c.decodeIfPresent(String.self, forKey: .primaryIface) ?? ""
        thermal = try c.decodeIfPresent(ThermalBundle.self, forKey: .thermal) ?? ThermalBundle(cpu: .empty, gpu: .empty)
        net = try c.decodeIfPresent(NetBundle.self, forKey: .net) ?? NetBundle(primary: .empty, tailscale: .empty)
        history = try c.decodeIfPresent([HistoryPoint].self, forKey: .history) ?? []
        wifi = try c.decodeIfPresent(WifiSummary.self, forKey: .wifi)
        battery = try c.decodeIfPresent(BatterySummary.self, forKey: .battery)
    }

    public static let empty = MonitorDump(
        daemonRunning: false,
        startedAt: nil,
        updatedAt: nil,
        primaryIface: "",
        thermal: ThermalBundle(cpu: .empty, gpu: .empty),
        net: NetBundle(primary: .empty, tailscale: .empty),
        history: []
    )
}

public struct ThermalBundle: Codable, Equatable, Sendable {
    public var cpu: ThermalSummary
    public var gpu: ThermalSummary

    public init(cpu: ThermalSummary, gpu: ThermalSummary) {
        self.cpu = cpu
        self.gpu = gpu
    }
}

public struct ThermalSummary: Codable, Equatable, Sendable {
    public var currentTemp: Double?
    public var peak24h: Double?
    public var peak24hTs: Double?
    public var currentStreakSec: Int
    public var maxStreak24hSec: Int
    public var maxStreakStart: Double?
    public var maxStreakEnd: Double?
    public var totalOver9024hSec: Int
    public var episodesCount: Int
    public var episodes: [ThermalEpisode]

    enum CodingKeys: String, CodingKey {
        case currentTemp = "current_temp"
        case peak24h = "peak_24h"
        case peak24hTs = "peak_24h_ts"
        case currentStreakSec = "current_streak_sec"
        case maxStreak24hSec = "max_streak_24h_sec"
        case maxStreakStart = "max_streak_start"
        case maxStreakEnd = "max_streak_end"
        case totalOver9024hSec = "total_over90_24h_sec"
        case episodesCount = "episodes_count"
        case episodes
    }

    public static let empty = ThermalSummary(
        currentTemp: nil, peak24h: nil, peak24hTs: nil,
        currentStreakSec: 0, maxStreak24hSec: 0, maxStreakStart: nil, maxStreakEnd: nil,
        totalOver9024hSec: 0, episodesCount: 0, episodes: []
    )
}

public struct ThermalEpisode: Codable, Identifiable, Equatable, Sendable {
    public var startTs: Double
    public var endTs: Double
    public var durationSec: Int
    public var peakTemp: Double
    public var culprit: String
    public var active: Bool?

    public var id: String { "\(startTs)-\(endTs)" }

    enum CodingKeys: String, CodingKey {
        case startTs = "start_ts"
        case endTs = "end_ts"
        case durationSec = "duration_sec"
        case peakTemp = "peak_temp"
        case culprit, active
    }
}

public struct NetBundle: Codable, Equatable, Sendable {
    public var primary: NetIfaceSummary
    public var tailscale: NetIfaceSummary

    public init(primary: NetIfaceSummary, tailscale: NetIfaceSummary) {
        self.primary = primary
        self.tailscale = tailscale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        primary = try c.decodeIfPresent(NetIfaceSummary.self, forKey: .primary) ?? .empty
        tailscale = try c.decodeIfPresent(NetIfaceSummary.self, forKey: .tailscale) ?? .empty
    }
}

public struct NetIfaceSummary: Codable, Equatable, Sendable {
    public var iface: String
    public var rxBps: Double
    public var txBps: Double
    public var rxPps: Double
    public var txPps: Double
    public var rx24hBytes: Double
    public var tx24hBytes: Double
    public var bootRxBytes: Double
    public var bootTxBytes: Double
    public var peakRxBps: Double
    public var peakRxTs: Double?
    public var peakTxBps: Double
    public var peakTxTs: Double?

    enum CodingKeys: String, CodingKey {
        case iface
        case rxBps = "rx_bps"
        case txBps = "tx_bps"
        case rxPps = "rx_pps"
        case txPps = "tx_pps"
        case rx24hBytes = "rx_24h_bytes"
        case tx24hBytes = "tx_24h_bytes"
        case bootRxBytes = "boot_rx_bytes"
        case bootTxBytes = "boot_tx_bytes"
        case peakRxBps = "peak_rx_bps"
        case peakRxTs = "peak_rx_ts"
        case peakTxBps = "peak_tx_bps"
        case peakTxTs = "peak_tx_ts"
    }

    public static let empty = NetIfaceSummary(
        iface: "", rxBps: 0, txBps: 0, rxPps: 0, txPps: 0,
        rx24hBytes: 0, tx24hBytes: 0, bootRxBytes: 0, bootTxBytes: 0,
        peakRxBps: 0, peakRxTs: nil, peakTxBps: 0, peakTxTs: nil
    )
}

public struct HistoryPoint: Codable, Identifiable, Equatable, Sendable {
    public var ts: Double
    public var rxBps: Double
    public var txBps: Double
    public var rxB: Double
    public var txB: Double
    /// Hottest reading in the span.
    public var cpuT: Double?
    public var gpuT: Double?
    /// Average over the span; nil from monitors (or minutes) older than averages.
    public var cpuAvg: Double?
    public var gpuAvg: Double?
    public var tsStart: Double?
    public var wifiDbm: Double?
    public var wifiMinDbm: Double?
    public var inetOk: Int?
    public var inetFail: Int?
    public var linkDown: Bool?
    public var bat: Int?
    public var ac: Bool?
    public var chg: Bool?
    public var batW: Double?

    public var id: Double { ts }
    public var date: Date { Date(timeIntervalSince1970: ts) }
    public var startDate: Date { Date(timeIntervalSince1970: tsStart ?? ts) }
    public var endDate: Date { Date(timeIntervalSince1970: ts + 60) }

    enum CodingKeys: String, CodingKey {
        case ts
        case rxBps = "rx_bps"
        case txBps = "tx_bps"
        case rxB = "rx_b"
        case txB = "tx_b"
        case cpuT = "cpu_t"
        case gpuT = "gpu_t"
        case cpuAvg = "cpu_avg"
        case gpuAvg = "gpu_avg"
        case tsStart = "ts_start"
        case wifiDbm = "wifi_dbm"
        case wifiMinDbm = "wifi_min_dbm"
        case inetOk = "inet_ok"
        case inetFail = "inet_fail"
        case linkDown = "link_down"
        case bat, ac, chg
        case batW = "bat_w"
    }
}

// MARK: - Wi-Fi, Internet and Battery History

public struct WifiOutage: Codable, Identifiable, Equatable, Sendable {
    public var startTs: Double
    public var endTs: Double
    public var durationSec: Int
    public var kind: String
    public var ssid: String
    public var active: Bool?

    public var id: Double { startTs }
    public var startDate: Date { Date(timeIntervalSince1970: startTs) }
    public var endDate: Date { Date(timeIntervalSince1970: endTs) }

    enum CodingKeys: String, CodingKey {
        case startTs = "start_ts"
        case endTs = "end_ts"
        case durationSec = "duration_sec"
        case kind, ssid, active
    }
}

public struct WifiSummary: Codable, Equatable, Sendable {
    public var iface: String
    public var ssid: String
    public var signalDbm: Double?
    public var linkUp: Bool
    public var internetUp: Bool?
    public var lastCheckTs: Double?
    public var lastOkTs: Double?
    public var recordingSince: Double?
    public var worstSignal24h: Double?
    public var checksOk24h: Int
    public var checksFail24h: Int
    public var outageCount24h: Int
    public var downtime24hSec: Int
    public var longestOutageSec: Int
    public var outages: [WifiOutage]

    enum CodingKeys: String, CodingKey {
        case iface, ssid, outages
        case signalDbm = "signal_dbm"
        case linkUp = "link_up"
        case internetUp = "internet_up"
        case lastCheckTs = "last_check_ts"
        case lastOkTs = "last_ok_ts"
        case recordingSince = "recording_since"
        case worstSignal24h = "worst_signal_24h"
        case checksOk24h = "checks_ok_24h"
        case checksFail24h = "checks_fail_24h"
        case outageCount24h = "outage_count_24h"
        case downtime24hSec = "downtime_24h_sec"
        case longestOutageSec = "longest_outage_sec"
    }
}

public struct BatterySummary: Codable, Equatable, Sendable {
    public var percent: Int
    public var status: String
    public var ac: Bool
    public var charging: Bool
    public var powerW: Double?
    public var healthPct: Double?
    public var cycles: Int?
    public var recordingSince: Double?
    public var min24h: Int?
    public var min24hTs: Double?
    public var max24h: Int?
    public var onBattery24hSec: Int

    enum CodingKeys: String, CodingKey {
        case percent, status, ac, charging, cycles
        case powerW = "power_w"
        case healthPct = "health_pct"
        case recordingSince = "recording_since"
        case min24h = "min_24h"
        case min24hTs = "min_24h_ts"
        case max24h = "max_24h"
        case onBattery24hSec = "on_battery_24h_sec"
    }
}

// MARK: - Server Check Models

public struct ServerCheckData: Codable, Equatable, Sendable {
    public var monitor: MonitorDump
    public var services: [ServiceHealth]
    public var activeSessions: [LoginSession]
    public var loginHistory: [LoginSession]
    public var failedLogins24h: Int
    public var gpuProcs: [GPUServiceProc]
    public var cpuProcs: [CPUServiceProc]
    public var dockerStats: [DockerStat]
    public var failedUnits: [String]
    public var rebootRequired: Bool
    public var checkedAt: Double

    enum CodingKeys: String, CodingKey {
        case monitor, services
        case activeSessions = "active_sessions"
        case loginHistory = "login_history"
        case failedLogins24h = "failed_logins_24h"
        case gpuProcs = "gpu_procs"
        case cpuProcs = "cpu_procs"
        case dockerStats = "docker_stats"
        case failedUnits = "failed_units"
        case rebootRequired = "reboot_required"
        case checkedAt = "checked_at"
    }
}

public struct ServiceHealth: Codable, Identifiable, Equatable, Sendable {
    public var name: String
    public var kind: String
    public var port: Int?
    public var up: Bool
    public var latencyMs: Double?
    public var detail: String

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name, kind, port, up
        case latencyMs = "latency_ms"
        case detail
    }
}

public struct LoginSession: Codable, Identifiable, Equatable, Sendable {
    public var user: String
    public var kind: String
    public var sourceIp: String
    public var deviceName: String
    public var startTs: Double?
    public var endTs: Double?
    public var durationSec: Int?
    public var active: Bool
    public var detail: String

    public var id: String { "\(user)-\(kind)-\(sourceIp)-\(startTs ?? 0)-\(active)" }

    enum CodingKeys: String, CodingKey {
        case user, kind
        case sourceIp = "source_ip"
        case deviceName = "device_name"
        case startTs = "start_ts"
        case endTs = "end_ts"
        case durationSec = "duration_sec"
        case active, detail
    }
}

public struct GPUServiceProc: Codable, Identifiable, Equatable, Sendable {
    public var pid: Int
    public var name: String
    public var service: String
    public var procType: String
    public var vramMB: Double
    public var smPct: Double?
    public var memPct: Double?

    public var id: String { "\(pid)-\(procType)" }

    enum CodingKeys: String, CodingKey {
        case pid, name, service
        case procType = "proc_type"
        case vramMB = "vram_mb"
        case smPct = "sm_pct"
        case memPct = "mem_pct"
    }
}

public struct CPUServiceProc: Codable, Identifiable, Equatable, Sendable {
    public var pid: Int
    public var name: String
    public var service: String
    public var cpuPct: Double
    public var memPct: Double

    public var id: Int { pid }

    enum CodingKeys: String, CodingKey {
        case pid, name, service
        case cpuPct = "cpu_pct"
        case memPct = "mem_pct"
    }
}

public struct DockerStat: Codable, Identifiable, Equatable, Sendable {
    public var name: String
    public var cpuPct: String
    public var memUsage: String
    public var netIO: String

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case cpuPct = "cpu_pct"
        case memUsage = "mem_usage"
        case netIO = "net_io"
    }
}

// MARK: - Network / Packets Analyser Models

public struct PacketAnalyserData: Codable, Equatable, Sendable {
    public var monitor: MonitorDump
    public var snmp: PacketStats
    public var interfaces: [InterfaceCounter]
    public var connections: [NetConnection]
    public var tcpdumpAvailable: Bool
    public var capturedAt: Double

    enum CodingKeys: String, CodingKey {
        case monitor, snmp, interfaces, connections
        case tcpdumpAvailable = "tcpdump_available"
        case capturedAt = "captured_at"
    }
}

public struct PacketStats: Codable, Equatable, Sendable {
    public var ipIn: Int64
    public var ipOut: Int64
    public var ipDrop: Int64
    public var ipErr: Int64
    public var tcpIn: Int64
    public var tcpOut: Int64
    public var tcpRetrans: Int64
    public var tcpCurrEstab: Int64
    public var tcpInErr: Int64
    public var tcpOutRst: Int64
    public var udpIn: Int64
    public var udpOut: Int64
    public var udpErr: Int64
    public var icmpIn: Int64
    public var icmpOut: Int64

    enum CodingKeys: String, CodingKey {
        case ipIn = "ip_in"
        case ipOut = "ip_out"
        case ipDrop = "ip_drop"
        case ipErr = "ip_err"
        case tcpIn = "tcp_in"
        case tcpOut = "tcp_out"
        case tcpRetrans = "tcp_retrans"
        case tcpCurrEstab = "tcp_curr_estab"
        case tcpInErr = "tcp_in_err"
        case tcpOutRst = "tcp_out_rst"
        case udpIn = "udp_in"
        case udpOut = "udp_out"
        case udpErr = "udp_err"
        case icmpIn = "icmp_in"
        case icmpOut = "icmp_out"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ipIn = try c.decodeIfPresent(Int64.self, forKey: .ipIn) ?? 0
        ipOut = try c.decodeIfPresent(Int64.self, forKey: .ipOut) ?? 0
        ipDrop = try c.decodeIfPresent(Int64.self, forKey: .ipDrop) ?? 0
        ipErr = try c.decodeIfPresent(Int64.self, forKey: .ipErr) ?? 0
        tcpIn = try c.decodeIfPresent(Int64.self, forKey: .tcpIn) ?? 0
        tcpOut = try c.decodeIfPresent(Int64.self, forKey: .tcpOut) ?? 0
        tcpRetrans = try c.decodeIfPresent(Int64.self, forKey: .tcpRetrans) ?? 0
        tcpCurrEstab = try c.decodeIfPresent(Int64.self, forKey: .tcpCurrEstab) ?? 0
        tcpInErr = try c.decodeIfPresent(Int64.self, forKey: .tcpInErr) ?? 0
        tcpOutRst = try c.decodeIfPresent(Int64.self, forKey: .tcpOutRst) ?? 0
        udpIn = try c.decodeIfPresent(Int64.self, forKey: .udpIn) ?? 0
        udpOut = try c.decodeIfPresent(Int64.self, forKey: .udpOut) ?? 0
        udpErr = try c.decodeIfPresent(Int64.self, forKey: .udpErr) ?? 0
        icmpIn = try c.decodeIfPresent(Int64.self, forKey: .icmpIn) ?? 0
        icmpOut = try c.decodeIfPresent(Int64.self, forKey: .icmpOut) ?? 0
    }

    public var retransPct: Double {
        tcpOut > 0 ? (Double(tcpRetrans) / Double(tcpOut)) * 100.0 : 0
    }
}

public struct InterfaceCounter: Codable, Identifiable, Equatable, Sendable {
    public var name: String
    public var rxBytes: Double
    public var txBytes: Double
    public var rxPackets: Int64
    public var txPackets: Int64
    public var rxErrors: Int64
    public var txErrors: Int64
    public var rxDrops: Int64
    public var txDrops: Int64

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case rxBytes = "rx_bytes"
        case txBytes = "tx_bytes"
        case rxPackets = "rx_packets"
        case txPackets = "tx_packets"
        case rxErrors = "rx_errors"
        case txErrors = "tx_errors"
        case rxDrops = "rx_drops"
        case txDrops = "tx_drops"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        rxBytes = try c.decodeIfPresent(Double.self, forKey: .rxBytes) ?? 0
        txBytes = try c.decodeIfPresent(Double.self, forKey: .txBytes) ?? 0
        rxPackets = try c.decodeIfPresent(Int64.self, forKey: .rxPackets) ?? 0
        txPackets = try c.decodeIfPresent(Int64.self, forKey: .txPackets) ?? 0
        rxErrors = try c.decodeIfPresent(Int64.self, forKey: .rxErrors) ?? 0
        txErrors = try c.decodeIfPresent(Int64.self, forKey: .txErrors) ?? 0
        rxDrops = try c.decodeIfPresent(Int64.self, forKey: .rxDrops) ?? 0
        txDrops = try c.decodeIfPresent(Int64.self, forKey: .txDrops) ?? 0
    }
}

public struct NetConnection: Codable, Identifiable, Equatable, Sendable {
    public var proto: String
    public var state: String
    public var localAddr: String
    public var localPort: String
    public var remoteAddr: String
    public var remotePort: String
    public var peerName: String
    public var process: String
    public var rttMs: Double?
    public var bytesSent: Double?
    public var bytesRecv: Double?
    public var retrans: Int?

    public var id: String { "\(proto)-\(state)-\(localAddr):\(localPort)-\(remoteAddr):\(remotePort)-\(process)" }

    enum CodingKeys: String, CodingKey {
        case proto, state
        case localAddr = "local_addr"
        case localPort = "local_port"
        case remoteAddr = "remote_addr"
        case remotePort = "remote_port"
        case peerName = "peer_name"
        case process
        case rttMs = "rtt_ms"
        case bytesSent = "bytes_sent"
        case bytesRecv = "bytes_recv"
        case retrans
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        proto = (try c.decodeIfPresent(String.self, forKey: .proto) ?? "TCP").uppercased()
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
        localAddr = try c.decodeIfPresent(String.self, forKey: .localAddr) ?? ""
        if let s = try? c.decode(String.self, forKey: .localPort) {
            localPort = s
        } else if let n = try? c.decode(Int.self, forKey: .localPort) {
            localPort = String(n)
        } else {
            localPort = ""
        }
        remoteAddr = try c.decodeIfPresent(String.self, forKey: .remoteAddr) ?? ""
        if let s = try? c.decode(String.self, forKey: .remotePort) {
            remotePort = s
        } else if let n = try? c.decode(Int.self, forKey: .remotePort) {
            remotePort = String(n)
        } else {
            remotePort = ""
        }
        peerName = try c.decodeIfPresent(String.self, forKey: .peerName) ?? ""
        process = try c.decodeIfPresent(String.self, forKey: .process) ?? ""
        rttMs = try c.decodeIfPresent(Double.self, forKey: .rttMs)
        bytesSent = try c.decodeIfPresent(Double.self, forKey: .bytesSent)
        bytesRecv = try c.decodeIfPresent(Double.self, forKey: .bytesRecv)
        retrans = try c.decodeIfPresent(Int.self, forKey: .retrans)
    }
}

public struct CapturedPacket: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let time: String
    public let proto: String
    public let src: String
    public let dst: String
    public let info: String

    public init(time: String, proto: String, src: String, dst: String, info: String) {
        self.time = time
        self.proto = proto
        self.src = src
        self.dst = dst
        self.info = info
    }
}

// MARK: - USB Monitor Models

public struct USBData: Codable, Equatable, Sendable {
    public var connected: [USBDevice]
    public var events24h: [USBEvent]
    public var checkedAt: Double

    enum CodingKeys: String, CodingKey {
        case connected
        case events24h = "events_24h"
        case checkedAt = "checked_at"
    }
}

public struct USBDevice: Codable, Identifiable, Equatable, Sendable {
    public var bus: String
    public var devNum: String
    public var vendorId: String
    public var productId: String
    public var name: String
    public var manufacturer: String
    public var product: String
    public var serial: String
    public var speed: String
    public var deviceClass: String
    public var isHub: Bool
    public var portPath: String

    public var id: String { "\(bus)-\(devNum)-\(vendorId):\(productId)-\(portPath)" }

    enum CodingKeys: String, CodingKey {
        case bus
        case devNum = "dev_num"
        case vendorId = "vendor_id"
        case productId = "product_id"
        case name, manufacturer, product, serial, speed
        case deviceClass = "device_class"
        case isHub = "is_hub"
        case portPath = "port_path"
    }
}

public struct USBEvent: Codable, Identifiable, Equatable, Sendable {
    public var timestamp: Double
    public var action: String
    public var port: String
    public var vendorId: String
    public var productId: String
    public var name: String
    public var manufacturer: String
    public var serial: String

    public var id: String { "\(timestamp)-\(action)-\(port)-\(vendorId):\(productId)" }

    enum CodingKeys: String, CodingKey {
        case timestamp, action, port
        case vendorId = "vendor_id"
        case productId = "product_id"
        case name, manufacturer, serial
    }
}
