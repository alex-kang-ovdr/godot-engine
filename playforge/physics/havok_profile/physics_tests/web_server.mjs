#!/usr/bin/env node
/**
 * PlayForge PhysicsTests Live 3D Web Runner & Benchmark Portal
 * Zero-dependency pure Node.js 24 HTTP + RFC 6455 WebSocket server.
 * Spawns isolated PhysicsWebWorker_x64.exe sessions to run all 92 PhysicsTests demos
 * (#00~#91 across 18 categories + CMP16~CMP25) live across:
 *   - Jolt Forge v7-49 MegaScale (AVX2 + FP16 CompactIso + S3-S11D, 664ed5dc)
 *   - Jolt Forge v7-49 Standard (AVX2 + FP32 Exact + S3-S11D, 664ed5dc)
 *   - Jolt Forge Stage 5 / 4B / 3 (ablation live comparison)
 *   - Jolt Stock (Godot 4.7.2 SSE2 baseline ed003ce5)
 *   - Havok 2025.1.1 r1 (hknp)
 *   - Bullet 2.76 (original reference)
 */

import http from 'node:http';
import crypto from 'node:crypto';
import zlib from 'node:zlib';
import fs from 'node:fs';
import path from 'node:path';
import { spawn, execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const PHYSICS_ROOT = path.resolve(__dirname, '..', '..');
const DOCS_HAVOK_DIR = path.join(PHYSICS_ROOT, 'docs');
const WEB_DIR = path.join(__dirname, 'web');
const BIN_DIR_LOCAL = path.join(__dirname, 'bin');
const PREBUILT_DIR = path.join(__dirname, 'prebuilt');
const BIN_DIR = fs.existsSync(path.join(BIN_DIR_LOCAL, 'PhysicsWebWorker_x64.exe'))
  ? BIN_DIR_LOCAL
  : (fs.existsSync(path.join(PREBUILT_DIR, 'PhysicsWebWorker_x64.exe')) ? PREBUILT_DIR : BIN_DIR_LOCAL);
const WORKER_EXE = path.join(BIN_DIR, 'PhysicsWebWorker_x64.exe');
const RESULTS_DIR = path.join(__dirname, 'results');

const PORT = Number(process.env.PHYSICSTESTS_WEB_PORT || process.argv[2] || 18140);
const HOST = process.env.PHYSICSTESTS_WEB_HOST || '127.0.0.1';
const MAX_WORKERS = Number(process.env.PHYSICSTESTS_MAX_WORKERS || 6);
const IDLE_TIMEOUT_MS = 10 * 60 * 1000;

const ENGINE_SPECS = {
  'jolt-forge-mega': {
    id: 'jolt-forge-mega',
    workerEngine: 'jolt-forge',
    profile: 'megascale',
    s4: 31, s5: 63, s6: 63,
    label: 'Jolt Forge v7-49 (MegaScale)',
    shortLabel: 'Forge v7-49 Mega',
    badge: 'AVX2 · MegaScale FP16 · 664ed5dc',
    color: '#06b6d4',
  },
  'jolt-forge-std': {
    id: 'jolt-forge-std',
    workerEngine: 'jolt-forge',
    profile: 'standard',
    s4: 31, s5: 63, s6: 63,
    label: 'Jolt Forge v7-49 (Standard)',
    shortLabel: 'Forge v7-49 Std',
    badge: 'AVX2 · Standard FP32 · 664ed5dc',
    color: '#0ea5e9',
  },
  'havok2025': {
    id: 'havok2025',
    workerEngine: 'havok2025',
    profile: 'default',
    s4: 0, s5: 0, s6: 0,
    label: 'Havok 2025.1.1 r1 (hknp)',
    shortLabel: 'Havok 2025',
    badge: 'hknp · 4-iter Medium',
    color: '#22c55e',
  },
  'jolt-stock': {
    id: 'jolt-stock',
    workerEngine: 'jolt-stock',
    profile: 'default',
    s4: 0, s5: 0, s6: 0,
    label: 'Jolt Stock (Godot 4.7.2)',
    shortLabel: 'Jolt Stock',
    badge: 'ed003ce5 · SSE2 Baseline',
    color: '#3b82f6',
  },
  'bullet276': {
    id: 'bullet276',
    workerEngine: 'bullet276',
    profile: 'default',
    s4: 0, s5: 0, s6: 0,
    label: 'Bullet 2.76 (Original)',
    shortLabel: 'Bullet 2.76',
    badge: 'PhysicsTests Original',
    color: '#ef4444',
  },
  'jolt-forge-s5': {
    id: 'jolt-forge-s5',
    workerEngine: 'jolt-forge',
    profile: 'ablation',
    s4: 31, s5: 63, s6: 0,
    label: 'Jolt Forge (S6 Flags OFF)',
    shortLabel: 'Jolt Forge S6-OFF',
    badge: 'AVX2 + S6 OFF',
    color: '#14b8a6',
  },
  'jolt-forge-s4b': {
    id: 'jolt-forge-s4b',
    workerEngine: 'jolt-forge',
    profile: 'ablation',
    s4: 31, s5: 0, s6: 0,
    label: 'Jolt Forge (S5–6 Flags OFF)',
    shortLabel: 'Jolt Forge S5-6 OFF',
    badge: 'AVX2 + S5–6 OFF',
    color: '#eab308',
  },
  'jolt-forge-s3': {
    id: 'jolt-forge-s3',
    workerEngine: 'jolt-forge',
    profile: 'ablation',
    s4: 0, s5: 0, s6: 0,
    label: 'Jolt Forge (S4–6 Flags OFF)',
    shortLabel: 'Jolt Forge S4-6 OFF',
    badge: 'AVX2 + S4–6 OFF',
    color: '#f59e0b',
  },
};

const QUICK_PRESETS = [
  { id: 'havok-vs-mega', label: 'Havok vs Forge v7-49 Mega', left: 'havok2025', right: 'jolt-forge-mega', desc: 'Havok 2025.1.1 vs Jolt Forge v7-49 MegaScale 실시간 비교' },
  { id: 'havok-vs-std', label: 'Havok vs Forge v7-49 Std', left: 'havok2025', right: 'jolt-forge-std', desc: 'Havok 2025.1.1 vs Jolt Forge v7-49 Standard(FP32 정밀) 비교' },
  { id: 'std-vs-mega', label: 'Std vs MegaScale', left: 'jolt-forge-std', right: 'jolt-forge-mega', desc: 'Standard(FP32) vs MegaScale(FP16 CompactIso) 실시간 Dual-Mode 비교' },
  { id: 'stock-vs-mega', label: 'Stock vs Forge v7-49 Mega', left: 'jolt-stock', right: 'jolt-forge-mega', desc: 'Godot 4.7.2 기본 Jolt vs 최신 Jolt Forge v7-49 MegaScale' },
  { id: 'bullet-vs-mega', label: 'Bullet vs Forge v7-49', left: 'bullet276', right: 'jolt-forge-mega', desc: '원본 Bullet 2.76 vs 최신 Jolt Forge v7-49 MegaScale' },
];

const FEATURED_DEMOS = [
  { id: 90, tag: 'ISM 복셀 S144 낙하', note: '21,319 동적 박스 (~65k 접촉 · v7-49 PW 16T 1.07×, GW 1.38× vs Havok)' },
  { id: 91, tag: 'ISM 복셀 S144 폭파', note: '21,319 박스 낙하 + t=1.5s 방사 폭파 (v7-49 PW 16T 1.09×, GW 1.00×)' },
  { id: 88, tag: 'ISM 복셀 S64 낙하', note: '4,149 동적 박스 중규모 복셀 지형 (v7-49 16T Fast Sweep)' },
  { id: 89, tag: 'ISM 복셀 S64 폭파', note: '4,149 박스 낙하 + t=1.5s 방사 폭파(r=22.4m)' },
  { id: 34, tag: '대규모 스택', note: '10×30 피라미드 4,650 박스 (Wavefront AVX2 + CompactIso)' },
  { id: 41, tag: '대규모 박스', note: '3,200 박스 바스켓 (BroadPhase + Batch Solver)' },
  { id: 46, tag: '컨벡스 메시', note: '1,024 Convex Shapes (GSK+AVX2+DirectHull)' },
  { id: 47, tag: '랜덤 컨벡스', note: '1,024 Random Convex Hulls (실제 메시)' },
  { id: 45, tag: '캡슐 밀집', note: '1,024 캡슐 바스켓 (Analytical Direct Collider)' },
  { id: 50, tag: 'Contract C01', note: 'HeavyBoxes 500:1 CCD 핀치 크러쉬 계약 검증 기준 씬' },
  { id: 60, tag: '트라이앵글 메시', note: 'Uneven Mesh 웰딩 (Enhanced Internal Edge Removal)' },
  { id: 55, tag: '조인트 체인', note: '20×10 Revolute 조인트 체인' },
  { id: 67, tag: '컴파운드', note: '1,024 Compound 형상 낙하' },
  { id: 71, tag: '레이캐스트', note: '1,000 Rays × 100×100 메시 (Simd Raycast vs Triangle)' },
  { id: 75, tag: '팀 프로필 충돌', note: 'TeamProfileCollideTest (RGB 3단 바닥 7.5초 순환 충돌 필터)' },
  { id: 76, tag: '팀 프로필 오버랩', note: 'TeamProfileOverlapTest (채널별 Box Overlap 쿼리 동결)' },
  { id: 77, tag: 'Havok 레그돌 군중', note: '200 Ragdolls (2,200 바디 · 2,000 조인트 · 대규모 군중 솔버)' },
  { id: 78, tag: 'Havok 고속차 레그돌', note: '고속 CCD 차량(1,600kg) + 16계단 24 레그돌 안정성' },
  { id: 79, tag: 'Havok 레이캐스트 차량', note: '64대 4륜 서스펜션 차량 × 3,200-Tri 지형 (256 레이/프레임)' },
  { id: 80, tag: 'Havok 굴절 트럭', note: '16대 10륜 트랙터-트레일러 (192 바디 · 176 조인트 · 험로)' },
  { id: 81, tag: 'Havok 캐릭터 군중', note: '1,024 캡슐 RB 캐릭터 × 4,802-Tri createFlatLand 지형 (1,024 레이/프레임)' },
  { id: 82, tag: 'Havok 계단·밀침 스트레스', note: '4종 계단 + 3종 경사로 + 회전 스위퍼 + 48 RB 캐릭터' },
  { id: 83, tag: 'Havok 연결성 벽 파괴', note: '3종 앵커 벽 720 브릭 (지면 / 좌우 철골 / 상단 보 연결성 BFS + 2차 파쇄)' },
  { id: 84, tag: 'Havok 8층 빌딩 붕괴', note: '608 부재 하중 전달 연결성 그래프 + 대형 레킹볼·과하중 연쇄 붕괴' },
  { id: 85, tag: 'Havok 아치교·보로노이 파쇄', note: '2경간 파괴 아치교 + 4기둥 256 3D ConvexHull 보로노이 파편' },
  { id: 86, tag: 'ISM 복셀 S24 낙하', note: 'ISMProfile Size 24 복셀 지형+나무 629 동적 박스 낙하 (Seed 1337)' },
  { id: 87, tag: 'ISM 복셀 S24 폭파', note: 'ISMProfile Size 24 복셀 629 박스 낙하 + t=1.5s 방사 폭파(r=8.4m)' },
  { id: 2,  tag: 'CMP16 반발 계단', note: 'Varying Restitution 5구체 반발 높이 계단 (Comparison 이동)' },
  { id: 10, tag: 'CMP24 경사면 웰딩', note: 'Sliding Box on Inclined Plane Mesh 웰딩 패리티 (Comparison 이동)' },
  { id: 11, tag: 'CMP25 웨지 웰딩', note: 'Sliding Box on Wedge Welding 웰딩·마찰 결합 패리티 (Comparison 이동)' },
];

// ---------------------------------------------------------------------------
// Load 75-demo catalog + pre-measured 4T/1T benchmark reference metrics
// ---------------------------------------------------------------------------
function parseCsvLine(line) {
  const cols = [];
  let cur = '';
  let inQ = false;
  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (ch === '"') {
      if (inQ && line[i + 1] === '"') { cur += '"'; i++; }
      else inQ = !inQ;
    } else if (ch === ',' && !inQ) {
      cols.push(cur);
      cur = '';
    } else {
      cur += ch;
    }
  }
  cols.push(cur);
  return cols;
}

function readSummaryCsv(csvPath) {
  const map = new Map();
  if (!fs.existsSync(csvPath)) return map;
  const lines = fs.readFileSync(csvPath, 'utf8').split(/\r?\n/).filter(Boolean);
  if (lines.length < 2) return map;
  const header = parseCsvLine(lines[0]);
  const idxOf = (k) => header.indexOf(k);
  const iDemo = idxOf('demo_idx');
  const iCat = idxOf('category');
  const iName = idxOf('demo_name');
  const iEng = idxOf('engine');
  const iFrames = idxOf('frames');
  const iMean = idxOf('mean_ms');
  const iP95 = idxOf('p95_ms');

  for (let r = 1; r < lines.length; r++) {
    const c = parseCsvLine(lines[r]);
    if (c.length <= iMean) continue;
    const id = Number(c[iDemo]);
    if (!Number.isFinite(id)) continue;
    let entry = map.get(id);
    if (!entry) {
      entry = {
        id,
        category: c[iCat],
        name: c[iName],
        maxFrames: Number(c[iFrames]) || 300,
        engines: {},
      };
      map.set(id, entry);
    }
    entry.engines[c[iEng]] = {
      meanMs: Number(c[iMean]),
      p95Ms: Number(c[iP95]),
    };
  }
  return map;
}

function getDashboardHtmlPath() {
  const evidenceDir = process.env.PHYSICSTESTS_EVIDENCE_DIR ? path.resolve(process.env.PHYSICSTESTS_EVIDENCE_DIR) : '';
  if (evidenceDir) {
    const evDash = path.join(evidenceDir, 'full_86tc_table.html');
    if (fs.existsSync(evDash)) return evDash;
  }
  return path.join(DOCS_HAVOK_DIR, 'physicstests_4engine_dashboard.html');
}

function loadLatestV749Refs() {
  const refs = new Map();
  try {
    const dashPath = getDashboardHtmlPath();
    if (!fs.existsSync(dashPath)) return refs;
    const html = fs.readFileSync(dashPath, 'utf8');
    const m = html.match(/const DATA = (\{.*?\});/);
    if (!m) return refs;
    const data = JSON.parse(m[1]);
    const runs = Array.isArray(data?.runs) ? data.runs : [];
    const findLatest = (pred) => {
      for (let i = runs.length - 1; i >= 0; i--) {
        if (pred(runs[i])) return runs[i];
      }
      return null;
    };
    const megaRun = findLatest((r) => String(r?.ver || '').includes('v7-49') && String(r?.ver || '').includes('Mega'))
      || findLatest((r) => String(r?.ver || '').includes('Mega'));
    const stdRun = findLatest((r) => String(r?.ver || '').includes('v7-49') && String(r?.ver || '').includes('Std'))
      || findLatest((r) => String(r?.ver || '').includes('Std'));
    const count = Math.max(megaRun?.tcs?.length || 0, stdRun?.tcs?.length || 0);
    for (let i = 0; i < count; i++) {
      const tm = megaRun?.tcs?.[i];
      const ts = stdRun?.tcs?.[i];
      if (!tm && !ts) continue;
      const gwMegaF = tm ? Number(tm[0]) : null;
      const gwMegaH = tm ? Number(tm[1]) : null;
      const pwMegaF = tm ? Number(tm[2]) : null;
      const pwMegaH = tm ? Number(tm[3]) : null;
      const pwStdF = ts ? Number(ts[2]) : null;
      const pwStdH = ts ? Number(ts[3]) : null;
      const ratioMega = (pwMegaF > 0 && pwMegaH > 0) ? Number((pwMegaH / pwMegaF).toFixed(2)) : null;
      const ratioStd = (pwStdF > 0 && pwStdH > 0) ? Number((pwStdH / pwStdF).toFixed(2)) : null;
      refs.set(i, {
        ver: megaRun?.ver || stdRun?.ver || 'v7-49',
        gwMegaF, gwMegaH,
        pwMegaF, pwMegaH,
        pwStdF,
        ratioMega, ratioStd,
      });
    }
  } catch (err) {
    console.warn('[Catalog] Failed to parse dashboard v7-49 refs:', err.message);
  }
  return refs;
}

function buildDemoCatalog() {
  const csv4t = readSummaryCsv(path.join(RESULTS_DIR, '4t_4pcore', 'summary.csv'));
  const csv1t = readSummaryCsv(path.join(RESULTS_DIR, '1t_pcore', 'summary.csv'));
  const v749Refs = loadLatestV749Refs();
  const featuredMap = new Map(FEATURED_DEMOS.map((f) => [f.id, f]));

  let workerMeta = null;
  if (fs.existsSync(WORKER_EXE)) {
    try {
      const raw = execFileSync(WORKER_EXE, ['--dump-catalog'], {
        cwd: BIN_DIR,
        encoding: 'utf8',
        timeout: 15000,
        maxBuffer: 4 * 1024 * 1024,
      });
      workerMeta = JSON.parse(raw);
    } catch (err) {
      console.warn('[Catalog] --dump-catalog fallback to CSV:', err.message);
    }
  }

  const totalDemos = Math.max(92, Array.isArray(workerMeta) ? workerMeta.length : 92);
  const demos = [];
  for (let i = 0; i < totalDemos; i++) {
    const m = workerMeta?.[i];
    const r4 = csv4t.get(i);
    const r1 = csv1t.get(i);
    const feat = featuredMap.get(i);
    const v749 = v749Refs.get(i) || null;
    const stock4 = r4?.engines['jolt-stock']?.meanMs;
    const forge4 = r4?.engines['jolt-forge']?.meanMs;
    const havok4 = r4?.engines['havok2025']?.meanMs;
    const speedup4 = (stock4 && forge4) ? Number((stock4 / forge4).toFixed(2)) : null;
    const cmpId = (i >= 2 && i <= 11) ? ('CMP' + String(14 + i).padStart(2, '0')) : null;

    demos.push({
      id: i,
      category: m?.category || r4?.category || r1?.category || 'Basic',
      name: m?.name || r4?.name || r1?.name || `Demo #${i}`,
      maxFrames: m?.maxFrames || r4?.maxFrames || r1?.maxFrames || 300,
      bodies: m?.bodies ?? null,
      cmpId,
      featuredTag: feat?.tag || null,
      featuredNote: feat?.note || null,
      refV749: v749,
      ref4t: r4 ? {
        forgeMs: forge4 ?? null,
        stockMs: stock4 ?? null,
        havokMs: havok4 ?? null,
        speedupVsStock: speedup4,
      } : null,
      ref1t: r1 ? {
        forgeMs: r1.engines['jolt-forge']?.meanMs ?? null,
        stockMs: r1.engines['jolt-stock']?.meanMs ?? null,
        havokMs: r1.engines['havok2025']?.meanMs ?? null,
        bulletMs: r1.engines['bullet276']?.meanMs ?? null,
      } : null,
    });
  }
  return demos;
}

const DEMO_CATALOG = buildDemoCatalog();
console.log(`[PhysicsTests Web] Loaded ${DEMO_CATALOG.length} demos from ${fs.existsSync(WORKER_EXE) ? 'PhysicsWebWorker_x64.exe' : 'CSV fallback'}`);

// ---------------------------------------------------------------------------
// Pure Node RFC 6455 WebSocket Implementation
// ---------------------------------------------------------------------------
const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

function encodeWsFrame(opcode, payloadBuf) {
  const len = payloadBuf.length;
  let header;
  if (len < 126) {
    header = Buffer.allocUnsafe(2);
    header[0] = 0x80 | opcode;
    header[1] = len;
  } else if (len < 65536) {
    header = Buffer.allocUnsafe(4);
    header[0] = 0x80 | opcode;
    header[1] = 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.allocUnsafe(10);
    header[0] = 0x80 | opcode;
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  return Buffer.concat([header, payloadBuf]);
}

class WsConnection {
  constructor(socket, head) {
    this.socket = socket;
    this.closed = false;
    this.buf = head && head.length > 0 ? Buffer.from(head) : Buffer.alloc(0);
    this.fragOpcode = 0;
    this.fragChunks = [];
    this.onMessage = null;
    this.onClose = null;

    socket.setNoDelay(true);
    socket.on('data', (chunk) => this._onData(chunk));
    socket.on('error', () => this.close());
    socket.on('close', () => this._emitClose());
    if (this.buf.length > 0) this._drain();
  }

  sendText(str) {
    if (this.closed || this.socket.destroyed) return;
    const payload = Buffer.from(str, 'utf8');
    this.socket.write(encodeWsFrame(0x1, payload));
  }

  sendBinary(buf) {
    if (this.closed || this.socket.destroyed) return;
    this.socket.write(encodeWsFrame(0x2, buf));
  }

  sendPing() {
    if (this.closed || this.socket.destroyed) return;
    this.socket.write(encodeWsFrame(0x9, Buffer.alloc(0)));
  }

  close(code = 1000) {
    if (this.closed) return;
    this.closed = true;
    try {
      const b = Buffer.allocUnsafe(2);
      b.writeUInt16BE(code, 0);
      this.socket.end(encodeWsFrame(0x8, b));
    } catch {}
    this._emitClose();
  }

  _emitClose() {
    this.closed = true;
    if (this.onClose) {
      const fn = this.onClose;
      this.onClose = null;
      fn();
    }
  }

  _onData(chunk) {
    this.buf = this.buf.length === 0 ? chunk : Buffer.concat([this.buf, chunk]);
    this._drain();
  }

  _drain() {
    while (this.buf.length >= 2) {
      const b0 = this.buf[0];
      const b1 = this.buf[1];
      const fin = (b0 & 0x80) !== 0;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let len = b1 & 0x7f;
      let offset = 2;

      if (len === 126) {
        if (this.buf.length < 4) return;
        len = this.buf.readUInt16BE(2);
        offset = 4;
      } else if (len === 127) {
        if (this.buf.length < 10) return;
        const bigLen = this.buf.readBigUInt64BE(2);
        if (bigLen > 262144n) { this.close(1009); return; }
        len = Number(bigLen);
        offset = 10;
      }
      if (len > 262144) { this.close(1009); return; }

      const maskLen = masked ? 4 : 0;
      if (this.buf.length < offset + maskLen + len) return;

      let payload = Buffer.allocUnsafe(len);
      if (masked) {
        const mask = this.buf.subarray(offset, offset + 4);
        const src = this.buf.subarray(offset + 4, offset + 4 + len);
        for (let i = 0; i < len; i++) payload[i] = src[i] ^ mask[i & 3];
      } else {
        this.buf.copy(payload, 0, offset, offset + len);
      }
      this.buf = this.buf.subarray(offset + maskLen + len);

      if (opcode === 0x8) { // Close
        this.close(1000);
        return;
      } else if (opcode === 0x9) { // Ping
        if (!this.closed && !this.socket.destroyed) {
          this.socket.write(encodeWsFrame(0xa, payload));
        }
      } else if (opcode === 0xa) { // Pong
        // no-op
      } else if (opcode === 0x1 || opcode === 0x2) {
        if (fin) {
          if (this.onMessage) this.onMessage(opcode, payload);
        } else {
          this.fragOpcode = opcode;
          this.fragChunks = [payload];
        }
      } else if (opcode === 0x0 && this.fragOpcode) {
        this.fragChunks.push(payload);
        if (fin) {
          const full = Buffer.concat(this.fragChunks);
          const op = this.fragOpcode;
          this.fragOpcode = 0;
          this.fragChunks = [];
          if (this.onMessage) this.onMessage(op, full);
        }
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Per-WebSocket Native Physics Worker Session
// ---------------------------------------------------------------------------
const activeSessions = new Set();
let nextSessionId = 1;

class WorkerSession {
  constructor(ws) {
    this.id = nextSessionId++;
    this.ws = ws;
    this.deflateEnabled = true;
    this.lastActivity = Date.now();
    this.proc = null;
    this.stdoutBuf = Buffer.alloc(0);
    this.destroyed = false;

    activeSessions.add(this);
    if (activeSessions.size > MAX_WORKERS) {
      // Evict oldest session
      const oldest = activeSessions.values().next().value;
      if (oldest && oldest !== this) {
        oldest.ws.sendText(JSON.stringify({ type: 'error', message: '동시 접속 상한으로 오래된 세션이 종료되었습니다. 새로고침해 주세요.' }));
        oldest.destroy();
      }
    }

    this.pingTimer = setInterval(() => {
      if (Date.now() - this.lastActivity > IDLE_TIMEOUT_MS) {
        this.ws.sendText(JSON.stringify({ type: 'error', message: '유휴 시간 초과(10분)로 워커가 종료되었습니다. 다시 시작하려면 새로고침하세요.' }));
        this.destroy();
        return;
      }
      this.ws.sendPing();
    }, 25000);

    this.ws.onMessage = (op, payload) => {
      this.lastActivity = Date.now();
      if (op !== 0x1) return;
      try {
        const msg = JSON.parse(payload.toString('utf8'));
        this._handleClientCmd(msg);
      } catch {}
    };
    this.ws.onClose = () => this.destroy();

    // Send instant init catalog before worker even replies
    this.ws.sendText(JSON.stringify({
      type: 'init',
      sessionId: this.id,
      demos: DEMO_CATALOG,
      engines: Object.values(ENGINE_SPECS),
      presets: QUICK_PRESETS,
      featured: FEATURED_DEMOS,
      commits: {
        forge: '664ed5dc (Godot-Refactoring-Physics · v7-49 MegaScale/Standard)',
        stock: 'ed003ce5 (Godot 4.7.2 Stock · SSE2)',
        havok: 'Havok 2025.1.1 r1 (hknp)',
        bullet: 'Bullet 2.76 (Original PhysicsTests)',
      },
    }));

    this._spawnWorker();
  }

  _spawnWorker() {
    if (!fs.existsSync(WORKER_EXE)) {
      this.ws.sendText(JSON.stringify({ type: 'error', message: 'PhysicsWebWorker_x64.exe 빌드가 없습니다. build.ps1을 먼저 실행하세요.' }));
      return;
    }

    const proc = spawn(WORKER_EXE, [], {
      cwd: BIN_DIR,
      stdio: ['pipe', 'pipe', 'pipe'],
      windowsHide: true,
    });
    this.proc = proc;

    proc.stdout.on('data', (chunk) => {
      this.stdoutBuf = this.stdoutBuf.length === 0 ? chunk : Buffer.concat([this.stdoutBuf, chunk]);
      this._drainWorkerPackets();
    });

    proc.stderr.on('data', (chunk) => {
      const s = chunk.toString('utf8').trim();
      if (s) console.warn(`[Worker#${this.id}] ${s}`);
    });

    proc.on('exit', (code, sig) => {
      if (!this.destroyed && !this.ws.closed) {
        this.ws.sendText(JSON.stringify({
          type: 'error',
          message: `워커 프로세스가 종료되었습니다 (code=${code}, sig=${sig || 'none'}). 데모를 다시 로드하면 자동 복구됩니다.`,
        }));
      }
      this.proc = null;
    });
  }

  _drainWorkerPackets() {
    while (this.stdoutBuf.length >= 5) {
      const payloadLen = this.stdoutBuf.readUInt32LE(0);
      const msgType = this.stdoutBuf[4];
      if (this.stdoutBuf.length < 5 + payloadLen) return;
      const payload = this.stdoutBuf.subarray(5, 5 + payloadLen);
      this.stdoutBuf = this.stdoutBuf.subarray(5 + payloadLen);

      if (this.destroyed || this.ws.closed) return;

      if (msgType === 1) {
        this.ws.sendText(payload.toString('utf8'));
      } else if (msgType === 2 || msgType === 3) {
        let outPayload = payload;
        let flags = 0x00;
        if (this.deflateEnabled && payload.length > 512) {
          const compressed = zlib.deflateRawSync(payload, { level: 1 });
          if (compressed.length < payload.length - 32) {
            outPayload = compressed;
            flags = 0x01;
          }
        }
        const framed = Buffer.allocUnsafe(2 + outPayload.length);
        framed[0] = flags;
        framed[1] = msgType;
        outPayload.copy(framed, 2);
        this.ws.sendBinary(framed);
      }
    }
  }

  _sendLine(line) {
    if (!this.proc || !this.proc.stdin || this.proc.stdin.destroyed) {
      this._spawnWorker();
    }
    if (this.proc && this.proc.stdin && !this.proc.stdin.destroyed) {
      this.proc.stdin.write(line + '\n');
    }
  }

  _handleClientCmd(msg) {
    if (!msg || typeof msg.cmd !== 'string') return;

    if (msg.cmd === 'hello') {
      this.deflateEnabled = msg.deflate !== false;
      return;
    }
    if (msg.cmd === 'ping') {
      this._sendLine('PING');
      return;
    }
    if (msg.cmd === 'reset') {
      this._sendLine('RESET');
      return;
    }
    if (msg.cmd === 'step') {
      const count = Math.max(1, Math.min(4, Math.floor(Number(msg.count) || 1)));
      this._sendLine(`STEP ${count}`);
      return;
    }
    if (msg.cmd === 'explode') {
      const vals = [msg.ox, msg.oy, msg.oz, msg.dx, msg.dy, msg.dz].map(Number);
      if (vals.every(Number.isFinite)) {
        const radius = Number.isFinite(Number(msg.radius)) ? Number(msg.radius) : 18;
        const strength = Number.isFinite(Number(msg.strength)) ? Number(msg.strength) : 28;
        const upward = Number.isFinite(Number(msg.upward)) ? Number(msg.upward) : 9;
        this._sendLine(`EXPLODE ${vals.join(' ')} ${radius} ${strength} ${upward}`);
      }
      return;
    }
    if (msg.cmd === 'load') {
      const demoIdx = Math.floor(Number(msg.demoIdx));
      if (!Number.isFinite(demoIdx) || demoIdx < 0 || demoIdx >= DEMO_CATALOG.length) {
        this.ws.sendText(JSON.stringify({ type: 'error', message: '유효하지 않은 데모 인덱스입니다.' }));
        return;
      }
      const mode = msg.mode === 'single' ? 'single' : 'compare';
      const resolveEngineKey = (k) => (k === 'jolt-forge-s6' ? 'jolt-forge-mega' : k);
      const leftSpec = ENGINE_SPECS[resolveEngineKey(msg.left)] || ENGINE_SPECS['havok2025'];
      const rightSpec = ENGINE_SPECS[resolveEngineKey(msg.right)] || ENGINE_SPECS['jolt-forge-mega'];
      const reqT = Math.floor(Number(msg.threads));
      const threads = [1, 4, 8, 12, 16].includes(reqT) ? reqT : 4;
      const sleep = msg.sleep ? 1 : 0;
      const joltVel = Math.max(1, Math.min(32, Math.floor(Number(msg.joltVel) || 10)));
      const joltPos = Math.max(1, Math.min(16, Math.floor(Number(msg.joltPos) || 2)));
      const havokIters = Math.max(1, Math.min(16, Math.floor(Number(msg.havokIters) || 4)));

      this._sendLine(
        `LOAD ${demoIdx} ${mode} ` +
        `${leftSpec.workerEngine} ${leftSpec.s4} ${leftSpec.s5} ${leftSpec.s6} ` +
        `${rightSpec.workerEngine} ${rightSpec.s4} ${rightSpec.s5} ${rightSpec.s6} ` +
        `${threads} ${sleep} ${joltVel} ${joltPos} ${havokIters} ` +
        `${leftSpec.profile || 'default'} ${rightSpec.profile || 'default'}`
      );
    }
  }

  destroy() {
    if (this.destroyed) return;
    this.destroyed = true;
    clearInterval(this.pingTimer);
    activeSessions.delete(this);
    if (this.proc) {
      try { this.proc.stdin.write('QUIT\n'); } catch {}
      const p = this.proc;
      setTimeout(() => { try { p.kill('SIGKILL'); } catch {} }, 400);
      this.proc = null;
    }
    this.ws.close(1000);
  }
}

// ---------------------------------------------------------------------------
// HTTP Server (Live Runner + Docs/Dashboard/Lecture Unified Portal)
// ---------------------------------------------------------------------------
const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.csv': 'text/csv; charset=utf-8',
  '.md': 'text/markdown; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.ico': 'image/x-icon',
  '.apk': 'application/vnd.android.package-archive',
};

function serveFile(res, filePath) {
  if (!fs.existsSync(filePath) || !fs.statSync(filePath).isFile()) {
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not Found');
    return;
  }
  const ext = path.extname(filePath).toLowerCase();
  res.writeHead(200, {
    'Content-Type': MIME[ext] || 'application/octet-stream',
    'Cache-Control': 'no-store',
  });
  fs.createReadStream(filePath).pipe(res);
}

const server = http.createServer((req, res) => {
  const u = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);
  const p = u.pathname;

  if (p === '/api/health') {
    res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(JSON.stringify({
      ok: true,
      workerExists: fs.existsSync(WORKER_EXE),
      activeWorkers: activeSessions.size,
      maxWorkers: MAX_WORKERS,
      demoCount: DEMO_CATALOG.length,
      forgeVersion: 'v7-49',
      forgeCommit: '664ed5dc',
      stockCommit: 'ed003ce5',
      contracts: '13/13 PASS (NaN=0)',
      comparisonCount: 25,
    }));
    return;
  }

  if (p === '/api/catalog') {
    res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(JSON.stringify({ demos: DEMO_CATALOG, engines: Object.values(ENGINE_SPECS), presets: QUICK_PRESETS }));
    return;
  }

  if (p === '/' || p === '/live' || p === '/index.html') {
    serveFile(res, path.join(WEB_DIR, 'index.html'));
    return;
  }
  if (p === '/dashboard' || p === '/physicstests_4engine_dashboard.html') {
    serveFile(res, getDashboardHtmlPath());
    return;
  }
  if (p === '/lecture' || p === '/physics_optimization_lecture_note.html') {
    serveFile(res, path.join(DOCS_HAVOK_DIR, 'physics_optimization_lecture_note.html'));
    return;
  }

  const evidenceDir = process.env.PHYSICSTESTS_EVIDENCE_DIR ? path.resolve(process.env.PHYSICSTESTS_EVIDENCE_DIR) : '';
  if (evidenceDir && (p === '/comparison' || p.startsWith('/comparison/'))) {
    const sub = p === '/comparison' || p === '/comparison/' ? 'comparison_manifest.json' : p.slice('/comparison/'.length);
    if (!sub.includes('..') && !sub.includes('\\')) {
      const cmpDir = path.join(evidenceDir, 'comparison');
      const target = path.resolve(cmpDir, sub);
      if (target.startsWith(cmpDir) && fs.existsSync(target) && fs.statSync(target).isFile()) {
        serveFile(res, target);
        return;
      }
    }
  }
  if (evidenceDir && (p === '/evidence' || p.startsWith('/evidence/'))) {
    const sub = p === '/evidence' || p === '/evidence/' ? 'index.html' : p.slice('/evidence/'.length);
    if (!sub.includes('..') && !sub.includes('\\')) {
      const target = path.resolve(evidenceDir, sub);
      if (target.startsWith(evidenceDir) && fs.existsSync(target) && fs.statSync(target).isFile()) {
        serveFile(res, target);
        return;
      }
    }
  }

  // Safe static files under docs/havok or web/
  const cleanRel = p.replace(/^\/+/, '');
  if (!cleanRel.includes('..') && !cleanRel.includes('\\')) {
    const inWeb = path.join(WEB_DIR, cleanRel);
    if (inWeb.startsWith(WEB_DIR) && fs.existsSync(inWeb) && fs.statSync(inWeb).isFile()) {
      serveFile(res, inWeb);
      return;
    }
    const inDocs = path.join(DOCS_HAVOK_DIR, cleanRel);
    if (inDocs.startsWith(DOCS_HAVOK_DIR) && fs.existsSync(inDocs) && fs.statSync(inDocs).isFile()) {
      serveFile(res, inDocs);
      return;
    }
  }

  res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
  res.end('Not Found');
});

server.on('upgrade', (req, socket, head) => {
  const u = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);
  if (u.pathname !== '/ws') {
    socket.write('HTTP/1.1 404 Not Found\r\n\r\n');
    socket.destroy();
    return;
  }
  const key = req.headers['sec-websocket-key'];
  if (!key) {
    socket.write('HTTP/1.1 400 Bad Request\r\n\r\n');
    socket.destroy();
    return;
  }
  const accept = crypto.createHash('sha1').update(key + WS_GUID).digest('base64');
  socket.write(
    'HTTP/1.1 101 Switching Protocols\r\n' +
    'Upgrade: websocket\r\n' +
    'Connection: Upgrade\r\n' +
    `Sec-WebSocket-Accept: ${accept}\r\n\r\n`
  );
  const ws = new WsConnection(socket, head);
  new WorkerSession(ws);
});

server.listen(PORT, HOST, () => {
  console.log(`[PhysicsTests Web] Listening on http://${HOST}:${PORT}/`);
  console.log(`[PhysicsTests Web] Live 3D Runner:  http://${HOST}:${PORT}/`);
  console.log(`[PhysicsTests Web] 4-Engine Report: http://${HOST}:${PORT}/dashboard`);
  console.log(`[PhysicsTests Web] Lecture Note:    http://${HOST}:${PORT}/lecture`);
});

process.on('SIGINT', () => {
  for (const s of [...activeSessions]) s.destroy();
  server.close(() => process.exit(0));
});
process.on('SIGTERM', () => {
  for (const s of [...activeSessions]) s.destroy();
  server.close(() => process.exit(0));
});
