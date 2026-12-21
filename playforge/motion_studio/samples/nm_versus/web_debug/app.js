(() => {
  "use strict";

  const frame = document.getElementById("godot-frame");
  const loadingOverlay = document.getElementById("loading-overlay");
  const loadingText = document.getElementById("loading-text");
  const statusBadge = document.getElementById("status-badge");
  const fpsBadge = document.getElementById("fps-badge");
  const hudChip = document.getElementById("hud-chip");
  const eventLog = document.getElementById("event-log");

  const EZ_SLIDERS = [
    ["stiffness", "Stiffness", 0.10, 1.00, 0.01, 2],
    ["lateral_stiffness", "Lateral", 0.00, 1.00, 0.01, 2],
    ["bend_stiffness", "Bend", 0.00, 1.00, 0.01, 2],
    ["stretch_stiffness", "Stretch", 0.10, 1.00, 0.01, 2],
    ["damping", "Damping", 0.005, 0.45, 0.005, 3],
    ["local_range_scale", "Local Range", 0.20, 3.00, 0.05, 2],
    ["local_range_stiffness", "Range Stiff", 0.00, 1.00, 0.01, 2],
    ["min_normal_dist", "Min Normal m", -0.20, 0.05, 0.005, 3],
    ["max_normal_dist", "Max Normal m", 0.00, 0.35, 0.005, 3],
    ["normal_stiffness", "Normal Stiff", 0.00, 1.00, 0.02, 2],
    ["face_clearance_mm", "Face Gap mm", 1.00, 8.00, 0.25, 2],
    ["gravity_scale", "Gravity", 0.00, 2.00, 0.05, 2],
    ["wind_scale", "Wind Scale", 0.00, 2.50, 0.05, 2],
    ["tail_anti_clump", "Anti-Clump", 0.40, 1.60, 0.05, 2],
    ["tail_anti_splay", "Anti-Splay", 0.40, 1.60, 0.05, 2],
    ["bang_alpha_stiff", "Bang Alpha Stiff", 0.00, 1.00, 0.02, 2],
    ["bang_bend_stiffness", "Bang Bend", 0.20, 1.00, 0.02, 2],
    ["bang_max_bend_deg", "Bang Angle °", 2.0, 75.0, 0.5, 1],
    ["bang_lift", "Bang Lift", 0.00, 2.00, 0.05, 2],
    ["side_wisp_scale", "Side Wisp", 0.00, 1.00, 0.05, 2],
    ["iterations", "Iterations", 1, 6, 1, 0],
    ["substeps", "Substeps", 1, 4, 1, 0],
  ];

  const HAIR_SLIDERS = [
    ["bangs_opacity", "Bangs Opacity", 0.25, 1.00, 0.01, 2],
    ["wisp_opacity", "Wisp Opacity", 0.15, 1.00, 0.01, 2],
    ["wisp_softness", "Wisp Softness", 0.60, 2.20, 0.05, 2],
    ["wisp_u_cutoff", "Wisp U Split", 0.25, 0.85, 0.02, 2],
    ["rim_translucency", "Rim Glow", 0.00, 0.60, 0.02, 2],
    ["lash_opacity", "Lash Opacity", 0.15, 1.00, 0.01, 2],
    ["tip_softness", "Tip Softness", 0.00, 0.60, 0.02, 2],
  ];

  const PART_LABELS = {
    all: "전체",
    front_bang: "앞머리",
    side_hair: "옆머리",
    ponytail: "포니테일",
    tachy_hair: "타키",
  };
  const DEFAULT_ALPHA_CURVES = {
    front_bang: { fixed_end: 0.08, free_start: 0.90, mid_x: 0.48, mid_y: 0.50, free_floor: 0.12 },
    side_hair:  { fixed_end: 0.70, free_start: 0.96, mid_x: 0.83, mid_y: 0.50, free_floor: 0.18 },
    ponytail:   { fixed_end: 0.10, free_start: 0.58, mid_x: 0.32, mid_y: 0.42, free_floor: 0.05 },
    tachy_hair: { fixed_end: 0.10, free_start: 0.68, mid_x: 0.38, mid_y: 0.46, free_floor: 0.08 },
  };
  const CURVE_PRESETS = {
    root_lock:   { fixed_end: 0.32, free_start: 0.72, mid_x: 0.52, mid_y: 0.48, free_floor: 0.06 },
    free_sway:   { fixed_end: 0.04, free_start: 0.42, mid_x: 0.22, mid_y: 0.36, free_floor: 0.02 },
    strong_lock: { fixed_end: 0.55, free_start: 0.92, mid_x: 0.74, mid_y: 0.58, free_floor: 0.22 },
    linear:      { fixed_end: 0.05, free_start: 0.95, mid_x: 0.50, mid_y: 0.50, free_floor: 0.05 },
  };
  const OLD_HAIR_DEFAULTS = {
    bangs_opacity: [0.80, 1.00],
    wisp_opacity: [0.64, 1.00],
    wisp_softness: [1.28, 1.00],
    tip_softness: [0.22, 0.00],
  };

  function evalAlphaCurve(t, curve) {
    const fe = Math.max(0, Math.min(0.92, Number(curve?.fixed_end ?? 0.10)));
    const fs = Math.max(fe + 0.04, Math.min(1.0, Number(curve?.free_start ?? 0.75)));
    const fl = Math.max(0, Math.min(0.95, Number(curve?.free_floor ?? 0.08)));
    if (t <= fe) return 1.0;
    if (t >= fs) return fl;
    const u = (t - fe) / (fs - fe);
    const uMid = Math.max(0.08, Math.min(0.92, (Number(curve?.mid_x ?? 0.5 * (fe + fs)) - fe) / (fs - fe)));
    const yMid = Math.max(0.04, Math.min(0.96, (Number(curve?.mid_y ?? 0.5 * (1.0 + fl)) - fl) / Math.max(1.0 - fl, 0.01)));
    const px = Math.log(0.5) / Math.log(uMid);
    const s = Math.pow(Math.max(0, Math.min(1, u)), px);
    const h = Math.max(0, Math.min(1, 1.0 - (3.0 * s * s - 2.0 * s * s * s)));
    const py = Math.log(yMid) / Math.log(0.5);
    return fl + (1.0 - fl) * Math.pow(h, py);
  }

  function sanitizeCurve(cv, base) {
    const fe = Math.max(0, Math.min(0.92, Number(cv.fixed_end ?? base.fixed_end)));
    const fs = Math.max(fe + 0.04, Math.min(1.0, Number(cv.free_start ?? base.free_start)));
    const mx = Math.max(fe + 0.01, Math.min(fs - 0.01, Number(cv.mid_x ?? base.mid_x)));
    const my = Math.max(0, Math.min(1.0, Number(cv.mid_y ?? base.mid_y)));
    const fl = Math.max(0, Math.min(0.95, Number(cv.free_floor ?? base.free_floor)));
    return {
      fixed_end: Number(fe.toFixed(3)),
      free_start: Number(fs.toFixed(3)),
      mid_x: Number(mx.toFixed(3)),
      mid_y: Number(my.toFixed(3)),
      free_floor: Number(fl.toFixed(3)),
    };
  }

  const WIND_SLIDERS = [
    ["strength", "Strength", 0.00, 3.00, 0.05, 2],
    ["azimuth_deg", "Azimuth °", -180, 180, 1, 0],
    ["elevation_deg", "Elevation °", -45, 60, 1, 0],
    ["gust", "Gust Amp", 0.00, 1.50, 0.05, 2],
    ["freq", "Turb. Freq Hz", 0.5, 12.0, 0.1, 1],
  ];

  const WIND_PRESETS = {
    calm:  { strength: 0.00, azimuth_deg: 20, elevation_deg: 10, gust: 0.45, freq: 4.2 },
    breeze:{ strength: 0.85, azimuth_deg: 35, elevation_deg: 8,  gust: 0.40, freq: 3.2 },
    gale:  { strength: 2.10, azimuth_deg: 88, elevation_deg: 5,  gust: 0.55, freq: 5.5 },
    storm: { strength: 2.85, azimuth_deg: -60, elevation_deg: 32, gust: 1.05, freq: 8.2 },
  };

  let manifestClips = [];
  let activeChar = "eve";
  let clothTarget = "both";
  let activePart = "all";
  let activeCategory = "ALL";
  let lastState = null;
  let userSeeking = false;
  let frameReady = false;
  const cmdBacklog = [];
  const logs = [];
  const profSamples = []; // {frame, ez, anim}
  const TUNING_STORAGE_KEY = "ms_tuning_state_v1";
  let bootAutoLoaded = false;
  const partCurves = structuredClone(DEFAULT_ALPHA_CURVES);
  let dragCurveHandle = null;
  let lastCurveSendMs = 0;

  function setTuningStatus(msg) {
    const el = document.getElementById("tuning-status");
    if (el) el.textContent = msg;
    logEvent("TUNING " + msg);
  }

  function migrateHairParamsV1ToV2(hp) {
    const out = { ...(hp || {}) };
    for (const [k, [oldVal, newVal]] of Object.entries(OLD_HAIR_DEFAULTS)) {
      if (out[k] !== undefined && Math.abs(Number(out[k]) - oldVal) < 1e-5) {
        out[k] = newVal;
      }
    }
    return out;
  }

  function collectTuningSnapshot() {
    const partParams = {};
    if (lastState?.part_params) {
      for (const [pk, pv] of Object.entries(lastState.part_params)) {
        partParams[pk] = {
          enabled: pv.enabled,
          stiffness: pv.stiffness,
          lateral_stiffness: pv.lateral_stiffness,
          bend_stiffness: pv.bend_stiffness,
          stretch_stiffness: pv.stretch_stiffness,
          damping: pv.damping,
          local_range_scale: pv.local_range_scale,
          local_range_stiffness: pv.local_range_stiffness,
          use_min_normal_dist: pv.use_min_normal_dist,
          min_normal_dist: pv.min_normal_dist,
          use_max_normal_dist: pv.use_max_normal_dist,
          max_normal_dist: pv.max_normal_dist,
          normal_stiffness: pv.normal_stiffness,
          gravity_scale: pv.gravity_scale,
          wind_scale: pv.wind_scale,
          tail_anti_clump: pv.tail_anti_clump,
          tail_anti_splay: pv.tail_anti_splay,
          bang_alpha_stiff: pv.bang_alpha_stiff,
          bang_bend_stiffness: pv.bang_bend_stiffness,
          bang_max_bend_deg: pv.bang_max_bend_deg,
          bang_lift: pv.bang_lift,
          side_wisp_scale: pv.side_wisp_scale,
          alpha_curve: { ...(pv.alpha_curve || partCurves[pk] || DEFAULT_ALPHA_CURVES.ponytail) },
        };
      }
    }
    return {
      version: 2,
      saved_at: new Date().toISOString(),
      active_char: activeChar,
      selected_part: activePart,
      opaque_compare: translucentOff,
      ez_params: { ...(lastState?.ez_params || {}) },
      part_params: partParams,
      hair_params: { ...(lastState?.hair_params || {}) },
      wind: { ...windState, show_gizmo: Boolean(document.getElementById("chk-wind-gizmo")?.checked ?? true) },
      nm_enabled: Boolean(lastState?.nm_enabled ?? true),
      show_sword: Boolean(lastState?.show_sword ?? true),
      enforce_grip: Boolean(lastState?.enforce_grip ?? true),
      char_yaw_deg: Math.round(Number(lastState?.char_yaw_deg ?? 0)),
    };
  }

  function applyTuningSnapshot(snap, label) {
    if (!snap || typeof snap !== "object") return false;
    let effective = snap;
    if ((Number(snap.version ?? 1)) < 2 && snap.hair_params && typeof snap.hair_params === "object") {
      effective = { ...snap, version: 2, hair_params: migrateHairParamsV1ToV2(snap.hair_params) };
    }
    sendCmd({ type: "apply_tuning_state", target: "both", ...effective });
    if (effective.part_params && typeof effective.part_params === "object") {
      for (const [pk, pv] of Object.entries(effective.part_params)) {
        if (pv?.alpha_curve && partCurves[pk]) {
          partCurves[pk] = sanitizeCurve(pv.alpha_curve, partCurves[pk]);
        }
      }
    }
    if (typeof effective.selected_part === "string" && PART_LABELS[effective.selected_part]) {
      setActivePart(effective.selected_part, false);
    }
    drawAlphaCurve();
    if (effective.wind && typeof effective.wind === "object") {
      Object.assign(windState, {
        strength: effective.wind.strength ?? windState.strength,
        azimuth_deg: effective.wind.azimuth_deg ?? windState.azimuth_deg,
        elevation_deg: effective.wind.elevation_deg ?? windState.elevation_deg,
        gust: effective.wind.gust ?? windState.gust,
        freq: effective.wind.freq ?? windState.freq,
      });
      syncWindUI();
    }
    if (typeof effective.opaque_compare === "boolean") syncTranslucencyUI(effective.opaque_compare);
    if (effective.char_yaw_deg !== undefined) {
      const yd = Math.round(Number(effective.char_yaw_deg));
      if (turntableSlider) turntableSlider.value = String(yd);
      if (turntableReadout) turntableReadout.textContent = `${yd}°`;
    }
    const cfgBox = document.getElementById("config-json");
    if (cfgBox) cfgBox.value = JSON.stringify(effective, null, 2);
    setTuningStatus(label || "로드됨");
    return true;
  }

  async function saveTuningState() {
    const snap = collectTuningSnapshot();
    const tStr = new Date().toTimeString().slice(0, 8);
    try {
      localStorage.setItem(TUNING_STORAGE_KEY, JSON.stringify(snap));
    } catch {}
    const cfgBox = document.getElementById("config-json");
    if (cfgBox) cfgBox.value = JSON.stringify(snap, null, 2);
    try {
      const res = await fetch("/api/tuning", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(snap),
      });
      if (res.ok) {
        setTuningStatus(`저장됨 ${tStr}`);
        return true;
      }
      setTuningStatus(`로컬 저장 ${tStr}`);
      return true;
    } catch {
      setTuningStatus(`로컬 저장 ${tStr}`);
      return true;
    }
  }

  async function loadTuningState(silentIfMissing = false) {
    let snap = null;
    let src = "";
    try {
      const res = await fetch("/api/tuning", { cache: "no-store" });
      if (res.ok) {
        const data = await res.json();
        if (data && data.exists && data.state) {
          snap = data.state;
          src = "서버";
          try { localStorage.setItem(TUNING_STORAGE_KEY, JSON.stringify(snap)); } catch {}
        }
      }
    } catch {}
    if (!snap) {
      try {
        const raw = localStorage.getItem(TUNING_STORAGE_KEY);
        if (raw) {
          snap = JSON.parse(raw);
          src = "브라우저";
        }
      } catch {}
    }
    if (!snap) {
      if (!silentIfMissing) setTuningStatus("저장된 상태 없음");
      return false;
    }
    const stamp = snap.saved_at ? String(snap.saved_at).slice(11, 19) : "";
    return applyTuningSnapshot(snap, stamp ? `로드(${src}) ${stamp}` : `로드(${src})`);
  }

  function resetTuningState() {
    sendCmd({ type: "reset_tuning" });
    Object.assign(partCurves, structuredClone(DEFAULT_ALPHA_CURVES));
    setActivePart("all", false);
    drawAlphaCurve();
    Object.assign(windState, { strength: 0.28, azimuth_deg: 20, elevation_deg: 10, gust: 0.45, freq: 4.2 });
    syncWindUI();
    syncTranslucencyUI(false);
    userTurntabling = false;
    if (turntableSlider) turntableSlider.value = "0";
    if (turntableReadout) turntableReadout.textContent = "0°";
    setTuningStatus("기본값 리셋");
  }

  function logEvent(msg) {
    const ts = new Date().toISOString().slice(11, 19);
    logs.push(`[${ts}] ${msg}`);
    while (logs.length > 60) logs.shift();
    eventLog.textContent = logs.join("\n");
    eventLog.scrollTop = eventLog.scrollHeight;
  }

  function sendCmd(cmd) {
    if (frameReady && frame.contentWindow) {
      frame.contentWindow.postMessage({ type: "gd_cmd", cmd }, "*");
    } else {
      cmdBacklog.push(cmd);
    }
    if ((cmd.type !== "set_wind" && cmd.type !== "set_turntable") || Math.random() < 0.15) {
      logEvent("CMD " + JSON.stringify(cmd));
    }
  }

  window.__webViewerDebug = {
    sendCmd,
    getState: () => lastState,
    setTab: (name) => switchTab(name),
    getClips: () => manifestClips,
    saveTuning: saveTuningState,
    loadTuning: () => loadTuningState(false),
    resetTuning: resetTuningState,
    applyTuningSnapshot,
    setPart: (p) => setActivePart(p, true),
    setAlphaCurve: (p, cv) => {
      const targetPart = p === "all" ? getCurveTargetKey() : p;
      const sanitized = sanitizeCurve(cv, partCurves[targetPart] || DEFAULT_ALPHA_CURVES.ponytail);
      partCurves[targetPart] = sanitized;
      sendCmd({ type: "set_ezcloth_part", part: p, target: partTargetAvatar(p), alpha_curve: sanitized });
      drawAlphaCurve();
      return sanitized;
    },
    getActiveCurve: () => ({ key: getCurveTargetKey(), curve: { ...partCurves[getCurveTargetKey()] } }),
  };

  // Build slider DOM groups
  function buildSliderGroup(containerId, specs, onChange) {
    const root = document.getElementById(containerId);
    const map = {};
    for (const [key, label, min, max, step, dec] of specs) {
      const row = document.createElement("div");
      row.className = "slider-row";
      row.dataset.key = key;
      const lbl = document.createElement("span");
      lbl.textContent = label;
      const inp = document.createElement("input");
      inp.type = "range";
      inp.min = String(min);
      inp.max = String(max);
      inp.step = String(step);
      inp.value = String(min);
      const val = document.createElement("span");
      val.className = "val mono";
      val.textContent = Number(min).toFixed(dec);
      inp.addEventListener("input", () => {
        const n = Number(inp.value);
        val.textContent = n.toFixed(dec);
        onChange(key, n);
      });
      row.append(lbl, inp, val);
      root.appendChild(row);
      map[key] = { row, inp, val, dec };
    }
    return map;
  }

  function partTargetAvatar(part) {
    if (part === "front_bang" || part === "side_hair" || part === "ponytail") return "eve";
    if (part === "tachy_hair") return "tachy";
    return clothTarget;
  }

  function getCurveTargetKey() {
    if (activePart !== "all" && partCurves[activePart]) return activePart;
    return activeChar === "tachy" ? "tachy_hair" : "ponytail";
  }

  function updatePartSliderVisibility() {
    const onlyBang = new Set(["bang_alpha_stiff", "bang_bend_stiffness", "bang_max_bend_deg", "bang_lift"]);
    const onlySide = new Set(["side_wisp_scale"]);
    const onlyTail = new Set(["tail_anti_clump", "tail_anti_splay"]);
    const onlyGlobal = new Set(["face_clearance_mm", "iterations", "substeps"]);
    for (const [k, obj] of Object.entries(ezInputs)) {
      let show = true;
      if (activePart === "all") {
        show = !onlyTail.has(k) && k !== "wind_scale";
      } else if (activePart === "front_bang") {
        show = !onlySide.has(k) && !onlyTail.has(k) && !onlyGlobal.has(k);
      } else if (activePart === "side_hair") {
        show = !onlyBang.has(k) && !onlyTail.has(k) && !onlyGlobal.has(k);
      } else if (activePart === "ponytail") {
        show = !onlyBang.has(k) && !onlySide.has(k) && !onlyGlobal.has(k);
      } else if (activePart === "tachy_hair") {
        show = !onlyBang.has(k) && !onlySide.has(k) && !onlyTail.has(k) && !onlyGlobal.has(k);
      }
      obj.row.classList.toggle("hidden-row", !show);
    }
  }

  function syncPartUI(s) {
    const pBadge = document.getElementById("part-badge");
    const ezLbl = document.getElementById("ez-part-lbl");
    const acLbl = document.getElementById("alpha-curve-part");
    const pName = PART_LABELS[activePart] || activePart;
    if (ezLbl) ezLbl.textContent = pName;
    if (acLbl) acLbl.textContent = activePart === "all" ? `전체(${PART_LABELS[getCurveTargetKey()]})` : pName;
    const pInfo = s?.part_params?.[activePart];
    if (pBadge) {
      if (activePart === "all") {
        const qs = s?.quad_stats?.quad_count ?? 0;
        pBadge.textContent = `전체 · ${s?.particles ?? 0}p/${qs}q/${s?.hair_bones ?? 0}b`;
      } else if (pInfo) {
        pBadge.textContent = `${pName} · ${pInfo.strands}체인 ${pInfo.particles}p/${pInfo.bones}b · 고정${pInfo.locked_count}/자유${pInfo.active_count}`;
      } else {
        pBadge.textContent = `${pName} · 대기`;
      }
    }
    const chkEn = document.getElementById("chk-part-enabled");
    if (chkEn && document.activeElement !== chkEn) {
      chkEn.checked = activePart === "all" ? Boolean(s?.ez_params?.enabled ?? true) : Boolean(pInfo?.enabled ?? true);
    }
    const chkMinNd = document.getElementById("chk-use-min-nd");
    if (chkMinNd && document.activeElement !== chkMinNd) {
      chkMinNd.checked = activePart === "all" ? Boolean(s?.ez_params?.use_min_normal_dist ?? false) : Boolean(pInfo?.use_min_normal_dist ?? false);
    }
    const chkMaxNd = document.getElementById("chk-use-max-nd");
    if (chkMaxNd && document.activeElement !== chkMaxNd) {
      chkMaxNd.checked = activePart === "all" ? Boolean(s?.ez_params?.use_max_normal_dist ?? false) : Boolean(pInfo?.use_max_normal_dist ?? false);
    }
  }

  function setActivePart(part, notify = true) {
    if (!PART_LABELS[part]) return;
    activePart = part;
    document.querySelectorAll("#cloth-part button").forEach((b) => b.classList.toggle("active", b.dataset.part === part));
    if (part === "tachy_hair" && activeChar === "eve" && notify) {
      activeChar = "tachy";
      document.querySelectorAll("#char-switch button").forEach((b) => b.classList.toggle("active", b.dataset.char === "tachy"));
      sendCmd({ type: "set_character", value: "tachy" });
    } else if ((part === "front_bang" || part === "side_hair" || part === "ponytail") && activeChar === "tachy" && notify) {
      activeChar = "eve";
      document.querySelectorAll("#char-switch button").forEach((b) => b.classList.toggle("active", b.dataset.char === "eve"));
      sendCmd({ type: "set_character", value: "eve" });
    }
    updatePartSliderVisibility();
    syncPartUI(lastState);
    if (lastState) syncSlidersFromState(lastState);
    drawAlphaCurve();
    if (notify) {
      sendCmd({ type: "select_cloth_part", target: "both", part });
    }
  }

  const ezInputs = buildSliderGroup("ez-sliders", EZ_SLIDERS, (k, v) => {
    const num = (k === "iterations" || k === "substeps") ? Math.round(v) : v;
    if (activePart === "all" || k === "face_clearance_mm" || k === "iterations" || k === "substeps") {
      const cmd = { type: "set_ezcloth", target: clothTarget };
      cmd[k] = num;
      sendCmd(cmd);
    } else {
      const cmd = { type: "set_ezcloth_part", part: activePart, target: partTargetAvatar(activePart) };
      cmd[k] = num;
      sendCmd(cmd);
    }
  });

  function syncSlidersFromState(s) {
    const srcEz = (activePart !== "all" && s.part_params && s.part_params[activePart]) ? s.part_params[activePart] : s.ez_params;
    if (srcEz) {
      for (const [k, obj] of Object.entries(ezInputs)) {
        const val = srcEz[k] !== undefined ? srcEz[k] : s.ez_params?.[k];
        if (document.activeElement !== obj.inp && val !== undefined) {
          obj.inp.value = String(val);
          obj.val.textContent = Number(val).toFixed(obj.dec);
        }
      }
    }
    if (s.hair_params) {
      for (const [k, obj] of Object.entries(hairInputs)) {
        if (document.activeElement !== obj.inp && s.hair_params[k] !== undefined) {
          obj.inp.value = String(s.hair_params[k]);
          obj.val.textContent = Number(s.hair_params[k]).toFixed(obj.dec);
        }
      }
    }
  }

  // Interactive Alpha Fixed <-> Free Curve Graph Canvas
  const alphaCanvas = document.getElementById("alpha-curve-canvas");
  const actx = alphaCanvas ? alphaCanvas.getContext("2d") : null;
  const alphaReadout = document.getElementById("alpha-curve-readout");
  const AC_PAD = { l: 34, r: 16, t: 18, b: 24 };

  function acToXY(t, y) {
    const w = alphaCanvas.width, h = alphaCanvas.height;
    return [
      AC_PAD.l + t * (w - AC_PAD.l - AC_PAD.r),
      AC_PAD.t + (1.0 - y) * (h - AC_PAD.t - AC_PAD.b),
    ];
  }

  function xyToAC(cx, cy) {
    const w = alphaCanvas.width, h = alphaCanvas.height;
    return [
      Math.max(0, Math.min(1, (cx - AC_PAD.l) / (w - AC_PAD.l - AC_PAD.r))),
      Math.max(0, Math.min(1, 1.0 - (cy - AC_PAD.t) / (h - AC_PAD.t - AC_PAD.b))),
    ];
  }

  function drawAlphaCurve() {
    if (!alphaCanvas || !actx) return;
    const key = getCurveTargetKey();
    const cv = partCurves[key] || DEFAULT_ALPHA_CURVES.ponytail;
    const w = alphaCanvas.width, h = alphaCanvas.height;
    const pw = w - AC_PAD.l - AC_PAD.r;
    const ph = h - AC_PAD.t - AC_PAD.b;
    actx.clearRect(0, 0, w, h);

    // Shaded Fixed / Transition / Free vertical zones
    const [fx] = acToXY(cv.fixed_end, 1);
    const [lx] = acToXY(cv.free_start, cv.free_floor);
    actx.fillStyle = "rgba(255, 92, 108, 0.16)";
    actx.fillRect(AC_PAD.l, AC_PAD.t, Math.max(0, fx - AC_PAD.l), ph);
    const tg = actx.createLinearGradient(fx, 0, lx, 0);
    tg.addColorStop(0, "rgba(255, 168, 91, 0.16)");
    tg.addColorStop(1, "rgba(86, 239, 218, 0.12)");
    actx.fillStyle = tg;
    actx.fillRect(fx, AC_PAD.t, Math.max(0, lx - fx), ph);
    actx.fillStyle = "rgba(86, 239, 218, 0.13)";
    actx.fillRect(lx, AC_PAD.t, Math.max(0, AC_PAD.l + pw - lx), ph);

    // Grid & axes labels
    actx.strokeStyle = "#1f324a";
    actx.lineWidth = 1;
    actx.font = "10px ui-monospace, monospace";
    for (const f of [0, 0.25, 0.5, 0.75, 1]) {
      const [gx, gy] = acToXY(f, f);
      actx.beginPath(); actx.moveTo(gx, AC_PAD.t); actx.lineTo(gx, AC_PAD.t + ph); actx.stroke();
      actx.beginPath(); actx.moveTo(AC_PAD.l, gy); actx.lineTo(AC_PAD.l + pw, gy); actx.stroke();
      actx.fillStyle = "#7e96b2";
      actx.textAlign = "center";
      actx.fillText(`${Math.round(f * 100)}%`, gx, h - 7);
      if (f === 0 || f === 0.5 || f === 1) {
        actx.textAlign = "right";
        actx.fillText(f.toFixed(1), AC_PAD.l - 5, gy + 3);
      }
    }
    actx.textAlign = "left";
    actx.fillStyle = "#ff8591";
    actx.fillText("고정(뿌리)", AC_PAD.l + 4, 12);
    actx.textAlign = "right";
    actx.fillStyle = "#56efda";
    actx.fillText("자유(끝단)", AC_PAD.l + pw - 2, 12);

    // Evaluated curve fill + stroke
    const grad = actx.createLinearGradient(AC_PAD.l, 0, AC_PAD.l + pw, 0);
    grad.addColorStop(0, "#ff5f6d");
    grad.addColorStop(0.5, "#ffda47");
    grad.addColorStop(1, "#56efda");
    actx.beginPath();
    for (let i = 0; i <= 64; i++) {
      const t = i / 64;
      const [px, py] = acToXY(t, evalAlphaCurve(t, cv));
      if (i === 0) actx.moveTo(px, py); else actx.lineTo(px, py);
    }
    actx.strokeStyle = grad;
    actx.lineWidth = 3;
    actx.stroke();

    // Live strand row dots
    const rows = Number(lastState?.part_params?.[key]?.rows ?? (key === "ponytail" ? 8 : (key === "side_hair" ? 4 : 5)));
    for (let r = 0; r < rows; r++) {
      const t = rows > 1 ? r / (rows - 1) : 0;
      const y = evalAlphaCurve(t, cv);
      const [dx, dy] = acToXY(t, y);
      const locked = (r === 0) || (t <= cv.fixed_end + 0.002);
      actx.fillStyle = locked ? "#ff5f6d" : "#56efda";
      actx.strokeStyle = "#08101a";
      actx.lineWidth = 1.5;
      actx.beginPath(); actx.arc(dx, dy, 3.8, 0, Math.PI * 2); actx.fill(); actx.stroke();
    }

    // 3 draggable control handles: F (fixed_end), M (mid_x, mid_y), L (free_start, free_floor)
    const handles = [
      ["F", cv.fixed_end, 1.0, "#ff5f6d"],
      ["M", cv.mid_x, cv.mid_y, "#ffda47"],
      ["L", cv.free_start, cv.free_floor, "#56efda"],
    ];
    for (const [lbl, ht, hy, col] of handles) {
      const [hx, hyPx] = acToXY(ht, hy);
      actx.fillStyle = col;
      actx.strokeStyle = "#071019";
      actx.lineWidth = 2;
      actx.beginPath(); actx.arc(hx, hyPx, dragCurveHandle === lbl ? 9.5 : 8, 0, Math.PI * 2); actx.fill(); actx.stroke();
      actx.fillStyle = "#071019";
      actx.font = "700 9px ui-monospace, monospace";
      actx.textAlign = "center";
      actx.fillText(lbl, hx, hyPx + 3);
    }

    if (alphaReadout) {
      alphaReadout.textContent = `고정 0~${Math.round(cv.fixed_end * 100)}% · 전이 ${Math.round(cv.fixed_end * 100)}~${Math.round(cv.free_start * 100)}% · 자유 ${Math.round(cv.free_start * 100)}~100% (하한 ${cv.free_floor.toFixed(2)})`;
    }
  }

  function pushCurveThrottled(force = false) {
    const now = performance.now();
    if (!force && now - lastCurveSendMs < 35) return;
    lastCurveSendMs = now;
    const key = getCurveTargetKey();
    const cv = partCurves[key];
    sendCmd({
      type: "set_ezcloth_part",
      part: activePart === "all" ? key : activePart,
      target: partTargetAvatar(activePart === "all" ? key : activePart),
      alpha_curve: cv,
    });
  }

  if (alphaCanvas) {
    const getCanvasXY = (ev) => {
      const rect = alphaCanvas.getBoundingClientRect();
      return [
        ((ev.clientX - rect.left) / Math.max(1, rect.width)) * alphaCanvas.width,
        ((ev.clientY - rect.top) / Math.max(1, rect.height)) * alphaCanvas.height,
      ];
    };
    alphaCanvas.addEventListener("pointerdown", (ev) => {
      const [cx, cy] = getCanvasXY(ev);
      const key = getCurveTargetKey();
      const cv = partCurves[key] || DEFAULT_ALPHA_CURVES.ponytail;
      const pts = [
        ["F", ...acToXY(cv.fixed_end, 1.0)],
        ["M", ...acToXY(cv.mid_x, cv.mid_y)],
        ["L", ...acToXY(cv.free_start, cv.free_floor)],
      ];
      let best = null, bestD = 26;
      for (const [id, px, py] of pts) {
        const d = Math.hypot(cx - px, cy - py);
        if (d < bestD) { bestD = d; best = id; }
      }
      if (!best) return;
      dragCurveHandle = best;
      alphaCanvas.setPointerCapture(ev.pointerId);
      drawAlphaCurve();
    });
    alphaCanvas.addEventListener("pointermove", (ev) => {
      if (!dragCurveHandle) return;
      const [cx, cy] = getCanvasXY(ev);
      const [t, y] = xyToAC(cx, cy);
      const key = getCurveTargetKey();
      const cv = { ...(partCurves[key] || DEFAULT_ALPHA_CURVES.ponytail) };
      if (dragCurveHandle === "F") {
        const oldFe = cv.fixed_end, oldFs = cv.free_start;
        cv.fixed_end = Math.min(t, Math.min(0.92, oldFs - 0.04));
        const uMid = (cv.mid_x - oldFe) / Math.max(0.04, oldFs - oldFe);
        cv.mid_x = cv.fixed_end + uMid * (oldFs - cv.fixed_end);
      } else if (dragCurveHandle === "L") {
        const oldFe = cv.fixed_end, oldFs = cv.free_start;
        cv.free_start = Math.max(t, Math.min(1.0, oldFe + 0.04));
        cv.free_floor = Math.max(0.0, Math.min(0.95, y));
        const uMid = (cv.mid_x - oldFe) / Math.max(0.04, oldFs - oldFe);
        cv.mid_x = oldFe + uMid * (cv.free_start - oldFe);
      } else if (dragCurveHandle === "M") {
        cv.mid_x = Math.max(cv.fixed_end + 0.01, Math.min(cv.free_start - 0.01, t));
        cv.mid_y = Math.max(0.0, Math.min(1.0, y));
      }
      partCurves[key] = sanitizeCurve(cv, cv);
      drawAlphaCurve();
      pushCurveThrottled(false);
    });
    const endCurveDrag = () => {
      if (!dragCurveHandle) return;
      dragCurveHandle = null;
      drawAlphaCurve();
      pushCurveThrottled(true);
    };
    alphaCanvas.addEventListener("pointerup", endCurveDrag);
    alphaCanvas.addEventListener("pointercancel", endCurveDrag);
  }

  const hairInputs = buildSliderGroup("hair-sliders", HAIR_SLIDERS, (k, v) => {
    const cmd = { type: "set_hair_mat", target: clothTarget };
    cmd[k] = v;
    sendCmd(cmd);
  });

  const windState = { strength: 0.0, azimuth_deg: 20, elevation_deg: 10, gust: 0.45, freq: 4.2 };
  const windInputs = buildSliderGroup("wind-sliders", WIND_SLIDERS, (k, v) => {
    windState[k] = v;
    drawWindCompass();
    sendCmd({ type: "set_wind", target: "both", ...windState });
  });

  function syncWindUI() {
    for (const [k, obj] of Object.entries(windInputs)) {
      if (windState[k] === undefined) continue;
      obj.inp.value = String(windState[k]);
      obj.val.textContent = Number(windState[k]).toFixed(obj.dec);
    }
    drawWindCompass();
  }

  // Interactive 360° Wind Compass
  const compass = document.getElementById("wind-compass");
  const wctx = compass.getContext("2d");
  const windReadout = document.getElementById("wind-readout");
  let draggingCompass = false;

  function drawWindCompass() {
    const w = compass.width, h = compass.height, cx = w / 2, cy = h / 2, r = w * 0.31;
    wctx.clearRect(0, 0, w, h);
    // Rings & crosshairs
    wctx.strokeStyle = "#243750";
    wctx.lineWidth = 1;
    for (const f of [0.33, 0.66, 1.0]) {
      wctx.beginPath(); wctx.arc(cx, cy, r * f, 0, Math.PI * 2); wctx.stroke();
    }
    wctx.beginPath(); wctx.moveTo(cx - r, cy); wctx.lineTo(cx + r, cy); wctx.moveTo(cx, cy - r); wctx.lineTo(cx, cy + r); wctx.stroke();

    // Character facing indicator (+Z down = toward viewer)
    wctx.fillStyle = "#8ea5c0";
    wctx.font = "600 10px ui-monospace, monospace";
    wctx.textAlign = "center";
    wctx.fillText("BACK", cx, 12);
    wctx.fillText("FRONT", cx, h - 6);
    wctx.fillText("L +X", w - 22, cy + 3);
    wctx.fillText("R -X", 22, cy + 3);

    // Character center dot
    wctx.fillStyle = "#ffa85b";
    wctx.beginPath(); wctx.arc(cx, cy, 5, 0, Math.PI * 2); wctx.fill();

    // Wind vector arrow (world +X=right, +Z=down)
    const azRad = windState.azimuth_deg * Math.PI / 180;
    const len = r * Math.min(1.0, 0.22 + (windState.strength / 3.0) * 0.78);
    const ex = cx + Math.cos(azRad) * len;
    const ey = cy + Math.sin(azRad) * len;
    wctx.strokeStyle = windState.strength > 0.02 ? "#56efda" : "#4b627d";
    wctx.lineWidth = 3;
    wctx.beginPath(); wctx.moveTo(cx, cy); wctx.lineTo(ex, ey); wctx.stroke();

    const ang = Math.atan2(ey - cy, ex - cx);
    wctx.fillStyle = wctx.strokeStyle;
    wctx.beginPath();
    wctx.moveTo(ex, ey);
    wctx.lineTo(ex - Math.cos(ang - 0.45) * 11, ey - Math.sin(ang - 0.45) * 11);
    wctx.lineTo(ex - Math.cos(ang + 0.45) * 11, ey - Math.sin(ang + 0.45) * 11);
    wctx.closePath(); wctx.fill();

    windReadout.textContent = `AZ ${windState.azimuth_deg >= 0 ? "+" : ""}${Math.round(windState.azimuth_deg)}° · EL ${windState.elevation_deg >= 0 ? "+" : ""}${Math.round(windState.elevation_deg)}° · STR ${windState.strength.toFixed(2)}`;
  }

  function compassPointer(ev) {
    const rect = compass.getBoundingClientRect();
    const x = ev.clientX - rect.left - rect.width / 2;
    const y = ev.clientY - rect.top - rect.height / 2;
    const rMax = rect.width * 0.31;
    const az = Math.round(Math.atan2(y, x) * 180 / Math.PI);
    const str = Math.max(0, Math.min(3.0, Number(((Math.hypot(x, y) / rMax) * 3.0).toFixed(2))));
    windState.azimuth_deg = az;
    windState.strength = str;
    syncWindUI();
    sendCmd({ type: "set_wind", target: "both", ...windState });
  }
  compass.addEventListener("pointerdown", (e) => { draggingCompass = true; compass.setPointerCapture(e.pointerId); compassPointer(e); });
  compass.addEventListener("pointermove", (e) => { if (draggingCompass) compassPointer(e); });
  compass.addEventListener("pointerup", () => { draggingCompass = false; });

  // Tabs
  function switchTab(name) {
    document.querySelectorAll("#tabbar button").forEach((b) => b.classList.toggle("active", b.dataset.tab === name));
    document.querySelectorAll(".pane").forEach((p) => p.classList.toggle("active", p.id === "pane-" + name));
    if (name === "cloth") drawAlphaCurve();
    if (name === "wind") drawWindCompass();
    if (name === "profiler") drawProfilerChart();
  }
  document.querySelectorAll("#tabbar button").forEach((btn) => btn.addEventListener("click", () => switchTab(btn.dataset.tab)));

  // Character switcher
  document.querySelectorAll("#char-switch button").forEach((btn) => {
    btn.addEventListener("click", () => {
      activeChar = btn.dataset.char;
      document.querySelectorAll("#char-switch button").forEach((b) => b.classList.toggle("active", b === btn));
      sendCmd({ type: "set_character", value: activeChar });
      renderClips();
    });
  });

  // Camera presets
  document.querySelectorAll("#cam-presets button").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("#cam-presets button").forEach((b) => b.classList.toggle("active", b === btn));
      sendCmd({ type: "set_camera", preset: btn.dataset.preset });
    });
  });

  // Upper character turntable scrub bar & position-only jump button
  const turntableSlider = document.getElementById("turntable-slider");
  const turntableReadout = document.getElementById("turntable-readout");
  const btnTurntableReset = document.getElementById("btn-turntable-reset");
  const btnJump = document.getElementById("btn-jump");
  let userTurntabling = false;
  const endTurntable = () => { userTurntabling = false; };
  if (turntableSlider) {
    turntableSlider.addEventListener("pointerdown", () => { userTurntabling = true; });
    turntableSlider.addEventListener("pointerup", endTurntable);
    turntableSlider.addEventListener("pointercancel", endTurntable);
    turntableSlider.addEventListener("change", endTurntable);
    turntableSlider.addEventListener("blur", endTurntable);
    turntableSlider.addEventListener("input", () => {
      const yaw = Number(turntableSlider.value);
      if (turntableReadout) turntableReadout.textContent = `${Math.round(yaw)}°`;
      sendCmd({ type: "set_turntable", yaw });
    });
  }
  if (btnTurntableReset) {
    btnTurntableReset.addEventListener("click", () => {
      userTurntabling = false;
      if (turntableSlider) turntableSlider.value = "0";
      if (turntableReadout) turntableReadout.textContent = "0°";
      sendCmd({ type: "set_turntable", yaw: 0 });
    });
  }
  if (btnJump) {
    btnJump.addEventListener("click", () => {
      sendCmd({ type: "trigger_jump" });
    });
  }

  // Playback controls
  let isPlaying = true;
  function setPlayUI(p) {
    isPlaying = p;
    document.getElementById("btn-play").textContent = p ? "Pause" : "Play";
    document.getElementById("top-play-btn").textContent = p ? "⏸" : "▶";
  }
  document.getElementById("btn-play").addEventListener("click", () => { setPlayUI(!isPlaying); sendCmd({ type: "set_playback", playing: isPlaying }); });
  document.getElementById("btn-zoom-in").addEventListener("click", () => sendCmd({ type: "set_camera", zoom_factor: 1.25 }));
  document.getElementById("btn-zoom-out").addEventListener("click", () => sendCmd({ type: "set_camera", zoom_factor: 0.80 }));
  const viewerShell = document.querySelector(".viewer-shell");
  if (viewerShell) {
    ["gesturestart", "gesturechange"].forEach((evName) => {
      viewerShell.addEventListener(evName, (e) => e.preventDefault(), { passive: false });
    });
  }
  document.getElementById("top-play-btn").addEventListener("click", () => { setPlayUI(!isPlaying); sendCmd({ type: "set_playback", playing: isPlaying }); });
  document.getElementById("btn-prev-frame").addEventListener("click", () => { setPlayUI(false); sendCmd({ type: "set_playback", step_frames: -1 }); });
  document.getElementById("btn-next-frame").addEventListener("click", () => { setPlayUI(false); sendCmd({ type: "set_playback", step_frames: 1 }); });
  document.getElementById("top-speed").addEventListener("change", (e) => sendCmd({ type: "set_playback", speed: Number(e.target.value) }));
  document.getElementById("chk-loop").addEventListener("change", (e) => sendCmd({ type: "set_playback", loop: e.target.checked }));
  document.getElementById("chk-autocycle").addEventListener("change", (e) => sendCmd({ type: "set_playback", auto_cycle: e.target.checked }));
  const seekSlider = document.getElementById("seek-slider");
  seekSlider.addEventListener("pointerdown", () => { userSeeking = true; });
  seekSlider.addEventListener("pointerup", () => { userSeeking = false; });
  seekSlider.addEventListener("input", () => sendCmd({ type: "set_playback", seek: Number(seekSlider.value) }));

  // Clip list rendering
  function renderClips() {
    const grid = document.getElementById("clip-grid");
    const q = (document.getElementById("clip-search").value || "").trim().toLowerCase();
    grid.innerHTML = "";
    const curE = lastState ? lastState.clip_eve : "eve/Eve_Sword_Beta_Idle";
    const curT = lastState ? lastState.clip_tachy : "tachy/P_Eve_Tachy_Idle";
    const shown = manifestClips.filter((c) => {
      if (activeChar === "eve" && c.role !== "eve") return false;
      if (activeChar === "tachy" && c.role !== "tachy") return false;
      if (activeCategory !== "ALL" && c.category !== activeCategory) return false;
      if (q && !(c.label.toLowerCase().includes(q) || c.source_clip.toLowerCase().includes(q) || c.category.toLowerCase().includes(q))) return false;
      return true;
    });
    for (const c of shown) {
      const btn = document.createElement("button");
      const active = c.key === curE || c.key === curT;
      btn.className = `clip-card role-${c.role}${active ? " active" : ""}`;
      btn.innerHTML = `<span class="c-title">${c.label}</span><span class="c-meta"><span class="c-role">${c.role.toUpperCase()}</span><span>${c.category} · ${c.duration.toFixed(2)}s${c.loop ? " ↻" : ""}</span></span>`;
      btn.addEventListener("click", () => {
        sendCmd({ type: "set_motion", clip_key: c.key, role: c.role });
      });
      grid.appendChild(btn);
    }
  }
  document.querySelectorAll("#cat-filters button").forEach((btn) => {
    btn.addEventListener("click", () => {
      activeCategory = btn.dataset.cat;
      document.querySelectorAll("#cat-filters button").forEach((b) => b.classList.toggle("active", b === btn));
      renderClips();
    });
  });
  document.getElementById("clip-search").addEventListener("input", renderClips);

  // Cloth & Hair controls
  document.querySelectorAll("#cloth-target button").forEach((btn) => {
    btn.addEventListener("click", () => {
      clothTarget = btn.dataset.target;
      document.querySelectorAll("#cloth-target button").forEach((b) => b.classList.toggle("active", b === btn));
    });
  });
  document.querySelectorAll("#cloth-part button").forEach((btn) => {
    btn.addEventListener("click", () => setActivePart(btn.dataset.part, true));
  });
  const chkPartEn = document.getElementById("chk-part-enabled");
  if (chkPartEn) {
    chkPartEn.addEventListener("change", (e) => {
      if (activePart === "all") sendCmd({ type: "set_ezcloth", target: clothTarget, enabled: e.target.checked });
      else sendCmd({ type: "set_ezcloth_part", part: activePart, target: partTargetAvatar(activePart), enabled: e.target.checked });
    });
  }
  const btnResetPart = document.getElementById("btn-reset-part");
  if (btnResetPart) {
    btnResetPart.addEventListener("click", () => {
      const pKey = activePart === "all" ? "all" : activePart;
      if (pKey === "all") {
        Object.assign(partCurves, structuredClone(DEFAULT_ALPHA_CURVES));
      } else if (DEFAULT_ALPHA_CURVES[pKey]) {
        partCurves[pKey] = { ...DEFAULT_ALPHA_CURVES[pKey] };
      }
      sendCmd({ type: "set_ezcloth_part", part: pKey, target: pKey === "all" ? clothTarget : partTargetAvatar(pKey), reset_part: true });
      drawAlphaCurve();
    });
  }
  document.querySelectorAll("#alpha-curve-presets button").forEach((btn) => {
    btn.addEventListener("click", () => {
      const key = getCurveTargetKey();
      const preset = btn.dataset.cp === "default" ? DEFAULT_ALPHA_CURVES[key] : CURVE_PRESETS[btn.dataset.cp];
      if (!preset) return;
      partCurves[key] = sanitizeCurve(preset, partCurves[key] || DEFAULT_ALPHA_CURVES.ponytail);
      drawAlphaCurve();
      pushCurveThrottled(true);
    });
  });
  document.querySelectorAll("#cloth-presets button").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (activePart === "all") sendCmd({ type: "set_ezcloth", target: clothTarget, preset: btn.dataset.preset });
      else sendCmd({ type: "set_ezcloth_part", part: activePart, target: partTargetAvatar(activePart), preset: btn.dataset.preset });
    });
  });
  document.getElementById("chk-ez-enabled").addEventListener("change", (e) => sendCmd({ type: "set_ezcloth", target: clothTarget, enabled: e.target.checked }));
  document.getElementById("chk-sim-mesh").addEventListener("change", (e) => sendCmd({ type: "set_ezcloth", target: "both", debug_sim_mesh: e.target.checked }));
  const chkStiffMap = document.getElementById("chk-stiff-map");
  if (chkStiffMap) {
    chkStiffMap.addEventListener("change", (e) => sendCmd({ type: "set_hair_mat", target: "both", show_stiff_map: e.target.checked ? 1.0 : 0.0 }));
  }
  let translucentOff = false;
  function syncTranslucencyUI(isOff) {
    translucentOff = Boolean(isOff);
    const btn = document.getElementById("btn-translucency");
    if (btn) {
      btn.textContent = translucentOff ? "반투명 OFF" : "반투명 ON";
      btn.classList.toggle("is-off", translucentOff);
    }
    const chk = document.getElementById("chk-opaque-cmp");
    if (chk && document.activeElement !== chk) {
      chk.checked = translucentOff;
    }
  }
  document.getElementById("btn-translucency").addEventListener("click", () => {
    syncTranslucencyUI(!translucentOff);
    sendCmd({ type: "set_hair_mat", target: "both", opaque_compare: translucentOff });
  });
  document.getElementById("chk-opaque-cmp").addEventListener("change", (e) => {
    syncTranslucencyUI(e.target.checked);
    sendCmd({ type: "set_hair_mat", target: "both", opaque_compare: translucentOff });
  });
  document.getElementById("btn-reset-cloth").addEventListener("click", () => sendCmd({ type: "set_ezcloth", target: clothTarget, reset_cloth: true }));
  ["btn-tuning-save", "btn-cloth-save"].forEach((id) => {
    const el = document.getElementById(id);
    if (el) el.addEventListener("click", () => { saveTuningState(); });
  });
  ["btn-tuning-load", "btn-cloth-load"].forEach((id) => {
    const el = document.getElementById(id);
    if (el) el.addEventListener("click", () => { loadTuningState(false); });
  });
  ["btn-tuning-reset", "btn-cloth-reset-all"].forEach((id) => {
    const el = document.getElementById(id);
    if (el) el.addEventListener("click", () => { resetTuningState(); });
  });

  // Wind presets & gizmo toggle
  document.querySelectorAll("#wind-presets button").forEach((btn) => {
    btn.addEventListener("click", () => {
      Object.assign(windState, WIND_PRESETS[btn.dataset.wp]);
      syncWindUI();
      sendCmd({ type: "set_wind", target: "both", ...windState });
    });
  });
  document.getElementById("chk-wind-gizmo").addEventListener("change", (e) => sendCmd({ type: "set_wind", show_gizmo: e.target.checked }));
  const chkUseMinNd = document.getElementById("chk-use-min-nd");
  if (chkUseMinNd) {
    chkUseMinNd.addEventListener("change", (e) => {
      if (activePart === "all") sendCmd({ type: "set_ezcloth", target: clothTarget, use_min_normal_dist: e.target.checked });
      else sendCmd({ type: "set_ezcloth_part", part: activePart, target: partTargetAvatar(activePart), use_min_normal_dist: e.target.checked });
    });
  }
  const chkUseMaxNd = document.getElementById("chk-use-max-nd");
  if (chkUseMaxNd) {
    chkUseMaxNd.addEventListener("change", (e) => {
      if (activePart === "all") sendCmd({ type: "set_ezcloth", target: clothTarget, use_max_normal_dist: e.target.checked });
      else sendCmd({ type: "set_ezcloth_part", part: activePart, target: partTargetAvatar(activePart), use_max_normal_dist: e.target.checked });
    });
  }

  // Cheat & Debug
  let impulseStr = 1.0;
  document.getElementById("sl-impulse-str").addEventListener("input", (e) => {
    impulseStr = Number(e.target.value);
    document.getElementById("vl-impulse-str").textContent = impulseStr.toFixed(2);
  });
  document.getElementById("chk-nm-enabled").addEventListener("change", (e) => sendCmd({ type: "trigger_cheat", nm_enabled: e.target.checked }));
  document.getElementById("chk-show-sword").addEventListener("change", (e) => sendCmd({ type: "trigger_cheat", show_sword: e.target.checked }));
  document.getElementById("chk-enforce-grip").addEventListener("change", (e) => sendCmd({ type: "trigger_cheat", enforce_grip: e.target.checked }));
  document.querySelectorAll("[data-cheat]").forEach((btn) => {
    btn.addEventListener("click", () => sendCmd({ type: "trigger_cheat", action: btn.dataset.cheat, strength: impulseStr }));
  });
  document.getElementById("chk-auto-orbit").addEventListener("change", (e) => sendCmd({ type: "set_camera", auto_orbit: e.target.checked }));
  document.getElementById("sl-orbit-speed").addEventListener("input", (e) => {
    const sp = Number(e.target.value);
    document.getElementById("vl-orbit-speed").textContent = `${sp}°/s`;
    sendCmd({ type: "set_camera", auto_orbit_speed: sp });
  });

  // Config JSON Export / Apply
  document.getElementById("btn-export-cfg").addEventListener("click", async () => {
    if (!lastState) return;
    const cfg = { ez_params: lastState.ez_params, hair_params: lastState.hair_params, wind: { ...windState } };
    const txt = JSON.stringify(cfg, null, 2);
    document.getElementById("config-json").value = txt;
    try { await navigator.clipboard.writeText(txt); logEvent("Config JSON copied to clipboard"); } catch { logEvent("Config JSON exported to box"); }
  });
  document.getElementById("btn-apply-cfg").addEventListener("click", () => {
    try {
      const cfg = JSON.parse(document.getElementById("config-json").value);
      if (cfg.ez_params) sendCmd({ type: "set_ezcloth", target: clothTarget, ...cfg.ez_params });
      if (cfg.hair_params) sendCmd({ type: "set_hair_mat", target: clothTarget, ...cfg.hair_params });
      if (cfg.wind) { Object.assign(windState, cfg.wind); syncWindUI(); sendCmd({ type: "set_wind", target: "both", ...windState }); }
      logEvent("Applied JSON config");
    } catch (err) {
      logEvent("ERR invalid JSON: " + err.message);
    }
  });
  document.getElementById("btn-clear-log").addEventListener("click", () => { logs.length = 0; eventLog.textContent = ""; });

  // Profiler KPIs + Scrolling Chart
  const pCanvas = document.getElementById("profiler-chart");
  const pCtx = pCanvas.getContext("2d");
  const kpiGrid = document.getElementById("kpi-grid");

  function drawProfilerChart() {
    const w = pCanvas.width, h = pCanvas.height;
    pCtx.clearRect(0, 0, w, h);
    const maxMs = 34;
    // Grid lines & 16.6ms 60fps target line
    pCtx.strokeStyle = "#1f3046"; pCtx.lineWidth = 1;
    for (const ms of [8, 16.6, 25]) {
      const y = h - (ms / maxMs) * (h - 16) - 8;
      pCtx.strokeStyle = ms === 16.6 ? "#ff5c6c99" : "#1f3046";
      pCtx.beginPath(); pCtx.moveTo(0, y); pCtx.lineTo(w, y); pCtx.stroke();
      pCtx.fillStyle = "#7e96b2"; pCtx.font = "10px ui-monospace, monospace";
      pCtx.fillText(ms + "ms", 4, y - 3);
    }
    const drawSeries = (key, color) => {
      if (profSamples.length < 2) return;
      pCtx.strokeStyle = color; pCtx.lineWidth = 2; pCtx.beginPath();
      profSamples.forEach((pt, idx) => {
        const x = (idx / 59) * (w - 8) + 4;
        const y = h - Math.min(1, pt[key] / maxMs) * (h - 16) - 8;
        if (idx === 0) pCtx.moveTo(x, y); else pCtx.lineTo(x, y);
      });
      pCtx.stroke();
    };
    drawSeries("frame", "#5caeff");
    drawSeries("anim", "#ffa85b");
    drawSeries("ez", "#56efda");
  }

  function updateKPIs(s) {
    const frameArr = profSamples.map((x) => x.frame).sort((a, b) => a - b);
    const avg = frameArr.length ? frameArr.reduce((a, b) => a + b, 0) / frameArr.length : 0;
    const p95 = frameArr.length ? frameArr[Math.min(frameArr.length - 1, Math.floor(frameArr.length * 0.95))] : 0;
    const staticMemLabel = Number(s.mem_static_mb) > 0.05
      ? `${Number(s.mem_static_mb).toFixed(1)} MB`
      : (performance.memory && performance.memory.usedJSHeapSize
        ? `${(performance.memory.usedJSHeapSize / 1048576).toFixed(0)} MB JS`
        : "N/A (Web)");
    const kpis = [
      ["FPS", s.fps, s.fps < 30 ? "warn" : ""],
      ["Frame Avg", avg.toFixed(1) + " ms", ""],
      ["Frame P95", p95.toFixed(1) + " ms", p95 > 24 ? "warn" : ""],
      ["EzCloth", Number(s.ezcloth_ms).toFixed(2) + " ms", ""],
      ["Anim / NM", `${Number(s.anim_ms).toFixed(1)} / ${Number(s.nm_ms).toFixed(1)} ms`, ""],
      ["Draw Calls", s.draw_calls, ""],
      ["Triangles", Math.round((s.primitives || 0) / 1000) + "k", ""],
      ["Static Mem", staticMemLabel, ""],
      ["Cloth Mesh", s.quad_stats && s.quad_stats.quad_count ? `${s.particles}p/${s.quad_stats.quad_count}q/${s.hair_bones}b` : `${s.particles}p/${s.links}l/${s.hair_bones}b`, ""],
      ["Min Face Gap", Number(s.min_face_gap_mm).toFixed(2) + " mm", s.min_face_gap_mm < 1.0 && s.particles > 0 ? "bad" : ""],
      ["Peak Swing", Number(s.peak_motion_mm).toFixed(1) + " mm", ""],
      ["Audit Errs", s.audit_errors, s.audit_errors > 0 ? "bad" : ""],
    ];
    kpiGrid.innerHTML = kpis.map(([l, v, cls]) => `<div class="kpi ${cls}"><div class="k-lbl">${l}</div><div class="k-val">${v}</div></div>`).join("");
  }

  // Receive telemetry from Godot iframe
  let prevClipKey = "";
  window.addEventListener("message", (ev) => {
    const msg = ev.data;
    if (!msg || msg.type !== "gd_state" || !msg.state) return;
    frameReady = true;
    while (cmdBacklog.length) sendCmd(cmdBacklog.shift());

    const s = msg.state;
    lastState = s;

    if (s.loading && !s.ready) {
      loadingOverlay.classList.remove("hidden");
      loadingText.textContent = s.load_msg || "Loading...";
      statusBadge.textContent = "LOADING";
      statusBadge.className = "badge";
    } else if (String(s.load_msg || "").startsWith("ERR")) {
      loadingOverlay.classList.add("hidden");
      statusBadge.textContent = "ERROR";
      statusBadge.className = "badge err";
      logEvent(s.load_msg);
    } else if (s.ready) {
      loadingOverlay.classList.add("hidden");
      statusBadge.textContent = s.loading ? s.load_msg : "LIVE";
      statusBadge.className = "badge ok";
      if (!bootAutoLoaded) {
        bootAutoLoaded = true;
        loadTuningState(true);
      }
    }

    fpsBadge.textContent = `${s.fps} FPS`;
    if (turntableSlider && !userTurntabling && document.activeElement !== turntableSlider && s.char_yaw_deg !== undefined) {
      const yd = Math.round(Number(s.char_yaw_deg));
      turntableSlider.value = String(yd);
      if (turntableReadout) turntableReadout.textContent = `${yd}°`;
    }
    if (btnJump) {
      btnJump.classList.toggle("airborne", Boolean(s.jump_active));
    }
    if (s.cam_dist !== undefined) {
      const zr = document.getElementById("zoom-readout");
      if (zr) zr.textContent = `${Number(s.cam_dist).toFixed(1)}m`;
    }
    const curClip = s.active_char === "tachy" ? s.clip_tachy : s.clip_eve;
    hudChip.textContent = `${String(s.active_char).toUpperCase()} · ${String(curClip).split("/").pop()} · ${Number(s.clip_time).toFixed(2)}s · Wind ${Number(s.wind_strength).toFixed(2)}`;
    document.getElementById("time-readout").textContent = `${Number(s.clip_time).toFixed(2)} / ${Number(s.clip_duration).toFixed(2)}s`;
    if (!userSeeking && s.clip_duration > 0) {
      seekSlider.value = String(Math.min(1, s.clip_time / s.clip_duration));
    }

    // Sync character switcher, checkboxes, wind sliders/compass, and clips from gd_state
    if (s.active_char && s.active_char !== activeChar) {
      activeChar = s.active_char;
      document.querySelectorAll("#char-switch button").forEach((b) => b.classList.toggle("active", b.dataset.char === activeChar));
      renderClips();
    }
    const chkMap = [
      ["chk-sim-mesh", s.show_sim_mesh],
      ["chk-wind-gizmo", s.show_wind_gizmo],
      ["chk-nm-enabled", s.nm_enabled],
      ["chk-opaque-cmp", s.opaque_compare],
      ["chk-stiff-map", s.hair_params ? Number(s.hair_params.show_stiff_map) > 0.5 : undefined],
      ["chk-ez-enabled", s.ez_params ? s.ez_params.enabled : undefined],
    ];
    for (const [id, val] of chkMap) {
      const el = document.getElementById(id);
      if (el && typeof val === "boolean" && document.activeElement !== el) {
        el.checked = val;
      }
    }
    if (typeof s.opaque_compare === "boolean") {
      syncTranslucencyUI(s.opaque_compare);
    }
    if (!draggingCompass && !Object.values(windInputs).some((o) => document.activeElement === o.inp)) {
      if (s.wind_strength !== undefined) windState.strength = Number(s.wind_strength);
      if (s.wind_azimuth_deg !== undefined) windState.azimuth_deg = Number(s.wind_azimuth_deg);
      if (s.wind_elevation_deg !== undefined) windState.elevation_deg = Number(s.wind_elevation_deg);
      if (s.wind_gust !== undefined) windState.gust = Number(s.wind_gust);
      if (s.wind_freq !== undefined) windState.freq = Number(s.wind_freq);
      syncWindUI();
    }

    // Sync sliders once on first ready or clip changes without fighting user drag
    if (curClip !== prevClipKey) {
      prevClipKey = curClip;
      renderClips();
    }
    if (s.part_params && !dragCurveHandle) {
      for (const [pk, pv] of Object.entries(s.part_params)) {
        if (pv?.alpha_curve && partCurves[pk]) {
          partCurves[pk] = sanitizeCurve(pv.alpha_curve, partCurves[pk]);
        }
      }
    }
    syncPartUI(s);
    syncSlidersFromState(s);
    if (!dragCurveHandle && document.getElementById("pane-cloth")?.classList.contains("active")) {
      drawAlphaCurve();
    }

    profSamples.push({ frame: Number(s.frame_ms) || 0, ez: Number(s.ezcloth_ms) || 0, anim: (Number(s.anim_ms) || 0) + (Number(s.nm_ms) || 0) });
    if (profSamples.length > 60) profSamples.shift();
    updateKPIs(s);
    if (document.getElementById("pane-profiler").classList.contains("active")) drawProfilerChart();
  });

  // Boot: load 41-clip manifest
  updatePartSliderVisibility();
  drawAlphaCurve();
  syncWindUI();
  drawWindCompass();
  fetch("/assets/motions_manifest.json")
    .then((r) => r.json())
    .then((m) => {
      manifestClips = m.clips || [];
      logEvent(`Manifest loaded: ${manifestClips.length} clips`);
      renderClips();
    })
    .catch((err) => logEvent("ERR manifest fetch: " + err.message));
})();
