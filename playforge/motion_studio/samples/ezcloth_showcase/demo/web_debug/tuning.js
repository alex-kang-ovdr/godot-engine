// Shared by both Godot exports. Only the adapters know the solver command format.
window.MotionTuning = (() => {
  "use strict";

  const CHARACTERS = [
    { id: "eve", label: "EVE", engine: "nm", group: "Stellar Blade · NM" },
    { id: "tachy", label: "TACHY", engine: "nm", group: "Stellar Blade · NM" },
    { id: "sparrow_rogue", label: "Sparrow · Rogue", engine: "paragon", group: "Paragon · 5종" },
    { id: "sparrow_default", label: "Sparrow · Default", engine: "paragon", group: "Paragon · 5종" },
    { id: "countess_shogun", label: "Countess · Shogun", engine: "paragon", group: "Paragon · 5종" },
    { id: "countess_default", label: "Countess · Default", engine: "paragon", group: "Paragon · 5종" },
    { id: "gideon_default", label: "Gideon · Default", engine: "paragon", group: "Paragon · 5종" },
  ];

  const BACKGROUNDS = [
    { id: "arena", label: "아레나 (Arena)" },
    { id: "ue4_studio", label: "UE4 스튜디오" },
    { id: "dramatic_rim", label: "드라마틱 림" },
    { id: "neutral_lab", label: "뉴트럴 랩" },
    { id: "hero_select", label: "히어로 셀렉트" },
  ];

  const EZ_SLIDERS = [
    ["stiffness", "Stiffness", 0.10, 1.00, 0.01, 2],
    ["lateral_stiffness", "Lateral", 0.00, 1.00, 0.01, 2],
    ["bend_stiffness", "Bend", 0.00, 1.00, 0.01, 2],
    ["stretch_stiffness", "Stretch", 0.10, 1.00, 0.01, 2],
    ["damping", "Damping", 0.000, 0.45, 0.001, 3],
    ["local_range_scale", "Local Range", 0.20, 3.00, 0.05, 2],
    ["local_range_stiffness", "Range Stiff", 0.00, 1.00, 0.01, 2],
    ["particle_friction", "Friction", 0.00, 1.00, 0.01, 2],
    ["radius_scale", "Collider Scale", 0.80, 1.20, 0.01, 2],
    ["min_normal_dist", "Min Normal m", -0.20, 0.05, 0.005, 3],
    ["max_normal_dist", "Max Normal m", 0.00, 0.35, 0.005, 3],
    ["normal_stiffness", "Normal Stiff", 0.00, 1.00, 0.02, 2],
    ["face_clearance_mm", "Face Gap mm", 1.00, 8.00, 0.25, 2],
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

  const WIND_SLIDERS = [
    ["strength", "Strength", 0.00, 3.00, 0.05, 2],
    ["azimuth_deg", "Azimuth °", -180, 180, 1, 0],
    ["elevation_deg", "Elevation °", -45, 60, 1, 0],
    ["gust", "Gust Amp", 0.00, 1.50, 0.05, 2],
    ["freq", "Turb. Freq Hz", 0.5, 12.0, 0.1, 1],
  ];

  const WIND_PRESETS = {
    calm:   { strength: 0.00, azimuth_deg: 20, elevation_deg: 10, gust: 0.45, freq: 4.2 },
    breeze: { strength: 0.85, azimuth_deg: 35, elevation_deg: 8,  gust: 0.40, freq: 3.2 },
    gale:   { strength: 2.10, azimuth_deg: 88, elevation_deg: 5,  gust: 0.55, freq: 5.5 },
    storm:  { strength: 2.85, azimuth_deg: -60, elevation_deg: 32, gust: 1.05, freq: 8.2 },
  };

  const DEFAULT_PARAGON_ALPHA_CURVE = {
    fixed_end: 0.10,
    free_start: 0.56,
    mid_x: 0.34,
    mid_y: 0.42,
    free_floor: 0.20,
  };

  const CURVE_PRESETS = {
    root_lock:   { fixed_end: 0.32, free_start: 0.72, mid_x: 0.52, mid_y: 0.48, free_floor: 0.06 },
    free_sway:   { fixed_end: 0.04, free_start: 0.42, mid_x: 0.22, mid_y: 0.36, free_floor: 0.02 },
    strong_lock: { fixed_end: 0.55, free_start: 0.92, mid_x: 0.74, mid_y: 0.58, free_floor: 0.22 },
    linear:      { fixed_end: 0.05, free_start: 0.95, mid_x: 0.50, mid_y: 0.50, free_floor: 0.05 },
  };

  const PARAGON_CLOTH_PRESETS = {
    "Natural":   { stiffness: 0.90, stretch_stiffness: 0.95, bend_stiffness: 0.28, damping: 0.045, local_range_scale: 1.00, particle_friction: 0.40, gravity_scale: 1.00 },
    "Silky":     { stiffness: 0.72, stretch_stiffness: 0.85, bend_stiffness: 0.10, damping: 0.015, local_range_scale: 1.45, particle_friction: 0.20, gravity_scale: 1.05 },
    "Free Flow": { stiffness: 0.60, stretch_stiffness: 0.78, bend_stiffness: 0.06, damping: 0.008, local_range_scale: 1.85, particle_friction: 0.12, gravity_scale: 1.00 },
    "Stiff":     { stiffness: 0.99, stretch_stiffness: 1.00, bend_stiffness: 0.88, damping: 0.220, local_range_scale: 0.35, particle_friction: 0.70, gravity_scale: 0.55 },
    "Wind Test": { stiffness: 0.80, stretch_stiffness: 0.90, bend_stiffness: 0.16, damping: 0.025, local_range_scale: 1.60, particle_friction: 0.20, gravity_scale: 0.95, wind_strength: 1.80 },
    "Zero-G":    { stiffness: 0.75, stretch_stiffness: 0.88, bend_stiffness: 0.18, damping: 0.030, local_range_scale: 1.50, particle_friction: 0.20, gravity_scale: 0.00, wind_strength: 0.55 },
  };

  const PARAGON_SLIDER_KEYS = new Set([
    "stiffness",
    "stretch_stiffness",
    "bend_stiffness",
    "damping",
    "local_range_scale",
    "particle_friction",
    "radius_scale",
    "wind_scale",
  ]);

  const SPRING_TOGGLE_KEYS = [
    "enable_standard",
    "enable_stretch",
    "enable_bend",
    "enable_local_range",
  ];

  const SPRING_GROUPS = [
    { id: "standard", label: "Standard Spring", toggleKey: "enable_standard", keys: ["stiffness", "lateral_stiffness"] },
    { id: "stretch", label: "Stretch Spring", toggleKey: "enable_stretch", keys: ["stretch_stiffness"] },
    { id: "bend", label: "Bend Spring", toggleKey: "enable_bend", keys: ["bend_stiffness", "bang_bend_stiffness", "bang_max_bend_deg"] },
    { id: "local_range", label: "Local Range Spring", toggleKey: "enable_local_range", keys: ["local_range_scale", "local_range_stiffness", "min_normal_dist", "max_normal_dist", "normal_stiffness"], hasNormalDist: true },
    { id: "solver", label: "Solver · Damping · Detail", toggleKey: null, keys: ["damping", "particle_friction", "radius_scale", "wind_scale", "face_clearance_mm", "tail_anti_clump", "tail_anti_splay", "bang_alpha_stiff", "bang_lift", "side_wisp_scale", "iterations", "substeps"] },
  ];

  const PARAGON_SLIDERS = EZ_SLIDERS.filter(([key]) => PARAGON_SLIDER_KEYS.has(key));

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
    const b = base || DEFAULT_PARAGON_ALPHA_CURVE;
    const fe = Math.max(0, Math.min(0.92, Number(cv?.fixed_end ?? b.fixed_end)));
    const fs = Math.max(fe + 0.04, Math.min(1.0, Number(cv?.free_start ?? b.free_start)));
    const mx = Math.max(fe + 0.01, Math.min(fs - 0.01, Number(cv?.mid_x ?? b.mid_x)));
    const my = Math.max(0, Math.min(1.0, Number(cv?.mid_y ?? b.mid_y)));
    const fl = Math.max(0, Math.min(0.95, Number(cv?.free_floor ?? b.free_floor)));
    return {
      fixed_end: Number(fe.toFixed(3)),
      free_start: Number(fs.toFixed(3)),
      mid_x: Number(mx.toFixed(3)),
      mid_y: Number(my.toFixed(3)),
      free_floor: Number(fl.toFixed(3)),
    };
  }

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
      inp.setAttribute("aria-label", label);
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

  function buildSpringGroups(containerId, specs, groups, onSliderChange, onToggleChange) {
    const root = document.getElementById(containerId);
    const specByKey = new Map(specs.map((s) => [s[0], s]));
    const normalDistRow = document.getElementById("normal-dist-row");
    const inputs = {};
    const toggles = {};
    const groupEls = {};

    for (const grp of groups) {
      const box = document.createElement("div");
      box.className = "spring-group";
      box.dataset.group = grp.id;

      const hdr = document.createElement("div");
      hdr.className = "spring-group-hdr";
      const title = document.createElement("span");
      title.className = "spring-group-title";
      title.textContent = grp.label;
      hdr.appendChild(title);

      if (grp.toggleKey) {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.className = "spring-toggle";
        btn.dataset.springToggle = grp.toggleKey;
        btn.setAttribute("aria-pressed", "true");
        btn.textContent = "ON";
        btn.addEventListener("click", () => {
          const next = btn.getAttribute("aria-pressed") !== "true";
          btn.setAttribute("aria-pressed", String(next));
          btn.textContent = next ? "ON" : "OFF";
          box.classList.toggle("is-off", !next);
          onToggleChange(grp.toggleKey, next);
        });
        hdr.appendChild(btn);
        toggles[grp.toggleKey] = { btn, groupEl: box };
      }
      box.appendChild(hdr);

      if (grp.hasNormalDist && normalDistRow) {
        box.appendChild(normalDistRow);
      }

      const body = document.createElement("div");
      body.className = "spring-group-body slider-grid";
      for (const key of grp.keys) {
        const spec = specByKey.get(key);
        if (!spec) continue;
        const [, label, min, max, step, dec] = spec;
        const row = document.createElement("div");
        row.className = "slider-row";
        row.dataset.key = key;
        const lbl = document.createElement("span");
        lbl.textContent = label;
        const inp = document.createElement("input");
        inp.type = "range";
        inp.setAttribute("aria-label", label);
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
          onSliderChange(key, n);
        });
        row.append(lbl, inp, val);
        body.appendChild(row);
        inputs[key] = { row, inp, val, dec };
      }
      box.appendChild(body);
      root.appendChild(box);
      groupEls[grp.id] = { el: box, keys: grp.keys.slice(), toggleKey: grp.toggleKey };
    }

    return { inputs, toggles, groups: groupEls };
  }

  function mountWind(windState, onChange) {
    const windInputs = buildSliderGroup("wind-sliders", WIND_SLIDERS, (k, v) => {
      windState[k] = v;
      drawWindCompass();
      onChange();
    });

    function syncWindUI() {
      for (const [k, obj] of Object.entries(windInputs)) {
        if (windState[k] === undefined) continue;
        obj.inp.value = String(windState[k]);
        obj.val.textContent = Number(windState[k]).toFixed(obj.dec);
      }
      drawWindCompass();
    }

    const compass = document.getElementById("wind-compass");
    const wctx = compass.getContext("2d");
    const windReadout = document.getElementById("wind-readout");
    let draggingCompass = false;

    function drawWindCompass() {
      const w = compass.width, h = compass.height, cx = w / 2, cy = h / 2, r = w * 0.31;
      wctx.clearRect(0, 0, w, h);
      wctx.strokeStyle = "#243750";
      wctx.lineWidth = 1;
      for (const f of [0.33, 0.66, 1.0]) {
        wctx.beginPath(); wctx.arc(cx, cy, r * f, 0, Math.PI * 2); wctx.stroke();
      }
      wctx.beginPath(); wctx.moveTo(cx - r, cy); wctx.lineTo(cx + r, cy); wctx.moveTo(cx, cy - r); wctx.lineTo(cx, cy + r); wctx.stroke();

      wctx.fillStyle = "#8ea5c0";
      wctx.font = "600 10px ui-monospace, monospace";
      wctx.textAlign = "center";
      wctx.fillText("BACK", cx, 12);
      wctx.fillText("FRONT", cx, h - 6);
      wctx.fillText("L +X", w - 22, cy + 3);
      wctx.fillText("R -X", 22, cy + 3);

      wctx.fillStyle = "#ffa85b";
      wctx.beginPath(); wctx.arc(cx, cy, 5, 0, Math.PI * 2); wctx.fill();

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
      onChange();
    }
    compass.addEventListener("pointerdown", (e) => { draggingCompass = true; compass.setPointerCapture(e.pointerId); compassPointer(e); });
    compass.addEventListener("pointermove", (e) => { if (draggingCompass) compassPointer(e); });
    compass.addEventListener("pointerup", () => { draggingCompass = false; });

    document.querySelectorAll("#wind-presets button").forEach((btn) => {
      btn.addEventListener("click", () => {
        Object.assign(windState, WIND_PRESETS[btn.dataset.wp]);
        syncWindUI();
        onChange();
      });
    });

    compass.addEventListener("lostpointercapture", () => { draggingCompass = false; });
    syncWindUI();
    return {
      syncWindUI,
      drawWindCompass,
      editing: () => draggingCompass || Object.values(windInputs).some(o => document.activeElement === o.inp),
    };
  }

  function toolbar(onChange) {
    const bar = document.getElementById("physics-toolbar");
    const toggles = { bone_mapping: "본 매핑", debug_sim_mesh: "심 메시", debug_bones: "본 보기", debug_colliders: "충돌체" };
    const buttons = {};
    for (const [key, label] of Object.entries(toggles)) {
      const button = document.createElement("button");
      button.id = key;
      button.textContent = label;
      button.type = "button";
      button.setAttribute("aria-pressed", "false");
      button.onclick = () => {
        const value = button.getAttribute("aria-pressed") !== "true";
        button.setAttribute("aria-pressed", String(value));
        onChange(key, value);
      };
      bar.append(button);
      buttons[key] = button;
    }
    const gravity = buildSliderGroup(bar.id, [["gravity_scale", "중력", 0, 2, 0.05, 2]], onChange).gravity_scale;
    gravity.inp.id = "gravity";
    const sync = values => {
      for (const [key, button] of Object.entries(buttons)) {
        if (typeof values[key] === "boolean") button.setAttribute("aria-pressed", String(values[key]));
      }
      if (values.gravity_scale != null && !gravity.inp.matches(":active")) {
        gravity.inp.value = values.gravity_scale;
        gravity.val.textContent = Number(values.gravity_scale).toFixed(2);
      }
    };
    sync({ gravity_scale: 1 });
    return sync;
  }

  // A single v2 document on loopback. Read-only mobile previews keep local overrides.
  function storage(character = "") {
    const key = "ms_tuning_state_v1" + (character ? ":" + character : "");
    const integrated = !character || document.body.hasAttribute("data-studio");
    const local = integrated && ["localhost", "127.0.0.1"].includes(location.hostname);
    const endpoint = "/api/tuning" + (character ? "/paragon/" + encodeURIComponent(character) : "");
    async function save(snapshot) {
      const body = JSON.stringify(snapshot);
      let cached = false;
      try { localStorage.setItem(key, body); cached = true; } catch {}
      if (local) {
        try {
          const res = await fetch(endpoint, { method: "POST", headers: { "Content-Type": "application/json" }, body });
          if (res.ok && (await res.json()).ok) return "서버";
        } catch {}
      }
      return cached ? "브라우저" : "";
    }
    async function load() {
      let cached;
      try { cached = JSON.parse(localStorage.getItem(key)); } catch {}
      if (local || (integrated && !cached)) {
        try {
          const res = await fetch(local ? endpoint : "/api/tuning", { cache: "no-store" });
          const data = res.ok && await res.json();
          const snap = !local && character ? data.state?.paragon?.[character] : data.state;
          if (snap) return { snap, src: "서버" };
        } catch {}
      }
      return { snap: cached, src: "브라우저" };
    }
    return { save, load };
  }

  function paragonProfiles(onChange = () => {}) {
    const profiles = new Map();
    let active = null;
    const windDefaults = { ...WIND_PRESETS.calm };
    const ranges = new Map([
      ...PARAGON_SLIDERS.map(([key, , min, max]) => [key, [min, max]]),
      ["travel_scale", [0.2, 3.0]],
      ["gravity_scale", [0, 2]],
      ...WIND_SLIDERS.map(([key, , min, max]) => [key, [min, max]]),
    ]);
    const paramKeys = new Set([...PARAGON_SLIDER_KEYS, "travel_scale", "gravity_scale"]);
    const windKeys = new Set(WIND_SLIDERS.map(([key]) => key));

    function publicProfile(profile = active) {
      if (!profile) return null;
      return {
        id: profile.id,
        params: { ...profile.params },
        wind: { ...profile.wind },
        part_params: structuredClone(profile.part_params || {}),
        selected_part: profile.selected_part || "all",
        segments: profile.segments || 4,
        status: profile.status,
        part: profile.part,
      };
    }
    function notify(profile = active, opts = {}) {
      onChange(publicProfile(profile), opts);
    }
    function clampKnown(target, patch, allowed) {
      if (!patch || typeof patch !== "object" || Array.isArray(patch)) return;
      for (const [key, value] of Object.entries(patch)) {
        if (!allowed.has(key) || !ranges.has(key) || !Number.isFinite(Number(value))) continue;
        const [min, max] = ranges.get(key);
        target[key] = Math.max(min, Math.min(max, Number(value)));
      }
      if (target.local_range_scale !== undefined && patch.travel_scale === undefined && target.travel_scale !== undefined) {
        target.travel_scale = target.local_range_scale;
      } else if (patch.travel_scale !== undefined && patch.local_range_scale === undefined && target.travel_scale !== undefined) {
        target.local_range_scale = target.travel_scale;
      }
    }
    function defaults(profile) {
      const range = Number(profile.defaults.local_range_scale ?? profile.defaults.travel_scale ?? 1.0);
      profile.params = {
        ...profile.defaults,
        local_range_scale: range,
        travel_scale: range,
        wind_scale: Number(profile.defaults.wind_scale ?? 1.0),
        enabled: profile.defaults.enabled !== false,
        enable_standard: profile.defaults.enable_standard !== false,
        enable_stretch: profile.defaults.enable_stretch !== false,
        enable_bend: profile.defaults.enable_bend !== false,
        enable_local_range: profile.defaults.enable_local_range !== false,
      };
      profile.wind = { ...windDefaults };
      profile.part_params = {};
      profile.selected_part = "all";
      profile.status = "기본값";
    }

    async function restore(profile, automatic = false) {
      const request = ++profile.revision;
      let loaded = { snap: null, src: "브라우저" };
      try { loaded = await profile.store.load(); } catch {}
      if (profile.revision !== request) return publicProfile(profile);
      const snap = loaded?.snap;
      if (snap?.active_char === profile.id && snap.version === 2 && snap.ez_params && snap.wind) {
        defaults(profile);
        clampKnown(profile.params, snap.ez_params, paramKeys);
        clampKnown(profile.wind, snap.wind, windKeys);
        profile.params.enabled = snap.ez_params.enabled !== false;
        for (const fk of SPRING_TOGGLE_KEYS) {
          profile.params[fk] = snap.ez_params[fk] !== false;
        }
        if (snap.part_params && typeof snap.part_params === "object" && !Array.isArray(snap.part_params)) {
          profile.part_params = structuredClone(snap.part_params);
        }
        if (typeof snap.selected_part === "string" && snap.selected_part) {
          profile.selected_part = snap.selected_part;
        }
        if (snap.segments === 2 || snap.segments === 4) {
          profile.segments = snap.segments;
        }
        profile.status = `${loaded.src || "브라우저"} 로드`;
        if (profile === active) notify(profile, { full: true });
      } else if (!automatic) {
        profile.status = "저장된 상태 없음";
        if (profile === active) notify(profile, { full: false });
      }
      return publicProfile(profile);
    }

    function bind(state) {
      if (!state || !state.model || !state.tuning_defaults || typeof state.tuning_defaults !== "object") return null;
      if (active?.id === state.model) return null;
      const existing = profiles.get(state.model);
      if (existing) {
        active = existing;
        notify(active, { full: true });
        return publicProfile(active);
      }
      const profile = {
        id: state.model,
        defaults: { ...state.tuning_defaults },
        params: {},
        wind: {},
        part_params: {},
        selected_part: "all",
        segments: state.segments === 2 ? 2 : 4,
        status: "기본값",
        part: state.tuning_part || "",
        revision: 0,
        store: storage(state.model),
      };
      defaults(profile);
      profiles.set(profile.id, profile);
      active = profile;
      notify(active, { full: false });
      return restore(profile, true);
    }

    function update(patch = {}, windPatch = {}, opts = {}) {
      if (!active) return null;
      clampKnown(active.params, patch, paramKeys);
      clampKnown(active.wind, windPatch, windKeys);
      if (patch && typeof patch === "object" && patch.enabled !== undefined) {
        active.params.enabled = patch.enabled !== false;
      }
      if (patch && typeof patch === "object") {
        for (const fk of SPRING_TOGGLE_KEYS) {
          if (patch[fk] !== undefined) active.params[fk] = Boolean(patch[fk]);
        }
      }
      active.revision++;
      active.status = "변경됨";
      notify(active, { full: Boolean(opts.full) });
      return publicProfile(active);
    }

    function updatePart(partId, patch = {}) {
      if (!active || !partId || partId === "all") return update(patch);
      const cur = { ...(active.part_params[partId] || {}) };
      clampKnown(cur, patch, paramKeys);
      if (patch.enabled !== undefined) cur.enabled = patch.enabled !== false;
      for (const fk of SPRING_TOGGLE_KEYS) {
        if (patch[fk] !== undefined) {
          cur[fk] = Boolean(patch[fk]);
          if (partId === "main") active.params[fk] = Boolean(patch[fk]);
        }
      }
      if (patch.use_alpha_curve !== undefined) cur.use_alpha_curve = Boolean(patch.use_alpha_curve);
      if (patch.alpha_curve && typeof patch.alpha_curve === "object") {
        cur.alpha_curve = sanitizeCurve(patch.alpha_curve, cur.alpha_curve || DEFAULT_PARAGON_ALPHA_CURVE);
        cur.use_alpha_curve = patch.use_alpha_curve !== false;
      }
      active.part_params[partId] = cur;
      if (partId === "main") {
        clampKnown(active.params, patch, paramKeys);
      }
      active.revision++;
      active.status = "변경됨";
      notify(active, { full: false, skipGlobalPush: partId !== "main" });
      return publicProfile(active);
    }

    function updateCurve(partId, curve) {
      const target = !partId || partId === "all" ? "main" : partId;
      const base = active?.part_params?.[target]?.alpha_curve || DEFAULT_PARAGON_ALPHA_CURVE;
      return updatePart(target, { alpha_curve: sanitizeCurve(curve, base), use_alpha_curve: true });
    }

    function applyPreset(presetName, partId = "all") {
      if (!active) return null;
      const preset = PARAGON_CLOTH_PRESETS[presetName];
      if (!preset) return null;
      const { wind_strength, ...clothPatch } = preset;
      const windPatch = wind_strength !== undefined ? { strength: wind_strength } : {};
      if (!partId || partId === "all") {
        return update(clothPatch, windPatch, { full: true });
      }
      if (wind_strength !== undefined) {
        clampKnown(active.wind, windPatch, windKeys);
      }
      return updatePart(partId, clothPatch);
    }

    function resetPart(partId = "all") {
      if (!active) return null;
      if (!partId || partId === "all") {
        active.revision++;
        defaults(active);
        notify(active, { full: true });
        return publicProfile(active);
      }
      delete active.part_params[partId];
      if (partId === "main") {
        const range = Number(active.defaults.local_range_scale ?? active.defaults.travel_scale ?? 1.0);
        Object.assign(active.params, {
          stiffness: active.defaults.stiffness,
          stretch_stiffness: active.defaults.stretch_stiffness,
          bend_stiffness: active.defaults.bend_stiffness,
          damping: active.defaults.damping,
          particle_friction: active.defaults.particle_friction,
          local_range_scale: range,
          travel_scale: range,
          wind_scale: 1.0,
          enable_standard: true,
          enable_stretch: true,
          enable_bend: true,
          enable_local_range: true,
        });
      }
      active.revision++;
      active.status = "변경됨";
      notify(active, { full: false, skipGlobalPush: true });
      return publicProfile(active);
    }

    function setSelectedPart(partId) {
      if (!active) return;
      active.selected_part = partId || "all";
    }

    function setSegments(seg) {
      if (!active || (seg !== 2 && seg !== 4)) return;
      active.segments = seg;
    }

    async function save() {
      if (!active) return null;
      const profile = active;
      const revision = ++profile.revision;
      let where = "";
      try {
        const range = Number(profile.params.local_range_scale ?? profile.params.travel_scale ?? 1.0);
        const payload = {
          version: 2,
          active_char: profile.id,
          saved_at: new Date().toISOString(),
          ez_params: { ...profile.params, local_range_scale: range, travel_scale: range },
          wind: { ...profile.wind },
          part_params: structuredClone(profile.part_params || {}),
          selected_part: profile.selected_part || "all",
          segments: profile.segments || 4,
        };
        where = await profile.store.save(payload);
      } catch {}
      if (profile.revision !== revision) return publicProfile(profile);
      profile.status = where ? `${where} 저장` : "저장 실패";
      if (active === profile) notify(profile, { full: false, skipGlobalPush: true });
      return publicProfile(profile);
    }

    function reset() {
      if (!active) return null;
      active.revision++;
      defaults(active);
      notify(active, { full: true });
      return publicProfile(active);
    }

    function clear() {
      active = null;
      notify(null, { full: false });
    }

    return {
      bind,
      current: () => publicProfile(),
      update,
      updatePart,
      updateCurve,
      applyPreset,
      resetPart,
      setSelectedPart,
      setSegments,
      save,
      load: () => active ? restore(active, false) : Promise.resolve(null),
      reset,
      clear,
    };
  }

  return {
    CHARACTERS,
    BACKGROUNDS,
    EZ_SLIDERS,
    WIND_PRESETS,
    WIND_SLIDERS,
    PARAGON_SLIDERS,
    PARAGON_SLIDER_KEYS,
    SPRING_GROUPS,
    SPRING_TOGGLE_KEYS,
    PARAGON_CLOTH_PRESETS,
    DEFAULT_PARAGON_ALPHA_CURVE,
    CURVE_PRESETS,
    evalAlphaCurve,
    sanitizeCurve,
    buildSliderGroup,
    buildSpringGroups,
    mountWind,
    toolbar,
    storage,
    paragonProfiles,
  };
})();
