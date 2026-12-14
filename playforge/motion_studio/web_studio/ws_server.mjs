/**
 * Zero-dependency RFC 6455 WebSocket Server (Node built-in crypto/http only).
 * Supports text JSON control frames (reliable, never dropped) and binary pose frames
 * with Drop-Oldest backpressure (`socket.writableLength > dropThresholdBytes`).
 */

import crypto from 'node:crypto';

const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const DEFAULT_DROP_THRESHOLD_BYTES = 65536;

function encodeFrame(opcode, payloadBuf) {
  const buf = Buffer.isBuffer(payloadBuf) ? payloadBuf : Buffer.from(payloadBuf);
  const len = buf.length;
  let header;
  if (len < 126) {
    header = Buffer.allocUnsafe(2);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = len;
  } else if (len <= 0xffff) {
    header = Buffer.allocUnsafe(4);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.allocUnsafe(10);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  return Buffer.concat([header, buf]);
}

export class WsClientConnection {
  constructor(socket, opts = {}) {
    this.id = `ws_${Math.random().toString(36).slice(2, 10)}`;
    this.socket = socket;
    this.dropThresholdBytes = Number(opts.dropThresholdBytes || DEFAULT_DROP_THRESHOLD_BYTES);
    this.closed = false;
    this.recvBuf = Buffer.alloc(0);
    this.fragOpcode = 0;
    this.fragChunks = [];
    this.subscribedSlotId = '';
    this.poseFormat = 'both';
    this.streamHz = 30;
    this.stats = {
      sentControl: 0,
      sentPose: 0,
      droppedPose: 0,
      bytesSent: 0,
    };
    this.onMessage = null;
    this.onClose = null;

    socket.setNoDelay(true);
    socket.on('data', (chunk) => this._onData(chunk));
    socket.on('close', () => this._handleClose());
    socket.on('error', () => this._handleClose());
  }

  _handleClose() {
    if (this.closed) return;
    this.closed = true;
    this.recvBuf = Buffer.alloc(0);
    this.fragChunks = [];
    if (typeof this.onClose === 'function') this.onClose();
  }

  sendText(objOrString) {
    if (this.closed || this.socket.destroyed) return false;
    const text = typeof objOrString === 'string' ? objOrString : JSON.stringify(objOrString);
    const frame = encodeFrame(0x1, Buffer.from(text, 'utf-8'));
    try {
      this.socket.write(frame);
      this.stats.sentControl++;
      this.stats.bytesSent += frame.length;
      return true;
    } catch {
      return false;
    }
  }

  sendBinaryPose(uint8Array) {
    if (this.closed || this.socket.destroyed) return false;
    if (this.socket.writableLength > this.dropThresholdBytes) {
      this.stats.droppedPose++;
      return false;
    }
    const frame = encodeFrame(0x2, uint8Array);
    try {
      this.socket.write(frame);
      this.stats.sentPose++;
      this.stats.bytesSent += frame.length;
      return true;
    } catch {
      return false;
    }
  }

  close(code = 1000, reason = '') {
    if (this.closed || this.socket.destroyed) return;
    const rbuf = Buffer.from(String(reason || ''), 'utf-8');
    const payload = Buffer.allocUnsafe(2 + rbuf.length);
    payload.writeUInt16BE(code, 0);
    rbuf.copy(payload, 2);
    try {
      this.socket.end(encodeFrame(0x8, payload));
    } catch {
      // ignore
    }
    this._handleClose();
  }

  _onData(chunk) {
    this.recvBuf = this.recvBuf.length ? Buffer.concat([this.recvBuf, chunk]) : chunk;
    while (this.recvBuf.length >= 2) {
      const b0 = this.recvBuf[0];
      const b1 = this.recvBuf[1];
      const fin = (b0 & 0x80) !== 0;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let len = b1 & 0x7f;
      let offset = 2;

      if (len === 126) {
        if (this.recvBuf.length < 4) return;
        len = this.recvBuf.readUInt16BE(2);
        offset = 4;
      } else if (len === 127) {
        if (this.recvBuf.length < 10) return;
        const bigLen = Number(this.recvBuf.readBigUInt64BE(2));
        if (bigLen > 16 * 1024 * 1024) {
          this.close(1009, 'Frame too large');
          return;
        }
        len = bigLen;
        offset = 10;
      }

      const maskBytes = masked ? 4 : 0;
      if (this.recvBuf.length < offset + maskBytes + len) return;

      let maskKey = null;
      if (masked) {
        maskKey = this.recvBuf.subarray(offset, offset + 4);
        offset += 4;
      }

      const payload = Buffer.allocUnsafe(len);
      this.recvBuf.copy(payload, 0, offset, offset + len);
      this.recvBuf = this.recvBuf.subarray(offset + len);

      if (maskKey) {
        for (let i = 0; i < len; i++) {
          payload[i] ^= maskKey[i & 3];
        }
      }

      // Control frames (ping/pong/close)
      if (opcode === 0x8) {
        this.close(1000, 'client close');
        return;
      }
      if (opcode === 0x9) {
        try { this.socket.write(encodeFrame(0xA, payload)); } catch { /* ignore */ }
        continue;
      }
      if (opcode === 0xA) {
        continue;
      }

      // Data frames (text=1, binary=2, continuation=0)
      if (opcode === 0x1 || opcode === 0x2) {
        if (fin) {
          this._deliverPayload(opcode, payload);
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
          this._deliverPayload(op, full);
        }
      }
    }
  }

  _deliverPayload(opcode, payload) {
    if (typeof this.onMessage !== 'function') return;
    if (opcode === 0x1) {
      this.onMessage({ type: 'text', text: payload.toString('utf-8') });
    } else if (opcode === 0x2) {
      this.onMessage({ type: 'binary', data: payload });
    }
  }
}

export function attachWebSocketServer(httpServer, { path: wsPath = '/ws', dropThresholdBytes = DEFAULT_DROP_THRESHOLD_BYTES, onConnection } = {}) {
  const clients = new Set();

  httpServer.on('upgrade', (req, socket, head) => {
    try {
      const url = new URL(req.url || '/', 'http://127.0.0.1');
      if (url.pathname !== wsPath) {
        socket.write('HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n');
        socket.destroy();
        return;
      }
      const key = req.headers['sec-websocket-key'];
      if (!key || String(req.headers.upgrade || '').toLowerCase() !== 'websocket') {
        socket.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n');
        socket.destroy();
        return;
      }
      const accept = crypto.createHash('sha1').update(`${key}${WS_GUID}`).digest('base64');
      socket.write(
        'HTTP/1.1 101 Switching Protocols\r\n' +
        'Upgrade: websocket\r\n' +
        'Connection: Upgrade\r\n' +
        `Sec-WebSocket-Accept: ${accept}\r\n` +
        '\r\n'
      );
      const client = new WsClientConnection(socket, { dropThresholdBytes });
      clients.add(client);
      client.onClose = () => {
        clients.delete(client);
      };
      if (typeof onConnection === 'function') onConnection(client, url, req);
      if (head && head.length) client._onData(head);
    } catch {
      try { socket.destroy(); } catch { /* ignore */ }
    }
  });

  return {
    clients,
    closeAll() {
      for (const c of clients) c.close(1001, 'server shutdown');
      clients.clear();
    },
  };
}
