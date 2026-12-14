#!/usr/bin/env node
'use strict';
/**
 * Self-contained Godot 4.7.2 Web Editor + Evidence Gallery server for standalone
 * PlayForge Motion Studio (with Hero 85-bone Demo, 9-step Authoring Replay &
 * integrated standalone Animation Runtime — zero tooltime coupling to animation_studio).
 *
 * Performance & Korean UI features:
 * - Pre-compressed gzip/brotli disk+memory cache for 92 MB godot.editor.wasm (~22 MB gzip / ~18 MB br)
 * - Single-request gzipped binary `/api/project-bundle` (replaces 56 round-trips)
 * - Excludes auto-extracted desktop PNGs (`hero_skin_*.png`, `soldier_skin_*.png`) from WASM mount
 * - Serves bundled OFL Pretendard Korean subset font (`motion_ui_kr.ttf`) for zero-mojibake Web Editor UI
 */

const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const zlib = require('node:zlib');
const { spawn } = require('node:child_process');

const WEB_DIR = __dirname;
const CACHE_DIR = path.join(WEB_DIR, '.cache');
const PROJECT_DIR = path.resolve(WEB_DIR, '..');
const WORKTREES_ROOT = path.resolve(PROJECT_DIR, '..', '..', '..');
const MAIN_REPO_ROOT = path.resolve(WORKTREES_ROOT, '..', 'GoDotProjects');

const DEMO_SCENES = {
  workspace: 'res://motion_workspace_3d.tscn',
  demo: 'res://demo.tscn',
  hero: 'res://hero_demo.tscn',
  runtime: 'res://runtime_demo.tscn',
  compare: 'res://havok_47_compare.tscn',
};

function parseArgs(argv) {
  const out = { host: '127.0.0.1', port: 4795, vendorDir: '' };
  for (let i = 2; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--port' && argv[i + 1]) out.port = Number(argv[++i]);
    else if (a === '--host' && argv[i + 1]) out.host = argv[++i];
    else if (a === '--vendor-dir' && argv[i + 1]) out.vendorDir = argv[++i];
  }
  return out;
}

function resolveVendorDir(cliVendor) {
  const candidates = [
    cliVendor,
    process.env.GODOT_WEB_EDITOR_DIR || '',
    path.join(WEB_DIR, 'vendor'),
    path.join(WORKTREES_ROOT, 'Forge-AgentReplay', 'forge', 'OfficialGodot', 'vendor'),
  ].filter(Boolean);
  for (const dir of candidates) {
    if (fs.existsSync(path.join(dir, 'godot.editor.wasm')) && fs.existsSync(path.join(dir, 'godot.editor.js'))) {
      return path.resolve(dir);
    }
  }
  return '';
}

function resolveLocalForkEditor() {
  const candidates = [
    process.env.GODOT_LOCAL_FORK_EDITOR || '',
    path.join(WORKTREES_ROOT, 'Godot-Refactoring-Multiplayer', 'bin', 'godot.windows.editor.x86_64.exe'),
    path.join(WORKTREES_ROOT, 'Godot-Refactoring-Multiplayer', 'bin', 'godot.windows.editor.x86_64.console.exe'),
    path.join(WORKTREES_ROOT, 'Forge-Refactoring-engine', 'bin', 'godot.windows.editor.x86_64.exe'),
    path.join(MAIN_REPO_ROOT, 'Godot_v4.7.2-stable_win64.exe'),
  ].filter(Boolean);
  for (const bin of candidates) {
    if (fs.existsSync(bin)) return path.resolve(bin);
  }
  return '';
}

function isLoopbackDirectRequest(req) {
  const ip = String((req.socket && req.socket.remoteAddress) || '');
  const isLocalIp = ip === '127.0.0.1' || ip === '::1' || ip === '::ffff:127.0.0.1';
  const forwarded = Boolean(req.headers['x-forwarded-for'] || req.headers['cf-connecting-ip'] || req.headers['cf-ray']);
  return isLocalIp && !forwarded;
}

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.wasm': 'application/wasm',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.svg': 'image/svg+xml',
  '.glb': 'model/gltf-binary',
  '.res': 'application/octet-stream',
  '.tres': 'text/plain; charset=utf-8',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff2': 'font/woff2',
  '.fbx': 'application/octet-stream',
  '.gd': 'text/plain; charset=utf-8',
  '.tscn': 'text/plain; charset=utf-8',
  '.cfg': 'text/plain; charset=utf-8',
  '.godot': 'text/plain; charset=utf-8',
};

const COMPRESSIBLE_EXTS = new Set([
  '.wasm', '.js', '.mjs', '.html', '.css', '.json', '.svg',
  '.gd', '.tscn', '.tres', '.cfg', '.godot', '.ttf', '.otf', '.res', '.glb',
]);

// Mount only the lean project files needed for fast Web Editor WASM boot
const SKIP_DIRS = new Set(['.godot', 'web_editor', 'universal_web', 'bin', '__pycache__', 'tests', 'docs', 'tools', 'recorded', 'recorded_v03', 'generated', 'fixtures', 'havok_compare']);
const SKIP_FILES = new Set([
  '.gitignore', '.gdignore', 'MANIFEST.json', 'SHA256SUMS.txt', 'Web_v4_Review_Session.json',
  'havok_47_compare.gd', 'havok_47_compare.tscn',
]);
const SKIP_EXTS = new Set(['.py', '.md', '.dll', '.lib', '.exp', '.obj', '.uid', '.import', '.cmd', '.bat']);
const SKIP_EXTRACTED_TEX = /^(hero_skin_|soldier_skin_).*\.png$/i;

function collectProjectFiles(rootDir, relBase = '') {
  const list = [];
  const entries = fs.readdirSync(path.join(rootDir, relBase), { withFileTypes: true });
  for (const ent of entries) {
    const rel = relBase ? `${relBase}/${ent.name}` : ent.name;
    if (ent.isDirectory()) {
      if (SKIP_DIRS.has(ent.name)) continue;
      list.push(...collectProjectFiles(rootDir, rel));
    } else if (ent.isFile()) {
      if (SKIP_FILES.has(ent.name)) continue;
      if (SKIP_EXTS.has(path.extname(ent.name).toLowerCase())) continue;
      if (SKIP_EXTRACTED_TEX.test(ent.name)) continue;
      const st = fs.statSync(path.join(rootDir, rel));
      list.push({ path: rel, size: st.size, mtimeMs: st.mtimeMs });
    }
  }
  return list;
}

function setSecurityHeaders(res) {
  res.setHeader('Cross-Origin-Opener-Policy', 'same-origin');
  res.setHeader('Cross-Origin-Embedder-Policy', 'require-corp');
  res.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
}

function pickEncoding(req) {
  const ae = String(req.headers['accept-encoding'] || '').toLowerCase();
  if (ae.includes('br')) return 'br';
  if (ae.includes('gzip')) return 'gzip';
  return '';
}

function sendJson(res, status, obj) {
  setSecurityHeaders(res);
  const body = Buffer.from(JSON.stringify(obj, null, 2), 'utf-8');
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': body.length, 'Cache-Control': 'no-store' });
  res.end(body);
}

// Persistent disk cache for pre-compressed heavy vendor assets (e.g., 92MB godot.editor.wasm -> ~22MB gz)
function getCachedCompressedVendorPath(absPath, enc) {
  if (!enc || (enc !== 'gzip' && enc !== 'br')) return null;
  try {
    fs.mkdirSync(CACHE_DIR, { recursive: true });
    const st = fs.statSync(absPath);
    const key = `${path.basename(absPath)}.${st.size}.${Math.floor(st.mtimeMs)}.${enc === 'br' ? 'br' : 'gz'}`;
    const outPath = path.join(CACHE_DIR, key);
    if (fs.existsSync(outPath)) return outPath;
    return null;
  } catch (_) {
    return null;
  }
}

const warmingSet = new Set();
function warmVendorCompression(absPath, enc) {
  if (!absPath || !fs.existsSync(absPath)) return;
  const tag = `${absPath}:${enc}`;
  if (warmingSet.has(tag)) return;
  if (getCachedCompressedVendorPath(absPath, enc)) return;
  warmingSet.add(tag);
  try {
    fs.mkdirSync(CACHE_DIR, { recursive: true });
    const st = fs.statSync(absPath);
    const key = `${path.basename(absPath)}.${st.size}.${Math.floor(st.mtimeMs)}.${enc === 'br' ? 'br' : 'gz'}`;
    const outPath = path.join(CACHE_DIR, key);
    const tmpPath = `${outPath}.tmp.${process.pid}`;
    const comp = enc === 'br'
      ? zlib.createBrotliCompress({ params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 4 } })
      : zlib.createGzip({ level: 6 });
    const inp = fs.createReadStream(absPath);
    const out = fs.createWriteStream(tmpPath);
    inp.pipe(comp).pipe(out);
    out.on('finish', () => {
      try {
        fs.renameSync(tmpPath, outPath);
        const cSt = fs.statSync(outPath);
        console.log(`VENDOR_CACHE_READY file=${path.basename(absPath)} enc=${enc} rawMB=${(st.size / 1048576).toFixed(1)} compMB=${(cSt.size / 1048576).toFixed(1)}`);
      } catch (_) {}
      warmingSet.delete(tag);
    });
    out.on('error', () => {
      try { fs.unlinkSync(tmpPath); } catch (_) {}
      warmingSet.delete(tag);
    });
  } catch (_) {
    warmingSet.delete(tag);
  }
}

let cachedBundle = null; // { signature, rawBuf, gzBuf, brBuf, fileCount, rawBytes }

function buildProjectBundle() {
  const files = collectProjectFiles(PROJECT_DIR);
  const sig = files.map((f) => `${f.path}:${f.size}:${Math.floor(f.mtimeMs)}`).join('|');
  if (cachedBundle && cachedBundle.signature === sig) {
    return cachedBundle;
  }
  const meta = files.map((f) => ({ path: f.path, size: f.size }));
  const headerBuf = Buffer.from(JSON.stringify({ files: meta }), 'utf-8');
  const lenBuf = Buffer.allocUnsafe(4);
  lenBuf.writeUInt32LE(headerBuf.length, 0);
  const parts = [lenBuf, headerBuf];
  let totalRaw = 0;
  for (const f of files) {
    const data = fs.readFileSync(path.join(PROJECT_DIR, f.path));
    parts.push(data);
    totalRaw += data.length;
  }
  const rawBuf = Buffer.concat(parts);
  const gzBuf = zlib.gzipSync(rawBuf, { level: 6 });
  cachedBundle = {
    signature: sig,
    rawBuf,
    gzBuf,
    brBuf: null,
    fileCount: files.length,
    rawBytes: totalRaw,
  };
  return cachedBundle;
}

function sendFile(req, res, absPath, opts = {}) {
  if (!fs.existsSync(absPath) || !fs.statSync(absPath).isFile()) {
    setSecurityHeaders(res);
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not found');
    return;
  }
  const ext = path.extname(absPath).toLowerCase();
  const st = fs.statSync(absPath);
  const isImmutable = Boolean(opts.immutable);
  const cacheHeader = isImmutable
    ? 'public, max-age=86400, immutable'
    : (ext === '.wasm' || ext === '.glb' || ext === '.res' || ext === '.ttf' ? 'public, max-age=3600' : 'no-cache');
  const contentType = MIME[ext] || 'application/octet-stream';
  setSecurityHeaders(res);

  const enc = COMPRESSIBLE_EXTS.has(ext) ? pickEncoding(req) : '';

  // 1) Serve pre-compressed vendor file if available on disk (zero CPU overhead!)
  if (isImmutable && enc) {
    const cached = getCachedCompressedVendorPath(absPath, enc) || (enc === 'br' ? getCachedCompressedVendorPath(absPath, 'gzip') : null);
    if (cached) {
      const usedEnc = cached.endsWith('.br') ? 'br' : 'gzip';
      const cSt = fs.statSync(cached);
      res.writeHead(200, {
        'Content-Type': contentType,
        'Content-Encoding': usedEnc,
        'Content-Length': cSt.size,
        'Vary': 'Accept-Encoding',
        'Cache-Control': cacheHeader,
        'X-Uncompressed-Length': String(st.size),
      });
      fs.createReadStream(cached).pipe(res);
      return;
    }
    // Kick off background cache warming and stream fast gzip on the fly
    warmVendorCompression(absPath, 'gzip');
    if (st.size > 1024 * 512) {
      res.writeHead(200, {
        'Content-Type': contentType,
        'Content-Encoding': 'gzip',
        'Vary': 'Accept-Encoding',
        'Cache-Control': cacheHeader,
        'X-Uncompressed-Length': String(st.size),
      });
      fs.createReadStream(absPath).pipe(zlib.createGzip({ level: 4 })).pipe(res);
      return;
    }
  }

  // 2) On-the-fly gzip for medium compressible assets (> 2 KB)
  if (enc && st.size > 2048) {
    res.writeHead(200, {
      'Content-Type': contentType,
      'Content-Encoding': 'gzip',
      'Vary': 'Accept-Encoding',
      'Cache-Control': cacheHeader,
    });
    fs.createReadStream(absPath).pipe(zlib.createGzip({ level: 5 })).pipe(res);
    return;
  }

  res.writeHead(200, {
    'Content-Type': contentType,
    'Content-Length': st.size,
    'Cache-Control': cacheHeader,
  });
  fs.createReadStream(absPath).pipe(res);
}

function safeJoin(baseDir, subPath) {
  const norm = path.normalize(subPath).replace(/^([/\\])+/, '');
  const full = path.resolve(baseDir, norm);
  if (!full.startsWith(path.resolve(baseDir))) return null;
  return full;
}

const args = parseArgs(process.argv);
const vendorDir = resolveVendorDir(args.vendorDir);
const UNIVERSAL_DIR = path.join(PROJECT_DIR, 'universal_web');

// Engine-Agnostic Live HTTP + SSE Bridge state (Unreal / Unity / Godot / Three.js / C++ / Rust)
let universalBridgeState = {
  schema: 'playforge.universal-bridge/v1',
  status: 'ready',
  engineProfile: 'canonical',
  commitId: 'c000',
  revision: 0,
  clipId: 'clip:walk',
  frame: 15,
  updatedAt: new Date().toISOString(),
  locals: {},
};
const sseClients = new Set();

function broadcastBridgePose(payload) {
  const frameText = `event: pose\ndata: ${JSON.stringify(payload)}\n\n`;
  for (const clientRes of sseClients) {
    try { clientRes.write(frameText); }
    catch (_) { sseClients.delete(clientRes); }
  }
}

// Background pre-warm compressed godot.editor.wasm & godot.editor.js so downloads are 4x faster immediately
if (vendorDir) {
  setTimeout(() => {
    warmVendorCompression(path.join(vendorDir, 'godot.editor.wasm'), 'gzip');
    warmVendorCompression(path.join(vendorDir, 'godot.editor.js'), 'gzip');
    warmVendorCompression(path.join(vendorDir, 'godot.editor.wasm'), 'br');
  }, 100);
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);
  const p = decodeURIComponent(url.pathname);
  setSecurityHeaders(res);

  if (p === '/' || p === '/index.html') {
    return sendFile(req, res, path.join(WEB_DIR, 'index.html'));
  }
  if (p === '/studio' || p === '/universal' || p === '/universal/' || p === '/universal/index.html') {
    return sendFile(req, res, path.join(UNIVERSAL_DIR, 'studio.html'));
  }
  if (p.startsWith('/universal/')) {
    const target = safeJoin(UNIVERSAL_DIR, p.slice('/universal/'.length));
    return target ? sendFile(req, res, target) : sendJson(res, 403, { ok: false });
  }
  if (p === '/api/universal/default-document') {
    return sendFile(req, res, path.join(PROJECT_DIR, 'addons', 'playforge_motion', 'resources', 'default_document.json'));
  }
  if (p === '/api/universal/review-session') {
    const sessionPath = path.join(PROJECT_DIR, 'samples', 'Web_v4_Review_Session.json');
    return sendFile(req, res, sessionPath);
  }
  if (p === '/api/universal/bridge/state') {
    res.setHeader('Access-Control-Allow-Origin', '*');
    res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
    if (req.method === 'OPTIONS') {
      res.writeHead(204);
      return res.end();
    }
    if (req.method === 'POST') {
      const chunks = [];
      let total = 0;
      req.on('data', (chunk) => {
        total += chunk.length;
        if (total <= 4 * 1024 * 1024) chunks.push(chunk);
      });
      req.on('end', () => {
        try {
          const body = JSON.parse(Buffer.concat(chunks).toString('utf-8'));
          universalBridgeState = { ...universalBridgeState, ...body, updatedAt: new Date().toISOString() };
          broadcastBridgePose(universalBridgeState);
          return sendJson(res, 200, { ok: true, subscribers: sseClients.size, updatedAt: universalBridgeState.updatedAt });
        } catch (err) {
          return sendJson(res, 400, { ok: false, error: err.message });
        }
      });
      return;
    }
    return sendJson(res, 200, { ...universalBridgeState, subscribers: sseClients.size });
  }
  if (p === '/api/universal/bridge/events') {
    res.writeHead(200, {
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache',
      'Connection': 'keep-alive',
      'Access-Control-Allow-Origin': '*',
    });
    res.write(`event: pose\ndata: ${JSON.stringify(universalBridgeState)}\n\n`);
    sseClients.add(res);
    const keepAlive = setInterval(() => {
      try { res.write(': ping\n\n'); } catch (_) { clearInterval(keepAlive); sseClients.delete(res); }
    }, 25000);
    req.on('close', () => {
      clearInterval(keepAlive);
      sseClients.delete(res);
    });
    return;
  }
  if (p === '/editor-frame.html') {
    return sendFile(req, res, path.join(WEB_DIR, 'editor_frame.html'));
  }
  if (p === '/gallery' || p === '/gallery.html') {
    return sendFile(req, res, path.join(WEB_DIR, 'gallery.html'));
  }
  if (p === '/compare' || p === '/compare.html') {
    return sendFile(req, res, path.join(WEB_DIR, 'compare.html'));
  }
  if (p === '/api/havok-47-report') {
    const repPath = path.join(PROJECT_DIR, 'docs', 'havok_47_comparison_report.json');
    return sendFile(req, res, repPath);
  }
  if (p === '/api/havok-47-screenshots') {
    const dir = path.join(PROJECT_DIR, 'docs', 'screenshots_havok_47');
    const items = fs.existsSync(dir)
      ? fs.readdirSync(dir).filter((f) => f.endsWith('.png')).sort().map((f) => ({
          name: f,
          url: '/docs/screenshots_havok_47/' + encodeURIComponent(f),
          bytes: fs.statSync(path.join(dir, f)).size,
        }))
      : [];
    return sendJson(res, 200, { ok: true, items });
  }
  if (p === '/api/health') {
    const wasmPath = vendorDir ? path.join(vendorDir, 'godot.editor.wasm') : '';
    return sendJson(res, 200, {
      ok: true,
      project: 'PlayForge Motion Studio',
      vendorAvailable: Boolean(vendorDir),
      wasmCompressedCached: Boolean(wasmPath && (getCachedCompressedVendorPath(wasmPath, 'gzip') || getCachedCompressedVendorPath(wasmPath, 'br'))),
      koreanFontExists: fs.existsSync(path.join(PROJECT_DIR, 'addons', 'playforge_motion', 'resources', 'motion_ui_kr.ttf')),
      localForkEditor: Boolean(resolveLocalForkEditor()),
      heroSkinExists: fs.existsSync(path.join(PROJECT_DIR, 'samples', 'hero', 'hero_skin.glb')),
      heroMotionExists: fs.existsSync(path.join(PROJECT_DIR, 'samples', 'hero', 'hero_motion.res')),
    });
  }
  if (p === '/api/project-manifest') {
    const files = collectProjectFiles(PROJECT_DIR).map(({ path: fp, size }) => ({ path: fp, size }));
    const totalBytes = files.reduce((acc, f) => acc + f.size, 0);
    return sendJson(res, 200, { ok: true, files, totalBytes });
  }
  if (p === '/api/project-bundle') {
    const bundle = buildProjectBundle();
    const enc = pickEncoding(req);
    if (enc) {
      res.writeHead(200, {
        'Content-Type': 'application/octet-stream',
        'Content-Encoding': 'gzip',
        'Content-Length': bundle.gzBuf.length,
        'Vary': 'Accept-Encoding',
        'Cache-Control': 'no-cache',
        'X-Bundle-Files': String(bundle.fileCount),
        'X-Bundle-Raw-Bytes': String(bundle.rawBytes),
      });
      res.end(bundle.gzBuf);
    } else {
      res.writeHead(200, {
        'Content-Type': 'application/octet-stream',
        'Content-Length': bundle.rawBuf.length,
        'Cache-Control': 'no-cache',
        'X-Bundle-Files': String(bundle.fileCount),
        'X-Bundle-Raw-Bytes': String(bundle.rawBytes),
      });
      res.end(bundle.rawBuf);
    }
    return;
  }
  if (p === '/api/editor-dock-screenshots') {
    const dir = path.join(PROJECT_DIR, 'docs', 'screenshots_editor_docks');
    const items = fs.existsSync(dir)
      ? fs.readdirSync(dir).filter((f) => f.endsWith('.png')).sort().map((f) => ({
          name: f,
          url: '/docs/screenshots_editor_docks/' + encodeURIComponent(f),
          bytes: fs.statSync(path.join(dir, f)).size,
        }))
      : [];
    return sendJson(res, 200, { ok: true, items });
  }
  if (p === '/api/screenshots') {
    const dir = path.join(PROJECT_DIR, 'docs', 'screenshots_hero');
    const items = fs.existsSync(dir)
      ? fs.readdirSync(dir).filter((f) => f.endsWith('.png')).sort().map((f) => ({
          name: f,
          url: '/docs/screenshots_hero/' + encodeURIComponent(f),
          bytes: fs.statSync(path.join(dir, f)).size,
        }))
      : [];
    return sendJson(res, 200, { ok: true, items });
  }
  if (p.startsWith('/vendor/')) {
    if (!vendorDir) {
      res.writeHead(503, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Godot Web Editor WASM vendor directory not found.');
      return;
    }
    const target = safeJoin(vendorDir, p.slice('/vendor/'.length));
    return target ? sendFile(req, res, target, { immutable: true }) : sendJson(res, 403, { ok: false });
  }
  if (p.startsWith('/project/')) {
    const target = safeJoin(PROJECT_DIR, p.slice('/project/'.length));
    return target ? sendFile(req, res, target) : sendJson(res, 403, { ok: false });
  }
  if (p.startsWith('/docs/')) {
    const target = safeJoin(path.join(PROJECT_DIR, 'docs'), p.slice('/docs/'.length));
    return target ? sendFile(req, res, target) : sendJson(res, 403, { ok: false });
  }
  if (p === '/launch-local-editor' || p === '/launch-local-demo') {
    if (!isLoopbackDirectRequest(req)) {
      return sendJson(res, 403, { ok: false, error: 'Loopback only' });
    }
    const bin = resolveLocalForkEditor();
    if (!bin) return sendJson(res, 404, { ok: false, error: 'Local fork Godot binary not found' });
    const sceneKey = url.searchParams.get('scene') || 'hero';
    const spawnArgs = p === '/launch-local-editor'
      ? ['--editor', '--rendering-driver', 'opengl3', '--path', PROJECT_DIR, DEMO_SCENES.workspace]
      : ['--rendering-driver', 'opengl3', '--path', PROJECT_DIR, DEMO_SCENES[sceneKey] || DEMO_SCENES.hero];
    if (url.searchParams.get('dry_run') !== '1') {
      const child = spawn(bin, spawnArgs, { detached: true, stdio: 'ignore', cwd: PROJECT_DIR });
      child.unref();
    }
    return sendJson(res, 200, { ok: true, bin, args: spawnArgs });
  }

  res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
  res.end('Not found');
});

server.listen(args.port, args.host, () => {
  console.log(`MOTION_STUDIO_WEB_SERVER_READY url=http://${args.host}:${args.port} vendor=${vendorDir || 'none'}`);
});
