import SwiftUI

// MARK: Building blocks

struct Card<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(.secondary)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator.opacity(0.5)))
    }
}

struct StatTile: View {
    let title: String
    let icon: String
    let value: String
    let detail: String
    var fraction: Double?

    private var tint: Color {
        guard let f = fraction else { return .accentColor }
        return f > 0.9 ? .red : (f > 0.75 ? .orange : .accentColor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let f = fraction {
                ProgressView(value: max(0, min(1, f))).tint(tint)
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 122, alignment: .topLeading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator.opacity(0.5)))
    }
}

func gb(_ bytes: Double) -> String { String(format: bytes >= 100 * 1_073_741_824 ? "%.0f GB" : "%.1f GB", bytes / 1_073_741_824) }
func pct(_ f: Double?) -> String { f.map { "\(Int(($0 * 100).rounded()))%" } ?? "…" }
func deg(_ t: Double?) -> String { t.map { "\(Int($0.rounded()))°C" } ?? "…" }

func uptimeText(_ s: Int) -> String {
    let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
    if d > 0 { return "\(d)d \(h)h" }
    if h > 0 { return "\(h)h \(m)m" }
    return "\(m)m"
}

func osIcon(_ os: String) -> String {
    switch os {
    case "macos": return "laptopcomputer"
    case "linux": return "server.rack"
    default: return "desktopcomputer"
    }
}

// MARK: Main window

struct MainView: View {
    @EnvironmentObject var m: DeckModel
    @State private var editing: HostConfig?
    @State private var adding = false

    var body: some View {
        NavigationSplitView {
            HostSidebar(editing: $editing, adding: $adding)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        } detail: {
            if m.current == nil {
                WelcomeView(adding: $adding)
            } else {
                HostDetail(editing: $editing)
            }
        }
        .frame(minWidth: 760, minHeight: 540)
        .sheet(isPresented: $adding) { HostEditor(host: nil) }
        .sheet(item: $editing) { HostEditor(host: $0) }
        .overlay(alignment: .bottom) { noticeBar }
        .animation(.default, value: m.notice)
    }

    @ViewBuilder private var noticeBar: some View {
        if let n = m.notice {
            Text(n)
                .font(.callout)
                .lineLimit(3)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator))
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { m.notice = nil }
        }
    }
}

struct HostSidebar: View {
    @EnvironmentObject var m: DeckModel
    @Binding var editing: HostConfig?
    @Binding var adding: Bool
    @State private var confirmRemove: HostConfig?

    var body: some View {
        List(selection: $m.selectedID) {
            Section("Hosts") {
                ForEach(m.hosts) { h in
                    HStack(spacing: 8) {
                        Image(systemName: osIcon(m.osByHost[h.id] ?? ""))
                            .frame(width: 18)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(h.name).lineLimit(1)
                            Text(h.isLocal ? "this computer" : h.target)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Circle().fill(dot(h)).frame(width: 8, height: 8)
                    }
                    .tag(h.id)
                    .contextMenu {
                        Button("Edit…") { editing = h }
                        Button("Remove…", role: .destructive) { confirmRemove = h }
                    }
                }
                .onMove { m.moveHosts(from: $0, to: $1) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { adding = true } label: { Label("Add Host", systemImage: "plus") }
                    .buttonStyle(.borderless)
                Spacer()
            }
            .padding(10)
        }
        .confirmationDialog("Remove \(confirmRemove?.name ?? "this host")?", isPresented: Binding(
            get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }), presenting: confirmRemove) { h in
            Button("Remove", role: .destructive) { m.removeHost(h.id) }
        } message: { _ in
            Text("It's only removed from Hostdeck. Nothing changes on the host or in your SSH config.")
        }
    }

    private func dot(_ h: HostConfig) -> Color {
        if h.id == m.selectedID { return m.online ? .green : (m.everLoaded || !m.lastError.isEmpty ? .red : .gray) }
        switch m.reach[h.id] { case true?: return .green; case false?: return .red; default: return .gray }
    }
}

struct WelcomeView: View {
    @Binding var adding: Bool
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "rectangle.connected.to.line.below")
                .font(.system(size: 46)).foregroundStyle(.tint)
            Text("Add your first host").font(.title2.weight(.semibold))
            Text("Hostdeck controls Linux and Mac machines over SSH. Pick a host from your SSH config or type user@address. Keys only: it never asks for or stores a password.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 420)
            Button("Add Host…") { adding = true }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct HostDetail: View {
    @EnvironmentObject var m: DeckModel
    @Binding var editing: HostConfig?
    @State private var confirmSleep = false
    @State private var confirmShutdown = false

    private let statColumns = [GridItem(.adaptive(minimum: 170), spacing: 12)]
    private let cardColumns = [GridItem(.adaptive(minimum: 340), spacing: 12, alignment: .top)]

    var body: some View {
        VStack(spacing: 0) {
            header
            if m.everLoaded {
                Divider()
                tabBar
            }
            Divider()
            if !m.everLoaded {
                offline
            } else {
                switch m.selectedTab {
                case .control:
                    ScrollView {
                        VStack(spacing: 12) {
                            if !m.online { offlineBanner }
                            LazyVGrid(columns: statColumns, spacing: 12) { stats }
                            LazyVGrid(columns: cardColumns, spacing: 12) { cards }
                        }
                        .padding(16)
                        .disabled(!m.online)
                        .opacity(m.online ? 1 : 0.55)
                    }
                case .serverCheck: ServerCheckView()
                case .packets: PacketsView()
                case .usb: USBView()
                case .storage:
                    if m.os == "linux", let host = m.current {
                        StorageView(host: host).id(host.id)
                    } else {
                        Text("Storage cleaning works on Linux hosts for now.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(m.hostLabel)
        .confirmationDialog("Put \(m.hostLabel) to sleep?", isPresented: $confirmSleep) {
            Button("Sleep", role: .destructive) {
                Task { await m.act("Sleep", ["sleep"], done: "Sleep requested.") }
            }
        } message: {
            Text("You may not be able to wake it from here: someone may have to open the lid or press a key.")
        }
        .confirmationDialog("Shut down \(m.hostLabel)?", isPresented: $confirmShutdown) {
            Button("Shut Down", role: .destructive) {
                Task { await m.act("Shut down", ["shutdown"], done: "Shutdown requested.") }
            }
        } message: {
            Text("Everything running on it stops and unsaved work is lost. You can't turn it back on from here.")
        }
    }

    @ViewBuilder private var cards: some View {
        let s = m.s
        if s.can("volume") || s.can("brightness") || s.can("night") || s.can("dnd") { SoundDisplayCard() }
        if s.can("open") { PlayCard() }
        if s.can("media") { MediaCard() }
        PowerCard(confirmSleep: $confirmSleep, confirmShutdown: $confirmShutdown)
        if s.can("docker") || !s.services.isEmpty { ServicesCard(editing: $editing) }
        ProcessCard()
        if s.can("notify") { MessageCard() }
        SystemCard()
    }

    private var header: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(m.online ? .green : (m.everLoaded ? .red : .gray))
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(m.hostLabel).font(.title3.weight(.bold)).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if m.busy != nil || m.loadingTab != nil { ProgressView().controlSize(.small) }
            if m.everLoaded && m.showsLockButton {
                Button {
                    Task { await m.lockButton() }
                } label: {
                    Label(m.lockButtonTitle, systemImage: m.lockButtonIcon)
                }
                .disabled(!m.online || m.busy != nil)
                .help(!m.s.loggedIn ? "The host is at the login screen. Click to log in; the screen stays locked afterwards."
                      : m.s.locked ? "The screen is locked. Click to unlock it." : "The screen is unlocked. Click to lock it.")
            }
            Button {
                Task {
                    await m.refresh()
                    if m.selectedTab != .control { await m.refreshActiveTab(force: true) }
                }
            } label: { Image(systemName: "arrow.clockwise") }
                .help("Refresh now")
            Button { editing = m.current } label: { Image(systemName: "slider.horizontal.3") }
                .help("Edit this host")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(m.tabs) { tab in
                let selected = m.selectedTab == tab
                Button {
                    m.selectedTab = tab
                } label: {
                    Label(tab.rawValue, systemImage: tab.icon)
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(selected ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if (m.s.cpuTemp ?? 0) >= 90 || (m.s.gpuTemp ?? 0) >= 90 {
                Button {
                    m.selectedTab = .serverCheck
                } label: {
                    Label("90°C+ thermal alert", systemImage: "flame.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(.red.opacity(0.2), in: Capsule())
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private var subtitle: String {
        guard m.everLoaded else { return "Connecting to \(m.current?.target ?? "")…" }
        guard m.online else { return "Offline" }
        var parts = [m.s.host, "up \(uptimeText(m.s.uptime))"]
        if !m.s.ip.isEmpty { parts.append(m.s.ip) }
        if !m.s.wifiSSID.isEmpty { parts.append("\(m.s.wifiSSID) \(m.s.wifiSignal) dBm") }
        return parts.joined(separator: " · ")
    }

    private var offline: some View {
        VStack(spacing: 12) {
            if m.lastError.isEmpty {
                ProgressView()
                Text("Connecting to \(m.current?.target ?? "")…").foregroundStyle(.secondary)
            } else {
                Image(systemName: "wifi.slash").font(.system(size: 40)).foregroundStyle(.secondary)
                Text("Can't reach \(m.hostLabel)").font(.title3.weight(.semibold))
                Text(m.lastError).font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).textSelection(.enabled)
                if let t = m.current?.target, t != "local" {
                    Text("Hostdeck runs `ssh \(t)`. Check that the host is on and awake, and that `ssh \(t)` works in Terminal without a password prompt.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
                }
                Button("Try Again") { Task { await m.refresh() } }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var offlineBanner: some View {
        HStack {
            Image(systemName: "wifi.slash")
            Text("Lost the connection. Showing the last values. \(m.lastError)").lineLimit(2)
            Spacer()
        }
        .font(.callout)
        .padding(10)
        .background(.red.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var stats: some View {
        let s = m.s
        StatTile(title: "CPU", icon: "cpu", value: pct(s.cpuPct),
                 detail: "Load \(s.load.split(separator: " ").first ?? "") · \(s.ncpu) threads", fraction: s.cpuPct ?? 0)
        StatTile(title: "Memory", icon: "memorychip",
                 value: gb((s.memTotalKB - s.memAvailKB) * 1024),
                 detail: "of \(gb(s.memTotalKB * 1024)) · swap \(gb((s.swapTotalKB - s.swapFreeKB) * 1024))",
                 fraction: s.memTotalKB > 0 ? (s.memTotalKB - s.memAvailKB) / s.memTotalKB : 0)
        StatTile(title: "Storage", icon: "internaldrive", value: "\(gb(s.diskAvail)) free",
                 detail: "\(gb(s.diskUsed)) used of \(gb(s.diskSize))",
                 fraction: s.diskSize > 0 ? s.diskUsed / s.diskSize : 0)
        if !s.gpuName.isEmpty {
            StatTile(title: "GPU", icon: "square.stack.3d.up", value: pct(s.gpuUtil),
                     detail: "\(s.gpuName)\(s.gpuPower.map { String(format: " · %.0f W", $0) } ?? "")",
                     fraction: s.gpuUtil ?? 0)
            StatTile(title: "VRAM", icon: "rectangle.stack",
                     value: String(format: "%.1f GB", s.vramUsedMB / 1024),
                     detail: String(format: "of %.1f GB", s.vramTotalMB / 1024),
                     fraction: s.vramTotalMB > 0 ? s.vramUsedMB / s.vramTotalMB : 0)
        }
        if s.cpuTemp != nil || s.gpuTemp != nil {
            StatTile(title: "Temperatures", icon: "thermometer.medium", value: "\(deg(s.cpuTemp)) CPU",
                     detail: [s.gpuTemp.map { "GPU \(deg($0))" }, s.nvmeTemp.map { "SSD \(deg($0))" }].compactMap { $0 }.joined(separator: " · "),
                     fraction: s.cpuTemp.map { $0 / 100 })
        }
        if !s.fans.isEmpty {
            StatTile(title: "Fans", icon: "fan", value: "\(s.fans.max() ?? 0) rpm",
                     detail: s.fans.map { "\($0)" }.joined(separator: " · ") + " rpm")
        }
        if let b = s.batPct {
            StatTile(title: "Battery", icon: "battery.75percent", value: "\(b)%", detail: s.batStatus,
                     fraction: nil)
        }
        StatTile(title: "Network", icon: "arrow.up.arrow.down",
                 value: "↓ \(formatSpeed(s.netRxBps))",
                 detail: "↑ \(formatSpeed(s.netTxBps)) · \(formatMbps(s.netRxBps))")
    }
}

// MARK: Cards

struct VolumeRow: View {
    @EnvironmentObject var m: DeckModel
    var body: some View {
        HStack(spacing: 10) {
            Button { Task { await m.act("Mute", ["mute"]) } } label: {
                Image(systemName: m.s.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 20)
            }
            .buttonStyle(.borderless)
            .help(m.s.muted ? "Unmute" : "Mute")
            Slider(value: $m.volume, in: 0...100) { m.sliderEditing(volume: $0) }
            Text("\(Int(m.volume))%").monospacedDigit().frame(width: 42, alignment: .trailing)
        }
    }
}

struct BrightnessRow: View {
    @EnvironmentObject var m: DeckModel
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.max.fill").frame(width: 20).foregroundStyle(.secondary)
            Slider(value: $m.brightness, in: 1...100) { m.sliderEditing(brightness: $0) }
            Text("\(Int(m.brightness))%").monospacedDigit().frame(width: 42, alignment: .trailing)
        }
    }
}

struct SoundDisplayCard: View {
    @EnvironmentObject var m: DeckModel
    var body: some View {
        Card(title: "Sound and display", icon: "slider.horizontal.3") {
            if m.s.can("volume") { VolumeRow() }
            if m.s.can("brightness") && m.s.brightPct != nil { BrightnessRow() }
            if m.s.can("night") {
                Toggle("Night light", isOn: Binding(
                    get: { m.s.night },
                    set: { v in Task { await m.act("Night light", ["night", v ? "on" : "off"]) } }))
            }
            if m.s.can("dnd") {
                Toggle("Do not disturb", isOn: Binding(
                    get: { m.s.dnd },
                    set: { v in Task { await m.act("Do not disturb", ["dnd", v ? "on" : "off"]) } }))
            }
        }
        .toggleStyle(.switch)
    }
}

struct PlayCard: View {
    @EnvironmentObject var m: DeckModel
    @State private var link = ""
    @State private var confirmQuit = false

    var body: some View {
        Card(title: "Open on \(m.hostLabel)", icon: "play.rectangle") {
            TextField("Paste a link, or type to search YouTube", text: $link)
                .textFieldStyle(.roundedBorder)
                .onSubmit(send)
            HStack {
                Picker("Browser", selection: $m.browser) {
                    ForEach(m.s.browsers.isEmpty ? [m.browser] : m.s.browsers, id: \.self) {
                        Text(DeckModel.browserName($0).replacingOccurrences(of: "the default", with: "Default")).tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Button("Paste") { link = NSPasteboard.general.string(forType: .string) ?? link }
                Spacer()
                Button("Open", action: send)
                    .buttonStyle(.borderedProminent)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if m.s.can("unlock") { Toggle("Unlock the screen first", isOn: $m.unlockFirst) }
            if m.browser != "default" {
                Button("Quit \(DeckModel.browserName(m.browser)) on \(m.hostLabel)…") { confirmQuit = true }
                    .buttonStyle(.link)
                    .confirmationDialog("Quit \(DeckModel.browserName(m.browser))?", isPresented: $confirmQuit) {
                        Button("Quit Browser", role: .destructive) {
                            Task { await m.act("Quit browser", ["quit-browser", m.browser]) }
                        }
                    } message: {
                        Text("This closes every window and tab of that browser on \(m.hostLabel).")
                    }
            }
        }
    }

    private func send() {
        let text = link
        Task { if await m.open(text) { link = "" } }
    }
}

struct MediaButtons: View {
    @EnvironmentObject var m: DeckModel
    var body: some View {
        HStack(spacing: 18) {
            Button { Task { await m.act("Previous", ["media", "previous"]) } } label: {
                Image(systemName: "backward.fill")
            }
            Button { Task { await m.act("Play or pause", ["media", "play-pause"]) } } label: {
                Image(systemName: m.s.playStatus == "Playing" ? "pause.fill" : "play.fill").font(.title2)
            }
            Button { Task { await m.act("Next", ["media", "next"]) } } label: {
                Image(systemName: "forward.fill")
            }
        }
        .buttonStyle(.borderless)
        .disabled(m.s.player.isEmpty)
    }
}

struct MediaCard: View {
    @EnvironmentObject var m: DeckModel
    var body: some View {
        Card(title: "Now playing", icon: "music.note") {
            if m.s.player.isEmpty {
                Text("Nothing is playing.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.s.title.isEmpty ? "Unknown title" : m.s.title).lineLimit(2)
                    Text([m.s.artist, m.s.player.capitalized, m.s.playStatus].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            HStack { Spacer(); MediaButtons(); Spacer() }
        }
    }
}

struct PowerCard: View {
    @EnvironmentObject var m: DeckModel
    @Binding var confirmSleep: Bool
    @Binding var confirmShutdown: Bool
    var body: some View {
        let s = m.s
        Card(title: "Power and screen", icon: "bolt") {
            if s.can("profile") {
                Picker("Power mode", selection: Binding(
                    get: { s.profile },
                    set: { v in Task { await m.act("Power mode", ["profile", v]) } })) {
                    Text("Power saver").tag("power-saver")
                    Text("Balanced").tag("balanced")
                    Text("Performance").tag("performance")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } else if !s.profile.isEmpty {
                Text(s.profile == "power-saver" ? "Low Power Mode is on." : "Low Power Mode is off.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if s.can("awake") {
                Toggle("Stay awake", isOn: Binding(
                    get: { s.awake },
                    set: { v in Task { await m.act("Stay awake", ["awake", v ? "on" : "off"]) } }))
                    .toggleStyle(.switch)
                    .help(s.os == "macos" ? "Keeps the Mac and its display awake (caffeinate) until you turn it off."
                          : "Stops the host from sleeping when idle on AC power. Closing the lid still sleeps it.")
            }
            HStack {
                Text(m.screenState).font(.callout).foregroundStyle(.secondary)
                Spacer()
                if !s.loggedIn && s.can("login") {
                    Button { Task { await m.login() } } label: { Label("Log in", systemImage: "person.crop.circle.badge.checkmark") }
                        .disabled(m.busy != nil)
                }
                if s.can("lock") {
                    Button { Task { await m.act("Lock", ["lock"]) } } label: { Label("Lock", systemImage: "lock") }
                }
                if s.can("unlock") {
                    Button { Task { await m.act("Unlock", ["unlock"]) } } label: { Label("Unlock", systemImage: "lock.open") }
                }
            }
            if s.can("sleep") || s.can("shutdown") {
                HStack {
                    if s.can("sleep") {
                        Button(role: .destructive) { confirmSleep = true } label: { Label("Sleep…", systemImage: "moon") }
                    }
                    if s.can("shutdown") {
                        Button(role: .destructive) { confirmShutdown = true } label: { Label("Shut Down…", systemImage: "power") }
                    }
                    Spacer()
                }
            }
        }
    }
}

struct ServicesCard: View {
    @EnvironmentObject var m: DeckModel
    @Binding var editing: HostConfig?
    var body: some View {
        Card(title: "Services", icon: "shippingbox") {
            ForEach(m.s.services) { svc in
                row(name: svc.name, detail: "\(svc.isUser ? "user" : "system") service · \(svc.state)", on: svc.active) {
                    Menu {
                        Button("Restart") { service("restart", svc) }
                        if svc.active { Button("Stop") { service("stop", svc) } }
                        else { Button("Start") { service("start", svc) } }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            ForEach(m.s.containers) { c in
                row(name: c.name, detail: c.status, on: c.running) {
                    Menu {
                        Button("Restart") { docker("restart", c.name) }
                        if c.running { Button("Stop") { docker("stop", c.name) } }
                        else { Button("Start") { docker("start", c.name) } }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            if m.s.containers.isEmpty && m.s.services.isEmpty {
                Text("No containers. Add services to watch in this host's settings.").foregroundStyle(.secondary)
            }
        }
    }

    private func docker(_ verb: String, _ name: String) {
        Task { await m.act("\(verb.capitalized) \(name)", ["docker", verb, name], done: "\(name): \(verb) done.", timeout: 60) }
    }

    private func service(_ verb: String, _ svc: ServiceItem) {
        Task { await m.act("\(verb.capitalized) \(svc.name)", ["service", verb, svc.spec], done: "\(svc.name): \(verb) done.", timeout: 60) }
    }

    private func row<A: View>(name: String, detail: String, on: Bool, @ViewBuilder action: () -> A) -> some View {
        HStack(spacing: 8) {
            Circle().fill(on ? .green : .gray).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            action().controlSize(.small)
        }
    }
}

struct ProcessCard: View {
    @EnvironmentObject var m: DeckModel
    var body: some View {
        Card(title: "Busiest processes", icon: "list.number") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow {
                    Text("Process"); Text("CPU").gridColumnAlignment(.trailing); Text("Memory").gridColumnAlignment(.trailing)
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(Array(m.s.procs.enumerated()), id: \.offset) { _, p in
                    GridRow {
                        Text(p.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text(String(format: "%.1f%%", p.cpu)).monospacedDigit()
                        Text(String(format: "%.1f%%", p.mem)).monospacedDigit()
                    }
                }
            }
            Text("CPU is the share of one core.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct MessageCard: View {
    @EnvironmentObject var m: DeckModel
    @State private var text = ""
    var body: some View {
        Card(title: "Send a message", icon: "bell") {
            Text("Shows as a notification on \(m.hostLabel)'s screen.").font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField("Message", text: $text).textFieldStyle(.roundedBorder).onSubmit(send)
                Button("Send", action: send).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let from = "Message from \(Host.current().localizedName ?? "Hostdeck")"
        Task { if await m.act("Message", ["notify", t, from], done: "Message sent.") { text = "" } }
    }
}

struct SystemCard: View {
    @EnvironmentObject var m: DeckModel
    var body: some View {
        let s = m.s
        Card(title: "System", icon: "info.circle") {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                row("System", s.distro)
                row("Kernel", s.kernel + (s.arch.isEmpty ? "" : " · \(s.arch)"))
                if !s.desktop.isEmpty { row("Desktop", s.desktop) }
                row("Address", s.ip)
                if !s.vpn.isEmpty { row("Tailscale", s.vpn) }
                row("Uptime", uptimeText(s.uptime))
            }
            .font(.callout)
            .textSelection(.enabled)
        }
    }
    @ViewBuilder private func row(_ k: String, _ v: String) -> some View {
        if !v.isEmpty {
            GridRow {
                Text(k).foregroundStyle(.secondary)
                Text(v).lineLimit(1)
            }
        }
    }
}

// MARK: Hosts

struct HostEditor: View {
    @EnvironmentObject var m: DeckModel
    @Environment(\.dismiss) private var dismiss
    let host: HostConfig?

    @State private var name = ""
    @State private var target = ""
    @State private var services = ""
    @State private var checks = ""
    @State private var testing = false
    @State private var testResult: String?
    @State private var refreshInterval = 3.0
    private let sshHosts = SSHConfig.hosts()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(host == nil ? "Add a host" : "Edit \(host!.name)")
                .font(.title3.weight(.semibold))
                .padding([.horizontal, .top], 20)
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("Office PC"))
                    HStack {
                        TextField("SSH host", text: $target, prompt: Text("my-server or user@192.168.1.20"))
                        Menu("From SSH config") {
                            Button("This computer (no SSH)") { target = "local"; if name.isEmpty { name = Host.current().localizedName ?? "This Mac" } }
                            if !sshHosts.isEmpty { Divider() }
                            ForEach(sshHosts, id: \.self) { h in
                                Button(h) { target = h; if name.isEmpty { name = h } }
                            }
                        }
                        .fixedSize()
                    }
                    HStack {
                        Button(testing ? "Testing…" : "Test Connection") { Task { await test() } }
                            .disabled(testing || !SSH.isValidTarget(target))
                        if let r = testResult { Text(r).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                } footer: {
                    Text("Hostdeck runs `ssh <host> bash -s` with your own SSH config and keys. It never asks for or stores a password, so the host must accept your key.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    TextField("Services", text: $services, prompt: Text("user:syncthing docker.service"), axis: .vertical)
                        .lineLimit(1...3)
                } header: { Text("Services to show") } footer: {
                    Text("Linux: systemd units, `user:` for your own (`systemctl --user`). macOS: launchd labels. Separate with spaces.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    TextField("Checks", text: $checks, prompt: Text("Photos = http://127.0.0.1:2283/api/server/ping"), axis: .vertical)
                        .lineLimit(2...6)
                        .font(.system(.body, design: .monospaced))
                } header: { Text("Health checks") } footer: {
                    Text("One per line, `Name = URL`. URLs are checked from the host itself: http(s)://…, tcp://host:port, systemd://unit, systemd-user://unit or launchd://label.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("App") {
                    Picker("Refresh every", selection: $refreshInterval) {
                        Text("2 seconds").tag(2.0)
                        Text("3 seconds").tag(3.0)
                        Text("5 seconds").tag(5.0)
                        Text("10 seconds").tag(10.0)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(host == nil ? "Add" : "Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || !SSH.isValidTarget(target))
            }
            .padding(16)
        }
        .frame(width: 560, height: 620)
        .onAppear {
            refreshInterval = m.interval
            guard let h = host else { return }
            name = h.name
            target = h.target
            services = h.services.joined(separator: " ")
            checks = h.checks.map { "\($0.name) = \($0.url)" }.joined(separator: "\n")
        }
    }

    private func parsedChecks() -> [HealthCheck] {
        checks.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, !parts[1].isEmpty { return HealthCheck(name: parts[0].isEmpty ? parts[1] : parts[0], url: parts[1]) }
            let u = line.trimmingCharacters(in: .whitespaces)
            return u.isEmpty ? nil : HealthCheck(name: u, url: u)
        }
    }

    private func save() {
        var h = host ?? HostConfig(name: "", target: "")
        h.name = name.trimmingCharacters(in: .whitespaces)
        h.target = target.trimmingCharacters(in: .whitespaces)
        h.services = services.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "," }).map(String.init)
        h.checks = parsedChecks()
        m.interval = refreshInterval
        if host == nil { m.addHost(h) } else { m.updateHost(h) }
        dismiss()
    }

    private func test() async {
        testing = true
        testResult = nil
        let r = await SSH.run(target: target.trimmingCharacters(in: .whitespaces), script: "uname -sr; hostname\n", timeout: 12)
        testing = false
        testResult = r.ok ? "Connected: " + r.out.split(separator: "\n").joined(separator: " · ") : (r.err.isEmpty ? "Failed (exit \(r.code))." : r.err)
    }
}

// MARK: Menu bar panel

struct MenuPanel: View {
    @EnvironmentObject var m: DeckModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Circle().fill(m.online ? .green : .red).frame(width: 8, height: 8)
                if m.hosts.count > 1 {
                    Picker("Host", selection: $m.selectedID) {
                        ForEach(m.hosts) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                } else {
                    Text(m.hostLabel).font(.headline)
                }
                Spacer()
                Text(m.online ? m.screenState : "Offline")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if m.current == nil {
                Text("No hosts yet.").font(.caption).foregroundStyle(.secondary)
            } else if m.online {
                Text(summary).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if m.s.can("volume") { VolumeRow() }
                if m.s.can("brightness") && m.s.brightPct != nil { BrightnessRow() }
                if m.s.can("media") && !m.s.player.isEmpty {
                    Text(m.s.title.isEmpty ? "Unknown title" : m.s.title).font(.callout).lineLimit(1)
                    HStack { Spacer(); MediaButtons(); Spacer() }
                }
                HStack {
                    if m.showsLockButton {
                        Button(m.lockButtonTitle) { Task { await m.lockButton() } }
                            .disabled(m.busy != nil)
                    }
                    Spacer()
                    if m.busy != nil { ProgressView().controlSize(.small) }
                }
            } else {
                Text(m.lastError.isEmpty ? "Connecting…" : m.lastError)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            Divider()
            HStack {
                Button("Open Hostdeck") { MainWindow.show() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 320)
    }

    private var summary: String {
        var parts = ["CPU \(pct(m.s.cpuPct))"]
        if m.s.cpuTemp != nil { parts.append(deg(m.s.cpuTemp)) }
        parts.append("RAM \(gb((m.s.memTotalKB - m.s.memAvailKB) * 1024))")
        if !m.s.gpuName.isEmpty { parts.append("GPU \(pct(m.s.gpuUtil)) \(deg(m.s.gpuTemp))") }
        return parts.joined(separator: " · ")
    }
}
