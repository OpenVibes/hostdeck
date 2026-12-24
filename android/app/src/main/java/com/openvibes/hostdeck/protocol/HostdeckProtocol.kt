package com.openvibes.hostdeck.protocol

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.URLEncoder
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToLong

interface AgentLoader {
    fun readAgentFile(osName: String, fileName: String): String?
}

class AndroidAssetAgentLoader(private val context: Context) : AgentLoader {
    override fun readAgentFile(osName: String, fileName: String): String? =
        try {
            context.assets.open("agent/$osName/$fileName").bufferedReader(Charsets.UTF_8).use { it.readText() }
        } catch (_: Exception) {
            null
        }
}

class FileAgentLoader(private val agentRoot: File) : AgentLoader {
    override fun readAgentFile(osName: String, fileName: String): String? {
        val f = File(File(agentRoot, osName), fileName)
        return if (f.isFile) f.readText(Charsets.UTF_8) else null
    }
}

object HostdeckProtocol {
    const val VERSION = "0.3.0"

    val COMMANDS: Map<String, Int> = mapOf(
        "volume" to 1,
        "mute" to 0,
        "brightness" to 1,
        "lock" to 0,
        "unlock" to 0,
        "login" to 0,
        "media" to 1,
        "open" to 3,
        "quit-browser" to 1,
        "profile" to 1,
        "awake" to 1,
        "night" to 1,
        "dnd" to 1,
        "notify" to 2,
        "docker" to 2,
        "service" to 2,
        "sleep" to 0,
        "shutdown" to 0,
    )

    val VIEWS: Set<String> = setOf("health", "network", "usb")

    val BROWSER_LABELS: Map<String, String> = mapOf(
        "default" to "Default browser",
        "brave" to "Brave",
        "firefox" to "Firefox",
        "chrome" to "Chrome",
        "chromium" to "Chromium",
        "edge" to "Edge",
        "safari" to "Safari",
    )

    /** POSIX shell single-quote escaping matching `q(s)` in hostdeck.py. */
    fun shq(s: String): String = "'" + s.replace("'", "'\\''") + "'"

    fun isAllowedCommand(command: List<String>): Boolean {
        if (command.isEmpty()) return false
        val maxArgs = COMMANDS[command[0]] ?: return false
        return command.size - 1 <= maxArgs
    }

    fun actionTimeoutSeconds(command: List<String>): Int = when (command.firstOrNull()) {
        "login" -> 120
        "docker", "service" -> 60
        else -> 20
    }

    fun agentEnv(host: HostConfig): String {
        val checksJson = JSONArray(host.checks.map { it.toJson() }).toString()
        return "export HOSTDECK_SERVICES=${shq(host.services.joinToString(" "))}\n" +
            "export HOSTDECK_CHECKS=${shq(checksJson)}\n"
    }

    fun buildControlScript(
        host: HostConfig,
        osName: String,
        command: List<String>,
        loader: AgentLoader,
    ): String {
        val agent = loader.readAgentFile(osName, "control.sh")
            ?: error("Missing agent/$osName/control.sh")
        val args = command.joinToString(" ") { shq(it) }
        return agentEnv(host) + agent + "\nhd " + args + "\n"
    }

    fun buildViewScript(
        host: HostConfig,
        osName: String,
        viewName: String,
        loader: AgentLoader,
    ): String? {
        if (viewName !in VIEWS) return null
        loader.readAgentFile(osName, "$viewName.py")?.let { py ->
            return agentEnv(host) + "python3 - <<'HOSTDECK_EOF'\n" + py + "\nHOSTDECK_EOF\n"
        }
        loader.readAgentFile(osName, "$viewName.js")?.let { js ->
            return agentEnv(host) + "osascript -l JavaScript - <<'HOSTDECK_EOF'\n" + js + "\nHOSTDECK_EOF\n"
        }
        return null
    }

    fun mapKernelToOs(unameOut: String): String? = when (unameOut.trim()) {
        "Linux" -> "linux"
        "Darwin" -> "macos"
        else -> null
    }

    fun resolveLink(raw: String): String? {
        val t = raw.trim()
        if (t.isEmpty()) return null
        if (t.startsWith("http://", ignoreCase = true) || t.startsWith("https://", ignoreCase = true)) {
            return t
        }
        if (t.none { it.isWhitespace() } && t.contains('.')) {
            return "https://$t"
        }
        val enc = URLEncoder.encode(t, "UTF-8")
        return "https://www.youtube.com/results?search_query=$enc"
    }

    fun parseChecksInput(text: String): List<HostCheck> =
        text.lineSequence()
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .map { line ->
                val idx = line.indexOf('=')
                if (idx > 0) {
                    val name = line.substring(0, idx).trim()
                    val url = line.substring(idx + 1).trim()
                    HostCheck(name = name.ifEmpty { url }, url = url)
                } else {
                    HostCheck(name = line, url = line)
                }
            }
            .filter { it.url.isNotEmpty() }
            .toList()

    fun formatChecksInput(checks: List<HostCheck>): String =
        checks.joinToString("\n") { "${it.name} = ${it.url}" }

    fun parseStatus(
        text: String,
        state: HostRuntimeState,
        nowSeconds: Double = System.currentTimeMillis() / 1000.0,
    ): HostStatus {
        var os = ""
        var host = ""
        var distro = ""
        var kernel = ""
        var arch = ""
        var desktop = ""
        var load = ""
        var seat = ""
        var profile = ""
        var ip = ""
        var vpn = ""
        var player = ""
        var pstatus = ""
        var title = ""
        var artist = ""
        var uptime = 0L
        var ncpu = 0
        var cpu: Double? = null
        var memTotal: Double? = null
        var memAvail: Double? = null
        var swapTotal: Double? = null
        var swapFree: Double? = null
        var diskSize: Double? = null
        var diskUsed: Double? = null
        var diskAvail: Double? = null
        var gpu: GpuStatus? = null
        var cpuTemp: Double? = null
        var nvmeTemp: Double? = null
        val fans = mutableListOf<Int>()
        var battery: Int? = null
        var batteryStatus = ""
        var volume: Double? = null
        var muted = false
        var awake = false
        var night = false
        var dnd = false
        var locked = false
        var brightness: Double? = null
        var rx: Double? = null
        var tx: Double? = null
        var wifi: WifiQuick? = null
        val containers = mutableListOf<ContainerSummary>()
        val services = mutableListOf<ServiceSummary>()
        val procs = mutableListOf<ProcSummary>()
        val browsers = mutableListOf<String>()
        var caps = emptySet<String>()

        fun nums(v: String): List<Double> =
            v.trim().split(Regex("\\s+")).mapNotNull { it.toDoubleOrNull() }

        for (line in text.lineSequence()) {
            val eq = line.indexOf('=')
            if (eq <= 0) continue
            val k = line.substring(0, eq)
            val v = line.substring(eq + 1).trim()
            when (k) {
                "os" -> os = v
                "host" -> host = v
                "distro" -> distro = v
                "kernel" -> kernel = v
                "arch" -> arch = v
                "desktop" -> desktop = v
                "load" -> load = v
                "seat" -> seat = v
                "profile" -> profile = v
                "ip" -> ip = v
                "vpn" -> vpn = v
                "player" -> player = v
                "pstatus" -> pstatus = v
                "title" -> title = v
                "artist" -> artist = v
                "uptime" -> uptime = v.toLongOrNull()?.takeIf { it >= 0 } ?: 0L
                "ncpu" -> ncpu = v.toIntOrNull()?.takeIf { it >= 0 } ?: 0
                "cpu" -> {
                    val p = nums(v)
                    if (p.size == 2) {
                        val prev = state.prevCpu
                        if (prev != null && p[0] > prev.first) {
                            state.cpuPct = max(0.0, min(1.0, 1.0 - (p[1] - prev.second) / (p[0] - prev.first)))
                        }
                        state.prevCpu = p[0] to p[1]
                        cpu = state.cpuPct
                    }
                }
                "cpupct" -> cpu = v.toDoubleOrNull()
                "mem" -> {
                    val p = nums(v)
                    if (p.size == 2) {
                        memTotal = p[0] * 1024.0
                        memAvail = p[1] * 1024.0
                    }
                }
                "swap" -> {
                    val p = nums(v)
                    if (p.size == 2) {
                        swapTotal = p[0] * 1024.0
                        swapFree = p[1] * 1024.0
                    }
                }
                "disk" -> {
                    val p = nums(v)
                    if (p.size == 3) {
                        diskSize = p[0]
                        diskUsed = p[1]
                        diskAvail = p[2]
                    }
                }
                "gpu" -> {
                    val p = v.split(",").map { it.trim() }
                    if (p.size >= 6) {
                        gpu = GpuStatus(
                            name = p[0].replace("NVIDIA GeForce ", ""),
                            util = (p[1].toDoubleOrNull() ?: 0.0) / 100.0,
                            vramUsedMb = p[2].toDoubleOrNull(),
                            vramTotalMb = p[3].toDoubleOrNull(),
                            temp = p[4].toDoubleOrNull(),
                            powerW = p[5].toDoubleOrNull(),
                        )
                    }
                }
                "cputemp" -> v.toIntOrNull()?.let { cpuTemp = it / 1000.0 }
                "nvmetemp" -> v.toIntOrNull()?.let { nvmeTemp = max(nvmeTemp ?: 0.0, it / 1000.0) }
                "fan" -> v.toIntOrNull()?.takeIf { it >= 0 }?.let { fans.add(it) }
                "bat" -> {
                    val sp = v.indexOf(' ')
                    if (sp > 0) {
                        val pct = v.substring(0, sp).toIntOrNull()
                        if (pct != null) {
                            battery = pct
                            batteryStatus = v.substring(sp + 1).trim()
                        }
                    }
                }
                "volume" -> volume = v.toDoubleOrNull()
                "muted" -> muted = v == "true"
                "awake" -> awake = v == "true"
                "night" -> night = v == "true"
                "dnd" -> dnd = v == "true"
                "locked" -> locked = v == "yes"
                "bright" -> {
                    val p = nums(v)
                    if (p.size == 2 && p[1] > 0.0) {
                        brightness = p[0] / p[1]
                    }
                }
                "net" -> {
                    val p = nums(v)
                    if (p.size == 2) {
                        val prev = state.prevNet
                        if (prev != null) {
                            val dt = max(0.5, nowSeconds - prev.third)
                            rx = max(0.0, (p[0] - prev.first) / dt)
                            tx = max(0.0, (p[1] - prev.second) / dt)
                        }
                        state.prevNet = Triple(p[0], p[1], nowSeconds)
                    }
                }
                "wifi" -> {
                    val bar = v.indexOf('|')
                    if (bar >= 0) {
                        val sig = v.substring(0, bar)
                        val ssid = v.substring(bar + 1)
                        if (ssid.isNotEmpty()) wifi = WifiQuick(ssid = ssid, signal = sig)
                    }
                }
                "docker" -> {
                    val p = v.split("|", limit = 3)
                    if (p.size == 3) containers.add(ContainerSummary(name = p[0], state = p[1], status = p[2]))
                }
                "svc" -> {
                    val p = v.split("|", limit = 2)
                    if (p.size == 2) services.add(ServiceSummary(spec = p[0], state = p[1]))
                }
                "proc" -> {
                    val p = v.split("|", limit = 3)
                    if (p.size == 3) {
                        val c = p[0].toDoubleOrNull()
                        val m = p[1].toDoubleOrNull()
                        if (c != null && m != null) procs.add(ProcSummary(cpu = c, mem = m, name = p[2]))
                    }
                }
                "browser" -> if (v.isNotEmpty()) browsers.add(v)
                "caps" -> caps = v.split(Regex("\\s+")).filter { it.isNotEmpty() }.toSet()
            }
        }

        containers.sortBy { it.name }

        return HostStatus(
            os = os,
            host = host,
            distro = distro,
            kernel = kernel,
            arch = arch,
            desktop = desktop,
            load = load,
            seat = seat,
            profile = profile,
            ip = ip,
            vpn = vpn,
            player = player,
            pstatus = pstatus,
            title = title,
            artist = artist,
            uptime = uptime,
            ncpu = ncpu,
            cpu = cpu,
            memTotal = memTotal,
            memAvail = memAvail,
            swapTotal = swapTotal,
            swapFree = swapFree,
            diskSize = diskSize,
            diskUsed = diskUsed,
            diskAvail = diskAvail,
            gpu = gpu,
            cpuTemp = cpuTemp,
            nvmeTemp = nvmeTemp,
            fans = fans,
            battery = battery,
            batteryStatus = batteryStatus,
            volume = volume,
            muted = muted,
            awake = awake,
            night = night,
            dnd = dnd,
            locked = locked,
            brightness = brightness,
            rx = rx,
            tx = tx,
            wifi = wifi,
            containers = containers,
            services = services,
            procs = procs,
            browsers = browsers,
            caps = caps,
        )
    }

    // ---------- View JSON parsers ----------

    private fun JSONObject.optNullableDouble(key: String): Double? =
        if (isNull(key) || !has(key)) null else optDouble(key).takeIf { !it.isNaN() }

    private fun JSONObject.optNullableInt(key: String): Int? =
        if (isNull(key) || !has(key)) null else optDouble(key).takeIf { !it.isNaN() }?.toInt()

    fun parseMonitor(o: JSONObject?): MonitorData {
        if (o == null) return MonitorData(false, emptyList(), null, null)
        val histArr = o.optJSONArray("history") ?: JSONArray()
        val history = buildList(histArr.length()) {
            for (i in 0 until histArr.length()) {
                val p = histArr.optJSONObject(i) ?: continue
                val ts = p.optNullableDouble("ts") ?: continue
                add(
                    HistoryPoint(
                        ts = ts,
                        tsStart = p.optNullableDouble("ts_start") ?: ts,
                        cpuTemp = p.optNullableDouble("cpu_t"),
                        gpuTemp = p.optNullableDouble("gpu_t"),
                        cpuAvg = p.optNullableDouble("cpu_avg"),
                        gpuAvg = p.optNullableDouble("gpu_avg"),
                        wifiDbm = p.optNullableDouble("wifi_dbm"),
                        batteryPct = p.optNullableDouble("bat"),
                        ac = p.optBoolean("ac", false),
                        charging = p.optBoolean("chg", false),
                    )
                )
            }
        }
        val wifiObj = o.optJSONObject("wifi")
        val wifi = wifiObj?.let { w ->
            val outArr = w.optJSONArray("outages") ?: JSONArray()
            val outages = buildList(outArr.length()) {
                for (i in 0 until outArr.length()) {
                    val x = outArr.optJSONObject(i) ?: continue
                    val st = x.optDouble("start_ts", 0.0)
                    add(
                        WifiOutage(
                            startTs = st,
                            endTs = x.optDouble("end_ts", st),
                            durationSec = x.optDouble("duration_sec", 0.0),
                            kind = x.optString("kind", "internet"),
                            ssid = x.optString("ssid", ""),
                            active = x.optBoolean("active", false),
                        )
                    )
                }
            }
            val inetUp = if (w.isNull("internet_up") || !w.has("internet_up")) null else w.optBoolean("internet_up")
            WifiMonitorData(
                iface = w.optString("iface", ""),
                ssid = w.optString("ssid", ""),
                signalDbm = w.optNullableDouble("signal_dbm"),
                linkUp = w.optBoolean("link_up", false),
                internetUp = inetUp,
                checksOk24h = w.optInt("checks_ok_24h", 0),
                checksFail24h = w.optInt("checks_fail_24h", 0),
                outageCount24h = w.optInt("outage_count_24h", 0),
                downtime24hSec = w.optDouble("downtime_24h_sec", 0.0),
                longestOutageSec = w.optDouble("longest_outage_sec", 0.0),
                outages = outages,
            )
        }
        val batObj = o.optJSONObject("battery")
        val battery = batObj?.let { b ->
            BatteryMonitorData(
                percent = b.optInt("percent", 0),
                status = b.optString("status", ""),
                ac = b.optBoolean("ac", false),
                charging = b.optBoolean("charging", false),
                powerW = b.optNullableDouble("power_w"),
                healthPct = b.optNullableDouble("health_pct"),
                cycles = b.optNullableInt("cycles"),
                min24h = b.optNullableInt("min_24h"),
                max24h = b.optNullableInt("max_24h"),
                onBattery24hSec = b.optDouble("on_battery_24h_sec", 0.0),
            )
        }
        return MonitorData(
            daemonRunning = o.optBoolean("daemon_running", false),
            history = history,
            wifi = wifi,
            battery = battery,
        )
    }

    fun parseHealthData(jsonText: String): HealthData {
        val d = JSONObject(jsonText)
        val svcArr = d.optJSONArray("services") ?: JSONArray()
        val services = buildList(svcArr.length()) {
            for (i in 0 until svcArr.length()) {
                val x = svcArr.optJSONObject(i) ?: continue
                add(
                    HealthServiceCheck(
                        name = x.optString("name", ""),
                        kind = x.optString("kind", ""),
                        port = x.optNullableInt("port"),
                        up = x.optBoolean("up", false),
                        latencyMs = x.optNullableDouble("latency_ms"),
                        detail = x.optString("detail", ""),
                    )
                )
            }
        }
        fun parseSessions(arr: JSONArray?): List<SessionEntry> {
            if (arr == null) return emptyList()
            return buildList(arr.length()) {
                for (i in 0 until arr.length()) {
                    val x = arr.optJSONObject(i) ?: continue
                    add(
                        SessionEntry(
                            user = x.optString("user", ""),
                            kind = x.optString("kind", ""),
                            sourceIp = x.optString("source_ip", ""),
                            deviceName = x.optString("device_name", ""),
                            startTs = x.optDouble("start_ts", 0.0),
                            durationSec = x.optDouble("duration_sec", 0.0),
                            active = x.optBoolean("active", false),
                            detail = x.optString("detail", ""),
                        )
                    )
                }
            }
        }
        val gpuArr = d.optJSONArray("gpu_procs") ?: JSONArray()
        val gpuProcs = buildList(gpuArr.length()) {
            for (i in 0 until gpuArr.length()) {
                val x = gpuArr.optJSONObject(i) ?: continue
                add(
                    GpuProcEntry(
                        pid = x.optInt("pid", 0),
                        name = x.optString("name", ""),
                        service = x.optString("service", ""),
                        vramMb = x.optDouble("vram_mb", 0.0),
                    )
                )
            }
        }
        val cpuArr = d.optJSONArray("cpu_procs") ?: JSONArray()
        val cpuProcs = buildList(cpuArr.length()) {
            for (i in 0 until cpuArr.length()) {
                val x = cpuArr.optJSONObject(i) ?: continue
                add(
                    CpuProcEntry(
                        pid = x.optInt("pid", 0),
                        name = x.optString("name", ""),
                        service = x.optString("service", ""),
                        cpuPct = x.optDouble("cpu_pct", 0.0),
                        memPct = x.optDouble("mem_pct", 0.0),
                    )
                )
            }
        }
        val dockArr = d.optJSONArray("docker_stats") ?: JSONArray()
        val dockerStats = buildList(dockArr.length()) {
            for (i in 0 until dockArr.length()) {
                val x = dockArr.optJSONObject(i) ?: continue
                add(
                    DockerStatEntry(
                        name = x.optString("name", ""),
                        cpuPct = x.optString("cpu_pct", ""),
                        memUsage = x.optString("mem_usage", ""),
                        netIo = x.optString("net_io", ""),
                    )
                )
            }
        }
        val fuArr = d.optJSONArray("failed_units") ?: JSONArray()
        val failedUnits = buildList(fuArr.length()) {
            for (i in 0 until fuArr.length()) {
                val u = fuArr.optString(i, "").trim()
                if (u.isNotEmpty()) add(u)
            }
        }
        return HealthData(
            monitor = parseMonitor(d.optJSONObject("monitor")),
            services = services,
            activeSessions = parseSessions(d.optJSONArray("active_sessions")),
            loginHistory = parseSessions(d.optJSONArray("login_history")),
            failedLogins24h = d.optInt("failed_logins_24h", 0),
            gpuProcs = gpuProcs,
            cpuProcs = cpuProcs,
            dockerStats = dockerStats,
            failedUnits = failedUnits,
            rebootRequired = d.optBoolean("reboot_required", false),
        )
    }

    fun parseNetworkData(jsonText: String): NetworkData {
        val d = JSONObject(jsonText)
        val n = d.optJSONObject("snmp") ?: JSONObject()
        val snmp = SnmpCounters(
            tcpIn = n.optLong("tcp_in", 0L),
            tcpOut = n.optLong("tcp_out", 0L),
            tcpRetrans = n.optLong("tcp_retrans", 0L),
            tcpCurrEstab = n.optLong("tcp_curr_estab", 0L),
            udpIn = n.optLong("udp_in", 0L),
            udpOut = n.optLong("udp_out", 0L),
            udpErr = n.optLong("udp_err", 0L),
        )
        val ifArr = d.optJSONArray("interfaces") ?: JSONArray()
        val interfaces = buildList(ifArr.length()) {
            for (i in 0 until ifArr.length()) {
                val x = ifArr.optJSONObject(i) ?: continue
                add(
                    NetInterfaceEntry(
                        name = x.optString("name", ""),
                        rxBytes = x.optDouble("rx_bytes", 0.0),
                        txBytes = x.optDouble("tx_bytes", 0.0),
                        rxErrors = x.optLong("rx_errors", 0L),
                        txErrors = x.optLong("tx_errors", 0L),
                        rxDrops = x.optLong("rx_drops", 0L),
                        txDrops = x.optLong("tx_drops", 0L),
                    )
                )
            }
        }
        val connArr = d.optJSONArray("connections") ?: JSONArray()
        val connections = buildList(connArr.length()) {
            for (i in 0 until connArr.length()) {
                val x = connArr.optJSONObject(i) ?: continue
                add(
                    ConnectionEntry(
                        proto = x.optString("proto", ""),
                        state = x.optString("state", ""),
                        localAddr = x.optString("local_addr", ""),
                        localPort = x.optString("local_port", ""),
                        remoteAddr = x.optString("remote_addr", ""),
                        remotePort = x.optString("remote_port", ""),
                        peerName = x.optString("peer_name", ""),
                        process = x.optString("process", ""),
                        rttMs = x.optNullableDouble("rtt_ms"),
                    )
                )
            }
        }
        return NetworkData(
            monitor = parseMonitor(d.optJSONObject("monitor")),
            snmp = snmp,
            interfaces = interfaces,
            connections = connections,
        )
    }

    fun parseUsbData(jsonText: String): UsbData {
        val d = JSONObject(jsonText)
        val connArr = d.optJSONArray("connected") ?: JSONArray()
        val connected = buildList(connArr.length()) {
            for (i in 0 until connArr.length()) {
                val x = connArr.optJSONObject(i) ?: continue
                add(
                    UsbDeviceEntry(
                        bus = x.optString("bus", ""),
                        devNum = x.optString("dev_num", ""),
                        vendorId = x.optString("vendor_id", ""),
                        productId = x.optString("product_id", ""),
                        name = x.optString("name", ""),
                        manufacturer = x.optString("manufacturer", ""),
                        speed = x.optString("speed", ""),
                        deviceClass = x.optString("device_class", ""),
                        isHub = x.optBoolean("is_hub", false),
                        portPath = x.optString("port_path", ""),
                    )
                )
            }
        }
        val evArr = d.optJSONArray("events_24h") ?: JSONArray()
        val events = buildList(evArr.length()) {
            for (i in 0 until evArr.length()) {
                val x = evArr.optJSONObject(i) ?: continue
                add(
                    UsbEventEntry(
                        timestamp = x.optDouble("timestamp", 0.0),
                        action = x.optString("action", ""),
                        port = x.optString("port", ""),
                        vendorId = x.optString("vendor_id", ""),
                        productId = x.optString("product_id", ""),
                        name = x.optString("name", ""),
                    )
                )
            }
        }
        return UsbData(connected = connected, events24h = events)
    }

    // ---------- Human formatting matching app.js ----------

    fun formatPct(frac: Double?): String =
        if (frac == null) "…" else "${(frac * 100.0).roundToLong()}%"

    fun formatDeg(temp: Double?): String =
        if (temp == null) "…" else "${temp.roundToLong()}°C"

    fun formatBytes(bytes: Double?): String {
        if (bytes == null) return "…"
        val units = arrayOf("B", "KB", "MB", "GB", "TB")
        var b = max(0.0, bytes)
        var i = 0
        while (b >= 1024.0 && i < units.lastIndex) {
            b /= 1024.0
            i++
        }
        val num = if (b >= 100.0 || i < 2) String.format(Locale.US, "%.0f", b) else String.format(Locale.US, "%.1f", b)
        return "$num ${units[i]}"
    }

    fun formatSpeed(bytesPerSec: Double?): String = "${formatBytes(bytesPerSec ?: 0.0)}/s"

    fun formatDuration(seconds: Double?): String {
        if (seconds == null) return "—"
        val s = max(0L, seconds.roundToLong())
        val d = s / 86400
        val h = (s % 86400) / 3600
        val m = (s % 3600) / 60
        return when {
            d > 0 -> "${d}d ${h}h"
            h > 0 -> "${h}h ${m}m"
            m > 0 -> "${m}m"
            else -> "${s}s"
        }
    }

    fun formatDuration(seconds: Long): String = formatDuration(seconds.toDouble())

    private val WHEN_FMT: DateTimeFormatter =
        DateTimeFormatter.ofPattern("MMM d, HH:mm", Locale.US)

    fun formatWhen(epochSeconds: Double?): String {
        if (epochSeconds == null || epochSeconds <= 0.0) return "—"
        return try {
            Instant.ofEpochSecond(epochSeconds.roundToLong())
                .atZone(ZoneId.systemDefault())
                .format(WHEN_FMT)
        } catch (_: Exception) {
            "—"
        }
    }
}
