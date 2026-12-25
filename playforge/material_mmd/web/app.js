(() => {
  const COL_LABELS = {
    cicitoon: "CiciToon",
    mihoyo_official: "miHoYo 공식",
    hi3_swimsuit: "HI3 수영복",
    nocturne_mobile: "Nocturne Mobile",
    external_mmd: "외부 MMD",
  };
  const VIEW_MODES = ["albedo", "lighting", "detail", "lit"];
  const VIEW_MODE_LABELS = {
    albedo: "Albedo Only",
    lighting: "Lighting Only",
    detail: "Detail Lighting",
    lit: "Final Lit",
  };

  const FT_PRESETS = {
    0: { ftSkin: false, ftNMode: 0, ftNBlend: 0.0, ftPitch: 0.0, ftSmooth: false, ftSoft: 0.14, ftMouth: 0.0, ftSss: 0.0, ftFshw: 1.0, ftOmask: false },
    1: { ftSkin: true, ftNMode: 1, ftNBlend: 0.78, ftPitch: 0.60, ftSmooth: true, ftSoft: 0.14, ftMouth: 0.12, ftSss: 0.14, ftFshw: 0.85, ftOmask: true },
    2: { ftSkin: true, ftNMode: 3, ftNBlend: 0.85, ftPitch: 0.75, ftSmooth: true, ftSoft: 0.16, ftMouth: 0.14, ftSss: 0.12, ftFshw: 0.80, ftOmask: true },
    3: { ftSkin: true, ftNMode: 2, ftNBlend: 0.72, ftPitch: 0.50, ftSmooth: true, ftSoft: 0.18, ftMouth: 0.10, ftSss: 0.22, ftFshw: 0.85, ftOmask: true },
  };
  const STYLE_LABELS = ["Parity", "Raw PBR", "4-Tone", "MToon"];
  const DIAG_LABELS = ["OFF", "부위ID", "FaceW", "AO", "DF", "HairT", "FX", "정점색10"];

  function defaultGuideOpts() {
    return {
      outProxy: false,
      outSs: false,
      outPx: 2.4,
      outFarScale: 0.45,
      outFaceScale: 1.0,
      outFarCol: 0.0,
      ftFWeight: false,
      ftFwFalloff: 1.0,
      uvCheck: false,
      uvScale: 24,
      uvBlend: 0.85,
      dfInk: false,
      dfNear: 0.24,
      dfFar: 0.38,
      dfStr: 0.85,
      dfCol: "#241c2e",
      aoOn: false,
      aoPre: true,
      aoStr: 0.50,
      hairGloss: false,
      hgMode: 0,
      hgStep: true,
      hgStr: 0.65,
      hgShift: -0.10,
      hgExp: 68,
      fxGlow: false,
      fxMode: 0,
      fxStr: 1.4,
      fxThresh: 0.05,
      celTones: 2,
      celMid: 0.34,
      celDeep: 0.72,
      shLift: 0.0,
      hiGuard: false,
      htMode: 0,
      htPitch: 10,
      htStr: 0.78,
      htLo: 0.16,
      htHi: 0.72,
      ovlOn: false,
      ovlRad: 1.5,
      ovlThr: 0.10,
      ovlStr: 0.88,
      ovlCol: "#100a1a",
      tonemap: "auto",
      invLut: false,
      invLutStr: 1.0,
      diag: 0,
    };
  }

  const GUIDE_PRESETS = {
    off: {
      ftPreset: 0,
      guide: defaultGuideOpts(),
    },
    recommended: {
      ftPreset: 1,
      guide: {
        ...defaultGuideOpts(),
        outProxy: true,
        outSs: true,
        outPx: 2.2,
        outFaceScale: 0.85,
        ftFWeight: true,
        ftFwFalloff: 1.0,
        aoOn: true,
        aoPre: true,
        aoStr: 0.45,
        hairGloss: true,
        hgMode: 0,
        hgStep: true,
        hgStr: 0.65,
        dfInk: true,
        dfNear: 0.18,
        dfFar: 0.28,
        dfStr: 0.45,
        ovlOn: true,
        ovlRad: 1.5,
        ovlThr: 0.10,
        ovlStr: 0.85,
        hiGuard: true,
      },
    },
    halftone: {
      ftPreset: 1,
      guide: {
        ...defaultGuideOpts(),
        outProxy: true,
        outSs: true,
        outPx: 2.4,
        ftFWeight: true,
        aoOn: true,
        aoPre: true,
        aoStr: 0.55,
        celTones: 3,
        htMode: 1,
        htPitch: 10,
        htStr: 0.78,
        ovlOn: true,
        ovlRad: 1.5,
        ovlThr: 0.10,
        ovlStr: 0.85,
      },
    },
    aces_lut: {
      ftPreset: 0,
      guide: {
        ...defaultGuideOpts(),
        outProxy: true,
        ovlOn: true,
        ovlRad: 1.5,
        ovlThr: 0.10,
        ovlStr: 0.85,
        tonemap: "aces",
        invLut: true,
        invLutStr: 1.0,
      },
    },
    titan: {
      ftPreset: 2,
      guide: { ...defaultGuideOpts(), outProxy: true, outSs: true, outPx: 2.8, outFarScale: 0.62, outFaceScale: 0.78,
        ftFWeight: true, dfInk: true, dfNear: 0.16, dfFar: 0.34, dfStr: 0.66, dfCol: "#211b19",
        aoOn: true, aoPre: true, aoStr: 0.62, celTones: 2, celMid: 0.38, celDeep: 0.68,
        ovlOn: true, ovlRad: 1.9, ovlThr: 0.12, ovlStr: 0.72, ovlCol: "#171311", hiGuard: true },
    },
    spider: {
      ftPreset: 1,
      guide: { ...defaultGuideOpts(), outProxy: true, outSs: true, outPx: 2.0, outFarScale: 0.48,
        dfInk: true, dfNear: 0.14, dfFar: 0.25, dfStr: 0.55, dfCol: "#151326",
        celTones: 3, celMid: 0.32, celDeep: 0.70, shLift: 0.08, hiGuard: true,
        hairGloss: true, hgMode: 1, hgStep: true, hgStr: 0.38, hgShift: -0.08,
        ovlOn: true, ovlRad: 1.3, ovlThr: 0.09, ovlStr: 0.58, ovlCol: "#171329" },
    },
    simpsons: {
      ftPreset: 3,
      guide: { ...defaultGuideOpts(), outProxy: true, outSs: true, outPx: 1.8, outFarScale: 0.34,
        dfInk: true, dfNear: 0.20, dfFar: 0.30, dfStr: 0.36, dfCol: "#44351d",
        celTones: 2, celMid: 0.30, celDeep: 0.78, shLift: 0.10, hiGuard: true,
        aoOn: true, aoStr: 0.28, ovlOn: true, ovlRad: 1.1, ovlThr: 0.16, ovlStr: 0.35, ovlCol: "#2c2418" },
    },
    naruto: {
      ftPreset: 2,
      guide: { ...defaultGuideOpts(), outProxy: true, outSs: true, outPx: 2.2, outFarScale: 0.48,
        ftFWeight: true, dfInk: true, dfNear: 0.17, dfFar: 0.29, dfStr: 0.48, dfCol: "#211a23",
        celTones: 3, celMid: 0.36, celDeep: 0.73, shLift: 0.04, aoOn: true, aoStr: 0.36,
        hairGloss: true, hgMode: 0, hgStep: true, hgStr: 0.54, hgShift: -0.12, hiGuard: true,
        ovlOn: true, ovlRad: 1.4, ovlThr: 0.11, ovlStr: 0.62, ovlCol: "#16121a" },
    },
    borderlands: {
      ftPreset: 0,
      guide: { ...defaultGuideOpts(), outProxy: true, outSs: true, outPx: 3.2, outFarScale: 0.72, outFaceScale: 0.9,
        dfInk: true, dfNear: 0.12, dfFar: 0.38, dfStr: 0.86, dfCol: "#17131b",
        celTones: 3, celMid: 0.40, celDeep: 0.66, aoOn: true, aoPre: true, aoStr: 0.68,
        ovlOn: true, ovlRad: 2.2, ovlThr: 0.08, ovlStr: 0.92, ovlCol: "#100d13", hiGuard: true },
    },
    dragonball: {
      ftPreset: 2,
      guide: { ...defaultGuideOpts(), outProxy: true, outSs: true, outPx: 2.4, outFarScale: 0.52,
        ftFWeight: true, dfInk: true, dfNear: 0.16, dfFar: 0.30, dfStr: 0.56, dfCol: "#21151c",
        celTones: 2, celMid: 0.35, celDeep: 0.74, shLift: 0.08, aoOn: true, aoStr: 0.34,
        hairGloss: true, hgMode: 0, hgStep: true, hgStr: 0.72, hgShift: -0.14, hiGuard: true,
        ovlOn: true, ovlRad: 1.5, ovlThr: 0.10, ovlStr: 0.68, ovlCol: "#171019" },
    },
  };

  // Body MI overrides from release 26.30. The viewer samples a low-valued
  // line field, whereas the study renders use a high-valued ink mask.
  const restored = {
    titan: { label: "에렌 예거", error: "1.05", ink: "29,066", id: "M_MED_ClearRadius_Body", near: .60, far: .80, hardness: .90,
      detail: "재킷의 주머니와 옷깃을 확인하세요. 모발에는 별도 음영 맵이 없어 기본색을 어둡게 처리했습니다." },
    naruto: { label: "나루토", error: "0.90", ink: "10,208", id: "MI_Headband_Body", near: .05, far: .65, hardness: 1,
      detail: "지퍼와 볼의 선을 비교하세요. 얼굴과 모발은 몸과 다른 재질을 사용합니다." },
    dragonball: { label: "손오공", error: "1.04", ink: "10,665", id: "M_MED_Stamina_Body", near: .50, far: .60, hardness: null,
      detail: "도복 주름과 모발 경계를 비교하세요. PC용 두께를 사용했고 경도는 미지정이라 0.95로 계산했습니다." },
    spider: { label: "스파이더맨", error: "0.69", ink: "0", id: "M_MED_Parallel_Comic_Body", near: null, far: null, hardness: null,
      detail: "저해상도 확인용 · 몸 256×256, 마스크 256×128 내장 미리보기입니다. 거미줄 디테일과 실크 반사는 검수 대상에서 제외했습니다." }
  };
  for (const [key, body] of Object.entries(restored)) {
    const g = GUIDE_PRESETS[key].guide;
    const threshold = width => Math.round((.35 + .28 * width) * 100) / 100;
    g.celTones = 2;
    g.hairGloss = false;
    g.dfInk = body.near !== null;
    if (g.dfInk) {
      g.dfNear = threshold(body.near);
      g.dfFar = threshold(body.far);
      g.dfStr = 1;
      g.dfCol = "#140d18";
    }
  }

  function defaultLiveOpts() {
    return {
      style: 0,
      preset: 0,
      castShadow: true,
      keyScale: 1.0,
      keyTemp: 0.0,
      fillOn: true,
      fillScale: 1.0,
      fillYaw: 0,
      skyScale: 1.0,
      exposure: 0.0,
      rampShift: 0.0,
      rampWidth: 1.0,
      rimScale: 1.0,
      outline: true,
      outlineScale: 1.0,
      outlineColor: "",
      camLensScale: 1.0,
      keyYaw: 0,
      keyPitch: 0,
      charYaw: 0,
      camYaw: 0,
      backlight: 1.0,
      ftPreset: 1,
      ...FT_PRESETS[1],
      fmt: "webp",
    };
  }

  function defaultBlenderOpts() {
    return {
      samples: 16,
      look: "auto",
      jitter: false,
      sunAngle: 0.5,
      shadowFilter: 1.0,
    };
  }

  const state = {
    compareMode: "web3d",
    abInitialized: false,
    ab: { a: null, b: null },
    abBusy: false,
    abDirtyA: false,
    abDirtyB: false,
    abRenderToken: 0,
    abBlobUrlA: null,
    abBlobUrlB: null,
    abQuadBlobUrlsA: {},
    abQuadBlobUrlsB: {},
    abLastMsA: null,
    abLastMsB: null,
    liveMode: false,
    godotLiveAvailable: false,
    liveRenderOn: false,
    blenderLiveAvailable: false,
    blenderLiveOn: false,
    godotWebOn: true,
    godotWebReady: false,
    godotWebAssetsAvailable: false,
    godotWebModelInfo: null,
    godotWebLoadedSlug: "",
    godotWebLocalGlbName: "",
    godotWebLimitsOpen: false,
    godotWebFallbackReason: "",
    webSnapPending: new Map(),
    webSnapSeq: 0,
    ezClothPcActive: false,
    liveOpts: defaultLiveOpts(),
    guideOpts: defaultGuideOpts(),
    guidePreset: "",
    guidePillar: "all",
    blenderOpts: defaultBlenderOpts(),
    liveBusy: false,
    liveQueued: false,
    liveBlobUrl: null,
    liveQuadBlobUrls: {},
    liveLastMs: null,
    liveRenderToken: 0,
    blenderBusy: false,
    blenderQueued: false,
    blenderBlobUrl: null,
    blenderQuadBlobUrls: {},
    blenderLastMs: null,
    blenderRenderToken: 0,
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
    vpHeight: (() => {
      try {
        const saved = Number(localStorage.getItem("mmd_vp_height"));
        if (Number.isFinite(saved) && saved >= 240 && saved <= 960) return Math.round(saved);
      } catch {
        // Ignore storage errors in private contexts.
      }
      return Math.min(500, Math.max(280, Math.round(window.innerHeight * 0.48)));
    })(),
    sidebarCollapsed: (() => {
      try {
        return localStorage.getItem("mmd_sidebar_collapsed") === "1";
      } catch {
        return false;
      }
    })(),
    lowerTab: "common",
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
    stageRenderSeq: 0,
  };

  const $ = (sel) => document.querySelector(sel);
  const esc = (s) =>
    String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

  const EZCLOTH_SLUGS = new Set(["hayakawa", "firefly", "kiana_hof", "kiana", "furina", "bronya", "ellen_campus", "himeko", "mei", "theresa", "nocturne", "camellya", "nanally", "chitose", "avywenna", "tololo"]);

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

  function anyLiveOn() {
    return state.godotWebOn || state.liveRenderOn || state.blenderLiveOn;
  }

  function isBlenderLeftPair() {
    return state.pair === "b_after" || state.pair === "b_face" || state.pair === "b_before" || state.pair === "3way";
  }

  function rightCombo() {
    if (anyLiveOn()) {
      return state.viewMode === "albedo" ? "k1_s1" : `k${state.keyOn ? 1 : 0}_s${state.skyOn ? 1 : 0}`;
    }
    return effectiveCombo();
  }

  function rightPipeline() {
    if (anyLiveOn()) {
      return state.viewMode === "albedo" ? "raw" : state.pipeline;
    }
    return effectivePipeline();
  }

  function leftComboFor(side) {
    if (state.viewMode === "albedo" || side === "godot_before") return "k1_s1";
    if (anyLiveOn()) {
      return state.pipeline === "agx" ? "k1_s1" : `k${state.keyOn ? 1 : 0}_s${state.skyOn ? 1 : 0}`;
    }
    return effectiveCombo();
  }

  function leftPipelineFor(side) {
    if (state.viewMode === "albedo" || side === "godot_before") return "raw";
    if (anyLiveOn()) return state.pipeline;
    return effectivePipeline();
  }

  function createDefaultSlot() {
    return {
      liveOpts: defaultLiveOpts(),
      guideOpts: defaultGuideOpts(),
      guidePreset: "",
      blenderOpts: defaultBlenderOpts(),
      pipeline: "raw",
      keyOn: true,
      skyOn: true,
    };
  }

  function cloneSlot(src) {
    return {
      liveOpts: { ...src.liveOpts },
      guideOpts: { ...src.guideOpts },
      guidePreset: src.guidePreset || "",
      blenderOpts: { ...src.blenderOpts },
      pipeline: src.pipeline || "raw",
      keyOn: src.keyOn !== false,
      skyOn: src.skyOn !== false,
    };
  }

  function ensureAbSlots() {
    if (state.abInitialized && state.ab.a && state.ab.b) return;
    const base = {
      liveOpts: { ...state.liveOpts },
      guideOpts: { ...state.guideOpts },
      guidePreset: state.guidePreset || "",
      blenderOpts: { ...state.blenderOpts },
      pipeline: state.pipeline,
      keyOn: state.keyOn,
      skyOn: state.skyOn,
    };
    state.ab.a = cloneSlot(base);
    state.ab.b = cloneSlot(base);
    state.abInitialized = true;
  }

  function countActiveGuideFeatures(o = state.liveOpts, g = state.guideOpts) {
    let n = 0;
    if (g.outProxy) n++;
    if (o.ftPreset > 0 || o.ftNMode > 0 || o.ftSkin || o.ftSmooth || o.ftOmask || o.ftMouth > 0 || o.ftSss > 0 || g.ftFWeight) n++;
    if (g.uvCheck) n++;
    if (g.dfInk) n++;
    if (g.aoOn) n++;
    if (g.hairGloss) n++;
    if (g.fxGlow) n++;
    if (g.celTones > 2 || g.hiGuard || g.shLift > 0.001) n++;
    if (g.htMode > 0) n++;
    if (g.ovlOn) n++;
    if (g.invLut || g.tonemap !== "auto") n++;
    if (g.diag > 0) n++;
    return n;
  }

  function liveLabelText() {
    const o = state.liveOpts;
    const ft = o.ftPreset >= 0 ? `FT${o.ftPreset}` : "FT*";
    const styleTxt = STYLE_LABELS[o.style] || "Parity";
    const pipeTxt = state.guideOpts.tonemap !== "auto" ? state.guideOpts.tonemap.toUpperCase() : (rightPipeline() === "agx" ? "AgX" : "Raw");
    const cgCount = countActiveGuideFeatures();
    const cgTag = cgCount > 0 ? ` · CG${cgCount}` : "";
    return `Godot LIVE · ${styleTxt} · ${ft}${cgTag} · ${pipeTxt} (${rightCombo()})`;
  }

  function blenderLabelText() {
    const bo = state.blenderOpts;
    const g = state.guideOpts;
    const pipeTxt = g.tonemap !== "auto"
      ? g.tonemap.toUpperCase()
      : (bo.look === "auto" ? (rightPipeline() === "agx" ? "AgX" : "Raw") : bo.look);
    const cgCount = countActiveGuideFeatures();
    const cgTag = cgCount > 0 ? ` · CG${cgCount}` : "";
    return `Blender LIVE · ${pipeTxt}${cgTag} · ${bo.samples}spp (${rightCombo()})`;
  }

  function abLabelText(slotKey) {
    ensureAbSlots();
    const slot = state.ab[slotKey];
    const tag = slotKey.toUpperCase();
    const o = slot.liveOpts;
    const g = slot.guideOpts;
    const combo = state.viewMode === "albedo" ? "k1_s1" : `k${slot.keyOn ? 1 : 0}_s${slot.skyOn ? 1 : 0}`;
    const pipeTxt = g.tonemap !== "auto"
      ? g.tonemap.toUpperCase()
      : (slot.pipeline === "agx" ? "AgX" : "Raw");
    const cgCount = countActiveGuideFeatures(o, g);
    const cgTag = cgCount > 0 ? ` · CG${cgCount}` : "";
    const ft = o.ftPreset >= 0 ? `FT${o.ftPreset}` : "FT*";
    const detail = `${STYLE_LABELS[o.style] || "Parity"} · ${ft}${cgTag} · ${pipeTxt} (${combo})`;
    const ms = slotKey === "a" ? state.abLastMsA : state.abLastMsB;
    return `${tag} · Godot · ${detail}${ms != null ? ` · ${ms}ms` : ""}`;
  }

  function appendSharedParams(p, o = state.liveOpts, g = state.guideOpts) {
    p.set("cast_shadow", o.castShadow ? "1" : "0");
    p.set("key_scale", o.keyScale.toFixed(2));
    p.set("key_temp", o.keyTemp.toFixed(2));
    p.set("fill", o.fillOn ? "1" : "0");
    p.set("fill_scale", o.fillScale.toFixed(2));
    p.set("fill_yaw_deg", String(o.fillYaw));
    p.set("sky_scale", o.skyScale.toFixed(2));
    p.set("exposure", o.exposure.toFixed(1));
    p.set("ramp_shift", o.rampShift.toFixed(2));
    p.set("ramp_width_scale", o.rampWidth.toFixed(1));
    p.set("rim_scale", o.rimScale.toFixed(2));
    p.set("outline", o.outline ? "1" : "0");
    p.set("outline_scale", o.outlineScale.toFixed(2));
    if (o.outlineColor) p.set("outline_color", o.outlineColor.replace(/^#/, ""));
    p.set("cam_lens_scale", o.camLensScale.toFixed(2));
    p.set("key_yaw_deg", String(o.keyYaw));
    p.set("key_pitch_deg", String(o.keyPitch));
    p.set("char_yaw_deg", String(o.charYaw));
    p.set("cam_yaw_deg", o.camYaw.toFixed(4));
    p.set("cam_pitch_deg", cameraNav.pitch.toFixed(4));
    p.set("cam_fly", cameraNav.fly ? "1" : "0");
    for (const axis of ["x", "y", "z"]) p.set("cam_move_" + axis, cameraNav[axis].toFixed(5));
    p.set("backlight", o.backlight.toFixed(2));
    p.set("ft_preset", String(o.ftPreset));
    p.set("ft_skin", o.ftSkin ? "1" : "0");
    p.set("ft_nmode", String(o.ftNMode));
    p.set("ft_nblend", o.ftNBlend.toFixed(2));
    p.set("ft_pitch", o.ftPitch.toFixed(2));
    p.set("ft_smooth", o.ftSmooth ? "1" : "0");
    p.set("ft_soft", o.ftSoft.toFixed(2));
    p.set("ft_mouth", o.ftMouth.toFixed(2));
    p.set("ft_sss", o.ftSss.toFixed(2));
    p.set("ft_fshw", o.ftFshw.toFixed(2));
    p.set("ft_omask", o.ftOmask ? "1" : "0");
    p.set("out_proxy", g.outProxy ? "1" : "0");
    p.set("out_ss", g.outSs ? "1" : "0");
    p.set("out_px", g.outPx.toFixed(1));
    p.set("out_far_scale", g.outFarScale.toFixed(2));
    p.set("out_face_scale", g.outFaceScale.toFixed(2));
    p.set("out_far_col", g.outFarCol.toFixed(2));
    p.set("ft_fweight", g.ftFWeight ? "1" : "0");
    p.set("ft_fw_falloff", g.ftFwFalloff.toFixed(1));
    p.set("uv_check", g.uvCheck ? "1" : "0");
    p.set("uv_scale", String(g.uvScale));
    p.set("uv_blend", g.uvBlend.toFixed(2));
    p.set("df_ink", g.dfInk ? "1" : "0");
    p.set("df_near", g.dfNear.toFixed(2));
    p.set("df_far", g.dfFar.toFixed(2));
    p.set("df_str", g.dfStr.toFixed(2));
    p.set("df_col", g.dfCol.replace(/^#/, ""));
    p.set("ao_on", g.aoOn ? "1" : "0");
    p.set("ao_pre", g.aoPre ? "1" : "0");
    p.set("ao_str", g.aoStr.toFixed(2));
    p.set("hair_gloss", g.hairGloss ? "1" : "0");
    p.set("hg_mode", String(g.hgMode));
    p.set("hg_step", g.hgStep ? "1" : "0");
    p.set("hg_str", g.hgStr.toFixed(2));
    p.set("hg_shift", g.hgShift.toFixed(2));
    p.set("hg_exp", String(g.hgExp));
    p.set("fx_glow", g.fxGlow ? "1" : "0");
    p.set("fx_mode", String(g.fxMode));
    p.set("fx_str", g.fxStr.toFixed(1));
    p.set("fx_thresh", g.fxThresh.toFixed(2));
    p.set("cel_tones", String(g.celTones));
    p.set("cel_mid", g.celMid.toFixed(2));
    p.set("cel_deep", g.celDeep.toFixed(2));
    p.set("sh_lift", g.shLift.toFixed(2));
    p.set("hi_guard", g.hiGuard ? "1" : "0");
    p.set("ht_mode", String(g.htMode));
    p.set("ht_pitch", String(g.htPitch));
    p.set("ht_str", g.htStr.toFixed(2));
    p.set("ht_lo", g.htLo.toFixed(2));
    p.set("ht_hi", g.htHi.toFixed(2));
    p.set("ovl_on", g.ovlOn ? "1" : "0");
    p.set("ovl_rad", g.ovlRad.toFixed(1));
    p.set("ovl_thr", g.ovlThr.toFixed(2));
    p.set("ovl_str", g.ovlStr.toFixed(2));
    p.set("ovl_col", g.ovlCol.replace(/^#/, ""));
    p.set("tonemap", g.tonemap);
    p.set("inv_lut", g.invLut ? "1" : "0");
    p.set("inv_lut_str", g.invLutStr.toFixed(2));
    p.set("diag", String(g.diag));
  }

  function buildBlenderRenderUrl(modeOverride, slot = null) {
    const o = slot ? slot.liveOpts : state.liveOpts;
    const bo = slot ? slot.blenderOpts : state.blenderOpts;
    const g = slot ? slot.guideOpts : state.guideOpts;
    const m = modeOverride || state.viewMode;
    const keyFlag = slot ? slot.keyOn : state.keyOn;
    const skyFlag = slot ? slot.skyOn : state.skyOn;
    const pipe = slot ? slot.pipeline : state.pipeline;
    const keyOn = m === "albedo" ? true : keyFlag;
    const skyOn = m === "albedo" ? true : skyFlag;
    const agxOn = m === "albedo" ? false : pipe === "agx";
    const p = new URLSearchParams({
      slug: state.slug,
      view: state.view,
      mode: m,
      key: keyOn ? "1" : "0",
      sky: skyOn ? "1" : "0",
      agx: agxOn ? "1" : "0",
      samples: String(bo.samples),
      bl_look: bo.look,
      bl_jitter: bo.jitter ? "1" : "0",
      bl_sun_angle: bo.sunAngle.toFixed(1),
      bl_sfilter: bo.shadowFilter.toFixed(1),
      fmt: state.liveOpts.fmt,
      q: "0.92",
      t: String(Date.now()),
    });
    appendSharedParams(p, o, g);
    return `api/blender/render?${p.toString()}`;
  }

  function buildLiveRenderUrl(modeOverride, slot = null) {
    const o = slot ? slot.liveOpts : state.liveOpts;
    const g = slot ? slot.guideOpts : state.guideOpts;
    const m = modeOverride || state.viewMode;
    const keyFlag = slot ? slot.keyOn : state.keyOn;
    const skyFlag = slot ? slot.skyOn : state.skyOn;
    const pipe = slot ? slot.pipeline : state.pipeline;
    const keyOn = m === "albedo" ? true : keyFlag;
    const skyOn = m === "albedo" ? true : skyFlag;
    const agxOn = m === "albedo" ? false : pipe === "agx";
    const p = new URLSearchParams({
      slug: state.slug,
      view: state.view,
      mode: m,
      key: keyOn ? "1" : "0",
      sky: skyOn ? "1" : "0",
      agx: agxOn ? "1" : "0",
      style: String(o.style),
      preset: String(o.preset),
      fmt: state.liveOpts.fmt,
      q: "0.92",
      t: String(Date.now()),
    });
    appendSharedParams(p, o, g);
    // EzCloth is STRICTLY Godot-only (never appended to buildBlenderRenderUrl!)
    if (state.ezClothPcActive && EZCLOTH_SLUGS.has(state.slug) && window.EzClothUI?.getSimConfig) {
      const ez = window.EzClothUI.getSimConfig(true);
      if (ez && ez.enabled !== false) {
        p.set("ez_on", "1");
        p.set("ez_motion", String(ez.motionMode || "idle_breeze"));
        p.set("ez_time", "0.75");
        p.set("ez_sim_mesh", ez.debugSimMesh ? "1" : "0");
        p.set("ez_bones", ez.debugBones ? "1" : "0");
        p.set("ez_colliders", ez.debugColliders ? "1" : "0");
        p.set("ez_wind", String(ez.wind?.strength ?? 1));
        p.set("ez_wind_az", String(ez.wind?.azimuth_deg ?? 0));
        p.set("ez_grav", String(ez.gravityScale ?? 1.0));
        if (ez.globalParams?.radius_scale != null) p.set("ez_rscale", String(ez.globalParams.radius_scale));
        p.set("ez_json", JSON.stringify(ez));
      }
    }
    return `api/godot/render?${p.toString()}`;
  }

  function buildAbRenderUrl(slotKey, modeOverride) {
    ensureAbSlots();
    return buildLiveRenderUrl(modeOverride, state.ab[slotKey]);
  }

  function setLiveStatus(text, cls = "") {
    const el = $("#live-render-status");
    if (!el) return;
    el.textContent = text;
    el.classList.remove("on", "busy");
    if (cls) el.classList.add(cls);
  }

  function setBlenderStatus(text, cls = "") {
    const el = $("#blender-render-status");
    if (!el) return;
    el.textContent = text;
    el.classList.remove("on", "busy");
    if (cls) el.classList.add(cls);
  }

  function syncDial(dialSel, handSel, outSel, deg) {
      deg = Math.round(deg * 10) / 10;
      const dial = $(dialSel);
      if (dial) {
        dial.setAttribute("aria-valuenow", String(deg));
        dial.classList.toggle("is-rotated", Math.abs(deg) > 0.5);
      }
      const hand = $(handSel);
      if (hand) hand.setAttribute("transform", `rotate(${deg} 12 12)`);
      const out = $(outSel);
      if (out) out.textContent = `${deg}°`;
  }

  function syncLiveUi() {
    const anyAvail = state.godotLiveAvailable || state.blenderLiveAvailable;
    const enginePanel = $("#live-godot-panel");
    const sharedBar = $("#live-shared-bar");
    const board = $("#controls-board");
    const gSection = $("#live-godot-section");
    const bSection = $("#live-blender-section");
    const gBadge = $("#live-render-status");
    const bBadge = $("#blender-render-status");
    const gBtn = $("#toggle-live-render");
    const bBtn = $("#toggle-blender-live");
    const webBtn = $("#toggle-godot-web");
    const webOn = state.godotWebOn;

    const isWebAb = webOn && state.compareMode === "ab";
    document.body.classList.toggle("is-godot-web", webOn);
    document.body.classList.toggle("is-web-ab", isWebAb);
    if (webBtn) {
      webBtn.classList.toggle("is-active", webOn);
      webBtn.setAttribute("aria-pressed", webOn ? "true" : "false");
      const wLbl = webBtn.querySelector(".wrt-label");
      if (wLbl) wLbl.textContent = webOn ? "Godot 웹 라이브" : "웹 라이브 켜기";
    }
    const vpDock = $("#vp-bottom-dock");
    if (vpDock) vpDock.hidden = false;
    const cmpModeToggle = $("#vp-compare-mode-toggle");
    if (cmpModeToggle) cmpModeToggle.hidden = false;
    const ezWebPill = $("#ez-web-note-pill");
    if (ezWebPill) ezWebPill.hidden = true;
    const engTabBtn = $("#ltab-btn-engines");
    if (engTabBtn) engTabBtn.textContent = "엔진";
    const gdTag = $("#godot-engine-tag");
    if (gdTag) gdTag.textContent = webOn ? "Godot 4.7.2 · WebGL2 (Compatibility)" : "Godot 4.7.2 · Vulkan Forward+ 전용";
    const srvPill = $("#server-mode-pill");
    if (srvPill) {
      srvPill.textContent = webOn
        ? (isWebAb ? "WebGL2 A/B · Godot 4.7.2" : "WebGL2 · Godot 4.7.2")
        : ((state.godotLiveAvailable && state.blenderLiveAvailable)
          ? "Live Dual · Blender + Godot"
          : state.godotLiveAvailable
            ? "Live Vulkan · Godot 4.7.2"
            : state.blenderLiveAvailable
              ? "Live EEVEE · Blender 4.3"
              : (state.liveMode ? "Live PNG · 127.0.0.1" : "Static WebP · /Experiments/"));
    }

    const canAb = state.godotLiveAvailable || webOn;
    const isAb = state.compareMode === "ab";
    const engCommon = $("#engine-common-card");
    const abCommon = $("#ab-common-card");
    const abEngines = $("#ab-engines-card");
    const abGuide = $("#ab-guide-panel");
    const abModeBar = $("#ab-mode-bar");
    if (abModeBar) abModeBar.hidden = !isAb;
    if (engCommon) engCommon.hidden = isAb;
    if (abCommon) abCommon.hidden = !isAb;
    if (enginePanel) enginePanel.hidden = isAb;
    if (abEngines) abEngines.hidden = !isAb || !canAb;
    if (sharedBar) sharedBar.hidden = false;
    const guidePanel = $("#cartoon-guide-panel");
    if (guidePanel) guidePanel.hidden = isAb;
    if (abGuide) abGuide.hidden = !isAb || !canAb;
    const topGizmos = $("#vp-top-gizmos");
    if (topGizmos) topGizmos.hidden = !webOn && !anyAvail;
    if (board) board.classList.toggle("single-col", !webOn && !anyAvail);
    if (gSection) gSection.hidden = !webOn && anyAvail && !state.godotLiveAvailable;
    if (bSection) bSection.hidden = webOn || (anyAvail && !state.blenderLiveAvailable);
    if (gBadge) gBadge.hidden = webOn || !state.godotLiveAvailable;
    if (bBadge) bBadge.hidden = webOn || !state.blenderLiveAvailable;
    if (gBtn) gBtn.hidden = webOn || !state.godotLiveAvailable;
    if (bBtn) bBtn.hidden = webOn || !state.blenderLiveAvailable;

    const o = state.liveOpts;
    const bo = state.blenderOpts;
    if (gBtn) gBtn.classList.toggle("active", state.liveRenderOn);
    if (bBtn) bBtn.classList.toggle("active", state.blenderLiveOn);

    $("#live-fmt-select").value = o.fmt;
    $("#live-cast-shadow").checked = o.castShadow;
    $("#live-fill-on").checked = o.fillOn;
    $("#live-outline").checked = o.outline;
    $("#live-outline-color").value = o.outlineColor || "#171014";
    $("#live-key-yaw").value = String(o.keyYaw);
    $("#out-key-yaw").textContent = `${o.keyYaw}°`;
    $("#live-key-pitch").value = String(o.keyPitch);
    $("#out-key-pitch").textContent = `${o.keyPitch}°`;
    $("#live-key-scale").value = String(o.keyScale);
    $("#out-key-scale").textContent = `${o.keyScale.toFixed(2)}×`;
    $("#live-key-temp").value = String(o.keyTemp);
    $("#out-key-temp").textContent = o.keyTemp.toFixed(2);
    $("#live-fill-scale").value = String(o.fillScale);
    $("#out-fill-scale").textContent = `${o.fillScale.toFixed(2)}×`;
    $("#live-fill-yaw").value = String(o.fillYaw);
    $("#out-fill-yaw").textContent = `${o.fillYaw}°`;
    $("#live-sky-scale").value = String(o.skyScale);
    $("#out-sky-scale").textContent = `${o.skyScale.toFixed(2)}×`;
    $("#live-exposure").value = String(o.exposure);
    $("#out-exposure").textContent = `${o.exposure >= 0 ? "+" : ""}${o.exposure.toFixed(1)} EV`;
    $("#live-ramp-shift").value = String(o.rampShift);
    $("#out-ramp-shift").textContent = `${o.rampShift >= 0 ? "+" : ""}${o.rampShift.toFixed(2)}`;
    $("#live-ramp-width").value = String(o.rampWidth);
    $("#out-ramp-width").textContent = `${o.rampWidth.toFixed(1)}×`;
    $("#live-rim-scale").value = String(o.rimScale);
    $("#out-rim-scale").textContent = `${o.rimScale.toFixed(2)}×`;
    $("#live-outline-scale").value = String(o.outlineScale);
    $("#out-outline-scale").textContent = o.outlineScale.toFixed(2);
    $("#live-cam-lens").value = String(o.camLensScale);
    $("#out-cam-lens").textContent = `${o.camLensScale.toFixed(2)}×`;

    const gzOpts = (state.compareMode === "ab" && state.ab.a) ? state.ab.a.liveOpts : o;
    syncDial("#gizmo-char-yaw", "#hand-char-yaw", "#out-gizmo-char-yaw", gzOpts.charYaw);
    syncDial("#gizmo-light-yaw", "#hand-light-yaw", "#out-gizmo-light-yaw", gzOpts.keyYaw);
    syncDial("#gizmo-cam-yaw", "#hand-cam-yaw", "#out-gizmo-cam-yaw", gzOpts.camYaw);
    const windCfg = window.EzClothUI?.getSimConfig?.()?.wind || {};
    const windYaw = Math.round(Number(windCfg.azimuth_deg ?? 0));
    const windStrength = Number(windCfg.strength ?? 1);
    syncDial("#gizmo-wind-yaw", "#hand-wind-yaw", "#out-gizmo-wind-yaw", windYaw);
    const windPowerOut = $("#out-gizmo-wind-strength");
    const windPower = $("#gizmo-wind-strength");
    if (windPowerOut) windPowerOut.textContent = `${windStrength.toFixed(1)}×`;
    if (windPower) windPower.setAttribute("aria-valuenow", windStrength.toFixed(1));
    const blWrap = $("#gizmo-backlight");
    const blIcon = $("#gizmo-backlight-icon");
    const blOut = $("#out-gizmo-backlight");
    const blVal = Number(gzOpts.backlight);
    if (blWrap) {
      blWrap.classList.toggle("is-off", blVal <= 0.001);
      blWrap.classList.toggle("is-boosted", blVal > 1.05);
    }
    if (blOut) blOut.textContent = `${blVal.toFixed(1)}×`;
    if (blIcon) blIcon.setAttribute("aria-pressed", blVal > 0.001 ? "true" : "false");
    if (blWrap) blWrap.setAttribute("aria-valuenow", blVal.toFixed(1));

    $("#live-ft-preset-tabs")?.querySelectorAll("button").forEach((b) => {
      b.classList.toggle("active", Number(b.dataset.ftpreset) === o.ftPreset);
    });
    if ($("#live-ft-nmode")) $("#live-ft-nmode").value = String(o.ftNMode);
    if ($("#live-ft-skin")) $("#live-ft-skin").checked = o.ftSkin;
    if ($("#live-ft-smooth")) $("#live-ft-smooth").checked = o.ftSmooth;
    if ($("#live-ft-omask")) $("#live-ft-omask").checked = o.ftOmask;
    if ($("#live-ft-nblend")) $("#live-ft-nblend").value = String(o.ftNBlend);
    if ($("#out-ft-nblend")) $("#out-ft-nblend").textContent = o.ftNBlend.toFixed(2);
    if ($("#live-ft-pitch")) $("#live-ft-pitch").value = String(o.ftPitch);
    if ($("#out-ft-pitch")) $("#out-ft-pitch").textContent = o.ftPitch.toFixed(2);
    if ($("#live-ft-soft")) $("#live-ft-soft").value = String(o.ftSoft);
    if ($("#out-ft-soft")) $("#out-ft-soft").textContent = o.ftSoft.toFixed(2);
    if ($("#live-ft-mouth")) $("#live-ft-mouth").value = String(o.ftMouth);
    if ($("#out-ft-mouth")) $("#out-ft-mouth").textContent = o.ftMouth.toFixed(2);
    if ($("#live-ft-sss")) $("#live-ft-sss").value = String(o.ftSss);
    if ($("#out-ft-sss")) $("#out-ft-sss").textContent = o.ftSss.toFixed(2);
    if ($("#live-ft-fshw")) $("#live-ft-fshw").value = String(o.ftFshw);
    if ($("#out-ft-fshw")) $("#out-ft-fshw").textContent = o.ftFshw.toFixed(2);

    $("#live-style").value = String(o.style);
    $("#live-preset").value = String(o.preset);
    if (state.godotLiveAvailable && !state.liveBusy) {
      if (state.liveRenderOn) {
        setLiveStatus(state.liveLastMs != null ? `Godot · ${state.liveLastMs} ms · ${o.fmt.toUpperCase()}` : "Godot Live ON", "on");
      } else {
        setLiveStatus("Godot OFF (정적)");
      }
    }

    syncGuideUi();
    syncLowerTabs();

    $("#bl-samples").value = String(bo.samples);
    $("#bl-look").value = bo.look;
    $("#bl-jitter").checked = bo.jitter;
    $("#bl-sun-angle").value = String(bo.sunAngle);
    $("#out-bl-sun-angle").textContent = `${bo.sunAngle.toFixed(1)}°`;
    $("#bl-sfilter").value = String(bo.shadowFilter);
    $("#out-bl-sfilter").textContent = bo.shadowFilter.toFixed(1);
    if (state.blenderLiveAvailable && !state.blenderBusy) {
      if (!isBlenderLeftPair()) {
        setBlenderStatus("Blender 대기 (좌측 Godot)");
      } else if (state.blenderLiveOn) {
        setBlenderStatus(state.blenderLastMs != null ? `Blender · ${state.blenderLastMs} ms · ${bo.samples}spp` : "Blender Live ON", "on");
      } else {
        setBlenderStatus("Blender OFF (정적)");
      }
    }
  }

  function lutActive(g) {
    return g.invLut && g.invLutStr > 0 && !g.diag && state.viewMode !== "albedo"
      && (g.tonemap === "aces" || g.tonemap === "agx");
  }

  function toggleLut(g, enabled) {
    g.invLut = enabled;
    if (!enabled) return;
    if (state.viewMode === "albedo") state.viewMode = "lit";
    g.diag = 0;
    if (g.invLutStr <= 0) g.invLutStr = 1;
    if (g.tonemap !== "agx") g.tonemap = "aces";
  }

  function syncGuideUi() {
    const g = state.guideOpts;
    const o = state.liveOpts;
    const faceOn = o.ftPreset > 0 || o.ftNMode > 0 || o.ftSkin || o.ftSmooth || o.ftOmask || o.ftMouth > 0 || o.ftSss > 0 || g.ftFWeight;
    const celOn = g.celTones > 2 || g.hiGuard || g.shLift > 0.001;
    const htOn = g.htMode > 0;
    const setSwitch = (chkSel, cardKey, on, lblText) => {
      const el = $(chkSel);
      if (el) {
        el.checked = on;
        const lbl = el.closest(".switch-pill")?.querySelector(".switch-lbl");
        if (lbl) lbl.textContent = lblText ?? (on ? "ON" : "OFF");
      }
      const card = document.querySelector(`.guide-card[data-guide-card="${cardKey}"]`);
      if (card) card.classList.toggle("is-on", on);
    };
    const setVal = (sel, outSel, val, txt) => {
      const el = $(sel);
      if (el) el.value = String(val);
      const out = $(outSel);
      if (out) out.textContent = txt;
    };

    setSwitch("#cg-out-proxy", "outlineProxy", g.outProxy);
    if ($("#cg-out-ss")) $("#cg-out-ss").checked = g.outSs;
    setVal("#cg-out-px", "#out-cg-out-px", g.outPx, `${g.outPx.toFixed(1)} px`);
    setVal("#cg-out-far-scale", "#out-cg-out-far-scale", g.outFarScale, g.outFarScale.toFixed(2));
    setVal("#cg-out-face-scale", "#out-cg-out-face-scale", g.outFaceScale, g.outFaceScale.toFixed(2));
    setVal("#cg-out-far-col", "#out-cg-out-far-col", g.outFarCol, g.outFarCol.toFixed(2));

    setSwitch("#cg-face-on", "faceToon", faceOn);
    if ($("#cg-ft-fweight")) $("#cg-ft-fweight").checked = g.ftFWeight;
    setVal("#cg-ft-fw-falloff", "#out-cg-ft-fw-falloff", g.ftFwFalloff, g.ftFwFalloff.toFixed(1));

    setSwitch("#cg-uv-check", "uvCheck", g.uvCheck);
    setVal("#cg-uv-scale", "#out-cg-uv-scale", g.uvScale, String(g.uvScale));
    setVal("#cg-uv-blend", "#out-cg-uv-blend", g.uvBlend, g.uvBlend.toFixed(2));

    setSwitch("#cg-df-ink", "dfInk", g.dfInk);
    if ($("#cg-df-col")) $("#cg-df-col").value = g.dfCol;
    setVal("#cg-df-near", "#out-cg-df-near", g.dfNear, g.dfNear.toFixed(2));
    setVal("#cg-df-far", "#out-cg-df-far", g.dfFar, g.dfFar.toFixed(2));
    setVal("#cg-df-str", "#out-cg-df-str", g.dfStr, g.dfStr.toFixed(2));

    setSwitch("#cg-ao-on", "ao", g.aoOn);
    if ($("#cg-ao-pre")) $("#cg-ao-pre").checked = g.aoPre;
    setVal("#cg-ao-str", "#out-cg-ao-str", g.aoStr, g.aoStr.toFixed(2));

    setSwitch("#cg-hair-gloss", "hairGloss", g.hairGloss);
    if ($("#cg-hg-mode")) $("#cg-hg-mode").value = String(g.hgMode);
    if ($("#cg-hg-step")) $("#cg-hg-step").checked = g.hgStep;
    setVal("#cg-hg-str", "#out-cg-hg-str", g.hgStr, g.hgStr.toFixed(2));
    setVal("#cg-hg-shift", "#out-cg-hg-shift", g.hgShift, g.hgShift.toFixed(2));
    setVal("#cg-hg-exp", "#out-cg-hg-exp", g.hgExp, String(g.hgExp));

    setSwitch("#cg-fx-glow", "fxGlow", g.fxGlow);
    if ($("#cg-fx-mode")) $("#cg-fx-mode").value = String(g.fxMode);
    setVal("#cg-fx-str", "#out-cg-fx-str", g.fxStr, g.fxStr.toFixed(1));
    setVal("#cg-fx-thresh", "#out-cg-fx-thresh", g.fxThresh, g.fxThresh.toFixed(2));

    setSwitch("#cg-cel-on", "celRamp", celOn, `${g.celTones}-Tone`);
    $("#cg-cel-tones-tabs")?.querySelectorAll("button").forEach((b) => {
      b.classList.toggle("active", Number(b.dataset.cel) === g.celTones);
    });
    if ($("#cg-hi-guard")) $("#cg-hi-guard").checked = g.hiGuard;
    setVal("#cg-cel-mid", "#out-cg-cel-mid", g.celMid, g.celMid.toFixed(2));
    setVal("#cg-cel-deep", "#out-cg-cel-deep", g.celDeep, g.celDeep.toFixed(2));
    setVal("#cg-sh-lift", "#out-cg-sh-lift", g.shLift, g.shLift.toFixed(2));

    setSwitch("#cg-ht-on", "halftone", htOn);
    $("#cg-ht-mode-tabs")?.querySelectorAll("button").forEach((b) => {
      b.classList.toggle("active", Number(b.dataset.ht) === g.htMode);
    });
    setVal("#cg-ht-pitch", "#out-cg-ht-pitch", g.htPitch, `${g.htPitch} px`);
    setVal("#cg-ht-str", "#out-cg-ht-str", g.htStr, g.htStr.toFixed(2));
    setVal("#cg-ht-lo", "#out-cg-ht-lo", g.htLo, g.htLo.toFixed(2));
    setVal("#cg-ht-hi", "#out-cg-ht-hi", g.htHi, g.htHi.toFixed(2));

    setSwitch("#cg-ovl-on", "overlap", g.ovlOn);
    if ($("#cg-ovl-col")) $("#cg-ovl-col").value = g.ovlCol;
    setVal("#cg-ovl-rad", "#out-cg-ovl-rad", g.ovlRad, `${g.ovlRad.toFixed(1)} px`);
    setVal("#cg-ovl-thr", "#out-cg-ovl-thr", g.ovlThr, g.ovlThr.toFixed(2));
    setVal("#cg-ovl-str", "#out-cg-ovl-str", g.ovlStr, g.ovlStr.toFixed(2));

    setSwitch("#cg-inv-lut", "invLut", lutActive(g), lutActive(g) ? "ON" : "OFF");
    $("#cg-tonemap-tabs")?.querySelectorAll("button").forEach((b) => {
      b.classList.toggle("active", b.dataset.tm === g.tonemap);
    });
    setVal("#cg-inv-lut-str", "#out-cg-inv-lut-str", g.invLutStr, g.invLutStr.toFixed(2));

    const diagCard = document.querySelector('.guide-card[data-guide-card="diag"]');
    if (diagCard) diagCard.classList.toggle("is-on", g.diag > 0);
    if ($("#cg-diag-state")) $("#cg-diag-state").textContent = DIAG_LABELS[g.diag] || "OFF";
    $("#cg-diag-tabs")?.querySelectorAll("button").forEach((b) => {
      b.classList.toggle("active", Number(b.dataset.diag) === g.diag);
    });

    $("#guide-preset-tabs")?.querySelectorAll("button").forEach((b) => {
      b.classList.toggle("active", b.dataset.gpreset === state.guidePreset);
    });
    $("#guide-pillar-tabs")?.querySelectorAll("button").forEach((b) => {
      b.classList.toggle("active", b.dataset.pillar === state.guidePillar);
    });
    document.querySelectorAll(".guide-card").forEach((card) => {
      card.hidden = state.guidePillar !== "all" && card.dataset.pillar !== state.guidePillar;
    });
    const badge = $("#guide-active-badge");
    if (badge) badge.textContent = `활성 기능 ${countActiveGuideFeatures()}개`;
    syncLowerTabs();
  }

  function syncLowerTabs() {
    $("#lower-tabs-bar")?.querySelectorAll("button[data-ltab]").forEach((btn) => {
      const active = btn.dataset.ltab === state.lowerTab;
      btn.classList.toggle("active", active);
      btn.setAttribute("aria-selected", active ? "true" : "false");
    });
    document.querySelectorAll(".lower-tab-pane[data-ltab-pane]").forEach((pane) => {
      pane.hidden = pane.dataset.ltabPane !== state.lowerTab;
    });
    const cnt = $("#tab-guide-count");
    if (cnt) {
      if (state.compareMode === "ab" && state.ab.a && state.ab.b) {
        cnt.textContent = `${countActiveGuideFeatures(state.ab.a.liveOpts, state.ab.a.guideOpts)}/${countActiveGuideFeatures(state.ab.b.liveOpts, state.ab.b.guideOpts)}`;
      } else {
        cnt.textContent = String(countActiveGuideFeatures());
      }
    }
  }

  function applySidebarState(collapsed) {
    state.sidebarCollapsed = Boolean(collapsed);
    const layout = $("#workspace-layout");
    if (layout) layout.classList.toggle("sidebar-collapsed", state.sidebarCollapsed);
    const btn = $("#toggle-sidebar-btn");
    if (btn) {
      btn.textContent = state.sidebarCollapsed ? "›" : "‹";
      btn.setAttribute("aria-expanded", state.sidebarCollapsed ? "false" : "true");
    }
    try {
      localStorage.setItem("mmd_sidebar_collapsed", state.sidebarCollapsed ? "1" : "0");
    } catch {
      // Ignore storage errors in private contexts.
    }
  }

  function applyViewportHeight(px, { persist = true } = {}) {
    const compact = window.innerWidth <= 820;
    const maxVpH = compact ? Math.max(200, Math.min(window.innerHeight - 310, Math.round(window.innerHeight * .55))) : Math.max(240, Math.min(960, window.innerHeight - 230));
    const h = Math.max(compact ? 200 : 240, Math.min(maxVpH, Math.round(Number(px) || 480)));
    if (persist) state.vpHeight = h;
    const layout = $("#workspace-layout");
    if (layout) layout.style.setProperty("--vp-height", `${h}px`);
    const out = $("#vp-resize-readout");
    if (out) out.textContent = `${h}px`;
    if (persist) {
      try {
        localStorage.setItem("mmd_vp_height", String(h));
      } catch {
        // Ignore storage errors in private contexts.
      }
    }
    if (state.zoom > 1.01) {
      const frame = document.querySelector(".viewport-frame");
      if (frame) {
        const rect = frame.getBoundingClientRect();
        clampPan(rect.width, rect.height);
        applyZoomTransform();
      }
    }
  }

  function applyLiveFtPreset(presetId) {
    const p = FT_PRESETS[presetId];
    if (!p) return;
    state.liveOpts.ftPreset = presetId;
    Object.assign(state.liveOpts, p);
  }

  function revokeBlobUrl(url) {
    if (!url || !url.startsWith("blob:")) return;
    state.pixelCache.delete(url);
    URL.revokeObjectURL(url);
  }

  async function requestLiveGodotRender() {
    if (!state.godotLiveAvailable || !state.liveRenderOn) return;
    if (state.liveBusy) {
      state.liveQueued = true;
      return;
    }
    state.liveBusy = true;
    do {
      state.liveQueued = false;
      const token = ++state.liveRenderToken;
      setLiveStatus("Rendering…", "busy");
      try {
        if (state.pair !== "3way" && state.cmpMode === "quad") {
          let lastMs = 0;
          for (const m of VIEW_MODES) {
            if (state.liveQueued || !state.liveRenderOn) break;
            const t0 = performance.now();
            const res = await fetch(buildLiveRenderUrl(m), { cache: "no-store" });
            if (!res.ok) throw new Error(`HTTP ${res.status}`);
            const xMs = Number(res.headers.get("X-Render-Ms"));
            const blob = await res.blob();
            lastMs = Number.isFinite(xMs) && xMs > 0 ? xMs : Math.round(performance.now() - t0);
            const blobUrl = URL.createObjectURL(blob);
            if (token !== state.liveRenderToken || !state.liveRenderOn) {
              revokeBlobUrl(blobUrl);
              break;
            }
            const prev = state.liveQuadBlobUrls[m];
            state.liveQuadBlobUrls[m] = blobUrl;
            document.querySelectorAll(`[data-live-godot-mode="${m}"]`).forEach((img) => {
              img.src = blobUrl;
            });
            document.querySelectorAll(`.quad-cell[data-qmode="${m}"] .viewport-frame`).forEach((vp) => {
              vp.dataset.qr = blobUrl;
            });
            if (m === state.viewMode) state.currentRightUrl = blobUrl;
            loadPixels(blobUrl).catch(() => {});
            if (prev && prev !== blobUrl) revokeBlobUrl(prev);
          }
          state.liveLastMs = lastMs;
          document.querySelectorAll('[data-live-label="1"]').forEach((el) => {
            el.textContent = liveLabelText();
          });
        } else {
          const t0 = performance.now();
          const res = await fetch(buildLiveRenderUrl(state.viewMode), { cache: "no-store" });
          if (!res.ok) throw new Error(`HTTP ${res.status}`);
          const xMs = Number(res.headers.get("X-Render-Ms"));
          const blob = await res.blob();
          const renderMs = Number.isFinite(xMs) && xMs > 0 ? xMs : Math.round(performance.now() - t0);
          const blobUrl = URL.createObjectURL(blob);
          if (token !== state.liveRenderToken || !state.liveRenderOn) {
            revokeBlobUrl(blobUrl);
          } else {
            const prev = state.liveBlobUrl;
            state.liveBlobUrl = blobUrl;
            state.currentRightUrl = blobUrl;
            document.querySelectorAll('[data-live-godot="1"]').forEach((img) => {
              img.src = blobUrl;
            });
            document.querySelectorAll('[data-live-label="1"]').forEach((el) => {
              el.textContent = liveLabelText();
            });
            state.liveLastMs = renderMs;
            if (state.pair !== "3way" && state.cmpMode === "diff") {
              await drawDiffCanvas();
            } else {
              loadPixels(blobUrl).catch(() => {});
            }
            if (prev && prev !== blobUrl) revokeBlobUrl(prev);
          }
        }
      } catch (err) {
        setLiveStatus(`Live 오류 (${err.message})`);
        state.liveBusy = false;
        return;
      }
    } while (state.liveQueued && state.liveRenderOn);
    state.liveBusy = false;
    if (state.liveRenderOn) {
      setLiveStatus(`Godot · ${state.liveLastMs ?? 0} ms · ${state.liveOpts.fmt.toUpperCase()}`, "on");
    } else {
      setLiveStatus("Godot OFF (정적)");
    }
  }

  async function requestLiveBlenderRender() {
    if (!state.blenderLiveAvailable || !state.blenderLiveOn || !isBlenderLeftPair()) return;
    if (state.blenderBusy) {
      state.blenderQueued = true;
      return;
    }
    state.blenderBusy = true;
    do {
      state.blenderQueued = false;
      const token = ++state.blenderRenderToken;
      setBlenderStatus("Blender Rendering…", "busy");
      try {
        if (state.pair !== "3way" && state.cmpMode === "quad") {
          let lastMs = 0;
          for (const m of VIEW_MODES) {
            if (state.blenderQueued || !state.blenderLiveOn || !isBlenderLeftPair()) break;
            const t0 = performance.now();
            const res = await fetch(buildBlenderRenderUrl(m), { cache: "no-store" });
            if (!res.ok) throw new Error(`HTTP ${res.status}`);
            const xMs = Number(res.headers.get("X-Render-Ms"));
            const blob = await res.blob();
            lastMs = Number.isFinite(xMs) && xMs > 0 ? xMs : Math.round(performance.now() - t0);
            const blobUrl = URL.createObjectURL(blob);
            if (token !== state.blenderRenderToken || !state.blenderLiveOn || !isBlenderLeftPair()) {
              revokeBlobUrl(blobUrl);
              break;
            }
            const prev = state.blenderQuadBlobUrls[m];
            state.blenderQuadBlobUrls[m] = blobUrl;
            document.querySelectorAll(`[data-live-blender-mode="${m}"]`).forEach((img) => {
              img.src = blobUrl;
            });
            document.querySelectorAll(`.quad-cell[data-qmode="${m}"] .viewport-frame`).forEach((vp) => {
              vp.dataset.ql = blobUrl;
            });
            if (m === state.viewMode) state.currentLeftUrl = blobUrl;
            loadPixels(blobUrl).catch(() => {});
            if (prev && prev !== blobUrl) revokeBlobUrl(prev);
          }
          state.blenderLastMs = lastMs;
          document.querySelectorAll('[data-live-blender-label="1"]').forEach((el) => {
            el.textContent = blenderLabelText();
          });
        } else {
          const t0 = performance.now();
          const res = await fetch(buildBlenderRenderUrl(state.viewMode), { cache: "no-store" });
          if (!res.ok) throw new Error(`HTTP ${res.status}`);
          const xMs = Number(res.headers.get("X-Render-Ms"));
          const blob = await res.blob();
          const renderMs = Number.isFinite(xMs) && xMs > 0 ? xMs : Math.round(performance.now() - t0);
          const blobUrl = URL.createObjectURL(blob);
          if (token !== state.blenderRenderToken || !state.blenderLiveOn || !isBlenderLeftPair()) {
            revokeBlobUrl(blobUrl);
          } else {
            const prev = state.blenderBlobUrl;
            state.blenderBlobUrl = blobUrl;
            state.currentLeftUrl = blobUrl;
            document.querySelectorAll('[data-live-blender="1"]').forEach((img) => {
              img.src = blobUrl;
            });
            document.querySelectorAll('[data-live-blender-label="1"]').forEach((el) => {
              el.textContent = blenderLabelText();
            });
            state.blenderLastMs = renderMs;
            if (state.pair !== "3way" && state.cmpMode === "diff") {
              await drawDiffCanvas();
            } else {
              loadPixels(blobUrl).catch(() => {});
            }
            if (prev && prev !== blobUrl) revokeBlobUrl(prev);
          }
        }
      } catch (err) {
        setBlenderStatus(`Blender 오류 (${err.message})`);
        state.blenderBusy = false;
        return;
      }
    } while (state.blenderQueued && state.blenderLiveOn && isBlenderLeftPair());
    state.blenderBusy = false;
    if (!isBlenderLeftPair()) {
      setBlenderStatus("Blender 대기 (좌측 Godot)");
    } else if (state.blenderLiveOn) {
      setBlenderStatus(`Blender · ${state.blenderLastMs ?? 0} ms · ${state.blenderOpts.samples}spp`, "on");
    } else {
      setBlenderStatus("Blender OFF (정적)");
    }
  }

  function requestWebAbSnapshot(slotKey, modeOverride) {
    ensureAbSlots();
    if (!state.godotWebOn || !state.godotWebReady) {
      return Promise.reject(new Error("WebGL2 준비 대기 중"));
    }
    const reqId = `snap_${++state.webSnapSeq}_${slotKey}`;
    const params = buildGodotWebParamsForSlot(slotKey, modeOverride);
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        state.webSnapPending.delete(reqId);
        reject(new Error("WebGL2 스냅샷 타임아웃"));
      }, 15000);
      state.webSnapPending.set(reqId, { resolve, reject, timer });
      postToGodotWeb({ type: "render_snapshot", reqId, params, useOrbit: false });
    });
  }

  async function fetchAbBlob(slotKey, modeOverride) {
    if (state.godotWebOn) {
      return requestWebAbSnapshot(slotKey, modeOverride);
    }
    const t0 = performance.now();
    const res = await fetch(buildAbRenderUrl(slotKey, modeOverride), { cache: "no-store" });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const xMs = Number(res.headers.get("X-Render-Ms"));
    const blob = await res.blob();
    const renderMs = Number.isFinite(xMs) && xMs > 0 ? xMs : Math.round(performance.now() - t0);
    return { blob, renderMs };
  }

  async function requestLiveAbRender({ a = false, b = false } = {}) {
    if (state.compareMode !== "ab") return;
    if (state.godotWebOn) {
      if (!state.godotWebReady) return;
    } else if (!state.godotLiveAvailable) {
      return;
    }
    ensureAbSlots();
    if (a) state.abDirtyA = true;
    if (b) state.abDirtyB = true;
    if (state.abBusy) return;
    state.abBusy = true;
    try {
      while (state.compareMode === "ab" && (state.abDirtyA || state.abDirtyB)) {
        for (const slotKey of ["a", "b"]) {
          const isDirty = slotKey === "a" ? state.abDirtyA : state.abDirtyB;
          if (!isDirty || state.compareMode !== "ab") continue;
          if (slotKey === "a") state.abDirtyA = false;
          else state.abDirtyB = false;
          const token = state.abRenderToken;
          const labelEls = document.querySelectorAll(`[data-live-ab-label="${slotKey}"]`);
          const metaIds = [`#ab-meta-common-${slotKey}`, `#ab-meta-engines-${slotKey}`, `#ab-meta-guide-${slotKey}`];
          metaIds.forEach((id) => {
            const el = $(id);
            if (el) el.textContent = "Rendering…";
          });
          try {
            if (state.cmpMode === "quad") {
              let lastMs = 0;
              const quadMap = slotKey === "a" ? state.abQuadBlobUrlsA : state.abQuadBlobUrlsB;
              for (const m of VIEW_MODES) {
                if (state.compareMode !== "ab" || token !== state.abRenderToken) break;
                if (slotKey === "a" ? state.abDirtyA : state.abDirtyB) break;
                const { blob, renderMs } = await fetchAbBlob(slotKey, m);
                lastMs = renderMs;
                const blobUrl = URL.createObjectURL(blob);
                if (state.compareMode !== "ab" || token !== state.abRenderToken) {
                  revokeBlobUrl(blobUrl);
                  break;
                }
                const prev = quadMap[m];
                quadMap[m] = blobUrl;
                document.querySelectorAll(`[data-live-ab-mode="${slotKey}:${m}"]`).forEach((img) => {
                  img.src = blobUrl;
                });
                document.querySelectorAll(`.quad-cell[data-qmode="${m}"] .viewport-frame`).forEach((vp) => {
                  if (slotKey === "a") vp.dataset.ql = blobUrl;
                  else vp.dataset.qr = blobUrl;
                });
                if (m === state.viewMode) {
                  if (slotKey === "a") state.currentLeftUrl = blobUrl;
                  else state.currentRightUrl = blobUrl;
                }
                loadPixels(blobUrl).catch(() => {});
                if (prev && prev !== blobUrl) revokeBlobUrl(prev);
              }
              if (slotKey === "a") state.abLastMsA = lastMs;
              else state.abLastMsB = lastMs;
            } else {
              const { blob, renderMs } = await fetchAbBlob(slotKey, state.viewMode);
              const blobUrl = URL.createObjectURL(blob);
              if (state.compareMode !== "ab" || token !== state.abRenderToken) {
                revokeBlobUrl(blobUrl);
                continue;
              }
              const prev = slotKey === "a" ? state.abBlobUrlA : state.abBlobUrlB;
              if (slotKey === "a") {
                state.abBlobUrlA = blobUrl;
                state.currentLeftUrl = blobUrl;
                state.abLastMsA = renderMs;
              } else {
                state.abBlobUrlB = blobUrl;
                state.currentRightUrl = blobUrl;
                state.abLastMsB = renderMs;
              }
              document.querySelectorAll(`[data-live-ab="${slotKey}"]`).forEach((img) => {
                img.src = blobUrl;
              });
              if (state.cmpMode === "diff") {
                await drawDiffCanvas();
              } else {
                loadPixels(blobUrl).catch(() => {});
              }
              if (prev && prev !== blobUrl) revokeBlobUrl(prev);
            }
            const lbl = abLabelText(slotKey);
            labelEls.forEach((el) => { el.textContent = lbl; });
            const ms = slotKey === "a" ? state.abLastMsA : state.abLastMsB;
            const tag = state.godotWebOn ? "WebGL2" : "GD";
            metaIds.forEach((id) => {
              const el = $(id);
              if (el) el.textContent = `${tag} · ${ms ?? 0}ms`;
            });
          } catch (err) {
            metaIds.forEach((id) => {
              const el = $(id);
              if (el) el.textContent = `오류: ${err.message}`;
            });
          }
        }
      }
    } finally {
      state.abBusy = false;
    }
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

  function isLitOnlyStatic(slug) {
    return slug === "nocturne" || getChar(slug)?.staticScope === "lit_only";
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
      if (!url.startsWith("blob:")) el.crossOrigin = "anonymous";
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
    if (!s) return;
    const kpiEl = $("#kpi-grid");
    if (kpiEl) {
      const mPop = state.marmoset?.populatedCount || 0;
      const mTot = state.marmoset?.totalSlots || 30;
      const pills = [
        ["샷", `${state.metrics.characters.length}종/${state.metrics.shotCount}샷`, false],
        ["모드", `${VIEW_MODE_LABELS[state.viewMode]}`, false],
        ["fgMAE", `${s.fgMAE.toFixed(4)} (${s.fgMAE255.toFixed(2)}/255)`, false],
        ["SSIM", `${s.ssim.toFixed(4)}`, false],
        ["IoU", `${s.iou.toFixed(4)}`, false],
        ["dRGB", `${s.dRGB.toFixed(4)}`, false],
        ["Hue", `${s.hueAng.toFixed(2)}°`, false],
        ["Marmoset", `${mPop}/${mTot}`, mPop === 0],
      ];
      kpiEl.innerHTML = pills
        .map(([lbl, val, warn]) => `<span class="kpi-pill${warn ? " warn" : ""}">${esc(lbl)} <b>${esc(val)}</b></span>`)
        .join("");
    }
    const headline = $("#headline-pill");
    if (headline) headline.textContent = `${VIEW_MODE_LABELS[state.viewMode]} · fgMAE ${s.fgMAE.toFixed(4)}`;
  }

  function syncControlStates() {
    const litOnlyStatic = isLitOnlyStatic(state.slug) && !anyLiveOn();
    const combo = anyLiveOn() ? rightCombo() : effectiveCombo();
    $("#combo-badge").textContent = combo;

    const lightsLocked = anyLiveOn()
      ? (state.viewMode === "albedo")
      : (state.pipeline === "agx" || state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face" || state.viewMode === "albedo");
    const kBtn = $("#toggle-key");
    const sBtn = $("#toggle-sky");
    if (!kBtn.dataset.baseTitle) kBtn.dataset.baseTitle = kBtn.title;
    if (!sBtn.dataset.baseTitle) sBtn.dataset.baseTitle = sBtn.title;
    kBtn.disabled = lightsLocked;
    sBtn.disabled = lightsLocked;
    if (litOnlyStatic) {
      kBtn.disabled = true;
      sBtn.disabled = true;
      kBtn.title = "이 캐릭터의 정적 샷은 k1_s1만 제공됩니다. 웹 라이브를 켜면 조명을 조절할 수 있습니다.";
      sBtn.title = kBtn.title;
    } else {
      kBtn.title = kBtn.dataset.baseTitle;
      sBtn.title = sBtn.dataset.baseTitle;
    }
    kBtn.classList.toggle("active", lightsLocked ? true : state.keyOn);
    sBtn.classList.toggle("active", lightsLocked ? true : state.skyOn);

    const isAb = state.compareMode === "ab";
    const canAb = state.godotLiveAvailable || state.godotWebOn;
    $("#vp-compare-mode-toggle")?.querySelectorAll("button").forEach((b) => {
      const vm = b.dataset.vpMode;
      b.disabled = vm === "ab" && !canAb;
      if (state.godotWebOn) {
        b.hidden = vm === "engine";
      } else {
        b.hidden = vm === "web3d";
      }
      b.classList.toggle("active", vm === state.compareMode);
    });
    $("#pipeline-tabs").querySelectorAll("button").forEach((b) => {
      const dis = !anyLiveOn() && (state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face");
      b.disabled = litOnlyStatic ? b.dataset.pipeline !== "raw" : dis && b.dataset.pipeline === "agx";
      b.title = litOnlyStatic && b.disabled ? "이 캐릭터의 정적 샷은 Raw만 제공됩니다. 웹 라이브에서는 사용할 수 있습니다." : "";
      b.classList.toggle("active", b.dataset.pipeline === (anyLiveOn() ? rightPipeline() : effectivePipeline()));
    });
    $("#pair-tabs").querySelectorAll("button").forEach((b) => {
      b.disabled = litOnlyStatic && b.dataset.pair !== "b_after";
      b.title = b.disabled ? "이 캐릭터의 정적 샷은 Blender vs After만 제공됩니다. 웹 라이브에서는 사용할 수 있습니다." : "";
      b.classList.toggle("active", b.dataset.pair === state.pair);
    });
    $("#viewmode-tabs").querySelectorAll("button").forEach((b) => {
      b.disabled = litOnlyStatic && b.dataset.viewmode !== "lit";
      b.title = b.disabled ? "이 캐릭터의 정적 샷은 Final Lit만 제공됩니다. 웹 라이브에서는 사용할 수 있습니다." : "";
      b.classList.toggle("active", b.dataset.viewmode === state.viewMode);
    });
    $("#ab-viewmode-tabs")?.querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.viewmode === state.viewMode));
    $("#cmpmode-tabs").querySelectorAll("button").forEach((b) => {
      b.disabled = litOnlyStatic && b.dataset.cmpmode === "quad";
      b.title = b.disabled ? "이 캐릭터의 정적 샷은 4모드 일람을 제공하지 않습니다. 웹 라이브에서는 사용할 수 있습니다." : "";
      b.classList.toggle("active", (isAb || state.pair !== "3way") && b.dataset.cmpmode === state.cmpMode);
    });
    $("#ab-cmpmode-tabs")?.querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.cmpmode === state.cmpMode));
    $("#vp-overlay-toggle")?.querySelectorAll("button").forEach((b) => b.classList.toggle("active", (isAb || state.pair !== "3way") && b.dataset.vpCmp === state.cmpMode));
    $("#view-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.view === state.view));
    $("#collection-filters").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.col === state.collection));
    $("#zoom-readout").textContent = `${state.zoom.toFixed(1)}×`;
    syncLiveUi();
    syncAbUi();

    const sub = $("#sub-toolbar");
    if ((isAb || state.pair !== "3way") && state.cmpMode === "diff") {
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
    } else if ((isAb || state.pair !== "3way") && state.cmpMode === "blink") {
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
    const box = $("#pixel-inspector");
    if (!box) return;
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
    box.querySelector(".pi-coord").textContent = `XY (${x}, ${y})`;
    box.querySelector(".pi-left").textContent = `L: ${lr.toFixed(3)},${lg.toFixed(3)},${lb.toFixed(3)} (${lp.data[li]},${lp.data[li + 1]},${lp.data[li + 2]}) L=${lLum.toFixed(3)}`;
    box.querySelector(".pi-right").textContent = `R: ${rr.toFixed(3)},${rg.toFixed(3)},${rb.toFixed(3)} (${rp.data[ri]},${rp.data[ri + 1]},${rp.data[ri + 2]}) L=${rLum.toFixed(3)}`;
    box.querySelector(".pi-delta").textContent = `Δ(${dr >= 0 ? "+" : ""}${dr.toFixed(3)},${dg >= 0 ? "+" : ""}${dg.toFixed(3)},${db >= 0 ? "+" : ""}${db.toFixed(3)}) MAE=${mae.toFixed(3)}`;
  }

  const cameraNav = { fly: false, pitch: 0, x: 0, y: 0, z: 0 };
  const flyKeys = new Set();
  let cameraFrame = 0;

  function cameraOptions() {
    if (state.compareMode !== "ab") return [state.liveOpts];
    ensureAbSlots();
    return [state.ab.a.liveOpts, state.ab.b.liveOpts];
  }

  // Accumulate angular deltas, not absolute angles, across the ±180° seam.
  const flyLook = { yaw: 0, pitch: 0, time: 0 };
  function clearFlyLook() {
    flyLook.yaw = flyLook.pitch = flyLook.time = 0;
  }

  function smoothFlyLook(now) {
    const dt = Math.max(1, Math.min(32, now - flyLook.time));
    flyLook.time = now;
    const distance = Math.hypot(flyLook.yaw, flyLook.pitch);
    const fraction = distance < 0.015 ? 1 : Math.min(-Math.expm1(-dt / 48), 0.12 * dt / distance);
    const yaw = flyLook.yaw * fraction;
    const pitch = flyLook.pitch * fraction;
    for (const opts of cameraOptions()) opts.camYaw = (opts.camYaw + yaw + 540) % 360 - 180;
    cameraNav.pitch = Math.max(-70, Math.min(70, cameraNav.pitch + pitch));
    flyLook.yaw -= yaw;
    flyLook.pitch -= pitch;
    if (fraction === 1) clearFlyLook();
  }

  function updateCamera() {
    if (cameraFrame) return;
    cameraFrame = requestAnimationFrame(() => {
      cameraFrame = 0;
      if (cameraNav.fly && (flyLook.yaw || flyLook.pitch)) smoothFlyLook(performance.now());
      if (state.compareMode === "ab") {
        syncLiveUi();
        requestLiveAbRender({ a: true, b: true });
      } else if (cameraNav.fly && state.godotWebOn && state.godotWebReady) {
        syncDial("#gizmo-cam-yaw", "#hand-cam-yaw", "#out-gizmo-cam-yaw", state.liveOpts.camYaw);
        postToGodotWeb({ type: "sync_params", params: {
          camera_only: true, cam_fly: "1", cam_yaw_deg: state.liveOpts.camYaw,
          cam_pitch_deg: cameraNav.pitch, cam_move_x: cameraNav.x,
          cam_move_y: cameraNav.y, cam_move_z: cameraNav.z
        } });
      } else {
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      }
      if (cameraNav.fly && (flyLook.yaw || flyLook.pitch)) updateCamera();
    });
  }

  function resetCamera() {
    clearFlyLook();
    flyKeys.clear();
    Object.assign(cameraNav, { pitch: 0, x: 0, y: 0, z: 0 });
    for (const opts of cameraOptions()) opts.camYaw = 0;
    if (state.godotWebOn) postToGodotWeb({ type: "reset_orbit" });
    updateCamera();
  }

  function turnCamera(dx, dy) {
    if (cameraNav.fly) {
      if (!flyLook.time) flyLook.time = performance.now() - 8;
      flyLook.yaw -= dx * 0.12;
      flyLook.pitch = Math.max(-70 - cameraNav.pitch, Math.min(70 - cameraNav.pitch, flyLook.pitch - dy * 0.10));
      updateCamera();
      return;
    }
    for (const opts of cameraOptions()) {
      opts.camYaw = Math.round((((opts.camYaw - dx * 0.45) % 360 + 540) % 360 - 180) * 10) / 10;
    }
    cameraNav.pitch = Math.round(Math.max(-70, Math.min(70, cameraNav.pitch + dy * 0.4)) * 10) / 10;
    updateCamera();
  }

  function moveCamera(right, up, forward, viewUp = 0) {
    const yaw = cameraOptions()[0].camYaw * Math.PI / 180;
    const pitch = cameraNav.pitch * Math.PI / 180;
    const horizontal = forward * Math.cos(pitch) - viewUp * Math.sin(pitch);
    cameraNav.x += right * Math.cos(yaw) - horizontal * Math.sin(yaw);
    cameraNav.y += up + forward * Math.sin(pitch) + viewUp * Math.cos(pitch);
    cameraNav.z += right * Math.sin(yaw) + horizontal * Math.cos(yaw);
    updateCamera();
  }

  function wireCameraMode() {
    const button = $("#camera-mode-toggle");
    button.addEventListener("click", () => {
      cameraNav.fly = !cameraNav.fly;
      button.setAttribute("aria-pressed", String(cameraNav.fly));
      document.body.classList.toggle("camera-fly", cameraNav.fly);
      resetCamera();
    });
    const tick = (now) => {
      if (!flyKeys.size || !cameraNav.fly) return;
      const speed = Math.min(0.05, (now - lastTime) / 1000) * 1.25;
      lastTime = now;
      const axis = (plus, minus) => (Number(flyKeys.has(plus)) - Number(flyKeys.has(minus))) * speed;
      moveCamera(axis("KeyD","KeyA"), axis("KeyE","KeyQ"), axis("KeyW","KeyS"));
      animation = requestAnimationFrame(tick);
    };
    let lastTime = 0, animation = 0;
    window.addEventListener("keydown", (e) => {
      if (!cameraNav.fly || e.altKey || e.ctrlKey || e.metaKey || e.target.closest?.("input,select,textarea,[contenteditable]")) return;
      if (!/^Key[WASDQE]$/.test(e.code)) return;
      e.preventDefault();
      e.stopImmediatePropagation();
      if (!flyKeys.size) {
        cancelAnimationFrame(animation);
        lastTime = performance.now() - 16;
        animation = requestAnimationFrame(tick);
      }
      flyKeys.add(e.code);
    }, true);
    window.addEventListener("keyup", e => flyKeys.delete(e.code));
    const stopInput = () => { flyKeys.clear(); clearFlyLook(); };
    window.addEventListener("blur", stopInput);
    document.addEventListener("visibilitychange", stopInput);
  }

  function zoomFrame(frame, mx, my, factor) {
    const prevZoom = state.zoom;
    state.zoom = Math.max(1, Math.min(8, prevZoom * factor));
    const ratio = state.zoom / prevZoom;
    state.panX = mx - (mx - state.panX) * ratio;
    state.panY = my - (my - state.panY) * ratio;
    const rect = frame.getBoundingClientRect();
    clampPan(rect.width, rect.height);
    applyZoomTransform();
  }

  function wireCameraDoubleTap(surface) {
    let start = null, previous = null;
    const cancel = () => { start = previous = null; };
    const near = (a, b, radius) => Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY) <= radius;
    const options = { capture: true, passive: true };
    surface.addEventListener("touchstart", e => {
      if (!state.godotWebOn || e.touches.length !== 1) return cancel();
      const point = e.touches[0];
      if (previous && (e.timeStamp - previous.end > 340 || !near(previous.point, point, 30))) previous = null;
      start = { point, time: e.timeStamp };
    }, options);
    surface.addEventListener("touchmove", e => {
      if (!start || e.touches.length !== 1 || !near(start.point, e.touches[0], 10)) cancel();
    }, options);
    surface.addEventListener("touchcancel", cancel, options);
    surface.addEventListener("touchend", e => {
      if (!start || e.touches.length || e.timeStamp - start.time > 260 ||
          !near(start.point, e.changedTouches[0], 10)) return cancel();
      if (previous) {
        cancel();
        if (state.compareMode === "ab") resetZoom();
        resetCamera();
      } else {
        previous = { point: start.point, end: e.timeStamp };
        start = null;
      }
    }, options);
  }

  function wireCameraDrag(frame, isCurtain, web = false) {
    wireCameraDoubleTap(frame);
    let drag = null;
    // Orbit touches go directly to Godot. Fly and A/B use the parent surface.
    const touches = new Map();
    let gesture = null;
    const measure = () => {
      if (touches.size !== 2) return null;
      const [a, b] = touches.values();
      return {
        x: (a.x + b.x) / 2, y: (a.y + b.y) / 2,
        span: Math.hypot(a.x - b.x, a.y - b.y),
        zoom: state.zoom, panX: state.panX, panY: state.panY
      };
    };
    const release = e => {
      if (drag?.id === e.pointerId) drag = null;
      if (touches.delete(e.pointerId)) gesture = measure();
    };
    for (const name of ["pointerup", "pointercancel", "lostpointercapture"]) {
      frame.addEventListener(name, release, true);
    }
    frame.addEventListener("pointermove", e => {
      if (!touches.has(e.pointerId)) return;
      touches.set(e.pointerId, { x: e.clientX, y: e.clientY });
      if (touches.size < 2) return;
      e.stopImmediatePropagation();
      const next = measure();
      if (!next || !gesture || gesture.span <= 1) {
        gesture = next;
        return;
      }
      const rect = frame.getBoundingClientRect();
      const dx = next.x - gesture.x, dy = next.y - gesture.y;
      const factor = Math.max(1, next.span) / gesture.span;
      if (web) {
        const units = 1.4 / Math.max(1, rect.height);
        moveCamera(-dx * units, 0, Math.log(factor) * 0.65, dy * units);
        gesture = next;
      } else {
        // A/B snapshots share one transform. Rebase before clamping each frame.
        state.zoom = gesture.zoom;
        state.panX = gesture.panX + dx;
        state.panY = gesture.panY + dy;
        zoomFrame(frame, next.x - rect.left, next.y - rect.top, factor);
      }
    }, true);
    frame.addEventListener("pointerdown", e => {
      if (web && !cameraNav.fly) return;
      if (state.godotWebOn && e.pointerType === "touch") {
        touches.set(e.pointerId, { x: e.clientX, y: e.clientY });
        frame.setPointerCapture(e.pointerId);
        if (touches.size >= 2) {
          drag = null;
          clearFlyLook();
          gesture = measure();
          e.preventDefault();
          e.stopImmediatePropagation();
          return;
        }
      }
      if (!(state.godotWebOn || state.godotLiveAvailable || state.blenderLiveAvailable)) return;
      if (e.button !== 0 || e.shiftKey || drag) return;
      const rect = frame.getBoundingClientRect();
      if (isCurtain && (Math.abs(e.clientX - rect.left - rect.width * state.splitPct / 100) < 18 ||
          e.target.closest(".curtain-handle"))) return;
      e.preventDefault();
      e.stopImmediatePropagation();
      frame.setPointerCapture(e.pointerId);
      drag = { id: e.pointerId, x: e.clientX, y: e.clientY };
    }, true);
    frame.addEventListener("pointermove", e => {
      if (!drag || drag.id !== e.pointerId) return;
      const dy = e.clientY - drag.y;
      turnCamera(e.clientX - drag.x, e.pointerType === "touch" ? -dy : dy);
      drag.x = e.clientX;
      drag.y = e.clientY;
    });
    frame.addEventListener("wheel", e => {
      if (!cameraNav.fly) return;
      e.preventDefault();
      e.stopImmediatePropagation();
      moveCamera(0, 0, -Math.sign(e.deltaY)*0.12);
    }, { capture: true, passive: false });
  }

  function wireViewportInteractions(frame, { isCurtain = false, leftUrl, rightUrl } = {}) {
    wireCameraDrag(frame, isCurtain);
    let mode = null; // "curtain" | "pan"
    let startX = 0, startY = 0, startPanX = 0, startPanY = 0;

    frame.addEventListener("wheel", (e) => {
      e.preventDefault();
      const rect = frame.getBoundingClientRect();
      const mx = e.clientX - rect.left;
      const my = e.clientY - rect.top;
      zoomFrame(frame, mx, my, e.deltaY < 0 ? 1.2 : 1 / 1.2);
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
      updatePixelInspector(lx / rect.width, ly / rect.height, frame.dataset.ql || leftUrl || state.currentLeftUrl, frame.dataset.qr || rightUrl || state.currentRightUrl);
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
      if (state.compareMode === "ab") {
        lbl.textContent = showRight ? abLabelText("b") : abLabelText("a");
      } else {
        const [lSide, , lLblRaw, rLbl] = pairSides();
        const lLbl = (state.blenderLiveOn && lSide === "blender") ? blenderLabelText() : lLblRaw;
        lbl.textContent = showRight ? (state.liveRenderOn ? liveLabelText() : rLbl) : lLbl;
      }
    }
  }

  function restartBlinkTimer() {
    if (state.blinkTimer) {
      clearInterval(state.blinkTimer);
      state.blinkTimer = null;
    }
    if ((state.compareMode === "ab" || state.pair !== "3way") && state.cmpMode === "blink" && state.blinkAuto) {
      state.blinkTimer = setInterval(() => {
        state.blinkShowRight = !state.blinkShowRight;
        updateBlinkFrame();
      }, 600);
    }
  }

  function filteredChars() {
    return (state.metrics?.characters || []).filter(
      (c) => state.collection === "all" || c.collection === state.collection
    );
  }

  function renderThumbStrip() {
    const list = filteredChars();
    if (!list.some((c) => c.slug === state.slug) && list.length) {
      state.slug = list[0].slug;
    }
    const picker = $("#mobile-character");
    if (picker.dataset.group !== state.collection) {
      picker.replaceChildren(...list.map(c => new Option(c.slug, c.slug)));
      picker.dataset.group = state.collection;
    }
    picker.value = state.slug;
    $("#mobile-view").value = state.view;
    $("#mobile-collection").value = state.collection;
    const pipe = effectivePipeline();
    const combo = effectiveCombo();
    const mode = state.viewMode;
    const strip = $("#thumb-strip");
    const stripKey = [state.collection, pipe, combo, mode].join("/");
    if (strip.dataset.key === stripKey) {
      for (const btn of strip.children) btn.classList.toggle("active", btn.dataset.slug === state.slug);
      if (strip.offsetWidth) strip.querySelector(".active")?.scrollIntoView({ block: "nearest", inline: "center" });
      return;
    }
    strip.dataset.key = stripKey;
    $("#thumb-strip").innerHTML = list
      .map((c) => {
        const active = c.slug === state.slug;
        const src = isLitOnlyStatic(c.slug)
          ? imgUrl("godot_after", "raw", "k1_s1", "lit", c.slug, "face")
          : imgUrl("godot_after", pipe, combo, mode, c.slug, "face");
        return `<button type="button" class="thumb-btn${active ? " active" : ""}" data-slug="${esc(c.slug)}" title="${esc(c.display_name || c.slug)}">
          <img src="${esc(src)}" alt="${esc(c.slug)} face" loading="lazy" />
          <span class="tname">${esc(c.slug)}</span>
        </button>`;
      })
      .join("");
    $("#thumb-strip").querySelectorAll(".thumb-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.slug = btn.dataset.slug;
        closePresets();
        refreshAll();
      });
    });
    const act = $("#thumb-strip").querySelector(".thumb-btn.active");
    if (act) act.scrollIntoView({ behavior: "smooth", inline: "center", block: "nearest" });
  }

  function stepShot(delta) {
    const list = filteredChars();
    if (!list.length) return;
    const idx = list.findIndex((c) => c.slug === state.slug);
    const next = (idx + delta + list.length) % list.length;
    state.slug = list[next].slug;
    refreshAll();
  }

  function buildGodotWebParamsForSlot(slotKey = null, modeOverride = null) {
    const slot = slotKey ? (ensureAbSlots(), state.ab[slotKey]) : null;
    const o = slot ? slot.liveOpts : state.liveOpts;
    const g = slot ? slot.guideOpts : state.guideOpts;
    const m = modeOverride || state.viewMode;
    const keyFlag = slot ? slot.keyOn : state.keyOn;
    const skyFlag = slot ? slot.skyOn : state.skyOn;
    const pipe = slot ? slot.pipeline : state.pipeline;
    const keyOn = m === "albedo" ? true : keyFlag;
    const skyOn = m === "albedo" ? true : skyFlag;
    const agxOn = m === "albedo" ? false : pipe === "agx";
    const p = new URLSearchParams({
      slug: state.slug,
      view: state.view,
      mode: m,
      key: keyOn ? "1" : "0",
      sky: skyOn ? "1" : "0",
      agx: agxOn ? "1" : "0",
      style: String(o.style),
      preset: String(o.preset),
      fmt: state.liveOpts.fmt,
      q: "0.92",
    });
    appendSharedParams(p, o, g);
    return Object.fromEntries(p.entries());
  }

  function buildGodotWebParams() {
    return buildGodotWebParamsForSlot(null, null);
  }

  function postToGodotWeb(msg) {
    const iframe = $("#godot-web-frame");
    if (!iframe || !iframe.contentWindow) return;
    iframe.contentWindow.postMessage({ target: "godot-web", ...msg }, "*");
  }

  function godotWebStatusText() {
    if (!state.godotWebReady) return "WebGL2 초기화 중…";
    const info = state.godotWebModelInfo;
    if (info?.modelSource === "local_server_ezcloth_glb") {
      return `${info.displayName || info.slug} (EzCloth GLB) · WebGL2`;
    }
    if (info?.modelSource === "local_server_glb") {
      return `${info.displayName || info.slug} (GLB) · WebGL2`;
    }
    if (info?.modelSource === "user_local_glb") {
      return `${state.godotWebLocalGlbName || info.displayName || "로컬 GLB"} · WebGL2`;
    }
    if (state.godotWebFallbackReason === "assets_unavailable") {
      return "내장 데모 헤드 (GLB 미포함 정적 호스트) · WebGL2";
    }
    return state.godotWebAssetsAvailable ? "모델 로딩 중…" : "내장 데모 헤드 · WebGL2";
  }

  function syncGodotWebDock() {
    const stEl = $("#godot-web-status");
    if (stEl) {
      stEl.textContent = godotWebStatusText();
      stEl.classList.toggle("is-warn", !state.godotWebReady || (state.godotWebModelInfo?.modelSource === "procedural" && state.godotWebFallbackReason === "assets_unavailable"));
    }
    const pop = $("#godot-web-limits-popover");
    if (pop) pop.hidden = !state.godotWebLimitsOpen;
    const limBtn = $("#godot-web-limits-btn");
    if (limBtn) {
      limBtn.classList.toggle("is-active", state.godotWebLimitsOpen);
      limBtn.setAttribute("aria-expanded", state.godotWebLimitsOpen ? "true" : "false");
    }
  }

  function ensureGodotWebStage() {
    const host = $("#godot-web-host");
    if (!host) return false;
    host.hidden = false;
    let stage = $("#godot-web-stage");
    if (stage) return false;

    host.innerHTML = `<div class="godot-web-stage" id="godot-web-stage">
      <div class="godot-web-frame-wrap" id="godot-web-frame-wrap">
        <iframe class="godot-web-frame" id="godot-web-frame" src="godot-web/viewer.html" title="Godot 4.7.2 WebGL2 실시간 뷰포트" allow="fullscreen"></iframe>
      </div>
      <div class="godot-web-limits-popover" id="godot-web-limits-popover" hidden role="region" aria-label="웹 렌더링 제한사항">
        <div class="gwl-head">
          <h3>WebGL2 지원 범위</h3>
          <button type="button" class="mini-btn" id="godot-web-limits-close" aria-label="닫기">✕</button>
        </div>
        <div class="gwl-sec">A/B 비교와 EzCloth는 웹에서 사용할 수 있습니다. Blender·Marmoset 비교는 웹 라이브를 끄세요. 모바일 GPU에 따라 그림자, HDR 색감, 역 LUT와 외곽선이 달라질 수 있습니다.</div>
      </div>
      <div class="godot-web-dock" id="godot-web-dock">
        <span class="gw-status-pill is-warn" id="godot-web-status">WebGL2 초기화 중…</span>
        <input type="file" id="godot-web-glb-input" accept=".glb" hidden />
        <button type="button" class="gw-dock-btn" id="godot-web-glb-btn" aria-label="로컬 GLB 불러오기">GLB +</button>
        <button type="button" class="gw-dock-btn" id="godot-web-reset-orbit-btn" title="카메라 리셋">리셋</button>
        <button type="button" class="gw-dock-btn" id="godot-web-limits-btn" aria-label="웹 지원 범위" aria-expanded="false" title="WebGL2 지원 범위와 제약">ⓘ</button>
      </div>
    </div>`;

    const glbInput = $("#godot-web-glb-input");
    $("#godot-web-glb-btn")?.addEventListener("click", () => glbInput?.click());
    glbInput?.addEventListener("change", async (e) => {
      const file = e.target.files?.[0];
      if (!file) return;
      try {
        const buf = await file.arrayBuffer();
        state.godotWebLocalGlbName = file.name;
        state.godotWebLoadedSlug = "__local__:" + file.name;
        state.godotWebFallbackReason = "";
        postToGodotWeb({ type: "load_local_glb", name: file.name, buffer: buf });
        postToGodotWeb({ type: "sync_params", params: buildGodotWebParams() });
      } catch {
        // Ignore cancelled read
      } finally {
        e.target.value = "";
      }
    });
    wireCameraDrag($("#godot-web-frame-wrap"), false, true);
    // Orbit receives touches inside the same-origin Godot iframe.
    $("#godot-web-frame").addEventListener("load", e => {
      const canvas = e.target.contentDocument?.getElementById("canvas");
      if (canvas) wireCameraDoubleTap(canvas);
    });
    $("#godot-web-reset-orbit-btn")?.addEventListener("click", resetCamera);
    $("#godot-web-limits-btn")?.addEventListener("click", () => {
      state.godotWebLimitsOpen = !state.godotWebLimitsOpen;
      syncGodotWebDock();
    });
    $("#godot-web-limits-close")?.addEventListener("click", () => {
      state.godotWebLimitsOpen = false;
      syncGodotWebDock();
    });

    const limBtn = $("#godot-web-limits-btn");
    const glbBtn = $("#godot-web-glb-btn");
    const rstBtn = $("#godot-web-reset-orbit-btn");
    for (const [el, id] of [[limBtn, "godot-web-limits-btn"], [glbBtn, "godot-web-glb-btn"], [rstBtn, "godot-web-reset-orbit-btn"]]) {
      if (el && TIP_BY_ID[id]) attachTip(el, TIP_BY_ID[id]);
    }

    syncGodotWebDock();
    return true;
  }

  function syncGodotWebModelAndParams({ forceLoad = false } = {}) {
    if (!state.godotWebOn || !state.godotWebReady) return;
    const params = buildGodotWebParams();
    const isLocalFile = state.godotWebLoadedSlug.startsWith("__local__:");
    if (state.godotWebAssetsAvailable && !isLocalFile && (forceLoad || state.godotWebLoadedSlug !== state.slug)) {
      state.godotWebLoadedSlug = state.slug;
      postToGodotWeb({ type: "load_character", slug: state.slug, assetBase: "../api/web-assets/", params });
    } else {
      if (!state.godotWebAssetsAvailable && !isLocalFile) {
        state.godotWebFallbackReason = "assets_unavailable";
      }
      postToGodotWeb({ type: "sync_params", params });
    }
    syncGodotWebDock();
  }

  function clearWebSnapPending() {
    for (const [, p] of state.webSnapPending) {
      clearTimeout(p.timer);
      try { p.reject(new Error("cancelled")); } catch {}
    }
    state.webSnapPending.clear();
  }

  function toggleGodotWeb(forceState) {
    const next = typeof forceState === "boolean" ? forceState : !state.godotWebOn;
    if (next === state.godotWebOn) return;
    state.godotWebOn = next;
    clearWebSnapPending();
    state.abRenderToken++;
    state.abDirtyA = false;
    state.abDirtyB = false;
    if (next) {
      state.compareMode = "web3d";
      state.liveRenderToken++;
      state.blenderRenderToken++;
      state.godotWebReady = false;
      state.godotWebModelInfo = null;
      state.godotWebLoadedSlug = "";
      state.godotWebLocalGlbName = "";
      state.godotWebFallbackReason = state.godotWebAssetsAvailable ? "" : "assets_unavailable";
      state.godotWebLimitsOpen = false;
      refreshAll();
    } else {
      state.compareMode = "engine";
      state.godotWebReady = false;
      state.godotWebModelInfo = null;
      state.godotWebLoadedSlug = "";
      state.godotWebLocalGlbName = "";
      state.godotWebLimitsOpen = false;
      const host = $("#godot-web-host");
      if (host) {
        host.innerHTML = "";
        host.hidden = true;
      }
      refreshAll();
    }
  }

  async function renderStage() {
    const ch = getChar(state.slug);
    if (!ch) return;
    window.EzClothUI?.setCharacter?.(ch.slug, ch.display_name || ch.slug);
    if (state.godotWebOn) {
      const created = ensureGodotWebStage();
      syncGodotWebModelAndParams({ forceLoad: created });
      if (state.compareMode !== "ab") {
        return;
      }
    }
    const seq = ++state.stageRenderSeq;
    const v = state.view;
    const shot = ch.shots?.[v] || { width: 900, height: v === "face" ? 900 : 1200, fov_v_deg: 24, cam_pos: [], cam_target: [] };
    const ratioCls = v === "face" ? "face-ratio" : "portrait-ratio";
    const pipe = effectivePipeline();
    const combo = effectiveCombo();
    const dsKey = activeDatasetKey();
    const isAb = state.compareMode === "ab";
    const [lSide, rSide, lLblRaw, rLblRaw] = pairSides();
    const blLeftActive = !isAb && state.blenderLiveOn && lSide === "blender";
    const lLbl = isAb ? abLabelText("a") : (blLeftActive ? blenderLabelText() : lLblRaw);
    const rLbl = isAb ? abLabelText("b") : (state.liveRenderOn ? liveLabelText() : rLblRaw);
    const lPipe = leftPipelineFor(lSide);
    const lCombo = leftComboFor(lSide);

    const staticFallback = imgUrl("godot_after", pipe, combo, state.viewMode, ch.slug, v);
    state.currentLeftUrl = isAb ? (state.abBlobUrlA || staticFallback) : imgUrl(lSide, lPipe, lCombo, state.viewMode, ch.slug, v);
    state.currentRightUrl = isAb ? (state.abBlobUrlB || staticFallback) : imgUrl(rSide, pipe, combo, state.viewMode, ch.slug, v);

    const liveTags = [state.blenderLiveOn && isBlenderLeftPair() ? "BL" : "", state.liveRenderOn ? "GD" : ""].filter(Boolean).join("+");
    const subEl = $("#stage-subtitle");
    if (subEl) subEl.textContent = `${ch.display_name} · ${v.toUpperCase()} (${shot.width}×${shot.height}, FOV ${shot.fov_v_deg.toFixed(1)}°) · ${VIEW_MODE_LABELS[state.viewMode]} · ${(anyLiveOn() ? rightPipeline() : pipe).toUpperCase()} / ${anyLiveOn() ? rightCombo() : combo}${liveTags ? ` · LIVE ${liveTags}` : ""}`;

    const lImgAttr = isAb ? 'data-live-ab="a"' : (lSide === "blender" ? 'data-live-blender="1"' : "");
    const rImgAttr = isAb ? 'data-live-ab="b"' : 'data-live-godot="1"';
    const lLblAttr = isAb ? 'class="vp-lbl-a" data-live-ab-label="a"' : (lSide === "blender" ? 'data-live-blender-label="1"' : "");
    const rLblAttr = isAb ? 'class="vp-lbl-b" data-live-ab-label="b"' : 'data-live-label="1"';

    const body = $("#stage-body");
    if (!isAb && state.pair === "3way") {
      const mUrl = await probeMarmosetSlot(ch.slug, v);
      if (seq !== state.stageRenderSeq) return;
      const bUrl = imgUrl("blender", leftPipelineFor("blender"), leftComboFor("blender"), state.viewMode, ch.slug, v);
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
        <div class="shot-card"><header><span data-live-blender-label="1">${esc(state.blenderLiveOn ? blenderLabelText() : `Blender 4.3 (${leftPipelineFor("blender").toUpperCase()})`)}</span><span class="badge">${esc(VIEW_MODE_LABELS[state.viewMode])}</span></header><img data-live-blender="1" src="${esc(bUrl)}" alt="Blender" /></div>
        <div class="shot-card"><header><span>Marmoset Toolbag</span><span class="badge">${mUrl ? "Active" : "Drop-In Slot"}</span></header>${marmosetContent}</div>
        <div class="shot-card"><header><span data-live-label="1">${esc(state.liveRenderOn ? liveLabelText() : `Godot 4.7.2 After (${pipe.toUpperCase()})`)}</span><span class="badge">${esc(state.liveRenderOn ? rightCombo() : combo)}</span></header><img data-live-godot="1" src="${esc(gUrl)}" alt="Godot After" /></div>
      </div>`;
      Promise.all([loadPixels(bUrl), loadPixels(gUrl)]).catch(() => {});
    } else if (state.cmpMode === "curtain") {
      body.innerHTML = `<div class="viewport-frame ${ratioCls}" id="curtain-vp">
        <div class="zoom-layer"><img ${rImgAttr} src="${esc(state.currentRightUrl)}" alt="${esc(rLbl)}" /></div>
        <div class="curtain-overlay" style="clip-path: inset(0 ${100 - state.splitPct}% 0 0);">
          <div class="zoom-layer"><img ${lImgAttr} src="${esc(state.currentLeftUrl)}" alt="${esc(lLbl)}" /></div>
        </div>
        <div class="curtain-handle" style="left:${state.splitPct}%;"></div>
        <div class="vp-labels"><span ${lLblAttr}>${esc(lLbl)}</span><span ${rLblAttr}>${esc(rLbl)}</span></div>
      </div>`;
      applyZoomTransform();
      wireViewportInteractions($("#curtain-vp"), { isCurtain: true });
      Promise.all([loadPixels(state.currentLeftUrl), loadPixels(state.currentRightUrl)]).catch(() => {});
    } else if (state.cmpMode === "side") {
      body.innerHTML = `<div class="side-grid">
        <div class="side-pane"><header><span ${lLblAttr}>${esc(lLbl)}</span><span>${esc(VIEW_MODE_LABELS[state.viewMode])}</span></header>
          <div class="viewport-frame ${ratioCls}" id="side-l"><div class="zoom-layer"><img ${lImgAttr} src="${esc(state.currentLeftUrl)}" alt="${esc(lLbl)}" /></div></div>
        </div>
        <div class="side-pane"><header><span ${rLblAttr}>${esc(rLbl)}</span><span>${esc(isAb ? "GODOT" : (state.liveRenderOn ? rightCombo() : combo))}</span></header>
          <div class="viewport-frame ${ratioCls}" id="side-r"><div class="zoom-layer"><img ${rImgAttr} src="${esc(state.currentRightUrl)}" alt="${esc(rLbl)}" /></div></div>
        </div>
      </div>`;
      applyZoomTransform();
      wireViewportInteractions($("#side-l"));
      wireViewportInteractions($("#side-r"));
      Promise.all([loadPixels(state.currentLeftUrl), loadPixels(state.currentRightUrl)]).catch(() => {});
    } else if (state.cmpMode === "blink") {
      body.innerHTML = `<div class="viewport-frame ${ratioCls}" id="blink-vp">
        <div class="zoom-layer"><img ${rImgAttr} src="${esc(state.currentRightUrl)}" alt="${esc(rLbl)}" /></div>
        <div class="zoom-layer" id="blink-left-layer"><img ${lImgAttr} src="${esc(state.currentLeftUrl)}" alt="${esc(lLbl)}" /></div>
        <div class="vp-labels"><span id="blink-state-lbl">${esc(lLbl)}</span><span>Space 반전</span></div>
      </div>`;
      applyZoomTransform();
      updateBlinkFrame();
      wireViewportInteractions($("#blink-vp"));
      Promise.all([loadPixels(state.currentLeftUrl), loadPixels(state.currentRightUrl)]).catch(() => {});
    } else if (state.cmpMode === "diff") {
      body.innerHTML = `<div class="viewport-frame ${ratioCls}" id="diff-vp">
        <div class="zoom-layer"><canvas id="diff-canvas"></canvas></div>
        <div class="vp-labels"><span>|<em ${lLblAttr} style="font-style:normal;">${esc(lLbl)}</em> − <em ${rLblAttr} style="font-style:normal;">${esc(rLbl)}</em>| × ${state.diffGain}</span><span>${state.diffStyle === "heatmap" ? "Heatmap" : "RGB"}</span></div>
      </div>`;
      applyZoomTransform();
      wireViewportInteractions($("#diff-vp"));
      drawDiffCanvas();
    } else if (state.cmpMode === "quad") {
      body.innerHTML = `<div class="quad-grid">${VIEW_MODES.map((m) => {
        const fbUrl = imgUrl("godot_after", m === "albedo" ? "raw" : pipe, m === "albedo" ? "k1_s1" : combo, m, ch.slug, v);
        const lu = isAb ? (state.abQuadBlobUrlsA[m] || fbUrl) : imgUrl(lSide, m === "albedo" ? "raw" : lPipe, m === "albedo" ? "k1_s1" : lCombo, m, ch.slug, v);
        const ru = isAb ? (state.abQuadBlobUrlsB[m] || fbUrl) : imgUrl(rSide, m === "albedo" ? "raw" : pipe, m === "albedo" ? "k1_s1" : combo, m, ch.slug, v);
        const ms = isAb ? null : getMetric(dsKey, m, ch.slug, v);
        const qLImg = isAb ? `data-live-ab-mode="a:${m}"` : (lSide === "blender" ? `data-live-blender-mode="${m}"` : "");
        const qRImg = isAb ? `data-live-ab-mode="b:${m}"` : `data-live-godot-mode="${m}"`;
        return `<div class="quad-cell" data-qmode="${m}">
          <header><span>${esc(VIEW_MODE_LABELS[m])} (더블클릭 확대)</span><span class="qstat">${ms ? `fgMAE ${ms.fgMAE.toFixed(4)} · ${ms.hueAng.toFixed(1)}°` : ""}</span></header>
          <div class="viewport-frame ${ratioCls}" data-ql="${esc(lu)}" data-qr="${esc(ru)}">
            <div class="zoom-layer"><img ${qRImg} src="${esc(ru)}" alt="${esc(rLbl)} ${m}" /></div>
            <div class="curtain-overlay" style="clip-path: inset(0 ${100 - state.splitPct}% 0 0);">
              <div class="zoom-layer"><img ${qLImg} src="${esc(lu)}" alt="${esc(lLbl)} ${m}" /></div>
            </div>
            <div class="curtain-handle" style="left:${state.splitPct}%;"></div>
            <div class="vp-labels"><span ${lLblAttr}>${esc(lLbl)}</span><span ${rLblAttr}>${esc(rLbl)}</span></div>
          </div>
        </div>`;
      }).join("")}</div>`;
      applyZoomTransform();
      body.querySelectorAll(".quad-cell").forEach((cell) => {
        const vp = cell.querySelector(".viewport-frame");
        wireViewportInteractions(vp, { isCurtain: true });
        Promise.all([loadPixels(vp.dataset.ql), loadPixels(vp.dataset.qr)]).catch(() => {});
        cell.addEventListener("dblclick", () => {
          state.viewMode = cell.dataset.qmode;
          state.cmpMode = "curtain";
          refreshAll();
        });
      });
    }

    restartBlinkTimer();
    if (isAb) {
      requestLiveAbRender({ a: true, b: true });
    } else {
      if (state.liveRenderOn) {
        requestLiveGodotRender();
      }
      if (state.blenderLiveOn && isBlenderLeftPair()) {
        requestLiveBlenderRender();
      }
    }

    const m = getMetric(dsKey, state.viewMode, ch.slug, v);
    const mb = getMetric("raw_before_k1_s1", state.viewMode, ch.slug, v);
    const smBar = $("#shot-metrics-bar");
    if (smBar && m) {
      const maeTxt = dsKey === "raw_after_k1_s1" && mb ? `${mb.fgMAE.toFixed(4)} → ${m.fgMAE.toFixed(4)}` : `${m.fgMAE.toFixed(4)} (${m.fgMAE255.toFixed(1)}/255)`;
      smBar.innerHTML = [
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
    $("#table-title").dataset.tip = `${state.metrics.datasets[dsKey]?.label || dsKey} · ${VIEW_MODE_LABELS[state.viewMode]} (행 클릭 시 해당 샷으로 이동)`;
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
      });
    });
  }

  function refreshAll() {
    if (isLitOnlyStatic(state.slug) && !anyLiveOn()) {
      state.pair = "b_after";
      state.pipeline = "raw";
      state.viewMode = "lit";
      state.keyOn = true;
      state.skyOn = true;
    }
    syncControlStates();
    renderThumbStrip();
    renderStage();
    if (state.lowerTab === "metrics") renderTable();
    renderKpis();
  }

  function closePresets() {
    $("#workspace-layout").classList.remove("show-presets");
    $("#mobile-presets").setAttribute("aria-expanded","false");
  }

  function wireControls() {
    for (const [id,group,key] of [["collection","collection-filters","col"],["view","view-tabs","view"]]) {
      const select = $("#mobile-" + id);
      const btns = [...$("#" + group).querySelectorAll("button")];
      select.replaceChildren(...btns.map(btn => new Option(btn.textContent,btn.dataset[key])));
      select.onchange = () => btns.find(btn => btn.dataset[key] === select.value)?.click();
    }
    $("#mobile-character").onchange = e => { state.slug = e.target.value; closePresets(); refreshAll(); };
    $("#mobile-presets").onclick = e => {
      const opened = $("#workspace-layout").classList.toggle("show-presets");
      e.currentTarget.setAttribute("aria-expanded",String(opened));
    };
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
        if (!anyLiveOn() && (state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face")) {
          state.pipeline = "raw";
        }
        if (state.liveRenderOn) {
          if (state.pair === "b_after" || state.pair === "bef_after") {
            state.liveOpts.style = 0;
            applyLiveFtPreset(1);
          } else if (state.pair === "after_face" || state.pair === "b_face") {
            state.liveOpts.style = 0;
            applyLiveFtPreset(1);
          } else if (state.pair === "b_before") {
            state.liveOpts.style = 1;
            applyLiveFtPreset(0);
          }
          syncLiveUi();
        }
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
    $("#ab-viewmode-tabs")?.querySelectorAll("button").forEach((btn) =>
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
    $("#ab-cmpmode-tabs")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.cmpMode = btn.dataset.cmpmode;
        refreshAll();
      })
    );
    $("#vp-overlay-toggle")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.cmpMode = btn.dataset.vpCmp;
        if (state.pair === "3way") state.pair = "b_after";
        refreshAll();
      })
    );
    $("#vp-compare-mode-toggle")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        const nextMode = btn.dataset.vpMode;
        if (nextMode === state.compareMode) return;
        const canAb = state.godotLiveAvailable || state.godotWebOn;
        if (nextMode === "ab" && !canAb) return;
        if (state.godotWebOn && nextMode === "engine") return;
        if (!state.godotWebOn && nextMode === "web3d") return;
        state.compareMode = nextMode;
        if (nextMode === "ab") {
          ensureAbSlots();
          if (state.pair === "3way") state.pair = "b_after";
        } else {
          state.abRenderToken++;
          state.abDirtyA = false;
          state.abDirtyB = false;
          clearWebSnapPending();
        }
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

    // Collapsible left Cam/Preset sidebar
    $("#toggle-sidebar-btn")?.addEventListener("click", () => {
      applySidebarState(!state.sidebarCollapsed);
    });
    $("#vp-sidebar-open-btn")?.addEventListener("click", () => {
      applySidebarState(false);
    });
    document.querySelector(".sidebar-collapsed-label")?.addEventListener("click", () => {
      applySidebarState(false);
    });

    // Lower menu tabs
    $("#lower-tabs-bar")?.querySelectorAll("button[data-ltab]").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.lowerTab = btn.dataset.ltab;
        if (state.lowerTab === "metrics") renderTable();
        syncLowerTabs();
      })
    );

    // Vertical viewport resize handle
    const rHandle = $("#vp-resize-handle");
    if (rHandle) {
      let dragging = false;
      let startY = 0;
      let startH = state.vpHeight;
      rHandle.addEventListener("pointerdown", (e) => {
        dragging = true;
        startY = e.clientY;
        startH = $(".stage-wrap").offsetHeight;
        rHandle.classList.add("dragging");
        rHandle.setPointerCapture(e.pointerId);
      });
      rHandle.addEventListener("pointermove", (e) => {
        if (!dragging) return;
        applyViewportHeight(startH + (e.clientY - startY));
      });
      const endDrag = () => {
        if (!dragging) return;
        dragging = false;
        rHandle.classList.remove("dragging");
      };
      rHandle.addEventListener("pointerup", endDrag);
      rHandle.addEventListener("pointercancel", endDrag);
      rHandle.addEventListener("dblclick", () => applyViewportHeight(Math.min(500, Math.max(280, Math.round(window.innerHeight * 0.48)))));
    }
    window.addEventListener("resize", () => applyViewportHeight(state.vpHeight, { persist: false }));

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
      else if (k === "k" && (state.compareMode === "ab" ? state.viewMode !== "albedo" : !$("#toggle-key").disabled)) {
        if (state.compareMode === "ab") {
          ensureAbSlots();
          const next = !(state.ab.a.keyOn && state.ab.b.keyOn);
          state.ab.a.keyOn = next;
          state.ab.b.keyOn = next;
          syncAbUi();
          requestLiveAbRender({ a: true, b: true });
        } else {
          state.keyOn = !state.keyOn;
          refreshAll();
        }
      }
      else if (k === "s" && (state.compareMode === "ab" ? state.viewMode !== "albedo" : !$("#toggle-sky").disabled)) {
        if (state.compareMode === "ab") {
          ensureAbSlots();
          const next = !(state.ab.a.skyOn && state.ab.b.skyOn);
          state.ab.a.skyOn = next;
          state.ab.b.skyOn = next;
          syncAbUi();
          requestLiveAbRender({ a: true, b: true });
        } else {
          state.skyOn = !state.skyOn;
          refreshAll();
        }
      }
      else if (k === "p" && (state.compareMode === "ab" || anyLiveOn() || (state.pair !== "b_before" && state.pair !== "bef_after" && state.pair !== "after_face" && state.pair !== "b_face"))) {
        if (state.compareMode === "ab") {
          ensureAbSlots();
          const next = state.ab.a.pipeline === "raw" ? "agx" : "raw";
          state.ab.a.pipeline = next;
          state.ab.b.pipeline = next;
          if (next === "agx" && state.viewMode === "albedo") state.viewMode = "lit";
          syncAbUi();
          requestLiveAbRender({ a: true, b: true });
        } else {
          state.pipeline = state.pipeline === "raw" ? "agx" : "raw";
          if (state.pipeline === "agx" && state.viewMode === "albedo") state.viewMode = "lit";
          refreshAll();
        }
      } else if (k === "l" && state.godotLiveAvailable) {
        toggleLiveRender();
      } else if (k === "b" && state.blenderLiveAvailable) {
        toggleBlenderLive();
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

  function toggleLiveRender() {
    if (!state.godotLiveAvailable) return;
    state.liveRenderOn = !state.liveRenderOn;
    if (!state.liveRenderOn) {
      state.liveRenderToken++;
      refreshAll();
    } else {
      syncControlStates();
      requestLiveGodotRender();
    }
  }

  function toggleBlenderLive() {
    if (!state.blenderLiveAvailable) return;
    state.blenderLiveOn = !state.blenderLiveOn;
    if (!state.blenderLiveOn) {
      state.blenderRenderToken++;
      refreshAll();
    } else {
      syncControlStates();
      requestLiveBlenderRender();
    }
  }

  function triggerLiveOptionChange({ syncGodot = true, syncBlender = false } = {}) {
    if (state.godotWebOn) {
      syncLiveUi();
      syncControlStates();
      if (syncGodot) {
        postToGodotWeb({ type: "sync_params", params: buildGodotWebParams() });
      }
      return;
    }
    if (syncGodot && state.godotLiveAvailable && !state.liveRenderOn) {
      state.liveRenderOn = true;
    }
    if (syncBlender && state.blenderLiveAvailable && !state.blenderLiveOn) {
      state.blenderLiveOn = true;
    }
    // If the user explicitly tweaks a Blender-only option while left side is not Blender, switch to show Blender immediately.
    if (syncBlender && !syncGodot && state.blenderLiveAvailable && !isBlenderLeftPair()) {
      state.pair = state.pair === "after_face" ? "b_face" : "b_after";
      refreshAll();
      return;
    }
    syncLiveUi();
    syncControlStates();
    if (syncGodot && state.godotLiveAvailable && state.liveRenderOn) {
      requestLiveGodotRender();
    }
    if (syncBlender && state.blenderLiveAvailable && state.blenderLiveOn && isBlenderLeftPair()) {
      requestLiveBlenderRender();
    }
  }

  function wireLiveControls() {
    $("#toggle-godot-web")?.addEventListener("click", () => toggleGodotWeb());
    $("#toggle-live-render")?.addEventListener("click", toggleLiveRender);
    $("#toggle-blender-live")?.addEventListener("click", toggleBlenderLive);

    $("#live-reset-btn")?.addEventListener("click", () => {
      state.liveOpts = defaultLiveOpts();
      state.guideOpts = defaultGuideOpts();
      state.guidePreset = "";
      state.blenderOpts = defaultBlenderOpts();
      triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
    });
    $("#live-fmt-select")?.addEventListener("change", (e) => {
      state.liveOpts.fmt = e.target.value;
      triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
    });
    for (const [sel, key] of [["#live-cast-shadow", "castShadow"], ["#live-fill-on", "fillOn"], ["#live-outline", "outline"]]) {
      $(sel)?.addEventListener("change", (e) => {
        state.liveOpts[key] = e.target.checked;
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      });
    }
    $("#live-outline-color")?.addEventListener("input", (e) => {
      state.liveOpts.outlineColor = e.target.value;
      triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
    });
    $("#live-outline-color-reset")?.addEventListener("click", () => {
      state.liveOpts.outlineColor = "";
      triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
    });
    const sharedSliders = [
      ["#live-key-yaw", "#out-key-yaw", "keyYaw", (v) => `${v}°`],
      ["#live-key-pitch", "#out-key-pitch", "keyPitch", (v) => `${v}°`],
      ["#live-key-scale", "#out-key-scale", "keyScale", (v) => `${v.toFixed(2)}×`],
      ["#live-key-temp", "#out-key-temp", "keyTemp", (v) => v.toFixed(2)],
      ["#live-fill-scale", "#out-fill-scale", "fillScale", (v) => `${v.toFixed(2)}×`],
      ["#live-fill-yaw", "#out-fill-yaw", "fillYaw", (v) => `${v}°`],
      ["#live-sky-scale", "#out-sky-scale", "skyScale", (v) => `${v.toFixed(2)}×`],
      ["#live-exposure", "#out-exposure", "exposure", (v) => `${v >= 0 ? "+" : ""}${v.toFixed(1)} EV`],
      ["#live-ramp-shift", "#out-ramp-shift", "rampShift", (v) => `${v >= 0 ? "+" : ""}${v.toFixed(2)}`],
      ["#live-ramp-width", "#out-ramp-width", "rampWidth", (v) => `${v.toFixed(1)}×`],
      ["#live-rim-scale", "#out-rim-scale", "rimScale", (v) => `${v.toFixed(2)}×`],
      ["#live-outline-scale", "#out-outline-scale", "outlineScale", (v) => v.toFixed(2)],
      ["#live-cam-lens", "#out-cam-lens", "camLensScale", (v) => `${v.toFixed(2)}×`],
    ];
    for (const [sel, outSel, key, fmtFn] of sharedSliders) {
      $(sel)?.addEventListener("input", (e) => {
        const val = Number(e.target.value);
        state.liveOpts[key] = val;
        const outEl = $(outSel);
        if (outEl) outEl.textContent = fmtFn(val);
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      });
    }

    // Blender-only controls
    $("#bl-samples")?.addEventListener("change", (e) => {
      state.blenderOpts.samples = Number(e.target.value);
      triggerLiveOptionChange({ syncGodot: false, syncBlender: true });
    });
    $("#bl-look")?.addEventListener("change", (e) => {
      state.blenderOpts.look = e.target.value;
      triggerLiveOptionChange({ syncGodot: false, syncBlender: true });
    });
    $("#bl-jitter")?.addEventListener("change", (e) => {
      state.blenderOpts.jitter = e.target.checked;
      triggerLiveOptionChange({ syncGodot: false, syncBlender: true });
    });
    const blSliders = [
      ["#bl-sun-angle", "#out-bl-sun-angle", "sunAngle", (v) => `${v.toFixed(1)}°`],
      ["#bl-sfilter", "#out-bl-sfilter", "shadowFilter", (v) => v.toFixed(1)],
    ];
    for (const [sel, outSel, key, fmtFn] of blSliders) {
      $(sel)?.addEventListener("input", (e) => {
        const val = Number(e.target.value);
        state.blenderOpts[key] = val;
        const outEl = $(outSel);
        if (outEl) outEl.textContent = fmtFn(val);
        triggerLiveOptionChange({ syncGodot: false, syncBlender: true });
      });
    }

    // Top-of-viewport rotary gizmos (charYaw, keyYaw, camYaw) & backlight toggle
    const wrapYaw = (deg) => {
      let d = Math.round(deg / 5) * 5;
      while (d > 180) d -= 360;
      while (d < -180) d += 360;
      return d === -0 ? 0 : d;
    };
    const topGizmosEl = $("#vp-top-gizmos");
    if (topGizmosEl) {
      for (const evtName of ["pointerdown", "pointermove", "pointerup", "wheel", "dblclick", "click"]) {
        topGizmosEl.addEventListener(evtName, (e) => e.stopPropagation());
      }
    }
    const readWind = () => {
      const wind = window.EzClothUI?.getSimConfig?.()?.wind || {};
      return { yaw: Number(wind.azimuth_deg ?? 0), strength: Number(wind.strength ?? 1) };
    };
    const applyWind = (yaw, strength) => {
      const nextYaw = wrapYaw(yaw);
      const nextStrength = Math.max(0, Math.min(3, Math.round(Number(strength) * 10) / 10));
      window.EzClothUI?.setWind?.(nextYaw, nextStrength);
      syncLiveUi();
    };
    // Critically damped angular motion. Preserve velocity when the target changes.
    let turnTarget = null, turnSpeed = 0, turnFrame = 0, turnTime = 0;
    const wrapAngle = degrees => ((degrees % 360 + 540) % 360) - 180;
    function advanceTurn() {
      const now = performance.now();
      const dt = Math.min(0.04, Math.max(0.001, (now - turnTime) / 1000));
      turnTime = now;
      const options = cameraOptions();
      const angle = options[0].charYaw;
      const error = wrapAngle(angle - turnTarget);
      const omega = 19;
      const decay = Math.exp(-omega * dt);
      const impulse = turnSpeed + omega * error;
      const next = (error + impulse * dt) * decay;
      turnSpeed = (turnSpeed - omega * impulse * dt) * decay;
      const done = Math.abs(next) < 0.035 && Math.abs(turnSpeed) < 0.8;
      const value = done ? turnTarget : wrapAngle(turnTarget + next);
      for (const opts of options) opts.charYaw = value;
      if (done) {
        turnTarget = null;
        turnSpeed = turnFrame = 0;
      } else {
        turnFrame = requestAnimationFrame(advanceTurn);
      }
      syncDial("#gizmo-char-yaw", "#hand-char-yaw", "#out-gizmo-char-yaw", value);
      if (state.compareMode === "ab") {
        requestLiveAbRender({ a: true, b: true });
      } else if (state.godotWebOn && state.godotWebReady) {
        postToGodotWeb({ type: "sync_params", params: { char_yaw_only: true, char_yaw_deg: value } });
      } else {
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      }
    }
    function turnCharacter(angle) {
      turnTarget = angle;
      if (turnFrame) return;
      turnTime = performance.now() - 8;
      turnFrame = requestAnimationFrame(advanceTurn);
    }
    const applyGizmoValue = (key, val) => {
      if (key === "charYaw") return turnCharacter(val);
      if (key === "camYaw") clearFlyLook();
      if (key === "windYaw") {
        applyWind(val, readWind().strength);
        return;
      }
      if (state.compareMode === "ab") {
        ensureAbSlots();
        state.ab.a.liveOpts[key] = val;
        state.ab.b.liveOpts[key] = val;
        syncLiveUi();
        syncAbUi();
        requestLiveAbRender({ a: true, b: true });
      } else {
        state.liveOpts[key] = val;
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      }
    };
    const readGizmoValue = (key) => (
      key === "charYaw" && turnTarget !== null ? turnTarget : key === "windYaw" ? readWind().yaw : (state.compareMode === "ab" && state.ab.a ? Number(state.ab.a.liveOpts[key] || 0) : Number(state.liveOpts[key] || 0))
    );
    document.querySelectorAll(".gizmo-dial[data-gizmo]").forEach((dial) => {
      const key = dial.dataset.gizmo;
      let dragging = false;
      let startX = 0;
      let startVal = 0;
      dial.addEventListener("pointerdown", (e) => {
        e.preventDefault();
        e.stopPropagation();
        dragging = true;
        startX = e.clientX;
        startVal = readGizmoValue(key);
        dial.classList.add("dragging");
        dial.setPointerCapture(e.pointerId);
      });
      dial.addEventListener("pointermove", (e) => {
        if (!dragging) return;
        e.stopPropagation();
        const nextVal = key === "charYaw" ? wrapAngle(startVal + (e.clientX - startX) * 0.65)
          : wrapYaw(startVal + (e.clientX - startX) * 1.2);
        if (nextVal !== readGizmoValue(key)) {
          applyGizmoValue(key, nextVal);
        }
      });
      const endDial = (e) => {
        if (!dragging) return;
        if (e) e.stopPropagation();
        dragging = false;
        dial.classList.remove("dragging");
      };
      dial.addEventListener("pointerup", endDial);
      dial.addEventListener("pointercancel", endDial);
      dial.addEventListener("wheel", (e) => {
        e.preventDefault();
        e.stopPropagation();
        const step = e.deltaY < 0 ? 15 : -15;
        applyGizmoValue(key, wrapYaw(readGizmoValue(key) + step));
      }, { passive: false });
      dial.addEventListener("dblclick", (e) => {
        e.stopPropagation();
        applyGizmoValue(key, 0);
      });
      dial.addEventListener("keydown", (e) => {
        if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
          e.preventDefault();
          e.stopPropagation();
          applyGizmoValue(key, wrapYaw(readGizmoValue(key) + (e.key === "ArrowRight" ? 15 : -15)));
        } else if (e.key === "Home" || e.key === "0") {
          e.preventDefault();
          e.stopPropagation();
          applyGizmoValue(key, 0);
        }
      });
    });
    let lastBacklight = state.liveOpts.backlight > 0.001 ? state.liveOpts.backlight : 1.0;
    const clampBl = (v) => Math.max(0.0, Math.min(3.0, Math.round(v * 10) / 10));
    $("#gizmo-backlight-icon")?.addEventListener("click", (e) => {
      e.stopPropagation();
      const cur = readGizmoValue("backlight");
      let next;
      if (cur > 0.001) {
        lastBacklight = cur;
        next = 0.0;
      } else {
        next = lastBacklight > 0.001 ? lastBacklight : 1.0;
      }
      applyGizmoValue("backlight", next);
    });
    $("#gizmo-backlight-icon")?.addEventListener("dblclick", (e) => {
      e.stopPropagation();
      lastBacklight = 1.0;
      applyGizmoValue("backlight", 1.0);
    });
    document.querySelectorAll(".gizmo-power[data-power]").forEach((dial) => {
      let dragX = 0;
      let dragValue = 0;
      let dragging = false;
      const getValue = () => dial.dataset.power === "wind" ? readWind().strength : readGizmoValue("backlight");
      const apply = (value) => {
        const next = clampBl(value);
        if (dial.dataset.power === "wind") applyWind(readWind().yaw, next);
        else {
          if (next > 0.001) lastBacklight = next;
          applyGizmoValue("backlight", next);
        }
      };
      dial.addEventListener("pointerdown", (e) => {
        if (e.target.closest("button")) return;
        e.preventDefault(); e.stopPropagation();
        dragging = true; dragX = e.clientX; dragValue = getValue();
        dial.setPointerCapture(e.pointerId); dial.classList.add("dragging");
      });
      dial.addEventListener("pointermove", (e) => {
        if (!dragging) return;
        e.stopPropagation(); apply(dragValue + (e.clientX - dragX) * 0.02);
      });
      const finish = () => { dragging = false; dial.classList.remove("dragging"); };
      dial.addEventListener("pointerup", finish);
      dial.addEventListener("pointercancel", finish);
      dial.addEventListener("wheel", (e) => {
        e.preventDefault(); e.stopPropagation(); apply(getValue() + (e.deltaY < 0 ? 0.1 : -0.1));
      }, { passive: false });
      dial.addEventListener("dblclick", (e) => { e.stopPropagation(); if (!e.target.closest("button")) apply(1); });
      dial.addEventListener("keydown", (e) => {
        if (!["ArrowLeft", "ArrowRight", "Home"].includes(e.key)) return;
        e.preventDefault(); e.stopPropagation();
        apply(e.key === "Home" ? 1 : getValue() + (e.key === "ArrowRight" ? 0.1 : -0.1));
      });
    });
    $("#gizmo-reset-btn")?.addEventListener("click", (e) => {
      e.stopPropagation();
      resetCamera();
      turnCharacter(0);
      lastBacklight = 1.0;
      applyWind(0, 1);
      if (state.compareMode === "ab") {
        ensureAbSlots();
        for (const k of ["keyYaw", "camYaw"]) {
          state.ab.a.liveOpts[k] = 0;
          state.ab.b.liveOpts[k] = 0;
        }
        state.ab.a.liveOpts.backlight = 1.0;
        state.ab.b.liveOpts.backlight = 1.0;
        syncLiveUi();
        syncAbUi();
        requestLiveAbRender({ a: true, b: true });
      } else {
        state.liveOpts.keyYaw = 0;
        state.liveOpts.camYaw = 0;
        state.liveOpts.backlight = 1.0;
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      }
    });

    // Shared Face Toon controls (BL+GD) + Godot-only style/preset
    $("#live-ft-preset-tabs")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        applyLiveFtPreset(Number(btn.dataset.ftpreset));
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      })
    );
    $("#live-style")?.addEventListener("change", (e) => {
      state.liveOpts.style = Number(e.target.value);
      triggerLiveOptionChange({ syncGodot: true, syncBlender: false });
    });
    $("#live-preset")?.addEventListener("change", (e) => {
      state.liveOpts.preset = Number(e.target.value);
      triggerLiveOptionChange({ syncGodot: true, syncBlender: false });
    });
    $("#live-ft-nmode")?.addEventListener("change", (e) => {
      state.liveOpts.ftPreset = -1;
      state.liveOpts.ftNMode = Number(e.target.value);
      triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
    });
    const chkBindings = [
      ["#live-ft-skin", "ftSkin", true],
      ["#live-ft-smooth", "ftSmooth", true],
      ["#live-ft-omask", "ftOmask", true],
    ];
    for (const [sel, key, customFt] of chkBindings) {
      $(sel)?.addEventListener("change", (e) => {
        if (customFt) state.liveOpts.ftPreset = -1;
        state.liveOpts[key] = e.target.checked;
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      });
    }
    const sliderBindings = [
      ["#live-ft-nblend", "#out-ft-nblend", "ftNBlend", true, (v) => v.toFixed(2)],
      ["#live-ft-pitch", "#out-ft-pitch", "ftPitch", true, (v) => v.toFixed(2)],
      ["#live-ft-soft", "#out-ft-soft", "ftSoft", true, (v) => v.toFixed(2)],
      ["#live-ft-mouth", "#out-ft-mouth", "ftMouth", true, (v) => v.toFixed(2)],
      ["#live-ft-sss", "#out-ft-sss", "ftSss", true, (v) => v.toFixed(2)],
      ["#live-ft-fshw", "#out-ft-fshw", "ftFshw", true, (v) => v.toFixed(2)],
    ];
    for (const [sel, outSel, key, customFt, fmtFn] of sliderBindings) {
      $(sel)?.addEventListener("input", (e) => {
        const val = Number(e.target.value);
        if (customFt) state.liveOpts.ftPreset = -1;
        state.liveOpts[key] = val;
        const outEl = $(outSel);
        if (outEl) outEl.textContent = fmtFn(val);
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      });
    }

    // Cartoon Guide preset & pillar filter controls
    $("#guide-preset-tabs")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        const name = btn.dataset.gpreset;
        const preset = GUIDE_PRESETS[name];
        if (!preset) return;
        state.guidePreset = name;
        state.guideOpts = { ...preset.guide };
        applyLiveFtPreset(preset.ftPreset);
        triggerLiveOptionChange({ syncGodot: true, syncBlender: true });
      })
    );
    $("#guide-pillar-tabs")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.guidePillar = btn.dataset.pillar;
        syncGuideUi();
    syncLowerTabs();
      })
    );

    const cgChange = (syncBlender = true) => {
      state.guidePreset = "custom";
      triggerLiveOptionChange({ syncGodot: true, syncBlender });
    };

    // 1) Outline Proxy & Screen-Space
    $("#cg-out-proxy")?.addEventListener("change", (e) => { state.guideOpts.outProxy = e.target.checked; cgChange(); });
    $("#cg-out-ss")?.addEventListener("change", (e) => {
      state.guideOpts.outSs = e.target.checked;
      if (e.target.checked) state.guideOpts.outProxy = true;
      cgChange();
    });
    for (const [sel, key, autoSs] of [
      ["#cg-out-px", "outPx", true],
      ["#cg-out-far-scale", "outFarScale", true],
      ["#cg-out-face-scale", "outFaceScale", false],
      ["#cg-out-far-col", "outFarCol", true],
    ]) {
      $(sel)?.addEventListener("input", (e) => {
        state.guideOpts[key] = Number(e.target.value);
        state.guideOpts.outProxy = true;
        if (autoSs) state.guideOpts.outSs = true;
        cgChange();
      });
    }

    // 2) Face Toon & Face-Weight
    $("#cg-face-on")?.addEventListener("change", (e) => {
      if (e.target.checked) {
        applyLiveFtPreset(1);
        state.guideOpts.ftFWeight = true;
      } else {
        applyLiveFtPreset(0);
        state.guideOpts.ftFWeight = false;
      }
      cgChange();
    });
    $("#cg-ft-fweight")?.addEventListener("change", (e) => { state.guideOpts.ftFWeight = e.target.checked; cgChange(); });
    $("#cg-ft-fw-falloff")?.addEventListener("input", (e) => {
      state.guideOpts.ftFwFalloff = Number(e.target.value);
      state.guideOpts.ftFWeight = true;
      cgChange();
    });

    // 3) UV Checker (BL+GD)
    $("#cg-uv-check")?.addEventListener("change", (e) => { state.guideOpts.uvCheck = e.target.checked; cgChange(true); });
    $("#cg-uv-scale")?.addEventListener("input", (e) => { state.guideOpts.uvScale = Number(e.target.value); state.guideOpts.uvCheck = true; cgChange(true); });
    $("#cg-uv-blend")?.addEventListener("input", (e) => { state.guideOpts.uvBlend = Number(e.target.value); state.guideOpts.uvCheck = true; cgChange(true); });

    // 4) DF Ink
    $("#cg-df-ink")?.addEventListener("change", (e) => { state.guideOpts.dfInk = e.target.checked; cgChange(); });
    $("#cg-df-col")?.addEventListener("input", (e) => { state.guideOpts.dfCol = e.target.value; state.guideOpts.dfInk = true; cgChange(); });
    for (const [sel, key] of [["#cg-df-near", "dfNear"], ["#cg-df-far", "dfFar"], ["#cg-df-str", "dfStr"]]) {
      $(sel)?.addEventListener("input", (e) => { state.guideOpts[key] = Number(e.target.value); state.guideOpts.dfInk = true; cgChange(); });
    }

    // 5) Cavity AO
    $("#cg-ao-on")?.addEventListener("change", (e) => { state.guideOpts.aoOn = e.target.checked; cgChange(); });
    $("#cg-ao-pre")?.addEventListener("change", (e) => { state.guideOpts.aoPre = e.target.checked; state.guideOpts.aoOn = true; cgChange(); });
    $("#cg-ao-str")?.addEventListener("input", (e) => { state.guideOpts.aoStr = Number(e.target.value); state.guideOpts.aoOn = true; cgChange(); });

    // 6) Hair Gloss
    $("#cg-hair-gloss")?.addEventListener("change", (e) => { state.guideOpts.hairGloss = e.target.checked; cgChange(); });
    $("#cg-hg-mode")?.addEventListener("change", (e) => { state.guideOpts.hgMode = Number(e.target.value); state.guideOpts.hairGloss = true; cgChange(); });
    $("#cg-hg-step")?.addEventListener("change", (e) => { state.guideOpts.hgStep = e.target.checked; state.guideOpts.hairGloss = true; cgChange(); });
    for (const [sel, key] of [["#cg-hg-str", "hgStr"], ["#cg-hg-shift", "hgShift"], ["#cg-hg-exp", "hgExp"]]) {
      $(sel)?.addEventListener("input", (e) => { state.guideOpts[key] = Number(e.target.value); state.guideOpts.hairGloss = true; cgChange(); });
    }

    // 7) FX Glow
    $("#cg-fx-glow")?.addEventListener("change", (e) => { state.guideOpts.fxGlow = e.target.checked; cgChange(); });
    $("#cg-fx-mode")?.addEventListener("change", (e) => { state.guideOpts.fxMode = Number(e.target.value); state.guideOpts.fxGlow = true; cgChange(); });
    for (const [sel, key] of [["#cg-fx-str", "fxStr"], ["#cg-fx-thresh", "fxThresh"]]) {
      $(sel)?.addEventListener("input", (e) => { state.guideOpts[key] = Number(e.target.value); state.guideOpts.fxGlow = true; cgChange(); });
    }

    // 8) Multi-Tone Cel Ramp & Guard (BL+GD for celTones/mid/deep)
    $("#cg-cel-on")?.addEventListener("change", (e) => {
      if (e.target.checked) {
        if (state.guideOpts.celTones <= 2) state.guideOpts.celTones = 3;
      } else {
        state.guideOpts.celTones = 2;
        state.guideOpts.hiGuard = false;
        state.guideOpts.shLift = 0.0;
      }
      cgChange(true);
    });
    $("#cg-cel-tones-tabs")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.guideOpts.celTones = Number(btn.dataset.cel);
        cgChange(true);
      })
    );
    $("#cg-hi-guard")?.addEventListener("change", (e) => { state.guideOpts.hiGuard = e.target.checked; cgChange(); });
    $("#cg-cel-mid")?.addEventListener("input", (e) => {
      state.guideOpts.celMid = Number(e.target.value);
      if (state.guideOpts.celTones <= 2) state.guideOpts.celTones = 3;
      cgChange(true);
    });
    $("#cg-cel-deep")?.addEventListener("input", (e) => {
      state.guideOpts.celDeep = Number(e.target.value);
      if (state.guideOpts.celTones <= 2) state.guideOpts.celTones = 3;
      cgChange(true);
    });
    $("#cg-sh-lift")?.addEventListener("input", (e) => { state.guideOpts.shLift = Number(e.target.value); cgChange(); });

    // 9) Halftone
    $("#cg-ht-on")?.addEventListener("change", (e) => {
      state.guideOpts.htMode = e.target.checked ? (state.guideOpts.htMode || 1) : 0;
      cgChange();
    });
    $("#cg-ht-mode-tabs")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.guideOpts.htMode = Number(btn.dataset.ht);
        cgChange();
      })
    );
    for (const [sel, key] of [["#cg-ht-pitch", "htPitch"], ["#cg-ht-str", "htStr"], ["#cg-ht-lo", "htLo"], ["#cg-ht-hi", "htHi"]]) {
      $(sel)?.addEventListener("input", (e) => {
        state.guideOpts[key] = Number(e.target.value);
        if (state.guideOpts.htMode === 0) state.guideOpts.htMode = 1;
        cgChange();
      });
    }

    // 10) Overlap Part-ID Buffer
    $("#cg-ovl-on")?.addEventListener("change", (e) => { state.guideOpts.ovlOn = e.target.checked; cgChange(); });
    $("#cg-ovl-col")?.addEventListener("input", (e) => { state.guideOpts.ovlCol = e.target.value; state.guideOpts.ovlOn = true; cgChange(); });
    for (const [sel, key] of [["#cg-ovl-rad", "ovlRad"], ["#cg-ovl-thr", "ovlThr"], ["#cg-ovl-str", "ovlStr"]]) {
      $(sel)?.addEventListener("input", (e) => { state.guideOpts[key] = Number(e.target.value); state.guideOpts.ovlOn = true; cgChange(); });
    }

    // 11) Tonemap & 33^3 Inverse LUT
    $("#cg-inv-lut")?.addEventListener("change", (e) => {
      toggleLut(state.guideOpts, e.target.checked);
      cgChange();
    });
    $("#cg-tonemap-tabs")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.guideOpts.tonemap = btn.dataset.tm;
        if (state.guideOpts.tonemap === "linear") state.guideOpts.invLut = false;
        cgChange();
      })
    );
    $("#cg-inv-lut-str")?.addEventListener("input", (e) => {
      state.guideOpts.invLutStr = Number(e.target.value);
      toggleLut(state.guideOpts, state.guideOpts.invLutStr > 0);
      cgChange();
    });

    // 12) Diagnostics
    $("#cg-diag-tabs")?.querySelectorAll("button").forEach((btn) =>
      btn.addEventListener("click", () => {
        state.guideOpts.diag = Number(btn.dataset.diag);
        cgChange();
      })
    );
  }

  const AB_COMMON_SLIDERS = [
    ["backlight", "Backlight ×", 0, 3, 0.1, (v) => `${v.toFixed(1)}×`],
    ["keyYaw", "Key Yaw (°)", -180, 180, 5, (v) => `${v}°`],
    ["keyPitch", "Key Pitch (°)", -45, 45, 5, (v) => `${v}°`],
    ["keyScale", "Key Energy ×", 0.2, 2.5, 0.05, (v) => `${v.toFixed(2)}×`],
    ["keyTemp", "Key Temp", -1, 1, 0.05, (v) => v.toFixed(2)],
    ["fillScale", "Fill Energy ×", 0, 2.5, 0.05, (v) => `${v.toFixed(2)}×`],
    ["fillYaw", "Fill Yaw (°)", -180, 180, 5, (v) => `${v}°`],
    ["skyScale", "Sky Ambient ×", 0, 2.5, 0.05, (v) => `${v.toFixed(2)}×`],
    ["exposure", "Exposure EV", -2, 2, 0.1, (v) => `${v >= 0 ? "+" : ""}${v.toFixed(1)} EV`],
    ["rampShift", "Ramp Shift", -0.3, 0.3, 0.01, (v) => `${v >= 0 ? "+" : ""}${v.toFixed(2)}`],
    ["rampWidth", "Ramp Width ×", 0.1, 5.0, 0.1, (v) => `${v.toFixed(1)}×`],
    ["rimScale", "Rim Strength ×", 0, 3.0, 0.05, (v) => `${v.toFixed(2)}×`],
    ["outlineScale", "Outline Scale", 0, 2.5, 0.05, (v) => v.toFixed(2)],
    ["camLensScale", "Cam Lens ×", 0.5, 2.0, 0.05, (v) => `${v.toFixed(2)}×`],
  ];

  const AB_GUIDE_CARD_DIFF_KEYS = {
    outlineProxy: (o, g) => [g.outProxy, g.outSs, g.outPx, g.outFarScale, g.outFaceScale, g.outFarCol],
    faceToon: (o, g) => [o.ftPreset, o.ftNMode, o.ftSkin, o.ftSmooth, o.ftOmask, o.ftNBlend, o.ftPitch, o.ftSoft, o.ftMouth, o.ftSss, o.ftFshw, g.ftFWeight, g.ftFwFalloff],
    uvCheck: (o, g) => [g.uvCheck, g.uvScale, g.uvBlend],
    dfInk: (o, g) => [g.dfInk, g.dfCol, g.dfNear, g.dfFar, g.dfStr],
    ao: (o, g) => [g.aoOn, g.aoPre, g.aoStr],
    hairGloss: (o, g) => [g.hairGloss, g.hgMode, g.hgStep, g.hgStr, g.hgShift, g.hgExp],
    fxGlow: (o, g) => [g.fxGlow, g.fxMode, g.fxStr, g.fxThresh],
    celRamp: (o, g) => [g.celTones, g.hiGuard, g.celMid, g.celDeep, g.shLift],
    halftone: (o, g) => [g.htMode, g.htPitch, g.htStr, g.htLo, g.htHi],
    overlap: (o, g) => [g.ovlOn, g.ovlCol, g.ovlRad, g.ovlThr, g.ovlStr],
    invLut: (o, g) => [g.invLut, g.tonemap, g.invLutStr],
    diag: (o, g) => [g.diag],
  };

  function applyFtPresetTo(liveOpts, presetId) {
    const p = FT_PRESETS[presetId];
    if (!p) return;
    liveOpts.ftPreset = presetId;
    Object.assign(liveOpts, p);
  }

  function onAbSlotChanged(slotKey) {
    syncLiveUi();
    syncAbUi();
    requestLiveAbRender({ [slotKey]: true });
  }

  function swapAbSlots() {
    ensureAbSlots();
    state.abRenderToken++;
    [state.ab.a, state.ab.b] = [state.ab.b, state.ab.a];
    [state.abBlobUrlA, state.abBlobUrlB] = [state.abBlobUrlB, state.abBlobUrlA];
    [state.abQuadBlobUrlsA, state.abQuadBlobUrlsB] = [state.abQuadBlobUrlsB, state.abQuadBlobUrlsA];
    [state.abLastMsA, state.abLastMsB] = [state.abLastMsB, state.abLastMsA];
    [state.abDirtyA, state.abDirtyB] = [state.abDirtyB, state.abDirtyA];
    [state.currentLeftUrl, state.currentRightUrl] = [state.currentRightUrl, state.currentLeftUrl];
    if (state.abBlobUrlA) {
      document.querySelectorAll('[data-live-ab="a"]').forEach((img) => { img.src = state.abBlobUrlA; });
    }
    if (state.abBlobUrlB) {
      document.querySelectorAll('[data-live-ab="b"]').forEach((img) => { img.src = state.abBlobUrlB; });
    }
    for (const m of VIEW_MODES) {
      const ua = state.abQuadBlobUrlsA[m];
      const ub = state.abQuadBlobUrlsB[m];
      if (ua) {
        document.querySelectorAll(`[data-live-ab-mode="a:${m}"]`).forEach((img) => { img.src = ua; });
        document.querySelectorAll(`.quad-cell[data-qmode="${m}"] .viewport-frame`).forEach((vp) => { vp.dataset.ql = ua; });
      }
      if (ub) {
        document.querySelectorAll(`[data-live-ab-mode="b:${m}"]`).forEach((img) => { img.src = ub; });
        document.querySelectorAll(`.quad-cell[data-qmode="${m}"] .viewport-frame`).forEach((vp) => { vp.dataset.qr = ub; });
      }
    }
    document.querySelectorAll('[data-live-ab-label="a"]').forEach((el) => { el.textContent = abLabelText("a"); });
    document.querySelectorAll('[data-live-ab-label="b"]').forEach((el) => { el.textContent = abLabelText("b"); });
    if (state.cmpMode === "diff") drawDiffCanvas();
    syncLiveUi();
    syncAbUi();
    if (state.abDirtyA || state.abDirtyB) requestLiveAbRender({});
  }

  function buildAbUi() {
    ensureAbSlots();
    const commonGrid = $("#ab-common-grid");
    const enginesGrid = $("#ab-engines-grid");
    const guideGrid = $("#ab-guide-grid");
    if (!commonGrid || !enginesGrid || !guideGrid) return;

    commonGrid.innerHTML = ["a", "b"].map((sk) => `
      <div class="ab-slot-col ab-slot-${sk}" data-ab-slot="${sk}">
        <div class="ab-row-group" data-ab-diff="pipeline_lights">
          <div class="segmented guide-mini-seg">
            <button type="button" data-ab-pipe="raw">Raw</button>
            <button type="button" data-ab-pipe="agx">AgX</button>
          </div>
          <label class="live-check-inline"><input type="checkbox" data-ab-chk="keyOn" /> Key</label>
          <label class="live-check-inline"><input type="checkbox" data-ab-chk="skyOn" /> Sky</label>
        </div>
        <div class="ab-row-group" data-ab-diff="common_toggles">
          <label class="live-check-inline"><input type="checkbox" data-ab-livechk="castShadow" /> Cast Shadow</label>
          <label class="live-check-inline"><input type="checkbox" data-ab-livechk="fillOn" /> Fill</label>
          <label class="live-check-inline"><input type="checkbox" data-ab-livechk="outline" /> Outline</label>
          <label class="color-pick-inline">
            <span>색</span>
            <input type="color" data-ab-livecol="outlineColor" value="#171014" />
            <button type="button" class="mini-btn" data-ab-act="resetOutlineColor">기본</button>
          </label>
        </div>
        <div class="live-sliders">
          ${AB_COMMON_SLIDERS.map(([key, label, min, max, step]) => `
            <label class="live-slider-row" data-ab-diff="${key}"><span>${esc(label)}</span><input type="range" data-ab-livesld="${key}" min="${min}" max="${max}" step="${step}" value="0" /><output data-ab-liveout="${key}">0</output></label>
          `).join("")}
        </div>
      </div>`).join("");

    commonGrid.querySelectorAll(".ab-slot-col").forEach((col) => {
      const sk = col.dataset.abSlot;
      col.querySelectorAll("[data-ab-pipe]").forEach((btn) => {
        btn.addEventListener("click", () => {
          state.ab[sk].pipeline = btn.dataset.abPipe;
          if (state.ab[sk].pipeline === "agx" && state.viewMode === "albedo") state.viewMode = "lit";
          onAbSlotChanged(sk);
        });
      });
      col.querySelectorAll("[data-ab-chk]").forEach((chk) => {
        chk.addEventListener("change", (e) => {
          state.ab[sk][chk.dataset.abChk] = e.target.checked;
          onAbSlotChanged(sk);
        });
      });
      col.querySelectorAll("[data-ab-livechk]").forEach((chk) => {
        chk.addEventListener("change", (e) => {
          state.ab[sk].liveOpts[chk.dataset.abLivechk] = e.target.checked;
          onAbSlotChanged(sk);
        });
      });
      col.querySelector("[data-ab-livecol='outlineColor']")?.addEventListener("input", (e) => {
        state.ab[sk].liveOpts.outlineColor = e.target.value;
        onAbSlotChanged(sk);
      });
      col.querySelector("[data-ab-act='resetOutlineColor']")?.addEventListener("click", () => {
        state.ab[sk].liveOpts.outlineColor = "";
        onAbSlotChanged(sk);
      });
      col.querySelectorAll("[data-ab-livesld]").forEach((inp) => {
        inp.addEventListener("input", (e) => {
          state.ab[sk].liveOpts[inp.dataset.abLivesld] = Number(e.target.value);
          onAbSlotChanged(sk);
        });
      });
    });

    enginesGrid.innerHTML = ["a", "b"].map((sk) => `
      <div class="ab-slot-col ab-slot-${sk}" data-ab-slot="${sk}">
        <div class="engine-section godot-section">
          <div class="engine-section-head"><span class="engine-tag godot-tag">Godot 4.7.2 · Vulkan Forward+</span></div>
          <div class="live-grid">
            <label class="live-field" data-ab-diff="style">
              <span>Shader Style</span>
              <select data-ab-engsel="style">
                <option value="0">Blender Parity</option>
                <option value="1">Raw PBR</option>
                <option value="2">FortLab 4-Tone</option>
                <option value="3">FortLab MToon</option>
              </select>
            </label>
            <label class="live-field" data-ab-diff="preset">
              <span>Studio Preset</span>
              <select data-ab-engsel="preset">
                <option value="0">Blender Parity</option>
                <option value="1">UE4 Studio</option>
                <option value="2">Dramatic Rim</option>
                <option value="3">Neutral Lab</option>
              </select>
            </label>
          </div>
        </div>
      </div>`).join("");

    enginesGrid.querySelectorAll(".ab-slot-col").forEach((col) => {
      const sk = col.dataset.abSlot;
      col.querySelectorAll("[data-ab-engsel]").forEach((sel) => {
        sel.addEventListener("change", (e) => {
          state.ab[sk].liveOpts[sel.dataset.abEngsel] = Number(e.target.value);
          onAbSlotChanged(sk);
        });
      });
    });

    // Clone the 12 Cartoon Guide cards in [A, B] pairs with zero duplicate DOM IDs.
    guideGrid.innerHTML = "";
    document.querySelectorAll("#guide-cards-grid .guide-card").forEach((origCard) => {
      const cardKey = origCard.dataset.guideCard;
      for (const sk of ["a", "b"]) {
        const clone = origCard.cloneNode(true);
        if (clone.id) {
          clone.dataset.abId = clone.id;
          clone.removeAttribute("id");
        }
        clone.querySelectorAll("[id]").forEach((el) => {
          el.dataset.abId = el.id;
          el.removeAttribute("id");
        });
        clone.classList.add(`ab-slot-${sk}`);
        clone.dataset.abSlot = sk;
        clone.dataset.abGuideCard = cardKey;
        guideGrid.appendChild(clone);
        wireAbGuideCardClone(clone, sk);
      }
    });

    // Wire A/B guide presets
    document.querySelectorAll(".ab-preset-slot[data-ab-preset-slot]").forEach((wrap) => {
      const sk = wrap.dataset.abPresetSlot;
      wrap.querySelectorAll("button[data-gpreset]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const name = btn.dataset.gpreset;
          const preset = GUIDE_PRESETS[name];
          if (!preset) return;
          const slot = state.ab[sk];
          slot.guidePreset = name;
          slot.guideOpts = { ...preset.guide };
          applyFtPresetTo(slot.liveOpts, preset.ftPreset);
          onAbSlotChanged(sk);
        });
      });
    });

    // Wire A/B mode bar controls
    $("#ab-copy-a2b")?.addEventListener("click", () => {
      state.ab.b = cloneSlot(state.ab.a);
      onAbSlotChanged("b");
    });
    $("#ab-copy-b2a")?.addEventListener("click", () => {
      state.ab.a = cloneSlot(state.ab.b);
      onAbSlotChanged("a");
    });
    $("#ab-swap-btn")?.addEventListener("click", swapAbSlots);
    $("#ab-reset-btn")?.addEventListener("click", () => {
      state.ab.a = createDefaultSlot();
      state.ab.b = createDefaultSlot();
      syncLiveUi();
      syncAbUi();
      requestLiveAbRender({ a: true, b: true });
    });
    $("#ab-guide-pillar-tabs")?.querySelectorAll("button[data-pillar]").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.guidePillar = btn.dataset.pillar;
        syncGuideUi();
        syncAbUi();
      });
    });
  }

  function wireAbGuideCardClone(card, sk) {
    const q = (abId) => card.querySelector(`[data-ab-id="${abId}"]`);
    const slot = () => state.ab[sk];
    const change = () => {
      slot().guidePreset = "custom";
      onAbSlotChanged(sk);
    };

    // 1) Outline Proxy
    q("cg-out-proxy")?.addEventListener("change", (e) => { slot().guideOpts.outProxy = e.target.checked; change(); });
    q("cg-out-ss")?.addEventListener("change", (e) => {
      slot().guideOpts.outSs = e.target.checked;
      if (e.target.checked) slot().guideOpts.outProxy = true;
      change();
    });
    for (const [id, key, autoSs] of [
      ["cg-out-px", "outPx", true],
      ["cg-out-far-scale", "outFarScale", true],
      ["cg-out-face-scale", "outFaceScale", false],
      ["cg-out-far-col", "outFarCol", true],
    ]) {
      q(id)?.addEventListener("input", (e) => {
        slot().guideOpts[key] = Number(e.target.value);
        slot().guideOpts.outProxy = true;
        if (autoSs) slot().guideOpts.outSs = true;
        change();
      });
    }

    // 2) Face Toon & Face-Weight
    q("cg-face-on")?.addEventListener("change", (e) => {
      if (e.target.checked) {
        applyFtPresetTo(slot().liveOpts, 1);
        slot().guideOpts.ftFWeight = true;
      } else {
        applyFtPresetTo(slot().liveOpts, 0);
        slot().guideOpts.ftFWeight = false;
      }
      change();
    });
    q("live-ft-preset-tabs")?.querySelectorAll("button[data-ftpreset]").forEach((btn) => {
      btn.addEventListener("click", () => {
        applyFtPresetTo(slot().liveOpts, Number(btn.dataset.ftpreset));
        change();
      });
    });
    q("live-ft-nmode")?.addEventListener("change", (e) => {
      slot().liveOpts.ftPreset = -1;
      slot().liveOpts.ftNMode = Number(e.target.value);
      change();
    });
    for (const [id, key] of [["live-ft-skin", "ftSkin"], ["live-ft-smooth", "ftSmooth"], ["live-ft-omask", "ftOmask"]]) {
      q(id)?.addEventListener("change", (e) => {
        slot().liveOpts.ftPreset = -1;
        slot().liveOpts[key] = e.target.checked;
        change();
      });
    }
    for (const [id, key] of [
      ["live-ft-nblend", "ftNBlend"],
      ["live-ft-pitch", "ftPitch"],
      ["live-ft-soft", "ftSoft"],
      ["live-ft-mouth", "ftMouth"],
      ["live-ft-sss", "ftSss"],
      ["live-ft-fshw", "ftFshw"],
    ]) {
      q(id)?.addEventListener("input", (e) => {
        slot().liveOpts.ftPreset = -1;
        slot().liveOpts[key] = Number(e.target.value);
        change();
      });
    }
    q("cg-ft-fweight")?.addEventListener("change", (e) => { slot().guideOpts.ftFWeight = e.target.checked; change(); });
    q("cg-ft-fw-falloff")?.addEventListener("input", (e) => {
      slot().guideOpts.ftFwFalloff = Number(e.target.value);
      slot().guideOpts.ftFWeight = true;
      change();
    });

    // 3) UV Checker
    q("cg-uv-check")?.addEventListener("change", (e) => { slot().guideOpts.uvCheck = e.target.checked; change(); });
    q("cg-uv-scale")?.addEventListener("input", (e) => { slot().guideOpts.uvScale = Number(e.target.value); slot().guideOpts.uvCheck = true; change(); });
    q("cg-uv-blend")?.addEventListener("input", (e) => { slot().guideOpts.uvBlend = Number(e.target.value); slot().guideOpts.uvCheck = true; change(); });

    // 4) DF Ink
    q("cg-df-ink")?.addEventListener("change", (e) => { slot().guideOpts.dfInk = e.target.checked; change(); });
    q("cg-df-col")?.addEventListener("input", (e) => { slot().guideOpts.dfCol = e.target.value; slot().guideOpts.dfInk = true; change(); });
    for (const [id, key] of [["cg-df-near", "dfNear"], ["cg-df-far", "dfFar"], ["cg-df-str", "dfStr"]]) {
      q(id)?.addEventListener("input", (e) => { slot().guideOpts[key] = Number(e.target.value); slot().guideOpts.dfInk = true; change(); });
    }

    // 5) Cavity AO
    q("cg-ao-on")?.addEventListener("change", (e) => { slot().guideOpts.aoOn = e.target.checked; change(); });
    q("cg-ao-pre")?.addEventListener("change", (e) => { slot().guideOpts.aoPre = e.target.checked; slot().guideOpts.aoOn = true; change(); });
    q("cg-ao-str")?.addEventListener("input", (e) => { slot().guideOpts.aoStr = Number(e.target.value); slot().guideOpts.aoOn = true; change(); });

    // 6) Hair Gloss
    q("cg-hair-gloss")?.addEventListener("change", (e) => { slot().guideOpts.hairGloss = e.target.checked; change(); });
    q("cg-hg-mode")?.addEventListener("change", (e) => { slot().guideOpts.hgMode = Number(e.target.value); slot().guideOpts.hairGloss = true; change(); });
    q("cg-hg-step")?.addEventListener("change", (e) => { slot().guideOpts.hgStep = e.target.checked; slot().guideOpts.hairGloss = true; change(); });
    for (const [id, key] of [["cg-hg-str", "hgStr"], ["cg-hg-shift", "hgShift"], ["cg-hg-exp", "hgExp"]]) {
      q(id)?.addEventListener("input", (e) => { slot().guideOpts[key] = Number(e.target.value); slot().guideOpts.hairGloss = true; change(); });
    }

    // 7) FX Glow
    q("cg-fx-glow")?.addEventListener("change", (e) => { slot().guideOpts.fxGlow = e.target.checked; change(); });
    q("cg-fx-mode")?.addEventListener("change", (e) => { slot().guideOpts.fxMode = Number(e.target.value); slot().guideOpts.fxGlow = true; change(); });
    for (const [id, key] of [["cg-fx-str", "fxStr"], ["cg-fx-thresh", "fxThresh"]]) {
      q(id)?.addEventListener("input", (e) => { slot().guideOpts[key] = Number(e.target.value); slot().guideOpts.fxGlow = true; change(); });
    }

    // 8) Cel Ramp
    q("cg-cel-on")?.addEventListener("change", (e) => {
      if (e.target.checked) {
        if (slot().guideOpts.celTones <= 2) slot().guideOpts.celTones = 3;
      } else {
        slot().guideOpts.celTones = 2;
        slot().guideOpts.hiGuard = false;
        slot().guideOpts.shLift = 0.0;
      }
      change();
    });
    q("cg-cel-tones-tabs")?.querySelectorAll("button[data-cel]").forEach((btn) => {
      btn.addEventListener("click", () => { slot().guideOpts.celTones = Number(btn.dataset.cel); change(); });
    });
    q("cg-hi-guard")?.addEventListener("change", (e) => { slot().guideOpts.hiGuard = e.target.checked; change(); });
    q("cg-cel-mid")?.addEventListener("input", (e) => {
      slot().guideOpts.celMid = Number(e.target.value);
      if (slot().guideOpts.celTones <= 2) slot().guideOpts.celTones = 3;
      change();
    });
    q("cg-cel-deep")?.addEventListener("input", (e) => {
      slot().guideOpts.celDeep = Number(e.target.value);
      if (slot().guideOpts.celTones <= 2) slot().guideOpts.celTones = 3;
      change();
    });
    q("cg-sh-lift")?.addEventListener("input", (e) => { slot().guideOpts.shLift = Number(e.target.value); change(); });

    // 9) Halftone
    q("cg-ht-on")?.addEventListener("change", (e) => {
      slot().guideOpts.htMode = e.target.checked ? (slot().guideOpts.htMode || 1) : 0;
      change();
    });
    q("cg-ht-mode-tabs")?.querySelectorAll("button[data-ht]").forEach((btn) => {
      btn.addEventListener("click", () => { slot().guideOpts.htMode = Number(btn.dataset.ht); change(); });
    });
    for (const [id, key] of [["cg-ht-pitch", "htPitch"], ["cg-ht-str", "htStr"], ["cg-ht-lo", "htLo"], ["cg-ht-hi", "htHi"]]) {
      q(id)?.addEventListener("input", (e) => {
        slot().guideOpts[key] = Number(e.target.value);
        if (slot().guideOpts.htMode === 0) slot().guideOpts.htMode = 1;
        change();
      });
    }

    // 10) Overlap
    q("cg-ovl-on")?.addEventListener("change", (e) => { slot().guideOpts.ovlOn = e.target.checked; change(); });
    q("cg-ovl-col")?.addEventListener("input", (e) => { slot().guideOpts.ovlCol = e.target.value; slot().guideOpts.ovlOn = true; change(); });
    for (const [id, key] of [["cg-ovl-rad", "ovlRad"], ["cg-ovl-thr", "ovlThr"], ["cg-ovl-str", "ovlStr"]]) {
      q(id)?.addEventListener("input", (e) => { slot().guideOpts[key] = Number(e.target.value); slot().guideOpts.ovlOn = true; change(); });
    }

    // 11) Inverse LUT
    q("cg-inv-lut")?.addEventListener("change", (e) => {
      toggleLut(slot().guideOpts, e.target.checked);
      change();
    });
    q("cg-tonemap-tabs")?.querySelectorAll("button[data-tm]").forEach((btn) => {
      btn.addEventListener("click", () => {
        slot().guideOpts.tonemap = btn.dataset.tm;
        if (slot().guideOpts.tonemap === "linear") slot().guideOpts.invLut = false;
        change();
      });
    });
    q("cg-inv-lut-str")?.addEventListener("input", (e) => {
      slot().guideOpts.invLutStr = Number(e.target.value);
      toggleLut(slot().guideOpts, slot().guideOpts.invLutStr > 0);
      change();
    });

    // 12) Diag
    q("cg-diag-tabs")?.querySelectorAll("button[data-diag]").forEach((btn) => {
      btn.addEventListener("click", () => {
        slot().guideOpts.diag = Number(btn.dataset.diag);
        change();
      });
    });
  }

  function syncAbGuideCardClone(card, slot) {
    const q = (abId) => card.querySelector(`[data-ab-id="${abId}"]`);
    const o = slot.liveOpts;
    const g = slot.guideOpts;
    const faceOn = o.ftPreset > 0 || o.ftNMode > 0 || o.ftSkin || o.ftSmooth || o.ftOmask || o.ftMouth > 0 || o.ftSss > 0 || g.ftFWeight;
    const celOn = g.celTones > 2 || g.hiGuard || g.shLift > 0.001;
    const htOn = g.htMode > 0;
    const setSw = (id, on, lblText) => {
      const el = q(id);
      if (el) {
        el.checked = on;
        const lbl = el.closest(".switch-pill")?.querySelector(".switch-lbl");
        if (lbl) lbl.textContent = lblText ?? (on ? "ON" : "OFF");
      }
      card.classList.toggle("is-on", on);
    };
    const setV = (id, outId, val, txt) => {
      const el = q(id);
      if (el) el.value = String(val);
      const out = q(outId);
      if (out) out.textContent = txt;
    };
    switch (card.dataset.abGuideCard) {
      case "outlineProxy":
        setSw("cg-out-proxy", g.outProxy);
        if (q("cg-out-ss")) q("cg-out-ss").checked = g.outSs;
        setV("cg-out-px", "out-cg-out-px", g.outPx, `${g.outPx.toFixed(1)} px`);
        setV("cg-out-far-scale", "out-cg-out-far-scale", g.outFarScale, g.outFarScale.toFixed(2));
        setV("cg-out-face-scale", "out-cg-out-face-scale", g.outFaceScale, g.outFaceScale.toFixed(2));
        setV("cg-out-far-col", "out-cg-out-far-col", g.outFarCol, g.outFarCol.toFixed(2));
        break;
      case "faceToon":
        setSw("cg-face-on", faceOn);
        q("live-ft-preset-tabs")?.querySelectorAll("button[data-ftpreset]").forEach((b) => {
          b.classList.toggle("active", Number(b.dataset.ftpreset) === o.ftPreset);
        });
        if (q("live-ft-nmode")) q("live-ft-nmode").value = String(o.ftNMode);
        if (q("cg-ft-fweight")) q("cg-ft-fweight").checked = g.ftFWeight;
        if (q("live-ft-skin")) q("live-ft-skin").checked = o.ftSkin;
        if (q("live-ft-smooth")) q("live-ft-smooth").checked = o.ftSmooth;
        if (q("live-ft-omask")) q("live-ft-omask").checked = o.ftOmask;
        setV("live-ft-nblend", "out-ft-nblend", o.ftNBlend, o.ftNBlend.toFixed(2));
        setV("cg-ft-fw-falloff", "out-cg-ft-fw-falloff", g.ftFwFalloff, g.ftFwFalloff.toFixed(1));
        setV("live-ft-pitch", "out-ft-pitch", o.ftPitch, o.ftPitch.toFixed(2));
        setV("live-ft-soft", "out-ft-soft", o.ftSoft, o.ftSoft.toFixed(2));
        setV("live-ft-mouth", "out-ft-mouth", o.ftMouth, o.ftMouth.toFixed(2));
        setV("live-ft-sss", "out-ft-sss", o.ftSss, o.ftSss.toFixed(2));
        setV("live-ft-fshw", "out-ft-fshw", o.ftFshw, o.ftFshw.toFixed(2));
        break;
      case "uvCheck":
        setSw("cg-uv-check", g.uvCheck);
        setV("cg-uv-scale", "out-cg-uv-scale", g.uvScale, String(g.uvScale));
        setV("cg-uv-blend", "out-cg-uv-blend", g.uvBlend, g.uvBlend.toFixed(2));
        break;
      case "dfInk":
        setSw("cg-df-ink", g.dfInk);
        if (q("cg-df-col")) q("cg-df-col").value = g.dfCol;
        setV("cg-df-near", "out-cg-df-near", g.dfNear, g.dfNear.toFixed(2));
        setV("cg-df-far", "out-cg-df-far", g.dfFar, g.dfFar.toFixed(2));
        setV("cg-df-str", "out-cg-df-str", g.dfStr, g.dfStr.toFixed(2));
        break;
      case "ao":
        setSw("cg-ao-on", g.aoOn);
        if (q("cg-ao-pre")) q("cg-ao-pre").checked = g.aoPre;
        setV("cg-ao-str", "out-cg-ao-str", g.aoStr, g.aoStr.toFixed(2));
        break;
      case "hairGloss":
        setSw("cg-hair-gloss", g.hairGloss);
        if (q("cg-hg-mode")) q("cg-hg-mode").value = String(g.hgMode);
        if (q("cg-hg-step")) q("cg-hg-step").checked = g.hgStep;
        setV("cg-hg-str", "out-cg-hg-str", g.hgStr, g.hgStr.toFixed(2));
        setV("cg-hg-shift", "out-cg-hg-shift", g.hgShift, g.hgShift.toFixed(2));
        setV("cg-hg-exp", "out-cg-hg-exp", g.hgExp, String(g.hgExp));
        break;
      case "fxGlow":
        setSw("cg-fx-glow", g.fxGlow);
        if (q("cg-fx-mode")) q("cg-fx-mode").value = String(g.fxMode);
        setV("cg-fx-str", "out-cg-fx-str", g.fxStr, g.fxStr.toFixed(1));
        setV("cg-fx-thresh", "out-cg-fx-thresh", g.fxThresh, g.fxThresh.toFixed(2));
        break;
      case "celRamp":
        setSw("cg-cel-on", celOn, `${g.celTones}-Tone`);
        q("cg-cel-tones-tabs")?.querySelectorAll("button[data-cel]").forEach((b) => {
          b.classList.toggle("active", Number(b.dataset.cel) === g.celTones);
        });
        if (q("cg-hi-guard")) q("cg-hi-guard").checked = g.hiGuard;
        setV("cg-cel-mid", "out-cg-cel-mid", g.celMid, g.celMid.toFixed(2));
        setV("cg-cel-deep", "out-cg-cel-deep", g.celDeep, g.celDeep.toFixed(2));
        setV("cg-sh-lift", "out-cg-sh-lift", g.shLift, g.shLift.toFixed(2));
        break;
      case "halftone":
        setSw("cg-ht-on", htOn);
        q("cg-ht-mode-tabs")?.querySelectorAll("button[data-ht]").forEach((b) => {
          b.classList.toggle("active", Number(b.dataset.ht) === g.htMode);
        });
        setV("cg-ht-pitch", "out-cg-ht-pitch", g.htPitch, `${g.htPitch} px`);
        setV("cg-ht-str", "out-cg-ht-str", g.htStr, g.htStr.toFixed(2));
        setV("cg-ht-lo", "out-cg-ht-lo", g.htLo, g.htLo.toFixed(2));
        setV("cg-ht-hi", "out-cg-ht-hi", g.htHi, g.htHi.toFixed(2));
        break;
      case "overlap":
        setSw("cg-ovl-on", g.ovlOn);
        if (q("cg-ovl-col")) q("cg-ovl-col").value = g.ovlCol;
        setV("cg-ovl-rad", "out-cg-ovl-rad", g.ovlRad, `${g.ovlRad.toFixed(1)} px`);
        setV("cg-ovl-thr", "out-cg-ovl-thr", g.ovlThr, g.ovlThr.toFixed(2));
        setV("cg-ovl-str", "out-cg-ovl-str", g.ovlStr, g.ovlStr.toFixed(2));
        break;
      case "invLut":
        setSw("cg-inv-lut", lutActive(g), lutActive(g) ? "ON" : "OFF");
        q("cg-tonemap-tabs")?.querySelectorAll("button[data-tm]").forEach((b) => {
          b.classList.toggle("active", b.dataset.tm === g.tonemap);
        });
        setV("cg-inv-lut-str", "out-cg-inv-lut-str", g.invLutStr, g.invLutStr.toFixed(2));
        break;
      case "diag":
        card.classList.toggle("is-on", g.diag > 0);
        if (q("cg-diag-state")) q("cg-diag-state").textContent = DIAG_LABELS[g.diag] || "OFF";
        q("cg-diag-tabs")?.querySelectorAll("button[data-diag]").forEach((b) => {
          b.classList.toggle("active", Number(b.dataset.diag) === g.diag);
        });
        break;
      default:
        break;
    }
  }

  function computeAbDiffs() {
    const a = state.ab.a;
    const b = state.ab.b;
    const diffs = new Set();
    if (!a || !b) return diffs;
    if (a.pipeline !== b.pipeline || a.keyOn !== b.keyOn || a.skyOn !== b.skyOn) {
      diffs.add("pipeline_lights");
    }
    if (
      a.liveOpts.castShadow !== b.liveOpts.castShadow
      || a.liveOpts.fillOn !== b.liveOpts.fillOn
      || a.liveOpts.outline !== b.liveOpts.outline
      || (a.liveOpts.outlineColor || "") !== (b.liveOpts.outlineColor || "")
    ) {
      diffs.add("common_toggles");
    }
    for (const [key] of AB_COMMON_SLIDERS) {
      if (Math.abs(Number(a.liveOpts[key]) - Number(b.liveOpts[key])) > 1e-4) {
        diffs.add(key);
      }
    }
    for (const k of ["style", "preset"]) {
      if (a.liveOpts[k] !== b.liveOpts[k]) diffs.add(k);
    }
    for (const [cardKey, fn] of Object.entries(AB_GUIDE_CARD_DIFF_KEYS)) {
      if (JSON.stringify(fn(a.liveOpts, a.guideOpts)) !== JSON.stringify(fn(b.liveOpts, b.guideOpts))) {
        diffs.add(`card:${cardKey}`);
      }
    }
    return diffs;
  }

  function syncAbUi() {
    ensureAbSlots();
    const isAb = state.compareMode === "ab";
    const abModeBar = $("#ab-mode-bar");
    if (abModeBar) abModeBar.hidden = !isAb;
    $("#ab-guide-pillar-tabs")?.querySelectorAll("button[data-pillar]").forEach((b) => {
      b.classList.toggle("active", b.dataset.pillar === state.guidePillar);
    });

    for (const sk of ["a", "b"]) {
      const slot = state.ab[sk];
      const o = slot.liveOpts;
      const ms = sk === "a" ? state.abLastMsA : state.abLastMsB;
      const metaTxt = `GD${ms != null ? ` · ${ms}ms` : ""}`;
      for (const id of [`#ab-meta-common-${sk}`, `#ab-meta-engines-${sk}`, `#ab-meta-guide-${sk}`]) {
        const el = $(id);
        if (el) el.textContent = metaTxt;
      }

      const cCol = document.querySelector(`#ab-common-grid .ab-slot-col[data-ab-slot="${sk}"]`);
      if (cCol) {
        cCol.querySelectorAll("[data-ab-pipe]").forEach((b) => {
          b.classList.toggle("active", b.dataset.abPipe === slot.pipeline);
        });
        cCol.querySelectorAll("[data-ab-chk]").forEach((chk) => {
          chk.checked = Boolean(slot[chk.dataset.abChk]);
        });
        cCol.querySelectorAll("[data-ab-livechk]").forEach((chk) => {
          chk.checked = Boolean(o[chk.dataset.abLivechk]);
        });
        const colInp = cCol.querySelector("[data-ab-livecol='outlineColor']");
        if (colInp) colInp.value = o.outlineColor || "#171014";
        for (const [key, , , , , fmtFn] of AB_COMMON_SLIDERS) {
          const inp = cCol.querySelector(`[data-ab-livesld="${key}"]`);
          const out = cCol.querySelector(`[data-ab-liveout="${key}"]`);
          if (inp) inp.value = String(o[key]);
          if (out) out.textContent = fmtFn(Number(o[key]));
        }
      }

      const eCol = document.querySelector(`#ab-engines-grid .ab-slot-col[data-ab-slot="${sk}"]`);
      if (eCol) {
        eCol.querySelectorAll("[data-ab-engsel]").forEach((sel) => {
          sel.value = String(o[sel.dataset.abEngsel]);
        });
      }

      document.querySelectorAll(`.ab-preset-slot[data-ab-preset-slot="${sk}"] button[data-gpreset]`).forEach((b) => {
        b.classList.toggle("active", b.dataset.gpreset === slot.guidePreset);
      });
    }

    document.querySelectorAll("#ab-guide-grid .guide-card").forEach((card) => {
      const sk = card.dataset.abSlot;
      if (sk === "a" || sk === "b") {
        syncAbGuideCardClone(card, state.ab[sk]);
      }
      card.hidden = state.guidePillar !== "all" && card.dataset.pillar !== state.guidePillar;
    });

    const diffs = computeAbDiffs();
    document.querySelectorAll("#ab-common-grid [data-ab-diff], #ab-engines-grid [data-ab-diff]").forEach((el) => {
      el.classList.toggle("is-ab-diff", diffs.has(el.dataset.abDiff));
    });
    document.querySelectorAll("#ab-guide-grid .guide-card").forEach((card) => {
      card.classList.toggle("is-ab-diff", diffs.has(`card:${card.dataset.abGuideCard}`));
    });
    const badge = $("#ab-diff-badge");
    if (badge) {
      badge.textContent = diffs.size === 0 ? "A = B" : `차이 ${diffs.size}개`;
      badge.classList.toggle("has-diff", diffs.size > 0);
    }
    const cnt = $("#tab-guide-count");
    if (cnt && isAb) {
      cnt.textContent = `${countActiveGuideFeatures(state.ab.a.liveOpts, state.ab.a.guideOpts)}/${countActiveGuideFeatures(state.ab.b.liveOpts, state.ab.b.guideOpts)}`;
    }
  }

  // Comprehensive Korean Tooltip Registry (grounded in mmd_toon_core.gdshaderinc / mmd_outline.gdshader / Blender parity)
  const TIP_COMMON_SLIDERS = {
    backlight: {
      title: "백라이트 세기 (Backlight ×)",
      body: "후면 보조광(Fill Energy)과 역광 림라이트(Rim Strength)를 동시에 배율 조절해 머리카락·어깨 윤곽 분리를 제어합니다.",
      meta: "0.0× = 끔 · 1.0× = 기본 · 최대 3.0×",
    },
    keyYaw: {
      title: "주광 수평 회전 (Key Yaw °)",
      body: "Key 태양광의 수평(방위각) 방향을 Y축 기준으로 회전합니다. 얼굴·헤어 그림자 방향과 광택 하이라이트 위치를 결정합니다.",
      meta: "기본 0° · −180°~+180° (양수 반시계)",
    },
    keyPitch: {
      title: "주광 고도각 (Key Pitch °)",
      body: "Key 태양광의 상하(고도각) 기울기를 조절합니다. 위/아래에서 비출 때 턱 밑·앞머리 그림자 길이가 크게 변합니다.",
      meta: "기본 0° · −45°~+45°",
    },
    keyScale: {
      title: "주광 세기 (Key Energy ×)",
      body: "주 태양광(Key Light) 강도 배율입니다. 올릴수록 밝은 면의 광량이 증가해 셀 램프의 명암 경계가 그림자 쪽으로 밀립니다.",
      meta: "기본 1.00× · 0.20×~2.50×",
    },
    keyTemp: {
      title: "주광 색온도 (Key Temp)",
      body: "Key 태양광 색상에 따뜻한 황금빛/차가운 청백색 틴트를 곱해 저녁노을·실내 등 조명 분위기를 맞춥니다.",
      meta: "기본 0.00 · − 차가움(청) / + 따뜻함(난)",
    },
    fillScale: {
      title: "보조광 세기 (Fill Energy ×)",
      body: "캐릭터 반대/후면에서 들어오는 Fill 광원의 세기입니다. 올리면 어두운 면이 밝아지고 백라이트 강도와 함께 곱해집니다.",
      meta: "기본 1.00× · 0.00×~2.50×",
    },
    fillYaw: {
      title: "보조광 수평 회전 (Fill Yaw °)",
      body: "Fill 보조광의 수평 방향을 회전해 그림자 쪽 뺨이나 옷 주름에 들어오는 반사광 위치를 이동시킵니다.",
      meta: "기본 0° · −180°~+180°",
    },
    skyScale: {
      title: "환경광 세기 (Sky Ambient ×)",
      body: "전 방향에서 균일하게 더해지는 월드 앰비언트(Sky Light) 배율입니다. 올릴수록 전체 그림자가 얕고 화사해집니다.",
      meta: "기본 1.00× · 0.00×~2.50×",
    },
    exposure: {
      title: "노출 보정 (Exposure EV)",
      body: "카메라 노출을 스톱(EV) 단위로 2^EV 배 조절합니다. Albedo Only 뷰모드를 제외한 모든 패스에 반영됩니다.",
      meta: "기본 0.0 EV · +1 EV = 밝기 2배",
    },
    rampShift: {
      title: "셀 램프 위치 이동 (Ramp Shift)",
      body: "명암이 갈라지는 기준 임계값(ramp_lo/hi 중심)을 평행 이동합니다.",
      meta: "기본 0.00 · + 그림자 확대 / − 밝은 면 확대",
    },
    rampWidth: {
      title: "셀 램프 폭 (Ramp Width ×)",
      body: "명암 경계의 전이 폭을 배율 조절합니다. 작을수록 칼같이 딱 떨어지는 셀 경계, 클수록 부드러운 그라데이션이 됩니다.",
      meta: "기본 1.0× · 0.1× 샤프 ~ 5.0× 소프트",
    },
    rimScale: {
      title: "림라이트 세기 (Rim Strength ×)",
      body: "시선 각도 기반 프레넬 림 하이라이트(rim_strength) 배율입니다. 백라이트 세기와 함께 곱해져 역광 윤곽을 강조합니다.",
      meta: "기본 1.00× · 0.00×~3.00×",
    },
    outlineScale: {
      title: "외곽선 두께 배율 (Outline Scale)",
      body: "캐릭터 전체 인버티드 헐(Inverted Hull) 외곽선 기본 폭에 곱해지는 배율입니다.",
      meta: "기본 1.00 · 0.00 = 숨김 ~ 2.50",
    },
    camLensScale: {
      title: "카메라 화각/렌즈 배율 (Cam Lens ×)",
      body: "초점 거리(lens_mm)를 배율 조절합니다. 올릴수록 망원(원근 왜곡 감소·클로즈업), 내릴수록 광각으로 보입니다.",
      meta: "기본 1.00× · 0.50× 광각 ~ 2.00× 망원",
    },
  };

  const TIP_GUIDE_CARDS = {
    outlineProxy: {
      title: "Smooth Shadow-Free 외곽선 (Ch.02/09)",
      body: "평균화(Smooth)된 노멀 방향과 그림자 제외 마스크로 외곽선을 밀어내 하드 엣지 벌어짐과 깨짐을 없앱니다.",
      meta: "BL+GD 실시간 동기 · 인버티드 헐 프록시",
    },
    faceToon: {
      title: "얼굴 노멀 · Face-Weight (Ch.03/13B)",
      body: "얼굴 메시의 원본 노멀 대신 머리 피봇 기준 타원체·구형·원통형 프록시 노멀과 정점 가중치(Face-Weight)로 깔끔한 애니메 얼굴 셰이딩을 만듭니다.",
      meta: "BL+GD 실시간 동기 · 기본값 Ellipsoid(FT1)",
    },
    uvCheck: {
      title: "UV 텍셀 정렬 체커 (Ch.04)",
      body: "표면 UV 위에 4분면 색상 격자를 덮어 텍스처 늘어짐·밀도 불균형·심(seam) 정렬 상태를 눈으로 진단합니다.",
      meta: "BL+GD 실시간 동기 · 베이스 컬러 합성",
    },
    dfInk: {
      title: "표면 거리장(DF) 잉크선 (Ch.06)",
      body: "지오메트리 경계와 텍스처 색 변화 거리장(min(geo_df, tex_df))이 임계값 이하인 곳에 안티앨리어싱된 내부 잉크선을 그립니다.",
      meta: "BL+GD 실시간 동기 · 눈/입/눈썹 디테일 제외",
    },
    ao: {
      title: "Cavity AO 램프 전/후 (Ch.07)",
      body: "주름·틈새의 차폐(Cavity AO) 값을 셀 램프 전(광량 성형) 또는 후(색상 곱셈)에 적용해 지저분한 얼룩 없이 입체감을 보강합니다.",
      meta: "BL+GD 실시간 동기 · Pre-Ramp 권장",
    },
    hairGloss: {
      title: "모발 이방성 광택 띠 (Ch.08)",
      body: "Kajiya-Kay 방식으로 머리카락 결(탄젠트)을 따라 천사 링 형태의 이방성 하이라이트 띠를 추가합니다.",
      meta: "BL+GD 실시간 동기 · Hair 재질 전용",
    },
    fxGlow: {
      title: "장식·보석 선택 발광 (Ch.11)",
      body: "색상 마스크 조건에 맞는 보석·금속·포인트 장식만 골라 발광(emissive)을 더해 눈부심을 억제하면서 포인트를 살립니다.",
      meta: "BL+GD 실시간 동기 · 얼굴·헤어 자동 제외",
    },
    celRamp: {
      title: "다단계 셀 & 명암 보호 (Ch.07/12/13)",
      body: "2/3/4-Tone 셀 단계 분할과 짙은 그림자 밝기 보정(Shadow Lift), 과노출 방지 소프트 클립(Highlight Guard)을 제어합니다.",
      meta: "BL+GD 실시간 동기 · 2-Tone = Parity 기본",
    },
    halftone: {
      title: "스크린 공간 망점 (Ch.07)",
      body: "음영 구간에 화면 픽셀 좌표 기준 원형/교차선/사선 만화책 망점(halftone) 틴트를 합성합니다.",
      meta: "BL+GD 실시간 동기 · 눈·눈썹·입 자동 제외",
    },
    overlap: {
      title: "부위 ID 버퍼 겹침선 (Ch.01/05/13A)",
      body: "별도 Part-ID 버퍼에서 인접 픽셀 ID 차이와 깊이 차이를 검출해 머리카락·옷·얼굴이 겹치는 경계에 얇은 선을 그립니다.",
      meta: "BL+GD 실시간 동기 · Albedo/Lighting 제외",
    },
    invLut: {
      title: "톤매퍼 · 33³ 역 LUT (Ch.10/13C)",
      body: "ACES/AgX 톤매퍼 적용으로 탁해진 원색·채도를 33³ 역방향 룩업 테이블(Inverse LUT)로 원본 sRGB 색감에 가깝게 복원합니다.",
      meta: "BL+GD 실시간 동기 · 포스트 프로세스 패스",
    },
    diag: {
      title: "채널 진단 오버레이 (Ch.03~11)",
      body: "최종 렌더 대신 부위 ID, Face-Weight, Cavity AO, Surface DF, Hair 탄젠트, FX 발광 마스크 채널을 화면에 직접 시각화합니다.",
      meta: "BL+GD 실시간 동기 · OFF 시 정상 출력",
    },
  };

  const TIP_BY_ID = {
    "toggle-godot-web": {
      title: "고도 웹 렌더링 (WebGL2/WASM)",
      body: "브라우저에서 실시간으로 렌더링합니다. 끄면 Blender와 Godot 비교로 돌아갑니다.",
      meta: "기본 켜짐 · 첫 로드 약 38 MB",
    },
    "godot-web-glb-btn": {
      title: "로컬 GLB 불러오기",
      body: "내 PC의 .glb 캐릭터 파일을 서버 업로드 없이 브라우저 메모리에서 Godot WebGL2 뷰포트로 즉시 로드합니다.",
      meta: "지원 형식: .glb (glTF Binary)",
    },
    "godot-web-reset-orbit-btn": {
      title: "웹 3D 카메라 리셋",
      body: "한 손가락으로 회전하고 두 손가락을 함께 끌어 화면을 이동합니다. 두 손가락을 벌리면 확대되고 모으면 축소됩니다. 화면을 두 번 탭하면 현재 카메라 프리셋으로 돌아갑니다.",
      meta: "캔버스 더블클릭으로도 리셋 가능",
    },
    "godot-web-limits-btn": {
      title: "웹 렌더링 제한사항 보기",
      body: "WebGL2/WASM 환경의 지원 기능(고도 파라미터 A/B·EzCloth 10종 물리 등)과 미지원 항목(Blender EEVEE 비교), Vulkan Forward+ 대비 차이점을 표시합니다.",
      meta: "실제 WebGL2 소스·런타임 검수 기준",
    },
    // Lower tab buttons
    "ltab-btn-engines": {
      title: "엔진 전용 옵션 (BL/GD)",
      body: "Blender 4.3 EEVEE Next 전용 옵션(샘플·룩·그림자 필터)과 Godot 4.7.2 전용 옵션(셰이더 스타일·스튜디오 프리셋)을 개별 제어합니다.",
      meta: "각 엔진 데몬 단독 갱신",
    },
    "ltab-btn-guide": {
      title: "카툰 파라미터 (12종)",
      body: "모델링·텍스처링·셰이더·버퍼·진단 채널별 카툰 렌더링 기능을 실시간 ON/OFF 및 세부 튜닝합니다.",
      meta: "BL+GD 실시간 동기 · 고도 파라미터 A/B 지원",
    },
    "ltab-btn-ezcloth": {
      title: "EzCloth 튜닝 (Godot 전용)",
      body: "Godot-MotionStudio-EzCloth 기반 클로스·헤어 스프링 물리 파라미터, 멀티 부위 레인, 움직임 조절 그래프 및 33×5 아이콘 일람표를 제공합니다. Blender에는 EzCloth를 적용하지 않습니다.",
      meta: "Godot 전용 · Blender 미적용",
    },
    "ez-godot-only-pill": {
      title: "Godot 전용 · Blender 미적용",
      body: "EzCloth 클로스·헤어 물리 튜닝은 Godot 전용 기능입니다. Blender 4.3 레퍼런스 렌더에는 EzCloth 파라미터가 전송되거나 적용되지 않습니다.",
      meta: "Blender 데몬 호출 0건 보장",
    },
    // Common tabs / toggles
    "toggle-key": {
      title: "주광 토글 (KeyLight [K])",
      body: "Key 태양광과 Fill 보조광 기여도를 한 번에 켜거나 끕니다. 꺼지면 Sky 환경광만 남아 그림자 색감을 분리 확인할 수 있습니다.",
      meta: "단축키 K · Albedo 뷰모드에서는 잠금",
    },
    "toggle-sky": {
      title: "환경광 토글 (SkyLight [S])",
      body: "월드 앰비언트(Sky Light) 기여도를 켜거나 끕니다. 꺼지면 직접광(Key+Fill) 명암 경계만 단독 확인할 수 있습니다.",
      meta: "단축키 S · Albedo 뷰모드에서는 잠금",
    },
    "combo-badge": {
      title: "현재 조명 조합 코드",
      body: "k1/k0은 KeyLight ON/OFF, s1/s0은 SkyLight ON/OFF 상태를 나타냅니다.",
      meta: "예: k1_s1 = Key ON + Sky ON",
    },
    "toggle-blender-live": {
      title: "실시간 Blender 렌더 [B]",
      body: "Blender 4.3 EEVEE Next 데몬(포트 18522)의 실시간 렌더링을 켜거나 끕니다. 끄면 정적 캡처 이미지를 표시합니다.",
      meta: "단축키 B · 블렌더 vs 고도 모드 좌측",
    },
    "toggle-live-render": {
      title: "실시간 Godot 렌더 [L]",
      body: "Godot 4.7.2 Vulkan Forward+ 데몬(포트 18521)의 실시간 렌더링을 켜거나 끕니다. 끄면 정적 캡처 이미지를 표시합니다.",
      meta: "단축키 L · 우측 Godot 실시간 뷰",
    },
    "live-fmt-select": {
      title: "라이브 이미지 전송 포맷",
      body: "실시간 렌더 프레임의 HTTP 전송 압축 방식입니다. WebP는 반응이 빠르고, PNG는 무손실 픽셀 비교(Diff/MAE)에 적합합니다.",
      meta: "기본 WebP · 픽셀 정밀 검증 시 PNG",
    },
    "live-reset-btn": {
      title: "공통/엔진 옵션 초기화",
      body: "공통 조명·셰이더 슬라이더, 엔진 전용 옵션, 카툰 파라미터 옵션을 모두 초기 기본값(얼굴 노멀 Ellipsoid ON)으로 되돌립니다.",
      meta: "전체 OFF(Parity)와 다름",
    },
    "live-cast-shadow": {
      title: "셀프 섀도 투사 (Cast Shadow)",
      body: "Key 태양광의 실시간 그림자 맵 투사를 켜거나 끕니다. 끄면 앞머리·꽃 장식 등의 드리워진 그림자가 사라집니다.",
      meta: "기본 ON · BL+GD 동기",
    },
    "live-fill-on": {
      title: "후면 보조광 (Fill Light)",
      body: "캐릭터 반대/후면 방향 Fill 보조광을 켜거나 끕니다. 끄면 어두운 면이 더 깊어지고 대비가 강해집니다.",
      meta: "기본 ON · BL+GD 동기",
    },
    "live-outline": {
      title: "외곽선 표시 (Outline ON)",
      body: "인버티드 헐 실루엣 외곽선 패스를 켜거나 끕니다.",
      meta: "기본 ON · BL+GD 동기",
    },
    "live-outline-color": {
      title: "외곽선 색상 (Outline Color)",
      body: "모든 재질의 실루엣 외곽선 기본 색상을 지정합니다. sRGB 선택값을 리니어 RGB로 변환해 Blender·Godot에 동일 적용합니다.",
      meta: "BL+GD 공통 오버라이드",
    },
    "live-outline-color-reset": {
      title: "외곽선 기본색 복원",
      body: "사용자 지정 외곽선 색상을 해제하고 캐릭터 매니페스트의 기본 외곽선 색으로 되돌립니다.",
      meta: "outline_color 해제",
    },
    // Engine-specific controls
    "bl-samples": {
      title: "Blender EEVEE 샘플 수 (Samples)",
      body: "EEVEE Next 렌더링 누적 샘플 수입니다. 높을수록 그림자·안티앨리어싱 노이즈가 줄고 렌더 시간이 늘어납니다.",
      meta: "Blender 전용 · 기본 16spp",
    },
    "bl-look": {
      title: "Blender 컬러 매니지먼트 / Look",
      body: "Blender 뷰 트랜스폼 및 콘트라스트 룩을 덮어씁니다. Auto는 상단 Raw/AgX 파이프라인 선택을 따릅니다.",
      meta: "Blender 전용 · False Color로 노출 진단",
    },
    "bl-jitter": {
      title: "Blender Shadow Jitter",
      body: "태양광 그림자 경계에 지터링 샘플링을 활성화해 부드러운 펜넘브라(반그림자)를 계산합니다.",
      meta: "Blender 전용 · 샘플 수와 함께 효과 상승",
    },
    "bl-sun-angle": {
      title: "Blender Sun Angle (°)",
      body: "태양광의 겉보기 각지름을 조절합니다. 각도가 클수록 그림자 경계가 넓고 부드럽게 번집니다.",
      meta: "Blender 전용 · 기본 0.5° · 최대 15°",
    },
    "bl-sfilter": {
      title: "Blender Shadow Filter",
      body: "EEVEE 그림자 필터 블러 반경 배율입니다. 올릴수록 계단 현상이 줄고 그림자 가장자리가 부드러워집니다.",
      meta: "Blender 전용 · 기본 1.0 · 0.0 샤프",
    },
    "live-style": {
      title: "Godot 셰이더 스타일 (Shader Style)",
      body: "Godot 측 재질 바인딩 셰이더를 즉시 교체합니다. Parity(Blender 1:1), Raw PBR(원본 PBR), FortLab 4-Tone, MToon 중 선택합니다.",
      meta: "Godot 전용 · 기본 Blender Parity",
    },
    "live-preset": {
      title: "Godot 스튜디오 프리셋 (Studio Preset)",
      body: "Godot 3D 스튜디오 조명·환경 프리셋을 변경합니다. UE4 Studio / Dramatic Rim / Neutral Lab 룩을 즉시 시험할 수 있습니다.",
      meta: "Godot 전용 · 기본 Blender Parity",
    },
    // Top-of-viewport A/B bar
    "ab-diff-badge": {
      title: "A/B 파라미터 차이 개수",
      body: "현재 슬롯 A와 슬롯 B 사이에서 값이 다른 공통 항목·Godot 전용 항목·카툰 파라미터 카드 개수를 집계합니다.",
      meta: "노란색 테두리 = A와 B가 다른 항목",
    },
    "ab-copy-a2b": {
      title: "A → B 복사",
      body: "왼쪽 A 슬롯의 모든 파라미터를 오른쪽 B 슬롯으로 복사하고 B만 다시 렌더링합니다.",
      meta: "한쪽 기준선에서 미세 튜닝할 때 유용",
    },
    "ab-copy-b2a": {
      title: "B → A 복사",
      body: "오른쪽 B 슬롯의 모든 파라미터를 왼쪽 A 슬롯으로 복사하고 A만 다시 렌더링합니다.",
      meta: "마음에 든 B 설정을 새 기준으로 고정",
    },
    "ab-swap-btn": {
      title: "A ↔ B 맞바꾸기",
      body: "A와 B의 파라미터와 이미 렌더링된 이미지를 재렌더 없이 즉시 맞바꿉니다(0ms).",
      meta: "커튼·깜빡이 비교 방향 반전",
    },
    "ab-reset-btn": {
      title: "A/B 모두 초기화",
      body: "A와 B 슬롯을 모두 기본값(얼굴 노멀 Ellipsoid ON, Parity)으로 초기화하고 양쪽을 다시 렌더링합니다.",
      meta: "Godot A/B 전체 리셋",
    },
    // Cartoon Guide sub-controls (automatically inherited by A/B clones via data-tip*)
    "cg-out-proxy": {
      title: "Smooth 외곽선 프록시 ON/OFF",
      body: "하드 엣지를 용접·평균화한 부드러운 외곽선 노멀을 사용해 꺾인 모서리 벌어짐 없이 깨끗한 실루엣을 만듭니다.",
      meta: "끄면 원본 메시 노멀 기준 출력",
    },
    "cg-out-ss": {
      title: "Screen-Space 픽셀 폭 유지",
      body: "월드 미터(m) 고정 폭 대신 클립 공간 야코비안 투영으로 카메라 거리가 변해도 화면상 픽셀 두께가 일정하게 유지되도록 합니다.",
      meta: "끄면 원거리에서 선이 과도하게 얇아짐",
    },
    "cg-out-px": {
      title: "외곽선 화면 픽셀 폭 (px)",
      body: "Screen-Space 모드에서 목표로 하는 외곽선 기준 두께(픽셀)입니다.",
      meta: "기본 2.4 px · 0.5~8.0 px",
    },
    "cg-out-far-scale": {
      title: "원거리 외곽선 축소 배율 (Far Scale)",
      body: "카메라 거리 1m→6m 구간에서 외곽선 픽셀 폭을 이 배율까지 서서히 줄여 원경에서 캐릭터가 먹칠로 뭉개지는 것을 막습니다.",
      meta: "기본 0.45 · 1.0 = 축소 없음",
    },
    "cg-out-face-scale": {
      title: "얼굴 외곽선 배율 (Face Scale)",
      body: "얼굴 재질에만 외곽선 두께 배율을 곱합니다. 0.7~0.85로 줄이면 클로즈업 인상이 한층 맑고 부드러워집니다.",
      meta: "기본 1.00 · 0.00 = 얼굴 외곽선 숨김",
    },
    "cg-out-far-col": {
      title: "원거리 색 혼합 (Far Color Mix)",
      body: "카메라가 멀어질수록 외곽선 색을 대기 원근용 청회색(outline_far_color) 쪽으로 섞어 부드럽게 후퇴시킵니다.",
      meta: "기본 0.00 · 1.00 = 원경 100% 혼합",
    },
    "cg-face-on": {
      title: "얼굴 카툰 보정 ON/OFF",
      body: "얼굴 프록시 노멀(Ellipsoid), 피부 톤 보정, Smooth+AA 램프, 입 외곽선 억제, Face-Weight를 묶어 켜거나 끕니다.",
      meta: "ON 시 FT1 Ellipsoid 프리셋 적용",
    },
    "live-ft-nmode": {
      title: "얼굴 프록시 노멀 모드",
      body: "0 Mesh Raw(원본) / 1 Ellipsoid(타원체, 권장) / 2 Spherical(구형) / 3 Cylindrical(원통 수평) / 4 Head Forward(+Z 평면 정면) 중 선택합니다.",
      meta: "기본 1 Ellipsoid Pivot",
    },
    "cg-ft-fweight": {
      title: "정점 Face-Weight 마스크",
      body: "구워진 정점 G채널(얼굴 중심 가중치)을 곱해 코·턱·눈가·귀 주변은 원본 입체감을 남기고 볼/이마만 프록시 노멀을 강하게 씁니다.",
      meta: "진단 채널 Face W로 분포 확인",
    },
    "live-ft-skin": {
      title: "Skin Fix (颜/脸 피부 인식)",
      body: "한자/영문 재질명 변형을 포괄해 얼굴 피부 재질 판별을 보정합니다(눈·입·블러시 제외).",
      meta: "기본 ON (FT1)",
    },
    "live-ft-smooth": {
      title: "Smooth+AA 램프 안티앨리어싱",
      body: "얼굴 램프 경계에 선형 클램프 대신 fwidth(bw_ramp) 기반 smoothstep을 적용해 볼·코 그림자 계단 현상을 없앱니다.",
      meta: "기본 ON (FT1)",
    },
    "live-ft-omask": {
      title: "입 주변 외곽선 억제 (입 외곽선↓)",
      body: "입술·턱 근처 정점 영역의 인버티드 헐 외곽선을 마스크로 지워 클로즈업에서 입 주변이 검은 선으로 뭉치는 문제를 줄입니다.",
      meta: "기본 ON (FT1)",
    },
    "live-ft-nblend": {
      title: "노멀 블렌드 (Normal Blend)",
      body: "원본 메시 노멀과 프록시 얼굴 노멀 사이의 혼합 비율입니다. 1.0이면 100% 프록시 노멀을 사용합니다.",
      meta: "기본 0.78 (FT1) · 0.00 = 원본",
    },
    "cg-ft-fw-falloff": {
      title: "Face-Weight 감쇠 지수 (Falloff)",
      body: "Face-Weight 마스크에 pow(w, falloff)를 적용해 얼굴 중심과 외곽의 노멀 보정 경계 날카로움을 조절합니다.",
      meta: "기본 1.0 · 높을수록 중심부만 적용",
    },
    "live-ft-pitch": {
      title: "조명 고도각 평탄화 (Pitch Flatten)",
      body: "얼굴 셰이딩 계산 시 주광의 상하(Y) 성분을 눌러주어 위쪽 조명에서도 앞머리/눈밑/코 밑이 과도하게 어두워지지 않게 합니다.",
      meta: "기본 0.60 (FT1) · 1.00 = 완전 수평광",
    },
    "live-ft-soft": {
      title: "얼굴 램프 부드러움 (Ramp Softness)",
      body: "얼굴 Smooth+AA 모드에서 명암 경계 전이 폭(face_ramp_hi − face_ramp_lo)을 조절합니다.",
      meta: "기본 0.14 · 낮을수록 샤프한 애니 톤",
    },
    "live-ft-mouth": {
      title: "입 주변 광량 리프트 (Mouth Lift)",
      body: "얼굴 피봇 기준 입/인중 주변 영역에 가우시안 광량을 더해 입 주변이 어둡고 칙칙하게 가라앉는 현상을 완화합니다.",
      meta: "기본 0.12 (FT1) · 0.00 = 끔",
    },
    "live-ft-sss": {
      title: "피부 경계 혈색 SSS (SSS Band)",
      body: "명암이 교차하는 중간 경계(4·t·(1−t))에 따뜻한 주황·코랄 피하산란(SSS) 띠를 더해 생기를 줍니다.",
      meta: "기본 0.14 (FT1) · 0.00 = 끔",
    },
    "live-ft-fshw": {
      title: "얼굴 셀프 섀도 수신량 (Face Shadow W)",
      body: "앞머리·장식 등이 얼굴에 드리우는 cast shadow의 강도 가중치입니다. 낮추면 얼굴에 떨어지는 거친 그림자를 부드럽게 약화합니다.",
      meta: "기본 0.85 (FT1) · 0.00 = 얼굴 그림자 무시",
    },
    "cg-uv-check": {
      title: "UV 텍셀 정렬 체커 ON/OFF",
      body: "알베도 위에 4분면 UV 체크 격자를 합성해 텍스처 왜곡과 해상도 밀도 차이를 확인합니다.",
      meta: "모델링/UV 검수용",
    },
    "cg-uv-scale": {
      title: "UV 체커 격자 밀도 (Grid Scale)",
      body: "UV 0~1 공간당 반복할 체커 칸 수입니다. 높을수록 촘촘한 격자로 미세 늘어짐을 잡습니다.",
      meta: "기본 24 · 8~64",
    },
    "cg-uv-blend": {
      title: "UV 체커 혼합 강도 (Blend)",
      body: "원본 텍스처와 UV 체커 격자 사이의 알파 혼합 비율입니다.",
      meta: "기본 0.85 · 1.00 = 체커만 표시",
    },
    "cg-df-ink": {
      title: "표면 거리장(DF) 잉크선 ON/OFF",
      body: "지오메트리/텍스처 경계에서 추출한 거리장(DF)이 임계값 이하인 곳에 손그림 스타일 내부 잉크선을 합성합니다.",
      meta: "얼굴은 0.25 가중치 · 눈/입 제외",
    },
    "cg-df-col": {
      title: "DF 잉크 색상 (Ink Color)",
      body: "내부 거리장 잉크선의 색상입니다. 순검정 대신 짙은 남보라/갈색을 쓰면 부드러운 일러스트 인상이 납니다.",
      meta: "기본 #241c2e",
    },
    "cg-df-near": {
      title: "근거리 DF 임계값 (Near Thresh)",
      body: "근거리(1.2m 이하)에서 잉크선이 그려지는 거리장 기준값입니다. 높을수록 선이 더 넓고 많이 나타납니다.",
      meta: "기본 0.24 · 0.05~0.60",
    },
    "cg-df-far": {
      title: "원거리 DF 임계값 (Far Thresh)",
      body: "원거리(6.0m 이상)에서 잉크선이 그려지는 거리장 기준값입니다. 거리별 선 밀도 유지에 사용합니다.",
      meta: "기본 0.38 · 0.10~0.80",
    },
    "cg-df-str": {
      title: "DF 잉크 불투명도 (Strength)",
      body: "최종 색상에 DF 잉크 색을 섞는 강도입니다.",
      meta: "기본 0.85 · 0.00 = 투명",
    },
    "cg-ao-on": {
      title: "Cavity AO ON/OFF",
      body: "구워진 정점 곡률/차폐(Cavity AO, R채널) 값을 이용해 주름·틈새 음영을 깊게 만듭니다.",
      meta: "진단 채널 Cavity AO로 분포 확인",
    },
    "cg-ao-pre": {
      title: "Pre-Ramp 적용 (권장)",
      body: "체크 시 셀 램프 통과 전 광량(bw)을 깎아 깔끔한 셀 그림자 모양으로 틈새가 어두워집니다. 해제 시 램프 후에 곱해져 그라데이션 얼룩처럼 남습니다.",
      meta: "기본 ON (Pre-Ramp 권장)",
    },
    "cg-ao-str": {
      title: "AO 강도 (AO Strength)",
      body: "Cavity 차폐 영역을 어둡게 누르는 강도입니다.",
      meta: "기본 0.50 · 0.00~1.00",
    },
    "cg-hair-gloss": {
      title: "모발 이방성 광택 띠 ON/OFF",
      body: "Hair 재질 표면에 결 방향을 따라 휘어지는 만화 스타일 천사 링 하이라이트 띠를 더합니다.",
      meta: "髪/髮/发/hair 토큰 재질 적용",
    },
    "cg-hg-mode": {
      title: "모발 탄젠트 계산 모드",
      body: "0 Head-Ellipsoid 통합은 머리 타원체 중심으로 끊김 없는 하나의 링을 만들고, 1 Raw UV Bitangent는 UV 방향을 그대로 따릅니다.",
      meta: "기본 0 Head-Ellipsoid 통합",
    },
    "cg-hg-step": {
      title: "Toon Halo 스텝",
      body: "체크 시 광택 띠를 smoothstep(0.28, 0.42)으로 깔끔한 애니메 셀 띠로 깎습니다. 해제 시 부드러운 PBR 광택처럼 퍼집니다.",
      meta: "기본 ON",
    },
    "cg-hg-str": {
      title: "모발 광택 강도 (Strength)",
      body: "이방성 하이라이트 띠의 밝기 배율입니다.",
      meta: "기본 0.65 · 0.00~1.50",
    },
    "cg-hg-shift": {
      title: "모발 광택 상하 이동 (Shift)",
      body: "탄젠트를 법선 방향으로 밀어 천사 링 위치를 정수리 쪽이나 끝단 쪽으로 이동시킵니다.",
      meta: "기본 −0.10 · −0.50~+0.50",
    },
    "cg-hg-exp": {
      title: "모발 광택 폭 지수 (Exponent)",
      body: "값이 클수록 하이라이트 띠가 얇고 선명해지고, 작을수록 넓게 퍼집니다.",
      meta: "기본 68 · 12~160",
    },
    "cg-fx-glow": {
      title: "장식·보석 선택 발광 ON/OFF",
      body: "지정한 색상 조건에 해당하는 악세사리·보석·금속 포인트 픽셀만 선별해 emissive 발광을 추가합니다.",
      meta: "얼굴·머리카락 자동 제외",
    },
    "cg-fx-mode": {
      title: "발광 마스크 색상 모드",
      body: "0 청보라(B−G) / 1 고채도 포인트(채도×명도) / 2 금색·웜 장식(R−B) 기준으로 발광 영역을 추출합니다.",
      meta: "진단 채널 FX Mask로 범위 확인",
    },
    "cg-fx-str": {
      title: "발광 강도 (Strength)",
      body: "추출된 장식 픽셀에 더해지는 emissive 배율입니다. 톤매퍼/Highlight Guard와 함께 쓰면 자연스럽게 빛납니다.",
      meta: "기본 1.4 · 0.0~3.0",
    },
    "cg-fx-thresh": {
      title: "마스크 임계값 (Threshold)",
      body: "색상 마스크 감도입니다. 낮출수록 더 넓은 영역이 발광 대상으로 잡히고, 올릴수록 가장 선명한 포인트만 남습니다.",
      meta: "기본 0.05 · 0.01~0.40",
    },
    "cg-cel-on": {
      title: "다단계 셀 · 명암 보호 ON/OFF",
      body: "3/4-Tone 다단계 셀 램프 또는 Highlight Guard / Shadow Lift 보정을 묶어 제어합니다. 끄면 Parity 2-Tone으로 복귀합니다.",
      meta: "기본 2-Tone (Parity)",
    },
    "cg-hi-guard": {
      title: "Highlight Guard (Ch.12)",
      body: "채널 값이 0.88을 넘는 하이라이트를 소프트 숄더 곡선으로 눌러 발광·강한 림라이트 시 색이 하얗게 날아가는 현상을 막습니다.",
      meta: "0.88 초과분 소프트 압축",
    },
    "cg-cel-mid": {
      title: "Deep 그림자 경계 (Mid Split)",
      body: "3/4-Tone에서 기본 그림자와 더 짙은 2차 그림자(Deep)가 갈라지는 임계 위치 비율(× ramp_lo)입니다.",
      meta: "기본 0.34 · 0.15~0.70",
    },
    "cg-cel-deep": {
      title: "Deep 그림자 명도 (Deep Dark)",
      body: "3/4-Tone의 가장 어두운 그림자 띠에 곱해지는 밝기 배율입니다. 낮을수록 깊고 진한 2차 음영이 생깁니다.",
      meta: "기본 0.72 · 0.45~0.95",
    },
    "cg-sh-lift": {
      title: "그림자 밝기 리프트 (Shadow Lift)",
      body: "너무 어두운 그림자 색을 최소 바닥값(0.08 + 0.45·albedo) 쪽으로 들어 올려 디테일이 검게 죽는 것을 방지합니다.",
      meta: "기본 0.00 · 0.00~0.35",
    },
    "cg-ht-on": {
      title: "스크린 공간 망점 ON/OFF",
      body: "음영 구간에 만화책 인쇄 스타일 망점 패턴을 합성합니다. 눈·눈썹·입 디테일은 자동으로 건너뜁니다.",
      meta: "기본 OFF",
    },
    "cg-ht-pitch": {
      title: "망점 간격 (Pitch px)",
      body: "화면 픽셀 기준 망점 도트·빗금의 반복 주기입니다. 클수록 굵고 선명한 복고풍 망점이 됩니다.",
      meta: "기본 10 px · 4~28 px",
    },
    "cg-ht-str": {
      title: "망점 농도 (Strength)",
      body: "망점 패턴이 틴트 색으로 눌리는 불투명도 강도입니다.",
      meta: "기본 0.78 · 0.00~1.00",
    },
    "cg-ht-lo": {
      title: "망점 시작 음영 (Range Lo)",
      body: "망점이 최대 밀도로 차오르는 어두운 쪽 광량 임계값입니다.",
      meta: "기본 0.16 · 0.00~0.50",
    },
    "cg-ht-hi": {
      title: "망점 종료 음영 (Range Hi)",
      body: "망점이 사라지기 시작하는 밝은 쪽 광량 임계값입니다. 올릴수록 밝은 영역까지 망점이 확장됩니다.",
      meta: "기본 0.72 · 0.30~1.00",
    },
    "cg-ovl-on": {
      title: "부위 ID 버퍼 겹침선 ON/OFF",
      body: "머리카락·얼굴·옷·장식 등 Part-ID가 다른 부위가 맞닿는 실루엣 안쪽 경계에 정밀한 겹침선을 그립니다.",
      meta: "진단 채널 부위 ID로 마스크 확인",
    },
    "cg-ovl-col": {
      title: "겹침선 잉크 색 (Ink Color)",
      body: "부위 경계 겹침선에 사용되는 잉크 색상입니다.",
      meta: "기본 #100a1a",
    },
    "cg-ovl-rad": {
      title: "겹침선 검출 반경 (Radius px)",
      body: "주변 Part-ID와 깊이를 탐색하는 픽셀 반경입니다. 클수록 겹침선이 두꺼워집니다.",
      meta: "기본 1.5 px · 1.0~4.0 px",
    },
    "cg-ovl-thr": {
      title: "겹침선 ID 차이 임계값 (Threshold)",
      body: "부위 ID가 얼마나 달라야 선으로 간주할지 정합니다. 낮추면 미세한 부위 경계에도 선이 생깁니다.",
      meta: "기본 0.10 · 0.02~0.40",
    },
    "cg-ovl-str": {
      title: "겹침선 강도 (Strength)",
      body: "검출된 겹침선을 화면에 덮는 불투명도입니다.",
      meta: "기본 0.88 · 0.00~1.00",
    },
    "cg-inv-lut": {
      title: "33³ 역 LUT 색 복원 ON/OFF",
      body: "ACES 또는 AgX 톤매퍼 적용 시 채도와 원색이 꺾이는 현상을 33³ 역 LUT로 되돌려 선명한 카툰 색감을 보존합니다.",
      meta: "켜면 진단을 종료하고 Albedo는 Lit으로, Auto/Linear는 ACES로 전환합니다.",
    },
    "cg-inv-lut-str": {
      title: "역 LUT 적용 강도 (LUT Strength)",
      body: "톤매핑 원본 결과와 33³ 역 LUT 복원 색 사이의 혼합 비율입니다.",
      meta: "기본 1.00 · 0.00~1.00",
    },
  };

  const TIP_AB_ENGINE_FIELDS = {
    style: TIP_BY_ID["live-style"],
    preset: TIP_BY_ID["live-preset"],
  };

  const TIP_BY_SELECTOR = [
    ["#pipeline-tabs button[data-pipeline='raw']", { title: "Raw 파이프라인 (PP OFF)", body: "톤매퍼 없이 리니어→sRGB 직결 출력합니다. Blender vs Godot 셰이더 1:1 색감 비교의 기본 기준입니다.", meta: "단축키 P 전환" }],
    ["#pipeline-tabs button[data-pipeline='agx']", { title: "AgX 파이프라인 (PP ON)", body: "Blender 4.3 / Godot 4.7.2의 AgX 필름형 톤매퍼를 적용해 강한 하이라이트 롤오프를 비교합니다.", meta: "단축키 P 전환 · Albedo 제외" }],
    ["#pair-tabs button[data-pair='b_after']", { title: "Blender vs After", body: "Blender 4.3 레퍼런스와 Pass 3 셰이더 개선(Parity) 후 Godot 결과를 비교합니다.", meta: "기본 비교 대상" }],
    ["#pair-tabs button[data-pair='after_face']", { title: "Parity vs Face+", body: "Godot 기본 Parity와 얼굴 노멀 Ellipsoid(Face+) 런타임 보정 결과를 비교합니다.", meta: "얼굴 보정 전/후" }],
    ["#pair-tabs button[data-pair='b_face']", { title: "Blender vs Face+", body: "Blender 4.3 레퍼런스와 Godot Face+ 런타임 보정 결과를 직접 비교합니다.", meta: "레퍼런스 vs 얼굴 보정" }],
    ["#pair-tabs button[data-pair='b_before']", { title: "Blender vs Before", body: "Blender 레퍼런스와 개선 전(Pass 1 Raw PBR) Godot 출력을 비교합니다.", meta: "개선 전 기준선" }],
    ["#pair-tabs button[data-pair='bef_after']", { title: "Before vs After", body: "Godot 개선 전(Pass 1)과 개선 후(Pass 3)를 나란히/커튼으로 비교합니다.", meta: "셰이더 개선폭 확인" }],
    ["#pair-tabs button[data-pair='3way']", { title: "3-Way (+Marmoset)", body: "Blender · Marmoset(투입 슬롯) · Godot 세 엔진을 3열로 동시 비교합니다.", meta: "고도 A/B에서는 미사용" }],
    ["[data-viewmode='albedo']", { title: "1 Albedo Only", body: "조명과 그림자를 제거한 순수 기본 텍스처(Base Color)만 표시합니다.", meta: "단축키 1 · 텍스처 색감 검수" }],
    ["[data-viewmode='lighting']", { title: "2 Lighting Only", body: "텍스처를 뺀 순수 광량(raw_light × 0.18)만 표시해 Key/Fill/Sky 분포를 확인합니다.", meta: "단축키 2 · 광량 검수" }],
    ["[data-viewmode='detail']", { title: "3 Detail Lighting", body: "단일 회색 알베도(0.65) 위에 셀 명암과 림라이트만 입혀 셰이딩 경계와 그림자를 검수합니다.", meta: "단축키 3 · 형태/그림자 검수" }],
    ["[data-viewmode='lit']", { title: "4 Final Lit", body: "알베도·셀 램프·림라이트·외곽선·발광·포스트 패스를 모두 합친 최종 화면입니다.", meta: "단축키 4 · 최종 결과" }],
    ["[data-cmpmode='curtain']", { title: "Q 커튼 비교 (겹쳐서 보기)", body: "좌/우 이미지를 겹친 채 중앙 분할 핸들을 드래그해 픽셀 단위 차이를 즉각 확인합니다.", meta: "단축키 Q" }],
    ["[data-cmpmode='side']", { title: "W 나란히 보기", body: "좌측과 우측 이미지를 2열로 분리해 전체 실루엣과 인상을 나란히 비교합니다.", meta: "단축키 W" }],
    ["[data-cmpmode='blink']", { title: "E 깜빡이 비교", body: "좌/우 이미지를 600ms 주기로 번갈아 표시합니다. Space를 누르면 즉시 반전됩니다.", meta: "단축키 E · Space 반전" }],
    ["[data-cmpmode='diff']", { title: "R 실시간 차이 맵", body: "두 이미지의 절대 RGB 차이를 배율(1×~10×) 히트맵 또는 RGB로 시각화합니다.", meta: "단축키 R" }],
    ["[data-cmpmode='quad']", { title: "T 4뷰모드 한눈에", body: "Albedo · Lighting · Detail · Final Lit 4모드를 동시에 커튼 비교합니다. 더블클릭 시 확대됩니다.", meta: "단축키 T" }],
    // Guide presets
    ["#guide-preset-tabs button[data-gpreset='off']", { title: "전체 OFF (Parity)", body: "모든 카툰 파라미터 기능과 얼굴 노멀 보정을 꺼서 Blender Pass 3 Parity 원본 기준선으로 복귀합니다.", meta: "얼굴 노멀도 Mesh Raw(0)로 해제" }],
    ["#guide-preset-tabs button[data-gpreset='recommended']", { title: "추천 풀세트", body: "Smooth 외곽선(SS), 얼굴 Ellipsoid + Face-Weight, Cavity AO, 모발 광택 띠, DF 잉크선, 부위 ID 겹침선, Highlight Guard를 한 번에 켭니다.", meta: "실전 애니메 룩 권장 조합" }],
    ["#guide-preset-tabs button[data-gpreset='halftone']", { title: "망점 카툰 (Ch.07)", body: "3-Tone 셀 램프 + 원형 망점(Pitch 10px) + Pre-Ramp AO + 얼굴 Ellipsoid + 겹침선을 조합해 만화책 인쇄 느낌을 냅니다.", meta: "Ch.07 스크린 공간 망점 프리셋" }],
    ["#guide-preset-tabs button[data-gpreset='aces_lut']", { title: "ACES + 33³ 역 LUT", body: "ACES 톤매핑과 33³ 역 LUT 색 복원, Smooth 외곽선, 겹침선을 켜서 원색 선명도 복원 효과를 확인합니다.", meta: "Ch.10/13C 색감 보존 프리셋" }],
    // Face Toon preset buttons (inherited by A/B clones)
    ["#live-ft-preset-tabs button[data-ftpreset='0']", { title: "FT0 OFF (원본 노멀)", body: "얼굴 프록시 노멀·피부 보정·입 리프트·SSS·입 외곽선 억제를 모두 끄고 원본 메시 노멀을 씁니다.", meta: "Pass 3 Parity 기준" }],
    ["#live-ft-preset-tabs button[data-ftpreset='1']", { title: "FT1 Ellipsoid (기본값)", body: "타원체 피봇 노멀(0.78), 고도각 평탄화(0.60), Smooth+AA, Mouth Lift(0.12), SSS(0.14), 입 외곽선 억제를 켭니다.", meta: "권장 기본값 · 자연스러운 입체감" }],
    ["#live-ft-preset-tabs button[data-ftpreset='2']", { title: "FT2 Cylindrical", body: "원통 수평(Yaw) 노멀(0.85)과 높은 평탄화(0.75)로 회전 시 매우 평면적이고 정돈된 셀 그림자를 만듭니다.", meta: "고전 애니·셀 룩 지향" }],
    ["#live-ft-preset-tabs button[data-ftpreset='3']", { title: "FT3 Spherical SSS", body: "구형 피봇 노멀(0.72), 넓은 램프(0.18), 강한 혈색 SSS(0.22)로 부드럽고 화사한 피부 톤을 만듭니다.", meta: "소프트 일러스트 룩" }],
    // Cel tones
    ["#cg-cel-tones-tabs button[data-cel='2']", { title: "2-Tone 셀 램프", body: "밝은 면 / 그림자 2단계로 단순 분할합니다(Blender Parity 기본).", meta: "기본 2-Tone" }],
    ["#cg-cel-tones-tabs button[data-cel='3']", { title: "3-Tone 셀 램프", body: "밝은 면 · 기본 그림자 · 깊은 2차 그림자(Deep) 3단계로 나눕니다.", meta: "Mid Split / Deep Dark 활성화" }],
    ["#cg-cel-tones-tabs button[data-cel='4']", { title: "4-Tone 셀 램프", body: "Deep 그림자 · 기본 그림자 · 중간 밝기 · 상단 하이라이트 4단계로 입체감을 세분화합니다.", meta: "고밀도 일러스트 톤" }],
    // Halftone modes
    ["#cg-ht-mode-tabs button[data-ht='0']", { title: "망점 OFF", body: "스크린 공간 망점 합성을 끕니다.", meta: "기본 OFF" }],
    ["#cg-ht-mode-tabs button[data-ht='1']", { title: "원형 도트 망점", body: "화면 픽셀 기준 원형 하프톤 도트를 음영 깊이에 비례해 키웁니다.", meta: "만화책 클래식 도트" }],
    ["#cg-ht-mode-tabs button[data-ht='2']", { title: "교차선 (Crosshatch)", body: "45° 대각선 두 방향이 겹치는 크로스해칭 음영 패턴을 생성합니다.", meta: "스케치·펜화 느낌" }],
    ["#cg-ht-mode-tabs button[data-ht='3']", { title: "사선 (Stripes)", body: "단일 45° 대각선 스트라이프 패턴으로 경쾌한 음영을 만듭니다.", meta: "일러스트·코믹스 음영" }],
    // Tonemap tabs
    ["#cg-tonemap-tabs button[data-tm='auto']", { title: "톤매퍼 Auto", body: "상단 파이프라인 선택(Raw/AgX)을 그대로 따릅니다.", meta: "기본 Auto" }],
    ["#cg-tonemap-tabs button[data-tm='linear']", { title: "Linear (톤매핑 OFF)", body: "톤매퍼를 끄고 선형 결과를 sRGB로 출력합니다(역 LUT 자동 해제).", meta: "Raw 색감 기준" }],
    ["#cg-tonemap-tabs button[data-tm='aces']", { title: "ACES Filmic", body: "영화용 ACES 톤매퍼를 강제 적용합니다. 역 LUT와 함께 쓰면 채도 저하를 복원할 수 있습니다.", meta: "역 LUT 호환" }],
    ["#cg-tonemap-tabs button[data-tm='agx']", { title: "AgX Filmic", body: "하이라이트 탈색이 부드러운 AgX 톤매퍼를 적용합니다. 역 LUT와 함께 비교 가능합니다.", meta: "역 LUT 호환" }],
    // Diagnostic channel tabs
    ["#cg-diag-tabs button[data-diag='0']", { title: "진단 오버레이 OFF", body: "정상 최종 셰이딩 결과를 표시합니다.", meta: "기본 OFF" }],
    ["#cg-diag-tabs button[data-diag='1']", { title: "진단: 부위 ID 버퍼", body: "겹침선 검출용 Part-ID(얼굴·피부·헤어·의상·장식) 버퍼를 색상으로 시각화합니다.", meta: "Overlap 카드 검수용" }],
    ["#cg-diag-tabs button[data-diag='2']", { title: "진단: Face-Weight", body: "얼굴 메시 정점에 구워진 Face-Weight(초록/민트) 가중치 분포를 표시합니다.", meta: "얼굴 노멀 카드 검수용" }],
    ["#cg-diag-tabs button[data-diag='3']", { title: "진단: Cavity AO", body: "정점 R채널에 구워진 곡률·틈새 차폐(AO) 흑백 맵을 표시합니다.", meta: "Cavity AO 카드 검수용" }],
    ["#cg-diag-tabs button[data-diag='4']", { title: "진단: Surface DF", body: "지오메트리·텍스처 경계에서 추출된 거리장(DF) 흑백 맵을 표시합니다.", meta: "DF 잉크선 카드 검수용" }],
    ["#cg-diag-tabs button[data-diag='5']", { title: "진단: Hair Tangent", body: "머리카락 이방성 광택 계산에 쓰이는 뷰 공간 탄젠트 벡터를 RGB로 시각화합니다.", meta: "모발 광택 카드 검수용" }],
    ["#cg-diag-tabs button[data-diag='6']", { title: "진단: FX Mask", body: "장식·보석 선택 발광 대상 마스크를 흑백(흰색=발광)으로 시각화합니다.", meta: "선택 발광 카드 검수용" }],
    ["#cg-diag-tabs button[data-diag='7']", { title: "진단: 정점 색 10구역 (Ch.03)", body: "비머리/의상/헤어를 숨기고 Ch.03 face-rgb.svg 10개 8비트 sRGB 기준 구역을 픽셀 단위로 정확하게 표시합니다.", meta: "BL+GD 1:1 정점 색 검수용" }],
    // Top-of-viewport mode toggle
    ["#vp-compare-mode-toggle button[data-vp-mode='engine']", { title: "블렌더 vs 고도 비교", body: "Blender 4.3 EEVEE Next 레퍼런스와 Godot 4.7.2 실시간 렌더를 동일 파라미터로 1:1 비교합니다.", meta: "웹 라이브를 끄면 사용 가능" }],
    ["#vp-compare-mode-toggle button[data-vp-mode='ab']", { title: "고도 파라미터 A/B 비교", body: "Godot 4.7.2 한 엔진 안에서 왼쪽 A · 오른쪽 B 파라미터를 독립 조정해 셰이더 차이를 직접 비교합니다.", meta: "A/B 2열 독립 제어" }],
  ];

  function attachTip(el, info) {
    if (!el || !info) return;
    let host = el;
    if (el.matches("input, select")) {
      const wrap = el.closest(".live-slider-row, .live-field, .live-check-inline, .color-pick-inline");
      if (wrap) {
        host = wrap;
        const lblSpan = wrap.querySelector(":scope > span");
        if (lblSpan) lblSpan.classList.add("has-tip-label");
      }
    }
    host.dataset.tipTitle = info.title || "";
    host.dataset.tip = info.body || "";
    if (info.meta) host.dataset.tipMeta = info.meta;
    else delete host.dataset.tipMeta;
    if (host.hasAttribute("title")) host.removeAttribute("title");
    if (el !== host && el.hasAttribute("title")) el.removeAttribute("title");
  }

  function applyStaticTooltips() {
    // 1) Guide card headers (cloned automatically into #ab-guide-grid by buildAbUi)
    document.querySelectorAll("#guide-cards-grid .guide-card[data-guide-card]").forEach((card) => {
      const info = TIP_GUIDE_CARDS[card.dataset.guideCard];
      const titleWrap = card.querySelector(".guide-card-title");
      if (info && titleWrap) {
        attachTip(titleWrap, info);
        const h3 = titleWrap.querySelector("h3");
        if (h3 && !h3.querySelector(".tip-q-badge")) {
          const badge = document.createElement("span");
          badge.className = "tip-q-badge";
          badge.setAttribute("aria-hidden", "true");
          badge.textContent = "?";
          h3.appendChild(badge);
        }
      }
    });

    // 2) ID-based controls (common, engine-only, guide sub-controls, A/B bar)
    for (const [id, info] of Object.entries(TIP_BY_ID)) {
      const el = document.getElementById(id);
      if (el) attachTip(el, info);
    }

    // 3) Common slider rows by id map
    const commonIdMap = [
      ["live-key-yaw", "keyYaw"],
      ["live-key-pitch", "keyPitch"],
      ["live-key-scale", "keyScale"],
      ["live-key-temp", "keyTemp"],
      ["live-fill-scale", "fillScale"],
      ["live-fill-yaw", "fillYaw"],
      ["live-sky-scale", "skyScale"],
      ["live-exposure", "exposure"],
      ["live-ramp-shift", "rampShift"],
      ["live-ramp-width", "rampWidth"],
      ["live-rim-scale", "rimScale"],
      ["live-outline-scale", "outlineScale"],
      ["live-cam-lens", "camLensScale"],
    ];
    for (const [id, key] of commonIdMap) {
      const el = document.getElementById(id);
      if (el && TIP_COMMON_SLIDERS[key]) attachTip(el, TIP_COMMON_SLIDERS[key]);
    }

    // 4) Selector-based segmented buttons & presets
    for (const [sel, info] of TIP_BY_SELECTOR) {
      document.querySelectorAll(sel).forEach((el) => attachTip(el, info));
    }
  }

  function applyAbTooltips() {
    // A/B common slot controls
    document.querySelectorAll("#ab-common-grid .ab-slot-col").forEach((col) => {
      col.querySelectorAll("[data-ab-pipe='raw']").forEach((el) => attachTip(el, { title: "Raw 파이프라인", body: "이 슬롯에 톤매퍼 없는 Raw(리니어→sRGB) 출력을 적용합니다.", meta: "슬롯별 독립 적용" }));
      col.querySelectorAll("[data-ab-pipe='agx']").forEach((el) => attachTip(el, { title: "AgX 파이프라인", body: "이 슬롯에 AgX 필름형 톤매퍼를 적용합니다.", meta: "슬롯별 독립 적용" }));
      col.querySelectorAll("[data-ab-chk='keyOn']").forEach((el) => attachTip(el, TIP_BY_ID["toggle-key"]));
      col.querySelectorAll("[data-ab-chk='skyOn']").forEach((el) => attachTip(el, TIP_BY_ID["toggle-sky"]));
      col.querySelectorAll("[data-ab-livechk='castShadow']").forEach((el) => attachTip(el, TIP_BY_ID["live-cast-shadow"]));
      col.querySelectorAll("[data-ab-livechk='fillOn']").forEach((el) => attachTip(el, TIP_BY_ID["live-fill-on"]));
      col.querySelectorAll("[data-ab-livechk='outline']").forEach((el) => attachTip(el, TIP_BY_ID["live-outline"]));
      col.querySelectorAll("[data-ab-livecol='outlineColor']").forEach((el) => attachTip(el, TIP_BY_ID["live-outline-color"]));
      col.querySelectorAll("[data-ab-act='resetOutlineColor']").forEach((el) => attachTip(el, TIP_BY_ID["live-outline-color-reset"]));
      col.querySelectorAll("[data-ab-livesld]").forEach((el) => {
        const info = TIP_COMMON_SLIDERS[el.dataset.abLivesld];
        if (info) attachTip(el, info);
      });
    });

    // A/B Godot engine-only controls
    document.querySelectorAll("#ab-engines-grid [data-ab-engsel]").forEach((el) => {
      const info = TIP_AB_ENGINE_FIELDS[el.dataset.abEngsel];
      if (info) attachTip(el, info);
    });

    // A/B preset buttons & shared view/cmp tabs
    const presetMap = {
      off: "#guide-preset-tabs button[data-gpreset='off']",
      recommended: "#guide-preset-tabs button[data-gpreset='recommended']",
      halftone: "#guide-preset-tabs button[data-gpreset='halftone']",
      aces_lut: "#guide-preset-tabs button[data-gpreset='aces_lut']",
    };
    const presetTipMap = Object.fromEntries(TIP_BY_SELECTOR);
    document.querySelectorAll(".ab-preset-slot button[data-gpreset]").forEach((btn) => {
      const info = presetTipMap[presetMap[btn.dataset.gpreset]];
      if (info) attachTip(btn, info);
    });
  }

  function initFloatingTooltip() {
    let tipEl = document.getElementById("ui-tooltip");
    if (!tipEl) {
      tipEl = document.createElement("div");
      tipEl.id = "ui-tooltip";
      tipEl.className = "ui-tooltip";
      tipEl.setAttribute("role", "tooltip");
      tipEl.hidden = true;
      tipEl.innerHTML = `<div class="ui-tooltip-title"></div><div class="ui-tooltip-body"></div><div class="ui-tooltip-meta"></div>`;
      document.body.appendChild(tipEl);
    }
    const titleEl = tipEl.querySelector(".ui-tooltip-title");
    const bodyEl = tipEl.querySelector(".ui-tooltip-body");
    const metaEl = tipEl.querySelector(".ui-tooltip-meta");
    let showTimer = null;
    let activeTarget = null;
    let isOpen = false;

    const hideTip = () => {
      if (showTimer) {
        clearTimeout(showTimer);
        showTimer = null;
      }
      activeTarget = null;
      isOpen = false;
      tipEl.classList.remove("is-open");
      tipEl.hidden = true;
    };

    const showTipFor = (target) => {
      if (!target || !(target.dataset.tip || target.title)) return;
      activeTarget = target;
      titleEl.textContent = target.dataset.tipTitle || "";
      titleEl.hidden = !titleEl.textContent;
      bodyEl.textContent = target.dataset.tip || target.title;
      if (target.dataset.tipMeta) {
        metaEl.textContent = target.dataset.tipMeta;
        metaEl.hidden = false;
      } else {
        metaEl.textContent = "";
        metaEl.hidden = true;
      }
      tipEl.hidden = false;
      tipEl.classList.remove("is-open");
      const rect = target.getBoundingClientRect();
      const tipW = tipEl.offsetWidth || 280;
      const tipH = tipEl.offsetHeight || 72;
      let top = rect.top - tipH - 8;
      if (top < 8) top = rect.bottom + 8;
      if (top + tipH > window.innerHeight - 8) {
        top = Math.max(8, window.innerHeight - tipH - 8);
      }
      const centerX = rect.left + rect.width * 0.5 - tipW * 0.5;
      const left = Math.max(8, Math.min(window.innerWidth - tipW - 8, centerX));
      tipEl.style.left = `${Math.round(left)}px`;
      tipEl.style.top = `${Math.round(top)}px`;
      tipEl.classList.add("is-open");
      isOpen = true;
    };

    const scheduleShow = (target, delayMs) => {
      if (showTimer) {
        clearTimeout(showTimer);
        showTimer = null;
      }
      if (delayMs <= 0) showTipFor(target);
      else showTimer = setTimeout(() => showTipFor(target), delayMs);
    };

    document.addEventListener("pointerover", (e) => {
      if (e.pointerType === "touch") return;
      const hit = e.target && e.target.closest ? e.target.closest("[data-tip]") : null;
      if (!hit) {
        if (activeTarget) hideTip();
        return;
      }
      if (hit === activeTarget && isOpen) return;
      scheduleShow(hit, isOpen ? 0 : 120);
    });
    document.addEventListener("pointerout", (e) => {
      if (e.pointerType === "touch") return;
      if (!activeTarget) return hideTip();
      const next = e.relatedTarget && e.relatedTarget.closest ? e.relatedTarget.closest("[data-tip]") : null;
      if (next !== activeTarget) hideTip();
    });
    document.addEventListener("focusin", (e) => {
      const hit = e.target && e.target.closest ? e.target.closest("[data-tip]") : null;
      if (hit && e.target.matches(":focus-visible")) scheduleShow(hit, 0);
    });
    document.addEventListener("focusout", (e) => {
      const next = e.relatedTarget && e.relatedTarget.closest ? e.relatedTarget.closest("[data-tip]") : null;
      if (!next) hideTip();
    });
    let press, held;
    document.addEventListener("pointerdown", (e) => {
      hideTip();
      press = held = null;
      if (e.pointerType !== "touch" || !e.isPrimary) return;
      const hit = e.target.closest("[data-tip],[title]");
      if (!hit || !(hit.dataset.tip || hit.title)) return;
      press = { pointerId: e.pointerId, clientX: e.clientX, clientY: e.clientY, target: e.target, hit, timeStamp: e.timeStamp };
      showTimer = setTimeout(() => {
        held = hit;
        showTipFor(hit);
      }, 450);
    }, true);
    document.addEventListener("pointermove", (e) => {
      if (press && e.pointerId === press.pointerId && Math.hypot(e.clientX - press.clientX, e.clientY - press.clientY) > 8) {
        press = null;
        hideTip();
      }
    }, true);
    for (const type of ["pointerup", "pointercancel"]) {
      document.addEventListener(type, (e) => {
        if (press && e.pointerId === press.pointerId) {
          if (!held && type === "pointerup" && e.timeStamp - press.timeStamp >= 450) {
            clearTimeout(showTimer);
            held = press.hit;
            showTipFor(held);
          }
          press = null;
          if (!held) hideTip();
        }
      }, true);
    }
    document.addEventListener("contextmenu", (e) => {
      if (held?.contains(e.target) || press?.target === e.target) e.preventDefault();
    }, true);
    document.addEventListener("click", (e) => {
      if (held?.contains(e.target) && e.detail) {
        e.preventDefault();
        e.stopImmediatePropagation();
      }
      held = null;
    }, true);
    document.addEventListener("keydown", (e) => {
      if (e.key === "Escape") hideTip();
    });
    $("#lower-scroll-area")?.addEventListener("scroll", hideTip, { passive: true });
    window.addEventListener("resize", hideTip);
  }

  let nativeHealth;
  async function init() {
    try {
      const hRes = await fetch("api/health");
      if (hRes.ok) {
        const hj = await hRes.json();
        if (hj && hj.mode === "live-png") state.liveMode = true;
        if (hj && hj.webAssetsAvailable) state.godotWebAssetsAvailable = true;
      }
    } catch {
      state.liveMode = false;
    }

    if (state.liveMode) {
      nativeHealth = Promise.all([
        fetch("api/godot/health").then(async (r) => {
          if (r.ok) {
            const j = await r.json();
            if (j && j.ok) {
              state.godotLiveAvailable = true;
              state.liveRenderOn = true;
            }
          }
        }).catch(() => {}),
        fetch("api/blender/health").then(async (r) => {
          if (r.ok) {
            const j = await r.json();
            if (j && j.ok) {
              state.blenderLiveAvailable = true;
              state.blenderLiveOn = true;
            }
          }
        }).catch(() => {}),
      ]);
    }

    $("#server-mode-pill").textContent = (state.godotLiveAvailable && state.blenderLiveAvailable)
      ? "Live Dual · Blender + Godot"
      : state.godotLiveAvailable
        ? "Live Vulkan · Godot 4.7.2"
        : state.blenderLiveAvailable
          ? "Live EEVEE · Blender 4.3"
          : (state.liveMode ? "Live PNG · 127.0.0.1" : "Static WebP · /Experiments/");
    const metricsUrl = state.liveMode ? "metrics.json" : "data/metrics.json";
    const [mRes, msRes] = await Promise.all([
      fetch(metricsUrl),
      fetch("data/marmoset-slots.json"),
    ]);
    state.metrics = await mRes.json();
    state.marmoset = await msRes.json();
    const allColBtn = $('#collection-filters button[data-col="all"]');
    if (allColBtn && Array.isArray(state.metrics?.characters)) {
      const label = `전체 (${state.metrics.characters.length})`;
      allColBtn.textContent = label;
      const mobAll = $('#mobile-collection option[value="all"]');
      if (mobAll) mobAll.textContent = label;
    }

    $("#analysis-notes").innerHTML = (state.metrics.analysisNotes || []).map((t) => `<li>${esc(t)}</li>`).join("");
    $("#upstream-fixes").innerHTML = (state.metrics.upstreamFixes || []).map((t) => `<li>${esc(t)}</li>`).join("");
    window.addEventListener("message", (ev) => {
      const msg = ev.data;
      if (!msg || typeof msg !== "object" || msg.source !== "godot-web") return;
      if (msg.type === "ready") {
        state.godotWebReady = true;
        syncGodotWebDock();
        syncGodotWebModelAndParams({ forceLoad: true });
        if (window.EzClothUI?.getSimConfig) {
          postToGodotWeb({ type: "apply_ezcloth", config: window.EzClothUI.getSimConfig() });
        }
      } else if (msg.type === "model_loaded") {
        if (msg.slug && msg.slug !== state.slug) return;
        state.godotWebModelInfo = msg;
        if (msg.ezCloth?.active && window.EzClothUI) {
          postToGodotWeb({ type: "apply_ezcloth", config: window.EzClothUI.getSimConfig() });
        }
        if (msg.modelSource === "procedural" && !state.godotWebAssetsAvailable) {
          state.godotWebFallbackReason = "assets_unavailable";
        } else if (msg.modelSource !== "procedural") {
          state.godotWebFallbackReason = "";
        }
        if (msg.ezCloth) {
          window.EzClothUI?.setRuntimeStats?.({ ...msg.ezCloth, slug: msg.slug });
        }
        if (state.godotWebOn && state.compareMode === "ab") {
          requestLiveAbRender({ a: true, b: true });
        }
        syncGodotWebDock();
      } else if (msg.type === "ezcloth_state") {
        window.EzClothUI?.setRuntimeStats?.(msg);
      } else if (msg.type === "snapshot_ready") {
        const pending = state.webSnapPending.get(msg.reqId);
        if (pending) {
          state.webSnapPending.delete(msg.reqId);
          clearTimeout(pending.timer);
          if (msg.pngBase64) {
            try {
              const bin = atob(msg.pngBase64);
              const bytes = new Uint8Array(bin.length);
              for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
              pending.resolve({ blob: new Blob([bytes], { type: "image/png" }), renderMs: Number(msg.renderMs) || 0 });
            } catch (err) {
              pending.reject(err);
            }
          } else {
            pending.reject(new Error(msg.error || "empty snapshot"));
          }
        }
      } else if (msg.type === "asset_loading") {
        const stEl = $("#godot-web-status");
        if (stEl) {
          stEl.textContent = `${msg.displayName || msg.slug} GLB 로드 중…`;
          stEl.classList.add("is-warn");
        }
      } else if (msg.type === "fallback_procedural") {
        state.godotWebFallbackReason = msg.reason || "assets_unavailable";
        syncGodotWebDock();
      } else if (msg.type === "error") {
        const stEl = $("#godot-web-status");
        if (stEl) {
          stEl.textContent = `WebGL2 오류: ${msg.message || "unknown"}`;
          stEl.classList.add("is-warn");
        }
      }
    });

    nativeHealth?.then(() => { if (!state.godotWebOn) refreshAll(); });
    wireCameraMode();
    wireControls();
    wireLiveControls();
    applyStaticTooltips();
    buildAbUi();
    applyAbTooltips();
    initFloatingTooltip();
    applySidebarState(state.sidebarCollapsed);
    applyViewportHeight(state.vpHeight, {persist:false});
    syncLowerTabs();
    refreshAll();
    const initCh = getChar(state.slug);
    window.EzClothUI?.setCharacter?.(state.slug, initCh?.display_name || state.slug);
    // STRICTLY Godot-only EzCloth live wiring (0 Blender requests!)
    window.EzClothUI?.setOnChange?.((cfg, reason) => {
      if (reason === "wind" || reason === "reset") syncLiveUi();
      if (state.godotWebOn) {
        postToGodotWeb({ type: reason === "reset" ? "reset_ezcloth" : "apply_ezcloth", config: cfg });
      } else if (state.godotLiveAvailable && EZCLOTH_SLUGS.has(state.slug)) {
        state.liveRenderOn = true;
        state.ezClothPcActive = cfg.enabled !== false;
        if (state.compareMode === "ab") requestLiveAbRender({ a: true, b: true });
        else requestLiveGodotRender();
      }
    });
  }

  init().catch((err) => {
    $("#stage-body").innerHTML = `<div class="marmoset-placeholder"><strong>데이터 로드 오류</strong><span>${esc(err.message)}</span></div>`;
  });
})();
