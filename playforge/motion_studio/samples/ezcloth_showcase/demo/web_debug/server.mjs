import http from "node:http";
import { fileURLToPath } from "node:url";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../../..");
const DIST_DIR = path.resolve(process.env.EZCLOTH_WEB_OUT || path.join(root, "local", "ezcloth-web"), "dist");
const TUNING_FILE = process.env.WEB_VIEWER_TUNING_FILE || path.resolve(DIST_DIR, "..", "tuning_state.json");
const HOST = process.env.HOST || "127.0.0.1";
const PORT = Number(process.env.PORT || 18478);

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".bin": "application/octet-stream",
  ".wasm": "application/wasm",
  ".pck": "application/octet-stream",
  ".glb": "model/gltf-binary",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
};

const COMPRESSIBLE = new Set([".html", ".js", ".css", ".json", ".wasm", ".pck", ".glb", ".svg"]);
const gzipCache = new Map();

function resolveSafe(urlPath) {
  let clean;
  try { clean = decodeURIComponent(urlPath.split("?")[0]); } catch { return null; }
  if (clean.includes("\0")) return null;
  if (clean === "/") clean = "/index.html";
  if (clean === "/godot" || clean === "/godot/") clean = "/godot/index.html";
  const abs = path.resolve(DIST_DIR, "." + clean);
  if (!abs.startsWith(DIST_DIR + path.sep)) return null;
  return abs;
}

const server = http.createServer((req, res) => {
  const urlPath = req.url || "/";
  if (urlPath.startsWith("/api/health")) {
    const body = JSON.stringify({ ok: true, ts: new Date().toISOString() });
    res.writeHead(200, { "Content-Type": "application/json", "Cache-Control": "no-store" });
    res.end(body);
    return;
  }

  if (urlPath.split("?")[0] === "/api/tuning") {
    if (process.env.EZCLOTH_STATIC_ONLY === "1" ||
        !["127.0.0.1:" + PORT, "localhost:" + PORT].includes(req.headers.host) ||
        (req.headers.origin && req.headers.origin !== "http://" + req.headers.host)) {
      res.writeHead(403).end(); return;
    }
    const jsonHdr = { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" };
    if (req.method === "GET") {
      try {
        if (!fs.existsSync(TUNING_FILE)) {
          res.writeHead(200, jsonHdr);
          res.end(JSON.stringify({ ok: true, exists: false, state: null }));
          return;
        }
        const state = JSON.parse(fs.readFileSync(TUNING_FILE, "utf8"));
        res.writeHead(200, jsonHdr);
        res.end(JSON.stringify({ ok: true, exists: true, state }));
      } catch (err) {
        res.writeHead(500, jsonHdr);
        res.end(JSON.stringify({ ok: false, error: err.message }));
      }
      return;
    }
    if (req.method === "POST") {
      const chunks = [];
      let total = 0;
      let aborted = false;
      req.on("data", (chunk) => {
        total += chunk.length;
        if (total > 65536) {
          aborted = true;
          res.writeHead(413, jsonHdr);
          res.end(JSON.stringify({ ok: false, error: "Payload too large" }));
          req.destroy();
          return;
        }
        chunks.push(chunk);
      });
      req.on("end", () => {
        if (aborted) return;
        try {
          const parsed = JSON.parse(Buffer.concat(chunks).toString("utf8"));
          if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
            res.writeHead(400, jsonHdr);
            res.end(JSON.stringify({ ok: false, error: "JSON object required" }));
            return;
          }
          const saved_at = new Date().toISOString();
          const state = { ...parsed, saved_at };
          fs.mkdirSync(path.dirname(TUNING_FILE), { recursive: true });
          const tmp = TUNING_FILE + ".tmp";
          fs.writeFileSync(tmp, JSON.stringify(state, null, 2), "utf8");
          fs.renameSync(tmp, TUNING_FILE);
          res.writeHead(200, jsonHdr);
          res.end(JSON.stringify({ ok: true, saved_at, state }));
        } catch (err) {
          res.writeHead(400, jsonHdr);
          res.end(JSON.stringify({ ok: false, error: "Invalid JSON: " + err.message }));
        }
      });
      return;
    }
    if (req.method === "DELETE") {
      try {
        if (fs.existsSync(TUNING_FILE)) fs.unlinkSync(TUNING_FILE);
        res.writeHead(200, jsonHdr);
        res.end(JSON.stringify({ ok: true, cleared: true }));
      } catch (err) {
        res.writeHead(500, jsonHdr);
        res.end(JSON.stringify({ ok: false, error: err.message }));
      }
      return;
    }
    res.writeHead(405, jsonHdr);
    res.end(JSON.stringify({ ok: false, error: "Method not allowed" }));
    return;
  }

  const filePath = resolveSafe(urlPath);
  if (!filePath || !fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
    res.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
    res.end("Not found");
    return;
  }

  const stat = fs.statSync(filePath);
  const ext = path.extname(filePath).toLowerCase();
  const mime = MIME[ext] || "application/octet-stream";
  const acceptGzip = String(req.headers["accept-encoding"] || "").includes("gzip");
  const noStore = [".bin",".html", ".js", ".css", ".pck"].includes(ext) || urlPath.endsWith("motions_manifest.json");
  const cacheControl = noStore ? "no-store, no-cache, must-revalidate" : "public, max-age=3600";
  const baseHeaders = noStore ? { "Cache-Control": cacheControl, "Pragma": "no-cache" } : { "Cache-Control": cacheControl };

  if (acceptGzip && COMPRESSIBLE.has(ext) && stat.size > 1024) {
    const cacheKey = `${filePath}:${stat.mtimeMs}:${stat.size}`;
    let gz = gzipCache.get(cacheKey);
    if (!gz) {
      gz = zlib.gzipSync(fs.readFileSync(filePath), { level: ext === ".wasm" || ext === ".glb" ? 5 : 6 });
      if (gzipCache.size > 96) gzipCache.clear();
      gzipCache.set(cacheKey, gz);
    }
    res.writeHead(200, {
      "Content-Type": mime,
      "Content-Encoding": "gzip",
      "Content-Length": gz.length,
      "Vary": "Accept-Encoding",
      ...baseHeaders,
    });
    res.end(gz);
    return;
  }

  res.writeHead(200, {
    "Content-Type": mime,
    "Content-Length": stat.size,
    ...baseHeaders,
  });
  fs.createReadStream(filePath).pipe(res);
});

server.listen(PORT, HOST, () => {
  console.log(`WEB_VIEWER_SERVER http://${HOST}:${PORT}/ dist=${DIST_DIR}`);
});
