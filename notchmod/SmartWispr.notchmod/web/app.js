(() => {
  const $ = (id) => document.getElementById(id);
  const shell = $("shell");
  const waveCtx = $("waveCanvas").getContext("2d");

  const app = {
    state: "idle",
    confirmed: "",
    provisional: "",
    wpm: 0,
    duration: 0,
    bands: new Array(16).fill(0.08),
    targetBands: new Array(16).fill(0.08),
    level: 0,
    settings: { autoPaste: true, cleanupMode: "light", voiceCommands: true, language: "en-US", showLiveWaveform: true },
    history: [],
    historyTotal: 0,
    wordsToday: 0,
    devices: [],
    models: { models: [], selected: "apple", status: "idle", progress: 0 },
    query: "",
    drawerOpen: false,
    tab: "history",
    visible: true,
  };

  let rafId = null;
  let toastTimer = null;
  let pastedTimer = null;

  // Height reporting so SmartNotch sizes the card to fit.
  function reportHeight() {
    requestAnimationFrame(() => {
      const h = Math.ceil(shell.getBoundingClientRect().height) + 4;
      if (window.notch?.height) window.notch.height(h);
      else window.webkit?.messageHandlers?.notchmod?.postMessage({ type: "height", value: h });
    });
  }
  window.notchmodReportHeight = reportHeight;
  if (typeof ResizeObserver !== "undefined") new ResizeObserver(reportHeight).observe(shell);

  // Effects

  function sweep(kind) {
    const el = $("rimSweep");
    el.classList.remove("sweep-live", "sweep-done");
    void el.offsetWidth;
    el.classList.add(kind === "live" ? "sweep-live" : "sweep-done");
  }

  function burst() {
    const host = $("sparks");
    host.innerHTML = "";
    const colors = ["#34D399", "#EC4899", "#ffffff", "#8B5CF6", "#22D3EE"];
    for (let i = 0; i < 12; i++) {
      const angle = (i / 12) * Math.PI * 2 + 0.3;
      const dist = i % 2 ? 15 : 22;
      const s = document.createElement("span");
      s.className = "spark";
      s.style.background = colors[i % colors.length];
      s.style.setProperty("--dx", `${Math.cos(angle) * dist}px`);
      s.style.setProperty("--dy", `${Math.sin(angle) * dist}px`);
      s.style.animationDelay = "90ms";
      host.appendChild(s);
    }
    setTimeout(() => (host.innerHTML = ""), 900);
  }

  function toast(msg) {
    $("toastText").textContent = msg;
    $("toastBar").classList.remove("hidden");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => $("toastBar").classList.add("hidden"), 2400);
  }

  function showError(msg) {
    $("errorBar").classList.toggle("hidden", !msg);
    if (msg) $("errorText").textContent = msg;
  }

  // Waveform: violet-to-pink bars that ease toward the engine's 16 bands.
  function drawWaveform() {
    if (app.state !== "listening" || !app.visible || !app.settings.showLiveWaveform) { rafId = null; return; }
    const c = $("waveCanvas");
    const w = c.width, h = c.height;
    waveCtx.clearRect(0, 0, w, h);
    const count = 16, gap = 6, barW = (w - gap * (count - 1)) / count;
    const grad = waveCtx.createLinearGradient(0, h, 0, 0);
    grad.addColorStop(0, "#8B5CF6");
    grad.addColorStop(0.6, "#EC4899");
    grad.addColorStop(1, "#ffffff");
    waveCtx.fillStyle = grad;
    waveCtx.shadowColor = "rgba(139, 92, 246, 0.7)";
    waveCtx.shadowBlur = 6;
    const t = performance.now() / 1000;
    for (let i = 0; i < count; i++) {
      const ripple = Math.sin(t * 5.2 + i * 0.7) * 0.05;
      const cur = app.bands[i] + ((app.targetBands[i] ?? 0.1) - app.bands[i]) * 0.3;
      app.bands[i] = cur;
      const barH = Math.max(6, Math.min(1, cur + ripple) * (h - 4));
      waveCtx.beginPath();
      waveCtx.roundRect(i * (barW + gap), (h - barH) / 2, barW, barH, barW / 2);
      waveCtx.fill();
    }
    rafId = requestAnimationFrame(drawWaveform);
  }

  function ensureWaveform() {
    const on = app.state === "listening" && app.visible && app.settings.showLiveWaveform;
    if (on && !rafId) rafId = requestAnimationFrame(drawWaveform);
    if (!on && rafId) { cancelAnimationFrame(rafId); rafId = null; }
  }

  // Rendering

  const fmt = (sec) => { const s = Math.max(0, Math.floor(sec || 0)); return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`; };
  function ago(ts) {
    if (!ts) return "";
    const d = Math.max(0, Math.floor(Date.now() / 1000 - ts));
    if (d < 10) return "now";
    if (d < 60) return `${d}s`;
    if (d < 3600) return `${Math.floor(d / 60)}m`;
    if (d < 86400) return `${Math.floor(d / 3600)}h`;
    return `${Math.floor(d / 86400)}d`;
  }
  const escapeHTML = (s) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));

  function render() {
    const st = app.state;
    shell.dataset.state = st;
    const live = st === "listening" || st === "transcribing";
    $("liveBar").classList.toggle("hidden", !live);
    $("recordBtnLabel").textContent = st === "listening" ? "Done" : st === "transcribing" ? "…" : "Dictate";
    $("liveStatusText").textContent = st === "transcribing" ? "Polishing" : "Listening";
    $("cancelBtn").classList.toggle("hidden", st !== "listening");
    $("liveTimer").textContent = fmt(app.duration);
    $("liveWpm").classList.toggle("hidden", !(app.wpm > 0));
    $("liveWpm").textContent = `${app.wpm} wpm`;

    const hasText = Boolean(app.confirmed || app.provisional);
    $("liveStage").classList.toggle("hidden", !live && !hasText);
    $("confirmedText").textContent = app.confirmed ? app.confirmed + (app.provisional ? " " : "") : "";
    $("provisionalText").textContent = app.provisional || "";
    $("liveCaret").classList.toggle("hidden", !(st === "listening" && hasText));
    $("emptyPrompt").classList.toggle("hidden", hasText || st !== "listening");
    if (hasText) $("transcriptBox").scrollTop = $("transcriptBox").scrollHeight;

    // Recent chips only while idle, so the live text has the room while you speak.
    $("recallRow").classList.toggle("hidden", live || st === "pasted" || !app.history.length || app.drawerOpen);

    const s = app.settings;
    $("autoPastePill").classList.toggle("active", Boolean(s.autoPaste));
    document.querySelectorAll(".seg-btn").forEach((b) => b.classList.toggle("active", b.dataset.cleanup === fromLabel("cleanupMode", s.cleanupMode || "Light")));
    document.querySelectorAll(".tog").forEach((b) => b.classList.toggle("active", s[b.dataset.key] !== false && s[b.dataset.key] !== "false"));
    const lang = fromLabel("language", s.language || "English (US)");
    if ($("langSelect").value !== lang) $("langSelect").value = lang;
    $("wordsToday").textContent = app.wordsToday.toLocaleString();
    ensureWaveform();
    reportHeight();
  }

  function renderRecall() {
    const row = $("recallRow");
    row.innerHTML = "";
    app.history.slice(0, 3).forEach((item, i) => {
      const chip = document.createElement("button");
      chip.type = "button";
      chip.className = "recall-chip";
      chip.style.setProperty("--i", i);
      chip.title = i === 0 ? "Paste again (⌃⌥V)" : "Paste again";
      chip.innerHTML = `<svg viewBox="0 0 12 12" fill="none"><path d="M4.5 2.5L2 5l2.5 2.5M2.3 5h5.2a2.5 2.5 0 0 1 0 5H6" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/></svg><span></span>`;
      chip.querySelector("span").textContent = item.text.replace(/\n/g, " ");
      chip.addEventListener("click", () => paste(item.text, false));
      row.appendChild(chip);
    });
  }

  function filtered() {
    const terms = app.query.toLowerCase().split(/\s+/).filter(Boolean);
    if (!terms.length) return app.history;
    const fold = (s) => (s || "").normalize("NFD").replace(/\p{Diacritic}/gu, "").toLowerCase();
    return app.history.filter((it) => terms.every((t) => fold(it.text).includes(fold(t)) || fold(it.app).includes(fold(t))));
  }

  function highlight(text) {
    let html = escapeHTML(text.replace(/\n/g, " "));
    app.query.split(/\s+/).filter(Boolean).forEach((t) => {
      const safe = escapeHTML(t).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
      html = html.replace(new RegExp(`(${safe})`, "gi"), "<mark>$1</mark>");
    });
    return html;
  }

  function renderHistory() {
    const items = filtered();
    $("historyCount").textContent = app.query ? `${items.length} of ${app.history.length}` : String(app.historyTotal || app.history.length);
    const list = $("historyList");
    if (!items.length) {
      list.innerHTML = `<div class="h-empty">${app.query ? "No dictations match." : "Hold ⌥ Space anywhere to dictate."}</div>`;
      reportHeight();
      return;
    }
    list.innerHTML = "";
    items.slice(0, 40).forEach((item, i) => {
      const row = document.createElement("div");
      row.className = "h-item";
      row.style.setProperty("--i", Math.min(i, 12));
      row.innerHTML = `<div class="h-body"><div class="h-text"></div><div class="h-meta mono"></div></div>
        <div class="h-acts"><button class="h-btn" data-a="copy" type="button">Copy</button><button class="h-btn" data-a="paste" type="button">Paste</button><button class="h-btn del" data-a="del" type="button" title="Delete">✕</button></div>`;
      row.querySelector(".h-text").innerHTML = highlight(item.text);
      row.querySelector(".h-text").title = item.text;
      row.querySelector(".h-meta").textContent = [ago(item.ts), item.app, `${item.words || 0}w`].filter(Boolean).join(" · ");
      row.querySelector('[data-a="copy"]').addEventListener("click", () => copy(item.text));
      row.querySelector('[data-a="paste"]').addEventListener("click", () => paste(item.text, false));
      row.querySelector('[data-a="del"]').addEventListener("click", () => {
        row.classList.add("removing");
        setTimeout(() => fetch(`/api/history/${item.id}`, { method: "DELETE" }), 220);
      });
      list.appendChild(row);
    });
    reportHeight();
  }

  function renderSettingsLists() {
    const mic = $("micSelect");
    const selectedMic = app.settings.micDevice ?? "";
    mic.innerHTML = `<option value="">System default</option>` +
      app.devices.map((d) => `<option value="${escapeHTML(d.uid)}">${escapeHTML(d.name)}</option>`).join("");
    if (selectedMic && !app.devices.some((d) => d.uid === selectedMic)) {
      mic.insertAdjacentHTML("beforeend", `<option value="${escapeHTML(selectedMic)}">Disconnected microphone</option>`);
    }
    mic.value = selectedMic;

    const m = app.models;
    $("modelSelect").innerHTML = (m.models || []).map((x) =>
      `<option value="${x.id}" ${x.supported ? "" : "disabled"}>${escapeHTML(x.short)} · ${escapeHTML(x.size)}${x.installed ? "" : " ↓"}${x.supported ? "" : " (macOS 15)"}</option>`).join("");
    $("modelSelect").value = m.selected;

    const chosen = (m.models || []).find((x) => x.id === m.selected);
    const busy = m.status === "downloading" || m.status === "loading";
    const needsDownload = chosen && !chosen.installed && !busy;
    const failed = String(m.status || "").startsWith("failed");
    $("modelStatus").classList.toggle("hidden", !(busy || needsDownload || failed));
    $("modelStatusText").textContent = m.status === "downloading" ? `Downloading ${Math.round((m.progress || 0) * 100)}%`
      : m.status === "loading" ? "Loading on the Neural Engine…"
      : failed ? m.status.replace(/^failed: /, "")
      : "Not downloaded. Apple On-Device is used until it is.";
    $("modelBar").style.width = `${Math.round((m.progress || 0) * 100)}%`;
    $("modelBar").parentElement.classList.toggle("hidden", m.status !== "downloading");
    $("downloadBtn").classList.toggle("hidden", !needsDownload);
  }

  function moveInk() {
    const active = document.querySelector(".tab.active");
    const ink = document.querySelector(".tab-ink");
    ink.style.width = `${active.offsetWidth}px`;
    ink.style.transform = `translateX(${active.offsetLeft - 2}px)`;
  }

  // Actions

  async function post(url, body = {}) {
    try {
      const res = await fetch(url, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
      return await res.json();
    } catch (err) {
      showError(String(err));
      return null;
    }
  }

  async function toggle() {
    showError("");
    if (app.state === "listening" || app.state === "transcribing") await post("/api/stop");
    else { sweep("live"); await post("/api/start"); }
  }

  async function copy(text) {
    if (!text) return;
    try {
      if (window.notch?.copy) await window.notch.copy(text);
      else await navigator.clipboard.writeText(text);
    } catch {
      await post("/api/copy", { text });
    }
    toast("Copied");
  }

  async function paste(text, sendReturn) {
    if (!text) return;
    await post("/api/paste", { text, sendReturn });
    sweep("done");
    toast(sendReturn ? "Pasted and sent" : "Pasted");
  }

  // SmartNotch's settings show readable labels; the card works with raw values. Translate when saving.
  const LABELS = {
    speechModel: { apple: "Apple On-Device", parakeetV3: "NVIDIA Parakeet v3", parakeetUltra: "NVIDIA Parakeet Ultra",
      parakeetRedux: "Parakeet Redux (macOS 15+)", phonon2: "Phonon-2 · English (macOS 15+)", phonon25: "Phonon-2.5 (macOS 15+)",
      bark3Clean: "Bark 3 Clean · English (macOS 15+)", bark3: "Bark 3 Verbatim · English (macOS 15+)" },
    language: { "en-US": "English (US)", "en-IN": "English (India)", "en-GB": "English (UK)", "hi-IN": "Hindi",
      "es-ES": "Spanish", "fr-FR": "French", "de-DE": "German", "ja-JP": "Japanese" },
    cleanupMode: { off: "Off", light: "Light", smart: "Smart" },
  };
  const toLabel = (k, v) => LABELS[k]?.[v] ?? v;
  const fromLabel = (k, v) => {
    const table = LABELS[k];
    if (!table) return v;
    return Object.keys(table).find((raw) => table[raw] === v) ?? v;
  };

  async function updateSettings(patch) {
    const labelled = Object.fromEntries(Object.entries(patch).map(([k, v]) => [k, toLabel(k, v)]));
    Object.assign(app.settings, labelled);
    render();
    await post("/api/settings", labelled);
    if (window.notch?.settings?.set) {
      for (const [k, v] of Object.entries(labelled)) { try { await window.notch.settings.set(k, v); } catch {} }
    }
  }

  // Engine events

  function apply(ev) {
    switch (ev.type) {
      case "snapshot": {
        const s = ev.snapshot;
        Object.assign(app, {
          state: s.state || "idle", confirmed: s.confirmed || "", provisional: s.provisional || "",
          wpm: s.wpm || 0, duration: s.duration || 0, history: s.history || [], historyTotal: s.historyTotal || 0,
          wordsToday: s.wordsToday || 0, devices: s.devices || [], models: s.models || app.models,
        });
        if (s.settings) Object.assign(app.settings, s.settings);
        showError(s.error || "");
        renderRecall(); renderHistory(); renderSettingsLists();
        break;
      }
      case "status":
        app.state = ev.state || "idle";
        if (ev.state === "listening") {
          Object.assign(app, { confirmed: "", provisional: "", wpm: 0, duration: 0 });
          showError("");
          sweep("live");
        } else if (ev.state === "error") {
          showError(ev.message || "Something went wrong with the microphone or speech.");
        } else if (ev.state === "idle" && shell.dataset.state === "listening") {
          // Cancelled: clear the half-finished text.
          app.confirmed = ""; app.provisional = "";
        }
        break;
      case "levels":
        if (Array.isArray(ev.bands)) app.targetBands = ev.bands;
        app.level = Math.min(1, Math.max(0, ev.rms || 0));
        shell.style.setProperty("--level", app.level.toFixed(3));
        if (typeof ev.duration === "number") { app.duration = ev.duration; $("liveTimer").textContent = fmt(ev.duration); }
        return;
      case "partial":
        Object.assign(app, { confirmed: ev.confirmed || "", provisional: ev.provisional || "", wpm: ev.wpm || 0, duration: ev.duration || app.duration });
        break;
      case "final":
        Object.assign(app, { confirmed: ev.text || "", provisional: "", wpm: ev.wpm || 0, duration: ev.duration || 0 });
        if (ev.text) {
          app.state = "pasted";
          sweep("done");
          burst();
          toast(ev.pasted ? `Pasted into ${ev.app || "your app"} · ${ev.words} words` : `Copied · ${ev.words} words`);
          clearTimeout(pastedTimer);
          pastedTimer = setTimeout(() => {
            if (app.state === "pasted") { app.state = "idle"; app.confirmed = ""; render(); }
          }, 2200);
        }
        break;
      case "pasted":
        if (ev.ok) burst();
        break;
      case "history":
        Object.assign(app, { history: ev.items || [], historyTotal: ev.total || 0, wordsToday: ev.wordsToday || 0 });
        renderRecall(); renderHistory();
        break;
      case "devices":
        app.devices = ev.devices || [];
        if (!app.settings.micDevice && ev.selected) app.settings.micDevice = ev.selected;
        renderSettingsLists();
        break;
      case "models":
        app.models = { models: ev.models || [], selected: ev.selected, status: ev.status, progress: ev.progress };
        renderSettingsLists();
        break;
      case "hotkey":
        if (ev.enabled === false && ev.reason) showError(ev.reason);
        break;
      case "settings":
        Object.assign(app.settings, ev.settings || {});
        renderSettingsLists();
        break;
      default:
        return;
    }
    render();
  }

  function connect() {
    const es = new EventSource("/api/events");
    es.onmessage = (e) => { try { apply(JSON.parse(e.data)); } catch {} };
    es.onerror = () => { es.close(); setTimeout(connect, 1500); };
  }

  // Wiring

  $("orbBtn").addEventListener("click", toggle);
  $("recordBtn").addEventListener("click", toggle);
  $("cancelBtn").addEventListener("click", () => post("/api/cancel"));
  $("dismissErrorBtn").addEventListener("click", () => showError(""));
  $("autoPastePill").addEventListener("click", () => updateSettings({ autoPaste: !app.settings.autoPaste }));
  $("langSelect").addEventListener("change", (e) => updateSettings({ language: e.target.value }));
  $("micSelect").addEventListener("change", (e) => updateSettings({ micDevice: e.target.value }));
  $("modelSelect").addEventListener("change", (e) => updateSettings({ speechModel: e.target.value }));
  $("downloadBtn").addEventListener("click", () => post("/api/download", { model: app.models.selected }));
  document.querySelectorAll(".seg-btn").forEach((b) => b.addEventListener("click", () => updateSettings({ cleanupMode: b.dataset.cleanup })));
  document.querySelectorAll(".tog").forEach((b) => b.addEventListener("click", () => {
    const key = b.dataset.key;
    updateSettings({ [key]: !(app.settings[key] !== false && app.settings[key] !== "false") });
  }));

  $("drawerBtn").addEventListener("click", () => {
    app.drawerOpen = !app.drawerOpen;
    $("drawerBtn").setAttribute("aria-expanded", String(app.drawerOpen));
    $("studioDrawer").classList.toggle("hidden", !app.drawerOpen);
    if (app.drawerOpen) { post("/api/devices"); requestAnimationFrame(moveInk); renderHistory(); }
    render();
  });

  document.querySelectorAll(".tab").forEach((tab) => tab.addEventListener("click", () => {
    app.tab = tab.dataset.tab;
    document.querySelectorAll(".tab").forEach((t) => t.classList.toggle("active", t === tab));
    $("historyPane").classList.toggle("hidden", app.tab !== "history");
    $("settingsPane").classList.toggle("hidden", app.tab !== "settings");
    if (app.tab === "settings") post("/api/models");
    moveInk();
    reportHeight();
  }));

  $("searchInput").addEventListener("input", (e) => { app.query = e.target.value.trim(); renderHistory(); });
  $("exportBtn").addEventListener("click", async () => {
    const md = await fetch("/api/export").then((r) => r.text()).catch(() => "");
    if (md) { await copy(md); toast("History copied as Markdown"); }
  });

  const live = () => [app.confirmed, app.provisional].filter(Boolean).join(" ").trim();
  $("copyLiveBtn").addEventListener("click", () => copy(live()));
  $("pasteLiveBtn").addEventListener("click", () => paste(live(), false));
  $("sendLiveBtn").addEventListener("click", () => paste(live(), true));

  if (window.notch?.on) {
    document.documentElement.classList.add("in-notch");
    // Follow SmartNotch's own accent, so the card looks like part of the notch rather than a separate app.
    const applyTheme = (t) => {
      const hex = t && (t.accentColorHex || t.accent);
      if (!hex || !/^#[0-9a-f]{6}$/i.test(hex)) return;
      const root = document.documentElement.style;
      root.setProperty("--violet", hex);
      root.setProperty("--violet-soft", `color-mix(in srgb, ${hex} 55%, white)`);
    };
    try {
      const t = typeof window.notch.theme === "function" ? window.notch.theme() : window.notch.theme;
      Promise.resolve(t).then(applyTheme).catch(() => {});
    } catch {}
    window.notch.on("theme", applyTheme);
    window.notch.on("visible", (vis) => { app.visible = Boolean(vis); ensureWaveform(); if (vis) reportHeight(); });
    window.notch.on("settings", (vals) => {
      if (vals && typeof vals === "object") { Object.assign(app.settings, vals); post("/api/settings", vals); render(); }
    });
  }

  setInterval(() => { if (app.drawerOpen && app.tab === "history") renderHistory(); }, 60000);
  render();
  connect();
})();
