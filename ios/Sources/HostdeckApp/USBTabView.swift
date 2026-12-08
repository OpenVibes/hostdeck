import SwiftUI
#if canImport(HostdeckKit)
import HostdeckKit
#endif

struct USBTabView: View {
    @EnvironmentObject var m: DeckModel
    @State private var showHubs = false

    var body: some View {
        ScrollView {
            VStack(spacing: 13) {
                if let err = m.tabError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(HDTheme.red)
                        Text(err).font(.caption).foregroundStyle(HDTheme.text)
                        Spacer()
                    }
                    .padding(11)
                    .background(HDTheme.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if let data = m.usbData {
                    let visibleDevices = data.connected.filter { showHubs || !$0.isHub }
                    let externalCount = data.connected.filter { !$0.isHub }.count

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(externalCount) USB device(s) connected")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(HDTheme.text)
                            Text("\(data.events24h.count) event(s) in last 24h")
                                .font(.caption)
                                .foregroundStyle(HDTheme.muted)
                        }
                        Spacer()
                        Toggle("Hubs", isOn: $showHubs)
                            .labelsHidden()
                            .tint(HDTheme.lime)
                        Text("Hubs")
                            .font(.caption)
                            .foregroundStyle(HDTheme.muted)
                    }

                    HDCard(title: "Connected USB Devices", icon: "cable.connector") {
                        if visibleDevices.isEmpty {
                            Text("No external USB devices connected.")
                                .font(.subheadline)
                                .foregroundStyle(HDTheme.muted)
                        } else {
                            VStack(spacing: 9) {
                                ForEach(visibleDevices) { dev in
                                    HStack(spacing: 11) {
                                        Image(systemName: iconForClass(dev.deviceClass))
                                            .font(.title3)
                                            .frame(width: 32, height: 32)
                                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
                                            .foregroundStyle(dev.isHub ? HDTheme.muted : HDTheme.cyan)

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(dev.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(HDTheme.text)
                                                    .lineLimit(1)
                                            }
                                            Text([dev.manufacturer, dev.deviceClass].filter { !$0.isEmpty }.joined(separator: " · "))
                                                .font(.caption2)
                                                .foregroundStyle(HDTheme.cyan)
                                                .lineLimit(1)
                                            Text("ID \(dev.vendorId):\(dev.productId) · Bus \(dev.bus) Port \(dev.portPath)\(dev.speed.isEmpty ? "" : " · \(dev.speed)")")
                                                .font(.caption2)
                                                .monospacedDigit()
                                                .foregroundStyle(HDTheme.muted)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(10)
                                    .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                }
                            }
                        }
                    }

                    HDCard(title: "USB Activity Log (24h)", icon: "clock.arrow.circlepath") {
                        if data.events24h.isEmpty {
                            Text("No USB connect or disconnect events recorded in the last 24 hours.")
                                .font(.caption)
                                .foregroundStyle(HDTheme.muted)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(data.events24h) { ev in
                                    let isConn = ev.action == "connected"
                                    HStack(spacing: 10) {
                                        Image(systemName: isConn ? "plus.circle.fill" : "minus.circle.fill")
                                            .foregroundStyle(isConn ? HDTheme.lime : HDTheme.red)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(ev.name.isEmpty ? "USB Device" : ev.name)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(HDTheme.text)
                                                .lineLimit(1)
                                            Text([
                                                isConn ? "Connected" : "Removed",
                                                ev.vendorId.isEmpty ? nil : "\(ev.vendorId):\(ev.productId)",
                                                ev.port.isEmpty ? nil : "Port \(ev.port)",
                                            ].compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption2)
                                            .monospacedDigit()
                                            .foregroundStyle(HDTheme.muted)
                                        }
                                        Spacer()
                                        Text(formatTime(ev.timestamp))
                                            .font(.caption2)
                                            .monospacedDigit()
                                            .foregroundStyle(HDTheme.muted)
                                    }
                                    .padding(8)
                                    .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 9))
                                }
                            }
                        }
                    }
                } else if m.loadingTab == .usb {
                    VStack(spacing: 10) {
                        ProgressView().tint(HDTheme.lime)
                        Text("Scanning USB bus & 24h events…")
                            .font(.subheadline)
                            .foregroundStyle(HDTheme.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                }
            }
            .padding(14)
        }
        .refreshable {
            await m.refreshActiveTab(force: true)
        }
    }

    private func iconForClass(_ cls: String) -> String {
        let l = cls.lowercased()
        if l.contains("printer") { return "printer.fill" }
        if l.contains("storage") { return "externaldrive.fill" }
        if l.contains("camera") || l.contains("video") { return "web.camera.fill" }
        if l.contains("bluetooth") || l.contains("wireless") { return "wave.3.right" }
        if l.contains("audio") { return "headphones" }
        if l.contains("hid") { return "keyboard" }
        if l.contains("hub") { return "point.3.filled.connected.trianglepath.dotted" }
        return "cable.connector"
    }
}
