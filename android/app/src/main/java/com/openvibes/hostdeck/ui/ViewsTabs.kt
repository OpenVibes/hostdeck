package com.openvibes.hostdeck.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.hostdeck.protocol.BatteryMonitorData
import com.openvibes.hostdeck.protocol.HealthData
import com.openvibes.hostdeck.protocol.HostdeckProtocol
import com.openvibes.hostdeck.protocol.MonitorData
import com.openvibes.hostdeck.protocol.NetworkData
import com.openvibes.hostdeck.protocol.UsbData
import java.text.NumberFormat
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun HealthTabContent(
    data: HealthData?,
    loading: Boolean,
    modifier: Modifier = Modifier,
) {
    if (data == null) {
        HdCard(modifier = modifier) {
            Text(if (loading) "Loading health diagnostics…" else "Pull down to refresh health diagnostics.", color = HdColors.Muted)
        }
        return
    }

    Column(modifier = modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        // Alert badges
        val hasAlerts = data.failedLogins24h > 0 || data.failedUnits.isNotEmpty() || data.rebootRequired
        if (hasAlerts) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (data.failedLogins24h > 0) {
                    HdPill("${data.failedLogins24h} failed SSH logins in 24 h", tone = PillTone.Bad)
                }
                if (data.failedUnits.isNotEmpty()) {
                    HdPill("Failed: ${data.failedUnits.joinToString(", ")}", tone = PillTone.Bad)
                }
                if (data.rebootRequired) {
                    HdPill("Restart required for updates", tone = PillTone.Warn)
                }
            }
        }

        // 24-hour Temperatures chart
        if (data.monitor.daemonRunning) {
            HdCard(title = "Temperatures") {
                Temperature24hChart(history = data.monitor.history)
            }
        }

        // Battery health & 24h chart
        if (data.monitor.daemonRunning && data.monitor.battery != null) {
            BatteryHealthCard(monitor = data.monitor, battery = data.monitor.battery)
        }

        // Services & checks
        val upCount = data.services.count { it.up }
        HdCard(title = "Services and checks · $upCount of ${data.services.size} up") {
            if (data.services.isEmpty()) {
                Text("No checks configured.", color = HdColors.Muted, fontSize = 13.sp)
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (pair in data.services.chunked(2)) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            for (svc in pair) {
                                val shape = RoundedCornerShape(12.dp)
                                val borderColor = if (svc.up) HdColors.Line else HdColors.Red.copy(alpha = 0.45f)
                                Column(
                                    modifier = Modifier
                                        .weight(1f)
                                        .clip(shape)
                                        .background(HdColors.ItemBg)
                                        .border(1.dp, borderColor, shape)
                                        .padding(horizontal = 11.dp, vertical = 9.dp),
                                    verticalArrangement = Arrangement.spacedBy(3.dp),
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        StatusDot(state = if (svc.up) DotState.Up else DotState.Down, size = 8.dp)
                                        Text(
                                            text = buildString {
                                                append(svc.name)
                                                if (svc.port != null) append(":${svc.port}")
                                            },
                                            color = HdColors.Text,
                                            fontSize = 13.5.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    val latency = svc.latencyMs?.let { " · ${it.roundToInt()} ms" } ?: ""
                                    Text(
                                        text = "${svc.detail}$latency",
                                        color = HdColors.Muted,
                                        fontSize = 11.5.sp,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            if (pair.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }

        // Active Sessions & Recent Logins
        HdCard(title = "Who is logged in") {
            if (data.activeSessions.isEmpty()) {
                Text("Nobody.", color = HdColors.Muted, fontSize = 13.sp)
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    for (sess in data.activeSessions) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(HdColors.ItemBg)
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            StatusDot(state = DotState.Up, size = 8.dp)
                            Column(modifier = Modifier.weight(1f)) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(sess.user, color = HdColors.Text, fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp)
                                    HdPill(sess.kind, tone = PillTone.Ok)
                                }
                                val origin = sess.deviceName.ifBlank { sess.sourceIp }
                                Text(
                                    text = "$origin · since ${HostdeckProtocol.formatWhen(sess.startTs)}",
                                    color = HdColors.Muted,
                                    fontSize = 12.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Text(
                                text = HostdeckProtocol.formatDuration(sess.durationSec),
                                color = HdColors.Muted,
                                fontSize = 12.5.sp,
                            )
                        }
                    }
                }
            }

            if (data.loginHistory.isNotEmpty()) {
                Text(
                    text = "RECENT LOGINS",
                    color = HdColors.Muted,
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    letterSpacing = 1.sp,
                    modifier = Modifier.padding(top = 8.dp),
                )
                for (item in data.loginHistory.take(20)) {
                    val isFailed = item.kind.contains("Failed", ignoreCase = true)
                    HdTableRow {
                        Column(Modifier.weight(1f)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(item.user, color = HdColors.Text, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                                if (isFailed) {
                                    HdPill(item.kind, tone = PillTone.Bad)
                                } else {
                                    Text(item.kind, color = HdColors.Muted, fontSize = 12.sp)
                                }
                            }
                            val from = if (item.deviceName.isNotBlank()) "${item.deviceName} (${item.sourceIp})" else item.sourceIp
                            Text(
                                text = "$from · ${HostdeckProtocol.formatWhen(item.startTs)}",
                                color = HdColors.Muted,
                                fontSize = 11.5.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Text(
                            text = if (item.active) "now" else HostdeckProtocol.formatDuration(item.durationSec),
                            color = HdColors.Muted,
                            fontSize = 12.sp,
                        )
                    }
                }
            }
        }

        // Using the CPU
        if (data.cpuProcs.isNotEmpty()) {
            HdCard(title = "Using the CPU") {
                Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp)) {
                    Text("Process", color = HdColors.Muted, fontSize = 12.sp, modifier = Modifier.weight(1f))
                    Text("CPU", color = HdColors.Muted, fontSize = 12.sp, textAlign = TextAlign.End, modifier = Modifier.width(58.dp))
                    Text("RAM", color = HdColors.Muted, fontSize = 12.sp, textAlign = TextAlign.End, modifier = Modifier.width(58.dp))
                }
                for (p in data.cpuProcs.take(10)) {
                    HdTableRow {
                        Column(Modifier.weight(1f)) {
                            Text(p.name, color = HdColors.Text, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (p.service.isNotBlank()) {
                                Text(p.service, color = HdColors.Muted, fontSize = 11.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        Text(String.format(Locale.US, "%.1f%%", p.cpuPct), color = HdColors.Text, fontSize = 12.5.sp, textAlign = TextAlign.End, modifier = Modifier.width(58.dp))
                        Text(String.format(Locale.US, "%.1f%%", p.memPct), color = HdColors.Muted, fontSize = 12.5.sp, textAlign = TextAlign.End, modifier = Modifier.width(58.dp))
                    }
                }
            }
        }

        // Using the GPU
        if (data.gpuProcs.isNotEmpty()) {
            HdCard(title = "Using the GPU") {
                Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp)) {
                    Text("Process", color = HdColors.Muted, fontSize = 12.sp, modifier = Modifier.weight(1f))
                    Text("VRAM", color = HdColors.Muted, fontSize = 12.sp, textAlign = TextAlign.End, modifier = Modifier.width(80.dp))
                }
                for (p in data.gpuProcs) {
                    HdTableRow {
                        Column(Modifier.weight(1f)) {
                            Text(p.name, color = HdColors.Text, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (p.service.isNotBlank()) {
                                Text(p.service, color = HdColors.Muted, fontSize = 11.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                        Text("${p.vramMb.roundToInt()} MB", color = HdColors.Text, fontSize = 12.5.sp, textAlign = TextAlign.End, modifier = Modifier.width(80.dp))
                    }
                }
            }
        }

        // Container stats
        if (data.dockerStats.isNotEmpty()) {
            HdCard(title = "Containers") {
                for (c in data.dockerStats) {
                    HdTableRow {
                        Column(Modifier.weight(1f)) {
                            Text(c.name, color = HdColors.Text, fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp)
                            Text("Mem ${c.memUsage} · Net ${c.netIo}", color = HdColors.Muted, fontSize = 11.5.sp)
                        }
                        HdPill("CPU ${c.cpuPct}", tone = PillTone.Neutral)
                    }
                }
            }
        }
    }
}

@Composable
private fun BatteryHealthCard(
    monitor: MonitorData,
    battery: BatteryMonitorData,
) {
    val stateLabel = when {
        battery.charging -> "charging"
        battery.ac -> if (battery.status == "Full") "full, plugged in" else "plugged in, not charging"
        else -> "on battery"
    }
    val healthStr = listOfNotNull(
        battery.healthPct?.let { "${it.roundToInt()}% of design capacity" },
        battery.cycles?.let { "$it cycles" },
    ).joinToString(" · ").ifEmpty { "—" }

    val rangeStr = if (battery.min24h != null && battery.max24h != null) {
        val tail = if (battery.onBattery24hSec > 0) {
            " · on battery ${HostdeckProtocol.formatDuration(battery.onBattery24hSec)}"
        } else {
            " · plugged in the whole time"
        }
        "${battery.min24h}–${battery.max24h}%$tail"
    } else {
        "—"
    }

    val spans = monitor.history.filter { it.ac }.map { p ->
        ChartSpan(
            startTs = p.tsStart,
            endTs = p.ts + 60.0,
            color = if (p.charging) HdColors.Lime.copy(alpha = 0.22f) else HdColors.Lime.copy(alpha = 0.09f),
        )
    }

    HdCard(title = "Battery") {
        HdKeyValueRow("Charge", "${battery.percent}% · $stateLabel", rightAlignValue = true)
        HdKeyValueRow(
            if (battery.charging) "Charging rate" else "Power draw",
            battery.powerW?.let { String.format(Locale.US, "%.1f W", it) } ?: "—",
            rightAlignValue = true,
        )
        HdKeyValueRow("Health", healthStr, rightAlignValue = true)
        HdKeyValueRow("24 h range", rangeStr, rightAlignValue = true)

        Spark24hChart(
            history = monitor.history,
            valueOf = { it.batteryPct },
            lo = 0.0,
            hi = 100.0,
            lineColor = HdColors.Lime,
            spans = spans,
        )
        Text(
            text = buildAnnotatedString {
                withStyle(SpanStyle(color = HdColors.Muted)) { append("Last 24 hours · ") }
                withStyle(SpanStyle(color = HdColors.Lime)) { append("charge") }
                withStyle(SpanStyle(color = HdColors.Muted)) { append(" · shaded while plugged in") }
            },
            fontSize = 12.sp,
        )
    }
}

@Composable
fun NetworkTabContent(
    data: NetworkData?,
    loading: Boolean,
    modifier: Modifier = Modifier,
) {
    if (data == null) {
        HdCard(modifier = modifier) {
            Text(if (loading) "Loading network telemetry…" else "Pull down to refresh network telemetry.", color = HdColors.Muted)
        }
        return
    }

    val nf = NumberFormat.getIntegerInstance(Locale.US)

    Column(modifier = modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        // 24-hour Wi-Fi signal & Internet Outages Canvas chart
        if (data.monitor.daemonRunning) {
            WifiMonitorCard(monitor = data.monitor)
        }

        // TCP/UDP counters since boot
        val n = data.snmp
        val retransPct = if (n.tcpOut > 0L) String.format(Locale.US, "%.2f", (n.tcpRetrans.toDouble() / n.tcpOut.toDouble()) * 100.0) else "0"
        HdCard(title = "Since boot") {
            HdKeyValueRow("TCP segments in / out", "${nf.format(n.tcpIn)} / ${nf.format(n.tcpOut)}", rightAlignValue = true)
            HdKeyValueRow("TCP retransmits", "${nf.format(n.tcpRetrans)} ($retransPct%)", rightAlignValue = true)
            HdKeyValueRow("Open TCP connections", nf.format(n.tcpCurrEstab), rightAlignValue = true)
            HdKeyValueRow("UDP in / out / errors", "${nf.format(n.udpIn)} / ${nf.format(n.udpOut)} / ${nf.format(n.udpErr)}", rightAlignValue = true)
        }

        // Interfaces
        HdCard(title = "Interfaces") {
            Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp)) {
                Text("Name", color = HdColors.Muted, fontSize = 12.sp, modifier = Modifier.weight(1f))
                Text("Received", color = HdColors.Muted, fontSize = 12.sp, textAlign = TextAlign.End, modifier = Modifier.width(74.dp))
                Text("Sent", color = HdColors.Muted, fontSize = 12.sp, textAlign = TextAlign.End, modifier = Modifier.width(74.dp))
                Text("Err/Drop", color = HdColors.Muted, fontSize = 12.sp, textAlign = TextAlign.End, modifier = Modifier.width(62.dp))
            }
            for (iface in data.interfaces) {
                val errs = iface.rxErrors + iface.txErrors
                val drops = iface.rxDrops + iface.txDrops
                HdTableRow {
                    Text(iface.name, color = HdColors.Cyan, fontFamily = MonoFont, fontSize = 12.5.sp, modifier = Modifier.weight(1f))
                    Text(HostdeckProtocol.formatBytes(iface.rxBytes), color = HdColors.Text, fontSize = 12.5.sp, textAlign = TextAlign.End, modifier = Modifier.width(74.dp))
                    Text(HostdeckProtocol.formatBytes(iface.txBytes), color = HdColors.Text, fontSize = 12.5.sp, textAlign = TextAlign.End, modifier = Modifier.width(74.dp))
                    Text("$errs / $drops", color = HdColors.Muted, fontSize = 12.sp, textAlign = TextAlign.End, modifier = Modifier.width(62.dp))
                }
            }
        }

        // Active Connections
        HdCard(title = "Connections") {
            if (data.connections.isEmpty()) {
                Text("No active sockets reported.", color = HdColors.Muted, fontSize = 13.sp)
            } else {
                for (c in data.connections.take(60)) {
                    val peerHost = c.peerName.ifBlank { c.remoteAddr }
                    HdTableRow {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                HdPill(
                                    "${c.proto} ${c.state}",
                                    tone = if (c.state == "ESTAB") PillTone.Ok else PillTone.Neutral,
                                )
                                if (c.process.isNotBlank()) {
                                    Text(c.process, color = HdColors.Text, fontSize = 13.sp, fontWeight = FontWeight.Medium)
                                }
                            }
                            Text(
                                text = "${c.localAddr}:${c.localPort} → $peerHost:${c.remotePort}",
                                color = HdColors.Muted,
                                fontFamily = MonoFont,
                                fontSize = 11.5.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (c.rttMs != null) {
                            Text(
                                text = "${c.rttMs} ms",
                                color = HdColors.Cyan,
                                fontSize = 12.sp,
                                modifier = Modifier.padding(start = 6.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun WifiMonitorCard(monitor: MonitorData) {
    val w = monitor.wifi
    if (w == null) {
        HdCard(title = "Wi-Fi and internet") {
            Text(
                "This host's monitor is an older version that doesn't record Wi-Fi. Run helpers/linux/install-monitor.sh on it again.",
                color = HdColors.Muted,
                fontSize = 12.5.sp,
            )
        }
        return
    }

    val quality = when {
        w.signalDbm == null -> "no signal"
        w.signalDbm >= -55 -> "excellent"
        w.signalDbm >= -67 -> "good"
        w.signalDbm >= -75 -> "fair"
        else -> "weak"
    }
    val totalChecks = w.checksOk24h + w.checksFail24h
    val liveOutage = w.outages.firstOrNull { it.active }

    val spans = w.outages.map { o ->
        ChartSpan(
            startTs = o.startTs,
            endTs = max(o.endTs, o.startTs + 240.0),
            color = if (o.kind == "wifi") HdColors.Amber.copy(alpha = 0.28f) else HdColors.Red.copy(alpha = 0.28f),
        )
    }

    HdCard(title = "Wi-Fi and internet") {
        val wifiStr = if (w.linkUp) {
            val sigPart = w.signalDbm?.let { " · ${it.roundToInt()} dBm, $quality" } ?: ""
            "${w.ssid.ifBlank { "Connected" }}$sigPart"
        } else {
            "Disconnected"
        }
        HdKeyValueRow("Wi-Fi", wifiStr, rightAlignValue = true)

        Row(
            modifier = Modifier.fillMaxWidth().padding(vertical = 2.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Internet", color = HdColors.Muted, fontSize = 13.sp)
            when (w.internetUp) {
                null -> Text("Checking…", color = HdColors.Muted, fontSize = 13.sp)
                true -> HdPill("Online", tone = PillTone.Ok)
                false -> HdPill(
                    buildString {
                        append("Offline")
                        if (liveOutage != null) append(" since ${HostdeckProtocol.formatWhen(liveOutage.startTs)}")
                    },
                    tone = PillTone.Bad,
                )
            }
        }

        val outageSummary = if (w.outageCount24h > 0) {
            "${w.outageCount24h} · down ${HostdeckProtocol.formatDuration(w.downtime24hSec)} · longest ${HostdeckProtocol.formatDuration(w.longestOutageSec)}"
        } else {
            "None"
        }
        HdKeyValueRow("Outages in 24 h", outageSummary, rightAlignValue = true)

        val reachSummary = if (totalChecks > 0) {
            String.format(Locale.US, "%.1f%% of %d checks", 100.0 * w.checksOk24h / totalChecks, totalChecks)
        } else {
            "—"
        }
        HdKeyValueRow("Reachable", reachSummary, rightAlignValue = true)

        Spark24hChart(
            history = monitor.history,
            valueOf = { it.wifiDbm },
            lo = -95.0,
            hi = -25.0,
            lineColor = HdColors.Cyan,
            spans = spans,
        )
        Text(
            text = buildAnnotatedString {
                withStyle(SpanStyle(color = HdColors.Muted)) { append("Last 24 hours · ") }
                withStyle(SpanStyle(color = HdColors.Cyan)) { append("signal") }
                withStyle(SpanStyle(color = HdColors.Muted)) { append(" · ") }
                withStyle(SpanStyle(color = HdColors.Red)) { append("no internet") }
                withStyle(SpanStyle(color = HdColors.Muted)) { append(" · ") }
                withStyle(SpanStyle(color = HdColors.Amber)) { append("Wi-Fi dropped") }
            },
            fontSize = 12.sp,
        )

        if (w.outages.isNotEmpty()) {
            for (o in w.outages) {
                HdTableRow {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = if (o.kind == "wifi") "Wi-Fi dropped" else "Wi-Fi up, no internet",
                            color = HdColors.Text,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.Medium,
                        )
                        Text(
                            text = "${HostdeckProtocol.formatWhen(o.startTs)} · ${o.ssid.ifBlank { "—" }}",
                            color = HdColors.Muted,
                            fontSize = 11.5.sp,
                        )
                    }
                    HdPill(
                        text = (if (o.active) "now, " else "") + HostdeckProtocol.formatDuration(o.durationSec),
                        tone = if (o.kind == "wifi") PillTone.Warn else PillTone.Bad,
                    )
                }
            }
        }
    }
}

@Composable
fun UsbTabContent(
    data: UsbData?,
    loading: Boolean,
    modifier: Modifier = Modifier,
) {
    if (data == null) {
        HdCard(modifier = modifier) {
            Text(if (loading) "Scanning USB bus…" else "Pull down to refresh USB devices.", color = HdColors.Muted)
        }
        return
    }

    val devices = data.connected.filter { !it.isHub }

    Column(modifier = modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        HdCard(title = "Connected (${devices.size})") {
            if (devices.isEmpty()) {
                Text("No USB devices.", color = HdColors.Muted, fontSize = 13.5.sp)
            } else {
                for (dev in devices) {
                    HdTableRow {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(dev.name, color = HdColors.Text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                            val meta = listOf(dev.manufacturer, dev.deviceClass, dev.speed)
                                .filter { it.isNotBlank() }
                                .joinToString(" · ")
                            if (meta.isNotEmpty()) {
                                Text(meta, color = HdColors.Muted, fontSize = 12.sp)
                            }
                        }
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(HdColors.InputBg)
                                .border(1.dp, HdColors.Line, RoundedCornerShape(6.dp))
                                .padding(horizontal = 7.dp, vertical = 3.dp),
                        ) {
                            Text(
                                text = "${dev.vendorId}:${dev.productId}",
                                color = HdColors.Cyan,
                                fontFamily = MonoFont,
                                fontSize = 11.5.sp,
                            )
                        }
                    }
                }
            }
        }

        if (data.events24h.isNotEmpty()) {
            HdCard(title = "Last 24 hours") {
                for (ev in data.events24h.take(30)) {
                    HdTableRow {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                HdPill(
                                    text = ev.action,
                                    tone = if (ev.action == "connected") PillTone.Ok else PillTone.Neutral,
                                )
                                Text(
                                    text = ev.name,
                                    color = HdColors.Text,
                                    fontSize = 13.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Text(
                                text = "${HostdeckProtocol.formatWhen(ev.timestamp)} · port ${ev.port}",
                                color = HdColors.Muted,
                                fontSize = 11.5.sp,
                            )
                        }
                    }
                }
            }
        }
    }
}
