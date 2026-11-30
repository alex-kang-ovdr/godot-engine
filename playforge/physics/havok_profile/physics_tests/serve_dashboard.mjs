#!/usr/bin/env node
// Lightweight read-only HTTP server for PhysicsTests 4-Engine Benchmark Dashboard & Reports.
// Usage: node HavokProfile/physics_tests/serve_dashboard.mjs [port]
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(__dirname, '..', '..');
const docsDir = path.join(repoRoot, 'docs', 'havok');
const resultsDir = path.join(__dirname, 'results');
const port = Number(process.argv[2] || process.env.PORT || 18195);
const host = '127.0.0.1';

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.md':   'text/plain; charset=utf-8',
  '.csv':  'text/csv; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png':  'image/png',
  '.svg':  'image/svg+xml',
  '.css':  'text/css; charset=utf-8',
  '.js':   'application/javascript; charset=utf-8',
};

function resolveSafe(baseDir, relPath) {
  const full = path.resolve(baseDir, relPath);
  if (!full.startsWith(baseDir + path.sep) && full !== baseDir) return null;
  return full;
}

const server = http.createServer((req, res) => {
  if (req.method !== 'GET' && req.method !== 'HEAD') {
    res.writeHead(405, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Method Not Allowed');
    return;
  }

  let urlPath = '/';
  try {
    urlPath = decodeURIComponent(new URL(req.url, `http://${host}:${port}`).pathname);
  } catch {
    res.writeHead(400);
    res.end('Bad Request');
    return;
  }

  let filePath = null;
  if (urlPath === '/' || urlPath === '/index.html') {
    filePath = path.join(docsDir, 'physicstests_4engine_dashboard.html');
  } else if (urlPath.startsWith('/results/')) {
    filePath = resolveSafe(resultsDir, urlPath.slice('/results/'.length));
  } else {
    filePath = resolveSafe(docsDir, urlPath.replace(/^\/+/, ''));
  }

  if (!filePath || !fs.existsSync(filePath) || !fs.statSync(filePath).isFile()) {
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not Found');
    return;
  }

  const ext = path.extname(filePath).toLowerCase();
  res.writeHead(200, {
    'Content-Type': MIME[ext] || 'application/octet-stream',
    'Cache-Control': 'no-cache',
  });
  if (req.method === 'HEAD') {
    res.end();
    return;
  }
  fs.createReadStream(filePath).pipe(res);
});

server.listen(port, host, () => {
  console.log(`PhysicsTests Dashboard server listening at http://${host}:${port}/`);
});
