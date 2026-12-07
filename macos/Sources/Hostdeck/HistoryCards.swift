import SwiftUI
import Charts

// MARK: - Shared bits

private func metricBox(_ title: String, _ value: String, sub: String, tint: Color = .primary) -> some View {
    VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.caption).foregroundStyle(.secondary)
        Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
        Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
}

/// "Recording since 2:58 PM" when the new history starts well after the chart's left edge.
private func recordingNote(_ since: Double?, history: [HistoryPoint]) -> String? {
    guard let since, let first = history.first?.tsStart ?? history.first?.ts else { return nil }
    return since - first > 600 ? "Recording since \(formatShortTime(since)); earlier hours have no data." : nil
}

private func chartDomain(_ history: [HistoryPoint]) -> ClosedRange<Date> {
    let start = history.first?.startDate ?? Date().addingTimeInterval(-86400)
    return start...max(Date(), start.addingTimeInterval(60))
}

// MARK: - Wi-Fi & Internet (Network tab)

struct WifiHistoryCard: View {
    let monitor: MonitorDump

    /// Outages narrower than this would be invisible on a 24h axis, so they're drawn at least this wide.
    private let minVisible: TimeInterval = 240
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        Card(title: "Wi-Fi & Internet (24h)", icon: "wifi") {
            if let w = monitor.wifi {
                content(w)
            } else {
                Text("This host's monitor is an older version that doesn't record Wi-Fi. Run helpers/linux/install-monitor.sh on it again (no sudo).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func content(_ w: WifiSummary) -> some View {
        let (quality, qColor) = wifiQuality(w.signalDbm)
        let active = w.outages.first { $0.active == true }
        let checks = w.checksOk24h + w.checksFail24h

        LazyVGrid(columns: cols, spacing: 10) {
            metricBox(
                "Wi-Fi",
                w.linkUp ? (w.ssid.isEmpty ? "Connected" : w.ssid) : "Disconnected",
                sub: w.signalDbm.map { String(format: "%.0f dBm · %@", $0, quality) } ?? (w.iface.isEmpty ? "No Wi-Fi card" : w.iface),
                tint: w.linkUp ? qColor : .red
            )
            metricBox(
                "Internet",
                w.internetUp == nil ? "Checking…" : (w.internetUp == true ? "Online" : "Offline"),
                sub: active.map { "Down since \(formatShortTime($0.startTs))" } ?? "Checked \(formatTime(w.lastCheckTs))",
                tint: w.internetUp == false ? .red : (w.internetUp == true ? .green : .secondary)
            )
            metricBox(
                "Outages",
                "\(w.outageCount24h)",
                sub: w.outageCount24h == 0 ? "None recorded" : "Down \(formatDuration(w.downtime24hSec)) · longest \(formatDuration(w.longestOutageSec))",
                tint: w.outageCount24h > 0 ? .orange : .primary
            )
            metricBox(
                "Reachable",
                checks > 0 ? String(format: "%.1f%%", 100.0 * Double(w.checksOk24h) / Double(checks)) : "—",
                sub: "\(checks) checks · worst signal \(w.worstSignal24h.map { String(format: "%.0f dBm", $0) } ?? "—")"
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
                    .foregroundStyle((o.kind == "wifi" ? Color.orange : Color.red).opacity(0.28))
                }
                RuleMark(y: .value("Weak", -70))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .annotation(position: .top, alignment: .leading) {
                        Text("weak below −70").font(.caption2).foregroundStyle(.secondary)
                    }
                ForEach(monitor.history) { pt in
                    if let dbm = pt.wifiDbm {
                        LineMark(x: .value("Time", pt.date), y: .value("dBm", dbm))
                            .foregroundStyle(.blue)
                            .interpolationMethod(.monotone)
                    }
                }
                if let now = w.signalDbm {
                    PointMark(x: .value("Time", Date()), y: .value("dBm", now))
                        .foregroundStyle(.blue).symbolSize(30)
                }
            }
            .chartXScale(domain: chartDomain(monitor.history))
            .chartYScale(domain: -95 ... -25)
            .chartYAxisLabel("Signal (dBm)")
            .frame(height: 150)

            HStack(spacing: 16) {
                Label("Signal", systemImage: "circle.fill").foregroundStyle(.blue)
                Label("No internet", systemImage: "square.fill").foregroundStyle(.red.opacity(0.6))
                Label("Wi-Fi dropped", systemImage: "square.fill").foregroundStyle(.orange.opacity(0.6))
                Spacer()
                if let note = recordingNote(w.recordingSince, history: monitor.history) {
                    Text(note).foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        }

        Divider()
        if w.outages.isEmpty {
            Text("No outages recorded in the last 24 hours.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Outages").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                GridRow {
                    Text("When"); Text("Duration"); Text("What happened"); Text("Network")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(w.outages) { o in
                    GridRow {
                        Text("\(formatShortTime(o.startTs)) → \(o.active == true ? "Now" : formatShortTime(o.endTs))")
                            .monospacedDigit()
                        Text(formatDuration(o.durationSec))
                            .fontWeight(.semibold).monospacedDigit()
                            .foregroundStyle(o.active == true ? .red : .primary)
                        Text(o.kind == "wifi" ? "Wi-Fi dropped" : "Wi-Fi up, no internet")
                            .foregroundStyle(o.kind == "wifi" ? .orange : .red)
                        Text(o.ssid.isEmpty ? "—" : o.ssid).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .font(.caption)
                }
            }
        }
    }
}

/// Plain-language quality for a Wi-Fi signal level.
func wifiQuality(_ dbm: Double?) -> (String, Color) {
    guard let dbm else { return ("No signal", .secondary) }
    switch dbm {
    case (-55)...: return ("Excellent", .green)
    case (-67)..<(-55): return ("Good", .green)
    case (-75)..<(-67): return ("Fair", .orange)
    default: return ("Weak", .red)
    }
}

// MARK: - Battery (Health tab)

struct BatteryHistoryCard: View {
    let monitor: MonitorDump
    let battery: BatterySummary

    private let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    private var stateText: String {
        if battery.charging { return "Charging · plugged in" }
        if battery.ac { return battery.status == "Full" ? "Full · plugged in" : "Plugged in, not charging" }
        return "On battery"
    }

    var body: some View {
        Card(title: "Battery (24h)", icon: battery.charging ? "battery.100.bolt" : "battery.75") {
            LazyVGrid(columns: cols, spacing: 10) {
                metricBox(
                    "Charge", "\(battery.percent)%", sub: stateText,
                    tint: battery.percent <= 15 && !battery.ac ? .red : .primary
                )
                metricBox(
                    battery.charging ? "Charging rate" : "Power draw",
                    battery.powerW.map { String(format: "%.1f W", $0) } ?? "—",
                    sub: battery.ac && !battery.charging ? "From the charger, battery idle" : "Battery \(battery.charging ? "in" : "out")"
                )
                metricBox(
                    "Health",
                    battery.healthPct.map { String(format: "%.0f%%", $0) } ?? "—",
                    sub: [battery.cycles.map { "\($0) cycles" }, battery.healthPct.map { _ in "of its design capacity" }]
                        .compactMap { $0 }.joined(separator: " · "),
                    tint: (battery.healthPct ?? 100) < 60 ? .orange : .primary
                )
                metricBox(
                    "24h range",
                    battery.min24h.map { lo in "\(lo)–\(battery.max24h ?? lo)%" } ?? "—",
                    sub: battery.onBattery24hSec > 0
                        ? "On battery \(formatDuration(battery.onBattery24hSec)) · low at \(formatShortTime(battery.min24hTs))"
                        : "Plugged in the whole time"
                )
            }

            if monitor.history.count >= 2 {
                Chart {
                    ForEach(monitor.history) { pt in
                        if pt.ac == true {
                            RectangleMark(
                                xStart: .value("From", pt.startDate),
                                xEnd: .value("To", pt.endDate),
                                yStart: .value("Low", 0),
                                yEnd: .value("High", 100)
                            )
                            .foregroundStyle(Color.green.opacity(pt.chg == true ? 0.22 : 0.09))
                        }
                    }
                    ForEach(monitor.history) { pt in
                        if let b = pt.bat {
                            LineMark(x: .value("Time", pt.date), y: .value("%", b))
                                .foregroundStyle(.green)
                                .interpolationMethod(.monotone)
                        }
                    }
                    PointMark(x: .value("Time", Date()), y: .value("%", battery.percent))
                        .foregroundStyle(.green).symbolSize(30)
                }
                .chartXScale(domain: chartDomain(monitor.history))
                .chartYScale(domain: 0...100)
                .chartYAxisLabel("Charge (%)")
                .frame(height: 140)

                HStack(spacing: 16) {
                    Label("Charge", systemImage: "circle.fill").foregroundStyle(.green)
                    Label("Charging", systemImage: "square.fill").foregroundStyle(.green.opacity(0.45))
                    Label("Plugged in", systemImage: "square.fill").foregroundStyle(.green.opacity(0.35))
                    Spacer()
                    if let note = recordingNote(battery.recordingSince, history: monitor.history) {
                        Text(note).foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
        }
    }
}
