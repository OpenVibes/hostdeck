"use strict";

const storageTab = (() => {
  let active;
  function close() {
    active?.dispose();
    active = null;
  }
  function open(view, host, os) {
    if (os !== "linux") {
      close();
      view.innerHTML = '<div class="card">Storage cleaning works on Linux hosts for now.</div>';
      return;
    }
    if (active?.id === host.id && view.contains(active.root)) return;
    close();
    active = createStorage(view, host);
    active.refresh();
  }
  return { open, close, refresh: () => active?.refresh() };
})();

function storageSize(n) {
  if (n == null) return "Unknown size";
  const units = ["B", "KB", "MB", "GB", "TB", "PB"];
  let i = 0;
  while (n >= 1000 && i < units.length - 1) { n /= 1000; i++; }
  return `${n.toFixed(i < 2 || n >= 100 ? 0 : 1)} ${units[i]}`;
}

function storageAge(at) {
  if (!at) return "unknown";
  const seconds = Date.now() / 1000 - at;
  for (const [unit, length] of [["year", 31536000], ["month", 2592000], ["day", 86400], ["hour", 3600], ["minute", 60]]) {
    const n = Math.floor(seconds / length);
    if (n > 0) return `${n} ${unit}${n === 1 ? "" : "s"} ago`;
  }
  return "just now";
}

function storagePhase(job) {
  const count = job.files || 0;
  const files = count >= 1e6 ? (count / 1e6).toFixed(1) + " M" : count.toLocaleString();
  if (job.phase === "walk") return `Reading ${job.current || "folders"} · ${files} files`;
  if (job.phase === "clean") return `Cleaning ${job.current || ""} · ${job.done} of ${job.total} done`;
  if (job.phase === "purge") return `Deleting ${job.current || "trash"}`;
  const labels = { starting: "Starting", checks: "Checking usage", models: "Checking models", docker: "Checking Docker",
    disks: "Reading disks", hints: "Checking system caches", "purging old trash": "Purging old trash" };
  return labels[job.phase] || job.phase;
}

// Lay each row along the short side while adding a tile improves its worst aspect ratio.
function storageTiles(nodes, w, h) {
  const tiles = [], queue = nodes.filter(n => n.s > 0).sort((a, b) => b.s - a.s);
  const scale = w * h / queue.reduce((n, v) => n + v.s, 0);
  let x = 0, y = 0;
  while (queue.length) {
    const vertical = w >= h, side = Math.min(w, h);
    let area = 0, best = Infinity, count = 0;
    for (const n of queue) {
      const next = area + n.s * scale;
      const depth = next / side;
      const ratio = Math.max(queue[0].s * scale / depth ** 2, depth ** 2 / (n.s * scale));
      if (count && ratio > best) break;
      area = next; best = ratio; count++;
    }
    const depth = area / side;
    let offset = 0;
    for (const node of queue.splice(0, count)) {
      const span = node.s * scale / depth;
      tiles.push({ node, x: vertical ? x : x + offset, y: vertical ? y + offset : y,
        w: vertical ? depth : span, h: vertical ? span : depth });
      offset += span;
    }
    if (vertical) { x += depth; w -= depth; } else { y += depth; h -= depth; }
  }
  return tiles;
}

function createStorage(view, host) {
  const root = document.createElement("div");
  root.className = "storage";
  view.replaceChildren(root);
  const size = storageSize;
  let info, result, job, outcome, timer, checked, disposed = false, busy = false, error = "";
  let page = "overview", section = "projects", entries = [], trail = [], tiles = [];
  let selected = new Set(), cancelPending = false;
  const blocked = i => i.in_use || i.flags.includes("in-use");
  const frees = i => i.frees ?? i.size;
  const sum = rows => rows.reduce((n, i) => n + frees(i), 0);
  const chosen = () => result.items.filter(i => selected.has(i.id) && !blocked(i))
    .sort((a, b) => Number(b.action === "purge") - Number(a.action === "purge"));
  const rows = id => result.items.filter(i => i.section === id).sort((a, b) => frees(b) - frees(a));
  const running = () => job?.state === "running";
  const dialog = document.createElement("dialog");
  dialog.className = "storage-sheet";
  document.body.append(dialog);
  const observer = new ResizeObserver(drawMap);
  const visible = () => !disposed && !document.hidden;
  function schedule() {
    clearTimeout(timer);
    if (visible() && running() && !busy) timer = setTimeout(() => perform(checkJob, true), 1000);
  }
  document.addEventListener("visibilitychange", schedule);
  function dispose() {
    disposed = true;
    clearTimeout(timer);
    observer.disconnect();
    dialog.remove();
    document.removeEventListener("visibilitychange", schedule);
  }

  async function call(op, fields = {}) {
    if (disposed) throw new Error("Tab closed.");
    const r = await api("/api/storage", { id: host.id, op, ...fields });
    if (!r.ok) throw new Error(r.error);
    return r.data;
  }
  async function perform(work, polling = false) {
    if (disposed || busy) return;
    clearTimeout(timer);
    busy = true; error = "";
    if (!polling) render();
    try { await work(); }
    catch (e) { error = e.message; }
    finally {
      busy = false;
      if (cancelPending && running() && !disposed) {
        cancelPending = false;
        start("cancel");
      } else {
        cancelPending = false;
        render();
        schedule();
      }
    }
  }
  async function loadEntries() {
    if (page === "trash" || page === "history") entries = (await call(page)).entries;
  }
  async function load(reset) {
    const data = await call("info");
    info = data;
    job = data.job;
    if (!outcome && job && !running() && (job.op !== "scan" || job.error)) outcome = job;
    if (data.last || reset) {
      const scan = await call("result");
      if (scan.items) {
        // A restore can leave an outdated trash row in the saved scan.
        scan.items = scan.items.filter(i => i.action !== "purge" || info.trash.count);
        for (const i of scan.items) if (i.action === "purge") i.size = i.frees = info.trash.size;
        if (reset || scan.scanned_at !== result?.scanned_at || scan.cleaned_at !== result?.cleaned_at) {
          selected = new Set(scan.items.filter(i => i.selected && !blocked(i)).map(i => i.id));
          trail = scan.map.length === 1 && scan.map[0].c ? [scan.map[0]] : [];
        }
        result = scan;
      } else result = null;
    } else result = null;
    await loadEntries();
  }
  function refresh() { return perform(() => load(false)); }
  async function accept(next) {
    job = next;
    if (running()) return;
    outcome = job;
    result = null;
    await load(true);
  }
  async function checkJob() {
    if (!visible()) return;
    let next = await call("poll");
    if (!next.state) next = (await call("job")).job;
    else if (next.state === "running" && Date.now() / 1000 - next.updated > 20 && checked !== next.updated) {
      next = (await call("job")).job;
      checked = next?.updated;
    }
    await accept(next);
  }
  function start(op, fields) {
    if (running() && op !== "cancel") return;
    if (op !== "cancel") { outcome = null; checked = null; }
    perform(async () => accept((await call(op, fields)).job));
    root.scrollIntoView({ block: "start" });
  }

  const btn = (key, text, value = "", cls = "ghost", disabled = false) =>
    `<button type="button" data-storage="${key}" data-value="${esc(value)}" class="${cls}" ${disabled ? "disabled" : ""}>${esc(text)}</button>`;
  const bar = f => `<div class="bar"><i style="width:${Math.max(0, Math.min(100, f * 100))}%"></i></div>`;
  const safety = i => `<span class="pill ${i.safety === "safe" ? "ok" : i.safety === "review" ? "review" : "bad"}">${esc(i.safety[0].toUpperCase() + i.safety.slice(1))}</span>`;
  const path = i => i.display || i.paths?.join(" · ") || i.path || "";
  function locationLine(i) {
    const p = path(i);
    return p ? `<div class="st-path" title="${esc(p)}"><span>${esc(p.slice(0, -20))}</span><span>${esc(p.slice(-20))}</span></div>` : "";
  }
  function header() {
    const last = info.last;
    return `<div class="card">
      <div class="btns"><b>Storage</b><span class="spacer"></span>
      ${btn("page", "Overview", "overview", page === "overview" ? "on" : "ghost")}
      ${btn("page", `Trash · ${info.trash.count}`, "trash", page === "trash" ? "on" : "ghost")}
      ${btn("page", "History", "history", page === "history" ? "on" : "ghost")}
      ${btn("settings", "Settings", "", "ghost", busy || running())}</div>
      ${info.disks.map(d => `<div class="btns"><b>${esc(d.mount)}</b><span class="muted small">${esc(d.device)} · ${esc(d.fs)}</span>
      <span class="spacer"></span>${size(d.used)} used of ${size(d.size)} · ${size(d.free)} free</div>${bar(d.used / d.size)}`).join("")}
      <div class="btns"><span class="muted">${running() ? esc(storagePhase(job)) : last
        ? `Last scanned ${storageAge(last.scanned_at)} · took ${Math.round(last.took)} s`
        : "Scan folder sizes, build files, caches and models. No file contents leave the host."}</span><span class="spacer"></span>
      ${running() ? btn("cancel", "Cancel", "", "danger", busy) : btn("scan", "Scan", "", "primary", busy)}</div>
      ${running() ? bar(job.progress) : ""}</div>`;
  }
  function outcomes(data) {
    const lines = (data.outcomes || data.items || []).map(i => `<div class="${i.ok ? "muted" : "st-warn"}">
      ${i.ok ? esc(i.action || "Restored") : "Skipped"} · ${esc(i.title || i.id)} ${esc(i.display)}
      ${i.size != null ? " · " + size(i.size) : ""} ${esc(i.reason)}</div>`);
    for (const id of data.missing || []) lines.push(`<div>Skipped ${esc(id)} · Missing from the last scan</div>`);
    return `${data.freed != null ? `Freed ${size(data.freed)} · ${size(data.trashed || 0)} to trash` : ""}
      <div class="small">${lines.join("")}</div>`;
  }
  function notice() {
    if (!outcome) return "";
    const data = outcome.result;
    return `<div class="card" role="status"><div class="btns"><b>${esc(outcome.op)} · ${esc(outcome.state)}</b>
      <span class="spacer"></span>${btn("dismiss", "Dismiss")}</div>
      ${esc(outcome.error)}${data ? outcome.op === "scan" ? `${esc(data.items)} items found` : outcomes(data) : ""}</div>`;
  }
  function summary() {
    return result.sections.map(s => {
      const list = rows(s.id);
      return `<button data-storage="section" data-value="${esc(s.id)}" aria-pressed="${section === s.id}">
        <span>${esc(s.title)}</span><b>${size(sum(list))}</b>
        <small>${size(sum(list.filter(i => selected.has(i.id))))} selected</small></button>`;
    }).join("");
  }
  function row(i) {
    const more = [i.detail, i.restore && "Restore · " + i.restore, i.note, i.in_use && "In use by " + i.in_use,
      i.used_by?.length && "Used by " + i.used_by.join(", "), ...(i.sample || [])].filter(Boolean);
    return `<div class="st-row">
      <input type="checkbox" data-item="${esc(i.id)}" aria-label="${esc(i.title)}" ${blocked(i) ? "disabled" : selected.has(i.id) ? "checked" : ""}>
      <details><summary><span class="st-title">${esc(i.title)}</span> ${safety(i)}
      ${i.flags.map(f => `<span class="pill">${esc(f)}</span>`).join(" ")}
      ${locationLine(i)}
      ${i.in_use ? `<div class="small st-warn">In use by ${esc(i.in_use)}</div>` : ""}
      ${i.linked ? `<div class="small muted">${size(i.size)} total · ${size(i.linked)} shared by hard links. Frees about ${size(frees(i))} alone, more when the other links go.</div>` : ""}
      </summary><div class="small st-detail">${more.map(t => `<div>${esc(t)}</div>`).join("")}
      ${i.command ? `<code>${esc(i.command)}</code>` : ""}</div></details>
      <div class="st-amount"><b>${size(frees(i))}</b><div class="small muted">Last used ${storageAge(i.last_used)}</div></div></div>`;
  }
  function list() {
    const groups = new Map();
    for (const i of rows(section)) {
      if (!groups.has(i.group)) groups.set(i.group, []);
      groups.get(i.group).push(i);
    }
    const d = result.docker;
    const trashLink = section === "system" && info.trash.count && !rows(section).some(i => i.action === "purge");
    return `<div class="card"><div class="btns"><b>${esc(result.sections.find(s => s.id === section).title)}</b>
      <span class="spacer"></span>${btn("safe", "Select all safe")}${btn("none", "Select none")}</div>
      ${section === "docker" && d ? `<div class="muted">${Number(d.volumes)} volumes · ${size(d.volumes_size)} · ${esc(d.note)}</div>` : ""}
      ${trashLink ? btn("page", "Hostdeck trash · " + size(info.trash.size), "trash") : ""}
      ${Array.from(groups, ([name, items]) => `<section><h3>${esc(name)}</h3>${items.map(row).join("")}</section>`).join("") || "No items found."}</div>`;
  }
  function hints() {
    const lock = result.locked_files;
    return `${lock.count ? `<div class="muted small">${Number(lock.count)} locked files · ${size(lock.size)} counted only</div>` : ""}
      ${result.hints.length ? `<div class="card"><h3>Needs sudo</h3>Run it in a terminal on ${esc(info.host)}.
      ${result.hints.map((i, index) => `<div class="st-hint"><b>${esc(i.title)} · ${size(i.size)}</b>
      <div class="small muted">${esc(i.detail)}</div><div class="btns"><code>${esc(i.command)}</code>
      <span class="spacer"></span>${btn("copy", "Copy", index)}</div></div>`).join("")}</div>` : ""}`;
  }

  function mapCard() {
    return result.map.length ? `<div class="card"><div class="btns"><b>Space map</b>
      ${btn("up", "All folders", 0)}${trail.map((n, i) => " / " + btn("up", n.n, i + 1)).join("")}
      <span class="spacer"></span>${size(trail.at(-1)?.s ?? result.total)}</div>
      <div class="st-map"></div></div>` : "";
  }
  function drawMap() {
    const map = $(".st-map", root);
    if (!map || !map.clientWidth) return;
    tiles = storageTiles(trail.at(-1)?.c || result.map, map.clientWidth, map.clientHeight);
    map.innerHTML = tiles.map(({node, x, y, w, h}, index) => {
      const label = [...trail, node].map(n => n.n).join("/") + " · " + size(node.s);
      return `<button data-storage="tile" data-value="${index}" title="${esc(label)}" aria-label="${esc(label)}"
        ${node.other || !node.c?.length ? "disabled" : ""} style="left:${x}px;top:${y}px;width:${w}px;height:${h}px;--tile:${node.other ? "#333948" : ["#185762","#354879","#255949","#674465","#685633","#493b77"][index % 6]}">
        ${w > 52 && h > 21 ? `<b>${esc(node.n)}</b>${h > 42 ? `<small>${size(node.s)}</small>` : ""}` : ""}</button>`;
    }).join("");
  }
  function totals(items) {
    const trash = sum(items.filter(i => i.action === "trash"));
    return { now: size(sum(items) - trash), later: size(trash), total: size(sum(items)) };
  }
  function footer() {
    const items = chosen(), t = totals(items);
    return `<span>${items.length} items selected · frees ${t.now} now · ${t.later} to trash</span>
      <span class="spacer"></span>${btn("review", "Review & clean…", "", "primary", !items.length || busy || running())}`;
  }
  function otherPage() {
    if (page === "history") return `<div class="card"><h3>History</h3>${entries.map(e =>
      `<section><b>${esc(e.op)} · ${when(e.at)}</b><div>${outcomes(e)}</div></section>`).join("") || "No history yet."}</div>`;
    return `<div class="card"><div class="btns"><b>Hostdeck trash · ${size(info.trash.size)}</b><span class="spacer"></span>
      ${btn("purge", "Empty Hostdeck’s trash", "", "danger", busy || running() || !entries.length)}</div>
      ${entries.map(e => `<section><div class="btns"><b>${esc(e.title)} · ${size(e.size)}</b>
        <span class="muted">Frees in ${Math.max(0, Math.ceil((e.expires - Date.now()/1000)/86400))} days</span>
        <span class="spacer"></span>${btn("restore", "Put back", e.id, "ghost", busy || running())}
        ${btn("purge", "Delete now", e.id, "danger", busy || running())}</div>${locationLine(e)}</section>`).join("") || "Trash is empty."}</div>`;
  }
  function render() {
    if (disposed) return;
    observer.disconnect();
    const overview = page === "overview";
    root.innerHTML = (info ? header() : "") + (error ? `<div class="banner err">${esc(error)} ${btn("retry", "Retry")}</div>` : "")
      + notice() + (!info ? busy ? "Loading storage…" : "" : !overview ? otherPage() : !result ? "" :
        `<div class="st-grid">${summary()}</div>${list()}${mapCard()}${hints()}<div class="st-footer btns">${footer()}</div>`);
    const map = $(".st-map", root);
    if (map) observer.observe(map);
  }
  function sheet(title, content, confirm, submit) {
    dialog.innerHTML = `<form><h2>${esc(title)}</h2>${content}<div class="dialog-actions">
      <button type="button" class="ghost">Cancel</button><span class="spacer"></span>
      <button type="submit" class="primary">${esc(confirm)}</button></div></form>`;
    const form = $("form", dialog);
    $("button[type=button]", form).onclick = () => dialog.close();
    form.onsubmit = event => {
      event.preventDefault();
      if (!form.reportValidity()) return;
      dialog.close();
      if (!disposed) submit(new FormData(form));
    };
    dialog.showModal();
  }
  function review() {
    const items = chosen(), t = totals(items);
    if (!items.length || busy || running()) return;
    const caution = items.some(i => i.safety === "caution");
    const actions = { trash: "Move to trash", delete: "Delete permanently", command: "Run Docker command", purge: "Empty trash first" };
    sheet(`Review & clean · ${host.name}`, `<div class="st-review">${items.map(i =>
      `<section><b>${esc(i.title)} · ${size(frees(i))}</b> ${safety(i)} · ${actions[i.action]}
       <div class="small muted">${esc(path(i))}</div>${i.command ? `<code>${esc(i.command)}</code>` : ""}</section>`).join("")}</div>
      <b>Frees ${t.now} now · ${t.later} to Hostdeck’s trash (restorable for ${info.trash_days} days, then freed)</b>
      ${caution ? '<label class="row"><input type="checkbox" required name="caution">I understand these may not come back</label>' : ""}`,
      `Clean ${t.total}`, data => start("clean", { ids: items.map(i => i.id), caution_ok: data.has("caution") }));
    if (caution) {
      const check = $("input", dialog), confirm = $("button[type=submit]", dialog);
      confirm.disabled = true;
      check.onchange = () => { confirm.disabled = !check.checked; };
    }
  }
  function settings() {
    const cfg = { ...info.defaults, ...current().storage };
    sheet("Storage settings", `<p>One folder per line. Use ~ for home. Changes apply to the next scan. Cleaning a parent folder can also remove skipped folders inside it.</p>
      <label>Folders to scan<textarea name="roots" required>${esc(cfg.roots.join("\n"))}</textarea></label>
      <label>Folders to skip<textarea name="exclude">${esc(cfg.exclude.join("\n"))}</textarea></label>
      <label>Stale after (days)<input name="days" type="number" min="0" required value="${Number(cfg.stale_days)}"></label>
      <label>Large files from (MB)<input name="mb" type="number" min="1" required value="${Number(cfg.large_mb)}"></label>`,
      "Save", data => perform(async () => {
        const lines = key => data.get(key).split("\n").map(p => p.trim()).filter(Boolean);
        const h = current(), before = h.storage;
        if (!lines("roots").length) throw new Error("Choose a folder to scan.");
        h.storage = { ...before, roots: lines("roots"), exclude: lines("exclude"),
          stale_days: Number(data.get("days")), large_mb: Number(data.get("mb")) };
        try {
          if (!(await saveHosts())) h.storage = before;
          else toast("Saved for the next scan.");
        } catch (e) { h.storage = before; throw e; }
      }));
  }

  root.addEventListener("change", e => {
    const id = e.target.dataset.item;
    if (!id) return;
    if (e.target.checked) selected.add(id); else selected.delete(id);
    $(".st-grid", root).innerHTML = summary();
    $(".st-footer", root).innerHTML = footer();
  });
  root.addEventListener("click", async e => {
    const button = e.target.closest("[data-storage]");
    if (!button || button.disabled) return;
    const {storage: action, value} = button.dataset;
    switch (action) {
      case "retry": refresh(); break;
      case "page":
        if (busy || page === value) break;
        page = value; entries = [];
        perform(loadEntries); break;
      case "dismiss": outcome = null; render(); break;
      case "scan": start("scan", {settings: current().storage || {}}); break;
      case "cancel":
        if (busy) cancelPending = true;
        else start("cancel");
        break;
      case "section": section = value; render(); break;
      case "safe": case "none":
        for (const i of rows(section)) {
          if (action === "none") selected.delete(i.id);
          else if (!blocked(i) && i.safety === "safe") selected.add(i.id);
        }
        render(); break;
      case "review": review(); break;
      case "settings": settings(); break;
      case "tile": trail.push(tiles[Number(value)].node); render(); break;
      case "up": trail = trail.slice(0, Number(value)); render(); break;
      case "copy":
        try { await navigator.clipboard.writeText(result.hints[Number(value)].command); toast("Copied."); }
        catch { toast("Select and copy the command manually."); }
        break;
      case "restore":
        perform(async () => {
          const r = await call("restore", {ids: [value]});
          outcome = { op: "Put back", state: r.failed.length ? "failed" : "done",
            error: r.failed.map(i => i.reason).join("\n") };
          await load(false);
        });
        break;
      case "purge": {
        const single = entries.find(i => i.id === value);
        if (value && !single) return;
        if (await confirmBox(single ? `Delete ${single.display}?` : "Empty Hostdeck’s trash?",
          `Permanently delete ${size(single?.size ?? info.trash.size)} on ${host.name}. This cannot be undone.`, "Delete now"))
          start("purge", single ? {ids: [single.id]} : {});
        break;
      }
    }
  });
  return { root, id: host.id, dispose, refresh };
}
