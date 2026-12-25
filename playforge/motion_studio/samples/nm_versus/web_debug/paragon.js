// Paragon uses the same workbench controls, cloth tuning UI, and profile store as NM.
// Only the Godot renderer and its telemetry protocol differ.
function ParagonStudio(ui) {
  "use strict";
  const el = id => document.getElementById(id);
  const player = el("paragon-frame");
  const query = new URLSearchParams(location.search);
  const clips = new Map();
  let initialRadius = Number(query.get("radius"));
  const views = {
    bone_mapping: query.get("mapping") !== "surface",
    debug_bones: query.get("bones") === "1" || location.hash === "#cape",
    debug_skeleton: query.get("skeleton") === "1",
    debug_sim_mesh: query.get("wire") === "1",
    debug_colliders: query.get("colliders") === "1",
    show_stiff_map: query.get("wire") === "1",
    heatmap_mode: "alpha",
    heatmap_curve: null,
  };
  let id = "", ready = false, state = null, pending = null, segments = query.get("segments") === "2" ? 2 : 4;
  let characterCount = 1;
  let play = { playing: true, speed: 1, loop: true, auto_cycle: false };

  function labelOf(charId) {
    const entry = MotionTuning.CHARACTERS.find(c => c.id === charId);
    return entry ? entry.label : charId;
  }

  function isParagonId(charId) {
    return document.body.dataset.paragon === "1" &&
      MotionTuning.CHARACTERS.some(c => c.engine === "paragon" && c.id === charId);
  }

  const profiles = MotionTuning.paragonProfiles((profile, opts = {}) => {
    if (!profile || profile.id !== id) return;
    el("tuning-status").textContent = profile.status;
    el("chk-ez-enabled").checked = profile.params.enabled !== false;
    ui.syncToolbar({ ...views, ...profile.params });
    Object.assign(ui.windState, profile.wind);
    ui.syncWindUI();
    if (!opts.skipGlobalPush) {
      clearTimeout(pending);
      pending = setTimeout(() => applyProfile(Boolean(opts.full)), 55);
    }
  });

  function post(type, args = {}) {
    if (ready && player.contentWindow) {
      player.contentWindow.postMessage({ type: "gd_cmd", cmd: { ...args, type } }, location.origin);
    }
  }

  const ALL_NUM_KEYS = Array.from(new Set([
    ...MotionTuning.EZ_SLIDERS.map(([k]) => k),
    ...MotionTuning.BUILD_SETUP_SPECS.filter(s => s.type !== "checkbox").map(s => s.key),
    ...MotionTuning.ADVANCED_SPECS.filter(s => s.type !== "checkbox").map(s => s.key),
    "travel_scale", "gravity_scale",
  ]));
  const ALL_BOOL_KEYS = Array.from(new Set([
    "enabled",
    ...MotionTuning.SPRING_TOGGLE_KEYS,
    "use_min_normal_dist", "use_max_normal_dist",
    ...MotionTuning.SPRING_BOOL_SPECS.map(s => s.key),
    ...MotionTuning.BUILD_SETUP_SPECS.filter(s => s.type === "checkbox").map(s => s.key),
    ...MotionTuning.ADVANCED_SPECS.filter(s => s.type === "checkbox").map(s => s.key),
  ]));
  const FORWARD_KEYS = [...ALL_NUM_KEYS, ...ALL_BOOL_KEYS];

  function applyProfile(includeParts = false) {
    clearTimeout(pending);
    const profile = profiles.current();
    if (!profile || profile.id !== id) return;
    const range = Number(profile.params.local_range_scale ?? profile.params.travel_scale ?? 1.0);
    const params = {};
    for (const k of ALL_NUM_KEYS) {
      if (profile.params[k] !== undefined && Number.isFinite(Number(profile.params[k]))) {
        params[k] = Number(profile.params[k]);
      }
    }
    params.local_range_scale = range;
    params.travel_scale = range;
    for (const k of ALL_BOOL_KEYS) {
      if (profile.params[k] !== undefined) params[k] = Boolean(profile.params[k]);
    }
    for (const [key] of MotionTuning.WIND_SLIDERS) params["wind_" + key] = profile.wind[key];
    if (includeParts && profile.part_params && Object.keys(profile.part_params).length > 0) {
      params.part_params = profile.part_params;
      params.selected_part = profile.selected_part || "all";
    }
    post("tuning", { id, params });
  }

  function updateURL() {
    const url = new URL(location.href);
    for (const k of ["id", "clip", "mapping", "bones", "skeleton", "wire", "colliders", "segments", "radius"]) {
      url.searchParams.delete(k);
    }
    if (id) {
      url.searchParams.set("id", id);
      url.searchParams.set("clip", clips.get(id) ?? 0);
      url.searchParams.set("mapping", views.bone_mapping ? "bone" : "surface");
      for (const [k, v] of [["bones", views.debug_bones], ["skeleton", views.debug_skeleton], ["wire", views.debug_sim_mesh], ["colliders", views.debug_colliders]]) {
        if (v) url.searchParams.set(k, "1");
      }
      if (id === "countess_shogun") url.searchParams.set("segments", segments);
    }
    if (["#cape", "#shogun"].includes(url.hash)) url.hash = "";
    history.replaceState(null, "", url);
  }

  function showViews() {
    ui.syncToolbar(views);
    post("mapping", { value: views.bone_mapping ? "bone" : "surface", show_bones: views.debug_bones });
    post("skeleton", { value: views.debug_skeleton });
    post("wire", { value: views.debug_sim_mesh });
    post("colliders", { value: views.debug_colliders });
    post("heatmap", { active: views.debug_sim_mesh || views.show_stiff_map, mode: views.heatmap_mode || "alpha", curve: views.heatmap_curve || {} });
    updateURL();
  }

  function armor() {
    const box = el("armor-segments");
    box.hidden = id !== "countess_shogun";
    for (const btn of box.children) {
      const on = Number(btn.dataset.segments) === segments;
      btn.classList.toggle("active", on);
      btn.setAttribute("aria-pressed", String(on));
    }
    if (id === "countess_shogun") post("armor", { segments });
  }

  for (const btn of el("armor-segments").children) {
    btn.addEventListener("click", () => {
      segments = Number(btn.dataset.segments);
      profiles.setSegments(segments);
      armor();
      updateURL();
    });
  }

  function command(cmd) {
    switch (cmd.type) {
      case "set_background":
        post("set_background", { value: cmd.value });
        break;
      case "set_ezcloth": {
        if (cmd.reset_cloth) post("restart");
        if (cmd.reset_part) {
          profiles.resetPart("all");
          post("set_ezcloth_part", { part: "all", reset_part: true });
          break;
        }
        if (cmd.preset) {
          profiles.applyPreset(cmd.preset, "all");
          const preset = MotionTuning.PARAGON_CLOTH_PRESETS[cmd.preset];
          if (preset) {
            const { wind_strength, ...clothPatch } = preset;
            post("set_ezcloth_part", { part: "all", ...clothPatch });
          }
          break;
        }
        const viewChanged = ["bone_mapping", "debug_bones", "debug_skeleton", "debug_sim_mesh", "debug_colliders"].some(k => k in cmd);
        for (const k of ["bone_mapping", "debug_bones", "debug_skeleton", "debug_sim_mesh", "debug_colliders"]) {
          if (k in cmd) views[k] = Boolean(cmd[k]);
        }
        if ("debug_sim_mesh" in cmd) views.show_stiff_map = Boolean(cmd.debug_sim_mesh);
        if (viewChanged) showViews();
        const paramPatch = {};
        for (const k of FORWARD_KEYS) {
          if (k in cmd) paramPatch[k] = cmd[k];
        }
        if (Object.keys(paramPatch).length > 0) profiles.update(paramPatch);
        const curvePatch = {};
        for (const ck of MotionTuning.SPRING_CURVE_KEYS) {
          if (ck in cmd && cmd[ck]) curvePatch[ck] = cmd[ck];
        }
        if (Object.keys(curvePatch).length > 0) post("set_ezcloth_part", { part: "all", ...curvePatch });
        break;
      }
      case "select_cloth_part":
        profiles.setSelectedPart(cmd.part || "all");
        post("select_cloth_part", { part: cmd.part || "all" });
        break;
      case "set_ezcloth_part": {
        const part = cmd.part || "all";
        if (cmd.reset_part) {
          profiles.resetPart(part);
          post("set_ezcloth_part", { part, reset_part: true });
          break;
        }
        if (cmd.preset) {
          const preset = MotionTuning.PARAGON_CLOTH_PRESETS[cmd.preset];
          if (preset) {
            const { wind_strength, ...clothPatch } = preset;
            profiles.applyPreset(cmd.preset, part);
            post("set_ezcloth_part", { part, ...clothPatch });
          }
          break;
        }
        const patch = { part };
        for (const k of [...FORWARD_KEYS, "use_alpha_curve", "alpha_curve", "prop_curves", "root_bones", ...MotionTuning.SPRING_CURVE_KEYS]) {
          if (k in cmd) patch[k] = cmd[k];
        }
        profiles.updatePart(part, patch);
        post("set_ezcloth_part", patch);
        break;
      }
      case "set_wind":
        profiles.update({}, cmd);
        break;
      case "set_hair_mat":
        if ("opaque_compare" in cmd) post("alpha", { value: !cmd.opaque_compare });
        if ("show_stiff_map" in cmd) {
          views.show_stiff_map = Number(cmd.show_stiff_map) > 0.5;
          if (views.show_stiff_map) {
            views.heatmap_mode = "alpha";
            views.heatmap_curve = null;
          }
          post("heatmap", { active: views.show_stiff_map, mode: views.heatmap_mode || "alpha", curve: views.heatmap_curve || {} });
        }
        break;
      case "set_heatmap":
        views.show_stiff_map = Boolean(cmd.active);
        views.heatmap_mode = String(cmd.mode || "alpha");
        views.heatmap_curve = cmd.curve && typeof cmd.curve === "object" ? { ...cmd.curve } : null;
        post("heatmap", { active: views.show_stiff_map, mode: views.heatmap_mode, curve: views.heatmap_curve || {} });
        break;
      case "set_camera":
        post(cmd.type, cmd.zoom_factor ? { ...cmd, zoom_factor: 1 / cmd.zoom_factor } : cmd);
        break;
      case "set_character_count": {
        characterCount = Math.max(1, Math.min(30, Math.round(Number(cmd.count) || 1)));
        post("set_character_count", { count: characterCount });
        break;
      }
      case "set_playback":
      case "trigger_jump":
      case "set_turntable":
        post(cmd.type, cmd);
        break;
    }
  }

  function renderClips() {
    const grid = el("clip-grid");
    grid.replaceChildren();
    if (!state) return;
    state.labels.forEach((name, i) => {
      const btn = document.createElement("button");
      btn.className = "clip-card" + (i === state.clip ? " active" : "");
      btn.innerHTML = '<span class="c-title"></span><span class="c-meta"></span>';
      btn.firstChild.textContent = name;
      btn.lastChild.textContent = (state.lengths[i] / state.fps).toFixed(2) + "s";
      btn.onclick = () => {
        clips.set(id, i);
        play.playing = true;
        load();
      };
      grid.append(btn);
    });
  }

  function load() {
    state = null;
    renderClips();
    el("loading-overlay").classList.remove("hidden");
    el("loading-text").textContent = labelOf(id) + " 로딩 중…";
    el("status-badge").textContent = "LOADING";
    el("status-badge").className = "badge";
    post("set_background", { value: ui.getBackground() });
    showViews();
    armor();
    post("load", { id, clip: clips.get(id) });
    if (characterCount > 1) post("set_character_count", { count: characterCount });
    post("set_playback", play);
  }

  function select(next, clip = 0) {
    if (!isParagonId(next)) return false;
    if (!id) ui.pauseNM();
    clearTimeout(pending);
    profiles.clear();
    id = next;
    if (!clips.has(id)) clips.set(id, [0, 1, 2].includes(clip) ? clip : 0);
    document.body.classList.add("paragon");
    if (el("pane-cheat").classList.contains("active")) ui.switchTab("motion");
    el("godot-frame").hidden = true;
    player.hidden = false;
    el("tuning-status").textContent = "준비 중";
    if (!player.hasAttribute("src")) player.src = player.dataset.engine || "/engine/index.html?live=1";
    ui.onActivated(id);
    load();
    return true;
  }

  function leave() {
    if (!id) return;
    post("set_playback", { playing: false });
    clearTimeout(pending);
    profiles.clear();
    id = "";
    state = null;
    player.hidden = true;
    el("godot-frame").hidden = false;
    el("btn-translucency").disabled = false;
    document.body.classList.remove("paragon");
    armor();
    updateURL();
    ui.onDeactivated();
    ui.resumeNM();
  }

  window.addEventListener("message", ev => {
    if (ev.origin !== location.origin || ev.source !== player.contentWindow || ev.data?.type !== "gd_state") return;
    const s = ev.data.state;
    if (!ready) {
      ready = true;
      post("set_background", { value: ui.getBackground() });
      if (id) load();
      else post("set_playback", { playing: false });
      return;
    }
    if (!id || !s) return;
    if (s.status === "error") {
      el("status-badge").textContent = "ERROR";
      el("status-badge").className = "badge err";
      el("loading-text").textContent = s.error || "로딩 실패";
      el("loading-overlay").classList.remove("hidden");
      return;
    }
    if (s.status !== "playing" || s.model !== id || (!state && s.clip !== clips.get(id))) return;
    const changed = !state || s.clip !== state.clip;
    state = s;
    if (changed) {
      clips.set(id, s.clip);
      updateURL();
      renderClips();
      const restored = profiles.bind(s);
      applyProfile(true);
      if (characterCount > 1) post("set_character_count", { count: characterCount });
      if (initialRadius > 0 && query.get("id") === s.model) {
        Promise.resolve(restored).then(() => {
          if (id !== s.model || !initialRadius) return;
          profiles.update({ radius_scale: initialRadius / 100 });
          initialRadius = 0;
        });
      }
      el("loading-overlay").classList.add("hidden");
      el("status-badge").textContent = "LIVE";
      el("status-badge").className = "badge ok";
    }
    play = { playing: s.playing, speed: s.speed, loop: s.loop, auto_cycle: s.auto_cycle };
    ui.syncPlayback(play);
    ui.syncTranslucencyUI(!s.alpha);
    el("btn-translucency").disabled = !s.cards;
    el("btn-jump").classList.toggle("airborne", s.jump_active);
    el("zoom-readout").textContent = s.cam_dist.toFixed(1) + "m";
    if (!ui.turning()) {
      const yaw = Math.round(s.turntable_degrees);
      const ts = el("turntable-slider");
      const tr = el("turntable-readout");
      if (ts) ts.value = yaw;
      if (tr) tr.textContent = yaw + "°";
    }
    if (!ui.seeking()) el("seek-slider").value = s.frame / Math.max(1, s.count - 1);
    el("time-readout").textContent = (s.frame / s.fps).toFixed(2) + " / " + (s.count / s.fps).toFixed(2) + "s";
    el("hud-chip").textContent = labelOf(id) + " · " + s.labels[s.clip] + " · " + s.frame + " / " + s.count;
    el("fps-badge").textContent = s.fps + " Hz";
    if (typeof s.show_skeleton === "boolean") views.debug_skeleton = s.show_skeleton;
    if (typeof s.show_stiff_map === "boolean") views.show_stiff_map = s.show_stiff_map;
    if (s.character_count != null && ui.canSyncCharCount?.() !== false) {
      characterCount = Math.max(1, Math.min(30, Math.round(Number(s.character_count) || 1)));
      ui.syncToolbar({ character_count: characterCount });
    }
    ui.onState(s, profiles.current());
  });

  function initialId() {
    return query.get("id") || ({ "#shogun": "countess_shogun", "#cape": "sparrow_rogue" })[location.hash] || "";
  }

  return {
    select,
    leave,
    command,
    profiles,
    renderClips,
    isParagonId,
    initialId,
    start: () => select(initialId(), Number(query.get("clip"))),
    selectClip(idx) {
      if (!id) return false;
      const c = Math.max(0, Math.min(2, Math.round(Number(idx) || 0)));
      clips.set(id, c);
      play.playing = true;
      load();
      return true;
    },
    setSegments(seg) {
      if (id !== "countess_shogun") return false;
      segments = Number(seg) === 2 ? 2 : 4;
      profiles.setSegments(segments);
      armor();
      updateURL();
      return true;
    },
    setAlphaCurve: (part, cv) => command({ type: "set_ezcloth_part", part: part === "all" ? (state?.parts_meta?.[1]?.id || "main") : part, alpha_curve: cv, use_alpha_curve: true }),
    get active() { return Boolean(id); },
    get id() { return id; },
    get state() { return state; },
  };
}
