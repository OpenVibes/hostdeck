"""Hostdeck health check for Linux hosts: services, logins, busiest processes,
GPU users, containers, failed units. Prints one JSON object. No sudo needed.

HOSTDECK_CHECKS is a JSON list of extra checks, each {"name": ..., "url": ...}
where url is http(s)://..., tcp://host:port, systemd://unit or
systemd-user://unit. HOSTDECK_SERVICES is the list the Control tab shows.
"""
import json, os, re, shutil, socket, subprocess, time, urllib.parse, urllib.request

def run(cmd, timeout=5):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout
    except Exception:
        return 1, ""

# 1. Monitor daemon dump (24h thermal streaks + network)
monitor = {
    "daemon_running": False, "started_at": None, "updated_at": None, "primary_iface": "",
    "thermal": {
        "cpu": {"current_temp": None, "peak_24h": None, "peak_24h_ts": None, "current_streak_sec": 0, "max_streak_24h_sec": 0, "max_streak_start": None, "max_streak_end": None, "total_over90_24h_sec": 0, "episodes_count": 0, "episodes": []},
        "gpu": {"current_temp": None, "peak_24h": None, "peak_24h_ts": None, "current_streak_sec": 0, "max_streak_24h_sec": 0, "max_streak_start": None, "max_streak_end": None, "total_over90_24h_sec": 0, "episodes_count": 0, "episodes": []},
    },
    "net": {
        "primary": {"iface": "", "rx_bps": 0, "tx_bps": 0, "rx_pps": 0, "tx_pps": 0, "rx_24h_bytes": 0, "tx_24h_bytes": 0, "boot_rx_bytes": 0, "boot_tx_bytes": 0, "peak_rx_bps": 0, "peak_rx_ts": None, "peak_tx_bps": 0, "peak_tx_ts": None},
        "tailscale": {"iface": "tailscale0", "rx_bps": 0, "tx_bps": 0, "rx_pps": 0, "tx_pps": 0, "rx_24h_bytes": 0, "tx_24h_bytes": 0, "boot_rx_bytes": 0, "boot_tx_bytes": 0, "peak_rx_bps": 0, "peak_rx_ts": None, "peak_tx_bps": 0, "peak_tx_ts": None},
    },
    "history": [],
}
mon_script = os.path.expanduser("~/.local/bin/hostdeck-monitor.py")
if os.path.exists(mon_script):
    rc, out = run(["python3", mon_script, "--dump"], timeout=4)
    if rc == 0 and out.strip():
        try:
            monitor = json.loads(out)
        except Exception:
            pass

# 2. Tailscale IP -> HostName map
ts_peers = {}
rc, out = run(["tailscale", "status", "--json"], timeout=3)
if rc == 0 and out.strip():
    try:
        d = json.loads(out)
        for p in d.get("Peer", {}).values():
            hn = p.get("HostName") or p.get("DNSName", "").split(".")[0]
            for ip in p.get("TailscaleIPs", []):
                ts_peers[ip] = hn
        self_node = d.get("Self", {})
        for ip in self_node.get("TailscaleIPs", []):
            ts_peers[ip] = self_node.get("HostName", "this computer")
    except Exception:
        pass

# 3. Docker container ID -> name map & docker stats
cid_to_name = {}
rc, out = run(["docker", "ps", "--no-trunc", "--format", "{{.ID}}|{{.Names}}"], timeout=4)
if rc == 0:
    for line in out.splitlines():
        if "|" in line:
            cid, cname = line.split("|", 1)
            cid_to_name[cid.strip()] = cname.strip()
            cid_to_name[cid.strip()[:12]] = cname.strip()

def resolve_service(unit: str, pid: int = 0) -> str:
    u = (unit or "").strip()
    m = re.search(r"docker-([0-9a-f]{12,64})\.scope", u)
    if m:
        cid = m.group(1)
        return "docker:" + cid_to_name.get(cid, cid_to_name.get(cid[:12], cid[:12]))
    if pid > 0:
        try:
            cg = open(f"/proc/{pid}/cgroup").read()
            m2 = re.search(r"docker-([0-9a-f]{12,64})\.scope", cg)
            if m2:
                cid = m2.group(1)
                return "docker:" + cid_to_name.get(cid, cid_to_name.get(cid[:12], cid[:12]))
            m3 = re.search(r"/([A-Za-z0-9_.@-]+\.service)", cg)
            if m3:
                return m3.group(1).replace(".service", "")
        except Exception:
            pass
    if u.endswith(".service"):
        return u[:-8]
    return u or "system"

# 4. Server health checks
services = []
def check_http(name, url):
    port = urllib.parse.urlsplit(url).port
    t0 = time.monotonic()
    try:
        req = urllib.request.Request(url, method="GET")
        with urllib.request.urlopen(req, timeout=1.5) as resp:
            ms = round((time.monotonic() - t0) * 1000, 1)
            services.append({"name": name, "kind": "HTTP", "port": port, "up": resp.status < 500, "latency_ms": ms, "detail": f"HTTP {resp.status}"})
            return
    except urllib.error.HTTPError as e:
        ms = round((time.monotonic() - t0) * 1000, 1)
        services.append({"name": name, "kind": "HTTP", "port": port, "up": e.code < 500, "latency_ms": ms, "detail": f"HTTP {e.code}"})
        return
    except Exception:
        pass
    services.append({"name": name, "kind": "HTTP", "port": port, "up": False, "latency_ms": None, "detail": "Unreachable"})

def check_tcp(name, port, host="127.0.0.1"):
    t0 = time.monotonic()
    try:
        with socket.create_connection((host, port), timeout=1.0):
            ms = round((time.monotonic() - t0) * 1000, 1)
            services.append({"name": name, "kind": "TCP", "port": port, "up": True, "latency_ms": ms, "detail": "Listening"})
            return
    except Exception:
        pass
    services.append({"name": name, "kind": "TCP", "port": port, "up": False, "latency_ms": None, "detail": "Closed"})

def check_systemd(name, unit, user=False):
    cmd = ["systemctl"] + (["--user"] if user else []) + ["is-active", unit]
    if user:
        uid = os.getuid()
        os.environ.setdefault("XDG_RUNTIME_DIR", f"/run/user/{uid}")
        os.environ.setdefault("DBUS_SESSION_BUS_ADDRESS", f"unix:path=/run/user/{uid}/bus")
    rc, out = run(cmd, timeout=2)
    st = out.strip() or ("active" if rc == 0 else "inactive")
    services.append({"name": name, "kind": "systemd", "port": None, "up": st == "active", "latency_ms": None, "detail": st})

check_tcp("SSH", 22)
if shutil.which("docker"):
    check_systemd("Docker", "docker.service")
if shutil.which("tailscale"):
    check_systemd("Tailscale", "tailscaled.service")
if os.path.exists(mon_script):
    check_systemd("Hostdeck monitor", "hostdeck-monitor.service", user=True)
for svc in os.environ.get("HOSTDECK_SERVICES", "").split():
    scope, _, unit = svc.rpartition(":")
    check_systemd(unit, unit, user=(scope == "user"))
try:
    extra = json.loads(os.environ.get("HOSTDECK_CHECKS") or "[]")
except Exception:
    extra = []
for c in extra:
    name, url = str(c.get("name") or c.get("url")), str(c.get("url", ""))
    u = urllib.parse.urlsplit(url)
    if u.scheme in ("http", "https"):
        check_http(name, url)
    elif u.scheme == "tcp" and u.port:
        check_tcp(name, u.port, u.hostname or "127.0.0.1")
    elif u.scheme in ("systemd", "systemd-user"):
        check_systemd(name, u.netloc + u.path, user=(u.scheme == "systemd-user"))

# 5. Active sessions & Login history (last 7 days)
active_sessions = []
now = time.time()
rc, out = run(["loginctl", "list-sessions", "--no-legend"], timeout=3)
if rc == 0:
    for line in out.splitlines():
        parts = line.split()
        if len(parts) < 3:
            continue
        sid, uid, user = parts[0], parts[1], parts[2]
        rc2, props = run(["loginctl", "show-session", sid, "-p", "Type", "-p", "Class", "-p", "Remote", "-p", "RemoteHost", "-p", "Timestamp", "-p", "State", "-p", "Service"], timeout=2)
        kv = {}
        for pl in props.splitlines():
            if "=" in pl:
                k, v = pl.split("=", 1)
                kv[k] = v
        # Only people: skip the login screen and the per-user service managers.
        if kv.get("Class") not in ("user", "user-early", "user-incomplete"):
            continue
        is_remote = kv.get("Remote") == "yes" or kv.get("Service") == "sshd"
        stype = kv.get("Type", "")
        if is_remote:
            kind = "SSH"
        elif stype in ("wayland", "x11", "mir"):
            kind = "Desktop (" + {"wayland": "Wayland", "x11": "X11", "mir": "Mir"}[stype] + ")"
        else:
            kind = "Console"
        rip = kv.get("RemoteHost", "")
        dev = ts_peers.get(rip, "On this computer" if not rip else "")
        start_ts = None
        ts_str = kv.get("Timestamp", "")
        if ts_str:
            rc3, ep = run(["date", "-d", ts_str, "+%s"], timeout=1)
            if rc3 == 0 and ep.strip().isdigit():
                start_ts = float(ep.strip())
        dur = int(now - start_ts) if start_ts else None
        active_sessions.append({
            "user": user, "kind": kind, "source_ip": rip or "local",
            "device_name": dev, "start_ts": start_ts, "end_ts": None,
            "duration_sec": dur, "active": True, "detail": f"Session {sid} · {kv.get('State', 'active')}",
        })

# Parse journalctl for SSH + Desktop login history (last 72h) & failed attempts
login_history = []
failed_24h = 0
cutoff_24h = now - 86400
rc, jout = run(["journalctl", "-u", "ssh", "-u", "sshd", "-u", "systemd-logind", "--since", "72 hours ago", "--no-pager", "-o", "short-unix"], timeout=5)
if rc == 0:
    open_ssh = {}  # pid -> dict
    for line in jout.splitlines():
        m = re.match(r"^(\d+\.\d+)\s+\S+\s+(\S+)\[(\d+)\]:\s+(.*)$", line)
        if not m:
            continue
        ts = float(m.group(1))
        proc = m.group(2)
        pid = m.group(3)
        msg = m.group(4)

        if "Accepted " in msg:
            am = re.search(r"Accepted (\S+) for (\S+) from (\S+) port (\d+)", msg)
            if am:
                method, usr, ip = am.group(1), am.group(2), am.group(3)
                open_ssh[pid] = {
                    "user": usr, "kind": "SSH", "source_ip": ip,
                    "device_name": ts_peers.get(ip, ""), "start_ts": ts,
                    "end_ts": None, "duration_sec": None, "active": True,
                    "detail": f"SSH {method}",
                }
        elif "session closed for user" in msg and pid in open_ssh:
            s = open_ssh.pop(pid)
            s["end_ts"] = ts
            s["duration_sec"] = max(1, int(ts - s["start_ts"]))
            s["active"] = False
            login_history.append(s)
        elif "Failed password" in msg or "Invalid user" in msg or "Connection closed by authenticating user" in msg:
            if ts >= cutoff_24h:
                failed_24h += 1
            fm = re.search(r"for (?:invalid user )?(\S+) from (\S+)", msg)
            usr = fm.group(1) if fm else "unknown"
            ip = fm.group(2) if fm else ""
            login_history.append({
                "user": usr, "kind": "Failed SSH", "source_ip": ip,
                "device_name": ts_peers.get(ip, ""), "start_ts": ts,
                "end_ts": ts, "duration_sec": 0, "active": False,
                "detail": msg[:80],
            })
    # Any still-open SSH sessions
    for s in open_ssh.values():
        s["duration_sec"] = max(1, int(now - s["start_ts"]))
        login_history.append(s)

# Collapse rapid consecutive SSH polls from same IP within 10s? Keep most recent 40 sorted desc
login_history.sort(key=lambda x: x.get("start_ts") or 0, reverse=True)
login_history = login_history[:40]

# 6. GPU processes (Compute + Graphics)
gpu_procs = []
gpu_vram = {}
rc, out = run(["nvidia-smi", "--query-compute-apps=pid,process_name,used_memory", "--format=csv,noheader,nounits"], timeout=3)
if rc == 0:
    for line in out.splitlines():
        parts = [p.strip() for p in line.split(",")]
        if len(parts) >= 3 and parts[0].isdigit():
            pid = int(parts[0])
            gpu_vram[pid] = (os.path.basename(parts[1]), float(parts[2]) if parts[2].replace(".", "", 1).isdigit() else 0.0)

seen_gpu_pids = set()
rc, out = run(["nvidia-smi", "pmon", "-c", "1"], timeout=3)
if rc == 0:
    for line in out.splitlines():
        if line.startswith("#") or not line.strip():
            continue
        parts = line.split()
        if len(parts) >= 10 and parts[1].isdigit():
            pid = int(parts[1])
            seen_gpu_pids.add(pid)
            ptype = "Compute" if "C" in parts[2] else "Graphics"
            sm = float(parts[3]) if parts[3].isdigit() else None
            mem = float(parts[4]) if parts[4].isdigit() else None
            cmd = parts[9]
            vram = gpu_vram.get(pid, (cmd, 0.0))[1]
            gpu_procs.append({
                "pid": pid, "name": cmd, "service": resolve_service("", pid),
                "proc_type": ptype, "vram_mb": vram, "sm_pct": sm, "mem_pct": mem,
            })
for pid, (name, vram) in gpu_vram.items():
    if pid not in seen_gpu_pids:
        gpu_procs.append({
            "pid": pid, "name": name, "service": resolve_service("", pid),
            "proc_type": "Compute", "vram_mb": vram, "sm_pct": None, "mem_pct": None,
        })
gpu_procs.sort(key=lambda x: (x["vram_mb"], x["sm_pct"] or 0), reverse=True)

# 7. CPU processes mapped to services/containers
cpu_procs = []
my_pid = os.getpid()
rc, out = run(["ps", "-eo", "pid,pcpu,pmem,unit:80,comm", "--sort=-pcpu", "--no-headers"], timeout=3)
if rc == 0:
    for line in out.splitlines():
        parts = line.split(None, 4)
        if len(parts) == 5 and parts[0].isdigit():
            pid = int(parts[0])
            comm = parts[4].strip()
            if pid == my_pid or comm == "ps":
                continue
            cpu_procs.append({
                "pid": pid,
                "cpu_pct": float(parts[1]),
                "mem_pct": float(parts[2]),
                "service": resolve_service(parts[3], pid),
                "name": comm,
            })
            if len(cpu_procs) >= 15:
                break

# 8. Docker stats
docker_stats = []
rc, out = run(["docker", "stats", "--no-stream", "--format", "{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}|{{.NetIO}}"], timeout=5)
if rc == 0:
    for line in out.splitlines():
        parts = line.split("|")
        if len(parts) == 4:
            docker_stats.append({"name": parts[0], "cpu_pct": parts[1], "mem_usage": parts[2], "net_io": parts[3]})
    docker_stats.sort(key=lambda x: x["name"])

# 9. Failed systemd units & reboot check
failed_units = []
for extra in ([], ["--user"]):
    rc, out = run(["systemctl"] + extra + ["--failed", "--no-legend", "--plain"], timeout=2)
    if rc == 0:
        for line in out.splitlines():
            u = line.split()[0] if line.split() else ""
            if u:
                failed_units.append(u)

print(json.dumps({
    "monitor": monitor,
    "services": services,
    "active_sessions": active_sessions,
    "login_history": login_history,
    "failed_logins_24h": failed_24h,
    "gpu_procs": gpu_procs,
    "cpu_procs": cpu_procs,
    "docker_stats": docker_stats,
    "failed_units": failed_units,
    "reboot_required": os.path.exists("/var/run/reboot-required"),
    "checked_at": round(now, 1),
}, separators=(",", ":")))
