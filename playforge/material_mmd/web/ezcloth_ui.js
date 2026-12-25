/* EzCloth Tuning Workbench UI for Godot-Material-MMD (Godot 전용 · Blender 미적용)
 * Ported from Godot-MotionStudio-EzCloth (nm_versus/web_debug + ezcloth_showcase/demo/web_debug/tuning.js).
 */
(() => {
  "use strict";

  const panelEl = document.getElementById("ezcloth-panel");
  const MT = window.MotionTuning;
  if (!panelEl || !MT) return;

  const {
    EZ_SLIDERS,
    SPRING_BOOL_SPECS,
    BUILD_SETUP_SPECS,
    ADVANCED_SPECS,
    SPRING_GROUPS,
    SPRING_TOGGLE_KEYS,
    DEFAULT_SPRING_CURVE,
    DEFAULT_PARAGON_ALPHA_CURVE,
    CURVE_PRESETS,
    GRAPH_RANGE_PRESETS,
    GRAPH_POINT_COUNTS,
    PARAGON_CLOTH_PRESETS,
    PRESET_TOOLTIPS,
    PROPERTY_TOOLTIPS,
    curveRangeMeta,
    formatCurveY,
    evalAlphaCurve,
    sanitizeCurve,
    resampleCurvePoints,
    setCurveRange,
    attachTooltip,
    installTooltipController,
    buildSpringGroups,
    buildBuildSetupGroup,
    buildAdvancedGroup,
  } = MT;

  installTooltipController();

  const SPRING_PROP_KEYS = SPRING_GROUPS.filter((g) => Boolean(g.curveKey)).flatMap((g) => g.keys);
  const INT_PARAM_KEYS = new Set(["iterations", "substeps", "fixed_vertex_alpha", "pin_mode", "simulation_method", "target_framerate"]);
  const NORMAL_KEY_BY_PROP = {
    min_normal_dist: "use_min_normal_dist",
    max_normal_dist: "use_max_normal_dist",
  };
  const PART_COLORS = [
    "#56efda", "#ffa85b", "#6aa9ff", "#e879f9", "#ffda47", "#ff6b8b", "#a3e635", "#38bdf8",
  ];
  const MAX_CUSTOM_GRAPHS = 5;
  const STORAGE_PREFIX = "mmd_ezcloth_v1:";

  const DEFAULT_WIND_STRENGTH = 1;
  const DEFAULT_WIND_YAW = 0;

  const CHARACTER_CLOTH_SPECS = {
    furina: {
      label: "Furina (Genshin Official)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
        { id: "skirt", label: "스커트", color: "#ffa85b" },
        { id: "tail", label: "장식 리본", color: "#54df9a" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.85, bend_stiffness: 0.20, damping: 0.036, local_range_scale: 1.15, wind_scale: 1.05 },
        skirt: { stiffness: 0.88, bend_stiffness: 0.18, damping: 0.032, local_range_scale: 1.30, wind_scale: 1.25 },
      },
    },
    hayakawa: {
      label: "Hayakawa (CiciToon)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
        { id: "skirt", label: "스커트", color: "#ffa85b" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.85, bend_stiffness: 0.20, damping: 0.036, local_range_scale: 1.15, wind_scale: 1.05 },
        skirt: { stiffness: 0.88, bend_stiffness: 0.18, damping: 0.032, local_range_scale: 1.30, wind_scale: 1.25 },
      },
    },
    firefly: {
      label: "Firefly (HSR Official)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
        { id: "skirt", label: "스커트", color: "#ffa85b" },
        { id: "wing", label: "날개", color: "#e879f9" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.85, bend_stiffness: 0.18, damping: 0.034, local_range_scale: 1.20, wind_scale: 1.10 },
        skirt: { stiffness: 0.87, bend_stiffness: 0.18, damping: 0.034, local_range_scale: 1.30, wind_scale: 1.25 },
        wing: { stiffness: 0.91, bend_stiffness: 0.26, damping: 0.042, local_range_scale: 1.10, wind_scale: 1.20 },
      },
    },
    ellen_campus: {
      label: "Ellen Joe Campus (ZZZ Official)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
        { id: "skirt", label: "플리츠 스커트", color: "#ffa85b" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.87, bend_stiffness: 0.24, damping: 0.036, local_range_scale: 1.05, wind_scale: 0.95 },
        skirt: { stiffness: 0.89, bend_stiffness: 0.30, damping: 0.048, local_range_scale: 1.15, wind_scale: 1.05 },
      },
    },
    kiana_hof: {
      label: "Kiana HoF (HI3 Official)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어·포니테일", color: "#6aa9ff" },
        { id: "skirt", label: "스커트", color: "#ffa85b" },
        { id: "tail", label: "트레인", color: "#54df9a" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.82, bend_stiffness: 0.16, damping: 0.030, local_range_scale: 1.32, wind_scale: 1.20 },
        skirt: { stiffness: 0.90, bend_stiffness: 0.24, damping: 0.042, local_range_scale: 1.22, wind_scale: 1.10 },
      },
    },
    bronya: {
      label: "Bronya Swimsuit (HI3 Fixed)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "드릴 헤어", color: "#6aa9ff" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.88, bend_stiffness: 0.32, damping: 0.042, local_range_scale: 1.00, wind_scale: 0.90 },
      },
    },
    kiana: {
      label: "Kiana Swimsuit (HI3 Fixed)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "트윈테일 헤어", color: "#6aa9ff" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.84, bend_stiffness: 0.18, damping: 0.034, local_range_scale: 1.22, wind_scale: 1.12 },
      },
    },
    mei: {
      label: "Mei Swimsuit (HI3 Fixed)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "롱 헤어", color: "#6aa9ff" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.79, bend_stiffness: 0.14, damping: 0.026, local_range_scale: 1.38, wind_scale: 1.22 },
      },
    },
    theresa: {
      label: "Theresa Swimsuit (HI3 Fixed)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.86, bend_stiffness: 0.22, damping: 0.036, local_range_scale: 1.14, wind_scale: 1.02 },
      },
    },
    himeko: {
      label: "Himeko Swimsuit (HI3 Fixed)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.82, bend_stiffness: 0.16, damping: 0.030, local_range_scale: 1.26, wind_scale: 1.12 },
      },
    },
    nocturne: {
      label: "Nocturne Mobile",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
        { id: "skirt", label: "스커트", color: "#ffa85b" },
        { id: "cape", label: "케이프", color: "#e879f9" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.84, bend_stiffness: 0.18, damping: 0.034, local_range_scale: 1.22, wind_scale: 1.08 },
        skirt: { stiffness: 0.90, bend_stiffness: 0.24, damping: 0.042, local_range_scale: 1.22, wind_scale: 1.10 },
        cape: { stiffness: 0.90, bend_stiffness: 0.34, damping: 0.060, local_range_scale: 1.10, wind_scale: 0.90 },
      },
    },
    camellya: {
      label: "Camellya (WuWa)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
        { id: "skirt", label: "스커트", color: "#ffa85b" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.84, bend_stiffness: 0.18, damping: 0.032, local_range_scale: 1.24, wind_scale: 1.12 },
        skirt: { stiffness: 0.88, bend_stiffness: 0.20, damping: 0.034, local_range_scale: 1.28, wind_scale: 1.20 },
      },
    },
    nanally: {
      label: "Nanally (NTE)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
        { id: "skirt", label: "스커트·재킷", color: "#ffa85b" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.84, bend_stiffness: 0.18, damping: 0.034, local_range_scale: 1.22, wind_scale: 1.10 },
        skirt: { stiffness: 0.89, bend_stiffness: 0.24, damping: 0.040, local_range_scale: 1.22, wind_scale: 1.12 },
      },
    },
    chitose: {
      label: "Chitose (Stella Sora)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "롱 헤어", color: "#6aa9ff" },
        { id: "skirt", label: "스커트", color: "#ffa85b" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.83, bend_stiffness: 0.17, damping: 0.032, local_range_scale: 1.26, wind_scale: 1.14 },
        skirt: { stiffness: 0.89, bend_stiffness: 0.26, damping: 0.042, local_range_scale: 1.20, wind_scale: 1.10 },
      },
    },
    avywenna: {
      label: "Avywenna (Endfield)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
        { id: "skirt", label: "스커트", color: "#ffa85b" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.86, bend_stiffness: 0.22, damping: 0.036, local_range_scale: 1.12, wind_scale: 1.00 },
        skirt: { stiffness: 0.89, bend_stiffness: 0.24, damping: 0.040, local_range_scale: 1.22, wind_scale: 1.12 },
      },
    },
    tololo: {
      label: "Tololo (GFL2)",
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "롱 헤어", color: "#6aa9ff" },
        { id: "skirt", label: "재킷·하단", color: "#ffa85b" },
      ],
      rootBones: [],
      partOffsets: {
        hair: { stiffness: 0.82, bend_stiffness: 0.16, damping: 0.030, local_range_scale: 1.28, wind_scale: 1.15 },
        skirt: { stiffness: 0.90, bend_stiffness: 0.28, damping: 0.044, local_range_scale: 1.18, wind_scale: 1.08 },
      },
    },
  };

  function getBaseNumericDefaults() {
    const out = {
      stiffness: 0.90,
      lateral_stiffness: 0.72,
      shear_stiffness: 0.55,
      stretch_limit: 1.00,
      compression_limit: 1.00,
      stretch_stiffness: 0.95,
      allowed_stretch: 0.05,
      stretch_rigid_factor: 0.00,
      bend_stiffness: 0.28,
      bend_curvature: 1.00,
      bend_flatness: 0.00,
      bend_max_angle_deg: 120,
      stitch_stiffness: 0.65,
      allowed_stitch_distance: 0.02,
      local_range_scale: 1.00,
      local_range_max_cm: -1.0,
      local_range_stiffness: 0.25,
      min_normal_dist: -0.04,
      max_normal_dist: 0.08,
      normal_stiffness: 0.60,
      damping: 0.045,
      particle_friction: 0.40,
      particle_radius: 0.8,
      world_damp_loc: 0.35,
      world_damp_rot: 0.45,
      radius_scale: 1.00,
      wind_scale: 1.00,
      iterations: 3,
      substeps: 2,
      use_min_normal_dist: false,
      use_max_normal_dist: false,
      enable_standard: true,
      enable_stretch: true,
      enable_bend: true,
      enable_stitch: true,
      enable_local_range: true,
    };
    for (const s of SPRING_BOOL_SPECS) out[s.key] = Boolean(s.def);
    for (const s of BUILD_SETUP_SPECS) out[s.key] = s.def;
    for (const s of ADVANCED_SPECS) out[s.key] = s.def;
    return out;
  }

  const DETAIL_RANGE_ID = "mmd-detail-range";
  const DETAIL_PARTS = {
    ellen_campus: { tail: "꼬리", finup: "위 지느러미", findown: "아래 지느러미" },
    furina: { bangs: "앞머리", curl: "정수리 가닥" },
    firefly: { chestcloth: "가슴 천", handcloth: "손목 끈", armcloth_r_a: "팔 A", armcloth_r_b: "팔 B",
      armcloth_r_c: "팔 C", armcloth_r_d: "팔 D", armcloth_r_e: "팔 E" },
    kiana_hof: { armclothl: "왼팔 천", armclothr: "오른팔 천", cuffr: "오른팔 소매", frontcloth: "가슴 앞천" },
  };
  for (const [slug, labels] of Object.entries(DETAIL_PARTS)) {
    for (const [id, label] of Object.entries(labels)) {
      CHARACTER_CLOTH_SPECS[slug].parts.push({ id, label, color: "#ce9dff" });
    }
  }

  function detailTuning(slug, id) {
    if (slug === "furina" && id === "tail") {
      return { damping: .088, bend_stiffness: .26, wind_scale: .78, limit_angle: 72 };
    }
    if (!DETAIL_PARTS[slug]?.[id]) return null;
    const shaft = id === "tail";
    const fin = id.startsWith("fin");
    const reach = { bangs: .6, curl: 1.25, frontcloth: 2.6, chestcloth: 1.1, tail: 11, finup: 3.8, findown: 2.3 };
    return {
      stiffness: .96, local_range_stiffness: .85, bend_stiffness: shaft ? .72 : .62, damping: .095,
      local_range_scale: 1, local_range_max_cm: reach[id] ?? .95, enable_local_range: true,
      use_min_normal_dist: !shaft && !fin, min_normal_dist: 0, normal_stiffness: 1,
      wind_scale: shaft ? .65 : fin ? .68 : .42, limit_angle: shaft ? 26 : 18,
      world_damp_loc: .85, world_damp_rot: .85, particle_radius: .2,
    };
  }

  function makeSpec(slug, displayName) {
    if (CHARACTER_CLOTH_SPECS[slug]) return CHARACTER_CLOTH_SPECS[slug];
    return {
      label: displayName || slug,
      parts: [
        { id: "all", label: "전체" },
        { id: "hair", label: "헤어", color: "#6aa9ff" },
        { id: "cloth", label: "의상", color: "#56efda" },
        { id: "acc", label: "장식", color: "#ffa85b" },
      ],
      rootBones: [
        { name: "Hair_Root_01", meta: "hair" },
        { name: "Cloth_Root_01", meta: "cloth" },
        { name: "Acc_Root_01", meta: "acc" },
      ],
      partOffsets: {
        hair: { stiffness: 0.84, bend_stiffness: 0.20, damping: 0.032, local_range_scale: 1.15, wind_scale: 1.05 },
        cloth: { stiffness: 0.92, bend_stiffness: 0.36, damping: 0.056, local_range_scale: 0.92, wind_scale: 0.85 },
        acc: { stiffness: 0.88, bend_stiffness: 0.28, damping: 0.044, local_range_scale: 1.05, wind_scale: 0.95 },
      },
    };
  }

  function createDefaultPartState(baseDefaults, offsets) {
    return {
      enabled: true,
      params: { ...baseDefaults, ...(offsets || {}) },
      alphaCurve: sanitizeBaseCurve(DEFAULT_PARAGON_ALPHA_CURVE),
      rootBones: [],
    };
  }

  const ROOT_RANGE_ID = "mmd-root-range";
  const RANGE_KEY = "local_range_stiffness";
  const LONG_HAIR = new Set(["furina", "kiana_hof", "firefly", "hayakawa", "kiana", "mei", "camellya", "nanally", "chitose", "tololo"]);

  // A chain retains its structural constraints all the way to the tip.
  // Only the local pose spring fades out past the attachment.
  function fitParts(p, targets) {
    const spec = makeSpec(p.slug, p.displayName);
    const base = getBaseNumericDefaults();
    const long = (id) => id === "tail" || id === "wing" || (id === "hair" && LONG_HAIR.has(p.slug));
    if (targets.length) {
      let graph = p.customGraphs.find(g => g.id === ROOT_RANGE_ID);
      if (!graph) {
        if (p.customGraphs.length >= MAX_CUSTOM_GRAPHS) {
          setStatus("MMD Fit 적용에 그래프 한 칸이 필요합니다.");
          return false;
        }
        graph = { id: ROOT_RANGE_ID, name: "Distance · 뿌리 고정" };
        p.customGraphs.push(graph);
      }
      graph.curve = sanitizeCurve({ y_min: 0, y_max: 1, points: [
        { x: 0, y: 0.48 }, { x: 0.15, y: 0.32 }, { x: 0.32, y: 0 }, { x: 1, y: 0 }
      ] }, DEFAULT_PARAGON_ALPHA_CURVE);
    }
    if (targets.some(id => DETAIL_PARTS[p.slug]?.[id])) {
      let graph = p.customGraphs.find(g => g.id === DETAIL_RANGE_ID);
      if (!graph) {
        if (p.customGraphs.length >= MAX_CUSTOM_GRAPHS) {
          setStatus("형태 유지 그래프를 추가할 공간이 필요합니다.");
          return false;
        }
        graph = { id: DETAIL_RANGE_ID, name: "Distance · 형태 유지" };
        p.customGraphs.push(graph);
      }
      graph.curve = sanitizeCurve({ y_min: 0, y_max: 1, points: [
        { x: 0, y: .96 }, { x: .25, y: .78 }, { x: .65, y: .41 }, { x: 1, y: .16 }
      ] }, DEFAULT_PARAGON_ALPHA_CURVE);
    }
    for (const pid of targets) {
      const part = p.parts[pid];
      const offsets = spec.partOffsets?.[pid] || {};
      const garment = pid === "skirt";
      const train = pid === "tail" && p.slug === "kiana_hof";
      const tuning = pid === "cape"
        ? { damping: 0.075, bend_stiffness: 0.72, local_range_scale: 1.00,
            local_range_max_cm: 0.65, local_range_stiffness: 0.85, wind_scale: 0.50,
            use_min_normal_dist: true, min_normal_dist: 0, use_max_normal_dist: true,
            max_normal_dist: 0.03, normal_stiffness: 1, world_damp_loc: 0.85,
            world_damp_rot: 0.85, particle_radius: 0.2, limit_angle: 18 }
        : long(pid)
        ? { damping: train ? 0.10 : 0.078, bend_stiffness: train ? 0.48 : 0.38,
            world_damp_rot: 0.72, wind_scale: pid === "wing" ? 0.72 : pid === "tail" ? 0.8 : 1.04,
            limit_angle: train ? 75 : 68 }
        : garment
          ? { damping: 0.052, bend_stiffness: 0.25, local_range_stiffness: 0.055,
              wind_scale: 1.15, iterations: 4, particle_radius: p.slug === "hayakawa" ? 1.3 : 0.9 }
          : { damping: 0.05, local_range_stiffness: 0.14, wind_scale: 1.25, limit_angle: 62 };
      part.params = { ...base, ...offsets, ...tuning, ...detailTuning(p.slug, pid) };
      part.alphaCurve = sanitizeBaseCurve(DEFAULT_PARAGON_ALPHA_CURVE);
      part.rangeGraphId = DETAIL_PARTS[p.slug]?.[pid] ? DETAIL_RANGE_ID : ROOT_RANGE_ID;
    }
    p.activePreset = "MMD Fit";
    return true;
  }

  // Old saved profiles do not carry the shape curve for newly added parts.
  function restoreRangeGraphs(p, defaults) {
    for (const graph of defaults.customGraphs) {
      if (!Object.values(p.parts).some(part => part.rangeGraphId === graph.id)) continue;
      if (!p.customGraphs.some(g => g.id === graph.id)) p.customGraphs.push(graph);
    }
  }

  function curveId(p, key, pid = getCurveTargetKey()) {
    return key === RANGE_KEY ? (p.parts[pid]?.rangeGraphId ?? p.propCurveAssign[key]) : p.propCurveAssign[key];
  }

  function assignCurve(p, key, id) {
    if (key === RANGE_KEY) {
      for (const pid of getTargetParts()) p.parts[pid].rangeGraphId = id;
    } else p.propCurveAssign[key] = id;
  }


  function createCharacterProfile(slug, displayName) {
    const spec = makeSpec(slug, displayName);
    const base = getBaseNumericDefaults();
    const parts = {};
    for (const p of spec.parts) {
      if (p.id === "all") continue;
      parts[p.id] = createDefaultPartState(base, spec.partOffsets?.[p.id]);
    }
    const profile = {
      slug,
      displayName: displayName || spec.label,
      ezEnabled: true,
      activePreset: "Natural",
      allPartsMode: true,
      selectedParts: [],
      globalParams: { radius_scale: base.radius_scale },
      parts,
      baseGraphName: "움직임 조절 그래프",
      customGraphs: [],
      nextGraphSeq: 1,
      propCurveAssign: Object.fromEntries(SPRING_PROP_KEYS.map((k) => [k, "const"])),
      lastLinkedGraphId: {},
      status: "기본값 (Godot 전용)",
    };
    if (CHARACTER_CLOTH_SPECS[slug]) fitParts(profile, Object.keys(parts));
    return profile;
  }

  // Runtime state (strictly Godot-only; NEVER touches Blender)
  const profiles = new Map();
  const runtimeRootsBySlug = new Map();
  let activeSlug = "furina";
  let rootBonePopoverOpen = false;
  let dragCurveHandle = null;
  let dragCustomHandle = null;
  let multiDragBase = null;
  let paramMultiDragBase = null;
  let activeMarkerDrag = null;
  let multiMarkerDragSnap = null;
  const activeMarkerDragKeys = new Set();
  const selectedParamKeys = new Set();
  const selectedMarkers = new Set();
  let lastParamAnchorKey = null;
  let isBatchSyncingParams = false;
  let suppressNextToggleClickUntil = 0;

  // Shared Godot-only runtime simulation controls (never sent to Blender)
  const simLive = {
    motionMode: "idle_breeze",
    debugSimMesh: false,
    debugBones: false,
    debugColliders: false,
    windStrength: DEFAULT_WIND_STRENGTH,
    windAzDeg: DEFAULT_WIND_YAW,
    gravityScale: 1.0,
  };
  let onChangeCallback = null;
  let notifyTimer = null;
  let heatPreview = null;

  function previewGraph(graph = null) {
    heatPreview = graph;
    if (!simLive.debugSimMesh) {
      simLive.debugSimMesh = true;
      syncSimLiveBar();
    }
    setStatus("그래프 변경됨 · SimMesh 히트맵 표시 (Godot 전용)");
    notifyCurveChange();
  }

  function buildSimConfig(compact = false) {
    const p = curProfile();
    const partsOut = {};
    const curveLibrary = {};
    for (const pid of realPartIds()) {
      const ps = p.parts[pid];
      if (!ps) continue;
      const paramCurves = {};
      for (const key of SPRING_PROP_KEYS) {
        const id = curveId(p, key, pid);
        if (!id || id === "const") continue;
        const curve = id === "base" ? ps.alphaCurve : getMotionGraphCurveById(id);
        if (!curve) continue;
        paramCurves[key] = compact ? id : curve;
        if (compact && id !== "base") curveLibrary[id] = curve;
      }
      partsOut[pid] = {
        paramCurves,
        enabled: Boolean(ps.enabled),
        params: { ...ps.params },
        alphaCurve: ps.alphaCurve,
        // Preview custom graph values without changing the fixed/movable mask.
        heatPreview: heatPreview && p.customGraphs.includes(heatPreview) && getTargetParts().includes(pid)
          ? Array.from({ length: 33 }, (_, i) => evalAlphaCurve(i / 32, heatPreview.curve)) : [],
        rootBones: Array.isArray(ps.rootBones) ? ps.rootBones.slice() : [],
      };
    }
    // Share identical scalar values across parts for the PC GET request.
    const sharedParams = {};
    if (compact) {
      const parts = Object.values(partsOut);
      for (const [key, value] of Object.entries(parts[0]?.params || {})) {
        if (!parts.every(part => part.params[key] === value)) continue;
        sharedParams[key] = value;
        for (const part of parts) delete part.params[key];
      }
    }
    return {
      slug: p.slug,
      ezEnabled: Boolean(p.ezEnabled),
      enabled: Boolean(p.ezEnabled),
      motionMode: simLive.motionMode,
      debugSimMesh: Boolean(simLive.debugSimMesh),
      debugBones: Boolean(simLive.debugBones),
      debugColliders: Boolean(simLive.debugColliders),
      gravityScale: Number(simLive.gravityScale),
      wind: {
        strength: Number(simLive.windStrength),
        azimuth_deg: Number(simLive.windAzDeg),
      },
      globalParams: { ...p.globalParams },
      parts: partsOut,
      ...(compact ? { curveLibrary, sharedParams } : {}),
    };
  }

  // Publish one complete profile per frame, including multi-part and marker edits.
  function notifyChange(reason = "param", immediate = false) {
    if (typeof onChangeCallback !== "function") return;
    if (notifyTimer !== null) {
      if (!immediate) return;
      cancelAnimationFrame(notifyTimer);
      notifyTimer = null;
    }
    if (immediate) {
      onChangeCallback(buildSimConfig(), reason);
      return;
    }
    const slug = activeSlug;
    notifyTimer = requestAnimationFrame(() => {
      notifyTimer = null;
      if (slug === activeSlug) onChangeCallback(buildSimConfig(), reason);
    });
  }

  function notifyCurveChange() {
    notifyChange("alpha_curve");
  }

  function setWind(yawDegrees, strength) {
    const yaw = Number(yawDegrees);
    const magnitude = Number(strength);
    if (!Number.isFinite(yaw) || !Number.isFinite(magnitude)) return;
    simLive.windAzDeg = yaw >= -180 && yaw <= 180 ? yaw : ((yaw + 180) % 360 + 360) % 360 - 180;
    simLive.windStrength = Math.max(0, Math.min(3, magnitude));
    syncSimLiveBar();
    notifyChange("wind", true);
  }

  function syncSimLiveBar() {
    document.querySelectorAll("#ez-motion-tabs button[data-ez-motion]").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.ezMotion === simLive.motionMode);
    });
    const cs = document.getElementById("chk-ez-dbg-simmesh");
    const cb = document.getElementById("chk-ez-dbg-bones");
    const cc = document.getElementById("chk-ez-dbg-colliders");
    if (cs) cs.checked = Boolean(simLive.debugSimMesh);
    if (cb) cb.checked = Boolean(simLive.debugBones);
    if (cc) cc.checked = Boolean(simLive.debugColliders);
    const rw = document.getElementById("rng-ez-wind");
    const ow = document.getElementById("out-ez-wind");
    if (rw) {
      rw.max = "3";
      rw.value = String(simLive.windStrength);
    }
    if (ow) ow.textContent = Number(simLive.windStrength).toFixed(2);
    const ra = document.getElementById("rng-ez-wind-az");
    const oa = document.getElementById("out-ez-wind-az");
    if (ra) ra.value = String(simLive.windAzDeg);
    if (oa) oa.textContent = `${Math.round(simLive.windAzDeg)}°`;
    const rg = document.getElementById("rng-ez-grav");
    const og = document.getElementById("out-ez-grav");
    if (rg) rg.value = String(simLive.gravityScale);
    if (og) og.textContent = `${Number(simLive.gravityScale).toFixed(2)}×`;
  }

  function updateRuntimeBadge(stats) {
    if (stats?.slug && stats.partRoots && typeof stats.partRoots === "object") {
      const roots = Object.entries(stats.partRoots).flatMap(([meta, names]) => (
        Array.isArray(names) ? names.map((name) => ({ name, meta })) : []
      ));
      const previous = runtimeRootsBySlug.get(stats.slug);
      if (JSON.stringify(previous) !== JSON.stringify(roots)) {
        runtimeRootsBySlug.set(stats.slug, roots);
        if (stats.slug === activeSlug) renderRootBones();
      }
    }
    const el = document.getElementById("ez-sim-runtime-badge");
    if (!el) return;
    if (!stats || !stats.active) {
      delete el.dataset.tip;
      el.classList.remove("is-active");
      el.textContent = stats && stats.slug ? `미장착 (${stats.slug})` : "대기 (Godot 전용)";
      return;
    }
    el.classList.add("is-active");
    const hb = Number(stats.hairBones || 0);
    const sb = Number(stats.skirtBones || 0);
    const wb = Number(stats.wingBones || 0);
    const tail = Number(stats.tailBones || 0);
    const tb = Number(stats.totalBones || (hb + sb + wb + tail));
    const ct = Number(stats.collidersTotal || 0);
    const boxes = Number(stats.colliderBoxes || 0);
    const sphs = Number(stats.colliderSpheres || 0);
    const taps = Number(stats.colliderTapered || 0);
    const gp = stats.groundPlane ? "+지면" : "";
    const ms = Number.isFinite(Number(stats.lastSolveUs)) ? ` · ${(Number(stats.lastSolveUs) / 1000).toFixed(2)}ms` : "";
    const partTxt = curSpec().parts.filter(part => stats[part.id + "Bones"])
      .map(part => part.label + " " + stats[part.id + "Bones"]).join(", ");
    el.dataset.tip = `활성 ${tb}본(${partTxt}) · 충돌체 ${ct}(${sphs}구·${boxes}박스·${taps}테이퍼드${gp})${ms}`;
    el.textContent = `활성 · ${tb}본${ms}`;
  }

  function curProfile() {
    if (!profiles.has(activeSlug)) {
      const spec = makeSpec(activeSlug);
      profiles.set(activeSlug, createCharacterProfile(activeSlug, spec.label));
    }
    return profiles.get(activeSlug);
  }

  function curSpec() {
    return makeSpec(activeSlug, curProfile().displayName);
  }

  function realPartIds() {
    return curSpec().parts.filter((p) => p.id !== "all").map((p) => p.id);
  }

  function partMetaFor(pid) {
    return curSpec().parts.find((p) => p.id === pid) || { id: pid, label: pid };
  }

  function partLabelFor(pid) {
    return partMetaFor(pid).label || pid;
  }

  function partColorFor(pid) {
    const meta = partMetaFor(pid);
    if (meta.color) return meta.color;
    const ids = realPartIds();
    const idx = Math.max(0, ids.indexOf(pid));
    return PART_COLORS[idx % PART_COLORS.length];
  }

  function getTargetParts() {
    const p = curProfile();
    const all = realPartIds();
    if (p.allPartsMode || !p.selectedParts.length) return all;
    const valid = p.selectedParts.filter((id) => all.includes(id));
    return valid.length ? valid : all;
  }

  function getCurveTargetKey() {
    const targets = getTargetParts();
    return targets[0] || "hair";
  }

  function setStatus(txt) {
    const p = curProfile();
    p.status = txt;
    const el = document.getElementById("tuning-status");
    if (el) el.textContent = txt;
  }

  function markerKey(key, pid) {
    return `${key}::${pid}`;
  }

  function parseMarkerKey(mk) {
    const i = String(mk).indexOf("::");
    return i < 0 ? { key: mk, pid: "" } : { key: mk.slice(0, i), pid: mk.slice(i + 2) };
  }

  function isMarkerSelected(key, pid) {
    return selectedMarkers.has(markerKey(key, pid));
  }

  function clampRoundForKey(key, raw, ctrl) {
    const isInt = INT_PARAM_KEYS.has(key) || (ctrl && Number(ctrl.dec) === 0);
    const min = Number(ctrl?.min ?? -Infinity);
    const max = Number(ctrl?.max ?? Infinity);
    const v = Math.max(min, Math.min(max, Number(raw)));
    const dec = Number(ctrl?.dec ?? 2);
    return isInt ? Math.round(v) : Number(v.toFixed(Math.max(dec + 2, 4)));
  }

  function readSinglePartParam(pid, key) {
    const p = curProfile();
    if (key === "radius_scale") return p.globalParams.radius_scale;
    const ps = p.parts[pid];
    return ps ? ps.params[key] : getBaseNumericDefaults()[key];
  }

  function writeSinglePartParam(pid, key, val) {
    const p = curProfile();
    if (key === "radius_scale") {
      p.globalParams.radius_scale = val;
      notifyChange("param");
      return;
    }
    const ps = p.parts[pid];
    if (ps) {
      ps.params[key] = val;
      notifyChange("param");
    }
  }

  function computeStatsFromValues(targets, valuesByPart) {
    const vals = targets.map((pid) => Number(valuesByPart[pid])).filter(Number.isFinite);
    if (!vals.length) return { mean: 0, mixed: false };
    const mean = vals.reduce((a, b) => a + b, 0) / vals.length;
    const mixed = vals.some((v) => Math.abs(v - vals[0]) > 1e-4);
    return { mean, mixed };
  }

  function aggregatePartsParam(key, kind = "number") {
    const targets = getTargetParts();
    if (key === "radius_scale") {
      return { value: curProfile().globalParams.radius_scale, mixed: false, valuesByPart: {} };
    }
    const valuesByPart = {};
    for (const pid of targets) {
      valuesByPart[pid] = readSinglePartParam(pid, key);
    }
    if (kind === "bool") {
      const vals = targets.map((pid) => Boolean(valuesByPart[pid]));
      const allTrue = vals.every(Boolean);
      const allFalse = vals.every((v) => !v);
      return { value: allTrue || (!allFalse && vals[0]), mixed: !allTrue && !allFalse, valuesByPart };
    }
    if (kind === "select") {
      const vals = targets.map((pid) => String(valuesByPart[pid]));
      const mixed = vals.some((v) => v !== vals[0]);
      return { value: vals[0], mixed, valuesByPart };
    }
    const { mean, mixed } = computeStatsFromValues(targets, valuesByPart);
    return { value: mean, mixed, valuesByPart };
  }

  function formatMixedTooltip(key, agg, dec) {
    const entries = Object.entries(agg?.valuesByPart || {});
    if (entries.length <= 1) return "";
    const partsTxt = entries.map(([pid, v]) => `${partLabelFor(pid)} ${Number(v).toFixed(dec)}`).join(" · ");
    return `평균 ${Number(agg.value).toFixed(dec)} (${partsTxt}) — 색상 마커 드래그: 개별 조절 / 바 드래그: 비율 증감 / 직접 입력: 동일값 적용`;
  }

  function buildMarkersFromMap(key, targets, valuesByPart, fallbackVal) {
    if (targets.length <= 1) return [];
    return targets.map((pid) => ({
      pid,
      label: partLabelFor(pid),
      color: partColorFor(pid),
      value: Number.isFinite(Number(valuesByPart[pid])) ? Number(valuesByPart[pid]) : Number(fallbackVal),
      selected: isMarkerSelected(key, pid),
    }));
  }

  function computeHeadroomFraction(nextVal, baseMean, min, max) {
    if (nextVal >= baseMean && max - baseMean > 1e-9) return (nextVal - baseMean) / (max - baseMean);
    if (nextVal < baseMean && baseMean - min > 1e-9) return -((baseMean - nextVal) / (baseMean - min));
    return 0;
  }

  function applyHeadroomFraction(base, min, max, move) {
    if (move >= 0) return base + move * (max - base);
    return base + move * (base - min);
  }

  function captureDragBase(key, ctrl) {
    const targets = getTargetParts();
    if (targets.length <= 1) {
      multiDragBase = null;
      return;
    }
    const baseByPart = {};
    for (const pid of targets) {
      baseByPart[pid] = Number(readSinglePartParam(pid, key));
    }
    const { mean } = computeStatsFromValues(targets, baseByPart);
    multiDragBase = { key, targets: targets.slice(), baseByPart, baseMean: mean, min: Number(ctrl.min), max: Number(ctrl.max) };
  }

  function captureParamDragSnapshot(driverKey, driverCtrl) {
    const targets = getTargetParts();
    const driverAgg = aggregatePartsParam(driverKey, "number");
    const peers = [];
    for (const pk of selectedParamKeys) {
      if (pk === driverKey) continue;
      const ent = getControlEntry(pk);
      if (!ent || !ent.ctrl || !ent.ctrl.inp || ent.ctrl.type === "checkbox" || ent.ctrl.type === "select") continue;
      const agg = aggregatePartsParam(pk, "number");
      peers.push({
        key: pk,
        ctrl: ent.ctrl,
        isGlobal: ent.isGlobalOnly,
        min: Number(ent.ctrl.min),
        max: Number(ent.ctrl.max),
        dec: Number(ent.ctrl.dec),
        baseMean: Number(agg.value),
        baseByPart: { ...agg.valuesByPart },
      });
    }
    paramMultiDragBase = {
      driver: { key: driverKey, baseMean: Number(driverAgg.value), min: Number(driverCtrl.min), max: Number(driverCtrl.max) },
      targets: targets.slice(),
      peers,
    };
  }

  function bindDragBaseEvents(map) {
    for (const [k, obj] of Object.entries(map || {})) {
      if (!obj || !obj.inp || obj.type === "checkbox" || obj.type === "select") continue;
      obj.inp.addEventListener("pointerdown", () => {
        captureDragBase(k, obj);
        if (selectedParamKeys.size > 1 && selectedParamKeys.has(k)) {
          captureParamDragSnapshot(k, obj);
        }
      });
      const clearBase = () => { multiDragBase = null; paramMultiDragBase = null; };
      obj.inp.addEventListener("pointerup", clearBase);
      obj.inp.addEventListener("pointercancel", clearBase);
    }
  }

  const markerHandlersCache = new Map();
  function makeMarkerHandlers(key, ctrl) {
    if (markerHandlersCache.has(key)) return markerHandlersCache.get(key);
    const valToFrac = (v, pc) => {
      const min = Number(pc.min), max = Number(pc.max);
      const span = max - min;
      return span > 1e-9 && Number.isFinite(Number(v)) ? Math.max(0, Math.min(1, (Number(v) - min) / span)) : 0.5;
    };
    const snapVal = (pk, raw, pc) => {
      const min = Number(pc.min), max = Number(pc.max), step = Number(pc.step);
      let v = Number(raw);
      if (step > 0 && Number.isFinite(step)) v = min + Math.round((v - min) / step) * step;
      return clampRoundForKey(pk, Math.max(min, Math.min(max, v)), pc);
    };
    const runMultiStep = (snap, deltaFrac, driverKey, driverPid, fallbackVal) => {
      let driverNext = fallbackVal;
      for (const [pk, rowSnap] of snap.rows.entries()) {
        for (const item of rowSnap.items) {
          const nextFrac = Math.max(0, Math.min(1, item.baseFrac + deltaFrac));
          const nextVal = snapVal(pk, rowSnap.min + nextFrac * (rowSnap.max - rowSnap.min), rowSnap.ctrl);
          rowSnap.valuesByPart[item.pid] = nextVal;
          writeSinglePartParam(item.pid, pk, nextVal);
          if (pk === driverKey && item.pid === driverPid) driverNext = nextVal;
          const nKey = NORMAL_KEY_BY_PROP[pk];
          if (nKey) writeSinglePartParam(item.pid, nKey, true);
        }
        const { mean, mixed } = computeStatsFromValues(rowSnap.targets, rowSnap.valuesByPart);
        rowSnap.ctrl.inp.value = String(mean);
        rowSnap.ctrl.setVal(mean);
        rowSnap.ctrl.row.classList.toggle("is-mixed", mixed);
        rowSnap.ctrl.val.title = formatMixedTooltip(pk, { value: mean, mixed, valuesByPart: rowSnap.valuesByPart }, rowSnap.dec);
        rowSnap.ctrl.setPartMarkers?.(buildMarkersFromMap(pk, rowSnap.targets, rowSnap.valuesByPart, mean));
      }
      return driverNext;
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
            const agg = aggregatePartsParam(pk, "number");
            const valuesByPart = {};
            for (const t of targets) valuesByPart[t] = Number(agg.valuesByPart?.[t] ?? agg.value ?? info.ctrl.min ?? 0);
            const items = info.pids.map((ppid) => ({ pid: ppid, baseFrac: valToFrac(valuesByPart[ppid], info.ctrl) }));
            rows.set(pk, { ctrl: info.ctrl, min: Number(info.ctrl.min), max: Number(info.ctrl.max), dec: Number(info.ctrl.dec), targets: targets.slice(), valuesByPart, items });
            activeMarkerDragKeys.add(pk);
          }
          if (rows.size > 0) {
            activeMarkerDrag = null;
            multiMarkerDragSnap = { driverKey: key, driverPid: pid, startFrac: meta?.startFrac ?? valToFrac(startVal, ctrl), count: selectedMarkers.size, rows };
            return;
          }
        }
        const agg = aggregatePartsParam(key, "number");
        const valuesByPart = {};
        for (const t of targets) valuesByPart[t] = Number(agg.valuesByPart?.[t] ?? agg.value ?? ctrl.min ?? 0);
        multiMarkerDragSnap = null;
        activeMarkerDragKeys.add(key);
        activeMarkerDrag = { key, pid, ctrl, targets: targets.slice(), valuesByPart };
      },
      onChange(pid, rawVal, meta) {
        if (multiMarkerDragSnap && multiMarkerDragSnap.driverKey === key && multiMarkerDragSnap.driverPid === pid) {
          const driverNext = runMultiStep(multiMarkerDragSnap, Number(meta?.deltaFrac ?? 0), key, pid, rawVal);
          setStatus("변경됨 (Godot 전용)");
          return { label: `${multiMarkerDragSnap.count}개 포인트 · ${partLabelFor(pid)}`, valText: Number(driverNext).toFixed(ctrl.dec) };
        }
        if (!activeMarkerDrag || activeMarkerDrag.key !== key) handlers.onStart(pid, rawVal, meta);
        const drag = activeMarkerDrag;
        if (!drag) return null;
        const nextVal = clampRoundForKey(key, rawVal, ctrl);
        drag.valuesByPart[pid] = nextVal;
        writeSinglePartParam(pid, key, nextVal);
        const { mean, mixed } = computeStatsFromValues(drag.targets, drag.valuesByPart);
        ctrl.inp.value = String(mean);
        ctrl.setVal(mean);
        ctrl.row.classList.toggle("is-mixed", mixed);
        ctrl.val.title = formatMixedTooltip(key, { value: mean, mixed, valuesByPart: drag.valuesByPart }, ctrl.dec);
        ctrl.setPartMarkers?.(buildMarkersFromMap(key, drag.targets, drag.valuesByPart, mean));
        setStatus("변경됨 (Godot 전용)");
        return null;
      },
      onEnd(pid, rawVal, meta) {
        if (multiMarkerDragSnap && multiMarkerDragSnap.driverKey === key && multiMarkerDragSnap.driverPid === pid) {
          runMultiStep(multiMarkerDragSnap, Number(meta?.deltaFrac ?? 0), key, pid, rawVal);
          multiMarkerDragSnap = null;
          activeMarkerDragKeys.clear();
          syncParamSelectionUI();
          return;
        }
        const drag = activeMarkerDrag;
        if (drag && drag.key === key) {
          const finalVal = clampRoundForKey(key, rawVal, ctrl);
          drag.valuesByPart[pid] = finalVal;
          writeSinglePartParam(pid, key, finalVal);
          const { mean, mixed } = computeStatsFromValues(drag.targets, drag.valuesByPart);
          ctrl.inp.value = String(mean);
          ctrl.setVal(mean);
          ctrl.row.classList.toggle("is-mixed", mixed);
          ctrl.val.title = formatMixedTooltip(key, { value: mean, mixed, valuesByPart: drag.valuesByPart }, ctrl.dec);
          ctrl.setPartMarkers?.(buildMarkersFromMap(key, drag.targets, drag.valuesByPart, mean));
        }
        activeMarkerDrag = null;
        activeMarkerDragKeys.clear();
        syncParamSelectionUI();
      },
    };
    markerHandlersCache.set(key, handlers);
    return handlers;
  }

  function applyPatchToTargets(patch, pidOverride = null) {
    const targets = pidOverride && pidOverride !== "all" ? [pidOverride] : getTargetParts();
    for (const pid of targets) {
      for (const [k, v] of Object.entries(patch)) {
        writeSinglePartParam(pid, k, v);
      }
    }
    setStatus("변경됨 (Godot 전용)");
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
      if (!paramMultiDragBase || paramMultiDragBase.driver.key !== key) captureParamDragSnapshot(key, ctrl);
      if (!paramMultiDragBase) return;
      const { driver, targets, peers } = paramMultiDragBase;
      const move = computeHeadroomFraction(val, driver.baseMean, driver.min, driver.max);
      for (const peer of peers) {
        if (peer.isGlobal) {
          const nextG = clampRoundForKey(peer.key, applyHeadroomFraction(peer.baseMean, peer.min, peer.max, move), peer.ctrl);
          peer.ctrl.inp.value = String(nextG);
          peer.ctrl.setVal(nextG);
          curProfile().globalParams[peer.key] = nextG;
          continue;
        }
        const nextByPart = {};
        for (const pid of targets) {
          const b = peer.baseByPart[pid] ?? peer.baseMean;
          const next = clampRoundForKey(peer.key, applyHeadroomFraction(b, peer.min, peer.max, move), peer.ctrl);
          nextByPart[pid] = next;
          writeSinglePartParam(pid, peer.key, next);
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
    const val = clampRoundForKey(key, rawVal, ctrl);
    if (isGlobalOnly) {
      curProfile().globalParams[key] = val;
      if (ctrl?.setVal) ctrl.setVal(val);
      setStatus("변경됨 (Godot 전용)");
      if (mode === "direct") propagateBatchNumericEdit(key, val, mode, ctrl);
      notifyChange("param");
      return;
    }
    const targets = getTargetParts();
    if (mode === "direct" || targets.length <= 1) {
      if (!isBatchSyncingParams) multiDragBase = null;
      const nextMap = {};
      for (const pid of targets) {
        nextMap[pid] = val;
        writeSinglePartParam(pid, key, val);
      }
      if (targets.length > 1) {
        ctrl?.row?.classList?.toggle("is-mixed", false);
        ctrl?.setPartMarkers?.(buildMarkersFromMap(key, targets, nextMap, val), makeMarkerHandlers(key, ctrl));
        if (ctrl?.val) ctrl.val.title = formatMixedTooltip(key, { value: val, mixed: false, valuesByPart: nextMap }, ctrl.dec);
      }
      if (ctrl?.setVal) ctrl.setVal(val);
      setStatus("변경됨 (Godot 전용)");
      if (mode === "direct") propagateBatchNumericEdit(key, val, mode, ctrl);
      notifyChange("param");
      return;
    }
    if (!multiDragBase || multiDragBase.key !== key) captureDragBase(key, ctrl);
    const M = multiDragBase ? multiDragBase.baseMean : val;
    const min = Number(ctrl.min), max = Number(ctrl.max);
    const nextByPart = {};
    for (const pid of targets) {
      const b = multiDragBase ? multiDragBase.baseByPart[pid] : val;
      let next = val;
      if (multiDragBase) {
        if (val >= M && max - M > 1e-6) next = b + ((val - M) / (max - M)) * (max - b);
        else if (val < M && M - min > 1e-6) next = b - ((M - val) / (M - min)) * (b - min);
      }
      next = clampRoundForKey(key, next, ctrl);
      nextByPart[pid] = next;
      writeSinglePartParam(pid, key, next);
    }
    const { mean, mixed } = computeStatsFromValues(targets, nextByPart);
    ctrl?.row?.classList?.toggle("is-mixed", mixed);
    ctrl?.setPartMarkers?.(buildMarkersFromMap(key, targets, nextByPart, mean), makeMarkerHandlers(key, ctrl));
    if (ctrl?.val) ctrl.val.title = formatMixedTooltip(key, { value: mean, mixed, valuesByPart: nextByPart }, ctrl.dec);
    if (ctrl?.setVal) ctrl.setVal(val);
    setStatus("변경됨 (Godot 전용)");
  }

  // Mount Spring Groups, Build Setup, Advanced Settings
  const { inputs: ezInputs, boolControls: springBoolControls, toggles: springToggles, normalToggles, propSelects, propGraphToggles, propMiniCanvases } = buildSpringGroups(
    "ez-sliders",
    EZ_SLIDERS,
    SPRING_GROUPS,
    (k, v, mode = "drag") => handleNumericEdit(k, v, mode, ezInputs[k], k === "radius_scale"),
    (toggleKey, enabled) => applyPatchToTargets({ [toggleKey]: Boolean(enabled) }),
    (normalKey, enabled, pidOverride = null) => applyPatchToTargets({ [normalKey]: Boolean(enabled) }, pidOverride),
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
          applyPatchToTargets({ [pk]: val });
        }
        return;
      }
      applyPatchToTargets({ [boolKey]: val });
    }
  );
  const buildControls = buildBuildSetupGroup("ez-sliders", BUILD_SETUP_SPECS, (k, v, mode = "drag") => {
    const ctrl = buildControls[k];
    if (ctrl && ctrl.type === "range") handleNumericEdit(k, v, mode, ctrl, false);
    else if (ctrl && ctrl.type === "checkbox") applyPatchToTargets({ [k]: Boolean(v) });
    else applyPatchToTargets({ [k]: (k === "fixed_vertex_alpha" || k === "pin_mode") ? Math.round(Number(v)) : v });
  });
  const advControls = buildAdvancedGroup("ez-sliders", ADVANCED_SPECS, (k, v, mode = "drag") => {
    const ctrl = advControls[k];
    if (ctrl && ctrl.type === "range") handleNumericEdit(k, v, mode, ctrl, false);
    else if (ctrl && ctrl.type === "checkbox") applyPatchToTargets({ [k]: Boolean(v) });
    else applyPatchToTargets({ [k]: k === "simulation_method" ? Math.round(Number(v)) : v });
  });

  bindDragBaseEvents(ezInputs);
  bindDragBaseEvents(buildControls);
  bindDragBaseEvents(advControls);

  function getControlEntry(key) {
    if (ezInputs[key]) return { ctrl: ezInputs[key], isGlobalOnly: key === "radius_scale" };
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
      for (const mk of selectedMarkers) {
        const { key: pk, pid: ppid } = parseMarkerKey(mk);
        uKeys.add(pk);
        if (!uPartSet.has(ppid)) { uPartSet.add(ppid); uParts.push(ppid); }
        const v = Number(readSinglePartParam(ppid, pk));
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

  function clearSelectedParams() {
    selectedParamKeys.clear();
    selectedMarkers.clear();
    lastParamAnchorKey = null;
    paramMultiDragBase = null;
    multiMarkerDragSnap = null;
    syncParamSelectionUI();
  }

  function applyBatchValueToSelectedMarkers(rawStr) {
    if (!selectedMarkers.size) return false;
    const clean = String(rawStr ?? "").trim().replace(/^avg\s*/i, "");
    const parsed = Number(clean);
    if (clean === "" || !Number.isFinite(parsed)) return false;
    const targets = getTargetParts();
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
      const nextVal = clampRoundForKey(pk, parsed, info.ctrl);
      const valuesByPart = {};
      for (const t of targets) valuesByPart[t] = Number(readSinglePartParam(t, pk));
      for (const ppid of info.pids) {
        valuesByPart[ppid] = nextVal;
        writeSinglePartParam(ppid, pk, nextVal);
        const nKey = NORMAL_KEY_BY_PROP[pk];
        if (nKey) writeSinglePartParam(ppid, nKey, true);
      }
      const { mean, mixed } = computeStatsFromValues(targets, valuesByPart);
      info.ctrl.inp.value = String(mean);
      info.ctrl.setVal(mean);
      info.ctrl.row.classList.toggle("is-mixed", mixed);
      info.ctrl.val.title = formatMixedTooltip(pk, { value: mean, mixed, valuesByPart }, info.ctrl.dec);
      info.ctrl.setPartMarkers?.(buildMarkersFromMap(pk, targets, valuesByPart, mean));
    }
    setStatus("일괄 적용됨 (Godot 전용)");
    syncParamSelectionUI();
    return true;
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
      if (hitMarkers.size === 0) {
        for (const row of getSelectableParamRows()) {
          const r = row.getBoundingClientRect();
          if (r.right >= left && r.left <= left + width && r.bottom >= top && r.top <= top + height) {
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
      if (ev.type === "pointercancel") return;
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
        if (ds.fromTrack && !rHits.size) {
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
        if (selectedMarkers.size > 0) { selectedMarkers.clear(); syncParamSelectionUI(); return; }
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
            for (let i = Math.min(iA, iB); i <= Math.max(iA, iB); i++) selectedParamKeys.add(rows[i].dataset.key);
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
        if (Math.abs(ev.clientX - thumbX) <= (ev.pointerType === "touch" ? 11 : 5)) return;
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
      const p = curProfile();
      for (const pk of selectedParamKeys) {
        if (!SPRING_PROP_KEYS.includes(pk)) continue;
        const lastId = p.lastLinkedGraphId[pk];
        const targetId = (lastId === "base" || p.customGraphs.some((g) => g.id === lastId)) ? lastId : "base";
        assignCurve(p, pk, targetId);
        p.lastLinkedGraphId[pk] = targetId;
        syncPropCurveRowUI(pk);
      }
      notifyChange("param_curve"); setStatus("그래프 연결됨 (Godot 전용)");
    });
    document.getElementById("btn-param-sel-graph-off")?.addEventListener("click", () => {
      const p = curProfile();
      for (const pk of selectedParamKeys) {
        if (!SPRING_PROP_KEYS.includes(pk)) continue;
        assignCurve(p, pk, "const");
        syncPropCurveRowUI(pk);
      }
      notifyChange("param_curve"); setStatus("상수 전환됨 (Godot 전용)");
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

  // Motion Regulation Graphs
  function sanitizeBaseCurve(curve) {
    return sanitizeCurve({ ...curve, y_min: 0, y_max: 1 }, DEFAULT_PARAGON_ALPHA_CURVE);
  }

  function getActiveCurve() {
    const p = curProfile();
    const key = getCurveTargetKey();
    return p.parts[key]?.alphaCurve || sanitizeBaseCurve(DEFAULT_PARAGON_ALPHA_CURVE);
  }

  function setActiveCurve(cv) {
    const p = curProfile();
    const safe = sanitizeBaseCurve(cv);
    for (const pid of getTargetParts()) {
      if (p.parts[pid]) p.parts[pid].alphaCurve = safe;
    }
    previewGraph();
    return safe;
  }

  function getMotionGraphCurveById(gid) {
    if (gid === "base") return getActiveCurve();
    const found = curProfile().customGraphs.find((g) => g.id === gid);
    return found ? found.curve : null;
  }

  function handleSpecsForCount(n) {
    if (n === 4) return [["F", "#ff5f6d"], ["1", "#ffa85b"], ["2", "#ffda47"], ["L", "#56efda"]];
    if (n === 5) return [["F", "#ff5f6d"], ["1", "#ffa85b"], ["2", "#ffda47"], ["3", "#a3e635"], ["L", "#56efda"]];
    return [["F", "#ff5f6d"], ["M", "#ffda47"], ["L", "#56efda"]];
  }

  function formatCurveReadout(cv) {
    const safe = sanitizeCurve(cv);
    const meta = curveRangeMeta(safe);
    const specs = handleSpecsForCount(safe.points.length);
    const parts = safe.points.map((pt, i) => `${specs[i][0]}(${Math.round(pt.x * 100)}%,${formatCurveY(pt.y, safe, true)})`);
    return `[${meta.label}] ${safe.points.length}pt · ${parts.join(" · ")}`;
  }

  function syncGraphControlButtons(rangeSegEl, ptsSegEl, hintEl, cv) {
    const safe = sanitizeCurve(cv);
    const meta = curveRangeMeta(safe);
    const nPts = safe.points.length;
    rangeSegEl?.querySelectorAll("button[data-range]").forEach((b) => {
      const active = b.dataset.range === meta.id;
      b.classList.toggle("active", active);
      b.setAttribute("aria-pressed", String(active));
    });
    ptsSegEl?.querySelectorAll("button[data-pts]").forEach((b) => {
      const active = Number(b.dataset.pts) === nPts;
      b.classList.toggle("active", active);
      b.setAttribute("aria-pressed", String(active));
    });
    if (hintEl) {
      const specs = handleSpecsForCount(nPts);
      hintEl.title = `그래프 조절점 드래그: ${specs.map(([lbl]) => lbl).join(" · ")} (${nPts}개)`;
      hintEl.textContent = "";
    }
  }

  function drawActiveHandleBadge(ctx, hx, hyPx, text, color, canvasW, canvasH) {
    ctx.save();
    ctx.font = "700 9.5px ui-monospace, monospace";
    const tw = ctx.measureText(text).width + 10;
    const th = 16;
    const bx = Math.max(4, Math.min(canvasW - tw - 4, hx - tw * 0.5));
    let by = hyPx - th - 11;
    if (by < 2) by = Math.min(canvasH - th - 2, hyPx + 12);
    ctx.fillStyle = "rgba(8, 16, 28, 0.94)";
    ctx.strokeStyle = color;
    ctx.lineWidth = 1;
    ctx.beginPath();
    if (ctx.roundRect) ctx.roundRect(bx, by, tw, th, 4); else ctx.rect(bx, by, tw, th);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = "#eef7ff";
    ctx.textAlign = "center";
    ctx.fillText(text, bx + tw * 0.5, by + 11.2);
    ctx.restore();
  }

  function drawMotionCurveOnCanvas(canvas, cv, activeHandleIdx = null, { showNodes = false, pad = { l: 38, r: 14, t: 14, b: 20 } } = {}) {
    if (!canvas) return "";
    const safe = sanitizeCurve(cv);
    const meta = curveRangeMeta(safe);
    const ctx = canvas.getContext("2d");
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
    if (showNodes) {
      ctx.textAlign = "left";
      ctx.fillStyle = "#ff8591";
      ctx.fillText("고정(뿌리)", pad.l + 4, 12);
      ctx.textAlign = "right";
      ctx.fillStyle = "#56efda";
      ctx.fillText("자유(끝단)", pad.l + pw - 2, 12);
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
    ctx.lineWidth = showNodes ? 3 : 2.6;
    ctx.stroke();

    if (showNodes) {
      const rows = 8;
      for (let r = 0; r < rows; r++) {
        const t = r / (rows - 1);
        const [dx, dy] = toXY(t, evalAlphaCurve(t, safe));
        const locked = (r === 0) || (t <= safe.fixed_end + 0.002);
        ctx.fillStyle = locked ? "#ff5f6d" : "#56efda";
        ctx.strokeStyle = "#08101a";
        ctx.lineWidth = 1.5;
        ctx.beginPath(); ctx.arc(dx, dy, 3.6, 0, Math.PI * 2); ctx.fill(); ctx.stroke();
      }
    }

    const specs = handleSpecsForCount(safe.points.length);
    for (let i = 0; i < safe.points.length; i++) {
      const pt = safe.points[i];
      const [lbl, col] = specs[i];
      const [hx, hyPx] = toXY(pt.x, pt.y);
      ctx.fillStyle = col;
      ctx.strokeStyle = "#071019";
      ctx.lineWidth = 1.8;
      ctx.beginPath(); ctx.arc(hx, hyPx, activeHandleIdx === i ? 9 : 7.5, 0, Math.PI * 2); ctx.fill(); ctx.stroke();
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

  function drawMiniCurveOnCanvas(canvas, cv) {
    if (!canvas || !cv) return;
    const safe = sanitizeCurve(cv);
    const ctx = canvas.getContext("2d");
    const w = canvas.width, h = canvas.height;
    const pad = { l: 4, r: 4, t: 3, b: 3 };
    const pw = w - pad.l - pad.r, ph = h - pad.t - pad.b;
    const toXY = (t, y) => [pad.l + t * pw, pad.t + (1.0 - y) * ph];
    ctx.clearRect(0, 0, w, h);
    ctx.fillStyle = "#0a1320";
    ctx.fillRect(0, 0, w, h);
    const grad = ctx.createLinearGradient(pad.l, 0, pad.l + pw, 0);
    grad.addColorStop(0, "#ff5f6d");
    grad.addColorStop(0.5, "#ffda47");
    grad.addColorStop(1, "#56efda");
    ctx.beginPath();
    for (let i = 0; i <= 32; i++) {
      const t = i / 32;
      const [px, py] = toXY(t, evalAlphaCurve(t, safe));
      if (i === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
    }
    ctx.strokeStyle = grad;
    ctx.lineWidth = 2;
    ctx.stroke();
  }

  function syncPropCurveRowUI(key) {
    const p = curProfile();
    const gid = curveId(p, key) || "const";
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
    const p = curProfile();
    for (const key of SPRING_PROP_KEYS) {
      const gid = curveId(p, key);
      if (!gid || gid === "const") continue;
      drawMiniCurveOnCanvas(propMiniCanvases[key], getMotionGraphCurveById(gid) || getActiveCurve());
    }
  }

  function updateAddGraphButton() {
    const btn = document.getElementById("btn-add-motion-graph");
    if (!btn) return;
    const len = curProfile().customGraphs.length;
    btn.textContent = `+ 그래프 추가 (${len}/${MAX_CUSTOM_GRAPHS})`;
    btn.disabled = len >= MAX_CUSTOM_GRAPHS;
  }

  function refreshPropCurveDropdowns() {
    const p = curProfile();
    const validIds = new Set(["const", "base", ...p.customGraphs.map((g) => g.id)]);
    for (const key of SPRING_PROP_KEYS) {
      if (!validIds.has(p.propCurveAssign[key])) p.propCurveAssign[key] = "const";
      const sel = propSelects[key];
      if (sel) {
        sel.replaceChildren();
        const optBase = document.createElement("option");
        optBase.value = "base";
        optBase.textContent = p.baseGraphName;
        sel.appendChild(optBase);
        for (const g of p.customGraphs) {
          const og = document.createElement("option");
          og.value = g.id;
          og.textContent = g.name;
          sel.appendChild(og);
        }
        if (curveId(p, key) !== "const") sel.value = curveId(p, key);
      }
      syncPropCurveRowUI(key);
    }
    updateAddGraphButton();
  }

  function setPropCurveAssign(propKey, graphId) {
    if (!SPRING_PROP_KEYS.includes(propKey)) return false;
    const p = curProfile();
    const valid = graphId === "const" || graphId === "base" || p.customGraphs.some((g) => g.id === graphId);
    const nextId = valid ? graphId : "const";
    const batchKeys = (selectedParamKeys.size > 1 && selectedParamKeys.has(propKey))
      ? Array.from(selectedParamKeys).filter((k) => SPRING_PROP_KEYS.includes(k))
      : [propKey];
    for (const k of batchKeys) {
      assignCurve(p, k, nextId);
      if (nextId !== "const") p.lastLinkedGraphId[k] = nextId;
      syncPropCurveRowUI(k);
    }
    notifyChange("param_curve"); setStatus("그래프 연결 변경 (Godot 전용)");
    return true;
  }

  function togglePropCurveLink(propKey, nextLinked) {
    if (!SPRING_PROP_KEYS.includes(propKey)) return false;
    const p = curProfile();
    const batchKeys = (selectedParamKeys.size > 1 && selectedParamKeys.has(propKey))
      ? Array.from(selectedParamKeys).filter((k) => SPRING_PROP_KEYS.includes(k))
      : [propKey];
    if (!nextLinked) {
      for (const k of batchKeys) {
        assignCurve(p, k, "const");
        syncPropCurveRowUI(k);
      }
      notifyChange("param_curve"); setStatus("상수 전환됨 (Godot 전용)");
      return true;
    }
    for (const k of batchKeys) {
      const lastId = p.lastLinkedGraphId[k];
      const targetId = (lastId === "base" || p.customGraphs.some((g) => g.id === lastId)) ? lastId : "base";
      assignCurve(p, k, targetId);
      p.lastLinkedGraphId[k] = targetId;
      syncPropCurveRowUI(k);
    }
    notifyChange("param_curve"); setStatus("그래프 연결됨 (Godot 전용)");
    return true;
  }

  const alphaCanvas = document.getElementById("alpha-curve-canvas");
  const alphaReadout = document.getElementById("alpha-curve-readout");
  function drawAlphaCurve() {
    if (!alphaCanvas) return;
    const cv = getActiveCurve();
    const text = drawMotionCurveOnCanvas(alphaCanvas, cv, dragCurveHandle, { showNodes: true, pad: { l: 38, r: 16, t: 18, b: 24 } });
    if (alphaReadout) alphaReadout.textContent = text;
    syncGraphControlButtons(
      null,
      document.getElementById("alpha-curve-pts"),
      document.getElementById("alpha-curve-hint"),
      cv
    );
    const p = curProfile();
    const targets = getTargetParts();
    const pLbl = document.getElementById("alpha-curve-part");
    if (pLbl) pLbl.textContent = p.allPartsMode ? "전체(대표)" : (targets.length > 1 ? `${targets.length}개 부위` : partLabelFor(targets[0]));
    redrawPropMiniCanvases();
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
      readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, best);
    });
    canvas.addEventListener("pointermove", (ev) => {
      if (!dragCustomHandle || dragCustomHandle.id !== g.id) return;
      const [cx, cy] = getXY(ev);
      const [t, y] = xyTo(cx, cy);
      const cv = sanitizeCurve(g.curve);
      const pts = cv.points.map((pt) => ({ ...pt }));
      const idx = dragCustomHandle.handle;
      const minX = idx === 0 ? 0.0 : pts[idx - 1].x + 0.02;
      const maxX = idx === pts.length - 1 ? 1.0 : pts[idx + 1].x - 0.02;
      pts[idx].x = Math.max(minX, Math.min(maxX, t));
      pts[idx].y = Math.max(0.0, Math.min(1.0, y));
      g.curve = sanitizeCurve({ ...cv, points: pts, point_count: pts.length }, cv);
      readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, idx);
      redrawPropMiniCanvases();
      previewGraph(g);
    });
    const endDrag = () => {
      if (!dragCustomHandle || dragCustomHandle.id !== g.id) return;
      dragCustomHandle = null;
      readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null);
      redrawPropMiniCanvases();
    };
    canvas.addEventListener("pointerup", endDrag);
    canvas.addEventListener("pointercancel", endDrag);
  }

  function renderMotionGraphsList() {
    const list = document.getElementById("motion-graphs-list");
    if (!list) return;
    const p = curProfile();
    list.replaceChildren();
    for (const g of p.customGraphs) {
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
      nameInp.addEventListener("input", () => {
        g.name = nameInp.value.trim() || "움직임 조절 그래프";
        refreshPropCurveDropdowns();
      });
      const actions = document.createElement("div");
      actions.className = "graph-hdr-actions";
      const rmBtn = document.createElement("button");
      rmBtn.type = "button";
      rmBtn.className = "btn small-btn";
      rmBtn.dataset.graphRemove = g.id;
      rmBtn.textContent = "삭제";
      rmBtn.addEventListener("click", () => {
        p.customGraphs = p.customGraphs.filter((it) => it.id !== g.id);
        if (heatPreview === g) previewGraph();
        else notifyChange("param_curve");
        for (const k of SPRING_PROP_KEYS) if (p.propCurveAssign[k] === g.id) p.propCurveAssign[k] = "const";
        for (const part of Object.values(p.parts)) if (part.rangeGraphId === g.id) part.rangeGraphId = "const";
        renderMotionGraphsList();
        refreshPropCurveDropdowns();
      });
      actions.appendChild(rmBtn);
      hdr.append(nameInp, actions);

      const ctrlBar = document.createElement("div");
      ctrlBar.className = "graph-controls-bar";
      const rGrp = document.createElement("div");
      rGrp.className = "graph-ctrl-group";
      const rLbl = document.createElement("span"); rLbl.className = "graph-ctrl-lbl"; rLbl.textContent = "범위";
      const rSeg = document.createElement("div"); rSeg.className = "seg graph-range-seg"; rSeg.dataset.graphRange = g.id;
      const pGrp = document.createElement("div");
      pGrp.className = "graph-ctrl-group";
      const pLbl = document.createElement("span"); pLbl.className = "graph-ctrl-lbl"; pLbl.textContent = "포인트";
      const pSeg = document.createElement("div"); pSeg.className = "seg graph-pts-seg"; pSeg.dataset.graphPts = g.id;

      const canvas = document.createElement("canvas");
      canvas.className = "motion-graph-canvas";
      canvas.width = 420;
      canvas.height = 132;
      canvas.dataset.graphCanvas = g.id;
      const readout = document.createElement("div");
      readout.className = "alpha-readout mono";
      const pRow = document.createElement("div");
      pRow.className = "curve-presets-row";
      const seg = document.createElement("div"); seg.className = "seg";
      const hint = document.createElement("small"); hint.className = "curve-hint";

      for (const rp of GRAPH_RANGE_PRESETS) {
        const b = document.createElement("button");
        b.type = "button"; b.dataset.range = rp.id; b.textContent = rp.label;
        b.addEventListener("click", () => {
          g.curve = setCurveRange(g.curve, rp.id);
          readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null);
          syncGraphControlButtons(rSeg, pSeg, hint, g.curve);
          redrawPropMiniCanvases();
          previewGraph(g);
        });
        rSeg.appendChild(b);
      }
      for (const cnt of GRAPH_POINT_COUNTS) {
        const b = document.createElement("button");
        b.type = "button"; b.dataset.pts = String(cnt); b.textContent = String(cnt);
        b.addEventListener("click", () => {
          g.curve = resampleCurvePoints(g.curve, cnt);
          readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null);
          syncGraphControlButtons(rSeg, pSeg, hint, g.curve);
          redrawPropMiniCanvases();
          previewGraph(g);
        });
        pSeg.appendChild(b);
      }
      for (const [cpKey, cpLabel] of [["default", "기본"], ["root_lock", "뿌리 고정"], ["free_sway", "자유 찰랑"], ["strong_lock", "강한 고정"], ["linear", "선형"]]) {
        const b = document.createElement("button");
        b.type = "button"; b.textContent = cpLabel;
        b.addEventListener("click", () => {
          const preset = cpKey === "default" ? DEFAULT_PARAGON_ALPHA_CURVE : CURVE_PRESETS[cpKey];
          const next = resampleCurvePoints(sanitizeCurve(preset, g.curve), g.curve.points.length);
          g.curve = setCurveRange(next, g.curve.y_min, g.curve.y_max);
          readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null);
          syncGraphControlButtons(rSeg, pSeg, hint, g.curve);
          redrawPropMiniCanvases();
          previewGraph(g);
        });
        seg.appendChild(b);
      }
      rGrp.append(rLbl, rSeg);
      pGrp.append(pLbl, pSeg);
      ctrlBar.append(rGrp, pGrp);
      pRow.append(seg, hint);
      card.append(hdr, ctrlBar, canvas, readout, pRow);
      list.appendChild(card);
      readout.textContent = drawMotionCurveOnCanvas(canvas, g.curve, null);
      syncGraphControlButtons(rSeg, pSeg, hint, g.curve);
      bindCustomGraphCanvas(g, canvas, readout);
    }
    updateAddGraphButton();
  }

  function addMotionGraph() {
    const p = curProfile();
    if (p.customGraphs.length >= MAX_CUSTOM_GRAPHS) return null;
    const id = `g${p.nextGraphSeq++}`;
    const item = {
      id,
      name: `움직임 조절 그래프 ${p.customGraphs.length + 2}`,
      curve: sanitizeCurve(getActiveCurve(), DEFAULT_PARAGON_ALPHA_CURVE),
    };
    p.customGraphs.push(item);
    renderMotionGraphsList();
    refreshPropCurveDropdowns();
    setStatus("커스텀 그래프 추가됨");
    return item;
  }

  function wireBaseCurveControls() {
    document.getElementById("alpha-graph-name")?.addEventListener("input", (ev) => {
      curProfile().baseGraphName = ev.target.value.trim() || "움직임 조절 그래프";
      refreshPropCurveDropdowns();
    });
    document.getElementById("btn-add-motion-graph")?.addEventListener("click", addMotionGraph);
    document.getElementById("alpha-curve-range")?.remove();
    document.querySelectorAll("#alpha-curve-pts button[data-pts]").forEach((btn) => {
      btn.addEventListener("click", () => {
        setActiveCurve(resampleCurvePoints(getActiveCurve(), Number(btn.dataset.pts)));
        drawAlphaCurve();
      });
    });
    document.querySelectorAll("#alpha-curve-presets button[data-cp]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const cpKey = btn.dataset.cp;
        const cur = getActiveCurve();
        const preset = cpKey === "default" ? DEFAULT_PARAGON_ALPHA_CURVE : CURVE_PRESETS[cpKey];
        if (!preset) return;
        const next = resampleCurvePoints(sanitizeCurve(preset, cur), cur.points.length);
        setActiveCurve(next);
        drawAlphaCurve();
      });
    });
    if (!alphaCanvas) return;
    const pad = { l: 38, r: 16, t: 18, b: 24 };
    const getXY = (ev) => {
      const rect = alphaCanvas.getBoundingClientRect();
      return [
        ((ev.clientX - rect.left) / Math.max(1, rect.width)) * alphaCanvas.width,
        ((ev.clientY - rect.top) / Math.max(1, rect.height)) * alphaCanvas.height,
      ];
    };
    const toXY = (t, y) => [pad.l + t * (alphaCanvas.width - pad.l - pad.r), pad.t + (1 - y) * (alphaCanvas.height - pad.t - pad.b)];
    const xyTo = (cx, cy) => [
      Math.max(0, Math.min(1, (cx - pad.l) / (alphaCanvas.width - pad.l - pad.r))),
      Math.max(0, Math.min(1, 1 - (cy - pad.t) / (alphaCanvas.height - pad.t - pad.b))),
    ];
    alphaCanvas.addEventListener("pointerdown", (ev) => {
      const [cx, cy] = getXY(ev);
      const cv = sanitizeCurve(getActiveCurve());
      let best = null, bestD = 26;
      for (let i = 0; i < cv.points.length; i++) {
        const [px, py] = toXY(cv.points[i].x, cv.points[i].y);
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
      const [cx, cy] = getXY(ev);
      const [t, y] = xyTo(cx, cy);
      const cv = sanitizeCurve(getActiveCurve());
      const pts = cv.points.map((pt) => ({ ...pt }));
      const idx = dragCurveHandle;
      const minX = idx === 0 ? 0.0 : pts[idx - 1].x + 0.02;
      const maxX = idx === pts.length - 1 ? 1.0 : pts[idx + 1].x - 0.02;
      pts[idx].x = Math.max(minX, Math.min(maxX, t));
      pts[idx].y = Math.max(0.0, Math.min(1.0, y));
      setActiveCurve({ ...cv, points: pts, point_count: pts.length });
      drawAlphaCurve();
    });
    const endDrag = () => {
      if (dragCurveHandle === null) return;
      dragCurveHandle = null;
      drawAlphaCurve();
    };
    alphaCanvas.addEventListener("pointerup", endDrag);
    alphaCanvas.addEventListener("pointercancel", endDrag);
  }

  // Root Bone Popover
  function setRootBonePopoverOpen(open) {
    rootBonePopoverOpen = Boolean(open);
    const pop = document.getElementById("root-bone-popover");
    const trig = document.getElementById("btn-root-bones-toggle");
    if (pop) pop.hidden = !rootBonePopoverOpen;
    if (trig) trig.setAttribute("aria-expanded", String(rootBonePopoverOpen));
    if (rootBonePopoverOpen) renderRootBones();
  }

  function renderRootBones() {
    const p = curProfile();
    const targets = getTargetParts();
    const roots = (runtimeRootsBySlug.get(activeSlug) || curSpec().rootBones)
      .filter((root) => targets.includes(root.meta));
    const primary = p.parts[targets[0]];
    const bones = primary ? primary.rootBones : [];
    const summaryEl = document.getElementById("root-bone-summary");
    if (summaryEl) {
      summaryEl.textContent = bones.length ? `커스텀 ${bones.length}개` : `기본 본 (${roots.length})`;
    }
    const chipsEl = document.getElementById("root-bone-chips");
    if (chipsEl) {
      chipsEl.replaceChildren();
      const shown = bones.slice(0, 4);
      for (const bName of shown) {
        const chip = document.createElement("span");
        chip.className = "root-bone-chip";
        const lbl = document.createTextNode(bName);
        const rm = document.createElement("button");
        rm.type = "button";
        rm.textContent = "×";
        rm.setAttribute("aria-label", `${bName} 제거`);
        rm.addEventListener("click", () => setRootBones(bones.filter((x) => x !== bName)));
        chip.append(lbl, rm);
        chipsEl.appendChild(chip);
      }
      if (bones.length > 4) {
        const more = document.createElement("span");
        more.className = "root-bone-chip is-more";
        more.textContent = `+${bones.length - 4}`;
        chipsEl.appendChild(more);
      }
    }
    const optsEl = document.getElementById("root-bone-options");
    if (optsEl) {
      optsEl.replaceChildren();
      for (const item of roots) {
        const lbl = document.createElement("label");
        lbl.className = "root-bone-opt";
        const chk = document.createElement("input");
        chk.type = "checkbox";
        chk.checked = bones.includes(item.name);
        chk.addEventListener("change", () => {
          const next = chk.checked ? Array.from(new Set([...bones, item.name])) : bones.filter((x) => x !== item.name);
          setRootBones(next);
        });
        const nameTxt = document.createTextNode(item.name);
        const meta = document.createElement("span");
        meta.className = "rb-meta";
        meta.textContent = item.meta;
        lbl.append(chk, nameTxt, meta);
        optsEl.appendChild(lbl);
      }
    }
  }

  function setRootBones(nextList) {
    const p = curProfile();
    const clean = Array.isArray(nextList) ? Array.from(new Set(nextList)) : [];
    for (const pid of getTargetParts()) {
      if (p.parts[pid]) p.parts[pid].rootBones = clean.slice();
    }
    setStatus("뿌리 본 변경됨 (Godot 전용)");
    renderRootBones();
    notifyChange("root_bones", true);
  }

  // Part Bar Rendering
  function renderPartBar() {
    const p = curProfile();
    const spec = curSpec();
    const seg = document.getElementById("cloth-part");
    if (!seg) return;
    seg.replaceChildren();
    for (const part of spec.parts) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.dataset.part = part.id;
      const isAll = part.id === "all";
      const isActive = isAll ? p.allPartsMode : (!p.allPartsMode && p.selectedParts.includes(part.id));
      const color = isAll ? "" : partColorFor(part.id);
      if (color) btn.style.setProperty("--part-color", color);
      btn.classList.toggle("active", isActive);
      btn.classList.toggle("is-color-active", !isAll && (p.allPartsMode || isActive));
      btn.classList.toggle("is-color-multi", !isAll && isActive && p.selectedParts.length > 1);
      btn.classList.toggle("is-disabled-part", !isAll && p.parts[part.id] && !p.parts[part.id].enabled);
      btn.setAttribute("aria-pressed", String(isActive));
      if (!isAll) {
        const dot = document.createElement("span");
        dot.className = "part-dot";
        dot.setAttribute("aria-hidden", "true");
        btn.appendChild(dot);
      }
      btn.appendChild(document.createTextNode(part.label));
      btn.addEventListener("click", (ev) => {
        if (isAll) {
          p.allPartsMode = true;
          p.selectedParts = [];
        } else if (ev.ctrlKey || ev.metaKey || ev.shiftKey) {
          if (p.allPartsMode) {
            p.allPartsMode = false;
            p.selectedParts = [part.id];
          } else if (p.selectedParts.includes(part.id)) {
            p.selectedParts = p.selectedParts.filter((id) => id !== part.id);
            if (!p.selectedParts.length) p.allPartsMode = true;
          } else {
            p.selectedParts.push(part.id);
          }
        } else if (!p.allPartsMode && p.selectedParts.includes(part.id) && p.selectedParts.length === 1) {
          p.allPartsMode = true;
          p.selectedParts = [];
        } else if (!p.allPartsMode && p.selectedParts.length >= 1) {
          // Clicking additional part toggles multi-select cleanly so users can compare lanes easily without modifier keys
          if (p.selectedParts.includes(part.id)) {
            p.selectedParts = p.selectedParts.filter((id) => id !== part.id);
            if (!p.selectedParts.length) p.allPartsMode = true;
          } else {
            p.selectedParts.push(part.id);
          }
        } else {
          p.allPartsMode = false;
          p.selectedParts = [part.id];
        }
        clearSelectedParams();
        syncAll();
      });
      attachTooltip(btn, `부위: ${part.label}`, isAll
        ? "모든 클로스/헤어 부위를 동시에 선택합니다. 색깔 마커를 개별 드래그하거나 슬라이더 바를 드래그해 비율 증감할 수 있습니다."
        : `${part.label} 부위를 토글 선택합니다. 여러 부위를 선택하면 슬라이더가 비겹침 다중 색상 레인으로 펼쳐집니다.`);
      seg.appendChild(btn);
    }

    const targets = getTargetParts();
    const badge = document.getElementById("part-badge");
    const ezLbl = document.getElementById("ez-part-lbl");
    const badgeTxt = p.allPartsMode
      ? `전체 (${targets.length}부위)`
      : (targets.length === 1 ? partLabelFor(targets[0]) : `${targets.length}개 부위`);
    if (badge) badge.textContent = badgeTxt;
    if (ezLbl) ezLbl.textContent = badgeTxt;

    const chkPart = document.getElementById("chk-part-enabled");
    if (chkPart) {
      const vals = targets.map((pid) => Boolean(p.parts[pid]?.enabled));
      chkPart.checked = vals.every(Boolean);
      chkPart.indeterminate = !vals.every(Boolean) && vals.some(Boolean);
    }
  }

  function syncSliders() {
    const targets = getTargetParts();
    for (const [k, obj] of Object.entries(ezInputs)) {
      if (activeMarkerDragKeys.has(k) || (activeMarkerDrag && activeMarkerDrag.key === k)) continue;
      const agg = aggregatePartsParam(k, "number");
      if (agg.value !== undefined && Number.isFinite(Number(agg.value))) {
        obj.inp.value = String(agg.value);
        obj.setVal(agg.value);
      }
      const markers = targets.length > 1 ? buildMarkersFromMap(k, targets, agg.valuesByPart, agg.value) : [];
      obj.setPartMarkers?.(markers, makeMarkerHandlers(k, obj));
      obj.row.classList.toggle("is-mixed", Boolean(agg.mixed));
      obj.val.title = markers.length > 1 ? formatMixedTooltip(k, agg, obj.dec) : "";
    }
    for (const tk of SPRING_TOGGLE_KEYS) {
      const tObj = springToggles[tk];
      if (!tObj) continue;
      const agg = aggregatePartsParam(tk, "bool");
      tObj.btn.setAttribute("aria-pressed", String(agg.value));
      tObj.btn.textContent = agg.mixed ? "혼합" : (agg.value ? "ON" : "OFF");
      tObj.btn.classList.toggle("is-mixed", agg.mixed);
      tObj.groupEl.classList.toggle("is-off", !agg.value && !agg.mixed);
    }
    for (const [nk, obj] of Object.entries(normalToggles)) {
      const agg = aggregatePartsParam(nk, "bool");
      obj.btn.setAttribute("aria-pressed", String(agg.value));
      obj.row.classList.toggle("is-off", !agg.value && !agg.mixed);
      obj.row.classList.toggle("is-mixed", agg.mixed);
    }
    for (const specMap of [springBoolControls, buildControls, advControls]) {
      for (const [ak, ctrl] of Object.entries(specMap || {})) {
        if (ctrl.type === "checkbox") {
          const agg = aggregatePartsParam(ak, "bool");
          ctrl.inp.checked = agg.value;
          ctrl.inp.indeterminate = agg.mixed;
          ctrl.val.textContent = agg.mixed ? "혼합" : (agg.value ? "ON" : "OFF");
          ctrl.row.classList.toggle("is-mixed", agg.mixed);
        } else if (ctrl.type === "select") {
          const agg = aggregatePartsParam(ak, "select");
          ctrl.inp.value = String(agg.value);
          ctrl.val.textContent = agg.mixed ? "혼합" : String(agg.value);
          ctrl.row.classList.toggle("is-mixed", agg.mixed);
        } else if (ctrl.inp) {
          if (activeMarkerDragKeys.has(ak) || (activeMarkerDrag && activeMarkerDrag.key === ak)) continue;
          const agg = aggregatePartsParam(ak, "number");
          ctrl.inp.value = String(agg.value);
          ctrl.setVal(agg.value);
          const markers = targets.length > 1 ? buildMarkersFromMap(ak, targets, agg.valuesByPart, agg.value) : [];
          ctrl.setPartMarkers?.(markers, makeMarkerHandlers(ak, ctrl));
          ctrl.row.classList.toggle("is-mixed", Boolean(agg.mixed));
          ctrl.val.title = markers.length > 1 ? formatMixedTooltip(ak, agg, ctrl.dec) : "";
        }
      }
    }
  }

  function syncToolbarUi() {
    const p = curProfile();
    const charPill = document.getElementById("ez-char-pill");
    if (charPill) { charPill.textContent = p.slug; charPill.title = p.displayName; }
    const chkEz = document.getElementById("chk-ez-enabled");
    if (chkEz) chkEz.checked = Boolean(p.ezEnabled);
    document.querySelectorAll("#cloth-presets button[data-preset]").forEach((btn) => {
      btn.classList.toggle("active", btn.dataset.preset === p.activePreset);
    });
    const statusEl = document.getElementById("tuning-status");
    if (statusEl) statusEl.textContent = p.status;
    const baseNameInp = document.getElementById("alpha-graph-name");
    if (baseNameInp && document.activeElement !== baseNameInp) baseNameInp.value = p.baseGraphName;
  }

  function syncAll() {
    syncToolbarUi();
    syncSimLiveBar();
    renderPartBar();
    renderRootBones();
    syncSliders();
    renderMotionGraphsList();
    refreshPropCurveDropdowns();
    drawAlphaCurve();
    syncParamSelectionUI();
  }

  // Persistence (localStorage per character slug)
  function saveProfileToStorage() {
    const p = curProfile();
    try {
      const payload = {
        version: 1,
        savedAt: new Date().toISOString(),
        ezEnabled: p.ezEnabled,
        activePreset: p.activePreset,
        globalParams: p.globalParams,
        parts: p.parts,
        baseGraphName: p.baseGraphName,
        customGraphs: p.customGraphs,
        nextGraphSeq: p.nextGraphSeq,
        propCurveAssign: p.propCurveAssign,
      };
      localStorage.setItem(STORAGE_PREFIX + p.slug, JSON.stringify(payload));
      setStatus(`저장됨 (${new Date().toLocaleTimeString("ko-KR", { hour: "2-digit", minute: "2-digit", second: "2-digit" })})`);
      return true;
    } catch {
      setStatus("저장 실패");
      return false;
    }
  }

  function loadProfileFromStorage() {
    const p = curProfile();
    try {
      const raw = localStorage.getItem(STORAGE_PREFIX + p.slug);
      if (!raw) {
        setStatus("저장 데이터 없음");
        return false;
      }
      const data = JSON.parse(raw);
      if (typeof data.ezEnabled === "boolean") p.ezEnabled = data.ezEnabled;
      if (typeof data.activePreset === "string") p.activePreset = data.activePreset;
      if (data.globalParams && typeof data.globalParams === "object") {
        Object.assign(p.globalParams, data.globalParams);
      }
      if (data.parts && typeof data.parts === "object") {
        for (const pid of realPartIds()) {
          if (!data.parts[pid]) continue;
          p.parts[pid].rangeGraphId = data.parts[pid].rangeGraphId;
          if (typeof data.parts[pid].enabled === "boolean") p.parts[pid].enabled = data.parts[pid].enabled;
          if (data.parts[pid].params && typeof data.parts[pid].params === "object") {
            Object.assign(p.parts[pid].params, data.parts[pid].params);
          }
          if (data.parts[pid].alphaCurve) {
            p.parts[pid].alphaCurve = sanitizeBaseCurve(data.parts[pid].alphaCurve);
          }
          if (Array.isArray(data.parts[pid].rootBones)) {
            p.parts[pid].rootBones = data.parts[pid].rootBones.slice();
          }
        }
      }
      if (typeof data.baseGraphName === "string") p.baseGraphName = data.baseGraphName;
      if (Array.isArray(data.customGraphs)) {
        p.customGraphs = data.customGraphs.slice(0, MAX_CUSTOM_GRAPHS).map((g) => ({
          id: String(g.id),
          name: String(g.name || "움직임 조절 그래프"),
          curve: sanitizeCurve(g.curve, DEFAULT_PARAGON_ALPHA_CURVE),
        }));
      }
      if (Number.isFinite(Number(data.nextGraphSeq))) p.nextGraphSeq = Math.max(1, Number(data.nextGraphSeq));
      if (data.propCurveAssign && typeof data.propCurveAssign === "object") {
        for (const k of SPRING_PROP_KEYS) {
          if (typeof data.propCurveAssign[k] === "string") p.propCurveAssign[k] = data.propCurveAssign[k];
        }
      }
      restoreRangeGraphs(p, createCharacterProfile(p.slug, p.displayName));
      setStatus("로드됨 (Godot 전용)");
      syncAll();
      notifyChange("load", true);
      return true;
    } catch {
      setStatus("로드 실패");
      return false;
    }
  }

  function applyPreset(name) {
    if (name === "MMD Fit") {
      const p = curProfile();
      if (!fitParts(p, getTargetParts())) return false;
      simLive.gravityScale = 1;
      simLive.windStrength = DEFAULT_WIND_STRENGTH;
      setStatus("MMD Fit · 캐릭터별 추천값 적용");
      syncAll();
      notifyChange("preset", true);
      return true;
    }
    const preset = PARAGON_CLOTH_PRESETS[name];
    if (!preset) return false;
    const p = curProfile();
    const fromFit = p.activePreset === "MMD Fit";
    p.activePreset = name;
    const { wind_strength, gravity_scale, ...clothPatch } = preset;
    if (Number.isFinite(Number(wind_strength))) simLive.windStrength = Number(wind_strength);
    if (Number.isFinite(Number(gravity_scale))) simLive.gravityScale = Number(gravity_scale);
    for (const pid of getTargetParts()) {
      const part = p.parts[pid];
      if (!part) continue;
      if (part.rangeGraphId === ROOT_RANGE_ID || fromFit) {
        part.rangeGraphId = "const";
        part.params = { ...getBaseNumericDefaults(), ...curSpec().partOffsets?.[pid] };
      }
      Object.assign(part.params, clothPatch);
      if (DETAIL_PARTS[p.slug]?.[pid]) {
        Object.assign(part.params, detailTuning(p.slug, pid));
        part.rangeGraphId = DETAIL_RANGE_ID;
      }
    }
    if (DETAIL_PARTS[p.slug]) restoreRangeGraphs(p, createCharacterProfile(p.slug, p.displayName));
    setStatus(`프리셋: ${name}`);
    syncAll();
    notifyChange("preset", true);
    return true;
  }

  function resetAll() {
    const prev = curProfile();
    profiles.set(activeSlug, createCharacterProfile(prev.slug, prev.displayName));
    simLive.motionMode = "idle_breeze";
    simLive.windStrength = DEFAULT_WIND_STRENGTH;
    simLive.windAzDeg = DEFAULT_WIND_YAW;
    simLive.gravityScale = 1.0;
    clearSelectedParams();
    try { localStorage.removeItem(STORAGE_PREFIX + activeSlug); } catch {}
    setStatus("기본값 리셋 (Godot 전용)");
    syncAll();
    notifyChange("reset", true);
  }

  function resetSelectedParts() {
    const p = curProfile();
    const spec = curSpec();
    const defaults = createCharacterProfile(p.slug, spec.label);
    for (const pid of getTargetParts()) {
      p.parts[pid] = defaults.parts[pid];
    }
    restoreRangeGraphs(p, defaults);
    clearSelectedParams();
    setStatus("부위 리셋 (Godot 전용)");
    syncAll();
    notifyChange("reset", true);
  }

  // Toolbar bindings + tooltips
  document.querySelectorAll("#cloth-presets button[data-preset]").forEach((btn) => {
    const name = btn.dataset.preset;
    if (PRESET_TOOLTIPS[name]) attachTooltip(btn, `프리셋: ${name}`, PRESET_TOOLTIPS[name]);
    btn.addEventListener("click", () => applyPreset(name));
  });
  document.querySelectorAll("#ez-motion-tabs button[data-ez-motion]").forEach((btn) => {
    btn.addEventListener("click", () => {
      simLive.motionMode = btn.dataset.ezMotion || "idle_breeze";
      syncSimLiveBar();
      notifyChange("motion", true);
    });
  });
  document.getElementById("chk-ez-dbg-simmesh")?.addEventListener("change", (ev) => {
    simLive.debugSimMesh = Boolean(ev.target.checked);
    notifyChange("debug", true);
  });
  document.getElementById("chk-ez-dbg-bones")?.addEventListener("change", (ev) => {
    simLive.debugBones = Boolean(ev.target.checked);
    notifyChange("debug", true);
  });
  document.getElementById("chk-ez-dbg-colliders")?.addEventListener("change", (ev) => {
    simLive.debugColliders = Boolean(ev.target.checked);
    notifyChange("debug", true);
  });
  document.getElementById("rng-ez-wind")?.addEventListener("input", (ev) => {
    setWind(simLive.windAzDeg, ev.target.value);
  });
  document.getElementById("rng-ez-wind-az")?.addEventListener("input", (ev) => {
    setWind(ev.target.value, simLive.windStrength);
  });
  document.getElementById("rng-ez-grav")?.addEventListener("input", (ev) => {
    simLive.gravityScale = Number(ev.target.value);
    syncSimLiveBar();
    notifyChange("gravity");
  });
  document.getElementById("chk-ez-enabled")?.addEventListener("change", (ev) => {
    curProfile().ezEnabled = Boolean(ev.target.checked);
    setStatus(ev.target.checked ? "EzCloth ON (Godot 전용)" : "EzCloth OFF");
    notifyChange("enabled", true);
  });
  document.getElementById("btn-reset-cloth")?.addEventListener("click", resetSelectedParts);
  document.getElementById("btn-cloth-save")?.addEventListener("click", saveProfileToStorage);
  document.getElementById("btn-cloth-load")?.addEventListener("click", loadProfileFromStorage);
  document.getElementById("btn-cloth-reset-all")?.addEventListener("click", resetAll);
  document.getElementById("chk-part-enabled")?.addEventListener("change", (ev) => {
    const enabled = Boolean(ev.target.checked);
    for (const pid of getTargetParts()) {
      if (curProfile().parts[pid]) curProfile().parts[pid].enabled = enabled;
    }
    setStatus(enabled ? "부위 활성 (Godot 전용)" : "부위 비활성");
    renderPartBar();
    notifyChange("part_enabled", true);
  });
  document.getElementById("btn-reset-part")?.addEventListener("click", resetSelectedParts);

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

  // Icon Catalog Modal (33 params x 5 candidates = 165 SVGs)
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
        const total = filtered.length * 5;
        statsEl.textContent = q || activeGroupFilter !== "all"
          ? `${filtered.length}/${SI.CATALOG.length}종 × 5 = ${total}`
          : `${SI.CATALOG.length}종 × 5후보 = ${SI.CATALOG.length * 5}`;
      }
      listEl.innerHTML = "";
      if (!filtered.length) {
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

          const meta = document.createElement("div");
          meta.className = "icon-cat-meta";
          const metaTop = document.createElement("div");
          metaTop.className = "icon-cat-meta-top";
          const activePrev = document.createElement("div");
          activePrev.className = "icon-cat-active-preview";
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

          titles.title = PROPERTY_TOOLTIPS[entry.key] || entry.label;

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
          meta.append(metaTop, metaBtns);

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
    modalEl.addEventListener("click", (ev) => { if (ev.target === modalEl) closeModal(); });
    document.addEventListener("keydown", (ev) => {
      if (ev.key === "Escape" && !modalEl.hidden) {
        ev.preventDefault();
        ev.stopPropagation();
        closeModal();
      }
    }, true);
    searchEl?.addEventListener("input", () => { searchQuery = searchEl.value; renderCatalog(); });
    batchEl?.querySelectorAll("button[data-batch-style]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const idx = Number(btn.dataset.batchStyle);
        if (!(idx >= 1 && idx <= 5)) return;
        SI.applyStyleToAll(idx);
        refreshAppliedSpringIcons();
        renderCatalog();
        showToast(`전체 ${SI.CATALOG.length}종에 후보 #${idx} (${SI.CANDIDATE_STYLES[idx - 1]?.label || ""}) 일괄 적용됨`);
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
    pasteCancelBtn?.addEventListener("click", () => { if (pastePanel) pastePanel.hidden = true; });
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
        if (pasteStatusEl) { pasteStatusEl.textContent = res.error || "적용 실패"; pasteStatusEl.classList.add("is-err"); }
        showToast(res.error || "적용 실패", true);
        return;
      }
      refreshAppliedSpringIcons();
      renderCatalog();
      const okMsg = res.mode === "svg-single"
        ? `${SI.BY_KEY[res.targetKey]?.label || res.targetKey}에 ${res.matchedIndex ? "후보 #" + res.matchedIndex : "커스텀 SVG"} 적용됨`
        : `${res.appliedCount}개 아이콘 항목 적용 완료 (${res.mode})`;
      if (pasteStatusEl) { pasteStatusEl.classList.remove("is-err"); pasteStatusEl.textContent = okMsg; }
      showToast(okMsg);
    });
    resetBtn?.addEventListener("click", () => {
      SI.resetAll();
      refreshAppliedSpringIcons();
      renderCatalog();
      showToast("모든 스프링 파라미터 아이콘이 후보 #1로 복원됨");
    });

    return { open: openModal, close: closeModal, refresh: () => { refreshAppliedSpringIcons(); if (!modalEl.hidden) renderCatalog(); } };
  }

  // Initialize
  initParamMultiSelect();
  wireBaseCurveControls();
  iconCatalogApi = initIconCatalog();
  refreshAppliedSpringIcons();
  syncAll();

  window.EzClothUI = {
    setCharacter(slug, displayName) {
      if (!slug) return;
      if (slug !== activeSlug && notifyTimer !== null) {
        cancelAnimationFrame(notifyTimer);
        notifyTimer = null;
      }
      activeSlug = slug;
      if (!profiles.has(slug)) {
        profiles.set(slug, createCharacterProfile(slug, displayName));
      } else if (displayName) {
        profiles.get(slug).displayName = displayName;
      }
      clearSelectedParams();
      setRootBonePopoverOpen(false);
      syncAll();
    },
    getState() {
      const p = curProfile();
      return {
        slug: p.slug,
        displayName: p.displayName,
        godotOnly: true,
        blenderApplied: false,
        ezEnabled: p.ezEnabled,
        activePreset: p.activePreset,
        allPartsMode: p.allPartsMode,
        selectedParts: p.selectedParts.slice(),
        targetParts: getTargetParts(),
        customGraphCount: p.customGraphs.length,
        status: p.status,
      };
    },
    applyPreset,
    setWind,
    setOnChange(fn) {
      onChangeCallback = typeof fn === "function" ? fn : null;
    },
    getSimConfig: buildSimConfig,
    setRuntimeStats: updateRuntimeBadge,
    openIconCatalog: () => iconCatalogApi?.open(),
    closeIconCatalog: () => iconCatalogApi?.close(),
  };
})();
