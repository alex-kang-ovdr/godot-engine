/**
 * Forge Motion Studio — Real-Time Multi-Instance PIE Live Link TCP Bridge + WebSocket Binary v2 Relay (Node.js)
 *
 * - Discovers running Godot PIE sessions from `%APPDATA%/Godot/app_userdata/.../motion_studio_live/*.json`
 * - Manages N independent concurrent TCP NDJSON connections (one per Studio slot)
 * - Encodes Binary v2 (0x4D53, i16 quantized + smallest-3 quaternions) pose frames for low-bandwidth WS relay
 * - Enforces Per-File Collab Lock with monotonic fencing_token & SHA-256 CAS atomic History JSON save
 */

import net from 'node:net';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { spawn } from 'node:child_process';
import {
  atomicWriteUtf8,
  computeSha256,
  listCharacters,
  loadHistoryFile,
  serializeGraphToHistoryDocument,
} from './history_codec.mjs';

const MAX_LIVE_FRAMES = 240;
const STALE_SESSION_SEC = 12.0;
const BIN2_MAGIC = 0x4D53;
const BIN2_VERSION = 2;
const QUAT_NORM_SCALE = 0.7071067811865475; // 1 / sqrt(2)

export function isZUpBoneList(bones = []) {
  return Array.isArray(bones) && bones.some((b) => String(b || '').startsWith('Bip001') || String(b || '').startsWith('Bip01'));
}

export function detectZUpGlobalPose(globalPose = [], bones = [], poseSpace = '') {
  if (poseSpace === 'godot_actor_yup') return false;
  if (isZUpBoneList(bones)) return true;
  if (!Array.isArray(globalPose) || globalPose.length < 9) return false;
  let minY = Infinity, maxY = -Infinity, minZ = Infinity, maxZ = -Infinity;
  for (let i = 0; i + 2 < globalPose.length; i += 3) {
    const y = Number(globalPose[i + 1]) || 0;
    const z = Number(globalPose[i + 2]) || 0;
    if (y < minY) minY = y;
    if (y > maxY) maxY = y;
    if (z < minZ) minZ = z;
    if (z > maxZ) maxZ = z;
  }
  const dy = maxY - minY;
  const dz = maxZ - minZ;
  return dz > dy * 1.35 && minZ >= -0.35 && maxZ > 0.7;
}

/**
 * Unifies incoming Skeleton3D global_pose into Godot Y-up Actor space:
 * Applies exact Godot map_builder.gd Basis(LEFT, BACK, UP).inverse() -> (-x, z, y)
 * when the source rig is Z-up (e.g. legacy 3ds Max Bip001 PIE stream without pose_space).
 */
export function normalizeGlobalPoseToGodotYUp(globalPose, bones = [], poseSpace = '', forceZUp = null) {
  if (!Array.isArray(globalPose) || globalPose.length < 3) return globalPose;
  if (poseSpace === 'godot_actor_yup') return globalPose;
  const zUp = forceZUp !== null ? Boolean(forceZUp) : detectZUpGlobalPose(globalPose, bones, poseSpace);
  if (!zUp) return globalPose;
  const out = new Array(globalPose.length);
  for (let i = 0; i + 2 < globalPose.length; i += 3) {
    const x = Number(globalPose[i]) || 0;
    const y = Number(globalPose[i + 1]) || 0;
    const z = Number(globalPose[i + 2]) || 0;
    out[i] = -x;
    out[i + 1] = z;
    out[i + 2] = y;
  }
  return out;
}

export function hashInstanceId(iid = '') {
  let h = 2166136261 >>> 0;
  const bytes = Buffer.from(String(iid), 'utf-8');
  for (let i = 0; i < bytes.length; i++) {
    h = Math.imul(h ^ bytes[i], 16777619) >>> 0;
  }
  return h;
}

function packSmallest3(q) {
  const len = Math.hypot(q[0], q[1], q[2], q[3]) || 1;
  const n = [q[0] / len, q[1] / len, q[2] / len, q[3] / len];
  let maxIdx = 0;
  let maxAbs = Math.abs(n[0]);
  for (let i = 1; i < 4; i++) {
    if (Math.abs(n[i]) > maxAbs) {
      maxAbs = Math.abs(n[i]);
      maxIdx = i;
    }
  }
  const s = (n[maxIdx] < 0 ? -1 : 1) / QUAT_NORM_SCALE;
  const vals = [];
  for (let i = 0; i < 4; i++) {
    if (i !== maxIdx) vals.push(Math.max(-32767, Math.min(32767, Math.round(n[i] * s * 32767))));
  }
  return [maxIdx, vals[0], vals[1], vals[2]];
}

export function encodePoseV2(frame, { quantized = true, poseFormat = '' } = {}) {
  const fmt = poseFormat || String(frame.pose_format || '');
  const rawLocal = Array.isArray(frame.pose) ? frame.pose : [];
  const rawGlobal = Array.isArray(frame.global_pose) ? frame.global_pose : [];
  let wantLocal = rawLocal.length > 0 && (fmt === '' || fmt === 'both' || fmt === 'local');
  let wantGlobal = rawGlobal.length > 0 && (fmt === '' || fmt === 'both' || fmt === 'global');

  let boneCount = wantLocal ? Math.floor(rawLocal.length / 7) : (wantGlobal ? Math.floor(rawGlobal.length / 3) : 0);
  if (fmt === 'none') {
    wantLocal = false;
    wantGlobal = false;
    boneCount = 0;
  }

  const flags = (quantized ? 1 : 0) | (wantGlobal ? 2 : 0) | (wantLocal ? 4 : 0);
  const stateBytes = Buffer.from(String(frame.state || ''), 'utf-8');
  const iidHash = frame.instance_hash !== undefined ? (frame.instance_hash >>> 0) : hashInstanceId(frame.instance_id || frame.slot_id || '');
  let posScale = 8.0;
  if (wantGlobal) {
    for (let i = 0; i < boneCount * 3; i++) {
      const av = Math.abs(Number(rawGlobal[i]) || 0) * 1.1;
      if (av > posScale) posScale = av;
    }
  }
  if (wantLocal) {
    for (let i = 0; i < boneCount; i++) {
      const j = i * 7;
      posScale = Math.max(
        posScale,
        Math.abs(Number(rawLocal[j]) || 0) * 1.1,
        Math.abs(Number(rawLocal[j + 1]) || 0) * 1.1,
        Math.abs(Number(rawLocal[j + 2]) || 0) * 1.1,
      );
    }
  }

  const localBytes = wantLocal ? boneCount * (quantized ? 13 : 28) : 0;
  const globalBytes = wantGlobal ? boneCount * (quantized ? 6 : 12) : 0;
  const totalBytes = 20 + stateBytes.length + 16 + localBytes + globalBytes;
  const buf = Buffer.allocUnsafe(totalBytes);
  buf.writeUInt16LE(BIN2_MAGIC, 0);
  buf.writeUInt8(BIN2_VERSION, 2);
  buf.writeUInt8(flags, 3);
  buf.writeUInt32LE(iidHash, 4);
  buf.writeUInt32LE((Number(frame.tick || 0)) >>> 0, 8);
  buf.writeUInt16LE(boneCount, 12);
  buf.writeUInt16LE(stateBytes.length, 14);
  buf.writeFloatLE(posScale, 16);
  let off = 20;
  if (stateBytes.length) stateBytes.copy(buf, off);
  off += stateBytes.length;

  const pos = Array.isArray(frame.position) ? frame.position : [0, 0, 0];
  buf.writeFloatLE(Number(pos[0]) || 0, off);
  buf.writeFloatLE(Number(pos[1]) || 0, off + 4);
  buf.writeFloatLE(Number(pos[2]) || 0, off + 8);
  buf.writeFloatLE(Number(frame.yaw) || 0, off + 12);
  off += 16;

  if (wantLocal) {
    for (let i = 0; i < boneCount; i++) {
      const j = i * 7;
      if (quantized) {
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round(((Number(rawLocal[j]) || 0) / posScale) * 32767))), off);
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round(((Number(rawLocal[j + 1]) || 0) / posScale) * 32767))), off + 2);
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round(((Number(rawLocal[j + 2]) || 0) / posScale) * 32767))), off + 4);
        const [midx, q0, q1, q2] = packSmallest3([
          Number(rawLocal[j + 3]) || 0,
          Number(rawLocal[j + 4]) || 0,
          Number(rawLocal[j + 5]) || 0,
          Number(rawLocal[j + 6] ?? 1),
        ]);
        buf.writeUInt8(midx, off + 6);
        buf.writeInt16LE(q0, off + 7);
        buf.writeInt16LE(q1, off + 9);
        buf.writeInt16LE(q2, off + 11);
        off += 13;
      } else {
        for (let k = 0; k < 7; k++) buf.writeFloatLE(Number(rawLocal[j + k]) || 0, off + k * 4);
        off += 28;
      }
    }
  }

  if (wantGlobal) {
    for (let i = 0; i < boneCount; i++) {
      const g = i * 3;
      if (quantized) {
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round(((Number(rawGlobal[g]) || 0) / posScale) * 32767))), off);
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round(((Number(rawGlobal[g + 1]) || 0) / posScale) * 32767))), off + 2);
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round(((Number(rawGlobal[g + 2]) || 0) / posScale) * 32767))), off + 4);
        off += 6;
      } else {
        buf.writeFloatLE(Number(rawGlobal[g]) || 0, off);
        buf.writeFloatLE(Number(rawGlobal[g + 1]) || 0, off + 4);
        buf.writeFloatLE(Number(rawGlobal[g + 2]) || 0, off + 8);
        off += 12;
      }
    }
  }

  return buf;
}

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
        const v = [
          (dv.getInt16(off + 7, true) / 32767) * QUAT_NORM_SCALE,
          (dv.getInt16(off + 9, true) / 32767) * QUAT_NORM_SCALE,
          (dv.getInt16(off + 11, true) / 32767) * QUAT_NORM_SCALE,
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

class StudioSlot {
  constructor(id, label, preferredTarget = '', defaultFile = 'Hero.json') {
    this.id = id;
    this.label = label;
    this.preferredTarget = preferredTarget;
    this.characterFile = defaultFile;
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
    this.poseFormat = 'global';
    this.streamHz = 30;
    this.encoding = 'json';
    this._detectedZUp = null;
    this.onMessage = null;
    this.onFrame = null;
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
      this._detectedZUp = msg.pose_space === 'godot_actor_yup' ? false : (isZUpBoneList(msg.bones) ? true : null);
      this.log(`Subscribed ${this.subscribedId} (${(msg.bones || []).length} bones)`);
    } else if (t === 'frame') {
      if (this.subscribedId && msg.instance_id && msg.instance_id !== this.subscribedId) return;
      if (Array.isArray(msg.global_pose) && msg.global_pose.length >= 3) {
        if (msg.pose_space === 'godot_actor_yup') {
          this._detectedZUp = false;
        } else if (this._detectedZUp === null) {
          this._detectedZUp = detectZUpGlobalPose(msg.global_pose, this.detail?.bones || [], msg.pose_space || '');
        }
        if (this._detectedZUp) {
          msg.global_pose = normalizeGlobalPoseToGodotYUp(msg.global_pose, this.detail?.bones || [], msg.pose_space || '', true);
        }
        msg.pose_space = 'godot_actor_yup';
      }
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
      if (typeof this.onFrame === 'function') this.onFrame(msg);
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

  toJSON(fallbackGraph, compactForSummary = false, includeFullMeta = true) {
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
        ...(def.min !== undefined ? { min: def.min } : {}),
        ...(def.max !== undefined ? { max: def.max } : {}),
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

    let events = undefined;
    if (includeFullMeta || !compactForSummary) {
      events = [];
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
          if ((e.when === 'event' || e.event_name) && !seenEv.has(e.event_name || eid)) {
            const evId = e.event_name || eid;
            seenEv.add(evId);
            events.push({ id: evId, from: e.from || '*', to: e.to || '' });
          }
        }
      }
    }

    const lastFrameOut = compactForSummary && this.lastFrame
      ? { ...this.lastFrame, pose: undefined, global_pose: undefined }
      : this.lastFrame;

    return {
      id: this.id,
      label: this.label,
      characterFile: this.characterFile,
      autoAttach: this.autoAttach,
      preferredTarget: this.preferredTarget,
      connected: this.connected,
      connecting: this.connecting,
      host: this.host,
      port: this.port,
      subscribedId: this.subscribedId,
      subscribedName: this.subscribedName,
      instanceHash: this.subscribedId ? hashInstanceId(this.subscribedId) : 0,
      frameCount: this.frameCount,
      fps: this.fps,
      recording: this.recording,
      movieLoaded: this.movieLoaded,
      hasSnapshot: Boolean(this.snapshot),
      snapshotState: this.snapshot?.state || '',
      ...((includeFullMeta || !compactForSummary) ? {
        bones: this.detail?.bones || [],
        boneParents: this.detail?.bone_parents || [],
        graph,
        events,
      } : {
        boneCount: (this.detail?.bones || []).length,
        graphRevision: Number(graph?.revision || 0),
      }),
      variables: mergedVars,
      lastFrame: lastFrameOut,
      timelineFrames: this.movieLoaded ? this.recordedFrames : this.liveFrames.slice(-96),
      userEvents: this.userEvents.slice(-24),
      logs: this.logs.slice(-14),
    };
  }
}

export class PieBridge {
  constructor(motionStudioRoot) {
    this.motionStudioRoot = motionStudioRoot;
    this.docCache = new Map();
    this.slots = new Map();
    this.nextSlotNum = 1;
    this.sessions = [];
    this.sseClients = new Set();
    this.wsClients = new Set();
    this.locks = new Map();
    this.lockSeq = new Map();
    this.unlockRequests = new Map();
    this.lockPolicy = { idleAutoRelease: true, idleTimeoutSec: 300 };
    this.testRun = { running: false, exitCode: null, startedAt: null, finishedAt: null, output: '', summary: null };
    this._cache = {
      sessionsAt: 0,
      charsAt: 0, charsVal: null,
      filesAt: 0, filesVal: null,
      evidenceAt: 0, evidenceVal: null,
      testResAt: 0, testResVal: null,
    };

    const heroDoc = this.loadDocument('Hero.json');
    const rallyDoc = this.loadDocument('RallyPlayer.json');
    this.fallbackGraph = heroDoc.ok ? heroDoc.graph : (rallyDoc.ok ? rallyDoc.graph : { start: 'Idle', nodes: {}, edges: {}, variables: {} });

    // Default 2 slots ready for Dual Split (Slot #1 Hero 85 bones, Slot #2 Soldier 114 bones)
    this.createSlot('Studio #1', '', 'Hero.json');
    this.createSlot('Studio #2', '', 'Soldier.json');

    this._timer = setInterval(() => {
      this.tickAutoAttach();
      this.sweepIdleLocks();
    }, 600);
    this._timer.unref?.();

    this._sseTimer = setInterval(() => {
      if (this.sseClients.size > 0) this.broadcastEvent('state', this.getState(false, true));
      if (this.wsClients.size > 0) {
        this.broadcastWsText({ type: 'state', data: this.getState(true, false) });
      }
    }, 500);
    this._sseTimer.unref?.();
    this.tickAutoAttach();
  }

  loadDocument(fileName) {
    const clean = this._sanitizeFile(fileName);
    if (!clean) return { ok: false, error_code: 'INVALID_FILENAME' };
    const loaded = loadHistoryFile(this.motionStudioRoot, clean);
    if (!loaded.ok) return { ok: false, error_code: loaded.error || 'NOT_FOUND', file: clean };
    this.docCache.set(clean, loaded);
    const chars = this.getCharacters();
    const charMeta = chars.find((c) => c.historyFile === clean || c.id === loaded.meta?.characterAsset) || null;
    return {
      ok: true,
      file: clean,
      sha256: loaded.sha256,
      graph: loaded.graph,
      bindings: loaded.bindings,
      meta: loaded.meta,
      character: charMeta,
      lock: this.getLockSummary(clean),
    };
  }

  saveDocument(fileName, { graph, bindings, ownerId, fencingToken, expectedSha256 } = {}) {
    const clean = this._sanitizeFile(fileName);
    if (!clean) return { ok: false, error_code: 'INVALID_FILENAME' };
    if (!graph || typeof graph !== 'object' || !graph.nodes) {
      return { ok: false, error_code: 'INVALID_GRAPH' };
    }

    const summary = this.getLockSummary(clean);
    if (summary.locked && summary.lock) {
      if (ownerId && summary.lock.owner_id !== ownerId) {
        return { ok: false, error_code: 'LOCKED_BY_OTHER', ...summary };
      }
      if (fencingToken !== undefined && Number(fencingToken) !== Number(summary.lock.fencing_token)) {
        return { ok: false, error_code: 'LEASE_MISMATCH', expected_token: summary.lock.fencing_token, ...summary };
      }
    }

    const histPath = path.join(this.motionStudioRoot, 'Maps', 'History', clean);
    let existingRaw = null;
    if (fs.existsSync(histPath)) {
      const curText = fs.readFileSync(histPath, 'utf-8');
      const curSha = computeSha256(curText);
      if (expectedSha256 && curSha !== expectedSha256) {
        return { ok: false, error_code: 'SHA256_CONFLICT', currentSha256: curSha, ...summary };
      }
      try { existingRaw = JSON.parse(curText); } catch { existingRaw = null; }
    }

    const nextDoc = serializeGraphToHistoryDocument(existingRaw, graph, bindings || {}, {
      characterAsset: path.basename(clean, '.json'),
    });
    const encoded = JSON.stringify(nextDoc, null, 2);
    if (Buffer.byteLength(encoded, 'utf-8') > 1048576) {
      return { ok: false, error_code: 'SIZE_LIMIT' };
    }

    atomicWriteUtf8(histPath, encoded);
    const newSha = computeSha256(encoded);
    if (summary.locked && ownerId && summary.lock?.owner_id === ownerId) {
      this.touchLock(clean, ownerId);
    }

    const ev = { type: 'doc_saved', file: clean, sha256: newSha, steps: nextDoc.steps.length, owner_id: ownerId || '' };
    this._cache.charsAt = 0;
    this._cache.filesAt = 0;
    this.broadcastEvent('doc_saved', ev);
    this.broadcastWsText(ev);

    return {
      ok: true,
      file: clean,
      sha256: newSha,
      bytes: Buffer.byteLength(encoded, 'utf-8'),
      steps: nextDoc.steps.length,
    };
  }

  getCharacters() {
    const now = Date.now();
    if (this._cache.charsVal && now - this._cache.charsAt < 10000) return this._cache.charsVal;
    this._cache.charsVal = listCharacters(this.motionStudioRoot);
    this._cache.charsAt = now;
    return this._cache.charsVal;
  }

  addSseClient(sendFn) {
    this.sseClients.add(sendFn);
    return () => this.sseClients.delete(sendFn);
  }

  addWsClient(client) {
    this.wsClients.add(client);
    return () => this.wsClients.delete(client);
  }

  broadcastWsText(payload) {
    if (!this.wsClients.size) return;
    const text = typeof payload === 'string' ? payload : JSON.stringify(payload);
    for (const c of this.wsClients) {
      c.sendText(text);
    }
  }

  broadcastWsBinaryPose(slot, frame) {
    if (!this.wsClients.size) return;
    const buf = encodePoseV2(
      {
        ...frame,
        instance_id: slot.subscribedId || slot.id,
        instance_hash: hashInstanceId(slot.subscribedId || slot.id),
      },
      { quantized: true, poseFormat: slot.poseFormat === 'none' ? 'none' : 'global' }
    );
    for (const c of this.wsClients) {
      if (c.poseFormat === 'none') continue;
      if (c.subscribedSlotId && c.subscribedSlotId !== slot.id) continue;
      c.sendBinaryPose(buf);
    }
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
    const now = Date.now();
    if (this._cache.filesVal && now - this._cache.filesAt < 10000) return this._cache.filesVal;
    const histDir = path.join(this.motionStudioRoot, 'Maps', 'History');
    const out = new Set(['Hero.json', 'RallyPlayer.json']);
    if (fs.existsSync(histDir)) {
      try {
        for (const f of fs.readdirSync(histDir)) {
          if (f.endsWith('.json') && !f.includes('.conflict.')) out.add(f);
        }
      } catch {
        // Ignore read error
      }
    }
    this._cache.filesVal = Array.from(out).sort();
    this._cache.filesAt = now;
    return this._cache.filesVal;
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
        this.broadcastWsText(ev);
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
      const sev = { type: 'lock_stolen', file: clean, stolen_from: stolenFrom, new_owner_id: lease.owner_id, new_owner_name: lease.owner_name, fencing_token: nextTok };
      this.broadcastEvent('lock_stolen', sev);
      this.broadcastWsText(sev);
    }
    this.broadcastEvent('lock_status', { file: clean, locked: true, lock: lease });
    this.broadcastWsText({ type: 'lock_status', file: clean, locked: true, lock: lease });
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
    this.broadcastWsText({ type: 'lock_status', file: clean, locked: false, reason });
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
    this.broadcastWsText({ type: 'lock_request_release', ...req });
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

  createSlot(label = '', preferredTarget = '', defaultFile = 'Hero.json') {
    const id = `slot-${this.nextSlotNum}`;
    const slot = new StudioSlot(id, label || `Studio #${this.nextSlotNum}`, preferredTarget, defaultFile);
    slot.onMessage = (msg) => {
      if (msg.type?.startsWith('lock_') || msg.type === 'doc_saved') {
        this.broadcastEvent(msg.type, msg);
        this.broadcastWsText(msg);
      }
    };
    slot.onFrame = (frame) => {
      this.broadcastWsBinaryPose(slot, frame);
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
      output: 'Running MotionStudio regression suites...\n',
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
      'motion_studio_havok_demos_parity',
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
    const now = Date.now();
    if (now - this._cache.testResAt < 5000) return this._cache.testResVal;
    this._cache.testResAt = now;
    const p = path.resolve(this.motionStudioRoot, '..', 'tests', 'results', 'latest.json');
    if (!fs.existsSync(p)) { this._cache.testResVal = null; return null; }
    try {
      this._cache.testResVal = JSON.parse(fs.readFileSync(p, 'utf-8'));
    } catch {
      this._cache.testResVal = null;
    }
    return this._cache.testResVal;
  }

  listEvidenceFiles() {
    const now = Date.now();
    if (this._cache.evidenceVal && now - this._cache.evidenceAt < 5000) return this._cache.evidenceVal;
    const dirs = [
      { dir: path.join(this.motionStudioRoot, 'test-results', 'MotionStudio-WebJS', 'evidence'), prefix: '/evidence-web/' },
      { dir: path.join(this.motionStudioRoot, 'test-results', 'RallyOn-Web', 'evidence'), prefix: '/api/evidence?file=' },
    ];
    const items = [];
    for (const d of dirs) {
      if (!fs.existsSync(d.dir)) continue;
      for (const f of fs.readdirSync(d.dir).sort()) {
        if (!f.endsWith('.png')) continue;
        items.push({
          file: f,
          title: f.replace(/\.png$/, '').replace(/[-_]/g, ' '),
          url: d.prefix.endsWith('=') ? `${d.prefix}${encodeURIComponent(f)}` : `${d.prefix}${encodeURIComponent(f)}`,
        });
      }
    }
    this._cache.evidenceVal = items;
    this._cache.evidenceAt = now;
    return items;
  }

  getState(compactForWs = false, includeStatic = true) {
    const now = Date.now();
    if (now - this._cache.sessionsAt >= 1000) {
      this.sessions = discoverPieSessions();
      this._cache.sessionsAt = now;
    }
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
      slots.push(slot.toJSON(this.fallbackGraph, compactForWs, includeStatic));
    }
    const files = this.listAvailableBehaviorFiles();
    const lockSummaries = files.map((f) => this.getLockSummary(f));
    let wsSentPose = 0;
    let wsDroppedPose = 0;
    for (const c of this.wsClients) {
      wsSentPose += c.stats.sentPose;
      wsDroppedPose += c.stats.droppedPose;
    }

    const out = {
      ts: now,
      sessions: this.sessions,
      instances: flatInstances,
      slots,
      files,
      locks: lockSummaries,
      lockPolicy: { ...this.lockPolicy },
      wsStats: { clients: this.wsClients.size, sentPose: wsSentPose, droppedPose: wsDroppedPose },
      testRun: {
        ...this.testRun,
        summary: includeStatic ? (this.testRun.summary || this.readLatestTestResults()) : null,
      },
      paths: {
        motionStudioRoot: this.motionStudioRoot,
      },
    };
    if (includeStatic) {
      out.characters = this.getCharacters();
      out.evidence = this.listEvidenceFiles();
    }
    return out;
  }

  destroy() {
    if (this._timer) clearInterval(this._timer);
    if (this._sseTimer) clearInterval(this._sseTimer);
    for (const slot of this.slots.values()) slot.disconnect(true);
    for (const c of this.wsClients) c.close(1001, 'bridge destroyed');
    this.wsClients.clear();
  }
}
