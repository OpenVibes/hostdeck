package com.openvibes.hostdeck.protocol

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

data class ScriptExecResult(
    val ok: Boolean,
    val stdout: String,
    val stderr: String = "",
)

/**
 * Built-in demo hosts (`demo-linux` and `demo-mac`) ported from `web/demo.py` so users can
 * explore every Hostdeck tab, live chart, and action without configuring an SSH server first.
 */
object DemoHosts {
    private const val LINUX_CAPS =
        "lock unlock volume brightness media open quit-browser awake night dnd profile notify docker services sleep shutdown"
    private const val MAC_CAPS =
        "lock volume notify media open quit-browser awake services sleep shutdown"

    fun defaultDemoConfigs(): List<HostConfig> = listOf(
        HostConfig(
            id = "demo-linux",
            name = "Studio (Demo Linux)",
            target = "demo-linux",
            services = listOf("user:syncthing", "system:docker"),
            checks = listOf(
                HostCheck("Jellyfin", "http://127.0.0.1:8096"),
                HostCheck("Nextcloud", "http://127.0.0.1:8080"),
            ),
        ),
        HostConfig(
            id = "demo-mac",
            name = "MacBook Air (Demo Mac)",
            target = "demo-mac",
            services = listOf("user:com.example.backup"),
        ),
    )

    fun status(mac: Boolean, nowSec: Double = System.currentTimeMillis() / 1000.0): String {
        val lines = if (mac) {
            val busy = (cos(nowSec / 9.0) + 1.0) / 2.0
            listOf(
                "os=macos",
                "host=MacBook Air",
                "distro=macOS 15.4",
                "kernel=Darwin 24.4.0",
                "arch=arm64",
                "uptime=${nowSec.toLong() % 400000L}",
                "ncpu=8",
                String.format(Locale.US, "cpupct=%.3f", 0.08 + busy * 0.25),
                "load=1.62 1.80 1.71",
                "mem=16777216 6291456",
                "swap=1048576 838860",
                "disk=494384795648 271828182016 222556613632",
                "bat=81 Discharging",
                "ip=192.168.1.52",
                "net=${(nowSec * 640_000).toLong()} ${(nowSec * 120_000).toLong()}",
                "seat=user",
                "locked=no",
                "volume=0.30",
                "muted=false",
                "player=music",
                "pstatus=Paused",
                "title=Glass Harbour",
                "artist=Lumen Trio",
                "browser=default",
                "browser=safari",
                "browser=firefox",
                "awake=false",
                "profile=balanced",
                "svc=user:com.example.backup|active",
                "proc=22.4|3.1|Xcode",
                "proc=9.8|1.9|Safari",
                "proc=4.2|0.6|WindowServer",
                "proc=1.4|0.4|Music",
                "caps=$MAC_CAPS",
            )
        } else {
            val busy = (sin(nowSec / 7.0) + 1.0) / 2.0
            listOf(
                "os=linux",
                "host=studio",
                "distro=Ubuntu 24.04.2 LTS",
                "kernel=6.8.0-51-generic",
                "arch=x86_64",
                "desktop=GNOME (wayland)",
                "uptime=${nowSec.toLong() % 900000L}",
                String.format(Locale.US, "cpupct=%.3f", 0.18 + busy * 0.30),
                "load=2.14 1.87 1.52",
                "ncpu=16",
                "mem=32768000 19661000",
                "swap=8388608 8100000",
                "disk=1000204886016 412316860416 587888025600",
                "gpu=NVIDIA GeForce RTX 4070, ${(30 + busy * 40).toInt()}, 5210, 12282, ${(54 + busy * 14).toInt()}, ${(60 + busy * 90).toInt()}",
                "cputemp=${((52 + busy * 16) * 1000).toInt()}",
                "nvmetemp=38850",
                "fan=1820",
                "fan=1795",
                "ip=192.168.1.40",
                "wifi=-48|Home",
                "net=${(nowSec * 1_900_000).toLong()} ${(nowSec * 420_000).toLong()}",
                "vpn=100.101.102.103",
                "seat=user",
                "locked=no",
                "volume=0.42",
                "muted=false",
                "bright=180 255",
                "player=spotify",
                "pstatus=Playing",
                "title=Night Drive",
                "artist=The Midnight Static",
                "browser=default",
                "browser=firefox",
                "browser=chrome",
                "awake=true",
                "night=false",
                "dnd=false",
                "profile=balanced",
                "docker=jellyfin|running|Up 3 days (healthy)",
                "docker=postgres|running|Up 3 days",
                "docker=uptime-kuma|running|Up 3 days",
                "docker=nextcloud|exited|Exited (0) 2 hours ago",
                "svc=user:syncthing|active",
                "svc=system:docker|active",
                "proc=38.2|4.1|ffmpeg",
                "proc=12.5|6.3|jellyfin",
                "proc=6.1|2.2|postgres",
                "proc=3.4|1.1|gnome-shell",
                "caps=$LINUX_CAPS",
            )
        }
        return (lines + "end=1").joinToString("\n") + "\n"
    }

    private fun buildMonitorJson(mac: Boolean, now: Double): JSONObject {
        val hist = JSONArray()
        if (!mac) {
            for (i in 0 until 288) {
                val c = 48.0 + 20.0 * (sin(i / 18.0) + 1.0) / 2.0 + (if (i in 201..214) 25.0 else 0.0)
                val unplugged = i in 150 until 200
                val bat = when {
                    i < 150 -> 100
                    unplugged -> 100 - (i - 150)
                    else -> min(100, 50 + (i - 200))
                }
                val ts = now - (288 - i) * 300.0
                val wifiDbm = (-48.0 - 6.0 * (sin(i / 11.0) + 1.0) - (if (i in 231..239) 18.0 else 0.0)).roundToInt()
                hist.put(
                    JSONObject()
                        .put("ts", ts)
                        .put("ts_start", ts - 240.0)
                        .put("cpu_t", ((c + 7.0 + 5.0 * sin(i / 3.0)) * 10.0).roundToInt() / 10.0)
                        .put("gpu_t", ((c - 3.0) * 10.0).roundToInt() / 10.0)
                        .put("cpu_avg", (c * 10.0).roundToInt() / 10.0)
                        .put("gpu_avg", ((c - 6.0) * 10.0).roundToInt() / 10.0)
                        .put("wifi_dbm", wifiDbm)
                        .put("inet_ok", 20)
                        .put("inet_fail", 0)
                        .put("bat", bat)
                        .put("ac", !unplugged)
                        .put("chg", !unplugged && bat < 100)
                )
            }
        }
        val mon = JSONObject()
            .put("daemon_running", !mac)
            .put("started_at", now - 86400.0)
            .put("updated_at", now)
            .put("primary_iface", "wlan0")
            .put("history", hist)
        if (!mac) {
            val outTs = now - 3 * 3600.0
            mon.put(
                "wifi",
                JSONObject()
                    .put("iface", "wlan0")
                    .put("ssid", "Home")
                    .put("signal_dbm", -52)
                    .put("link_up", true)
                    .put("internet_up", true)
                    .put("checks_ok_24h", 5742)
                    .put("checks_fail_24h", 14)
                    .put("outage_count_24h", 1)
                    .put("downtime_24h_sec", 215)
                    .put("longest_outage_sec", 215)
                    .put(
                        "outages",
                        JSONArray().put(
                            JSONObject()
                                .put("start_ts", outTs)
                                .put("end_ts", outTs + 215.0)
                                .put("duration_sec", 215)
                                .put("kind", "internet")
                                .put("ssid", "Home")
                                .put("active", false)
                        )
                    )
            )
            mon.put(
                "battery",
                JSONObject()
                    .put("percent", 100)
                    .put("status", "Full")
                    .put("ac", true)
                    .put("charging", false)
                    .put("health_pct", 91.4)
                    .put("cycles", 212)
                    .put("min_24h", 50)
                    .put("max_24h", 100)
                    .put("on_battery_24h_sec", 15000)
            )
        }
        return mon
    }

    fun health(mac: Boolean, now: Double = System.currentTimeMillis() / 1000.0): String {
        fun up(name: String, kind: String, detail: String, port: Int? = null, ms: Double? = null, ok: Boolean = true): JSONObject =
            JSONObject().apply {
                put("name", name)
                put("kind", kind)
                if (port != null) put("port", port)
                put("up", ok)
                if (ms != null) put("latency_ms", ms)
                put("detail", detail)
            }

        val services = JSONArray()
        if (mac) {
            services.put(up("SSH", "TCP", "Listening", 22, 1.0))
            services.put(up("Tailscale", "app", "connected"))
            services.put(up("backup", "launchd", "running"))
        } else {
            services.put(up("SSH", "TCP", "Listening", 22, 0.4))
            services.put(up("Docker", "systemd", "active"))
            services.put(up("Tailscale", "systemd", "active"))
            services.put(up("syncthing", "systemd", "active"))
            services.put(up("Jellyfin", "HTTP", "HTTP 200", 8096, 4.2))
            services.put(up("Nextcloud", "HTTP", "Unreachable", 8080, null, false))
        }

        fun sess(kind: String, src: String, dev: String, ago: Double, active: Boolean = true, user: String = "sam"): JSONObject =
            JSONObject()
                .put("user", user)
                .put("kind", kind)
                .put("source_ip", src)
                .put("device_name", dev)
                .put("start_ts", now - ago)
                .put("duration_sec", if (active) ago else 1800.0)
                .put("active", active)
                .put("detail", "")

        val activeSessions = JSONArray()
            .put(sess(if (mac) "Desktop (macOS)" else "Desktop (Wayland)", "local", "On this computer", 15000.0))
            .put(sess("SSH", "100.101.102.104", "laptop", 600.0))

        val loginHistory = JSONArray()
            .put(sess("SSH", "100.101.102.104", "laptop", 7200.0, active = false))
            .put(
                JSONObject()
                    .put("user", "root")
                    .put("kind", "Failed SSH")
                    .put("source_ip", "203.0.113.9")
                    .put("device_name", "")
                    .put("start_ts", now - 9000.0)
                    .put("duration_sec", 0.0)
                    .put("active", false)
                    .put("detail", "")
            )

        val gpuProcs = JSONArray()
        if (!mac) {
            gpuProcs.put(
                JSONObject()
                    .put("pid", 2210)
                    .put("name", "ffmpeg")
                    .put("service", "docker:jellyfin")
                    .put("proc_type", "Compute")
                    .put("vram_mb", 1320)
            )
        }

        val cpuProcs = JSONArray()
            .put(JSONObject().put("pid", 2210).put("name", "ffmpeg").put("service", "docker:jellyfin").put("cpu_pct", 38.2).put("mem_pct", 4.1))
            .put(JSONObject().put("pid", 1402).put("name", "jellyfin").put("service", "docker:jellyfin").put("cpu_pct", 12.5).put("mem_pct", 6.3))
            .put(JSONObject().put("pid", 990).put("name", "postgres").put("service", "docker:postgres").put("cpu_pct", 6.1).put("mem_pct", 2.2))

        val dockerStats = JSONArray()
        if (!mac) {
            dockerStats.put(JSONObject().put("name", "jellyfin").put("cpu_pct", "41.20%").put("mem_usage", "2.1GiB / 31GiB").put("net_io", "18.2GB / 1.1GB"))
            dockerStats.put(JSONObject().put("name", "postgres").put("cpu_pct", "1.04%").put("mem_usage", "412MiB / 31GiB").put("net_io", "88MB / 120MB"))
        }

        return JSONObject()
            .put("monitor", buildMonitorJson(mac, now))
            .put("services", services)
            .put("active_sessions", activeSessions)
            .put("login_history", loginHistory)
            .put("failed_logins_24h", if (mac) 0 else 1)
            .put("gpu_procs", gpuProcs)
            .put("cpu_procs", cpuProcs)
            .put("docker_stats", dockerStats)
            .put("failed_units", JSONArray())
            .put("reboot_required", false)
            .put("checked_at", now)
            .toString()
    }

    fun network(mac: Boolean, now: Double = System.currentTimeMillis() / 1000.0): String =
        JSONObject()
            .put("monitor", buildMonitorJson(mac, now))
            .put(
                "snmp",
                JSONObject()
                    .put("tcp_in", 4_821_940L)
                    .put("tcp_out", 3_104_512L)
                    .put("tcp_retrans", 1_420L)
                    .put("tcp_curr_estab", 18L)
                    .put("udp_in", 912_304L)
                    .put("udp_out", 884_110L)
                    .put("udp_err", 0L)
            )
            .put(
                "interfaces",
                JSONArray()
                    .put(JSONObject().put("name", "wlan0").put("rx_bytes", 18_420_000_000.0).put("tx_bytes", 3_210_000_000.0).put("rx_errors", 0).put("tx_errors", 0).put("rx_drops", 2).put("tx_drops", 0))
                    .put(JSONObject().put("name", "tailscale0").put("rx_bytes", 1_640_000_000.0).put("tx_bytes", 940_000_000.0).put("rx_errors", 0).put("tx_errors", 0).put("rx_drops", 0).put("tx_drops", 0))
                    .put(JSONObject().put("name", "lo").put("rx_bytes", 412_000_000.0).put("tx_bytes", 412_000_000.0).put("rx_errors", 0).put("tx_errors", 0).put("rx_drops", 0).put("tx_drops", 0))
            )
            .put(
                "connections",
                JSONArray()
                    .put(JSONObject().put("proto", "TCP").put("state", "ESTAB").put("local_addr", "100.101.102.103").put("local_port", "22").put("remote_addr", "100.101.102.104").put("remote_port", "54312").put("peer_name", "phone").put("process", "sshd").put("rtt_ms", 12.4))
                    .put(JSONObject().put("proto", "TCP").put("state", "ESTAB").put("local_addr", "192.168.1.40").put("local_port", "8096").put("remote_addr", "192.168.1.24").put("remote_port", "51822").put("peer_name", "").put("process", "jellyfin").put("rtt_ms", 1.8))
                    .put(JSONObject().put("proto", "TCP").put("state", "LISTEN").put("local_addr", "0.0.0.0").put("local_port", "22").put("remote_addr", "0.0.0.0").put("remote_port", "*").put("peer_name", "").put("process", "sshd"))
                    .put(JSONObject().put("proto", "TCP").put("state", "LISTEN").put("local_addr", "127.0.0.1").put("local_port", "5432").put("remote_addr", "0.0.0.0").put("remote_port", "*").put("peer_name", "").put("process", "postgres"))
            )
            .toString()

    fun usb(now: Double = System.currentTimeMillis() / 1000.0): String =
        JSONObject()
            .put(
                "connected",
                JSONArray()
                    .put(
                        JSONObject()
                            .put("bus", "001")
                            .put("dev_num", "004")
                            .put("vendor_id", "046d")
                            .put("product_id", "c548")
                            .put("name", "USB Receiver")
                            .put("manufacturer", "Logitech")
                            .put("speed", "USB 2.0 (480 Mbps)")
                            .put("device_class", "HID (Keyboard/Mouse)")
                            .put("is_hub", false)
                            .put("port_path", "1-2")
                    )
                    .put(
                        JSONObject()
                            .put("bus", "002")
                            .put("dev_num", "002")
                            .put("vendor_id", "0781")
                            .put("product_id", "5583")
                            .put("name", "Ultra Fit")
                            .put("manufacturer", "SanDisk")
                            .put("speed", "USB 3.0 (5 Gbps)")
                            .put("device_class", "Mass Storage")
                            .put("is_hub", false)
                            .put("port_path", "2-1")
                    )
            )
            .put(
                "events_24h",
                JSONArray()
                    .put(
                        JSONObject()
                            .put("timestamp", now - 5400.0)
                            .put("action", "connected")
                            .put("port", "2-1")
                            .put("vendor_id", "0781")
                            .put("product_id", "5583")
                            .put("name", "SanDisk Ultra Fit")
                    )
            )
            .put("checked_at", now)
            .toString()

    fun answer(target: String, script: String, nowSec: Double = System.currentTimeMillis() / 1000.0): ScriptExecResult {
        val mac = target.contains("mac", ignoreCase = true)
        return when {
            script == "uname -s\n" ->
                ScriptExecResult(true, if (mac) "Darwin\n" else "Linux\n")
            script == "true\n" || script.startsWith("uname -sr") ->
                ScriptExecResult(true, if (mac) "Darwin 24.4.0\nMacBook Air\n" else "Linux 6.8.0\nstudio\n")
            script.contains("\nhd 'status'\n") ->
                ScriptExecResult(true, status(mac, nowSec))
            script.contains("Hostdeck health check") ->
                ScriptExecResult(true, health(mac, nowSec))
            script.contains("/proc/net/snmp") ->
                if (mac) ScriptExecResult(false, "", "Network view is available on Linux hosts.")
                else ScriptExecResult(true, network(false, nowSec))
            script.contains("Hostdeck USB view") || script.contains("CLASS_MAP") ->
                ScriptExecResult(true, usb(nowSec))
            script.contains("\nhd ") ->
                ScriptExecResult(true, "")
            else ->
                ScriptExecResult(false, "", "Not available in the demo.")
        }
    }
}
