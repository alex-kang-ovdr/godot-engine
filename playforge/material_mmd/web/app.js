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

  const FT_PRESETS = {
    0: { ftSkin: false, ftNMode: 0, ftNBlend: 0.0, ftPitch: 0.0, ftSmooth: false, ftSoft: 0.14, ftMouth: 0.0, ftSss: 0.0, ftFshw: 1.0, ftOmask: false },
    1: { ftSkin: true, ftNMode: 1, ftNBlend: 0.78, ftPitch: 0.60, ftSmooth: true, ftSoft: 0.14, ftMouth: 0.12, ftSss: 0.14, ftFshw: 0.85, ftOmask: true },
    2: { ftSkin: true, ftNMode: 3, ftNBlend: 0.85, ftPitch: 0.75, ftSmooth: true, ftSoft: 0.16, ftMouth: 0.14, ftSss: 0.12, ftFshw: 0.80, ftOmask: true },
    3: { ftSkin: true, ftNMode: 2, ftNBlend: 0.72, ftPitch: 0.50, ftSmooth: true, ftSoft: 0.18, ftMouth: 0.10, ftSss: 0.22, ftFshw: 0.85, ftOmask: true },
  };
  const STYLE_LABELS = ["Parity", "Raw PBR", "4-Tone", "MToon"];
  const DIAG_LABELS = ["OFF", "부위ID", "FaceW", "AO", "DF", "HairT", "FX"];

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
  };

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
    compareMode: "engine",
    abEngine: "godot",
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
    return state.liveRenderOn || state.blenderLiveOn;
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
    const eng = state.abEngine === "blender" ? "Blender" : "Godot";
    const o = slot.liveOpts;
    const g = slot.guideOpts;
    const bo = slot.blenderOpts;
    const combo = state.viewMode === "albedo" ? "k1_s1" : `k${slot.keyOn ? 1 : 0}_s${slot.skyOn ? 1 : 0}`;
    const pipeTxt = g.tonemap !== "auto"
      ? g.tonemap.toUpperCase()
      : (state.abEngine === "blender"
        ? (bo.look === "auto" ? (slot.pipeline === "agx" ? "AgX" : "Raw") : bo.look)
        : (slot.pipeline === "agx" ? "AgX" : "Raw"));
    const cgCount = countActiveGuideFeatures(o, g);
    const cgTag = cgCount > 0 ? ` · CG${cgCount}` : "";
    const ft = o.ftPreset >= 0 ? `FT${o.ftPreset}` : "FT*";
    const detail = state.abEngine === "blender"
      ? `${pipeTxt}${cgTag} · ${bo.samples}spp (${combo})`
      : `${STYLE_LABELS[o.style] || "Parity"} · ${ft}${cgTag} · ${pipeTxt} (${combo})`;
    const ms = slotKey === "a" ? state.abLastMsA : state.abLastMsB;
    return `${tag} · ${eng} · ${detail}${ms != null ? ` · ${ms}ms` : ""}`;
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
    p.set("cam_yaw_deg", String(o.camYaw));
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
    return `api/godot/render?${p.toString()}`;
  }

  function buildAbRenderUrl(slotKey, modeOverride) {
    ensureAbSlots();
    const slot = state.ab[slotKey];
    return state.abEngine === "blender"
      ? buildBlenderRenderUrl(modeOverride, slot)
      : buildLiveRenderUrl(modeOverride, slot);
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

    const isAb = state.compareMode === "ab";
    const engCommon = $("#engine-common-card");
    const abCommon = $("#ab-common-card");
    const abEngines = $("#ab-engines-card");
    const abGuide = $("#ab-guide-panel");
    const abModeBar = $("#ab-mode-bar");
    if (abModeBar) abModeBar.hidden = !isAb;
    if (engCommon) engCommon.hidden = isAb;
    if (abCommon) abCommon.hidden = !isAb;
    if (enginePanel) enginePanel.hidden = isAb || !anyAvail;
    if (abEngines) abEngines.hidden = !isAb || !anyAvail;
    if (sharedBar) sharedBar.hidden = !anyAvail;
    const guidePanel = $("#cartoon-guide-panel");
    if (guidePanel) guidePanel.hidden = isAb || !anyAvail;
    if (abGuide) abGuide.hidden = !isAb || !anyAvail;
    const topGizmos = $("#vp-top-gizmos");
    if (topGizmos) topGizmos.hidden = !anyAvail;
    if (board) board.classList.toggle("single-col", !anyAvail);
    if (gSection) gSection.hidden = !state.godotLiveAvailable;
    if (bSection) bSection.hidden = !state.blenderLiveAvailable;
    if (gBadge) gBadge.hidden = !state.godotLiveAvailable;
    if (bBadge) bBadge.hidden = !state.blenderLiveAvailable;
    if (gBtn) gBtn.hidden = !state.godotLiveAvailable;
    if (bBtn) bBtn.hidden = !state.blenderLiveAvailable;
    if (!anyAvail) return;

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

    const syncDial = (dialSel, handSel, outSel, deg) => {
      const dial = $(dialSel);
      if (dial) {
        dial.setAttribute("aria-valuenow", String(deg));
        dial.classList.toggle("is-rotated", Math.abs(deg) > 0.5);
      }
      const hand = $(handSel);
      if (hand) hand.setAttribute("transform", `rotate(${deg} 12 12)`);
      const out = $(outSel);
      if (out) out.textContent = `${deg}°`;
    };
    const gzOpts = (state.compareMode === "ab" && state.ab.a) ? state.ab.a.liveOpts : o;
    syncDial("#gizmo-char-yaw", "#hand-char-yaw", "#out-gizmo-char-yaw", gzOpts.charYaw);
    syncDial("#gizmo-light-yaw", "#hand-light-yaw", "#out-gizmo-light-yaw", gzOpts.keyYaw);
    syncDial("#gizmo-cam-yaw", "#hand-cam-yaw", "#out-gizmo-cam-yaw", gzOpts.camYaw);
    const blWrap = $("#gizmo-backlight");
    const blSlider = $("#gizmo-backlight-slider");
    const blIcon = $("#gizmo-backlight-icon");
    const blOut = $("#out-gizmo-backlight");
    const blVal = Number(gzOpts.backlight);
    if (blWrap) {
      blWrap.classList.toggle("is-off", blVal <= 0.001);
      blWrap.classList.toggle("is-boosted", blVal > 1.05);
    }
    if (blSlider) blSlider.value = blVal.toFixed(1);
    if (blOut) blOut.textContent = `${blVal.toFixed(1)}×`;
    if (blIcon) blIcon.setAttribute("aria-pressed", blVal > 0.001 ? "true" : "false");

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

    if (state.godotLiveAvailable) {
      $("#live-style").value = String(o.style);
      $("#live-preset").value = String(o.preset);
      if (!state.liveBusy) {
        if (state.liveRenderOn) {
          setLiveStatus(state.liveLastMs != null ? `Godot · ${state.liveLastMs} ms · ${o.fmt.toUpperCase()}` : "Godot Live ON", "on");
        } else {
          setLiveStatus("Godot OFF (정적)");
        }
      }
    }

    syncGuideUi();
    syncLowerTabs();

    if (state.blenderLiveAvailable) {
      $("#bl-samples").value = String(bo.samples);
      $("#bl-look").value = bo.look;
      $("#bl-jitter").checked = bo.jitter;
      $("#bl-sun-angle").value = String(bo.sunAngle);
      $("#out-bl-sun-angle").textContent = `${bo.sunAngle.toFixed(1)}°`;
      $("#bl-sfilter").value = String(bo.shadowFilter);
      $("#out-bl-sfilter").textContent = bo.shadowFilter.toFixed(1);
      if (!state.blenderBusy) {
        if (!isBlenderLeftPair()) {
          setBlenderStatus("Blender 대기 (좌측 Godot)");
        } else if (state.blenderLiveOn) {
          setBlenderStatus(state.blenderLastMs != null ? `Blender · ${state.blenderLastMs} ms · ${bo.samples}spp` : "Blender Live ON", "on");
        } else {
          setBlenderStatus("Blender OFF (정적)");
        }
      }
    }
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

    setSwitch("#cg-inv-lut", "invLut", g.invLut || g.tonemap !== "auto", g.invLut ? "ON" : "OFF");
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
    const anyAvail = state.godotLiveAvailable || state.blenderLiveAvailable;
    const engBtn = $("#ltab-btn-engines");
    const guideBtn = $("#ltab-btn-guide");
    if (engBtn) engBtn.hidden = !anyAvail;
    if (guideBtn) guideBtn.hidden = !anyAvail;
    if (!anyAvail && (state.lowerTab === "engines" || state.lowerTab === "guide")) {
      state.lowerTab = "common";
    }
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
    const maxVpH = window.innerWidth > 820 ? Math.max(240, Math.min(960, window.innerHeight - 230)) : 960;
    const h = Math.max(240, Math.min(maxVpH, Math.round(Number(px) || 480)));
    state.vpHeight = h;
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

  async function requestLiveAbRender({ a = false, b = false } = {}) {
    if (state.compareMode !== "ab") return;
    const engAvail = state.abEngine === "blender" ? state.blenderLiveAvailable : state.godotLiveAvailable;
    if (!engAvail) return;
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
                const t0 = performance.now();
                const res = await fetch(buildAbRenderUrl(slotKey, m), { cache: "no-store" });
                if (!res.ok) throw new Error(`HTTP ${res.status}`);
                const xMs = Number(res.headers.get("X-Render-Ms"));
                const blob = await res.blob();
                lastMs = Number.isFinite(xMs) && xMs > 0 ? xMs : Math.round(performance.now() - t0);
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
              const t0 = performance.now();
              const res = await fetch(buildAbRenderUrl(slotKey, state.viewMode), { cache: "no-store" });
              if (!res.ok) throw new Error(`HTTP ${res.status}`);
              const xMs = Number(res.headers.get("X-Render-Ms"));
              const blob = await res.blob();
              const renderMs = Number.isFinite(xMs) && xMs > 0 ? xMs : Math.round(performance.now() - t0);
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
            metaIds.forEach((id) => {
              const el = $(id);
              if (el) el.textContent = `${state.abEngine === "blender" ? "BL" : "GD"} · ${ms ?? 0}ms`;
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
    const combo = anyLiveOn() ? rightCombo() : effectiveCombo();
    $("#combo-badge").textContent = combo;

    const lightsLocked = anyLiveOn()
      ? state.viewMode === "albedo"
      : (state.pipeline === "agx" || state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face" || state.viewMode === "albedo");
    const kBtn = $("#toggle-key");
    const sBtn = $("#toggle-sky");
    kBtn.disabled = lightsLocked;
    sBtn.disabled = lightsLocked;
    kBtn.classList.toggle("active", lightsLocked ? true : state.keyOn);
    sBtn.classList.toggle("active", lightsLocked ? true : state.skyOn);

    const isAb = state.compareMode === "ab";
    const anyAvail = state.godotLiveAvailable || state.blenderLiveAvailable;
    $("#vp-compare-mode-toggle")?.querySelectorAll("button").forEach((b) => {
      b.disabled = b.dataset.vpMode === "ab" && !anyAvail;
      b.classList.toggle("active", b.dataset.vpMode === state.compareMode);
    });
    $("#pipeline-tabs").querySelectorAll("button").forEach((b) => {
      const dis = !anyLiveOn() && (state.pair === "b_before" || state.pair === "bef_after" || state.pair === "after_face" || state.pair === "b_face");
      b.disabled = dis && b.dataset.pipeline === "agx";
      b.classList.toggle("active", b.dataset.pipeline === (anyLiveOn() ? rightPipeline() : effectivePipeline()));
    });
    $("#pair-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.pair === state.pair));
    $("#viewmode-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.viewmode === state.viewMode));
    $("#ab-viewmode-tabs")?.querySelectorAll("button").forEach((b) => b.classList.toggle("active", b.dataset.viewmode === state.viewMode));
    $("#cmpmode-tabs").querySelectorAll("button").forEach((b) => b.classList.toggle("active", (isAb || state.pair !== "3way") && b.dataset.cmpmode === state.cmpMode));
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
    const pipe = effectivePipeline();
    const combo = effectiveCombo();
    const mode = state.viewMode;
    $("#thumb-strip").innerHTML = list
      .map((c) => {
        const active = c.slug === state.slug;
        const src = imgUrl("godot_after", pipe, combo, mode, c.slug, "face");
        return `<button type="button" class="thumb-btn${active ? " active" : ""}" data-slug="${esc(c.slug)}" title="${esc(c.display_name || c.slug)}">
          <img src="${esc(src)}" alt="${esc(c.slug)} face" loading="lazy" />
          <span class="tname">${esc(c.slug)}</span>
        </button>`;
      })
      .join("");
    $("#thumb-strip").querySelectorAll(".thumb-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        state.slug = btn.dataset.slug;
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

  async function renderStage() {
    const seq = ++state.stageRenderSeq;
    const ch = getChar(state.slug);
    if (!ch) return;
    const v = state.view;
    const shot = ch.shots[v];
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

    const staticFallback = imgUrl(state.abEngine === "blender" ? "blender" : "godot_after", pipe, combo, state.viewMode, ch.slug, v);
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
        <div class="side-pane"><header><span ${rLblAttr}>${esc(rLbl)}</span><span>${esc(isAb ? state.abEngine.toUpperCase() : (state.liveRenderOn ? rightCombo() : combo))}</span></header>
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
        const fbUrl = imgUrl(state.abEngine === "blender" ? "blender" : "godot_after", m === "albedo" ? "raw" : pipe, m === "albedo" ? "k1_s1" : combo, m, ch.slug, v);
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
        const anyAvail = state.godotLiveAvailable || state.blenderLiveAvailable;
        if (nextMode === "ab" && !anyAvail) return;
        state.compareMode = nextMode;
        if (nextMode === "ab") {
          ensureAbSlots();
          if (state.abEngine === "godot" && !state.godotLiveAvailable && state.blenderLiveAvailable) {
            state.abEngine = "blender";
          } else if (state.abEngine === "blender" && !state.blenderLiveAvailable && state.godotLiveAvailable) {
            state.abEngine = "godot";
          }
          if (state.pair === "3way") state.pair = "b_after";
        } else {
          state.abRenderToken++;
          state.abDirtyA = false;
          state.abDirtyB = false;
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
        startH = state.vpHeight;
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
    const applyGizmoValue = (key, val) => {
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
      state.compareMode === "ab" && state.ab.a ? Number(state.ab.a.liveOpts[key] || 0) : Number(state.liveOpts[key] || 0)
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
        const nextVal = wrapYaw(startVal + (e.clientX - startX) * 1.2);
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
    $("#gizmo-backlight-slider")?.addEventListener("input", (e) => {
      e.stopPropagation();
      const v = clampBl(Number(e.target.value));
      if (v > 0.001) lastBacklight = v;
      applyGizmoValue("backlight", v);
    });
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
    $("#gizmo-backlight")?.addEventListener("wheel", (e) => {
      e.preventDefault();
      e.stopPropagation();
      const next = clampBl(readGizmoValue("backlight") + (e.deltaY < 0 ? 0.2 : -0.2));
      if (next > 0.001) lastBacklight = next;
      applyGizmoValue("backlight", next);
    }, { passive: false });
    $("#gizmo-reset-btn")?.addEventListener("click", (e) => {
      e.stopPropagation();
      lastBacklight = 1.0;
      if (state.compareMode === "ab") {
        ensureAbSlots();
        for (const k of ["charYaw", "keyYaw", "camYaw"]) {
          state.ab.a.liveOpts[k] = 0;
          state.ab.b.liveOpts[k] = 0;
        }
        state.ab.a.liveOpts.backlight = 1.0;
        state.ab.b.liveOpts.backlight = 1.0;
        syncLiveUi();
        syncAbUi();
        requestLiveAbRender({ a: true, b: true });
      } else {
        state.liveOpts.charYaw = 0;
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
      state.guideOpts.invLut = e.target.checked;
      if (e.target.checked && (state.guideOpts.tonemap === "auto" || state.guideOpts.tonemap === "linear")) {
        state.guideOpts.tonemap = "aces";
      }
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
      state.guideOpts.invLut = true;
      if (state.guideOpts.tonemap === "auto" || state.guideOpts.tonemap === "linear") state.guideOpts.tonemap = "aces";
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
          <div class="engine-section-head"><span class="engine-tag godot-tag">Godot 4.7.2</span></div>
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
        <div class="engine-section blender-section">
          <div class="engine-section-head"><span class="engine-tag blender-tag">Blender 4.3 · EEVEE Next</span></div>
          <div class="live-grid">
            <label class="live-field" data-ab-diff="samples">
              <span>Samples</span>
              <select data-ab-blsel="samples">
                <option value="8">8 (빠름)</option>
                <option value="16">16 (기본)</option>
                <option value="24">24 (레퍼런스)</option>
                <option value="32">32 (고품질)</option>
              </select>
            </label>
            <label class="live-field" data-ab-diff="look">
              <span>Color / Look</span>
              <select data-ab-blsel="look">
                <option value="auto">Auto (Raw/AgX)</option>
                <option value="agx_punchy">AgX · Punchy</option>
                <option value="agx_high">AgX · High Contrast</option>
                <option value="agx_low">AgX · Low Contrast</option>
                <option value="pbr_neutral">Khronos PBR Neutral</option>
                <option value="filmic">Filmic</option>
                <option value="false_color">False Color</option>
              </select>
            </label>
            <label class="live-check-inline" data-ab-diff="jitter"><input type="checkbox" data-ab-blchk="jitter" /> Shadow Jitter</label>
          </div>
          <div class="live-sliders compact-2col">
            <label class="live-slider-row" data-ab-diff="sunAngle"><span>Sun Angle (°)</span><input type="range" data-ab-blsld="sunAngle" min="0.5" max="15" step="0.5" value="0.5" /><output data-ab-blout="sunAngle">0.5°</output></label>
            <label class="live-slider-row" data-ab-diff="shadowFilter"><span>Shadow Filter</span><input type="range" data-ab-blsld="shadowFilter" min="0" max="3.0" step="0.1" value="1" /><output data-ab-blout="shadowFilter">1.0</output></label>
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
      col.querySelectorAll("[data-ab-blsel]").forEach((sel) => {
        sel.addEventListener("change", (e) => {
          const k = sel.dataset.abBlsel;
          state.ab[sk].blenderOpts[k] = k === "samples" ? Number(e.target.value) : e.target.value;
          onAbSlotChanged(sk);
        });
      });
      col.querySelector("[data-ab-blchk='jitter']")?.addEventListener("change", (e) => {
        state.ab[sk].blenderOpts.jitter = e.target.checked;
        onAbSlotChanged(sk);
      });
      col.querySelectorAll("[data-ab-blsld]").forEach((inp) => {
        inp.addEventListener("input", (e) => {
          state.ab[sk].blenderOpts[inp.dataset.abBlsld] = Number(e.target.value);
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
    $("#ab-engine-tabs")?.querySelectorAll("button[data-ab-engine]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const eng = btn.dataset.abEngine;
        if (eng === "godot" && !state.godotLiveAvailable) return;
        if (eng === "blender" && !state.blenderLiveAvailable) return;
        if (eng === state.abEngine) return;
        state.abEngine = eng;
        state.abRenderToken++;
        state.abBlobUrlA = null;
        state.abBlobUrlB = null;
        state.abQuadBlobUrlsA = {};
        state.abQuadBlobUrlsB = {};
        state.abLastMsA = null;
        state.abLastMsB = null;
        refreshAll();
      });
    });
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
      slot().guideOpts.invLut = e.target.checked;
      if (e.target.checked && (slot().guideOpts.tonemap === "auto" || slot().guideOpts.tonemap === "linear")) {
        slot().guideOpts.tonemap = "aces";
      }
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
      slot().guideOpts.invLut = true;
      if (slot().guideOpts.tonemap === "auto" || slot().guideOpts.tonemap === "linear") slot().guideOpts.tonemap = "aces";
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
        setSw("cg-inv-lut", g.invLut || g.tonemap !== "auto", g.invLut ? "ON" : "OFF");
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
    for (const k of ["samples", "look", "jitter", "sunAngle", "shadowFilter"]) {
      if (a.blenderOpts[k] !== b.blenderOpts[k]) diffs.add(k);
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
    $("#ab-engine-tabs")?.querySelectorAll("button[data-ab-engine]").forEach((b) => {
      const eng = b.dataset.abEngine;
      b.disabled = eng === "godot" ? !state.godotLiveAvailable : !state.blenderLiveAvailable;
      b.classList.toggle("active", eng === state.abEngine);
    });
    $("#ab-guide-pillar-tabs")?.querySelectorAll("button[data-pillar]").forEach((b) => {
      b.classList.toggle("active", b.dataset.pillar === state.guidePillar);
    });

    for (const sk of ["a", "b"]) {
      const slot = state.ab[sk];
      const o = slot.liveOpts;
      const bo = slot.blenderOpts;
      const ms = sk === "a" ? state.abLastMsA : state.abLastMsB;
      const metaTxt = `${state.abEngine === "blender" ? "BL" : "GD"}${ms != null ? ` · ${ms}ms` : ""}`;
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
        eCol.querySelectorAll("[data-ab-blsel]").forEach((sel) => {
          sel.value = String(bo[sel.dataset.abBlsel]);
        });
        const jit = eCol.querySelector("[data-ab-blchk='jitter']");
        if (jit) jit.checked = Boolean(bo.jitter);
        const sa = eCol.querySelector("[data-ab-blsld='sunAngle']");
        const saOut = eCol.querySelector("[data-ab-blout='sunAngle']");
        if (sa) sa.value = String(bo.sunAngle);
        if (saOut) saOut.textContent = `${Number(bo.sunAngle).toFixed(1)}°`;
        const sf = eCol.querySelector("[data-ab-blsld='shadowFilter']");
        const sfOut = eCol.querySelector("[data-ab-blout='shadowFilter']");
        if (sf) sf.value = String(bo.shadowFilter);
        if (sfOut) sfOut.textContent = Number(bo.shadowFilter).toFixed(1);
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

    if (state.liveMode) {
      await Promise.all([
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
    const [mRes, msRes] = await Promise.all([fetch(metricsUrl), fetch("data/marmoset-slots.json")]);
    state.metrics = await mRes.json();
    state.marmoset = await msRes.json();

    $("#analysis-notes").innerHTML = (state.metrics.analysisNotes || []).map((t) => `<li>${esc(t)}</li>`).join("");
    $("#upstream-fixes").innerHTML = (state.metrics.upstreamFixes || []).map((t) => `<li>${esc(t)}</li>`).join("");
    wireControls();
    wireLiveControls();
    buildAbUi();
    applySidebarState(state.sidebarCollapsed);
    applyViewportHeight(state.vpHeight);
    syncLowerTabs();
    refreshAll();
  }

  init().catch((err) => {
    $("#stage-body").innerHTML = `<div class="marmoset-placeholder"><strong>데이터 로드 오류</strong><span>${esc(err.message)}</span></div>`;
  });
})();
