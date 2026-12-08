import SwiftUI
#if canImport(HostdeckKit)
import HostdeckKit
#endif

struct RootView: View {
    @EnvironmentObject var m: DeckModel
    @State private var addingHost = false
    @State private var editingHost: HostConfig?
    @State private var showingKeySheet = false

    var body: some View {
        ZStack {
            HDAuroraBackground()

            if m.hosts.isEmpty {
                WelcomeScreen(
                    addingHost: $addingHost,
                    showingKeySheet: $showingKeySheet
                )
            } else {
                VStack(spacing: 0) {
                    hostPillStrip
                    selectedHostHeader
                    if m.everLoaded {
                        tabBar
                    }
                    Divider().overlay(HDTheme.line)
                    contentArea
                }
            }
        }
        .sheet(isPresented: $addingHost) {
            HostEditorSheet(host: nil)
                .environmentObject(m)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $editingHost) { h in
            HostEditorSheet(host: h)
                .environmentObject(m)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showingKeySheet) {
            SSHKeySheet()
                .environmentObject(m)
                .preferredColorScheme(.dark)
        }
        .overlay(alignment: .bottom) {
            toastOverlay
        }
        .animation(.easeInOut(duration: 0.22), value: m.notice)
    }

    // MARK: - Host Switcher Pill Strip

    private var hostPillStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(m.hosts) { h in
                    let isSelected = (h.id == m.selectedID)
                    Button {
                        m.selectedID = h.id
                    } label: {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(statusDotColor(for: h))
                                .frame(width: 8, height: 8)
                            Image(systemName: osIcon(m.osByHost[h.id] ?? ""))
                                .font(.caption)
                                .foregroundStyle(isSelected ? HDTheme.text : HDTheme.muted)
                            Text(h.name)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? HDTheme.text : HDTheme.muted)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            isSelected ? Color.white.opacity(0.09) : HDTheme.panel.opacity(0.8),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? HDTheme.lime.opacity(0.65) : HDTheme.line, lineWidth: isSelected ? 1.3 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            editingHost = h
                        } label: {
                            Label("Edit Host", systemImage: "slider.horizontal.3")
                        }
                        Button(role: .destructive) {
                            m.removeHost(h.id)
                        } label: {
                            Label("Remove Host", systemImage: "trash")
                        }
                    }
                }

                Button {
                    addingHost = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("Add")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HDTheme.cyan)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(HDTheme.cyan.opacity(0.11), in: Capsule())
                    .overlay(Capsule().strokeBorder(HDTheme.cyan.opacity(0.32), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
    }

    // MARK: - Header Bar

    private var selectedHostHeader: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(m.online ? HDTheme.lime : (m.everLoaded || !m.lastError.isEmpty ? HDTheme.red : Color.gray))
                .frame(width: 10, height: 10)
                .shadow(color: m.online ? HDTheme.lime.opacity(0.6) : .clear, radius: 5)

            VStack(alignment: .leading, spacing: 1) {
                Text(m.hostLabel)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(HDTheme.text)
                    .lineLimit(1)
                Text(subtitleText)
                    .font(.caption)
                    .foregroundStyle(HDTheme.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if m.busy != nil || m.loadingTab != nil {
                ProgressView()
                    .tint(HDTheme.lime)
                    .scaleEffect(0.85)
            }

            if m.everLoaded && m.showsLockButton {
                Button {
                    Task { await m.lockButton() }
                } label: {
                    Label(m.lockButtonTitle, systemImage: m.lockButtonIcon)
                        .labelStyle(.titleAndIcon)
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(HDSecondaryButtonStyle())
                .disabled(!m.online || m.busy != nil)
            }

            Button {
                showingKeySheet = true
            } label: {
                Image(systemName: "key.fill")
                    .font(.subheadline)
                    .frame(width: 34, height: 34)
                    .background(HDTheme.panel2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HDTheme.line2))
                    .foregroundStyle(HDTheme.cyan)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("SSH Key and Trusted Hosts")

            if let cur = m.current {
                Button {
                    editingHost = cur
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline)
                        .frame(width: 34, height: 34)
                        .background(HDTheme.panel2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HDTheme.line2))
                        .foregroundStyle(HDTheme.text)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit Host")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - OS-Adaptive Tab Strip

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(m.tabs) { tab in
                    let active = (m.selectedTab == tab)
                    Button {
                        m.selectedTab = tab
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(.caption.weight(.semibold))
                            Text(tab.rawValue)
                                .font(.subheadline.weight(active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? HDTheme.text : HDTheme.muted)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .overlay(alignment: .bottom) {
                            if active {
                                Capsule()
                                    .fill(HDTheme.lime)
                                    .frame(height: 2.5)
                                    .padding(.horizontal, 8)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }

                if (m.s.cpuTemp ?? 0) >= 90 || (m.s.gpuTemp ?? 0) >= 90 {
                    Button {
                        m.selectedTab = .serverCheck
                    } label: {
                        Label("90°C+", systemImage: "flame.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(HDTheme.red)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(HDTheme.red.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
        }
    }

    // MARK: - Tab Content / Offline View

    @ViewBuilder
    private var contentArea: some View {
        if !m.everLoaded {
            offlineState
        } else {
            switch m.selectedTab {
            case .control:
                ControlTabView(editingHost: $editingHost)
            case .serverCheck:
                HealthTabView()
            case .packets:
                NetworkTabView()
            case .usb:
                USBTabView()
            }
        }
    }

    private var offlineState: some View {
        ScrollView {
            VStack(spacing: 14) {
                Spacer(minLength: 48)
                if m.lastError.isEmpty {
                    ProgressView()
                        .tint(HDTheme.lime)
                        .scaleEffect(1.15)
                    Text("Connecting to \(m.current?.target ?? "")…")
                        .font(.subheadline)
                        .foregroundStyle(HDTheme.muted)
                } else {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 40))
                        .foregroundStyle(HDTheme.red)
                    Text("Can't reach \(m.hostLabel)")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(HDTheme.text)
                    Text(m.lastError)
                        .font(.subheadline)
                        .foregroundStyle(HDTheme.muted)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .padding(.horizontal, 20)

                    HStack(spacing: 10) {
                        Button("Try Again") {
                            Task { await m.refresh() }
                        }
                        .buttonStyle(HDPrimaryButtonStyle())

                        Button {
                            showingKeySheet = true
                        } label: {
                            Label("SSH Key", systemImage: "key.fill")
                        }
                        .buttonStyle(HDSecondaryButtonStyle())
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .refreshable {
            await m.refresh()
        }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if let n = m.notice {
            Text(n)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(HDTheme.text)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(red: 0x1C / 255.0, green: 0x20 / 255.0, blue: 0x2B / 255.0), in: Capsule())
                .overlay(Capsule().strokeBorder(HDTheme.line2, lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { m.notice = nil }
        }
    }

    private var subtitleText: String {
        guard m.everLoaded else { return "Connecting to \(m.current?.target ?? "")…" }
        guard m.online else { return "Offline" }
        var parts = [m.s.host, "up \(uptimeText(m.s.uptime))"]
        if !m.s.ip.isEmpty { parts.append(m.s.ip) }
        if !m.s.wifiSSID.isEmpty { parts.append("\(m.s.wifiSSID) \(m.s.wifiSignal) dBm") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func statusDotColor(for h: HostConfig) -> Color {
        if h.id == m.selectedID {
            return m.online ? HDTheme.lime : (m.everLoaded || !m.lastError.isEmpty ? HDTheme.red : Color.gray)
        }
        switch m.reach[h.id] {
        case true?: return HDTheme.lime
        case false?: return HDTheme.red
        default: return Color.gray
        }
    }
}

// MARK: - Welcome Screen

private struct WelcomeScreen: View {
    @EnvironmentObject var m: DeckModel
    @Binding var addingHost: Bool
    @Binding var showingKeySheet: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 24)

                // Brand Icon
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(HDTheme.cardGradient)
                        .frame(width: 84, height: 84)
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(HDTheme.line2, lineWidth: 1.2)
                        )
                    Image(systemName: "server.rack")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [HDTheme.lime, HDTheme.cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }

                VStack(spacing: 8) {
                    Text("Hostdeck")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(HDTheme.text)
                    Text("Control your Linux & Mac machines directly over SSH. Keys stay in your iPhone or iPad Keychain — no relay server, no passwords.")
                        .font(.subheadline)
                        .foregroundStyle(HDTheme.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                }

                // Device SSH Public Key Card
                HDCard(title: "Step 1 · Authorize This Device's SSH Key", icon: "key.fill") {
                    Text("Add this public key to `~/.ssh/authorized_keys` on your Linux or Mac host, or import an existing OpenSSH key.")
                        .font(.caption)
                        .foregroundStyle(HDTheme.muted)

                    Text(m.publicKeyLine)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(HDTheme.cyan)
                        .lineLimit(3)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(HDTheme.inputBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HDTheme.line))

                    HStack(spacing: 8) {
                        Button {
                            m.copyToClipboard(m.publicKeyLine, message: "Copied SSH public key.")
                        } label: {
                            Label("Copy Public Key", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(HDSecondaryButtonStyle())

                        Button {
                            showingKeySheet = true
                        } label: {
                            Label("Import / Manage Key", systemImage: "key.horizontal")
                        }
                        .buttonStyle(HDSecondaryButtonStyle())
                    }
                }
                .frame(maxWidth: 520)

                // Primary Actions
                VStack(spacing: 10) {
                    Button {
                        addingHost = true
                    } label: {
                        Label("Add SSH Host", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(HDPrimaryButtonStyle())

                    Button {
                        m.addDemoHosts()
                    } label: {
                        Label("Try Demo Hosts (Linux & Mac)", systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(HDSecondaryButtonStyle())
                }
                .frame(maxWidth: 520)

                Spacer(minLength: 24)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        }
    }
}
