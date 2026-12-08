import Foundation
import SwiftUI
import UIKit
#if canImport(HostdeckKit)
import HostdeckKit
#endif

@MainActor
final class DeckModel: ObservableObject {
    // SSH Key Store & Connection Pool
    let keyStore: SSHKeyStore
    let sshPool: SSHPool

    // Published Key & TOFU state for UI bindings
    @Published private(set) var publicKeyLine: String = ""
    @Published private(set) var keyFingerprint: String = ""
    @Published private(set) var keyAlgorithm: String = ""
    @Published private(set) var authorizedKeysCommand: String = ""
    @Published private(set) var knownHosts: [KnownHostEntry] = []

    // Hosts
    @Published var hosts: [HostConfig] = []
    @Published var selectedID: String? {
        didSet {
            guard selectedID != oldValue else { return }
            save()
            switchHost()
        }
    }
    @Published var reach: [String: Bool] = [:]
    @Published var osByHost: [String: String] = [:]

    // Selected host state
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
        let ks = SSHKeyStore()
        self.keyStore = ks
        self.sshPool = SSHPool(keys: ks)

        let d = UserDefaults.standard
        interval = d.object(forKey: "interval") as? Double ?? 3
        browser = d.string(forKey: "browser") ?? "default"
        unlockFirst = d.object(forKey: "unlockFirst") as? Bool ?? true

        syncKeyMetadata()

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

    var tabs: [AppTab] {
        switch os {
        case "linux": return AppTab.allCases
        case "macos": return [.control, .serverCheck, .usb]
        default: return [.control]
        }
    }

    // MARK: - Key & TOFU Actions

    func syncKeyMetadata() {
        publicKeyLine = keyStore.publicKeyLine
        keyFingerprint = keyStore.fingerprint
        keyAlgorithm = keyStore.algorithmName
        authorizedKeysCommand = keyStore.authorizedKeysCommand
        knownHosts = keyStore.knownHosts
    }

    func regenerateSSHKey() async {
        await sshPool.closeAll()
        let deviceComment = UIDevice.current.name
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        keyStore.regenerateEd25519(comment: deviceComment.isEmpty ? "hostdeck-ios" : "hostdeck-\(deviceComment)")
        syncKeyMetadata()
        show("Generated a new Ed25519 SSH key.")
    }

    func importSSHKey(_ pem: String) async throws {
        _ = try keyStore.importPrivateKeyPEM(pem)
        await sshPool.closeAll()
        syncKeyMetadata()
        show("Imported SSH private key (\(keyStore.algorithmName)).")
        await refresh()
    }

    func forgetTrustedHost(_ hostPort: String) async {
        keyStore.forgetHost(hostPort)
        await sshPool.closeAll()
        syncKeyMetadata()
        show("Forgot trusted host key for \(hostPort).")
    }

    func copyToClipboard(_ value: String, message: String) {
        UIPasteboard.general.string = value
        show(message)
    }

    // MARK: - Hosts Management

    func save() {
        HostsFile(hosts: hosts, selected: selectedID).save()
    }

    func addHost(_ h: HostConfig) {
        hosts.append(h)
        save()
        selectedID = h.id
    }

    func addDemoHosts() {
        var firstAddedID: String?
        for sample in Demo.sampleHosts {
            if !hosts.contains(where: { $0.target == sample.target }) {
                let fresh = HostConfig(name: sample.name, target: sample.target, services: sample.services, checks: sample.checks)
                hosts.append(fresh)
                if firstAddedID == nil { firstAddedID = fresh.id }
            }
        }
        save()
        if let id = firstAddedID ?? hosts.first?.id {
            selectedID = id
        }
        show("Added Studio (Linux) and MacBook demo hosts.")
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
        if selectedID == id {
            selectedID = hosts.first?.id
            save()
        } else {
            save()
        }
    }

    func testConnection(target: String) async -> String {
        let r = await sshPool.run(target: target, script: "uname -sr; hostname\n", timeout: 12)
        syncKeyMetadata()
        if r.ok {
            let summary = r.out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " · ")
            return "Connected: \(summary)"
        }
        return r.err.isEmpty ? "Failed (exit \(r.code))." : r.err
    }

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
                if let self, self.online, self.selectedTab != .control {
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
            let r = await sshPool.run(target: h.target, script: "true\n", timeout: 8)
            reach[h.id] = r.ok
        }
        syncKeyMetadata()
    }

    private func detectOS(_ h: HostConfig) async -> String? {
        if let os = osByHost[h.id] { return os }
        let r = await sshPool.run(target: h.target, script: AgentScript.detect, timeout: 10)
        syncKeyMetadata()
        guard r.ok else {
            lastError = r.err.isEmpty ? "No answer from \(h.target)." : r.err
            if r.err.contains("bash") || r.err.contains("not recognized") {
                lastError = "\(h.name) has no bash. Hostdeck supports Linux and macOS hosts."
            }
            return nil
        }
        let kernel = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        let detected: String
        switch kernel {
        case "Linux": detected = "linux"
        case "Darwin": detected = "macos"
        default:
            lastError = "\(h.name) runs \(kernel.isEmpty ? "an unknown system" : kernel). Hostdeck supports Linux and macOS hosts."
            return nil
        }
        osByHost[h.id] = detected
        return detected
    }

    // MARK: - Status Polling

    func refresh() async {
        guard !refreshing, let h = current else { return }
        refreshing = true
        defer { refreshing = false }
        guard let hostOS = await detectOS(h) else {
            if current?.id == h.id { online = false }
            return
        }
        let r = await sshPool.run(target: h.target, script: AgentScript.control(h, os: hostOS, ["status"]), timeout: 12)
        syncKeyMetadata()
        guard current?.id == h.id else { return }
        if r.ok, r.out.contains("end=1") {
            let parsed = HostStatusParser.parse(r.out, previousStatus: s, prevCPU: &prevCPU, prevNet: &prevNet)
            s = parsed
            let now = Date()
            if now > holdVolume, let v = parsed.volume { volume = min(100, (v * 100).rounded()) }
            if now > holdBrightness, let b = parsed.brightPct { brightness = b.rounded() }
            if !parsed.browsers.isEmpty, !parsed.browsers.contains(browser) { browser = parsed.browsers[0] }
            online = true
            everLoaded = true
            lastError = ""
        } else {
            online = false
            prevCPU = nil
            lastError = r.err.isEmpty ? "No answer from \(h.target)." : r.err
        }
    }

    // MARK: - Remote Actions

    @discardableResult
    func act(_ label: String, _ command: [String], done: String? = nil, timeout: TimeInterval = 20) async -> Bool {
        guard let h = current, !os.isEmpty else { return false }
        busy = label
        let r = await sshPool.run(target: h.target, script: AgentScript.control(h, os: os, command), timeout: timeout)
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
            try? await Task.sleep(for: .seconds(4))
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

    func open(_ raw: String) async -> Bool {
        guard let url = LinkResolver.resolve(raw) else {
            show("Enter a URL or search query.")
            return false
        }
        return await act(
            "Open link",
            ["open", url, browser, unlockFirst ? "1" : "0"],
            done: "Opened on \(hostLabel) in \(LinkResolver.browserName(browser))."
        )
    }

    func login() async {
        await act("Log in", ["login"], done: "Logged in. The screen stays locked until you tap Unlock.", timeout: 120)
    }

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
        case "other": return "Another user is logged in"
        default: return "No desktop"
        }
    }

    // MARK: - Monitoring Tabs

    func refreshActiveTab(force: Bool = true) async {
        switch selectedTab {
        case .control:
            if force { await refresh() }
        case .serverCheck:
            if force || serverCheck == nil {
                await loadTab(.serverCheck, "health") { self.serverCheck = try JSONDecoder().decode(ServerCheckData.self, from: $0) }
            }
        case .packets:
            if force || packetsData == nil {
                await loadTab(.packets, "network") { self.packetsData = try JSONDecoder().decode(PacketAnalyserData.self, from: $0) }
            }
        case .usb:
            if force || usbData == nil {
                await loadTab(.usb, "usb") { self.usbData = try JSONDecoder().decode(USBData.self, from: $0) }
            }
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
        let r = await sshPool.run(target: h.target, script: script, timeout: 20)
        guard current?.id == h.id else { return }
        guard r.ok, let data = r.out.data(using: .utf8) else {
            var err = r.err.isEmpty ? "\(tab.rawValue) failed (exit \(r.code))." : r.err
            if err.contains("python3") && err.contains("not found") {
                err = "This view requires python3 on \(h.name)."
            }
            tabError = err
            return
        }
        do {
            try decode(data)
        } catch {
            tabError = "Could not parse \(tab.rawValue) JSON: \(error.localizedDescription)"
        }
    }

    func runPacketCapture(iface: String, filter: String, duration: Int = 5) async {
        guard !capturingPackets, let h = current else { return }
        capturingPackets = true
        defer { capturingPackets = false }
        let safeIface = iface.isEmpty ? "any" : iface
        let f = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let script = "timeout \(duration) tcpdump -nn -l -c 80 -i \(shq(safeIface))\(f.isEmpty ? "" : " " + shq(f)) 2>/dev/null || true\n"
        let r = await sshPool.run(target: h.target, script: script, timeout: TimeInterval(duration + 8))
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
