#!/usr/bin/env node
'use strict';
/**
 * Self-contained Godot 4.7.2 Web Editor + Evidence Gallery server for standalone
 * PlayForge Motion Studio (with Hero 85-bone Demo, 9-step Authoring Replay &
 * integrated standalone Animation Runtime — zero tooltime coupling to animation_studio).
 */

const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { spawn } = require('node:child_process');

const WEB_DIR = __dirname;
const PROJECT_DIR = path.resolve(WEB_DIR, '..');
const WORKTREES_ROOT = path.resolve(PROJECT_DIR, '..', '..', '..');
const MAIN_REPO_ROOT = path.resolve(WORKTREES_ROOT, '..', 'GoDotProjects');

const DEMO_SCENES = {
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
    path.join(WORKTREES_ROOT, 'Forge-Refactoring-engine', 'bin', 'godot.windows.editor.x86_64.exe'),
    path.join(WORKTREES_ROOT, 'Forge-Refactoring-engine', 'bin', 'godot.windows.editor.x86_64.console.exe'),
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
  '.fbx': 'application/octet-stream',
  '.gd': 'text/plain; charset=utf-8',
  '.tscn': 'text/plain; charset=utf-8',
  '.cfg': 'text/plain; charset=utf-8',
  '.godot': 'text/plain; charset=utf-8',
};

// Mount only the lean project files needed for fast Web Editor WASM boot
const SKIP_DIRS = new Set(['.godot', 'web_editor', 'bin', '__pycache__', 'tests', 'docs', 'recorded', 'recorded_v03', 'generated', 'fixtures', 'havok_compare']);
const SKIP_FILES = new Set(['.gitignore', '.gdignore', 'MANIFEST.json', 'SHA256SUMS.txt', 'Web_v4_Review_Session.json']);
const SKIP_EXTS = new Set(['.py', '.md', '.dll', '.lib', '.exp', '.obj', '.uid', '.import', '.cmd']);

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
      const st = fs.statSync(path.join(rootDir, rel));
      list.push({ path: rel, size: st.size });
    }
  }
  return list;
}

function setSecurityHeaders(res) {
  res.setHeader('Cross-Origin-Opener-Policy', 'same-origin');
  res.setHeader('Cross-Origin-Embedder-Policy', 'require-corp');
  res.setHeader('Cross-Origin-Resource-Policy', 'same-origin');
}

function sendJson(res, status, obj) {
  setSecurityHeaders(res);
  const body = Buffer.from(JSON.stringify(obj, null, 2), 'utf-8');
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': body.length, 'Cache-Control': 'no-store' });
  res.end(body);
}

function sendFile(res, absPath) {
  if (!fs.existsSync(absPath) || !fs.statSync(absPath).isFile()) {
    setSecurityHeaders(res);
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not found');
    return;
  }
  const ext = path.extname(absPath).toLowerCase();
  const st = fs.statSync(absPath);
  setSecurityHeaders(res);
  res.writeHead(200, {
    'Content-Type': MIME[ext] || 'application/octet-stream',
    'Content-Length': st.size,
    'Cache-Control': ext === '.wasm' || ext === '.glb' || ext === '.res' ? 'public, max-age=3600' : 'no-cache',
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

const server = http.createServer((req, res) => {
  const url = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);
  const p = decodeURIComponent(url.pathname);
  setSecurityHeaders(res);

  if (p === '/' || p === '/index.html') {
    return sendFile(res, path.join(WEB_DIR, 'index.html'));
  }
  if (p === '/editor-frame.html') {
    return sendFile(res, path.join(WEB_DIR, 'editor_frame.html'));
  }
  if (p === '/gallery' || p === '/gallery.html') {
    return sendFile(res, path.join(WEB_DIR, 'gallery.html'));
  }
  if (p === '/compare' || p === '/compare.html') {
    return sendFile(res, path.join(WEB_DIR, 'compare.html'));
  }
  if (p === '/api/havok-47-report') {
    const repPath = path.join(PROJECT_DIR, 'docs', 'havok_47_comparison_report.json');
    return sendFile(res, repPath);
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
    return sendJson(res, 200, {
      ok: true,
      project: 'PlayForge Motion Studio',
      vendorAvailable: Boolean(vendorDir),
      localForkEditor: Boolean(resolveLocalForkEditor()),
      heroSkinExists: fs.existsSync(path.join(PROJECT_DIR, 'samples', 'hero', 'hero_skin.glb')),
      heroMotionExists: fs.existsSync(path.join(PROJECT_DIR, 'samples', 'hero', 'hero_motion.res')),
    });
  }
  if (p === '/api/project-manifest') {
    const files = collectProjectFiles(PROJECT_DIR);
    const totalBytes = files.reduce((acc, f) => acc + f.size, 0);
    return sendJson(res, 200, { ok: true, files, totalBytes });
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
    return target ? sendFile(res, target) : sendJson(res, 403, { ok: false });
  }
  if (p.startsWith('/project/')) {
    const target = safeJoin(PROJECT_DIR, p.slice('/project/'.length));
    return target ? sendFile(res, target) : sendJson(res, 403, { ok: false });
  }
  if (p.startsWith('/docs/')) {
    const target = safeJoin(path.join(PROJECT_DIR, 'docs'), p.slice('/docs/'.length));
    return target ? sendFile(res, target) : sendJson(res, 403, { ok: false });
  }
  if (p === '/launch-local-editor' || p === '/launch-local-demo') {
    if (!isLoopbackDirectRequest(req)) {
      return sendJson(res, 403, { ok: false, error: 'Loopback only' });
    }
    const bin = resolveLocalForkEditor();
    if (!bin) return sendJson(res, 404, { ok: false, error: 'Local fork Godot binary not found' });
    const sceneKey = url.searchParams.get('scene') || 'hero';
    const spawnArgs = p === '/launch-local-editor'
      ? ['--editor', '--path', PROJECT_DIR]
      : ['--path', PROJECT_DIR, DEMO_SCENES[sceneKey] || DEMO_SCENES.hero];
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
