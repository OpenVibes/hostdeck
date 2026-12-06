import json, os, re, subprocess, time

def run(cmd, timeout=5):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout
    except Exception:
        return 1, ""

# 1. Monitor dump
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

# 2. Tailscale peer map
ts_peers = {}
rc, out = run(["tailscale", "status", "--json"], timeout=3)
if rc == 0 and out.strip():
    try:
        d = json.loads(out)
        for p in d.get("Peer", {}).values():
            hn = p.get("HostName") or p.get("DNSName", "").split(".")[0]
            for ip in p.get("TailscaleIPs", []):
                ts_peers[ip] = hn
    except Exception:
        pass

# 3. /proc/net/snmp
snmp_raw = {}
try:
    lines = open("/proc/net/snmp").read().splitlines()
    for i in range(0, len(lines) - 1, 2):
        hdr = lines[i].split()
        val = lines[i + 1].split()
        if hdr and val and hdr[0] == val[0]:
            sec = hdr[0].rstrip(":")
            snmp_raw[sec] = {hdr[j]: int(val[j]) for j in range(1, min(len(hdr), len(val))) if val[j].lstrip("-").isdigit()}
except Exception:
    pass

ip_s = snmp_raw.get("Ip", {})
tcp_s = snmp_raw.get("Tcp", {})
udp_s = snmp_raw.get("Udp", {})
icmp_s = snmp_raw.get("Icmp", {})
snmp = {
    "ip_in": ip_s.get("InReceives", 0),
    "ip_out": ip_s.get("OutTransmits", ip_s.get("OutRequests", 0)),
    "ip_drop": ip_s.get("InDiscards", 0) + ip_s.get("OutDiscards", 0),
    "ip_err": ip_s.get("InHdrErrors", 0) + ip_s.get("InAddrErrors", 0),
    "tcp_in": tcp_s.get("InSegs", 0),
    "tcp_out": tcp_s.get("OutSegs", 0),
    "tcp_retrans": tcp_s.get("RetransSegs", 0),
    "tcp_curr_estab": tcp_s.get("CurrEstab", 0),
    "tcp_in_err": tcp_s.get("InErrs", 0),
    "tcp_out_rst": tcp_s.get("OutRsts", 0),
    "udp_in": udp_s.get("InDatagrams", 0),
    "udp_out": udp_s.get("OutDatagrams", 0),
    "udp_err": udp_s.get("InErrors", 0) + udp_s.get("RcvbufErrors", 0),
    "icmp_in": icmp_s.get("InMsgs", 0),
    "icmp_out": icmp_s.get("OutMsgs", 0),
}

# 4. Per-interface packet/byte counters from /proc/net/dev
interfaces = []
try:
    for line in open("/proc/net/dev"):
        if ":" not in line:
            continue
        name, rest = line.split(":", 1)
        name = name.strip()
        if name.startswith("veth") or name.startswith("br-"):
            continue
        v = rest.split()
        if len(v) >= 16:
            interfaces.append({
                "name": name,
                "rx_bytes": float(v[0]), "rx_packets": int(v[1]), "rx_errors": int(v[2]), "rx_drops": int(v[3]),
                "tx_bytes": float(v[8]), "tx_packets": int(v[9]), "tx_errors": int(v[10]), "tx_drops": int(v[11]),
            })
except Exception:
    pass
interfaces.sort(key=lambda x: x["rx_bytes"] + x["tx_bytes"], reverse=True)

# 5. Live TCP/UDP connections with TCP info (RTT, bytes, retrans)
connections = []
rc, out = run(["ss", "-tunapiH"], timeout=4)
if rc == 0:
    lines = out.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        if line.startswith("\t") or line.startswith(" "):
            i += 1
            continue
        parts = line.split()
        if len(parts) < 6:
            i += 1
            continue
        proto = parts[0].upper()
        state = parts[1]
        local = parts[4]
        remote = parts[5]
        proc_str = ""
        if len(parts) >= 7:
            pm = re.search(r'"([^"]+)"', " ".join(parts[6:]))
            if pm:
                proc_str = pm.group(1)

        def split_addr(a):
            a = a.split("%")[0]
            if a.startswith("["):
                m = re.match(r"^\[([^\]]+)\]:(.*)$", a)
                if m:
                    return m.group(1), m.group(2)
            if ":" in a:
                host, port = a.rsplit(":", 1)
                return host, port
            return a, ""

        lhost, lport = split_addr(local)
        rhost, rport = split_addr(remote)
        peer = ts_peers.get(rhost, "")

        rtt = None
        bsent = None
        brecv = None
        retrans = None
        if i + 1 < len(lines) and (lines[i + 1].startswith("\t") or lines[i + 1].startswith(" ")):
            info = lines[i + 1]
            rm = re.search(r"rtt:([0-9.]+)/", info)
            if rm:
                rtt = round(float(rm.group(1)), 1)
            sm = re.search(r"bytes_sent:(\d+)", info)
            if sm:
                bsent = float(sm.group(1))
            rvm = re.search(r"bytes_received:(\d+)", info)
            if rvm:
                brecv = float(rvm.group(1))
            rtm = re.search(r"retrans:\d+/(\d+)", info)
            if rtm:
                retrans = int(rtm.group(1))
            i += 2
        else:
            i += 1

        connections.append({
            "proto": proto, "state": state,
            "local_addr": lhost, "local_port": lport,
            "remote_addr": rhost, "remote_port": rport,
            "peer_name": peer, "process": proc_str,
            "rtt_ms": rtt, "bytes_sent": bsent, "bytes_recv": brecv, "retrans": retrans,
        })

# Prioritize ESTAB first, then LISTEN, then others
order = {"ESTAB": 0, "SYN-SENT": 1, "SYN-RECV": 1, "LISTEN": 2, "UNCONN": 3}
connections.sort(key=lambda c: (order.get(c["state"], 4), -(c["bytes_recv"] or 0) - (c["bytes_sent"] or 0)))

# 6. Check if tcpdump can capture without sudo
tcpdump_ok = (os.geteuid() == 0)
if not tcpdump_ok:
    rc, cap = run(["getcap", "/usr/bin/tcpdump"], timeout=2)
    if rc == 0 and "cap_net_raw" in cap:
        tcpdump_ok = True

print(json.dumps({
    "monitor": monitor,
    "snmp": snmp,
    "interfaces": interfaces,
    "connections": connections[:150],
    "tcpdump_available": tcpdump_ok,
    "captured_at": round(time.time(), 1),
}, separators=(",", ":")))
