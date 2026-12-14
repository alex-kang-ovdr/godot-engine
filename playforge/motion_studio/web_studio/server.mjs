/**
 * Forge Motion Studio — Dual-Mode Web Server (WebSocket Binary v2 + Three.js GLB + Sidecar + Standalone HTTP)
 */

import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { PieBridge } from './pie_bridge.mjs';
import { attachWebSocketServer } from './ws_server.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const MOTION_STUDIO_ROOT = process.env.FORGE_MOTION_STUDIO_ROOT
  ? path.resolve(process.env.FORGE_MOTION_STUDIO_ROOT)
  : path.resolve(__dirname, '..');
const EVIDENCE_DIR = path.join(MOTION_STUDIO_ROOT, 'test-results', 'RallyOn-Web', 'evidence');
const WEB_EVIDENCE_DIR = path.join(MOTION_STUDIO_ROOT, 'test-results', 'MotionStudio-WebJS', 'evidence');

const MIME_MAP = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.glb': 'model/gltf-binary',
  '.txt': 'text/plain; charset=utf-8',
  '': 'text/plain; charset=utf-8',
};

const STANDALONE_PRELOAD_JS = `
(function() {
  if (window.sidecar) return;
  window.sidecar = {
    conversationId: '',
    fetch: (url, opts) => window.fetch(url, opts),
    getWorkspaceUris: async () => [],
    onWorkspaceChange: () => () => {},
    ui: {
      setTabTitle: (t) => { if (t) document.title = t; },
      toggleAuxPane: () => {},
    },
  };
})();
`;

function resolveStaticSafe(reqPathname) {
  const clean = decodeURIComponent(reqPathname).replace(/\\/g, '/');
  if (clean.includes('..')) return null;
  if (clean === '/' || clean === '/index.html') return path.join(__dirname, 'index.html');
  const allowedPrefixes = ['/styles.css', '/app.js', '/modules/', '/vendor/'];
  if (!allowedPrefixes.some((p) => clean === p || clean.startsWith(p))) return null;
  const rel = clean.replace(/^\/+/, '');
  const full = path.resolve(__dirname, rel);
  if (!full.startsWith(path.resolve(__dirname))) return null;
  if (!fs.existsSync(full) || !fs.statSync(full).isFile()) return null;
  return full;
}

function handleApi(bridge, pathname, method, data) {
  if (pathname === '/api/state' && method === 'GET') {
    return { status: 200, json: bridge.getState() };
  }
  if (pathname === '/api/characters' && method === 'GET') {
    return { status: 200, json: { ok: true, characters: bridge.getCharacters() } };
  }
  if (pathname === '/api/doc' && method === 'GET') {
    const out = bridge.loadDocument(String(data.file || 'Hero.json'));
    return { status: out.ok ? 200 : 404, json: out };
  }
  if (pathname === '/api/doc/save' && method === 'POST') {
    const out = bridge.saveDocument(String(data.file || ''), {
      graph: data.graph,
      bindings: data.bindings,
      ownerId: data.ownerId,
      fencingToken: data.fencingToken,
      expectedSha256: data.expectedSha256,
    });
    const status = out.ok ? 200 : (out.error_code === 'LOCKED_BY_OTHER' || out.error_code === 'LEASE_MISMATCH' || out.error_code === 'SHA256_CONFLICT' ? 409 : 400);
    return { status, json: out };
  }
  if (pathname === '/api/asset' && (method === 'GET' || method === 'HEAD')) {
    const charName = path.basename(String(data.character || '').trim());
    const fileName = path.basename(String(data.file || 'rig.glb').trim());
    const ext = path.extname(fileName).toLowerCase();
    if (!charName || !fileName || !['.glb', '.json', '.png'].includes(ext)) {
      return { status: 400, text: 'invalid asset request' };
    }
    const full = path.join(bridge.motionStudioRoot, '.local-assets', charName, fileName);
    if (!fs.existsSync(full) || !fs.statSync(full).isFile()) {
      return { status: 404, text: 'asset not found' };
    }
    return {
      status: 200,
      filePath: full,
      contentType: MIME_MAP[ext] || 'application/octet-stream',
      size: fs.statSync(full).size,
    };
  }
  if (pathname === '/api/evidence' && method === 'GET') {
    const fname = path.basename(String(data.file || ''));
    if (!fname || !fname.endsWith('.png')) return { status: 404, text: 'not found' };
    const full = fs.existsSync(path.join(WEB_EVIDENCE_DIR, fname))
      ? path.join(WEB_EVIDENCE_DIR, fname)
      : path.join(EVIDENCE_DIR, fname);
    if (!fs.existsSync(full)) return { status: 404, text: 'not found' };
    return { status: 200, buf: fs.readFileSync(full), contentType: 'image/png' };
  }
  if (pathname.startsWith('/evidence-web/') && (method === 'GET' || method === 'HEAD')) {
    const fname = path.basename(pathname.slice('/evidence-web/'.length) || 'index.html') || 'index.html';
    const ext = path.extname(fname).toLowerCase();
    if (!['.html', '.png', '.json', '.css', '.js'].includes(ext)) {
      return { status: 404, text: 'not found' };
    }
    const full = path.join(WEB_EVIDENCE_DIR, fname);
    if (!fs.existsSync(full) || !fs.statSync(full).isFile()) {
      return { status: 404, text: 'not found' };
    }
    return {
      status: 200,
      filePath: full,
      contentType: MIME_MAP[ext] || 'application/octet-stream',
      size: fs.statSync(full).size,
    };
  }
  if (pathname === '/api/slot/attach' && method === 'POST') {
    const slot = bridge.getSlot(data.slotId);
    if (!slot) return { status: 404, json: { ok: false, error: 'slot not found' } };
    slot.preferredTarget = String(data.instanceId || '');
    const ok = slot.attach(String(data.host || '127.0.0.1'), Number(data.port || 17650), slot.preferredTarget);
    return { status: 200, json: { ok, slot: slot.toJSON(bridge.fallbackGraph) } };
  }
  if (pathname === '/api/slot/detach' && method === 'POST') {
    const slot = bridge.getSlot(data.slotId);
    if (!slot) return { status: 404, json: { ok: false, error: 'slot not found' } };
    slot.autoAttach = false;
    slot.disconnect(true);
    return { status: 200, json: { ok: true, slot: slot.toJSON(bridge.fallbackGraph) } };
  }
  if (pathname === '/api/slot/auto' && method === 'POST') {
    const slot = bridge.getSlot(data.slotId);
    if (!slot) return { status: 404, json: { ok: false, error: 'slot not found' } };
    slot.autoAttach = Boolean(data.enabled);
    if (slot.autoAttach) bridge.tickAutoAttach();
    return { status: 200, json: { ok: true, autoAttach: slot.autoAttach } };
  }
  if (pathname === '/api/slot/create' && method === 'POST') {
    const slot = bridge.createSlot(String(data.label || ''), String(data.preferredTarget || ''), String(data.characterFile || 'Hero.json'));
    bridge.tickAutoAttach();
    return { status: 200, json: { ok: true, slot: slot.toJSON(bridge.fallbackGraph) } };
  }
  if (pathname === '/api/slot/remove' && method === 'POST') {
    const ok = bridge.removeSlot(String(data.slotId || ''));
    return { status: 200, json: { ok } };
  }
  if (pathname === '/api/event' && method === 'POST') {
    const slot = bridge.getSlot(data.slotId);
    const ok = slot ? slot.raiseEvent(String(data.event || '')) : false;
    return { status: 200, json: { ok } };
  }
  if (pathname === '/api/variable' && method === 'POST') {
    const slot = bridge.getSlot(data.slotId);
    let val = data.value;
    if (data.type === 'bool') val = Boolean(val);
    else if (data.type === 'int') val = Math.round(Number(val) || 0);
    else if (data.type === 'float') val = Number(val) || 0.0;
    const ok = slot ? slot.setVariable(String(data.id || ''), val) : false;
    return { status: 200, json: { ok, id: data.id, value: val } };
  }
  if (pathname === '/api/snapshot' && method === 'POST') {
    const slot = bridge.getSlot(data.slotId);
    const ok = slot ? slot.requestSnapshot() : false;
    return { status: 200, json: { ok } };
  }
  if (pathname === '/api/restore' && method === 'POST') {
    const slot = bridge.getSlot(data.slotId);
    const ok = slot ? slot.restoreSnapshot() : false;
    return { status: 200, json: { ok } };
  }
  if (pathname === '/api/record' && method === 'POST') {
    const slot = bridge.getSlot(data.slotId);
    const res = slot ? slot.toggleRecord() : { ok: false };
    return { status: 200, json: { ok: true, ...res } };
  }
  if (pathname === '/api/slot/stream-config' && method === 'POST') {
    const targetSlots = data.slotId ? [bridge.getSlot(data.slotId)].filter(Boolean) : Array.from(bridge.slots.values());
    for (const s of targetSlots) {
      s.setStreamConfig({
        poseFormat: data.poseFormat ?? data.pose_format,
        hz: data.hz,
        encoding: data.encoding,
      });
    }
    return { status: 200, json: { ok: true, count: targetSlots.length } };
  }
  if (pathname === '/api/locks' && method === 'GET') {
    const files = bridge.listAvailableBehaviorFiles();
    return { status: 200, json: { ok: true, files, locks: files.map((f) => bridge.getLockSummary(f)), policy: bridge.lockPolicy } };
  }
  if (pathname === '/api/locks/acquire' && method === 'POST') {
    const out = bridge.acquireLock(data.file, data.ownerId, data.ownerName, {
      forceSteal: Boolean(data.forceSteal),
      idleAutoRelease: data.idleAutoRelease,
      idleTimeoutSec: data.idleTimeoutSec,
      idleTimeoutMs: data.idleTimeoutMs,
    });
    return { status: out.ok ? 200 : 409, json: out };
  }
  if (pathname === '/api/locks/force-steal' && method === 'POST') {
    const out = bridge.acquireLock(data.file, data.ownerId, data.ownerName, {
      forceSteal: true,
      idleAutoRelease: data.idleAutoRelease,
      idleTimeoutSec: data.idleTimeoutSec,
      idleTimeoutMs: data.idleTimeoutMs,
    });
    return { status: out.ok ? 200 : 409, json: out };
  }
  if (pathname === '/api/locks/release' && method === 'POST') {
    const out = bridge.releaseLock(data.file, data.ownerId, String(data.reason || 'manual'));
    return { status: out.ok ? 200 : 409, json: out };
  }
  if (pathname === '/api/locks/touch' && method === 'POST') {
    const out = bridge.touchLock(data.file, data.ownerId);
    return { status: out.ok ? 200 : 409, json: out };
  }
  if (pathname === '/api/locks/config' && method === 'POST') {
    const out = bridge.setLockConfig(data.file, data.ownerId, {
      idleAutoRelease: data.idleAutoRelease,
      idleTimeoutSec: data.idleTimeoutSec,
      idleTimeoutMs: data.idleTimeoutMs,
    });
    return { status: 200, json: out };
  }
  if (pathname === '/api/locks/request-release' && method === 'POST') {
    const out = bridge.requestUnlock(data.file, data.requesterId, data.requesterName, data.reason);
    return { status: out.ok ? 200 : 409, json: out };
  }
  if (pathname === '/api/locks/respond-release' && method === 'POST') {
    const out = bridge.respondUnlockRequest(data.file, data.requestId, data.ownerId, Boolean(data.accepted), data.nextOwnerName);
    return { status: out.ok ? 200 : 409, json: out };
  }
  if (pathname === '/api/launch' && method === 'POST') {
    return { status: 200, json: bridge.launchTool(String(data.action || '')) };
  }
  return null;
}

function handleWsCommand(bridge, client, rawMsg) {
  let msg;
  try {
    msg = JSON.parse(rawMsg);
  } catch {
    return;
  }
  const cmd = String(msg.cmd || '');
  if (cmd === 'ping') {
    client.sendText({ type: 'pong', ts: Date.now() });
  } else if (cmd === 'subscribe') {
    client.subscribedSlotId = String(msg.slotId || '');
    if (msg.poseFormat) client.poseFormat = String(msg.poseFormat);
    if (msg.hz !== undefined) client.streamHz = Number(msg.hz) || 30;
    client.sendText({ type: 'state', data: bridge.getState(true, true) });
  } else if (cmd === 'stream_config') {
    if (msg.poseFormat) client.poseFormat = String(msg.poseFormat);
    if (msg.hz !== undefined) client.streamHz = Number(msg.hz) || 30;
    const targetSlots = msg.slotId ? [bridge.getSlot(msg.slotId)].filter(Boolean) : Array.from(bridge.slots.values());
    for (const s of targetSlots) s.setStreamConfig({ poseFormat: client.poseFormat, hz: client.streamHz });
  } else if (cmd === 'raise_event') {
    const s = bridge.getSlot(msg.slotId);
    const ok = s ? s.raiseEvent(String(msg.event || '')) : false;
    client.sendText({ type: 'cmd_ack', cmd, ok });
  } else if (cmd === 'set_variable') {
    const s = bridge.getSlot(msg.slotId);
    const ok = s ? s.setVariable(String(msg.id || ''), msg.value) : false;
    client.sendText({ type: 'cmd_ack', cmd, ok });
  } else if (cmd === 'snapshot') {
    const s = bridge.getSlot(msg.slotId);
    const ok = s ? s.requestSnapshot() : false;
    client.sendText({ type: 'cmd_ack', cmd, ok });
  } else if (cmd === 'restore') {
    const s = bridge.getSlot(msg.slotId);
    const ok = s ? s.restoreSnapshot() : false;
    client.sendText({ type: 'cmd_ack', cmd, ok });
  }
}

export async function startServer({ port: optPort, host: optHost, motionStudioRoot } = {}) {
  const rootDir = motionStudioRoot ? path.resolve(motionStudioRoot) : MOTION_STUDIO_ROOT;
  const bridge = new PieBridge(rootDir);

  const isSidecar = Boolean(process.env.ANTIGRAVITY_SIDECAR_WEB_PORT && process.env.ANTIGRAVITY_LS_ADDRESS);
  if (isSidecar) {
    const { SidecarApp, Response } = await import('sidecar_sdk');
    const app = new SidecarApp();
    app.page('/', () => fs.readFileSync(path.join(__dirname, 'index.html'), 'utf-8'));

    const staticList = [
      '/styles.css', '/app.js',
      '/modules/motion_fsm.js', '/modules/transport_ws.js', '/modules/viewport_3d.js',
      '/modules/graph_canvas.js', '/modules/timeline_canvas.js',
      '/vendor/three/three.module.js', '/vendor/three/three.core.js',
      '/vendor/three/loaders/GLTFLoader.js', '/vendor/three/utils/BufferGeometryUtils.js',
      '/vendor/three/utils/SkeletonUtils.js',
    ];
    for (const route of staticList) {
      const full = resolveStaticSafe(route);
      if (!full) continue;
      const ext = path.extname(full).toLowerCase();
      app.api(route, () => new Response(fs.readFileSync(full, 'utf-8'), { contentType: MIME_MAP[ext] || 'text/plain' }), 'GET');
    }

    const routes = [
      ['/api/state', 'GET'],
      ['/api/characters', 'GET'],
      ['/api/doc', 'GET'],
      ['/api/doc/save', 'POST'],
      ['/api/asset', 'GET'],
      ['/api/evidence', 'GET'],
      ['/api/slot/attach', 'POST'],
      ['/api/slot/detach', 'POST'],
      ['/api/slot/auto', 'POST'],
      ['/api/slot/create', 'POST'],
      ['/api/slot/remove', 'POST'],
      ['/api/event', 'POST'],
      ['/api/variable', 'POST'],
      ['/api/snapshot', 'POST'],
      ['/api/restore', 'POST'],
      ['/api/record', 'POST'],
      ['/api/slot/stream-config', 'POST'],
      ['/api/locks', 'GET'],
      ['/api/locks/acquire', 'POST'],
      ['/api/locks/force-steal', 'POST'],
      ['/api/locks/release', 'POST'],
      ['/api/locks/touch', 'POST'],
      ['/api/locks/config', 'POST'],
      ['/api/locks/request-release', 'POST'],
      ['/api/locks/respond-release', 'POST'],
      ['/api/launch', 'POST'],
    ];

    for (const [route, method] of routes) {
      app.api(route, (data) => {
        const res = handleApi(bridge, route, method, data || {});
        if (!res) return new Response('not found', { status: 404 });
        if (res.filePath) {
          return new Response(fs.readFileSync(res.filePath), { status: 200, contentType: res.contentType });
        }
        if (res.buf) {
          return new Response(res.buf, {
            status: res.status || 200,
            contentType: res.contentType || 'application/octet-stream',
            headers: { 'Cache-Control': 'no-cache' },
          });
        }
        if (res.text !== undefined) {
          return new Response(res.text, { status: res.status || 200, contentType: 'text/plain; charset=utf-8' });
        }
        return res.json;
      }, method);
    }

    return app.run();
  }

  let port = optPort !== undefined ? Number(optPort) : Number(process.env.PORT || 8745);
  let host = optHost || process.env.HOST || '0.0.0.0';
  for (let i = 2; i < process.argv.length; i++) {
    if (process.argv[i] === '--port' && process.argv[i + 1]) port = Number(process.argv[++i]);
    if (process.argv[i] === '--host' && process.argv[i + 1]) host = process.argv[++i];
  }

  const server = http.createServer((req, res) => {
    const url = new URL(req.url || '/', `http://127.0.0.1:${port || 8745}`);
    const isRead = req.method === 'GET' || req.method === 'HEAD';

    if (isRead && url.pathname === '/favicon.ico') {
      res.writeHead(204);
      res.end();
      return;
    }

    if (isRead && url.pathname === '/preload.js') {
      res.writeHead(200, { 'Content-Type': 'application/javascript; charset=utf-8' });
      res.end(req.method === 'HEAD' ? undefined : STANDALONE_PRELOAD_JS);
      return;
    }

    if (isRead) {
      const staticFile = resolveStaticSafe(url.pathname);
      if (staticFile) {
        const ext = path.extname(staticFile).toLowerCase();
        const stat = fs.statSync(staticFile);
        res.writeHead(200, {
          'Content-Type': MIME_MAP[ext] || 'application/octet-stream',
          'Content-Length': stat.size,
          'Cache-Control': 'no-cache',
        });
        if (req.method === 'HEAD') { res.end(); return; }
        fs.createReadStream(staticFile).pipe(res);
        return;
      }
    }

    if (req.method === 'GET' && url.pathname === '/api/events') {
      res.writeHead(200, {
        'Content-Type': 'text/event-stream; charset=utf-8',
        'Cache-Control': 'no-cache, no-transform',
        Connection: 'keep-alive',
      });
      const sendSse = (evName, payload) => {
        res.write(`event: ${evName}\ndata: ${JSON.stringify(payload)}\n\n`);
      };
      sendSse('state', bridge.getState());
      const unsub = bridge.addSseClient(sendSse);
      const ka = setInterval(() => {
        try { res.write(': keepalive\n\n'); } catch { /* ignore */ }
      }, 15000);
      ka.unref?.();
      req.on('close', () => {
        clearInterval(ka);
        unsub();
      });
      return;
    }

    const chunks = [];
    req.on('data', (chunk) => { chunks.push(chunk); });
    req.on('end', () => {
      try {
        const data = {};
        for (const [k, v] of url.searchParams.entries()) data[k] = v;
        if (chunks.length) {
          const body = Buffer.concat(chunks).toString('utf-8');
          if (body) Object.assign(data, JSON.parse(body));
        }
        const out = handleApi(bridge, url.pathname, req.method, data);
        if (!out) {
          res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
          res.end('Not found');
          return;
        }
        if (out.filePath) {
          res.writeHead(out.status || 200, {
            'Content-Type': out.contentType,
            'Content-Length': out.size,
            'Cache-Control': 'no-cache',
          });
          if (req.method === 'HEAD') { res.end(); return; }
          fs.createReadStream(out.filePath).pipe(res);
          return;
        }
        if (out.buf) {
          res.writeHead(out.status || 200, { 'Content-Type': out.contentType, 'Cache-Control': 'no-cache' });
          res.end(req.method === 'HEAD' ? undefined : out.buf);
          return;
        }
        if (out.text !== undefined) {
          res.writeHead(out.status || 200, { 'Content-Type': 'text/plain; charset=utf-8' });
          res.end(req.method === 'HEAD' ? undefined : out.text);
          return;
        }
        res.writeHead(out.status || 200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-cache' });
        res.end(req.method === 'HEAD' ? undefined : JSON.stringify(out.json));
      } catch (err) {
        res.writeHead(500, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify({ ok: false, error: err.message }));
      }
    });
  });

  const wsHub = attachWebSocketServer(server, {
    path: '/ws',
    onConnection(client) {
      const remove = bridge.addWsClient(client);
      client.sendText({ type: 'welcome', wsId: client.id, binaryVersion: 2 });
      client.sendText({ type: 'state', data: bridge.getState(true, true) });
      client.onMessage = (ev) => {
        if (ev.type === 'text') handleWsCommand(bridge, client, ev.text);
      };
      const prevClose = client.onClose;
      client.onClose = () => {
        remove();
        if (prevClose) prevClose();
      };
    },
  });

  server.on('close', () => {
    wsHub.closeAll();
    bridge.destroy();
  });

  return new Promise((resolve) => {
    server.listen(port, host, () => {
      const actualPort = server.address()?.port || port;
      console.log(`[forge-motion-studio] Web Studio listening on http://${host}:${actualPort}/ (root=${rootDir})`);
      resolve({ server, bridge, wsHub, port: actualPort });
    });
  });
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  startServer();
}
