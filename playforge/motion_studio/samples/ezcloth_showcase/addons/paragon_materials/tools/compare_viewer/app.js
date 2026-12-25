const state = {
  metrics: null,
  pipeline: 'raw',      // 'raw' | 'aces'
  pair: 'ue_after',     // 'ue_after' | 'ue_before' | 'before_after'
  mode: 'lit',          // 'albedo' | 'lighting' | 'detail' | 'lit'
  keyOn: true,
  skyOn: true,
  cmp: 'all',           // 'swipe' | 'side' | 'blink' | 'diff' | 'quad' | 'all'
  allAngle: 'front34',  // 'front34' | 'closeup' | 'all'
  shotId: 'countess_shogun_closeup',
  split: 0.5,
  zoom: 1,
  panX: 0,
  panY: 0,
  blinkAuto: false,
  blinkShowRight: false,
  blinkHold: false,
  diffGain: 3,
  diffStyle: 'abs',     // 'abs' | 'heat'
};

let blinkTimer = null;
const imgCache = new Map();
const offCanvasLeft = document.createElement('canvas');
const offCanvasRight = document.createElement('canvas');
const offCtxLeft = offCanvasLeft.getContext('2d', { willReadFrequently: true });
const offCtxRight = offCanvasRight.getContext('2d', { willReadFrequently: true });
let loadedPairKey = '';
let loadedLeftData = null;
let loadedRightData = null;
let loadedW = 0;
let loadedH = 0;

const $ = (id) => document.getElementById(id);

const els = {
  headerPills: $('header-pills'),
  pipelineSeg: $('pipeline-seg'),
  pairSeg: $('pair-seg'),
  modeSeg: $('mode-seg'),
  keyLightToggle: $('key-light-toggle'),
  skyLightToggle: $('sky-light-toggle'),
  cmpSeg: $('cmp-seg'),
  allAngleCtrl: $('all-angle-ctrl'),
  allAngleSeg: $('all-angle-seg'),
  shotSelect: $('shot-select'),
  prevShot: $('prev-shot'),
  nextShot: $('next-shot'),
  blinkCtrl: $('blink-ctrl'),
  blinkToggle: $('blink-toggle'),
  diffCtrl: $('diff-ctrl'),
  diffGainSeg: $('diff-gain-seg'),
  diffStyleSeg: $('diff-style-seg'),
  zoomReadout: $('zoom-readout'),
  zoomReset: $('zoom-reset'),
  stageStatus: $('stage-status'),
  singleStage: $('single-stage'),
  singlePan: $('single-pan'),
  imgLeft: $('img-left'),
  imgRight: $('img-right'),
  clipLayer: $('clip-layer'),
  diffCanvas: $('diff-canvas'),
  splitHandle: $('split-handle'),
  tagLeft: $('tag-left'),
  tagRight: $('tag-right'),
  sideStage: $('side-stage'),
  paneLeft: $('pane-left'),
  paneRight: $('pane-right'),
  sidePanLeft: $('side-pan-left'),
  sidePanRight: $('side-pan-right'),
  sideImgLeft: $('side-img-left'),
  sideImgRight: $('side-img-right'),
  sideTagLeft: $('side-tag-left'),
  sideTagRight: $('side-tag-right'),
  quadStage: $('quad-stage'),
  allStage: $('all-stage'),
  inspCoord: $('insp-coord'),
  inspLeft: $('insp-left'),
  inspRight: $('insp-right'),
  swLeft: $('sw-left'),
  swRight: $('sw-right'),
  inspDelta: $('insp-delta'),
  thumbStrip: $('thumb-strip'),
  charTableTitle: $('char-table-title'),
  charBody: $('char-table').querySelector('tbody'),
  summaryBody: $('summary-table').querySelector('tbody'),
  shotTableTitle: $('shot-table-title'),
  shotBody: $('shot-table').querySelector('tbody'),
};

function modeSub(modeId) {
  return modeId === 'lit' ? '' : `/${modeId}`;
}

function canUseLightToggles() {
  return state.pipeline === 'raw' && state.pair === 'ue_after' && (state.mode !== 'albedo' || state.cmp === 'quad');
}

function getLightCombo(modeId = state.mode) {
  if (!(state.pipeline === 'raw' && state.pair === 'ue_after' && modeId !== 'albedo')) return 'k1_s1';
  return `k${state.keyOn ? 1 : 0}_s${state.skyOn ? 1 : 0}`;
}

function getActiveDsKey() {
  if (state.pair === 'ue_before') return 'raw_before';
  if (state.pipeline === 'aces') return 'aces_after';
  const combo = getLightCombo();
  return combo === 'k1_s1' ? 'raw_after' : `raw_after_${combo}`;
}

function getLightBadgeText(combo) {
  if (combo === 'k1_s1') return '';
  const k = combo[1] === '1' ? 'ON' : 'OFF';
  const s = combo[4] === '1' ? 'ON' : 'OFF';
  return ` · Key ${k} · Sky ${s}`;
}

function getUrls(pipeline, pair, modeId, shotId) {
  const combo = (pipeline === 'raw' && pair === 'ue_after' && modeId !== 'albedo')
    ? `k${state.keyOn ? 1 : 0}_s${state.skyOn ? 1 : 0}`
    : 'k1_s1';
  const sub = combo === 'k1_s1' ? modeSub(modeId) : `/${combo}/${modeId}`;
  const ueRoot = pipeline === 'raw' ? 'ue5_engine_ref_raw' : 'ue5_engine_ref';
  const gdAfterRoot = pipeline === 'raw' ? 'godot_ue5match_raw_after' : 'godot_ue5match_aces_after';
  const gdBeforeRoot = 'godot_ue5match_raw_before';
  const lBadge = getLightBadgeText(combo);

  if (pair === 'ue_after') {
    return {
      left: `/captures/${ueRoot}${sub}/ue5_${shotId}.png`,
      right: `/captures/${gdAfterRoot}${sub}/godot_${shotId}.png`,
      leftLabel: `UE 5.6.1 (${pipeline === 'raw' ? 'Raw' : 'ACES'}${lBadge})`,
      rightLabel: `Godot 4.7.2 After (${pipeline === 'raw' ? 'Raw' : 'ACES'}${lBadge})`,
      dsKey: combo === 'k1_s1' ? `${pipeline}_after` : `raw_after_${combo}`,
    };
  }
  if (pair === 'ue_before') {
    return {
      left: `/captures/ue5_engine_ref_raw${modeSub(modeId)}/ue5_${shotId}.png`,
      right: `/captures/${gdBeforeRoot}${modeSub(modeId)}/godot_${shotId}.png`,
      leftLabel: 'UE 5.6.1 (Raw)',
      rightLabel: 'Godot 4.7.2 Before (Raw)',
      dsKey: 'raw_before',
    };
  }
  return {
    left: `/captures/${gdBeforeRoot}${modeSub(modeId)}/godot_${shotId}.png`,
    right: `/captures/godot_ue5match_raw_after${modeSub(modeId)}/godot_${shotId}.png`,
    leftLabel: 'Godot Before (Raw)',
    rightLabel: 'Godot After (Raw)',
    dsKey: 'raw_after',
  };
}

function loadImage(url) {
  if (imgCache.has(url)) {
    return imgCache.get(url);
  }
  const p = new Promise((resolve, reject) => {
    const im = new Image();
    im.crossOrigin = 'anonymous';
    im.onload = () => resolve(im);
    im.onerror = () => reject(new Error(`Failed to load ${url}`));
    im.src = url;
  });
  imgCache.set(url, p);
  p.catch(() => imgCache.delete(url));
  return p;
}

function setActiveSeg(container, attr, value) {
  for (const btn of container.querySelectorAll('button')) {
    btn.classList.toggle('active', btn.dataset[attr] === String(value));
  }
}

function formatDelta(after, before, digits = 3, unit = '') {
  if (before === undefined || before === null || Number.isNaN(before)) return '';
  const d = after - before;
  if (Math.abs(d) < 0.0005) return '';
  // For IoU higher is better; for all error metrics lower is better
  const cls = d < 0 ? 'delta-good' : 'delta-bad';
  const sign = d > 0 ? '+' : '';
  return `<span class="${cls}">${sign}${d.toFixed(digits)}${unit}</span>`;
}

function formatIoUDelta(after, before) {
  if (before === undefined || before === null) return '';
  const d = after - before;
  if (Math.abs(d) < 0.0005) return '';
  const cls = d > 0 ? 'delta-good' : 'delta-bad';
  const sign = d > 0 ? '+' : '';
  return `<span class="${cls}">${sign}${d.toFixed(3)}</span>`;
}

function renderHeaderPills() {
  if (!state.metrics) return;
  const dsKey = getActiveDsKey();
  const mData = state.metrics.datasets[dsKey]?.modes[state.mode];
  const showDelta = state.pipeline === 'raw' && state.pair !== 'ue_before' && getLightCombo() === 'k1_s1';

  if (state.cmp === 'all') {
    const sm = mData?.summary;
    const sa = mData?.summaryAll;
    const bSm = showDelta ? state.metrics.datasets.raw_before?.modes[state.mode]?.summary : null;
    if (!sm) {
      els.headerPills.innerHTML = '<span class="pill">지표 없음</span>';
      return;
    }
    const pills = [
      `<span class="pill">4캐릭터(n=${sm.n}) IoU <strong>${sm.iou.toFixed(3)}</strong>${bSm ? formatIoUDelta(sm.iou, bSm.iou) : ''}</span>`,
      `<span class="pill">fgMAE <strong>${sm.fgMAE.toFixed(3)}</strong>${bSm ? formatDelta(sm.fgMAE, bSm.fgMAE) : ''}</span>`,
      `<span class="pill">dRGB <strong>${sm.dRGB.toFixed(3)}</strong>${bSm ? formatDelta(sm.dRGB, bSm.dRGB) : ''}</span>`,
      `<span class="pill">HueAng <strong>${sm.ang.toFixed(1)}°</strong>${bSm ? formatDelta(sm.ang, bSm.ang, 1, '°') : ''}</span>`,
    ];
    if (sa) {
      pills.push(`<span class="pill">5캐릭터 전체(n=${sa.n}) IoU <strong>${sa.iou.toFixed(3)}</strong> · fgMAE <strong>${sa.fgMAE.toFixed(3)}</strong></span>`);
    }
    if (state.mode === 'lighting' || state.mode === 'detail') {
      const gRow = mData?.byChar?.gideon_default;
      if (gRow) {
        pills.push(`<span class="pill">Gideon 라이팅 IoU <strong>${gRow.iou.toFixed(3)}</strong> · fgMAE <strong>${gRow.fgMAE.toFixed(3)}</strong></span>`);
      }
    }
    els.headerPills.innerHTML = pills.join('');
    return;
  }

  const row = mData?.shots[state.shotId];
  if (!row) {
    els.headerPills.innerHTML = '<span class="pill">지표 없음</span>';
    return;
  }
  const bRow = showDelta ? state.metrics.datasets.raw_before?.modes[state.mode]?.shots[state.shotId] : null;
  els.headerPills.innerHTML = [
    `<span class="pill">IoU <strong>${row.iou.toFixed(3)}</strong>${bRow ? formatIoUDelta(row.iou, bRow.iou) : ''}</span>`,
    `<span class="pill">fgMAE <strong>${row.fgMAE.toFixed(3)}</strong>${bRow ? formatDelta(row.fgMAE, bRow.fgMAE) : ''}</span>`,
    `<span class="pill">allMAE <strong>${row.allMAE.toFixed(3)}</strong>${bRow ? formatDelta(row.allMAE, bRow.allMAE) : ''}</span>`,
    `<span class="pill">dRGB <strong>${row.dRGB.toFixed(3)}</strong>${bRow ? formatDelta(row.dRGB, bRow.dRGB) : ''}</span>`,
    `<span class="pill">HueAng <strong>${row.ang.toFixed(1)}°</strong>${bRow ? formatDelta(row.ang, bRow.ang, 1, '°') : ''}</span>`,
  ].join('');
}

function updateSplitVisual() {
  const pct = Math.max(0, Math.min(100, state.split * 100));
  els.splitHandle.style.left = `${pct}%`;
  els.splitHandle.setAttribute('aria-valuenow', String(Math.round(pct)));
  if (state.cmp === 'swipe') {
    els.clipLayer.style.clipPath = `inset(0 0 0 ${pct}%)`;
  }
  for (const cell of els.quadStage.querySelectorAll('.quad-cell')) {
    const cl = cell.querySelector('.clip-layer');
    const sl = cell.querySelector('.split-line');
    if (cl) cl.style.clipPath = `inset(0 0 0 ${pct}%)`;
    if (sl) sl.style.left = `${pct}%`;
  }
  for (const cell of els.allStage.querySelectorAll('.all-cell')) {
    const cl = cell.querySelector('.clip-layer');
    const sl = cell.querySelector('.split-line');
    if (cl) cl.style.clipPath = `inset(0 0 0 ${pct}%)`;
    if (sl) sl.style.left = `${pct}%`;
  }
}

function updateBlinkVisual() {
  const showRight = state.blinkHold ? !state.blinkShowRight : state.blinkShowRight;
  els.clipLayer.style.opacity = state.cmp === 'blink' ? (showRight ? '1' : '0') : '1';
  els.tagLeft.style.opacity = state.cmp === 'blink' ? (showRight ? '0.35' : '1') : '1';
  els.tagRight.style.opacity = state.cmp === 'blink' ? (showRight ? '1' : '0.35') : '1';
}

function clampPan() {
  const rect = els.singleStage.getBoundingClientRect();
  const maxX = Math.max(0, (rect.width * (state.zoom - 1)) / 2);
  const maxY = Math.max(0, (rect.height * (state.zoom - 1)) / 2);
  state.panX = Math.max(-maxX, Math.min(maxX, state.panX));
  state.panY = Math.max(-maxY, Math.min(maxY, state.panY));
}

function updateTransform() {
  clampPan();
  const t = `translate(${state.panX.toFixed(1)}px, ${state.panY.toFixed(1)}px) scale(${state.zoom.toFixed(3)})`;
  els.singlePan.style.transform = t;
  els.sidePanLeft.style.transform = t;
  els.sidePanRight.style.transform = t;
  els.zoomReadout.textContent = `${state.zoom.toFixed(1)}×`;
}

function heatColor(v) {
  // 0..1 -> black -> blue -> cyan -> green -> yellow -> red
  const t = Math.max(0, Math.min(1, v));
  if (t < 0.2) {
    const k = t / 0.2;
    return [0, Math.round(k * 60), Math.round(k * 200)];
  }
  if (t < 0.4) {
    const k = (t - 0.2) / 0.2;
    return [0, Math.round(60 + k * 195), Math.round(200 + k * 55)];
  }
  if (t < 0.65) {
    const k = (t - 0.4) / 0.25;
    return [Math.round(k * 255), 255, Math.round(255 * (1 - k))];
  }
  const k = (t - 0.65) / 0.35;
  return [255, Math.round(255 * (1 - k)), 0];
}

function drawDiffCanvas() {
  if (!loadedLeftData || !loadedRightData || !loadedW || !loadedH) return;
  const c = els.diffCanvas;
  c.width = loadedW;
  c.height = loadedH;
  const ctx = c.getContext('2d');
  const out = ctx.createImageData(loadedW, loadedH);
  const a = loadedLeftData.data;
  const b = loadedRightData.data;
  const d = out.data;
  const gain = state.diffGain;
  const isHeat = state.diffStyle === 'heat';

  for (let i = 0; i < d.length; i += 4) {
    const dr = Math.abs(a[i] - b[i]);
    const dg = Math.abs(a[i + 1] - b[i + 1]);
    const db = Math.abs(a[i + 2] - b[i + 2]);
    if (isHeat) {
      const m = ((dr + dg + db) / 3) * gain / 255;
      const [r, g, bl] = heatColor(m);
      d[i] = r;
      d[i + 1] = g;
      d[i + 2] = bl;
    } else {
      d[i] = Math.min(255, Math.round(dr * gain));
      d[i + 1] = Math.min(255, Math.round(dg * gain));
      d[i + 2] = Math.min(255, Math.round(db * gain));
    }
    d[i + 3] = 255;
  }
  ctx.putImageData(out, 0, 0);
}

async function preparePixelBuffers(urls) {
  const key = `${urls.left}|${urls.right}`;
  if (loadedPairKey === key && loadedLeftData && loadedRightData) {
    if (state.cmp === 'diff') drawDiffCanvas();
    return;
  }
  els.stageStatus.hidden = true;
  try {
    const [imL, imR] = await Promise.all([loadImage(urls.left), loadImage(urls.right)]);
    const w = imL.naturalWidth;
    const h = imL.naturalHeight;
    offCanvasLeft.width = w;
    offCanvasLeft.height = h;
    offCanvasRight.width = w;
    offCanvasRight.height = h;
    offCtxLeft.drawImage(imL, 0, 0, w, h);
    offCtxRight.drawImage(imR, 0, 0, w, h);
    loadedLeftData = offCtxLeft.getImageData(0, 0, w, h);
    loadedRightData = offCtxRight.getImageData(0, 0, w, h);
    loadedW = w;
    loadedH = h;
    loadedPairKey = key;
    if (state.cmp === 'diff') drawDiffCanvas();
  } catch (err) {
    loadedPairKey = '';
    loadedLeftData = null;
    loadedRightData = null;
    els.stageStatus.textContent = `이미지를 불러올 수 없습니다: ${err.message}`;
    els.stageStatus.hidden = false;
  }
}

function renderQuadStage() {
  if (!state.metrics) return;
  const modes = state.metrics.modes;
  els.quadStage.innerHTML = '';
  for (const m of modes) {
    const urls = getUrls(state.pipeline, state.pair, m.id, state.shotId);
    const cell = document.createElement('div');
    cell.className = `quad-cell${m.id === state.mode ? ' active-cell' : ''}`;
    cell.dataset.mode = m.id;
    const dsKey = (state.pipeline === 'raw' && state.pair === 'ue_after' && m.id !== 'albedo' && getLightCombo(m.id) !== 'k1_s1')
      ? `raw_after_${getLightCombo(m.id)}`
      : (state.pair === 'ue_before' ? 'raw_before' : `${state.pipeline}_after`);
    const sm = state.metrics.datasets[dsKey]?.modes[m.id]?.shots[state.shotId];
    cell.innerHTML = `
      <div class="img-box">
        <img src="${urls.left}" alt="${m.label} Left" decoding="async" />
        <div class="clip-layer"><img src="${urls.right}" alt="${m.label} Right" decoding="async" /></div>
      </div>
      <div class="split-line"></div>
      <span class="quad-title">${m.label}</span>
      ${sm ? `<span class="quad-metric">IoU ${sm.iou.toFixed(3)} · fgMAE ${sm.fgMAE.toFixed(3)}</span>` : ''}
    `;
    cell.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 && e.pointerType === 'mouse') return;
      const updateFromPtr = (ev) => {
        const rect = cell.getBoundingClientRect();
        state.split = Math.max(0, Math.min(1, (ev.clientX - rect.left) / Math.max(rect.width, 1)));
        updateSplitVisual();
      };
      updateFromPtr(e);
      const onMove = (ev) => updateFromPtr(ev);
      const onUp = () => {
        window.removeEventListener('pointermove', onMove);
        window.removeEventListener('pointerup', onUp);
      };
      window.addEventListener('pointermove', onMove);
      window.addEventListener('pointerup', onUp);
    });
    cell.addEventListener('dblclick', () => {
      state.mode = m.id;
      state.cmp = 'swipe';
      syncUI();
    });
    els.quadStage.appendChild(cell);
  }
  updateSplitVisual();
}

function renderAllStage() {
  if (!state.metrics) return;
  const dsKey = getActiveDsKey();
  const mShots = state.metrics.datasets[dsKey]?.modes[state.mode]?.shots || {};
  const filtered = state.metrics.shots.filter((s) => {
    if (state.allAngle === 'front34') return s.id.endsWith('_front34');
    if (state.allAngle === 'closeup') return s.id.endsWith('_closeup');
    return true;
  });

  els.allStage.innerHTML = '';
  for (const s of filtered) {
    const urls = getUrls(state.pipeline, state.pair, state.mode, s.id);
    const sm = mShots[s.id];
    const showWarn = !s.hasUeMaterials && (state.mode === 'albedo' || state.mode === 'lit') && state.pair !== 'before_after';
    const cell = document.createElement('div');
    cell.className = `all-cell${s.id === state.shotId ? ' active-cell' : ''}`;
    cell.dataset.shotId = s.id;
    cell.innerHTML = `
      <div class="img-box">
        <img src="${urls.left}" alt="${s.char} ${s.angle} Left" decoding="async" />
        <div class="clip-layer"><img src="${urls.right}" alt="${s.char} ${s.angle} Right" decoding="async" /></div>
      </div>
      <div class="split-line"></div>
      <span class="all-title">${s.char} · ${s.angle}</span>
      ${showWarn ? '<span class="all-warn-badge">UE5 텍스처 미수집 · 2/3 라이팅 비교 권장</span>' : ''}
      ${sm ? `<span class="all-metric">IoU ${sm.iou.toFixed(3)} · fgMAE ${sm.fgMAE.toFixed(3)} · dRGB ${sm.dRGB.toFixed(3)} · ${sm.ang.toFixed(1)}°</span>` : ''}
    `;
    cell.addEventListener('pointerdown', (e) => {
      if (e.button !== 0 && e.pointerType === 'mouse') return;
      const updateFromPtr = (ev) => {
        const rect = cell.getBoundingClientRect();
        state.split = Math.max(0, Math.min(1, (ev.clientX - rect.left) / Math.max(rect.width, 1)));
        updateSplitVisual();
      };
      updateFromPtr(e);
      const onMove = (ev) => updateFromPtr(ev);
      const onUp = () => {
        window.removeEventListener('pointermove', onMove);
        window.removeEventListener('pointerup', onUp);
      };
      window.addEventListener('pointermove', onMove);
      window.addEventListener('pointerup', onUp);
    });
    cell.addEventListener('dblclick', () => {
      state.shotId = s.id;
      state.cmp = 'swipe';
      syncUI();
    });
    els.allStage.appendChild(cell);
  }
  updateSplitVisual();
}

function renderThumbs() {
  if (!state.metrics) return;
  const combo = getLightCombo();
  const sub = combo === 'k1_s1' ? modeSub(state.mode) : `/${combo}/${state.mode}`;
  const root = state.pair === 'ue_after'
    ? (state.pipeline === 'raw' ? 'godot_ue5match_raw_after' : 'godot_ue5match_aces_after')
    : (state.pair === 'ue_before' ? 'godot_ue5match_raw_before' : 'godot_ue5match_raw_after');
  const dsKey = getActiveDsKey();
  const mData = state.metrics.datasets[dsKey]?.modes[state.mode];

  els.thumbStrip.innerHTML = '';
  for (const s of state.metrics.shots) {
    const sm = mData?.shots[s.id];
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = `thumb-btn${s.id === state.shotId ? ' active' : ''}`;
    btn.innerHTML = `
      <img src="/captures/${root}${sub}/godot_${s.id}.png" alt="${s.char} ${s.angle}" loading="lazy" />
      <span class="thumb-meta">
        <span class="t-name">${s.char}</span>
        <span class="t-sub">${s.angle}${sm ? ` · ${sm.fgMAE.toFixed(3)}` : ''}</span>
      </span>
    `;
    btn.addEventListener('click', () => {
      state.shotId = s.id;
      syncUI();
    });
    els.thumbStrip.appendChild(btn);
  }
}

function renderTables() {
  if (!state.metrics) return;
  const dsDefs = [
    { key: 'raw_before', label: 'Raw Before (PP OFF)' },
    { key: 'raw_after', label: 'Raw After (Key ON · Sky ON)' },
    { key: 'raw_after_k1_s0', label: 'Raw After (Key ON · Sky OFF)' },
    { key: 'raw_after_k0_s1', label: 'Raw After (Key OFF · Sky ON)' },
    { key: 'raw_after_k0_s0', label: 'Raw After (Key OFF · Sky OFF)' },
    { key: 'aces_after', label: 'ACES After (PP ON)' },
  ];

  const activeDs = getActiveDsKey();
  const lBadge = getLightBadgeText(getLightCombo());
  const modeLabel = state.metrics.modes.find((m) => m.id === state.mode)?.label || state.mode;
  const pipeLabel = state.pipeline === 'raw' ? 'Raw (PP OFF)' : 'ACES (PP ON)';
  const showBeforeDelta = state.pipeline === 'raw' && state.pair !== 'ue_before' && getLightCombo() === 'k1_s1';

  // 5-character summary table
  els.charTableTitle.textContent = `5캐릭터별 요약 — ${pipeLabel}${lBadge} / ${modeLabel}`;
  const curByChar = state.metrics.datasets[activeDs]?.modes[state.mode]?.byChar || {};
  const befByChar = showBeforeDelta ? (state.metrics.datasets.raw_before?.modes[state.mode]?.byChar || {}) : {};
  const chars = state.metrics.characters || [];
  els.charBody.innerHTML = '';
  for (const ch of chars) {
    const row = curByChar[ch.id];
    if (!row) continue;
    const bRow = befByChar[ch.id];
    const tr = document.createElement('tr');
    const isCur = state.shotId.startsWith(`${ch.id}_`);
    if (isCur) tr.className = 'active-row';
    const noteHtml = ch.hasUeMaterials
      ? '정식 에셋'
      : `<span class="badge-warn">${(state.mode === 'lighting' || state.mode === 'detail') ? '지오메트리·라이팅 1:1' : ch.note}</span>`;
    tr.innerHTML = `
      <td>${ch.label}</td>
      <td>${row.n}</td>
      <td>${row.iou.toFixed(3)}${bRow ? ' ' + formatIoUDelta(row.iou, bRow.iou) : ''}</td>
      <td>${row.fgMAE.toFixed(3)}${bRow ? ' ' + formatDelta(row.fgMAE, bRow.fgMAE) : ''}</td>
      <td>${row.allMAE.toFixed(3)}${bRow ? ' ' + formatDelta(row.allMAE, bRow.allMAE) : ''}</td>
      <td>${row.dRGB.toFixed(3)}${bRow ? ' ' + formatDelta(row.dRGB, bRow.dRGB) : ''}</td>
      <td>${row.dL.toFixed(3)}</td>
      <td>${row.dS.toFixed(3)}</td>
      <td>${row.ang.toFixed(1)}°${bRow ? ' ' + formatDelta(row.ang, bRow.ang, 1, '°') : ''}</td>
      <td>${noteHtml}</td>
    `;
    tr.addEventListener('click', () => {
      state.shotId = ch.defaultFront || state.shotId;
      state.cmp = 'swipe';
      syncUI();
      window.scrollTo({ top: 0, behavior: 'smooth' });
    });
    els.charBody.appendChild(tr);
  }

  els.summaryBody.innerHTML = '';
  for (const dd of dsDefs) {
    const ds = state.metrics.datasets[dd.key];
    if (!ds) continue;
    for (const m of state.metrics.modes) {
      const mObj = ds.modes[m.id];
      const sm = mObj?.summary;
      const sa = mObj?.summaryAll;
      if (!sm) continue;
      const tr = document.createElement('tr');
      const isActive = dd.key === activeDs && state.mode === m.id;
      if (isActive) tr.className = 'active-row';
      const bSm = dd.key === 'raw_after' ? state.metrics.datasets.raw_before?.modes[m.id]?.summary : null;
      const allHint = sa ? ` <span class="hint">(n=12: ${sa.iou.toFixed(3)} / ${sa.fgMAE.toFixed(3)})</span>` : '';
      tr.innerHTML = `
        <td>${dd.label}</td>
        <td>${m.label}${allHint}</td>
        <td>${sm.iou.toFixed(3)}${bSm ? ' ' + formatIoUDelta(sm.iou, bSm.iou) : ''}</td>
        <td>${sm.fgMAE.toFixed(3)}${bSm ? ' ' + formatDelta(sm.fgMAE, bSm.fgMAE) : ''}</td>
        <td>${sm.allMAE.toFixed(3)}${bSm ? ' ' + formatDelta(sm.allMAE, bSm.allMAE) : ''}</td>
        <td>${sm.dRGB.toFixed(3)}${bSm ? ' ' + formatDelta(sm.dRGB, bSm.dRGB) : ''}</td>
        <td>${sm.dL.toFixed(3)}</td>
        <td>${sm.dS.toFixed(3)}</td>
        <td>${sm.ang.toFixed(1)}°${bSm ? ' ' + formatDelta(sm.ang, bSm.ang, 1, '°') : ''}</td>
      `;
      tr.addEventListener('click', () => {
        state.pipeline = ds.pipeline;
        state.pair = dd.key === 'raw_before' ? 'ue_before' : 'ue_after';
        const lkey = ds.light || 'k1_s1';
        state.keyOn = lkey[1] === '1';
        state.skyOn = lkey[4] === '1';
        state.mode = m.id;
        syncUI();
      });
      els.summaryBody.appendChild(tr);
    }
  }

  const dsKey = activeDs;
  els.shotTableTitle.textContent = `현재 모드 ${state.metrics.shots.length}샷 상세 — ${pipeLabel}${lBadge} / ${modeLabel}`;
  const mShots = state.metrics.datasets[dsKey]?.modes[state.mode]?.shots || {};
  const bShots = showBeforeDelta
    ? (state.metrics.datasets.raw_before?.modes[state.mode]?.shots || {})
    : {};

  els.shotBody.innerHTML = '';
  for (const s of state.metrics.shots) {
    const row = mShots[s.id];
    if (!row) continue;
    const bRow = bShots[s.id];
    const tr = document.createElement('tr');
    if (s.id === state.shotId) tr.className = 'active-row';
    const warnTag = (!s.hasUeMaterials && (state.mode === 'albedo' || state.mode === 'lit') && state.pair !== 'before_after')
      ? ' <span class="badge-warn">UE5 텍스처 미수집</span>'
      : '';
    tr.innerHTML = `
      <td>${s.char} · ${s.angle}${warnTag}</td>
      <td>${row.iou.toFixed(3)}${bRow ? ' ' + formatIoUDelta(row.iou, bRow.iou) : ''}</td>
      <td>${row.fgMAE.toFixed(3)}${bRow ? ' ' + formatDelta(row.fgMAE, bRow.fgMAE) : ''}</td>
      <td>${row.allMAE.toFixed(3)}${bRow ? ' ' + formatDelta(row.allMAE, bRow.allMAE) : ''}</td>
      <td>${row.dRGB.toFixed(3)}${bRow ? ' ' + formatDelta(row.dRGB, bRow.dRGB) : ''}</td>
      <td>${row.dL.toFixed(3)}</td>
      <td>${row.dS.toFixed(3)}</td>
      <td>${row.ang.toFixed(1)}°${bRow ? ' ' + formatDelta(row.ang, bRow.ang, 1, '°') : ''}</td>
    `;
    tr.addEventListener('click', () => {
      state.shotId = s.id;
      syncUI();
      window.scrollTo({ top: 0, behavior: 'smooth' });
    });
    els.shotBody.appendChild(tr);
  }
}

function syncBlinkTimer() {
  if (blinkTimer) {
    clearInterval(blinkTimer);
    blinkTimer = null;
  }
  if (state.cmp === 'blink' && state.blinkAuto) {
    blinkTimer = setInterval(() => {
      state.blinkShowRight = !state.blinkShowRight;
      updateBlinkVisual();
    }, 600);
  }
  els.blinkToggle.classList.toggle('on', state.blinkAuto);
  els.blinkToggle.textContent = state.blinkAuto ? '자동 깜빡이 ON' : '자동 깜빡이 OFF';
}

function syncUI() {
  if (!state.metrics) return;
  if (state.pipeline === 'aces' && state.pair !== 'ue_after') {
    state.pair = 'ue_after';
  }
  for (const btn of els.pairSeg.querySelectorAll('button')) {
    const rawOnly = btn.dataset.pair !== 'ue_after';
    btn.disabled = rawOnly && state.pipeline === 'aces';
  }

  setActiveSeg(els.pipelineSeg, 'pipeline', state.pipeline);
  setActiveSeg(els.pairSeg, 'pair', state.pair);
  setActiveSeg(els.modeSeg, 'mode', state.mode);
  setActiveSeg(els.cmpSeg, 'cmp', state.cmp);
  setActiveSeg(els.allAngleSeg, 'angle', state.allAngle);
  const ltEnabled = canUseLightToggles();
  els.keyLightToggle.disabled = !ltEnabled;
  els.skyLightToggle.disabled = !ltEnabled;
  const effKey = ltEnabled ? state.keyOn : true;
  const effSky = ltEnabled ? state.skyOn : true;
  els.keyLightToggle.classList.toggle('on', effKey);
  els.keyLightToggle.setAttribute('aria-pressed', String(effKey));
  els.keyLightToggle.textContent = `K KeyLight ${effKey ? 'ON' : 'OFF'}`;
  els.skyLightToggle.classList.toggle('on', effSky);
  els.skyLightToggle.setAttribute('aria-pressed', String(effSky));
  els.skyLightToggle.textContent = `S SkyLight ${effSky ? 'ON' : 'OFF'}`;
  setActiveSeg(els.diffGainSeg, 'gain', state.diffGain);
  setActiveSeg(els.diffStyleSeg, 'dstyle', state.diffStyle);
  els.shotSelect.value = state.shotId;

  els.allAngleCtrl.hidden = state.cmp !== 'all';
  els.blinkCtrl.hidden = state.cmp !== 'blink';
  els.diffCtrl.hidden = state.cmp !== 'diff';
  els.diffCanvas.hidden = state.cmp !== 'diff';
  els.singleStage.dataset.cmp = state.cmp;

  els.singleStage.hidden = state.cmp === 'side' || state.cmp === 'quad' || state.cmp === 'all';
  els.sideStage.hidden = state.cmp !== 'side';
  els.quadStage.hidden = state.cmp !== 'quad';
  els.allStage.hidden = state.cmp !== 'all';

  const urls = getUrls(state.pipeline, state.pair, state.mode, state.shotId);
  els.tagLeft.textContent = urls.leftLabel;
  els.tagRight.textContent = urls.rightLabel;
  els.sideTagLeft.textContent = urls.leftLabel;
  els.sideTagRight.textContent = urls.rightLabel;

  if (state.cmp !== 'all' && state.cmp !== 'quad') {
    if (els.imgLeft.getAttribute('src') !== urls.left) els.imgLeft.src = urls.left;
    if (els.imgRight.getAttribute('src') !== urls.right) els.imgRight.src = urls.right;
    if (els.sideImgLeft.getAttribute('src') !== urls.left) els.sideImgLeft.src = urls.left;
    if (els.sideImgRight.getAttribute('src') !== urls.right) els.sideImgRight.src = urls.right;
  }

  if (state.cmp === 'quad') {
    renderQuadStage();
  } else if (state.cmp === 'all') {
    renderAllStage();
  }
  updateSplitVisual();
  updateBlinkVisual();
  updateTransform();
  syncBlinkTimer();
  renderHeaderPills();
  renderThumbs();
  renderTables();
  if (state.cmp !== 'all' && state.cmp !== 'quad') {
    preparePixelBuffers(urls);
  }
}

function inspectPointer(containerEl, clientX, clientY) {
  if (!loadedLeftData || !loadedRightData || !loadedW || !loadedH) return;
  const rect = containerEl.getBoundingClientRect();
  // Map screen point back through pan/zoom transform on center
  const cx = rect.left + rect.width / 2;
  const cy = rect.top + rect.height / 2;
  const localX = (clientX - cx - state.panX) / state.zoom + rect.width / 2;
  const localY = (clientY - cy - state.panY) / state.zoom + rect.height / 2;

  // Compute object-fit: contain box inside rect
  const imgRatio = loadedW / loadedH;
  const boxRatio = rect.width / Math.max(rect.height, 1);
  let drawW, drawH, offX, offY;
  if (boxRatio > imgRatio) {
    drawH = rect.height;
    drawW = drawH * imgRatio;
    offX = (rect.width - drawW) / 2;
    offY = 0;
  } else {
    drawW = rect.width;
    drawH = drawW / imgRatio;
    offX = 0;
    offY = (rect.height - drawH) / 2;
  }
  const ix = Math.floor(((localX - offX) / drawW) * loadedW);
  const iy = Math.floor(((localY - offY) / drawH) * loadedH);
  if (ix < 0 || iy < 0 || ix >= loadedW || iy >= loadedH) return;

  const idx = (iy * loadedW + ix) * 4;
  const lr = loadedLeftData.data[idx], lg = loadedLeftData.data[idx + 1], lb = loadedLeftData.data[idx + 2];
  const rr = loadedRightData.data[idx], rg = loadedRightData.data[idx + 1], rb = loadedRightData.data[idx + 2];
  const lL = (0.2126 * lr + 0.7152 * lg + 0.0722 * lb) / 255;
  const rL = (0.2126 * rr + 0.7152 * rg + 0.0722 * rb) / 255;
  const dr = (rr - lr) / 255, dg = (rg - lg) / 255, db = (rb - lb) / 255;
  const mae = (Math.abs(dr) + Math.abs(dg) + Math.abs(db)) / 3;
  const sgn = (v) => `${v >= 0 ? '+' : ''}${v.toFixed(3)}`;

  els.inspCoord.textContent = `XY (${ix}, ${iy})`;
  els.swLeft.style.background = `rgb(${lr},${lg},${lb})`;
  els.swRight.style.background = `rgb(${rr},${rg},${rb})`;
  els.inspLeft.lastChild.textContent = `L: (${(lr / 255).toFixed(3)}, ${(lg / 255).toFixed(3)}, ${(lb / 255).toFixed(3)}) [${lr},${lg},${lb}] L=${lL.toFixed(3)}`;
  els.inspRight.lastChild.textContent = `R: (${(rr / 255).toFixed(3)}, ${(rg / 255).toFixed(3)}, ${(rb / 255).toFixed(3)}) [${rr},${rg},${rb}] L=${rL.toFixed(3)}`;
  els.inspDelta.textContent = `ΔRGB (${sgn(dr)}, ${sgn(dg)}, ${sgn(db)}) | MAE ${mae.toFixed(3)}`;
}

function attachPanZoom(el) {
  el.addEventListener('wheel', (e) => {
    e.preventDefault();
    const factor = e.deltaY < 0 ? 1.18 : 1 / 1.18;
    const prev = state.zoom;
    state.zoom = Math.max(1, Math.min(8, state.zoom * factor));
    if (state.zoom <= 1.001) {
      state.zoom = 1;
      state.panX = 0;
      state.panY = 0;
    } else {
      const rect = el.getBoundingClientRect();
      const ox = e.clientX - (rect.left + rect.width / 2);
      const oy = e.clientY - (rect.top + rect.height / 2);
      const ratio = state.zoom / prev;
      state.panX = state.panX * ratio + ox * (1 - ratio);
      state.panY = state.panY * ratio + oy * (1 - ratio);
    }
    updateTransform();
  }, { passive: false });

  el.addEventListener('pointerdown', (e) => {
    if (e.target.closest('.split-handle')) return;
    if (e.button !== 0 && e.pointerType === 'mouse') return;
    inspectPointer(el, e.clientX, e.clientY);
    if (state.zoom <= 1.001 && state.cmp === 'swipe' && e.pointerType === 'touch') {
      // On mobile at 1x zoom, dragging anywhere in swipe mode smoothly moves the curtain
      const rect = el.getBoundingClientRect();
      state.split = Math.max(0, Math.min(1, (e.clientX - rect.left) / Math.max(rect.width, 1)));
      updateSplitVisual();
      const onMove = (ev) => {
        const r = el.getBoundingClientRect();
        state.split = Math.max(0, Math.min(1, (ev.clientX - r.left) / Math.max(r.width, 1)));
        updateSplitVisual();
        inspectPointer(el, ev.clientX, ev.clientY);
      };
      const onUp = () => {
        window.removeEventListener('pointermove', onMove);
        window.removeEventListener('pointerup', onUp);
      };
      window.addEventListener('pointermove', onMove);
      window.addEventListener('pointerup', onUp);
      return;
    }
    const startX = e.clientX;
    const startY = e.clientY;
    const origPanX = state.panX;
    const origPanY = state.panY;
    const onMove = (ev) => {
      if (state.zoom > 1) {
        state.panX = origPanX + (ev.clientX - startX);
        state.panY = origPanY + (ev.clientY - startY);
        updateTransform();
      }
      inspectPointer(el, ev.clientX, ev.clientY);
    };
    const onUp = () => {
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', onUp);
    };
    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
  });

  el.addEventListener('pointermove', (e) => {
    if (e.pointerType === 'mouse') {
      inspectPointer(el, e.clientX, e.clientY);
    }
  });
}

function stepShot(dir) {
  if (!state.metrics) return;
  const arr = state.metrics.shots;
  const idx = arr.findIndex((s) => s.id === state.shotId);
  const next = (idx + dir + arr.length) % arr.length;
  state.shotId = arr[next].id;
  syncUI();
}

function wireEvents() {
  els.pipelineSeg.addEventListener('click', (e) => {
    const btn = e.target.closest('button[data-pipeline]');
    if (!btn) return;
    state.pipeline = btn.dataset.pipeline;
    syncUI();
  });
  els.pairSeg.addEventListener('click', (e) => {
    const btn = e.target.closest('button[data-pair]');
    if (!btn || btn.disabled) return;
    state.pair = btn.dataset.pair;
    syncUI();
  });
  els.modeSeg.addEventListener('click', (e) => {
    const btn = e.target.closest('button[data-mode]');
    if (!btn) return;
    state.mode = btn.dataset.mode;
    syncUI();
  });
  els.keyLightToggle.addEventListener('click', () => {
    if (!canUseLightToggles()) return;
    state.keyOn = !state.keyOn;
    syncUI();
  });
  els.skyLightToggle.addEventListener('click', () => {
    if (!canUseLightToggles()) return;
    state.skyOn = !state.skyOn;
    syncUI();
  });
  els.cmpSeg.addEventListener('click', (e) => {
    const btn = e.target.closest('button[data-cmp]');
    if (!btn) return;
    state.cmp = btn.dataset.cmp;
    syncUI();
  });
  els.allAngleSeg.addEventListener('click', (e) => {
    const btn = e.target.closest('button[data-angle]');
    if (!btn) return;
    state.allAngle = btn.dataset.angle;
    syncUI();
  });
  els.diffGainSeg.addEventListener('click', (e) => {
    const btn = e.target.closest('button[data-gain]');
    if (!btn) return;
    state.diffGain = Number(btn.dataset.gain);
    setActiveSeg(els.diffGainSeg, 'gain', state.diffGain);
    drawDiffCanvas();
  });
  els.diffStyleSeg.addEventListener('click', (e) => {
    const btn = e.target.closest('button[data-dstyle]');
    if (!btn) return;
    state.diffStyle = btn.dataset.dstyle;
    setActiveSeg(els.diffStyleSeg, 'dstyle', state.diffStyle);
    drawDiffCanvas();
  });
  els.blinkToggle.addEventListener('click', () => {
    state.blinkAuto = !state.blinkAuto;
    syncBlinkTimer();
  });
  els.shotSelect.addEventListener('change', () => {
    state.shotId = els.shotSelect.value;
    syncUI();
  });
  els.prevShot.addEventListener('click', () => stepShot(-1));
  els.nextShot.addEventListener('click', () => stepShot(1));
  els.zoomReset.addEventListener('click', () => {
    state.zoom = 1;
    state.panX = 0;
    state.panY = 0;
    updateTransform();
  });

  els.splitHandle.addEventListener('pointerdown', (e) => {
    e.preventDefault();
    e.stopPropagation();
    const onMove = (ev) => {
      const rect = els.singleStage.getBoundingClientRect();
      state.split = Math.max(0, Math.min(1, (ev.clientX - rect.left) / Math.max(rect.width, 1)));
      updateSplitVisual();
    };
    const onUp = () => {
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', onUp);
    };
    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
  });

  attachPanZoom(els.singleStage);
  attachPanZoom(els.paneLeft);
  attachPanZoom(els.paneRight);

  window.addEventListener('resize', updateTransform);

  window.addEventListener('keydown', (e) => {
    const tag = e.target?.tagName;
    if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return;
    if (e.key === '1') { state.mode = 'albedo'; syncUI(); }
    else if (e.key === '2') { state.mode = 'lighting'; syncUI(); }
    else if (e.key === '3') { state.mode = 'detail'; syncUI(); }
    else if (e.key === '4') { state.mode = 'lit'; syncUI(); }
    else if (e.key.toLowerCase() === 'q') { state.cmp = 'swipe'; syncUI(); }
    else if (e.key.toLowerCase() === 'w') { state.cmp = 'side'; syncUI(); }
    else if (e.key.toLowerCase() === 'e') { state.cmp = 'blink'; syncUI(); }
    else if (e.key.toLowerCase() === 'r') { state.cmp = 'diff'; syncUI(); }
    else if (e.key.toLowerCase() === 't') { state.cmp = 'quad'; syncUI(); }
    else if (e.key.toLowerCase() === 'y') { state.cmp = 'all'; syncUI(); }
    else if (e.key.toLowerCase() === 'k') { if (canUseLightToggles()) { state.keyOn = !state.keyOn; syncUI(); } }
    else if (e.key.toLowerCase() === 's') { if (canUseLightToggles()) { state.skyOn = !state.skyOn; syncUI(); } }
    else if (e.key === 'ArrowLeft') { e.preventDefault(); stepShot(-1); }
    else if (e.key === 'ArrowRight') { e.preventDefault(); stepShot(1); }
    else if (e.key === '0') {
      state.zoom = 1;
      state.panX = 0;
      state.panY = 0;
      updateTransform();
    } else if (e.key === ' ') {
      if (state.cmp === 'blink' && !e.repeat) {
        e.preventDefault();
        state.blinkHold = true;
        updateBlinkVisual();
      }
    }
  });

  window.addEventListener('keyup', (e) => {
    if (e.key === ' ' && state.blinkHold) {
      state.blinkHold = false;
      updateBlinkVisual();
    }
  });
}

async function init() {
  wireEvents();
  try {
    const res = await fetch('/metrics.json', { cache: 'no-cache' });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    state.metrics = await res.json();
    els.shotSelect.innerHTML = state.metrics.shots
      .map((s) => `<option value="${s.id}">${s.char} — ${s.angle}</option>`)
      .join('');
    syncUI();
  } catch (err) {
    els.stageStatus.textContent = `metrics.json 로드 실패: ${err.message}`;
    els.stageStatus.hidden = false;
  }
}

init();
