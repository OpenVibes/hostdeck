import Foundation

// MARK: - App Navigation

enum AppTab: String, CaseIterable, Identifiable {
    case control = "Control"
    case serverCheck = "Health"
    case packets = "Network"
    case usb = "USB"
    case storage = "Storage"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .control: return "slider.horizontal.3"
        case .serverCheck: return "server.rack"
        case .packets: return "network"
        case .storage: return "internaldrive"
        case .usb: return "cable.connector"
        }
    }
}

// MARK: - PC-Side Telemetry Daemon Dump

struct MonitorDump: Codable, Equatable {
    var daemonRunning: Bool
    var startedAt: Double?
    var updatedAt: Double?
    var primaryIface: String
    var thermal: ThermalBundle
    var net: NetBundle
    var history: [HistoryPoint]
    /// Present when the host runs a monitor version that records Wi-Fi and battery.
    var wifi: WifiSummary?
    var battery: BatterySummary?

    enum CodingKeys: String, CodingKey {
        case daemonRunning = "daemon_running"
        case startedAt = "started_at"
        case updatedAt = "updated_at"
        case primaryIface = "primary_iface"
        case thermal, net, history, wifi, battery
    }

    static let empty = MonitorDump(
        daemonRunning: false, startedAt: nil, updatedAt: nil, primaryIface: "",
        thermal: ThermalBundle(cpu: .empty, gpu: .empty),
        net: NetBundle(primary: .empty, tailscale: .empty),
        history: []
    )
}

struct ThermalBundle: Codable, Equatable {
    var cpu: ThermalSummary
    var gpu: ThermalSummary
}

struct ThermalSummary: Codable, Equatable {
    var currentTemp: Double?
    var peak24h: Double?
    var peak24hTs: Double?
    var currentStreakSec: Int
    var maxStreak24hSec: Int
    var maxStreakStart: Double?
    var maxStreakEnd: Double?
    var totalOver9024hSec: Int
    var episodesCount: Int
    var episodes: [ThermalEpisode]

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

    static let empty = ThermalSummary(
        currentTemp: nil, peak24h: nil, peak24hTs: nil,
        currentStreakSec: 0, maxStreak24hSec: 0, maxStreakStart: nil, maxStreakEnd: nil,
        totalOver9024hSec: 0, episodesCount: 0, episodes: []
    )
}

struct ThermalEpisode: Codable, Identifiable, Equatable {
    var startTs: Double
    var endTs: Double
    var durationSec: Int
    var peakTemp: Double
    var culprit: String
    var active: Bool?

    var id: String { "\(startTs)-\(endTs)" }

    enum CodingKeys: String, CodingKey {
        case startTs = "start_ts"
        case endTs = "end_ts"
        case durationSec = "duration_sec"
        case peakTemp = "peak_temp"
        case culprit, active
    }
}

struct NetBundle: Codable, Equatable {
    var primary: NetIfaceSummary
    var tailscale: NetIfaceSummary
}

struct NetIfaceSummary: Codable, Equatable {
    var iface: String
    var rxBps: Double
    var txBps: Double
    var rxPps: Double
    var txPps: Double
    var rx24hBytes: Double
    var tx24hBytes: Double
    var bootRxBytes: Double
    var bootTxBytes: Double
    var peakRxBps: Double
    var peakRxTs: Double?
    var peakTxBps: Double
    var peakTxTs: Double?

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

    static let empty = NetIfaceSummary(
        iface: "", rxBps: 0, txBps: 0, rxPps: 0, txPps: 0,
        rx24hBytes: 0, tx24hBytes: 0, bootRxBytes: 0, bootTxBytes: 0,
        peakRxBps: 0, peakRxTs: nil, peakTxBps: 0, peakTxTs: nil
    )
}

struct HistoryPoint: Codable, Identifiable, Equatable {
    var ts: Double
    var rxBps: Double
    var txBps: Double
    var rxB: Double
    var txB: Double
    /// Hottest reading in the span.
    var cpuT: Double?
    var gpuT: Double?
    /// Average over the span; nil from monitors (or minutes) older than averages.
    var cpuAvg: Double?
    var gpuAvg: Double?
    var tsStart: Double?
    var wifiDbm: Double?
    var wifiMinDbm: Double?
    var inetOk: Int?
    var inetFail: Int?
    var linkDown: Bool?
    var bat: Int?
    var ac: Bool?
    var chg: Bool?
    var batW: Double?

    var id: Double { ts }
    var date: Date { Date(timeIntervalSince1970: ts) }
    /// Start of the time span this point summarises (points are downsampled minute buckets).
    var startDate: Date { Date(timeIntervalSince1970: tsStart ?? ts) }
    /// End of the span: the last bucket's minute runs a further 60 s.
    var endDate: Date { Date(timeIntervalSince1970: ts + 60) }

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

struct WifiOutage: Codable, Identifiable, Equatable {
    var startTs: Double
    var endTs: Double
    var durationSec: Int
    /// "internet": Wi-Fi connected but nothing reachable; "wifi": Wi-Fi itself dropped.
    var kind: String
    var ssid: String
    var active: Bool?

    var id: Double { startTs }
    var startDate: Date { Date(timeIntervalSince1970: startTs) }
    var endDate: Date { Date(timeIntervalSince1970: endTs) }

    enum CodingKeys: String, CodingKey {
        case startTs = "start_ts"
        case endTs = "end_ts"
        case durationSec = "duration_sec"
        case kind, ssid, active
    }
}

struct WifiSummary: Codable, Equatable {
    var iface: String
    var ssid: String
    var signalDbm: Double?
    var linkUp: Bool
    var internetUp: Bool?
    var lastCheckTs: Double?
    var lastOkTs: Double?
    var recordingSince: Double?
    var worstSignal24h: Double?
    var checksOk24h: Int
    var checksFail24h: Int
    var outageCount24h: Int
    var downtime24hSec: Int
    var longestOutageSec: Int
    var outages: [WifiOutage]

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

struct BatterySummary: Codable, Equatable {
    var percent: Int
    var status: String
    var ac: Bool
    var charging: Bool
    var powerW: Double?
    var healthPct: Double?
    var cycles: Int?
    var recordingSince: Double?
    var min24h: Int?
    var min24hTs: Double?
    var max24h: Int?
    var onBattery24hSec: Int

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

struct ServerCheckData: Codable, Equatable {
    var monitor: MonitorDump
    var services: [ServiceHealth]
    var activeSessions: [LoginSession]
    var loginHistory: [LoginSession]
    var failedLogins24h: Int
    var gpuProcs: [GPUServiceProc]
    var cpuProcs: [CPUServiceProc]
    var dockerStats: [DockerStat]
    var failedUnits: [String]
    var rebootRequired: Bool
    var checkedAt: Double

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

struct ServiceHealth: Codable, Identifiable, Equatable {
    var name: String
    var kind: String
    var port: Int?
    var up: Bool
    var latencyMs: Double?
    var detail: String

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name, kind, port, up
        case latencyMs = "latency_ms"
        case detail
    }
}

struct LoginSession: Codable, Identifiable, Equatable {
    var user: String
    var kind: String        // "SSH", "Desktop", "Failed SSH"
    var sourceIp: String
    var deviceName: String
    var startTs: Double?
    var endTs: Double?
    var durationSec: Int?
    var active: Bool
    var detail: String

    var id: String { "\(user)-\(kind)-\(sourceIp)-\(startTs ?? 0)-\(active)" }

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

struct GPUServiceProc: Codable, Identifiable, Equatable {
    var pid: Int
    var name: String
    var service: String
    var procType: String   // "Compute" or "Graphics"
    var vramMB: Double
    var smPct: Double?
    var memPct: Double?

    var id: String { "\(pid)-\(procType)" }

    enum CodingKeys: String, CodingKey {
        case pid, name, service
        case procType = "proc_type"
        case vramMB = "vram_mb"
        case smPct = "sm_pct"
        case memPct = "mem_pct"
    }
}

struct CPUServiceProc: Codable, Identifiable, Equatable {
    var pid: Int
    var name: String
    var service: String
    var cpuPct: Double
    var memPct: Double

    var id: Int { pid }

    enum CodingKeys: String, CodingKey {
        case pid, name, service
        case cpuPct = "cpu_pct"
        case memPct = "mem_pct"
    }
}

struct DockerStat: Codable, Identifiable, Equatable {
    var name: String
    var cpuPct: String
    var memUsage: String
    var netIO: String

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case cpuPct = "cpu_pct"
        case memUsage = "mem_usage"
        case netIO = "net_io"
    }
}

// MARK: - Packets Analyser Models

struct PacketAnalyserData: Codable, Equatable {
    var monitor: MonitorDump
    var snmp: PacketStats
    var interfaces: [InterfaceCounter]
    var connections: [NetConnection]
    var tcpdumpAvailable: Bool
    var capturedAt: Double

    enum CodingKeys: String, CodingKey {
        case monitor, snmp, interfaces, connections
        case tcpdumpAvailable = "tcpdump_available"
        case capturedAt = "captured_at"
    }
}

struct PacketStats: Codable, Equatable {
    var ipIn: Int64
    var ipOut: Int64
    var ipDrop: Int64
    var ipErr: Int64
    var tcpIn: Int64
    var tcpOut: Int64
    var tcpRetrans: Int64
    var tcpCurrEstab: Int64
    var tcpInErr: Int64
    var tcpOutRst: Int64
    var udpIn: Int64
    var udpOut: Int64
    var udpErr: Int64
    var icmpIn: Int64
    var icmpOut: Int64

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

    var retransPct: Double {
        tcpOut > 0 ? (Double(tcpRetrans) / Double(tcpOut)) * 100.0 : 0
    }
}

struct InterfaceCounter: Codable, Identifiable, Equatable {
    var name: String
    var rxBytes: Double
    var txBytes: Double
    var rxPackets: Int64
    var txPackets: Int64
    var rxErrors: Int64
    var txErrors: Int64
    var rxDrops: Int64
    var txDrops: Int64

    var id: String { name }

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
}

struct NetConnection: Codable, Identifiable, Equatable {
    var proto: String
    var state: String
    var localAddr: String
    var localPort: String
    var remoteAddr: String
    var remotePort: String
    var peerName: String
    var process: String
    var rttMs: Double?
    var bytesSent: Double?
    var bytesRecv: Double?
    var retrans: Int?

    var id: String { "\(proto)-\(state)-\(localAddr):\(localPort)-\(remoteAddr):\(remotePort)-\(process)" }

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
}

struct CapturedPacket: Identifiable, Equatable {
    let id = UUID()
    let time: String
    let proto: String
    let src: String
    let dst: String
    let info: String
}

// MARK: - USB Monitor Models

struct USBData: Codable, Equatable {
    var connected: [USBDevice]
    var events24h: [USBEvent]
    var checkedAt: Double

    enum CodingKeys: String, CodingKey {
        case connected
        case events24h = "events_24h"
        case checkedAt = "checked_at"
    }
}

struct USBDevice: Codable, Identifiable, Equatable {
    var bus: String
    var devNum: String
    var vendorId: String
    var productId: String
    var name: String
    var manufacturer: String
    var product: String
    var serial: String
    var speed: String
    var deviceClass: String
    var isHub: Bool
    var portPath: String

    var id: String { "\(bus)-\(devNum)-\(vendorId):\(productId)-\(portPath)" }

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

struct USBEvent: Codable, Identifiable, Equatable {
    var timestamp: Double
    var action: String      // "connected" or "disconnected"
    var port: String
    var vendorId: String
    var productId: String
    var name: String
    var manufacturer: String
    var serial: String

    var id: String { "\(timestamp)-\(action)-\(port)-\(vendorId):\(productId)" }

    enum CodingKeys: String, CodingKey {
        case timestamp, action, port
        case vendorId = "vendor_id"
        case productId = "product_id"
        case name, manufacturer, serial
    }
}
