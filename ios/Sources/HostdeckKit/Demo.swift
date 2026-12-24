import Foundation

/// Made-up hosts (`demo-linux` and `demo-mac`) for screenshots and trying the app without a server.
public enum Demo {
    public static let sampleHosts: [HostConfig] = [
        HostConfig(name: "Studio", target: "demo-linux", services: ["user:syncthing", "system:docker"]),
        HostConfig(name: "MacBook", target: "demo-mac", services: ["user:com.example.backup"]),
    ]

    public static func answer(target: String, script: String) -> SSHResult? {
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ParsedTarget.isDemo(t) else { return nil }
        let mac = t.contains("mac")
        let ok: (String) -> SSHResult = { SSHResult(out: $0, err: "", code: 0) }

        if script == AgentScript.detect { return ok(mac ? "Darwin\n" : "Linux\n") }
        if script == "true\n" { return ok("") }
        if script.hasPrefix("uname -sr") {
            return ok(mac ? "Darwin 24.4.0\nMacBook Air\n" : "Linux 6.8.0-51-generic\nstudio\n")
        }
        if script.contains("hd 'status'") { return ok(mac ? macStatus() : linuxStatus()) }
        if script.contains("Hostdeck health check") { return ok(health(mac: mac)) }
        if script.contains("tcpdump_available") { return ok(network()) }
        if script.contains("Hostdeck USB view") || script.contains("CLASS_MAP") { return ok(usb()) }
        if script.contains("\nhd ") { return ok("") }
        return SSHResult(out: "", err: "Not available in the demo.", code: 1)
    }

    private static var tick: Double { Date().timeIntervalSince1970 }

    private static func linuxStatus() -> String {
        let t = tick, busy = (sin(t / 7) + 1) / 2
        return """
        os=linux
        host=studio
        distro=Ubuntu 24.04.2 LTS
        kernel=6.8.0-51-generic
        arch=x86_64
        desktop=GNOME (wayland)
        uptime=\(Int(t) % 900000)
        cpupct=\(String(format: "%.3f", 0.18 + busy * 0.3))
        load=2.14 1.87 1.52
        ncpu=16
        mem=32768000 19661000
        swap=8388608 8100000
        disk=1000204886016 412316860416 587888025600
        gpu=NVIDIA GeForce RTX 4070, \(Int(30 + busy * 40)), 5210, 12282, \(Int(54 + busy * 14)), \(Int(60 + busy * 90))
        cputemp=\(Int((52 + busy * 16) * 1000))
        nvmetemp=38850
        fan=1820
        fan=1795
        ip=192.168.1.40
        wifi=-48|Home
        net=\(Int(t * 1_900_000)) \(Int(t * 420_000))
        vpn=100.101.102.103
        seat=user
        locked=no
        volume=0.42
        muted=false
        bright=180 255
        player=spotify
        pstatus=Playing
        title=Night Drive
        artist=The Midnight Static
        browser=default
        browser=firefox
        browser=chrome
        awake=true
        night=false
        dnd=false
        profile=balanced
        docker=jellyfin|running|Up 3 days (healthy)
        docker=postgres|running|Up 3 days
        docker=uptime-kuma|running|Up 3 days
        docker=nextcloud|exited|Exited (0) 2 hours ago
        svc=user:syncthing|active
        svc=system:docker|active
        proc=38.2|4.1|ffmpeg
        proc=12.5|6.3|jellyfin
        proc=6.1|2.2|postgres
        proc=3.4|1.1|gnome-shell
        proc=1.2|0.3|syncthing
        caps=lock unlock volume brightness media open quit-browser awake night dnd profile notify docker services sleep shutdown
        end=1
        """
    }

    private static func macStatus() -> String {
        let t = tick, busy = (cos(t / 9) + 1) / 2
        return """
        os=macos
        host=MacBook Air
        distro=macOS 15.4
        kernel=Darwin 24.4.0
        arch=arm64
        uptime=\(Int(t) % 400000)
        ncpu=8
        cpupct=\(String(format: "%.3f", 0.08 + busy * 0.25))
        load=1.62 1.80 1.71
        mem=16777216 6291456
        swap=1048576 838860
        disk=494384795648 271828182016 222556613632
        bat=81 Discharging
        ip=192.168.1.52
        net=\(Int(t * 640_000)) \(Int(t * 120_000))
        seat=user
        locked=no
        volume=0.3
        muted=false
        player=music
        pstatus=Paused
        title=Glass Harbour
        artist=Lumen Trio
        browser=default
        browser=safari
        browser=firefox
        awake=false
        profile=balanced
        svc=user:com.example.backup|active
        proc=22.4|3.1|Xcode
        proc=9.8|1.9|Safari
        proc=4.2|0.6|WindowServer
        proc=1.4|0.4|Music
        proc=0.9|0.2|Finder
        caps=lock volume notify media open quit-browser awake services sleep shutdown
        end=1
        """
    }

    private static func monitorJSON(mac: Bool, now: Double) -> String {
        let cpuThermal = mac
            ? #"{"current_temp":null,"peak_24h":null,"peak_24h_ts":null,"current_streak_sec":0,"max_streak_24h_sec":0,"max_streak_start":null,"max_streak_end":null,"total_over90_24h_sec":0,"episodes_count":0,"episodes":[]}"#
            : #"{"current_temp":61.0,"peak_24h":92.0,"peak_24h_ts":\#(now - 23400),"current_streak_sec":0,"max_streak_24h_sec":360,"max_streak_start":\#(now - 23600),"max_streak_end":\#(now - 23240),"total_over90_24h_sec":360,"episodes_count":1,"episodes":[{"start_ts":\#(now - 23600),"end_ts":\#(now - 23240),"duration_sec":360,"peak_temp":92.0,"culprit":"ffmpeg","active":false}]}"#
        let gpuThermal = mac
            ? #"{"current_temp":null,"peak_24h":null,"peak_24h_ts":null,"current_streak_sec":0,"max_streak_24h_sec":0,"max_streak_start":null,"max_streak_end":null,"total_over90_24h_sec":0,"episodes_count":0,"episodes":[]}"#
            : #"{"current_temp":55.0,"peak_24h":84.0,"peak_24h_ts":\#(now - 23400),"current_streak_sec":0,"max_streak_24h_sec":0,"max_streak_start":null,"max_streak_end":null,"total_over90_24h_sec":0,"episodes_count":0,"episodes":[]}"#
        let primaryNet = #"{"iface":"wlan0","rx_bps":1940000,"tx_bps":420000,"rx_pps":1480,"tx_pps":410,"rx_24h_bytes":18233411200,"tx_24h_bytes":2100233100,"boot_rx_bytes":182334112000,"boot_tx_bytes":21002331000,"peak_rx_bps":28500000,"peak_rx_ts":\#(now - 14400),"peak_tx_bps":6200000,"peak_tx_ts":\#(now - 18000)}"#
        let tsNet = #"{"iface":"tailscale0","rx_bps":84000,"tx_bps":36000,"rx_pps":72,"tx_pps":48,"rx_24h_bytes":912044200,"tx_24h_bytes":440211800,"boot_rx_bytes":9120442000,"boot_tx_bytes":4402118000,"peak_rx_bps":4100000,"peak_rx_ts":\#(now - 7200),"peak_tx_bps":2100000,"peak_tx_ts":\#(now - 7200)}"#

        var hist: [String] = []
        if !mac {
            for i in 0..<288 {
                let ts = now - Double(288 - i) * 300
                let c = 48 + 20 * (sin(Double(i) / 18) + 1) / 2 + (i > 200 && i < 215 ? 25 : 0)
                let unplugged = i >= 150 && i < 200
                let bat = i < 150 ? 100 : (unplugged ? 100 - (i - 150) : min(100, 50 + (i - 200)))
                let charging = !unplugged && bat < 100
                let dbm = -48 - 6 * (sin(Double(i) / 11) + 1) - (i > 230 && i < 240 ? 18 : 0)
                let rx = Int(600_000 + 2_400_000 * (sin(Double(i) / 14) + 1) / 2)
                let tx = Int(150_000 + 550_000 * (cos(Double(i) / 19) + 1) / 2)
                hist.append(#"{"ts":\#(ts),"ts_start":\#(ts - 240),"rx_bps":\#(rx),"tx_bps":\#(tx),"rx_b":0,"tx_b":0,"cpu_t":\#(String(format: "%.1f", c + 7 + 5 * sin(Double(i) / 3))),"gpu_t":\#(String(format: "%.1f", c - 3)),"cpu_avg":\#(String(format: "%.1f", c)),"gpu_avg":\#(String(format: "%.1f", c - 6)),"wifi_dbm":\#(Int(dbm)),"inet_ok":20,"inet_fail":0,"bat":\#(bat),"ac":\#(!unplugged),"chg":\#(charging)}"#)
            }
        }
        return #"{"daemon_running":\#(!mac),"started_at":\#(now - 86400),"updated_at":\#(now),"primary_iface":"wlan0","thermal":{"cpu":\#(cpuThermal),"gpu":\#(gpuThermal)},"net":{"primary":\#(primaryNet),"tailscale":\#(tsNet)},"history":[\#(hist.joined(separator: ","))]\#(mac ? "" : extras(now))}"#
    }

    private static func health(mac: Bool) -> String {
        let now = tick
        let monitor = monitorJSON(mac: mac, now: now)
        let services = mac
            ? #"[{"name":"SSH","kind":"TCP","port":22,"up":true,"latency_ms":1,"detail":"Listening"},{"name":"Tailscale","kind":"app","port":null,"up":true,"latency_ms":null,"detail":"connected"},{"name":"backup","kind":"launchd","port":null,"up":true,"latency_ms":null,"detail":"running"}]"#
            : #"[{"name":"SSH","kind":"TCP","port":22,"up":true,"latency_ms":0.4,"detail":"Listening"},{"name":"Docker","kind":"systemd","port":null,"up":true,"latency_ms":null,"detail":"active"},{"name":"Tailscale","kind":"systemd","port":null,"up":true,"latency_ms":null,"detail":"active"},{"name":"syncthing","kind":"systemd","port":null,"up":true,"latency_ms":null,"detail":"active"},{"name":"Jellyfin","kind":"HTTP","port":8096,"up":true,"latency_ms":4.2,"detail":"HTTP 200"},{"name":"Nextcloud","kind":"HTTP","port":8080,"up":false,"latency_ms":null,"detail":"Unreachable"}]"#
        let sessions = #"[{"user":"sam","kind":"\#(mac ? "Desktop (macOS)" : "Desktop (Wayland)")","source_ip":"local","device_name":"On this computer","start_ts":\#(now - 15000),"end_ts":null,"duration_sec":15000,"active":true,"detail":"seat0"},{"user":"sam","kind":"SSH","source_ip":"100.101.102.104","device_name":"laptop","start_ts":\#(now - 600),"end_ts":null,"duration_sec":600,"active":true,"detail":"SSH publickey"}]"#
        let history = #"[{"user":"sam","kind":"SSH","source_ip":"100.101.102.104","device_name":"laptop","start_ts":\#(now - 7200),"end_ts":\#(now - 5400),"duration_sec":1800,"active":false,"detail":"SSH publickey"},{"user":"root","kind":"Failed SSH","source_ip":"203.0.113.9","device_name":"","start_ts":\#(now - 9000),"end_ts":\#(now - 9000),"duration_sec":0,"active":false,"detail":"Invalid user"}]"#
        let gpu = mac ? "[]" : #"[{"pid":2210,"name":"ffmpeg","service":"docker:jellyfin","proc_type":"Compute","vram_mb":1320,"sm_pct":41,"mem_pct":12},{"pid":1804,"name":"gnome-shell","service":"session","proc_type":"Graphics","vram_mb":310,"sm_pct":3,"mem_pct":1}]"#
        let cpu = #"[{"pid":2210,"name":"ffmpeg","service":"docker:jellyfin","cpu_pct":38.2,"mem_pct":4.1},{"pid":1402,"name":"jellyfin","service":"docker:jellyfin","cpu_pct":12.5,"mem_pct":6.3},{"pid":990,"name":"postgres","service":"docker:postgres","cpu_pct":6.1,"mem_pct":2.2}]"#
        let docker = mac ? "[]" : #"[{"name":"jellyfin","cpu_pct":"41.20%","mem_usage":"2.1GiB / 31GiB","net_io":"18.2GB / 1.1GB"},{"name":"postgres","cpu_pct":"1.04%","mem_usage":"412MiB / 31GiB","net_io":"88MB / 120MB"}]"#
        return #"{"monitor":\#(monitor),"services":\#(services),"active_sessions":\#(sessions),"login_history":\#(history),"failed_logins_24h":\#(mac ? 0 : 1),"gpu_procs":\#(gpu),"cpu_procs":\#(cpu),"docker_stats":\#(docker),"failed_units":[],"reboot_required":false,"checked_at":\#(now)}"#
    }

    private static func network() -> String {
        let now = tick
        let monitor = monitorJSON(mac: false, now: now)
        let snmp = #"{"ip_in":50120400,"ip_out":40812300,"ip_drop":4,"ip_err":0,"tcp_in":48213377,"tcp_out":39120554,"tcp_retrans":21340,"tcp_curr_estab":37,"tcp_in_err":0,"tcp_out_rst":118,"udp_in":1203345,"udp_out":998120,"udp_err":0,"icmp_in":412,"icmp_out":410}"#
        let ifaces = #"[{"name":"wlan0","rx_bytes":182334112000,"tx_bytes":21002331000,"rx_packets":131442010,"tx_packets":34120900,"rx_errors":0,"tx_errors":0,"rx_drops":12,"tx_drops":0},{"name":"tailscale0","rx_bytes":9120442000,"tx_bytes":4402118000,"rx_packets":8120440,"tx_packets":5201900,"rx_errors":0,"tx_errors":0,"rx_drops":0,"tx_drops":0},{"name":"docker0","rx_bytes":1220003000,"tx_bytes":880120000,"rx_packets":1420100,"tx_packets":1190400,"rx_errors":0,"tx_errors":0,"rx_drops":0,"tx_drops":0}]"#
        let conns = #"[{"proto":"TCP","state":"ESTAB","local_addr":"192.168.1.40","local_port":"22","remote_addr":"100.101.102.104","remote_port":"52144","peer_name":"laptop","process":"sshd","rtt_ms":3.1,"bytes_sent":482000,"bytes_recv":184000,"retrans":0},{"proto":"TCP","state":"ESTAB","local_addr":"192.168.1.40","local_port":"8096","remote_addr":"192.168.1.31","remote_port":"41022","peer_name":"living-room-tv","process":"jellyfin","rtt_ms":1.2,"bytes_sent":1420000000,"bytes_recv":1240000,"retrans":2},{"proto":"TCP","state":"ESTAB","local_addr":"192.168.1.40","local_port":"44120","remote_addr":"140.82.112.25","remote_port":"443","peer_name":"github.com","process":"syncthing","rtt_ms":41.8,"bytes_sent":92000,"bytes_recv":640000,"retrans":0},{"proto":"TCP","state":"LISTEN","local_addr":"0.0.0.0","local_port":"8096","remote_addr":"0.0.0.0","remote_port":"0","peer_name":"","process":"jellyfin","rtt_ms":null,"bytes_sent":null,"bytes_recv":null,"retrans":null}]"#
        return #"{"monitor":\#(monitor),"snmp":\#(snmp),"interfaces":\#(ifaces),"connections":\#(conns),"tcpdump_available":false,"captured_at":\#(now)}"#
    }

    private static func extras(_ now: Double) -> String {
        let out = now - 3 * 3600
        let wifi = #"{"iface":"wlan0","ssid":"Home","signal_dbm":-52,"link_up":true,"internet_up":true,"last_check_ts":\#(now - 8),"last_ok_ts":\#(now - 8),"recording_since":\#(now - 86400),"worst_signal_24h":-71,"checks_ok_24h":5742,"checks_fail_24h":14,"outage_count_24h":1,"downtime_24h_sec":215,"longest_outage_sec":215,"outages":[{"start_ts":\#(out),"end_ts":\#(out + 215),"duration_sec":215,"kind":"internet","ssid":"Home"}]}"#
        let battery = #"{"percent":100,"status":"Full","ac":true,"charging":false,"power_w":null,"health_pct":91.4,"cycles":212,"recording_since":\#(now - 86400),"min_24h":50,"min_24h_ts":\#(now - 88 * 300),"max_24h":100,"on_battery_24h_sec":15000}"#
        return #","wifi":\#(wifi),"battery":\#(battery)"#
    }

    private static func usb() -> String {
        let now = tick
        return #"{"connected":[{"bus":"001","dev_num":"004","vendor_id":"046d","product_id":"c548","name":"USB Receiver","manufacturer":"Logitech","product":"USB Receiver","serial":"","speed":"USB 2.0 (480 Mbps)","device_class":"HID (Keyboard/Mouse)","is_hub":false,"port_path":"1-2"},{"bus":"002","dev_num":"002","vendor_id":"0781","product_id":"5583","name":"Ultra Fit","manufacturer":"SanDisk","product":"Ultra Fit","serial":"","speed":"USB 3.0 (5 Gbps)","device_class":"Mass Storage","is_hub":false,"port_path":"2-1"}],"events_24h":[{"timestamp":\#(now - 5400),"action":"connected","port":"2-1","vendor_id":"0781","product_id":"5583","name":"Ultra Fit","manufacturer":"SanDisk","serial":""}],"checked_at":\#(now)}"#
    }
}
