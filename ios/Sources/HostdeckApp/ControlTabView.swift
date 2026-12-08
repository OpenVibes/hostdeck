import SwiftUI
import UIKit
#if canImport(HostdeckKit)
import HostdeckKit
#endif

struct ControlTabView: View {
    @EnvironmentObject var m: DeckModel
    @Binding var editingHost: HostConfig?
    @State private var confirmSleep = false
    @State private var confirmShutdown = false

    private let statCols = [GridItem(.adaptive(minimum: 155), spacing: 10)]
    private let cardCols = [GridItem(.adaptive(minimum: 320), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if !m.online {
                    offlineBanner
                }

                LazyVGrid(columns: statCols, spacing: 10) {
                    statsGrid
                }

                LazyVGrid(columns: cardCols, spacing: 12) {
                    cardsGrid
                }
            }
            .padding(14)
            .disabled(!m.online)
            .opacity(m.online ? 1.0 : 0.55)
        }
        .refreshable {
            await m.refresh()
        }
        .confirmationDialog("Put \(m.hostLabel) to sleep?", isPresented: $confirmSleep, titleVisibility: .visible) {
            Button("Sleep", role: .destructive) {
                Task { await m.act("Sleep", ["sleep"], done: "Sleep requested on \(m.hostLabel).") }
            }
        } message: {
            Text("You may not be able to wake it remotely: someone may need to open the lid or press a key.")
        }
        .confirmationDialog("Shut down \(m.hostLabel)?", isPresented: $confirmShutdown, titleVisibility: .visible) {
            Button("Shut Down", role: .destructive) {
                Task { await m.act("Shut down", ["shutdown"], done: "Shutdown requested on \(m.hostLabel).") }
            }
        } message: {
            Text("Everything running on \(m.hostLabel) will stop and you won't be able to turn it back on from here.")
        }
    }

    private var offlineBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .foregroundStyle(HDTheme.red)
            Text("Connection lost — showing last known state. \(m.lastError)")
                .font(.caption)
                .foregroundStyle(HDTheme.text)
                .lineLimit(2)
            Spacer()
        }
        .padding(11)
        .background(HDTheme.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HDTheme.red.opacity(0.35)))
    }

    @ViewBuilder
    private var statsGrid: some View {
        let s = m.s
        HDStatTile(
            title: "CPU",
            icon: "cpu",
            value: pct(s.cpuPct),
            detail: "Load \(s.load.split(separator: " ").first ?? "—") · \(s.ncpu) threads",
            fraction: s.cpuPct ?? 0
        )
        HDStatTile(
            title: "Memory",
            icon: "memorychip",
            value: gb((s.memTotalKB - s.memAvailKB) * 1024),
            detail: "of \(gb(s.memTotalKB * 1024)) · swap \(gb((s.swapTotalKB - s.swapFreeKB) * 1024))",
            fraction: s.memTotalKB > 0 ? (s.memTotalKB - s.memAvailKB) / s.memTotalKB : 0
        )
        HDStatTile(
            title: "Storage",
            icon: "internaldrive",
            value: "\(gb(s.diskAvail)) free",
            detail: "\(gb(s.diskUsed)) used of \(gb(s.diskSize))",
            fraction: s.diskSize > 0 ? s.diskUsed / s.diskSize : 0
        )
        if !s.gpuName.isEmpty {
            HDStatTile(
                title: "GPU",
                icon: "square.stack.3d.up",
                value: pct(s.gpuUtil),
                detail: "\(s.gpuName)\(s.gpuPower.map { String(format: " · %.0f W", $0) } ?? "")",
                fraction: s.gpuUtil ?? 0
            )
            HDStatTile(
                title: "VRAM",
                icon: "rectangle.stack",
                value: String(format: "%.1f GB", s.vramUsedMB / 1024),
                detail: String(format: "of %.1f GB", s.vramTotalMB / 1024),
                fraction: s.vramTotalMB > 0 ? s.vramUsedMB / s.vramTotalMB : 0
            )
        }
        if s.cpuTemp != nil || s.gpuTemp != nil {
            HDStatTile(
                title: "Temps",
                icon: "thermometer.medium",
                value: "\(deg(s.cpuTemp)) CPU",
                detail: [s.gpuTemp.map { "GPU \(deg($0))" }, s.nvmeTemp.map { "SSD \(deg($0))" }].compactMap { $0 }.joined(separator: " · "),
                fraction: s.cpuTemp.map { $0 / 100.0 }
            )
        }
        if !s.fans.isEmpty {
            HDStatTile(
                title: "Fans",
                icon: "fan",
                value: "\(s.fans.max() ?? 0) rpm",
                detail: s.fans.map(String.init).joined(separator: " · ") + " rpm"
            )
        }
        if let b = s.batPct {
            HDStatTile(
                title: "Battery",
                icon: "battery.75percent",
                value: "\(b)%",
                detail: s.batStatus.isEmpty ? "Battery" : s.batStatus,
                fraction: Double(b) / 100.0
            )
        }
        HDStatTile(
            title: "Network",
            icon: "arrow.up.arrow.down",
            value: "↓ \(formatSpeed(s.netRxBps))",
            detail: "↑ \(formatSpeed(s.netTxBps)) · \(formatMbps(s.netRxBps))"
        )
    }

    @ViewBuilder
    private var cardsGrid: some View {
        let s = m.s
        if s.can("volume") || s.can("brightness") || s.can("night") || s.can("dnd") {
            SoundDisplayCard()
        }
        if s.can("open") {
            OpenLinkCard()
        }
        if s.can("media") {
            NowPlayingCard()
        }
        PowerScreenCard(confirmSleep: $confirmSleep, confirmShutdown: $confirmShutdown)
        if s.can("docker") || !s.services.isEmpty || s.can("services") {
            ServicesContainersCard(editingHost: $editingHost)
        }
        ProcessesCard()
        if s.can("notify") {
            SendMessageCard()
        }
        SystemInfoCard()
    }
}

// MARK: - Control Cards

private struct SoundDisplayCard: View {
    @EnvironmentObject var m: DeckModel

    var body: some View {
        HDCard(title: "Sound & Display", icon: "slider.horizontal.3") {
            if m.s.can("volume") {
                HStack(spacing: 10) {
                    Button {
                        Task { await m.act("Mute", ["mute"]) }
                    } label: {
                        Image(systemName: m.s.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .foregroundStyle(m.s.muted ? HDTheme.red : HDTheme.lime)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)

                    Slider(value: $m.volume, in: 0...100) { editing in
                        m.sliderEditing(volume: editing)
                    }
                    .tint(HDTheme.lime)

                    Text("\(Int(m.volume))%")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(HDTheme.muted)
                        .frame(width: 40, alignment: .trailing)
                }
            }

            if m.s.can("brightness"), m.s.brightPct != nil {
                HStack(spacing: 10) {
                    Image(systemName: "sun.max.fill")
                        .foregroundStyle(HDTheme.amber)
                        .frame(width: 28, height: 28)
                    Slider(value: $m.brightness, in: 1...100) { editing in
                        m.sliderEditing(brightness: editing)
                    }
                    .tint(HDTheme.cyan)
                    Text("\(Int(m.brightness))%")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(HDTheme.muted)
                        .frame(width: 40, alignment: .trailing)
                }
            }

            if m.s.can("night") {
                Toggle("Night light", isOn: Binding(
                    get: { m.s.night },
                    set: { v in Task { await m.act("Night light", ["night", v ? "on" : "off"]) } }
                ))
                .font(.subheadline)
                .foregroundStyle(HDTheme.text)
                .tint(HDTheme.lime)
            }

            if m.s.can("dnd") {
                Toggle("Do Not Disturb", isOn: Binding(
                    get: { m.s.dnd },
                    set: { v in Task { await m.act("Do Not Disturb", ["dnd", v ? "on" : "off"]) } }
                ))
                .font(.subheadline)
                .foregroundStyle(HDTheme.text)
                .tint(HDTheme.lime)
            }
        }
    }
}

private struct OpenLinkCard: View {
    @EnvironmentObject var m: DeckModel
    @State private var link = ""
    @State private var confirmQuit = false

    var body: some View {
        HDCard(title: "Open on \(m.hostLabel)", icon: "play.rectangle.fill") {
            TextField("Paste a URL or search YouTube…", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(send)
                .padding(10)
                .background(HDTheme.inputBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HDTheme.line2))
                .foregroundStyle(HDTheme.text)

            HStack(spacing: 8) {
                Menu {
                    ForEach(m.s.browsers.isEmpty ? [m.browser] : m.s.browsers, id: \.self) { b in
                        Button {
                            m.browser = b
                        } label: {
                            HStack {
                                Text(LinkResolver.browserName(b).replacingOccurrences(of: "the default", with: "Default"))
                                if m.browser == b { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "safari")
                        Text(LinkResolver.browserName(m.browser).replacingOccurrences(of: "the default browser", with: "Default"))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                }
                .buttonStyle(HDSecondaryButtonStyle())

                Button("Paste") {
                    if let str = UIPasteboard.general.string { link = str }
                }
                .buttonStyle(HDSecondaryButtonStyle())

                Spacer()

                Button("Open", action: send)
                    .buttonStyle(HDPrimaryButtonStyle())
                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if m.s.can("unlock") {
                Toggle("Unlock screen first", isOn: $m.unlockFirst)
                    .font(.subheadline)
                    .foregroundStyle(HDTheme.text)
                    .tint(HDTheme.lime)
            }

            if m.browser != "default" && m.s.can("quit-browser") {
                Button {
                    confirmQuit = true
                } label: {
                    Label("Quit \(LinkResolver.browserName(m.browser))", systemImage: "xmark.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(HDTheme.red)
                }
                .buttonStyle(.plain)
                .confirmationDialog("Quit \(LinkResolver.browserName(m.browser)) on \(m.hostLabel)?", isPresented: $confirmQuit, titleVisibility: .visible) {
                    Button("Quit Browser", role: .destructive) {
                        Task { await m.act("Quit browser", ["quit-browser", m.browser]) }
                    }
                } message: {
                    Text("Closes all open windows and tabs of \(LinkResolver.browserName(m.browser)) on \(m.hostLabel).")
                }
            }
        }
    }

    private func send() {
        let raw = link
        Task {
            if await m.open(raw) { link = "" }
        }
    }
}

private struct NowPlayingCard: View {
    @EnvironmentObject var m: DeckModel

    var body: some View {
        HDCard(title: "Now Playing", icon: "music.note") {
            if m.s.player.isEmpty {
                Text("Nothing is currently playing.")
                    .font(.subheadline)
                    .foregroundStyle(HDTheme.muted)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.s.title.isEmpty ? "Unknown title" : m.s.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HDTheme.text)
                        .lineLimit(2)
                    Text([m.s.artist, m.s.player.capitalized, m.s.playStatus].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(HDTheme.muted)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 16) {
                Spacer()
                Button {
                    Task { await m.act("Previous", ["media", "previous"]) }
                } label: {
                    Image(systemName: "backward.fill")
                        .frame(width: 42, height: 38)
                }
                .buttonStyle(HDSecondaryButtonStyle())

                Button {
                    Task { await m.act("Play / Pause", ["media", "play-pause"]) }
                } label: {
                    Image(systemName: m.s.playStatus == "Playing" ? "pause.fill" : "play.fill")
                        .frame(width: 52, height: 38)
                }
                .buttonStyle(HDPrimaryButtonStyle())

                Button {
                    Task { await m.act("Next", ["media", "next"]) }
                } label: {
                    Image(systemName: "forward.fill")
                        .frame(width: 42, height: 38)
                }
                .buttonStyle(HDSecondaryButtonStyle())
                Spacer()
            }
            .disabled(m.s.player.isEmpty)
        }
    }
}

private struct PowerScreenCard: View {
    @EnvironmentObject var m: DeckModel
    @Binding var confirmSleep: Bool
    @Binding var confirmShutdown: Bool

    var body: some View {
        let s = m.s
        HDCard(title: "Power & Screen", icon: "bolt.fill") {
            if s.can("profile") {
                Picker("Power Mode", selection: Binding(
                    get: { s.profile.isEmpty ? "balanced" : s.profile },
                    set: { v in Task { await m.act("Power mode", ["profile", v]) } }
                )) {
                    Text("Saver").tag("power-saver")
                    Text("Balanced").tag("balanced")
                    Text("Perform").tag("performance")
                }
                .pickerStyle(.segmented)
            } else if !s.profile.isEmpty {
                Text(s.profile == "power-saver" ? "Low Power Mode is on." : "Low Power Mode is off.")
                    .font(.caption)
                    .foregroundStyle(HDTheme.muted)
            }

            if s.can("awake") {
                Toggle("Stay awake", isOn: Binding(
                    get: { s.awake },
                    set: { v in Task { await m.act("Stay awake", ["awake", v ? "on" : "off"]) } }
                ))
                .font(.subheadline)
                .foregroundStyle(HDTheme.text)
                .tint(HDTheme.lime)
            }

            HStack(spacing: 8) {
                Text(m.screenState)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(HDTheme.muted)
                Spacer()
                if !s.loggedIn && s.can("login") {
                    Button {
                        Task { await m.login() }
                    } label: {
                        Label("Log in", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .buttonStyle(HDSecondaryButtonStyle())
                }
                if s.can("lock") {
                    Button {
                        Task { await m.act("Lock", ["lock"]) }
                    } label: {
                        Label("Lock", systemImage: "lock")
                    }
                    .buttonStyle(HDSecondaryButtonStyle())
                }
                if s.can("unlock") {
                    Button {
                        Task { await m.act("Unlock", ["unlock"]) }
                    } label: {
                        Label("Unlock", systemImage: "lock.open")
                    }
                    .buttonStyle(HDSecondaryButtonStyle())
                }
            }

            if s.can("sleep") || s.can("shutdown") {
                HStack(spacing: 10) {
                    if s.can("sleep") {
                        Button {
                            confirmSleep = true
                        } label: {
                            Label("Sleep…", systemImage: "moon.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(HDDangerButtonStyle())
                    }
                    if s.can("shutdown") {
                        Button {
                            confirmShutdown = true
                        } label: {
                            Label("Shut Down…", systemImage: "power")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(HDDangerButtonStyle())
                    }
                }
            }
        }
    }
}

private struct ServicesContainersCard: View {
    @EnvironmentObject var m: DeckModel
    @Binding var editingHost: HostConfig?

    var body: some View {
        HDCard(title: "Services & Containers", icon: "shippingbox.fill") {
            if m.s.services.isEmpty && m.s.containers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No Docker containers or watched services.")
                        .font(.subheadline)
                        .foregroundStyle(HDTheme.muted)
                    if let cur = m.current {
                        Button("Configure Watched Services…") {
                            editingHost = cur
                        }
                        .buttonStyle(HDSecondaryButtonStyle())
                    }
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(m.s.services) { svc in
                        itemRow(
                            name: svc.name,
                            detail: "\(svc.isUser ? "user" : "system") service · \(svc.state)",
                            running: svc.active,
                            onRestart: { service("restart", svc) },
                            onToggle: { service(svc.active ? "stop" : "start", svc) }
                        )
                    }
                    ForEach(m.s.containers) { c in
                        itemRow(
                            name: c.name,
                            detail: c.status,
                            running: c.running,
                            onRestart: { docker("restart", c.name) },
                            onToggle: { docker(c.running ? "stop" : "start", c.name) }
                        )
                    }
                }
            }
        }
    }

    private func itemRow(
        name: String,
        detail: String,
        running: Bool,
        onRestart: @escaping () -> Void,
        onToggle: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(running ? HDTheme.lime : Color.gray)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HDTheme.text)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(HDTheme.muted)
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                Button {
                    onRestart()
                } label: {
                    Label("Restart", systemImage: "arrow.clockwise")
                }
                Button(role: running ? .destructive : nil) {
                    onToggle()
                } label: {
                    Label(running ? "Stop" : "Start", systemImage: running ? "stop.fill" : "play.fill")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(HDTheme.cyan)
                    .padding(4)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func docker(_ verb: String, _ name: String) {
        Task { await m.act("\(verb.capitalized) \(name)", ["docker", verb, name], done: "\(name): \(verb) done.", timeout: 60) }
    }

    private func service(_ verb: String, _ svc: ServiceItem) {
        Task { await m.act("\(verb.capitalized) \(svc.name)", ["service", verb, svc.spec], done: "\(svc.name): \(verb) done.", timeout: 60) }
    }
}

private struct ProcessesCard: View {
    @EnvironmentObject var m: DeckModel

    var body: some View {
        HDCard(title: "Busiest Processes", icon: "list.number") {
            if m.s.procs.isEmpty {
                Text("No process snapshot.")
                    .font(.subheadline)
                    .foregroundStyle(HDTheme.muted)
            } else {
                VStack(spacing: 6) {
                    HStack {
                        Text("Process").frame(maxWidth: .infinity, alignment: .leading)
                        Text("CPU").frame(width: 58, alignment: .trailing)
                        Text("RAM").frame(width: 58, alignment: .trailing)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(HDTheme.muted)

                    ForEach(Array(m.s.procs.enumerated()), id: \.offset) { _, p in
                        HStack {
                            Text(p.name)
                                .font(.subheadline)
                                .foregroundStyle(HDTheme.text)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(String(format: "%.1f%%", p.cpu))
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(p.cpu > 50 ? HDTheme.amber : HDTheme.text)
                                .frame(width: 58, alignment: .trailing)
                            Text(String(format: "%.1f%%", p.mem))
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(HDTheme.muted)
                                .frame(width: 58, alignment: .trailing)
                        }
                        .padding(.vertical, 2)
                    }
                }
                Text("CPU % is share of a single core.")
                    .font(.caption2)
                    .foregroundStyle(HDTheme.muted)
            }
        }
    }
}

private struct SendMessageCard: View {
    @EnvironmentObject var m: DeckModel
    @State private var text = ""

    var body: some View {
        HDCard(title: "Send Notification", icon: "bell.badge.fill") {
            Text("Displays an on-screen desktop notification on \(m.hostLabel).")
                .font(.caption)
                .foregroundStyle(HDTheme.muted)

            HStack(spacing: 8) {
                TextField("Message…", text: $text)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(10)
                    .background(HDTheme.inputBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HDTheme.line2))
                    .foregroundStyle(HDTheme.text)

                Button("Send", action: send)
                    .buttonStyle(HDPrimaryButtonStyle())
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func send() {
        let msg = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty else { return }
        let from = "Message from \(UIDevice.current.name)"
        Task {
            if await m.act("Message", ["notify", msg, from], done: "Notification sent to \(m.hostLabel).") {
                text = ""
            }
        }
    }
}

private struct SystemInfoCard: View {
    @EnvironmentObject var m: DeckModel

    var body: some View {
        let s = m.s
        HDCard(title: "System Info", icon: "info.circle.fill") {
            VStack(spacing: 7) {
                infoRow("OS", s.distro)
                infoRow("Kernel", s.kernel + (s.arch.isEmpty ? "" : " · \(s.arch)"))
                if !s.desktop.isEmpty { infoRow("Desktop", s.desktop) }
                infoRow("IP Address", s.ip)
                if !s.vpn.isEmpty { infoRow("Tailscale", s.vpn) }
                infoRow("Uptime", uptimeText(s.uptime))
            }
            .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private func infoRow(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(HDTheme.muted)
                    .frame(width: 82, alignment: .leading)
                Text(value)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(HDTheme.text)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
        }
    }
}
