import Foundation
import SwiftUI

struct Container: Identifiable, Equatable {
    let name: String
    let state: String
    let status: String
    var id: String { name }
    var running: Bool { state == "running" }
}

struct ServiceItem: Identifiable, Equatable {
    let spec: String      // "user:name" or "system:name"
    let state: String
    var id: String { spec }
    var name: String { spec.split(separator: ":", maxSplits: 1).last.map(String.init) ?? spec }
    var isUser: Bool { !spec.hasPrefix("system:") }
    var active: Bool { state == "active" }
}

struct Proc: Identifiable, Equatable {
    let cpu: Double
    let mem: Double
    let name: String
    var id: String { "\(name)-\(cpu)-\(mem)" }
}

/// What a host reported in its last `hd status`.
struct HostStatus: Equatable {
    var os = ""
    var host = ""
    var distro = "", kernel = "", arch = "", desktop = ""
    var uptime = 0
    var cpuPct: Double?
    var load = ""
    var ncpu = 0
    var memTotalKB = 0.0, memAvailKB = 0.0
    var swapTotalKB = 0.0, swapFreeKB = 0.0
    var diskSize = 0.0, diskUsed = 0.0, diskAvail = 0.0
    var gpuName = ""
    var gpuUtil: Double?
    var vramUsedMB = 0.0, vramTotalMB = 0.0
    var gpuTemp: Double?
    var gpuPower: Double?
    var cpuTemp: Double?
    var nvmeTemp: Double?
    var fans: [Int] = []
    var batPct: Int?
    var batStatus = ""
    var volume: Double?
    var muted = false
    var brightPct: Double?
    var locked = false
    /// The local screen: "user" when someone is logged in, "greeter" at the login screen.
    var seat = ""
    var loggedIn: Bool { seat == "user" }
    var profile = ""
    var awake = false
    var night = false
    var dnd = false
    var ip = "", vpn = "", wifiSSID = "", wifiSignal = ""
    var netRxBps = 0.0, netTxBps = 0.0
    var player = "", playStatus = "", title = "", artist = ""
    var containers: [Container] = []
    var services: [ServiceItem] = []
    var procs: [Proc] = []
    var browsers: [String] = []
    /// What this host can do; the UI shows only these controls.
    var caps: Set<String> = []

    func can(_ c: String) -> Bool { caps.contains(c) }
}

@MainActor
final class DeckModel: ObservableObject {
    // Hosts
    @Published var hosts: [HostConfig] = []
    @Published var selectedID: String? {
        didSet {
            guard selectedID != oldValue else { return }
            save()
            switchHost()
        }
    }
    /// Reachability of the hosts that aren't selected, for the dots in the sidebar.
    @Published var reach: [String: Bool] = [:]
    /// OS per host id ("linux", "macos"), detected on first contact.
    @Published var osByHost: [String: String] = [:]

    // The selected host's state
    @Published var s = HostStatus()
    @Published var online = false
    @Published var everLoaded = false
    @Published var lastError = ""
    @Published var busy: String?
    @Published var notice: String?
    @Published var volume = 0.0
    @Published var brightness = 0.0
    @Published var interval: Double { didSet { UserDefaults.standard.set(interval, forKey: "interval") } }
    @Published var browser: String { didSet { UserDefaults.standard.set(browser, forKey: "browser") } }
    @Published var unlockFirst: Bool { didSet { UserDefaults.standard.set(unlockFirst, forKey: "unlockFirst") } }

    // Monitoring tabs
    @Published var selectedTab: AppTab = .control {
        didSet { if selectedTab != oldValue { Task { await refreshActiveTab(force: false) } } }
    }
    @Published var serverCheck: ServerCheckData?
    @Published var packetsData: PacketAnalyserData?
    @Published var storageRefresh = 0
    @Published var usbData: USBData?
    @Published var loadingTab: AppTab?
    @Published var tabError: String?
    @Published var capturedPackets: [CapturedPacket] = []
    @Published var capturingPackets = false

    private var loop: Task<Void, Never>?
    private var reachLoop: Task<Void, Never>?
    private var monitorTick = 0
    private var refreshing = false
    private var prevCPU: (total: Double, idle: Double)?
    private var prevNet: (rx: Double, tx: Double, at: Date)?
    private var holdVolume = Date.distantPast
    private var holdBrightness = Date.distantPast
    private var noticeTask: Task<Void, Never>?

    init() {
        let d = UserDefaults.standard
        interval = d.object(forKey: "interval") as? Double ?? 3
        browser = d.string(forKey: "browser") ?? "default"
        unlockFirst = d.object(forKey: "unlockFirst") as? Bool ?? true
        let file = HostsFile.load()
        hosts = file.hosts
        selectedID = file.selected.flatMap { id in file.hosts.contains { $0.id == id } ? id : nil } ?? file.hosts.first?.id
        switchHost()
        reachLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkOtherHosts()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    var current: HostConfig? { hosts.first { $0.id == selectedID } }
    var os: String { selectedID.flatMap { osByHost[$0] } ?? "" }
    var hostLabel: String { current?.name ?? "No host" }

    /// Tabs that work on the selected host's OS.
    var tabs: [AppTab] {
        switch os {
        case "linux": return AppTab.allCases
        case "macos": return [.control, .serverCheck, .usb, .storage]
        default: return [.control]
        }
    }

    // MARK: Hosts

    func save() { HostsFile(hosts: hosts, selected: selectedID).save() }

    func addHost(_ h: HostConfig) {
        hosts.append(h)
        save()
        selectedID = h.id
    }

    func updateHost(_ h: HostConfig) {
        guard let i = hosts.firstIndex(where: { $0.id == h.id }) else { return }
        let targetChanged = hosts[i].target != h.target
        hosts[i] = h
        save()
        if targetChanged { osByHost[h.id] = nil }
        if h.id == selectedID { switchHost() }
    }

    func removeHost(_ id: String) {
        hosts.removeAll { $0.id == id }
        osByHost[id] = nil
        reach[id] = nil
        if selectedID == id { selectedID = hosts.first?.id } else { save() }
    }

    func moveHosts(from: IndexSet, to: Int) {
        hosts.move(fromOffsets: from, toOffset: to)
        save()
    }

    /// Clears everything shown for the previous host and starts polling the new one.
    private func switchHost() {
        loop?.cancel()
        s = HostStatus()
        online = false
        everLoaded = false
        lastError = ""
        busy = nil
        serverCheck = nil
        packetsData = nil
        usbData = nil
        tabError = nil
        capturedPackets = []
        selectedTab = .control
        prevCPU = nil
        prevNet = nil
        guard current != nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                if let self, self.online, self.selectedTab != .control, self.selectedTab != .storage {
                    self.monitorTick += 1
                    if self.monitorTick >= 3 {
                        self.monitorTick = 0
                        await self.refreshActiveTab(force: true)
                    }
                }
                let wait = self?.interval ?? 3
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    private func checkOtherHosts() async {
        for h in hosts where h.id != selectedID {
            if h.isLocal { reach[h.id] = true; continue }
            let r = await SSH.run(target: h.target, script: "true\n", timeout: 8)
            reach[h.id] = r.ok
        }
    }

    /// Finds out which agent the host needs. nil (with lastError set) if it can't.
    private func detectOS(_ h: HostConfig) async -> String? {
        if let os = osByHost[h.id] { return os }
        let r = await SSH.run(target: h.target, script: AgentScript.detect, timeout: 10)
        guard r.ok else {
            lastError = r.err.isEmpty ? "No answer from \(h.target)." : r.err
            if r.err.contains("bash") || r.err.contains("not recognized") {
                lastError = "\(h.name) has no bash. Hostdeck supports Linux and macOS hosts."
            }
            return nil
        }
        let kernel = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        let os: String
        switch kernel {
        case "Linux": os = "linux"
        case "Darwin": os = "macos"
        default:
            lastError = "\(h.name) runs \(kernel.isEmpty ? "an unknown system" : kernel). Hostdeck supports Linux and macOS hosts."
            return nil
        }
        osByHost[h.id] = os
        return os
    }

    // MARK: Status

    func refresh() async {
        guard !refreshing, let h = current else { return }
        refreshing = true
        defer { refreshing = false }
        guard let os = await detectOS(h) else {
            if current?.id == h.id { online = false }
            return
        }
        let r = await SSH.run(target: h.target, script: AgentScript.control(h, os: os, ["status"]), timeout: 12)
        guard current?.id == h.id else { return }
        if r.ok, r.out.contains("end=1") {
            apply(r.out)
            online = true
            everLoaded = true
            lastError = ""
        } else {
            online = false
            prevCPU = nil
            lastError = r.err.isEmpty ? "No answer from \(h.target)." : r.err
        }
    }

    private func apply(_ text: String) {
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
                        n.cpuPct = s.cpuPct
                    }
                    prevCPU = (p[0], p[1])
                }
            case "cpupct": n.cpuPct = Double(v)
            case "load": n.load = v
            case "ncpu": n.ncpu = Int(v) ?? 0
            case "mem": let p = nums(v); if p.count == 2 { n.memTotalKB = p[0]; n.memAvailKB = p[1] }
            case "swap": let p = nums(v); if p.count == 2 { n.swapTotalKB = p[0]; n.swapFreeKB = p[1] }
            case "disk": let p = nums(v); if p.count == 3 { n.diskSize = p[0]; n.diskUsed = p[1]; n.diskAvail = p[2] }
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
            case "bright": let p = nums(v); if p.count == 2, p[1] > 0 { n.brightPct = p[0] / p[1] * 100 }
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
                    let now = Date()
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
        s = n
        let now = Date()
        if now > holdVolume, let v = n.volume { volume = min(100, (v * 100).rounded()) }
        if now > holdBrightness, let b = n.brightPct { brightness = b.rounded() }
        if !n.browsers.isEmpty, !n.browsers.contains(browser) { browser = n.browsers[0] }
    }

    // MARK: Actions

    /// Runs `hd <command>` on the selected host, shows any error, then refreshes the status.
    @discardableResult
    func act(_ label: String, _ command: [String], done: String? = nil, timeout: TimeInterval = 20) async -> Bool {
        guard let h = current, !os.isEmpty else { return false }
        busy = label
        let r = await SSH.run(target: h.target, script: AgentScript.control(h, os: os, command), timeout: timeout)
        busy = nil
        if r.ok {
            if let done { show(done) }
        } else {
            show("\(label) failed: \(r.err.isEmpty ? "exit code \(r.code)" : r.err)")
        }
        await refresh()
        return r.ok
    }

    func show(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.notice = nil }
        }
    }

    func sliderEditing(volume editing: Bool) {
        if editing { holdVolume = .distantFuture; return }
        holdVolume = Date().addingTimeInterval(4)
        let pct = Int(volume)
        Task { await act("Volume", ["volume", String(pct)]) }
    }

    func sliderEditing(brightness editing: Bool) {
        if editing { holdBrightness = .distantFuture; return }
        holdBrightness = Date().addingTimeInterval(4)
        let pct = Int(brightness)
        Task { await act("Brightness", ["brightness", String(pct)]) }
    }

    /// Turns what the user typed into a URL: a link is used as is, anything else is a YouTube search.
    static func resolveLink(_ raw: String) -> String? {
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

    func open(_ raw: String) async -> Bool {
        guard let url = Self.resolveLink(raw) else { show("That doesn't look like a link."); return false }
        return await act("Open link", ["open", url, browser, unlockFirst ? "1" : "0"],
                         done: "Opened on \(hostLabel) in \(Self.browserName(browser)).")
    }

    func login() async {
        await act("Log in", ["login"], done: "Logged in. The screen is locked: press Unlock to use it.", timeout: 120)
    }

    /// The header button: Log in at the login screen, otherwise Lock or Unlock.
    func lockButton() async {
        if !s.loggedIn { await login() }
        else if s.locked { await act("Unlock", ["unlock"]) }
        else { await act("Lock", ["lock"]) }
    }

    var showsLockButton: Bool {
        !s.loggedIn ? s.can("login") : (s.locked ? s.can("unlock") : s.can("lock"))
    }
    var lockButtonTitle: String { !s.loggedIn ? "Log in" : (s.locked ? "Unlock" : "Lock") }
    var lockButtonIcon: String { !s.loggedIn ? "person.crop.circle.badge.checkmark" : (s.locked ? "lock.fill" : "lock.open") }
    var screenState: String {
        switch s.seat {
        case "user": return s.locked ? "Locked" : "Unlocked"
        case "greeter": return "Login screen"
        case "other": return "Someone else is logged in"
        default: return "No desktop"
        }
    }

    static func browserName(_ b: String) -> String {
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

    // MARK: Monitoring tabs

    func refreshActiveTab(force: Bool = true) async {
        switch selectedTab {
        case .control:
            if force { await refresh() }
        case .serverCheck:
            if force || serverCheck == nil { await loadTab(.serverCheck, "health") { self.serverCheck = try JSONDecoder().decode(ServerCheckData.self, from: $0) } }
        case .packets:
            if force || packetsData == nil { await loadTab(.packets, "network") { self.packetsData = try JSONDecoder().decode(PacketAnalyserData.self, from: $0) } }
        case .storage:
            if force { storageRefresh += 1 }
        case .usb:
            if force || usbData == nil { await loadTab(.usb, "usb") { self.usbData = try JSONDecoder().decode(USBData.self, from: $0) } }
        }
    }

    private func loadTab(_ tab: AppTab, _ name: String, decode: (Data) throws -> Void) async {
        guard loadingTab != tab, let h = current, !os.isEmpty else { return }
        guard let script = AgentScript.monitor(h, os: os, name) else {
            tabError = "\(tab.rawValue) isn't available on this host."
            return
        }
        loadingTab = tab
        tabError = nil
        defer { if loadingTab == tab { loadingTab = nil } }
        let r = await SSH.run(target: h.target, script: script, timeout: 20)
        guard current?.id == h.id else { return }
        guard r.ok, let data = r.out.data(using: .utf8) else {
            var err = r.err.isEmpty ? "\(tab.rawValue) failed (exit \(r.code))." : r.err
            if err.contains("python3") && err.contains("not found") { err = "This view needs python3 on \(h.name)." }
            tabError = err
            return
        }
        do { try decode(data) } catch {
            tabError = "Could not read the \(tab.rawValue) data: \(error.localizedDescription)"
        }
    }

    func runPacketCapture(iface: String, filter: String, duration: Int = 5) async {
        guard !capturingPackets, let h = current else { return }
        capturingPackets = true
        defer { capturingPackets = false }
        let safeIface = iface.isEmpty ? "any" : iface
        let f = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let script = "timeout \(duration) tcpdump -nn -l -c 80 -i \(shq(safeIface))\(f.isEmpty ? "" : " " + shq(f)) 2>/dev/null || true\n"
        let r = await SSH.run(target: h.target, script: script, timeout: TimeInterval(duration + 8))
        var rows: [CapturedPacket] = []
        for line in r.out.split(separator: "\n") {
            let parts = String(line).split(separator: " ", maxSplits: 5).map(String.init)
            guard parts.count >= 5 else { continue }
            let rest = parts.dropFirst(2).joined(separator: " ")
            if let arrow = rest.range(of: " > ") {
                let src = String(rest[..<arrow.lowerBound]).trimmingCharacters(in: .whitespaces)
                let after = String(rest[arrow.upperBound...])
                if let colon = after.firstIndex(of: ":") {
                    let dst = String(after[..<colon]).trimmingCharacters(in: .whitespaces)
                    let info = String(after[after.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    rows.append(CapturedPacket(time: parts[0], proto: parts[1], src: src, dst: dst, info: info))
                    continue
                }
            }
            rows.append(CapturedPacket(time: parts[0], proto: parts[1], src: "-", dst: "-", info: rest))
        }
        capturedPackets = rows
        show(rows.isEmpty ? "No packets captured in \(duration)s." : "Captured \(rows.count) packets.")
    }
}
