(() => {
  const COL_LABELS = {
    cicitoon: "CiciToon",
    mihoyo_official: "miHoYo 공식",
    hi3_swimsuit: "HI3 수영복",
  };
  const VIEW_MODES = ["albedo", "lighting", "detail", "lit"];
  const VIEW_MODE_LABELS = {
    albedo: "Albedo Only",
    lighting: "Lighting Only",
    detail: "Detail Lighting",
    lit: "Final Lit",
  };

  const state = {
    liveMode: false,
    metrics: null,
    marmoset: null,
    pipeline: "raw",
    pair: "b_after",
    keyOn: true,
    skyOn: true,
    viewMode: "lit",
    cmpMode: "curtain",
    collection: "all",
    slug: "furina",
    view: "face",
    splitPct: 50,
    zoom: 1.0,
    panX: 0,
    panY: 0,
    diffGain: 5,
    diffStyle: "heatmap",
    blinkAuto: true,
    blinkShowRight: false,
    spaceHold: false,
    sortKey: "fgMAE",
    sortDir: "desc",
    marmosetCache: new Map(),
    pixelCache: new Map(),
    blinkTimer: null,
    currentLeftUrl: "",
    currentRightUrl: "",
  };

  const $ = (sel) => document.querySelector(sel);
  const esc = (s) =>
    String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

  function effectiveCombo() {
    if (state.pipeline === "agx" || state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face" || state.viewMode === "albedo") {
      return "k1_s1";
    }
    return `k${state.keyOn ? 1 : 0}_s${state.skyOn ? 1 : 0}`;
  }

  function effectivePipeline() {
    if (state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face" || state.viewMode === "albedo") {
      return "raw";
    }
    return state.pipeline;
  }

  function activeDatasetKey() {
    if (state.pair === "b_before") return "raw_before_k1_s1";
    if (state.pair === "bef_after") return "before_vs_after_k1_s1";
    if (state.pair === "after_face") return "after_vs_face_toon_k1_s1";
    if (state.pair === "b_face") return "blender_vs_face_toon_k1_s1";
    if (state.pipeline === "agx") return "agx_after_k1_s1";
    return `raw_after_${effectiveCombo()}`;
  }

  function imgUrl(side, pipeline, combo, mode, slug, view) {
    const ext = state.liveMode ? "png" : "webp";
    const prefix = state.liveMode ? "captures" : "shots/matrix";
    if (mode === "albedo") {
      return `${prefix}/${side}/raw/albedo/${slug}_${view}.${ext}`;
    }
    return `${prefix}/${side}/${pipeline}/${combo}/${mode}/${slug}_${view}.${ext}`;
  }

  function pairSides() {
    if (state.pair === "b_before") return ["blender", "godot_before", "Blender 4.3", "Godot Before (Pass 1)"];
    if (state.pair === "bef_after") return ["godot_before", "godot_after", "Godot Before (Pass 1)", "Godot After (Pass 3)"];
    if (state.pair === "after_face") return ["godot_after", "godot_face_toon", "Godot Parity (OFF)", "Godot Face+ (Runtime Toon)"];
    if (state.pair === "b_face") return ["blender", "godot_face_toon", "Blender 4.3", "Godot Face+ (Runtime Toon)"];
    const pipeLbl = effectivePipeline() === "agx" ? "AgX" : "Raw";
    return ["blender", "godot_after", `Blender 4.3 (${pipeLbl})`, `Godot After (${pipeLbl})`];
  }

  function getChar(slug) {
    return (state.metrics?.characters || []).find((c) => c.slug === slug) || null;
  }

  function getMetric(dsKey, mode, slug, view) {
    const arr = state.metrics?.datasets?.[dsKey]?.modes?.[mode]?.shots || [];
    return arr.find((x) => x.slug === slug && x.view === view) || null;
  }

  function filteredShots() {
    const chars = (state.metrics?.characters || []).filter(
      (c) => state.collection === "all" || c.collection === state.collection
    );
    const out = [];
    for (const c of chars) {
      for (const v of ["front", "face", "back"]) out.push({ char: c, slug: c.slug, view: v });
    }
    return out;
  }

  async function probeMarmosetSlot(slug, view) {
    const key = `${slug}_${view}`;
    if (state.marmosetCache.has(key)) return state.marmosetCache.get(key);
    const slot = (state.marmoset?.slots || []).find((s) => s.slug === slug && s.view === view);
    const candidates = [
      slot?.expectedPathWebp || `shots/marmoset/${slug}_${view}.webp`,
      slot?.expectedPathPng || `shots/marmoset/${slug}_${view}.png`,
    ];
    for (const url of candidates) {
      try {
        const res = await fetch(url, { method: "HEAD" });
        if (res.ok) {
          state.marmosetCache.set(key, url);
          return url;
        }
      } catch {
        // Missing drop-in slot stays in placeholder mode.
      }
    }
    state.marmosetCache.set(key, null);
    return null;
  }

  async function loadPixels(url) {
    if (state.pixelCache.has(url)) {
      const val = state.pixelCache.get(url);
      state.pixelCache.delete(url);
      state.pixelCache.set(url, val);
      return val;
    }
    const img = await new Promise((resolve, reject) => {
      const el = new Image();
      el.crossOrigin = "anonymous";
      el.onload = () => resolve(el);
      el.onerror = reject;
      el.src = url;
    });
    const c = document.createElement("canvas");
    c.width = img.naturalWidth;
    c.height = img.naturalHeight;
    const ctx = c.getContext("2d", { willReadFrequently: true });
    ctx.drawImage(img, 0, 0);
    const entry = { w: c.width, h: c.height, data: ctx.getImageData(0, 0, c.width, c.height).data };
    if (state.pixelCache.size >= 24) {
      const firstKey = state.pixelCache.keys().next().value;
      state.pixelCache.delete(firstKey);
    }
    state.pixelCache.set(url, entry);
    return entry;
  }

  function renderKpis() {
    const k = activeDatasetKey();
    const s = state.metrics.datasets[k]?.modes?.[state.viewMode]?.summary;
    const sLit = state.metrics.datasets.raw_after_k1_s1.modes.lit.summary;
    const bLit = state.metrics.datasets.raw_before_k1_s1.modes.lit.summary;
    const mPop = state.marmoset?.populatedCount || 0;
    const mTot = state.marmoset?.totalSlots || 30;
    const cards = [
      ["캐릭터 / 샷", `${state.metrics.characters.length}종 / ${state.metrics.shotCount}샷`, `활성: ${k} · ${VIEW_MODE_LABELS[state.viewMode]}`, false],
      ["fgMAE (0~1)", `${s.fgMAE.toFixed(4)}`, `255기준 ${s.fgMAE255.toFixed(2)} (Before ${bLit.fgMAE.toFixed(3)}→${sLit.fgMAE.toFixed(3)})`, false],
      ["SSIM 유사도", `${s.ssim.toFixed(4)}`, `Before Lit ${bLit.ssim.toFixed(4)} → ${sLit.ssim.toFixed(4)}`, false],
      ["Silhouette IoU", `${s.iou.toFixed(4)}`, `bgDiff ${s.bgDiff.toFixed(4)}`, false],
      ["dRGB / dL / HueAng", `${s.dRGB.toFixed(4)} / ${s.dL.toFixed(4)} / ${s.hueAng.toFixed(2)}°`, `채도 오차 dS ${s.dS.toFixed(4)}`, false],
      ["Marmoset 슬롯", `${mPop} / ${mTot}`, mPop > 0 ? "실제 샷 활성" : "Drop-In 대기 (Toolbag 미설치)", mPop === 0],
    ];
    $("#kpi-grid").innerHTML = cards
      .map(
        ([label, val, sub, warn]) => `
        <div class="kpi-card">
          <div class="kpi-label">${esc(label)}</div>
          <div class="kpi-value">${esc(val)}</div>
          <div class="kpi-sub${warn ? " warn" : ""}">${esc(sub)}</div>
        </div>`
      )
      .join("");
    $("#headline-pill").textContent = `${VIEW_MODE_LABELS[state.viewMode]} · fgMAE ${s.fgMAE.toFixed(4)}`;
  }

  function syncControlStates() {
    const combo = effectiveCombo();
    $("#combo-badge").textContent = combo;

    const lightsLocked =
      state.pipeline === "agx" || state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face" || state.viewMode === "albedo";
    const kBtn = $("#toggle-key");
    const sBtn = $("#toggle-sky");
    kBtn.disabled = lightsLocked;
    sBtn.disabled = lightsLocked;
    kBtn.classList.toggle("active", lightsLocked ? true : state.keyOn);
    sBtn.classList.toggle("active", lightsLocked ? true : state.skyOn);

    $("#pipeline-tabs").querySelectorAll("button").forEach((b) => {
      const dis = state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face";
      b.disabled = dis && b.dataset.pipeline === "agx";
      b.classList.toggle("active", b.dataset.pipeline === effectivePipeline());
    });
    $("#pair-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.pair === state.pair));
    $("#viewmode-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.viewmode === state.viewMode));
    $("#cmpmode-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", state.pair !== "3way" && b.dataset.cmpmode === state.cmpMode));
    $("#view-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.view === state.view));
    $("#collection-filters").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.col === state.collection));
    $("#zoom-readout").textContent = `${state.zoom.toFixed(1)}×`;

    const sub = $("#sub-toolbar");
    if (state.pair !== "3way" && state.cmpMode === "diff") {
      sub.hidden = false;
      sub.innerHTML = `
        <strong>Diff 배율:</strong>
        ${[1, 3, 5, 10]
          .map((g) => `<button type="button" class="toggle-btn${state.diffGain === g ? " active" : ""}" data-gain="${g}">${g}×</button>`)
          .join("")}
        <strong style="margin-left:8px;">표시:</strong>
        <button type="button" class="toggle-btn${state.diffStyle === "rgb" ? " active" : ""}" data-dstyle="rgb">RGB 절대값</button>
        <button type="button" class="toggle-btn${state.diffStyle === "heatmap" ? " active" : ""}" data-dstyle="heatmap">히트맵</button>`;
      sub.querySelectorAll("[data-gain]").forEach((btn) =>
        btn.addEventListener("click", () => {
          state.diffGain = Number(btn.dataset.gain);
          syncControlStates();
          drawDiffCanvas();
        })
      );
      sub.querySelectorAll("[data-dstyle]").forEach((btn) =>
        btn.addEventListener("click", () => {
          state.diffStyle = btn.dataset.dstyle;
          syncControlStates();
          drawDiffCanvas();
        })
      );
    } else if (state.pair !== "3way" && state.cmpMode === "blink") {
      sub.hidden = false;
      sub.innerHTML = `
        <button type="button" class="toggle-btn${state.blinkAuto ? " active" : ""}" id="blink-auto-btn">${state.blinkAuto ? "자동 깜빡임 ON (600ms)" : "자동 깜빡임 일시정지"}</button>
        <span style="color:var(--muted);"><code>Space</code> 키를 누르고 있는 동안 즉시 반전됩니다.</span>`;
      $("#blink-auto-btn").addEventListener("click", () => {
        state.blinkAuto = !state.blinkAuto;
        syncControlStates();
        restartBlinkTimer();
      });
    } else {
      sub.hidden = true;
      sub.innerHTML = "";
    }
  }

  function applyZoomTransform() {
    document.querySelectorAll(".zoom-layer").forEach((el) => {
      el.style.transform = `translate(${state.panX}px, ${state.panY}px) scale(${state.zoom})`;
    });
    $("#zoom-readout").textContent = `${state.zoom.toFixed(1)}×`;
  }

  function clampPan(frameW, frameH) {
    const minX = frameW * (1 - state.zoom);
    const minY = frameH * (1 - state.zoom);
    state.panX = Math.max(minX, Math.min(0, state.panX));
    state.panY = Math.max(minY, Math.min(0, state.panY));
  }

  function resetZoom() {
    state.zoom = 1.0;
    state.panX = 0;
    state.panY = 0;
    applyZoomTransform();
  }

  function setSplitPct(pct) {
    state.splitPct = Math.max(0, Math.min(100, pct));
    document.querySelectorAll(".curtain-overlay").forEach((ov) => {
      ov.style.clipPath = `inset(0 ${100 - state.splitPct}% 0 0)`;
    });
    document.querySelectorAll(".curtain-handle").forEach((hd) => {
      hd.style.left = `${state.splitPct}%`;
    });
  }

  function updatePixelInspector(u, v, leftUrl, rightUrl) {
    if (u < 0 || u > 1 || v < 0 || v > 1) return;
    const lp = state.pixelCache.get(leftUrl);
    const rp = state.pixelCache.get(rightUrl);
    if (!lp || !rp) return;
    const x = Math.max(0, Math.min(lp.w - 1, Math.floor(u * lp.w)));
    const y = Math.max(0, Math.min(lp.h - 1, Math.floor(v * lp.h)));
    const rx = Math.max(0, Math.min(rp.w - 1, Math.floor(u * rp.w)));
    const ry = Math.max(0, Math.min(rp.h - 1, Math.floor(v * rp.h)));
    const li = (y * lp.w + x) * 4;
    const ri = (ry * rp.w + rx) * 4;
    const lr = lp.data[li] / 255, lg = lp.data[li + 1] / 255, lb = lp.data[li + 2] / 255;
    const rr = rp.data[ri] / 255, rg = rp.data[ri + 1] / 255, rb = rp.data[ri + 2] / 255;
    const lLum = lr * 0.2126 + lg * 0.7152 + lb * 0.0722;
    const rLum = rr * 0.2126 + rg * 0.7152 + rb * 0.0722;
    const dr = rr - lr, dg = rg - lg, db = rb - lb;
    const mae = (Math.abs(dr) + Math.abs(dg) + Math.abs(db)) / 3;
    const box = $("#pixel-inspector");
    box.querySelector(".pi-coord").textContent = `XY (${x}, ${y})`;
    box.querySelector(".pi-left").textContent = `L: ${lr.toFixed(3)},${lg.toFixed(3)},${lb.toFixed(3)} (${lp.data[li]},${lp.data[li + 1]},${lp.data[li + 2]}) L=${lLum.toFixed(3)}`;
    box.querySelector(".pi-right").textContent = `R: ${rr.toFixed(3)},${rg.toFixed(3)},${rb.toFixed(3)} (${rp.data[ri]},${rp.data[ri + 1]},${rp.data[ri + 2]}) L=${rLum.toFixed(3)}`;
    box.querySelector(".pi-delta").textContent = `Δ(${dr >= 0 ? "+" : ""}${dr.toFixed(3)},${dg >= 0 ? "+" : ""}${dg.toFixed(3)},${db >= 0 ? "+" : ""}${db.toFixed(3)}) MAE=${mae.toFixed(3)}`;
  }

  function wireViewportInteractions(frame, { isCurtain = false, leftUrl, rightUrl } = {}) {
    let mode = null; // "curtain" | "pan"
    let startX = 0, startY = 0, startPanX = 0, startPanY = 0;

    frame.addEventListener("wheel", (e) => {
      e.preventDefault();
      const rect = frame.getBoundingClientRect();
      const mx = e.clientX - rect.left;
      const my = e.clientY - rect.top;
      const prevZoom = state.zoom;
      const factor = e.deltaY < 0 ? 1.2 : 1 / 1.2;
      state.zoom = Math.max(1.0, Math.min(8.0, state.zoom * factor));
      const ratio = state.zoom / prevZoom;
      state.panX = mx - (mx - state.panX) * ratio;
      state.panY = my - (my - state.panY) * ratio;
      clampPan(rect.width, rect.height);
      applyZoomTransform();
    }, { passive: false });

    frame.addEventListener("pointerdown", (e) => {
      const rect = frame.getBoundingClientRect();
      const relX = ((e.clientX - rect.left) / rect.width) * 100;
      if (isCurtain && (state.zoom <= 1.01 || Math.abs(relX - state.splitPct) < 6 || e.target.classList.contains("curtain-handle"))) {
        mode = "curtain";
        setSplitPct(relX);
      } else if (state.zoom > 1.01) {
        mode = "pan";
        startX = e.clientX;
        startY = e.clientY;
        startPanX = state.panX;
        startPanY = state.panY;
      } else if (isCurtain) {
        mode = "curtain";
        setSplitPct(relX);
      }
      if (mode) frame.setPointerCapture(e.pointerId);
    });

    frame.addEventListener("pointermove", (e) => {
      const rect = frame.getBoundingClientRect();
      if (mode === "curtain") {
        setSplitPct(((e.clientX - rect.left) / rect.width) * 100);
      } else if (mode === "pan") {
        state.panX = startPanX + (e.clientX - startX);
        state.panY = startPanY + (e.clientY - startY);
        clampPan(rect.width, rect.height);
        applyZoomTransform();
      }
      const lx = (e.clientX - rect.left - state.panX) / state.zoom;
      const ly = (e.clientY - rect.top - state.panY) / state.zoom;
      updatePixelInspector(lx / rect.width, ly / rect.height, leftUrl || state.currentLeftUrl, rightUrl || state.currentRightUrl);
    });

    const stop = () => { mode = null; };
    frame.addEventListener("pointerup", stop);
    frame.addEventListener("pointercancel", stop);
  }

  async function drawDiffCanvas() {
    const canvas = $("#diff-canvas");
    if (!canvas) return;
    try {
      const [lp, rp] = await Promise.all([loadPixels(state.currentLeftUrl), loadPixels(state.currentRightUrl)]);
      canvas.width = lp.w;
      canvas.height = lp.h;
      const ctx = canvas.getContext("2d");
      const out = ctx.createImageData(lp.w, lp.h);
      const gain = state.diffGain;
      const heat = state.diffStyle === "heatmap";
      const d = out.data;
      for (let i = 0; i < lp.data.length; i += 4) {
        const dr = Math.abs(lp.data[i] - rp.data[i]);
        const dg = Math.abs(lp.data[i + 1] - rp.data[i + 1]);
        const db = Math.abs(lp.data[i + 2] - rp.data[i + 2]);
        if (heat) {
          const t = Math.min(1, ((dr + dg + db) / (3 * 255)) * gain);
          d[i] = Math.round(Math.min(1, t * 2.2) * 255);
          d[i + 1] = Math.round(Math.min(1, t < 0.5 ? t * 2.0 : 2.0 - t * 2.0) * 255);
          d[i + 2] = Math.round(Math.max(0, 1.0 - t * 2.0) * 0.6 * 255);
        } else {
          d[i] = Math.min(255, dr * gain);
          d[i + 1] = Math.min(255, dg * gain);
          d[i + 2] = Math.min(255, db * gain);
        }
        d[i + 3] = 255;
      }
      ctx.putImageData(out, 0, 0);
    } catch {
      // Ignore transient load errors during rapid switching
    }
  }

  function updateBlinkFrame() {
    const ov = $("#blink-left-layer");
    const lbl = $("#blink-state-lbl");
    if (!ov) return;
    const showRight = state.spaceHold ? !state.blinkShowRight : state.blinkShowRight;
    ov.style.opacity = showRight ? "0" : "1";
    if (lbl) {
      const [, , lLbl, rLbl] = pairSides();
      lbl.textContent = showRight ? rLbl : lLbl;
    }
  }

  function restartBlinkTimer() {
    if (state.blinkTimer) {
      clearInterval(state.blinkTimer);
      state.blinkTimer = null;
    }
    if (state.pair !== "3way" && state.cmpMode === "blink" && state.blinkAuto) {
      state.blinkTimer = setInterval(() => {
        state.blinkShowRight = !state.blinkShowRight;
        updateBlinkFrame();
      }, 600);
    }
  }

  function renderThumbStrip() {
    const list = filteredShots();
    if (!list.some((x) => x.slug === state.slug && x.view === state.view) && list.length) {
      state.slug = list[0].slug;
      state.view = list[0].view;
    }
    const dsKey = activeDatasetKey();
    const pipe = effectivePipeline();
    const combo = effectiveCombo();
    const mode = state.viewMode;
    $("#thumb-strip").innerHTML = list
      .map((item) => {
        const m = getMetric(dsKey, mode, item.slug, item.view);
        const active = item.slug === state.slug && item.view === state.view;
        const src = imgUrl("godot_after", pipe, combo, mode, item.slug, item.view);
        return `<button type="button" class="thumb-btn${active ? " active" : ""}" data-slug="${esc(item.slug)}" data-view="${esc(item.view)}">
          <img src="${esc(src)}" alt="${esc(item.slug)} ${esc(item.view)}" loading="lazy" />
          <span class="tname">${esc(item.slug)}·${esc(item.view === "back" ? "B" : item.view === "face" ? "Fa" : "F")}</span>
          <span class="tmae">${m ? m.fgMAE.toFixed(3) : ""}</span>
        </button>`;
      })
      .join("");
    $("#thumb-strip").querySelectorAll(".thumb-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.slug = btn.dataset.slug;
        state.view = btn.dataset.view;
        refreshAll();
      });
    });
    const act = $("#thumb-strip").querySelector(".thumb-btn.active");
    if (act) act.scrollIntoView({ behavior: "smooth", inline: "center", block: "nearest" });
  }

  function stepShot(delta) {
    const list = filteredShots();
    if (!list.length) return;
    const idx = list.findIndex((x) => x.slug === state.slug && x.view === state.view);
    const next = (idx + delta + list.length) % list.length;
    state.slug = list[next].slug;
    state.view = list[next].view;
    refreshAll();
  }

  async function renderStage() {
    const ch = getChar(state.slug);
    if (!ch) return;
    const v = state.view;
    const shot = ch.shots[v];
    const ratioCls = v === "face" ? "face-ratio" : "portrait-ratio";
    const pipe = effectivePipeline();
    const combo = effectiveCombo();
    const dsKey = activeDatasetKey();
    const [lSide, rSide, lLbl, rLbl] = pairSides();

    state.currentLeftUrl = imgUrl(lSide, pipe, combo, state.viewMode, ch.slug, v);
    state.currentRightUrl = imgUrl(rSide, pipe, combo, state.viewMode, ch.slug, v);

    $("#stage-subtitle").textContent = `${ch.display_name} · ${v.toUpperCase()} (${shot.width}×${shot.height}, FOV ${shot.fov_v_deg.toFixed(1)}°) · ${VIEW_MODE_LABELS[state.viewMode]} · ${pipe.toUpperCase()} / ${combo}`;

    const body = $("#stage-body");
    if (state.pair === "3way") {
      const mUrl = await probeMarmosetSlot(ch.slug, v);
      const bUrl = imgUrl("blender", pipe, combo, state.viewMode, ch.slug, v);
      const gUrl = imgUrl("godot_after", pipe, combo, state.viewMode, ch.slug, v);
      state.currentLeftUrl = bUrl;
      state.currentRightUrl = gUrl;
      const marmosetContent = mUrl
        ? `<img src="${esc(mUrl)}" alt="Marmoset ${esc(ch.slug)} ${esc(v)}" />`
        : `<div class="marmoset-placeholder">
            <strong>Marmoset 슬롯 대기 중</strong>
            <span>이미지 투입 시 자동 활성화됩니다.</span>
            <div class="spec-box">path: shots/marmoset/${esc(ch.slug)}_${esc(v)}.webp\nsize: ${shot.width}x${shot.height}\nfov_v: ${shot.fov_v_deg.toFixed(3)} deg\npos: [${shot.cam_pos.map((n) => n.toFixed(3)).join(", ")}]\ntgt: [${shot.cam_target.map((n) => n.toFixed(3)).join(", ")}]</div>
          </div>`;
      body.innerHTML = `<div class="grid-3way">
        <div class="shot-card"><header><span>Blender 4.3 (${pipe.toUpperCase()})</span><span class="badge">${esc(VIEW_MODE_LABELS[state.viewMode])}</span></header><img src="${esc(bUrl)}" alt="Blender" /></div>
        <div class="shot-card"><header><span>Marmoset Toolbag</span><span class="badge">${mUrl ? "Active" : "Drop-In Slot"}</span></header>${marmosetContent}</div>
        <div class="shot-card"><header><span>Godot 4.7.2 After (${pipe.toUpperCase()})</span><span class="badge">${esc(combo)}</span></header><img src="${esc(gUrl)}" alt="Godot After" /></div>
      </div>`;
      Promise.all([loadPixels(bUrl), loadPixels(gUrl)]).catch(() => {});
    } else if (state.cmpMode === "curtain") {
      body.innerHTML = `<div class="viewport-frame ${ratioCls}" id="curtain-vp">
        <div class="zoom-layer"><img src="${esc(state.currentRightUrl)}" alt="${esc(rLbl)}" /></div>
        <div class="curtain-overlay" style="clip-path: inset(0 ${100 - state.splitPct}% 0 0);">
          <div class="zoom-layer"><img src="${esc(state.currentLeftUrl)}" alt="${esc(lLbl)}" /></div>
        </div>
        <div class="curtain-handle" style="left:${state.splitPct}%;"></div>
        <div class="vp-labels"><span>${esc(lLbl)}</span><span>${esc(rLbl)}</span></div>
      </div>`;
      applyZoomTransform();
      wireViewportInteractions($("#curtain-vp"), { isCurtain: true });
      Promise.all([loadPixels(state.currentLeftUrl), loadPixels(state.currentRightUrl)]).catch(() => {});
    } else if (state.cmpMode === "side") {
      body.innerHTML = `<div class="side-grid">
        <div class="side-pane"><header><span>${esc(lLbl)}</span><span>${esc(VIEW_MODE_LABELS[state.viewMode])}</span></header>
          <div class="viewport-frame ${ratioCls}" id="side-l"><div class="zoom-layer"><img src="${esc(state.currentLeftUrl)}" alt="${esc(lLbl)}" /></div></div>
        </div>
        <div class="side-pane"><header><span>${esc(rLbl)}</span><span>${esc(combo)}</span></header>
          <div class="viewport-frame ${ratioCls}" id="side-r"><div class="zoom-layer"><img src="${esc(state.currentRightUrl)}" alt="${esc(rLbl)}" /></div></div>
        </div>
      </div>`;
      applyZoomTransform();
      wireViewportInteractions($("#side-l"));
      wireViewportInteractions($("#side-r"));
      Promise.all([loadPixels(state.currentLeftUrl), loadPixels(state.currentRightUrl)]).catch(() => {});
    } else if (state.cmpMode === "blink") {
      body.innerHTML = `<div class="viewport-frame ${ratioCls}" id="blink-vp">
        <div class="zoom-layer"><img src="${esc(state.currentRightUrl)}" alt="${esc(rLbl)}" /></div>
        <div class="zoom-layer" id="blink-left-layer"><img src="${esc(state.currentLeftUrl)}" alt="${esc(lLbl)}" /></div>
        <div class="vp-labels"><span id="blink-state-lbl">${esc(lLbl)}</span><span>Space 반전</span></div>
      </div>`;
      applyZoomTransform();
      updateBlinkFrame();
      wireViewportInteractions($("#blink-vp"));
      Promise.all([loadPixels(state.currentLeftUrl), loadPixels(state.currentRightUrl)]).catch(() => {});
    } else if (state.cmpMode === "diff") {
      body.innerHTML = `<div class="viewport-frame ${ratioCls}" id="diff-vp">
        <div class="zoom-layer"><canvas id="diff-canvas"></canvas></div>
        <div class="vp-labels"><span>|${esc(lLbl)} − ${esc(rLbl)}| × ${state.diffGain}</span><span>${state.diffStyle === "heatmap" ? "Heatmap" : "RGB"}</span></div>
      </div>`;
      applyZoomTransform();
      wireViewportInteractions($("#diff-vp"));
      drawDiffCanvas();
    } else if (state.cmpMode === "quad") {
      body.innerHTML = `<div class="quad-grid">${VIEW_MODES.map((m) => {
        const lu = imgUrl(lSide, m === "albedo" ? "raw" : pipe, m === "albedo" ? "k1_s1" : combo, m, ch.slug, v);
        const ru = imgUrl(rSide, m === "albedo" ? "raw" : pipe, m === "albedo" ? "k1_s1" : combo, m, ch.slug, v);
        const ms = getMetric(dsKey, m, ch.slug, v);
        return `<div class="quad-cell" data-qmode="${m}">
          <header><span>${esc(VIEW_MODE_LABELS[m])} (더블클릭 확대)</span><span class="qstat">${ms ? `fgMAE ${ms.fgMAE.toFixed(4)} · ${ms.hueAng.toFixed(1)}°` : ""}</span></header>
          <div class="viewport-frame ${ratioCls}" data-ql="${esc(lu)}" data-qr="${esc(ru)}">
            <div class="zoom-layer"><img src="${esc(ru)}" alt="${esc(rLbl)} ${m}" /></div>
            <div class="curtain-overlay" style="clip-path: inset(0 ${100 - state.splitPct}% 0 0);">
              <div class="zoom-layer"><img src="${esc(lu)}" alt="${esc(lLbl)} ${m}" /></div>
            </div>
            <div class="curtain-handle" style="left:${state.splitPct}%;"></div>
            <div class="vp-labels"><span>${esc(lLbl)}</span><span>${esc(rLbl)}</span></div>
          </div>
        </div>`;
      }).join("")}</div>`;
      applyZoomTransform();
      body.querySelectorAll(".quad-cell").forEach((cell) => {
        const vp = cell.querySelector(".viewport-frame");
        const lu = vp.dataset.ql;
        const ru = vp.dataset.qr;
        wireViewportInteractions(vp, { isCurtain: true, leftUrl: lu, rightUrl: ru });
        Promise.all([loadPixels(lu), loadPixels(ru)]).catch(() => {});
        cell.addEventListener("dblclick", () => {
          state.viewMode = cell.dataset.qmode;
          state.cmpMode = "curtain";
          refreshAll();
        });
      });
    }

    restartBlinkTimer();

    const m = getMetric(dsKey, state.viewMode, ch.slug, v);
    const mb = getMetric("raw_before_k1_s1", state.viewMode, ch.slug, v);
    if (m) {
      const maeTxt = dsKey === "raw_after_k1_s1" && mb ? `${mb.fgMAE.toFixed(4)} → ${m.fgMAE.toFixed(4)}` : `${m.fgMAE.toFixed(4)} (${m.fgMAE255.toFixed(1)}/255)`;
      $("#shot-metrics-bar").innerHTML = [
        ["IoU", m.iou.toFixed(4)],
        ["bgDiff", m.bgDiff.toFixed(4)],
        ["fgMAE", maeTxt],
        ["allMAE", m.allMAE.toFixed(4)],
        ["dRGB", m.dRGB.toFixed(4)],
        ["dL", `${m.dL.toFixed(4)} (${m.signedDL >= 0 ? "+" : ""}${m.signedDL.toFixed(4)})`],
        ["dS", m.dS.toFixed(4)],
        ["HueAng", `${m.hueAng.toFixed(2)}°`],
        ["SSIM", m.ssim.toFixed(4)],
      ]
        .map(([k, val]) => `<div class="metric-chip">${esc(k)}<b>${esc(val)}</b></div>`)
        .join("");
    }
  }

  function renderTable() {
    const dsKey = activeDatasetKey();
    const list = state.metrics?.datasets?.[dsKey]?.modes?.[state.viewMode]?.shots || [];
    const befList = state.metrics?.datasets?.raw_before_k1_s1?.modes?.[state.viewMode]?.shots || [];
    const rows = list.map((m) => {
      const ch = getChar(m.slug);
      const mb = befList.find((x) => x.slug === m.slug && x.view === m.view);
      return {
        ...m,
        label: `${m.slug} · ${m.view}`,
        collection: ch?.collection || "",
        beforeFgMAE: mb ? mb.fgMAE : null,
      };
    });
    rows.sort((a, b) => {
      const k = state.sortKey;
      const av = a[k];
      const bv = b[k];
      const cmp = typeof av === "string" ? av.localeCompare(bv) : (av ?? 0) - (bv ?? 0);
      return state.sortDir === "asc" ? cmp : -cmp;
    });
    $("#table-subtitle").textContent = `${state.metrics.datasets[dsKey]?.label || dsKey} · ${VIEW_MODE_LABELS[state.viewMode]} (행 클릭 시 해당 샷으로 이동)`;
    $("#metrics-tbody").innerHTML = rows
      .map(
        (r) => `<tr data-slug="${esc(r.slug)}" data-view="${esc(r.view)}" class="${r.slug === state.slug && r.view === state.view ? "selected" : ""}">
          <td><strong>${esc(r.slug)}</strong> · ${esc(r.view)}</td>
          <td><span class="col-badge">${esc(COL_LABELS[r.collection] || r.collection)}</span></td>
          <td>${r.iou.toFixed(4)}</td>
          <td>${r.bgDiff.toFixed(4)}</td>
          <td class="good">${dsKey === "raw_after_k1_s1" && r.beforeFgMAE != null ? `${r.beforeFgMAE.toFixed(3)} → ` : ""}${r.fgMAE.toFixed(4)}</td>
          <td>${r.allMAE.toFixed(4)}</td>
          <td>${r.dRGB.toFixed(4)}</td>
          <td>${r.dL.toFixed(4)}</td>
          <td>${r.dS.toFixed(4)}</td>
          <td>${r.hueAng.toFixed(2)}°</td>
          <td>${r.ssim.toFixed(4)}</td>
        </tr>`
      )
      .join("");
    $("#metrics-tbody").querySelectorAll("tr").forEach((tr) => {
      tr.addEventListener("click", () => {
        state.slug = tr.dataset.slug;
        state.view = tr.dataset.view;
        refreshAll();
        $("#stage-title").scrollIntoView({ behavior: "smooth", block: "start" });
      });
    });
  }

  function refreshAll() {
    syncControlStates();
    renderKpis();
    renderThumbStrip();
    renderStage();
    renderTable();
  }

  function wireControls() {
    $("#pipeline-tabs").querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.pipeline = btn.dataset.pipeline;
        if (state.pipeline === "agx" && state.viewMode === "albedo") state.viewMode = "lit";
        refreshAll();
      })
    );
    $("#pair-tabs").querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.pair = btn.dataset.pair;
        if (state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face") state.pipeline = "raw";
        refreshAll();
      })
    );
    $("#toggle-key").addEventListener("click", () => {
      state.keyOn = !state.keyOn;
      refreshAll();
    });
    $("#toggle-sky").addEventListener("click", () => {
      state.skyOn = !state.skyOn;
      refreshAll();
    });
    $("#viewmode-tabs").querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.viewMode = btn.dataset.viewmode;
        refreshAll();
      })
    );
    $("#cmpmode-tabs").querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.cmpMode = btn.dataset.cmpmode;
        if (state.pair === "3way") state.pair = "b_after";
        refreshAll();
      })
    );
    $("#collection-filters").querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.collection = btn.dataset.col;
        refreshAll();
      })
    );
    $("#view-tabs").querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.view = btn.dataset.view;
        refreshAll();
      })
    );
    $("#prev-shot-btn").addEventListener("click", () => stepShot(-1));
    $("#next-shot-btn").addEventListener("click", () => stepShot(1));
    $("#zoom-in-btn").addEventListener("click", () => {
      state.zoom = Math.min(8.0, state.zoom * 1.25);
      applyZoomTransform();
    });
    $("#zoom-out-btn").addEventListener("click", () => {
      state.zoom = Math.max(1.0, state.zoom / 1.25);
      if (state.zoom <= 1.01) resetZoom();
      else applyZoomTransform();
    });
    $("#zoom-reset-btn").addEventListener("click", resetZoom);

    document.querySelectorAll("#metrics-table th[data-sort]").forEach((th) => {
      th.addEventListener("click", () => {
        const key = th.dataset.sort;
        if (state.sortKey === key) state.sortDir = state.sortDir === "asc" ? "desc" : "asc";
        else {
          state.sortKey = key;
          state.sortDir = "desc";
        }
        renderTable();
      });
    });

    window.addEventListener("keydown", (e) => {
      const tag = (e.target && e.target.tagName) || "";
      if (tag === "INPUT" || tag === "SELECT" || tag === "TEXTAREA") return;
      const k = e.key.toLowerCase();
      if (k === "1") { state.viewMode = "albedo"; refreshAll(); }
      else if (k === "2") { state.viewMode = "lighting"; refreshAll(); }
      else if (k === "3") { state.viewMode = "detail"; refreshAll(); }
      else if (k === "4") { state.viewMode = "lit"; refreshAll(); }
      else if (k === "q") { state.cmpMode = "curtain"; if (state.pair === "3way") state.pair = "b_after"; refreshAll(); }
      else if (k === "w") { state.cmpMode = "side"; if (state.pair === "3way") state.pair = "b_after"; refreshAll(); }
      else if (k === "e") { state.cmpMode = "blink"; if (state.pair === "3way") state.pair = "b_after"; refreshAll(); }
      else if (k === "r") { state.cmpMode = "diff"; if (state.pair === "3way") state.pair = "b_after"; refreshAll(); }
      else if (k === "t") { state.cmpMode = "quad"; if (state.pair === "3way") state.pair = "b_after"; refreshAll(); }
      else if (k === "k" && !$("#toggle-key").disabled) { state.keyOn = !state.keyOn; refreshAll(); }
      else if (k === "s" && !$("#toggle-sky").disabled) { state.skyOn = !state.skyOn; refreshAll(); }
      else if (k === "p" && state.pair !== "b_before" && state.pair !== "bef_after" && state.pair !== "after_face" && state.pair !== "b_face") {
        state.pipeline = state.pipeline === "raw" ? "agx" : "raw";
        if (state.pipeline === "agx" && state.viewMode === "albedo") state.viewMode = "lit";
        refreshAll();
      } else if (k === "0") {
        resetZoom();
      } else if (e.key === "ArrowLeft") {
        stepShot(-1);
      } else if (e.key === "ArrowRight") {
        stepShot(1);
      } else if (e.code === "Space" && state.cmpMode === "blink" && state.pair !== "3way") {
        e.preventDefault();
        if (!state.spaceHold) {
          state.spaceHold = true;
          updateBlinkFrame();
        }
      }
    });
    window.addEventListener("keyup", (e) => {
      if (e.code === "Space" && state.spaceHold) {
        state.spaceHold = false;
        updateBlinkFrame();
      }
    });
  }

  async function init() {
    try {
      const hRes = await fetch("api/health");
      if (hRes.ok) {
        const hj = await hRes.json();
        if (hj && hj.mode === "live-png") state.liveMode = true;
      }
    } catch {
      state.liveMode = false;
    }

    $("#server-mode-pill").textContent = state.liveMode ? "Live PNG · 127.0.0.1" : "Static WebP · /Experiments/";
    const metricsUrl = state.liveMode ? "metrics.json" : "data/metrics.json";
    const [mRes, msRes] = await Promise.all([fetch(metricsUrl), fetch("data/marmoset-slots.json")]);
    state.metrics = await mRes.json();
    state.marmoset = await msRes.json();

    $("#analysis-notes").innerHTML = (state.metrics.analysisNotes || []).map((t) => `<li>${esc(t)}</li>`).join("");
    $("#upstream-fixes").innerHTML = (state.metrics.upstreamFixes || []).map((t) => `<li>${esc(t)}</li>`).join("");
    wireControls();
    refreshAll();
  }

  init().catch((err) => {
    $("#stage-body").innerHTML = `<div class="marmoset-placeholder"><strong>데이터 로드 오류</strong><span>${esc(err.message)}</span></div>`;
  });
})();
