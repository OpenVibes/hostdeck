// Hostdeck web client. Talks only to the local hostdeck.py, which runs the agents over SSH.
"use strict";

// ---------- token: from the link hostdeck.py printed, kept for this tab ----------
const m = location.hash.match(/token=([\w-]+)/);
if (m) { sessionStorage.setItem("hd-token", m[1]); history.replaceState(null, "", location.pathname); }
const TOKEN = sessionStorage.getItem("hd-token") || "";

const $ = (s, el = document) => el.querySelector(s);
const esc = (v) => String(v ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

async function api(path, body) {
  const opt = { headers: { "X-Hostdeck-Token": TOKEN } };
  if (body !== undefined) {
    opt.method = "POST";
    opt.headers["Content-Type"] = "application/json";
    opt.body = JSON.stringify(body);
  }
  const r = await fetch(path, opt);
  const j = await r.json().catch(() => ({ ok: false, error: `HTTP ${r.status}` }));
  if (r.status === 403) throw new Error(j.error);
  return j;
}

// ---------- state ----------
const S = {
  cfg: { hosts: [], selected: null, sshHosts: [] },
  os: {},            // host id -> "linux" | "macos"
  reach: {},         // host id -> true/false, for hosts not selected
  status: null, online: false, loaded: false, error: "",
  tab: "control", views: {}, viewErr: "", viewLoading: false,
  busy: 0, holdSlider: 0, browser: localStorage.getItem("hd-browser") || "default",
  unlockFirst: localStorage.getItem("hd-unlock") !== "0", editing: null,
};
const current = () => S.cfg.hosts.find((h) => h.id === S.cfg.selected);
const can = (c) => (S.status?.caps || []).includes(c);

// ---------- formatting ----------
const pct = (f) => (f == null ? "…" : `${Math.round(f * 100)}%`);
const deg = (t) => (t == null ? "…" : `${Math.round(t)}°C`);
function bytes(b) {
  if (b == null) return "…";
  const u = ["B", "KB", "MB", "GB", "TB"]; let i = 0;
  while (b >= 1024 && i < u.length - 1) { b /= 1024; i++; }
  return `${b >= 100 || i < 2 ? b.toFixed(0) : b.toFixed(1)} ${u[i]}`;
}
const speed = (b) => `${bytes(b || 0)}/s`;
function dur(s) {
  if (s == null) return "—";
  s = Math.max(0, Math.round(s));
  const d = Math.floor(s / 86400), h = Math.floor((s % 86400) / 3600), mi = Math.floor((s % 3600) / 60);
  return d ? `${d}d ${h}h` : h ? `${h}h ${mi}m` : mi ? `${mi}m` : `${s}s`;
}
const when = (ts) => (ts ? new Date(ts * 1000).toLocaleString([], { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" }) : "—");
const BROWSERS = { default: "Default browser", brave: "Brave", firefox: "Firefox", chrome: "Chrome", chromium: "Chromium", edge: "Edge", safari: "Safari" };

// ---------- toast and confirm ----------
let toastTimer;
function toast(t) {
  const el = $("#toast"); el.textContent = t; el.classList.add("show");
  clearTimeout(toastTimer); toastTimer = setTimeout(() => el.classList.remove("show"), 4500);
}
function confirmBox(title, text, ok = "OK") {
  const d = $("#confirm");
  $("#confirm-title").textContent = title; $("#confirm-text").textContent = text; $("#confirm-ok").textContent = ok;
  d.returnValue = ""; d.showModal();
  return new Promise((res) => d.addEventListener("close", () => res(d.returnValue === "ok"), { once: true }));
}

// ---------- hosts ----------
async function loadHosts() {
  try {
    S.cfg = await api("/api/hosts");
  } catch (e) {
    document.body.innerHTML = `<main class="main"><section class="empty"><h1>Hostdeck</h1><p>${esc(e.message)}</p></section></main>`;
    return false;
  }
  if (!S.cfg.selected && S.cfg.hosts.length) S.cfg.selected = S.cfg.hosts[0].id;
  $("#ssh-hosts").innerHTML = ["local", ...S.cfg.sshHosts].map((h) => `<option value="${esc(h)}">`).join("");
  return true;
}
async function saveHosts() {
  const r = await api("/api/hosts", { hosts: S.cfg.hosts, selected: S.cfg.selected });
  if (!r.ok) { toast(r.error); return false; }
  S.cfg.hosts = r.hosts; S.cfg.selected = r.selected;
  return true;
}
function select(id) {
  if (S.cfg.selected === id) return;
  S.cfg.selected = id;
  Object.assign(S, { status: null, online: false, loaded: false, error: "", tab: "control", views: {}, viewErr: "" });
  saveHosts();
  render(); poll();
}

function renderHosts() {
  $("#hosts").innerHTML = S.cfg.hosts.map((h) => {
    const sel = h.id === S.cfg.selected;
    const up = sel ? (S.online ? "up" : S.error ? "down" : "") : (S.reach[h.id] === true ? "up" : S.reach[h.id] === false ? "down" : "");
    return `<button class="host ${sel ? "on" : ""}" data-act="select" data-id="${esc(h.id)}" aria-current="${sel}">
      <b>${esc(h.name)}</b><span class="dot ${up}"></span><small>${h.target === "local" ? "this computer" : esc(h.target)}</small></button>`;
  }).join("");
}

// ---------- polling ----------
let pollTimer, pollSeq = 0, tick = 0;
async function poll() {
  clearTimeout(pollTimer);
  const h = current(); if (!h) return;
  const seq = ++pollSeq;
  let r;
  try { r = await api(`/api/status?id=${encodeURIComponent(h.id)}`); } catch (e) { r = { ok: false, error: e.message }; }
  if (seq !== pollSeq || current()?.id !== h.id) return;
  if (r.ok) {
    S.os[h.id] = r.os; S.status = r.status; S.online = true; S.loaded = true; S.error = "";
    if (S.status.browsers.length && !S.status.browsers.includes(S.browser)) S.browser = S.status.browsers[0];
  } else { S.online = false; S.error = r.error || "No answer."; }
  if (S.tab !== "control" && ++tick % 3 === 0) loadView(true);
  render();
  pollTimer = setTimeout(poll, 3000);
}
async function pingOthers() {
  for (const h of S.cfg.hosts) {
    if (h.id === S.cfg.selected) continue;
    const r = await api(`/api/ping?id=${encodeURIComponent(h.id)}`).catch(() => ({ ok: false }));
    S.reach[h.id] = r.ok;
  }
  renderHosts();
}

async function act(label, command, done) {
  const h = current(); if (!h) return false;
  S.busy++; renderTop();
  const r = await api("/api/action", { id: h.id, command }).catch((e) => ({ ok: false, error: e.message }));
  S.busy--;
  if (r.ok) { if (done) toast(done); } else toast(`${label} failed: ${r.error || "unknown error"}`);
  await poll();
  return r.ok;
}

// ---------- views (Health, Network, USB) ----------
function tabsFor(os) {
  const t = [["control", "Control"]];
  if (os === "linux" || os === "macos") t.push(["health", "Health"]);
  if (os === "linux") t.push(["network", "Network"]);
  if (os === "linux" || os === "macos") t.push(["usb", "USB"], ["storage", "Storage"]);
  return t;
}
async function loadView(force) {
  const h = current(); const name = S.tab;
  if (!h || name === "storage" || name === "control" || S.viewLoading || (!force && S.views[name])) return;
  S.viewLoading = true; S.viewErr = ""; if (!S.views[name]) render();
  const r = await api(`/api/view?id=${encodeURIComponent(h.id)}&name=${name}`).catch((e) => ({ ok: false, error: e.message }));
  S.viewLoading = false;
  if (current()?.id !== h.id || name !== S.tab) return;
  if (r.ok) S.views[name] = r.data; else S.viewErr = r.error;
  render();
}

// ---------- rendering ----------
function renderTop() {
  const h = current(), s = S.status;
  $("#host-name").textContent = h?.name || "";
  const sub = !S.loaded ? (S.error ? "Offline" : `Connecting to ${h?.target}…`) : !S.online ? "Offline" :
    [s.host, `up ${dur(s.uptime)}`, s.ip, s.wifi ? `${s.wifi.ssid} ${s.wifi.signal} dBm` : ""].filter(Boolean).join(" · ");
  $("#host-sub").textContent = sub;
  $("#dot").className = `dot ${S.online ? "up" : S.error ? "down" : ""}`;
  $("#busy").hidden = !(S.busy || S.viewLoading);
  const lb = $("#lock-btn");
  if (S.online && s) {
    const logged = s.seat === "user";
    const show = !logged ? can("login") : s.locked ? can("unlock") : can("lock");
    lb.hidden = !show;
    lb.textContent = !logged ? "Log in" : s.locked ? "🔒 Unlock" : "Lock";
  } else lb.hidden = true;
  $("#tabs").innerHTML = S.loaded ? tabsFor(S.os[h.id]).map(([k, l]) =>
    `<button class="tab" role="tab" data-act="tab" data-tab="${k}" aria-selected="${S.tab === k}">${l}</button>`).join("") : "";
}

// Updates cards in place: keeps whatever the user is typing in or dragging, and only
// animates cards that are new.
function patch(container, cards) {
  const keep = new Set(cards.map((c) => c.key));
  [...container.children].forEach((el) => { if (!keep.has(el.dataset.key)) el.remove(); });
  cards.forEach((c, i) => {
    let el = container.querySelector(`:scope > [data-key="${c.key}"]`);
    if (!el) {
      const t = document.createElement("template"); t.innerHTML = c.html.trim();
      el = t.content.firstElementChild; el.dataset.key = c.key; el.style.setProperty("--i", i);
      container.appendChild(el);
    } else if (el.dataset.html !== c.html && !el.contains(document.activeElement) && !(S.holdSlider > Date.now() && el.querySelector("input[type=range]"))) {
      const t = document.createElement("template"); t.innerHTML = c.html.trim();
      el.innerHTML = t.content.firstElementChild.innerHTML;
    }
    el.dataset.html = c.html;
    if (container.children[i] !== el) container.insertBefore(el, container.children[i]);
  });
}

function stat(k, v, d, frac, highIsGood = false) {
  const bar = frac == null ? "" : `<div class="bar ${!highIsGood && frac > 0.85 ? "hot" : ""}"><i style="width:${Math.max(0, Math.min(1, frac)) * 100}%"></i></div>`;
  return `<div class="stat"><div class="k">${k}</div><div class="v">${v}</div>${bar}<div class="d">${d}</div></div>`;
}
const toggle = (label, act, on) => `<label class="switch">${label}<input type="checkbox" data-act="${act}" ${on ? "checked" : ""}></label>`;

function controlCards() {
  const s = S.status, h = current(), out = [];
  const st = [];
  st.push({ key: "cpu", html: stat("CPU", pct(s.cpu), `Load ${esc((s.load || "").split(" ")[0])} · ${s.ncpu} threads`, s.cpu ?? 0) });
  if (s.memTotal) st.push({ key: "mem", html: stat("Memory", bytes(s.memTotal - s.memAvail), `of ${bytes(s.memTotal)}`, (s.memTotal - s.memAvail) / s.memTotal) });
  if (s.diskSize) st.push({ key: "disk", html: stat("Storage", `${bytes(s.diskAvail)} free`, `${bytes(s.diskUsed)} used of ${bytes(s.diskSize)}`, s.diskUsed / s.diskSize) });
  if (s.gpu) {
    st.push({ key: "gpu", html: stat("GPU", pct(s.gpu.util), `${esc(s.gpu.name)}${s.gpu.power ? ` · ${Math.round(s.gpu.power)} W` : ""}`, s.gpu.util) });
    st.push({ key: "vram", html: stat("VRAM", bytes((s.gpu.vramUsed || 0) * 1048576), `of ${bytes((s.gpu.vramTotal || 0) * 1048576)}`, s.gpu.vramTotal ? s.gpu.vramUsed / s.gpu.vramTotal : 0) });
  }
  if (s.cpuTemp != null || s.gpu?.temp != null)
    st.push({ key: "temp", html: stat("Temperatures", `${deg(s.cpuTemp)} CPU`, [s.gpu?.temp != null ? `GPU ${deg(s.gpu.temp)}` : "", s.nvmeTemp ? `SSD ${deg(s.nvmeTemp)}` : ""].filter(Boolean).join(" · "), s.cpuTemp != null ? s.cpuTemp / 100 : null) });
  if (s.fans.length) st.push({ key: "fans", html: stat("Fans", `${Math.max(...s.fans)} rpm`, s.fans.join(" · ") + " rpm") });
  if (s.battery != null) st.push({ key: "bat", html: stat("Battery", `${s.battery}%`, esc(s.batteryStatus), s.battery / 100, true) });
  st.push({ key: "net", html: stat("Network", `↓ ${speed(s.rx)}`, `↑ ${speed(s.tx)}`) });

  if (can("volume") || can("brightness") || can("night") || can("dnd")) {
    let b = `<div class="card"><h3>Sound and display</h3>`;
    if (can("volume")) b += `<div class="slider"><button class="ghost icon" data-act="mute" title="${s.muted ? "Unmute" : "Mute"}">${s.muted ? "🔇" : "🔊"}</button><input type="range" min="0" max="100" value="${Math.round((s.volume || 0) * 100)}" data-act="volume" aria-label="Volume"><span>${Math.round((s.volume || 0) * 100)}%</span></div>`;
    if (can("brightness") && s.brightness != null) b += `<div class="slider"><span>☀</span><input type="range" min="1" max="100" value="${Math.round(s.brightness * 100)}" data-act="brightness" aria-label="Brightness"><span>${Math.round(s.brightness * 100)}%</span></div>`;
    if (can("night")) b += toggle("Night light", "night", s.night);
    if (can("dnd")) b += toggle("Do not disturb", "dnd", s.dnd);
    out.push({ key: "sound", html: b + "</div>" });
  }
  if (can("open")) {
    const opts = (s.browsers.length ? s.browsers : ["default"]).map((b) => `<option value="${b}" ${b === S.browser ? "selected" : ""}>${BROWSERS[b] || esc(b)}</option>`).join("");
    out.push({ key: "open", html: `<div class="card"><h3>Open on ${esc(h.name)}</h3>
      <input id="link" placeholder="Paste a link, or type to search YouTube" autocomplete="off" data-enter="open">
      <div class="btns"><select id="browser" data-act="browser" style="width:auto">${opts}</select><span class="spacer"></span><button class="primary" data-act="open">Open</button></div>
      ${can("unlock") ? toggle("Unlock the screen first", "unlock-first", S.unlockFirst) : ""}
      ${S.browser !== "default" ? `<button class="ghost small" data-act="quit-browser">Quit ${BROWSERS[S.browser] || esc(S.browser)}…</button>` : ""}</div>` });
  }
  if (can("media")) {
    out.push({ key: "media", html: `<div class="card"><h3>Now playing</h3>
      ${s.player ? `<div><b>${esc(s.title || "Unknown title")}</b><div class="muted small">${esc([s.artist, s.player, s.pstatus].filter(Boolean).join(" · "))}</div></div>` : `<div class="muted">Nothing is playing.</div>`}
      <div class="btns" style="justify-content:center"><button class="ghost" data-act="media" data-key="previous" ${s.player ? "" : "disabled"}>⏮</button>
      <button data-act="media" data-key="play-pause" ${s.player ? "" : "disabled"}>${s.pstatus === "Playing" ? "⏸ Pause" : "▶ Play"}</button>
      <button class="ghost" data-act="media" data-key="next" ${s.player ? "" : "disabled"}>⏭</button></div></div>` });
  }
  {
    let b = `<div class="card"><h3>Power and screen</h3>`;
    if (can("profile")) b += `<div class="seg">${[["power-saver", "Power saver"], ["balanced", "Balanced"], ["performance", "Performance"]].map(([k, l]) => `<button class="${s.profile === k ? "on" : ""}" data-act="profile" data-key="${k}">${l}</button>`).join("")}</div>`;
    else if (s.profile) b += `<div class="muted small">Low Power Mode is ${s.profile === "power-saver" ? "on" : "off"}.</div>`;
    if (can("awake")) b += toggle("Stay awake", "awake", s.awake);
    const screen = { user: s.locked ? "Locked" : "Unlocked", greeter: "Login screen", other: "Someone else is logged in" }[s.seat] || "No desktop";
    b += `<div class="btns"><span class="muted">${screen}</span><span class="spacer"></span>
      ${s.seat !== "user" && can("login") ? `<button data-act="login">Log in</button>` : ""}
      ${can("lock") ? `<button data-act="lock">Lock</button>` : ""}${can("unlock") ? `<button data-act="unlock">Unlock</button>` : ""}</div>`;
    if (can("sleep") || can("shutdown")) b += `<div class="btns">${can("sleep") ? `<button class="danger" data-act="sleep">Sleep…</button>` : ""}${can("shutdown") ? `<button class="danger" data-act="shutdown">Shut down…</button>` : ""}</div>`;
    out.push({ key: "power", html: b + "</div>" });
  }
  if (can("docker") || s.services.length) {
    const svc = s.services.map((x) => {
      const name = x.spec.replace(/^(user|system):/, ""), on = x.state === "active";
      return `<div class="item"><span class="dot ${on ? "up" : ""}"></span><div class="grow"><b>${esc(name)}</b><small>${x.spec.startsWith("system:") ? "system" : "user"} service · ${esc(x.state)}</small></div>
        <button data-act="service" data-verb="restart" data-name="${esc(x.spec)}">Restart</button>
        <button class="ghost" data-act="service" data-verb="${on ? "stop" : "start"}" data-name="${esc(x.spec)}">${on ? "Stop" : "Start"}</button></div>`;
    });
    const dk = s.containers.map((c) => {
      const on = c.state === "running";
      return `<div class="item"><span class="dot ${on ? "up" : ""}"></span><div class="grow"><b>${esc(c.name)}</b><small>${esc(c.status)}</small></div>
        <button data-act="docker" data-verb="restart" data-name="${esc(c.name)}">Restart</button>
        <button class="ghost" data-act="docker" data-verb="${on ? "stop" : "start"}" data-name="${esc(c.name)}">${on ? "Stop" : "Start"}</button></div>`;
    });
    out.push({ key: "svc", html: `<div class="card"><h3>Services and containers</h3><div class="list">${[...svc, ...dk].join("") || `<div class="muted">No containers. Add services to watch in this host's settings.</div>`}</div></div>` });
  }
  out.push({ key: "procs", html: `<div class="card"><h3>Busiest processes</h3><table><tr><th>Process</th><th class="r">CPU</th><th class="r">Memory</th></tr>
    ${s.procs.map((p) => `<tr><td>${esc(p.name)}</td><td class="r">${p.cpu.toFixed(1)}%</td><td class="r">${p.mem.toFixed(1)}%</td></tr>`).join("")}</table></div>` });
  if (can("notify")) out.push({ key: "msg", html: `<div class="card"><h3>Send a message</h3><div class="muted small">Shows as a notification on ${esc(h.name)}'s screen.</div>
    <div class="row"><input id="msg" placeholder="Message" autocomplete="off" data-enter="notify"><button data-act="notify">Send</button></div></div>` });
  const rows = [["System", s.distro], ["Kernel", [s.kernel, s.arch].filter(Boolean).join(" · ")], ["Desktop", s.desktop], ["Address", s.ip], ["Tailscale", s.vpn], ["Uptime", dur(s.uptime)]].filter((r) => r[1]);
  out.push({ key: "sys", html: `<div class="card"><h3>System</h3><table>${rows.map(([k, v]) => `<tr><td class="muted">${k}</td><td>${esc(v)}</td></tr>`).join("")}</table></div>` });
  return { stats: st, cards: out };
}

function chart(history) {
  const pts = history.filter((p) => p.cpu_t != null);
  if (pts.length < 2) return "";
  const t0 = pts[0].ts, t1 = pts[pts.length - 1].ts, W = 800, H = 150;
  const x = (t) => ((t - t0) / (t1 - t0 || 1)) * W, y = (v) => H - ((v - 20) / 85) * H;
  const at = (k) => (p) => `${x(p.ts).toFixed(1)},${y(p[k]).toFixed(1)}`;
  const path = (points) => points.length ? "M" + points.join("L") : "";
  const line = (k) => path(pts.filter((p) => p[k] != null).map(at(k)));
  // Average as the line, with a faint band up to the hottest reading. Monitors older than averages send only peaks.
  const sensor = (name, color) => {
    const both = pts.filter((p) => p[name + "_t"] != null && p[name + "_avg"] != null);
    const band = path([...both.map(at(name + "_t")), ...both.map(at(name + "_avg")).reverse()]);
    return `<path d="${band}" fill="${color}" opacity=".13"/>
    <path d="${line(name + "_t")}" fill="none" stroke="${color}" stroke-width="1" opacity=".35" vector-effect="non-scaling-stroke"/>
    <path d="${line(name + "_avg")}" fill="none" stroke="${color}" stroke-width="2" vector-effect="non-scaling-stroke"/>`;
  };
  const hasAvg = pts.some((p) => p.cpu_avg != null || p.gpu_avg != null);
  return `<svg class="chart" viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" aria-label="24-hour temperatures">
    <line x1="0" x2="${W}" y1="${y(90)}" y2="${y(90)}" stroke="#ff6b6b" stroke-dasharray="5 5" opacity=".7"/>
    ${sensor("gpu", "#b8ff5c")}
    ${sensor("cpu", "#5ce1ff")}</svg>
    <div class="muted small">Last 24 hours · <span style="color:var(--cyan)">CPU</span> · <span style="color:var(--lime)">GPU</span> · dashed line is 90°C · ${hasAvg ? "solid line is the average, faint is the hottest reading" : "hottest readings only; averages need the latest monitor on this host"}</div>`;
}

// Small line chart over the monitor's 24-hour history, with optional shaded spans.
function spark(history, key, lo, hi, color, spans = [], label = "") {
  const pts = history.filter((p) => p[key] != null);
  if (pts.length < 2) return "";
  const t0 = history[0].ts_start ?? history[0].ts, t1 = Math.max(Date.now() / 1000, t0 + 60), W = 800, H = 120;
  const x = (t) => ((t - t0) / (t1 - t0)) * W, y = (v) => H - ((Math.min(hi, Math.max(lo, v)) - lo) / (hi - lo)) * H;
  const path = pts.map((p, i) => `${i ? "L" : "M"}${x(p.ts).toFixed(1)},${y(p[key]).toFixed(1)}`).join("");
  const rects = spans.map(([a, b, c]) => `<rect x="${x(a).toFixed(1)}" y="0" width="${Math.max(2, x(b) - x(a)).toFixed(1)}" height="${H}" fill="${c}"/>`).join("");
  return `<svg class="chart" viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" aria-label="${esc(label)}">${rects}
    <path d="${path}" fill="none" stroke="${color}" stroke-width="2" vector-effect="non-scaling-stroke"/></svg>`;
}

function wifiCard(m) {
  const w = m.wifi;
  if (!w) return `<div class="card" style="grid-column:1/-1"><h3>Wi-Fi and internet</h3><div class="muted small">This host's monitor is an older version that doesn't record Wi-Fi. Run helpers/linux/install-monitor.sh on it again.</div></div>`;
  const q = w.signal_dbm == null ? "no signal" : w.signal_dbm >= -55 ? "excellent" : w.signal_dbm >= -67 ? "good" : w.signal_dbm >= -75 ? "fair" : "weak";
  const checks = w.checks_ok_24h + w.checks_fail_24h;
  const live = w.outages.find((o) => o.active);
  const spans = w.outages.map((o) => [o.start_ts, Math.max(o.end_ts, o.start_ts + 240), o.kind === "wifi" ? "#ffbe5c44" : "#ff6b6b44"]);
  const rows = [
    ["Wi-Fi", w.link_up ? `${esc(w.ssid || "Connected")}${w.signal_dbm != null ? ` · ${Math.round(w.signal_dbm)} dBm, ${q}` : ""}` : `<span class="pill bad">Disconnected</span>`],
    ["Internet", w.internet_up == null ? "Checking…" : w.internet_up ? `<span class="pill ok">Online</span>` : `<span class="pill bad">Offline${live ? ` since ${when(live.start_ts)}` : ""}</span>`],
    ["Outages in 24 h", w.outage_count_24h ? `${w.outage_count_24h} · down ${dur(w.downtime_24h_sec)} · longest ${dur(w.longest_outage_sec)}` : "None"],
    ["Reachable", checks ? `${(100 * w.checks_ok_24h / checks).toFixed(1)}% of ${checks} checks` : "—"],
  ];
  return `<div class="card" style="grid-column:1/-1"><h3>Wi-Fi and internet</h3><table>${rows.map(([k, v]) => `<tr><td class="muted">${k}</td><td>${v}</td></tr>`).join("")}</table>
    ${spark(m.history, "wifi_dbm", -95, -25, "#5ce1ff", spans, "Wi-Fi signal, 24 hours")}
    <div class="muted small">Last 24 hours · <span style="color:var(--cyan)">signal</span> · <span style="color:var(--red)">no internet</span> · <span style="color:var(--amber)">Wi-Fi dropped</span></div>
    ${w.outages.length ? `<table style="margin-top:10px"><tr><th>When</th><th class="r">Length</th><th>What happened</th><th>Network</th></tr>${w.outages.map((o) =>
      `<tr><td>${when(o.start_ts)}</td><td class="r">${o.active ? "now, " : ""}${dur(o.duration_sec)}</td><td>${o.kind === "wifi" ? "Wi-Fi dropped" : "Wi-Fi up, no internet"}</td><td class="muted">${esc(o.ssid || "—")}</td></tr>`).join("")}</table>` : ""}</div>`;
}

function batteryCard(m) {
  const b = m.battery;
  const state = b.charging ? "charging" : b.ac ? (b.status === "Full" ? "full, plugged in" : "plugged in, not charging") : "on battery";
  const spans = m.history.filter((p) => p.ac).map((p) => [p.ts_start ?? p.ts, p.ts + 60, p.chg ? "#b8ff5c38" : "#b8ff5c16"]);
  const rows = [
    ["Charge", `${b.percent}% · ${state}`],
    [b.charging ? "Charging rate" : "Power draw", b.power_w != null ? `${b.power_w.toFixed(1)} W` : "—"],
    ["Health", [b.health_pct != null ? `${Math.round(b.health_pct)}% of design capacity` : "", b.cycles != null ? `${b.cycles} cycles` : ""].filter(Boolean).join(" · ") || "—"],
    ["24 h range", b.min_24h != null ? `${b.min_24h}–${b.max_24h}%${b.on_battery_24h_sec ? ` · on battery ${dur(b.on_battery_24h_sec)}` : " · plugged in the whole time"}` : "—"],
  ];
  return `<div class="card"><h3>Battery</h3><table>${rows.map(([k, v]) => `<tr><td class="muted">${k}</td><td>${esc(v)}</td></tr>`).join("")}</table>
    ${spark(m.history, "bat", 0, 100, "#b8ff5c", spans, "Battery charge, 24 hours")}
    <div class="muted small">Last 24 hours · <span style="color:var(--lime)">charge</span> · shaded while plugged in</div></div>`;
}

function viewCards() {
  const d = S.views[S.tab];
  if (!d) return [{ key: "load", html: `<div class="card"><div class="muted">${S.viewLoading ? "Loading…" : ""}</div></div>` }];
  const out = [];
  if (S.tab === "health") {
    const alerts = [];
    if (d.failed_logins_24h) alerts.push(`<span class="pill bad">${d.failed_logins_24h} failed SSH logins in 24 h</span>`);
    if (d.failed_units.length) alerts.push(`<span class="pill bad">Failed: ${esc(d.failed_units.join(", "))}</span>`);
    if (d.reboot_required) alerts.push(`<span class="pill">Restart required for updates</span>`);
    if (alerts.length) out.push({ key: "alerts", html: `<div class="btns">${alerts.join("")}</div>` });
    if (d.monitor?.daemon_running) out.push({ key: "thermal", html: `<div class="card"><h3>Temperatures</h3>${chart(d.monitor.history)}</div>` });
    if (d.monitor?.daemon_running && d.monitor.battery) out.push({ key: "battery", html: batteryCard(d.monitor) });
    const up = d.services.filter((x) => x.up).length;
    out.push({ key: "checks", html: `<div class="card"><h3>Services and checks · ${up} of ${d.services.length} up</h3><div class="checks">${d.services.map((x) =>
      `<div class="check ${x.up ? "" : "down"}"><b><span class="dot ${x.up ? "up" : "down"}"></span>${esc(x.name)}${x.port ? `<small>:${x.port}</small>` : ""}</b><small>${esc(x.detail)}${x.latency_ms != null ? ` · ${Math.round(x.latency_ms)} ms` : ""}</small></div>`).join("")}</div></div>` });
    out.push({ key: "who", html: `<div class="card"><h3>Who is logged in</h3><div class="list">${d.active_sessions.map((x) =>
      `<div class="item"><span class="dot up"></span><div class="grow"><b>${esc(x.user)} <span class="pill ok">${esc(x.kind)}</span></b><small>${esc(x.device_name || x.source_ip)} · since ${when(x.start_ts)}</small></div><span>${dur(x.duration_sec)}</span></div>`).join("") || `<div class="muted">Nobody.</div>`}</div>
      <h3 style="margin-top:16px">Recent logins</h3><div class="tbl"><table><tr><th>User</th><th>Type</th><th>From</th><th>When</th><th class="r">Length</th></tr>${d.login_history.slice(0, 20).map((x) =>
      `<tr><td>${esc(x.user)}</td><td>${x.kind.includes("Failed") ? `<span class="pill bad">${esc(x.kind)}</span>` : esc(x.kind)}</td><td>${esc(x.device_name ? `${x.device_name} (${x.source_ip})` : x.source_ip)}</td><td>${when(x.start_ts)}</td><td class="r">${x.active ? "now" : dur(x.duration_sec)}</td></tr>`).join("")}</table></div></div>` });
    out.push({ key: "cpu", html: `<div class="card"><h3>Using the CPU</h3><table><tr><th>Process</th><th>Service</th><th class="r">CPU</th><th class="r">RAM</th></tr>${d.cpu_procs.slice(0, 10).map((p) =>
      `<tr><td>${esc(p.name)}</td><td class="muted">${esc(p.service)}</td><td class="r">${p.cpu_pct.toFixed(1)}%</td><td class="r">${p.mem_pct.toFixed(1)}%</td></tr>`).join("")}</table></div>` });
    if (d.gpu_procs.length) out.push({ key: "gpu", html: `<div class="card"><h3>Using the GPU</h3><table><tr><th>Process</th><th>Service</th><th class="r">VRAM</th></tr>${d.gpu_procs.map((p) =>
      `<tr><td>${esc(p.name)}</td><td class="muted">${esc(p.service)}</td><td class="r">${Math.round(p.vram_mb)} MB</td></tr>`).join("")}</table></div>` });
    if (d.docker_stats.length) out.push({ key: "dock", html: `<div class="card"><h3>Containers</h3><table><tr><th>Name</th><th class="r">CPU</th><th class="r">Memory</th><th class="r">Net I/O</th></tr>${d.docker_stats.map((c) =>
      `<tr><td>${esc(c.name)}</td><td class="r">${esc(c.cpu_pct)}</td><td class="r">${esc(c.mem_usage)}</td><td class="r">${esc(c.net_io)}</td></tr>`).join("")}</table></div>` });
  } else if (S.tab === "network") {
    const n = d.snmp;
    if (d.monitor?.daemon_running) out.push({ key: "wifi", html: wifiCard(d.monitor) });
    out.push({ key: "snmp", html: `<div class="card"><h3>Since boot</h3><table>
      <tr><td class="muted">TCP segments in / out</td><td class="r">${n.tcp_in.toLocaleString()} / ${n.tcp_out.toLocaleString()}</td></tr>
      <tr><td class="muted">TCP retransmits</td><td class="r">${n.tcp_retrans.toLocaleString()} (${n.tcp_out ? ((n.tcp_retrans / n.tcp_out) * 100).toFixed(2) : 0}%)</td></tr>
      <tr><td class="muted">Open TCP connections</td><td class="r">${n.tcp_curr_estab}</td></tr>
      <tr><td class="muted">UDP in / out / errors</td><td class="r">${n.udp_in.toLocaleString()} / ${n.udp_out.toLocaleString()} / ${n.udp_err}</td></tr></table></div>` });
    out.push({ key: "ifaces", html: `<div class="card"><h3>Interfaces</h3><div class="tbl"><table><tr><th>Name</th><th class="r">Received</th><th class="r">Sent</th><th class="r">Errors</th><th class="r">Drops</th></tr>${d.interfaces.map((i) =>
      `<tr><td>${esc(i.name)}</td><td class="r">${bytes(i.rx_bytes)}</td><td class="r">${bytes(i.tx_bytes)}</td><td class="r">${i.rx_errors + i.tx_errors}</td><td class="r">${i.rx_drops + i.tx_drops}</td></tr>`).join("")}</table></div></div>` });
    out.push({ key: "conns", html: `<div class="card" style="grid-column:1/-1"><h3>Connections</h3><div class="tbl"><table><tr><th>Proto</th><th>State</th><th>Local</th><th>Remote</th><th>Process</th><th class="r">RTT</th></tr>${d.connections.slice(0, 60).map((c) =>
      `<tr><td>${esc(c.proto)}</td><td>${esc(c.state)}</td><td>${esc(c.local_addr)}:${esc(c.local_port)}</td><td>${esc(c.peer_name || c.remote_addr)}:${esc(c.remote_port)}</td><td class="muted">${esc(c.process)}</td><td class="r">${c.rtt_ms != null ? c.rtt_ms + " ms" : ""}</td></tr>`).join("")}</table></div></div>` });
  } else if (S.tab === "usb") {
    const devs = d.connected.filter((x) => !x.is_hub);
    out.push({ key: "devs", html: `<div class="card" style="grid-column:1/-1"><h3>Connected</h3><div class="tbl"><table><tr><th>Device</th><th>Maker</th><th>Type</th><th>Speed</th><th>ID</th></tr>${devs.map((x) =>
      `<tr><td>${esc(x.name)}</td><td class="muted">${esc(x.manufacturer)}</td><td>${esc(x.device_class)}</td><td class="muted">${esc(x.speed)}</td><td><code>${esc(x.vendor_id)}:${esc(x.product_id)}</code></td></tr>`).join("") || `<tr><td class="muted" colspan="5">No USB devices.</td></tr>`}</table></div></div>` });
    if (d.events_24h.length) out.push({ key: "events", html: `<div class="card" style="grid-column:1/-1"><h3>Last 24 hours</h3><table>${d.events_24h.slice(0, 30).map((e) =>
      `<tr><td>${when(e.timestamp)}</td><td><span class="pill ${e.action === "connected" ? "ok" : ""}">${esc(e.action)}</span></td><td>${esc(e.name)}</td><td class="muted">${esc(e.port)}</td></tr>`).join("")}</table></div>` });
  }
  return out;
}

function render() {
  if (S.tab !== "storage" || !S.loaded || !current()) storageTab.close();
  renderHosts();
  const h = current();
  $("#welcome").hidden = !!h; $("#deck").hidden = !h;
  if (!h) return;
  renderTop();
  const banner = $("#banner");
  if (S.loaded && !S.online) banner.innerHTML = `<div class="banner err">Lost the connection. Showing the last values. ${esc(S.error)}</div>`;
  else if (S.tab !== "control" && S.viewErr) banner.innerHTML = `<div class="banner err">${esc(S.viewErr)}</div>`;
  else if (S.tab === "health" && S.os[h.id] === "linux" && S.views.health && !S.views.health.monitor?.daemon_running)
    banner.innerHTML = `<div class="banner warn">For 24-hour temperature history, install the optional monitor on this host: <code>helpers/linux/install-monitor.sh</code> (no sudo).</div>`;
  else banner.innerHTML = "";
  const view = $("#view");
  if (!S.loaded) {
    view.innerHTML = S.error
      ? `<div class="card"><h3>Can't reach ${esc(h.name)}</h3><p>${esc(S.error)}</p>${h.target !== "local" ? `<p class="muted small">Hostdeck runs <code>ssh ${esc(h.target)}</code>. Check that the host is on and awake, and that <code>ssh ${esc(h.target)}</code> works in a terminal without a password prompt.</p>` : ""}<button data-act="refresh">Try again</button></div>`
      : `<div class="card"><div class="muted">Connecting…</div></div>`;
    view.dataset.mode = "msg";
    return;
  }
  if (view.dataset.mode !== S.tab) { view.innerHTML = ""; view.dataset.mode = S.tab; }
  if (S.tab === "storage") {
    view.style.opacity = 1;
    storageTab.open(view, h, S.os[h.id]);
  } else if (S.tab === "control") {
    if (!view.children.length) view.innerHTML = `<div class="stats"></div><div class="cards"></div>`;
    const { stats, cards } = controlCards();
    patch(view.children[0], stats); patch(view.children[1], cards);
    view.style.opacity = S.online ? 1 : 0.55;
  } else {
    if (!view.children.length) view.innerHTML = `<div class="cards"></div>`;
    patch(view.children[0], viewCards());
  }
}

// ---------- host editor ----------
function openEditor(h) {
  S.editing = h || null;
  const f = $("#editor-form");
  $("#editor-title").textContent = h ? `Edit ${h.name}` : "Add a host";
  f.name.value = h?.name || ""; f.target.value = h?.target || "";
  f.services.value = (h?.services || []).join(" ");
  f.checks.value = (h?.checks || []).map((c) => `${c.name} = ${c.url}`).join("\n");
  $("#remove-host").hidden = !h;
  $("#test-result").innerHTML = "Uses your own SSH config and keys. <code>local</code> is this computer, without SSH.";
  $("#editor").showModal();
}
$("#editor-form").addEventListener("submit", async (e) => {
  e.preventDefault();
  const f = e.target;
  const checks = f.checks.value.split("\n").map((l) => l.trim()).filter(Boolean).map((l) => {
    const i = l.indexOf("="); return i > 0 ? { name: l.slice(0, i).trim(), url: l.slice(i + 1).trim() } : { name: l, url: l };
  });
  const h = { ...(S.editing || { id: crypto.randomUUID() }), name: f.name.value.trim(), target: f.target.value.trim(),
    services: f.services.value.split(/[\s,]+/).filter(Boolean), checks };
  const before = S.cfg.hosts;
  S.cfg.hosts = S.editing ? before.map((x) => (x.id === h.id ? h : x)) : [...before, h];
  if (!(await saveHosts())) { S.cfg.hosts = before; return; }
  $("#editor").close();
  delete S.os[h.id];
  if (!S.editing || S.cfg.selected === h.id) { S.cfg.selected = null; select(h.id); } else render();
});

// ---------- events ----------
document.addEventListener("click", async (e) => {
  const el = e.target.closest("[data-act]"); if (!el || el.tagName === "INPUT" || el.tagName === "SELECT") return;
  const a = el.dataset.act, h = current(), s = S.status;
  switch (a) {
    case "select": select(el.dataset.id); break;
    case "add-host": openEditor(null); break;
    case "edit-host": openEditor(h); break;
    case "close-editor": $("#editor").close(); break;
    case "remove-host":
      if (await confirmBox(`Remove ${S.editing.name}?`, "It's only removed from Hostdeck. Nothing changes on the host or in your SSH config.", "Remove")) {
        S.cfg.hosts = S.cfg.hosts.filter((x) => x.id !== S.editing.id);
        if (S.cfg.selected === S.editing.id) S.cfg.selected = S.cfg.hosts[0]?.id || null;
        $("#editor").close(); await saveHosts();
        Object.assign(S, { status: null, online: false, loaded: false, error: "", tab: "control", views: {} });
        render(); poll();
      } else $("#editor").showModal();
      break;
    case "test-host": {
      const t = $("#editor-form").target.value.trim(), out = $("#test-result");
      out.textContent = "Testing…";
      const r = await api("/api/test", { target: t }).catch((e2) => ({ ok: false, error: e2.message }));
      out.textContent = r.ok ? `Connected: ${r.out}` : r.error || "Failed.";
      break;
    }
    case "refresh":
      poll();
      if (S.tab === "storage") storageTab.refresh();
      else if (S.tab !== "control") loadView(true);
      break;
    case "tab": S.tab = el.dataset.tab; S.viewErr = ""; render(); loadView(false); break;
    case "lock-button":
      if (s.seat !== "user") act("Log in", ["login"], "Logged in. The screen is locked.");
      else act(s.locked ? "Unlock" : "Lock", [s.locked ? "unlock" : "lock"]);
      break;
    case "mute": act("Mute", ["mute"]); break;
    case "login": act("Log in", ["login"], "Logged in. The screen is locked."); break;
    case "lock": act("Lock", ["lock"]); break;
    case "unlock": act("Unlock", ["unlock"]); break;
    case "media": act("Media", ["media", el.dataset.key]); break;
    case "profile": act("Power mode", ["profile", el.dataset.key]); break;
    case "open": openLink(); break;
    case "notify": sendMessage(); break;
    case "quit-browser":
      if (await confirmBox(`Quit ${BROWSERS[S.browser]}?`, `This closes every window and tab of that browser on ${h.name}.`, "Quit")) act("Quit browser", ["quit-browser", S.browser]);
      break;
    case "sleep":
      if (await confirmBox(`Put ${h.name} to sleep?`, "You may not be able to wake it from here.", "Sleep")) act("Sleep", ["sleep"], "Sleep requested.");
      break;
    case "shutdown":
      if (await confirmBox(`Shut down ${h.name}?`, "Everything running on it stops and unsaved work is lost. You can't turn it back on from here.", "Shut down")) act("Shut down", ["shutdown"], "Shutdown requested.");
      break;
    case "docker": act(`${el.dataset.verb} ${el.dataset.name}`, ["docker", el.dataset.verb, el.dataset.name], `${el.dataset.name}: ${el.dataset.verb} done.`); break;
    case "service": act(`${el.dataset.verb} ${el.dataset.name}`, ["service", el.dataset.verb, el.dataset.name], `${el.dataset.name}: ${el.dataset.verb} done.`); break;
  }
});
document.addEventListener("change", (e) => {
  const el = e.target, a = el.dataset.act;
  if (a === "volume" || a === "brightness") { S.holdSlider = Date.now() + 4000; act(a, [a, String(el.value)]); }
  else if (a === "night" || a === "dnd" || a === "awake") act(a, [a, el.checked ? "on" : "off"]);
  else if (a === "unlock-first") { S.unlockFirst = el.checked; localStorage.setItem("hd-unlock", el.checked ? "1" : "0"); }
  else if (a === "browser") { S.browser = el.value; localStorage.setItem("hd-browser", el.value); render(); }
});
document.addEventListener("input", (e) => {
  const el = e.target;
  if (el.type === "range") { S.holdSlider = Date.now() + 4000; el.nextElementSibling.textContent = `${el.value}%`; }
});
document.addEventListener("keydown", (e) => {
  if (e.key !== "Enter") return;
  if (e.target.dataset.enter === "open") openLink();
  if (e.target.dataset.enter === "notify") sendMessage();
});

function resolveLink(raw) {
  const t = raw.trim(); if (!t) return null;
  if (/^https?:\/\//i.test(t)) return t;
  if (!/\s/.test(t) && t.includes(".")) return "https://" + t;
  return "https://www.youtube.com/results?search_query=" + encodeURIComponent(t);
}
async function openLink() {
  const inp = $("#link"), url = resolveLink(inp.value);
  if (!url) return;
  if (await act("Open link", ["open", url, S.browser, S.unlockFirst && can("unlock") ? "1" : "0"], `Opened on ${current().name}.`)) inp.value = "";
}
async function sendMessage() {
  const inp = $("#msg"), t = inp.value.trim();
  if (!t) return;
  if (await act("Message", ["notify", t, "Message from Hostdeck"], "Message sent.")) inp.value = "";
}

// ---------- start ----------
(async () => {
  if (!(await loadHosts())) return;
  render(); poll(); pingOthers();
  setInterval(pingOthers, 30000);
})();
