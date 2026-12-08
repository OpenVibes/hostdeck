import Charts
import SwiftUI
#if canImport(HostdeckKit)
import HostdeckKit
#endif

struct NetworkTabView: View {
    @EnvironmentObject var m: DeckModel
    @State private var selectedIface = 0
    @State private var connFilter = "ALL"
    @State private var connSearch = ""
    @State private var captureIface = "any"
    @State private var captureFilter = ""

    private let tileCols = [GridItem(.adaptive(minimum: 155), spacing: 10)]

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

                if let data = m.packetsData {
                    let net = selectedIface == 0 ? data.monitor.net.primary : data.monitor.net.tailscale

                    HStack {
                        if data.interfaces.contains(where: { $0.name == "tailscale0" }) {
                            Picker("Interface", selection: $selectedIface) {
                                Text("Primary (\(data.monitor.net.primary.iface.isEmpty ? "default" : data.monitor.net.primary.iface))").tag(0)
                                Text("Tailscale").tag(1)
                            }
                            .pickerStyle(.segmented)
                        }
                        Spacer()
                        Text("↓\(Int(net.rxPps)) ↑\(Int(net.txPps)) pkt/s")
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(HDTheme.muted)
                    }

                    LazyVGrid(columns: tileCols, spacing: 10) {
                        HDStatTile(
                            title: "Live Speed",
                            icon: "arrow.up.arrow.down",
                            value: "↓ \(formatSpeed(net.rxBps))",
                            detail: "↑ \(formatSpeed(net.txBps)) · \(formatMbps(net.rxBps))"
                        )
                        HDStatTile(
                            title: "24h Transfer",
                            icon: "externaldrive.connected.to.line.below",
                            value: "↓ \(formatBytes(net.rx24hBytes))",
                            detail: "↑ \(formatBytes(net.tx24hBytes))"
                        )
                        HDStatTile(
                            title: "Peak Down",
                            icon: "arrow.down.circle.fill",
                            value: formatMbps(net.peakRxBps),
                            detail: "\(formatSpeed(net.peakRxBps)) · \(formatShortTime(net.peakRxTs))"
                        )
                        HDStatTile(
                            title: "Peak Up",
                            icon: "arrow.up.circle.fill",
                            value: formatMbps(net.peakTxBps),
                            detail: "\(formatSpeed(net.peakTxBps)) · \(formatShortTime(net.peakTxTs))"
                        )
                    }

                    if data.monitor.history.count >= 2 {
                        HDCard(title: "24-Hour Network Speed (Mbps)", icon: "chart.xyaxis.line") {
                            Chart {
                                ForEach(data.monitor.history) { pt in
                                    LineMark(
                                        x: .value("Time", pt.date),
                                        y: .value("Mbps", (pt.rxBps * 8) / 1_000_000),
                                        series: .value("Dir", "Download")
                                    )
                                    .foregroundStyle(HDTheme.cyan)
                                    .interpolationMethod(.monotone)

                                    LineMark(
                                        x: .value("Time", pt.date),
                                        y: .value("Mbps", (pt.txBps * 8) / 1_000_000),
                                        series: .value("Dir", "Upload")
                                    )
                                    .foregroundStyle(HDTheme.lime)
                                    .interpolationMethod(.monotone)
                                }
                            }
                            .frame(height: 145)

                            HStack(spacing: 14) {
                                Label("Download ↓", systemImage: "circle.fill").foregroundStyle(HDTheme.cyan)
                                Label("Upload ↑", systemImage: "circle.fill").foregroundStyle(HDTheme.lime)
                                Spacer()
                            }
                            .font(.caption2)
                        }
                    }

                    if data.monitor.daemonRunning {
                        Wifi24hCard(monitor: data.monitor)
                    }

                    PacketCountersCard(snmp: data.snmp, interfaces: data.interfaces)

                    ConnectionsCard(
                        connections: data.connections,
                        filter: $connFilter,
                        search: $connSearch
                    )

                    PacketCaptureCard(
                        available: data.tcpdumpAvailable,
                        primaryIface: data.monitor.primaryIface,
                        otherIfaces: data.interfaces.map(\.name).filter { $0 != data.monitor.primaryIface && $0 != "lo" },
                        captureIface: $captureIface,
                        captureFilter: $captureFilter
                    )
                } else if m.loadingTab == .packets {
                    VStack(spacing: 10) {
                        ProgressView().tint(HDTheme.lime)
                        Text("Inspecting network interfaces & flows…")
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
}

// MARK: - 24h Wi-Fi Signal & Internet Outages Card

private struct Wifi24hCard: View {
    let monitor: MonitorDump
    private let minVisible: TimeInterval = 240
    private let cols = [GridItem(.adaptive(minimum: 140), spacing: 8)]

    private var domain: ClosedRange<Date> {
        let start = monitor.history.first?.startDate ?? Date().addingTimeInterval(-86400)
        return start...max(Date(), start.addingTimeInterval(60))
    }

    var body: some View {
        HDCard(title: "Wi-Fi & Internet Outages (24h)", icon: "wifi") {
            if let w = monitor.wifi {
                let (quality, qColor) = wifiQuality(w.signalDbm)
                let active = w.outages.first { $0.active == true }
                let checks = w.checksOk24h + w.checksFail24h

                LazyVGrid(columns: cols, spacing: 8) {
                    HDMetricBox(
                        title: "Wi-Fi",
                        value: w.linkUp ? (w.ssid.isEmpty ? "Connected" : w.ssid) : "Disconnected",
                        sub: w.signalDbm.map { String(format: "%.0f dBm · %@", $0, quality) } ?? w.iface,
                        tint: w.linkUp ? qColor : HDTheme.red
                    )
                    HDMetricBox(
                        title: "Internet",
                        value: w.internetUp == nil ? "Checking…" : (w.internetUp == true ? "Online" : "Offline"),
                        sub: active.map { "Down since \(formatShortTime($0.startTs))" } ?? "Checked \(formatTime(w.lastCheckTs))",
                        tint: w.internetUp == false ? HDTheme.red : (w.internetUp == true ? HDTheme.lime : HDTheme.muted)
                    )
                    HDMetricBox(
                        title: "Outages (24h)",
                        value: "\(w.outageCount24h)",
                        sub: w.outageCount24h == 0 ? "None recorded" : "Down \(formatDuration(w.downtime24hSec))",
                        tint: w.outageCount24h > 0 ? HDTheme.amber : HDTheme.text
                    )
                    HDMetricBox(
                        title: "Reachable",
                        value: checks > 0 ? String(format: "%.1f%%", 100.0 * Double(w.checksOk24h) / Double(checks)) : "—",
                        sub: "Worst \(w.worstSignal24h.map { String(format: "%.0f dBm", $0) } ?? "—")"
                    )
                }

                if monitor.history.count >= 2 {
                    Chart {
                        ForEach(w.outages) { o in
                            RectangleMark(
                                xStart: .value("From", o.startDate),
                                xEnd: .value("To", max(o.endDate, o.startDate.addingTimeInterval(minVisible))),
                                yStart: .value("Low", -95),
                                yEnd: .value("High", -25)
                            )
                            .foregroundStyle((o.kind == "wifi" ? HDTheme.amber : HDTheme.red).opacity(0.28))
                        }
                        RuleMark(y: .value("Weak", -70))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(HDTheme.muted.opacity(0.6))
                            .annotation(position: .top, alignment: .leading) {
                                Text("weak < −70 dBm").font(.caption2).foregroundStyle(HDTheme.muted)
                            }
                        ForEach(monitor.history) { pt in
                            if let dbm = pt.wifiDbm {
                                LineMark(x: .value("Time", pt.date), y: .value("dBm", dbm))
                                    .foregroundStyle(HDTheme.cyan)
                                    .interpolationMethod(.monotone)
                            }
                        }
                        if let now = w.signalDbm {
                            PointMark(x: .value("Time", Date()), y: .value("dBm", now))
                                .foregroundStyle(HDTheme.cyan)
                                .symbolSize(26)
                        }
                    }
                    .chartXScale(domain: domain)
                    .chartYScale(domain: -95 ... -25)
                    .frame(height: 150)

                    HStack(spacing: 12) {
                        Label("Signal (dBm)", systemImage: "circle.fill").foregroundStyle(HDTheme.cyan)
                        Label("No internet", systemImage: "square.fill").foregroundStyle(HDTheme.red.opacity(0.75))
                        Label("Wi-Fi drop", systemImage: "square.fill").foregroundStyle(HDTheme.amber.opacity(0.75))
                        Spacer()
                    }
                    .font(.caption2)
                }

                Divider().overlay(HDTheme.line)
                if w.outages.isEmpty {
                    Text("No internet or Wi-Fi outages in the last 24 hours.")
                        .font(.caption)
                        .foregroundStyle(HDTheme.muted)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Recorded Outages")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(HDTheme.muted)
                        ForEach(w.outages) { o in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(formatShortTime(o.startTs)) → \(o.active == true ? "Now" : formatShortTime(o.endTs))")
                                        .font(.caption.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(HDTheme.text)
                                    Text("\(o.kind == "wifi" ? "Wi-Fi dropped" : "Wi-Fi connected, no internet")\(o.ssid.isEmpty ? "" : " · \(o.ssid)")")
                                        .font(.caption2)
                                        .foregroundStyle(o.kind == "wifi" ? HDTheme.amber : HDTheme.red)
                                }
                                Spacer()
                                Text(formatDuration(o.durationSec))
                                    .font(.caption.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(o.active == true ? HDTheme.red : HDTheme.text)
                            }
                            .padding(8)
                            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            } else {
                Text("Re-run `helpers/linux/install-monitor.sh` on this host to enable 24-hour Wi-Fi & outage recording.")
                    .font(.caption)
                    .foregroundStyle(HDTheme.muted)
            }
        }
    }
}

// MARK: - Protocol Counters & Interfaces

private struct PacketCountersCard: View {
    let snmp: PacketStats
    let interfaces: [InterfaceCounter]
    private let cols = [GridItem(.adaptive(minimum: 145), spacing: 8)]

    var body: some View {
        HDCard(title: "TCP / UDP Counters & Interfaces", icon: "waveform.path.ecg") {
            LazyVGrid(columns: cols, spacing: 8) {
                HDMetricBox(
                    title: "TCP Segments",
                    value: "↓\(formatCount(snmp.tcpIn)) ↑\(formatCount(snmp.tcpOut))",
                    sub: "Estab \(snmp.tcpCurrEstab) · RST \(snmp.tcpOutRst)"
                )
                HDMetricBox(
                    title: "TCP Retransmits",
                    value: String(format: "%.2f%%", snmp.retransPct),
                    sub: "\(formatCount(snmp.tcpRetrans)) segs · Err \(snmp.tcpInErr)",
                    tint: snmp.retransPct > 2.5 ? HDTheme.amber : HDTheme.text
                )
                HDMetricBox(
                    title: "UDP Datagrams",
                    value: "↓\(formatCount(snmp.udpIn)) ↑\(formatCount(snmp.udpOut))",
                    sub: "Errors \(snmp.udpErr)",
                    tint: snmp.udpErr > 50 ? HDTheme.amber : HDTheme.text
                )
                HDMetricBox(
                    title: "IP / ICMP",
                    value: "↓\(formatCount(snmp.ipIn)) ↑\(formatCount(snmp.ipOut))",
                    sub: "Drops \(snmp.ipDrop) · ICMP ↓\(formatCount(snmp.icmpIn))"
                )
            }

            if !interfaces.isEmpty {
                Divider().overlay(HDTheme.line)
                Text("Interfaces (Since Boot)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HDTheme.muted)

                ForEach(interfaces.prefix(8)) { iface in
                    let issues = iface.rxErrors + iface.txErrors + iface.rxDrops + iface.txDrops
                    HStack {
                        Text(iface.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HDTheme.cyan)
                        Spacer()
                        Text("↓\(formatBytes(iface.rxBytes))  ↑\(formatBytes(iface.txBytes))")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(HDTheme.text)
                        if issues > 0 {
                            Text("· \(issues) drop/err")
                                .font(.caption2)
                                .foregroundStyle(HDTheme.amber)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}

// MARK: - Live Connections Card

private struct ConnectionsCard: View {
    let connections: [NetConnection]
    @Binding var filter: String
    @Binding var search: String

    private var filtered: [NetConnection] {
        connections.filter { c in
            let matchFilter: Bool = {
                switch filter {
                case "ESTAB": return c.state == "ESTAB"
                case "LISTEN": return c.state == "LISTEN"
                case "TCP": return c.proto == "TCP"
                case "UDP": return c.proto == "UDP"
                default: return true
                }
            }()
            guard matchFilter else { return false }
            let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return true }
            return c.localPort.lowercased().contains(q)
                || c.remoteAddr.lowercased().contains(q)
                || c.remotePort.lowercased().contains(q)
                || c.peerName.lowercased().contains(q)
                || c.process.lowercased().contains(q)
        }
    }

    var body: some View {
        HDCard(title: "Connections & Flows (\(filtered.count))", icon: "point.3.connected.trianglepath.dotted") {
            Picker("Filter", selection: $filter) {
                Text("All").tag("ALL")
                Text("Estab").tag("ESTAB")
                Text("Listen").tag("LISTEN")
                Text("TCP").tag("TCP")
                Text("UDP").tag("UDP")
            }
            .pickerStyle(.segmented)

            TextField("Search IP, port, process, peer…", text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(9)
                .background(HDTheme.inputBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HDTheme.line2))
                .foregroundStyle(HDTheme.text)

            if filtered.isEmpty {
                Text("No matching connections.")
                    .font(.caption)
                    .foregroundStyle(HDTheme.muted)
            } else {
                VStack(spacing: 7) {
                    ForEach(filtered.prefix(35)) { c in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(c.proto)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(c.proto == "TCP" ? HDTheme.cyan : HDTheme.amber)
                                Text(c.state)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(c.state == "ESTAB" ? HDTheme.lime : HDTheme.muted)
                                if !c.peerName.isEmpty {
                                    Text(c.peerName)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(HDTheme.cyan)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(HDTheme.cyan.opacity(0.14), in: Capsule())
                                }
                                Spacer()
                                if !c.process.isEmpty {
                                    Text(c.process)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(HDTheme.text)
                                        .lineLimit(1)
                                }
                            }
                            HStack {
                                Text("\(c.localAddr):\(c.localPort) → \(c.remoteAddr):\(c.remotePort)")
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(HDTheme.muted)
                                    .lineLimit(1)
                                Spacer()
                                if let rtt = c.rttMs {
                                    Text(String(format: "%.1fms", rtt))
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(HDTheme.text)
                                }
                            }
                        }
                        .padding(9)
                        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }
        }
    }
}

// MARK: - Optional tcpdump Capture Card

private struct PacketCaptureCard: View {
    @EnvironmentObject var m: DeckModel
    let available: Bool
    let primaryIface: String
    let otherIfaces: [String]
    @Binding var captureIface: String
    @Binding var captureFilter: String

    private let setcapCmd = "sudo setcap cap_net_raw,cap_net_admin=eip /usr/bin/tcpdump"

    var body: some View {
        HDCard(title: "Live Packet Capture (tcpdump)", icon: "antenna.radiowaves.left.and.right") {
            if !available {
                Text("Optional 5-second packet sniffing needs `cap_net_raw` on `/usr/bin/tcpdump` (one-time host command):")
                    .font(.caption)
                    .foregroundStyle(HDTheme.muted)
                HStack(spacing: 8) {
                    Text(setcapCmd)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(HDTheme.cyan)
                        .lineLimit(2)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(HDTheme.inputBg, in: RoundedRectangle(cornerRadius: 8))
                    Button("Copy") {
                        m.copyToClipboard(setcapCmd, message: "Copied setcap command.")
                    }
                    .buttonStyle(HDSecondaryButtonStyle())
                }
            } else {
                HStack(spacing: 8) {
                    Menu {
                        Button("any") { captureIface = "any" }
                        if !primaryIface.isEmpty { Button(primaryIface) { captureIface = primaryIface } }
                        ForEach(otherIfaces, id: \.self) { iface in
                            Button(iface) { captureIface = iface }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(captureIface)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                    }
                    .buttonStyle(HDSecondaryButtonStyle())

                    TextField("BPF filter (e.g. tcp port 443)", text: $captureFilter)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(9)
                        .background(HDTheme.inputBg, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HDTheme.line2))

                    Button(m.capturingPackets ? "…" : "5s") {
                        Task { await m.runPacketCapture(iface: captureIface, filter: captureFilter, duration: 5) }
                    }
                    .buttonStyle(HDPrimaryButtonStyle())
                    .disabled(m.capturingPackets)
                }

                if !m.capturedPackets.isEmpty {
                    Divider().overlay(HDTheme.line)
                    ForEach(m.capturedPackets.prefix(40)) { pkt in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(pkt.time).font(.caption2).monospacedDigit().foregroundStyle(HDTheme.muted)
                                Text(pkt.proto).font(.caption2.weight(.bold)).foregroundStyle(HDTheme.cyan)
                                Spacer()
                            }
                            Text("\(pkt.src) → \(pkt.dst)")
                                .font(.caption2).monospacedDigit().foregroundStyle(HDTheme.text).lineLimit(1)
                            Text(pkt.info)
                                .font(.caption2).foregroundStyle(HDTheme.muted).lineLimit(1)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }
}
