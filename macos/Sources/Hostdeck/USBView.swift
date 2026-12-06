import SwiftUI

struct USBView: View {
    @EnvironmentObject var m: DeckModel
    @State private var showHubs = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let err = m.tabError {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        Text(err).font(.callout)
                        Spacer()
                    }
                    .padding(10)
                    .background(.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                }

                if let data = m.usbData {
                    let visibleDevices = data.connected.filter { showHubs || !$0.isHub }
                    let externalCount = data.connected.filter { !$0.isHub }.count

                    HStack {
                        Label("\(externalCount) USB device(s) connected", systemImage: "cable.connector")
                            .font(.callout.weight(.semibold))
                        Text("·").foregroundStyle(.secondary)
                        Text("\(data.events24h.count) event(s) in last 24h")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Toggle("Show root hubs", isOn: $showHubs)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }

                    // Currently Connected USB Devices
                    Card(title: "Currently Connected USB Devices", icon: "cable.connector") {
                        if visibleDevices.isEmpty {
                            Text("No external USB devices currently connected.")
                                .font(.callout).foregroundStyle(.secondary)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(visibleDevices) { dev in
                                    HStack(spacing: 12) {
                                        Image(systemName: iconForClass(dev.deviceClass))
                                            .font(.title3)
                                            .frame(width: 28)
                                            .foregroundStyle(dev.isHub ? Color.secondary : Color.accentColor)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(dev.name).font(.callout.weight(.semibold)).lineLimit(1)
                                                Text(dev.deviceClass)
                                                    .font(.caption2)
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                                            }
                                            HStack(spacing: 8) {
                                                if !dev.manufacturer.isEmpty {
                                                    Text(dev.manufacturer)
                                                }
                                                Text("ID \(dev.vendorId):\(dev.productId)").monospacedDigit()
                                                Text("Bus \(dev.bus) Dev \(dev.devNum) · Port \(dev.portPath)").monospacedDigit()
                                                if !dev.serial.isEmpty {
                                                    Text("S/N \(dev.serial)").monospacedDigit()
                                                }
                                            }
                                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                        if !dev.speed.isEmpty {
                                            Text(dev.speed)
                                                .font(.caption2.weight(.medium))
                                                .padding(.horizontal, 8).padding(.vertical, 3)
                                                .background(Color.primary.opacity(0.06), in: Capsule())
                                        }
                                    }
                                    .padding(10)
                                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9))
                                }
                            }
                        }
                    }

                    // Last 24 Hours USB Activity Log
                    Card(title: "USB Activity Log (Last 24 Hours)", icon: "clock.arrow.circlepath") {
                        if data.events24h.isEmpty {
                            Text("No USB connect or disconnect events in the last 24 hours.")
                                .font(.callout).foregroundStyle(.secondary)
                        } else {
                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                                GridRow {
                                    Text("Event")
                                    Text("Device")
                                    Text("Vendor:Product")
                                    Text("Port")
                                    Text("Time").gridColumnAlignment(.trailing)
                                }
                                .font(.caption).foregroundStyle(.secondary)
                                ForEach(data.events24h) { ev in
                                    let isConn = ev.action == "connected"
                                    GridRow {
                                        Label(isConn ? "Connected" : "Removed", systemImage: isConn ? "plus.circle.fill" : "minus.circle.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(isConn ? .green : .red)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(ev.name).font(.caption.weight(.medium)).lineLimit(1)
                                            if !ev.manufacturer.isEmpty || !ev.serial.isEmpty {
                                                Text([ev.manufacturer, ev.serial.isEmpty ? "" : "S/N \(ev.serial)"].filter { !$0.isEmpty }.joined(separator: " · "))
                                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        Text(ev.vendorId.isEmpty ? "—" : "\(ev.vendorId):\(ev.productId)")
                                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                        Text(ev.port).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                        Text(formatTime(ev.timestamp)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } else if m.loadingTab == .usb {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Scanning USB devices & 24h kernel log…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                }
            }
            .padding(16)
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
