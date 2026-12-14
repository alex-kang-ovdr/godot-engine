/**
 * Forge Motion Studio — Dual-Mode Web Server
 *
 * 1. Antigravity Sidebar UI Plugin Mode: when ANTIGRAVITY_SIDECAR_WEB_PORT is set,
 *    mounts cleanly onto Antigravity's native `sidecar_sdk` (`SidecarApp`).
 * 2. Standalone Web Server Mode: when executed directly (`node server.mjs --port 8745`),
 *    serves the exact same Web Studio UI & live PIE TCP bridge over HTTP so it works in
 *    any browser (desktop/mobile/Antigravity built-in browser).
 */

import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { PieBridge } from './pie_bridge.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const MOTION_STUDIO_ROOT = process.env.FORGE_MOTION_STUDIO_ROOT
  ? path.resolve(process.env.FORGE_MOTION_STUDIO_ROOT)
  : path.resolve(__dirname, '..');
const EVIDENCE_DIR = path.join(MOTION_STUDIO_ROOT, 'test-results', 'RallyOn-Web', 'evidence');

const bridge = new PieBridge(MOTION_STUDIO_ROOT);

const STATIC_FILES = {
  '/styles.css': ['styles.css', 'text/css; charset=utf-8'],
  '/app.js': ['app.js', 'application/javascript; charset=utf-8'],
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

function handleApi(pathname, method, data) {
  if (pathname === '/api/state' && method === 'GET') {
    return { status: 200, json: bridge.getState() };
  }
  if (pathname === '/api/evidence' && method === 'GET') {
    const fname = path.basename(String(data.file || ''));
    if (!fname || !fname.endsWith('.png')) return { status: 404, text: 'not found' };
    const full = path.join(EVIDENCE_DIR, fname);
    if (!fs.existsSync(full)) return { status: 404, text: 'not found' };
    return { status: 200, buf: fs.readFileSync(full), contentType: 'image/png' };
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
    const slot = bridge.createSlot(String(data.label || ''), String(data.preferredTarget || ''));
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

export async function startServer() {
  const isSidecar = Boolean(process.env.ANTIGRAVITY_SIDECAR_WEB_PORT && process.env.ANTIGRAVITY_LS_ADDRESS);
  if (isSidecar) {
    const { SidecarApp, Response } = await import('sidecar_sdk');
    const app = new SidecarApp();
    app.page('/', () => fs.readFileSync(path.join(__dirname, 'index.html'), 'utf-8'));

    for (const [route, [file, type]] of Object.entries(STATIC_FILES)) {
      app.api(route, () => new Response(fs.readFileSync(path.join(__dirname, file), 'utf-8'), { contentType: type }), 'GET');
    }

    const routes = [
      ['/api/state', 'GET'],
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
        const res = handleApi(route, method, data || {});
        if (!res) return new Response('not found', { status: 404 });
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

  // Standalone HTTP server mode
  let port = Number(process.env.PORT || 8745);
  let host = process.env.HOST || '0.0.0.0';
  for (let i = 2; i < process.argv.length; i++) {
    if (process.argv[i] === '--port' && process.argv[i + 1]) port = Number(process.argv[++i]);
    if (process.argv[i] === '--host' && process.argv[i + 1]) host = process.argv[++i];
  }

  const server = http.createServer((req, res) => {
    const url = new URL(req.url, `http://127.0.0.1:${port}`);
    const isRead = req.method === 'GET' || req.method === 'HEAD';
    if (isRead && (url.pathname === '/' || url.pathname === '/index.html')) {
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-cache' });
      res.end(req.method === 'HEAD' ? undefined : fs.readFileSync(path.join(__dirname, 'index.html'), 'utf-8'));
      return;
    }
    if (isRead && url.pathname === '/preload.js') {
      res.writeHead(200, { 'Content-Type': 'application/javascript; charset=utf-8' });
      res.end(req.method === 'HEAD' ? undefined : STANDALONE_PRELOAD_JS);
      return;
    }
    if (isRead && STATIC_FILES[url.pathname]) {
      const [file, type] = STATIC_FILES[url.pathname];
      res.writeHead(200, { 'Content-Type': type, 'Cache-Control': 'no-cache' });
      res.end(req.method === 'HEAD' ? undefined : fs.readFileSync(path.join(__dirname, file), 'utf-8'));
      return;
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

    let body = '';
    req.on('data', (chunk) => { body += chunk; });
    req.on('end', () => {
      try {
        const data = {};
        for (const [k, v] of url.searchParams.entries()) data[k] = v;
        if (body) Object.assign(data, JSON.parse(body));
        const out = handleApi(url.pathname, req.method, data);
        if (!out) {
          res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
          res.end('Not found');
          return;
        }
        if (out.buf) {
          res.writeHead(out.status || 200, { 'Content-Type': out.contentType, 'Cache-Control': 'no-cache' });
          res.end(out.buf);
          return;
        }
        if (out.text !== undefined) {
          res.writeHead(out.status || 200, { 'Content-Type': 'text/plain; charset=utf-8' });
          res.end(out.text);
          return;
        }
        res.writeHead(out.status || 200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-cache' });
        res.end(JSON.stringify(out.json));
      } catch (err) {
        res.writeHead(500, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify({ ok: false, error: err.message }));
      }
    });
  });

  return new Promise((resolve) => {
    server.listen(port, host, () => {
      console.log(`[forge-motion-studio] Standalone Web Studio listening on http://${host}:${port}/ (root=${MOTION_STUDIO_ROOT})`);
      resolve(server);
    });
  });
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  startServer();
}
