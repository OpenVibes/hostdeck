#!/usr/bin/env python3
"""
Optional background monitor for Hostdeck Linux hosts (no sudo required).
Tracks 24h rolling:
  - CPU & GPU temperatures, continuous >=90C streaks, episodes & top culprit service
  - Network RX/TX GB transferred, live & peak speeds with exact timestamps (primary + tailscale0)
  - Wi-Fi signal, network name, and internet reachability, with every outage (start, end, cause)
  - Battery percentage, charging state and power draw
  - 1-minute rolling history buckets for 24h charts

State is persisted atomically to ~/.local/share/hostdeck-monitor/state.json.
Run with --dump to print a compact JSON summary for the Hostdeck Health tab.
"""

import argparse
import glob
import json
import os
import signal
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

STATE_DIR = Path.home() / ".local" / "share" / "hostdeck-monitor"
STATE_FILE = STATE_DIR / "state.json"
SAMPLE_INTERVAL = 2.0
SAVE_INTERVAL = 6.0
WINDOW_SEC = 86400  # 24 hours
TEMP_THRESHOLD = 90.0
INET_CHECK_INTERVAL = 15.0      # seconds between internet reachability checks
INET_FAILS_FOR_OUTAGE = 2       # consecutive failed checks before an outage is recorded
INET_TARGETS = (("1.1.1.1", 443), ("8.8.8.8", 53), ("9.9.9.9", 443))
SSID_REFRESH = 30.0             # seconds between `iw` calls for the network name

_running = True


def _handle_stop(signum, frame):
    global _running
    _running = False


def get_default_iface() -> str:
    try:
        with open("/proc/net/route", "r") as f:
            next(f)
            for line in f:
                parts = line.split()
                if len(parts) >= 2 and parts[1] == "00000000":
                    return parts[0]
    except Exception:
        pass
    return "wlp0s20f3"


def read_net_dev() -> dict:
    """Returns {iface: (rx_bytes, rx_pkts, rx_errs, rx_drop, tx_bytes, tx_pkts, tx_errs, tx_drop)}."""
    out = {}
    try:
        with open("/proc/net/dev", "r") as f:
            for line in f:
                if ":" not in line:
                    continue
                iface, rest = line.split(":", 1)
                iface = iface.strip()
                vals = rest.split()
                if len(vals) >= 16:
                    out[iface] = (
                        int(vals[0]), int(vals[1]), int(vals[2]), int(vals[3]),
                        int(vals[8]), int(vals[9]), int(vals[10]), int(vals[11]),
                    )
    except Exception:
        pass
    return out


def read_cpu_temp():
    try:
        for hw in glob.glob("/sys/class/hwmon/hwmon*"):
            name_p = os.path.join(hw, "name")
            if os.path.exists(name_p):
                with open(name_p, "r") as f:
                    if f.read().strip() == "coretemp":
                        t_p = os.path.join(hw, "temp1_input")
                        if os.path.exists(t_p):
                            with open(t_p, "r") as tf:
                                return int(tf.read().strip()) / 1000.0
    except Exception:
        pass
    return None


def read_gpu_temp():
    try:
        r = subprocess.run(
            ["nvidia-smi", "--query-gpu=temperature.gpu", "--format=csv,noheader,nounits"],
            capture_output=True, text=True, timeout=3,
        )
        if r.returncode == 0:
            line = r.stdout.strip().splitlines()[0].strip()
            return float(line)
    except Exception:
        pass
    return None


def add_temp(bucket: dict, name: str, temp):
    """Adds one reading to a minute bucket: `<name>_t` keeps the hottest, sum and n give the average."""
    peak = f"{name}_t"
    bucket.setdefault(peak, None)
    if temp is None:
        return
    bucket[peak] = round(temp, 1) if bucket[peak] is None else max(bucket[peak], round(temp, 1))
    bucket[f"{name}_sum"] = round(bucket.get(f"{name}_sum", 0.0) + temp, 1)
    bucket[f"{name}_n"] = bucket.get(f"{name}_n", 0) + 1


def avg_temp(chunk: list, name: str):
    """Average over several minute buckets, or None if they were saved before averages existed."""
    n = sum(b.get(f"{name}_n", 0) for b in chunk)
    return round(sum(b.get(f"{name}_sum", 0.0) for b in chunk) / n, 1) if n else None


def top_cpu_service() -> str:
    try:
        r = subprocess.run(
            ["ps", "-eo", "pcpu,comm,unit", "--sort=-pcpu", "--no-headers"],
            capture_output=True, text=True, timeout=2,
        )
        if r.returncode == 0:
            for line in r.stdout.splitlines():
                parts = line.split()
                # `ps` lists itself, and a process that has only just started reads as
                # several hundred percent, so it would nearly always look like the culprit.
                if len(parts) >= 2 and parts[1] != "ps":
                    return f"{parts[1]} ({parts[0]}%)"
    except Exception:
        pass
    return ""


def top_gpu_service() -> str:
    try:
        r = subprocess.run(
            ["nvidia-smi", "--query-compute-apps=process_name,used_memory", "--format=csv,noheader,nounits"],
            capture_output=True, text=True, timeout=2,
        )
        if r.returncode == 0 and r.stdout.strip():
            line = r.stdout.strip().splitlines()[0]
            parts = [p.strip() for p in line.split(",")]
            if len(parts) >= 2:
                name = os.path.basename(parts[0])
                return f"{name} ({parts[1]} MB)"
    except Exception:
        pass
    return ""


def wifi_iface() -> str:
    """First wireless interface listed in /proc/net/wireless (or one under /sys with a wireless dir)."""
    try:
        with open("/proc/net/wireless", "r") as f:
            for line in f.readlines()[2:]:
                if ":" in line:
                    return line.split(":", 1)[0].strip()
    except Exception:
        pass
    for p in glob.glob("/sys/class/net/*/wireless"):
        return p.split("/")[4]
    return ""


def read_wifi_signal(iface: str):
    """Signal level in dBm from /proc/net/wireless, or None when not associated."""
    try:
        with open("/proc/net/wireless", "r") as f:
            for line in f.readlines()[2:]:
                if line.split(":", 1)[0].strip() == iface:
                    level = float(line.split(":", 1)[1].split()[2].rstrip("."))
                    if level > 0:  # some drivers report 0-255 instead of dBm
                        level -= 256
                    return level if -120 < level < 0 else None
    except Exception:
        pass
    return None


def read_link_up(iface: str) -> bool:
    try:
        with open(f"/sys/class/net/{iface}/operstate", "r") as f:
            return f.read().strip() == "up"
    except Exception:
        return False


def read_ssid(iface: str) -> str:
    try:
        r = subprocess.run(["iw", "dev", iface, "link"], capture_output=True, text=True, timeout=2)
        for line in r.stdout.splitlines():
            line = line.strip()
            if line.startswith("SSID:"):
                return line[5:].strip()
    except Exception:
        pass
    return ""


def _read(path: str):
    try:
        with open(path, "r") as f:
            return f.read().strip()
    except Exception:
        return None


def read_battery():
    """{percent, status, ac, charging, power_w, health_pct, cycles} or None when there is no battery."""
    bats = sorted(glob.glob("/sys/class/power_supply/BAT*"))
    if not bats:
        return None
    b = bats[0]
    try:
        percent = int(_read(f"{b}/capacity"))
    except Exception:
        return None
    status = _read(f"{b}/status") or "Unknown"

    ac = None
    for ps in glob.glob("/sys/class/power_supply/*"):
        if _read(f"{ps}/type") == "Mains":
            ac = (_read(f"{ps}/online") == "1") or bool(ac)

    power_w = None
    p_now = _read(f"{b}/power_now")
    if p_now and p_now.lstrip("-").isdigit():
        power_w = abs(int(p_now)) / 1e6
    else:
        i_now, v_now = _read(f"{b}/current_now"), _read(f"{b}/voltage_now")
        if i_now and v_now and i_now.lstrip("-").isdigit() and v_now.isdigit():
            power_w = abs(int(i_now)) * int(v_now) / 1e12

    health = None
    for full, design in (("energy_full", "energy_full_design"), ("charge_full", "charge_full_design")):
        f, d = _read(f"{b}/{full}"), _read(f"{b}/{design}")
        if f and d and f.isdigit() and d.isdigit() and int(d) > 0:
            health = round(100.0 * int(f) / int(d), 1)
            break

    cycles = _read(f"{b}/cycle_count")
    return {
        "percent": percent,
        "status": status,
        "ac": ac if ac is not None else status in ("Charging", "Full", "Not charging"),
        "charging": status == "Charging",
        "power_w": round(power_w, 2) if power_w is not None else None,
        "health_pct": health,
        "cycles": int(cycles) if cycles and cycles.isdigit() else None,
    }


def internet_reachable() -> bool:
    """True if a TCP connection to any well-known anycast address succeeds (no data is sent)."""
    for host, port in INET_TARGETS:
        try:
            with socket.create_connection((host, port), timeout=3):
                return True
        except OSError:
            continue
    return False


def empty_wifi():
    return {
        "iface": "",
        "ssid": "",
        "signal_dbm": None,
        "link_up": False,
        "internet_up": None,
        "last_check_ts": None,
        "last_ok_ts": None,
        "fail_streak": 0,
        "first_fail_ts": None,
        "fail_saw_link_down": False,
        "active_outage": None,   # {start_ts, kind, ssid}
        "outages": [],           # [{start_ts, end_ts, duration_sec, kind, ssid}]
    }


class Connectivity(threading.Thread):
    """Checks internet reachability every INET_CHECK_INTERVAL seconds off the sampling loop,
    and records outages into state["wifi"] (guarded by the shared lock)."""

    def __init__(self, state: dict, lock: threading.Lock):
        super().__init__(daemon=True)
        self.state, self.lock = state, lock
        self.checks = []  # (ts, ok) since the sampling loop last drained them

    def run(self):
        last = 0.0
        while _running:
            now = time.time()
            wait = INET_CHECK_INTERVAL - (now - last)
            if wait > 0:
                time.sleep(min(wait, 1.0))
                continue
            iface = wifi_iface()
            link = read_link_up(iface) if iface else True
            ok = internet_reachable()
            now = time.time()
            # A long gap means the host was asleep; don't stretch an outage across it.
            slept = last > 0 and now - last > INET_CHECK_INTERVAL * 4
            last = now
            with self.lock:
                self._record(now, ok, link, slept)
                self.checks.append((now, ok))

    def _record(self, now: float, ok: bool, link: bool, slept: bool):
        w = self.state.setdefault("wifi", empty_wifi())
        prev_check = w.get("last_check_ts")
        w["last_check_ts"] = round(now)
        if slept and w.get("active_outage"):
            self._close(w, prev_check or now)
        if slept:
            w["fail_streak"], w["first_fail_ts"], w["fail_saw_link_down"] = 0, None, False

        if ok:
            w["internet_up"] = True
            w["last_ok_ts"] = round(now)
            if w.get("active_outage"):
                self._close(w, now)
            w["fail_streak"], w["first_fail_ts"], w["fail_saw_link_down"] = 0, None, False
            return

        w["fail_streak"] = w.get("fail_streak", 0) + 1
        if w["fail_streak"] == 1:
            w["first_fail_ts"] = round(now)
        if not link:
            w["fail_saw_link_down"] = True
        if w["fail_streak"] >= INET_FAILS_FOR_OUTAGE:
            w["internet_up"] = False
            if not w.get("active_outage"):
                w["active_outage"] = {
                    "start_ts": w.get("first_fail_ts") or round(now),
                    "kind": "wifi" if w.get("fail_saw_link_down") else "internet",
                    "ssid": w.get("ssid", ""),
                }
            elif not link:
                w["active_outage"]["kind"] = "wifi"

    @staticmethod
    def _close(w: dict, end: float):
        a = w["active_outage"]
        w["outages"].append({
            "start_ts": a["start_ts"],
            "end_ts": round(end),
            "duration_sec": max(1, int(round(end) - a["start_ts"])),
            "kind": a.get("kind", "internet"),
            "ssid": a.get("ssid", ""),
        })
        w["active_outage"] = None

    def drain(self):
        with self.lock:
            out, self.checks = self.checks, []
        return out


def empty_thermal():
    return {
        "current_temp": None,
        "peak_24h": None,
        "peak_24h_ts": None,
        "active_episode": None,  # {start_ts, last_ts, peak_temp, culprit}
        "episodes": [],          # [{start_ts, end_ts, duration_sec, peak_temp, culprit}]
    }


def empty_iface():
    return {
        "rx_bps": 0.0,
        "tx_bps": 0.0,
        "rx_pps": 0.0,
        "tx_pps": 0.0,
        "boot_rx_bytes": 0,
        "boot_tx_bytes": 0,
        "peaks": [],             # [{ts, rx_bps, tx_bps}] minute-level peaks for accurate 24h peak expiry
        "peak_rx_bps": 0.0,
        "peak_rx_ts": None,
        "peak_tx_bps": 0.0,
        "peak_tx_ts": None,
    }


def default_state():
    return {
        "version": 1,
        "started_at": time.time(),
        "updated_at": time.time(),
        "primary_iface": get_default_iface(),
        "thermal": {
            "cpu": empty_thermal(),
            "gpu": empty_thermal(),
        },
        "net": {},
        "wifi": empty_wifi(),
        "battery": None,
        # [{ts, rx_b, tx_b, ts_rx_b, ts_tx_b, rx_peak, tx_peak, cpu_t, gpu_t,
        #   sig_sum, sig_n, sig_min, ssid, link_down, inet_ok, inet_fail, bat, ac, chg, bat_w_sum, bat_w_n}]
        "buckets": [],
    }


def load_state() -> dict:
    if STATE_FILE.exists():
        try:
            with open(STATE_FILE, "r") as f:
                data = json.load(f)
            if isinstance(data, dict) and data.get("version") == 1:
                w = data.setdefault("wifi", empty_wifi())
                for k, v in empty_wifi().items():
                    w.setdefault(k, v)
                data.setdefault("battery", None)
                return data
        except Exception:
            pass
    return default_state()


def save_state(state: dict):
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    tmp = STATE_FILE.with_suffix(".tmp")
    with open(tmp, "w") as f:
        json.dump(state, f, separators=(",", ":"))
    os.replace(tmp, STATE_FILE)


def update_thermal(entry: dict, temp, now: float, is_gpu: bool):
    entry["current_temp"] = round(temp, 1) if temp is not None else None
    cutoff = now - WINDOW_SEC

    # Prune old episodes
    entry["episodes"] = [e for e in entry.get("episodes", []) if e.get("end_ts", 0) >= cutoff]

    if temp is None:
        return

    # Track 24h peak
    if entry.get("peak_24h") is None or temp >= entry["peak_24h"] or (entry.get("peak_24h_ts") or 0) < cutoff:
        entry["peak_24h"] = round(temp, 1)
        entry["peak_24h_ts"] = round(now)

    active = entry.get("active_episode")
    if temp >= TEMP_THRESHOLD:
        if active is None:
            culprit = top_gpu_service() if is_gpu else top_cpu_service()
            entry["active_episode"] = {
                "start_ts": round(now),
                "last_ts": round(now),
                "peak_temp": round(temp, 1),
                "culprit": culprit,
            }
        else:
            active["last_ts"] = round(now)
            if temp > active.get("peak_temp", 0):
                active["peak_temp"] = round(temp, 1)
            if not active.get("culprit"):
                active["culprit"] = top_gpu_service() if is_gpu else top_cpu_service()
    else:
        if active is not None:
            # Close episode if below threshold for >= 4s (avoids 1-sample flicker splitting a continuous streak)
            if now - active.get("last_ts", now) >= 4.0:
                dur = max(1, int(active["last_ts"] - active["start_ts"]))
                entry["episodes"].append({
                    "start_ts": active["start_ts"],
                    "end_ts": active["last_ts"],
                    "duration_sec": dur,
                    "peak_temp": active["peak_temp"],
                    "culprit": active.get("culprit", ""),
                })
                entry["active_episode"] = None


def summarize_thermal(entry: dict, now: float, buckets: list, key: str) -> dict:
    cutoff = now - WINDOW_SEC
    episodes = [e for e in entry.get("episodes", []) if e.get("end_ts", 0) >= cutoff]
    active = entry.get("active_episode")

    current_streak = 0
    all_eps = list(episodes)
    if active is not None:
        current_streak = max(1, int(now - active["start_ts"]))
        all_eps.append({
            "start_ts": active["start_ts"],
            "end_ts": round(now),
            "duration_sec": current_streak,
            "peak_temp": active["peak_temp"],
            "culprit": active.get("culprit", ""),
            "active": True,
        })

    total_sec = sum(e.get("duration_sec", 0) for e in all_eps)
    longest = max(all_eps, key=lambda e: e.get("duration_sec", 0)) if all_eps else None

    # Recompute 24h peak from buckets if stored peak expired
    peak_24h = entry.get("peak_24h")
    peak_24h_ts = entry.get("peak_24h_ts")
    if peak_24h is None or (peak_24h_ts or 0) < cutoff:
        peak_24h = entry.get("current_temp")
        peak_24h_ts = round(now) if peak_24h is not None else None
        for b in buckets:
            t = b.get(key)
            if t is not None and (peak_24h is None or t > peak_24h):
                peak_24h = t
                peak_24h_ts = b["ts"]

    return {
        "current_temp": entry.get("current_temp"),
        "peak_24h": peak_24h,
        "peak_24h_ts": peak_24h_ts,
        "current_streak_sec": current_streak,
        "max_streak_24h_sec": longest["duration_sec"] if longest else 0,
        "max_streak_start": longest["start_ts"] if longest else None,
        "max_streak_end": longest["end_ts"] if longest else None,
        "total_over90_24h_sec": total_sec,
        "episodes_count": len(all_eps),
        "episodes": all_eps[-12:],
    }


def dump_summary():
    state = load_state()
    now = time.time()
    cutoff = now - WINDOW_SEC
    buckets = [b for b in state.get("buckets", []) if b.get("ts", 0) >= cutoff]
    primary = state.get("primary_iface") or get_default_iface()

    # Aggregate 24h totals from buckets
    rx_24h = sum(b.get("rx_b", 0) for b in buckets)
    tx_24h = sum(b.get("tx_b", 0) for b in buckets)
    ts_rx_24h = sum(b.get("ts_rx_b", 0) for b in buckets)
    ts_tx_24h = sum(b.get("ts_tx_b", 0) for b in buckets)

    def net_summary(iface: str, rx_total: int, tx_total: int):
        nd = state.get("net", {}).get(iface, empty_iface())
        peaks = [p for p in nd.get("peaks", []) if p.get("ts", 0) >= cutoff]
        best_rx = max(peaks, key=lambda p: p.get("rx_bps", 0)) if peaks else None
        best_tx = max(peaks, key=lambda p: p.get("tx_bps", 0)) if peaks else None
        return {
            "iface": iface,
            "rx_bps": round(nd.get("rx_bps", 0.0), 1),
            "tx_bps": round(nd.get("tx_bps", 0.0), 1),
            "rx_pps": round(nd.get("rx_pps", 0.0), 1),
            "tx_pps": round(nd.get("tx_pps", 0.0), 1),
            "rx_24h_bytes": rx_total,
            "tx_24h_bytes": tx_total,
            "boot_rx_bytes": nd.get("boot_rx_bytes", 0),
            "boot_tx_bytes": nd.get("boot_tx_bytes", 0),
            "peak_rx_bps": round(best_rx["rx_bps"], 1) if best_rx else round(nd.get("peak_rx_bps", 0.0), 1),
            "peak_rx_ts": (best_rx.get("rx_ts") or best_rx["ts"]) if best_rx else nd.get("peak_rx_ts"),
            "peak_tx_bps": round(best_tx["tx_bps"], 1) if best_tx else round(nd.get("peak_tx_bps", 0.0), 1),
            "peak_tx_ts": (best_tx.get("tx_ts") or best_tx["ts"]) if best_tx else nd.get("peak_tx_ts"),
        }

    # Downsample buckets to at most 120 points for fast SwiftUI charting
    step = max(1, len(buckets) // 120)
    history = []
    for i in range(0, len(buckets), step):
        chunk = buckets[i:i + step]
        if not chunk:
            continue
        cpu_vals = [c["cpu_t"] for c in chunk if c.get("cpu_t") is not None]
        gpu_vals = [c["gpu_t"] for c in chunk if c.get("gpu_t") is not None]
        sig_n = sum(c.get("sig_n", 0) for c in chunk)
        sig_mins = [c["sig_min"] for c in chunk if c.get("sig_min") is not None]
        bat_vals = [c["bat"] for c in chunk if c.get("bat") is not None]
        bat_w_n = sum(c.get("bat_w_n", 0) for c in chunk)
        has_bat = bool(bat_vals)
        has_inet = any("inet_ok" in c for c in chunk)
        history.append({
            "ts": chunk[-1]["ts"],
            "ts_start": chunk[0]["ts"],
            "rx_bps": round(max(c.get("rx_peak", 0.0) for c in chunk), 1),
            "tx_bps": round(max(c.get("tx_peak", 0.0) for c in chunk), 1),
            "rx_b": sum(c.get("rx_b", 0) for c in chunk),
            "tx_b": sum(c.get("tx_b", 0) for c in chunk),
            "cpu_t": round(max(cpu_vals), 1) if cpu_vals else None,
            "gpu_t": round(max(gpu_vals), 1) if gpu_vals else None,
            "cpu_avg": avg_temp(chunk, "cpu"),
            "gpu_avg": avg_temp(chunk, "gpu"),
            "wifi_dbm": round(sum(c.get("sig_sum", 0.0) for c in chunk) / sig_n, 1) if sig_n else None,
            "wifi_min_dbm": min(sig_mins) if sig_mins else None,
            "inet_ok": sum(c.get("inet_ok", 0) for c in chunk) if has_inet else None,
            "inet_fail": sum(c.get("inet_fail", 0) for c in chunk) if has_inet else None,
            "link_down": any(c.get("link_down") for c in chunk) if has_inet else None,
            "bat": bat_vals[-1] if has_bat else None,
            "ac": any(c.get("ac") for c in chunk) if has_bat else None,
            "chg": any(c.get("chg") for c in chunk) if has_bat else None,
            "bat_w": round(sum(c.get("bat_w_sum", 0.0) for c in chunk) / bat_w_n, 2) if bat_w_n else None,
        })

    # Wi-Fi / internet: outages in the window, including one still going on
    w = state.get("wifi") or empty_wifi()
    outages = [o for o in w.get("outages", []) if o.get("end_ts", 0) >= cutoff]
    active = w.get("active_outage")
    if active:
        outages.append({
            "start_ts": active["start_ts"],
            "end_ts": round(now),
            "duration_sec": max(1, int(now - active["start_ts"])),
            "kind": active.get("kind", "internet"),
            "ssid": active.get("ssid", ""),
            "active": True,
        })
    for o in outages:  # clip to the window so totals are "within the last 24h"
        if o["start_ts"] < cutoff:
            o["start_ts"] = round(cutoff)
            o["duration_sec"] = max(1, int(o["end_ts"] - o["start_ts"]))
    longest_out = max(outages, key=lambda o: o["duration_sec"]) if outages else None
    checks_ok = sum(b.get("inet_ok", 0) for b in buckets)
    checks_fail = sum(b.get("inet_fail", 0) for b in buckets)
    sig_mins_24h = [b["sig_min"] for b in buckets if b.get("sig_min") is not None]
    first_wifi = next((b["ts"] for b in buckets if "inet_ok" in b or b.get("sig_n")), None)
    wifi_out = {
        "iface": w.get("iface", ""),
        "ssid": w.get("ssid", ""),
        "signal_dbm": w.get("signal_dbm"),
        "link_up": bool(w.get("link_up")),
        "internet_up": w.get("internet_up"),
        "last_check_ts": w.get("last_check_ts"),
        "last_ok_ts": w.get("last_ok_ts"),
        "recording_since": first_wifi,
        "worst_signal_24h": min(sig_mins_24h) if sig_mins_24h else None,
        "checks_ok_24h": checks_ok,
        "checks_fail_24h": checks_fail,
        "outage_count_24h": len(outages),
        "downtime_24h_sec": sum(o["duration_sec"] for o in outages),
        "longest_outage_sec": longest_out["duration_sec"] if longest_out else 0,
        "outages": sorted(outages, key=lambda o: o["start_ts"], reverse=True)[:30],
    }

    # Battery: live reading plus 24h range from the buckets
    bat_out = None
    live = read_battery() or state.get("battery")
    if live:
        bat_b = [b for b in buckets if b.get("bat") is not None]
        on_batt_sec = sum(60 for b in bat_b if not b.get("ac"))
        lo = min(bat_b, key=lambda b: b["bat"]) if bat_b else None
        bat_out = dict(live)
        bat_out.update({
            "recording_since": bat_b[0]["ts"] if bat_b else None,
            "min_24h": lo["bat"] if lo else None,
            "min_24h_ts": lo["ts"] if lo else None,
            "max_24h": max(b["bat"] for b in bat_b) if bat_b else None,
            "on_battery_24h_sec": on_batt_sec,
        })

    out = {
        "daemon_running": (now - state.get("updated_at", 0)) < 20,
        "started_at": state.get("started_at"),
        "updated_at": state.get("updated_at"),
        "primary_iface": primary,
        "thermal": {
            "cpu": summarize_thermal(state.get("thermal", {}).get("cpu", empty_thermal()), now, buckets, "cpu_t"),
            "gpu": summarize_thermal(state.get("thermal", {}).get("gpu", empty_thermal()), now, buckets, "gpu_t"),
        },
        "net": {
            "primary": net_summary(primary, rx_24h, tx_24h),
            "tailscale": net_summary("tailscale0", ts_rx_24h, ts_tx_24h),
        },
        "history": history,
        "wifi": wifi_out,
        "battery": bat_out,
    }
    print(json.dumps(out, separators=(",", ":")))


def run_daemon():
    signal.signal(signal.SIGTERM, _handle_stop)
    signal.signal(signal.SIGINT, _handle_stop)

    state = load_state()
    prev_net = read_net_dev()
    prev_ts = time.time()
    last_save = prev_ts
    last_ssid = 0.0
    ssid = state["wifi"].get("ssid", "")
    lock = threading.Lock()
    conn = Connectivity(state, lock)
    conn.start()

    while _running:
        time.sleep(SAMPLE_INTERVAL)
        if not _running:
            break

        now = time.time()
        dt = max(0.5, now - prev_ts)
        prev_ts = now

        primary = get_default_iface()
        state["primary_iface"] = primary
        state["updated_at"] = round(now, 1)

        # 1. Temperatures
        cpu_t = read_cpu_temp()
        gpu_t = read_gpu_temp()
        update_thermal(state["thermal"]["cpu"], cpu_t, now, is_gpu=False)
        update_thermal(state["thermal"]["gpu"], gpu_t, now, is_gpu=True)

        # 2. Network
        cur_net = read_net_dev()
        minute_ts = int(now // 60) * 60
        cutoff = now - WINDOW_SEC

        deltas = {}
        for iface in (primary, "tailscale0"):
            if iface not in cur_net:
                continue
            nd = state["net"].setdefault(iface, empty_iface())
            c = cur_net[iface]
            nd["boot_rx_bytes"] = c[0]
            nd["boot_tx_bytes"] = c[4]
            if iface in prev_net:
                p = prev_net[iface]
                drx = max(0, c[0] - p[0])
                dtx = max(0, c[4] - p[4])
                drx_p = max(0, c[1] - p[1])
                dtx_p = max(0, c[5] - p[5])
                rx_bps = drx / dt
                tx_bps = dtx / dt
                nd["rx_bps"] = rx_bps
                nd["tx_bps"] = tx_bps
                nd["rx_pps"] = drx_p / dt
                nd["tx_pps"] = dtx_p / dt
                deltas[iface] = (drx, dtx, rx_bps, tx_bps)

                # Update minute-level peaks list (so 24h peaks expire cleanly)
                peaks = [pk for pk in nd.get("peaks", []) if pk.get("ts", 0) >= cutoff]
                if peaks and peaks[-1]["ts"] == minute_ts:
                    if rx_bps > peaks[-1]["rx_bps"]:
                        peaks[-1]["rx_bps"] = round(rx_bps, 1)
                        peaks[-1]["rx_ts"] = round(now)
                    if tx_bps > peaks[-1]["tx_bps"]:
                        peaks[-1]["tx_bps"] = round(tx_bps, 1)
                        peaks[-1]["tx_ts"] = round(now)
                else:
                    peaks.append({
                        "ts": minute_ts,
                        "rx_bps": round(rx_bps, 1),
                        "rx_ts": round(now),
                        "tx_bps": round(tx_bps, 1),
                        "tx_ts": round(now),
                    })
                nd["peaks"] = peaks

                # Keep quick scalar peak fields updated too
                if rx_bps >= nd.get("peak_rx_bps", 0) or (nd.get("peak_rx_ts") or 0) < cutoff:
                    nd["peak_rx_bps"] = round(rx_bps, 1)
                    nd["peak_rx_ts"] = round(now)
                if tx_bps >= nd.get("peak_tx_bps", 0) or (nd.get("peak_tx_ts") or 0) < cutoff:
                    nd["peak_tx_bps"] = round(tx_bps, 1)
                    nd["peak_tx_ts"] = round(now)
        prev_net = cur_net

        # 3. Minute bucket
        buckets = [b for b in state.get("buckets", []) if b.get("ts", 0) >= cutoff]
        p_drx, p_dtx, p_rx_bps, p_tx_bps = deltas.get(primary, (0, 0, 0.0, 0.0))
        t_drx, t_dtx, _, _ = deltas.get("tailscale0", (0, 0, 0.0, 0.0))

        if buckets and buckets[-1]["ts"] == minute_ts:
            b = buckets[-1]
            b["rx_b"] += p_drx
            b["tx_b"] += p_dtx
            b["ts_rx_b"] += t_drx
            b["ts_tx_b"] += t_dtx
            b["rx_peak"] = max(b["rx_peak"], round(p_rx_bps, 1))
            b["tx_peak"] = max(b["tx_peak"], round(p_tx_bps, 1))
        else:
            buckets.append({
                "ts": minute_ts,
                "rx_b": p_drx,
                "tx_b": p_dtx,
                "ts_rx_b": t_drx,
                "ts_tx_b": t_dtx,
                "rx_peak": round(p_rx_bps, 1),
                "tx_peak": round(p_tx_bps, 1),
            })
        b = buckets[-1]
        add_temp(b, "cpu", cpu_t)
        add_temp(b, "gpu", gpu_t)

        # 4. Wi-Fi signal, link and network name
        w_iface = wifi_iface()
        sig = read_wifi_signal(w_iface) if w_iface else None
        link = read_link_up(w_iface) if w_iface else False
        if w_iface and (now - last_ssid >= SSID_REFRESH or not link):
            ssid = read_ssid(w_iface) if link else ""
            last_ssid = now
        if sig is not None:
            b["sig_sum"] = round(b.get("sig_sum", 0.0) + sig, 1)
            b["sig_n"] = b.get("sig_n", 0) + 1
            b["sig_min"] = min(b.get("sig_min", sig), sig)
        if ssid:
            b["ssid"] = ssid
        if w_iface and not link:
            b["link_down"] = True

        # 5. Internet checks finished since the last sample (from the Connectivity thread)
        checks = conn.drain()
        b.setdefault("inet_ok", 0)
        b.setdefault("inet_fail", 0)
        for _, ok in checks:
            b["inet_ok" if ok else "inet_fail"] += 1

        # 6. Battery
        bat = read_battery()
        if bat:
            b["bat"] = bat["percent"]
            b["ac"] = bool(b.get("ac")) or bool(bat["ac"])
            b["chg"] = bool(b.get("chg")) or bat["charging"]
            if bat["power_w"] is not None:
                b["bat_w_sum"] = round(b.get("bat_w_sum", 0.0) + bat["power_w"], 2)
                b["bat_w_n"] = b.get("bat_w_n", 0) + 1

        with lock:
            state["buckets"] = buckets
            w = state["wifi"]
            w.update({"iface": w_iface, "ssid": ssid, "signal_dbm": sig, "link_up": link})
            w["outages"] = [o for o in w.get("outages", []) if o.get("end_ts", 0) >= cutoff]
            state["battery"] = bat

            if now - last_save >= SAVE_INTERVAL:
                save_state(state)
                last_save = now

    with lock:
        save_state(state)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dump", action="store_true", help="Print JSON summary and exit")
    args = ap.parse_args()
    if args.dump:
        dump_summary()
    else:
        run_daemon()


if __name__ == "__main__":
    main()
