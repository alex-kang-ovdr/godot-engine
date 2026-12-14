/**
 * Zero-GC Binary v2 WebSocket Transport + SSE/Poll Fallback + Background-safe Web Worker Heartbeat.
 */

const BIN2_MAGIC = 0x4D53;
const BIN2_VERSION = 2;
const QUAT_NORM_SCALE = 0.7071067811865475;

const WORKER_SRC = `
  let timer = null;
  self.onmessage = (e) => {
    const { cmd, intervalMs } = e.data || {};
    if (cmd === 'start') {
      if (timer) clearInterval(timer);
      timer = setInterval(() => self.postMessage({ type: 'tick', ts: Date.now() }), intervalMs || 1000);
    } else if (cmd === 'stop') {
      if (timer) { clearInterval(timer); timer = null; }
    }
  };
`;

export function hashInstanceId(iid = '') {
  let h = 2166136261 >>> 0;
  const bytes = new TextEncoder().encode(String(iid));
  for (let i = 0; i < bytes.length; i++) {
    h = Math.imul(h ^ bytes[i], 16777619) >>> 0;
  }
  return h;
}

export class MotionTransportClient {
  constructor({ onState, onBinaryPose, onEvent, onStatusChange } = {}) {
    this.onState = onState;
    this.onBinaryPose = onBinaryPose;
    this.onEvent = onEvent;
    this.onStatusChange = onStatusChange;

    this.mode = 'INIT'; // 'WS' | 'SSE' | 'POLL'
    this.ws = null;
    this.wsConnected = false;
    this.es = null;
    this.throttled = false;
    this.rxBytes = 0;
    this.rxFrames = 0;
    this.kbps = 0;
    this._kbpsWindowBytes = 0;
    this._kbpsWindowStart = performance.now();
    this._polling = false;
    this._worker = null;
    this._bc = null;
    this._textDecoder = new TextDecoder();

    // Pre-allocated scratch typed arrays for zero-GC Binary v2 decoding
    this._scratchGlobal = new Float32Array(256 * 3);
    this._scratchLocal = new Float32Array(256 * 7);
    this._scratchPos = [0, 0, 0];
  }

  start() {
    this._startWorker();
    this._startBroadcastChannel();
    this._connectWebSocket();
    this._bindVisibility();
    this.pollNow();
  }

  _bindVisibility() {
    document.addEventListener('visibilitychange', () => {
      this.throttled = Boolean(document.hidden);
      const cfg = { poseFormat: this.throttled ? 'none' : 'both', hz: this.throttled ? 5 : 30 };
      if (this.wsConnected && this.ws?.readyState === WebSocket.OPEN) {
        this.ws.send(JSON.stringify({ cmd: 'stream_config', ...cfg }));
      } else {
        this.apiFetch('/api/slot/stream-config', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(cfg),
        }).catch(() => {});
      }
      this.onStatusChange?.({ mode: this.mode, wsConnected: this.wsConnected, throttled: this.throttled, kbps: this.kbps });
    });
  }

  _startWorker() {
    try {
      const blob = new Blob([WORKER_SRC], { type: 'application/javascript' });
      const url = URL.createObjectURL(blob);
      this._worker = new Worker(url);
      this._worker.onmessage = () => {
        // Immune to background tab timer clamping (for lock countdown / fallback poll)
        if (!this.wsConnected && this.mode !== 'SSE') {
          this.pollNow();
        }
        if (this.wsConnected && this.ws?.readyState === WebSocket.OPEN) {
          this.ws.send(JSON.stringify({ cmd: 'ping' }));
        }
      };
      this._worker.postMessage({ cmd: 'start', intervalMs: 2500 });
    } catch {
      setInterval(() => {
        if (!this.wsConnected && this.mode !== 'SSE') this.pollNow();
      }, 1500);
    }
  }

  _startBroadcastChannel() {
    if (typeof BroadcastChannel === 'undefined') return;
    this._bc = new BroadcastChannel('playforge-motion-live');
    this._bc.onmessage = (ev) => {
      if (ev.data?.type === 'lock_sync') this.pollNow();
    };
  }

  notifyCrossTabLockSync() {
    try { this._bc?.postMessage({ type: 'lock_sync', ts: Date.now() }); } catch { /* ignore */ }
  }

  apiFetch(url, opts) {
    return window.sidecar?.fetch ? window.sidecar.fetch(url, opts) : window.fetch(url, opts);
  }

  async postJson(path, body) {
    const res = await this.apiFetch(path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body || {}),
    });
    return res.json();
  }

  async getJson(path) {
    const res = await this.apiFetch(path);
    return res.json();
  }

  async pollNow() {
    if (this._polling) return null;
    this._polling = true;
    try {
      const res = await this.apiFetch('/api/state');
      if (res.ok) {
        const data = await res.json();
        this.onState?.(data);
        return data;
      }
    } catch {
      // retry on next tick
    } finally {
      this._polling = false;
    }
    return null;
  }

  _connectWebSocket() {
    if (typeof WebSocket === 'undefined' || window.sidecar?.conversationId) {
      this._connectSse();
      return;
    }
    try {
      const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
      const ws = new WebSocket(`${proto}//${location.host}/ws`);
      ws.binaryType = 'arraybuffer';
      this.ws = ws;

      ws.onopen = () => {
        this.wsConnected = true;
        this.mode = 'WS';
        ws.send(JSON.stringify({ cmd: 'subscribe', poseFormat: 'both', hz: 30 }));
        this.onStatusChange?.({ mode: this.mode, wsConnected: true, throttled: this.throttled, kbps: this.kbps });
      };

      ws.onmessage = (ev) => {
        if (ev.data instanceof ArrayBuffer) {
          this._handleBinaryFrame(ev.data);
          return;
        }
        try {
          const msg = JSON.parse(ev.data);
          if (msg.type === 'state' && msg.data) {
            this.onState?.(msg.data);
          } else if (msg.type && msg.type !== 'pong' && msg.type !== 'welcome') {
            this.onEvent?.(msg.type, msg);
          }
        } catch {
          // ignore malformed text
        }
      };

      ws.onclose = () => {
        this.wsConnected = false;
        if (this.mode === 'WS') {
          this.mode = 'POLL';
          this.onStatusChange?.({ mode: this.mode, wsConnected: false, throttled: this.throttled, kbps: this.kbps });
        }
        this._connectSse();
        setTimeout(() => {
          if (!this.wsConnected) this._connectWebSocket();
        }, 4000);
      };

      ws.onerror = () => {
        // onclose handles fallback
      };
    } catch {
      this._connectSse();
    }
  }

  _connectSse() {
    if (this.es || typeof EventSource === 'undefined' || window.sidecar?.conversationId) {
      this.mode = this.wsConnected ? 'WS' : 'POLL';
      return;
    }
    try {
      const es = new EventSource('/api/events');
      this.es = es;
      if (!this.wsConnected) this.mode = 'SSE';
      es.addEventListener('state', (ev) => {
        if (this.wsConnected) return;
        try { this.onState?.(JSON.parse(ev.data)); } catch { /* ignore */ }
      });
      for (const evType of ['lock_auto_released', 'lock_stolen', 'doc_saved', 'lock_request_release']) {
        es.addEventListener(evType, (ev) => {
          try { this.onEvent?.(evType, JSON.parse(ev.data)); } catch { /* ignore */ }
        });
      }
      es.onerror = () => {
        if (!this.wsConnected) {
          this.mode = 'POLL';
          this.onStatusChange?.({ mode: this.mode, wsConnected: false, throttled: this.throttled, kbps: this.kbps });
        }
      };
    } catch {
      this.mode = 'POLL';
    }
  }

  _handleBinaryFrame(buf) {
    if (buf.byteLength < 36) return;
    const dv = new DataView(buf);
    if (dv.getUint16(0, true) !== BIN2_MAGIC || dv.getUint8(2) !== BIN2_VERSION) return;

    this.rxBytes += buf.byteLength;
    this.rxFrames++;
    this._kbpsWindowBytes += buf.byteLength;
    const now = performance.now();
    if (now - this._kbpsWindowStart >= 1000) {
      this.kbps = Number(((this._kbpsWindowBytes / 1024) / ((now - this._kbpsWindowStart) / 1000)).toFixed(1));
      this._kbpsWindowBytes = 0;
      this._kbpsWindowStart = now;
    }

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
    const state = stateLen > 0 ? this._textDecoder.decode(new Uint8Array(buf, off, stateLen)) : '';
    off += stateLen;
    this._scratchPos[0] = dv.getFloat32(off, true);
    this._scratchPos[1] = dv.getFloat32(off + 4, true);
    this._scratchPos[2] = dv.getFloat32(off + 8, true);
    const yaw = dv.getFloat32(off + 12, true);
    off += 16;

    if (hasLocal) {
      if (this._scratchLocal.length < boneCount * 7) this._scratchLocal = new Float32Array(boneCount * 7);
      for (let i = 0; i < boneCount; i++) {
        const j = i * 7;
        if (quantized) {
          this._scratchLocal[j] = (dv.getInt16(off, true) / 32767) * posScale;
          this._scratchLocal[j + 1] = (dv.getInt16(off + 2, true) / 32767) * posScale;
          this._scratchLocal[j + 2] = (dv.getInt16(off + 4, true) / 32767) * posScale;
          const maxIdx = dv.getUint8(off + 6);
          const v0 = (dv.getInt16(off + 7, true) / 32767) * QUAT_NORM_SCALE;
          const v1 = (dv.getInt16(off + 9, true) / 32767) * QUAT_NORM_SCALE;
          const v2 = (dv.getInt16(off + 11, true) / 32767) * QUAT_NORM_SCALE;
          const dropped = Math.sqrt(Math.max(0, 1 - (v0 * v0 + v1 * v1 + v2 * v2)));
          let c = 0;
          const vals = [v0, v1, v2];
          for (let k = 0; k < 4; k++) this._scratchLocal[j + 3 + k] = k === maxIdx ? dropped : vals[c++];
          off += 13;
        } else {
          for (let k = 0; k < 7; k++) this._scratchLocal[j + k] = dv.getFloat32(off + k * 4, true);
          off += 28;
        }
      }
    }

    let globalView = null;
    if (hasGlobal) {
      if (this._scratchGlobal.length < boneCount * 3) this._scratchGlobal = new Float32Array(boneCount * 3);
      for (let i = 0; i < boneCount; i++) {
        const g = i * 3;
        if (quantized) {
          this._scratchGlobal[g] = (dv.getInt16(off, true) / 32767) * posScale;
          this._scratchGlobal[g + 1] = (dv.getInt16(off + 2, true) / 32767) * posScale;
          this._scratchGlobal[g + 2] = (dv.getInt16(off + 4, true) / 32767) * posScale;
          off += 6;
        } else {
          this._scratchGlobal[g] = dv.getFloat32(off, true);
          this._scratchGlobal[g + 1] = dv.getFloat32(off + 4, true);
          this._scratchGlobal[g + 2] = dv.getFloat32(off + 8, true);
          off += 12;
        }
      }
      globalView = this._scratchGlobal.subarray(0, boneCount * 3);
    }

    this.onBinaryPose?.({
      instanceHash,
      tick,
      boneCount,
      state,
      position: this._scratchPos,
      yaw,
      global_pose: globalView,
      local_pose: hasLocal ? this._scratchLocal.subarray(0, boneCount * 7) : null,
    });
  }

  sendWsCommand(payload) {
    if (this.wsConnected && this.ws?.readyState === WebSocket.OPEN) {
      this.ws.send(JSON.stringify(payload));
      return true;
    }
    return false;
  }
}
