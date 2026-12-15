// Hostdeck site: small motion layer. Everything degrades to a static page.
(() => {
  const reduce = matchMedia("(prefers-reduced-motion: reduce)").matches;

  // Scroll reveal with a small stagger inside each section.
  const io = new IntersectionObserver((entries) => {
    for (const e of entries) {
      if (!e.isIntersecting) continue;
      e.target.classList.add("seen");
      io.unobserve(e.target);
    }
  }, { rootMargin: "0px 0px -8% 0px" });
  document.querySelectorAll("section").forEach((sec) => {
    const els = sec.matches(".reveal") ? [sec] : [...sec.querySelectorAll(".reveal")];
    els.forEach((el, i) => {
      el.style.setProperty("--d", `${Math.min(i, 6) * 70}ms`);
      io.observe(el);
    });
  });

  // Hero word: scramble into the next kind of machine.
  const words = ["Linux box", "Mac mini", "home server", "Raspberry Pi", "gaming PC", "MacBook", "whole fleet"];
  const swap = document.getElementById("swap");
  const glyphs = "abcdefghijklmnopqrstuvwxyz#%&*+=<>/";
  let wi = 0;
  function scramble(to) {
    if (reduce) { swap.textContent = to; return; }
    const from = swap.textContent, len = Math.max(from.length, to.length), start = performance.now(), dur = 520;
    (function frame(now) {
      const t = Math.min(1, (now - start) / dur);
      let out = "";
      for (let i = 0; i < len; i++) {
        const settle = (i / len) * 0.7 + 0.3;
        if (t >= settle) out += to[i] || "";
        else if (to[i] === " ") out += " ";
        else out += t < 0.05 ? (from[i] || "") : glyphs[(Math.random() * glyphs.length) | 0];
      }
      swap.textContent = out;
      if (t < 1) requestAnimationFrame(frame); else swap.textContent = to;
    })(start);
  }
  setInterval(() => { if (!document.hidden) scramble(words[++wi % words.length]); }, 2600);

  // Count-up stats.
  document.querySelectorAll("[data-count]").forEach((el) => {
    const n = +el.dataset.count;
    if (reduce || !n) return;
    const ob = new IntersectionObserver(([e]) => {
      if (!e.isIntersecting) return;
      ob.disconnect();
      const start = performance.now();
      (function f(now) {
        const t = Math.min(1, (now - start) / 600);
        el.textContent = Math.round(n * (1 - Math.pow(1 - t, 3)));
        if (t < 1) requestAnimationFrame(f);
      })(start);
    });
    ob.observe(el);
  });

  // Hero screenshot tilts toward the cursor.
  const shot = document.getElementById("hero-shot");
  if (!reduce && matchMedia("(pointer: fine)").matches) {
    addEventListener("pointermove", (e) => {
      const r = shot.getBoundingClientRect();
      if (r.bottom < 0 || r.top > innerHeight) return;
      const x = (e.clientX / innerWidth - 0.5) * 2, y = (e.clientY / innerHeight - 0.5) * 2;
      shot.style.setProperty("--ry", `${x * 3}deg`);
      shot.style.setProperty("--rx", `${4 - y * 3}deg`);
    }, { passive: true });

    // Magnetic buttons.
    document.querySelectorAll(".magnet").forEach((b) => {
      b.addEventListener("pointermove", (e) => {
        const r = b.getBoundingClientRect();
        b.style.transform = `translate(${(e.clientX - r.left - r.width / 2) * 0.18}px, ${(e.clientY - r.top - r.height / 2) * 0.25}px)`;
      });
      b.addEventListener("pointerleave", () => { b.style.transform = ""; });
    });
  }

  // Cards: a glow that follows the cursor.
  document.querySelectorAll(".card").forEach((c) => {
    c.addEventListener("pointermove", (e) => {
      const r = c.getBoundingClientRect();
      c.style.setProperty("--mx", `${e.clientX - r.left}px`);
      c.style.setProperty("--my", `${e.clientY - r.top}px`);
    });
  });

  // Feature filter.
  const filters = document.querySelectorAll(".filters button");
  filters.forEach((btn) => btn.addEventListener("click", () => {
    filters.forEach((b) => b.classList.toggle("on", b === btn));
    const f = btn.dataset.f;
    let i = 0;
    document.querySelectorAll(".card").forEach((c) => {
      const show = f === "all" || c.dataset.tags.split(" ").includes(f);
      c.classList.toggle("out", !show);
      c.classList.remove("in");
      if (show) {
        void c.offsetWidth;
        c.style.animationDelay = `${Math.min(i++, 8) * 40}ms`;
        c.classList.add("in");
      }
    });
  }));

  // Screenshot tabs.
  const tabs = document.querySelectorAll(".tabs button");
  const gimg = document.querySelector("#gallery-shot img");
  tabs.forEach((t) => t.addEventListener("click", () => {
    if (t.getAttribute("aria-selected") === "true") return;
    tabs.forEach((x) => x.setAttribute("aria-selected", String(x === t)));
    const next = new Image();
    next.src = t.dataset.src;
    gimg.classList.add("fade");
    const show = () => { gimg.src = t.dataset.src; gimg.alt = t.dataset.alt; gimg.classList.remove("fade"); };
    next.decode().then(() => setTimeout(show, reduce ? 0 : 180), show);
  }));
  tabs.forEach((t, i) => t.addEventListener("keydown", (e) => {
    if (e.key !== "ArrowRight" && e.key !== "ArrowLeft") return;
    const n = tabs[(i + (e.key === "ArrowRight" ? 1 : tabs.length - 1)) % tabs.length];
    n.focus(); n.click();
  }));

  // Launch film player overlay & fallback.
  const filmStage = document.getElementById("film-stage");
  const filmVideo = document.getElementById("film-video");
  const filmPlay = document.getElementById("film-play");
  const filmErr = document.getElementById("film-err");
  if (filmStage && filmVideo && filmPlay) {
    const fail = () => { filmStage.classList.remove("playing"); if (filmErr) filmErr.hidden = false; };
    filmPlay.addEventListener("click", () => {
      if (filmErr) filmErr.hidden = true;
      const p = filmVideo.play();
      if (p && p.catch) p.catch(fail);
    });
    filmVideo.addEventListener("play", () => filmStage.classList.add("playing"));
    filmVideo.addEventListener("ended", () => filmStage.classList.remove("playing"));
    filmVideo.addEventListener("error", fail);
    filmVideo.querySelector("source")?.addEventListener("error", fail);
  }

  // Background: hosts drifting slowly, linked when close, with packets travelling the links.
  const cv = document.getElementById("net");
  if (reduce || !cv.getContext) return;
  const ctx = cv.getContext("2d");
  let W = 0, H = 0, dpr = 1, nodes = [], packets = [];
  function resize() {
    dpr = Math.min(devicePixelRatio || 1, 2);
    W = innerWidth; H = innerHeight;
    cv.width = W * dpr; cv.height = H * dpr;
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    const count = Math.round(Math.min(46, (W * H) / 32000));
    nodes = Array.from({ length: count }, () => ({
      x: Math.random() * W, y: Math.random() * H,
      vx: (Math.random() - 0.5) * 0.18, vy: (Math.random() - 0.5) * 0.18,
      c: Math.random() < 0.5 ? "184,255,92" : "92,225,255",
    }));
    packets = [];
  }
  resize();
  addEventListener("resize", resize);
  let mouse = { x: -999, y: -999 };
  addEventListener("pointermove", (e) => { mouse = { x: e.clientX, y: e.clientY }; }, { passive: true });
  const LINK = 150;
  function tick() {
    if (!document.hidden) {
      ctx.clearRect(0, 0, W, H);
      for (const n of nodes) {
        n.x += n.vx; n.y += n.vy;
        if (n.x < -20) n.x = W + 20; if (n.x > W + 20) n.x = -20;
        if (n.y < -20) n.y = H + 20; if (n.y > H + 20) n.y = -20;
      }
      for (let i = 0; i < nodes.length; i++) {
        for (let j = i + 1; j < nodes.length; j++) {
          const a = nodes[i], b = nodes[j], d = Math.hypot(a.x - b.x, a.y - b.y);
          if (d > LINK) continue;
          ctx.strokeStyle = `rgba(150,170,200,${0.12 * (1 - d / LINK)})`;
          ctx.lineWidth = 1;
          ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y); ctx.stroke();
          if (packets.length < 14 && Math.random() < 0.0009) packets.push({ a, b, t: 0 });
        }
      }
      for (const n of nodes) {
        const near = Math.hypot(n.x - mouse.x, n.y - mouse.y) < 140;
        ctx.fillStyle = `rgba(${n.c},${near ? 0.9 : 0.45})`;
        ctx.beginPath(); ctx.arc(n.x, n.y, near ? 2.6 : 1.8, 0, Math.PI * 2); ctx.fill();
      }
      packets = packets.filter((p) => {
        p.t += 0.012;
        if (p.t >= 1 || Math.hypot(p.a.x - p.b.x, p.a.y - p.b.y) > LINK) return false;
        const x = p.a.x + (p.b.x - p.a.x) * p.t, y = p.a.y + (p.b.y - p.a.y) * p.t;
        ctx.fillStyle = `rgba(${p.a.c},.9)`;
        ctx.shadowColor = `rgba(${p.a.c},1)`; ctx.shadowBlur = 8;
        ctx.beginPath(); ctx.arc(x, y, 1.8, 0, Math.PI * 2); ctx.fill();
        ctx.shadowBlur = 0;
        return true;
      });
    }
    requestAnimationFrame(tick);
  }
  // Start after first paint so the canvas never delays it.
  if (window.requestIdleCallback) requestIdleCallback(() => requestAnimationFrame(tick));
  else setTimeout(() => requestAnimationFrame(tick), 200);
})();
