/**
 * PlayForge Motion Studio — Pure Canvas 3D Perspective Viewport (Zero Engine Dependency)
 * Renders articulated 3D skeleton, body volumes, Amber parent ghost, bone lines,
 * Two-Bone IK target/pole gizmos, 3D reference grid, and engine-profile axis gizmo at 60 FPS.
 */
import { v3Add, v3Sub, v3Scale, v3Dot, v3Cross, v3Norm, v3Len, convertPointForEngine } from './motion_core.js';

const COL = {
  bgTop: '#0d1920',
  bgBot: '#13242d',
  gridMinor: 'rgba(62, 92, 102, 0.28)',
  gridMajor: 'rgba(92, 134, 142, 0.45)',
  axisX: '#c97d72',
  axisY: '#9ec5a5',
  axisZ: '#73a6c8',
  limb: '#7f9d8c',
  limbStroke: '#22363c',
  joint: '#496e6a',
  selected: '#e7bf78',
  ghost: 'rgba(217, 189, 126, 0.42)',
  ghostStroke: 'rgba(231, 191, 120, 0.72)',
  skelLine: 'rgba(179, 206, 175, 0.85)',
  ikTarget: '#6fe3d0',
  ikPole: '#e7bf78',
  hudText: '#d9e5dc',
  hudMuted: '#90aab0',
};

export class UniversalViewport3D {
  constructor(canvas, onBoneSelected) {
    this.canvas = canvas;
    this.ctx = canvas.getContext('2d');
    this.onBoneSelected = onBoneSelected || (() => {});

    this.yaw = 0.58;
    this.pitch = 0.24;
    this.distance = 3.1;
    this.target = [0, 1.0, 0];

    this.skeleton = null;
    this.world = {};
    this.ghostWorld = {};
    this.ikMarkers = {};
    this.selectedBone = '';
    this.showSkeleton = true;
    this.showGrid = true;
    this.showGhost = false;
    this.hud = {};
    this.engineProfile = { id: 'canonical', shortName: 'Universal RH · Y-Up · m', upAxis: 'Y', handedness: 'RH', unitScale: 1, unitLabel: 'm' };

    this._dragging = false;
    this._panning = false;
    this._moved = false;
    this._lastX = 0;
    this._lastY = 0;
    this._screenJoints = [];

    this._bindEvents();
    this.resize();
  }

  _bindEvents() {
    const c = this.canvas;
    c.addEventListener('contextmenu', (e) => e.preventDefault());
    c.addEventListener('pointerdown', (e) => {
      c.setPointerCapture(e.pointerId);
      this._lastX = e.clientX;
      this._lastY = e.clientY;
      this._moved = false;
      this._panning = e.button === 1 || (e.button === 0 && e.shiftKey);
      this._dragging = true;
    });
    c.addEventListener('pointermove', (e) => {
      if (!this._dragging) return;
      const dx = e.clientX - this._lastX;
      const dy = e.clientY - this._lastY;
      if (Math.hypot(dx, dy) > 2) this._moved = true;
      this._lastX = e.clientX;
      this._lastY = e.clientY;
      if (this._panning) {
        const scale = this.distance * 0.002;
        const cam = this._cameraFrame();
        this.target = v3Add(this.target, v3Scale(cam.right, -dx * scale));
        this.target = v3Add(this.target, v3Scale(cam.up, dy * scale));
      } else {
        this.yaw -= dx * 0.0085;
        this.pitch = Math.max(-1.25, Math.min(1.25, this.pitch + dy * 0.007));
      }
      this.render();
    });
    c.addEventListener('pointerup', (e) => {
      if (this._dragging && !this._moved && e.button === 0) {
        const rect = c.getBoundingClientRect();
        this._pickBone(e.clientX - rect.left, e.clientY - rect.top);
      }
      this._dragging = false;
      this._panning = false;
    });
    c.addEventListener('wheel', (e) => {
      e.preventDefault();
      this.distance = Math.max(1.1, Math.min(10.0, this.distance * (e.deltaY > 0 ? 1.09 : 0.91)));
      this.render();
    }, { passive: false });
  }

  resize() {
    const rect = this.canvas.getBoundingClientRect();
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    const w = Math.max(240, Math.floor(rect.width));
    const h = Math.max(200, Math.floor(rect.height));
    if (this.canvas.width !== Math.floor(w * dpr) || this.canvas.height !== Math.floor(h * dpr)) {
      this.canvas.width = Math.floor(w * dpr);
      this.canvas.height = Math.floor(h * dpr);
    }
    this._w = w;
    this._h = h;
    this._dpr = dpr;
    this.render();
  }

  resetCamera(front = false) {
    this.yaw = front ? 0.0 : 0.58;
    this.pitch = front ? 0.08 : 0.24;
    this.distance = 3.1;
    this.target = [0, 1.0, 0];
    this.render();
  }

  setEngineProfile(profile) {
    this.engineProfile = profile;
    this.render();
  }

  showPose(skeleton, world, selectedBone = '', ghostWorld = {}, ikMarkers = {}, hud = {}) {
    this.skeleton = skeleton;
    this.world = world || {};
    this.selectedBone = selectedBone || '';
    this.ghostWorld = ghostWorld || {};
    this.ikMarkers = ikMarkers || {};
    this.hud = hud || {};
    this.render();
  }

  _cameraFrame() {
    const cp = Math.cos(this.pitch), sp = Math.sin(this.pitch);
    const cy = Math.cos(this.yaw), sy = Math.sin(this.yaw);
    const eye = [
      this.target[0] + this.distance * cp * sy,
      this.target[1] + this.distance * sp,
      this.target[2] + this.distance * cp * cy,
    ];
    const forward = v3Norm(v3Sub(this.target, eye));
    const right = v3Norm(v3Cross(forward, [0, 1, 0]));
    const up = v3Cross(right, forward);
    return { eye, forward, right, up };
  }

  _project(pt, cam) {
    const rel = v3Sub(pt, cam.eye);
    const z = v3Dot(rel, cam.forward);
    if (z <= 0.05) return null;
    const x = v3Dot(rel, cam.right);
    const y = v3Dot(rel, cam.up);
    const fov = 42 * (Math.PI / 180);
    const f = (this._h * 0.5) / Math.tan(fov * 0.5);
    return {
      x: this._w * 0.5 + (x / z) * f,
      y: this._h * 0.5 - (y / z) * f,
      z,
      scale: f / z,
    };
  }

  _pickBone(mx, my) {
    let bestId = '';
    let bestD = 18;
    for (const j of this._screenJoints) {
      const d = Math.hypot(j.x - mx, j.y - my);
      if (d < bestD) {
        bestD = d;
        bestId = j.id;
      }
    }
    if (bestId) this.onBoneSelected(bestId);
  }

  _drawLine3D(ctx, a, b, cam, color, width = 1, dash = null) {
    const pa = this._project(a, cam);
    const pb = this._project(b, cam);
    if (!pa || !pb) return;
    ctx.save();
    ctx.strokeStyle = color;
    ctx.lineWidth = width;
    if (dash) ctx.setLineDash(dash);
    ctx.beginPath();
    ctx.moveTo(pa.x, pa.y);
    ctx.lineTo(pb.x, pb.y);
    ctx.stroke();
    ctx.restore();
  }

  _limbWidth(boneId) {
    const l = boneId.toLowerCase();
    if (l.includes('chest') || l.includes('spine') || l.includes('hips') || l.includes('pelvis')) return 0.13;
    if (l.includes('head')) return 0.105;
    if (l.includes('leg') || l.includes('thigh') || l.includes('calf')) return 0.068;
    if (l.includes('arm') || l.includes('forearm')) return 0.052;
    return 0.04;
  }

  _drawRig(ctx, cam, worldMap, isGhost) {
    if (!this.skeleton || !worldMap || Object.keys(worldMap).length === 0) return;
    const drawItems = [];
    for (const bone of this.skeleton.bones) {
      const wCur = worldMap[bone.id];
      if (!wCur) continue;
      const pCur = this._project(wCur.origin, cam);
      if (!pCur) continue;
      if (!isGhost) this._screenJoints.push({ id: bone.id, x: pCur.x, y: pCur.y });
      if (bone.parentId && worldMap[bone.parentId]) {
        const wPar = worldMap[bone.parentId];
        const pPar = this._project(wPar.origin, cam);
        if (pPar && bone.parentId !== 'Root') {
          drawItems.push({
            kind: 'limb',
            z: (pCur.z + pPar.z) * 0.5,
            a: pPar,
            b: pCur,
            r: this._limbWidth(bone.id) * ((pCur.scale + pPar.scale) * 0.5),
            selected: !isGhost && (bone.id === this.selectedBone || bone.parentId === this.selectedBone),
          });
        }
      }
      const isHead = bone.id.toLowerCase().includes('head');
      drawItems.push({
        kind: isHead ? 'head' : 'joint',
        z: pCur.z,
        p: pCur,
        r: (isHead ? 0.115 : 0.032) * pCur.scale,
        id: bone.id,
        selected: !isGhost && bone.id === this.selectedBone,
      });
    }

    drawItems.sort((a, b) => b.z - a.z);
    for (const it of drawItems) {
      if (it.kind === 'limb') {
        ctx.save();
        ctx.lineCap = 'round';
        ctx.strokeStyle = isGhost ? COL.ghost : (it.selected ? COL.selected : COL.limb);
        ctx.lineWidth = Math.max(3, it.r * 1.45);
        ctx.beginPath();
        ctx.moveTo(it.a.x, it.a.y);
        ctx.lineTo(it.b.x, it.b.y);
        ctx.stroke();
        if (!isGhost) {
          ctx.strokeStyle = 'rgba(220, 240, 226, 0.22)';
          ctx.lineWidth = Math.max(1, it.r * 0.35);
          ctx.stroke();
        }
        ctx.restore();
      } else if (it.kind === 'head') {
        ctx.save();
        ctx.fillStyle = isGhost ? COL.ghost : (it.selected ? COL.selected : '#8eb09b');
        ctx.strokeStyle = isGhost ? COL.ghostStroke : COL.limbStroke;
        ctx.lineWidth = 1.5;
        ctx.beginPath();
        ctx.ellipse(it.p.x, it.p.y - it.r * 0.35, Math.max(5, it.r * 0.85), Math.max(6, it.r * 1.05), 0, 0, Math.PI * 2);
        ctx.fill();
        ctx.stroke();
        ctx.restore();
      } else {
        ctx.save();
        ctx.fillStyle = isGhost ? COL.ghostStroke : (it.selected ? COL.selected : COL.joint);
        ctx.strokeStyle = isGhost ? COL.ghostStroke : '#16282f';
        ctx.lineWidth = it.selected ? 2 : 1;
        ctx.beginPath();
        ctx.arc(it.p.x, it.p.y, Math.max(2.5, Math.min(11, it.r)), 0, Math.PI * 2);
        ctx.fill();
        ctx.stroke();
        ctx.restore();
      }
    }

    if (this.showSkeleton && !isGhost) {
      for (const bone of this.skeleton.bones) {
        if (!bone.parentId || !worldMap[bone.id] || !worldMap[bone.parentId]) continue;
        const sel = bone.id === this.selectedBone || bone.parentId === this.selectedBone;
        this._drawLine3D(ctx, worldMap[bone.parentId].origin, worldMap[bone.id].origin, cam, sel ? COL.selected : COL.skelLine, sel ? 2 : 1.1);
      }
    }
  }

  render() {
    const ctx = this.ctx;
    if (!ctx || !this._w || !this._h) return;
    ctx.save();
    ctx.scale(this._dpr, this._dpr);

    // Background gradient
    const grad = ctx.createLinearGradient(0, 0, 0, this._h);
    grad.addColorStop(0, COL.bgTop);
    grad.addColorStop(1, COL.bgBot);
    ctx.fillStyle = grad;
    ctx.fillRect(0, 0, this._w, this._h);

    const cam = this._cameraFrame();
    this._screenJoints = [];

    // Reference Grid
    if (this.showGrid) {
      for (let i = -8; i <= 8; i++) {
        const off = i * 0.35;
        const c = i === 0 ? COL.gridMajor : (i % 2 === 0 ? COL.gridMajor : COL.gridMinor);
        this._drawLine3D(ctx, [off, 0, -2.8], [off, 0, 2.8], cam, c, i === 0 ? 1.3 : 0.8);
        this._drawLine3D(ctx, [-2.8, 0, off], [2.8, 0, off], cam, c, i === 0 ? 1.3 : 0.8);
      }
      this._drawLine3D(ctx, [0, 0.003, 0], [0.9, 0.003, 0], cam, COL.axisX, 1.8);
      this._drawLine3D(ctx, [0, 0.003, 0], [0, 0.9, 0], cam, COL.axisY, 1.8);
      this._drawLine3D(ctx, [0, 0.003, 0], [0, 0.003, 0.9], cam, COL.axisZ, 1.8);
    }

    // Parent Ghost (Amber)
    if (this.ghostWorld && Object.keys(this.ghostWorld).length > 0) {
      this._drawRig(ctx, cam, this.ghostWorld, true);
    }
    // Live Character Rig (Sage)
    this._drawRig(ctx, cam, this.world, false);

    // Two-Bone IK Gizmos
    for (const m of Object.values(this.ikMarkers || {})) {
      if (!m || !m.target || !m.pole || !m.tip) continue;
      const pT = this._project(m.target, cam);
      const pP = this._project(m.pole, cam);
      const pTip = this._project(m.tip, cam);
      const col = m.clamped ? COL.ikPole : COL.ikTarget;
      if (pT && pTip) {
        this._drawLine3D(ctx, m.tip, m.target, cam, col, 1.4, [4, 3]);
      }
      if (pT) {
        ctx.save();
        ctx.strokeStyle = col;
        ctx.lineWidth = 1.8;
        ctx.beginPath();
        ctx.arc(pT.x, pT.y, 9, 0, Math.PI * 2);
        ctx.stroke();
        ctx.beginPath();
        ctx.moveTo(pT.x - 13, pT.y); ctx.lineTo(pT.x + 13, pT.y);
        ctx.moveTo(pT.x, pT.y - 13); ctx.lineTo(pT.x, pT.y + 13);
        ctx.stroke();
        ctx.fillStyle = col;
        ctx.font = '600 11px ui-monospace, Consolas, monospace';
        const mm = ((m.tip_distance || 0) * 1000).toFixed(1);
        ctx.fillText(`IK TARGET ${mm}mm${m.clamped ? ' (CLAMP)' : ''}`, pT.x + 14, pT.y - 6);
        ctx.restore();
      }
      if (pP) {
        if (this.world[m.root_bone]) {
          this._drawLine3D(ctx, this.world[m.root_bone].origin, m.pole, cam, 'rgba(231,191,120,0.45)', 1, [3, 3]);
        }
        ctx.save();
        ctx.strokeStyle = COL.ikPole;
        ctx.lineWidth = 1.6;
        ctx.beginPath();
        ctx.moveTo(pP.x, pP.y - 7); ctx.lineTo(pP.x + 7, pP.y);
        ctx.lineTo(pP.x, pP.y + 7); ctx.lineTo(pP.x - 7, pP.y);
        ctx.closePath();
        ctx.stroke();
        ctx.fillStyle = COL.ikPole;
        ctx.font = '600 10px ui-monospace, Consolas, monospace';
        ctx.fillText('POLE', pP.x + 10, pP.y + 3);
        ctx.restore();
      }
    }

    // HUD overlay
    ctx.fillStyle = '#b3ceaf';
    ctx.font = '600 11px ui-monospace, Consolas, monospace';
    ctx.fillText(`${this.hud.mode || 'AUTHOR'} / UNIVERSAL 3D VIEWPORT`, 14, 22);
    ctx.fillStyle = COL.hudText;
    ctx.font = '600 14px "Pretendard", "Noto Sans KR", sans-serif';
    ctx.fillText(this.hud.clipName || 'Forge Biped', 14, 42);

    ctx.fillStyle = '#d9bd7e';
    ctx.font = '600 11px ui-monospace, Consolas, monospace';
    const rightBadge = `${this.engineProfile.shortName}`;
    const bw = ctx.measureText(rightBadge).width;
    ctx.fillText(rightBadge, this._w - bw - 14, 22);

    if (this.hud.frame != null) {
      const ft = `${String(Math.round(this.hud.frame)).padStart(3, '0')}f · ${this.hud.fps || 30} FPS`;
      const fw = ctx.measureText(ft).width;
      ctx.fillStyle = COL.hudText;
      ctx.fillText(ft, this._w - fw - 14, 40);
    }

    if (this.selectedBone && this.world[this.selectedBone]) {
      const p = convertPointForEngine(this.world[this.selectedBone].origin, this.engineProfile);
      const u = this.engineProfile.unitLabel;
      ctx.fillStyle = '#e7bf78';
      ctx.font = '600 11px ui-monospace, Consolas, monospace';
      ctx.fillText(`● ${this.selectedBone}  (${p[0].toFixed(2)}, ${p[1].toFixed(2)}, ${p[2].toFixed(2)} ${u})`, 14, this._h - 28);
    }
    ctx.fillStyle = COL.hudMuted;
    ctx.font = '11px ui-monospace, Consolas, monospace';
    const boneCnt = this.skeleton ? this.skeleton.bones.length : 0;
    ctx.fillText(`${boneCnt} BONES · LMB Orbit/Pick · Shift+Drag Pan · Wheel Zoom`, 14, this._h - 11);

    // Mini Orientation Gizmo (bottom-right)
    const gx = this._w - 38, gy = this._h - 38, gr = 20;
    const axes = [
      { v: [1, 0, 0], c: COL.axisX, l: 'X' },
      { v: [0, 1, 0], c: COL.axisY, l: this.engineProfile.upAxis === 'Z' ? 'Z↑' : 'Y↑' },
      { v: [0, 0, 1], c: COL.axisZ, l: this.engineProfile.upAxis === 'Z' ? 'X→' : 'Z' },
    ];
    for (const ax of axes) {
      const sx = v3Dot(ax.v, cam.right) * gr;
      const sy = -v3Dot(ax.v, cam.up) * gr;
      ctx.strokeStyle = ax.c;
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(gx, gy);
      ctx.lineTo(gx + sx, gy + sy);
      ctx.stroke();
      ctx.fillStyle = ax.c;
      ctx.font = '700 9px ui-monospace, monospace';
      ctx.fillText(ax.l, gx + sx * 1.25 - 4, gy + sy * 1.25 + 3);
    }

    ctx.restore();
  }
}
