import http from 'node:http';
import { stat, createReadStream } from 'node:fs';
import { promisify } from 'node:util';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const statFile = promisify(stat);
const HERE = path.dirname(fileURLToPath(import.meta.url));
const BUILD_ROOT = path.resolve(HERE, '../../../local/kawaii-web');
const FILES = new Map([
  ['index.html', 'text/html; charset=utf-8'], ['app.js', 'text/javascript; charset=utf-8'],
  ['style.css', 'text/css; charset=utf-8'], ['favicon.svg', 'image/svg+xml'],
  ['kawaii.js', 'text/javascript; charset=utf-8'], ['kawaii.wasm', 'application/wasm'],
  ['kawaii.pck', 'application/octet-stream'], ['kawaii.audio.worklet.js', 'text/javascript; charset=utf-8'],
  ['kawaii.audio.position.worklet.js', 'text/javascript; charset=utf-8'], ['engine.png', 'image/png'],
  ['LICENSE.txt', 'text/plain; charset=utf-8'],
]);

function reply(res, status, message, method = 'GET') {
  const body = Buffer.from(message);
  res.writeHead(status, { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-cache', 'Content-Length': body.length });
  if (method === 'HEAD') res.end(); else res.end(body);
}

export function createServer() {
  return http.createServer(async (req, res) => {
    const method = req.method || 'GET';
    if (method !== 'GET' && method !== 'HEAD') {
      res.setHeader('Allow', 'GET, HEAD');
      return reply(res, 405, 'Method Not Allowed\n', method);
    }
    let name;
    try {
      const pathname = new URL(req.url || '/', 'http://127.0.0.1').pathname;
      name = decodeURIComponent(pathname.slice(1));
      if (pathname === '/') name = 'index.html';
    } catch {
      return reply(res, 400, 'Bad Request\n', method);
    }
    const type = FILES.get(name);
    if (!type || name.includes('/') || name.includes('\\')) return reply(res, 404, 'Not Found\n', method);

    const liveFiles = new Set(['index.html', 'app.js', 'style.css', 'favicon.svg', 'LICENSE.txt']);
    let file = path.join(liveFiles.has(name) ? HERE : BUILD_ROOT, name);
    let compressed = false;
    try {
      if (/\bgzip\b/.test(req.headers['accept-encoding'] || '')) {
        try {
          await statFile(`${file}.gz`);
          file += '.gz';
          compressed = true;
        } catch (error) {
          if (error?.code !== 'ENOENT') throw error;
        }
      }
      const info = await statFile(file);
      if (!info.isFile()) return reply(res, 404, 'Not Found\n', method);
      res.writeHead(200, {
        'Content-Type': type,
        'Content-Length': info.size,
        'Cache-Control': 'no-cache',
        ...(compressed ? { 'Content-Encoding': 'gzip', Vary: 'Accept-Encoding' } : {}),
      });
      if (method === 'HEAD') return res.end();
      const stream = createReadStream(file);
      res.once('close', () => stream.destroy());
      stream.on('error', () => {
        if (res.headersSent) res.destroy();
        else reply(res, 500, 'Internal Server Error\n', method);
      });
      stream.pipe(res);
    } catch {
      if (!res.headersSent) reply(res, 500, 'Internal Server Error\n', method);
      else res.destroy();
    }
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  const port = Number(process.env.PORT || 18486);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    process.stderr.write('PORT must be an integer from 1 to 65535\n');
    process.exitCode = 1;
  } else {
    const server = createServer();
    server.on('error', (error) => {
      process.stderr.write(`Unable to start server: ${error.message}\n`);
      process.exitCode = 1;
    });
    server.listen(port, '127.0.0.1', () => process.stdout.write(`Kawaii demo: http://127.0.0.1:${port}/\n`));
  }
}
