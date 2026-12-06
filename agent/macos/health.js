// Hostdeck health check for macOS hosts, run with `osascript -l JavaScript`
// (JavaScript for Automation ships with every Mac; python3 may not).
// Prints the same JSON as agent/linux/health.py. No sudo needed.
//
// HOSTDECK_CHECKS: JSON list of {"name", "url"} with http(s)://..., tcp://host:port
// or launchd://label. HOSTDECK_SERVICES: launchd labels the Control tab shows.

ObjC.import("Foundation");
const app = Application.currentApplication();
app.includeStandardAdditions = true;
const PATH = "export PATH=/usr/local/bin:/opt/homebrew/bin:/Applications/Tailscale.app/Contents/MacOS:$PATH; ";

function sh(cmd, fallback = null) {
  try { return app.doShellScript(PATH + cmd, { alteringLineEndings: false }).replace(/\n$/, ""); }
  catch (e) { return fallback; }
}
function q(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'"; }
function env(k) {
  const v = $.NSProcessInfo.processInfo.environment.objectForKey(k);
  return v.isNil() ? "" : ObjC.unwrap(v);
}

const now = Date.now() / 1000;
const emptyThermal = { current_temp: null, peak_24h: null, peak_24h_ts: null, current_streak_sec: 0, max_streak_24h_sec: 0, max_streak_start: null, max_streak_end: null, total_over90_24h_sec: 0, episodes_count: 0, episodes: [] };
const emptyNet = (iface) => ({ iface, rx_bps: 0, tx_bps: 0, rx_pps: 0, tx_pps: 0, rx_24h_bytes: 0, tx_24h_bytes: 0, boot_rx_bytes: 0, boot_tx_bytes: 0, peak_rx_bps: 0, peak_rx_ts: null, peak_tx_bps: 0, peak_tx_ts: null });
const monitor = { daemon_running: false, started_at: null, updated_at: null, primary_iface: "", thermal: { cpu: emptyThermal, gpu: emptyThermal }, net: { primary: emptyNet(""), tailscale: emptyNet("") }, history: [] };

// Tailscale IP -> device name, to name where logins came from.
const peers = {};
try {
  const d = JSON.parse(sh("tailscale status --json 2>/dev/null", "{}") || "{}");
  for (const p of Object.values(d.Peer || {})) for (const ip of p.TailscaleIPs || []) peers[ip] = p.HostName || "";
} catch (e) {}

// ---------- services ----------
const services = [];
function tcp(name, port, host = "127.0.0.1") {
  const t0 = Date.now();
  const ok = sh(`nc -z -G 1 ${q(host)} ${Number(port)} >/dev/null 2>&1 && echo ok`, "") === "ok";
  services.push({ name, kind: "TCP", port: Number(port), up: ok, latency_ms: ok ? Date.now() - t0 : null, detail: ok ? "Listening" : "Closed" });
}
function http(name, url) {
  const out = sh(`curl -s -o /dev/null -m 2 -w '%{http_code} %{time_total}' ${q(url)}`, "000 0") || "000 0";
  const [code, secs] = out.split(" ");
  const c = Number(code);
  let port = null;
  try { port = Number(url.match(/^https?:\/\/[^/:]+:(\d+)/)[1]); } catch (e) {}
  services.push({ name, kind: "HTTP", port, up: c > 0 && c < 500, latency_ms: c > 0 ? Math.round(Number(secs) * 1000) : null, detail: c > 0 ? `HTTP ${c}` : "Unreachable" });
}
function launchd(name, label) {
  const uid = sh("id -u", "0");
  const dom = label.startsWith("system:") ? "system/" + label.slice(7) : `gui/${uid}/` + label.replace(/^user:/, "");
  const st = sh(`launchctl print ${q(dom)} 2>/dev/null | awk -F'= ' '/^\\tstate = /{print $2; exit}'`, "") || "";
  services.push({ name, kind: "launchd", port: null, up: st === "running", latency_ms: null, detail: st || "not loaded" });
}

tcp("SSH", 22);
if (sh("docker info >/dev/null 2>&1 && echo ok", "") === "ok") services.push({ name: "Docker", kind: "app", port: null, up: true, latency_ms: null, detail: "running" });
if (sh("command -v tailscale", "")) {
  const up = sh("tailscale status >/dev/null 2>&1 && echo ok", "") === "ok";
  services.push({ name: "Tailscale", kind: "app", port: null, up, latency_ms: null, detail: up ? "connected" : "stopped" });
}
for (const s of env("HOSTDECK_SERVICES").split(/\s+/).filter(Boolean)) launchd(s.replace(/^(user|system):/, ""), s);
let extra = [];
try { extra = JSON.parse(env("HOSTDECK_CHECKS") || "[]"); } catch (e) {}
for (const c of extra) {
  const url = String(c.url || ""), name = String(c.name || url);
  let m;
  if (/^https?:\/\//.test(url)) http(name, url);
  else if ((m = url.match(/^tcp:\/\/([^/:]+):(\d+)/))) tcp(name, m[2], m[1]);
  else if ((m = url.match(/^launchd:\/\/(.+)$/))) launchd(name, m[1]);
}

// ---------- sessions ----------
const MONTHS = { Jan: 0, Feb: 1, Mar: 2, Apr: 3, May: 4, Jun: 5, Jul: 6, Aug: 7, Sep: 8, Oct: 9, Nov: 10, Dec: 11 };
function when(mon, day, hhmm) {
  const d = new Date();
  const [h, mi] = hhmm.split(":").map(Number);
  let t = new Date(d.getFullYear(), MONTHS[mon], Number(day), h, mi);
  if (t.getTime() > d.getTime() + 86400000) t = new Date(d.getFullYear() - 1, MONTHS[mon], Number(day), h, mi);
  return t.getTime() / 1000;
}
function kindOf(tty, host) {
  if (tty === "console") return "Desktop (macOS)";
  return host ? "SSH" : "Terminal";
}
const active = [];
for (const line of (sh("who", "") || "").split("\n")) {
  const m = line.match(/^(\S+)\s+(\S+)\s+(\w{3})\s+(\d+)\s+(\d\d:\d\d)\s*(?:\((.*)\))?/);
  if (!m) continue;
  const [, user, tty, mon, day, hhmm, host] = m;
  const start = when(mon, day, hhmm);
  active.push({ user, kind: kindOf(tty, host), source_ip: host || "local", device_name: host ? (peers[host] || "") : "On this computer",
    start_ts: start, end_ts: null, duration_sec: Math.max(0, Math.round(now - start)), active: true, detail: tty });
}
const history = [];
for (const line of (sh("last -60", "") || "").split("\n")) {
  const m = line.match(/^(\S+)\s+(\S+)\s+(?:(\S+)\s+)?\w{3} (\w{3})\s+(\d+) (\d\d:\d\d)\s+(.*)$/);
  if (!m || m[1] === "reboot" || m[1] === "shutdown" || m[1] === "wtmp") continue;
  const [, user, tty, host, mon, day, hhmm, rest] = m;
  const start = when(mon, day, hhmm);
  if (now - start > 72 * 3600) continue;
  const still = rest.indexOf("still logged in") >= 0;
  let dur = null;
  const dm = rest.match(/\((?:(\d+)\+)?(\d+):(\d+)\)/);
  if (dm) dur = (Number(dm[1] || 0) * 86400) + Number(dm[2]) * 3600 + Number(dm[3]) * 60;
  if (still) dur = Math.round(now - start);
  history.push({ user, kind: kindOf(tty, host), source_ip: host || "local", device_name: host ? (peers[host] || "") : "",
    start_ts: start, end_ts: still || dur === null ? null : start + dur, duration_sec: dur, active: still, detail: tty });
}

// ---------- processes and containers ----------
const cpu_procs = [];
for (const line of (sh("ps -Arco pid=,pcpu=,pmem=,user=,comm= | head -15", "") || "").split("\n")) {
  const m = line.trim().match(/^(\d+)\s+([\d.]+)\s+([\d.]+)\s+(\S+)\s+(.*)$/);
  if (m) cpu_procs.push({ pid: Number(m[1]), cpu_pct: Number(m[2]), mem_pct: Number(m[3]), service: m[4], name: m[5] });
}
const docker_stats = [];
for (const line of (sh("docker stats --no-stream --format '{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}|{{.NetIO}}' 2>/dev/null </dev/null", "") || "").split("\n")) {
  const p = line.split("|");
  if (p.length === 4) docker_stats.push({ name: p[0], cpu_pct: p[1], mem_usage: p[2], net_io: p[3] });
}

JSON.stringify({
  monitor, services, active_sessions: active, login_history: history.slice(0, 40), failed_logins_24h: 0,
  gpu_procs: [], cpu_procs, docker_stats, failed_units: [], reboot_required: false,
  checked_at: Math.round(now * 10) / 10,
});
