import Foundation

/// Made-up hosts for screenshots and trying the app without a server: a host whose target
/// starts with `demo-` answers with canned data instead of running ssh. Example config:
/// {"hosts":[{"name":"Studio","target":"demo-linux"},{"name":"MacBook","target":"demo-mac"}]}
enum Demo {
    static func answer(target: String, script: String) -> SSHResult? {
        guard target.hasPrefix("demo-") else { return nil }
        let mac = target.contains("mac")
        let ok = { (s: String) in SSHResult(out: s, err: "", code: 0) }
        if !mac, script == AgentScript.storagePoll { return ok("{}") }
        if !mac, script.hasPrefix("umask 077;") { return storageAnswer(script) }
        if script == AgentScript.detect { return ok(mac ? "Darwin\n" : "Linux\n") }
        if script.contains("hd 'status'") { return ok(mac ? macStatus() : linuxStatus()) }
        if script.contains("Hostdeck health check") { return ok(health(mac: mac)) }
        if script.contains("Hostdeck USB view") || script.contains("CLASS_MAP") { return ok(usb) }
        if script == "true\n" { return ok("") }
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
        disk=1000000000000 804000000000 196000000000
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

    private static func health(mac: Bool) -> String {
        let now = tick
        let thermal = #"{"current_temp":null,"peak_24h":null,"peak_24h_ts":null,"current_streak_sec":0,"max_streak_24h_sec":0,"max_streak_start":null,"max_streak_end":null,"total_over90_24h_sec":0,"episodes_count":0,"episodes":[]}"#
        let net = #"{"iface":"","rx_bps":0,"tx_bps":0,"rx_pps":0,"tx_pps":0,"rx_24h_bytes":0,"tx_24h_bytes":0,"boot_rx_bytes":0,"boot_tx_bytes":0,"peak_rx_bps":0,"peak_rx_ts":null,"peak_tx_bps":0,"peak_tx_ts":null}"#
        var hist: [String] = []
        if !mac {
            for i in 0..<288 {
                let ts = now - Double(288 - i) * 300
                let c = 48 + 20 * (sin(Double(i) / 18) + 1) / 2 + (i > 200 && i < 215 ? 25 : 0)
                // Battery: on the charger, unplugged for an evening (i 150..<200), then charging again.
                let unplugged = i >= 150 && i < 200
                let bat = i < 150 ? 100 : (unplugged ? 100 - (i - 150) : min(100, 50 + (i - 200)))
                let charging = !unplugged && bat < 100
                let dbm = -48 - 6 * (sin(Double(i) / 11) + 1) - (i > 230 && i < 240 ? 18 : 0)
                hist.append(#"{"ts":\#(ts),"ts_start":\#(ts - 240),"rx_bps":\#(200000 + i * 900),"tx_bps":\#(40000 + i * 200),"rx_b":0,"tx_b":0,"cpu_t":\#(c + 7 + 5 * sin(Double(i) / 3)),"gpu_t":\#(c - 3),"cpu_avg":\#(c),"gpu_avg":\#(c - 6),"wifi_dbm":\#(Int(dbm)),"inet_ok":20,"inet_fail":0,"bat":\#(bat),"ac":\#(!unplugged),"chg":\#(charging)}"#)
            }
        }
        let monitor = #"{"daemon_running":\#(!mac),"started_at":\#(now - 86400),"updated_at":\#(now),"primary_iface":"wlan0","thermal":{"cpu":\#(thermal),"gpu":\#(thermal)},"net":{"primary":\#(net),"tailscale":\#(net)},"history":[\#(hist.joined(separator: ","))]\#(mac ? "" : extras(now))}"#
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

    /// Wi-Fi with one short outage, and a laptop battery, for the Linux demo host.
    private static func extras(_ now: Double) -> String {
        let out = now - 3 * 3600
        let wifi = #"{"iface":"wlan0","ssid":"Home","signal_dbm":-52,"link_up":true,"internet_up":true,"last_check_ts":\#(now - 8),"last_ok_ts":\#(now - 8),"recording_since":\#(now - 86400),"worst_signal_24h":-71,"checks_ok_24h":5742,"checks_fail_24h":14,"outage_count_24h":1,"downtime_24h_sec":215,"longest_outage_sec":215,"outages":[{"start_ts":\#(out),"end_ts":\#(out + 215),"duration_sec":215,"kind":"internet","ssid":"Home"}]}"#
        let battery = #"{"percent":100,"status":"Full","ac":true,"charging":false,"power_w":null,"health_pct":91.4,"cycles":212,"recording_since":\#(now - 86400),"min_24h":50,"min_24h_ts":\#(now - 88 * 300),"max_24h":100,"on_battery_24h_sec":15000}"#
        return #","wifi":\#(wifi),"battery":\#(battery)"#
    }

    private static let usb = #"{"connected":[{"bus":"001","dev_num":"004","vendor_id":"046d","product_id":"c548","name":"USB Receiver","manufacturer":"Logitech","product":"USB Receiver","serial":"","speed":"USB 2.0 (480 Mbps)","device_class":"HID (Keyboard/Mouse)","is_hub":false,"port_path":"1-2"},{"bus":"002","dev_num":"002","vendor_id":"0781","product_id":"5583","name":"Ultra Fit","manufacturer":"SanDisk","product":"Ultra Fit","serial":"","speed":"USB 3.0 (5 Gbps)","device_class":"Mass Storage","is_hub":false,"port_path":"2-1"}],"events_24h":[],"checked_at":0}"#
}

extension Demo {
    private static func storageAnswer(_ script: String) -> SSHResult {
        do {
            guard let line = script.components(separatedBy: "\nexport HOSTDECK_STORAGE=").last?.components(separatedBy: "\n").first else {
                throw StorageError("Missing demo request.")
            }
            let json = String(line.dropFirst().dropLast()).replacingOccurrences(of: "'\\''", with: "'")
            let request = try JSONDecoder().decode(StorageRequest.self, from: Data(json.utf8))
            let data = try JSONSerialization.data(withJSONObject: storageData(request))
            return SSHResult(out: String(decoding: data, as: UTF8.self), err: "", code: 0)
        } catch {
            return SSHResult(out: "", err: error.localizedDescription, code: 1)
        }
    }

    private static func storageData(_ request: StorageRequest) throws -> [String: Any] {
        typealias Row = [String: Any]
        func fixture(_ suffix: String) throws -> Any {
            let source = AgentFiles.files["demo/storage-linux\(suffix).json"] ?? ""
            return try JSONSerialization.jsonObject(with: Data(source.utf8))
        }
        guard var scan = try fixture("") as? Row, var items = scan["items"] as? [Row],
              var trash = try fixture("-trash") as? [Row], let date = scan["scanned_at"] as? Int else {
            throw StorageError("Could not read the demo scan.")
        }
        let now = Int(tick)
        let shift = now - 7200 - date
        func shiftDates(_ rows: inout [Row], _ keys: [String]) {
            for i in rows.indices {
                for key in keys {
                    if let t = rows[i][key] as? Int { rows[i][key] = t + shift }
                }
            }
        }
        shiftDates(&items, ["last_used", "modified"])
        shiftDates(&trash, ["trashed", "expires"])
        scan["scanned_at"] = date + shift
        scan["items"] = items
        func total(_ rows: [Row], _ key: String) -> Int {
            rows.reduce(0) { $0 + ($1[key] as? Int ?? 0) }
        }
        func summary(_ rows: [Row]) -> Row {
            var result: Row = ["count": rows.count, "size": total(rows, "size"), "next_purge": NSNull()]
            if let date = rows.compactMap({ $0["expires"] as? Int }).min() { result["next_purge"] = date }
            return result
        }
        let ids = request.ids ?? []
        let chosen = trash.filter { ids.contains($0["id"] as? String ?? "") }
        let result: Row
        switch request.op {
        case "info":
            var last = scan.filter { ["scanned_at", "took", "total", "sections"].contains($0.key) }
            last["cleaned_at"] = NSNull()
            var info = scan.filter { ["host", "home", "v", "disks"].contains($0.key) }
            info["last"] = last
            info["defaults"] = scan["settings"]
            info["job"] = NSNull()
            info["trash"] = summary(trash)
            info["trash_days"] = 7
            info["python"] = "3.12.3"
            info["caps"] = ["docker": true, "git": true]
            return info
        case "result": return scan
        case "job", "cancel": return ["job": NSNull()]
        case "trash": return ["entries": trash, "trash": summary(trash), "trash_days": 7]
        case "history":
            var rows = try fixture("-history") as? [Row] ?? []
            shiftDates(&rows, ["at"])
            return ["entries": Array(rows.prefix(request.limit ?? 50))]
        case "restore":
            let remaining = trash.filter { !ids.contains($0["id"] as? String ?? "") }
            return ["restored": chosen.compactMap { $0["id"] as? String }, "failed": [], "trash": summary(remaining)]
        case "scan":
            result = ["items": items.count, "frees": total(items, "frees"),
                      "total": scan["total"] ?? 0, "took": scan["took"] ?? 0]
        case "clean":
            var outcomes: [Row] = [], missing: [String] = []
            for id in ids {
                guard let item = items.first(where: { ($0["id"] as? String) == id }) else {
                    missing.append(id)
                    continue
                }
                let move = (item["action"] as? String) == "trash"
                let amount = item["frees"] as? Int ?? 0
                var row = item.filter { ["id", "title", "size", "action"].contains($0.key) }
                row["display"] = item["display"] ?? NSNull()
                row["ok"] = true
                row["reason"] = NSNull()
                row["trash"] = NSNull()
                if move { row["trash"] = "\(now)-" + String(format: "%08x", outcomes.count) }
                row["freed"] = move ? 0 : amount
                row["trashed"] = move ? amount : 0
                outcomes.append(row)
            }
            result = ["outcomes": outcomes, "failed": 0, "missing": missing,
                      "freed": total(outcomes, "freed"), "trashed": total(outcomes, "trashed")]
        case "purge":
            let rows = ids.isEmpty ? trash : chosen
            result = ["purged": rows.count, "freed": total(rows, "size")]
        default: throw StorageError("Unknown storage operation.")
        }
        let job: Row = ["v": 1, "id": "demo", "op": request.op, "state": "done", "pid": 1,
                        "started": now, "updated": now, "finished": now, "phase": "done", "progress": 1, "result": result]
        return ["job": job]
    }
}
