/**
 * Forge Motion Studio — Real-Time Multi-Instance PIE Live Link TCP Bridge (Node.js)
 *
 * Discovers running Godot PIE sessions from `%APPDATA%/Godot/app_userdata/.../motion_studio_live/*.json`
 * and manages N independent concurrent TCP NDJSON connections (one per Web Studio slot) so multiple
 * MotionStudio views inside the Antigravity Sidebar can monitor, raise events on, edit typed variables on,
 * snapshot/restore, and record live timelines from multiple PIE characters simultaneously.
 */

import net from 'node:net';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { spawn } from 'node:child_process';

const MAX_LIVE_FRAMES = 240;
const STALE_SESSION_SEC = 12.0;
const BIN2_MAGIC = 0x4D53;
const BIN2_VERSION = 2;

export function decodePoseV2(buffer) {
  const u8 = buffer instanceof Uint8Array ? buffer : new Uint8Array(buffer);
  if (u8.byteLength < 36) return null;
  const dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);
  const magic = dv.getUint16(0, true);
  const ver = dv.getUint8(2);
  if (magic !== BIN2_MAGIC || ver !== BIN2_VERSION) return null;
  const flags = dv.getUint8(3);
  const quantized = (flags & 1) !== 0;
  const hasGlobal = (flags & 2) !== 0;
  const hasLocal = (flags & 4) !== 0;
  const instanceHash = dv.getUint32(4, true);
  const tick = dv.getUint32(8, true);
  const boneCount = dv.getUint16(12, true);
  const stateLen = dv.getUint16(14, true);
  const posScale = dv.getFloat32(16, true) || 8.0;
  let off = 20;
  const state = stateLen > 0 ? new TextDecoder().decode(u8.subarray(off, off + stateLen)) : '';
  off += stateLen;
  const position = [
    dv.getFloat32(off, true),
    dv.getFloat32(off + 4, true),
    dv.getFloat32(off + 8, true),
  ];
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
        const v = [
          (dv.getInt16(off + 7, true) / 32767) * s,
          (dv.getInt16(off + 9, true) / 32767) * s,
          (dv.getInt16(off + 11, true) / 32767) * s,
        ];
        const sumSq = v[0] * v[0] + v[1] * v[1] + v[2] * v[2];
        const dropped = Math.sqrt(Math.max(0, 1 - sumSq));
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

  return { type: 'frame', codec: quantized ? 'bin2_i16' : 'bin2_f32', instanceHash, tick, boneCount, state, position, yaw, pose, global_pose };
}

function getGodotUserDataRoots() {
  const roots = [];
  if (process.platform === 'win32') {
    const appData = process.env.APPDATA || path.join(os.homedir(), 'AppData', 'Roaming');
    roots.push(path.join(appData, 'Godot', 'app_userdata'));
  } else if (process.platform === 'darwin') {
    roots.push(path.join(os.homedir(), 'Library', 'Application Support', 'Godot', 'app_userdata'));
  } else {
    roots.push(path.join(os.homedir(), '.local', 'share', 'godot', 'app_userdata'));
  }
  return roots;
}

export function discoverPieSessions() {
  const sessions = [];
  const nowSec = Date.now() / 1000;
  for (const base of getGodotUserDataRoots()) {
    if (!fs.existsSync(base)) continue;
    let projectDirs;
    try {
      projectDirs = fs.readdirSync(base, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const ent of projectDirs) {
      if (!ent.isDirectory()) continue;
      const liveDir = path.join(base, ent.name, 'motion_studio_live');
      if (!fs.existsSync(liveDir)) continue;
      let files;
      try {
        files = fs.readdirSync(liveDir);
      } catch {
        continue;
      }
      for (const fname of files) {
        if (!fname.endsWith('.json')) continue;
        const full = path.join(liveDir, fname);
        try {
          const parsed = JSON.parse(fs.readFileSync(full, 'utf-8'));
          if (!parsed || typeof parsed !== 'object' || !parsed.port) continue;
          if (parsed.test_only === true && process.env.FORGE_INCLUDE_TEST_PIE !== '1') continue;
          const age = nowSec - Number(parsed.updated_ms || 0);
          if (age > STALE_SESSION_SEC) continue;
          sessions.push({
            session_id: String(parsed.session_id || fname),
            pid: Number(parsed.pid || 0),
            port: Number(parsed.port || 0),
            host: '127.0.0.1',
            scene: String(parsed.scene || 'PIE'),
            title: String(parsed.title || ent.name),
            updated_ms: Number(parsed.updated_ms || 0),
            age_sec: Number(age.toFixed(2)),
            instances: Array.isArray(parsed.instances) ? parsed.instances : [],
          });
        } catch {
          // Ignore half-written tmp/corrupt files
        }
      }
    }
  }
  sessions.sort((a, b) => a.port - b.port || a.pid - b.pid);
  return sessions;
}

function loadFallbackRallyGraph(motionStudioRoot) {
  const histPath = path.join(motionStudioRoot, 'Maps', 'History', 'RallyPlayer.json');
  const graph = {
    start: 'Ready',
    start_mode: 'default',
    revision: 0,
    nodes: {},
    edges: {},
    variables: {
      rally_speed: { name: 'Rally Anim Speed', type: 'float', value: 1.0 },
      serve_power: { name: 'Serve Power', type: 'float', value: 1.0 },
      auto_ai: { name: 'Auto AI', type: 'bool', value: false },
    },
  };
  if (!fs.existsSync(histPath)) return graph;
  try {
    const raw = JSON.parse(fs.readFileSync(histPath, 'utf-8'));
    const steps = Array.isArray(raw.steps) ? raw.steps : [];
    for (const s of steps) {
      if (s.tool !== 'map_graph' || !s.arguments) continue;
      const a = s.arguments;
      if (a.op === 'add' && a.id) {
        graph.nodes[a.id] = {
          id: a.id,
          name: a.name || a.id,
          pos: Array.isArray(a.pos) ? a.pos : [0, 0],
        };
      } else if (a.op === 'link' && a.id) {
        graph.edges[a.id] = {
          id: a.id,
          from: a.from || '*',
          to: a.to || '',
          when: a.when || 'event',
          priority: Number(a.priority || 0),
          blend: Number(a.blend || 0.15),
        };
      } else if (a.op === 'start' && a.id) {
        graph.start = a.id;
      } else if (a.op === 'variable' && a.id) {
        graph.variables[a.id] = {
          name: a.name || a.id,
          type: a.type || (typeof a.value === 'boolean' ? 'bool' : 'float'),
          value: a.value,
        };
      }
      graph.revision++;
    }
  } catch {
    // Fallback empty graph
  }
  return graph;
}

class StudioSlot {
  constructor(id, label, preferredTarget = '') {
    this.id = id;
    this.label = label;
    this.preferredTarget = preferredTarget;
    this.autoAttach = true;
    this.host = '127.0.0.1';
    this.port = 0;
    this.subscribedId = '';
    this.subscribedName = '';
    this.connected = false;
    this.connecting = false;
    this.socket = null;
    this.recvBuf = '';
    this.detail = null;
    this.lastFrame = null;
    this.frameCount = 0;
    this.fps = 0;
    this._fpsWindowCount = 0;
    this._fpsWindowStart = Date.now();
    this.liveFrames = [];
    this.userEvents = [];
    this.recording = false;
    this.recordedFrames = [];
    this.movieLoaded = false;
    this.snapshot = null;
    this.logs = [];
    this.lastConnectAttemptMs = 0;
    this.poseFormat = 'both';
    this.streamHz = 30;
    this.encoding = 'json';
    this.onMessage = null;
  }

  log(msg) {
    const ts = new Date().toTimeString().slice(0, 8);
    this.logs.push(`[${ts}] ${msg}`);
    if (this.logs.length > 60) this.logs.shift();
  }

  setStreamConfig({ poseFormat, hz, encoding } = {}) {
    if (poseFormat) this.poseFormat = String(poseFormat);
    if (hz !== undefined) this.streamHz = Math.max(1, Math.min(60, Number(hz) || 30));
    if (encoding) this.encoding = String(encoding);
    if (!this.connected || !this.subscribedId) return false;
    return this._send({
      cmd: 'subscribe',
      instance_id: this.subscribedId,
      include_pose: this.poseFormat !== 'none',
      pose_format: this.poseFormat,
      hz: this.streamHz,
      encoding: this.encoding,
    });
  }

  _send(msg) {
    if (!this.socket || this.socket.destroyed || !this.connected) return false;
    try {
      this.socket.write(JSON.stringify(msg) + '\n');
      return true;
    } catch {
      return false;
    }
  }

  attach(host, port, instanceId) {
    this.lastConnectAttemptMs = Date.now();
    if (this.connected && this.host === host && this.port === port) {
      this.subscribedId = instanceId;
      this.lastFrame = null;
      this.liveFrames = [];
      this.userEvents = [];
      this.frameCount = 0;
      this.log(`Switch subscribe -> ${instanceId} @ ${host}:${port}`);
      return this._send({ cmd: 'subscribe', instance_id: instanceId, include_pose: true });
    }
    this.disconnect(false);
    this.host = host || '127.0.0.1';
    this.port = Number(port);
    this.subscribedId = instanceId;
    this.connecting = true;
    this.log(`Connecting ${instanceId} @ ${this.host}:${this.port}...`);

    const sock = net.createConnection({ host: this.host, port: this.port });
    sock.setNoDelay(true);
    this.socket = sock;

    sock.on('connect', () => {
      if (this.socket !== sock) return;
      this.connected = true;
      this.connecting = false;
      this._send({ cmd: 'hello', studio_id: `ForgeWebStudio_${this.id}` });
    });

    sock.on('data', (chunk) => {
      if (this.socket !== sock) return;
      this.recvBuf += chunk.toString('utf-8');
      let nl;
      while ((nl = this.recvBuf.indexOf('\n')) >= 0) {
        const line = this.recvBuf.slice(0, nl).trim();
        this.recvBuf = this.recvBuf.slice(nl + 1);
        if (!line) continue;
        try {
          this._handleMessage(JSON.parse(line));
        } catch {
          // Ignore malformed line
        }
      }
    });

    const onDrop = (reason) => {
      if (this.socket !== sock) return;
      const was = this.connected;
      this.connected = false;
      this.connecting = false;
      this.socket = null;
      this.recvBuf = '';
      if (was) this.log(`Disconnected (${reason})`);
    };
    sock.on('error', (err) => onDrop(err.code || err.message));
    sock.on('close', () => onDrop('closed'));
    return true;
  }

  disconnect(clearTarget = false) {
    if (this.socket) {
      try {
        if (this.connected) this._send({ cmd: 'unsubscribe' });
        this.socket.destroy();
      } catch {
        // Ignore
      }
    }
    this.socket = null;
    this.connected = false;
    this.connecting = false;
    this.recvBuf = '';
    this.subscribedId = '';
    this.subscribedName = '';
    this.detail = null;
    this.lastFrame = null;
    this.fps = 0;
    if (clearTarget) this.preferredTarget = '';
  }

  _handleMessage(msg) {
    const t = String(msg.type || '');
    if (t === 'welcome') {
      if (this.subscribedId) {
        this._send({
          cmd: 'subscribe',
          instance_id: this.subscribedId,
          include_pose: this.poseFormat !== 'none',
          pose_format: this.poseFormat,
          hz: this.streamHz,
          encoding: this.encoding,
        });
      }
    } else if (t === 'instance_detail') {
      this.detail = msg;
      this.subscribedId = String(msg.instance_id || this.subscribedId);
      this.subscribedName = String(msg.name || this.subscribedId);
      this.liveFrames = [];
      this.userEvents = [];
      this.log(`Subscribed ${this.subscribedId} (${(msg.bones || []).length} bones)`);
    } else if (t === 'frame') {
      if (this.subscribedId && msg.instance_id && msg.instance_id !== this.subscribedId) return;
      this.lastFrame = msg;
      this.frameCount++;
      this._fpsWindowCount++;
      const now = Date.now();
      if (now - this._fpsWindowStart >= 1000) {
        this.fps = Math.round((this._fpsWindowCount * 1000) / Math.max(1, now - this._fpsWindowStart));
        this._fpsWindowCount = 0;
        this._fpsWindowStart = now;
      }
      const compact = {
        tick: Number(msg.tick || this.frameCount),
        state: String(msg.state || ''),
        clip: String(msg.clip || msg.state || ''),
        state_time: Number(msg.state_time || 0),
        clip_len: Number(msg.clip_len || 0),
        winner: String(msg.winner || ''),
        event: String(msg.event || ''),
        emitted_events: Array.isArray(msg.emitted_events) ? msg.emitted_events : [],
      };
      if (this.recording) {
        this.recordedFrames.push(compact);
        if (this.recordedFrames.length > 900) this.recordedFrames.shift();
      }
      this.liveFrames.push(compact);
      if (this.liveFrames.length > MAX_LIVE_FRAMES) {
        this.liveFrames.shift();
        for (const ev of this.userEvents) ev.frame -= 1;
        this.userEvents = this.userEvents.filter((e) => e.frame >= 0);
      }
      const fIdx = this.liveFrames.length - 1;
      if (compact.event) this._pushUserEvent(compact.event, fIdx);
      for (const em of compact.emitted_events) {
        if (em) this._pushUserEvent(String(em), fIdx);
      }
    } else if (t === 'event_ack') {
      this.log(`Event ${msg.event} -> ${msg.ok ? 'OK' : 'FAIL'}`);
    } else if (t === 'var_ack') {
      if (msg.ok && this.detail) {
        this.detail.variables = this.detail.variables || {};
        this.detail.variables[msg.id] = msg.value;
      }
      if (msg.ok && this.lastFrame) {
        this.lastFrame.variables = this.lastFrame.variables || {};
        this.lastFrame.variables[msg.id] = msg.value;
      }
      this.log(`Var ${msg.id} = ${JSON.stringify(msg.value)} (${msg.ok ? 'OK' : 'FAIL'})`);
    } else if (t === 'state_snapshot') {
      this.snapshot = msg.snapshot || null;
      this.log(`Snapshot captured (state=${this.snapshot?.state || '?'})`);
    } else if (t === 'restore_ack') {
      this.log(`Snapshot restore -> ${msg.ok ? 'OK' : 'FAIL'}`);
    } else if (t.startsWith('lock_') || t === 'doc_saved' || t === 'reloaded_graph') {
      this.log(`${t}: ${msg.file || msg.instance_id || ''}`);
    }
    if (typeof this.onMessage === 'function') this.onMessage(msg);
  }

  _pushUserEvent(name, frameIdx) {
    const prev = this.userEvents[this.userEvents.length - 1];
    if (prev && prev.name === name && Math.abs(prev.frame - frameIdx) <= 2) return;
    this.userEvents.push({ frame: frameIdx, name });
    if (this.userEvents.length > 80) this.userEvents.shift();
  }

  raiseEvent(eventName) {
    if (!eventName || !this.connected || !this.subscribedId) return false;
    this._pushUserEvent(eventName, Math.max(0, this.liveFrames.length - 1));
    return this._send({ cmd: 'raise_event', instance_id: this.subscribedId, event: eventName });
  }

  setVariable(varId, value) {
    if (!varId || !this.connected || !this.subscribedId) return false;
    return this._send({ cmd: 'set_variable', instance_id: this.subscribedId, id: varId, value });
  }

  requestSnapshot() {
    if (!this.connected || !this.subscribedId) return false;
    return this._send({ cmd: 'snapshot_state', instance_id: this.subscribedId });
  }

  restoreSnapshot() {
    if (!this.connected || !this.subscribedId || !this.snapshot) return false;
    return this._send({ cmd: 'restore_state', instance_id: this.subscribedId, snapshot: this.snapshot });
  }

  toggleRecord() {
    if (this.movieLoaded) {
      this.movieLoaded = false;
      this.recordedFrames = [];
      this.log('Movie unloaded -> Live monitor');
      return { recording: false, movieLoaded: false };
    }
    if (!this.recording) {
      this.recording = true;
      this.recordedFrames = [];
      this.log('Recording PIE live stream...');
      return { recording: true, movieLoaded: false };
    }
    this.recording = false;
    this.movieLoaded = this.recordedFrames.length > 0;
    this.log(`Stopped recording (${this.recordedFrames.length} frames) -> ${this.movieLoaded ? 'Movie Mode' : 'Live'}`);
    return { recording: false, movieLoaded: this.movieLoaded, frames: this.recordedFrames.length };
  }

  toJSON(fallbackGraph) {
    const graph = this.detail?.graph && this.detail.graph.nodes ? this.detail.graph : fallbackGraph;
    const rawVars = this.lastFrame?.variables || this.detail?.variables || {};
    const varDefs = graph?.variables || {};
    const mergedVars = {};
    for (const [k, def] of Object.entries(varDefs)) {
      const val = Object.prototype.hasOwnProperty.call(rawVars, k) ? rawVars[k] : def.value;
      mergedVars[k] = {
        id: k,
        name: def.name || k,
        type: def.type || (typeof val === 'boolean' ? 'bool' : Number.isInteger(val) ? 'int' : 'float'),
        value: val,
      };
    }
    for (const [k, val] of Object.entries(rawVars)) {
      if (!mergedVars[k]) {
        mergedVars[k] = {
          id: k,
          name: k,
          type: typeof val === 'boolean' ? 'bool' : Number.isInteger(val) ? 'int' : 'float',
          value: val,
        };
      }
    }

    const events = [];
    const seenEv = new Set();
    if (Array.isArray(this.detail?.events)) {
      for (const e of this.detail.events) {
        const name = String(e.event_name || e.id || '');
        if (name && !seenEv.has(name)) {
          seenEv.add(name);
          events.push({ id: name, from: e.from || '*', to: e.to || '' });
        }
      }
    } else if (graph?.edges) {
      for (const [eid, e] of Object.entries(graph.edges)) {
        if (e.when === 'event' && !seenEv.has(eid)) {
          seenEv.add(eid);
          events.push({ id: eid, from: e.from || '*', to: e.to || '' });
        }
      }
    }

    return {
      id: this.id,
      label: this.label,
      autoAttach: this.autoAttach,
      preferredTarget: this.preferredTarget,
      connected: this.connected,
      connecting: this.connecting,
      host: this.host,
      port: this.port,
      subscribedId: this.subscribedId,
      subscribedName: this.subscribedName,
      frameCount: this.frameCount,
      fps: this.fps,
      recording: this.recording,
      movieLoaded: this.movieLoaded,
      hasSnapshot: Boolean(this.snapshot),
      snapshotState: this.snapshot?.state || '',
      bones: this.detail?.bones || [],
      boneParents: this.detail?.bone_parents || [],
      graph,
      variables: mergedVars,
      events,
      lastFrame: this.lastFrame,
      timelineFrames: this.movieLoaded ? this.recordedFrames : this.liveFrames.slice(-96),
      userEvents: this.userEvents.slice(-24),
      logs: this.logs.slice(-14),
    };
  }
}

export class PieBridge {
  constructor(motionStudioRoot) {
    this.motionStudioRoot = motionStudioRoot;
    this.fallbackGraph = loadFallbackRallyGraph(motionStudioRoot);
    this.slots = new Map();
    this.nextSlotNum = 1;
    this.sessions = [];
    this.sseClients = new Set();
    this.locks = new Map();
    this.lockSeq = new Map();
    this.unlockRequests = new Map();
    this.lockPolicy = { idleAutoRelease: true, idleTimeoutSec: 300 };
    this.testRun = { running: false, exitCode: null, startedAt: null, finishedAt: null, output: '', summary: null };

    // Default 2 slots ready for dual-character live link (Slot #1 & Slot #2)
    this.createSlot('Studio #1', '');
    this.createSlot('Studio #2', '');

    this._timer = setInterval(() => {
      this.tickAutoAttach();
      this.sweepIdleLocks();
    }, 600);
    this._timer.unref?.();
    this._sseTimer = setInterval(() => {
      if (this.sseClients.size > 0) this.broadcastEvent('state', this.getState());
    }, 250);
    this._sseTimer.unref?.();
    this.tickAutoAttach();
  }

  addSseClient(sendFn) {
    this.sseClients.add(sendFn);
    return () => this.sseClients.delete(sendFn);
  }

  broadcastEvent(event, payload) {
    for (const sendFn of this.sseClients) {
      try {
        sendFn(event, payload);
      } catch {
        // Ignore dropped client
      }
    }
  }

  listAvailableBehaviorFiles() {
    const histDir = path.join(this.motionStudioRoot, 'Maps', 'History');
    const out = new Set(['RallyPlayer.json']);
    if (fs.existsSync(histDir)) {
      try {
        for (const f of fs.readdirSync(histDir)) {
          if (f.endsWith('.json') && !f.includes('.conflict.')) out.add(f);
        }
      } catch {
        // Ignore read error
      }
    }
    return Array.from(out).sort();
  }

  _sanitizeFile(file) {
    const base = path.basename(String(file || '').trim());
    return base && !base.includes('..') && base.endsWith('.json') ? base : '';
  }

  _effectiveIdleMs(lock) {
    if (!lock?.idle_auto_release) return 0;
    if (typeof lock.idle_timeout_ms === 'number' && lock.idle_timeout_ms >= 0) return lock.idle_timeout_ms;
    return Math.max(0, Math.round(Number(lock.idle_timeout_sec || 0) * 1000));
  }

  sweepIdleLocks(nowMs = Date.now()) {
    const expiredEvents = [];
    for (const [f, lock] of this.locks.entries()) {
      const tMs = this._effectiveIdleMs(lock);
      if (tMs > 0 && (nowMs - Number(lock.last_activity_ms || nowMs)) >= tMs) {
        this.locks.delete(f);
        this.unlockRequests.delete(f);
        const ev = { type: 'lock_auto_released', file: f, previous_owner_id: lock.owner_id, previous_owner_name: lock.owner_name, reason: 'idle_timeout' };
        expiredEvents.push(ev);
        this.broadcastEvent('lock_auto_released', ev);
        this.broadcastEvent('lock_status', { file: f, locked: false, reason: 'idle_timeout' });
      }
    }
    return expiredEvents;
  }

  getLockSummary(file, nowMs = Date.now()) {
    this.sweepIdleLocks(nowMs);
    const clean = this._sanitizeFile(file);
    if (!clean) return { file: '', locked: false, lock: null, fencing_token: 0, pendingRequest: null };
    const cur = this.locks.get(clean) || null;
    let remainingMs = -1;
    if (cur) {
      const tMs = this._effectiveIdleMs(cur);
      if (tMs > 0) remainingMs = Math.max(0, tMs - (nowMs - Number(cur.last_activity_ms || nowMs)));
    }
    return {
      file: clean,
      locked: Boolean(cur),
      fencing_token: cur ? cur.fencing_token : (this.lockSeq.get(clean) || 0),
      idle_remaining_ms: remainingMs,
      lock: cur ? { ...cur, idle_remaining_ms: remainingMs } : null,
      pendingRequest: this.unlockRequests.get(clean) || null,
    };
  }

  acquireLock(file, ownerId, ownerName, opts = {}) {
    const nowMs = Number(opts.nowMs ?? Date.now());
    this.sweepIdleLocks(nowMs);
    const clean = this._sanitizeFile(file);
    if (!clean || !ownerId) return { ok: false, error_code: 'INVALID_ARGS' };
    const cur = this.locks.get(clean);
    const forceSteal = Boolean(opts.forceSteal);
    if (cur && cur.owner_id !== ownerId && !forceSteal) {
      return { ok: false, error_code: 'LOCKED_BY_OTHER', ...this.getLockSummary(clean, nowMs) };
    }
    const stolenFrom = (cur && cur.owner_id !== ownerId && forceSteal) ? cur.owner_id : '';
    const nextTok = (this.lockSeq.get(clean) || 0) + 1;
    this.lockSeq.set(clean, nextTok);
    const autoRel = opts.idleAutoRelease ?? (cur?.idle_auto_release ?? this.lockPolicy.idleAutoRelease);
    const timeoutSec = opts.idleTimeoutSec ?? (cur?.idle_timeout_sec ?? this.lockPolicy.idleTimeoutSec);
    const timeoutMs = opts.idleTimeoutMs ?? (autoRel ? Math.max(0, Math.round(Number(timeoutSec) * 1000)) : 0);
    const lease = {
      file: clean,
      owner_id: String(ownerId),
      owner_name: String(ownerName || ownerId),
      fencing_token: nextTok,
      acquired_at_ms: nowMs,
      last_activity_ms: nowMs,
      heartbeat_ms: nowMs,
      idle_auto_release: Boolean(autoRel),
      idle_timeout_sec: Number(timeoutSec),
      idle_timeout_ms: timeoutMs,
      stolen_from: stolenFrom,
    };
    this.locks.set(clean, lease);
    this.unlockRequests.delete(clean);
    const slot = this.slots.get(ownerId) || this.slots.values().next().value;
    slot?._send?.({ cmd: forceSteal ? 'lock_force_steal' : 'lock_acquire', ...lease });
    if (stolenFrom) {
      this.broadcastEvent('lock_stolen', { file: clean, stolen_from: stolenFrom, new_owner_id: lease.owner_id, new_owner_name: lease.owner_name, fencing_token: nextTok });
    }
    this.broadcastEvent('lock_status', { file: clean, locked: true, lock: lease });
    return { ok: true, stolen: Boolean(stolenFrom), stolen_from: stolenFrom, ...this.getLockSummary(clean, nowMs) };
  }

  releaseLock(file, ownerId, reason = 'manual') {
    const clean = this._sanitizeFile(file);
    const cur = this.locks.get(clean);
    if (!cur) return { ok: true, alreadyReleased: true };
    if (ownerId && cur.owner_id !== ownerId) return { ok: false, error_code: 'NOT_OWNER', lock: cur };
    this.locks.delete(clean);
    this.unlockRequests.delete(clean);
    this.broadcastEvent('lock_status', { file: clean, locked: false, reason });
    return { ok: true, released: true, reason, ...this.getLockSummary(clean) };
  }

  touchLock(file, ownerId, nowMs = Date.now()) {
    this.sweepIdleLocks(nowMs);
    const clean = this._sanitizeFile(file);
    const cur = this.locks.get(clean);
    if (!cur) return { ok: false, error_code: 'NOT_LOCKED' };
    if (cur.owner_id !== ownerId) return { ok: false, error_code: 'LEASE_STOLEN', lock: cur };
    cur.last_activity_ms = nowMs;
    cur.heartbeat_ms = nowMs;
    this.broadcastEvent('lock_status', { file: clean, locked: true, lock: cur });
    return { ok: true, ...this.getLockSummary(clean, nowMs) };
  }

  setLockConfig(file, ownerId, { idleAutoRelease, idleTimeoutSec, idleTimeoutMs }, nowMs = Date.now()) {
    if (idleAutoRelease !== undefined) this.lockPolicy.idleAutoRelease = Boolean(idleAutoRelease);
    if (idleTimeoutSec !== undefined) this.lockPolicy.idleTimeoutSec = Math.max(0, Number(idleTimeoutSec));
    const clean = this._sanitizeFile(file);
    const cur = clean ? this.locks.get(clean) : null;
    if (cur && (!ownerId || cur.owner_id === ownerId)) {
      if (idleAutoRelease !== undefined) cur.idle_auto_release = Boolean(idleAutoRelease);
      if (idleTimeoutSec !== undefined) cur.idle_timeout_sec = Math.max(0, Number(idleTimeoutSec));
      cur.idle_timeout_ms = idleTimeoutMs !== undefined ? Number(idleTimeoutMs) : (cur.idle_auto_release ? Math.round(cur.idle_timeout_sec * 1000) : 0);
      cur.last_activity_ms = nowMs;
      this.broadcastEvent('lock_status', { file: clean, locked: true, lock: cur });
    }
    return { ok: true, policy: { ...this.lockPolicy }, summary: clean ? this.getLockSummary(clean, nowMs) : null };
  }

  requestUnlock(file, requesterId, requesterName, reason = '') {
    const clean = this._sanitizeFile(file);
    const cur = this.locks.get(clean);
    if (!cur) return { ok: false, error_code: 'NOT_LOCKED' };
    const req = {
      request_id: `req_${Date.now()}_${Math.floor(Math.random() * 10000)}`,
      file: clean,
      requester_id: String(requesterId),
      requester_name: String(requesterName || requesterId),
      target_owner_id: cur.owner_id,
      reason: String(reason || ''),
      created_at_ms: Date.now(),
    };
    this.unlockRequests.set(clean, req);
    this.broadcastEvent('lock_request_release', req);
    return { ok: true, request: req };
  }

  respondUnlockRequest(file, requestId, ownerId, accepted, nextOwnerName = '') {
    const clean = this._sanitizeFile(file);
    const req = this.unlockRequests.get(clean);
    const cur = this.locks.get(clean);
    if (!cur || (ownerId && cur.owner_id !== ownerId)) {
      return { ok: false, error_code: 'NOT_OWNER' };
    }
    this.unlockRequests.delete(clean);
    const resp = {
      request_id: requestId || req?.request_id || '',
      file: clean,
      owner_id: cur.owner_id,
      requester_id: req?.requester_id || '',
      accepted: Boolean(accepted),
      responded_at_ms: Date.now(),
    };
    if (accepted) {
      this.locks.delete(clean);
      if (req?.requester_id) {
        this.acquireLock(clean, req.requester_id, nextOwnerName || req.requester_name, { nowMs: Date.now() });
      } else {
        this.broadcastEvent('lock_status', { file: clean, locked: false, reason: 'yielded_to_request' });
      }
    }
    this.broadcastEvent('lock_release_response', resp);
    return { ok: true, response: resp, summary: this.getLockSummary(clean) };
  }

  createSlot(label = '', preferredTarget = '') {
    const id = `slot-${this.nextSlotNum}`;
    const slot = new StudioSlot(id, label || `Studio #${this.nextSlotNum}`, preferredTarget);
    slot.onMessage = (msg) => {
      if (msg.type === 'frame' || msg.type?.startsWith('lock_') || msg.type === 'doc_saved') {
        this.broadcastEvent(msg.type, msg);
      }
    };
    this.nextSlotNum++;
    this.slots.set(id, slot);
    return slot;
  }

  removeSlot(slotId) {
    if (this.slots.size <= 1) return false;
    const slot = this.slots.get(slotId);
    if (!slot) return false;
    slot.disconnect(true);
    this.slots.delete(slotId);
    return true;
  }

  getSlot(slotId) {
    return this.slots.get(slotId) || this.slots.values().next().value || null;
  }

  tickAutoAttach() {
    this.sessions = discoverPieSessions();
    const candidates = [];
    for (const s of this.sessions) {
      for (const inst of s.instances) {
        candidates.push({
          host: s.host || '127.0.0.1',
          port: s.port,
          scene: s.scene,
          id: String(inst.id || ''),
          state: String(inst.state || ''),
          bones: Number(inst.bone_count || 0),
          subscribers: Number(inst.subscribers || 0),
        });
      }
    }
    if (!candidates.length) return;

    // Track local web-slot claims so 2 slots auto-distribute across 2 characters cleanly
    const localClaims = new Map();
    for (const slot of this.slots.values()) {
      if ((slot.connected || slot.connecting) && slot.subscribedId) {
        const key = `${slot.port}:${slot.subscribedId}`;
        localClaims.set(key, (localClaims.get(key) || 0) + 1);
      }
    }

    const now = Date.now();
    for (const slot of this.slots.values()) {
      if (!slot.autoAttach || slot.connected || slot.connecting) continue;
      if (now - slot.lastConnectAttemptMs < 1200) continue;

      let chosen = null;
      if (slot.preferredTarget) {
        chosen = candidates.find((c) => c.id === slot.preferredTarget) || null;
      }
      if (!chosen && !slot.preferredTarget) {
        const unclaimed = candidates.filter((c) => (localClaims.get(`${c.port}:${c.id}`) || 0) === 0);
        if (unclaimed.length > 0) {
          unclaimed.sort((a, b) => a.subscribers - b.subscribers);
          chosen = unclaimed[0];
        }
      }
      if (chosen) {
        const key = `${chosen.port}:${chosen.id}`;
        localClaims.set(key, (localClaims.get(key) || 0) + 1);
        slot.attach(chosen.host, chosen.port, chosen.id);
      }
    }
  }

  launchTool(action) {
    const root = this.motionStudioRoot;
    const batMap = {
      demo_pie_multi: { file: 'Demo_PIE_MultiStudio.bat', label: 'Demo PIE + 2 MotionStudios' },
      play_rally: { file: 'Play.cmd', label: 'Rally On PIE Game' },
      edit_studio: { file: 'Edit.cmd', label: 'Standalone MotionStudio' },
      godot_editor: { file: 'Studio.bat', label: 'Godot 4.8 Editor + MotionStudio' },
    };
    if (action === 'run_tests') {
      return this.runRegressionTests();
    }
    const spec = batMap[action];
    if (!spec) return { ok: false, error: `Unknown action: ${action}` };
    const full = path.join(root, spec.file);
    if (!fs.existsSync(full)) return { ok: false, error: `Missing launcher: ${full}` };
    try {
      const child = spawn('cmd.exe', ['/c', 'start', '""', full], {
        cwd: root,
        detached: true,
        stdio: 'ignore',
        windowsHide: false,
      });
      child.unref();
      return { ok: true, action, label: spec.label, file: full };
    } catch (err) {
      return { ok: false, error: err.message };
    }
  }

  runRegressionTests() {
    if (this.testRun.running) {
      return { ok: true, alreadyRunning: true, testRun: this.testRun };
    }
    const runPy = path.resolve(this.motionStudioRoot, '..', 'tests', 'run.py');
    if (!fs.existsSync(runPy)) {
      return { ok: false, error: `run.py not found at ${runPy}` };
    }
    this.testRun = {
      running: true,
      exitCode: null,
      startedAt: new Date().toISOString(),
      finishedAt: null,
      output: 'Running 6 MotionStudio regression suites...\n',
      summary: null,
    };
    const suites = [
      'motion_studio_ball_simulator',
      'motion_studio_rally_tools',
      'motion_studio_tennis',
      'motion_studio_replay',
      'motion_studio_hat_parity',
      'motion_studio_has_pie_live_link',
      'motion_studio_document_ssot',
    ].join(',');
    const proc = spawn('python', [runPy, '--only', suites], {
      cwd: this.motionStudioRoot,
      windowsHide: true,
    });
    proc.stdout.on('data', (d) => { this.testRun.output += d.toString('utf-8'); });
    proc.stderr.on('data', (d) => { this.testRun.output += d.toString('utf-8'); });
    proc.on('close', (code) => {
      this.testRun.running = false;
      this.testRun.exitCode = code;
      this.testRun.finishedAt = new Date().toISOString();
      this.testRun.summary = this.readLatestTestResults();
    });
    proc.on('error', (err) => {
      this.testRun.running = false;
      this.testRun.exitCode = -1;
      this.testRun.output += `\nERROR: ${err.message}\n`;
    });
    return { ok: true, started: true, testRun: this.testRun };
  }

  readLatestTestResults() {
    const p = path.resolve(this.motionStudioRoot, '..', 'tests', 'results', 'latest.json');
    if (!fs.existsSync(p)) return null;
    try {
      return JSON.parse(fs.readFileSync(p, 'utf-8'));
    } catch {
      return null;
    }
  }

  listEvidenceFiles() {
    const dir = path.join(this.motionStudioRoot, 'test-results', 'RallyOn-Web', 'evidence');
    if (!fs.existsSync(dir)) return [];
    const order = [
      ['pie-multi-studio-live.png', 'Dual MotionStudio ↔ 2 PIE Live Link'],
      ['pie-connect-has-dialogs.png', 'PIE Connect (Shift+N) + Auto ✓ + Scratchpad'],
      ['pie-has-triggers-variables.png', 'HAS Notify · Clip Triggers · Snapshot/Restore'],
      ['hat-default-layout.png', 'HAT 2015.1 Default Layout + 3D Overlays'],
      ['hat-flow-view-editing.png', 'HAT Flow View (F) + Reviews + Events'],
      ['hat-movie-timeline-record.png', 'HAT Clip Flow Timeline + Record→Movie'],
      ['hat-shortcuts-debug.png', 'HAT F1 Keyboard Shortcuts + Debug'],
      ['interop-web-studio-writer-lock.png', 'Dual Split · WRITER Lock + Idle Auto-Release + SSE'],
      ['interop-web-studio-ro-steal.png', 'Per-File RO Lock · 해제 요청 & 강제 탈취 UI'],
      ['interop-playforge-motion-studio-ws.png', 'PlayForge motion-studio.html WS Live + Binary v2'],
      ['interop-playforge-motion-drawer.png', 'PlayForge Web Editor + Full-Height #motion-drawer'],
    ];
    const items = [];
    for (const [file, title] of order) {
      if (fs.existsSync(path.join(dir, file))) {
        items.push({ file, title, url: `/api/evidence?file=${encodeURIComponent(file)}` });
      }
    }
    return items;
  }

  getState() {
    this.sessions = discoverPieSessions();
    const flatInstances = [];
    for (const s of this.sessions) {
      for (const inst of s.instances) {
        flatInstances.push({
          session_id: s.session_id,
          pid: s.pid,
          host: s.host,
          port: s.port,
          scene: s.scene,
          id: String(inst.id || ''),
          state: String(inst.state || ''),
          bones: Number(inst.bone_count || 0),
          subscribers: Number(inst.subscribers || 0),
        });
      }
    }
    const slots = [];
    for (const slot of this.slots.values()) {
      slots.push(slot.toJSON(this.fallbackGraph));
    }
    const files = this.listAvailableBehaviorFiles();
    const lockSummaries = files.map((f) => this.getLockSummary(f));
    return {
      ts: Date.now(),
      sessions: this.sessions,
      instances: flatInstances,
      slots,
      files,
      locks: lockSummaries,
      lockPolicy: { ...this.lockPolicy },
      testRun: {
        ...this.testRun,
        summary: this.testRun.summary || this.readLatestTestResults(),
      },
      evidence: this.listEvidenceFiles(),
      paths: {
        motionStudioRoot: this.motionStudioRoot,
      },
    };
  }

  destroy() {
    if (this._timer) clearInterval(this._timer);
    if (this._sseTimer) clearInterval(this._sseTimer);
    for (const slot of this.slots.values()) slot.disconnect(true);
  }
}
