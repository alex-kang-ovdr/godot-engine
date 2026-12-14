/**
 * PlayForge Motion Studio — Engine-Agnostic Universal Web Controller
 * Connects pure-JS Motion Core (FK/IK/Graph/Journal/Exporters) & 3D Viewport
 * to all 5 interactive workspaces and the live HTTP/SSE Multi-Engine Bridge.
 */
import {
  ENGINE_PROFILES,
  MotionJournal,
  samplePose,
  evaluateGraph,
  bakeGraphToClip,
  previewCommands,
  exportAsciiFBX,
  exportGltf2,
  generateAdapterSnippet,
  sha256Hex,
  deepClone,
} from './motion_core.js';
import { UniversalViewport3D } from './viewport_3d.js';

const $ = (id) => document.getElementById(id);

const state = {
  journal: null,
  activeTab: 'assets',
  engineProfileId: 'canonical',
  clipId: 'clip:walk',
  boneId: 'UpperLeg_L',
  property: 'rotation',
  axis: 'x',
  frame: 15,
  playing: false,
  replaying: false,
  replayTimer: 0,
  showGhost: false,
  showSkeleton: true,
  netSeconds: 0.4,
  netSpeed: 2.2,
  netBlend: 0.65,
  selectedNodeId: 'footik',
  ikDraft: null,
  selectedKeys: [], // [{track_id, key_id}]
  keyClipboard: null,
  agentPreview: null,
  agentPreviewRev: -1,
  lastPose: null,
  bridgeLastSync: '',
};

let viewport = null;
let tlHitKeys = [];
let evHits = [];
let evDrag = null;

function setStatus(msg) {
  $('status-msg').textContent = msg;
}

function activeDoc() {
  return state.journal.activeDocument();
}

function activeClip() {
  const clips = activeDoc().animationLibrary.clips;
  if (!clips[state.clipId]) state.clipId = Object.keys(clips)[0];
  return clips[state.clipId];
}

function activeTrack() {
  const clip = activeClip();
  if (!clip) return null;
  for (const tr of Object.values(clip.tracks || {})) {
    if (tr.boneId === state.boneId && tr.property === state.property && tr.axis === state.axis) return tr;
  }
  return null;
}

function ensureValidSelection() {
  const doc = activeDoc();
  const clip = activeClip();
  if (!clip) return;
  const skel = doc.animationLibrary.skeletons[clip.skeletonId];
  if (skel && !skel.bones.some((b) => b.id === state.boneId)) {
    state.boneId = skel.bones[0]?.id || '';
  }
  state.frame = Math.max(0, Math.min(clip.durationFrames, state.frame));
}

// --- Pose Evaluation & 3D Viewport Render ---
function updateViewport() {
  if (!viewport || !state.journal) return;
  const doc = activeDoc();
  const clip = activeClip();
  if (!clip) return;
  const profile = ENGINE_PROFILES[state.engineProfileId] || ENGINE_PROFILES.canonical;
  viewport.setEngineProfile(profile);
  viewport.showSkeleton = state.showSkeleton;

  let pose = null;
  let ghostWorld = {};
  let ikMarkers = {};
  let hud = {};

  if (state.activeTab === 'network') {
    const evalDoc = state.ikDraft ? state.ikDraft : doc;
    const ev = evaluateGraph(evalDoc, state.netSeconds, { speed: state.netSpeed, blend: state.netBlend });
    if (ev.ok) {
      pose = ev;
      ikMarkers = ev.ik || {};
      hud = {
        mode: state.ikDraft ? 'IK DRAFT PREVIEW' : 'GRAPH',
        clipName: `Network Output (Speed ${state.netSpeed.toFixed(2)})`,
        frame: state.netSeconds * 30,
        fps: 30,
      };
      renderGraphNodes(evalDoc, ev);
    }
  } else if (state.activeTab === 'review') {
    const cur = samplePose(doc, state.clipId, state.frame);
    if (cur.ok) {
      pose = cur;
      const parentDoc = state.journal.parentDocument();
      if (parentDoc && parentDoc.animationLibrary.clips[state.clipId]) {
        const old = samplePose(parentDoc, state.clipId, state.frame);
        if (old.ok) ghostWorld = old.world;
      }
      hud = {
        mode: state.journal.reviewId ? 'REVIEW / COMPARE' : 'LIVE / COMPARE',
        clipName: `${clip.name} (${state.journal.selectedId()})`,
        frame: state.frame,
        fps: clip.fps,
      };
    }
  } else {
    const cur = samplePose(doc, state.clipId, state.frame);
    if (cur.ok) {
      pose = cur;
      if (state.showGhost) {
        const parentDoc = state.journal.parentDocument();
        if (parentDoc && parentDoc.animationLibrary.clips[state.clipId]) {
          const old = samplePose(parentDoc, state.clipId, state.frame);
          if (old.ok) ghostWorld = old.world;
        }
      }
      hud = {
        mode: state.journal.reviewId ? 'REVIEW (READ-ONLY)' : 'AUTHOR',
        clipName: clip.name,
        frame: state.frame,
        fps: clip.fps,
      };
    }
  }

  if (pose && pose.ok) {
    state.lastPose = pose;
    viewport.showPose(pose.skeleton, pose.world, state.boneId, ghostWorld, ikMarkers, hud);
  }
  $('transport-readout').textContent = `${String(Math.round(state.frame)).padStart(3, '0')}f / ${clip.durationFrames}f`;
  $('scrub-slider').max = clip.durationFrames;
  $('scrub-slider').value = state.frame;
}

// --- Left Column: Clips & Skeleton ---
function renderLeftColumn() {
  const doc = activeDoc();
  const clips = doc.animationLibrary.clips;
  const query = ($('clip-search').value || '').trim().toLowerCase();
  const listEl = $('clip-list');
  listEl.innerHTML = '';
  let shown = 0;
  for (const [cid, c] of Object.entries(clips)) {
    if (query && !c.name.toLowerCase().includes(query) && !cid.toLowerCase().includes(query)) continue;
    shown++;
    const div = document.createElement('div');
    div.className = `clip-item${cid === state.clipId ? ' active' : ''}`;
    div.innerHTML = `<span>${c.name}</span><small>${c.durationFrames}f · ${c.fps}fps</small>`;
    div.onclick = () => {
      state.clipId = cid;
      state.frame = 0;
      state.selectedKeys = [];
      refreshAll();
    };
    listEl.appendChild(div);
  }
  $('clip-count').textContent = `${shown}/${Object.keys(clips).length}`;

  const clip = activeClip();
  const skel = clip ? doc.animationLibrary.skeletons[clip.skeletonId] : null;
  const treeEl = $('bone-tree');
  treeEl.innerHTML = '';
  if (!skel) return;
  $('bone-count').textContent = `${skel.bones.length} bones`;

  const depthOf = (bone) => {
    let d = 0, cur = bone;
    while (cur && cur.parentId && d < 12) {
      d++;
      cur = skel.bones.find((b) => b.id === cur.parentId);
    }
    return d;
  };
  for (const b of skel.bones) {
    const d = depthOf(b);
    const div = document.createElement('div');
    div.className = `bone-item${b.id === state.boneId ? ' active' : ''}`;
    div.style.paddingLeft = `${8 + d * 12}px`;
    div.innerHTML = `<span>${d > 0 ? '└ ' : ''}${b.name}</span>`;
    div.onclick = () => {
      state.boneId = b.id;
      state.selectedKeys = [];
      refreshAll();
    };
    treeEl.appendChild(div);
  }
}

// --- Curve & Multi-Key Timeline Canvas ---
function renderTimeline() {
  const canvas = $('timeline-canvas');
  if (!canvas || state.activeTab !== 'assets') return;
  const rect = canvas.getBoundingClientRect();
  const dpr = Math.min(2, window.devicePixelRatio || 1);
  const w = Math.max(300, Math.floor(rect.width));
  const h = Math.max(140, Math.floor(rect.height));
  if (canvas.width !== Math.floor(w * dpr) || canvas.height !== Math.floor(h * dpr)) {
    canvas.width = Math.floor(w * dpr);
    canvas.height = Math.floor(h * dpr);
  }
  const ctx = canvas.getContext('2d');
  ctx.save();
  ctx.scale(dpr, dpr);

  ctx.fillStyle = '#0f1d24';
  ctx.fillRect(0, 0, w, h);

  const clip = activeClip();
  if (!clip) { ctx.restore(); return; }
  const left = 135, right = w - 16, top = 26, bot = h - 22;
  const gw = Math.max(40, right - left);
  const gh = Math.max(40, bot - top);
  const dur = Math.max(1, clip.durationFrames);
  const xOf = (f) => left + (f / dur) * gw;

  // Left channel info panel
  ctx.fillStyle = '#14262f';
  ctx.fillRect(0, 0, left - 2, h);
  ctx.fillStyle = '#b3ceaf';
  ctx.font = '600 11px ui-monospace, monospace';
  ctx.fillText(state.boneId, 10, 22);
  ctx.fillStyle = '#9bb0b4';
  ctx.font = '11px ui-monospace, monospace';
  ctx.fillText(`${state.property}.${state.axis}`, 10, 40);

  const track = activeTrack();
  const keys = track ? track.keys : [];
  ctx.fillText(`${keys.length} KEYS`, 10, 58);
  ctx.fillStyle = '#e0c07c';
  ctx.fillText('Click: 선택', 10, h - 30);
  ctx.fillText('Shift/Ctrl: 다중', 10, h - 14);

  // Frame grid
  const step = dur <= 40 ? 5 : dur <= 120 ? 10 : 30;
  for (let f = 0; f <= dur; f += step) {
    const x = xOf(f);
    ctx.strokeStyle = '#1f353f';
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(x, top); ctx.lineTo(x, bot);
    ctx.stroke();
    ctx.fillStyle = '#859fa6';
    ctx.font = '10px ui-monospace, monospace';
    ctx.fillText(`${f}f`, x - 8, 16);
  }

  // Value range
  let vmin = -45, vmax = 45;
  if (state.property === 'translation') { vmin = -1.5; vmax = 1.5; }
  if (state.property === 'scale') { vmin = 0.5; vmax = 1.5; }
  if (keys.length > 0) {
    const vals = keys.map((k) => Number(k.value));
    const lo = Math.min(...vals), hi = Math.max(...vals);
    const pad = Math.max(state.property === 'rotation' ? 12 : 0.25, (hi - lo) * 0.25);
    vmin = lo - pad;
    vmax = hi + pad;
  }
  const yOf = (v) => bot - ((v - vmin) / Math.max(1e-5, vmax - vmin)) * gh;

  // Horizontal value lines
  for (let i = 0; i <= 4; i++) {
    const y = top + (gh * i) / 4;
    const val = vmax - ((vmax - vmin) * i) / 4;
    ctx.strokeStyle = '#1b2f38';
    ctx.beginPath();
    ctx.moveTo(left, y); ctx.lineTo(right, y);
    ctx.stroke();
    ctx.fillStyle = '#738d94';
    ctx.font = '10px ui-monospace, monospace';
    ctx.fillText(val.toFixed(1), right - 36, y - 3);
  }

  // Curve line
  if (track && keys.length > 0) {
    ctx.strokeStyle = '#b3ceaf';
    ctx.lineWidth = 2;
    ctx.beginPath();
    const samples = Math.min(240, dur * 3);
    for (let i = 0; i <= samples; i++) {
      const f = (dur * i) / samples;
      const sp = samplePose(activeDoc(), state.clipId, f, true, false);
      const ai = state.axis === 'x' ? 0 : state.axis === 'y' ? 1 : 2;
      const v = sp.ok && sp.locals[state.boneId] ? sp.locals[state.boneId][state.property][ai] : 0;
      const x = xOf(f), y = yOf(v);
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    }
    ctx.stroke();
  }

  // Playhead
  const px = xOf(state.frame);
  ctx.strokeStyle = '#e0c07c';
  ctx.lineWidth = 1.5;
  ctx.beginPath();
  ctx.moveTo(px, 6); ctx.lineTo(px, bot);
  ctx.stroke();

  // Key diamonds
  tlHitKeys = [];
  if (track) {
    for (const k of keys) {
      const kx = xOf(k.frame), ky = yOf(Number(k.value));
      const isSel = state.selectedKeys.some((s) => s.track_id === track.id && s.key_id === k.id);
      ctx.save();
      ctx.fillStyle = isSel ? '#e0c07c' : '#b3ceaf';
      ctx.strokeStyle = '#0d181e';
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      ctx.moveTo(kx, ky - 6); ctx.lineTo(kx + 6, ky);
      ctx.lineTo(kx, ky + 6); ctx.lineTo(kx - 6, ky);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
      ctx.restore();
      tlHitKeys.push({ track_id: track.id, key_id: k.id, frame: k.frame, value: k.value, x: kx, y: ky });
    }
  }
  $('sel-keys-label').textContent = `선택 키: ${state.selectedKeys.length}`;
  ctx.restore();
}

// --- Network Graph Cards ---
function renderGraphNodes(doc, evalRes) {
  const container = $('graph-nodes');
  if (!container) return;
  container.innerHTML = '';
  for (const n of doc.nodes || []) {
    const div = document.createElement('div');
    div.className = `g-node${n.id === state.selectedNodeId ? ' active' : ''}`;
    const wObj = evalRes && evalRes.weights ? evalRes.weights[n.id] : null;
    let wHtml = '';
    if (wObj) {
      for (const [k, v] of Object.entries(wObj)) {
        const pct = Math.max(0, Math.min(100, Math.round(Number(v) * 100)));
        wHtml += `<div class="g-meta" style="margin-top:4px">${k}: ${pct}%</div><div class="w-bar"><div class="w-fill" style="width:${pct}%"></div></div>`;
      }
    }
    const ikInfo = evalRes && evalRes.ik ? evalRes.ik[n.id] : null;
    const extra = n.clipAssetId ? `clip: ${n.clipAssetId.replace('clip:', '')}` : (ikInfo ? `tip err: ${(ikInfo.tip_distance * 1000).toFixed(1)}mm` : n.enabled === false ? 'disabled' : 'active');
    div.innerHTML = `<div class="g-type">${n.type}</div><div class="g-title">${n.label}</div><div class="g-meta">${extra}</div>${wHtml}`;
    div.onclick = () => {
      state.selectedNodeId = n.id;
      renderRightInspector();
      renderGraphNodes(doc, evalRes);
    };
    container.appendChild(div);
  }
}

// --- Events Timeline Canvas ---
function renderEventsCanvas() {
  const canvas = $('events-canvas');
  if (!canvas || state.activeTab !== 'events') return;
  const rect = canvas.getBoundingClientRect();
  const dpr = Math.min(2, window.devicePixelRatio || 1);
  const w = Math.max(320, Math.floor(rect.width));
  const h = Math.max(150, Math.floor(rect.height));
  if (canvas.width !== Math.floor(w * dpr) || canvas.height !== Math.floor(h * dpr)) {
    canvas.width = Math.floor(w * dpr);
    canvas.height = Math.floor(h * dpr);
  }
  const ctx = canvas.getContext('2d');
  ctx.save();
  ctx.scale(dpr, dpr);
  ctx.fillStyle = '#0f1d24';
  ctx.fillRect(0, 0, w, h);

  const left = 110, right = w - 18, top = 28, rowH = 42;
  const xOf = (f) => left + (f / 180) * (right - left);

  for (let f = 0; f <= 180; f += 30) {
    const x = xOf(f);
    ctx.strokeStyle = '#243a44';
    ctx.beginPath(); ctx.moveTo(x, top - 8); ctx.lineTo(x, h - 10); ctx.stroke();
    ctx.fillStyle = '#8fa8ae';
    ctx.font = '10px ui-monospace, monospace';
    ctx.fillText(`${f}f`, x - 8, 17);
  }
  ['Behaviour', 'Force', 'Action'].forEach((label, row) => {
    ctx.fillStyle = '#b3ceaf';
    ctx.font = '600 12px var(--sans)';
    ctx.fillText(label, 12, top + row * rowH + 22);
  });

  evHits = [];
  const colors = ['#78baa0', '#e0c07c', '#74a8d0'];
  for (const ev of activeDoc().events || []) {
    const start = evDrag && evDrag.id === ev.id ? evDrag.start : ev.start;
    const end = evDrag && evDrag.id === ev.id ? evDrag.end : ev.end;
    const rx = xOf(start), rw = Math.max(14, xOf(end) - rx);
    const ry = top + (ev.track || 0) * rowH + 4, rh = 28;
    const col = colors[(ev.track || 0) % colors.length];
    ctx.fillStyle = ev.enabled === false ? '#223137' : `${col}33`;
    ctx.strokeStyle = ev.enabled === false ? '#4c5f66' : col;
    ctx.lineWidth = 1.5;
    ctx.beginPath();
    ctx.roundRect(rx, ry, rw, rh, 5);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = '#e7efe8';
    ctx.font = '600 11px var(--sans)';
    ctx.fillText(`${ev.label} (${start}-${end}f · ${(ev.strength ?? 0.5).toFixed(2)})`, rx + 8, ry + 18);
    evHits.push({ id: ev.id, rx, ry, rw, rh, start, end });
  }
  ctx.restore();
}

// --- Review & Diff Table ---
function renderReviewDock() {
  const j = state.journal;
  const brSel = $('branch-select');
  brSel.innerHTML = '';
  for (const b of j.branches) {
    const opt = document.createElement('option');
    opt.value = b.id;
    opt.textContent = `${b.label} (${b.id})`;
    if (b.id === j.branchId) opt.selected = true;
    brSel.appendChild(opt);
  }
  const selEntry = j.entry(j.selectedId());
  const changes = selEntry ? (selEntry.changes || []) : [];
  $('review-summary').textContent = `${j.selectedId()} · ${selEntry?.label || ''} · ${changes.length}개 변경`;
  $('btn-replay').textContent = state.replaying ? '⏸ Pause' : '▶ Replay';

  const tbody = $('diff-tbody');
  tbody.innerHTML = '';
  if (changes.length === 0) {
    tbody.innerHTML = '<tr><td colspan="4" style="color:var(--muted)">초기 상태 · 변경 항목 없음</td></tr>';
  } else {
    for (const ch of changes.slice(0, 120)) {
      const tr = document.createElement('tr');
      const fmt = (v) => v == null ? '—' : typeof v === 'object' ? JSON.stringify(v).slice(0, 60) : String(v);
      tr.innerHTML = `<td>${ch.target}</td><td>${ch.path}</td><td class="v-old">${fmt(ch.before)}</td><td class="v-new">${fmt(ch.after)}</td>`;
      tbody.appendChild(tr);
    }
  }
}

// --- Right Context Inspector ---
function renderRightInspector() {
  const body = $('right-panel-body');
  const titleEl = $('right-panel-title');
  const doc = activeDoc();
  const clip = activeClip();
  const ro = Boolean(state.journal.reviewId);
  $('rev-badge').textContent = `${state.journal.selectedId()} · r${state.journal.revision}`;

  if (state.activeTab === 'review') {
    titleEl.textContent = 'Commit Journal · History';
    body.innerHTML = '';
    const branch = state.journal.branch(state.journal.branchId);
    const path = state.journal.pathTo(branch ? branch.headId : state.journal.cursorId);
    for (const cid of path) {
      const e = state.journal.entry(cid);
      const div = document.createElement('div');
      div.className = `commit-item${cid === state.journal.selectedId() ? ' active' : ''}`;
      div.innerHTML = `<span><b>${e.id}</b> · ${e.label}</span><small>${(e.source || 'user').toUpperCase()}</small>`;
      div.onclick = () => {
        state.replaying = false;
        state.journal.review(cid === state.journal.cursorId ? '' : cid);
        refreshAll();
      };
      body.appendChild(div);
    }
    return;
  }

  if (state.activeTab === 'network') {
    titleEl.textContent = 'Network Node & Two-Bone IK';
    const node = (doc.nodes || []).find((n) => n.id === state.selectedNodeId) || doc.nodes[0];
    if (!node) { body.innerHTML = ''; return; }
    const skel = clip ? doc.animationLibrary.skeletons[clip.skeletonId] : { bones: [] };
    const boneOpts = (sel) => skel.bones.map((b) => `<option value="${b.id}"${b.id === sel ? ' selected' : ''}>${b.id}</option>`).join('');
    const t = node.ikTarget || [0.16, 0.22, 0.26];
    const p = node.ikPole || [0.16, 0.55, 0.72];

    if (node.type === 'ik') {
      body.innerHTML = `
        <div class="card">
          <h4>Two-Bone Analytic IK (${node.label})</h4>
          <div class="field"><label>Root Bone</label><select id="ik-root">${boneOpts(node.ikRootBone || 'UpperLeg_L')}</select></div>
          <div class="field"><label>Mid Bone</label><select id="ik-mid">${boneOpts(node.ikMidBone || 'LowerLeg_L')}</select></div>
          <div class="field"><label>Tip Bone</label><select id="ik-tip">${boneOpts(node.ikTipBone || 'Foot_L')}</select></div>
          <div class="field"><label>Weight (0–1)</label><input id="ik-weight" type="number" step="0.05" min="0" max="1" value="${node.weight ?? 1.0}"></div>
          <div class="field-grid">
            <div class="field"><label>Target X (m)</label><input id="ik-tx" type="number" step="0.02" value="${t[0]}"></div>
            <div class="field"><label>Target Y (m)</label><input id="ik-ty" type="number" step="0.02" value="${t[1]}"></div>
            <div class="field"><label>Target Z (m)</label><input id="ik-tz" type="number" step="0.02" value="${t[2]}"></div>
            <div class="field"><label>Pole Z (m)</label><input id="ik-pz" type="number" step="0.05" value="${p[2]}"></div>
          </div>
          <div style="display:flex;gap:6px;margin-top:6px">
            <button id="btn-ik-draft" class="btn btn-sm btn-amber" ${ro ? 'disabled' : ''}>1. Draft 미리보기</button>
            <button id="btn-ik-apply" class="btn btn-sm btn-sage" ${ro ? 'disabled' : ''}>2. IK 적용 (Commit)</button>
          </div>
        </div>`;
      const collectIK = () => ({
        enabled: true,
        weight: Number($('ik-weight').value),
        ik_root_bone: $('ik-root').value,
        ik_mid_bone: $('ik-mid').value,
        ik_tip_bone: $('ik-tip').value,
        ik_target: [Number($('ik-tx').value), Number($('ik-ty').value), Number($('ik-tz').value)],
        ik_pole: [Number($('ik-tx').value), 0.55, Number($('ik-pz').value)],
      });
      $('btn-ik-draft').onclick = () => {
        const prev = previewCommands(doc, [{ op: 'set_node', node_id: node.id, values: collectIK() }]);
        if (prev.ok) {
          state.ikDraft = prev.document;
          setStatus('Two-Bone IK Draft 미리보기 활성 · 적용 전 문서를 변경하지 않습니다.');
          updateViewport();
        }
      };
      $('btn-ik-apply').onclick = () => {
        const res = state.journal.applyCommands([{ op: 'set_node', node_id: node.id, values: collectIK() }], `Two-Bone IK 적용 (${node.label})`);
        if (res.ok) {
          state.ikDraft = null;
          setStatus(`IK 설정 커밋 완료 · ${res.commitId} (r${res.revision})`);
          refreshAll();
        } else setStatus(res.error?.message || 'IK 적용 실패');
      };
    } else {
      body.innerHTML = `
        <div class="card">
          <h4>Node: ${node.label} (${node.type})</h4>
          <p style="color:var(--muted);font-size:12px;margin:0 0 8px">그래프에서 <b>Foot IK</b> 노드를 클릭하면 실시간 Two-Bone IK Draft/Apply를 조작할 수 있습니다.</p>
          <pre class="code-box">${JSON.stringify(node, null, 2)}</pre>
        </div>`;
    }
    return;
  }

  if (state.activeTab === 'events') {
    titleEl.textContent = 'Events & Physics Authoring';
    const ph = doc.physics || { joint: 'Pelvis', strength: 0.65, balance: true, limit: 45 };
    body.innerHTML = `
      <div class="card">
        <h4>Active Physics Drive Authoring</h4>
        <div class="field"><label>Target Joint</label><input id="ph-joint" value="${ph.joint || 'Pelvis'}"></div>
        <div class="field"><label>Drive Strength (0–1)</label><input id="ph-str" type="number" step="0.05" min="0" max="1" value="${ph.strength}"></div>
        <div class="field"><label>Angular Limit (°)</label><input id="ph-lim" type="number" step="5" min="0" max="120" value="${ph.limit}"></div>
        <button id="btn-apply-ph" class="btn btn-sm btn-sage" ${ro ? 'disabled' : ''}>물리 제어 값 커밋</button>
      </div>
      <div class="card">
        <h4>Events (${(doc.events || []).length})</h4>
        ${(doc.events || []).map((e) => `<div style="font:11px var(--mono);padding:4px 0;border-bottom:1px solid #20333c"><b>${e.label}</b> [${e.start}–${e.end}f] str=${(e.strength ?? 0.5).toFixed(2)}</div>`).join('')}
      </div>`;
    $('btn-apply-ph').onclick = () => {
      const res = state.journal.applyCommands([{
        op: 'set_physics',
        values: { joint: $('ph-joint').value, strength: Number($('ph-str').value), limit: Math.round(Number($('ph-lim').value)) },
      }], 'Physics Drive 설정 변경');
      if (res.ok) { setStatus(`물리 설정 커밋 · ${res.commitId}`); refreshAll(); }
    };
    return;
  }

  if (state.activeTab === 'bridge') {
    titleEl.textContent = 'Engine Profile & Provenance';
    const prof = ENGINE_PROFILES[state.engineProfileId];
    body.innerHTML = `
      <div class="card">
        <h4>연동 대상 엔진 프로파일</h4>
        <div style="font-size:12px;margin-bottom:6px"><b>${prof.name}</b></div>
        <div style="font:11px/1.7 var(--mono);color:var(--muted)">
          Up Axis: <b style="color:var(--sage)">${prof.upAxis}</b><br>
          Handedness: <b style="color:var(--sage)">${prof.handedness}</b><br>
          Unit Scale: <b style="color:var(--sage)">×${prof.unitScale} (${prof.unitLabel})</b><br>
          Bridge: <b style="color:var(--amber)">${prof.bridgeProtocol}</b>
        </div>
      </div>
      <div class="card">
        <h4>Live Bridge Endpoint</h4>
        <div style="font:11px/1.6 var(--mono);color:var(--muted)">
          REST: <code>/api/universal/bridge/state</code><br>
          SSE: <code>/api/universal/bridge/events</code><br>
          최근 송출: <span id="bridge-last-time">${state.bridgeLastSync || '대기 중'}</span>
        </div>
        <button id="btn-side-push" class="btn btn-sm btn-amber" style="margin-top:8px;width:100%;justify-content:center">현재 포즈 · 문서 브리지 송출 ↗</button>
      </div>`;
    $('btn-side-push').onclick = pushBridgeState;
    return;
  }

  // Default: Assets Key & Clip Inspector
  titleEl.textContent = 'Inspector · Key & Clip';
  const sp = samplePose(doc, state.clipId, state.frame, true, false);
  const ai = state.axis === 'x' ? 0 : state.axis === 'y' ? 1 : 2;
  const curVal = sp.ok && sp.locals[state.boneId] ? sp.locals[state.boneId][state.property][ai] : 0;
  body.innerHTML = `
    <div class="card">
      <h4>Key Authoring · ${state.boneId}</h4>
      <div class="field-grid">
        <div class="field"><label>Property</label>
          <select id="insp-prop">
            <option value="rotation"${state.property === 'rotation' ? ' selected' : ''}>rotation (°)</option>
            <option value="translation"${state.property === 'translation' ? ' selected' : ''}>translation (m)</option>
            <option value="scale"${state.property === 'scale' ? ' selected' : ''}>scale</option>
          </select>
        </div>
        <div class="field"><label>Axis</label>
          <select id="insp-axis">
            <option value="x"${state.axis === 'x' ? ' selected' : ''}>X</option>
            <option value="y"${state.axis === 'y' ? ' selected' : ''}>Y</option>
            <option value="z"${state.axis === 'z' ? ' selected' : ''}>Z</option>
          </select>
        </div>
      </div>
      <div class="field-grid">
        <div class="field"><label>Frame</label><input id="insp-frame" type="number" min="0" max="${clip.durationFrames}" value="${Math.round(state.frame)}"></div>
        <div class="field"><label>Value</label><input id="insp-val" type="number" step="0.5" value="${Number(curVal).toFixed(2)}"></div>
      </div>
      <div class="field"><label>Interpolation</label>
        <select id="insp-interp"><option value="cubic">cubic</option><option value="linear">linear</option><option value="step">step</option></select>
      </div>
      <button id="btn-apply-key" class="btn btn-sm btn-sage" style="width:100%;justify-content:center" ${ro ? 'disabled' : ''}>키 적용 (Commit)</button>
    </div>
    <div class="card">
      <h4>Clip Settings · ${clip.name}</h4>
      <div class="field-grid">
        <div class="field"><label>FPS</label><input id="clip-fps" type="number" value="${clip.fps}"></div>
        <div class="field"><label>Duration (f)</label><input id="clip-dur" type="number" value="${clip.durationFrames}"></div>
      </div>
      <div class="field"><label>Root Motion Policy</label>
        <select id="clip-root">
          <option value="preserve"${clip.rootMotion === 'preserve' ? ' selected' : ''}>preserve</option>
          <option value="in_place"${clip.rootMotion === 'in_place' ? ' selected' : ''}>in_place</option>
          <option value="extract"${clip.rootMotion === 'extract' ? ' selected' : ''}>extract</option>
        </select>
      </div>
      <button id="btn-apply-clip" class="btn btn-sm" style="width:100%;justify-content:center" ${ro ? 'disabled' : ''}>클립 설정 적용</button>
    </div>`;

  $('insp-prop').onchange = () => { state.property = $('insp-prop').value; state.selectedKeys = []; refreshAll(); };
  $('insp-axis').onchange = () => { state.axis = $('insp-axis').value; state.selectedKeys = []; refreshAll(); };
  $('btn-apply-key').onclick = () => {
    const res = state.journal.applyCommands([{
      op: 'asset_set_key',
      clip_id: state.clipId,
      bone_id: state.boneId,
      property: state.property,
      axis: state.axis,
      frame: Number($('insp-frame').value),
      value: Number($('insp-val').value),
      interpolation: $('insp-interp').value,
    }], `키 편집 · ${state.boneId}.${state.property}.${state.axis}@${$('insp-frame').value}f`);
    if (res.ok) { setStatus(`키 커밋 완료 · ${res.commitId}`); refreshAll(); }
  };
  $('btn-apply-clip').onclick = () => {
    const res = state.journal.applyCommands([{
      op: 'asset_set_settings',
      clip_id: state.clipId,
      values: { fps: Number($('clip-fps').value), durationFrames: Number($('clip-dur').value), rootMotion: $('clip-root').value },
    }], `클립 설정 변경 · ${clip.name}`);
    if (res.ok) { setStatus(`클립 설정 커밋 · ${res.commitId}`); refreshAll(); }
  };
}

// --- Live HTTP/SSE Multi-Engine Bridge Sync ---
async function pushBridgeState() {
  if (!state.journal || !state.lastPose) return;
  const payload = {
    schema: 'playforge.universal-bridge/v1',
    timestamp: new Date().toISOString(),
    engineProfile: state.engineProfileId,
    commitId: state.journal.selectedId(),
    revision: state.journal.revision,
    clipId: state.clipId,
    frame: state.frame,
    skeletonId: state.lastPose.skeleton?.id || '',
    boneCount: state.lastPose.skeleton?.bones?.length || 0,
    locals: state.lastPose.locals || {},
    parameters: { speed: state.netSpeed, blend: state.netBlend },
  };
  try {
    const r = await fetch('/api/universal/bridge/state', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });
    if (r.ok) {
      const d = await r.json();
      state.bridgeLastSync = new Date().toLocaleTimeString();
      $('bridge-pill').textContent = `BRIDGE SYNCED (${d.subscribers || 0} clients)`;
      setStatus(`엔진 브리지 송출 완료 · ${state.clipId}@${Math.round(state.frame)}f (구독 엔진 ${d.subscribers || 0}개)`);
      if ($('bridge-last-time')) $('bridge-last-time').textContent = state.bridgeLastSync;
    }
  } catch (e) {
    setStatus(`브리지 송출 오류: ${e.message}`);
  }
}

function downloadText(filename, content, mime = 'text/plain;charset=utf-8') {
  const blob = new Blob([content], { type: mime });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function refreshBridgeTab() {
  const prof = ENGINE_PROFILES[state.engineProfileId];
  $('adapter-snippet-title').textContent = `${prof.name} 연동 코드`;
  $('adapter-snippet').textContent = generateAdapterSnippet(state.engineProfileId, window.location.origin);
  $('agent-rev-badge').textContent = `현재 r${state.journal.revision}`;
  if (state.agentPreviewRev !== state.journal.revision) {
    $('btn-agent-apply').disabled = true;
  }
}

function refreshAll() {
  if (!state.journal) return;
  ensureValidSelection();
  const isReview = Boolean(state.journal.reviewId);
  const pill = $('mode-pill');
  pill.className = `pill ${isReview ? 'pill-amber' : 'pill-sage'}`;
  pill.innerHTML = `<span class="pill-dot"></span>${isReview ? `REVIEW (${state.journal.selectedId()})` : `AUTHOR / LIVE (${state.journal.cursorId})`}`;
  $('btn-undo').disabled = !state.journal.canUndo();
  $('btn-redo').disabled = !state.journal.canRedo();

  renderLeftColumn();
  updateViewport();
  renderTimeline();
  renderEventsCanvas();
  renderReviewDock();
  refreshBridgeTab();
  renderRightInspector();
}

function switchTab(tab) {
  state.activeTab = tab;
  document.querySelectorAll('.ws-tab').forEach((b) => b.classList.toggle('active', b.dataset.tab === tab));
  document.querySelectorAll('.dock-pane').forEach((p) => { p.hidden = p.id !== `dock-${tab}`; });
  refreshAll();
}

// --- Bind All Interactive UI Events ---
function bindUI() {
  document.querySelectorAll('.ws-tab').forEach((b) => b.addEventListener('click', () => switchTab(b.dataset.tab)));

  $('engine-profile').onchange = () => {
    state.engineProfileId = $('engine-profile').value;
    setStatus(`엔진 프로파일 전환: ${ENGINE_PROFILES[state.engineProfileId].name}`);
    refreshAll();
  };

  $('btn-undo').onclick = () => { if (state.journal.undo().ok) { setStatus('Undo 완료'); refreshAll(); } };
  $('btn-redo').onclick = () => { if (state.journal.redo().ok) { setStatus('Redo 완료'); refreshAll(); } };

  $('vp-play').onclick = () => {
    state.playing = !state.playing;
    $('vp-play').textContent = state.playing ? '⏸ Pause' : '▶ Play';
  };
  $('vp-step-prev').onclick = () => { state.frame = Math.max(0, Math.round(state.frame) - 1); updateViewport(); renderTimeline(); };
  $('vp-step-next').onclick = () => { state.frame = Math.min(activeClip().durationFrames, Math.round(state.frame) + 1); updateViewport(); renderTimeline(); };
  $('vp-ghost').onclick = () => {
    state.showGhost = !state.showGhost;
    $('vp-ghost').classList.toggle('btn-amber', state.showGhost);
    updateViewport();
  };
  $('vp-skel').onclick = () => {
    state.showSkeleton = !state.showSkeleton;
    $('vp-skel').classList.toggle('btn-sage', state.showSkeleton);
    updateViewport();
  };
  $('vp-reset-cam').onclick = () => viewport.resetCamera(false);
  $('vp-push-bridge').onclick = pushBridgeState;

  $('scrub-slider').oninput = () => {
    state.frame = Number($('scrub-slider').value);
    updateViewport();
    renderTimeline();
  };
  $('clip-search').oninput = renderLeftColumn;
  $('btn-dup-clip').onclick = () => {
    const c = activeClip();
    const newId = `${c.id}_copy_${Date.now().toString(36).slice(-3)}`;
    const res = state.journal.applyCommands([{ op: 'asset_duplicate_clip', source_clip_id: c.id, clip_id: newId, name: `${c.name}_Copy` }], `클립 복제 · ${c.name}`);
    if (res.ok) { state.clipId = newId; setStatus(`클립 복제 완료 · ${res.commitId}`); refreshAll(); }
  };

  // Multi-key timeline interactions
  const tlCanvas = $('timeline-canvas');
  tlCanvas.addEventListener('pointerdown', (e) => {
    const rect = tlCanvas.getBoundingClientRect();
    const mx = e.clientX - rect.left, my = e.clientY - rect.top;
    const hit = tlHitKeys.find((k) => Math.hypot(k.x - mx, k.y - my) <= 10);
    if (hit) {
      if (e.ctrlKey || e.metaKey || e.shiftKey) {
        const idx = state.selectedKeys.findIndex((s) => s.track_id === hit.track_id && s.key_id === hit.key_id);
        if (idx >= 0) state.selectedKeys.splice(idx, 1);
        else state.selectedKeys.push({ track_id: hit.track_id, key_id: hit.key_id });
      } else {
        state.selectedKeys = [{ track_id: hit.track_id, key_id: hit.key_id }];
      }
      state.frame = hit.frame;
      updateViewport();
      renderTimeline();
      renderRightInspector();
    } else if (mx >= 135) {
      const dur = activeClip().durationFrames;
      const frac = Math.max(0, Math.min(1, (mx - 135) / Math.max(1, rect.width - 151)));
      state.frame = Math.round(frac * dur);
      updateViewport();
      renderTimeline();
    }
  });

  $('btn-sel-all').onclick = () => {
    const tr = activeTrack();
    state.selectedKeys = tr ? tr.keys.map((k) => ({ track_id: tr.id, key_id: k.id })) : [];
    renderTimeline();
  };
  $('btn-copy-keys').onclick = () => {
    const tr = activeTrack();
    if (!tr || state.selectedKeys.length === 0) return setStatus('복사할 키를 먼저 선택하세요.');
    const chosen = tr.keys.filter((k) => state.selectedKeys.some((s) => s.key_id === k.id));
    if (!chosen.length) return;
    const minF = Math.min(...chosen.map((k) => k.frame));
    state.keyClipboard = {
      keys: chosen.map((k) => ({
        bone_id: tr.boneId, property: tr.property, axis: tr.axis,
        frame_delta: k.frame - minF, value: k.value, interpolation: k.interpolation,
        inTangent: k.inTangent, outTangent: k.outTangent,
      })),
    };
    setStatus(`${chosen.length}개 키 복사 완료 · 원하는 프레임에서 붙여넣기하세요.`);
  };
  $('btn-paste-keys').onclick = () => {
    if (!state.keyClipboard) return setStatus('클립보드가 비어 있습니다.');
    const res = state.journal.applyCommands([{ op: 'asset_paste_keys', clip_id: state.clipId, clipboard: state.keyClipboard, frame: Math.round(state.frame) }], '키 묶음 붙여넣기');
    if (res.ok) { setStatus(`키 붙여넣기 커밋 · ${res.commitId}`); refreshAll(); }
    else setStatus(res.error?.message || '붙여넣기 충돌');
  };
  const batchMove = (delta) => {
    if (state.selectedKeys.length === 0) return setStatus('이동할 키를 먼저 선택하세요.');
    const res = state.journal.applyCommands([{ op: 'asset_transform_keys', clip_id: state.clipId, selection: state.selectedKeys, mode: 'move', frame_offset: delta }], `키 ${state.selectedKeys.length}개 ${delta > 0 ? '+' : ''}${delta}f 이동`);
    if (res.ok) { setStatus(`배치 이동 커밋 · ${res.commitId}`); refreshAll(); }
    else setStatus(res.error?.message || '이동 실패');
  };
  $('btn-move-left').onclick = () => batchMove(-5);
  $('btn-move-right').onclick = () => batchMove(5);
  $('batch-interp').onchange = () => {
    const val = $('batch-interp').value;
    $('batch-interp').value = '';
    if (!val || state.selectedKeys.length === 0) return;
    const res = state.journal.applyCommands([{ op: 'asset_transform_keys', clip_id: state.clipId, selection: state.selectedKeys, mode: 'interpolation', interpolation: val }], `보간 일괄 변경 (${val})`);
    if (res.ok) { setStatus(`보간 변경 커밋 · ${res.commitId}`); refreshAll(); }
  };

  // Network Controls
  $('net-speed').oninput = () => { state.netSpeed = Number($('net-speed').value); $('net-speed-val').textContent = state.netSpeed.toFixed(2); updateViewport(); };
  $('net-blend').oninput = () => { state.netBlend = Number($('net-blend').value); $('net-blend-val').textContent = state.netBlend.toFixed(2); updateViewport(); };
  $('btn-commit-params').onclick = () => {
    const res = state.journal.applyCommands([{ op: 'set_parameters', values: { speed: state.netSpeed, blend: state.netBlend } }], `네트워크 제어 값 기록 (Speed ${state.netSpeed.toFixed(2)})`);
    if (res.ok) { setStatus(`제어 값 커밋 · ${res.commitId}`); refreshAll(); }
  };
  $('btn-bake-graph').onclick = () => {
    const bakeName = `Network_Bake_${String(Object.keys(activeDoc().animationLibrary.clips).length + 1).padStart(2, '0')}`;
    const baked = bakeGraphToClip(state.ikDraft || activeDoc(), {
      clipId: `clip:bake_${Date.now().toString(36)}`,
      name: bakeName,
      fps: 30,
      durationFrames: 60,
      parameters: { speed: state.netSpeed, blend: state.netBlend },
      sourceCommitId: state.journal.selectedId(),
    });
    if (!baked.ok) return setStatus(baked.error?.message || 'Graph Bake 실패');
    const res = state.journal.applyCommands([{ op: 'asset_import_clip', clip: baked.clip }], `Graph Bake → ${bakeName}`);
    if (res.ok) {
      state.clipId = baked.clip.id;
      state.ikDraft = null;
      switchTab('assets');
      setStatus(`Graph Bake 완료 · 새 편집 가능 클립 '${bakeName}' 생성됨 (${res.commitId})`);
    }
  };

  // Events Timeline drag
  const evCanvas = $('events-canvas');
  const frameFromX = (mx, rect) => Math.max(0, Math.min(180, Math.round(((mx - 110) / Math.max(1, rect.width - 128)) * 180)));
  evCanvas.addEventListener('pointerdown', (e) => {
    if (state.journal.reviewId) return;
    const rect = evCanvas.getBoundingClientRect();
    const mx = e.clientX - rect.left, my = e.clientY - rect.top;
    const hit = evHits.find((h) => mx >= h.rx && mx <= h.rx + h.rw && my >= h.ry && my <= h.ry + h.rh);
    if (!hit) return;
    const mode = mx < hit.rx + 10 ? 'start' : mx > hit.rx + hit.rw - 10 ? 'end' : 'move';
    evDrag = { id: hit.id, mode, origStart: hit.start, origEnd: hit.end, start: hit.start, end: hit.end, originF: frameFromX(mx, rect) };
    evCanvas.setPointerCapture(e.pointerId);
  });
  evCanvas.addEventListener('pointermove', (e) => {
    if (!evDrag) return;
    const rect = evCanvas.getBoundingClientRect();
    const curF = frameFromX(e.clientX - rect.left, rect);
    const df = curF - evDrag.originF;
    if (evDrag.mode === 'move') {
      const len = evDrag.origEnd - evDrag.origStart;
      evDrag.start = Math.max(0, Math.min(180 - len, evDrag.origStart + df));
      evDrag.end = evDrag.start + len;
    } else if (evDrag.mode === 'start') {
      evDrag.start = Math.max(0, Math.min(evDrag.origEnd - 1, evDrag.origStart + df));
    } else {
      evDrag.end = Math.max(evDrag.origStart + 1, Math.min(180, evDrag.origEnd + df));
    }
    renderEventsCanvas();
  });
  evCanvas.addEventListener('pointerup', () => {
    if (!evDrag) return;
    const d = evDrag;
    evDrag = null;
    if (d.start !== d.origStart || d.end !== d.origEnd) {
      const res = state.journal.applyCommands([{ op: 'set_event_range', event_id: d.id, start: d.start, end: d.end }], `이벤트 구간 이동 · ${d.id} (${d.start}–${d.end}f)`);
      if (res.ok) { setStatus(`이벤트 커밋 · ${res.commitId}`); refreshAll(); }
    } else {
      renderEventsCanvas();
    }
  });

  // Review Controls
  $('btn-replay').onclick = () => {
    state.replaying = !state.replaying;
    state.replayTimer = 0;
    if (state.replaying) {
      const b = state.journal.branch(state.journal.branchId);
      const path = state.journal.pathTo(b.headId);
      if (path.length > 0) state.journal.review(path[0]);
    }
    refreshAll();
  };
  $('btn-live').onclick = () => { state.replaying = false; state.journal.review(''); refreshAll(); setStatus('Live 편집 모드로 복귀했습니다.'); };
  $('btn-fork').onclick = () => {
    const res = state.journal.fork(state.journal.selectedId(), `분기_${state.journal.selectedId()}`);
    if (res.ok) { setStatus(`새 분기 '${res.branchId}' 생성됨 (원본 이력 보존)`); refreshAll(); }
  };

  // Universal Exporters & Engine Bridge
  $('btn-export-fbx').onclick = async () => {
    const policy = $('export-root-policy').value;
    const fbx = exportAsciiFBX(activeDoc(), state.clipId, state.engineProfileId, policy);
    const digest = await sha256Hex(fbx);
    const fname = `${activeClip().name}_${state.engineProfileId}_${policy}_7400.fbx`;
    downloadText(fname, fbx, 'text/plain;charset=utf-8');
    setStatus(`ASCII FBX 7.4 출력 완료 · ${fname} (${fbx.length.toLocaleString()} B · SHA-256 ${digest.slice(0, 12)}…)`);
  };
  $('btn-export-gltf').onclick = async () => {
    const policy = $('export-root-policy').value;
    const gltf = exportGltf2(activeDoc(), state.clipId, policy);
    const digest = await sha256Hex(gltf);
    const fname = `${activeClip().name}_${policy}.gltf`;
    downloadText(fname, gltf, 'model/gltf+json;charset=utf-8');
    setStatus(`glTF 2.0 출력 완료 · ${fname} (${gltf.length.toLocaleString()} B · SHA-256 ${digest.slice(0, 12)}…)`);
  };
  $('btn-export-json').onclick = async () => {
    const doc = activeDoc();
    const raw = JSON.stringify(doc, null, 2);
    const digest = await sha256Hex(raw);
    const bundle = JSON.stringify({
      provenance: {
        schema: 'playforge.universal-export/v1',
        engineProfile: state.engineProfileId,
        sourceCommitId: state.journal.selectedId(),
        sourceRevision: state.journal.revision,
        sha256: digest,
        exportedAt: new Date().toISOString(),
      },
      document: doc,
    }, null, 2);
    downloadText(`${activeClip().name}.motion.json`, bundle, 'application/json;charset=utf-8');
    setStatus(`Canonical Motion Bundle 출력 완료 · SHA-256 ${digest.slice(0, 12)}…`);
  };
  $('btn-copy-snippet').onclick = async () => {
    const txt = $('adapter-snippet').textContent;
    try { await navigator.clipboard.writeText(txt); setStatus('엔진 연동 어댑터 코드를 클립보드에 복사했습니다.'); }
    catch (_) { setStatus('코드 영역을 직접 선택해 복사하세요.'); }
  };

  // Agent Semantic Command Console
  $('btn-agent-preview').onclick = () => {
    let cmds;
    try { cmds = JSON.parse($('agent-cmd-input').value); }
    catch (e) { $('agent-preview-out').textContent = `JSON 파싱 오류: ${e.message}`; return; }
    const prev = previewCommands(activeDoc(), cmds);
    if (!prev.ok) {
      $('agent-preview-out').textContent = `검증 실패: ${prev.error.code} — ${prev.error.message}`;
      $('btn-agent-apply').disabled = true;
      return;
    }
    state.agentPreview = cmds;
    state.agentPreviewRev = state.journal.revision;
    $('btn-agent-apply').disabled = Boolean(state.journal.reviewId);
    $('agent-preview-out').textContent = `READY TO APPLY (base r${state.journal.revision} · ${prev.changes.length}개 변경)\n` +
      prev.changes.map((c) => `  • ${c.path}: ${JSON.stringify(c.before)} → ${JSON.stringify(c.after)}`).join('\n');
    setStatus(`Agent 변경안 검증 통과 (${prev.changes.length}개 항목) · Apply로 원자 적용 가능`);
  };
  $('btn-agent-apply').onclick = () => {
    if (!state.agentPreview) return;
    const res = state.journal.applyCommands(state.agentPreview, 'Agent Semantic 명령 적용', 'agent', state.agentPreviewRev);
    if (res.ok) {
      state.agentPreview = null;
      $('btn-agent-apply').disabled = true;
      $('agent-preview-out').textContent = `APPLIED ✓ · ${res.commitId} (r${res.revision})`;
      setStatus(`Agent 명령 원자 적용 완료 · ${res.commitId}`);
      refreshAll();
    } else {
      $('agent-preview-out').textContent = `적용 거부: ${res.error.code} — ${res.error.message}`;
    }
  };

  // Session Save / Load & Archive Review Session Preset
  $('btn-save-session').onclick = () => {
    const json = JSON.stringify(state.journal.exportSession(), null, 2);
    downloadText(`PlayForge_Universal_Session_${state.journal.selectedId()}.json`, json, 'application/json;charset=utf-8');
    setStatus('작업 세션 JSON(playforge.motion-journal/v1) 저장 완료');
  };
  $('input-load-session').onchange = async (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    try {
      const data = JSON.parse(await file.text());
      const res = data.commits ? state.journal.loadSession(data) : (state.journal.loadDocument(data.document || data, file.name), { ok: true, commits: 1 });
      if (res.ok) {
        setStatus(`세션 불러오기 완료 · ${file.name} (${res.commits}개 커밋)`);
        refreshAll();
      } else setStatus(res.error?.message || '세션 형식 오류');
    } catch (err) {
      setStatus(`파일 읽기 오류: ${err.message}`);
    }
  };
  $('btn-load-review').onclick = async () => {
    try {
      setStatus('멀티 커밋 검토 세션 로딩 중…');
      const r = await fetch('/api/universal/review-session');
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      const session = await r.json();
      const res = state.journal.loadSession(session);
      if (res.ok) {
        switchTab('review');
        state.showGhost = true;
        $('vp-ghost').classList.add('btn-amber');
        setStatus(`검토 세션 로드 완료 · ${res.commits}개 커밋 (Replay로 제작 과정을 확인하세요)`);
        refreshAll();
      }
    } catch (e) {
      // Fallback: synthesize a crisp 4-step authoring journal directly on the starter document
      state.journal.applyCommands([{ op: 'asset_set_key', clip_id: 'clip:walk', bone_id: 'UpperLeg_L', property: 'rotation', axis: 'x', frame: 20, value: 38, interpolation: 'cubic' }], '01 · 왼다리 스윙 키 보정');
      state.journal.applyCommands([{ op: 'set_node', node_id: 'footik', values: { enabled: true, weight: 1.0, ik_root_bone: 'UpperLeg_L', ik_mid_bone: 'LowerLeg_L', ik_tip_bone: 'Foot_L', ik_target: [0.16, 0.22, 0.28], ik_pole: [0.16, 0.55, 0.72] } }], '02 · Left Foot Two-Bone IK 구성');
      state.journal.applyCommands([{ op: 'set_parameters', values: { speed: 3.4, blend: 0.72 } }], '03 · Agent 질주 파라미터 튜닝', 'agent');
      state.journal.review('c001');
      switchTab('review');
      setStatus('4단계 멀티 커밋 검토 예제 세션 생성 완료 · Replay / Fork로 확인하세요.');
      refreshAll();
    }
  };

  window.addEventListener('resize', () => {
    if (viewport) viewport.resize();
    renderTimeline();
    renderEventsCanvas();
  });
  window.addEventListener('keydown', (e) => {
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'z' && !['INPUT', 'TEXTAREA'].includes(document.activeElement?.tagName)) {
      e.preventDefault();
      if (e.shiftKey) state.journal.redo();
      else state.journal.undo();
      refreshAll();
    }
  });
}

// --- Animation Loop ---
let lastTs = performance.now();
function tick(now) {
  const dt = Math.min(0.1, (now - lastTs) / 1000);
  lastTs = now;
  if (state.journal) {
    if (state.playing) {
      if (state.activeTab === 'network') {
        state.netSeconds = (state.netSeconds + dt) % 2.0;
        updateViewport();
      } else {
        const clip = activeClip();
        if (clip) {
          state.frame += dt * clip.fps;
          if (state.frame > clip.durationFrames) state.frame = clip.loop ? 0 : clip.durationFrames;
          updateViewport();
          renderTimeline();
        }
      }
    }
    if (state.replaying) {
      state.replayTimer += dt;
      if (state.replayTimer >= 1.15) {
        state.replayTimer = 0;
        const b = state.journal.branch(state.journal.branchId);
        const path = state.journal.pathTo(b.headId);
        const idx = path.indexOf(state.journal.selectedId());
        if (idx + 1 < path.length) {
          state.journal.review(path[idx + 1]);
          refreshAll();
        } else {
          state.replaying = false;
          refreshAll();
        }
      }
    }
  }
  requestAnimationFrame(tick);
}

// --- Bootstrap ---
async function boot() {
  viewport = new UniversalViewport3D($('viewport-canvas'), (boneId) => {
    state.boneId = boneId;
    state.selectedKeys = [];
    setStatus(`본 선택: ${boneId}`);
    refreshAll();
  });
  bindUI();
  try {
    const r = await fetch('/api/universal/default-document', { cache: 'no-cache' });
    if (!r.ok) throw new Error(`HTTP ${r.status}`);
    const doc = await r.json();
    state.journal = new MotionJournal(doc);
    state.netSpeed = Number(doc.defaultParameters?.speed ?? 2.2);
    state.netBlend = Number(doc.defaultParameters?.blend ?? 0.65);
    $('net-speed').value = state.netSpeed;
    $('net-speed-val').textContent = state.netSpeed.toFixed(2);
    $('net-blend').value = state.netBlend;
    $('net-blend-val').textContent = state.netBlend.toFixed(2);
    refreshAll();
    setStatus('준비됨 · 엔진 비종속 Universal Motion Studio 로드 완료 (즉시 60 FPS · 모든 엔진 연동 가능)');
  } catch (e) {
    setStatus(`초기 문서 로드 오류: ${e.message}`);
  }
  requestAnimationFrame(tick);
}

boot();
