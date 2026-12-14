(() => {
  'use strict';

  const apiFetch = (url, opts) => (window.sidecar?.fetch ? window.sidecar.fetch(url, opts) : window.fetch(url, opts));

  const state = {
    data: null,
    viewMode: 'single', // 'single' | 'split'
    activeSlotId: 'slot-1',
    selectedFile: 'RallyPlayer.json',
    studioClientId: `web_${Math.random().toString(36).slice(2, 8)}`,
    studioClientName: `Web Studio (${Math.random().toString(36).slice(2, 6)})`,
    throttled: false,
    transportMode: 'SSE',
    slotTab: new Map(), // slotId -> 'graph' | 'events' | 'variables' | 'timeline' | 'internal'
    cameras: new Map(), // slotId -> { yaw, pitch, dist, skel, joints, bbox, tripod }
    dragging: null,
    lastDomSig: '',
    pendingBannerReq: null,
  };

  // --- Shared Binary v2 (0x4D53) DataView Decoder (matches live_link_transport.gd) ---
  function decodePoseV2(buffer) {
    const dv = buffer instanceof DataView ? buffer : new DataView(buffer);
    if (dv.byteLength < 36 || dv.getUint16(0, true) !== 0x4D53 || dv.getUint8(2) !== 2) return null;
    const flags = dv.getUint8(3);
    const quantized = (flags & 1) !== 0;
    const hasGlobal = (flags & 2) !== 0;
    const hasLocal = (flags & 4) !== 0;
    const tick = dv.getUint32(8, true);
    const boneCount = dv.getUint16(12, true);
    const stateLen = dv.getUint16(14, true);
    const posScale = dv.getFloat32(16, true) || 8.0;
    let off = 20;
    const stateName = stateLen > 0 ? new TextDecoder().decode(new Uint8Array(dv.buffer, dv.byteOffset + off, stateLen)) : '';
    off += stateLen;
    const position = [dv.getFloat32(off, true), dv.getFloat32(off + 4, true), dv.getFloat32(off + 8, true)];
    const yaw = dv.getFloat32(off + 12, true);
    off += 16;
    let pose = null;
    if (hasLocal) {
      pose = new Array(boneCount * 7);
      for (let i = 0; i < boneCount; i++) {
        const j = i * 7;
        if (quantized) {
          pose[j] = (dv.getInt16(off, true) / 32767) * posScale;
          pose[j + 1] = (dv.getInt16(off + 2, true) / 32767) * posScale;
          pose[j + 2] = (dv.getInt16(off + 4, true) / 32767) * posScale;
          const maxIdx = dv.getUint8(off + 6);
          const s = 0.7071067811865475;
          const v = [(dv.getInt16(off + 7, true) / 32767) * s, (dv.getInt16(off + 9, true) / 32767) * s, (dv.getInt16(off + 11, true) / 32767) * s];
          const dropped = Math.sqrt(Math.max(0, 1 - (v[0] * v[0] + v[1] * v[1] + v[2] * v[2])));
          let c = 0;
          for (let k = 0; k < 4; k++) pose[j + 3 + k] = k === maxIdx ? dropped : v[c++];
          off += 13;
        } else {
          for (let k = 0; k < 7; k++) pose[j + k] = dv.getFloat32(off + k * 4, true);
          off += 28;
        }
      }
    }
    let global_pose = null;
    if (hasGlobal) {
      global_pose = new Array(boneCount * 3);
      for (let i = 0; i < boneCount; i++) {
        const g = i * 3;
        if (quantized) {
          global_pose[g] = (dv.getInt16(off, true) / 32767) * posScale;
          global_pose[g + 1] = (dv.getInt16(off + 2, true) / 32767) * posScale;
          global_pose[g + 2] = (dv.getInt16(off + 4, true) / 32767) * posScale;
          off += 6;
        } else {
          global_pose[g] = dv.getFloat32(off, true);
          global_pose[g + 1] = dv.getFloat32(off + 4, true);
          global_pose[g + 2] = dv.getFloat32(off + 8, true);
          off += 12;
        }
      }
    }
    return { type: 'frame', tick, state: stateName, position, yaw, pose, global_pose };
  }
  window.__decodeMotionPoseV2 = decodePoseV2;

  function getCam(slotId) {
    if (!state.cameras.has(slotId)) {
      const idx = Math.max(0, Number(String(slotId).replace(/\D+/g, '')) - 1);
      state.cameras.set(slotId, {
        yaw: idx % 2 === 0 ? 0.55 : -0.58,
        pitch: 0.24,
        dist: 3.1,
        skel: true,
        joints: true,
        bbox: true,
        tripod: true,
      });
    }
    return state.cameras.get(slotId);
  }

  function getSlotTab(slotId) {
    return state.slotTab.get(slotId) || 'graph';
  }

  function setStatus(msg) {
    const el = document.getElementById('status-msg');
    if (el) el.textContent = msg;
  }

  async function postJson(path, body) {
    const res = await apiFetch(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body || {}),
    });
    return res.json();
  }

  // --- Real 3D Skeleton Pose Renderer (1:1 Godot Skeleton3D global_pose + boneParents) ---
  function computeBoneWorldPositions(frame, bones) {
    const gp = frame?.global_pose;
    if (Array.isArray(gp) && gp.length >= 3) {
      const count = Math.floor(gp.length / 3);
      const pts = new Array(count);
      for (let i = 0; i < count; i++) {
        const g = i * 3;
        pts[i] = {
          x: Number(gp[g] || 0),
          y: Number(gp[g + 1] || 0),
          z: Number(gp[g + 2] || 0),
          name: bones[i] || `B${i}`,
        };
      }
      return pts;
    }
    const poseArr = frame?.pose;
    const count = Math.floor((poseArr?.length || 0) / 7);
    if (count <= 0) return [];
    const pts = [];
    for (let i = 0; i < count; i++) {
      const j = i * 7;
      pts.push({
        x: Number(poseArr[j] || 0),
        y: Number(poseArr[j + 1] || 0),
        z: Number(poseArr[j + 2] || 0),
        name: bones[i] || `B${i}`,
      });
    }
    return pts;
  }

  function drawViewport(canvas, slot) {
    if (!canvas) return;
    const rect = canvas.getBoundingClientRect();
    const dpr = window.devicePixelRatio || 1;
    const w = Math.max(120, Math.floor(rect.width));
    const h = Math.max(120, Math.floor(rect.height));
    if (canvas.width !== Math.floor(w * dpr) || canvas.height !== Math.floor(h * dpr)) {
      canvas.width = Math.floor(w * dpr);
      canvas.height = Math.floor(h * dpr);
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    const cam = getCam(slot.id);
    const cosY = Math.cos(cam.yaw), sinY = Math.sin(cam.yaw);
    const cosP = Math.cos(cam.pitch), sinP = Math.sin(cam.pitch);

    const frame = slot.lastFrame;
    const pts = (slot.connected && frame && (Array.isArray(frame.global_pose) || Array.isArray(frame.pose)))
      ? computeBoneWorldPositions(frame, slot.bones || [])
      : [];

    // Compute exact skeleton AABB so any rig scale (cm or m) frames cleanly center-viewport
    let minX = -0.5, maxX = 0.5, minY = 0, maxY = 1.75, minZ = -0.5, maxZ = 0.5;
    if (pts.length) {
      minX = 1e9; maxX = -1e9; minY = 1e9; maxY = -1e9; minZ = 1e9; maxZ = -1e9;
      for (const p of pts) {
        minX = Math.min(minX, p.x); maxX = Math.max(maxX, p.x);
        minY = Math.min(minY, p.y); maxY = Math.max(maxY, p.y);
        minZ = Math.min(minZ, p.z); maxZ = Math.max(maxZ, p.z);
      }
    }
    const cx = (minX + maxX) * 0.5;
    const cy = (minY + maxY) * 0.5;
    const cz = (minZ + maxZ) * 0.5;
    const span = Math.max(0.25, maxY - minY, maxX - minX, maxZ - minZ);
    const effDist = span * 1.65 * (cam.dist / 3.1);
    const fov = Math.min(w, h) * 1.18;

    const project = (x, y, z) => {
      const dx = x - cx, dy = y - cy, dz = z - cz;
      const rx = dx * cosY - dz * sinY;
      const rz = dx * sinY + dz * cosY;
      const ry = dy * cosP - rz * sinP;
      const tz = dy * sinP + rz * cosP + effDist;
      if (tz < 0.05) return null;
      return {
        x: w * 0.5 + (rx * fov) / tz,
        y: h * 0.52 - (ry * fov) / tz,
        z: tz,
      };
    };

    // Floor Grid at character feet level (minY)
    const floorY = pts.length ? minY : 0;
    const gridStep = span * 0.35;
    ctx.strokeStyle = 'rgba(72, 108, 152, 0.24)';
    ctx.lineWidth = 1;
    for (let i = -3; i <= 3; i++) {
      const a = project(cx + i * gridStep, floorY, cz - 3 * gridStep);
      const b = project(cx + i * gridStep, floorY, cz + 3 * gridStep);
      if (a && b) { ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y); ctx.stroke(); }
      const c = project(cx - 3 * gridStep, floorY, cz + i * gridStep);
      const d = project(cx + 3 * gridStep, floorY, cz + i * gridStep);
      if (c && d) { ctx.beginPath(); ctx.moveTo(c.x, c.y); ctx.lineTo(d.x, d.y); ctx.stroke(); }
    }

    // World Tripod
    if (cam.tripod) {
      const axisLen = span * 0.28;
      const o = project(cx, floorY, cz);
      const axes = [
        [cx + axisLen, floorY, cz, '#ef5f6a'],
        [cx, floorY + axisLen, cz, '#58e28c'],
        [cx, floorY, cz + axisLen, '#59a6ff'],
      ];
      for (const [ax, ay, az, col] of axes) {
        const p = project(ax, ay, az);
        if (o && p) {
          ctx.strokeStyle = col;
          ctx.lineWidth = 1.6;
          ctx.beginPath();
          ctx.moveTo(o.x, o.y);
          ctx.lineTo(p.x, p.y);
          ctx.stroke();
        }
      }
    }

    if (!pts.length) return;

    if (cam.bbox) {
      const corners = [
        [minX, minY, minZ], [maxX, minY, minZ], [maxX, minY, maxZ], [minX, minY, maxZ],
        [minX, maxY, minZ], [maxX, maxY, minZ], [maxX, maxY, maxZ], [minX, maxY, maxZ],
      ].map(([x, y, z]) => project(x, y, z));
      const boxEdges = [[0,1],[1,2],[2,3],[3,0],[4,5],[5,6],[6,7],[7,4],[0,4],[1,5],[2,6],[3,7]];
      ctx.strokeStyle = 'rgba(75, 215, 175, 0.48)';
      ctx.lineWidth = 1;
      for (const [u, v] of boxEdges) {
        if (corners[u] && corners[v]) {
          ctx.beginPath();
          ctx.moveTo(corners[u].x, corners[u].y);
          ctx.lineTo(corners[v].x, corners[v].y);
          ctx.stroke();
        }
      }
    }

    // Exact 1:1 Skeleton Hierarchy Bones (bone i -> boneParents[i])
    if (cam.skel) {
      const parents = slot.boneParents || [];
      ctx.lineWidth = 2.1;
      for (let i = 0; i < pts.length; i++) {
        const pi = parents[i];
        if (pi === undefined || pi < 0 || pi >= pts.length) continue;
        const a = project(pts[pi].x, pts[pi].y, pts[pi].z);
        const b = project(pts[i].x, pts[i].y, pts[i].z);
        if (!a || !b) continue;
        const isRacquet = pts[i].name.toLowerCase().includes('racquet');
        ctx.strokeStyle = isRacquet ? '#fde578' : '#57dbff';
        ctx.lineWidth = isRacquet ? 2.6 : 2.0;
        ctx.beginPath();
        ctx.moveTo(a.x, a.y);
        ctx.lineTo(b.x, b.y);
        ctx.stroke();
      }
    }

    // Glowing Joint Dots
    if (cam.joints) {
      for (const pt of pts) {
        const p = project(pt.x, pt.y, pt.z);
        if (!p) continue;
        const isRacquet = pt.name.toLowerCase().includes('racquet');
        ctx.fillStyle = isRacquet ? '#fde578' : '#4bd7af';
        ctx.beginPath();
        ctx.arc(p.x, p.y, isRacquet ? 3.5 : 2.1, 0, Math.PI * 2);
        ctx.fill();
      }
    }
  }

  // --- HAT Clip Flow Timeline Renderer ---
  function drawTimeline(canvas, slot) {
    if (!canvas) return;
    const rect = canvas.getBoundingClientRect();
    const dpr = window.devicePixelRatio || 1;
    const w = Math.max(160, Math.floor(rect.width));
    const h = Math.max(120, Math.floor(rect.height));
    if (canvas.width !== Math.floor(w * dpr) || canvas.height !== Math.floor(h * dpr)) {
      canvas.width = Math.floor(w * dpr);
      canvas.height = Math.floor(h * dpr);
    }
    const ctx = canvas.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.fillStyle = '#0b111b';
    ctx.fillRect(0, 0, w, h);

    const frames = slot.timelineFrames || [];
    const total = Math.max(1, frames.length);
    const labelW = 92;
    const trackW = Math.max(40, w - labelW - 8);
    const pxPerFrame = trackW / Math.max(24, total);

    // Header ruler + User Raised Events lane
    ctx.fillStyle = '#121b2a';
    ctx.fillRect(0, 0, w, 34);
    ctx.strokeStyle = '#253852';
    ctx.beginPath(); ctx.moveTo(0, 34); ctx.lineTo(w, 34); ctx.stroke();
    ctx.fillStyle = '#8fa9c7';
    ctx.font = '600 10px Consolas, monospace';
    ctx.fillText('User Events', 6, 25);

    const evs = slot.userEvents || [];
    for (const ev of evs) {
      const relIdx = Math.max(0, ev.frame - Math.max(0, (slot.frameCount || total) - total));
      const x = labelW + Math.min(total - 1, Math.max(0, ev.frame)) * pxPerFrame;
      ctx.fillStyle = '#f99d32';
      ctx.beginPath();
      ctx.moveTo(x, 16); ctx.lineTo(x + 4, 21); ctx.lineTo(x, 26); ctx.lineTo(x - 4, 21);
      ctx.closePath(); ctx.fill();
      ctx.fillStyle = '#ffd399';
      ctx.font = '600 9.5px Consolas, monospace';
      ctx.fillText(ev.name, x + 6, 24);
    }

    if (!frames.length) {
      ctx.fillStyle = '#6f87a4';
      ctx.font = '600 11px "Segoe UI", sans-serif';
      ctx.fillText('PIE Live Link 연결 시 실시간 클립 흐름 바가 스트리밍됩니다.', labelW, 84);
      return;
    }

    // Build State & Clip spans
    const rows = [
      { key: 'sm', label: 'Root SM', color: '#c0edc2', spans: [{ start: 0, end: frames.length, text: 'StateMachine' }] },
      { key: 'state', label: 'Active State', color: '#c0edc2', spans: [] },
      { key: 'clip', label: 'Bound Clip', color: '#aecae9', spans: [] },
      { key: 'trans', label: 'Transition', color: '#f0f0f0', spans: [] },
    ];

    for (let i = 0; i < frames.length; i++) {
      const f = frames[i];
      const pushSpan = (arr, text) => {
        if (!text) return;
        const last = arr[arr.length - 1];
        if (last && last.text === text && last.end === i) last.end = i + 1;
        else arr.push({ start: i, end: i + 1, text });
      };
      pushSpan(rows[1].spans, f.state);
      pushSpan(rows[2].spans, f.clip || f.state);
      if (f.winner) pushSpan(rows[3].spans, f.winner);
    }

    const rowH = 26;
    rows.forEach((r, ri) => {
      const y = 38 + ri * rowH;
      ctx.fillStyle = ri % 2 === 0 ? '#0e1623' : '#111b2a';
      ctx.fillRect(0, y, w, rowH - 2);
      ctx.fillStyle = '#9bb5d3';
      ctx.font = '600 10px "Segoe UI", sans-serif';
      ctx.fillText(r.label, 6, y + 16);

      for (const sp of r.spans) {
        const x = labelW + sp.start * pxPerFrame;
        const bw = Math.max(4, (sp.end - sp.start) * pxPerFrame - 1);
        ctx.fillStyle = r.color;
        ctx.fillRect(x, y + 3, bw, rowH - 8);
        if (bw > 24) {
          ctx.fillStyle = '#0c141f';
          ctx.font = '700 10px Consolas, monospace';
          ctx.fillText(sp.text.slice(0, Math.floor(bw / 6.5)), x + 4, y + 15);
        }
      }
    });

    // Yellow HAT Cursor at latest frame
    const curX = labelW + (frames.length - 1) * pxPerFrame;
    ctx.strokeStyle = '#fde578';
    ctx.lineWidth = 1.6;
    ctx.beginPath();
    ctx.moveTo(curX, 0);
    ctx.lineTo(curX, h);
    ctx.stroke();
  }

  // --- Interactive State Machine Graph SVG ---
  function renderGraphSvg(slot) {
    const graph = slot.graph || { nodes: {}, edges: {} };
    const nodes = Object.entries(graph.nodes || {});
    if (!nodes.length) {
      return '<div class="muted" style="padding:12px">상태머신 노드 없음</div>';
    }
    const activeState = slot.lastFrame?.state || graph.start || '';
    const winner = slot.lastFrame?.winner || '';

    // Layout coordinates (normalize graph pos or arrange on clean grid)
    const coords = new Map();
    let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
    nodes.forEach(([id, nd], idx) => {
      let x = Array.isArray(nd.pos) ? Number(nd.pos[0]) : (idx % 5) * 160;
      let y = Array.isArray(nd.pos) ? Number(nd.pos[1]) : Math.floor(idx / 5) * 90;
      if (!Number.isFinite(x) || !Number.isFinite(y)) {
        x = (idx % 5) * 160; y = Math.floor(idx / 5) * 90;
      }
      coords.set(id, { x, y, name: nd.name || id });
      minX = Math.min(minX, x); maxX = Math.max(maxX, x);
      minY = Math.min(minY, y); maxY = Math.max(maxY, y);
    });
    const spanX = Math.max(200, maxX - minX);
    const spanY = Math.max(140, maxY - minY);
    const padX = 56, padY = 28;
    const vbW = 540, vbH = 220;
    const mapPt = (p) => ({
      x: padX + ((p.x - minX) / spanX) * (vbW - padX * 2),
      y: padY + ((p.y - minY) / spanY) * (vbH - padY * 2),
    });

    const lines = [];
    for (const [eid, e] of Object.entries(graph.edges || {})) {
      if (e.from === '*' || !coords.has(e.from) || !coords.has(e.to)) continue;
      const a = mapPt(coords.get(e.from));
      const b = mapPt(coords.get(e.to));
      const isWin = winner && eid === winner;
      lines.push(
        `<line x1="${a.x.toFixed(1)}" y1="${a.y.toFixed(1)}" x2="${b.x.toFixed(1)}" y2="${b.y.toFixed(1)}" stroke="${isWin ? '#fde578' : 'rgba(116, 165, 224, 0.36)'}" stroke-width="${isWin ? 2.2 : 1.1}" />`
      );
    }

    const boxes = [];
    for (const [id, raw] of coords.entries()) {
      const p = mapPt(raw);
      const isActive = id === activeState;
      const isStart = id === graph.start;
      const fill = isActive ? '#176652' : '#182638';
      const stroke = isActive ? '#5ff5c8' : (isStart ? '#57dbff' : '#334d6e');
      const bw = Math.max(66, Math.min(96, id.length * 6.5 + 16));
      boxes.push(`
        <g class="graph-node" data-slot="${slot.id}" data-state="${id}" style="cursor:pointer">
          <rect x="${(p.x - bw / 2).toFixed(1)}" y="${(p.y - 12).toFixed(1)}" width="${bw}" height="24" rx="5"
                fill="${fill}" stroke="${stroke}" stroke-width="${isActive ? 2 : 1.2}" />
          <text x="${p.x.toFixed(1)}" y="${(p.y + 4).toFixed(1)}" text-anchor="middle"
                fill="${isActive ? '#e9fff7' : '#d5e6fa'}" font-size="10.5" font-weight="${isActive ? '700' : '600'}" font-family="Consolas, monospace">${id}</text>
        </g>
      `);
    }

    return `
      <div class="graph-box">
        <svg class="graph-svg" viewBox="0 0 ${vbW} ${vbH}" preserveAspectRatio="xMidYMid meet">
          ${lines.join('')}
          ${boxes.join('')}
        </svg>
        <div class="graph-hint">상태 노드 클릭 → PIE 이벤트 즉시 발송 (Play&lt;State&gt;)</div>
      </div>
    `;
  }

  function renderPanelBody(slot) {
    const tab = getSlotTab(slot.id);
    const frame = slot.lastFrame || {};
    const activeState = frame.state || slot.graph?.start || '';

    if (tab === 'graph') {
      return renderGraphSvg(slot);
    }

    if (tab === 'events') {
      const evs = slot.events || [];
      const chips = evs.map((e) => {
        const isAct = e.to && e.to === activeState;
        return `<button type="button" class="event-chip ${isAct ? 'active-state' : ''}" data-fire-slot="${slot.id}" data-fire-ev="${e.id}" title="${e.from} → ${e.to}">${e.id}</button>`;
      }).join('');
      return `
        <div class="event-send-row">
          <input class="text-input" id="custom-ev-${slot.id}" placeholder="커스텀 이벤트명 (예: PlaySmash, ReturnPrev)" />
          <button type="button" class="btn sm accent" data-fire-custom="${slot.id}">Send</button>
        </div>
        <div class="event-grid">${chips || '<span class="muted">발송 가능한 이벤트 없음</span>'}</div>
      `;
    }

    if (tab === 'variables') {
      const vars = Object.values(slot.variables || {});
      const rows = vars.map((v) => {
        let ctrl = '';
        if (v.type === 'bool') {
          ctrl = `<label style="display:flex;align-items:center;gap:5px;cursor:pointer">
            <input type="checkbox" data-var-slot="${slot.id}" data-var-id="${v.id}" data-var-type="bool" ${v.value ? 'checked' : ''} />
            <span class="var-type">${v.value ? 'true' : 'false'}</span>
          </label>`;
        } else if (v.type === 'int') {
          ctrl = `<input type="number" step="1" class="var-num" data-var-slot="${slot.id}" data-var-id="${v.id}" data-var-type="int" value="${Number(v.value || 0)}" />`;
        } else {
          const num = Number(v.value ?? 0);
          const min = v.id === 'rally_speed' ? 0.1 : -10;
          const max = v.id === 'rally_speed' ? 3.0 : Math.max(10, Math.ceil(num * 2));
          ctrl = `
            <input type="range" class="var-slider" min="${min}" max="${max}" step="0.05" data-var-slot="${slot.id}" data-var-id="${v.id}" data-var-type="float" value="${num}" />
            <input type="number" step="0.1" class="var-num" data-var-slot="${slot.id}" data-var-id="${v.id}" data-var-type="float" value="${Number(num.toFixed(2))}" />
          `;
        }
        return `
          <div class="var-row">
            <div class="var-meta">
              <div class="var-name">${v.name || v.id}</div>
              <div class="var-type">${v.id} · ${v.type}</div>
            </div>
            <div class="var-ctrl">${ctrl}</div>
          </div>
        `;
      }).join('');

      return `
        <div class="var-add-row">
          <input class="text-input" id="new-var-id-${slot.id}" placeholder="새 변수 ID" />
          <select class="slot-select" style="flex:0 0 68px;min-width:0" id="new-var-type-${slot.id}">
            <option value="float">float</option>
            <option value="int">int</option>
            <option value="bool">bool</option>
          </select>
          <input class="var-num" id="new-var-val-${slot.id}" value="1.0" />
          <button type="button" class="btn sm accent" data-add-var="${slot.id}">+ Add</button>
        </div>
        <div class="var-list">${rows || '<span class="muted">정의된 HAS 변수가 없습니다.</span>'}</div>
      `;
    }

    if (tab === 'timeline') {
      const recLabel = slot.movieLoaded ? '■ Unload Movie' : (slot.recording ? '■ Stop → Movie' : '● Record PIE');
      const recCls = slot.recording ? 'rec-on' : (slot.movieLoaded ? 'active' : '');
      return `
        <div class="timeline-bar">
          <div class="btn-group">
            <button type="button" class="btn sm ${recCls}" data-record-slot="${slot.id}">${recLabel}</button>
            <span class="muted" style="font-size:11px">${slot.movieLoaded ? 'MOVIE MODE' : (slot.recording ? 'RECORDING...' : 'LIVE STREAM')} · ${(slot.timelineFrames || []).length}f</span>
          </div>
          <span class="muted" style="font-family:var(--mono);font-size:10.5px">${activeState || '—'} · ${Number(frame.state_time || 0).toFixed(2)}s</span>
        </div>
        <canvas class="timeline-canvas" id="tl-${slot.id}"></canvas>
      `;
    }

    // Internal State & Snapshot/Restore
    const vel = Array.isArray(frame.velocity) ? frame.velocity.map((n) => Number(n).toFixed(2)).join(', ') : '0, 0, 0';
    const pos = Array.isArray(frame.position) ? frame.position.map((n) => Number(n).toFixed(2)).join(', ') : '0, 0, 0';
    return `
      <div class="state-actions">
        <button type="button" class="btn sm accent" data-snap-slot="${slot.id}">Snapshot</button>
        <button type="button" class="btn sm ${slot.hasSnapshot ? 'active' : ''}" data-restore-slot="${slot.id}" ${slot.hasSnapshot ? '' : 'disabled'}>Restore ${slot.snapshotState ? `(${slot.snapshotState})` : ''}</button>
        <span class="muted" style="font-size:10.5px">HAS Internal State</span>
      </div>
      <table class="kv-table">
        <tr><td>Source</td><td>${slot.connected ? `PIE LIVE · ${slot.subscribedId} (${slot.host}:${slot.port})` : 'Disconnected'}</td></tr>
        <tr><td>Active State</td><td style="color:var(--emerald);font-weight:700">${activeState || '—'}</td></tr>
        <tr><td>Previous State</td><td>${frame.previous_state || '—'}</td></tr>
        <tr><td>Bound Clip</td><td>${frame.clip || '—'} (${Number(frame.state_time || 0).toFixed(2)}s / ${Number(frame.clip_len || 0).toFixed(2)}s)</td></tr>
        <tr><td>Velocity</td><td>[${vel}] m/s</td></tr>
        <tr><td>World Pos</td><td>[${pos}]</td></tr>
        <tr><td>Tick / Rev</td><td>${frame.tick || 0} / rev.${frame.revision || 0} (${slot.fps || 0} Hz)</td></tr>
      </table>
      <div class="log-box">${(slot.logs || []).join('\n') || '대기 중…'}</div>
    `;
  }

  function renderSlotCard(slot, instances) {
    const cam = getCam(slot.id);
    const activeState = slot.lastFrame?.state || (slot.connected ? slot.subscribedId : 'Offline');
    const tab = getSlotTab(slot.id);

    const opts = ['<option value="">PIE: (연결 안 됨 / 로컬)</option>'];
    for (const it of instances) {
      const val = `${it.host}|${it.port}|${it.id}`;
      const sel = slot.connected && slot.port === it.port && slot.subscribedId === it.id ? 'selected' : '';
      opts.push(`<option value="${val}" ${sel}>${it.id} (${it.state || '—'}) @:${it.port}</option>`);
    }

    const tabs = [
      ['graph', 'Graph (G)'],
      ['events', 'Events'],
      ['variables', 'Variables'],
      ['timeline', 'Timeline'],
      ['internal', 'Internal State'],
    ].map(([id, label]) => `<button type="button" class="panel-tab ${tab === id ? 'active' : ''}" data-slot-tab="${slot.id}" data-tab-name="${id}">${label}</button>`).join('');

    return `
      <article class="slot-card ${slot.connected ? 'live' : ''}" data-slot-card="${slot.id}">
        <div class="slot-head">
          <span class="slot-title">${slot.label}</span>
          <select class="slot-select" data-pie-select="${slot.id}">${opts.join('')}</select>
          <button type="button" class="btn sm ${slot.autoAttach ? 'auto-on' : ''}" data-auto-slot="${slot.id}" data-auto-val="${slot.autoAttach ? '1' : '0'}" title="자동 PIE Attach 토글 (기본 활성)">${slot.autoAttach ? 'Auto ✓' : 'Auto'}</button>
          ${slot.connected ? `<button type="button" class="btn sm" data-detach-slot="${slot.id}">Detach</button>` : ''}
          <span class="slot-state-badge ${slot.connected ? 'live' : ''}">${activeState}</span>
        </div>

        <div class="viewport-wrap" data-vp-slot="${slot.id}">
          <canvas class="viewport-canvas" id="vp-${slot.id}"></canvas>
          <div class="viewport-hud">
            <span class="hud-chip ${slot.connected ? '' : 'offline'}">${slot.connected ? `PIE·LIVE · ${slot.subscribedId} · ${activeState}` : 'STANDBY · PIE 미연결'}</span>
            <span class="hud-chip ${slot.connected ? '' : 'offline'}">${slot.connected ? `${(slot.bones || []).length} bones · ${slot.fps || 0}Hz` : 'Auto-Attach ON'}</span>
          </div>
          ${!slot.connected ? `
            <div class="viewport-empty-cta">
              <div class="muted" style="font-size:11.5px">실행 중인 PIE 캐릭터를 자동 탐색 중입니다 (Auto-Attach 활성)</div>
              <div class="cta-actions">
                <button type="button" class="btn sm accent" data-launch="play_rally">▶ Rally On PIE 시작</button>
                <button type="button" class="btn sm" data-launch="demo_pie_multi">▶ PIE + 데스크톱 2×MS</button>
              </div>
            </div>
          ` : ''}
          <div class="viewport-overlay-bar">
            <button type="button" class="ov-pill ${cam.skel ? 'on' : ''}" data-ov-slot="${slot.id}" data-ov-key="skel">Skel</button>
            <button type="button" class="ov-pill ${cam.joints ? 'on' : ''}" data-ov-slot="${slot.id}" data-ov-key="joints">Joints</button>
            <button type="button" class="ov-pill ${cam.bbox ? 'on' : ''}" data-ov-slot="${slot.id}" data-ov-key="bbox">BBox</button>
            <button type="button" class="ov-pill ${cam.tripod ? 'on' : ''}" data-ov-slot="${slot.id}" data-ov-key="tripod">Tripod</button>
          </div>
        </div>

        <div class="panel-tabs">${tabs}</div>
        <div class="panel-body">${renderPanelBody(slot)}</div>
      </article>
    `;
  }

  function buildStructuralSig(data) {
    // Avoid clobbering focused inputs while typing; re-render DOM when structure/state/vars change
    return JSON.stringify({
      viewMode: state.viewMode,
      activeSlotId: state.activeSlotId,
      instances: (data.instances || []).map((i) => `${i.port}:${i.id}:${i.state}`),
      slots: (data.slots || []).map((s) => ({
        id: s.id,
        conn: s.connected,
        sub: s.subscribedId,
        auto: s.autoAttach,
        tab: getSlotTab(s.id),
        st: s.lastFrame?.state || '',
        prev: s.lastFrame?.previous_state || '',
        rec: s.recording,
        mov: s.movieLoaded,
        snap: s.snapshotState,
        vars: Object.entries(s.variables || {}).map(([k, v]) => `${k}=${v.value}`),
        evCount: (s.events || []).length,
        logLast: s.logs?.[s.logs.length - 1] || '',
        tickBucket: getSlotTab(s.id) === 'internal' ? Math.floor((s.frameCount || 0) / 3) : 0,
      })),
    });
  }

  function renderUI(force = false) {
    const data = state.data;
    if (!data) return;

    const slots = data.slots || [];
    if (slots.length && !slots.some((s) => s.id === state.activeSlotId)) {
      state.activeSlotId = slots[0].id;
    }

    // Top PIE status pill
    const pill = document.getElementById('global-pie-pill');
    const pillLabel = document.getElementById('global-pie-label');
    const instCount = (data.instances || []).length;
    const liveSlots = slots.filter((s) => s.connected).length;
    if (instCount > 0 || liveSlots > 0) {
      pill.className = 'pie-pill online';
      pillLabel.textContent = `PIE LIVE · ${instCount} inst / ${liveSlots} linked`;
    } else {
      pill.className = 'pie-pill offline';
      pillLabel.textContent = 'PIE 대기 중 (Auto ✓)';
    }

    // Slot Tabs Bar
    const tabsBar = document.getElementById('slot-tabs-bar');
    tabsBar.innerHTML = slots.map((s) => {
      const act = state.viewMode === 'single' && s.id === state.activeSlotId ? 'active' : '';
      const subLbl = s.connected ? ` · ${s.subscribedId}` : '';
      const closeBtn = slots.length > 1 ? `<span class="tab-close" data-remove-slot="${s.id}" title="슬롯 닫기">✕</span>` : '';
      return `<button type="button" class="slot-tab ${act} ${s.connected ? 'live' : ''}" data-select-slot="${s.id}"><span class="tab-dot"></span><span>${s.label}${subLbl}</span>${closeBtn}</button>`;
    }).join('');

    // QA & Evidence Drawer
    const qaBadge = document.getElementById('qa-summary-badge');
    const qaStatus = document.getElementById('qa-status-text');
    const qaConsole = document.getElementById('qa-console');
    if (data.testRun?.running) {
      qaBadge.className = 'badge warn';
      qaBadge.textContent = 'Running...';
      qaStatus.textContent = '7개 스위트 실행 중...';
      qaConsole.hidden = false;
      qaConsole.textContent = data.testRun.output;
    } else if (data.testRun?.exitCode !== null && data.testRun?.exitCode !== undefined) {
      const ok = data.testRun.exitCode === 0;
      qaBadge.className = `badge ${ok ? 'ok' : 'warn'}`;
      qaBadge.textContent = ok ? 'ALL GREEN' : `EXIT ${data.testRun.exitCode}`;
      qaStatus.textContent = ok ? '7개 스위트 통과' : '일부 실패';
      qaConsole.hidden = false;
      qaConsole.textContent = data.testRun.output;
    } else if (data.testRun?.summary?.suites) {
      const suites = data.testRun.summary.suites;
      let passed = 0;
      let failed = 0;
      for (const s of suites) {
        if (Array.isArray(s.tests)) {
          passed += s.tests.filter((t) => String(t.status || '').toUpperCase() === 'PASS').length;
          failed += s.tests.filter((t) => String(t.status || '').toUpperCase() === 'FAIL').length;
        } else {
          passed += Number(s.pass ?? s.passed ?? 0);
          failed += Number(s.fail ?? s.failed ?? 0);
        }
      }
      qaBadge.className = `badge ${failed === 0 ? 'ok' : 'warn'}`;
      qaBadge.textContent = `${suites.length} Suites · ${passed}/${passed + failed}`;
    }

    const evStrip = document.getElementById('evidence-strip');
    if (evStrip && !evStrip.dataset.loaded && (data.evidence || []).length) {
      evStrip.dataset.loaded = '1';
      evStrip.innerHTML = data.evidence.map((ev) => `
        <div class="ev-card" data-ev-url="${ev.url}" data-ev-title="${ev.title}">
          <img src="${ev.url}" alt="${ev.title}" loading="lazy" />
          <span>${ev.title}</span>
        </div>
      `).join('');
    }

    // Re-render slot cards only when structural signature changes (and not actively typing inside an input)
    const activeEl = document.activeElement;
    const isTyping = activeEl && (activeEl.tagName === 'INPUT' || activeEl.tagName === 'SELECT');
    const sig = buildStructuralSig(data);
    if (force || (!isTyping && sig !== state.lastDomSig)) {
      state.lastDomSig = sig;
      const container = document.getElementById('slots-container');
      container.className = `slots-container ${state.viewMode === 'split' ? 'mode-split' : 'mode-single'}`;
      const visibleSlots = state.viewMode === 'split' ? slots : slots.filter((s) => s.id === state.activeSlotId);
      container.innerHTML = visibleSlots.map((s) => renderSlotCard(s, data.instances || [])).join('');
    }

    // Always redraw live 3D viewports & timelines smoothly every poll tick!
    const visibleSlots = state.viewMode === 'split' ? slots : slots.filter((s) => s.id === state.activeSlotId);
    for (const s of visibleSlots) {
      drawViewport(document.getElementById(`vp-${s.id}`), s);
      if (getSlotTab(s.id) === 'timeline') {
        drawTimeline(document.getElementById(`tl-${s.id}`), s);
      }
    }
  }

  // --- Event Delegation ---
  document.addEventListener('click', async (e) => {
    const t = e.target.closest('[data-remove-slot], [data-select-slot], [data-auto-slot], [data-detach-slot], [data-slot-tab], [data-ov-slot], [data-fire-slot], [data-fire-custom], [data-add-var], [data-record-slot], [data-snap-slot], [data-restore-slot], [data-launch], [data-ev-url], .graph-node');
    if (!t) return;

    if (t.dataset.removeSlot) {
      e.stopPropagation();
      await postJson('/api/slot/remove', { slotId: t.dataset.removeSlot });
      await pollNow(true);
      return;
    }
    if (t.dataset.selectSlot) {
      state.activeSlotId = t.dataset.selectSlot;
      renderUI(true);
      return;
    }
    if (t.dataset.autoSlot) {
      const next = t.dataset.autoVal !== '1';
      await postJson('/api/slot/auto', { slotId: t.dataset.autoSlot, enabled: next });
      setStatus(`${t.dataset.autoSlot} Auto-Attach: ${next ? 'ON ✓' : 'OFF'}`);
      await pollNow(true);
      return;
    }
    if (t.dataset.detachSlot) {
      await postJson('/api/slot/detach', { slotId: t.dataset.detachSlot });
      setStatus(`${t.dataset.detachSlot} PIE 연결 해제`);
      await pollNow(true);
      return;
    }
    if (t.dataset.slotTab) {
      state.slotTab.set(t.dataset.slotTab, t.dataset.tabName);
      renderUI(true);
      return;
    }
    if (t.dataset.ovSlot) {
      const cam = getCam(t.dataset.ovSlot);
      cam[t.dataset.ovKey] = !cam[t.dataset.ovKey];
      renderUI(true);
      return;
    }
    if (t.dataset.fireSlot) {
      const res = await postJson('/api/event', { slotId: t.dataset.fireSlot, event: t.dataset.fireEv });
      setStatus(`PIE 이벤트 발송 [${t.dataset.fireSlot}]: ${t.dataset.fireEv} (${res.ok ? 'OK' : '미연결'})`);
      return;
    }
    if (t.dataset.fireCustom) {
      const inp = document.getElementById(`custom-ev-${t.dataset.fireCustom}`);
      const ev = inp?.value.trim();
      if (!ev) return;
      const res = await postJson('/api/event', { slotId: t.dataset.fireCustom, event: ev });
      if (inp) inp.value = '';
      setStatus(`커스텀 이벤트 발송 [${t.dataset.fireCustom}]: ${ev} (${res.ok ? 'OK' : '미연결'})`);
      return;
    }
    if (t.dataset.addVar) {
      const sid = t.dataset.addVar;
      const vid = document.getElementById(`new-var-id-${sid}`)?.value.trim();
      const vtype = document.getElementById(`new-var-type-${sid}`)?.value || 'float';
      const rawVal = document.getElementById(`new-var-val-${sid}`)?.value;
      if (!vid) return;
      const val = vtype === 'bool' ? (rawVal === 'true' || rawVal === '1') : Number(rawVal || 0);
      await postJson('/api/variable', { slotId: sid, id: vid, type: vtype, value: val });
      setStatus(`PIE 변수 추가/변경 [${sid}]: ${vid} = ${val}`);
      await pollNow(true);
      return;
    }
    if (t.dataset.recordSlot) {
      const res = await postJson('/api/record', { slotId: t.dataset.recordSlot });
      setStatus(res.recording ? 'PIE 라이브 녹화 시작' : (res.movieLoaded ? `Movie 모드 진입 (${res.frames}f)` : '라이브 스트림 복귀'));
      await pollNow(true);
      return;
    }
    if (t.dataset.snapSlot) {
      await postJson('/api/snapshot', { slotId: t.dataset.snapSlot });
      setStatus(`HAS 내부 상태 Snapshot 요청 (${t.dataset.snapSlot})`);
      await pollNow(true);
      return;
    }
    if (t.dataset.restoreSlot) {
      await postJson('/api/restore', { slotId: t.dataset.restoreSlot });
      setStatus(`HAS 내부 상태 Restore 요청 (${t.dataset.restoreSlot})`);
      await pollNow(true);
      return;
    }
    if (t.dataset.launch) {
      const res = await postJson('/api/launch', { action: t.dataset.launch });
      if (t.dataset.launch === 'run_tests') {
        document.getElementById('qa-drawer')?.classList.remove('collapsed');
      }
      setStatus(res.ok ? `실행됨: ${res.label || t.dataset.launch}` : `실행 실패: ${res.error}`);
      await pollNow(true);
      return;
    }
    if (t.dataset.evUrl) {
      const lb = document.getElementById('lightbox');
      document.getElementById('lightbox-title').textContent = t.dataset.evTitle;
      document.getElementById('lightbox-img').src = t.dataset.evUrl;
      lb.hidden = false;
      return;
    }
    if (t.classList.contains('graph-node')) {
      const sid = t.dataset.slot;
      const stName = t.dataset.state;
      const evName = `Play${stName}`;
      const res = await postJson('/api/event', { slotId: sid, event: evName });
      setStatus(`그래프 클릭 이벤트 [${sid}]: ${evName} (${res.ok ? 'OK' : 'PIE 미연결'})`);
    }
  });

  document.addEventListener('change', async (e) => {
    const el = e.target;
    if (el.dataset.pieSelect) {
      const slotId = el.dataset.pieSelect;
      if (!el.value) {
        await postJson('/api/slot/detach', { slotId });
        setStatus(`${slotId} PIE 연결 해제`);
      } else {
        const [host, port, instanceId] = el.value.split('|');
        await postJson('/api/slot/attach', { slotId, host, port: Number(port), instanceId });
        setStatus(`${slotId} → ${instanceId} (@:${port}) 연결 중...`);
      }
      await pollNow(true);
      return;
    }
    if (el.dataset.varSlot) {
      const val = el.dataset.varType === 'bool' ? el.checked : Number(el.value);
      await postJson('/api/variable', { slotId: el.dataset.varSlot, id: el.dataset.varId, type: el.dataset.varType, value: val });
      setStatus(`PIE 변수 변경 [${el.dataset.varSlot}]: ${el.dataset.varId} = ${val}`);
    }
  });

  document.addEventListener('input', async (e) => {
    const el = e.target;
    if (el.classList.contains('var-slider') && el.dataset.varSlot) {
      const numEl = el.parentElement?.querySelector('.var-num');
      if (numEl) numEl.value = Number(el.value).toFixed(2);
      await postJson('/api/variable', { slotId: el.dataset.varSlot, id: el.dataset.varId, type: el.dataset.varType, value: Number(el.value) });
    }
  });

  // Orbit drag & wheel zoom on 3D Viewport Canvas
  document.addEventListener('pointerdown', (e) => {
    const vp = e.target.closest('[data-vp-slot]');
    if (!vp || e.target.closest('button')) return;
    state.dragging = { slotId: vp.dataset.vpSlot, x: e.clientX, y: e.clientY };
  });
  window.addEventListener('pointermove', (e) => {
    if (!state.dragging) return;
    const cam = getCam(state.dragging.slotId);
    cam.yaw -= (e.clientX - state.dragging.x) * 0.012;
    cam.pitch = Math.max(-0.2, Math.min(1.1, cam.pitch + (e.clientY - state.dragging.y) * 0.008));
    state.dragging.x = e.clientX;
    state.dragging.y = e.clientY;
    const slot = state.data?.slots?.find((s) => s.id === state.dragging.slotId);
    if (slot) drawViewport(document.getElementById(`vp-${slot.id}`), slot);
  });
  window.addEventListener('pointerup', () => { state.dragging = null; });
  document.addEventListener('wheel', (e) => {
    const vp = e.target.closest('[data-vp-slot]');
    if (!vp) return;
    e.preventDefault();
    const cam = getCam(vp.dataset.vpSlot);
    cam.dist = Math.max(1.5, Math.min(6.5, cam.dist + Math.sign(e.deltaY) * 0.25));
    const slot = state.data?.slots?.find((s) => s.id === vp.dataset.vpSlot);
    if (slot) drawViewport(document.getElementById(`vp-${slot.id}`), slot);
  }, { passive: false });

  // Topbar controls
  document.getElementById('btn-mode-tabs')?.addEventListener('click', () => {
    state.viewMode = 'single';
    document.getElementById('btn-mode-tabs').classList.add('active');
    document.getElementById('btn-mode-split').classList.remove('active');
    renderUI(true);
  });
  document.getElementById('btn-mode-split')?.addEventListener('click', () => {
    state.viewMode = 'split';
    document.getElementById('btn-mode-split').classList.add('active');
    document.getElementById('btn-mode-tabs').classList.remove('active');
    renderUI(true);
  });
  document.getElementById('btn-add-slot')?.addEventListener('click', async () => {
    const res = await postJson('/api/slot/create', {});
    if (res.slot?.id) state.activeSlotId = res.slot.id;
    setStatus(`새 MotionStudio 슬롯 추가: ${res.slot?.label || ''}`);
    await pollNow(true);
  });
  document.getElementById('qa-drawer-toggle')?.addEventListener('click', () => {
    document.getElementById('qa-drawer').classList.toggle('collapsed');
  });
  document.getElementById('btn-run-tests-2')?.addEventListener('click', async () => {
    await postJson('/api/launch', { action: 'run_tests' });
    setStatus('7개 MotionStudio 회귀 스위트 실행 시작...');
    await pollNow(true);
  });
  document.getElementById('lightbox-close')?.addEventListener('click', () => {
    document.getElementById('lightbox').hidden = true;
  });
  document.getElementById('lightbox')?.addEventListener('click', (e) => {
    if (e.target.id === 'lightbox') e.target.hidden = true;
  });

  // --- Per-File Collab Lock UI Renderer & Actions ---
  function renderLockBar(data) {
    if (!data) return;
    const files = data.files || ['RallyPlayer.json'];
    if (!files.includes(state.selectedFile) && files.length) state.selectedFile = files[0];
    const fileSel = document.getElementById('lock-file-select');
    if (fileSel && fileSel.options.length !== files.length) {
      fileSel.innerHTML = files.map((f) => `<option value="${f}" ${f === state.selectedFile ? 'selected' : ''}>${f}</option>`).join('');
    }
    const summary = (data.locks || []).find((l) => l.file === state.selectedFile) || { locked: false, lock: null, pendingRequest: null };
    const lock = summary.lock;
    const isLocked = Boolean(summary.locked && lock);
    const isMine = isLocked && lock.owner_id === state.studioClientId;

    const pill = document.getElementById('lock-status-pill');
    if (pill) {
      if (isMine) {
        let remTxt = '';
        if (summary.idle_remaining_ms >= 0) {
          const s = Math.ceil(summary.idle_remaining_ms / 1000);
          remTxt = ` · ${String(Math.floor(s / 60)).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`;
        }
        pill.className = 'badge ok';
        pill.textContent = `🔒 WRITER (token=${lock.fencing_token})${remTxt}`;
      } else if (isLocked) {
        pill.className = 'badge warn';
        pill.textContent = `🔒 RO · ${lock.owner_name || lock.owner_id}`;
      } else {
        pill.className = 'badge';
        pill.textContent = '🔓 UNLOCKED';
      }
    }

    const idleSel = document.getElementById('idle-timeout-select');
    if (idleSel && document.activeElement !== idleSel) {
      const targetVal = lock ? (lock.idle_auto_release ? String(Math.round(lock.idle_timeout_sec || 300)) : '0') : (data.lockPolicy?.idleAutoRelease ? String(Math.round(data.lockPolicy.idleTimeoutSec || 300)) : '0');
      if ([...idleSel.options].some((o) => o.value === targetVal)) idleSel.value = targetVal;
    }

    const btnAcq = document.getElementById('btn-lock-acquire');
    const btnExt = document.getElementById('btn-lock-extend');
    const btnRel = document.getElementById('btn-lock-release');
    const btnReq = document.getElementById('btn-lock-request');
    const btnSteal = document.getElementById('btn-lock-steal');
    if (btnAcq) btnAcq.hidden = isLocked;
    if (btnExt) btnExt.hidden = !isMine;
    if (btnRel) btnRel.hidden = !isMine;
    if (btnReq) btnReq.hidden = !isLocked || isMine;
    if (btnSteal) btnSteal.hidden = !isLocked || isMine;

    const banner = document.getElementById('collab-lock-banner');
    const bannerMsg = document.getElementById('collab-banner-msg');
    if (banner && bannerMsg) {
      if (isMine && summary.pendingRequest) {
        state.pendingBannerReq = summary.pendingRequest;
        bannerMsg.textContent = `${summary.pendingRequest.requester_name}님이 '${state.selectedFile}' 잠금 해제를 요청했습니다.`;
        banner.hidden = false;
      } else if (state.pendingBannerReq && (!isMine || !summary.pendingRequest)) {
        state.pendingBannerReq = null;
        banner.hidden = true;
      }
    }

    const trBadge = document.getElementById('transport-badge');
    if (trBadge) {
      trBadge.className = `badge ${state.throttled ? 'warn' : 'ok'}`;
      trBadge.textContent = `${state.transportMode} · ${state.throttled ? '5Hz (백그라운드)' : '30Hz'}`;
    }
  }

  document.getElementById('lock-file-select')?.addEventListener('change', (e) => {
    state.selectedFile = e.target.value;
    renderLockBar(state.data);
  });
  document.getElementById('btn-lock-acquire')?.addEventListener('click', async () => {
    const idleVal = Number(document.getElementById('idle-timeout-select')?.value || 300);
    const out = await postJson('/api/locks/acquire', {
      file: state.selectedFile,
      ownerId: state.studioClientId,
      ownerName: state.studioClientName,
      idleAutoRelease: idleVal > 0,
      idleTimeoutSec: idleVal,
    });
    setStatus(out.ok ? `잠금 획득: ${state.selectedFile} (token=${out.fencing_token})` : `잠금 획득 실패: ${out.error_code}`);
    await pollNow(true);
  });
  document.getElementById('btn-lock-extend')?.addEventListener('click', async () => {
    const out = await postJson('/api/locks/touch', { file: state.selectedFile, ownerId: state.studioClientId });
    setStatus(out.ok ? `잠금 유휴 타이머 연장됨: ${state.selectedFile}` : `연장 실패: ${out.error_code}`);
    await pollNow(true);
  });
  document.getElementById('btn-lock-release')?.addEventListener('click', async () => {
    await postJson('/api/locks/release', { file: state.selectedFile, ownerId: state.studioClientId, reason: 'manual' });
    setStatus(`잠금 해제됨: ${state.selectedFile}`);
    await pollNow(true);
  });
  document.getElementById('btn-lock-request')?.addEventListener('click', async () => {
    const out = await postJson('/api/locks/request-release', {
      file: state.selectedFile,
      requesterId: state.studioClientId,
      requesterName: state.studioClientName,
      reason: '웹 스튜디오 편집 권한 요청',
    });
    setStatus(out.ok ? `해제 요청 전송됨: ${state.selectedFile}` : `요청 실패: ${out.error_code}`);
    await pollNow(true);
  });
  document.getElementById('btn-lock-steal')?.addEventListener('click', async () => {
    const idleVal = Number(document.getElementById('idle-timeout-select')?.value || 300);
    const out = await postJson('/api/locks/force-steal', {
      file: state.selectedFile,
      ownerId: state.studioClientId,
      ownerName: state.studioClientName,
      idleAutoRelease: idleVal > 0,
      idleTimeoutSec: idleVal,
    });
    setStatus(out.ok ? `강제 탈취 완료: ${state.selectedFile} (token=${out.fencing_token})` : `탈취 실패: ${out.error_code}`);
    await pollNow(true);
  });
  document.getElementById('idle-timeout-select')?.addEventListener('change', async (e) => {
    const sec = Number(e.target.value || 0);
    await postJson('/api/locks/config', {
      file: state.selectedFile,
      ownerId: state.studioClientId,
      idleAutoRelease: sec > 0,
      idleTimeoutSec: sec,
    });
    setStatus(`유휴 자동 잠금 해제 설정: ${sec > 0 ? `${Math.round(sec / 60)}분` : '사용 안 함'}`);
    await pollNow(true);
  });
  document.getElementById('btn-banner-accept')?.addEventListener('click', async () => {
    const req = state.pendingBannerReq;
    await postJson('/api/locks/respond-release', {
      file: state.selectedFile,
      requestId: req?.request_id || '',
      ownerId: state.studioClientId,
      accepted: true,
      nextOwnerName: req?.requester_name,
    });
    document.getElementById('collab-lock-banner').hidden = true;
    state.pendingBannerReq = null;
    setStatus('저장 후 잠금을 양보했습니다.');
    await pollNow(true);
  });
  document.getElementById('btn-banner-decline')?.addEventListener('click', async () => {
    const req = state.pendingBannerReq;
    await postJson('/api/locks/respond-release', {
      file: state.selectedFile,
      requestId: req?.request_id || '',
      ownerId: state.studioClientId,
      accepted: false,
    });
    document.getElementById('collab-lock-banner').hidden = true;
    state.pendingBannerReq = null;
    setStatus('잠금 해제 요청을 거절했습니다.');
    await pollNow(true);
  });

  // Visibility-driven auto-throttle (background tab -> 5Hz, pose=none; visible -> 30Hz)
  document.addEventListener('visibilitychange', () => {
    state.throttled = Boolean(document.hidden);
    postJson('/api/slot/stream-config', {
      poseFormat: state.throttled ? 'none' : 'both',
      hz: state.throttled ? 5 : 30,
    }).catch(() => {});
    renderLockBar(state.data);
  });

  let polling = false;
  async function pollNow(forceRender = false) {
    if (polling) return;
    polling = true;
    try {
      const res = await apiFetch('/api/state');
      if (res.ok) {
        state.data = await res.json();
        renderUI(forceRender);
        renderLockBar(state.data);
      }
    } catch {
      // Transient retry on next interval
    } finally {
      polling = false;
    }
  }

  // TransportAdapter: SSE EventSource primary + BroadcastChannel cross-window + Poll fallback
  function startTransportAdapter() {
    if (typeof EventSource !== 'undefined' && !window.sidecar?.conversationId) {
      try {
        const es = new EventSource('/api/events');
        state.transportMode = 'SSE';
        es.addEventListener('state', (ev) => {
          try {
            state.data = JSON.parse(ev.data);
            renderUI(false);
            renderLockBar(state.data);
          } catch { /* ignore */ }
        });
        es.addEventListener('lock_auto_released', (ev) => {
          try {
            const d = JSON.parse(ev.data);
            setStatus(`유휴 자동 잠금 해제 (${d.file}): ${d.previous_owner_name || d.previous_owner_id}`);
            pollNow(true);
          } catch { /* ignore */ }
        });
        es.addEventListener('lock_stolen', (ev) => {
          try {
            const d = JSON.parse(ev.data);
            setStatus(`잠금 강제 탈취 알림 (${d.file}): ${d.new_owner_name} (token=${d.fencing_token})`);
            pollNow(true);
          } catch { /* ignore */ }
        });
        es.onerror = () => {
          state.transportMode = 'POLL';
          renderLockBar(state.data);
        };
      } catch {
        state.transportMode = 'POLL';
      }
    }
    if (typeof BroadcastChannel !== 'undefined') {
      const bc = new BroadcastChannel('playforge-motion-live');
      bc.onmessage = (ev) => {
        if (ev.data?.type === 'lock_sync') pollNow(true);
      };
    }
  }

  pollNow(true);
  startTransportAdapter();
  setInterval(() => {
    if (state.transportMode !== 'SSE' || state.throttled) pollNow(false);
  }, 600);
})();
