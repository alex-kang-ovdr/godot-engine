import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { createStreamHost } from "./stream_host.mjs";

import { fileURLToPath } from "node:url";
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const DIST_DIR = process.env.WEB_VIEWER_DIST || path.join(root, "local", "nm-web", "dist");
const TUNING_FILE = process.env.WEB_VIEWER_TUNING_FILE || path.resolve(DIST_DIR, "..", "tuning_state.json");
const HOST = process.env.HOST || "127.0.0.1";
const PORT = Number(process.env.PORT || 18145);

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".wasm": "application/wasm",
  ".pck": "application/octet-stream",
  ".glb": "model/gltf-binary",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
};

const COMPRESSIBLE = new Set([".html", ".js", ".css", ".json", ".wasm", ".pck", ".glb", ".bin", ".svg"]);
const gzipCache = new Map();
const streamHost = createStreamHost({ port: PORT });
const PARAGON_IDS = new Set([
  "sparrow_rogue",
  "countess_shogun",
  "countess_default",
  "gideon_default",
  "sparrow_default",
  "ten_01",
  "ten_02",
  "ten_03",
  "ten_05",
  "ten_06",
  "ten_07",
  "ten_09",
  "ten_10",
  "ten_12",
  "ten_13",
  "ten_14",
  "ten_16",
  "toon_hayakawa",
  "toon_ellen",
  "toon_firefly",
]);
const TUNING_HEADERS = { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" };

function isRecord(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function isLocalTuningRequest(req) {
  return ["127.0.0.1:" + PORT, "localhost:" + PORT].includes(req.headers.host) &&
    (!req.headers.origin || req.headers.origin === "http://" + req.headers.host);
}

function sendTuningJson(res, status, value) {
  res.writeHead(status, TUNING_HEADERS);
  res.end(JSON.stringify(value));
}

function readTuningState() {
  if (!fs.existsSync(TUNING_FILE)) return { exists: false, state: {} };
  const state = JSON.parse(fs.readFileSync(TUNING_FILE, "utf8"));
  if (!isRecord(state)) throw new Error("Stored tuning state must be a JSON object");
  return { exists: true, state };
}

function saveTuningState(state) {
  fs.mkdirSync(path.dirname(TUNING_FILE), { recursive: true });
  const tmp = `${TUNING_FILE}.${process.pid}.${Date.now()}.tmp`;
  try {
    fs.writeFileSync(tmp, JSON.stringify(state, null, 2), { encoding: "utf8", flag: "wx" });
    fs.renameSync(tmp, TUNING_FILE);
  } catch (err) {
    try { fs.unlinkSync(tmp); } catch {}
    throw err;
  }
}

function readJsonBody(req, res, onValue) {
  const chunks = [];
  let total = 0;
  let aborted = false;
  req.on("data", (chunk) => {
    total += chunk.length;
    if (total > 65536) {
      aborted = true;
      sendTuningJson(res, 413, { ok: false, error: "Payload too large" });
      req.destroy();
      return;
    }
    chunks.push(chunk);
  });
  req.on("end", () => {
    if (aborted) return;
    try {
      onValue(JSON.parse(Buffer.concat(chunks).toString("utf8")));
    } catch (err) {
      if (!res.headersSent) sendTuningJson(res, 400, { ok: false, error: "Invalid JSON: " + err.message });
    }
  });
}

function getParagonProfiles(state) {
  if (state.paragon === undefined) return {};
  if (!isRecord(state.paragon)) throw new Error("Stored paragon profiles must be a JSON object");
  return state.paragon;
}

const ALLOWED_PARAGON_PROFILE_KEYS = new Set([
  "version",
  "active_char",
  "ez_params",
  "wind",
  "saved_at",
  "part_params",
  "selected_part",
  "background",
  "segments",
]);

function validateParagonProfile(value, character) {
  if (!isRecord(value) || value.version !== 2 || value.active_char !== character ||
      !isRecord(value.ez_params) || !isRecord(value.wind)) return false;
  if (!Object.keys(value).every((key) => ALLOWED_PARAGON_PROFILE_KEYS.has(key))) return false;
  if (value.part_params !== undefined && !isRecord(value.part_params)) return false;
  if (value.selected_part !== undefined && typeof value.selected_part !== "string") return false;
  if (value.background !== undefined && typeof value.background !== "string") return false;
  if (value.segments !== undefined && value.segments !== 2 && value.segments !== 4) return false;
  return true;
}

function resolveSafe(urlPath) {
  let clean;
  try { clean = decodeURIComponent(urlPath.split("?")[0]); } catch { return null; }
  if (clean.includes("\0")) return null;
  if (clean === "/") clean = "/index.html";
  if (clean === "/godot" || clean === "/godot/") clean = "/godot/index.html";
  const abs = path.resolve(DIST_DIR, "." + clean);
  if (!abs.startsWith(path.resolve(DIST_DIR) + path.sep)) return null;
  return abs;
}

const server = http.createServer((req, res) => {
  const urlPath = req.url || "/";
  if (urlPath.startsWith("/api/health")) {
    const body = JSON.stringify({ ok: true, dist: DIST_DIR, ts: new Date().toISOString() });
    res.writeHead(200, { "Content-Type": "application/json", "Cache-Control": "no-store" });
    res.end(body);
    return;
  }

  const tuningPath = urlPath.split("?")[0];
  if (tuningPath.startsWith("/api/stream/")) {
    const reqUrl = new URL(urlPath, `http://127.0.0.1:${PORT}`);
    if (tuningPath === "/api/stream/status" && (req.method === "GET" || req.method === "HEAD")) {
      sendTuningJson(res, 200, streamHost.getStatus());
      return;
    }
    if (tuningPath === "/api/stream/state" && (req.method === "GET" || req.method === "HEAD")) {
      streamHost.getState()
        .then((st) => sendTuningJson(res, 200, st))
        .catch((err) => sendTuningJson(res, 500, { ok: false, error: err.message }));
      return;
    }
    if (tuningPath === "/api/stream/video" && req.method === "GET") {
      streamHost.attachVideoClient(req, res, {
        width: reqUrl.searchParams.get("w") || undefined,
        height: reqUrl.searchParams.get("h") || undefined,
        quality: reqUrl.searchParams.get("q") || undefined,
      });
      return;
    }
    if (tuningPath === "/api/stream/cmd" && req.method === "POST") {
      const chunks = [];
      let total = 0;
      let aborted = false;
      req.on("data", (chunk) => {
        total += chunk.length;
        if (total > 16384) {
          aborted = true;
          sendTuningJson(res, 413, { ok: false, error: "Stream command payload too large" });
          req.destroy();
          return;
        }
        chunks.push(chunk);
      });
      req.on("end", () => {
        if (aborted) return;
        let parsed;
        try {
          parsed = JSON.parse(Buffer.concat(chunks).toString("utf8"));
        } catch (err) {
          sendTuningJson(res, 400, { ok: false, error: "Invalid JSON: " + err.message });
          return;
        }
        streamHost.handleCommand(parsed)
          .then((result) => sendTuningJson(res, 200, { ok: true, result }))
          .catch((err) => sendTuningJson(res, 400, { ok: false, error: err.message }));
      });
      return;
    }
    if (tuningPath === "/api/stream/stop" && req.method === "POST") {
      streamHost.stop()
        .then(() => sendTuningJson(res, 200, { ok: true }))
        .catch((err) => sendTuningJson(res, 500, { ok: false, error: err.message }));
      return;
    }
    sendTuningJson(res, 405, { ok: false, error: "Method not allowed" });
    return;
  }

  const paragonMatch = /^\/api\/tuning\/paragon\/([a-z0-9_-]+)$/.exec(tuningPath);
  if (paragonMatch || tuningPath === "/api/tuning") {
    if (!isLocalTuningRequest(req)) {
      res.writeHead(403).end();
      return;
    }

    if (paragonMatch) {
      const character = paragonMatch[1];
      if (!PARAGON_IDS.has(character)) {
        sendTuningJson(res, 404, { ok: false, error: "Unknown character" });
        return;
      }
      if (req.method === "GET") {
        try {
          const { state } = readTuningState();
          const profile = getParagonProfiles(state)[character] ?? null;
          if (profile !== null && !validateParagonProfile(profile, character)) {
            throw new Error("Stored paragon profile is invalid");
          }
          sendTuningJson(res, 200, { ok: true, exists: profile !== null, state: profile });
        } catch (err) {
          sendTuningJson(res, 500, { ok: false, error: err.message });
        }
        return;
      }
      if (req.method === "POST") {
        readJsonBody(req, res, (parsed) => {
          if (!validateParagonProfile(parsed, character)) {
            sendTuningJson(res, 400, { ok: false, error: "Invalid paragon profile" });
            return;
          }
          try {
            const { state: current } = readTuningState();
            const profiles = getParagonProfiles(current);
            const saved_at = new Date().toISOString();
            const profile = {
              version: 2,
              active_char: character,
              ez_params: parsed.ez_params,
              wind: parsed.wind,
              saved_at,
            };
            if (parsed.part_params !== undefined) profile.part_params = parsed.part_params;
            if (parsed.selected_part !== undefined) profile.selected_part = parsed.selected_part;
            if (parsed.background !== undefined) profile.background = parsed.background;
            if (parsed.segments !== undefined) profile.segments = parsed.segments;
            const state = { ...current, paragon: { ...profiles, [character]: profile } };
            saveTuningState(state);
            sendTuningJson(res, 200, { ok: true, saved_at, state: profile });
          } catch (err) {
            sendTuningJson(res, 500, { ok: false, error: err.message });
          }
        });
        return;
      }
      sendTuningJson(res, 405, { ok: false, error: "Method not allowed" });
      return;
    }

    if (req.method === "GET") {
      try {
        const { exists, state } = readTuningState();
        sendTuningJson(res, 200, { ok: true, exists, state: exists ? state : null });
      } catch (err) {
        sendTuningJson(res, 500, { ok: false, error: err.message });
      }
      return;
    }
    if (req.method === "POST") {
      readJsonBody(req, res, (parsed) => {
        if (!isRecord(parsed)) {
          sendTuningJson(res, 400, { ok: false, error: "JSON object required" });
          return;
        }
        try {
          const { state: current } = readTuningState();
          const { paragon: ignoredParagon, ...topLevel } = parsed;
          const state = { ...topLevel, saved_at: new Date().toISOString() };
          if (Object.hasOwn(current, "paragon")) state.paragon = current.paragon;
          saveTuningState(state);
          sendTuningJson(res, 200, { ok: true, saved_at: state.saved_at, state });
        } catch (err) {
          sendTuningJson(res, 500, { ok: false, error: err.message });
        }
      });
      return;
    }
    if (req.method === "DELETE") {
      try {
        if (fs.existsSync(TUNING_FILE)) fs.unlinkSync(TUNING_FILE);
        sendTuningJson(res, 200, { ok: true, cleared: true });
      } catch (err) {
        sendTuningJson(res, 500, { ok: false, error: err.message });
      }
      return;
    }
    sendTuningJson(res, 405, { ok: false, error: "Method not allowed" });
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
  const noStore = [".html", ".js", ".css", ".pck"].includes(ext) || urlPath.includes("manifest.json");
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
