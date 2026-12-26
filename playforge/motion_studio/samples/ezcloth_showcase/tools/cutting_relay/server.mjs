import { randomBytes } from 'node:crypto';
import { createServer } from 'node:http';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { WebSocket, WebSocketServer } from 'ws';

const roles = new Set(['eve', 'tachy', 'shogun']);
const tools = new Set(['suit', 'hair', 'press', 'pull', 'water']);
const exclusive = new Set(['press', 'pull', 'water']);
const phases = new Set(['hover', 'down', 'move', 'up', 'cancel']);
const inRange = (v, low, high) => Number.isFinite(v) && v >= low && v <= high;

function allowedOrigin(origin, allowLocal) {
  if (origin === 'https://playhub-dev-2611.web.app') return true;
  const match = allowLocal && /^http:\/\/(?:localhost|127\.0\.0\.1):([1-9]\d{0,4})$/.exec(origin);
  return Boolean(match && Number(match[1]) <= 65535);
}

function validInput(msg) {
  const { phase, tool, x, y, view } = msg;
  if (Object.keys(msg).length !== 6 || !phases.has(phase) || !tools.has(tool)
      || !inRange(x, -1, 2) || !inRange(y, -1, 2)
      || !Array.isArray(view) || view.length !== 6) return false;
  const [aspect, yaw, pitch, height, span, turn] = view;
  return inRange(aspect, 0.2, 6) && inRange(height, -10, 10) && inRange(span, 0.01, 12)
    && [yaw, pitch, turn].every(angle => Number.isFinite(angle) && Math.abs(angle) < 10000);
}

function rateLimit(rate, burst) {
  let tokens = burst;
  let last = performance.now();
  return () => {
    const now = performance.now();
    tokens = Math.min(burst, tokens + (now - last) * rate / 1000);
    last = now;
    if (tokens < 1) return false;
    tokens--;
    return true;
  };
}

// A room is process-local. Deploy one instance so all role groups share the same leases.
export function createRelay({
  allowLocal = false, maxClients = 48, leaseMs = 8000, heartbeatMs = 20000, joinMs = 5000,
} = {}) {
  const clients = new Map();
  const wss = new WebSocketServer({
    noServer: true, maxPayload: 1024, maxFragments: 16, maxBufferedChunks: 64,
    closeTimeout: 1000, perMessageDeflate: false,
  });
  const server = createServer({ headersTimeout: 10000, requestTimeout: 15000 }, (req, res) => {
    if (req.url === '/healthz' && ['GET', 'HEAD'].includes(req.method)) {
      res.writeHead(200, { 'Content-Type': 'text/plain', 'Cache-Control': 'no-store' });
      res.end('ok\n');
    } else {
      res.writeHead(404).end();
    }
  });

  function send(client, data) {
    const ws = client.ws;
    if (ws.readyState !== WebSocket.OPEN) return;
    if (ws.bufferedAmount > 128 * 1024) return ws.terminate();
    ws.send(data);
  }

  function presence() {
    const groups = { eve: [], tachy: [], shogun: [] };
    let total = 0;
    for (const { id, role } of clients.values()) {
      if (role) {
        total++;
        groups[role].push(id);
      }
    }
    for (const client of clients.values()) {
      const { id, role } = client;
      if (!role) continue;
      const peers = groups[role];
      send(client, JSON.stringify({ type: 'presence', id, total, count: peers.length, role, peers }));
    }
  }

  function broadcast(client, msg) {
    const data = JSON.stringify({ ...msg, id: client.id, role: client.role });
    for (const peer of clients.values()) {
      if (peer !== client && peer.role === client.role) send(peer, data);
    }
  }

  function finish(client, tool, finalInput) {
    const active = client.active.get(tool);
    if (!active) return;
    clearTimeout(active.timer);
    client.active.delete(tool);
    broadcast(client, finalInput ?? { ...active.msg, phase: 'cancel' });
  }

  function releaseAll(client) {
    for (const tool of client.active.keys()) finish(client, tool);
  }

  function input(client, msg) {
    const { tool, phase } = msg;
    if (phase === 'hover') return broadcast(client, msg);
    if (phase === 'up' || phase === 'cancel') return finish(client, tool, msg);
    const current = client.active.get(tool);
    if (phase === 'down') {
      if (current) return;
      if (exclusive.has(tool)) {
        for (const peer of clients.values()) {
          if (peer.role === client.role && peer.active.has(tool)) {
            return send(client, JSON.stringify({ type: 'reject', tool }));
          }
        }
      }
    } else if (!current) {
      // A rejected or expired pointer may still have moves queued.
      return;
    }
    clearTimeout(current?.timer);
    const timer = setTimeout(() => finish(client, tool), leaseMs);
    client.active.set(tool, { msg, timer });
    broadcast(client, msg);
  }

  wss.on('connection', ws => {
    let id;
    do { id = randomBytes(6).toString('base64url'); } while (clients.has(id));
    const client = { id, ws, role: null, active: new Map(), alive: true };
    clients.set(id, client);
    const joinTimeout = setTimeout(() => ws.terminate(), joinMs);
    const allowEvent = rateLimit(180, 120);
    const allowJoin = rateLimit(2, 5);
    ws.on('error', () => ws.terminate());
    ws.on('ping', () => { if (!allowEvent()) ws.terminate(); });
    ws.on('pong', () => {
      if (!allowEvent()) return ws.terminate();
      client.alive = true;
    });
    ws.on('message', (data, binary) => {
      if (ws.readyState !== WebSocket.OPEN) return;
      if (!allowEvent()) return ws.terminate();
      if (binary) return ws.close(1003, 'Text only');
      let msg;
      try { msg = JSON.parse(data.toString()); }
      catch { return ws.close(1007, 'Invalid JSON'); }
      if (msg?.type === 'join' && Object.keys(msg).length === 2 && roles.has(msg.role)) {
        if (!allowJoin()) return ws.terminate();
        clearTimeout(joinTimeout);
        releaseAll(client);
        client.role = msg.role;
        presence();
      } else if (client.role && msg?.type === 'input' && validInput(msg)) {
        input(client, msg);
      } else {
        ws.close(1008, 'Invalid message');
      }
    });
    ws.on('close', () => {
      clearTimeout(joinTimeout);
      clients.delete(id);
      releaseAll(client);
      if (client.role) presence();
    });
  });

  server.on('upgrade', (req, socket, head) => {
    function reject(status) {
      socket.end('HTTP/1.1 ' + status + '\r\nConnection: close\r\nContent-Length: 0\r\n\r\n');
    }
    if (req.url !== '/live') return reject('404 Not Found');
    if (!allowedOrigin(req.headers.origin, allowLocal)) return reject('403 Forbidden');
    if (clients.size >= maxClients) return reject('503 Service Unavailable');
    wss.handleUpgrade(req, socket, head, ws => wss.emit('connection', ws));
  });

  const heartbeat = setInterval(() => {
    for (const client of clients.values()) {
      if (!client.alive) client.ws.terminate();
      else if (client.ws.readyState === WebSocket.OPEN) {
        client.alive = false;
        client.ws.ping();
      }
    }
  }, heartbeatMs);
  heartbeat.unref();
  function close() {
    clearInterval(heartbeat);
    for (const { ws } of clients.values()) ws.terminate();
    wss.close();
    return new Promise(done => server.close(done));
  }
  return { server, close };
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
  const relay = createRelay({ allowLocal: process.env.CUTTING_ALLOW_LOCAL === '1' });
  relay.server.listen(Number(process.env.PORT || 8080), '0.0.0.0', () => {
    console.log('Cutting relay listening on port', relay.server.address().port);
  });
  process.once('SIGTERM', relay.close);
  process.once('SIGINT', relay.close);
}
