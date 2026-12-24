package com.openvibes.hostdeck.protocol

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

data class HostCheck(
    val name: String,
    val url: String,
) {
    fun toJson(): JSONObject = JSONObject().put("name", name).put("url", url)

    companion object {
        fun fromJson(o: JSONObject): HostCheck? {
            val url = o.optString("url", "").trim()
            if (url.isEmpty()) return null
            val name = o.optString("name", "").trim().ifEmpty { url }
            return HostCheck(name = name, url = url)
        }
    }
}

data class HostConfig(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val target: String,
    val services: List<String> = emptyList(),
    val checks: List<HostCheck> = emptyList(),
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id)
        .put("name", name)
        .put("target", target)
        .put("services", JSONArray(services))
        .put("checks", JSONArray(checks.map { it.toJson() }))

    companion object {
        fun fromJson(o: JSONObject): HostConfig? {
            val target = o.optString("target", "").trim()
            if (TargetParser.parse(target) == null) return null
            val id = o.optString("id", "").trim().ifEmpty { UUID.randomUUID().toString() }
            val name = o.optString("name", "").trim().ifEmpty { target }
            val services = mutableListOf<String>()
            val svcArr = o.optJSONArray("services")
            if (svcArr != null) {
                for (i in 0 until svcArr.length()) {
                    val s = svcArr.optString(i, "").trim()
                    if (s.isNotEmpty()) services.add(s)
                }
            }
            val checks = mutableListOf<HostCheck>()
            val chkArr = o.optJSONArray("checks")
            if (chkArr != null) {
                for (i in 0 until chkArr.length()) {
                    chkArr.optJSONObject(i)?.let { HostCheck.fromJson(it) }?.let { checks.add(it) }
                }
            }
            return HostConfig(id = id, name = name, target = target, services = services, checks = checks)
        }
    }
}

data class ParsedTarget(
    val user: String,
    val host: String,
    val port: Int = 22,
    val isDemo: Boolean = false,
    val raw: String = "",
) {
    val hostPortKey: String
        get() = if (host.contains(':')) "[$host]:$port" else "$host:$port"

    val poolKey: String
        get() = "$user@$hostPortKey"
}

object TargetParser {
    private val USER_RE = Regex("^[A-Za-z0-9._][A-Za-z0-9._-]{0,63}$")
    private val HOST_RE = Regex("^[A-Za-z0-9][A-Za-z0-9._-]{0,252}$")
    private val IPV6_RE = Regex("^[0-9a-fA-F:]+$")

    /**
     * Parses `user@host`, `user@host:port`, `user@[ipv6]:port`, `host`, `host:port`,
     * or `demo-linux` / `demo-mac`. Returns null if invalid.
     */
    fun parse(rawInput: String, defaultUser: String = "root"): ParsedTarget? {
        val raw = rawInput.trim()
        if (raw.isEmpty() || raw.any { it.isWhitespace() || it.code < 33 }) return null
        if (raw.startsWith("-")) return null
        if (raw == "demo-linux" || raw == "demo-mac" || raw.startsWith("demo-")) {
            if (!HOST_RE.matches(raw)) return null
            return ParsedTarget(user = "demo", host = raw, port = 22, isDemo = true, raw = raw)
        }

        val atCount = raw.count { it == '@' }
        if (atCount > 1) return null

        val user: String
        val hostPort: String
        if (atCount == 1) {
            val idx = raw.indexOf('@')
            user = raw.substring(0, idx)
            hostPort = raw.substring(idx + 1)
            if (!USER_RE.matches(user) || user.startsWith("-")) return null
        } else {
            user = defaultUser
            hostPort = raw
        }
        if (hostPort.isEmpty()) return null

        val host: String
        val port: Int
        if (hostPort.startsWith("[")) {
            val close = hostPort.indexOf(']')
            if (close <= 1) return null
            host = hostPort.substring(1, close)
            if (!IPV6_RE.matches(host) || !host.contains(':')) return null
            val rest = hostPort.substring(close + 1)
            if (rest.isEmpty()) {
                port = 22
            } else if (rest.startsWith(":")) {
                val p = rest.substring(1).toIntOrNull() ?: return null
                if (p !in 1..65535) return null
                port = p
            } else {
                return null
            }
        } else {
            val firstColon = hostPort.indexOf(':')
            val lastColon = hostPort.lastIndexOf(':')
            if (firstColon != -1 && firstColon != lastColon) {
                // Unbracketed IPv6 without port
                if (!IPV6_RE.matches(hostPort)) return null
                host = hostPort
                port = 22
            } else if (firstColon != -1) {
                host = hostPort.substring(0, firstColon)
                val pStr = hostPort.substring(firstColon + 1)
                val p = pStr.toIntOrNull() ?: return null
                if (p !in 1..65535) return null
                port = p
                if (!HOST_RE.matches(host)) return null
            } else {
                host = hostPort
                port = 22
                if (!HOST_RE.matches(host)) return null
            }
        }

        return ParsedTarget(user = user, host = host, port = port, isDemo = false, raw = raw)
    }
}

class HostRuntimeState {
    var os: String? = null
    var prevCpu: Pair<Double, Double>? = null
    var prevNet: Triple<Double, Double, Double>? = null
    var cpuPct: Double? = null

    fun resetMetrics() {
        prevCpu = null
        prevNet = null
        cpuPct = null
    }
}

data class GpuStatus(
    val name: String,
    val util: Double,
    val vramUsedMb: Double?,
    val vramTotalMb: Double?,
    val temp: Double?,
    val powerW: Double?,
)

data class WifiQuick(
    val ssid: String,
    val signal: String,
)

data class ContainerSummary(
    val name: String,
    val state: String,
    val status: String,
)

data class ServiceSummary(
    val spec: String,
    val state: String,
) {
    val displayName: String get() = spec.removePrefix("user:").removePrefix("system:")
    val scopeLabel: String get() = if (spec.startsWith("system:")) "system" else "user"
    val isActive: Boolean get() = state == "active"
}

data class ProcSummary(
    val cpu: Double,
    val mem: Double,
    val name: String,
)

data class HostStatus(
    val os: String = "",
    val host: String = "",
    val distro: String = "",
    val kernel: String = "",
    val arch: String = "",
    val desktop: String = "",
    val load: String = "",
    val seat: String = "",
    val profile: String = "",
    val ip: String = "",
    val vpn: String = "",
    val player: String = "",
    val pstatus: String = "",
    val title: String = "",
    val artist: String = "",
    val uptime: Long = 0L,
    val ncpu: Int = 0,
    val cpu: Double? = null,
    val memTotal: Double? = null,
    val memAvail: Double? = null,
    val swapTotal: Double? = null,
    val swapFree: Double? = null,
    val diskSize: Double? = null,
    val diskUsed: Double? = null,
    val diskAvail: Double? = null,
    val gpu: GpuStatus? = null,
    val cpuTemp: Double? = null,
    val nvmeTemp: Double? = null,
    val fans: List<Int> = emptyList(),
    val battery: Int? = null,
    val batteryStatus: String = "",
    val volume: Double? = null,
    val muted: Boolean = false,
    val awake: Boolean = false,
    val night: Boolean = false,
    val dnd: Boolean = false,
    val locked: Boolean = false,
    val brightness: Double? = null,
    val rx: Double? = null,
    val tx: Double? = null,
    val wifi: WifiQuick? = null,
    val containers: List<ContainerSummary> = emptyList(),
    val services: List<ServiceSummary> = emptyList(),
    val procs: List<ProcSummary> = emptyList(),
    val browsers: List<String> = emptyList(),
    val caps: Set<String> = emptySet(),
) {
    fun can(cap: String): Boolean = caps.contains(cap)
}

// ---------- Health / Network / USB JSON models ----------

data class HistoryPoint(
    val ts: Double,
    val tsStart: Double,
    /** Hottest reading in the span. */
    val cpuTemp: Double?,
    val gpuTemp: Double?,
    /** Average over the span; null from monitors older than averages. */
    val cpuAvg: Double?,
    val gpuAvg: Double?,
    val wifiDbm: Double?,
    val batteryPct: Double?,
    val ac: Boolean,
    val charging: Boolean,
)

data class WifiOutage(
    val startTs: Double,
    val endTs: Double,
    val durationSec: Double,
    val kind: String,
    val ssid: String,
    val active: Boolean,
)

data class WifiMonitorData(
    val iface: String,
    val ssid: String,
    val signalDbm: Double?,
    val linkUp: Boolean,
    val internetUp: Boolean?,
    val checksOk24h: Int,
    val checksFail24h: Int,
    val outageCount24h: Int,
    val downtime24hSec: Double,
    val longestOutageSec: Double,
    val outages: List<WifiOutage>,
)

data class BatteryMonitorData(
    val percent: Int,
    val status: String,
    val ac: Boolean,
    val charging: Boolean,
    val powerW: Double?,
    val healthPct: Double?,
    val cycles: Int?,
    val min24h: Int?,
    val max24h: Int?,
    val onBattery24hSec: Double,
)

data class MonitorData(
    val daemonRunning: Boolean,
    val history: List<HistoryPoint>,
    val wifi: WifiMonitorData?,
    val battery: BatteryMonitorData?,
)

data class HealthServiceCheck(
    val name: String,
    val kind: String,
    val port: Int?,
    val up: Boolean,
    val latencyMs: Double?,
    val detail: String,
)

data class SessionEntry(
    val user: String,
    val kind: String,
    val sourceIp: String,
    val deviceName: String,
    val startTs: Double,
    val durationSec: Double,
    val active: Boolean,
    val detail: String,
)

data class GpuProcEntry(
    val pid: Int,
    val name: String,
    val service: String,
    val vramMb: Double,
)

data class CpuProcEntry(
    val pid: Int,
    val name: String,
    val service: String,
    val cpuPct: Double,
    val memPct: Double,
)

data class DockerStatEntry(
    val name: String,
    val cpuPct: String,
    val memUsage: String,
    val netIo: String,
)

data class HealthData(
    val monitor: MonitorData,
    val services: List<HealthServiceCheck>,
    val activeSessions: List<SessionEntry>,
    val loginHistory: List<SessionEntry>,
    val failedLogins24h: Int,
    val gpuProcs: List<GpuProcEntry>,
    val cpuProcs: List<CpuProcEntry>,
    val dockerStats: List<DockerStatEntry>,
    val failedUnits: List<String>,
    val rebootRequired: Boolean,
)

data class SnmpCounters(
    val tcpIn: Long,
    val tcpOut: Long,
    val tcpRetrans: Long,
    val tcpCurrEstab: Long,
    val udpIn: Long,
    val udpOut: Long,
    val udpErr: Long,
)

data class NetInterfaceEntry(
    val name: String,
    val rxBytes: Double,
    val txBytes: Double,
    val rxErrors: Long,
    val txErrors: Long,
    val rxDrops: Long,
    val txDrops: Long,
)

data class ConnectionEntry(
    val proto: String,
    val state: String,
    val localAddr: String,
    val localPort: String,
    val remoteAddr: String,
    val remotePort: String,
    val peerName: String,
    val process: String,
    val rttMs: Double?,
)

data class NetworkData(
    val monitor: MonitorData,
    val snmp: SnmpCounters,
    val interfaces: List<NetInterfaceEntry>,
    val connections: List<ConnectionEntry>,
)

data class UsbDeviceEntry(
    val bus: String,
    val devNum: String,
    val vendorId: String,
    val productId: String,
    val name: String,
    val manufacturer: String,
    val speed: String,
    val deviceClass: String,
    val isHub: Boolean,
    val portPath: String,
)

data class UsbEventEntry(
    val timestamp: Double,
    val action: String,
    val port: String,
    val vendorId: String,
    val productId: String,
    val name: String,
)

data class UsbData(
    val connected: List<UsbDeviceEntry>,
    val events24h: List<UsbEventEntry>,
)
