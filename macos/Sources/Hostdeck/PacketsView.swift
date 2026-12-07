import SwiftUI
import Charts

struct PacketsView: View {
    @EnvironmentObject var m: DeckModel
    @State private var selectedIface: Int = 0 // 0 = Primary (Wi-Fi), 1 = Tailscale
    @State private var connFilter = "ALL"
    @State private var connSearch = ""
    @State private var captureIface = "any"
    @State private var captureFilter = ""

    private let tileCols = [GridItem(.adaptive(minimum: 180), spacing: 12)]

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

                if let data = m.packetsData {
                    let net = selectedIface == 0 ? data.monitor.net.primary : data.monitor.net.tailscale

                    HStack {
                        Picker("Interface", selection: $selectedIface) {
                            Text("Primary (\(data.monitor.net.primary.iface.isEmpty ? "default route" : data.monitor.net.primary.iface))").tag(0)
                            if data.interfaces.contains(where: { $0.name == "tailscale0" }) {
                                Text("Tailscale (tailscale0)").tag(1)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 360)
                        Spacer()
                        Text("Live pps: ↓ \(Int(net.rxPps)) · ↑ \(Int(net.txPps)) pkt/s")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }

                    // 4 Bandwidth + Peak Speed + GB Tiles
                    LazyVGrid(columns: tileCols, spacing: 12) {
                        StatTile(
                            title: "Live Network Speed",
                            icon: "arrow.up.arrow.down",
                            value: "↓ \(formatSpeed(net.rxBps))",
                            detail: "↑ \(formatSpeed(net.txBps)) · \(formatMbps(net.rxBps)) / \(formatMbps(net.txBps))"
                        )
                        StatTile(
                            title: "24h Data Transfer",
                            icon: "externaldrive.connected.to.line.below",
                            value: "↓ \(formatBytes(net.rx24hBytes))",
                            detail: "↑ \(formatBytes(net.tx24hBytes)) · Boot: ↓\(formatBytes(net.bootRxBytes)) ↑\(formatBytes(net.bootTxBytes))"
                        )
                        StatTile(
                            title: "Peak Download (24h)",
                            icon: "arrow.down.circle.fill",
                            value: formatMbps(net.peakRxBps),
                            detail: "\(formatSpeed(net.peakRxBps)) at \(formatTime(net.peakRxTs))"
                        )
                        StatTile(
                            title: "Peak Upload (24h)",
                            icon: "arrow.up.circle.fill",
                            value: formatMbps(net.peakTxBps),
                            detail: "\(formatSpeed(net.peakTxBps)) at \(formatTime(net.peakTxTs))"
                        )
                    }

                    // 24h Throughput Chart
                    if data.monitor.history.count >= 2 {
                        Card(title: "24-Hour Network Speed History (Mbps)", icon: "chart.xyaxis.line") {
                            Chart {
                                ForEach(data.monitor.history) { pt in
                                    LineMark(
                                        x: .value("Time", pt.date),
                                        y: .value("Mbps", (pt.rxBps * 8) / 1_000_000),
                                        series: .value("Dir", "Download")
                                    )
                                    .foregroundStyle(.blue)
                                    .interpolationMethod(.monotone)

                                    LineMark(
                                        x: .value("Time", pt.date),
                                        y: .value("Mbps", (pt.txBps * 8) / 1_000_000),
                                        series: .value("Dir", "Upload")
                                    )
                                    .foregroundStyle(.green)
                                    .interpolationMethod(.monotone)
                                }
                            }
                            .frame(height: 150)
                            HStack(spacing: 16) {
                                Label("Download ↓", systemImage: "circle.fill").foregroundStyle(.blue)
                                Label("Upload ↑", systemImage: "circle.fill").foregroundStyle(.green)
                                Spacer()
                            }
                            .font(.caption)
                        }
                    }

                    // Wi-Fi signal, internet reachability and outages (needs the optional monitor)
                    if data.monitor.daemonRunning {
                        WifiHistoryCard(monitor: data.monitor)
                    }

                    // Protocol & Packet Stats
                    PacketStatsCard(snmp: data.snmp, interfaces: data.interfaces)

                    // Live Connections / Flows Inspector
                    ConnectionsInspectorCard(
                        connections: data.connections,
                        filter: $connFilter,
                        search: $connSearch
                    )

                    // Optional Live tcpdump Sniffer
                    PacketCaptureCard(
                        available: data.tcpdumpAvailable,
                        primaryIface: data.monitor.primaryIface,
                        otherIfaces: data.interfaces.map(\.name).filter { $0 != data.monitor.primaryIface && $0 != "lo" },
                        captureIface: $captureIface,
                        captureFilter: $captureFilter
                    )
                } else if m.loadingTab == .packets {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Analysing network interfaces & packets…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Protocol & Interface Packet Counters

private struct PacketStatsCard: View {
    let snmp: PacketStats
    let interfaces: [InterfaceCounter]

    var body: some View {
        Card(title: "Packets & Protocol Analyser", icon: "waveform.path.ecg") {
            let cols = [GridItem(.adaptive(minimum: 150), spacing: 10)]
            LazyVGrid(columns: cols, spacing: 10) {
                miniMetric("IP Packets", "↓\(formatCount(snmp.ipIn))  ↑\(formatCount(snmp.ipOut))", sub: "Drops \(snmp.ipDrop) · Err \(snmp.ipErr)", warn: snmp.ipDrop > 100)
                miniMetric("TCP Segments", "↓\(formatCount(snmp.tcpIn))  ↑\(formatCount(snmp.tcpOut))", sub: "Estab \(snmp.tcpCurrEstab) · RST \(snmp.tcpOutRst)", warn: false)
                miniMetric("TCP Retransmits", String(format: "%.2f%%", snmp.retransPct), sub: "\(formatCount(snmp.tcpRetrans)) segs · Err \(snmp.tcpInErr)", warn: snmp.retransPct > 2.5)
                miniMetric("UDP Datagrams", "↓\(formatCount(snmp.udpIn))  ↑\(formatCount(snmp.udpOut))", sub: "Errors \(snmp.udpErr)", warn: snmp.udpErr > 50)
                miniMetric("ICMP Packets", "↓\(formatCount(snmp.icmpIn))  ↑\(formatCount(snmp.icmpOut))", sub: "Ping / Control", warn: false)
            }

            if !interfaces.isEmpty {
                Divider()
                Text("Interface Counters (Since Boot)")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    GridRow {
                        Text("Interface")
                        Text("Down").gridColumnAlignment(.trailing)
                        Text("Up").gridColumnAlignment(.trailing)
                        Text("RX Pkts").gridColumnAlignment(.trailing)
                        Text("TX Pkts").gridColumnAlignment(.trailing)
                        Text("Err/Drop").gridColumnAlignment(.trailing)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(interfaces.prefix(8)) { iface in
                        let issues = iface.rxErrors + iface.txErrors + iface.rxDrops + iface.txDrops
                        GridRow {
                            Text(iface.name).font(.caption.weight(.semibold))
                            Text(formatBytes(iface.rxBytes)).monospacedDigit().font(.caption)
                            Text(formatBytes(iface.txBytes)).monospacedDigit().font(.caption)
                            Text(formatCount(iface.rxPackets)).monospacedDigit().font(.caption)
                            Text(formatCount(iface.txPackets)).monospacedDigit().font(.caption)
                            Text("\(issues)").monospacedDigit().font(.caption)
                                .foregroundStyle(issues > 0 ? Color.orange : Color.secondary)
                        }
                    }
                }
            }
        }
    }

    private func miniMetric(_ title: String, _ value: String, sub: String, warn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
                .foregroundStyle(warn ? .orange : .primary)
            Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Live Connections / Flows Table

private struct ConnectionsInspectorCard: View {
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
        Card(title: "Live Network Connections & Flows (\(filtered.count))", icon: "point.3.connected.trianglepath.dotted") {
            HStack(spacing: 10) {
                Picker("Filter", selection: $filter) {
                    Text("All").tag("ALL")
                    Text("Established").tag("ESTAB")
                    Text("Listening").tag("LISTEN")
                    Text("TCP").tag("TCP")
                    Text("UDP").tag("UDP")
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 340)
                TextField("Filter IP, port, process, device…", text: $search)
                    .textFieldStyle(.roundedBorder)
            }

            if filtered.isEmpty {
                Text("No matching connections.").font(.caption).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                    GridRow {
                        Text("Proto")
                        Text("State")
                        Text("Local")
                        Text("Remote / Device")
                        Text("Process")
                        Text("RTT").gridColumnAlignment(.trailing)
                        Text("Data").gridColumnAlignment(.trailing)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(filtered.prefix(40)) { c in
                        GridRow {
                            Text(c.proto).font(.caption2.weight(.semibold))
                                .foregroundStyle(c.proto == "TCP" ? .blue : .purple)
                            Text(c.state).font(.caption2)
                                .foregroundStyle(c.state == "ESTAB" ? Color.green : (c.state == "LISTEN" ? Color.secondary : Color.orange))
                            Text("\(c.localAddr):\(c.localPort)").font(.caption).monospacedDigit().lineLimit(1)
                            HStack(spacing: 4) {
                                if !c.peerName.isEmpty {
                                    Text(c.peerName)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(.blue.opacity(0.16), in: Capsule())
                                }
                                Text("\(c.remoteAddr):\(c.remotePort)").font(.caption).monospacedDigit().lineLimit(1)
                            }
                            Text(c.process.isEmpty ? "—" : c.process).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                            Text(c.rttMs.map { String(format: "%.1fms", $0) } ?? "—").font(.caption).monospacedDigit()
                            Text(flowDataText(c)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func flowDataText(_ c: NetConnection) -> String {
        let s = c.bytesSent ?? 0
        let r = c.bytesRecv ?? 0
        if s == 0 && r == 0 { return "—" }
        return "↓\(formatBytes(r)) ↑\(formatBytes(s))"
    }
}

// MARK: - Live Packet Capture (tcpdump)

private struct PacketCaptureCard: View {
    @EnvironmentObject var m: DeckModel
    let available: Bool
    let primaryIface: String
    let otherIfaces: [String]
    @Binding var captureIface: String
    @Binding var captureFilter: String

    private let setcapCmd = "sudo setcap cap_net_raw,cap_net_admin=eip /usr/bin/tcpdump"

    var body: some View {
        Card(title: "Live Wire Packet Capture (tcpdump)", icon: "antenna.radiowaves.left.and.right") {
            if !available {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Raw packet sniffing needs `cap_net_raw` on `/usr/bin/tcpdump` (one-time setup on the host, no password stored in this app):")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text(setcapCmd)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(8)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                        Button("Copy Command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(setcapCmd, forType: .string)
                            m.show("Copied setcap command to clipboard.")
                        }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Picker("Interface", selection: $captureIface) {
                        Text("any").tag("any")
                        if !primaryIface.isEmpty { Text(primaryIface).tag(primaryIface) }
                        ForEach(otherIfaces, id: \.self) { Text($0).tag($0) }
                    }
                    .frame(width: 150)
                    TextField("BPF filter (e.g. tcp port 443, udp, icmp)", text: $captureFilter)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        Task { await m.runPacketCapture(iface: captureIface, filter: captureFilter, duration: 5) }
                    } label: {
                        Label(m.capturingPackets ? "Capturing…" : "Capture 5s", systemImage: "record.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(m.capturingPackets)
                }

                if !m.capturedPackets.isEmpty {
                    Divider()
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                        GridRow {
                            Text("Time"); Text("Proto"); Text("Source"); Text("Destination"); Text("Info")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        ForEach(m.capturedPackets.prefix(60)) { pkt in
                            GridRow {
                                Text(pkt.time).font(.caption2).monospacedDigit()
                                Text(pkt.proto).font(.caption2.weight(.semibold))
                                Text(pkt.src).font(.caption2).monospacedDigit().lineLimit(1)
                                Text(pkt.dst).font(.caption2).monospacedDigit().lineLimit(1)
                                Text(pkt.info).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
    }
}
