#!/usr/bin/env python3
"""
Optional background monitor for Hostdeck Linux hosts (no sudo required).
Tracks 24h rolling:
  - CPU & GPU temperatures, continuous >=90C streaks, episodes & top culprit service
  - Network RX/TX GB transferred, live & peak speeds with exact timestamps (primary + tailscale0)
  - 1-minute rolling history buckets for 24h charts

State is persisted atomically to ~/.local/share/hostdeck-monitor/state.json.
Run with --dump to print a compact JSON summary for the Hostdeck Health tab.
"""

import argparse
import glob
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

STATE_DIR = Path.home() / ".local" / "share" / "hostdeck-monitor"
STATE_FILE = STATE_DIR / "state.json"
SAMPLE_INTERVAL = 2.0
SAVE_INTERVAL = 6.0
WINDOW_SEC = 86400  # 24 hours
TEMP_THRESHOLD = 90.0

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


def top_cpu_service() -> str:
    try:
        r = subprocess.run(
            ["ps", "-eo", "pcpu,comm,unit", "--sort=-pcpu", "--no-headers"],
            capture_output=True, text=True, timeout=2,
        )
        if r.returncode == 0:
            for line in r.stdout.splitlines():
                parts = line.split()
                if len(parts) >= 2:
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
        "buckets": [],  # [{ts, rx_b, tx_b, ts_rx_b, ts_tx_b, rx_peak, tx_peak, cpu_t, gpu_t}]
    }


def load_state() -> dict:
    if STATE_FILE.exists():
        try:
            with open(STATE_FILE, "r") as f:
                data = json.load(f)
            if isinstance(data, dict) and data.get("version") == 1:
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
        history.append({
            "ts": chunk[-1]["ts"],
            "rx_bps": round(max(c.get("rx_peak", 0.0) for c in chunk), 1),
            "tx_bps": round(max(c.get("tx_peak", 0.0) for c in chunk), 1),
            "rx_b": sum(c.get("rx_b", 0) for c in chunk),
            "tx_b": sum(c.get("tx_b", 0) for c in chunk),
            "cpu_t": round(max(cpu_vals), 1) if cpu_vals else None,
            "gpu_t": round(max(gpu_vals), 1) if gpu_vals else None,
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
    }
    print(json.dumps(out, separators=(",", ":")))


def run_daemon():
    signal.signal(signal.SIGTERM, _handle_stop)
    signal.signal(signal.SIGINT, _handle_stop)

    state = load_state()
    prev_net = read_net_dev()
    prev_ts = time.time()
    last_save = prev_ts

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
            if cpu_t is not None:
                b["cpu_t"] = max(b["cpu_t"], round(cpu_t, 1)) if b.get("cpu_t") is not None else round(cpu_t, 1)
            if gpu_t is not None:
                b["gpu_t"] = max(b["gpu_t"], round(gpu_t, 1)) if b.get("gpu_t") is not None else round(gpu_t, 1)
        else:
            buckets.append({
                "ts": minute_ts,
                "rx_b": p_drx,
                "tx_b": p_dtx,
                "ts_rx_b": t_drx,
                "ts_tx_b": t_dtx,
                "rx_peak": round(p_rx_bps, 1),
                "tx_peak": round(p_tx_bps, 1),
                "cpu_t": round(cpu_t, 1) if cpu_t is not None else None,
                "gpu_t": round(gpu_t, 1) if gpu_t is not None else None,
            })
        state["buckets"] = buckets

        if now - last_save >= SAVE_INTERVAL:
            save_state(state)
            last_save = now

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
