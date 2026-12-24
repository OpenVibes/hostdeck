"""Made-up hosts for screenshots and for trying Hostdeck without a server.

A host whose target starts with `demo-` (demo-linux, demo-mac) answers with canned
data instead of running ssh. The Mac app has the same hosts (macos/.../Demo.swift).
"""
from __future__ import annotations

import json
import math
import time
import shlex
from pathlib import Path

LINUX_CAPS = "lock unlock volume brightness media open quit-browser awake night dnd profile notify docker services sleep shutdown"
MAC_CAPS = "lock volume notify media open quit-browser awake services sleep shutdown"


def status(mac: bool) -> str:
    t = time.time()
    if mac:
        busy = (math.cos(t / 9) + 1) / 2
        lines = [
            "os=macos", "host=MacBook Air", "distro=macOS 15.4", "kernel=Darwin 24.4.0", "arch=arm64",
            f"uptime={int(t) % 400000}", "ncpu=8", f"cpupct={0.08 + busy * 0.25:.3f}", "load=1.62 1.80 1.71",
            "mem=16777216 6291456", "swap=1048576 838860", "disk=494384795648 271828182016 222556613632",
            "bat=81 Discharging", "ip=192.168.1.52", f"net={int(t * 640_000)} {int(t * 120_000)}",
            "seat=user", "locked=no", "volume=0.30", "muted=false",
            "player=music", "pstatus=Paused", "title=Glass Harbour", "artist=Lumen Trio",
            "browser=default", "browser=safari", "browser=firefox", "awake=false", "profile=balanced",
            "svc=user:com.example.backup|active",
            "proc=22.4|3.1|Xcode", "proc=9.8|1.9|Safari", "proc=4.2|0.6|WindowServer", "proc=1.4|0.4|Music",
            f"caps={MAC_CAPS}",
        ]
    else:
        busy = (math.sin(t / 7) + 1) / 2
        lines = [
            "os=linux", "host=studio", "distro=Ubuntu 24.04.2 LTS", "kernel=6.8.0-51-generic", "arch=x86_64",
            "desktop=GNOME (wayland)", f"uptime={int(t) % 900000}", f"cpupct={0.18 + busy * 0.3:.3f}",
            "load=2.14 1.87 1.52", "ncpu=16", "mem=32768000 19661000", "swap=8388608 8100000",
            "disk=1000000000000 804000000000 196000000000",
            f"gpu=NVIDIA GeForce RTX 4070, {int(30 + busy * 40)}, 5210, 12282, {int(54 + busy * 14)}, {int(60 + busy * 90)}",
            f"cputemp={int((52 + busy * 16) * 1000)}", "nvmetemp=38850", "fan=1820", "fan=1795",
            "ip=192.168.1.40", "wifi=-48|Home", f"net={int(t * 1_900_000)} {int(t * 420_000)}", "vpn=100.101.102.103",
            "seat=user", "locked=no", "volume=0.42", "muted=false", "bright=180 255",
            "player=spotify", "pstatus=Playing", "title=Night Drive", "artist=The Midnight Static",
            "browser=default", "browser=firefox", "browser=chrome", "awake=true", "night=false", "dnd=false",
            "profile=balanced",
            "docker=jellyfin|running|Up 3 days (healthy)", "docker=postgres|running|Up 3 days",
            "docker=uptime-kuma|running|Up 3 days", "docker=nextcloud|exited|Exited (0) 2 hours ago",
            "svc=user:syncthing|active", "svc=system:docker|active",
            "proc=38.2|4.1|ffmpeg", "proc=12.5|6.3|jellyfin", "proc=6.1|2.2|postgres", "proc=3.4|1.1|gnome-shell",
            f"caps={LINUX_CAPS}",
        ]
    return "\n".join(lines + ["end=1"]) + "\n"


def extras(now: float) -> dict:
    """Wi-Fi with one short outage, and a laptop battery, for the Linux demo host."""
    out = now - 3 * 3600
    return {
        "wifi": {"iface": "wlan0", "ssid": "Home", "signal_dbm": -52, "link_up": True, "internet_up": True,
                 "last_check_ts": now - 8, "last_ok_ts": now - 8, "recording_since": now - 86400, "worst_signal_24h": -71,
                 "checks_ok_24h": 5742, "checks_fail_24h": 14, "outage_count_24h": 1, "downtime_24h_sec": 215,
                 "longest_outage_sec": 215,
                 "outages": [{"start_ts": out, "end_ts": out + 215, "duration_sec": 215, "kind": "internet", "ssid": "Home"}]},
        "battery": {"percent": 100, "status": "Full", "ac": True, "charging": False, "power_w": None, "health_pct": 91.4,
                    "cycles": 212, "recording_since": now - 86400, "min_24h": 50, "min_24h_ts": now - 88 * 300, "max_24h": 100,
                    "on_battery_24h_sec": 15000},
    }


def health(mac: bool) -> str:
    now = time.time()
    thermal = {"current_temp": None, "peak_24h": None, "peak_24h_ts": None, "current_streak_sec": 0,
               "max_streak_24h_sec": 0, "max_streak_start": None, "max_streak_end": None,
               "total_over90_24h_sec": 0, "episodes_count": 0, "episodes": []}
    hist = []
    if not mac:
        for i in range(288):
            c = 48 + 20 * (math.sin(i / 18) + 1) / 2 + (25 if 200 < i < 215 else 0)
            unplugged = 150 <= i < 200  # an evening on battery, then charging again
            bat = 100 if i < 150 else (100 - (i - 150) if unplugged else min(100, 50 + (i - 200)))
            ts = now - (288 - i) * 300
            hist.append({"ts": ts, "ts_start": ts - 240, "rx_bps": 0, "tx_bps": 0, "rx_b": 0, "tx_b": 0,
                         "cpu_t": round(c + 7 + 5 * math.sin(i / 3), 1), "gpu_t": round(c - 3, 1),
                         "cpu_avg": round(c, 1), "gpu_avg": round(c - 6, 1),
                         "wifi_dbm": round(-48 - 6 * (math.sin(i / 11) + 1) - (18 if 230 < i < 240 else 0)),
                         "inet_ok": 20, "inet_fail": 0, "bat": bat, "ac": not unplugged, "chg": not unplugged and bat < 100})
    up = lambda n, kind, detail, port=None, ms=None, ok=True: {  # noqa: E731
        "name": n, "kind": kind, "port": port, "up": ok, "latency_ms": ms, "detail": detail}
    services = ([up("SSH", "TCP", "Listening", 22, 1), up("Tailscale", "app", "connected"), up("backup", "launchd", "running")]
                if mac else
                [up("SSH", "TCP", "Listening", 22, 0.4), up("Docker", "systemd", "active"), up("Tailscale", "systemd", "active"),
                 up("syncthing", "systemd", "active"), up("Jellyfin", "HTTP", "HTTP 200", 8096, 4.2),
                 up("Nextcloud", "HTTP", "Unreachable", 8080, None, False)])
    sess = lambda kind, src, dev, ago, active=True, detail="": {  # noqa: E731
        "user": "sam", "kind": kind, "source_ip": src, "device_name": dev, "start_ts": now - ago,
        "end_ts": None if active else now - ago + 1800, "duration_sec": ago if active else 1800, "active": active, "detail": detail}
    data = {
        "monitor": {"daemon_running": not mac, "started_at": now - 86400, "updated_at": now, "primary_iface": "wlan0",
                    "thermal": {"cpu": thermal, "gpu": thermal}, "net": {}, "history": hist,
                    **({} if mac else extras(now))},
        "services": services,
        "active_sessions": [sess("Desktop (macOS)" if mac else "Desktop (Wayland)", "local", "On this computer", 15000),
                            sess("SSH", "100.101.102.104", "laptop", 600)],
        "login_history": [sess("SSH", "100.101.102.104", "laptop", 7200, False),
                          {"user": "root", "kind": "Failed SSH", "source_ip": "203.0.113.9", "device_name": "",
                           "start_ts": now - 9000, "end_ts": now - 9000, "duration_sec": 0, "active": False, "detail": ""}],
        "failed_logins_24h": 0 if mac else 1,
        "gpu_procs": [] if mac else [{"pid": 2210, "name": "ffmpeg", "service": "docker:jellyfin", "proc_type": "Compute",
                                       "vram_mb": 1320, "sm_pct": 41, "mem_pct": 12}],
        "cpu_procs": [{"pid": 2210, "name": "ffmpeg", "service": "docker:jellyfin", "cpu_pct": 38.2, "mem_pct": 4.1},
                      {"pid": 1402, "name": "jellyfin", "service": "docker:jellyfin", "cpu_pct": 12.5, "mem_pct": 6.3},
                      {"pid": 990, "name": "postgres", "service": "docker:postgres", "cpu_pct": 6.1, "mem_pct": 2.2}],
        "docker_stats": [] if mac else [{"name": "jellyfin", "cpu_pct": "41.20%", "mem_usage": "2.1GiB / 31GiB", "net_io": "18.2GB / 1.1GB"},
                                         {"name": "postgres", "cpu_pct": "1.04%", "mem_usage": "412MiB / 31GiB", "net_io": "88MB / 120MB"}],
        "failed_units": [], "reboot_required": False, "checked_at": now,
    }
    return json.dumps(data)


USB = json.dumps({"connected": [
    {"bus": "001", "dev_num": "004", "vendor_id": "046d", "product_id": "c548", "name": "USB Receiver", "manufacturer": "Logitech",
     "product": "USB Receiver", "serial": "", "speed": "USB 2.0 (480 Mbps)", "device_class": "HID (Keyboard/Mouse)", "is_hub": False, "port_path": "1-2"},
    {"bus": "002", "dev_num": "002", "vendor_id": "0781", "product_id": "5583", "name": "Ultra Fit", "manufacturer": "SanDisk",
     "product": "Ultra Fit", "serial": "", "speed": "USB 3.0 (5 Gbps)", "device_class": "Mass Storage", "is_hub": False, "port_path": "2-1"}],
    "events_24h": [], "checked_at": 0})


def answer(target: str, script: str) -> tuple[bool, str, str]:
    mac = "mac" in target
    if not mac and script.startswith('cat "$HOME/.cache/hostdeck/storage/job.json"'):
        return True, "{}", ""
    if not mac and script.startswith("umask 077;") and "\nexport HOSTDECK_STORAGE=" in script:
        line = script.rsplit("\nexport HOSTDECK_STORAGE=", 1)[1].splitlines()[0]
        return True, json.dumps(storage(json.loads(shlex.split(line)[0]))), ""
    if script == "uname -s\n":
        return True, "Darwin\n" if mac else "Linux\n", ""
    if script == "true\n" or script.startswith("uname -sr"):
        return True, ("Darwin 24.4.0\nMacBook Air\n" if mac else "Linux 6.8.0\nstudio\n"), ""
    if "\nhd 'status'\n" in script:
        return True, status(mac), ""
    if "Hostdeck health check" in script:
        return True, health(mac), ""
    if "Hostdeck USB view" in script or "CLASS_MAP" in script:
        return True, USB, ""
    if "\nhd " in script:
        return True, "", ""
    return False, "", "Not available in the demo."


def storage(req):
    def fixture(suffix=""):
        path = Path(__file__).resolve().parents[1] / f"agent/demo/storage-linux{suffix}.json"
        return json.loads(path.read_text(encoding="utf-8"))

    op = req["op"]
    now = int(time.time())
    result, trash = fixture(), fixture("-trash")
    shift = now - 7200 - result["scanned_at"]
    result["scanned_at"] += shift
    for item in result["items"]:
        for key in ("last_used", "modified"):
            if item.get(key):
                item[key] += shift
    for entry in trash:
        entry["trashed"] += shift
        entry["expires"] += shift

    def summary(entries):
        return dict(count=len(entries), size=sum(e["size"] for e in entries),
                    next_purge=min((e["expires"] for e in entries), default=None))

    if op == "result":
        return result
    if op == "info":
        last = {k: result.get(k) for k in ("scanned_at", "took", "total", "sections", "cleaned_at")}
        return dict(v=1, host=result["host"], home=result["home"], disks=result["disks"], python="3.12.3",
                    last=last, defaults=result["settings"], caps=dict(docker=True, git=True),
                    job=None, trash=summary(trash), trash_days=7)
    if op == "trash":
        return dict(entries=trash, trash=summary(trash), trash_days=7)
    if op == "history":
        history = fixture("-history")[:req.get("limit", 50)]
        for row in history:
            row["at"] += shift
        return dict(entries=history)
    if op in ("job", "cancel"):
        return {"job": None}
    ids = req.get("ids", [])
    if op == "restore":
        return dict(restored=[e["id"] for e in trash if e["id"] in ids], failed=[],
                    trash=summary([e for e in trash if e["id"] not in ids]))
    if op == "scan":
        data = dict(items=len(result["items"]), total=result["total"], took=result["took"],
                    frees=sum(s["frees"] for s in result["sections"]))
    elif op == "purge":
        chosen = [e for e in trash if not ids or e["id"] in ids]
        data = dict(purged=len(chosen), freed=summary(chosen)["size"])
    elif op == "clean":
        by_id = {i["id"]: i for i in result["items"]}
        outcomes = []
        for iid in ids:
            if iid not in by_id:
                continue
            item = by_id[iid]
            move = item["action"] == "trash"
            outcomes.append(dict(id=iid, title=item["title"], display=item.get("display"), size=item["size"],
                                 action=item["action"], ok=True, reason=None, trash=f"{now}-{len(outcomes):08x}" if move else None,
                                 freed=0 if move else item["frees"], trashed=item["frees"] if move else 0))
        data = dict(outcomes=outcomes, freed=sum(i["freed"] for i in outcomes),
                    trashed=sum(i["trashed"] for i in outcomes), failed=0, missing=[i for i in ids if i not in by_id])
    else:
        return {"v": 1, "error": "Unknown storage operation."}
    return {"job": dict(v=1, id="demo", op=op, state="done", pid=1, started=now, updated=now, finished=now,
                        phase="done", progress=1, result=data)}
