import Charts
import SwiftUI
#if canImport(HostdeckKit)
import HostdeckKit
#endif

struct HealthTabView: View {
    @EnvironmentObject var m: DeckModel

    var body: some View {
        ScrollView {
            VStack(spacing: 13) {
                if let err = m.tabError {
                    errorBanner(err)
                }

                if let data = m.serverCheck {
                    if m.os == "linux" && !data.monitor.daemonRunning {
                        daemonNoticeBanner
                    }
                    if data.rebootRequired || !data.failedUnits.isEmpty || data.failedLogins24h > 0 {
                        alertsStrip(data)
                    }
                    if data.monitor.daemonRunning {
                        ThermalMonitorCard(monitor: data.monitor)
                        if let battery = data.monitor.battery {
                            Battery24hCard(monitor: data.monitor, battery: battery)
                        }
                    }
                    ServicesHealthCard(services: data.services)
                    LoginAuditCard(
                        active: data.activeSessions,
                        history: data.loginHistory,
                        failed24h: data.failedLogins24h
                    )
                    if !data.gpuProcs.isEmpty || !m.s.gpuName.isEmpty {
                        GPUConsumersCard(procs: data.gpuProcs)
                    }
                    CPUConsumersCard(procs: data.cpuProcs)
                    if !data.dockerStats.isEmpty {
                        DockerStatsCard(stats: data.dockerStats)
                    }
                } else if m.loadingTab == .serverCheck {
                    loadingState("Running server health checks…")
                } else {
                    loadingState("Pull down to load server diagnostics.")
                }
            }
            .padding(14)
        }
        .refreshable {
            await m.refreshActiveTab(force: true)
        }
    }

    private func errorBanner(_ msg: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(HDTheme.red)
            Text(msg)
                .font(.caption)
                .foregroundStyle(HDTheme.text)
            Spacer()
        }
        .padding(11)
        .background(HDTheme.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HDTheme.red.opacity(0.35)))
    }

    private var daemonNoticeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(HDTheme.amber)
            Text("For 24-hour temperature, battery & Wi-Fi history, run `helpers/linux/install-monitor.sh` on this host (no sudo).")
                .font(.caption)
                .foregroundStyle(HDTheme.text)
            Spacer()
        }
        .padding(11)
        .background(HDTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HDTheme.amber.opacity(0.35)))
    }

    private func alertsStrip(_ data: ServerCheckData) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if data.failedLogins24h > 0 {
                    Label("\(data.failedLogins24h) failed SSH login(s) in 24h", systemImage: "shield.lefthalf.filled.trianglebadge.exclamationmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HDTheme.red)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(HDTheme.red.opacity(0.16), in: Capsule())
                }
                if !data.failedUnits.isEmpty {
                    Label("\(data.failedUnits.count) failed unit(s): \(data.failedUnits.joined(separator: ", "))", systemImage: "xmark.octagon.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HDTheme.amber)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(HDTheme.amber.opacity(0.16), in: Capsule())
                }
                if data.rebootRequired {
                    Label("Reboot required for updates", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HDTheme.amber)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(HDTheme.amber.opacity(0.16), in: Capsule())
                }
            }
        }
    }

    private func loadingState(_ text: String) -> some View {
        VStack(spacing: 10) {
            ProgressView().tint(HDTheme.lime)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(HDTheme.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
    }
}

// MARK: - 24h CPU & GPU Thermal Monitor Card

/// One sensor on the 24-hour chart: a faint band up to the hottest reading, and the average as the line.
@ChartContentBuilder
private func temperatureMarks(
    _ history: [HistoryPoint], sensor: String, color: Color,
    peak: KeyPath<HistoryPoint, Double?>, avg: KeyPath<HistoryPoint, Double?>
) -> some ChartContent {
    ForEach(history) { pt in
        if let hi = pt[keyPath: peak], let mid = pt[keyPath: avg] {
            AreaMark(
                x: .value("Time", pt.date),
                yStart: .value("Average °C", mid),
                yEnd: .value("Peak °C", hi),
                series: .value("Series", "\(sensor) band")
            )
            .foregroundStyle(color.opacity(0.13))
            .interpolationMethod(.monotone)
        }
    }
    ForEach(history) { pt in
        if let hi = pt[keyPath: peak] {
            LineMark(
                x: .value("Time", pt.date),
                y: .value("Peak °C", hi),
                series: .value("Series", "\(sensor) peak")
            )
            .foregroundStyle(color.opacity(0.3))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .interpolationMethod(.monotone)
        }
    }
    ForEach(history) { pt in
        if let mid = pt[keyPath: avg] {
            LineMark(
                x: .value("Time", pt.date),
                y: .value("Average °C", mid),
                series: .value("Series", "\(sensor) average")
            )
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 2))
            .interpolationMethod(.monotone)
        }
    }
}

private func temperatureCaption(_ history: [HistoryPoint]) -> String {
    history.contains { $0.cpuAvg != nil || $0.gpuAvg != nil }
        ? "Solid line: average. Faint: hottest reading."
        : "Hottest readings only. Averages need the latest monitor on this host."
}

private struct ThermalMonitorCard: View {
    let monitor: MonitorDump
    private let panelCols = [GridItem(.adaptive(minimum: 240), spacing: 10)]

    var body: some View {
        HDCard(title: "Temperatures (24h · 90°C+ Tracking)", icon: "flame.fill") {
            LazyVGrid(columns: panelCols, spacing: 10) {
                thermalBox(label: "CPU", icon: "cpu", t: monitor.thermal.cpu, accent: HDTheme.cyan)
                thermalBox(label: "GPU", icon: "square.stack.3d.up", t: monitor.thermal.gpu, accent: HDTheme.amber)
            }

            if monitor.history.count >= 2 {
                Chart {
                    RuleMark(y: .value("90°C", 90))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(HDTheme.red.opacity(0.85))
                        .annotation(position: .top, alignment: .trailing) {
                            Text("90°C")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(HDTheme.red)
                        }

                    temperatureMarks(monitor.history, sensor: "GPU", color: HDTheme.amber, peak: \.gpuT, avg: \.gpuAvg)
                    temperatureMarks(monitor.history, sensor: "CPU", color: HDTheme.cyan, peak: \.cpuT, avg: \.cpuAvg)
                }
                .chartYScale(domain: 20...105)
                .frame(height: 155)
                .padding(.top, 4)

                HStack(spacing: 14) {
                    Label("CPU", systemImage: "circle.fill").foregroundStyle(HDTheme.cyan)
                    Label("GPU", systemImage: "circle.fill").foregroundStyle(HDTheme.amber)
                    Label("90°C threshold", systemImage: "line.diagonal").foregroundStyle(HDTheme.red)
                    Spacer()
                }
                .font(.caption2)
                Text(temperatureCaption(monitor.history))
                    .font(.caption2).foregroundStyle(.secondary)
            }

            let episodes: [(String, ThermalEpisode)] =
                monitor.thermal.cpu.episodes.map { ("CPU", $0) } +
                monitor.thermal.gpu.episodes.map { ("GPU", $0) }
            if !episodes.isEmpty {
                Divider().overlay(HDTheme.line)
                Text("90°C+ Episodes (Last 24h)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HDTheme.muted)

                VStack(spacing: 6) {
                    ForEach(episodes.sorted(by: { $0.1.startTs > $1.1.startTs }), id: \.1.id) { sensor, ep in
                        HStack(spacing: 8) {
                            Text(sensor)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(sensor == "CPU" ? HDTheme.cyan : HDTheme.amber)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((sensor == "CPU" ? HDTheme.cyan : HDTheme.amber).opacity(0.16), in: Capsule())

                            Text("\(formatShortTime(ep.startTs)) → \(ep.active == true ? "Now" : formatShortTime(ep.endTs))")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(HDTheme.text)

                            Spacer()

                            Text("\(formatDuration(ep.durationSec)) · \(Int(ep.peakTemp.rounded()))°C")
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(HDTheme.red)

                            if !ep.culprit.isEmpty {
                                Text(ep.culprit)
                                    .font(.caption2)
                                    .foregroundStyle(HDTheme.muted)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
    }

    private func thermalBox(label: String, icon: String, t: ThermalSummary, accent: Color) -> some View {
        let hot = (t.currentTemp ?? 0) >= 90
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(label, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                Spacer()
                Text(deg(t.currentTemp))
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(hot ? HDTheme.red : HDTheme.text)
            }
            Divider().overlay(HDTheme.line)
            miniRow("Current ≥90°C", t.currentStreakSec > 0 ? formatDuration(t.currentStreakSec) : "0s", tint: t.currentStreakSec > 0 ? HDTheme.red : HDTheme.muted)
            miniRow("Longest streak", t.maxStreak24hSec > 0 ? formatDuration(t.maxStreak24hSec) : "None", tint: t.maxStreak24hSec > 0 ? HDTheme.amber : HDTheme.muted)
            miniRow("Total ≥90°C (24h)", t.totalOver9024hSec > 0 ? "\(formatDuration(t.totalOver9024hSec)) (\(t.episodesCount)x)" : "0s", tint: t.totalOver9024hSec > 0 ? HDTheme.amber : HDTheme.muted)
            miniRow("24h Peak", t.peak24h != nil ? "\(deg(t.peak24h)) · \(formatShortTime(t.peak24hTs))" : "—", tint: (t.peak24h ?? 0) >= 90 ? HDTheme.red : HDTheme.text)
        }
        .padding(11)
        .background((hot ? HDTheme.red.opacity(0.10) : Color.white.opacity(0.03)), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(hot ? HDTheme.red.opacity(0.45) : HDTheme.line))
    }

    private func miniRow(_ k: String, _ v: String, tint: Color) -> some View {
        HStack {
            Text(k).font(.caption2).foregroundStyle(HDTheme.muted)
            Spacer()
            Text(v).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
        }
    }
}

// MARK: - 24h Battery Card

private struct Battery24hCard: View {
    let monitor: MonitorDump
    let battery: BatterySummary

    private let cols = [GridItem(.adaptive(minimum: 140), spacing: 8)]

    private var stateText: String {
        if battery.charging { return "Charging · AC" }
        if battery.ac { return battery.status == "Full" ? "Full · AC" : "Plugged in" }
        return "On battery"
    }

    private var domain: ClosedRange<Date> {
        let start = monitor.history.first?.startDate ?? Date().addingTimeInterval(-86400)
        return start...max(Date(), start.addingTimeInterval(60))
    }

    var body: some View {
        HDCard(title: "Battery (24h)", icon: battery.charging ? "battery.100percent.bolt" : "battery.75percent") {
            LazyVGrid(columns: cols, spacing: 8) {
                HDMetricBox(
                    title: "Charge",
                    value: "\(battery.percent)%",
                    sub: stateText,
                    tint: (battery.percent <= 15 && !battery.ac) ? HDTheme.red : HDTheme.lime
                )
                HDMetricBox(
                    title: battery.charging ? "Charge Rate" : "Power Draw",
                    value: battery.powerW.map { String(format: "%.1f W", $0) } ?? "—",
                    sub: battery.ac && !battery.charging ? "AC idle" : (battery.charging ? "Charging" : "Discharging")
                )
                HDMetricBox(
                    title: "Health",
                    value: battery.healthPct.map { String(format: "%.0f%%", $0) } ?? "—",
                    sub: battery.cycles.map { "\($0) cycles" } ?? "Design capacity",
                    tint: (battery.healthPct ?? 100) < 65 ? HDTheme.amber : HDTheme.text
                )
                HDMetricBox(
                    title: "24h Range",
                    value: battery.min24h.map { lo in "\(lo)–\(battery.max24h ?? lo)%" } ?? "—",
                    sub: battery.onBattery24hSec > 0 ? "Battery \(formatDuration(battery.onBattery24hSec))" : "On AC all day"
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
                            .foregroundStyle(HDTheme.lime.opacity(pt.chg == true ? 0.20 : 0.08))
                        }
                    }
                    ForEach(monitor.history) { pt in
                        if let b = pt.bat {
                            LineMark(x: .value("Time", pt.date), y: .value("Charge %", b))
                                .foregroundStyle(HDTheme.lime)
                                .interpolationMethod(.monotone)
                        }
                    }
                    PointMark(x: .value("Time", Date()), y: .value("Charge %", battery.percent))
                        .foregroundStyle(HDTheme.lime)
                        .symbolSize(28)
                }
                .chartXScale(domain: domain)
                .chartYScale(domain: 0...100)
                .frame(height: 145)

                HStack(spacing: 14) {
                    Label("Charge %", systemImage: "circle.fill").foregroundStyle(HDTheme.lime)
                    Label("Charging / AC", systemImage: "square.fill").foregroundStyle(HDTheme.lime.opacity(0.45))
                    Spacer()
                }
                .font(.caption2)
            }
        }
    }
}

// MARK: - Services, Sessions, GPU/CPU/Docker Cards

private struct ServicesHealthCard: View {
    let services: [ServiceHealth]
    private let cols = [GridItem(.adaptive(minimum: 155), spacing: 8)]

    var body: some View {
        let upCount = services.filter(\.up).count
        HDCard(title: "Services & Checks (\(upCount)/\(services.count) Up)", icon: "checkmark.shield.fill") {
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach(services) { svc in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(svc.up ? HDTheme.lime : HDTheme.red)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 3) {
                                Text(svc.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HDTheme.text)
                                    .lineLimit(1)
                                if let port = svc.port {
                                    Text(":\(String(port))")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(HDTheme.muted)
                                }
                            }
                            HStack(spacing: 4) {
                                Text(svc.detail)
                                    .font(.caption2)
                                    .foregroundStyle(svc.up ? HDTheme.muted : HDTheme.red)
                                    .lineLimit(1)
                                if let ms = svc.latencyMs {
                                    Text("· \(String(format: "%.0fms", ms))")
                                        .font(.caption2)
                                        .monospacedDigit()
                                        .foregroundStyle(HDTheme.muted)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(9)
                    .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(svc.up ? HDTheme.line : HDTheme.red.opacity(0.45)))
                }
            }
        }
    }
}

private struct LoginAuditCard: View {
    let active: [LoginSession]
    let history: [LoginSession]
    let failed24h: Int

    var body: some View {
        HDCard(title: "Active Sessions & Recent Logins", icon: "person.badge.key.fill") {
            HStack {
                Text("Active Right Now (\(active.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HDTheme.muted)
                Spacer()
                if failed24h > 0 {
                    Text("\(failed24h) failed (24h)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(HDTheme.red)
                }
            }

            if active.isEmpty {
                Text("No active desktop or SSH sessions.")
                    .font(.caption)
                    .foregroundStyle(HDTheme.muted)
            } else {
                ForEach(active) { s in
                    HStack(spacing: 9) {
                        Circle().fill(HDTheme.lime).frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(s.user)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(HDTheme.text)
                                Text(s.kind)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(HDTheme.lime)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(HDTheme.lime.opacity(0.14), in: Capsule())
                            }
                            Text([s.deviceName, s.sourceIp == "local" ? nil : s.sourceIp, formatTime(s.startTs)]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(HDTheme.muted)
                                .lineLimit(1)
                        }
                        Spacer()
                        if let d = s.durationSec {
                            Text(formatDuration(d))
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(HDTheme.text)
                        }
                    }
                    .padding(9)
                    .background(HDTheme.lime.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            if !history.isEmpty {
                Divider().overlay(HDTheme.line)
                Text("Recent Logins (72h)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HDTheme.muted)

                VStack(spacing: 6) {
                    ForEach(history.prefix(15)) { h in
                        let isFail = h.kind.contains("Failed")
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(h.user)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(HDTheme.text)
                                    Text(h.kind)
                                        .font(.caption2)
                                        .foregroundStyle(isFail ? HDTheme.red : HDTheme.muted)
                                }
                                Text("\(h.deviceName.isEmpty ? h.sourceIp : "\(h.deviceName) (\(h.sourceIp))") · \(formatTime(h.startTs))")
                                    .font(.caption2)
                                    .foregroundStyle(HDTheme.muted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(isFail ? "Blocked" : formatDuration(h.durationSec ?? 0))
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(isFail ? HDTheme.red : HDTheme.text)
                        }
                    }
                }
            }
        }
    }
}

private struct GPUConsumersCard: View {
    let procs: [GPUServiceProc]

    var body: some View {
        HDCard(title: "GPU Processes", icon: "square.stack.3d.up.fill") {
            if procs.isEmpty {
                Text("No active GPU processes.")
                    .font(.caption)
                    .foregroundStyle(HDTheme.muted)
            } else {
                ForEach(procs) { p in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.name).font(.subheadline.weight(.medium)).foregroundStyle(HDTheme.text).lineLimit(1)
                            Text("\(p.service) · PID \(String(p.pid)) · \(p.procType)").font(.caption2).foregroundStyle(HDTheme.muted).lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(p.vramMB > 0 ? String(format: "%.0f MB", p.vramMB) : "—")
                                .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(HDTheme.cyan)
                            if let sm = p.smPct {
                                Text("SM \(Int(sm))%").font(.caption2).monospacedDigit().foregroundStyle(HDTheme.muted)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct CPUConsumersCard: View {
    let procs: [CPUServiceProc]

    var body: some View {
        HDCard(title: "Top CPU Services", icon: "cpu.fill") {
            if procs.isEmpty {
                Text("No process data.").font(.caption).foregroundStyle(HDTheme.muted)
            } else {
                ForEach(procs.prefix(8)) { p in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.name).font(.subheadline.weight(.medium)).foregroundStyle(HDTheme.text).lineLimit(1)
                            Text("\(p.service) · PID \(String(p.pid))").font(.caption2).foregroundStyle(HDTheme.muted).lineLimit(1)
                        }
                        Spacer()
                        Text(String(format: "%.1f%% CPU", p.cpuPct))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(p.cpuPct > 60 ? HDTheme.amber : HDTheme.text)
                        Text(String(format: "· %.1f%% RAM", p.memPct))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(HDTheme.muted)
                    }
                }
            }
        }
    }
}

private struct DockerStatsCard: View {
    let stats: [DockerStat]

    var body: some View {
        HDCard(title: "Container Resource Usage", icon: "shippingbox.fill") {
            ForEach(stats) { s in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.name).font(.subheadline.weight(.semibold)).foregroundStyle(HDTheme.text)
                        Text("Net \(s.netIO)").font(.caption2).foregroundStyle(HDTheme.muted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(s.cpuPct).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(HDTheme.lime)
                        Text(s.memUsage).font(.caption2).monospacedDigit().foregroundStyle(HDTheme.muted)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}
