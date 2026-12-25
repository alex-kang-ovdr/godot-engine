import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const DEFAULT_CHROME_CANDIDATES = [
  "C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe",
  "C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe",
  "C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe",
];

function findChrome(override) {
  if (override && fs.existsSync(override)) return override;
  for (const p of DEFAULT_CHROME_CANDIDATES) {
    if (fs.existsSync(p)) return p;
  }
  return null;
}

function clamp(v, lo, hi, fallback) {
  const n = Number(v);
  if (!Number.isFinite(n)) return fallback;
  return Math.max(lo, Math.min(hi, n));
}

export function createStreamHost({ port, chromePath } = {}) {
  const executable = findChrome(chromePath);
  const hostPort = Number(port || 18481);

  let proc = null;
  let ws = null;
  let userDataDir = null;
  let startPromise = null;
  let nextId = 1;
  const pending = new Map();

  let width = 960;
  let height = 540;
  let quality = 72;
  let ready = false;
  let renderer = "";
  let screencastActive = false;
  let lastFrameBuf = null;
  let lastFrameAt = 0;
  let frameTimestamps = [];
  let stateCache = null;
  let stateCacheAt = 0;

  let idlePauseTimer = null;
  let idleKillTimer = null;
  let resizeTimer = null;
  let destroyed = false;

  const clients = new Set();

  function clearIdleTimers() {
    if (idlePauseTimer) { clearTimeout(idlePauseTimer); idlePauseTimer = null; }
    if (idleKillTimer) { clearTimeout(idleKillTimer); idleKillTimer = null; }
  }

  function scheduleIdleShutdown() {
    clearIdleTimers();
    if (!proc || clients.size > 0) return;
    idlePauseTimer = setTimeout(() => {
      idlePauseTimer = null;
      if (clients.size === 0 && screencastActive && ws && ws.readyState === WebSocket.OPEN) {
        sendCdp("Page.stopScreencast").catch(() => {});
        screencastActive = false;
      }
    }, 10000);
    idleKillTimer = setTimeout(() => {
      idleKillTimer = null;
      if (clients.size === 0) {
        stop().catch(() => {});
      }
    }, 120000);
  }

  function rejectAllPending(err) {
    for (const [id, entry] of pending) {
      clearTimeout(entry.timer);
      entry.reject(err);
    }
    pending.clear();
  }

  function cleanupTempDir(dir) {
    if (!dir) return;
    try { fs.rmSync(dir, { recursive: true, force: true }); } catch {}
  }

  async function stop() {
    clearIdleTimers();
    if (resizeTimer) { clearTimeout(resizeTimer); resizeTimer = null; }
    screencastActive = false;
    ready = false;
    stateCache = null;
    stateCacheAt = 0;
    const oldWs = ws;
    const oldProc = proc;
    const oldDir = userDataDir;
    ws = null;
    proc = null;
    userDataDir = null;
    rejectAllPending(new Error("Stream host stopped"));
    if (oldWs) {
      try { oldWs.close(); } catch {}
    }
    if (oldProc && !oldProc.killed) {
      try { oldProc.kill(); } catch {}
      await new Promise((r) => setTimeout(r, 200));
    }
    cleanupTempDir(oldDir);
  }

  function sendCdp(method, params = {}, timeoutMs = 15000) {
    if (!ws || ws.readyState !== WebSocket.OPEN) {
      return Promise.reject(new Error("CDP WebSocket is not open"));
    }
    const id = nextId++;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        pending.delete(id);
        reject(new Error(`CDP timeout: ${method}`));
      }, timeoutMs);
      pending.set(id, { resolve, reject, timer });
      try {
        ws.send(JSON.stringify({ id, method, params }));
      } catch (err) {
        clearTimeout(timer);
        pending.delete(id);
        reject(err);
      }
    });
  }

  function broadcastFrame(buf) {
    lastFrameBuf = buf;
    const now = Date.now();
    lastFrameAt = now;
    frameTimestamps.push(now);
    const cutoff = now - 2000;
    while (frameTimestamps.length > 0 && frameTimestamps[0] < cutoff) {
      frameTimestamps.shift();
    }
    if (clients.size === 0) return;
    const hdr = Buffer.from(
      `--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${buf.length}\r\n\r\n`
    );
    const tail = Buffer.from("\r\n");
    for (const res of clients) {
      if (res.writableEnded || res.destroyed) {
        clients.delete(res);
        continue;
      }
      if (res.writableNeedDrain) {
        // Drop frames on slow links instead of accumulating buffer lag.
        continue;
      }
      try {
        res.write(hdr);
        res.write(buf);
        res.write(tail);
      } catch {
        clients.delete(res);
      }
    }
  }

  function onWsMessage(raw) {
    let msg;
    try {
      msg = JSON.parse(typeof raw === "string" ? raw : raw.toString("utf8"));
    } catch {
      return;
    }
    if (msg.id && pending.has(msg.id)) {
      const entry = pending.get(msg.id);
      pending.delete(msg.id);
      clearTimeout(entry.timer);
      if (msg.error) {
        entry.reject(new Error(msg.error.message || JSON.stringify(msg.error)));
      } else {
        entry.resolve(msg.result);
      }
      return;
    }
    if (msg.method === "Page.screencastFrame" && msg.params) {
      const sid = msg.params.sessionId;
      if (ws && ws.readyState === WebSocket.OPEN) {
        try {
          ws.send(JSON.stringify({
            id: nextId++,
            method: "Page.screencastFrameAck",
            params: { sessionId: sid },
          }));
        } catch {}
      }
      if (msg.params.data) {
        broadcastFrame(Buffer.from(msg.params.data, "base64"));
      }
    }
  }

  async function restartScreencast() {
    if (!ws || ws.readyState !== WebSocket.OPEN) return;
    try {
      if (screencastActive) {
        await sendCdp("Page.stopScreencast").catch(() => {});
        screencastActive = false;
      }
      await sendCdp("Page.startScreencast", {
        format: "jpeg",
        quality,
        maxWidth: width,
        maxHeight: height,
        everyNthFrame: 1,
      });
      screencastActive = true;
    } catch (err) {
      console.error("STREAM_HOST startScreencast error:", err.message);
    }
  }

  async function applyViewport(nextW, nextH, nextQ) {
    const targetW = Math.round(clamp(nextW, 360, 1280, width));
    const targetH = Math.round(clamp(nextH, 240, 960, height));
    const targetQ = nextQ === undefined ? quality : Math.round(clamp(nextQ, 45, 90, quality));
    const sizeChanged = Math.abs(targetW - width) >= 32 || Math.abs(targetH - height) >= 32;
    const qChanged = Math.abs(targetQ - quality) >= 5;
    if (!sizeChanged && !qChanged) return false;
    width = targetW;
    height = targetH;
    quality = targetQ;
    if (!ws || ws.readyState !== WebSocket.OPEN) return true;
    await sendCdp("Emulation.setDeviceMetricsOverride", {
      width,
      height,
      deviceScaleFactor: 1,
      mobile: false,
    }).catch(() => {});
    if (clients.size > 0 || screencastActive) {
      await restartScreencast();
    }
    return true;
  }

  async function doStart() {
    if (!executable) {
      throw new Error("No Chromium/Chrome/Edge executable found for PC stream host");
    }
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ms-pc-stream-"));
    userDataDir = dir;
    const args = [
      "--headless=new",
      "--remote-debugging-port=0",
      "--use-gl=angle",
      "--use-angle=d3d11",
      "--ignore-gpu-blocklist",
      "--disable-background-timer-throttling",
      "--disable-renderer-backgrounding",
      "--disable-backgrounding-occluded-windows",
      "--disable-gpu-sandbox",
      "--no-first-run",
      "--no-default-browser-check",
      "--mute-audio",
      `--window-size=${width},${height}`,
      `--user-data-dir=${dir}`,
      "about:blank",
    ];
    const child = spawn(executable, args, { stdio: ["ignore", "ignore", "pipe"] });
    proc = child;

    const debugPort = await new Promise((resolve, reject) => {
      let buf = "";
      const timer = setTimeout(() => reject(new Error("Chrome DevTools startup timeout")), 15000);
      child.stderr.on("data", (chunk) => {
        buf += chunk.toString("utf8");
        const m = buf.match(/DevTools listening on ws:\/\/127\.0\.0\.1:(\d+)\//);
        if (m) {
          clearTimeout(timer);
          resolve(Number(m[1]));
        }
      });
      child.once("exit", (code) => {
        clearTimeout(timer);
        if (proc === child) {
          proc = null;
          ws = null;
          ready = false;
          screencastActive = false;
          cleanupTempDir(userDataDir);
          userDataDir = null;
        }
        reject(new Error(`Chrome exited early with code ${code}`));
      });
    });

    child.on("exit", () => {
      if (proc === child) {
        proc = null;
        ws = null;
        ready = false;
        screencastActive = false;
        rejectAllPending(new Error("Chrome exited"));
        cleanupTempDir(userDataDir);
        userDataDir = null;
      }
    });

    const listRes = await fetch(`http://127.0.0.1:${debugPort}/json/list`);
    const targets = await listRes.json();
    const page = targets.find((t) => t.type === "page") || targets[0];
    if (!page || !page.webSocketDebuggerUrl) {
      throw new Error("No debuggable Chrome page target found");
    }

    const sock = new WebSocket(page.webSocketDebuggerUrl);
    ws = sock;
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("CDP WebSocket connect timeout")), 10000);
      sock.addEventListener("open", () => { clearTimeout(timer); resolve(); }, { once: true });
      sock.addEventListener("error", (ev) => { clearTimeout(timer); reject(new Error(ev.message || "CDP WebSocket error")); }, { once: true });
    });
    sock.addEventListener("message", (ev) => onWsMessage(ev.data));
    sock.addEventListener("close", () => {
      if (ws === sock) {
        ws = null;
        ready = false;
        screencastActive = false;
        rejectAllPending(new Error("CDP WebSocket closed"));
      }
    });

    await sendCdp("Page.enable");
    await sendCdp("Runtime.enable");
    try {
      const glRes = await sendCdp("Runtime.evaluate", {
        expression: `(() => {
          const c = document.createElement("canvas");
          const gl = c.getContext("webgl2");
          if (!gl) return "NO_WEBGL2";
          const ext = gl.getExtension("WEBGL_debug_renderer_info");
          return ext ? String(gl.getParameter(ext.UNMASKED_RENDERER_WEBGL)) : String(gl.getParameter(gl.RENDERER));
        })()`,
        returnByValue: true,
      });
      renderer = String(glRes?.result?.value || "");
    } catch {
      renderer = "unknown";
    }

    await sendCdp("Emulation.setDeviceMetricsOverride", {
      width,
      height,
      deviceScaleFactor: 1,
      mobile: false,
    });
    await sendCdp("Page.navigate", { url: `http://127.0.0.1:${hostPort}/?pc_host=1` });

    const waitStart = Date.now();
    while (Date.now() - waitStart < 15000) {
      const chk = await sendCdp("Runtime.evaluate", {
        expression: "typeof window.__webViewerDebug === 'object' && window.__webViewerDebug !== null",
        returnByValue: true,
      }).catch(() => null);
      if (chk?.result?.value === true) {
        ready = true;
        break;
      }
      await new Promise((r) => setTimeout(r, 200));
    }

    await restartScreencast();
    console.log(`STREAM_HOST ready port=${hostPort} size=${width}x${height} renderer=${renderer}`);
  }

  async function ensureStarted() {
    if (destroyed) throw new Error("Stream host destroyed");
    clearIdleTimers();
    if (proc && ws && ws.readyState === WebSocket.OPEN) {
      if (!screencastActive) await restartScreencast();
      return;
    }
    if (!startPromise) {
      startPromise = doStart().finally(() => { startPromise = null; });
    }
    await startPromise;
  }

  async function evalHost(expression, timeoutMs = 6000) {
    await ensureStarted();
    const res = await sendCdp("Runtime.evaluate", {
      expression,
      returnByValue: true,
      awaitPromise: false,
    }, timeoutMs);
    if (res?.exceptionDetails) {
      throw new Error(res.exceptionDetails.text || "Host evaluation error");
    }
    return res?.result?.value;
  }

  function currentFps() {
    const now = Date.now();
    const cutoff = now - 2000;
    while (frameTimestamps.length > 0 && frameTimestamps[0] < cutoff) {
      frameTimestamps.shift();
    }
    if (frameTimestamps.length < 2) return 0;
    const spanSec = Math.max(0.25, (now - frameTimestamps[0]) / 1000);
    return Math.round((frameTimestamps.length / spanSec) * 10) / 10;
  }

  function getStatus() {
    return {
      ok: true,
      available: Boolean(executable),
      running: Boolean(proc && ws && ws.readyState === WebSocket.OPEN),
      ready,
      clients: clients.size,
      width,
      height,
      quality,
      fps: currentFps(),
      last_frame_age_ms: lastFrameAt ? Date.now() - lastFrameAt : null,
      renderer,
    };
  }

  async function getState() {
    if (!proc || !ws || ws.readyState !== WebSocket.OPEN) {
      return { ok: true, running: false, ready: false };
    }
    const now = Date.now();
    if (stateCache && now - stateCacheAt < 80) {
      return stateCache;
    }
    try {
      const data = await evalHost(`(() => {
        const dbg = window.__webViewerDebug;
        if (!dbg) return { ok: true, running: true, ready: false };
        const raw = dbg.getState();
        let slim = null;
        if (raw && typeof raw === "object") {
          slim = {};
          for (const [k, v] of Object.entries(raw)) {
            if (Array.isArray(v) && v.length > 300) continue;
            slim[k] = v;
          }
        }
        const statusEl = document.getElementById("status-badge");
        const fpsEl = document.getElementById("fps-badge");
        const hudEl = document.getElementById("hud-chip");
        const zoomEl = document.getElementById("zoom-readout");
        const timeEl = document.getElementById("time-readout");
        const playBtn = document.getElementById("top-play-btn");
        const charSel = document.getElementById("character-select");
        const bgSel = document.getElementById("bg-select");
        const isParagon = document.body.classList.contains("paragon");
        return {
          ok: true,
          running: true,
          ready: Boolean(raw && (raw.ready || raw.status === "playing")),
          engine: isParagon ? "paragon" : "nm",
          activeChar: isParagon ? (raw?.model || charSel?.value || "") : (charSel?.value || "eve"),
          paragonId: isParagon ? (raw?.model || charSel?.value || "") : "",
          background: dbg.getBackground ? dbg.getBackground() : (bgSel?.value || "arena"),
          characterCount: dbg.getCharacterCount ? dbg.getCharacterCount() : 1,
          playing: playBtn ? playBtn.textContent.trim() === "⏸" : true,
          statusText: statusEl ? statusEl.textContent : "",
          fpsText: fpsEl ? fpsEl.textContent : "",
          hudText: hudEl ? hudEl.textContent : "",
          zoomText: zoomEl ? zoomEl.textContent : "",
          timeText: timeEl ? timeEl.textContent : "",
          clips: dbg.getClips ? dbg.getClips() : [],
          state: slim,
        };
      })()`, 4000);
      if (data && data.ready) ready = true;
      const out = { ...data, stream_fps: currentFps(), width, height, renderer };
      stateCache = out;
      stateCacheAt = Date.now();
      return out;
    } catch (err) {
      return { ok: false, running: Boolean(proc), ready: false, error: err.message };
    }
  }

  async function attachVideoClient(req, res, opts = {}) {
    try {
      await ensureStarted();
      if (opts.width || opts.height || opts.quality) {
        await applyViewport(opts.width ?? width, opts.height ?? height, opts.quality);
      }
    } catch (err) {
      if (!res.headersSent) {
        res.writeHead(503, { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" });
        res.end(JSON.stringify({ ok: false, error: err.message }));
      }
      return;
    }
    clearIdleTimers();
    res.writeHead(200, {
      "Content-Type": "multipart/x-mixed-replace; boundary=frame",
      "Cache-Control": "no-store, no-cache, must-revalidate",
      "Pragma": "no-cache",
      "X-Accel-Buffering": "no",
      "Connection": "keep-alive",
    });
    res.flushHeaders?.();
    clients.add(res);
    if (lastFrameBuf) {
      try {
        res.write(`--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${lastFrameBuf.length}\r\n\r\n`);
        res.write(lastFrameBuf);
        res.write("\r\n");
      } catch {
        clients.delete(res);
        return;
      }
    }
    if (!screencastActive) {
      restartScreencast().catch(() => {});
    }
    const cleanup = () => {
      if (clients.delete(res) && clients.size === 0) {
        scheduleIdleShutdown();
      }
    };
    req.on("close", cleanup);
    res.on("close", cleanup);
    res.on("error", cleanup);
  }

  async function handleCommand(body) {
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      throw new Error("Invalid command body");
    }
    const action = String(body.action || "");
    await ensureStarted();
    stateCacheAt = 0;

    switch (action) {
      case "select_character": {
        const id = String(body.id || "");
        const clip = Math.max(0, Math.min(20, Math.round(Number(body.clip) || 0)));
        if (!/^[a-z0-9_-]{1,32}$/i.test(id)) throw new Error("Invalid character id");
        const ok = await evalHost(`window.__webViewerDebug?.setCharacter(${JSON.stringify(id)}, { clip: ${clip} })`);
        return { ok: Boolean(ok) };
      }
      case "set_background": {
        const val = String(body.value || "");
        if (!/^[a-z0-9_-]{1,32}$/i.test(val)) throw new Error("Invalid background id");
        const res = await evalHost(`window.__webViewerDebug?.setBackground(${JSON.stringify(val)})`);
        return { value: res };
      }
      case "set_character_count": {
        const cnt = Math.max(1, Math.min(30, Math.round(Number(body.count) || 1)));
        const res = await evalHost(`window.__webViewerDebug?.setCharacterCount(${cnt})`);
        return { count: res };
      }
      case "gd_cmd": {
        if (!body.cmd || typeof body.cmd !== "object" || Array.isArray(body.cmd)) {
          throw new Error("Invalid gd_cmd");
        }
        const allowedTypes = new Set([
          "set_playback", "set_motion", "set_ezcloth", "set_ezcloth_part",
          "select_cloth_part", "set_wind", "set_hair_mat", "set_heatmap",
          "set_camera", "set_character_count", "trigger_jump", "set_turntable",
          "set_background", "set_impulse", "set_nm_enabled",
        ]);
        if (!allowedTypes.has(String(body.cmd.type || ""))) {
          throw new Error(`Disallowed gd_cmd type: ${String(body.cmd.type || "")}`);
        }
        await evalHost(`window.__webViewerDebug?.sendCmd(${JSON.stringify(body.cmd)})`);
        return { sent: body.cmd.type };
      }
      case "paragon_clip": {
        const clip = Math.max(0, Math.min(2, Math.round(Number(body.clip) || 0)));
        const ok = await evalHost(`window.__webViewerDebug?.selectParagonClip?.(${clip})`);
        return { ok: Boolean(ok) };
      }
      case "paragon_segments": {
        const seg = Number(body.segments) === 2 ? 2 : 4;
        const ok = await evalHost(`window.__webViewerDebug?.setParagonSegments?.(${seg})`);
        return { ok: Boolean(ok), segments: seg };
      }
      case "set_part": {
        const part = String(body.part || "all");
        if (!/^[a-z0-9_-]{1,32}$/i.test(part)) throw new Error("Invalid part id");
        await evalHost(`window.__webViewerDebug?.setPart(${JSON.stringify(part)})`);
        return { part };
      }
      case "toggle_part": {
        const part = String(body.part || "all");
        if (!/^[a-z0-9_-]{1,32}$/i.test(part)) throw new Error("Invalid part id");
        await evalHost(`window.__webViewerDebug?.togglePart(${JSON.stringify(part)})`);
        return { part };
      }
      case "set_alpha_curve": {
        const part = String(body.part || "all");
        if (!/^[a-z0-9_-]{1,32}$/i.test(part)) throw new Error("Invalid part id");
        if (!body.curve || typeof body.curve !== "object") throw new Error("Invalid curve");
        const res = await evalHost(`window.__webViewerDebug?.setAlphaCurve(${JSON.stringify(part)}, ${JSON.stringify(body.curve)})`);
        return { curve: res };
      }
      case "set_root_bones": {
        if (!Array.isArray(body.bones)) throw new Error("Invalid bones list");
        const cleanBones = body.bones.map((b) => String(b)).filter((b) => /^[a-zA-Z0-9_.-]{1,64}$/.test(b));
        await evalHost(`window.__webViewerDebug?.setRootBones(${JSON.stringify(cleanBones)})`);
        return { bones: cleanBones };
      }
      case "set_translucency": {
        const opaque = Boolean(body.opaque);
        await evalHost(`window.__webViewerDebug?.sendCmd({ type: "set_hair_mat", target: "both", opaque_compare: ${opaque} })`);
        return { opaque };
      }
      case "pointer": {
        const phase = String(body.phase || "move");
        const typeMap = { down: "mousePressed", move: "mouseMoved", up: "mouseReleased" };
        const evType = typeMap[phase];
        if (!evType) throw new Error("Invalid pointer phase");
        const x = clamp(body.x, 0, 1, 0.5) * width;
        const y = clamp(body.y, 0, 1, 0.5) * height;
        const btnStr = body.button === "right" ? "right" : "left";
        const buttons = Number.isFinite(Number(body.buttons))
          ? Math.max(0, Math.min(7, Math.round(Number(body.buttons))))
          : (phase === "up" ? 0 : (btnStr === "right" ? 2 : 1));
        await sendCdp("Input.dispatchMouseEvent", {
          type: evType,
          x,
          y,
          button: btnStr,
          buttons,
          clickCount: evType === "mousePressed" ? 1 : 0,
        }, 4000);
        return { dispatched: evType };
      }
      case "wheel": {
        const x = clamp(body.x, 0, 1, 0.5) * width;
        const y = clamp(body.y, 0, 1, 0.5) * height;
        const deltaY = clamp(body.deltaY, -600, 600, 0);
        await sendCdp("Input.dispatchMouseEvent", {
          type: "mouseWheel",
          x,
          y,
          deltaX: 0,
          deltaY,
        }, 4000);
        return { deltaY };
      }
      case "resize": {
        const rw = body.width;
        const rh = body.height;
        const rq = body.quality;
        if (resizeTimer) clearTimeout(resizeTimer);
        resizeTimer = setTimeout(() => {
          resizeTimer = null;
          applyViewport(rw, rh, rq).catch(() => {});
        }, 180);
        return { queued: true };
      }
      default:
        throw new Error(`Unsupported stream action: ${action}`);
    }
  }

  const onShutdown = () => {
    destroyed = true;
    stop().catch(() => {});
  };
  process.once("exit", () => {
    destroyed = true;
    if (proc && !proc.killed) {
      try { proc.kill(); } catch {}
    }
    cleanupTempDir(userDataDir);
  });
  process.once("SIGINT", () => { onShutdown(); process.exit(0); });
  process.once("SIGTERM", () => { onShutdown(); process.exit(0); });

  return {
    attachVideoClient,
    getStatus,
    getState,
    handleCommand,
    stop,
  };
}
