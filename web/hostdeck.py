#!/usr/bin/env python3
"""Hostdeck web client: control your Linux and Mac machines over SSH from a browser.

Runs on Linux, macOS and Windows with nothing but Python 3.9+ and an OpenSSH client.
It serves a small web app on 127.0.0.1 only, protected by a random token that is
new on every start, and runs the same agent scripts as the Mac app:

    python3 hostdeck.py            # opens http://127.0.0.1:7878/#token=...
    python3 hostdeck.py --port 9000 --no-browser

Hosts are stored in ~/.config/hostdeck/hosts.json (or $HOSTDECK_CONFIG), the same
file the Mac app uses.
"""
from __future__ import annotations

import argparse
import hmac
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import uuid
import webbrowser
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

if __package__:
    from . import storage
else:
    import storage

VERSION = "0.3.0"
HERE = Path(__file__).resolve().parent
AGENT = HERE.parent / "agent"
UI = HERE / "ui"
TARGET_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._@-]*$")
WINDOWS = os.name == "nt"

# Commands the browser may ask for, with how many arguments each takes.
COMMANDS = {
    "volume": 1, "mute": 0, "brightness": 1, "lock": 0, "unlock": 0, "login": 0,
    "media": 1, "open": 3, "quit-browser": 1, "profile": 1, "awake": 1, "night": 1,
    "dnd": 1, "notify": 2, "docker": 2, "service": 2, "sleep": 0, "shutdown": 0,
}
VIEWS = {"health", "network", "usb"}


# ---------- config ----------

def config_path() -> Path:
    p = os.environ.get("HOSTDECK_CONFIG")
    return Path(p).expanduser() if p else Path.home() / ".config" / "hostdeck" / "hosts.json"


def load_config() -> dict:
    try:
        data = json.loads(config_path().read_text())
    except Exception:
        data = {}
    hosts = []
    for h in data.get("hosts", []):
        if not isinstance(h, dict) or not TARGET_RE.match(str(h.get("target", ""))):
            continue
        hosts.append({
            "id": str(h.get("id") or uuid.uuid4()),
            "name": str(h.get("name") or h["target"]),
            "target": str(h["target"]),
            **({"storage": h["storage"]} if isinstance(h.get("storage"), dict) else {}),
            "services": [str(s) for s in h.get("services", []) if str(s).strip()],
            "checks": [{"name": str(c.get("name", "")), "url": str(c.get("url", ""))}
                       for c in h.get("checks", []) if isinstance(c, dict) and c.get("url")],
        })
    sel = data.get("selected")
    return {"hosts": hosts, "selected": sel if any(h["id"] == sel for h in hosts) else None}


def save_config(cfg: dict) -> None:
    p = config_path()
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_suffix(".tmp")
    tmp.write_text(json.dumps(cfg, indent=2, sort_keys=True))
    tmp.replace(p)


def ssh_config_hosts() -> list[str]:
    seen: list[str] = []

    def read(path: Path, depth: int) -> None:
        if depth > 3:
            return
        try:
            text = path.read_text()
        except Exception:
            return
        for raw in text.splitlines():
            parts = re.split(r"[\s=]+", raw.strip())
            if not parts or not parts[0]:
                continue
            key = parts[0].lower()
            if key == "include":
                for inc in parts[1:]:
                    p = Path(inc).expanduser()
                    if not p.is_absolute():
                        p = Path.home() / ".ssh" / inc
                    for f in sorted(p.parent.glob(p.name)):
                        read(f, depth + 1)
            elif key == "host":
                for h in parts[1:]:
                    if h and not any(c in h for c in "*?!") and h not in seen:
                        seen.append(h)

    read(Path.home() / ".ssh" / "config", 0)
    return seen


# ---------- running scripts ----------

def q(s: str) -> str:
    return "'" + str(s).replace("'", "'\\''") + "'"


def run(target: str, script: str, timeout: float = 15) -> tuple[bool, str, str]:
    if target.startswith("demo-"):
        if __package__:
            from . import demo
        else:
            import demo
        return demo.answer(target, script)
    if target == "local":
        if WINDOWS:
            return False, "", "This computer runs Windows; add it from a Mac or Linux machine instead."
        cmd = ["bash", "-s"]
    else:
        ssh = shutil.which("ssh")
        if not ssh:
            return False, "", "No ssh client found. Install OpenSSH."
        cmd = [ssh, "-o", "BatchMode=yes", "-o", "ConnectTimeout=6",
               "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2"]
        if not WINDOWS:  # Windows' OpenSSH has no connection sharing
            cmd += ["-o", "ControlMaster=auto", "-o", f"ControlPath={Path.home()}/.ssh/hostdeck-%C",
                    "-o", "ControlPersist=120"]
        cmd += [target, "bash -s"]
    # stderr goes to a file, not a pipe: the background control master keeps stderr open,
    # and reading a pipe to the end would then hang.
    with tempfile.TemporaryFile() as errf:
        try:
            p = subprocess.run(cmd, input=script.encode(), stdout=subprocess.PIPE, stderr=errf,
                               timeout=timeout)
        except subprocess.TimeoutExpired:
            return False, "", f"Timed out after {int(timeout)} seconds."
        except OSError as e:
            return False, "", str(e)
        errf.seek(0)
        err = errf.read().decode(errors="replace").strip()
    return p.returncode == 0, p.stdout.decode(errors="replace"), err


def agent_env(h: dict) -> str:
    return (f"export HOSTDECK_SERVICES={q(' '.join(h['services']))}\n"
            f"export HOSTDECK_CHECKS={q(json.dumps(h['checks']))}\n")


def control_script(h: dict, os_name: str, command: list[str]) -> str:
    agent = (AGENT / os_name / "control.sh").read_text()
    return agent_env(h) + agent + "\nhd " + " ".join(q(c) for c in command) + "\n"


def view_script(h: dict, os_name: str, name: str) -> str | None:
    py, js = AGENT / os_name / f"{name}.py", AGENT / os_name / f"{name}.js"
    if py.exists():
        return agent_env(h) + "python3 - <<'HOSTDECK_EOF'\n" + py.read_text() + "\nHOSTDECK_EOF\n"
    if js.exists():
        return agent_env(h) + "osascript -l JavaScript - <<'HOSTDECK_EOF'\n" + js.read_text() + "\nHOSTDECK_EOF\n"
    return None


def storage_script(request: dict) -> str:
    if request["op"] == "poll":
        return storage.POLL
    source = (AGENT / "linux/storage.py").read_text(encoding="utf-8").rstrip()
    return storage.INSTALL.format(source=source, request=q(json.dumps(request, separators=(",", ":"))))


# ---------- host state ----------

class HostState:
    def __init__(self) -> None:
        self.os: str | None = None
        self.prev_cpu: tuple[float, float] | None = None
        self.prev_net: tuple[float, float, float] | None = None
        self.cpu_pct: float | None = None
        self.lock = threading.Lock()


STATES: dict[str, HostState] = {}
STATES_LOCK = threading.Lock()


def state(host_id: str) -> HostState:
    with STATES_LOCK:
        return STATES.setdefault(host_id, HostState())


def detect(h: dict, st: HostState) -> tuple[str | None, str]:
    if st.os:
        return st.os, ""
    ok, out, err = run(h["target"], "uname -s\n", 10)
    if not ok:
        if "bash" in err or "not recognized" in err:
            return None, f"{h['name']} has no bash. Hostdeck supports Linux and macOS hosts."
        return None, err or f"No answer from {h['target']}."
    kernel = out.strip()
    st.os = {"Linux": "linux", "Darwin": "macos"}.get(kernel)
    if not st.os:
        return None, f"{h['name']} runs {kernel or 'an unknown system'}. Hostdeck supports Linux and macOS hosts."
    return st.os, ""


def parse_status(text: str, st: HostState) -> dict:
    s: dict = {"fans": [], "containers": [], "services": [], "procs": [], "browsers": [], "caps": []}
    now = time.time()

    def nums(v: str) -> list[float]:
        out = []
        for x in v.split():
            try:
                out.append(float(x))
            except ValueError:
                pass
        return out

    for line in text.splitlines():
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        v = v.strip()
        if k in ("os", "host", "distro", "kernel", "arch", "desktop", "load", "seat", "profile",
                 "ip", "vpn", "player", "pstatus", "title", "artist"):
            s[k] = v
        elif k in ("uptime", "ncpu"):
            s[k] = int(v) if v.isdigit() else 0
        elif k == "cpu":
            p = nums(v)
            if len(p) == 2:
                if st.prev_cpu and p[0] > st.prev_cpu[0]:
                    st.cpu_pct = max(0.0, min(1.0, 1 - (p[1] - st.prev_cpu[1]) / (p[0] - st.prev_cpu[0])))
                st.prev_cpu = (p[0], p[1])
                s["cpu"] = st.cpu_pct
        elif k == "cpupct":
            s["cpu"] = float(v) if v else None
        elif k == "mem":
            p = nums(v)
            if len(p) == 2:
                s["memTotal"], s["memAvail"] = p[0] * 1024, p[1] * 1024
        elif k == "swap":
            p = nums(v)
            if len(p) == 2:
                s["swapTotal"], s["swapFree"] = p[0] * 1024, p[1] * 1024
        elif k == "disk":
            p = nums(v)
            if len(p) == 3:
                s["diskSize"], s["diskUsed"], s["diskAvail"] = p
        elif k == "gpu":
            p = [x.strip() for x in v.split(",")]
            if len(p) >= 6:
                def f(x):
                    try:
                        return float(x)
                    except ValueError:
                        return None
                s["gpu"] = {"name": p[0].replace("NVIDIA GeForce ", ""), "util": (f(p[1]) or 0) / 100,
                            "vramUsed": f(p[2]), "vramTotal": f(p[3]), "temp": f(p[4]), "power": f(p[5])}
        elif k == "cputemp" and v.lstrip("-").isdigit():
            s["cpuTemp"] = int(v) / 1000
        elif k == "nvmetemp" and v.lstrip("-").isdigit():
            s["nvmeTemp"] = max(s.get("nvmeTemp") or 0, int(v) / 1000)
        elif k == "fan" and v.isdigit():
            s["fans"].append(int(v))
        elif k == "bat":
            p = v.split(" ", 1)
            if len(p) == 2 and p[0].isdigit():
                s["battery"], s["batteryStatus"] = int(p[0]), p[1]
        elif k == "volume":
            try:
                s["volume"] = float(v)
            except ValueError:
                pass
        elif k in ("muted", "awake", "night", "dnd"):
            s[k] = v == "true"
        elif k == "locked":
            s["locked"] = v == "yes"
        elif k == "bright":
            p = nums(v)
            if len(p) == 2 and p[1] > 0:
                s["brightness"] = p[0] / p[1]
        elif k == "net":
            p = nums(v)
            if len(p) == 2:
                if st.prev_net:
                    dt = max(0.5, now - st.prev_net[2])
                    s["rx"] = max(0.0, (p[0] - st.prev_net[0]) / dt)
                    s["tx"] = max(0.0, (p[1] - st.prev_net[1]) / dt)
                st.prev_net = (p[0], p[1], now)
        elif k == "wifi":
            sig, _, ssid = v.partition("|")
            if ssid:
                s["wifi"] = {"ssid": ssid, "signal": sig}
        elif k == "docker":
            p = v.split("|", 2)
            if len(p) == 3:
                s["containers"].append({"name": p[0], "state": p[1], "status": p[2]})
        elif k == "svc":
            p = v.split("|", 1)
            if len(p) == 2:
                s["services"].append({"spec": p[0], "state": p[1]})
        elif k == "proc":
            p = v.split("|", 2)
            if len(p) == 3:
                try:
                    s["procs"].append({"cpu": float(p[0]), "mem": float(p[1]), "name": p[2]})
                except ValueError:
                    pass
        elif k == "browser":
            s["browsers"].append(v)
        elif k == "caps":
            s["caps"] = v.split()
    s["containers"].sort(key=lambda c: c["name"])
    return s


# ---------- HTTP ----------

TOKEN = secrets.token_urlsafe(24)
CONFIG_LOCK = threading.Lock()
STATIC = {"/": ("index.html", "text/html; charset=utf-8"),
          "/storage.js": ("storage.js", "text/javascript; charset=utf-8"),
          "/storage.css": ("storage.css", "text/css; charset=utf-8"),
          "/app.js": ("app.js", "text/javascript; charset=utf-8"),
          "/style.css": ("style.css", "text/css; charset=utf-8"),
          "/icon.svg": ("icon.svg", "image/svg+xml")}


class Handler(BaseHTTPRequestHandler):
    server_version = f"Hostdeck/{VERSION}"

    def log_message(self, fmt, *args):  # quiet
        if os.environ.get("HOSTDECK_DEBUG"):
            super().log_message(fmt, *args)

    def send_json(self, data, code=200):
        body = json.dumps(data).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def fail(self, msg, code=400):
        self.send_json({"ok": False, "error": msg}, code)

    def allowed(self) -> bool:
        # Only this machine, and only pages served by us: blocks DNS rebinding and other sites.
        host = (self.headers.get("Host") or "").rsplit(":", 1)[0]
        if host not in ("127.0.0.1", "localhost", "[::1]"):
            return False
        return hmac.compare_digest(self.headers.get("X-Hostdeck-Token", ""), TOKEN)

    def body_json(self):
        if self.headers.get("Content-Type", "").split(";")[0] != "application/json":
            return None
        n = int(self.headers.get("Content-Length") or 0)
        if n > 1_000_000:
            return None
        try:
            return json.loads(self.rfile.read(n) or b"null")
        except Exception:
            return None

    def host(self, host_id):
        cfg = load_config()
        return next((h for h in cfg["hosts"] if h["id"] == host_id), None)

    def storage(self, body):
        h = self.host(body.get("id"))
        if not h:
            return self.fail("Unknown host.", 404)
        try:
            req = storage.request(body, h)
        except ValueError as exc:
            return self.fail(str(exc))
        os_name, err = detect(h, state(h["id"]))
        if os_name != "linux":
            return self.fail(err or "Storage cleaning works on Linux hosts for now.")
        result = run(h["target"], storage_script(req), 30)
        return self.send_json(storage.answer(*result, h["target"]))

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path in STATIC:
            name, ctype = STATIC[url.path]
            data = (UI / name).read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Content-Security-Policy",
                             "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(data)
            return
        if not url.path.startswith("/api/"):
            return self.fail("Not found", 404)
        if not self.allowed():
            return self.fail("Open Hostdeck with the link it printed when it started.", 403)
        qs = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path == "/api/hosts":
            cfg = load_config()
            cfg["sshHosts"] = ssh_config_hosts()
            cfg["version"] = VERSION
            cfg["localOS"] = sys.platform
            return self.send_json(cfg)
        if url.path == "/api/storage":
            if qs.get("op") not in storage.READS:
                return self.fail("Expected a read operation.")
            if qs.get("limit", "").isdecimal():
                qs["limit"] = int(qs["limit"])
            return self.storage(qs)
        h = self.host(qs.get("id"))
        if not h:
            return self.fail("Unknown host.", 404)
        st = state(h["id"])
        if url.path == "/api/status":
            with st.lock:
                os_name, err = detect(h, st)
                if not os_name:
                    return self.send_json({"ok": False, "error": err})
                ok, out, err = run(h["target"], control_script(h, os_name, ["status"]), 12)
                if not ok or "end=1" not in out:
                    st.prev_cpu = None
                    return self.send_json({"ok": False, "error": err or f"No answer from {h['target']}."})
                return self.send_json({"ok": True, "os": os_name, "status": parse_status(out, st)})
        if url.path == "/api/ping":
            ok, _, err = run(h["target"], "true\n", 8)
            return self.send_json({"ok": ok, "error": err})
        if url.path == "/api/view":
            name = qs.get("name", "")
            if name not in VIEWS:
                return self.fail("Unknown view.")
            os_name, err = detect(h, st)
            if not os_name:
                return self.send_json({"ok": False, "error": err})
            script = view_script(h, os_name, name)
            if not script:
                return self.send_json({"ok": False, "error": "That view isn't available on this host."})
            ok, out, err = run(h["target"], script, 25)
            if not ok:
                if "python3" in err and "not found" in err:
                    err = f"This view needs python3 on {h['name']}."
                return self.send_json({"ok": False, "error": err or "The view failed."})
            try:
                return self.send_json({"ok": True, "data": json.loads(out)})
            except ValueError:
                return self.send_json({"ok": False, "error": "The host sent data that isn't JSON."})
        return self.fail("Not found", 404)

    def do_POST(self):
        url = urlsplit(self.path)
        if not self.allowed():
            return self.fail("Open Hostdeck with the link it printed when it started.", 403)
        body = self.body_json()
        if not isinstance(body, dict):
            return self.fail("Expected a JSON object.")
        if url.path == "/api/hosts":
            hosts = body.get("hosts")
            if not isinstance(hosts, list):
                return self.fail("Expected a list of hosts.")
            for h in hosts:
                if not isinstance(h, dict) or not TARGET_RE.match(str(h.get("target", ""))):
                    return self.fail(f"\"{h.get('target') if isinstance(h, dict) else h}\" is not a valid SSH host.")
            with CONFIG_LOCK:
                save_config({"hosts": hosts, "selected": body.get("selected")})
                cfg = load_config()
            with STATES_LOCK:  # a changed target may be another OS
                for h in cfg["hosts"]:
                    STATES.pop(h["id"], None)
            return self.send_json({"ok": True, **cfg})
        if url.path == "/api/test":
            t = str(body.get("target", ""))
            if not TARGET_RE.match(t):
                return self.fail("That is not a valid SSH host.")
            ok, out, err = run(t, "uname -sr; hostname\n", 12)
            return self.send_json({"ok": ok, "out": " · ".join(out.split("\n")).strip(" ·"), "error": err})
        if url.path == "/api/storage":
            return self.storage(body)
        if url.path == "/api/action":
            h = self.host(body.get("id"))
            cmd = body.get("command")
            if not h:
                return self.fail("Unknown host.", 404)
            if not (isinstance(cmd, list) and cmd and all(isinstance(c, str) for c in cmd)
                    and cmd[0] in COMMANDS and len(cmd) - 1 <= COMMANDS[cmd[0]]):
                return self.fail("That action isn't allowed.")
            st = state(h["id"])
            os_name, err = detect(h, st)
            if not os_name:
                return self.send_json({"ok": False, "error": err})
            timeout = 120 if cmd[0] == "login" else (60 if cmd[0] in ("docker", "service") else 20)
            ok, out, err = run(h["target"], control_script(h, os_name, cmd), timeout)
            return self.send_json({"ok": ok, "error": err if not ok else ""})
        return self.fail("Not found", 404)


def main() -> None:
    ap = argparse.ArgumentParser(description="Hostdeck web client: control your machines over SSH.")
    ap.add_argument("--port", type=int, default=int(os.environ.get("HOSTDECK_PORT", 7878)))
    ap.add_argument("--no-browser", action="store_true", help="don't open a browser tab")
    ap.add_argument("--version", action="version", version=f"Hostdeck {VERSION}")
    args = ap.parse_args()
    if not (AGENT / "linux" / "control.sh").exists():
        sys.exit("The agent/ folder is missing. Run hostdeck.py from a full copy of the repository.")
    try:
        srv = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    except OSError as e:
        sys.exit(f"Port {args.port} is busy ({e.strerror}). Try --port {args.port + 1}.")
    srv.daemon_threads = True
    link = f"http://127.0.0.1:{args.port}/#token={TOKEN}"
    print(f"Hostdeck {VERSION} is running. Open:\n\n  {link}\n\nOnly this computer can reach it. Ctrl+C to stop.", flush=True)
    if not args.no_browser:
        threading.Timer(0.4, lambda: webbrowser.open(link)).start()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")


if __name__ == "__main__":
    main()
