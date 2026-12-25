(() => {
  "use strict";

  const frame = document.getElementById("godot-frame");
  const loadingOverlay = document.getElementById("loading-overlay");
  const loadingText = document.getElementById("loading-text");
  const statusBadge = document.getElementById("status-badge");
  const fpsBadge = document.getElementById("fps-badge");
  const hudChip = document.getElementById("hud-chip");
  const eventLog = document.getElementById("event-log");
  const charSelect = document.getElementById("character-select");
  const bgSelect = document.getElementById("bg-select");

  const {
    CHARACTERS,
    BACKGROUNDS,
    EZ_SLIDERS,
    SPRING_BOOL_SPECS,
    BUILD_SETUP_SPECS,
    ADVANCED_SPECS,
    SPRING_PROP_KEYS,
    HAIR_PHYS_SLIDERS,
    PARAGON_SLIDER_KEYS,
    SPRING_GROUPS,
    SPRING_TOGGLE_KEYS,
    SPRING_CURVE_KEYS,
    DEFAULT_SPRING_CURVE,
    DEFAULT_PARAGON_ALPHA_CURVE,
    CURVE_PRESETS,
    GRAPH_RANGE_PRESETS,
    GRAPH_POINT_COUNTS,
    curveRangeMeta,
    normToCurveY,
    formatCurveY,
    WIND_PRESETS,
    PRESET_TOOLTIPS,
    TOOLBAR_TOOLTIPS,
    PROPERTY_TOOLTIPS,
    evalAlphaCurve,
    sanitizeCurve,
    resampleCurvePoints,
    setCurveRange,
    attachTooltip,
    buildSliderGroup,
    buildSpringGroups,
    buildBuildSetupGroup,
    buildAdvancedGroup,
    mountWind,
  } = MotionTuning;

  const tuningStore = MotionTuning.storage();
  const MIN_CHAR_COUNT = 1;
  const MAX_CHAR_COUNT = 30;
  let characterCount = 1;
  let charCountLocalGraceUntil = 0;
  function setCharacterCount(nextCount, push = true) {
    const clamped = Math.max(MIN_CHAR_COUNT, Math.min(MAX_CHAR_COUNT, Math.round(Number(nextCount) || MIN_CHAR_COUNT)));
    characterCount = clamped;
    if (push) {
      charCountLocalGraceUntil = Date.now() + 900;
      if (pcStreamMode) postStreamCmd({ action: "set_character_count", count: characterCount });
      else sendCmd({ type: "set_character_count", count: characterCount });
    }
    syncToolbar({ character_count: characterCount });
    return characterCount;
  }
  function adjustCharacterCount(delta) {
    return setCharacterCount(characterCount + Number(delta || 0), true);
  }
  const syncToolbar = MotionTuning.toolbar((key, value) => {
    if (key === "character_count_delta") {
      adjustCharacterCount(Number(value));
      return;
    }
    sendCmd({ type: "set_ezcloth", target: "both", [key]: value });
  });

  const HAIR_SLIDERS = [
    ["bangs_opacity", "Bangs Opacity", 0.25, 1.00, 0.01, 2],
    ["wisp_opacity", "Wisp Opacity", 0.15, 1.00, 0.01, 2],
    ["wisp_softness", "Wisp Softness", 0.60, 2.20, 0.05, 2],
    ["wisp_u_cutoff", "Wisp U Cutoff", 0.25, 0.85, 0.02, 2],
    ["rim_translucency", "Rim Translucency", 0.00, 0.60, 0.02, 2],
    ["lash_opacity", "Eyelash Opacity", 0.15, 1.00, 0.01, 2],
    ["tip_softness", "Tip Softness", 0.00, 0.60, 0.02, 2],
  ];

  const NM_PART_META = {
    eve: [
      { id: "all", label: "전체" },
      { id: "front_bang", label: "앞머리" },
      { id: "side_hair", label: "옆머리" },
      { id: "ponytail", label: "포니테일" },
      { id: "arm_wing", label: "팔 날개" },
      { id: "necktie", label: "넥타이" },
      { id: "front_flap", label: "앞 천조각" },
    ],
    tachy: [
      { id: "all", label: "전체" },
      { id: "tachy_hair", label: "타키" },
    ],
  };

  const PART_LABELS = {
    all: "전체",
    front_bang: "앞머리",
    side_hair: "옆머리",
    ponytail: "포니테일",
    arm_wing: "팔 날개",
    necktie: "넥타이",
    front_flap: "앞 천조각",
    tachy_hair: "타키",
    main: "메인",
    straps: "스트랩",
    armor: "갑옷",
    tassel: "어깨장식",
    hair: "헤어",
    skirt: "스커트",
  };

  const DEFAULT_ALPHA_CURVES = {
    front_bang: { fixed_end: 0.08, free_start: 0.90, mid_x: 0.48, mid_y: 0.50, free_floor: 0.12 },
    side_hair:  { fixed_end: 0.70, free_start: 0.96, mid_x: 0.83, mid_y: 0.50, free_floor: 0.18 },
    ponytail:   { fixed_end: 0.10, free_start: 0.58, mid_x: 0.32, mid_y: 0.42, free_floor: 0.05 },
    arm_wing:   { fixed_end: 0.08, free_start: 0.52, mid_x: 0.28, mid_y: 0.42, free_floor: 0.06 },
    necktie:    { fixed_end: 0.06, free_start: 0.56, mid_x: 0.28, mid_y: 0.44, free_floor: 0.08 },
    front_flap: { fixed_end: 0.14, free_start: 0.72, mid_x: 0.42, mid_y: 0.54, free_floor: 0.18 },
    tachy_hair: { fixed_end: 0.10, free_start: 0.68, mid_x: 0.38, mid_y: 0.46, free_floor: 0.08 },
  };

  const OLD_HAIR_DEFAULTS = {
    bangs_opacity: [0.80, 1.00],
    wisp_opacity: [0.64, 1.00],
    wisp_softness: [1.28, 1.00],
    tip_softness: [0.22, 0.00],
  };

  const BG_STORAGE_KEY = "ms_bg_v1";
  const BG_IDS = new Set(BACKGROUNDS.map((b) => b.id));
  const query = new URLSearchParams(location.search);

  function detectInitialBackground() {
    const qBg = query.get("bg");
    if (qBg && BG_IDS.has(qBg)) return qBg;
    try {
      const saved = localStorage.getItem(BG_STORAGE_KEY);
      if (saved && BG_IDS.has(saved)) return saved;
    } catch {}
    const bootParagon = query.get("id") || ({ "#shogun": "countess_shogun", "#cape": "sparrow_rogue" })[location.hash] || "";
    return bootParagon && document.body.dataset.paragon === "1" ? "ue4_studio" : "arena";
  }

  let activeBackground = detectInitialBackground();
  let manifestClips = [];
  let activeChar = "eve"; // "eve" or "tachy" when NM is active (single character only)
  let activePart = "all";
  let allPartsMode = true;
  let selectedParts = [];
  let multiDragBase = null;
  const selectedParamKeys = new Set();
  let lastParamAnchorKey = null;
  let paramMultiDragBase = null;
  let paramMarkerMultiBase = null;
  let isBatchSyncingParams = false;
  let suppressNextToggleClickUntil = 0;
  let activePartsMeta = NM_PART_META.eve;
  let renderedPartsSig = "";
  let activeCategory = "ALL";
  let lastState = null;
  let userSeeking = false;
  let frameReady = false;
  let isPlaying = true;
  let translucentOff = false;
  let bootAutoLoaded = false;
  let savedPlayback = true;
  let savedStatus = "기본값";
  let prevClipKey = "";
  let dragCurveHandle = null;
  let lastCurveSendMs = 0;

  const dragCurveHandleInit = null;
  const isPcHost = query.get("pc_host") === "1";
  const PC_STREAM_KEY = "ms_pc_stream_v1";
  const btnPcStream = document.getElementById("btn-pc-stream");
  const pcStreamStage = document.getElementById("pc-stream-stage");
  const pcStreamImg = document.getElementById("pc-stream-img");
  const pcStreamTouch = document.getElementById("pc-stream-touch");
  let pcStreamMode = false;
  let pcStreamPollTimer = null;
  let pcStreamEngine = "nm";
  let pcStreamParagonId = "";
  let pcStreamClips = [];
  let pcStreamLastState = null;
  let pcStreamPrevClipSig = "";
  let pcStreamResizeTimer = null;
  let pcStreamDesiredChar = "";
  let pcStreamDesiredSent = false;
  if (isPcHost) document.body.classList.add("pc-host-mode");
  if (isPcHost && btnPcStream) btnPcStream.hidden = true;
  void dragCurveHandleInit;

  const cmdBacklog = [];
  const logs = [];
  const profSamples = []; // {frame, ez, anim}
  const alphaCurves = structuredClone(DEFAULT_ALPHA_CURVES);
  const curveLocalGraceUntil = {};
  let renderedRootBonesSig = "";
  let rootBonePopoverOpen = false;

  // Populate SSOT character & background dropdowns.
  function populateSelects() {
    const paragonEnabled = document.body.dataset.paragon === "1";
    const groups = new Map();
    for (const c of CHARACTERS) {
      if (c.engine === "paragon" && !paragonEnabled) continue;
      if (!groups.has(c.group)) groups.set(c.group, []);
      groups.get(c.group).push(c);
    }
    charSelect.replaceChildren();
    for (const [groupLabel, items] of groups.entries()) {
      const og = document.createElement("optgroup");
      og.label = groupLabel;
      for (const item of items) {
        const opt = document.createElement("option");
        opt.value = item.id;
        opt.textContent = item.label;
        og.appendChild(opt);
      }
      charSelect.appendChild(og);
    }

    bgSelect.replaceChildren();
    for (const bg of BACKGROUNDS) {
      const opt = document.createElement("option");
      opt.value = bg.id;
      opt.textContent = bg.label;
      bgSelect.appendChild(opt);
    }
    bgSelect.value = activeBackground;
  }

  const PART_COLORS = ["#ff9f43", "#56efda", "#ff6b9d", "#60a5fa", "#c084fc", "#a3e635", "#facc15", "#fb7185"];
  let activeMarkerDrag = null;
  const activeMarkerDragKeys = new Set();
  const selectedMarkers = new Set();
  let multiMarkerDragSnap = null;
  const markerHandlersCache = new Map();
  const NORMAL_KEY_BY_PROP = { min_normal_dist: "use_min_normal_dist", max_normal_dist: "use_max_normal_dist" };

  function markerKey(key, pid) {
    return `${key}::${pid}`;
  }

  function parseMarkerKey(mk) {
    const idx = String(mk).indexOf("::");
    if (idx < 0) return { key: String(mk), pid: "" };
    return { key: mk.slice(0, idx), pid: mk.slice(idx + 2) };
  }

  function isMarkerSelected(key, pid) {
    return selectedMarkers.has(markerKey(key, pid));
  }

  function getSelectedMarkersList() {
    return Array.from(selectedMarkers).map(parseMarkerKey).filter((it) => it.key && it.pid);
  }

  function pruneSelectedMarkers() {
    const targets = getTargetParts();
    if (targets.length <= 1) {
      selectedMarkers.clear();
    } else {
      const tSet = new Set(targets);
      for (const mk of Array.from(selectedMarkers)) {
        const { key, pid } = parseMarkerKey(mk);
        if (!tSet.has(pid) || !getControlEntry(key)) selectedMarkers.delete(mk);
      }
    }
    multiMarkerDragSnap = null;
    if (typeof syncParamSelectionUI === "function") syncParamSelectionUI();
  }

  function clearSelectedMarkers() {
    selectedMarkers.clear();
    multiMarkerDragSnap = null;
    syncParamSelectionUI();
  }

  function setSelectedMarkers(items) {
    selectedMarkers.clear();
    const targets = getTargetParts();
    const tSet = new Set(targets);
    if (targets.length > 1) {
      for (const it of (Array.isArray(items) ? items : [])) {
        const k = String(it?.key || "");
        const p = String(it?.part || it?.pid || "");
        if (k && p && tSet.has(p) && getControlEntry(k)) {
          selectedMarkers.add(markerKey(k, p));
        }
      }
    }
    if (selectedMarkers.size > 0) selectedParamKeys.clear();
    syncParamSelectionUI();
    return getSelectedMarkersList();
  }

  function getIndividualParts() {
    return activePartsMeta.filter((m) => m.id !== "all").map((m) => m.id);
  }

  function partColorFor(pid) {
    const inds = getIndividualParts();
    const idx = inds.indexOf(pid);
    return idx >= 0 ? PART_COLORS[idx % PART_COLORS.length] : PART_COLORS[1];
  }

  function populatePartButtonContent(btn, m) {
    btn.replaceChildren();
    if (m.id !== "all") {
      const dot = document.createElement("span");
      dot.className = "part-dot";
      dot.setAttribute("aria-hidden", "true");
      const txt = document.createElement("span");
      txt.className = "part-txt";
      txt.textContent = m.label;
      btn.append(dot, txt);
      btn.style.setProperty("--part-color", partColorFor(m.id));
    } else {
      btn.textContent = m.label;
    }
  }

  function syncPartButtonColors() {
    const targets = getTargetParts();
    const multi = targets.length > 1;
    const targetSet = new Set(targets);
    const isExplicitMulti = !allPartsMode && selectedParts.length > 1;
    document.querySelectorAll("#cloth-part button, #hair-part-seg button").forEach((b) => {
      const pid = b.dataset.part;
      if (!pid || pid === "all") return;
      b.style.setProperty("--part-color", partColorFor(pid));
      b.classList.toggle("is-color-active", multi && targetSet.has(pid));
      b.classList.toggle("is-color-multi", isExplicitMulti && selectedParts.includes(pid));
    });
  }

  function getTargetParts() {
    const inds = getIndividualParts();
    if (allPartsMode || !selectedParts.length) return inds;
    const valid = selectedParts.filter((id) => inds.includes(id));
    return valid.length ? valid : inds;
  }

  function syncActivePartAlias() {
    if (allPartsMode || !selectedParts.length) {
      allPartsMode = true;
      selectedParts = [];
      activePart = "all";
    } else if (selectedParts.length === 1) {
      activePart = selectedParts[0];
    } else {
      activePart = "multi";
    }
  }

  function isPartBtnSelected(id) {
    return allPartsMode ? id === "all" : selectedParts.includes(id);
  }

  function getSelectionLabel() {
    if (allPartsMode || !selectedParts.length) return "전체";
    if (selectedParts.length === 1) return partLabelFor(selectedParts[0]);
    if (selectedParts.length === 2) return `${partLabelFor(selectedParts[0])} + ${partLabelFor(selectedParts[1])}`;
    return `${partLabelFor(selectedParts[0])} 외 ${selectedParts.length - 1}`;
  }

  function renderPartButtons(metaList) {
    const sig = metaList.map((m) => `${m.id}:${m.label}`).join("|");
    if (sig === renderedPartsSig) return;
    renderedPartsSig = sig;
    activePartsMeta = metaList;
    const container = document.getElementById("cloth-part");
    if (!container) return;
    const inds = getIndividualParts();
    selectedParts = selectedParts.filter((id) => inds.includes(id));
    if (!selectedParts.length) allPartsMode = true;
    syncActivePartAlias();
    container.replaceChildren();
    for (const m of metaList) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.dataset.part = m.id;
      populatePartButtonContent(btn, m);
      const sel = isPartBtnSelected(m.id);
      btn.classList.toggle("active", sel);
      btn.setAttribute("aria-pressed", String(sel));
      btn.addEventListener("click", () => togglePartSelection(m.id, true));
      container.appendChild(btn);
    }
    syncPartButtonColors();
  }

  function partLabelFor(partId) {
    const found = activePartsMeta.find((m) => m.id === partId);
    if (found) return found.label;
    return PART_LABELS[partId] || partId;
  }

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
    const allNumKeys = [
      ...EZ_SLIDERS.map(([k]) => k),
      ...BUILD_SETUP_SPECS.filter((s) => s.type !== "checkbox").map((s) => s.key),
      ...ADVANCED_SPECS.filter((s) => s.type !== "checkbox").map((s) => s.key),
    ];
    const allBoolKeys = [
      ...SPRING_BOOL_SPECS.map((s) => s.key),
      ...BUILD_SETUP_SPECS.filter((s) => s.type === "checkbox").map((s) => s.key),
      ...ADVANCED_SPECS.filter((s) => s.type === "checkbox").map((s) => s.key),
    ];
    const partParams = {};
    if (lastState?.part_params) {
      for (const [pk, pv] of Object.entries(lastState.part_params)) {
        const entry = {
          enabled: pv.enabled,
          enable_standard: pv.enable_standard !== false,
          enable_stretch: pv.enable_stretch !== false,
          enable_bend: pv.enable_bend !== false,
          enable_stitch: Boolean(pv.enable_stitch ?? false),
          enable_local_range: pv.enable_local_range !== false,
          enable_collision: pv.enable_collision !== false,
          use_min_normal_dist: pv.use_min_normal_dist,
          use_max_normal_dist: pv.use_max_normal_dist,
          gravity_scale: pv.gravity_scale,
          tail_anti_clump: pv.tail_anti_clump,
          tail_anti_splay: pv.tail_anti_splay,
          bang_alpha_stiff: pv.bang_alpha_stiff,
          bang_bend_stiffness: pv.bang_bend_stiffness,
          bang_max_bend_deg: pv.bang_max_bend_deg,
          bang_lift: pv.bang_lift,
          side_wisp_scale: pv.side_wisp_scale,
          alpha_curve: { ...(pv.alpha_curve || alphaCurves[pk] || DEFAULT_ALPHA_CURVES.ponytail) },
          prop_curves: pv.prop_curves && typeof pv.prop_curves === "object" ? structuredClone(pv.prop_curves) : {},
          standard_curve: { ...(pv.standard_curve || DEFAULT_SPRING_CURVE) },
          stretch_curve: { ...(pv.stretch_curve || DEFAULT_SPRING_CURVE) },
          bend_curve: { ...(pv.bend_curve || DEFAULT_SPRING_CURVE) },
          stitch_curve: { ...(pv.stitch_curve || DEFAULT_SPRING_CURVE) },
          local_range_curve: { ...(pv.local_range_curve || DEFAULT_SPRING_CURVE) },
          collision_curve: { ...(pv.collision_curve || DEFAULT_SPRING_CURVE) },
          ...(Array.isArray(pv.root_bones) ? { root_bones: pv.root_bones.slice() } : {}),
        };
        for (const k of allNumKeys) {
          if (pv[k] !== undefined) entry[k] = pv[k];
        }
        for (const k of allBoolKeys) {
          if (pv[k] !== undefined) entry[k] = Boolean(pv[k]);
        }
        partParams[pk] = entry;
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
      motion_graphs: {
        base_name: baseGraphName,
        custom: structuredClone(customGraphs),
        assign: { ...propCurveAssign },
      },
      ponytail_range_override: Number(partParams.ponytail?.local_range_stiffness) > 0,
      hair_params: { ...(lastState?.hair_params || {}) },
      wind: { ...windState, show_gizmo: Boolean(document.getElementById("chk-wind-gizmo")?.checked ?? true) },
      nm_enabled: Boolean(lastState?.nm_enabled ?? true),
      show_sword: Boolean(lastState?.show_sword ?? true),
      enforce_grip: Boolean(lastState?.enforce_grip ?? true),
      char_yaw_deg: Math.round(Number(lastState?.char_yaw_deg ?? 0)),
    };
  }

  function applyTuningSnapshot(snap, label) {
    if (paragon.active || !snap || typeof snap !== "object") return false;
    const { paragon: _paragonProfiles, ...nmSnapshot } = snap;
    let effective = nmSnapshot;
    if ((Number(snap.version ?? 1)) < 2 && snap.hair_params && typeof snap.hair_params === "object") {
      effective = { ...nmSnapshot, version: 2, hair_params: migrateHairParamsV1ToV2(snap.hair_params) };
    }
    sendCmd({ type: "apply_tuning_state", target: "both", ...effective });
    if (effective.part_params && typeof effective.part_params === "object") {
      for (const [pk, pv] of Object.entries(effective.part_params)) {
        if (pv?.alpha_curve && alphaCurves[pk]) {
          alphaCurves[pk] = sanitizeCurve(pv.alpha_curve, alphaCurves[pk]);
        }
      }
    }
    if (typeof effective.selected_part === "string" && NM_PART_META[activeChar].some((m) => m.id === effective.selected_part)) {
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
    if (effective.motion_graphs && typeof effective.motion_graphs === "object") {
      const mg = effective.motion_graphs;
      if (typeof mg.base_name === "string" && mg.base_name.trim()) {
        baseGraphName = mg.base_name.trim();
        const bInp = document.getElementById("alpha-graph-name");
        if (bInp) bInp.value = baseGraphName;
      }
      if (Array.isArray(mg.custom)) {
        customGraphs = mg.custom.slice(0, MAX_CUSTOM_GRAPHS).map((g, idx) => ({
          id: String(g.id || `g${idx + 1}`),
          name: String(g.name || `움직임 조절 그래프 ${idx + 1}`),
          curve: sanitizeCurve(g.curve, DEFAULT_PARAGON_ALPHA_CURVE),
        }));
        nextGraphSeq = Math.max(nextGraphSeq, customGraphs.length + 1);
      }
      if (mg.assign && typeof mg.assign === "object") {
        for (const k of SPRING_PROP_KEYS) {
          const aid = mg.assign[k];
          propCurveAssign[k] = (aid === "base" || customGraphs.some((g) => g.id === aid)) ? aid : "const";
        }
      }
      renderMotionGraphsList();
      refreshPropCurveDropdowns();
    }
    if (typeof effective.opaque_compare === "boolean") syncTranslucencyUI(effective.opaque_compare);
    const cfgBox = document.getElementById("config-json");
    if (cfgBox) cfgBox.value = JSON.stringify(effective, null, 2);
    setTuningStatus(label || "로드됨");
    return true;
  }

  async function saveTuningState() {
    if (paragon.active) return paragon.profiles.save();
    // The workbench renders controls before the GLB has supplied a profile.
    if (!lastState?.ready || lastState.loading || !Object.keys(lastState.ez_params || {}).length ||
        (lastState.active_char && lastState.active_char !== activeChar)) {
      setTuningStatus("캐릭터 로딩이 끝나면 저장할 수 있습니다.");
      return false;
    }
    const snap = collectTuningSnapshot();
    const cfgBox = document.getElementById("config-json");
    if (cfgBox) cfgBox.value = JSON.stringify(snap, null, 2);
    const where = await tuningStore.save(snap);
    if (paragon.active) return Boolean(where);
    setTuningStatus(where ? where + " 저장 " + new Date().toTimeString().slice(0, 8) : "저장 실패");
    return Boolean(where);
  }

  async function loadTuningState(silentIfMissing = false) {
    if (paragon.active) return paragon.profiles.load();
    const { snap, src } = await tuningStore.load();
    if (paragon.active) { bootAutoLoaded = false; return false; }
    if (!snap) {
      if (!silentIfMissing) setTuningStatus("저장된 상태 없음");
      return false;
    }
    const stamp = snap.saved_at ? String(snap.saved_at).slice(11, 19) : "";
    return applyTuningSnapshot(snap, stamp ? `로드(${src}) ${stamp}` : `로드(${src})`);
  }

  function resetTuningState() {
    if (paragon.active) {
      allPartsMode = true;
      selectedParts = [];
      activePart = "all";
      multiDragBase = null;
      renderedPartsSig = "";
      activeMarkerDrag = null;
      activeMarkerDragKeys.clear();
      selectedMarkers.clear();
      multiMarkerDragSnap = null;
      for (const k of Object.keys(alphaCurves)) {
        if (!DEFAULT_ALPHA_CURVES[k]) delete alphaCurves[k];
      }
      resetMotionGraphs();
      renderedRootBonesSig = "";
      paragon.profiles.reset();
      sendCmd({ type: "set_ezcloth_part", part: "all", reset_part: true });
      applySelectionVisualsAndSync(false);
      return;
    }
    sendCmd({ type: "reset_tuning" });
    for (const k of Object.keys(alphaCurves)) delete alphaCurves[k];
    Object.assign(alphaCurves, structuredClone(DEFAULT_ALPHA_CURVES));
    resetMotionGraphs();
    renderedRootBonesSig = "";
    setActivePart("all", false);
    drawAlphaCurve();
    Object.assign(windState, { strength: 0.28, azimuth_deg: 20, elevation_deg: 10, gust: 0.45, freq: 4.2 });
    syncWindUI();
    syncTranslucencyUI(false);
    sendCmd({ type: "set_background", value: activeBackground });
    setTuningStatus("기본값 리셋");
  }

  function logEvent(msg) {
    const ts = new Date().toISOString().slice(11, 19);
    logs.push(`[${ts}] ${msg}`);
    while (logs.length > 60) logs.shift();
    eventLog.textContent = logs.join("\n");
    eventLog.scrollTop = eventLog.scrollHeight;
  }

  function postStreamCmd(payload) {
    return fetch("/api/stream/cmd", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    }).catch(() => {});
  }

  function computeStreamSize() {
    const vs = document.querySelector(".viewer-shell");
    const rect = vs ? vs.getBoundingClientRect() : { width: 960, height: 540 };
    const dpr = Math.min(window.devicePixelRatio || 1, 1.5);
    const w = Math.max(420, Math.min(960, Math.round((rect.width || 640) * dpr)));
    const h = Math.max(260, Math.min(720, Math.round((rect.height || 360) * dpr)));
    return { w, h, q: 72 };
  }

  function syncPcStreamBtnUI() {
    if (!btnPcStream) return;
    btnPcStream.textContent = pcStreamMode ? "PC 영상 ON" : "PC 영상 OFF";
    btnPcStream.classList.toggle("is-off", !pcStreamMode);
    btnPcStream.setAttribute("aria-pressed", String(pcStreamMode));
  }

  function queueStreamResize() {
    if (!pcStreamMode) return;
    if (pcStreamResizeTimer) clearTimeout(pcStreamResizeTimer);
    pcStreamResizeTimer = setTimeout(() => {
      pcStreamResizeTimer = null;
      if (!pcStreamMode) return;
      const sz = computeStreamSize();
      postStreamCmd({ action: "resize", width: sz.w, height: sz.h, quality: sz.q });
    }, 200);
  }

  function applyStreamState(data) {
    if (!pcStreamMode || !data) return;
    if (!data.running) {
      statusBadge.textContent = "PC INIT";
      statusBadge.className = "badge";
      return;
    }
    if (!pcStreamDesiredSent && pcStreamDesiredChar) {
      pcStreamDesiredSent = true;
      postStreamCmd({ action: "select_character", id: pcStreamDesiredChar, clip: Number(query.get("clip")) || 0 });
      postStreamCmd({ action: "set_background", value: activeBackground });
    }
    if (!data.ready) {
      statusBadge.textContent = "PC LOAD";
      statusBadge.className = "badge";
      return;
    }
    if (pcStreamImg && pcStreamImg.naturalWidth > 0) {
      loadingOverlay.classList.add("hidden");
    }
    statusBadge.textContent = "PC LIVE";
    statusBadge.className = "badge ok";
    const sFps = Number(data.stream_fps || 0);
    fpsBadge.textContent = `PC ${sFps}fps${data.fpsText ? " · " + data.fpsText : ""}`;
    if (data.hudText) hudChip.textContent = data.hudText;
    if (data.zoomText) {
      const zr = document.getElementById("zoom-readout");
      if (zr) zr.textContent = data.zoomText;
    }
    if (data.timeText) {
      const tr = document.getElementById("time-readout");
      if (tr) tr.textContent = data.timeText;
    }
    pcStreamEngine = data.engine === "paragon" ? "paragon" : "nm";
    pcStreamParagonId = pcStreamEngine === "paragon" ? String(data.paragonId || data.activeChar || "") : "";
    pcStreamClips = Array.isArray(data.clips) ? data.clips : [];
    document.body.classList.toggle("paragon", pcStreamEngine === "paragon");
    const segBox = document.getElementById("armor-segments");
    if (segBox) segBox.hidden = pcStreamParagonId !== "countess_shogun";

    if (data.activeChar && document.activeElement !== charSelect) {
      charSelect.value = data.activeChar;
      if (pcStreamEngine === "nm") activeChar = data.activeChar;
    }
    if (data.background && document.activeElement !== bgSelect && BG_IDS.has(data.background)) {
      activeBackground = data.background;
      bgSelect.value = data.background;
    }
    if (data.characterCount != null && Date.now() >= charCountLocalGraceUntil) {
      characterCount = Math.max(MIN_CHAR_COUNT, Math.min(MAX_CHAR_COUNT, Math.round(Number(data.characterCount) || 1)));
      syncToolbar({ character_count: characterCount });
    }
    const s = data.state && typeof data.state === "object" ? data.state : null;
    if (s) {
      pcStreamLastState = s;
      lastState = s;
      syncPlayback({ playing: Boolean(data.playing), speed: s.speed, loop: s.loop, auto_cycle: s.auto_cycle });
      if (pcStreamEngine === "paragon") {
        if (typeof s.alpha === "boolean") syncTranslucencyUI(!s.alpha);
        if (!userSeeking && s.count > 1) seekSlider.value = String((s.frame || 0) / Math.max(1, s.count - 1));
      } else {
        if (typeof s.opaque_compare === "boolean") syncTranslucencyUI(s.opaque_compare);
        if (!userSeeking && s.clip_duration > 0) seekSlider.value = String(Math.min(1, (s.clip_time || 0) / s.clip_duration));
      }
      if (btnJump) btnJump.classList.toggle("airborne", Boolean(s.jump_active));
      if (Array.isArray(s.parts_meta) && s.parts_meta.length > 0) renderPartButtons(s.parts_meta);
      syncPartUI(s);
      syncColliderLegend(s);
      syncToolbar({ ...(s.ez_params || {}), ...(s.tuning || {}), debug_skeleton: s.show_skeleton ?? false });
      syncSlidersFromState(s);
      if (dragCurveHandle === null && document.getElementById("pane-cloth")?.classList.contains("active")) {
        drawAlphaCurve();
      }
      const clipSig = pcStreamEngine === "paragon"
        ? `p:${pcStreamParagonId}:${s.clip}:${pcStreamClips.join(",")}`
        : `n:${activeChar}:${activeChar === "tachy" ? s.clip_tachy : s.clip_eve}`;
      if (clipSig !== pcStreamPrevClipSig) {
        pcStreamPrevClipSig = clipSig;
        renderClips();
      }
      if (document.getElementById("pane-profiler")?.classList.contains("active")) {
        if (pcStreamEngine === "paragon") {
          const metrics = [
            ["EzCloth", s.us],
            ["Mapping", s.map_us],
            ["Particles", s.particles],
            ["Bones", s.bone_count],
            ["Colliders", s.collider_count],
            ["Panels", s.panel_count],
          ];
          kpiGrid.innerHTML = metrics.map(([k, v], i) =>
            `<div class="kpi"><div class="k-lbl">${k}</div><div class="k-val">${i < 2 ? (Number(v || 0) / 1000).toFixed(2) + " ms" : Number(v || 0)}</div></div>`
          ).join("");
        } else {
          updateKPIs(s);
        }
        drawProfilerChart();
      }
    }
  }

  function pollStreamStateOnce() {
    if (!pcStreamMode) return;
    fetch("/api/stream/state", { cache: "no-store" })
      .then((r) => (r.ok ? r.json() : null))
      .then((d) => { if (d) applyStreamState(d); })
      .catch(() => {});
  }

  function setPcStream(on, opts = {}) {
    if (isPcHost) return false;
    const enable = Boolean(on);
    if (opts.persist !== false) {
      try { localStorage.setItem(PC_STREAM_KEY, enable ? "1" : "0"); } catch {}
    }
    if (enable) {
      const targetId = opts.targetId || (paragon.active ? paragon.id : (paragon.initialId() || activeChar || "eve"));
      const targetEntry = CHARACTERS.find((c) => c.id === targetId);
      pcStreamMode = true;
      pcStreamDesiredChar = targetId;
      pcStreamDesiredSent = false;
      pcStreamPrevClipSig = "";
      pcStreamEngine = targetEntry?.engine === "paragon" ? "paragon" : "nm";
      pcStreamParagonId = pcStreamEngine === "paragon" ? targetId : "";
      if (pcStreamEngine === "nm") activeChar = targetId;
      charSelect.value = targetId;
      document.body.classList.toggle("paragon", pcStreamEngine === "paragon");
      syncPcStreamBtnUI();

      // Pause any already-loaded local iframe without forcing a load.
      if (paragon.active && document.getElementById("paragon-frame")?.hasAttribute("src")) {
        paragon.command({ type: "set_playback", playing: false });
      } else if (frameReady && frame.contentWindow) {
        frame.contentWindow.postMessage({ type: "gd_cmd", cmd: { type: "set_playback", playing: false } }, location.origin);
      }

      const pf = document.getElementById("paragon-frame");
      frame.hidden = true;
      if (pf) pf.hidden = true;
      if (pcStreamStage) pcStreamStage.hidden = false;
      loadingOverlay.classList.remove("hidden");
      loadingText.textContent = "PC GPU 스트림 연결 중…";
      statusBadge.textContent = "PC CONN";
      statusBadge.className = "badge";

      const sz = computeStreamSize();
      if (pcStreamImg) {
        pcStreamImg.onload = () => {
          if (pcStreamMode && pcStreamImg.naturalWidth > 0) loadingOverlay.classList.add("hidden");
        };
        pcStreamImg.src = `/api/stream/video?w=${sz.w}&h=${sz.h}&q=${sz.q}&t=${Date.now()}`;
      }
      if (pcStreamPollTimer) clearInterval(pcStreamPollTimer);
      pcStreamPollTimer = setInterval(pollStreamStateOnce, 250);
      pollStreamStateOnce();
      logEvent(`PC Stream ON (${targetId}, ${sz.w}x${sz.h})`);
    } else {
      pcStreamMode = false;
      syncPcStreamBtnUI();
      if (pcStreamPollTimer) { clearInterval(pcStreamPollTimer); pcStreamPollTimer = null; }
      if (pcStreamResizeTimer) { clearTimeout(pcStreamResizeTimer); pcStreamResizeTimer = null; }
      if (pcStreamImg) {
        pcStreamImg.onload = null;
        pcStreamImg.removeAttribute("src");
      }
      if (pcStreamStage) pcStreamStage.hidden = true;

      if (pcStreamEngine === "paragon" && pcStreamParagonId && paragon.isParagonId(pcStreamParagonId)) {
        paragon.select(pcStreamParagonId, Number(pcStreamLastState?.clip) || 0);
      } else {
        paragon.leave();
        frame.hidden = false;
        document.body.classList.remove("paragon");
        if (!frame.hasAttribute("src")) {
          loadingOverlay.classList.remove("hidden");
          loadingText.textContent = "Initializing Godot 4.7.2 WebGL2 Runtime...";
          frame.src = frame.dataset.src;
        } else {
          sendCmd({ type: "set_playback", playing: true });
          sendCmd({ type: "set_character", value: activeChar });
          sendCmd({ type: "set_background", value: activeBackground });
        }
      }
      logEvent("PC Stream OFF (local WebGL2)");
    }
    return pcStreamMode;
  }

  function installPcStreamControls() {
    if (btnPcStream) {
      btnPcStream.addEventListener("click", () => setPcStream(!pcStreamMode));
      syncPcStreamBtnUI();
    }
    const armorBox = document.getElementById("armor-segments");
    if (armorBox) {
      armorBox.addEventListener("click", (ev) => {
        if (!pcStreamMode) return;
        const btn = ev.target.closest("button[data-segments]");
        if (!btn) return;
        ev.stopPropagation();
        ev.preventDefault();
        const seg = Number(btn.dataset.segments) === 2 ? 2 : 4;
        for (const b of armorBox.children) {
          const on = Number(b.dataset.segments) === seg;
          b.classList.toggle("active", on);
          b.setAttribute("aria-pressed", String(on));
        }
        postStreamCmd({ action: "paragon_segments", segments: seg });
      }, true);
    }
    if (!pcStreamTouch) return;
    const normXY = (clientX, clientY) => {
      const box = pcStreamTouch.getBoundingClientRect();
      const nw = pcStreamImg?.naturalWidth || 0;
      const nh = pcStreamImg?.naturalHeight || 0;
      if (nw > 0 && nh > 0 && box.width > 0 && box.height > 0) {
        const boxAr = box.width / box.height;
        const imgAr = nw / nh;
        let rw = box.width, rh = box.height, ox = box.left, oy = box.top;
        if (imgAr > boxAr) {
          rh = box.width / imgAr;
          oy = box.top + (box.height - rh) * 0.5;
        } else {
          rw = box.height * imgAr;
          ox = box.left + (box.width - rw) * 0.5;
        }
        return {
          x: Math.max(0, Math.min(1, (clientX - ox) / Math.max(1, rw))),
          y: Math.max(0, Math.min(1, (clientY - oy) / Math.max(1, rh))),
        };
      }
      return {
        x: Math.max(0, Math.min(1, (clientX - box.left) / Math.max(1, box.width))),
        y: Math.max(0, Math.min(1, (clientY - box.top) / Math.max(1, box.height))),
      };
    };
    const activePtrs = new Map();
    let dragBtn = "left";
    let dragButtons = 1;
    let lastMoveSent = 0;
    let lastPinchDist = 0;
    let lastWheelSent = 0;
    const pinchDist = () => {
      const pts = Array.from(activePtrs.values());
      if (pts.length < 2) return 0;
      return Math.hypot(pts[1].clientX - pts[0].clientX, pts[1].clientY - pts[0].clientY);
    };
    pcStreamTouch.addEventListener("contextmenu", (ev) => ev.preventDefault());
    pcStreamTouch.addEventListener("pointerdown", (ev) => {
      if (!pcStreamMode) return;
      activePtrs.set(ev.pointerId, { clientX: ev.clientX, clientY: ev.clientY });
      try { pcStreamTouch.setPointerCapture(ev.pointerId); } catch {}
      if (activePtrs.size === 1) {
        dragBtn = ev.button === 2 ? "right" : "left";
        dragButtons = ev.button === 2 ? 2 : 1;
        const p = normXY(ev.clientX, ev.clientY);
        postStreamCmd({ action: "pointer", phase: "down", x: p.x, y: p.y, button: dragBtn, buttons: dragButtons });
      } else if (activePtrs.size === 2) {
        lastPinchDist = pinchDist();
      }
      ev.preventDefault();
    });
    pcStreamTouch.addEventListener("pointermove", (ev) => {
      if (!pcStreamMode || !activePtrs.has(ev.pointerId)) return;
      activePtrs.set(ev.pointerId, { clientX: ev.clientX, clientY: ev.clientY });
      const now = performance.now();
      if (activePtrs.size >= 2) {
        const d = pinchDist();
        if (lastPinchDist > 0 && now - lastMoveSent >= 33) {
          lastMoveSent = now;
          const pts = Array.from(activePtrs.values());
          const p = normXY((pts[0].clientX + pts[1].clientX) * 0.5, (pts[0].clientY + pts[1].clientY) * 0.5);
          const dy = Math.max(-240, Math.min(240, (lastPinchDist - d) * 2.5));
          lastPinchDist = d;
          if (Math.abs(dy) > 1) postStreamCmd({ action: "wheel", x: p.x, y: p.y, deltaY: dy });
        }
        return;
      }
      if (now - lastMoveSent < 33) return;
      lastMoveSent = now;
      const p = normXY(ev.clientX, ev.clientY);
      postStreamCmd({ action: "pointer", phase: "move", x: p.x, y: p.y, button: dragBtn, buttons: dragButtons });
    });
    const endPtr = (ev) => {
      if (!activePtrs.has(ev.pointerId)) return;
      const wasSingle = activePtrs.size === 1;
      activePtrs.delete(ev.pointerId);
      if (activePtrs.size < 2) lastPinchDist = 0;
      if (pcStreamMode && wasSingle) {
        const p = normXY(ev.clientX, ev.clientY);
        postStreamCmd({ action: "pointer", phase: "up", x: p.x, y: p.y, button: dragBtn, buttons: 0 });
      }
    };
    pcStreamTouch.addEventListener("pointerup", endPtr);
    pcStreamTouch.addEventListener("pointercancel", endPtr);
    pcStreamTouch.addEventListener("lostpointercapture", endPtr);
    pcStreamTouch.addEventListener("wheel", (ev) => {
      if (!pcStreamMode) return;
      ev.preventDefault();
      const now = performance.now();
      if (now - lastWheelSent < 33) return;
      lastWheelSent = now;
      const p = normXY(ev.clientX, ev.clientY);
      postStreamCmd({ action: "wheel", x: p.x, y: p.y, deltaY: Math.max(-360, Math.min(360, ev.deltaY)) });
    }, { passive: false });
  }

  function sendCmd(cmd) {
    if (pcStreamMode) {
      postStreamCmd({ action: "gd_cmd", cmd });
      return;
    }
    if (paragon.active) return paragon.command(cmd);
    if (frameReady && frame.contentWindow) {
      frame.contentWindow.postMessage({ type: "gd_cmd", cmd }, location.origin);
    } else {
      cmdBacklog.push(cmd);
    }
    if ((cmd.type !== "set_wind" && cmd.type !== "set_turntable") || Math.random() < 0.15) {
      logEvent("CMD " + JSON.stringify(cmd));
    }
  }

  function setBackground(bgId) {
    if (!BG_IDS.has(bgId)) return activeBackground;
    activeBackground = bgId;
    bgSelect.value = bgId;
    try { localStorage.setItem(BG_STORAGE_KEY, bgId); } catch {}
    if (pcStreamMode) postStreamCmd({ action: "set_background", value: bgId });
    else sendCmd({ type: "set_background", value: bgId });
    logEvent("BG " + bgId);
    return activeBackground;
  }

  function selectCharacter(charId, opts = {}) {
    let targetId = charId === "both" ? "eve" : charId;
    const entry = CHARACTERS.find((c) => c.id === targetId);
    if (!entry) return false;
    if (pcStreamMode) {
      charSelect.value = targetId;
      pcStreamDesiredChar = targetId;
      pcStreamDesiredSent = true;
      pcStreamPrevClipSig = "";
      if (entry.engine === "paragon") {
        pcStreamEngine = "paragon";
        pcStreamParagonId = targetId;
        document.body.classList.add("paragon");
        if (document.getElementById("pane-cheat").classList.contains("active")) switchTab("motion");
      } else {
        pcStreamEngine = "nm";
        pcStreamParagonId = "";
        activeChar = targetId;
        document.body.classList.remove("paragon");
      }
      allPartsMode = true;
      selectedParts = [];
      activePart = "all";
      renderedPartsSig = "";
      renderedRootBonesSig = "";
      postStreamCmd({ action: "select_character", id: targetId, clip: opts.clip ?? 0 });
      renderClips();
      return true;
    }
    if (entry.engine === "paragon") {
      if (!paragon.isParagonId(targetId)) return false;
      if (new URLSearchParams(location.search).has("motion")) {
        const url = new URL(location.href);
        url.searchParams.delete("motion");
        url.searchParams.delete("wind");
        history.replaceState(null, "", url);
      }
      charSelect.value = targetId;
      return paragon.select(targetId, opts.clip ?? 0);
    }
    if (targetId !== "eve" && new URLSearchParams(location.search).has("motion")) {
      const url = new URL(location.href);
      url.searchParams.delete("motion");
      url.searchParams.delete("wind");
      history.replaceState(null, "", url);
    }
    paragon.leave();
    activeChar = targetId;
    charSelect.value = activeChar;
    allPartsMode = true;
    selectedParts = [];
    activePart = "all";
    multiDragBase = null;
    activeMarkerDrag = null;
    activeMarkerDragKeys.clear();
    selectedMarkers.clear();
    multiMarkerDragSnap = null;
    renderedPartsSig = "";
    renderPartButtons(NM_PART_META[activeChar]);
    updatePartSliderVisibility();
    syncPartUI(lastState);
    if (lastState) syncSlidersFromState(lastState);
    drawAlphaCurve();
    sendCmd({ type: "set_character", value: activeChar });
    sendCmd({ type: "set_character_count", count: characterCount });
    sendCmd({ type: "set_background", value: activeBackground });
    renderClips();
    return true;
  }

  // Build shared slider DOM groups
  function partTargetAvatar(part) {
    if (part === "front_bang" || part === "side_hair" || part === "ponytail" || part === "arm_wing" || part === "necktie" || part === "front_flap") return "eve";
    if (part === "tachy_hair") return "tachy";
    return activeChar;
  }

  function sendClothGlobalPatch(patch) {
    if (paragon.active) return sendCmd({ type: "set_ezcloth", ...patch });
    return sendCmd({ type: "set_ezcloth", target: activeChar, ...patch });
  }

  function sendClothPartPatch(patch, partOverride = null) {
    const forcePart = Boolean(patch && (patch.reset_part || patch.alpha_curve || patch.root_bones || patch.prop_curves));
    if (partOverride !== null) {
      if (paragon.active) {
        if (partOverride === "all" && !forcePart) return sendCmd({ type: "set_ezcloth", ...patch });
        return sendCmd({ type: "set_ezcloth_part", part: partOverride, ...patch });
      }
      if (partOverride === "all" && !forcePart) return sendCmd({ type: "set_ezcloth", target: activeChar, ...patch });
      return sendCmd({ type: "set_ezcloth_part", part: partOverride, target: partTargetAvatar(partOverride), ...patch });
    }
    if (!allPartsMode && selectedParts.length > 0) {
      for (const pid of selectedParts) {
        sendClothPartPatch(patch, pid);
      }
      return;
    }
    if (paragon.active) {
      if (!forcePart) return sendCmd({ type: "set_ezcloth", ...patch });
      return sendCmd({ type: "set_ezcloth_part", part: "all", ...patch });
    }
    if (!forcePart) return sendCmd({ type: "set_ezcloth", target: activeChar, ...patch });
    return sendCmd({ type: "set_ezcloth_part", part: "all", target: activeChar, ...patch });
  }

  function getCurveTargetKey() {
    if (!allPartsMode && selectedParts.length > 0) {
      if (paragon.active || alphaCurves[selectedParts[0]]) return selectedParts[0];
    }
    if (paragon.active) return activePartsMeta[1]?.id || "main";
    return activeChar === "tachy" ? "tachy_hair" : "ponytail";
  }

  function getActiveCurve() {
    const targets = getTargetParts();
    if (!allPartsMode && targets.length > 1) {
      const base = paragon.active ? DEFAULT_PARAGON_ALPHA_CURVE : DEFAULT_ALPHA_CURVES.ponytail;
      const primary = sanitizeCurve(
        alphaCurves[targets[0]] || (paragon.active ? DEFAULT_PARAGON_ALPHA_CURVE : (DEFAULT_ALPHA_CURVES[targets[0]] || base)),
        base
      );
      const count = primary.points.length;
      const cvs = targets.map((pid) => {
        const raw = alphaCurves[pid] || (paragon.active ? DEFAULT_PARAGON_ALPHA_CURVE : (DEFAULT_ALPHA_CURVES[pid] || base));
        return resampleCurvePoints(raw, count);
      });
      const avgPts = [];
      for (let i = 0; i < count; i++) {
        avgPts.push({
          x: cvs.reduce((a, c) => a + Number(c.points[i].x), 0) / cvs.length,
          y: cvs.reduce((a, c) => a + Number(c.points[i].y), 0) / cvs.length,
        });
      }
      return sanitizeCurve({
        y_min: primary.y_min,
        y_max: primary.y_max,
        point_count: count,
        points: avgPts,
      }, primary);
    }
    const key = getCurveTargetKey();
    return sanitizeCurve(alphaCurves[key] || (paragon.active ? DEFAULT_PARAGON_ALPHA_CURVE : DEFAULT_ALPHA_CURVES.ponytail));
  }

  function setCurveValue(key, cv) {
    const fallback = paragon.active ? DEFAULT_PARAGON_ALPHA_CURVE : (DEFAULT_ALPHA_CURVES[key] || DEFAULT_ALPHA_CURVES.ponytail);
    const sanitized = sanitizeCurve(cv, alphaCurves[key] || fallback);
    alphaCurves[key] = sanitized;
    curveLocalGraceUntil[key] = performance.now() + 1800;
    return sanitized;
  }

  function updatePartSliderVisibility() {
    const onlyBang = new Set(["bang_alpha_stiff", "bang_bend_stiffness", "bang_max_bend_deg", "bang_lift"]);
    const onlySide = new Set(["side_wisp_scale"]);
    const onlyTail = new Set(["tail_anti_clump", "tail_anti_splay"]);
    const onlyGlobal = new Set(["face_clearance_mm"]);
    // Unified Cloth UI: every character exposes the exact same Cloth slider rows & spring groups.
    for (const obj of Object.values(ezInputs)) {
      obj.row.classList.remove("hidden-row");
    }
    for (const [k, obj] of Object.entries(hairPhysInputs)) {
      let show = !paragon.active;
      if (show) {
        const targets = allPartsMode ? ["all"] : selectedParts;
        const has = (id) => targets.includes(id);
        if (allPartsMode) show = !onlyTail.has(k);
        else {
          const isBang = has("front_bang");
          const isSide = has("side_hair");
          const isTail = has("ponytail");
          const isOther = targets.some((t) => t !== "front_bang" && t !== "side_hair" && t !== "ponytail");
          if (onlyGlobal.has(k)) show = false;
          else if (onlyBang.has(k)) show = isBang;
          else if (onlySide.has(k)) show = isSide;
          else if (onlyTail.has(k)) show = isTail;
          else show = isBang || isSide || isTail || isOther;
        }
      }
      obj.row.classList.toggle("hidden-row", !show);
    }
    const hpNote = document.getElementById("hair-phys-note");
    const hpPNote = document.getElementById("hair-paragon-note");
    if (hpNote) hpNote.hidden = !paragon.active;
    if (hpPNote) hpPNote.hidden = !paragon.active;
    for (const grp of Object.values(springGroupEls)) {
      grp.el.classList.remove("hidden-group");
    }
  }

  // 충돌체 뷰모드 활성 시 우측 상단에 솔리드 충돌체·3상태 파티클 실시간 범례 배지를 표시한다.
  function syncColliderLegend(s) {
    const el = document.getElementById("collider-legend");
    if (!el) return;
    const on = Boolean(s?.show_colliders ?? s?.ez_params?.debug_colliders ?? false);
    el.hidden = !on;
    if (!on) return;
    const act = Number(s?.col_particles_active || 0);
    const hit = Number(s?.col_particles_colliding || 0);
    const dis = Number(s?.col_particles_disabled || 0);
    el.innerHTML =
      `<span class="col-lg-item"><span class="col-lg-dot" style="background:#f28a30"></span>솔리드 충돌체</span>` +
      `<span class="col-lg-item"><span class="col-lg-dot" style="background:#24f5b8"></span>활성 ${act}</span>` +
      `<span class="col-lg-item"><span class="col-lg-dot" style="background:#ff242e"></span>충돌중 ${hit}</span>` +
      `<span class="col-lg-item"><span class="col-lg-dot" style="background:#738299"></span>비활성 ${dis}</span>`;
  }

  function syncPartUI(s) {
    const pBadge = document.getElementById("part-badge");
    const ezLbl = document.getElementById("ez-part-lbl");
    const acLbl = document.getElementById("alpha-curve-part");
    const pName = getSelectionLabel();
    const targets = getTargetParts();
    if (ezLbl) ezLbl.textContent = pName;
    if (acLbl) acLbl.textContent = allPartsMode ? `전체(${partLabelFor(getCurveTargetKey())})` : pName;
    const pInfo = (!allPartsMode && selectedParts.length === 1) ? s?.part_params?.[selectedParts[0]] : null;
    if (pBadge) {
      if (paragon.active) {
        if (allPartsMode) {
          const pp = s?.part_params || {};
          const totalP = Object.values(pp).reduce((acc, v) => acc + Number(v?.particles || 0), 0) || Number(s?.particles || 0);
          const totalB = Object.values(pp).reduce((acc, v) => acc + Number(v?.bones || 0), 0) || Number(s?.bone_count || 0);
          pBadge.textContent = `전체 · ${totalP}p/${totalB}b`;
        } else if (selectedParts.length > 1) {
          const pp = s?.part_params || {};
          const sumP = targets.reduce((acc, id) => acc + Number(pp[id]?.particles || 0), 0);
          const sumB = targets.reduce((acc, id) => acc + Number(pp[id]?.bones || 0), 0);
          const sumL = targets.reduce((acc, id) => acc + Number(pp[id]?.locked_count || 0), 0);
          const sumA = targets.reduce((acc, id) => acc + Number(pp[id]?.active_count || 0), 0);
          pBadge.textContent = `${pName} · ${sumP}p/${sumB}b · 고정${sumL}/자유${sumA}`;
        } else if (pInfo) {
          pBadge.textContent = `${pName} · ${pInfo.strands}체인 ${pInfo.particles}p/${pInfo.bones}b · 고정${pInfo.locked_count}/자유${pInfo.active_count}`;
        } else {
          pBadge.textContent = `${pName} · 대기`;
        }
      } else if (allPartsMode) {
        const qs = s?.quad_stats?.quad_count ?? 0;
        pBadge.textContent = `전체 · ${s?.particles ?? 0}p/${qs}q/${s?.hair_bones ?? 0}b`;
      } else if (selectedParts.length > 1) {
        const pp = s?.part_params || {};
        const sumP = targets.reduce((acc, id) => acc + Number(pp[id]?.particles || 0), 0);
        const sumB = targets.reduce((acc, id) => acc + Number(pp[id]?.bones || 0), 0);
        const sumL = targets.reduce((acc, id) => acc + Number(pp[id]?.locked_count || 0), 0);
        const sumA = targets.reduce((acc, id) => acc + Number(pp[id]?.active_count || 0), 0);
        pBadge.textContent = `${pName} · ${sumP}p/${sumB}b · 고정${sumL}/자유${sumA}`;
      } else if (pInfo) {
        pBadge.textContent = `${pName} · ${pInfo.strands}체인 ${pInfo.particles}p/${pInfo.bones}b · 고정${pInfo.locked_count}/자유${pInfo.active_count}`;
      } else {
        pBadge.textContent = `${pName} · 대기`;
      }
    }
    const chkEn = document.getElementById("chk-part-enabled");
    const enAgg = aggregatePartsParam(s, paragon.active ? paragon.profiles.current() : null, "enabled", "bool");
    const partOn = paragon.active
      ? (allPartsMode ? Boolean(s?.tuning?.enabled ?? true) : enAgg.value)
      : (allPartsMode ? Boolean(s?.ez_params?.enabled ?? true) : enAgg.value);
    if (chkEn && document.activeElement !== chkEn) {
      chkEn.checked = partOn;
      chkEn.indeterminate = !allPartsMode && enAgg.mixed;
    }
    const chkHairEn = document.getElementById("chk-hair-enabled");
    if (chkHairEn && document.activeElement !== chkHairEn) {
      chkHairEn.checked = partOn;
      chkHairEn.indeterminate = !allPartsMode && enAgg.mixed;
    }
    const hpLbl = document.getElementById("hair-phys-lbl");
    const hpStatus = document.getElementById("hair-part-status");
    if (hpLbl) hpLbl.textContent = pName;
    if (hpStatus && pBadge) hpStatus.textContent = pBadge.textContent;
    syncHairPartButtons();
    syncRootBonesUI(s);
  }

  function setRootBonePopoverOpen(open) {
    rootBonePopoverOpen = Boolean(open);
    const pop = document.getElementById("root-bone-popover");
    const btn = document.getElementById("btn-root-bones-toggle");
    if (pop) pop.hidden = !rootBonePopoverOpen;
    if (btn) btn.setAttribute("aria-expanded", String(rootBonePopoverOpen));
  }

  function setRootBones(boneIds) {
    const targetKey = getCurveTargetKey();
    const curState = pcStreamMode ? pcStreamLastState : (paragon.active ? paragon.state : lastState);
    const pInfo = curState?.part_params?.[targetKey];
    const avail = Array.isArray(pInfo?.available_root_bones) ? pInfo.available_root_bones : [];
    const validIds = new Set(avail.map((o) => String(o.id)));
    const next = [];
    for (const b of (Array.isArray(boneIds) ? boneIds : [])) {
      const bs = String(b);
      if (validIds.has(bs) && !next.includes(bs)) next.push(bs);
    }
    if (!next.length) {
      const defs = avail.filter((o) => o.is_default).map((o) => String(o.id));
      next.push(...(defs.length ? defs : (avail[0] ? [String(avail[0].id)] : [])));
    }
    if (!next.length) return [];
    renderedRootBonesSig = "";
    if (pcStreamMode) postStreamCmd({ action: "set_root_bones", bones: next });
    else sendClothPartPatch({ root_bones: next }, targetKey);
    return next;
  }

  function syncRootBonesUI(s) {
    const summaryEl = document.getElementById("root-bone-summary");
    const chipsEl = document.getElementById("root-bone-chips");
    const optsEl = document.getElementById("root-bone-options");
    if (!summaryEl || !chipsEl || !optsEl) return;
    const targetKey = getCurveTargetKey();
    const pInfo = s?.part_params?.[targetKey];
    const avail = Array.isArray(pInfo?.available_root_bones) ? pInfo.available_root_bones : [];
    const selected = Array.isArray(pInfo?.root_bones) ? pInfo.root_bones.map(String) : [];
    const selSet = new Set(selected);
    const sig = `${targetKey}|${avail.map((a) => `${a.id}:${a.y}:${a.is_default ? 1 : 0}`).join(",")}|${selected.join(",")}`;
    if (sig === renderedRootBonesSig) return;
    renderedRootBonesSig = sig;

    if (!avail.length) {
      summaryEl.textContent = "기본 본";
      chipsEl.replaceChildren();
      optsEl.replaceChildren();
      return;
    }
    const labelPart = partLabelFor(targetKey);
    summaryEl.textContent = selected.length === 1
      ? `${labelPart}: ${selected[0]}`
      : `${labelPart}: ${selected.length}개 본`;

    chipsEl.replaceChildren();
    const shown = selected.slice(0, 4);
    for (const bn of shown) {
      const chip = document.createElement("span");
      chip.className = "root-bone-chip";
      const txt = document.createElement("span");
      txt.textContent = bn;
      chip.appendChild(txt);
      if (selected.length > 1) {
        const rm = document.createElement("button");
        rm.type = "button";
        rm.textContent = "×";
        rm.title = `${bn} 제외`;
        rm.addEventListener("click", () => setRootBones(selected.filter((x) => x !== bn)));
        chip.appendChild(rm);
      }
      chipsEl.appendChild(chip);
    }
    if (selected.length > shown.length) {
      const more = document.createElement("span");
      more.className = "root-bone-chip is-more";
      more.textContent = `+${selected.length - shown.length}`;
      more.title = selected.slice(shown.length).join(", ");
      chipsEl.appendChild(more);
    }

    optsEl.replaceChildren();
    for (const opt of avail) {
      const idStr = String(opt.id);
      const row = document.createElement("label");
      row.className = "root-bone-opt";
      const chk = document.createElement("input");
      chk.type = "checkbox";
      chk.value = idStr;
      chk.checked = selSet.has(idStr);
      chk.addEventListener("change", () => {
        const curSel = new Set(selected);
        if (chk.checked) curSel.add(idStr);
        else curSel.delete(idStr);
        if (curSel.size === 0) {
          chk.checked = true;
          return;
        }
        setRootBones(Array.from(curSel));
      });
      const nameSpan = document.createElement("span");
      nameSpan.textContent = String(opt.label || opt.id);
      const metaSpan = document.createElement("span");
      metaSpan.className = "rb-meta";
      metaSpan.textContent = `${opt.is_default ? "기본 · " : ""}y=${Number(opt.y ?? 0).toFixed(2)}`;
      row.append(chk, nameSpan, metaSpan);
      optsEl.appendChild(row);
    }
  }

  let renderedHairPartsSig = "";
  function syncHairPartButtons() {
    const seg = document.getElementById("hair-part-seg");
    if (!seg) return;
    const hairMeta = paragon.active
      ? activePartsMeta.filter((m) => m.id === "hair" || (paragon.id === "sparrow_default" && m.id === "straps") || (paragon.id === "countess_default" && m.id === "main"))
      : activePartsMeta.filter((m) => m.id !== "arm_wing" && m.id !== "necktie" && m.id !== "front_flap");
    const sig = hairMeta.map((m) => `${m.id}:${m.label}`).join("|");
    if (sig !== renderedHairPartsSig) {
      renderedHairPartsSig = sig;
      seg.replaceChildren();
      if (!hairMeta.length) {
        const sp = document.createElement("span");
        sp.className = "small";
        sp.style.padding = "4px 8px";
        sp.textContent = "고정 헤어(카드 알파)";
        seg.appendChild(sp);
      } else {
        for (const m of hairMeta) {
          const btn = document.createElement("button");
          btn.type = "button";
          btn.dataset.part = m.id;
          populatePartButtonContent(btn, m);
          btn.addEventListener("click", () => togglePartSelection(m.id, true));
          seg.appendChild(btn);
        }
      }
    }
    seg.querySelectorAll("button").forEach((b) => {
      const sel = isPartBtnSelected(b.dataset.part);
      b.classList.toggle("active", sel);
      b.setAttribute("aria-pressed", String(sel));
    });
    syncPartButtonColors();
  }

  function applySelectionVisualsAndSync(notify = true) {
    multiDragBase = null;
    activeMarkerDrag = null;
    activeMarkerDragKeys.clear();
    multiMarkerDragSnap = null;
    syncActivePartAlias();
    pruneSelectedMarkers();
    document.querySelectorAll("#cloth-part button").forEach((b) => {
      const sel = isPartBtnSelected(b.dataset.part);
      b.classList.toggle("active", sel);
      b.setAttribute("aria-pressed", String(sel));
    });
    syncHairPartButtons();
    syncPartButtonColors();
    updatePartSliderVisibility();
    const curState = paragon.active ? paragon.state : lastState;
    syncPartUI(curState);
    if (curState) syncSlidersFromState(curState, paragon.active ? paragon.profiles.current() : null);
    drawAlphaCurve();
    renderMotionGraphsList();
    refreshPropCurveDropdowns();
    if (notify) {
      sendCmd({ type: "select_cloth_part", target: activeChar, part: allPartsMode ? "all" : selectedParts[0] });
    }
  }

  function togglePartSelection(partId, notify = true) {
    if (!activePartsMeta.some((m) => m.id === partId)) return;
    const inds = getIndividualParts();
    if (partId === "all") {
      allPartsMode = true;
      selectedParts = [];
    } else if (allPartsMode) {
      allPartsMode = false;
      selectedParts = [partId];
    } else if (selectedParts.includes(partId)) {
      if (selectedParts.length <= 1) {
        allPartsMode = true;
        selectedParts = [];
      } else {
        selectedParts = selectedParts.filter((x) => x !== partId);
      }
    } else {
      const nextSet = new Set(selectedParts);
      nextSet.add(partId);
      selectedParts = inds.filter((id) => nextSet.has(id));
    }
    applySelectionVisualsAndSync(notify);
  }

  function setActivePart(part, notify = true) {
    const inds = getIndividualParts();
    if (Array.isArray(part)) {
      const nextSet = new Set(part.map(String).filter((id) => inds.includes(id)));
      if (!nextSet.size || nextSet.size === inds.length) {
        allPartsMode = true;
        selectedParts = [];
      } else {
        allPartsMode = false;
        selectedParts = inds.filter((id) => nextSet.has(id));
      }
      applySelectionVisualsAndSync(notify);
      return;
    }
    if (!activePartsMeta.some((m) => m.id === part)) return;
    if (part === "all") {
      allPartsMode = true;
      selectedParts = [];
    } else {
      allPartsMode = false;
      selectedParts = [part];
    }
    applySelectionVisualsAndSync(notify);
  }

  const INT_PARAM_KEYS = new Set(["iterations", "substeps", "fixed_vertex_alpha", "pin_mode", "simulation_method"]);

  function readSinglePartParam(s, paragonProfile, pid, key) {
    if (paragon.active) {
      const pv = s?.part_params?.[pid]?.[key];
      if (pv !== undefined) return pv;
      const ppv = paragonProfile?.part_params?.[pid]?.[key];
      if (ppv !== undefined) return ppv;
      const tv = s?.tuning?.[key];
      if (tv !== undefined) return tv;
      return paragonProfile?.params?.[key];
    }
    const pv = s?.part_params?.[pid]?.[key];
    if (pv !== undefined) return pv;
    return s?.ez_params?.[key];
  }

  function aggregatePartsParam(s, paragonProfile, key, kind = "number") {
    const targets = getTargetParts();
    const rawItems = [];
    for (const pid of targets) {
      const v = readSinglePartParam(s, paragonProfile, pid, key);
      if (v !== undefined && v !== null) rawItems.push({ pid, v });
    }
    if (!rawItems.length) {
      const fb = paragon.active ? (paragonProfile?.params?.[key] ?? s?.tuning?.[key]) : s?.ez_params?.[key];
      if (kind === "bool") {
        const b = key === "enable_stitch" ? Boolean(fb ?? false) : (fb !== undefined ? Boolean(fb) : false);
        return { value: b, mixed: false, allOn: b, valuesByPart: {} };
      }
      if (kind === "select") {
        const iv = Math.round(Number(fb ?? 0));
        return { value: Number.isFinite(iv) ? iv : 0, mixed: false, valuesByPart: {} };
      }
      const nv = Number(fb);
      return { value: Number.isFinite(nv) ? nv : undefined, mixed: false, valuesByPart: {} };
    }
    if (kind === "bool") {
      let trueCount = 0;
      const valuesByPart = {};
      for (const it of rawItems) {
        const on = (key === "enable_standard" || key === "enable_stretch" || key === "enable_bend" || key === "enable_local_range" || key === "enabled")
          ? it.v !== false
          : Boolean(it.v);
        valuesByPart[it.pid] = on;
        if (on) trueCount++;
      }
      return {
        value: trueCount >= rawItems.length / 2,
        mixed: trueCount > 0 && trueCount < rawItems.length,
        allOn: trueCount === rawItems.length,
        valuesByPart,
      };
    }
    if (kind === "select") {
      const valuesByPart = {};
      const uniq = new Set();
      let sum = 0;
      for (const it of rawItems) {
        const iv = Math.round(Number(it.v));
        if (!Number.isFinite(iv)) continue;
        valuesByPart[it.pid] = iv;
        uniq.add(iv);
        sum += iv;
      }
      return { value: Math.round(sum / rawItems.length), mixed: uniq.size > 1, valuesByPart };
    }
    const valuesByPart = {};
    let sum = 0, cnt = 0, mn = Infinity, mx = -Infinity;
    for (const it of rawItems) {
      const nv = Number(it.v);
      if (!Number.isFinite(nv)) continue;
      valuesByPart[it.pid] = nv;
      sum += nv;
      cnt++;
      if (nv < mn) mn = nv;
      if (nv > mx) mx = nv;
    }
    if (!cnt) return { value: undefined, mixed: false, valuesByPart: {} };
    return { value: sum / cnt, mixed: (mx - mn) > 1e-4, valuesByPart };
  }

  function captureParamDragSnapshot(key, ctrl) {
    const s = paragon.active ? paragon.state : lastState;
    const prof = paragon.active ? paragon.profiles.current() : null;
    const targets = getTargetParts();
    if (!s || selectedParamKeys.size <= 1 || !selectedParamKeys.has(key)) {
      paramMultiDragBase = null;
      return;
    }
    const snapOne = (pk, pc, isGlobal) => {
      const agg = isGlobal
        ? { value: paragon.active ? (prof?.params?.[pk] ?? s?.tuning?.[pk]) : s?.ez_params?.[pk], valuesByPart: {} }
        : aggregatePartsParam(s, prof, pk, "number");
      if (agg.value === undefined || !Number.isFinite(Number(agg.value))) return null;
      const baseByPart = {};
      for (const pid of targets) {
        const bv = agg.valuesByPart?.[pid];
        baseByPart[pid] = bv !== undefined && bv !== null ? Number(bv) : Number(agg.value);
      }
      return {
        key: pk,
        ctrl: pc,
        isGlobal,
        min: Number(pc.min),
        max: Number(pc.max),
        dec: Number(pc.dec),
        isInt: INT_PARAM_KEYS.has(pk),
        baseMean: Number(agg.value),
        baseByPart,
      };
    };
    const driverEntry = getControlEntry(key);
    const driver = snapOne(key, ctrl, Boolean(driverEntry?.isGlobalOnly));
    if (!driver) {
      paramMultiDragBase = null;
      return;
    }
    const peers = [];
    for (const pk of selectedParamKeys) {
      if (pk === key) continue;
      const ent = getControlEntry(pk);
      if (!ent || !ent.ctrl || !ent.ctrl.inp || ent.ctrl.type === "checkbox" || ent.ctrl.type === "select") continue;
      const ps = snapOne(pk, ent.ctrl, ent.isGlobalOnly);
      if (ps) peers.push(ps);
    }
    paramMultiDragBase = peers.length ? { driver, targets: targets.slice(), peers } : null;
  }

  function captureDragBase(key, ctrl) {
    const s = paragon.active ? paragon.state : lastState;
    const prof = paragon.active ? paragon.profiles.current() : null;
    const targets = getTargetParts();
    if (!s || targets.length <= 1) {
      multiDragBase = null;
      return;
    }
    const agg = aggregatePartsParam(s, prof, key, "number");
    if (agg.value === undefined) {
      multiDragBase = null;
      return;
    }
    const baseByPart = {};
    for (const pid of targets) {
      baseByPart[pid] = agg.valuesByPart[pid] !== undefined ? agg.valuesByPart[pid] : agg.value;
    }
    multiDragBase = {
      key,
      targets: targets.slice(),
      min: Number(ctrl.min),
      max: Number(ctrl.max),
      dec: Number(ctrl.dec),
      isInt: INT_PARAM_KEYS.has(key),
      baseMean: agg.value,
      baseByPart,
    };
  }

  function bindDragBaseEvents(ctrlMap) {
    for (const [k, ctrl] of Object.entries(ctrlMap || {})) {
      if (!ctrl || !ctrl.inp || ctrl.type === "checkbox" || ctrl.type === "select") continue;
      const start = () => captureDragBase(k, ctrl);
      const end = () => {
        if (multiDragBase && multiDragBase.key === k) multiDragBase = null;
        if (paramMultiDragBase && paramMultiDragBase.driver.key === k) paramMultiDragBase = null;
      };
      ctrl.inp.addEventListener("pointerdown", start);
      ctrl.inp.addEventListener("mousedown", start);
      ctrl.inp.addEventListener("touchstart", start, { passive: true });
      ctrl.inp.addEventListener("pointerup", end);
      ctrl.inp.addEventListener("mouseup", end);
      ctrl.inp.addEventListener("touchend", end);
      ctrl.inp.addEventListener("change", end);
      ctrl.inp.addEventListener("blur", end);
    }
  }

  function writeOptimisticPartParam(pid, key, val) {
    if (paragon.active) {
      if (paragon.state?.part_params?.[pid]) {
        paragon.state.part_params[pid][key] = val;
      }
    } else if (lastState?.part_params?.[pid]) {
      lastState.part_params[pid][key] = val;
    }
  }

  function computeStatsFromValues(targets, valuesByPart) {
    let sum = 0, cnt = 0, mn = Infinity, mx = -Infinity;
    for (const pid of targets) {
      const nv = Number(valuesByPart[pid]);
      if (!Number.isFinite(nv)) continue;
      sum += nv;
      cnt++;
      if (nv < mn) mn = nv;
      if (nv > mx) mx = nv;
    }
    if (!cnt) return { mean: 0, mixed: false };
    return { mean: sum / cnt, mixed: (mx - mn) > 1e-4 };
  }

  function buildMarkersFromMap(key, targets, valuesByPart, fallbackVal) {
    if (!Array.isArray(targets) || targets.length <= 1) return [];
    const fb = Number(fallbackVal);
    return targets.map((pid) => {
      const raw = valuesByPart?.[pid];
      const v = Number(raw !== undefined && raw !== null ? raw : fb);
      return {
        pid,
        label: partLabelFor(pid),
        value: Number.isFinite(v) ? v : (Number.isFinite(fb) ? fb : 0),
        color: partColorFor(pid),
        selected: isMarkerSelected(key, pid),
      };
    });
  }

  function clampRoundForKey(key, rawVal, ctrl) {
    const isInt = INT_PARAM_KEYS.has(key);
    const min = Number(ctrl?.min ?? -Infinity);
    const max = Number(ctrl?.max ?? Infinity);
    const dec = Number(ctrl?.dec ?? 2);
    const clamped = Math.max(min, Math.min(max, Number(rawVal)));
    return isInt ? Math.round(clamped) : Number(clamped.toFixed(Math.max(dec + 2, 4)));
  }

  function computeHeadroomFraction(val, baseVal, min, max) {
    if (val >= baseVal && max - baseVal > 1e-6) {
      return { dir: 1, frac: (val - baseVal) / (max - baseVal) };
    }
    if (val < baseVal && baseVal - min > 1e-6) {
      return { dir: -1, frac: (baseVal - val) / (baseVal - min) };
    }
    return { dir: 0, frac: 0 };
  }

  function applyHeadroomFraction(baseVal, min, max, move) {
    if (move.dir > 0) return baseVal + move.frac * (max - baseVal);
    if (move.dir < 0) return baseVal - move.frac * (baseVal - min);
    return baseVal;
  }

  function makeMarkerHandlers(key, ctrl) {
    const cached = markerHandlersCache.get(key);
    if (cached) return cached;
    const valToFracForCtrl = (v, pc) => {
      const min = Number(pc.min), max = Number(pc.max);
      const span = max - min;
      return span > 1e-9 && Number.isFinite(Number(v)) ? Math.max(0, Math.min(1, (Number(v) - min) / span)) : 0.5;
    };
    const snapValueForCtrl = (pk, raw, pc) => {
      const min = Number(pc.min), max = Number(pc.max), step = Number(pc.step);
      let v = Number(raw);
      if (step > 0 && Number.isFinite(step)) {
        v = min + Math.round((v - min) / step) * step;
      }
      return clampRoundForKey(pk, Math.max(min, Math.min(max, v)), pc);
    };
    const runMultiMarkerStep = (snap, deltaFrac, driverKey, driverPid, fallbackVal, forceSend) => {
      const now = performance.now();
      const shouldSend = forceSend || (now - snap.lastSentMs) >= 32;
      if (shouldSend) snap.lastSentMs = now;
      let driverNextVal = fallbackVal;
      for (const [pk, rowSnap] of snap.rows.entries()) {
        for (const item of rowSnap.items) {
          const nextFrac = Math.max(0, Math.min(1, item.baseFrac + deltaFrac));
          const nextVal = snapValueForCtrl(pk, rowSnap.min + nextFrac * (rowSnap.max - rowSnap.min), rowSnap.ctrl);
          rowSnap.valuesByPart[item.pid] = nextVal;
          writeOptimisticPartParam(item.pid, pk, nextVal);
          if (pk === driverKey && item.pid === driverPid) driverNextVal = nextVal;
          const nKey = NORMAL_KEY_BY_PROP[pk];
          if (nKey && shouldSend) sendClothPartPatch({ [nKey]: true }, item.pid);
          if (shouldSend) sendClothPartPatch({ [pk]: nextVal }, item.pid);
        }
        const { mean, mixed } = computeStatsFromValues(rowSnap.targets, rowSnap.valuesByPart);
        rowSnap.ctrl.inp.value = String(mean);
        rowSnap.ctrl.setVal(mean);
        rowSnap.ctrl.row.classList.toggle("is-mixed", mixed);
        rowSnap.ctrl.val.title = formatMixedTooltip(pk, { value: mean, mixed, valuesByPart: rowSnap.valuesByPart }, rowSnap.dec);
        rowSnap.ctrl.setPartMarkers?.(buildMarkersFromMap(pk, rowSnap.targets, rowSnap.valuesByPart, mean));
      }
      return driverNextVal;
    };
    const handlers = {
      onClick(pid) {
        selectedParamKeys.clear();
        const mk = markerKey(key, pid);
        if (selectedMarkers.has(mk)) selectedMarkers.delete(mk);
        else selectedMarkers.add(mk);
        syncParamSelectionUI();
      },
      onStart(pid, startVal, meta) {
        const targets = getTargetParts();
        const s = paragon.active ? paragon.state : lastState;
        const prof = paragon.active ? paragon.profiles.current() : null;
        multiDragBase = null;
        paramMultiDragBase = null;
        activeMarkerDragKeys.clear();

        if (isMarkerSelected(key, pid) && selectedMarkers.size > 1) {
          const grouped = new Map();
          for (const mk of selectedMarkers) {
            const { key: pk, pid: ppid } = parseMarkerKey(mk);
            if (!targets.includes(ppid)) continue;
            const ent = getControlEntry(pk);
            if (!ent || !ent.ctrl || !ent.ctrl.inp || ent.ctrl.type === "checkbox" || ent.ctrl.type === "select" || ent.isGlobalOnly) continue;
            if (!grouped.has(pk)) grouped.set(pk, { ctrl: ent.ctrl, pids: [] });
            grouped.get(pk).pids.push(ppid);
          }
          const rows = new Map();
          for (const [pk, info] of grouped.entries()) {
            const pAgg = aggregatePartsParam(s, prof, pk, "number");
            const valuesByPart = {};
            for (const t of targets) {
              const tv = pAgg.valuesByPart?.[t];
              valuesByPart[t] = tv !== undefined && tv !== null ? Number(tv) : Number(pAgg.value ?? info.ctrl.min ?? 0);
            }
            const items = info.pids.map((ppid) => {
              const bv = valuesByPart[ppid];
              return { pid: ppid, baseVal: bv, baseFrac: valToFracForCtrl(bv, info.ctrl) };
            });
            rows.set(pk, {
              ctrl: info.ctrl,
              min: Number(info.ctrl.min),
              max: Number(info.ctrl.max),
              step: Number(info.ctrl.step),
              dec: Number(info.ctrl.dec),
              targets: targets.slice(),
              valuesByPart,
              items,
            });
            activeMarkerDragKeys.add(pk);
          }
          if (rows.size > 0) {
            activeMarkerDrag = null;
            multiMarkerDragSnap = {
              driverKey: key,
              driverPid: pid,
              startFrac: meta?.startFrac ?? valToFracForCtrl(startVal, ctrl),
              lastSentMs: 0,
              count: selectedMarkers.size,
              rows,
            };
            return;
          }
        }

        const agg = aggregatePartsParam(s, prof, key, "number");
        const valuesByPart = {};
        for (const t of targets) {
          const tv = agg.valuesByPart?.[t];
          valuesByPart[t] = tv !== undefined && tv !== null ? Number(tv) : Number(agg.value ?? ctrl.min ?? 0);
        }
        multiMarkerDragSnap = null;
        activeMarkerDragKeys.add(key);
        activeMarkerDrag = {
          key,
          pid,
          ctrl,
          targets: targets.slice(),
          valuesByPart,
          lastSentMs: 0,
        };
      },
      onChange(pid, rawVal, meta) {
        if (multiMarkerDragSnap && multiMarkerDragSnap.driverKey === key && multiMarkerDragSnap.driverPid === pid) {
          const deltaFrac = Number(meta?.deltaFrac ?? 0);
          const driverNextVal = runMultiMarkerStep(multiMarkerDragSnap, deltaFrac, key, pid, rawVal, false);
          return {
            label: `${multiMarkerDragSnap.count}개 포인트 · ${partLabelFor(pid)}`,
            valText: Number(driverNextVal).toFixed(ctrl.dec),
          };
        }
        if (!activeMarkerDrag || activeMarkerDrag.key !== key) handlers.onStart(pid, rawVal, meta);
        if (multiMarkerDragSnap && multiMarkerDragSnap.driverKey === key && multiMarkerDragSnap.driverPid === pid) {
          const deltaFrac = Number(meta?.deltaFrac ?? 0);
          const driverNextVal = runMultiMarkerStep(multiMarkerDragSnap, deltaFrac, key, pid, rawVal, false);
          return {
            label: `${multiMarkerDragSnap.count}개 포인트 · ${partLabelFor(pid)}`,
            valText: Number(driverNextVal).toFixed(ctrl.dec),
          };
        }
        const drag = activeMarkerDrag;
        if (!drag) return null;
        const nextVal = clampRoundForKey(key, rawVal, ctrl);
        drag.valuesByPart[pid] = nextVal;
        writeOptimisticPartParam(pid, key, nextVal);
        const { mean, mixed } = computeStatsFromValues(drag.targets, drag.valuesByPart);
        ctrl.inp.value = String(mean);
        ctrl.setVal(mean);
        ctrl.row.classList.toggle("is-mixed", mixed);
        ctrl.val.title = formatMixedTooltip(key, { value: mean, mixed, valuesByPart: drag.valuesByPart }, ctrl.dec);
        ctrl.setPartMarkers?.(buildMarkersFromMap(key, drag.targets, drag.valuesByPart, mean));
        const now = performance.now();
        if ((now - drag.lastSentMs) >= 32) {
          drag.lastSentMs = now;
          sendClothPartPatch({ [key]: nextVal }, pid);
        }
        return null;
      },
      onEnd(pid, rawVal, meta) {
        if (multiMarkerDragSnap && multiMarkerDragSnap.driverKey === key && multiMarkerDragSnap.driverPid === pid) {
          const deltaFrac = Number(meta?.deltaFrac ?? 0);
          runMultiMarkerStep(multiMarkerDragSnap, deltaFrac, key, pid, rawVal, true);
          multiMarkerDragSnap = null;
          activeMarkerDragKeys.clear();
          syncParamSelectionUI();
          return;
        }
        const drag = activeMarkerDrag;
        if (!drag || drag.key !== key) {
          const fallbackVal = clampRoundForKey(key, rawVal, ctrl);
          writeOptimisticPartParam(pid, key, fallbackVal);
          sendClothPartPatch({ [key]: fallbackVal }, pid);
          activeMarkerDrag = null;
          activeMarkerDragKeys.clear();
          return;
        }
        const finalVal = clampRoundForKey(key, rawVal, ctrl);
        drag.valuesByPart[pid] = finalVal;
        writeOptimisticPartParam(pid, key, finalVal);
        sendClothPartPatch({ [key]: finalVal }, pid);
        const { mean, mixed } = computeStatsFromValues(drag.targets, drag.valuesByPart);
        ctrl.inp.value = String(mean);
        ctrl.setVal(mean);
        ctrl.row.classList.toggle("is-mixed", mixed);
        ctrl.val.title = formatMixedTooltip(key, { value: mean, mixed, valuesByPart: drag.valuesByPart }, ctrl.dec);
        ctrl.setPartMarkers?.(buildMarkersFromMap(key, drag.targets, drag.valuesByPart, mean));
        activeMarkerDrag = null;
        activeMarkerDragKeys.clear();
        syncParamSelectionUI();
      },
    };
    markerHandlersCache.set(key, handlers);
    return handlers;
  }

  function applyBatchValueToSelectedMarkers(rawStr) {
    if (!selectedMarkers.size) return false;
    const clean = String(rawStr ?? "").trim().replace(/^avg\s*/i, "");
    const parsed = Number(clean);
    if (clean === "" || !Number.isFinite(parsed)) return false;
    const targets = getTargetParts();
    const s = paragon.active ? paragon.state : lastState;
    const prof = paragon.active ? paragon.profiles.current() : null;
    const grouped = new Map();
    for (const mk of selectedMarkers) {
      const { key: pk, pid: ppid } = parseMarkerKey(mk);
      if (!targets.includes(ppid)) continue;
      const ent = getControlEntry(pk);
      if (!ent || !ent.ctrl || !ent.ctrl.inp || ent.ctrl.type === "checkbox" || ent.ctrl.type === "select" || ent.isGlobalOnly) continue;
      if (!grouped.has(pk)) grouped.set(pk, { ctrl: ent.ctrl, pids: [] });
      grouped.get(pk).pids.push(ppid);
    }
    if (!grouped.size) return false;
    for (const [pk, info] of grouped.entries()) {
      const pAgg = aggregatePartsParam(s, prof, pk, "number");
      const valuesByPart = {};
      for (const t of targets) {
        const tv = pAgg.valuesByPart?.[t];
        valuesByPart[t] = tv !== undefined && tv !== null ? Number(tv) : Number(pAgg.value ?? info.ctrl.min ?? 0);
      }
      const nextVal = clampRoundForKey(pk, parsed, info.ctrl);
      for (const ppid of info.pids) {
        valuesByPart[ppid] = nextVal;
        writeOptimisticPartParam(ppid, pk, nextVal);
        const nKey = NORMAL_KEY_BY_PROP[pk];
        if (nKey) sendClothPartPatch({ [nKey]: true }, ppid);
        sendClothPartPatch({ [pk]: nextVal }, ppid);
      }
      const { mean, mixed } = computeStatsFromValues(targets, valuesByPart);
      info.ctrl.inp.value = String(mean);
      info.ctrl.setVal(mean);
      info.ctrl.row.classList.toggle("is-mixed", mixed);
      info.ctrl.val.title = formatMixedTooltip(pk, { value: mean, mixed, valuesByPart }, info.ctrl.dec);
      info.ctrl.setPartMarkers?.(buildMarkersFromMap(pk, targets, valuesByPart, mean));
    }
    syncParamSelectionUI();
    return true;
  }

  function propagateBatchNumericEdit(key, val, mode, ctrl) {
    if (isBatchSyncingParams || selectedParamKeys.size <= 1 || !selectedParamKeys.has(key)) return;
    isBatchSyncingParams = true;
    try {
      if (mode === "direct") {
        for (const pk of selectedParamKeys) {
          if (pk === key) continue;
          const ent = getControlEntry(pk);
          if (!ent || !ent.ctrl || !ent.ctrl.inp || ent.ctrl.type === "checkbox" || ent.ctrl.type === "select") continue;
          const clampedPeer = clampRoundForKey(pk, val, ent.ctrl);
          ent.ctrl.inp.value = String(clampedPeer);
          handleNumericEdit(pk, clampedPeer, "direct", ent.ctrl, ent.isGlobalOnly);
        }
        return;
      }
      if (!paramMultiDragBase || paramMultiDragBase.driver.key !== key) {
        captureParamDragSnapshot(key, ctrl);
      }
      if (!paramMultiDragBase) return;
      const { driver, targets, peers } = paramMultiDragBase;
      const move = computeHeadroomFraction(val, driver.baseMean, driver.min, driver.max);
      for (const peer of peers) {
        if (peer.isGlobal) {
          const nextG = clampRoundForKey(peer.key, applyHeadroomFraction(peer.baseMean, peer.min, peer.max, move), peer.ctrl);
          peer.ctrl.inp.value = String(nextG);
          peer.ctrl.setVal(nextG);
          sendClothGlobalPatch({ [peer.key]: nextG });
          continue;
        }
        if (targets.length <= 1) {
          const next1 = clampRoundForKey(peer.key, applyHeadroomFraction(peer.baseMean, peer.min, peer.max, move), peer.ctrl);
          peer.ctrl.inp.value = String(next1);
          peer.ctrl.setVal(next1);
          writeOptimisticPartParam(targets[0], peer.key, next1);
          sendClothPartPatch({ [peer.key]: next1 }, allPartsMode ? "all" : targets[0]);
          continue;
        }
        const nextByPart = {};
        for (const pid of targets) {
          const b = peer.baseByPart[pid] ?? peer.baseMean;
          const next = clampRoundForKey(peer.key, applyHeadroomFraction(b, peer.min, peer.max, move), peer.ctrl);
          nextByPart[pid] = next;
          writeOptimisticPartParam(pid, peer.key, next);
          sendClothPartPatch({ [peer.key]: next }, pid);
        }
        const { mean, mixed } = computeStatsFromValues(targets, nextByPart);
        peer.ctrl.inp.value = String(mean);
        peer.ctrl.setVal(mean);
        peer.ctrl.row.classList.toggle("is-mixed", mixed);
        peer.ctrl.setPartMarkers?.(buildMarkersFromMap(peer.key, targets, nextByPart, mean), makeMarkerHandlers(peer.key, peer.ctrl));
        peer.ctrl.val.title = formatMixedTooltip(peer.key, { value: mean, mixed, valuesByPart: nextByPart }, peer.dec);
      }
    } finally {
      isBatchSyncingParams = false;
    }
  }

  function handleNumericEdit(key, rawVal, mode, ctrl, isGlobalOnly = false) {
    const isInt = INT_PARAM_KEYS.has(key);
    const min = Number(ctrl?.min ?? -Infinity);
    const max = Number(ctrl?.max ?? Infinity);
    const dec = Number(ctrl?.dec ?? 2);
    const val = Math.max(min, Math.min(max, isInt ? Math.round(Number(rawVal)) : Number(rawVal)));
    if (isGlobalOnly) {
      sendClothGlobalPatch({ [key]: val });
      if (mode === "direct") propagateBatchNumericEdit(key, val, mode, ctrl);
      return;
    }
    const targets = getTargetParts();
    if (mode === "direct" || targets.length <= 1) {
      if (!isBatchSyncingParams) multiDragBase = null;
      if (mode === "direct") {
        const nextMap = {};
        for (const pid of targets) {
          nextMap[pid] = val;
          writeOptimisticPartParam(pid, key, val);
          sendClothPartPatch({ [key]: val }, pid);
        }
        if (targets.length > 1) {
          ctrl?.row?.classList?.toggle("is-mixed", false);
          ctrl?.setPartMarkers?.(buildMarkersFromMap(key, targets, nextMap, val), makeMarkerHandlers(key, ctrl));
          if (ctrl?.val) ctrl.val.title = formatMixedTooltip(key, { value: val, mixed: false, valuesByPart: nextMap }, dec);
        }
      } else if (allPartsMode && targets.length <= 1) {
        sendClothPartPatch({ [key]: val }, "all");
      } else {
        for (const pid of targets) {
          writeOptimisticPartParam(pid, key, val);
          sendClothPartPatch({ [key]: val }, pid);
        }
      }
      if (ctrl?.setVal) ctrl.setVal(val);
      if (mode === "direct") propagateBatchNumericEdit(key, val, mode, ctrl);
      return;
    }
    if (!multiDragBase || multiDragBase.key !== key) {
      captureDragBase(key, ctrl);
    }
    if (!multiDragBase) {
      const nextMap = {};
      for (const pid of targets) {
        nextMap[pid] = val;
        writeOptimisticPartParam(pid, key, val);
        sendClothPartPatch({ [key]: val }, pid);
      }
      ctrl?.setPartMarkers?.(buildMarkersFromMap(key, targets, nextMap, val), makeMarkerHandlers(key, ctrl));
      if (ctrl?.setVal) ctrl.setVal(val);
      return;
    }
    const M = multiDragBase.baseMean;
    const nextByPart = {};
    for (const pid of multiDragBase.targets) {
      const b = multiDragBase.baseByPart[pid];
      let next;
      if (val >= M && max - M > 1e-6) {
        next = b + ((val - M) / (max - M)) * (max - b);
      } else if (val < M && M - min > 1e-6) {
        next = b - ((M - val) / (M - min)) * (b - min);
      } else {
        next = val;
      }
      next = Math.max(min, Math.min(max, next));
      next = isInt ? Math.round(next) : Number(next.toFixed(Math.max(dec + 2, 4)));
      nextByPart[pid] = next;
      writeOptimisticPartParam(pid, key, next);
      sendClothPartPatch({ [key]: next }, pid);
    }
    const { mean, mixed } = computeStatsFromValues(multiDragBase.targets, nextByPart);
    ctrl?.row?.classList?.toggle("is-mixed", mixed);
    ctrl?.setPartMarkers?.(buildMarkersFromMap(key, multiDragBase.targets, nextByPart, mean), makeMarkerHandlers(key, ctrl));
    if (ctrl?.val) ctrl.val.title = formatMixedTooltip(key, { value: mean, mixed, valuesByPart: nextByPart }, dec);
    if (ctrl?.setVal) ctrl.setVal(val);
  }

  function formatMixedTooltip(key, agg, dec) {
    const entries = Object.entries(agg?.valuesByPart || {});
    if (entries.length <= 1) return "";
    const partsTxt = entries
      .map(([pid, v]) => `${partLabelFor(pid)} ${Number(v).toFixed(dec)}`)
      .join(" · ");
    return `평균 ${Number(agg.value).toFixed(dec)} (${partsTxt}) — 색상 마커 드래그: 개별 조절 / 바 드래그: 비율 증감 / 직접 입력: 동일값 적용`;
  }

  const { inputs: ezInputs, boolControls: springBoolControls, toggles: springToggles, normalToggles, propSelects, propGraphToggles, propMiniCanvases, groups: springGroupEls } = buildSpringGroups(
    "ez-sliders",
    EZ_SLIDERS,
    SPRING_GROUPS,
    (k, v, mode = "drag") => {
      const isGlobalOnly = k === "radius_scale" || (!paragon.active && (k === "face_clearance_mm" || k === "iterations" || k === "substeps"));
      handleNumericEdit(k, v, mode, ezInputs[k], isGlobalOnly);
    },
    (toggleKey, enabled) => sendClothPartPatch({ [toggleKey]: enabled }),
    (normalKey, enabled, pidOverride = null) => sendClothPartPatch({ [normalKey]: enabled }, pidOverride),
    (propKey, graphId) => setPropCurveAssign(propKey, graphId),
    (propKey, nextLinked) => togglePropCurveLink(propKey, nextLinked),
    (boolKey, checked) => {
      const val = Boolean(checked);
      if (selectedParamKeys.size > 1 && selectedParamKeys.has(boolKey)) {
        for (const pk of selectedParamKeys) {
          const ent = getControlEntry(pk);
          if (!ent || !ent.ctrl || ent.ctrl.type !== "checkbox") continue;
          ent.ctrl.inp.checked = val;
          ent.ctrl.inp.indeterminate = false;
          ent.ctrl.val.textContent = val ? "ON" : "OFF";
          sendClothPartPatch({ [pk]: val });
        }
        return;
      }
      sendClothPartPatch({ [boolKey]: val });
    }
  );
  const buildControls = buildBuildSetupGroup("ez-sliders", BUILD_SETUP_SPECS, (k, v, mode = "drag") => {
    const ctrl = buildControls[k];
    if (ctrl && ctrl.type === "range") handleNumericEdit(k, v, mode, ctrl, false);
    else if (ctrl && ctrl.type === "checkbox" && selectedParamKeys.size > 1 && selectedParamKeys.has(k)) {
      const bv = Boolean(v);
      for (const pk of selectedParamKeys) {
        const ent = getControlEntry(pk);
        if (!ent || !ent.ctrl || ent.ctrl.type !== "checkbox") continue;
        ent.ctrl.inp.checked = bv;
        ent.ctrl.inp.indeterminate = false;
        ent.ctrl.val.textContent = bv ? "ON" : "OFF";
        sendClothPartPatch({ [pk]: bv });
      }
    } else {
      const val = (k === "fixed_vertex_alpha" || k === "pin_mode") ? Math.round(Number(v)) : v;
      sendClothPartPatch({ [k]: val });
    }
  });
  const advControls = buildAdvancedGroup("ez-sliders", ADVANCED_SPECS, (k, v, mode = "drag") => {
    const ctrl = advControls[k];
    if (ctrl && ctrl.type === "range") handleNumericEdit(k, v, mode, ctrl, false);
    else if (ctrl && ctrl.type === "checkbox" && selectedParamKeys.size > 1 && selectedParamKeys.has(k)) {
      const bv = Boolean(v);
      for (const pk of selectedParamKeys) {
        const ent = getControlEntry(pk);
        if (!ent || !ent.ctrl || ent.ctrl.type !== "checkbox") continue;
        ent.ctrl.inp.checked = bv;
        ent.ctrl.inp.indeterminate = false;
        ent.ctrl.val.textContent = bv ? "ON" : "OFF";
        sendClothPartPatch({ [pk]: bv });
      }
    } else {
      const val = k === "simulation_method" ? Math.round(Number(v)) : v;
      sendClothPartPatch({ [k]: val });
    }
  });

  const hairPhysInputs = buildSliderGroup("hair-phys-sliders", HAIR_PHYS_SLIDERS, (k, v, mode = "drag") => {
    if (paragon.active) return;
    handleNumericEdit(k, v, mode, hairPhysInputs[k], k === "face_clearance_mm");
  }, { multiMarkers: true });

  function getControlEntry(key) {
    if (ezInputs[key]) {
      const isGlobalOnly = key === "radius_scale" || (!paragon.active && (key === "face_clearance_mm" || key === "iterations" || key === "substeps"));
      return { ctrl: ezInputs[key], isGlobalOnly };
    }
    if (springBoolControls && springBoolControls[key]) return { ctrl: springBoolControls[key], isGlobalOnly: false };
    if (buildControls && buildControls[key]) return { ctrl: buildControls[key], isGlobalOnly: false };
    if (advControls && advControls[key]) return { ctrl: advControls[key], isGlobalOnly: false };
    return null;
  }

  function getSelectableParamRows() {
    const root = document.getElementById("ez-sliders");
    if (!root) return [];
    return Array.from(root.querySelectorAll(".slider-row[data-key]")).filter((row) => {
      if (row.classList.contains("hidden-row")) return false;
      const grp = row.closest(".spring-group");
      if (grp && grp.classList.contains("hidden-group")) return false;
      const det = row.closest("details");
      if (det && !det.open) return false;
      return true;
    });
  }

  function syncParamSelectionUI() {
    const root = document.getElementById("ez-sliders");
    const mCnt = selectedMarkers.size;
    if (root) {
      root.classList.toggle("has-mp-selection", mCnt > 0);
      root.querySelectorAll(".mp-marker").forEach((btn) => {
        const isSel = isMarkerSelected(btn.dataset.key, btn.dataset.part);
        btn.classList.toggle("is-mp-selected", isSel);
        btn.setAttribute("aria-pressed", String(isSel));
      });
      root.querySelectorAll(".slider-row[data-key]").forEach((row) => {
        const sel = mCnt === 0 && selectedParamKeys.has(row.dataset.key);
        row.classList.toggle("is-param-selected", sel);
        row.setAttribute("aria-selected", String(sel));
      });
    }
    const bar = document.getElementById("param-selection-bar");
    const cntEl = document.getElementById("param-sel-count");
    const dotsEl = document.getElementById("mp-sel-dots");
    const batchBox = document.getElementById("mp-batch-edit");
    const batchInp = document.getElementById("mp-batch-val");
    const btnOn = document.getElementById("btn-param-sel-graph-on");
    const btnOff = document.getElementById("btn-param-sel-graph-off");
    const btnAll = document.getElementById("btn-param-sel-all");

    if (mCnt > 0) {
      if (bar) bar.hidden = false;
      if (dotsEl) dotsEl.hidden = false;
      if (batchBox) batchBox.hidden = false;
      if (btnOn) btnOn.hidden = true;
      if (btnOff) btnOff.hidden = true;
      if (btnAll) btnAll.hidden = true;

      const uKeys = new Set();
      const uParts = [];
      const uPartSet = new Set();
      let sum = 0, vc = 0;
      const curState = paragon.active ? paragon.state : lastState;
      const prof = paragon.active ? paragon.profiles.current() : null;
      for (const mk of selectedMarkers) {
        const { key: pk, pid: ppid } = parseMarkerKey(mk);
        uKeys.add(pk);
        if (!uPartSet.has(ppid)) { uPartSet.add(ppid); uParts.push(ppid); }
        const v = Number(readSinglePartParam(curState, prof, ppid, pk));
        if (Number.isFinite(v)) { sum += v; vc++; }
      }
      if (cntEl) cntEl.textContent = `포인트 ${mCnt}개 선택 (${uKeys.size}속성 · ${uParts.length}부위)`;
      if (dotsEl) {
        dotsEl.replaceChildren();
        for (const ppid of uParts) {
          const d = document.createElement("span");
          d.className = "mp-sel-dot";
          d.style.setProperty("--mp-color", partColorFor(ppid));
          d.title = partLabelFor(ppid);
          dotsEl.appendChild(d);
        }
      }
      if (batchInp && document.activeElement !== batchInp) {
        batchInp.placeholder = vc > 0 ? `평균 ${(sum / vc).toFixed(2)}` : "일괄 값";
      }
      return;
    }

    if (dotsEl) { dotsEl.hidden = true; dotsEl.replaceChildren(); }
    if (batchBox) batchBox.hidden = true;
    if (btnOn) btnOn.hidden = false;
    if (btnOff) btnOff.hidden = false;
    if (btnAll) btnAll.hidden = false;
    const cnt = selectedParamKeys.size;
    if (bar) bar.hidden = cnt === 0;
    if (cntEl) cntEl.textContent = `${cnt}개 선택`;
    const hasGraphProp = Array.from(selectedParamKeys).some((k) => SPRING_PROP_KEYS.includes(k));
    if (btnOn) btnOn.disabled = !hasGraphProp;
    if (btnOff) btnOff.disabled = !hasGraphProp;
  }

  function setSelectedParams(keys) {
    selectedParamKeys.clear();
    for (const k of (Array.isArray(keys) ? keys : [])) {
      const ks = String(k);
      if (getControlEntry(ks)) selectedParamKeys.add(ks);
    }
    if (selectedParamKeys.size > 0) selectedMarkers.clear();
    lastParamAnchorKey = selectedParamKeys.size ? Array.from(selectedParamKeys).at(-1) : null;
    syncParamSelectionUI();
    return Array.from(selectedParamKeys);
  }

  function clearSelectedParams() {
    selectedParamKeys.clear();
    selectedMarkers.clear();
    lastParamAnchorKey = null;
    paramMultiDragBase = null;
    paramMarkerMultiBase = null;
    multiMarkerDragSnap = null;
    syncParamSelectionUI();
  }

  function initParamMultiSelect() {
    const root = document.getElementById("ez-sliders");
    if (!root) return;
    const marquee = document.createElement("div");
    marquee.id = "param-marquee-box";
    marquee.className = "param-marquee-box";
    marquee.hidden = true;
    document.body.appendChild(marquee);

    let dragState = null;

    root.addEventListener("click", (ev) => {
      if (performance.now() < suppressNextToggleClickUntil && ev.target.closest(".slider-toggle-btn")) {
        ev.preventDefault();
        ev.stopPropagation();
      }
    }, true);

    const clearPreview = () => {
      root.querySelectorAll(".slider-row.is-drag-preview").forEach((r) => r.classList.remove("is-drag-preview"));
      root.querySelectorAll(".mp-marker.is-mp-preview").forEach((m) => m.classList.remove("is-mp-preview"));
    };

    const onMove = (ev) => {
      if (!dragState) return;
      const dx = ev.clientX - dragState.startX;
      const dy = ev.clientY - dragState.startY;
      if (!dragState.isDragging && Math.hypot(dx, dy) < 5) return;
      if (!dragState.isDragging) {
        dragState.isDragging = true;
        document.body.classList.add("is-param-marquee");
      }
      const left = Math.min(dragState.startX, ev.clientX);
      const top = Math.min(dragState.startY, ev.clientY);
      const width = Math.max(8, Math.abs(dx));
      const height = Math.max(6, Math.abs(dy));
      marquee.hidden = false;
      marquee.style.left = `${Math.round(left)}px`;
      marquee.style.top = `${Math.round(top)}px`;
      marquee.style.width = `${Math.round(width)}px`;
      marquee.style.height = `${Math.round(height)}px`;

      clearPreview();
      const hitMarkers = new Set();
      root.querySelectorAll(".slider-row.is-multi .mp-marker").forEach((btn) => {
        const det = btn.closest("details");
        if (det && !det.open) return;
        const r = btn.getBoundingClientRect();
        if (r.width <= 0 || r.height <= 0) return;
        if (r.right >= left && r.left <= left + width && r.bottom >= top && r.top <= top + height) {
          hitMarkers.add(markerKey(btn.dataset.key, btn.dataset.part));
          btn.classList.add("is-mp-preview");
        }
      });

      const hitKeys = new Set();
      if (!dragState.fromTrack && hitMarkers.size === 0) {
        for (const row of getSelectableParamRows()) {
          const r = row.getBoundingClientRect();
          if (r.bottom >= top && r.top <= top + height) {
            hitKeys.add(row.dataset.key);
            row.classList.add("is-drag-preview");
          }
        }
      }
      dragState.previewMarkers = hitMarkers;
      dragState.previewKeys = hitKeys;
    };

    const onUp = (ev) => {
      if (!dragState) return;
      const ds = dragState;
      dragState = null;
      window.removeEventListener("pointermove", onMove);
      window.removeEventListener("pointerup", onUp);
      window.removeEventListener("pointercancel", onUp);
      clearPreview();
      marquee.hidden = true;
      document.body.classList.remove("is-param-marquee");

      if (ds.isDragging) {
        suppressNextToggleClickUntil = performance.now() + 120;
        const mHits = ds.previewMarkers || new Set();
        const rHits = ds.previewKeys || new Set();
        if (mHits.size > 0) {
          selectedParamKeys.clear();
          if (!ds.additive) selectedMarkers.clear();
          for (const mk of mHits) selectedMarkers.add(mk);
          syncParamSelectionUI();
          return;
        }
        if (ds.fromTrack) {
          if (!ds.additive) selectedMarkers.clear();
          syncParamSelectionUI();
          return;
        }
        selectedMarkers.clear();
        if (!ds.additive) selectedParamKeys.clear();
        for (const k of rHits) selectedParamKeys.add(k);
        if (rHits.size) lastParamAnchorKey = Array.from(rHits).at(-1);
        syncParamSelectionUI();
        return;
      }

      if (ds.fromTrack && ds.trackRangeEl && ds.key) {
        if (selectedMarkers.size > 0) {
          clearSelectedMarkers();
          return;
        }
        const ent = getControlEntry(ds.key);
        if (ent && ent.ctrl && ent.ctrl.inp && ent.ctrl.type !== "checkbox" && ent.ctrl.type !== "select") {
          const rect = ds.trackRangeEl.getBoundingClientRect();
          const frac = Math.max(0, Math.min(1, (ev.clientX - (rect.left + 4)) / Math.max(1, rect.width - 8)));
          const min = Number(ent.ctrl.min), max = Number(ent.ctrl.max), step = Number(ent.ctrl.step);
          let raw = min + frac * (max - min);
          if (step > 0 && Number.isFinite(step)) raw = min + Math.round((raw - min) / step) * step;
          const nextV = clampRoundForKey(ds.key, raw, ent.ctrl);
          captureDragBase(ds.key, ent.ctrl);
          ent.ctrl.inp.value = String(nextV);
          handleNumericEdit(ds.key, nextV, "drag", ent.ctrl, ent.isGlobalOnly);
          multiDragBase = null;
        }
        return;
      }

      if (ds.rowEl && ds.key && !ds.fromToggleBtn) {
        selectedMarkers.clear();
        if (ds.shift && lastParamAnchorKey) {
          const rows = getSelectableParamRows();
          const iA = rows.findIndex((r) => r.dataset.key === lastParamAnchorKey);
          const iB = rows.findIndex((r) => r.dataset.key === ds.key);
          if (iA >= 0 && iB >= 0) {
            const lo = Math.min(iA, iB), hi = Math.max(iA, iB);
            for (let i = lo; i <= hi; i++) selectedParamKeys.add(rows[i].dataset.key);
            lastParamAnchorKey = ds.key;
            syncParamSelectionUI();
            return;
          }
        }
        if (selectedParamKeys.has(ds.key)) selectedParamKeys.delete(ds.key);
        else selectedParamKeys.add(ds.key);
        lastParamAnchorKey = ds.key;
        syncParamSelectionUI();
      }
    };

    root.addEventListener("pointerdown", (ev) => {
      if (ev.button !== 0 && ev.pointerType === "mouse") return;
      if (!ev.isTrusted && ev.clientX === 0 && ev.clientY === 0 && ev.target.matches('input[type="range"]')) return;
      if (ev.target.closest('.mp-marker, select, .val-wrap, .prop-graph-toggle, .prop-graph-inline, .spring-toggle, .advanced-group-summary, input[type="checkbox"]')) return;

      const rowEl = ev.target.closest(".slider-row[data-key]");
      let fromTrack = false;
      let trackRangeEl = null;
      if (ev.target.matches('.slider-track-wrap input[type="range"]')) {
        const inp = ev.target;
        const rect = inp.getBoundingClientRect();
        const min = Number(inp.min), max = Number(inp.max), val = Number(inp.value);
        const frac = (max - min) > 1e-9 && Number.isFinite(val) ? Math.max(0, Math.min(1, (val - min) / (max - min))) : 0.5;
        const thumbX = rect.left + 4 + Math.max(0, rect.width - 8) * frac;
        if (Math.abs(ev.clientX - thumbX) <= 11) {
          return;
        }
        ev.preventDefault();
        fromTrack = true;
        trackRangeEl = inp;
      } else if (ev.target.closest(".slider-track-wrap")) {
        ev.preventDefault();
        fromTrack = true;
        trackRangeEl = ev.target.closest(".slider-track-wrap")?.querySelector('input[type="range"]') || null;
      }

      dragState = {
        startX: ev.clientX,
        startY: ev.clientY,
        rowEl,
        key: rowEl?.dataset?.key || "",
        fromTrack,
        trackRangeEl,
        additive: ev.ctrlKey || ev.metaKey || ev.shiftKey,
        shift: ev.shiftKey,
        fromToggleBtn: Boolean(ev.target.closest(".slider-toggle-btn")),
        isDragging: false,
        previewMarkers: null,
        previewKeys: null,
      };
      window.addEventListener("pointermove", onMove);
      window.addEventListener("pointerup", onUp);
      window.addEventListener("pointercancel", onUp);
    });

    const batchInp = document.getElementById("mp-batch-val");
    const commitBatch = () => {
      if (!batchInp) return;
      if (applyBatchValueToSelectedMarkers(batchInp.value)) {
        batchInp.value = "";
        batchInp.blur();
      }
    };
    batchInp?.addEventListener("keydown", (ev) => {
      if (ev.key === "Enter") { ev.preventDefault(); commitBatch(); }
      else if (ev.key === "Escape") { ev.preventDefault(); batchInp.value = ""; batchInp.blur(); }
    });
    document.getElementById("btn-mp-batch-apply")?.addEventListener("click", commitBatch);

    document.getElementById("btn-param-sel-graph-on")?.addEventListener("click", () => {
      let changed = false;
      for (const pk of selectedParamKeys) {
        if (!SPRING_PROP_KEYS.includes(pk)) continue;
        const lastId = lastLinkedGraphId[pk];
        const targetId = (lastId === "base" || customGraphs.some((g) => g.id === lastId)) ? lastId : "base";
        propCurveAssign[pk] = targetId;
        lastLinkedGraphId[pk] = targetId;
        syncPropCurveRowUI(pk);
        changed = true;
      }
      if (changed) pushPropCurves(true);
    });
    document.getElementById("btn-param-sel-graph-off")?.addEventListener("click", () => {
      let changed = false;
      for (const pk of selectedParamKeys) {
        if (!SPRING_PROP_KEYS.includes(pk)) continue;
        propCurveAssign[pk] = "const";
        syncPropCurveRowUI(pk);
        changed = true;
      }
      if (changed) pushPropCurves(true);
    });
    document.getElementById("btn-param-sel-all")?.addEventListener("click", () => {
      selectedMarkers.clear();
      selectedParamKeys.clear();
      root.querySelectorAll(".spring-group:not(.hidden-group) .slider-row[data-key]:not(.hidden-row)").forEach((row) => {
        selectedParamKeys.add(row.dataset.key);
      });
      lastParamAnchorKey = selectedParamKeys.size ? Array.from(selectedParamKeys).at(-1) : null;
      syncParamSelectionUI();
    });
    document.getElementById("btn-param-sel-clear")?.addEventListener("click", clearSelectedParams);
    document.addEventListener("keydown", (ev) => {
      if (ev.key === "Escape" && (selectedParamKeys.size > 0 || selectedMarkers.size > 0)) {
        const iconModal = document.getElementById("icon-catalog-modal");
        if (iconModal && !iconModal.hidden) return;
        const tag = document.activeElement?.tagName || "";
        if (tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT") return;
        clearSelectedParams();
      }
    });
  }
  initParamMultiSelect();

  function refreshAppliedSpringIcons() {
    const SI = window.SpringIcons;
    if (!SI) return;
    document.querySelectorAll("#ez-sliders [data-param-icon]").forEach((el) => {
      const key = el.dataset.paramIcon;
      if (!key || !SI.BY_KEY[key]) return;
      el.innerHTML = SI.getActiveSvg(key);
      el.dataset.iconCandidate = String(SI.getSelectedIndex(key));
    });
  }

  async function copyTextToClipboard(text) {
    window.__lastCopiedIconPayload = String(text ?? "");
    try {
      if (navigator.clipboard && typeof navigator.clipboard.writeText === "function") {
        await navigator.clipboard.writeText(window.__lastCopiedIconPayload);
        return true;
      }
    } catch {}
    try {
      const ta = document.createElement("textarea");
      ta.value = window.__lastCopiedIconPayload;
      ta.setAttribute("readonly", "");
      ta.style.position = "fixed";
      ta.style.left = "-9999px";
      ta.style.top = "-9999px";
      document.body.appendChild(ta);
      ta.select();
      const ok = document.execCommand("copy");
      ta.remove();
      return Boolean(ok);
    } catch {
      return false;
    }
  }

  let iconCatalogApi = null;
  function initIconCatalog() {
    const SI = window.SpringIcons;
    const modalEl = document.getElementById("icon-catalog-modal");
    const openBtn = document.getElementById("btn-open-icon-catalog");
    if (!SI || !modalEl || !openBtn) return null;

    const closeBtn = document.getElementById("btn-icon-close");
    const groupsEl = document.getElementById("icon-cat-groups");
    const searchEl = document.getElementById("icon-cat-search");
    const listEl = document.getElementById("icon-cat-list");
    const statsEl = document.getElementById("icon-modal-stats");
    const batchEl = document.getElementById("icon-cat-batch-styles");
    const copyJsonBtn = document.getElementById("btn-icon-copy-json");
    const copyBundleBtn = document.getElementById("btn-icon-copy-bundle");
    const pasteToggleBtn = document.getElementById("btn-icon-paste-toggle");
    const pastePanel = document.getElementById("icon-paste-panel");
    const pasteTargetEl = document.getElementById("icon-paste-target");
    const pasteInputEl = document.getElementById("icon-paste-input");
    const pasteStatusEl = document.getElementById("icon-paste-status");
    const pasteFillBtn = document.getElementById("btn-icon-paste-fill-last");
    const pasteApplyBtn = document.getElementById("btn-icon-paste-apply");
    const pasteCancelBtn = document.getElementById("btn-icon-paste-cancel");
    const resetBtn = document.getElementById("btn-icon-reset");
    const toastEl = document.getElementById("icon-modal-toast");

    let activeGroupFilter = "all";
    let searchQuery = "";
    let toastTimer = null;

    const showToast = (msg, isError = false) => {
      if (!toastEl) return;
      toastEl.textContent = msg;
      toastEl.classList.toggle("is-error", Boolean(isError));
      toastEl.hidden = false;
      clearTimeout(toastTimer);
      toastTimer = setTimeout(() => { toastEl.hidden = true; }, 2200);
    };

    const flashCopyBtn = (btn, doneText = "복사됨 ✓") => {
      if (!btn) return;
      const orig = btn.dataset.origLabel || btn.textContent;
      btn.dataset.origLabel = orig;
      btn.textContent = doneText;
      btn.classList.add("is-copied");
      clearTimeout(btn._copyTimer);
      btn._copyTimer = setTimeout(() => {
        btn.textContent = orig;
        btn.classList.remove("is-copied");
      }, 1100);
    };

    const populatePasteTargets = () => {
      if (!pasteTargetEl) return;
      pasteTargetEl.innerHTML = "";
      const autoOpt = document.createElement("option");
      autoOpt.value = "__auto__";
      autoOpt.textContent = "자동 감지 (JSON / SVG 묶음)";
      pasteTargetEl.appendChild(autoOpt);
      for (const entry of SI.CATALOG) {
        const opt = document.createElement("option");
        opt.value = entry.key;
        opt.textContent = `${entry.label} (${entry.key})`;
        pasteTargetEl.appendChild(opt);
      }
    };

    const renderGroupTabs = () => {
      if (!groupsEl) return;
      groupsEl.innerHTML = "";
      const allBtn = document.createElement("button");
      allBtn.type = "button";
      allBtn.dataset.iconGroup = "all";
      allBtn.classList.toggle("active", activeGroupFilter === "all");
      allBtn.setAttribute("role", "tab");
      allBtn.setAttribute("aria-selected", String(activeGroupFilter === "all"));
      allBtn.textContent = `전체 ${SI.CATALOG.length}`;
      allBtn.addEventListener("click", () => {
        activeGroupFilter = "all";
        renderGroupTabs();
        renderCatalog();
      });
      groupsEl.appendChild(allBtn);

      for (const grp of SI.GROUPS) {
        const btn = document.createElement("button");
        btn.type = "button";
        btn.dataset.iconGroup = grp.id;
        btn.classList.toggle("active", activeGroupFilter === grp.id);
        btn.setAttribute("role", "tab");
        btn.setAttribute("aria-selected", String(activeGroupFilter === grp.id));
        const dot = document.createElement("span");
        dot.className = "icon-grp-dot";
        dot.style.background = grp.color;
        btn.append(dot, document.createTextNode(`${grp.short} ${grp.count}`));
        btn.addEventListener("click", () => {
          activeGroupFilter = grp.id;
          renderGroupTabs();
          renderCatalog();
        });
        groupsEl.appendChild(btn);
      }
    };

    const openPasteFor = (targetKey = "__auto__") => {
      if (!pastePanel) return;
      pastePanel.hidden = false;
      if (pasteTargetEl) pasteTargetEl.value = targetKey || "__auto__";
      if (pasteStatusEl) { pasteStatusEl.textContent = ""; pasteStatusEl.classList.remove("is-err"); }
      pasteInputEl?.focus();
    };

    const renderCatalog = () => {
      if (!listEl) return;
      const q = searchQuery.trim().toLowerCase();
      const filtered = SI.CATALOG.filter((entry) => {
        if (activeGroupFilter !== "all" && entry.groupId !== activeGroupFilter) return false;
        if (!q) return true;
        const tip = (PROPERTY_TOOLTIPS[entry.key] || "").toLowerCase();
        return (
          entry.key.toLowerCase().includes(q) ||
          entry.label.toLowerCase().includes(q) ||
          entry.groupLabel.toLowerCase().includes(q) ||
          tip.includes(q)
        );
      });

      if (statsEl) {
        const totalCands = filtered.length * 5;
        statsEl.textContent = q || activeGroupFilter !== "all"
          ? `${filtered.length}/${SI.CATALOG.length}종 × 5 = ${totalCands}`
          : `${SI.CATALOG.length}종 × 5후보 = ${SI.CATALOG.length * 5}`;
      }

      listEl.innerHTML = "";
      if (filtered.length === 0) {
        const empty = document.createElement("div");
        empty.className = "icon-cat-empty";
        empty.textContent = "조건에 일치하는 스프링 파라미터가 없습니다.";
        listEl.appendChild(empty);
        return;
      }

      const byGrp = new Map();
      for (const entry of filtered) {
        if (!byGrp.has(entry.groupId)) byGrp.set(entry.groupId, { entry, rows: [] });
        byGrp.get(entry.groupId).rows.push(entry);
      }

      const st = SI.getState();
      for (const { entry: firstEntry, rows } of byGrp.values()) {
        const sec = document.createElement("section");
        sec.className = "icon-cat-section";
        sec.dataset.iconGroupSection = firstEntry.groupId;
        sec.style.setProperty("--grp-color", firstEntry.groupColor);

        const secHdr = document.createElement("div");
        secHdr.className = "icon-cat-section-hdr";
        const secDot = document.createElement("span");
        secDot.className = "icon-grp-dot";
        secDot.style.background = firstEntry.groupColor;
        const secTitle = document.createElement("span");
        secTitle.textContent = firstEntry.groupLabel;
        const secCnt = document.createElement("span");
        secCnt.className = "icon-cat-section-cnt mono";
        secCnt.textContent = `${rows.length}종`;
        secHdr.append(secDot, secTitle, secCnt);
        sec.appendChild(secHdr);

        for (const entry of rows) {
          const selIdx = SI.getSelectedIndex(entry.key);
          const activeSvg = SI.getActiveSvg(entry.key);
          const isCustom = Boolean(st.custom[entry.key]);

          const row = document.createElement("div");
          row.className = "icon-cat-row";
          row.dataset.paramKey = entry.key;
          row.style.setProperty("--grp-color", entry.groupColor);

          // Left metadata & live preview column
          const meta = document.createElement("div");
          meta.className = "icon-cat-meta";

          const metaTop = document.createElement("div");
          metaTop.className = "icon-cat-meta-top";

          const activePrev = document.createElement("div");
          activePrev.className = "icon-cat-active-preview";
          activePrev.title = `현재 적용 아이콘 (${isCustom ? "커스텀" : "후보 #" + selIdx})`;
          const bigPrev = document.createElement("span");
          bigPrev.className = "icon-cat-active-lg";
          bigPrev.innerHTML = activeSvg;
          const smPrev = document.createElement("span");
          smPrev.className = "icon-cat-active-sm";
          smPrev.innerHTML = activeSvg;
          const actBadge = document.createElement("span");
          actBadge.className = "icon-cat-active-badge mono";
          actBadge.textContent = isCustom ? "커스텀" : `#${selIdx}`;
          activePrev.append(bigPrev, smPrev, actBadge);

          const titles = document.createElement("div");
          titles.className = "icon-cat-titles";
          const lblEl = document.createElement("div");
          lblEl.className = "icon-cat-lbl";
          lblEl.textContent = entry.label;
          const keyEl = document.createElement("div");
          keyEl.className = "icon-cat-key mono";
          keyEl.textContent = entry.key;
          titles.append(lblEl, keyEl);

          metaTop.append(activePrev, titles);

          const descEl = document.createElement("div");
          descEl.className = "icon-cat-desc";
          descEl.textContent = PROPERTY_TOOLTIPS[entry.key] || "";

          const metaBtns = document.createElement("div");
          metaBtns.className = "icon-cat-meta-actions";
          const copyActiveBtn = document.createElement("button");
          copyActiveBtn.type = "button";
          copyActiveBtn.className = "btn small-btn icon-meta-btn";
          copyActiveBtn.textContent = "적용 SVG 복사";
          copyActiveBtn.addEventListener("click", async () => {
            await copyTextToClipboard(SI.getActiveSvg(entry.key));
            flashCopyBtn(copyActiveBtn);
            showToast(`${entry.label} 적용 아이콘 SVG 복사됨`);
          });
          const pasteOneBtn = document.createElement("button");
          pasteOneBtn.type = "button";
          pasteOneBtn.className = "btn small-btn icon-meta-btn";
          pasteOneBtn.textContent = "SVG 붙여넣기";
          pasteOneBtn.addEventListener("click", () => {
            openPasteFor(entry.key);
            modalEl.scrollTop = 0;
          });
          metaBtns.append(copyActiveBtn, pasteOneBtn);

          meta.append(metaTop, descEl, metaBtns);

          // Right 5-candidate grid
          const grid = document.createElement("div");
          grid.className = "icon-cat-candidates";

          for (const c of entry.candidates) {
            const card = document.createElement("div");
            card.className = "icon-cand-card" + (selIdx === c.index ? " is-selected" : "");
            card.dataset.paramKey = entry.key;
            card.dataset.candidate = String(c.index);

            const pickBtn = document.createElement("button");
            pickBtn.type = "button";
            pickBtn.className = "icon-cand-pick";
            pickBtn.setAttribute("aria-pressed", String(selIdx === c.index));
            pickBtn.title = `${entry.label} ← 후보 #${c.index} (${c.style}: ${c.name}) 즉시 적용`;

            const cTop = document.createElement("div");
            cTop.className = "icon-cand-top";
            const cIdx = document.createElement("span");
            cIdx.className = "icon-cand-idx mono";
            cIdx.textContent = `#${c.index}`;
            const cStyle = document.createElement("span");
            cStyle.className = "icon-cand-style";
            cStyle.textContent = c.style;
            const cChk = document.createElement("span");
            cChk.className = "icon-cand-active-pill";
            cChk.textContent = "적용중";
            cTop.append(cIdx, cStyle, cChk);

            const cStage = document.createElement("div");
            cStage.className = "icon-cand-stage";
            const cSvg = document.createElement("span");
            cSvg.className = "icon-cand-svg";
            cSvg.innerHTML = c.svg;
            const cMini = document.createElement("span");
            cMini.className = "icon-cand-mini";
            cMini.title = "실제 UI 크기 (15px)";
            cMini.innerHTML = c.svg;
            cStage.append(cSvg, cMini);

            const cName = document.createElement("div");
            cName.className = "icon-cand-name";
            cName.textContent = c.name;

            pickBtn.append(cTop, cStage, cName);
            pickBtn.addEventListener("click", () => {
              SI.setSelected(entry.key, c.index);
              refreshAppliedSpringIcons();
              renderCatalog();
              showToast(`${entry.label} → 후보 #${c.index} (${c.style}) 적용됨`);
            });

            const copyBtn = document.createElement("button");
            copyBtn.type = "button";
            copyBtn.className = "icon-cand-copy";
            copyBtn.dataset.copyKey = entry.key;
            copyBtn.dataset.copyCandidate = String(c.index);
            copyBtn.textContent = "SVG 복사";
            copyBtn.addEventListener("click", async (ev) => {
              ev.stopPropagation();
              await copyTextToClipboard(c.svg);
              flashCopyBtn(copyBtn);
              showToast(`${entry.label} #${c.index} (${c.style}) SVG 복사됨`);
            });

            card.append(pickBtn, copyBtn);
            grid.appendChild(card);
          }

          row.append(meta, grid);
          sec.appendChild(row);
        }

        listEl.appendChild(sec);
      }
    };

    const openModal = () => {
      modalEl.hidden = false;
      document.body.classList.add("is-icon-modal-open");
      renderGroupTabs();
      renderCatalog();
      setTimeout(() => searchEl?.focus(), 20);
    };

    const closeModal = () => {
      modalEl.hidden = true;
      document.body.classList.remove("is-icon-modal-open");
      openBtn?.focus();
    };

    populatePasteTargets();
    renderGroupTabs();

    openBtn.addEventListener("click", openModal);
    closeBtn?.addEventListener("click", closeModal);
    modalEl.addEventListener("click", (ev) => {
      if (ev.target === modalEl) closeModal();
    });
    document.addEventListener("keydown", (ev) => {
      if (ev.key === "Escape" && !modalEl.hidden) {
        ev.preventDefault();
        ev.stopPropagation();
        closeModal();
      }
    }, true);

    searchEl?.addEventListener("input", () => {
      searchQuery = searchEl.value;
      renderCatalog();
    });

    batchEl?.querySelectorAll("button[data-batch-style]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const idx = Number(btn.dataset.batchStyle);
        if (!(idx >= 1 && idx <= 5)) return;
        SI.applyStyleToAll(idx);
        refreshAppliedSpringIcons();
        renderCatalog();
        const styleLbl = SI.CANDIDATE_STYLES[idx - 1]?.label || "";
        showToast(`전체 ${SI.CATALOG.length}종에 후보 #${idx} (${styleLbl}) 일괄 적용됨`);
      });
    });

    copyJsonBtn?.addEventListener("click", async () => {
      await copyTextToClipboard(SI.exportSelectionJson());
      flashCopyBtn(copyJsonBtn);
      showToast(`선택된 ${SI.CATALOG.length}종 아이콘 매핑 JSON 복사됨`);
    });

    copyBundleBtn?.addEventListener("click", async () => {
      await copyTextToClipboard(SI.exportSelectedSvgBundle());
      flashCopyBtn(copyBundleBtn);
      showToast(`선택된 ${SI.CATALOG.length}종 SVG 묶음 복사됨`);
    });

    pasteToggleBtn?.addEventListener("click", () => {
      if (!pastePanel) return;
      if (pastePanel.hidden) openPasteFor("__auto__");
      else pastePanel.hidden = true;
    });

    pasteCancelBtn?.addEventListener("click", () => {
      if (pastePanel) pastePanel.hidden = true;
    });

    pasteFillBtn?.addEventListener("click", () => {
      if (!pasteInputEl) return;
      pasteInputEl.value = window.__lastCopiedIconPayload || "";
      pasteInputEl.focus();
      if (pasteStatusEl) {
        pasteStatusEl.classList.remove("is-err");
        pasteStatusEl.textContent = pasteInputEl.value ? "방금 복사한 내용을 불러왔습니다." : "복사된 항목이 없습니다.";
      }
    });

    pasteApplyBtn?.addEventListener("click", () => {
      const targetVal = pasteTargetEl?.value || "__auto__";
      const res = SI.importPayload(pasteInputEl?.value || "", targetVal === "__auto__" ? null : targetVal);
      if (!res.ok) {
        if (pasteStatusEl) {
          pasteStatusEl.textContent = res.error || "적용 실패";
          pasteStatusEl.classList.add("is-err");
        }
        showToast(res.error || "적용 실패", true);
        return;
      }
      refreshAppliedSpringIcons();
      renderCatalog();
      const okMsg = res.mode === "svg-single"
        ? `${SI.BY_KEY[res.targetKey]?.label || res.targetKey}에 ${res.matchedIndex ? "후보 #" + res.matchedIndex : "커스텀 SVG"} 적용됨`
        : `${res.appliedCount}개 아이콘 항목 적용 완료 (${res.mode})`;
      if (pasteStatusEl) {
        pasteStatusEl.classList.remove("is-err");
        pasteStatusEl.textContent = okMsg;
      }
      showToast(okMsg);
    });

    resetBtn?.addEventListener("click", () => {
      SI.resetAll();
      refreshAppliedSpringIcons();
      renderCatalog();
      showToast("모든 스프링 파라미터 아이콘이 후보 #1로 복원됨");
    });

    const api = {
      open: openModal,
      close: closeModal,
      select: (key, idx) => {
        const svg = SI.setSelected(key, idx);
        refreshAppliedSpringIcons();
        if (!modalEl.hidden) renderCatalog();
        return svg;
      },
      refresh: () => {
        refreshAppliedSpringIcons();
        if (!modalEl.hidden) renderCatalog();
      },
      getState: () => SI.getState(),
    };

    if (new URLSearchParams(location.search).get("icons") === "1") {
      setTimeout(openModal, 120);
    }

    return api;
  }
  iconCatalogApi = initIconCatalog();
  refreshAppliedSpringIcons();

  bindDragBaseEvents(ezInputs);
  bindDragBaseEvents(buildControls);
  bindDragBaseEvents(advControls);
  bindDragBaseEvents(hairPhysInputs);

  function syncSlidersFromState(s, paragonProfile = null) {
    if (s) {
      const targets = getTargetParts();
      for (const [k, obj] of Object.entries(ezInputs)) {
        if (activeMarkerDragKeys.has(k) || (activeMarkerDrag && activeMarkerDrag.key === k)) continue;
        const isGlobalOnly = k === "radius_scale" || (!paragon.active && (k === "face_clearance_mm" || k === "iterations" || k === "substeps"));
        const agg = isGlobalOnly
          ? { value: paragon.active ? (paragonProfile?.params?.[k] ?? s?.tuning?.[k]) : s?.ez_params?.[k], mixed: false, valuesByPart: {} }
          : aggregatePartsParam(s, paragonProfile, k, "number");
        if (document.activeElement !== obj.inp && document.activeElement !== obj.val && !obj.inp.matches(":active") && agg.value !== undefined && Number.isFinite(Number(agg.value))) {
          obj.inp.value = String(agg.value);
          obj.setVal(agg.value);
        }
        if (isGlobalOnly) {
          obj.setPartMarkers?.([]);
          obj.row.classList.toggle("is-mixed", false);
          obj.val.title = "";
        } else {
          const markers = (targets.length > 1 && agg.value !== undefined && Number.isFinite(Number(agg.value)))
            ? buildMarkersFromMap(k, targets, agg.valuesByPart, agg.value)
            : [];
          obj.setPartMarkers?.(markers, makeMarkerHandlers(k, obj));
          obj.row.classList.toggle("is-mixed", Boolean(agg.mixed));
          obj.val.title = markers.length > 1 ? formatMixedTooltip(k, agg, obj.dec) : "";
        }
      }
      for (const [k, obj] of Object.entries(hairPhysInputs)) {
        if (activeMarkerDragKeys.has(k) || (activeMarkerDrag && activeMarkerDrag.key === k)) continue;
        const isGlobalOnly = k === "face_clearance_mm";
        const agg = isGlobalOnly
          ? { value: s?.ez_params?.[k], mixed: false, valuesByPart: {} }
          : aggregatePartsParam(s, paragonProfile, k, "number");
        if (document.activeElement !== obj.inp && document.activeElement !== obj.val && !obj.inp.matches(":active") && agg.value !== undefined && Number.isFinite(Number(agg.value))) {
          obj.inp.value = String(agg.value);
          obj.setVal(agg.value);
        }
        if (isGlobalOnly) {
          obj.setPartMarkers?.([]);
          obj.row.classList.toggle("is-mixed", false);
          obj.val.title = "";
        } else {
          const markers = (targets.length > 1 && agg.value !== undefined && Number.isFinite(Number(agg.value)))
            ? buildMarkersFromMap(k, targets, agg.valuesByPart, agg.value)
            : [];
          obj.setPartMarkers?.(markers, makeMarkerHandlers(k, obj));
          obj.row.classList.toggle("is-mixed", Boolean(agg.mixed));
          obj.val.title = markers.length > 1 ? formatMixedTooltip(k, agg, obj.dec) : "";
        }
      }
      for (const fk of SPRING_TOGGLE_KEYS) {
        const tg = springToggles[fk];
        if (!tg || document.activeElement === tg.btn) continue;
        const agg = aggregatePartsParam(s, paragonProfile, fk, "bool");
        tg.btn.setAttribute("aria-pressed", String(agg.value));
        tg.btn.classList.toggle("is-mixed", agg.mixed);
        tg.btn.textContent = agg.mixed ? "혼합" : (agg.value ? "ON" : "OFF");
        tg.groupEl.classList.toggle("is-off", !agg.value && !agg.mixed);
      }
      for (const [bk, ctrl] of Object.entries(springBoolControls || {})) {
        if (document.activeElement === ctrl.inp) continue;
        const agg = aggregatePartsParam(s, paragonProfile, bk, "bool");
        ctrl.inp.checked = agg.value;
        ctrl.inp.indeterminate = agg.mixed;
        ctrl.val.textContent = agg.mixed ? "혼합" : (agg.value ? "ON" : "OFF");
        ctrl.row.classList.toggle("is-mixed", agg.mixed);
      }
      for (const [nk, obj] of Object.entries(normalToggles)) {
        if (document.activeElement === obj.btn) continue;
        const agg = aggregatePartsParam(s, paragonProfile, nk, "bool");
        obj.btn.setAttribute("aria-pressed", String(agg.value));
        obj.row.classList.toggle("is-off", !agg.value && !agg.mixed);
        obj.row.classList.toggle("is-mixed", agg.mixed);
      }
      for (const specMap of [buildControls, advControls]) {
        for (const [ak, ctrl] of Object.entries(specMap || {})) {
          if (document.activeElement === ctrl.inp || document.activeElement === ctrl.val) continue;
          if (ctrl.type === "checkbox") {
            const agg = aggregatePartsParam(s, paragonProfile, ak, "bool");
            ctrl.inp.checked = agg.value;
            ctrl.inp.indeterminate = agg.mixed;
            ctrl.val.textContent = agg.mixed ? "혼합" : (agg.value ? "ON" : "OFF");
            ctrl.row.classList.toggle("is-mixed", agg.mixed);
          } else if (ctrl.type === "select") {
            const agg = aggregatePartsParam(s, paragonProfile, ak, "select");
            const iv = String(agg.value);
            ctrl.inp.value = iv;
            ctrl.val.textContent = agg.mixed ? "혼합" : iv;
            ctrl.row.classList.toggle("is-mixed", agg.mixed);
          } else if (!ctrl.inp.matches(":active")) {
            if (activeMarkerDragKeys.has(ak) || (activeMarkerDrag && activeMarkerDrag.key === ak)) continue;
            const agg = aggregatePartsParam(s, paragonProfile, ak, "number");
            if (agg.value !== undefined && Number.isFinite(Number(agg.value))) {
              ctrl.inp.value = String(agg.value);
              ctrl.setVal(agg.value);
            }
            const markers = (targets.length > 1 && agg.value !== undefined && Number.isFinite(Number(agg.value)))
              ? buildMarkersFromMap(ak, targets, agg.valuesByPart, agg.value)
              : [];
            ctrl.setPartMarkers?.(markers, makeMarkerHandlers(ak, ctrl));
            ctrl.row.classList.toggle("is-mixed", Boolean(agg.mixed));
            ctrl.val.title = markers.length > 1 ? formatMixedTooltip(ak, agg, ctrl.dec) : "";
          }
        }
      }
    }
    if (!paragon.active && s?.hair_params) {
      for (const [k, obj] of Object.entries(hairInputs)) {
        if (document.activeElement !== obj.inp && document.activeElement !== obj.val && s.hair_params[k] !== undefined) {
          obj.inp.value = String(s.hair_params[k]);
          obj.setVal(s.hair_params[k]);
        }
      }
    }
  }

  // Named Motion Regulation Graphs + Per-Property Curve Dropdowns (0..5 custom cards)
  const MAX_CUSTOM_GRAPHS = 5;
  let baseGraphName = "움직임 조절 그래프";
  let customGraphs = [];
  let nextGraphSeq = 1;
  let propCurveAssign = Object.fromEntries(SPRING_PROP_KEYS.map((k) => [k, "const"]));
  let lastLinkedGraphId = {};
  let dragCustomHandle = null; // { id, handle }
  let lastPropCurveSendMs = 0;

  function motionGraphToSpringCurve(cv) {
    const mx = Math.max(0.08, Math.min(0.92, Number(cv?.mid_x ?? 0.5)));
    return {
      root_y: Number(evalAlphaCurve(0.0, cv).toFixed(3)),
      mid_x: Number(mx.toFixed(3)),
      mid_y: Number(evalAlphaCurve(mx, cv).toFixed(3)),
      tip_y: Number(evalAlphaCurve(1.0, cv).toFixed(3)),
    };
  }

  function getMotionGraphCurveById(gid) {
    if (gid === "base") return getActiveCurve();
    const found = customGraphs.find((g) => g.id === gid);
    return found ? found.curve : null;
  }

  function updateAddGraphButton() {
    const btn = document.getElementById("btn-add-motion-graph");
    if (!btn) return;
    btn.textContent = `+ 그래프 추가 (${customGraphs.length}/${MAX_CUSTOM_GRAPHS})`;
    btn.disabled = customGraphs.length >= MAX_CUSTOM_GRAPHS;
  }

  function handleSpecsForCount(n) {
    if (n === 4) return [["F", "#ff5f6d"], ["1", "#ffa85b"], ["2", "#ffda47"], ["L", "#56efda"]];
    if (n === 5) return [["F", "#ff5f6d"], ["1", "#ffa85b"], ["2", "#ffda47"], ["3", "#a3e635"], ["L", "#56efda"]];
    return [["F", "#ff5f6d"], ["M", "#ffda47"], ["L", "#56efda"]];
  }

  function formatCurveReadout(cv) {
    const safe = sanitizeCurve(cv);
    const meta = curveRangeMeta(safe);
    const pts = safe.points;
    const specs = handleSpecsForCount(pts.length);
    const parts = pts.map((p, i) => `${specs[i][0]}(${Math.round(p.x * 100)}%,${formatCurveY(p.y, safe, true)})`);
    return `[${meta.label}] ${pts.length}pt · ${parts.join(" · ")}`;
  }

  function syncGraphControlButtons(rangeSegEl, ptsSegEl, hintEl, cv) {
    const safe = sanitizeCurve(cv);
    const meta = curveRangeMeta(safe);
    const nPts = safe.points.length;
    if (rangeSegEl) {
      rangeSegEl.querySelectorAll("button[data-range]").forEach((b) => {
        const active = b.dataset.range === meta.id;
        b.classList.toggle("active", active);
        b.setAttribute("aria-pressed", String(active));
      });
    }
    if (ptsSegEl) {
      ptsSegEl.querySelectorAll("button[data-pts]").forEach((b) => {
        const active = Number(b.dataset.pts) === nPts;
        b.classList.toggle("active", active);
        b.setAttribute("aria-pressed", String(active));
      });
    }
    if (hintEl) {
      const specs = handleSpecsForCount(nPts);
      const htmlPts = specs.map(([lbl, col]) => `<b style="color:${col}">${lbl}</b>`).join(" · ");
      hintEl.innerHTML = `드래그(${nPts}pt): ${htmlPts}`;
    }
  }

  function mergeIncomingAlphaCurve(pk, incoming, fallbackBase) {
    const existing = alphaCurves[pk];
    if (existing && incoming && !Array.isArray(incoming.points)) {
      if (performance.now() < (curveLocalGraceUntil[pk] || 0)) return existing;
      const keys = ["fixed_end", "free_start", "mid_x", "mid_y", "free_floor"];
      const sameLegacy = keys.every((k) => Math.abs(Number(incoming[k] ?? existing[k]) - Number(existing[k])) < 0.006);
      if (sameLegacy) return existing;
      return sanitizeCurve({ ...incoming, y_min: existing.y_min, y_max: existing.y_max }, existing);
    }
    return sanitizeCurve(incoming, existing || fallbackBase);
  }

  function drawMiniCurveOnCanvas(canvas, cv) {
    if (!canvas || !cv) return;
    const safe = sanitizeCurve(cv);
    const meta = curveRangeMeta(safe);
    const ctx = canvas.getContext("2d");
    const w = canvas.width, h = canvas.height;
    const pad = { l: 4, r: 4, t: 3, b: 3 };
    const pw = w - pad.l - pad.r;
    const ph = h - pad.t - pad.b;
    const toXY = (t, y) => [pad.l + t * pw, pad.t + (1.0 - y) * ph];
    ctx.clearRect(0, 0, w, h);
    ctx.fillStyle = "#0a1320";
    ctx.fillRect(0, 0, w, h);

    const [fx] = toXY(safe.fixed_end, 1);
    const [lx] = toXY(safe.free_start, safe.free_floor);
    ctx.fillStyle = "rgba(255, 92, 108, 0.16)";
    ctx.fillRect(pad.l, pad.t, Math.max(0, fx - pad.l), ph);
    const tg = ctx.createLinearGradient(fx, 0, lx, 0);
    tg.addColorStop(0, "rgba(255, 168, 91, 0.15)");
    tg.addColorStop(1, "rgba(86, 239, 218, 0.13)");
    ctx.fillStyle = tg;
    ctx.fillRect(fx, pad.t, Math.max(0, lx - fx), ph);
    ctx.fillStyle = "rgba(86, 239, 218, 0.14)";
    ctx.fillRect(lx, pad.t, Math.max(0, pad.l + pw - lx), ph);

    ctx.strokeStyle = "#1d3149";
    ctx.lineWidth = 1;
    if (meta.min < 0 && meta.max > 0) {
      const u0 = -meta.min / (meta.max - meta.min);
      const [, y0] = toXY(0, u0);
      ctx.save();
      ctx.setLineDash([3, 2]);
      ctx.strokeStyle = "rgba(255, 218, 71, 0.55)";
      ctx.beginPath(); ctx.moveTo(pad.l, y0); ctx.lineTo(pad.l + pw, y0); ctx.stroke();
      ctx.restore();
    } else {
      const midY = pad.t + ph * 0.5;
      ctx.beginPath(); ctx.moveTo(pad.l, midY); ctx.lineTo(pad.l + pw, midY); ctx.stroke();
    }

    const grad = ctx.createLinearGradient(pad.l, 0, pad.l + pw, 0);
    grad.addColorStop(0, "#ff5f6d");
    grad.addColorStop(0.5, "#ffda47");
    grad.addColorStop(1, "#56efda");
    ctx.beginPath();
    for (let i = 0; i <= 36; i++) {
      const t = i / 36;
      const [px, py] = toXY(t, evalAlphaCurve(t, safe));
      if (i === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
    }
    ctx.strokeStyle = grad;
    ctx.lineWidth = 2;
    ctx.stroke();

    const specs = handleSpecsForCount(safe.points.length);
    for (let i = 0; i < safe.points.length; i++) {
      const pt = safe.points[i];
      const [hx, hyPx] = toXY(pt.x, pt.y);
      ctx.fillStyle = specs[i][1];
      ctx.beginPath(); ctx.arc(hx, hyPx, 2.1, 0, Math.PI * 2); ctx.fill();
    }
  }

  function syncPropCurveRowUI(key) {
    const gid = propCurveAssign[key] || "const";
    const linked = gid !== "const";
    ezInputs[key]?.row?.classList.toggle("is-graph-linked", linked);
    propGraphToggles[key]?.setAttribute("aria-pressed", String(linked));
    if (linked) {
      const sel = propSelects[key];
      if (sel) sel.value = gid;
      drawMiniCurveOnCanvas(propMiniCanvases[key], getMotionGraphCurveById(gid) || getActiveCurve());
    }
  }

  function redrawPropMiniCanvases() {
    for (const key of SPRING_PROP_KEYS) {
      const gid = propCurveAssign[key];
      if (!gid || gid === "const") continue;
      drawMiniCurveOnCanvas(propMiniCanvases[key], getMotionGraphCurveById(gid) || getActiveCurve());
    }
  }

  function refreshPropCurveDropdowns() {
    const validIds = new Set(["const", "base", ...customGraphs.map((g) => g.id)]);
    for (const key of SPRING_PROP_KEYS) {
      if (!validIds.has(propCurveAssign[key])) propCurveAssign[key] = "const";
      const sel = propSelects[key];
      if (sel) {
        sel.replaceChildren();
        const optBase = document.createElement("option");
        optBase.value = "base";
        optBase.textContent = baseGraphName;
        sel.appendChild(optBase);
        for (const g of customGraphs) {
          const og = document.createElement("option");
          og.value = g.id;
          og.textContent = g.name;
          sel.appendChild(og);
        }
        if (propCurveAssign[key] !== "const") sel.value = propCurveAssign[key];
      }
      syncPropCurveRowUI(key);
    }
    updateAddGraphButton();
  }

  function pushPropCurves(force = true) {
    const now = performance.now();
    if (!force && now - lastPropCurveSendMs < 40) return;
    lastPropCurveSendMs = now;
    const propCurves = {};
    for (const k of SPRING_PROP_KEYS) {
      const gid = propCurveAssign[k];
      if (!gid || gid === "const") {
        propCurves[k] = null;
      } else {
        const cv = getMotionGraphCurveById(gid);
        propCurves[k] = cv ? { ...cv } : null;
      }
    }
    const groupMap = [
      ["standard_curve", "stiffness"],
      ["stretch_curve", "stretch_stiffness"],
      ["bend_curve", "bend_stiffness"],
      ["stitch_curve", "stitch_stiffness"],
      ["local_range_curve", "local_range_scale"],
      ["collision_curve", "collision_active"],
    ];
    const patch = { prop_curves: propCurves };
    for (const [ckey, pkey] of groupMap) {
      const cv = propCurves[pkey];
      patch[ckey] = cv ? motionGraphToSpringCurve(cv) : { ...DEFAULT_SPRING_CURVE };
    }
    sendClothPartPatch(patch);
  }

  // 충돌 활성 그래프 편집 시 와이어프레임/히트맵이 켜져 있으면 충돌 활성(시안)/비활성(적색) 히트맵을 즉시 미리보기한다.
  function previewCollisionHeatmapIfActive(graphId) {
    if (!paragon.active) return;
    if (propCurveAssign.collision_active !== graphId && graphId !== "__direct__") return;
    const wireOn = Boolean(paragon.state?.show_stiff_map) ||
      document.getElementById("debug_sim_mesh")?.getAttribute("aria-pressed") === "true";
    if (wireOn) paragon.command({ type: "set_heatmap", active: true, mode: "collision" });
  }

  // 쇼군 캐릭터 바인드/리셋 시 가랑이·뿌리(row 1) 충돌 비활성 기본 그래프 카드를 자동 시딩하고 collision_active에 연결한다.
  function ensureShogunCollisionGraph(paragonId = "") {
    const pid = paragonId || paragon.id;
    if (pid !== "countess_shogun") return;
    const label = "충돌 활성 (뿌리 비활성)";
    const existing = customGraphs.find((g) => g.name === label);
    let targetId = existing ? existing.id : null;
    if (!targetId) {
      const added = addMotionGraph(label, {
        y_min: 0.0,
        y_max: 1.0,
        point_count: 3,
        points: [{ x: 0.0, y: 0.0 }, { x: 0.42, y: 0.52 }, { x: 1.0, y: 1.0 }],
      });
      targetId = added ? added.id : null;
    }
    if (targetId) {
      propCurveAssign.collision_active = targetId;
      lastLinkedGraphId.collision_active = targetId;
      syncPropCurveRowUI("collision_active");
    }
  }

  function setPropCurveAssign(propKey, graphId) {
    if (!SPRING_PROP_KEYS.includes(propKey)) return false;
    const valid = graphId === "const" || graphId === "base" || customGraphs.some((g) => g.id === graphId);
    const nextId = valid ? graphId : "const";
    const batchKeys = (selectedParamKeys.size > 1 && selectedParamKeys.has(propKey))
      ? Array.from(selectedParamKeys).filter((k) => SPRING_PROP_KEYS.includes(k))
      : [propKey];
    for (const k of batchKeys) {
      propCurveAssign[k] = nextId;
      if (nextId !== "const") lastLinkedGraphId[k] = nextId;
      syncPropCurveRowUI(k);
    }
    pushPropCurves(true);
    if (batchKeys.includes("collision_active") && nextId !== "const") {
      previewCollisionHeatmapIfActive("__direct__");
    }
    return true;
  }

  function togglePropCurveLink(propKey, nextLinked) {
    if (!SPRING_PROP_KEYS.includes(propKey)) return false;
    const batchKeys = (selectedParamKeys.size > 1 && selectedParamKeys.has(propKey))
      ? Array.from(selectedParamKeys).filter((k) => SPRING_PROP_KEYS.includes(k))
      : [propKey];
    if (!nextLinked) {
      for (const k of batchKeys) {
        propCurveAssign[k] = "const";
        syncPropCurveRowUI(k);
      }
      pushPropCurves(true);
      return true;
    }
    for (const k of batchKeys) {
      const lastId = lastLinkedGraphId[k];
      const targetId = (lastId === "base" || customGraphs.some((g) => g.id === lastId)) ? lastId : "base";
      propCurveAssign[k] = targetId;
      lastLinkedGraphId[k] = targetId;
      syncPropCurveRowUI(k);
    }
    pushPropCurves(true);
    if (batchKeys.includes("collision_active")) {
      previewCollisionHeatmapIfActive("__direct__");
    }
    return true;
  }

  function drawActiveHandleBadge(ctx, hx, hyPx, text, color, canvasW, canvasH) {
    ctx.save();
    ctx.font = "700 9.5px ui-monospace, monospace";
    const tw = ctx.measureText(text).width + 10;
    const th = 16;
    let bx = hx - tw * 0.5;
    bx = Math.max(4, Math.min(canvasW - tw - 4, bx));
    let by = hyPx - th - 11;
    if (by < 2) by = Math.min(canvasH - th - 2, hyPx + 12);
    ctx.fillStyle = "rgba(8, 16, 28, 0.94)";
    ctx.strokeStyle = color;
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.roundRect ? ctx.roundRect(bx, by, tw, th, 4) : ctx.rect(bx, by, tw, th);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = "#eef7ff";
    ctx.textAlign = "center";
    ctx.fillText(text, bx + tw * 0.5, by + 11.2);
    ctx.restore();
  }

  function drawMotionCurveOnCanvas(canvas, cv, activeHandleIdx = null) {
    if (!canvas) return null;
    const safe = sanitizeCurve(cv);
    const meta = curveRangeMeta(safe);
    const ctx = canvas.getContext("2d");
    const pad = { l: 38, r: 14, t: 14, b: 20 };
    const w = canvas.width, h = canvas.height;
    const pw = w - pad.l - pad.r;
    const ph = h - pad.t - pad.b;
    const toXY = (t, y) => [pad.l + t * pw, pad.t + (1.0 - y) * ph];
    ctx.clearRect(0, 0, w, h);

    const [fx] = toXY(safe.fixed_end, 1);
    const [lx] = toXY(safe.free_start, safe.free_floor);
    ctx.fillStyle = "rgba(255, 92, 108, 0.14)";
    ctx.fillRect(pad.l, pad.t, Math.max(0, fx - pad.l), ph);
    const tg = ctx.createLinearGradient(fx, 0, lx, 0);
    tg.addColorStop(0, "rgba(255, 168, 91, 0.14)");
    tg.addColorStop(1, "rgba(86, 239, 218, 0.11)");
    ctx.fillStyle = tg;
    ctx.fillRect(fx, pad.t, Math.max(0, lx - fx), ph);
    ctx.fillStyle = "rgba(86, 239, 218, 0.12)";
    ctx.fillRect(lx, pad.t, Math.max(0, pad.l + pw - lx), ph);

    ctx.strokeStyle = "#1f324a";
    ctx.lineWidth = 1;
    ctx.font = "9.5px ui-monospace, monospace";
    for (const f of [0, 0.5, 1]) {
      const [gx, gy] = toXY(f, f);
      ctx.beginPath(); ctx.moveTo(gx, pad.t); ctx.lineTo(gx, pad.t + ph); ctx.stroke();
      ctx.beginPath(); ctx.moveTo(pad.l, gy); ctx.lineTo(pad.l + pw, gy); ctx.stroke();
      ctx.fillStyle = "#7e96b2";
      ctx.textAlign = "center";
      ctx.fillText(`${Math.round(f * 100)}%`, gx, h - 5);
      ctx.textAlign = "right";
      ctx.fillText(formatCurveY(f, safe, false), pad.l - 5, gy + 3);
    }

    if (meta.min < 0 && meta.max > 0) {
      const u0 = -meta.min / (meta.max - meta.min);
      const [, y0] = toXY(0, u0);
      ctx.save();
      ctx.strokeStyle = "rgba(255, 218, 71, 0.48)";
      ctx.lineWidth = 1.2;
      ctx.setLineDash([4, 3]);
      ctx.beginPath(); ctx.moveTo(pad.l, y0); ctx.lineTo(pad.l + pw, y0); ctx.stroke();
      ctx.restore();
    }

    const grad = ctx.createLinearGradient(pad.l, 0, pad.l + pw, 0);
    grad.addColorStop(0, "#ff5f6d");
    grad.addColorStop(0.5, "#ffda47");
    grad.addColorStop(1, "#56efda");
    ctx.beginPath();
    for (let i = 0; i <= 64; i++) {
      const t = i / 64;
      const [px, py] = toXY(t, evalAlphaCurve(t, safe));
      if (i === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
    }
    ctx.strokeStyle = grad;
    ctx.lineWidth = 2.6;
    ctx.stroke();

    const specs = handleSpecsForCount(safe.points.length);
    for (let i = 0; i < safe.points.length; i++) {
      const pt = safe.points[i];
      const [lbl, col] = specs[i];
      const [hx, hyPx] = toXY(pt.x, pt.y);
      ctx.fillStyle = col;
      ctx.strokeStyle = "#071019";
      ctx.lineWidth = 1.8;
      ctx.beginPath(); ctx.arc(hx, hyPx, activeHandleIdx === i ? 8.5 : 7, 0, Math.PI * 2); ctx.fill(); ctx.stroke();
      ctx.fillStyle = "#071019";
      ctx.font = "700 8.5px ui-monospace, monospace";
      ctx.textAlign = "center";
      ctx.fillText(lbl, hx, hyPx + 3);
    }
    if (activeHandleIdx !== null && safe.points[activeHandleIdx]) {
      const pt = safe.points[activeHandleIdx];
      const [lbl, col] = specs[activeHandleIdx];
      const [hx, hyPx] = toXY(pt.x, pt.y);
      drawActiveHandleBadge(ctx, hx, hyPx, `${lbl}: ${Math.round(pt.x * 100)}%, ${formatCurveY(pt.y, safe, true)}`, col, w, h);
    }
    return formatCurveReadout(safe);
  }

  function bindCustomGraphCanvas(g, canvas, readout) {
    const pad = { l: 38, r: 14, t: 14, b: 20 };
    const getXY = (ev) => {
      const rect = canvas.getBoundingClientRect();
      return [
        ((ev.clientX - rect.left) / Math.max(1, rect.width)) * canvas.width,
        ((ev.clientY - rect.top) / Math.max(1, rect.height)) * canvas.height,
      ];
    };
    const toXY = (t, y) => [pad.l + t * (canvas.width - pad.l - pad.r), pad.t + (1 - y) * (canvas.height - pad.t - pad.b)];
    const xyTo = (cx, cy) => [
      Math.max(0, Math.min(1, (cx - pad.l) / (canvas.width - pad.l - pad.r))),
      Math.max(0, Math.min(1, 1 - (cy - pad.t) / (canvas.height - pad.t - pad.b))),
    ];
    canvas.addEventListener("pointerdown", (ev) => {
      const [cx, cy] = getXY(ev);
      const cv = sanitizeCurve(g.curve);
      g.curve = cv;
      let best = null, bestD = 24;
      for (let i = 0; i < cv.points.length; i++) {
        const [px, py] = toXY(cv.points[i].x, cv.points[i].y);
        const d = Math.hypot(cx - px, cy - py);
        if (d < bestD) { bestD = d; best = i; }
      }
      if (best === null) return;
      dragCustomHandle = { id: g.id, handle: best };
      canvas.setPointerCapture(ev.pointerId);
      readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, best) || "";
    });
    canvas.addEventListener("pointermove", (ev) => {
      if (!dragCustomHandle || dragCustomHandle.id !== g.id) return;
      const [cx, cy] = getXY(ev);
      const [t, y] = xyTo(cx, cy);
      const cv = sanitizeCurve(g.curve);
      const pts = cv.points.map((p) => ({ ...p }));
      const idx = dragCustomHandle.handle;
      const n = pts.length;
      if (idx < 0 || idx >= n) return;
      const minX = idx === 0 ? 0.0 : pts[idx - 1].x + 0.02;
      const maxX = idx === n - 1 ? 1.0 : pts[idx + 1].x - 0.02;
      pts[idx].x = Math.max(minX, Math.min(maxX, t));
      pts[idx].y = Math.max(0.0, Math.min(1.0, y));
      g.curve = sanitizeCurve({ ...cv, points: pts, point_count: pts.length }, cv);
      readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, idx) || "";
      redrawPropMiniCanvases();
      if (Object.values(propCurveAssign).includes(g.id)) {
        pushPropCurves(false);
        previewCollisionHeatmapIfActive(g.id);
      }
    });
    const endDrag = () => {
      if (!dragCustomHandle || dragCustomHandle.id !== g.id) return;
      dragCustomHandle = null;
      readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null) || "";
      redrawPropMiniCanvases();
      if (Object.values(propCurveAssign).includes(g.id)) {
        pushPropCurves(true);
        previewCollisionHeatmapIfActive(g.id);
      }
    };
    canvas.addEventListener("pointerup", endDrag);
    canvas.addEventListener("pointercancel", endDrag);
  }

  function renderMotionGraphsList() {
    const list = document.getElementById("motion-graphs-list");
    if (!list) return;
    list.replaceChildren();
    for (const g of customGraphs) {
      g.curve = sanitizeCurve(g.curve, DEFAULT_PARAGON_ALPHA_CURVE);
      const card = document.createElement("div");
      card.className = "card motion-graph-card";
      card.dataset.graphId = g.id;

      const hdr = document.createElement("div");
      hdr.className = "row-between graph-card-hdr";
      const nameInp = document.createElement("input");
      nameInp.type = "text";
      nameInp.className = "graph-name-input";
      nameInp.maxLength = 40;
      nameInp.value = g.name;
      nameInp.dataset.graphName = g.id;
      nameInp.setAttribute("aria-label", `${g.id} 그래프 이름`);
      nameInp.addEventListener("input", () => renameMotionGraph(g.id, nameInp.value));

      const actions = document.createElement("div");
      actions.className = "graph-hdr-actions";
      const rmBtn = document.createElement("button");
      rmBtn.type = "button";
      rmBtn.className = "btn small-btn";
      rmBtn.dataset.graphRemove = g.id;
      rmBtn.textContent = "삭제";
      rmBtn.addEventListener("click", () => removeMotionGraph(g.id));
      actions.appendChild(rmBtn);
      hdr.append(nameInp, actions);

      const ctrlBar = document.createElement("div");
      ctrlBar.className = "graph-controls-bar";
      const rGrp = document.createElement("div");
      rGrp.className = "graph-ctrl-group";
      const rLbl = document.createElement("span");
      rLbl.className = "graph-ctrl-lbl";
      rLbl.textContent = "범위";
      const rSeg = document.createElement("div");
      rSeg.className = "seg graph-range-seg";
      rSeg.dataset.graphRange = g.id;
      for (const rp of GRAPH_RANGE_PRESETS) {
        const b = document.createElement("button");
        b.type = "button";
        b.dataset.range = rp.id;
        b.textContent = rp.label;
        b.addEventListener("click", () => setGraphRange(g.id, rp.id));
        rSeg.appendChild(b);
      }
      rGrp.append(rLbl, rSeg);

      const pGrp = document.createElement("div");
      pGrp.className = "graph-ctrl-group";
      const pLbl = document.createElement("span");
      pLbl.className = "graph-ctrl-lbl";
      pLbl.textContent = "포인트";
      const pSeg = document.createElement("div");
      pSeg.className = "seg graph-pts-seg";
      pSeg.dataset.graphPts = g.id;
      for (const cnt of GRAPH_POINT_COUNTS) {
        const b = document.createElement("button");
        b.type = "button";
        b.dataset.pts = String(cnt);
        b.textContent = String(cnt);
        b.addEventListener("click", () => setGraphPointCount(g.id, cnt));
        pSeg.appendChild(b);
      }
      pGrp.append(pLbl, pSeg);
      ctrlBar.append(rGrp, pGrp);

      const canvas = document.createElement("canvas");
      canvas.className = "motion-graph-canvas";
      canvas.width = 420;
      canvas.height = 132;
      canvas.dataset.graphCanvas = g.id;
      canvas.setAttribute("aria-label", g.name);

      const readout = document.createElement("div");
      readout.className = "alpha-readout mono";

      const pRow = document.createElement("div");
      pRow.className = "curve-presets-row";
      const seg = document.createElement("div");
      seg.className = "seg";
      const hint = document.createElement("small");
      hint.className = "curve-hint";
      for (const [cpKey, cpLabel] of [["default", "기본"], ["root_lock", "뿌리 고정"], ["free_sway", "자유 찰랑"], ["strong_lock", "강한 고정"], ["linear", "선형"]]) {
        const b = document.createElement("button");
        b.type = "button";
        b.textContent = cpLabel;
        b.addEventListener("click", () => {
          const preset = cpKey === "default" ? DEFAULT_PARAGON_ALPHA_CURVE : CURVE_PRESETS[cpKey];
          const curCount = g.curve.points.length;
          const next = resampleCurvePoints(sanitizeCurve(preset, g.curve), curCount);
          g.curve = setCurveRange(next, g.curve.y_min, g.curve.y_max);
          readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null) || "";
          syncGraphControlButtons(rSeg, pSeg, hint, g.curve);
          redrawPropMiniCanvases();
          if (Object.values(propCurveAssign).includes(g.id)) pushPropCurves(true);
        });
        seg.appendChild(b);
      }
      pRow.append(seg, hint);

      card.append(hdr, ctrlBar, canvas, readout, pRow);
      list.appendChild(card);
      readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null) || "";
      syncGraphControlButtons(rSeg, pSeg, hint, g.curve);
      bindCustomGraphCanvas(g, canvas, readout);
    }
    updateAddGraphButton();
  }

  function applyRangeToBaseGraph(rangeId) {
    const targets = (!allPartsMode && selectedParts.length > 1) ? selectedParts : [getCurveTargetKey()];
    let last = null;
    for (const key of targets) {
      const base = alphaCurves[key] || (paragon.active ? DEFAULT_PARAGON_ALPHA_CURVE : (DEFAULT_ALPHA_CURVES[key] || DEFAULT_PARAGON_ALPHA_CURVE));
      last = setCurveValue(key, setCurveRange(base, rangeId));
    }
    drawAlphaCurve();
    pushCurveThrottled(true);
    return last;
  }

  function applyPointCountToBaseGraph(count) {
    const targets = (!allPartsMode && selectedParts.length > 1) ? selectedParts : [getCurveTargetKey()];
    let last = null;
    for (const key of targets) {
      const base = alphaCurves[key] || (paragon.active ? DEFAULT_PARAGON_ALPHA_CURVE : (DEFAULT_ALPHA_CURVES[key] || DEFAULT_PARAGON_ALPHA_CURVE));
      last = setCurveValue(key, resampleCurvePoints(base, count));
    }
    drawAlphaCurve();
    pushCurveThrottled(true);
    return last;
  }

  function setGraphRange(graphId, rangeId) {
    if (graphId === "base") return applyRangeToBaseGraph(rangeId);
    const g = customGraphs.find((it) => it.id === graphId);
    if (!g) return null;
    g.curve = setCurveRange(g.curve, rangeId);
    const card = document.querySelector(`.motion-graph-card[data-graph-id="${graphId}"]`);
    const canvas = card?.querySelector("canvas");
    const readout = card?.querySelector(".alpha-readout");
    const rSeg = card?.querySelector(".graph-range-seg");
    const pSeg = card?.querySelector(".graph-pts-seg");
    const hint = card?.querySelector(".curve-hint");
    if (canvas && readout) readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null) || "";
    syncGraphControlButtons(rSeg, pSeg, hint, g.curve);
    redrawPropMiniCanvases();
    if (Object.values(propCurveAssign).includes(g.id)) pushPropCurves(true);
    return { ...g.curve };
  }

  function setGraphPointCount(graphId, count) {
    if (graphId === "base") return applyPointCountToBaseGraph(count);
    const g = customGraphs.find((it) => it.id === graphId);
    if (!g) return null;
    g.curve = resampleCurvePoints(g.curve, count);
    const card = document.querySelector(`.motion-graph-card[data-graph-id="${graphId}"]`);
    const canvas = card?.querySelector("canvas");
    const readout = card?.querySelector(".alpha-readout");
    const rSeg = card?.querySelector(".graph-range-seg");
    const pSeg = card?.querySelector(".graph-pts-seg");
    const hint = card?.querySelector(".curve-hint");
    if (canvas && readout) readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null) || "";
    syncGraphControlButtons(rSeg, pSeg, hint, g.curve);
    redrawPropMiniCanvases();
    if (Object.values(propCurveAssign).includes(g.id)) pushPropCurves(true);
    return { ...g.curve };
  }

  function addMotionGraph(name = "", curve = null) {
    if (customGraphs.length >= MAX_CUSTOM_GRAPHS) return null;
    const seq = nextGraphSeq++;
    const id = `g${seq}`;
    const label = (typeof name === "string" && name.trim()) ? name.trim() : `움직임 조절 그래프 ${customGraphs.length + 2}`;
    const item = {
      id,
      name: label,
      curve: sanitizeCurve(curve || getActiveCurve(), DEFAULT_PARAGON_ALPHA_CURVE),
    };
    customGraphs.push(item);
    renderMotionGraphsList();
    refreshPropCurveDropdowns();
    return { ...item, curve: { ...item.curve } };
  }

  function removeMotionGraph(id) {
    const idx = customGraphs.findIndex((g) => g.id === id);
    if (idx < 0) return false;
    customGraphs.splice(idx, 1);
    let reassigned = false;
    for (const k of SPRING_PROP_KEYS) {
      if (propCurveAssign[k] === id) {
        propCurveAssign[k] = "const";
        reassigned = true;
      }
    }
    renderMotionGraphsList();
    refreshPropCurveDropdowns();
    if (reassigned) pushPropCurves(true);
    return true;
  }

  function renameMotionGraph(id, name) {
    const clean = String(name || "").trim();
    if (id === "base") {
      baseGraphName = clean || "움직임 조절 그래프";
      const inp = document.getElementById("alpha-graph-name");
      if (inp && document.activeElement !== inp) inp.value = baseGraphName;
      refreshPropCurveDropdowns();
      return baseGraphName;
    }
    const g = customGraphs.find((it) => it.id === id);
    if (!g) return null;
    g.name = clean || `움직임 조절 그래프`;
    const inp = document.querySelector(`[data-graph-name="${id}"]`);
    if (inp && document.activeElement !== inp) inp.value = g.name;
    refreshPropCurveDropdowns();
    return g.name;
  }

  function resetMotionGraphs() {
    baseGraphName = "움직임 조절 그래프";
    customGraphs = [];
    nextGraphSeq = 1;
    dragCustomHandle = null;
    propCurveAssign = Object.fromEntries(SPRING_PROP_KEYS.map((k) => [k, "const"]));
    lastLinkedGraphId = {};
    const bInp = document.getElementById("alpha-graph-name");
    if (bInp) bInp.value = baseGraphName;
    renderMotionGraphsList();
    refreshPropCurveDropdowns();
  }

  document.getElementById("alpha-graph-name")?.addEventListener("input", (ev) => {
    baseGraphName = ev.target.value.trim() || "움직임 조절 그래프";
    refreshPropCurveDropdowns();
  });
  document.getElementById("btn-add-motion-graph")?.addEventListener("click", () => addMotionGraph());
  document.getElementById("btn-root-bones-toggle")?.addEventListener("click", (ev) => {
    ev.stopPropagation();
    setRootBonePopoverOpen(!rootBonePopoverOpen);
  });
  document.getElementById("btn-rb-close")?.addEventListener("click", () => setRootBonePopoverOpen(false));
  document.getElementById("btn-rb-default")?.addEventListener("click", () => setRootBones([]));
  document.getElementById("btn-root-bones-reset")?.addEventListener("click", () => setRootBones([]));
  document.addEventListener("click", (ev) => {
    if (rootBonePopoverOpen && !ev.target.closest("#root-bone-bar")) setRootBonePopoverOpen(false);
  });

  // Interactive Alpha Fixed <-> Free Curve Graph Canvas
  const alphaCanvas = document.getElementById("alpha-curve-canvas");
  const actx = alphaCanvas ? alphaCanvas.getContext("2d") : null;
  const alphaReadout = document.getElementById("alpha-curve-readout");
  const AC_PAD = { l: 38, r: 16, t: 18, b: 24 };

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
    const cv = sanitizeCurve(getActiveCurve());
    const meta = curveRangeMeta(cv);
    const curState = paragon.active ? paragon.state : lastState;
    const w = alphaCanvas.width, h = alphaCanvas.height;
    const pw = w - AC_PAD.l - AC_PAD.r;
    const ph = h - AC_PAD.t - AC_PAD.b;
    actx.clearRect(0, 0, w, h);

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
        actx.fillText(formatCurveY(f, cv, false), AC_PAD.l - 5, gy + 3);
      }
    }
    if (meta.min < 0 && meta.max > 0) {
      const u0 = -meta.min / (meta.max - meta.min);
      const [, y0] = acToXY(0, u0);
      actx.save();
      actx.strokeStyle = "rgba(255, 218, 71, 0.48)";
      actx.lineWidth = 1.2;
      actx.setLineDash([4, 3]);
      actx.beginPath(); actx.moveTo(AC_PAD.l, y0); actx.lineTo(AC_PAD.l + pw, y0); actx.stroke();
      actx.restore();
    }
    actx.textAlign = "left";
    actx.fillStyle = "#ff8591";
    actx.fillText("고정(뿌리)", AC_PAD.l + 4, 12);
    actx.textAlign = "right";
    actx.fillStyle = "#56efda";
    actx.fillText("자유(끝단)", AC_PAD.l + pw - 2, 12);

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

    const rows = Number(curState?.part_params?.[key]?.rows ?? (key === "ponytail" || paragon.active ? 8 : (key === "side_hair" ? 4 : 5)));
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

    const specs = handleSpecsForCount(cv.points.length);
    for (let i = 0; i < cv.points.length; i++) {
      const pt = cv.points[i];
      const [lbl, col] = specs[i];
      const [hx, hyPx] = acToXY(pt.x, pt.y);
      actx.fillStyle = col;
      actx.strokeStyle = "#071019";
      actx.lineWidth = 2;
      actx.beginPath(); actx.arc(hx, hyPx, dragCurveHandle === i ? 9.5 : 8, 0, Math.PI * 2); actx.fill(); actx.stroke();
      actx.fillStyle = "#071019";
      actx.font = "700 9px ui-monospace, monospace";
      actx.textAlign = "center";
      actx.fillText(lbl, hx, hyPx + 3);
    }
    if (dragCurveHandle !== null && cv.points[dragCurveHandle]) {
      const pt = cv.points[dragCurveHandle];
      const [lbl, col] = specs[dragCurveHandle];
      const [hx, hyPx] = acToXY(pt.x, pt.y);
      drawActiveHandleBadge(actx, hx, hyPx, `${lbl}: ${Math.round(pt.x * 100)}%, ${formatCurveY(pt.y, cv, true)}`, col, w, h);
    }

    if (alphaReadout) {
      alphaReadout.textContent = formatCurveReadout(cv);
    }
    syncGraphControlButtons(
      document.getElementById("alpha-curve-range"),
      document.getElementById("alpha-curve-pts"),
      document.getElementById("alpha-curve-hint"),
      cv
    );
    redrawPropMiniCanvases();
  }

  function pushCurveThrottled(force = false) {
    const now = performance.now();
    if (!force && now - lastCurveSendMs < 35) return;
    lastCurveSendMs = now;
    const targets = allPartsMode ? [getCurveTargetKey()] : getTargetParts();
    const cv = getActiveCurve();
    for (const key of targets) {
      if (paragon.active) {
        sendCmd({ type: "set_ezcloth_part", part: key, alpha_curve: cv, use_alpha_curve: true });
      } else {
        sendCmd({
          type: "set_ezcloth_part",
          part: key,
          target: partTargetAvatar(key),
          alpha_curve: cv,
        });
      }
    }
    if (Object.values(propCurveAssign).includes("base")) pushPropCurves(force);
  }

  document.querySelectorAll("#alpha-curve-range button[data-range]").forEach((btn) => {
    btn.addEventListener("click", () => applyRangeToBaseGraph(btn.dataset.range));
  });
  document.querySelectorAll("#alpha-curve-pts button[data-pts]").forEach((btn) => {
    btn.addEventListener("click", () => applyPointCountToBaseGraph(Number(btn.dataset.pts)));
  });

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
      const cv = sanitizeCurve(getActiveCurve());
      let best = null, bestD = 26;
      for (let i = 0; i < cv.points.length; i++) {
        const [px, py] = acToXY(cv.points[i].x, cv.points[i].y);
        const d = Math.hypot(cx - px, cy - py);
        if (d < bestD) { bestD = d; best = i; }
      }
      if (best === null) return;
      dragCurveHandle = best;
      alphaCanvas.setPointerCapture(ev.pointerId);
      drawAlphaCurve();
    });
    alphaCanvas.addEventListener("pointermove", (ev) => {
      if (dragCurveHandle === null) return;
      const [cx, cy] = getCanvasXY(ev);
      const [t, y] = xyToAC(cx, cy);
      const key = getCurveTargetKey();
      const cv = sanitizeCurve(getActiveCurve());
      const pts = cv.points.map((p) => ({ ...p }));
      const idx = dragCurveHandle;
      const n = pts.length;
      if (idx < 0 || idx >= n) return;
      const minX = idx === 0 ? 0.0 : pts[idx - 1].x + 0.02;
      const maxX = idx === n - 1 ? 1.0 : pts[idx + 1].x - 0.02;
      pts[idx].x = Math.max(minX, Math.min(maxX, t));
      pts[idx].y = Math.max(0.0, Math.min(1.0, y));
      const next = sanitizeCurve({ ...cv, points: pts, point_count: pts.length }, cv);
      if (!allPartsMode && selectedParts.length > 1) {
        for (const pid of selectedParts) setCurveValue(pid, next);
      } else {
        setCurveValue(key, next);
      }
      drawAlphaCurve();
      pushCurveThrottled(false);
    });
    const endCurveDrag = () => {
      if (dragCurveHandle === null) return;
      dragCurveHandle = null;
      drawAlphaCurve();
      pushCurveThrottled(true);
    };
    alphaCanvas.addEventListener("pointerup", endCurveDrag);
    alphaCanvas.addEventListener("pointercancel", endCurveDrag);
  }

  const hairInputs = buildSliderGroup("hair-sliders", HAIR_SLIDERS, (k, v) => {
    const cmd = { type: "set_hair_mat", target: activeChar };
    cmd[k] = v;
    sendCmd(cmd);
  });

  const windState = { ...WIND_PRESETS.calm };
  const { syncWindUI, drawWindCompass, editing: editingWind } = mountWind(windState, () => {
    sendCmd({ type: "set_wind", target: activeChar, ...windState });
  });

  // Tabs
  function switchTab(name) {
    document.querySelectorAll("#tabbar button").forEach((b) => b.classList.toggle("active", b.dataset.tab === name));
    document.querySelectorAll(".pane").forEach((p) => p.classList.toggle("active", p.id === "pane-" + name));
    if (name === "cloth") {
      drawAlphaCurve();
      renderMotionGraphsList();
      refreshPropCurveDropdowns();
    }
    if (name === "hair") {
      syncHairPartButtons();
      updatePartSliderVisibility();
    }
    if (name === "wind") drawWindCompass();
    if (name === "profiler") drawProfilerChart();
  }
  document.querySelectorAll("#tabbar button").forEach((btn) => btn.addEventListener("click", () => switchTab(btn.dataset.tab)));

  // SSOT dropdown listeners
  charSelect.addEventListener("change", () => selectCharacter(charSelect.value));
  bgSelect.addEventListener("change", () => setBackground(bgSelect.value));

  // Position-only jump button (turntable rotates directly on the 3D floor disc)
  const btnJump = document.getElementById("btn-jump");
  if (btnJump) {
    btnJump.addEventListener("click", () => {
      sendCmd({ type: "trigger_jump" });
    });
  }

  // Playback controls
  function setPlayUI(p) {
    isPlaying = p;
    document.getElementById("btn-play").textContent = p ? "Pause" : "Play";
    document.getElementById("top-play-btn").textContent = p ? "⏸" : "▶";
  }
  function syncPlayback(s) {
    if (typeof s.playing === "boolean" && isPlaying !== s.playing) setPlayUI(s.playing);
    if (s.speed != null) document.getElementById("top-speed").value = String(s.speed);
    if (s.loop != null) document.getElementById("chk-loop").checked = s.loop;
    if (s.auto_cycle != null) document.getElementById("chk-autocycle").checked = s.auto_cycle;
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
    if (pcStreamMode && pcStreamEngine === "paragon") {
      const grid = document.getElementById("clip-grid");
      grid.replaceChildren();
      const s = pcStreamLastState;
      const labels = Array.isArray(pcStreamClips) && pcStreamClips.length ? pcStreamClips : (Array.isArray(s?.labels) ? s.labels : []);
      labels.forEach((name, i) => {
        const btn = document.createElement("button");
        btn.className = "clip-card" + (i === Number(s?.clip ?? -1) ? " active" : "");
        btn.innerHTML = '<span class="c-title"></span><span class="c-meta"></span>';
        btn.firstChild.textContent = name;
        const dur = s?.lengths?.[i] && s?.fps ? (s.lengths[i] / s.fps).toFixed(2) + "s" : "";
        btn.lastChild.textContent = dur;
        btn.onclick = () => {
          setPlayUI(true);
          postStreamCmd({ action: "paragon_clip", clip: i });
        };
        grid.append(btn);
      });
      return;
    }
    if (paragon.active) return paragon.renderClips();
    const grid = document.getElementById("clip-grid");
    const q = (document.getElementById("clip-search").value || "").trim().toLowerCase();
    grid.innerHTML = "";
    const curE = lastState ? lastState.clip_eve : "eve/Eve_Sword_Beta_Idle";
    const curT = lastState ? lastState.clip_tachy : "tachy/P_Eve_Tachy_Idle";
    const shown = manifestClips.filter((c) => {
      if (c.role !== activeChar) return false;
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
        if (!isPlaying) sendCmd({ type: "set_playback", playing: true });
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
  const chkPartEn = document.getElementById("chk-part-enabled");
  const togglePartEnabled = (checked) => sendClothPartPatch({ enabled: checked });
  if (chkPartEn) chkPartEn.addEventListener("change", (e) => togglePartEnabled(e.target.checked));
  const chkHairEn = document.getElementById("chk-hair-enabled");
  if (chkHairEn) chkHairEn.addEventListener("change", (e) => togglePartEnabled(e.target.checked));
  document.getElementById("btn-hair-open-cloth")?.addEventListener("click", () => switchTab("cloth"));
  const btnResetPart = document.getElementById("btn-reset-part");
  if (btnResetPart) {
    btnResetPart.addEventListener("click", () => {
      if (!allPartsMode && selectedParts.length > 1) {
        for (const pid of selectedParts) {
          if (paragon.active) delete alphaCurves[pid];
          else if (DEFAULT_ALPHA_CURVES[pid]) alphaCurves[pid] = { ...DEFAULT_ALPHA_CURVES[pid] };
          sendClothPartPatch({ reset_part: true }, pid);
        }
        resetMotionGraphs();
        renderedRootBonesSig = "";
        drawAlphaCurve();
        return;
      }
      const pKey = allPartsMode ? "all" : selectedParts[0];
      if (paragon.active) {
        if (pKey === "all") {
          for (const k of Object.keys(alphaCurves)) {
            if (!DEFAULT_ALPHA_CURVES[k]) delete alphaCurves[k];
          }
        } else {
          delete alphaCurves[pKey];
        }
      } else if (pKey === "all") {
        Object.assign(alphaCurves, structuredClone(DEFAULT_ALPHA_CURVES));
      } else if (DEFAULT_ALPHA_CURVES[pKey]) {
        alphaCurves[pKey] = { ...DEFAULT_ALPHA_CURVES[pKey] };
      }
      resetMotionGraphs();
      renderedRootBonesSig = "";
      sendClothPartPatch({ reset_part: true }, pKey);
      drawAlphaCurve();
    });
  }
  document.querySelectorAll("#alpha-curve-presets button").forEach((btn) => {
    btn.addEventListener("click", () => {
      const key = getCurveTargetKey();
      const preset = btn.dataset.cp === "default"
        ? (paragon.active ? DEFAULT_PARAGON_ALPHA_CURVE : DEFAULT_ALPHA_CURVES[key])
        : CURVE_PRESETS[btn.dataset.cp];
      if (!preset) return;
      const cur = sanitizeCurve(getActiveCurve());
      const next = setCurveRange(resampleCurvePoints(preset, cur.points.length), cur.y_min, cur.y_max);
      if (!allPartsMode && selectedParts.length > 1) {
        for (const pid of selectedParts) setCurveValue(pid, next);
      } else {
        setCurveValue(key, next);
      }
      drawAlphaCurve();
      pushCurveThrottled(true);
    });
  });
  document.querySelectorAll("#cloth-presets button").forEach((btn) => {
    btn.addEventListener("click", () => sendClothPartPatch({ preset: btn.dataset.preset }));
  });
  document.getElementById("chk-ez-enabled").addEventListener("change", (e) => {
    sendCmd({ type: "set_ezcloth", target: activeChar, enabled: e.target.checked });
  });
  function syncTranslucencyUI(isOff) {
    translucentOff = Boolean(isOff);
    const btn = document.getElementById("btn-translucency");
    if (btn) {
      btn.textContent = translucentOff ? "반투명 OFF" : "반투명 ON";
      btn.classList.toggle("is-off", translucentOff);
    }
    for (const id of ["chk-opaque-cmp", "chk-hair-opaque-cmp"]) {
      const chk = document.getElementById(id);
      if (chk && document.activeElement !== chk) {
        chk.checked = translucentOff;
      }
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
  document.getElementById("chk-hair-opaque-cmp")?.addEventListener("change", (e) => {
    syncTranslucencyUI(e.target.checked);
    sendCmd({ type: "set_hair_mat", target: "both", opaque_compare: translucentOff });
  });
  document.getElementById("btn-reset-cloth").addEventListener("click", () => {
    sendCmd({ type: "set_ezcloth", target: activeChar, reset_cloth: true });
  });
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
  document.getElementById("chk-wind-gizmo").addEventListener("change", (e) => sendCmd({ type: "set_wind", show_gizmo: e.target.checked }));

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
      if (cfg.ez_params) sendCmd({ type: "set_ezcloth", target: activeChar, ...cfg.ez_params });
      if (cfg.hair_params) sendCmd({ type: "set_hair_mat", target: activeChar, ...cfg.hair_params });
      if (cfg.wind) { Object.assign(windState, cfg.wind); syncWindUI(); sendCmd({ type: "set_wind", target: activeChar, ...windState }); }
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

  // Receive telemetry from NM Godot iframe
  window.addEventListener("message", (ev) => {
    if (ev.origin !== location.origin || ev.source !== frame.contentWindow || paragon.active) return;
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
        loadTuningState(true).then(() => {
          if (paragon.active) return;
          // Enforce single-character mode & active background after restoring v2 tuning.
          const q = new URLSearchParams(location.search);
          if (q.get("motion") === "CrescentSlash") {
            activeChar = "eve";
            charSelect.value = "eve";
            renderPartButtons(NM_PART_META.eve);
            sendCmd({ type: "set_character", value: "eve" });
            sendCmd({ type: "set_motion", clip_key: "eve/Eve_Sword_CrescentSlash", role: "eve" });
            sendCmd({ type: "set_playback", playing: true, loop: true });
            sendCmd({ type: "set_camera", preset: "back" });
            if (q.get("wind") === "0") sendCmd({ type: "set_wind", target: "eve", strength: 0 });
          } else {
            const desired = q.get("char") === "tachy" ? "tachy" : activeChar;
            activeChar = desired;
            charSelect.value = activeChar;
            renderPartButtons(NM_PART_META[activeChar]);
            sendCmd({ type: "set_character", value: activeChar });
          }
          sendCmd({ type: "set_background", value: activeBackground });
        });
      }
    }

    syncPlayback(s);
    fpsBadge.textContent = `${s.fps} FPS`;
    if (btnJump) {
      btnJump.classList.toggle("airborne", Boolean(s.jump_active));
    }
    if (s.cam_dist !== undefined) {
      const zr = document.getElementById("zoom-readout");
      if (zr) zr.textContent = `${Number(s.cam_dist).toFixed(1)}m`;
    }
    const curClip = activeChar === "tachy" ? s.clip_tachy : s.clip_eve;
    hudChip.textContent = `${activeChar.toUpperCase()} · ${String(curClip).split("/").pop()} · ${Number(s.clip_time).toFixed(2)}s · Wind ${Number(s.wind_strength).toFixed(2)}`;
    document.getElementById("time-readout").textContent = `${Number(s.clip_time).toFixed(2)} / ${Number(s.clip_duration).toFixed(2)}s`;
    if (!userSeeking && s.clip_duration > 0) {
      seekSlider.value = String(Math.min(1, s.clip_time / s.clip_duration));
    }

    if (s.active_char && s.active_char !== "both" && s.active_char !== activeChar) {
      activeChar = s.active_char;
      charSelect.value = activeChar;
      renderPartButtons(NM_PART_META[activeChar]);
      renderClips();
    }
    const chkMap = [
      ["chk-wind-gizmo", s.show_wind_gizmo],
      ["chk-nm-enabled", s.nm_enabled],
      ["chk-opaque-cmp", s.opaque_compare],
      ["chk-hair-opaque-cmp", s.opaque_compare],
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
    if (!editingWind()) {
      if (s.wind_strength !== undefined) windState.strength = Number(s.wind_strength);
      if (s.wind_azimuth_deg !== undefined) windState.azimuth_deg = Number(s.wind_azimuth_deg);
      if (s.wind_elevation_deg !== undefined) windState.elevation_deg = Number(s.wind_elevation_deg);
      if (s.wind_gust !== undefined) windState.gust = Number(s.wind_gust);
      if (s.wind_freq !== undefined) windState.freq = Number(s.wind_freq);
      syncWindUI();
    }

    if (curClip !== prevClipKey) {
      prevClipKey = curClip;
      renderClips();
    }
    if (Array.isArray(s.parts_meta) && s.parts_meta.length > 0) {
      renderPartButtons(s.parts_meta);
    }
    if (s.part_params && dragCurveHandle === null) {
      for (const [pk, pv] of Object.entries(s.part_params)) {
        if (pv?.alpha_curve) {
          alphaCurves[pk] = mergeIncomingAlphaCurve(pk, pv.alpha_curve, DEFAULT_ALPHA_CURVES[pk] || DEFAULT_PARAGON_ALPHA_CURVE);
        }
      }
    }
    syncPartUI(s);
    syncColliderLegend(s);
    const tbPatch = { ...(s.ez_params || {}), debug_skeleton: s.show_skeleton ?? s.ez_params?.debug_skeleton ?? false };
    if (s.character_count != null && Date.now() >= charCountLocalGraceUntil) {
      characterCount = Math.max(MIN_CHAR_COUNT, Math.min(MAX_CHAR_COUNT, Math.round(Number(s.character_count) || 1)));
      tbPatch.character_count = characterCount;
    }
    syncToolbar(tbPatch);
    syncSlidersFromState(s);
    if (dragCurveHandle === null && document.getElementById("pane-cloth")?.classList.contains("active")) {
      drawAlphaCurve();
    }

    profSamples.push({ frame: Number(s.frame_ms) || 0, ez: Number(s.ezcloth_ms) || 0, anim: (Number(s.anim_ms) || 0) + (Number(s.nm_ms) || 0) });
    if (profSamples.length > 60) profSamples.shift();
    updateKPIs(s);
    if (document.getElementById("pane-profiler").classList.contains("active")) drawProfilerChart();
  });

  // Initialize Paragon adapter BEFORE boot code checks paragon.active.
  const paragon = ParagonStudio({
    syncToolbar,
    windState,
    syncWindUI,
    syncTranslucencyUI,
    switchTab,
    syncPlayback,
    turning: () => false,
    seeking: () => userSeeking,
    canSyncCharCount: () => Date.now() >= charCountLocalGraceUntil,
    getBackground: () => activeBackground,
    pauseNM() {
      savedPlayback = isPlaying;
      savedStatus = document.getElementById("tuning-status").textContent;
      if (frameReady) sendCmd({ type: "set_playback", playing: false });
    },
    resumeNM() {
      prevClipKey = "";
      document.getElementById("tuning-status").textContent = savedStatus;
      loadingOverlay.classList.remove("hidden");
      loadingText.textContent = "Godot 로딩 중…";
      if (!frame.hasAttribute("src")) frame.src = frame.dataset.src;
      else {
        sendCmd({ type: "set_playback", playing: savedPlayback });
        sendCmd({ type: "set_background", value: activeBackground });
        sendCmd({ type: "set_character_count", count: characterCount });
      }
    },
    onActivated(paragonId) {
      charSelect.value = paragonId;
      allPartsMode = true;
      selectedParts = [];
      activePart = "all";
      multiDragBase = null;
      activeMarkerDrag = null;
      activeMarkerDragKeys.clear();
      selectedMarkers.clear();
      multiMarkerDragSnap = null;
      renderedPartsSig = "";
      renderedHairPartsSig = "";
      renderedRootBonesSig = "";
      setRootBonePopoverOpen(false);
      for (const k of Object.keys(alphaCurves)) {
        if (!DEFAULT_ALPHA_CURVES[k]) delete alphaCurves[k];
      }
      profSamples.length = 0;
      renderPartButtons([{ id: "all", label: "전체" }]);
      resetMotionGraphs();
      ensureShogunCollisionGraph(paragonId);
      updatePartSliderVisibility();
      syncParamSelectionUI();
      drawAlphaCurve();
      if (paragon.active) paragon.command({ type: "set_character_count", count: characterCount });
    },
    onDeactivated() {
      charSelect.value = activeChar;
      allPartsMode = true;
      selectedParts = [];
      activePart = "all";
      multiDragBase = null;
      activeMarkerDrag = null;
      activeMarkerDragKeys.clear();
      selectedMarkers.clear();
      multiMarkerDragSnap = null;
      renderedPartsSig = "";
      renderedHairPartsSig = "";
      renderedRootBonesSig = "";
      setRootBonePopoverOpen(false);
      profSamples.length = 0;
      renderPartButtons(NM_PART_META[activeChar]);
      resetMotionGraphs();
      updatePartSliderVisibility();
      syncParamSelectionUI();
      drawAlphaCurve();
    },
    onState(s, profile) {
      if (Array.isArray(s.parts_meta) && s.parts_meta.length > 0) {
        renderPartButtons(s.parts_meta);
      }
      if (s.part_params && dragCurveHandle === null) {
        for (const [pk, pv] of Object.entries(s.part_params)) {
          if (pv?.alpha_curve) {
            alphaCurves[pk] = mergeIncomingAlphaCurve(pk, pv.alpha_curve, DEFAULT_PARAGON_ALPHA_CURVE);
          }
        }
      }
      updatePartSliderVisibility();
      syncPartUI(s);
      syncColliderLegend(s);
      syncSlidersFromState(s, profile);
      if (dragCurveHandle === null && document.getElementById("pane-cloth")?.classList.contains("active")) {
        drawAlphaCurve();
      }
      const ezMs = Number(s.us || 0) / 1000;
      const mapMs = Number(s.map_us || 0) / 1000;
      profSamples.push({ frame: ezMs + mapMs, ez: ezMs, anim: mapMs });
      if (profSamples.length > 60) profSamples.shift();
      if (document.getElementById("pane-profiler").classList.contains("active")) {
        const metrics = [
          ["EzCloth", s.us],
          ["Mapping", s.map_us],
          ["Particles", s.particles],
          ["Bones", s.bone_count],
          ["Colliders", s.collider_count],
          ["Panels", s.panel_count],
        ];
        kpiGrid.innerHTML = metrics.map(([k, v], i) =>
          `<div class="kpi"><div class="k-lbl">${k}</div><div class="k-val">${i < 2 ? (Number(v || 0) / 1000).toFixed(2) + " ms" : Number(v || 0)}</div></div>`
        ).join("");
        drawProfilerChart();
      }
    },
  });

  window.__webViewerDebug = {
    sendCmd,
    getState: () => pcStreamMode ? pcStreamLastState : (paragon.active ? paragon.state : lastState),
    setTab: (name) => switchTab(name),
    getClips: () => pcStreamMode && pcStreamEngine === "paragon" ? pcStreamClips : (paragon.active ? paragon.state?.labels || [] : manifestClips),
    setPcStream,
    getPcStream: () => pcStreamMode,
    selectParagonClip: (idx) => pcStreamMode ? postStreamCmd({ action: "paragon_clip", clip: Number(idx) || 0 }) : paragon.selectClip(Number(idx) || 0),
    setParagonSegments: (seg) => pcStreamMode ? postStreamCmd({ action: "paragon_segments", segments: Number(seg) || 4 }) : paragon.setSegments(Number(seg) || 4),
    saveTuning: saveTuningState,
    loadTuning: () => loadTuningState(false),
    resetTuning: resetTuningState,
    applyTuningSnapshot,
    setCharacter: (c, opts) => selectCharacter(c, opts),
    setBackground,
    getBackground: () => activeBackground,
    setPart: (p) => setActivePart(p, true),
    togglePart: (p) => togglePartSelection(p, true),
    getSelectedParts: () => getTargetParts(),
    getPartColor: (pid) => partColorFor(pid),
    setAlphaCurve: (p, cv) => {
      const targetPart = p === "all" ? getCurveTargetKey() : p;
      const sanitized = setCurveValue(targetPart, cv);
      if (pcStreamMode) {
        postStreamCmd({ action: "set_alpha_curve", part: targetPart, curve: sanitized });
      } else if (paragon.active) {
        paragon.setAlphaCurve(targetPart, sanitized);
      } else {
        sendCmd({ type: "set_ezcloth_part", part: p, target: partTargetAvatar(p), alpha_curve: sanitized });
      }
      drawAlphaCurve();
      return sanitized;
    },
    getActiveCurve: () => ({ key: getCurveTargetKey(), curve: { ...getActiveCurve() } }),
    setGraphRange,
    setGraphPointCount,
    getSelectedParams: () => Array.from(selectedParamKeys),
    setSelectedParams,
    clearSelectedParams,
    getSelectedMarkers: () => getSelectedMarkersList(),
    setSelectedMarkers,
    clearSelectedMarkers,
    addMotionGraph,
    removeMotionGraph,
    renameMotionGraph,
    setPropCurveAssign,
    getMotionGraphsState: () => ({
      baseName: baseGraphName,
      customGraphs: structuredClone(customGraphs),
      propCurveAssign: { ...propCurveAssign },
    }),
    setRootBones,
    getRootBones: () => {
      const k = getCurveTargetKey();
      const s = paragon.active ? paragon.state : lastState;
      const pp = s?.part_params?.[k];
      return {
        part: k,
        selected: Array.isArray(pp?.root_bones) ? pp.root_bones.slice() : [],
        available: Array.isArray(pp?.available_root_bones) ? structuredClone(pp.available_root_bones) : [],
      };
    },
    setLayoutRatio,
    getLayoutRatio: () => currentLayoutRatio,
    setCharacterCount,
    adjustCharacterCount,
    getCharacterCount: () => characterCount,
    openIconCatalog: () => iconCatalogApi?.open(),
    closeIconCatalog: () => iconCatalogApi?.close(),
    selectSpringIcon: (key, idx) => iconCatalogApi?.select(key, idx),
    getSpringIconsState: () => iconCatalogApi?.getState() || null,
  };

  // Draggable horizontal layout splitter between .viewer-shell and .workbench
  const LAYOUT_RATIO_KEY = "ms_viewer_ratio_v1";
  const DEFAULT_LAYOUT_RATIO = 0.56;
  const appShell = document.querySelector(".app-shell");
  const layoutResizer = document.getElementById("layout-resizer");
  let currentLayoutRatio = DEFAULT_LAYOUT_RATIO;

  const topChromeHeight = () => {
    const tb = document.querySelector(".topbar");
    const sb = document.querySelector(".stage-bar");
    return (tb ? tb.getBoundingClientRect().height : 0) + (sb ? sb.getBoundingClientRect().height : 0);
  };

  const availableSplitHeight = () => {
    const total = appShell ? appShell.clientHeight : window.innerHeight;
    const rh = layoutResizer ? layoutResizer.offsetHeight : 9;
    return Math.max(300, total - topChromeHeight() - rh);
  };

  function clampLayoutRatio(ratio) {
    const r = Number.isFinite(Number(ratio)) ? Number(ratio) : DEFAULT_LAYOUT_RATIO;
    const avail = availableSplitHeight();
    const minR = Math.max(0.20, 150 / avail);
    const maxR = Math.min(0.80, (avail - 150) / avail);
    return Math.max(minR, Math.min(maxR, r));
  }

  function setLayoutRatio(ratio, persist = true) {
    const avail = availableSplitHeight();
    currentLayoutRatio = Number(clampLayoutRatio(ratio).toFixed(4));
    if (appShell) {
      appShell.style.setProperty("--viewer-ratio", String(currentLayoutRatio));
      appShell.style.setProperty("--viewer-h", `${Math.round(currentLayoutRatio * avail)}px`);
    }
    if (layoutResizer) layoutResizer.setAttribute("aria-valuenow", String(Math.round(currentLayoutRatio * 100)));
    if (persist) {
      try { localStorage.setItem(LAYOUT_RATIO_KEY, String(currentLayoutRatio)); } catch {}
    }
    return currentLayoutRatio;
  }

  function initLayoutResizer() {
    let saved = DEFAULT_LAYOUT_RATIO;
    try {
      const raw = Number(localStorage.getItem(LAYOUT_RATIO_KEY));
      if (Number.isFinite(raw) && raw > 0.1 && raw < 0.9) saved = raw;
    } catch {}
    setLayoutRatio(saved, false);
    if (!layoutResizer || !appShell) return;
    let dragging = false;
    let startY = 0;
    let startH = 0;
    const begin = (ev) => {
      if (ev.button !== undefined && ev.button !== 0) return;
      dragging = true;
      startY = ev.clientY;
      const vs = document.querySelector(".viewer-shell");
      startH = vs ? vs.getBoundingClientRect().height : availableSplitHeight() * currentLayoutRatio;
      document.body.classList.add("is-resizing-layout");
      try { layoutResizer.setPointerCapture(ev.pointerId); } catch {}
      ev.preventDefault();
    };
    const move = (ev) => {
      if (!dragging) return;
      const avail = availableSplitHeight();
      const nextH = startH + (ev.clientY - startY);
      setLayoutRatio(nextH / avail, false);
    };
    const end = () => {
      if (!dragging) return;
      dragging = false;
      document.body.classList.remove("is-resizing-layout");
      setLayoutRatio(currentLayoutRatio, true);
      queueStreamResize();
    };
    layoutResizer.addEventListener("pointerdown", begin);
    layoutResizer.addEventListener("pointermove", move);
    layoutResizer.addEventListener("pointerup", end);
    layoutResizer.addEventListener("pointercancel", end);
    layoutResizer.addEventListener("lostpointercapture", end);
    layoutResizer.addEventListener("dblclick", () => setLayoutRatio(DEFAULT_LAYOUT_RATIO, true));
    layoutResizer.addEventListener("keydown", (ev) => {
      if (ev.key === "ArrowUp" || ev.key === "ArrowDown") {
        const step = ev.shiftKey ? 0.08 : 0.03;
        setLayoutRatio(currentLayoutRatio + (ev.key === "ArrowDown" ? step : -step), true);
        ev.preventDefault();
      } else if (ev.key === "Home") {
        setLayoutRatio(DEFAULT_LAYOUT_RATIO, true);
        ev.preventDefault();
      }
    });
    window.addEventListener("resize", () => {
      setLayoutRatio(currentLayoutRatio, false);
      queueStreamResize();
    });
  }

  function installStaticTooltips() {
    document.querySelectorAll("#cloth-presets button").forEach((btn) => {
      const desc = PRESET_TOOLTIPS[btn.dataset.preset];
      if (desc) attachTooltip(btn, `프리셋 · ${btn.dataset.preset}`, desc);
    });
    const extraTips = [
      ["btn-pc-stream", "PC 영상 스트리밍 ON/OFF", "PC GPU(RTX/WebGL2)에서 렌더링·시뮬레이션한 영상을 실시간으로 받아옵니다. 모바일 초기 로딩(WASM/GLB)을 생략합니다."],
      ["btn-translucency", "반투명 ON/OFF", "헤어·속눈썹 알파 카드의 반투명 블렌딩과 불투명 비교 모드를 전환합니다."],
      ["btn-jump", "점프 테스트", "애니메이션 변경 없이 캐릭터 위치만 수직 점프시켜 클로스·헤어 관성 반응을 확인합니다."],
      ["btn-reset-cloth", "클로스 초기화", "현재 시뮬레이션 파티클 위치와 속도를 본 포즈로 리셋합니다."],
      ["btn-reset-part", "부위 리셋", "선택된 부위의 모든 파라미터·그래프·뿌리 시작 본을 기본값으로 복원합니다."],
      ["btn-root-bones-toggle", "뿌리 시작 본 선택", "클로스가 고정되는 시작 본(다중 선택 가능)을 지정합니다."],
      ["btn-add-motion-graph", "움직임 조절 그래프 추가", "스프링 속성에 연결할 수 있는 커스텀 커브 그래프를 추가합니다(최대 5개)."],
      ["chk-ez-enabled", "EzCloth 활성", "전체 클로스·헤어 물리 시뮬레이션을 켜거나 끕니다."],
      ["chk-part-enabled", "부위 활성", "현재 선택된 부위의 물리 시뮬레이션만 개별적으로 켜거나 끕니다."],
      ["chk-opaque-cmp", "반투명 OFF 비교", "알파 블렌딩을 끄고 불투명 카드로 렌더링해 겹침·정렬 상태를 확인합니다."],
      ["btn-open-icon-catalog", "아이콘 일람표", "스프링 파라미터 33종별 후보 SVG 아이콘 5개(총 165개)를 비교하고 즉시 적용·복사·붙여넣기합니다."],
    ];
    for (const [id, title, desc] of extraTips) {
      const el = document.getElementById(id);
      if (el) attachTooltip(el, title, desc);
    }
    const gravRow = document.querySelector('#physics-toolbar .slider-row[data-key="gravity_scale"]');
    if (gravRow && TOOLBAR_TOOLTIPS.gravity_scale) attachTooltip(gravRow, "중력 배율", TOOLBAR_TOOLTIPS.gravity_scale);
    const impRow = document.querySelector('#pane-cheat .slider-row');
    if (impRow) attachTooltip(impRow, "Impulse Strength", "NM 16-Body 충격 치트 버튼 클릭 시 캐릭터에 가해지는 외력 배율(0.2~2.5)입니다.");
  }

  // Boot UI
  initLayoutResizer();
  installStaticTooltips();
  installPcStreamControls();
  populateSelects();
  renderPartButtons(NM_PART_META[activeChar]);
  const initialStream = !isPcHost && (
    query.get("stream") === "1" ||
    (query.get("stream") !== "0" && (() => { try { return localStorage.getItem(PC_STREAM_KEY) === "1"; } catch { return false; } })())
  );
  if (initialStream) {
    setPcStream(true, { persist: false, targetId: paragon.initialId() || query.get("char") || activeChar });
  } else if (!paragon.start()) {
    charSelect.value = activeChar;
    frame.src = frame.dataset.src;
  }
  updatePartSliderVisibility();
  drawAlphaCurve();
  renderMotionGraphsList();
  refreshPropCurveDropdowns();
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
