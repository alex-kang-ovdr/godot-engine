import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const VIEWER_DIR = path.dirname(__filename);
const CAPTURES_DIR = path.resolve(VIEWER_DIR, '..', '..', '..', '..', 'captures');

const args = process.argv.slice(2);
let port = 18510;
let host = '127.0.0.1';
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--port' && i + 1 < args.length) {
    port = Number(args[++i]) || port;
  } else if (args[i] === '--host' && i + 1 < args.length) {
    host = args[++i];
  }
}

const MIME_STATIC = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
};

const MIME_CAPTURES = {
  '.png': 'image/png',
  '.json': 'application/json; charset=utf-8',
};

function sendJson(res, status, obj) {
  const body = JSON.stringify(obj);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-cache',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

function isInside(baseDir, targetPath) {
  const rel = path.relative(baseDir, targetPath);
  return rel === '' || (!rel.startsWith('..') && !path.isAbsolute(rel));
}

function serveFile(res, filePath, mime, isHead) {
  fs.stat(filePath, (err, stat) => {
    if (err || !stat.isFile()) {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Not found');
      return;
    }
    res.writeHead(200, {
      'Content-Type': mime,
      'Content-Length': stat.size,
      'Cache-Control': 'no-cache',
      'X-Content-Type-Options': 'nosniff',
    });
    if (isHead) {
      res.end();
      return;
    }
    const stream = fs.createReadStream(filePath);
    stream.on('error', () => {
      if (!res.headersSent) {
        res.writeHead(500, { 'Content-Type': 'text/plain; charset=utf-8' });
      }
      res.end();
    });
    stream.pipe(res);
  });
}

const server = http.createServer((req, res) => {
  const method = req.method || 'GET';
  if (method !== 'GET' && method !== 'HEAD') {
    res.writeHead(405, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Method Not Allowed');
    return;
  }

  let pathname = '/';
  try {
    const u = new URL(req.url || '/', `http://${req.headers.host || '127.0.0.1'}`);
    pathname = decodeURIComponent(u.pathname);
  } catch {
    res.writeHead(400, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Bad Request');
    return;
  }

  if (pathname.includes('\0') || pathname.includes('\\')) {
    res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Forbidden');
    return;
  }

  if (pathname === '/api/health') {
    sendJson(res, 200, { ok: true, capturesDirExists: fs.existsSync(CAPTURES_DIR) });
    return;
  }

  if (pathname.startsWith('/captures/')) {
    const rawRel = pathname.slice('/captures/'.length);
    if (!rawRel || rawRel.split('/').includes('..')) {
      res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Forbidden');
      return;
    }
    const resolved = path.resolve(CAPTURES_DIR, rawRel);
    if (!isInside(CAPTURES_DIR, resolved)) {
      res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Forbidden');
      return;
    }
    const ext = path.extname(resolved).toLowerCase();
    const mime = MIME_CAPTURES[ext];
    if (!mime) {
      res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Forbidden file type');
      return;
    }
    serveFile(res, resolved, mime, method === 'HEAD');
    return;
  }

  const staticRel = pathname === '/' ? 'index.html' : pathname.replace(/^\/+/, '');
  if (staticRel.split('/').includes('..')) {
    res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Forbidden');
    return;
  }
  const resolved = path.resolve(VIEWER_DIR, staticRel);
  if (!isInside(VIEWER_DIR, resolved)) {
    res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Forbidden');
    return;
  }
  const ext = path.extname(resolved).toLowerCase();
  const mime = MIME_STATIC[ext];
  if (!mime) {
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not found');
    return;
  }
  serveFile(res, resolved, mime, method === 'HEAD');
});

server.listen(port, host, () => {
  console.log(`COMPARE_VIEWER_READY http://${host}:${port}/ (captures: ${CAPTURES_DIR})`);
});
