import SwiftUI
import Charts

// MARK: - Formatting Helpers for Monitoring

func formatDuration(_ seconds: Int) -> String {
    if seconds <= 0 { return "0s" }
    let d = seconds / 86400
    let h = (seconds % 86400) / 3600
    let m = (seconds % 3600) / 60
    let s = seconds % 60
    if d > 0 { return "\(d)d \(h)h \(m)m" }
    if h > 0 { return "\(h)h \(m)m \(s)s" }
    if m > 0 { return "\(m)m \(s)s" }
    return "\(s)s"
}

func formatTime(_ ts: Double?) -> String {
    guard let ts, ts > 0 else { return "—" }
    let d = Date(timeIntervalSince1970: ts)
    let df = DateFormatter()
    df.dateFormat = Calendar.current.isDateInToday(d) ? "hh:mm:ss a" : "MMM d, hh:mm a"
    return df.string(from: d)
}

func formatShortTime(_ ts: Double?) -> String {
    guard let ts, ts > 0 else { return "—" }
    let d = Date(timeIntervalSince1970: ts)
    let df = DateFormatter()
    df.dateFormat = "hh:mm a"
    return df.string(from: d)
}

func formatSpeed(_ bytesPerSec: Double) -> String {
    if bytesPerSec >= 1_048_576 {
        return String(format: "%.1f MB/s", bytesPerSec / 1_048_576)
    } else if bytesPerSec >= 1024 {
        return String(format: "%.0f KB/s", bytesPerSec / 1024)
    }
    return String(format: "%.0f B/s", bytesPerSec)
}

func formatMbps(_ bytesPerSec: Double) -> String {
    let mbps = (bytesPerSec * 8) / 1_000_000
    if mbps >= 100 { return String(format: "%.0f Mbps", mbps) }
    if mbps >= 1 { return String(format: "%.1f Mbps", mbps) }
    return String(format: "%.0f Kbps", (bytesPerSec * 8) / 1000)
}

func formatBytes(_ bytes: Double) -> String {
    if bytes >= 1_073_741_824 {
        return String(format: "%.2f GB", bytes / 1_073_741_824)
    } else if bytes >= 1_048_576 {
        return String(format: "%.1f MB", bytes / 1_048_576)
    } else if bytes >= 1024 {
        return String(format: "%.0f KB", bytes / 1024)
    }
    return String(format: "%.0f B", bytes)
}

func formatCount(_ n: Int64) -> String {
    if n >= 1_000_000_000 { return String(format: "%.2fB", Double(n) / 1e9) }
    if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1e6) }
    if n >= 1_000 { return String(format: "%.1fK", Double(n) / 1e3) }
    return "\(n)"
}

// MARK: - Server Check View

struct ServerCheckView: View {
    @EnvironmentObject var m: DeckModel

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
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
                        Thermal90Card(monitor: data.monitor)
                        if let battery = data.monitor.battery {
                            BatteryHistoryCard(monitor: data.monitor, battery: battery)
                        }
                    }
                    ServicesHealthCard(services: data.services)
                    HStack(alignment: .top, spacing: 12) {
                        if !data.gpuProcs.isEmpty || !m.s.gpuName.isEmpty {
                            GPUConsumersCard(procs: data.gpuProcs)
                        }
                        CPUConsumersCard(procs: data.cpuProcs)
                    }
                    if !data.dockerStats.isEmpty {
                        DockerStatsCard(stats: data.dockerStats)
                    }
                    LoginAuditCard(
                        active: data.activeSessions,
                        history: data.loginHistory,
                        failed24h: data.failedLogins24h
                    )
                } else if m.loadingTab == .serverCheck {
                    loadingPlaceholder("Running server checks…")
                } else {
                    loadingPlaceholder("Click Refresh to load server diagnostics.")
                }
            }
            .padding(16)
        }
    }

    private func errorBanner(_ msg: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(msg).font(.callout)
            Spacer()
        }
        .padding(10)
        .background(.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }

    private var daemonNoticeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill").foregroundStyle(.orange)
            Text("For 24-hour temperature history, 90°C+ streaks and network totals, install the optional monitor on this host: helpers/linux/install-monitor.sh (no sudo).")
                .font(.caption)
            Spacer()
        }
        .padding(10)
        .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }

    private func alertsStrip(_ data: ServerCheckData) -> some View {
        HStack(spacing: 10) {
            if data.failedLogins24h > 0 {
                Label("\(data.failedLogins24h) failed SSH login(s) in 24h", systemImage: "shield.lefthalf.filled.badge.checkmark")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.red.opacity(0.18), in: Capsule())
                    .foregroundStyle(.red)
            }
            if !data.failedUnits.isEmpty {
                Label("\(data.failedUnits.count) failed unit(s): \(data.failedUnits.joined(separator: ", "))", systemImage: "xmark.octagon.fill")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
            }
            if data.rebootRequired {
                Label("Restart required for updates", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(.yellow.opacity(0.2), in: Capsule())
            }
            Spacer()
        }
    }

    private func loadingPlaceholder(_ text: String) -> some View {
        VStack(spacing: 10) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }
}

// MARK: - 90°C+ Continuous Thermal Monitor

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

private struct Thermal90Card: View {
    let monitor: MonitorDump

    var body: some View {
        Card(title: "CPU & GPU Thermal Monitor (90°C+ Continuous Tracking)", icon: "flame.fill") {
            HStack(spacing: 12) {
                thermalPanel(label: "CPU", icon: "cpu", t: monitor.thermal.cpu, accent: .blue)
                thermalPanel(label: "GPU", icon: "square.stack.3d.up", t: monitor.thermal.gpu, accent: .orange)
            }

            if monitor.history.count >= 2 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("24-Hour Temperature Timeline")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Chart {
                        RuleMark(y: .value("90°C Threshold", 90))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(.red.opacity(0.75))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("90°C").font(.caption2).foregroundStyle(.red)
                            }
                        temperatureMarks(monitor.history, sensor: "GPU", color: .orange, peak: \.gpuT, avg: \.gpuAvg)
                        temperatureMarks(monitor.history, sensor: "CPU", color: .blue, peak: \.cpuT, avg: \.cpuAvg)
                    }
                    .chartYScale(domain: 20...105)
                    .frame(height: 150)
                    Text(temperatureCaption(monitor.history))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }

            let allEpisodes: [(String, ThermalEpisode)] =
                monitor.thermal.cpu.episodes.map { ("CPU", $0) } +
                monitor.thermal.gpu.episodes.map { ("GPU", $0) }
            if !allEpisodes.isEmpty {
                Divider()
                Text("90°C+ Continuous Episodes (Last 24h)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                    GridRow {
                        Text("Sensor"); Text("Window"); Text("Duration"); Text("Peak"); Text("Top Service")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(allEpisodes.sorted(by: { $0.1.startTs > $1.1.startTs }), id: \.1.id) { sensor, ep in
                        GridRow {
                            Text(sensor)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background((sensor == "CPU" ? Color.blue : Color.orange).opacity(0.18), in: Capsule())
                            Text("\(formatShortTime(ep.startTs)) → \(ep.active == true ? "Now" : formatShortTime(ep.endTs))")
                                .monospacedDigit()
                            Text(formatDuration(ep.durationSec))
                                .fontWeight(.semibold).foregroundStyle(.red).monospacedDigit()
                            Text(String(format: "%.0f°C", ep.peakTemp)).monospacedDigit()
                            Text(ep.culprit.isEmpty ? "—" : ep.culprit)
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        .font(.caption)
                    }
                }
            }
        }
    }

    private func thermalPanel(label: String, icon: String, t: ThermalSummary, accent: Color) -> some View {
        let hot = (t.currentTemp ?? 0) >= 90
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(label, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(accent)
                Spacer()
                Text(deg(t.currentTemp))
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(hot ? .red : .primary)
            }
            Divider()
            statRow("Current 90°C+ streak",
                    value: t.currentStreakSec > 0 ? formatDuration(t.currentStreakSec) : "0s (Normal)",
                    highlight: t.currentStreakSec > 0 ? .red : .secondary)
            statRow("Longest continuous 90°C+ (24h)",
                    value: t.maxStreak24hSec > 0 ? formatDuration(t.maxStreak24hSec) : "None",
                    highlight: t.maxStreak24hSec > 0 ? .orange : .secondary)
            if let s = t.maxStreakStart, t.maxStreak24hSec > 0 {
                Text("Streak timing: \(formatShortTime(s)) → \(formatShortTime(t.maxStreakEnd))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            statRow("Total time ≥ 90°C (24h)",
                    value: t.totalOver9024hSec > 0 ? "\(formatDuration(t.totalOver9024hSec)) (\(t.episodesCount)x)" : "0s",
                    highlight: t.totalOver9024hSec > 0 ? .orange : .secondary)
            statRow("24h Peak Temp",
                    value: t.peak24h != nil ? "\(deg(t.peak24h)) at \(formatShortTime(t.peak24hTs))" : "—",
                    highlight: (t.peak24h ?? 0) >= 90 ? .red : .primary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(hot ? Color.red.opacity(0.08) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hot ? Color.red.opacity(0.5) : Color.secondary.opacity(0.2)))
    }

    private func statRow(_ title: String, value: String, highlight: Color) -> some View {
        HStack {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(highlight)
        }
    }
}

// MARK: - Server Health Checks

private struct ServicesHealthCard: View {
    let services: [ServiceHealth]
    private let cols = [GridItem(.adaptive(minimum: 180), spacing: 10)]

    var body: some View {
        let upCount = services.filter(\.up).count
        Card(title: "Services and checks (\(upCount) of \(services.count) up)", icon: "checkmark.shield") {
            LazyVGrid(columns: cols, spacing: 10) {
                ForEach(services) { svc in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(svc.up ? .green : .red)
                            .frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(svc.name).font(.callout.weight(.medium)).lineLimit(1)
                                if let port = svc.port {
                                    Text(":\(String(port))").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                            HStack(spacing: 4) {
                                Text(svc.detail).font(.caption2).foregroundStyle(svc.up ? Color.secondary : Color.red)
                                if let ms = svc.latencyMs {
                                    Text("· \(String(format: "%.0f ms", ms))").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(9)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(svc.up ? Color.secondary.opacity(0.18) : Color.red.opacity(0.4)))
                }
            }
        }
    }
}

// MARK: - GPU & CPU Services Consumers

private struct GPUConsumersCard: View {
    let procs: [GPUServiceProc]

    var body: some View {
        Card(title: "Services Using GPU", icon: "square.stack.3d.up.fill") {
            if procs.isEmpty {
                Text("No active GPU processes.").font(.callout).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow {
                        Text("Process / Service"); Text("Type"); Text("VRAM").gridColumnAlignment(.trailing); Text("SM%").gridColumnAlignment(.trailing)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(procs) { p in
                        GridRow {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).font(.callout.weight(.medium)).lineLimit(1)
                                Text("\(p.service) · PID \(String(p.pid))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(p.procType)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background((p.procType == "Compute" ? Color.purple : Color.blue).opacity(0.18), in: Capsule())
                            Text(p.vramMB > 0 ? String(format: "%.0f MB", p.vramMB) : "—").monospacedDigit().font(.caption)
                            Text(p.smPct.map { String(format: "%.0f%%", $0) } ?? "—").monospacedDigit().font(.caption)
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
        Card(title: "Services Using CPU", icon: "cpu.fill") {
            if procs.isEmpty {
                Text("No process data.").font(.callout).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                    GridRow {
                        Text("Process / Service"); Text("CPU").gridColumnAlignment(.trailing); Text("RAM").gridColumnAlignment(.trailing)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    ForEach(procs.prefix(10)) { p in
                        GridRow {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.name).font(.callout.weight(.medium)).lineLimit(1)
                                Text("\(p.service) · PID \(String(p.pid))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text(String(format: "%.1f%%", p.cpuPct))
                                .monospacedDigit().font(.caption.weight(p.cpuPct > 50 ? .bold : .regular))
                                .foregroundStyle(p.cpuPct > 80 ? .red : (p.cpuPct > 40 ? .orange : .primary))
                            Text(String(format: "%.1f%%", p.memPct)).monospacedDigit().font(.caption)
                        }
                    }
                }
            }
        }
    }
}

private struct DockerStatsCard: View {
    let stats: [DockerStat]

    var body: some View {
        Card(title: "Docker Containers Resource Usage", icon: "shippingbox.fill") {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                GridRow {
                    Text("Container"); Text("CPU").gridColumnAlignment(.trailing); Text("Memory").gridColumnAlignment(.trailing); Text("Net I/O").gridColumnAlignment(.trailing)
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(stats) { s in
                    GridRow {
                        Text(s.name).font(.callout.weight(.medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text(s.cpuPct).monospacedDigit().font(.caption)
                        Text(s.memUsage).monospacedDigit().font(.caption)
                        Text(s.netIO).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - Login & Access Audit

private struct LoginAuditCard: View {
    let active: [LoginSession]
    let history: [LoginSession]
    let failed24h: Int

    var body: some View {
        Card(title: "Who is logged in", icon: "person.badge.key.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Active Sessions Right Now (\(active.count))")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if failed24h > 0 {
                        Text("\(failed24h) failed attempts (24h)")
                            .font(.caption.weight(.semibold)).foregroundStyle(.red)
                    }
                }
                if active.isEmpty {
                    Text("No active desktop or SSH sessions reported.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(active) { s in
                        HStack(spacing: 10) {
                            Circle().fill(.green).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(s.user).font(.callout.weight(.semibold))
                                    Text(s.kind)
                                        .font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
                                        .background(.green.opacity(0.18), in: Capsule())
                                    if !s.deviceName.isEmpty {
                                        Text(s.deviceName).font(.caption).foregroundStyle(.secondary)
                                    }
                                    if s.sourceIp != "local" {
                                        Text("(\(s.sourceIp))").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }
                                Text("Logged in at \(formatTime(s.startTs)) · \(s.detail)")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let d = s.durationSec {
                                Text(formatDuration(d))
                                    .font(.callout.weight(.semibold)).monospacedDigit()
                            }
                        }
                        .padding(8)
                        .background(Color.green.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                }

                Divider()

                Text("Login History (Last 72 Hours)")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                if history.isEmpty {
                    Text("No recent login events found.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                        GridRow {
                            Text("User"); Text("Type"); Text("From (Device / IP)"); Text("Login Time"); Text("Duration").gridColumnAlignment(.trailing)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        ForEach(history.prefix(20)) { h in
                            let isFail = h.kind.contains("Failed")
                            GridRow {
                                Text(h.user).font(.caption.weight(.medium))
                                Text(h.kind)
                                    .font(.caption2)
                                    .foregroundStyle(isFail ? Color.red : (h.active ? Color.green : Color.secondary))
                                Text(h.deviceName.isEmpty ? h.sourceIp : "\(h.deviceName) (\(h.sourceIp))")
                                    .font(.caption).lineLimit(1)
                                Text(formatTime(h.startTs)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                Text(isFail ? "Blocked" : (h.active ? "Active (\(formatDuration(h.durationSec ?? 0)))" : formatDuration(h.durationSec ?? 0)))
                                    .font(.caption.weight(.medium)).monospacedDigit()
                                    .foregroundStyle(isFail ? .red : (h.active ? .green : .primary))
                            }
                        }
                    }
                }
            }
        }
    }
}
