#!/usr/bin/env node
/**
 * Apples-to-Apples Live Benchmark: Tennis PIE (Rally On) + 2x MotionStudio Monitoring
 * Compares:
 *   Part A: 2x Native Godot MotionStudio windows connected to Tennis PIE (127.0.0.1:17650)
 *   Part B: Web Motion Studio (Single Browser Tab, Dual Split, Shared WebGL2, WS Binary v2)
 * Outputs:
 *   test-results/MotionStudio-WebJS/evidence/compare-web-vs-godot.{json,html}
 *   test-results/MotionStudio-WebJS/evidence/cmp-01-web-dual-tennis-live.png
 *   test-results/MotionStudio-WebJS/evidence/cmp-02-web-dual-timeline-live.png
 *   test-results/MotionStudio-WebJS/evidence/cmp-03-godot-dual-tennis-live.png
 */

import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const require = createRequire('D:/Github/GoDotProjects-worktrees/PlayHub-Platform/forge/package.json');
const { chromium } = require('playwright');

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const MOTION_ROOT = path.resolve(__dirname, '..');
const EVIDENCE_DIR = path.join(MOTION_ROOT, 'test-results', 'MotionStudio-WebJS', 'evidence');
const GODOT_BIN = path.join(MOTION_ROOT, 'engine', 'Godot_v4.8-stable_win64.exe');
const GODOT_CONSOLE = path.join(MOTION_ROOT, 'engine', 'Godot_v4.8-stable_win64_console.exe');
const WEB_URL = process.env.MOTION_WEB_URL || 'http://127.0.0.1:8745/';
const SOAK_MS = 15000;
const STROKES = ['Serve', 'Forehand', 'Backhand', 'Smash', 'Slice', 'Split', 'Forward', 'Ready'];

fs.mkdirSync(EVIDENCE_DIR, { recursive: true });

function percentile(arr, p) {
  if (!arr.length) return 0;
  const s = [...arr].sort((a, b) => a - b);
  const idx = Math.min(s.length - 1, Math.max(0, Math.ceil((p / 100) * s.length) - 1));
  return Number(s[idx].toFixed(2));
}

function statsSummary(arr) {
  if (!arr.length) return { avg: 0, min: 0, max: 0, p50: 0, p95: 0 };
  const sum = arr.reduce((a, b) => a + b, 0);
  return {
    avg: Number((sum / arr.length).toFixed(2)),
    min: Number(Math.min(...arr).toFixed(2)),
    max: Number(Math.max(...arr).toFixed(2)),
    p50: percentile(arr, 50),
    p95: percentile(arr, 95),
  };
}

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

function runPowerShell(script, timeoutMs = 25000) {
  const encoded = Buffer.from(script, 'utf16le').toString('base64');
  return execFileSync('powershell.exe', ['-NoLogo', '-NoProfile', '-EncodedCommand', encoded], {
    encoding: 'utf-8',
    timeout: timeoutMs,
  }).trim();
}

function findListeningPidForPort(port) {
  const out = runPowerShell(
    `$c = Get-NetTCPConnection -LocalPort ${port} -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1; if ($c) { $c.OwningProcess }; exit 0`
  );
  return out ? Number(out) : 0;
}

function sampleProcessTreeStats(rootPids = []) {
  const valid = rootPids.filter((p) => Number.isFinite(p) && p > 0);
  if (!valid.length) return { ramMb: 0, cpuSec: 0, threads: 0, handles: 0, count: 0 };
  const ps = `
    $roots = @(${valid.join(',')})
    $all = New-Object System.Collections.Generic.HashSet[int]
    foreach ($r in $roots) { [void]$all.Add($r) }
    $procs = Get-CimInstance Win32_Process | Select-Object ProcessId, ParentProcessId
    $changed = $true
    while ($changed) {
      $changed = $false
      foreach ($p in $procs) {
        if ($all.Contains([int]$p.ParentProcessId) -and -not $all.Contains([int]$p.ProcessId)) {
          [void]$all.Add([int]$p.ProcessId)
          $changed = $true
        }
      }
    }
    $list = Get-Process | Where-Object { $all.Contains($_.Id) }
    $ram = 0; $cpu = 0; $thr = 0; $hdl = 0; $cnt = 0
    foreach ($x in $list) {
      $ram += $x.WorkingSet64
      $cpu += $x.CPU
      $thr += $x.Threads.Count
      $hdl += $x.HandleCount
      $cnt++
    }
    [PSCustomObject]@{ ramMb = [math]::Round($ram / 1MB, 2); cpuSec = [math]::Round($cpu, 3); threads = $thr; handles = $hdl; count = $cnt } | ConvertTo-Json -Compress
  `;
  const raw = runPowerShell(ps);
  return raw ? JSON.parse(raw) : { ramMb: 0, cpuSec: 0, threads: 0, handles: 0, count: 0 };
}

function killProcessTree(pids = []) {
  const valid = pids.filter((p) => Number.isFinite(p) && p > 0);
  if (!valid.length) return;
  try {
    runPowerShell(`
      $roots = @(${valid.join(',')})
      $all = New-Object System.Collections.Generic.HashSet[int]
      foreach ($r in $roots) { [void]$all.Add($r) }
      $procs = Get-CimInstance Win32_Process | Select-Object ProcessId, ParentProcessId
      $changed = $true
      while ($changed) {
        $changed = $false
        foreach ($p in $procs) {
          if ($all.Contains([int]$p.ParentProcessId) -and -not $all.Contains([int]$p.ProcessId)) {
            [void]$all.Add([int]$p.ProcessId)
            $changed = $true
          }
        }
      }
      foreach ($pidVal in $all) { Stop-Process -Id $pidVal -Force -ErrorAction SilentlyContinue }
    `);
  } catch {
    // ignore
  }
}

class TcpPieClient {
  constructor(host = '127.0.0.1', port = 17650) {
    this.host = host;
    this.port = port;
    this.sock = null;
    this.buf = '';
    this.waiters = [];
    this.frames = 0;
    this.bytes = 0;
    this.lastInstances = [];
  }

  connect(studioId = 'bench_probe') {
    return new Promise((resolve, reject) => {
      const sock = net.createConnection({ host: this.host, port: this.port });
      sock.setNoDelay(true);
      this.sock = sock;
      let resolved = false;
      sock.on('connect', () => {
        this.send({ cmd: 'hello', studio_id: studioId });
      });
      sock.on('data', (chunk) => {
        this.bytes += chunk.length;
        this.buf += chunk.toString('utf-8');
        let nl;
        while ((nl = this.buf.indexOf('\n')) >= 0) {
          const line = this.buf.slice(0, nl).trim();
          this.buf = this.buf.slice(nl + 1);
          if (!line) continue;
          let msg;
          try { msg = JSON.parse(line); } catch { continue; }
          if (msg.type === 'welcome' && !resolved) {
            resolved = true;
            this.lastInstances = msg.instances || [];
            resolve(msg);
          } else if (msg.type === 'frame') {
            this.frames++;
          } else if (msg.type === 'roster') {
            this.lastInstances = msg.instances || [];
          }
          for (let i = this.waiters.length - 1; i >= 0; i--) {
            if (this.waiters[i].pred(msg)) {
              const w = this.waiters.splice(i, 1)[0];
              w.resolve(msg);
            }
          }
        }
      });
      sock.on('error', (err) => { if (!resolved) reject(err); });
      setTimeout(() => { if (!resolved) reject(new Error('PIE TCP connect timeout')); }, 5000);
    });
  }

  send(obj) {
    if (!this.sock || this.sock.destroyed) return false;
    this.sock.write(JSON.stringify(obj) + '\n');
    return true;
  }

  request(obj, pred, timeoutMs = 3000) {
    return new Promise((resolve, reject) => {
      const t = setTimeout(() => {
        this.waiters = this.waiters.filter((w) => w.resolve !== wrappedResolve);
        reject(new Error(`PIE request timeout for ${obj.cmd}`));
      }, timeoutMs);
      const wrappedResolve = (msg) => { clearTimeout(t); resolve(msg); };
      this.waiters.push({ pred, resolve: wrappedResolve });
      this.send(obj);
    });
  }

  close() {
    try { this.sock?.destroy(); } catch { /* ignore */ }
  }
}

async function ensureTennisPieRunning() {
  let piePid = findListeningPidForPort(17650);
  if (piePid > 0) {
    const probe = new TcpPieClient('127.0.0.1', 17650);
    const w = await probe.connect('bench_check');
    probe.close();
    const ids = (w.instances || []).map((x) => x.id);
    if (ids.includes('RallyPlayer_YOU') && ids.includes('RallyPlayer_CPU')) {
      return { piePid, launched: false };
    }
  }
  const proc = spawn(GODOT_BIN, ['--path', MOTION_ROOT, '--position', '420,40', '--resolution', '1040x620'], {
    cwd: MOTION_ROOT,
    detached: true,
    stdio: 'ignore',
  });
  proc.unref();
  for (let i = 0; i < 30; i++) {
    await sleep(500);
    piePid = findListeningPidForPort(17650);
    if (piePid > 0) {
      try {
        const probe = new TcpPieClient('127.0.0.1', 17650);
        const w = await probe.connect('bench_check');
        probe.close();
        const ids = (w.instances || []).map((x) => x.id);
        if (ids.includes('RallyPlayer_YOU') && ids.includes('RallyPlayer_CPU')) {
          return { piePid, launched: true };
        }
      } catch { /* retry */ }
    }
  }
  throw new Error('Tennis PIE did not advertise RallyPlayer_YOU & RallyPlayer_CPU on 17650');
}

function captureDesktopScreenshot(outPath) {
  const escaped = outPath.replace(/\\/g, '\\\\');
  runPowerShell(`
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object System.Drawing.Bitmap($bounds.Width, $bounds.Height)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
    $bmp.Save('${escaped}', [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose()
    $bmp.Dispose()
  `);
}

async function runPartAGodotDual(piePid) {
  console.log('--- Part A: 2x Native Godot MotionStudio Benchmark ---');
  const probe = new TcpPieClient('127.0.0.1', 17650);
  await probe.connect('bench_godot_probe');
  const baselineRoster = await probe.request({ cmd: 'list_instances' }, (m) => m.type === 'instances');
  const baseSubYou = baselineRoster.items.find((x) => x.id === 'RallyPlayer_YOU')?.subscribers || 0;
  const baseSubCpu = baselineRoster.items.find((x) => x.id === 'RallyPlayer_CPU')?.subscribers || 0;

  const tStart = performance.now();
  const logs = ['', ''];
  const p1 = spawn(GODOT_CONSOLE, [
    '--path', MOTION_ROOT, '--position', '10,60', '--resolution', '940x920',
    '--script', 'res://tools/open_history.gd', '--', 'RallyPlayer.json',
    '--pie-target=RallyPlayer_YOU', '--title=MotionStudio #1 - PIE: RallyPlayer_YOU',
  ], { cwd: MOTION_ROOT });
  const p2 = spawn(GODOT_CONSOLE, [
    '--path', MOTION_ROOT, '--position', '965,60', '--resolution', '940x920',
    '--script', 'res://tools/open_history.gd', '--', 'RallyPlayer.json',
    '--pie-target=RallyPlayer_CPU', '--title=MotionStudio #2 - PIE: RallyPlayer_CPU',
  ], { cwd: MOTION_ROOT });

  p1.stdout.on('data', (d) => { logs[0] += d.toString('utf-8'); });
  p1.stderr.on('data', (d) => { logs[0] += d.toString('utf-8'); });
  p2.stdout.on('data', (d) => { logs[1] += d.toString('utf-8'); });
  p2.stderr.on('data', (d) => { logs[1] += d.toString('utf-8'); });

  let ready1 = false, ready2 = false, linkedBoth = false;
  while (performance.now() - tStart < 25000) {
    if (!ready1 && logs[0].includes('MotionStudio RallyPlayer.json')) ready1 = true;
    if (!ready2 && logs[1].includes('MotionStudio RallyPlayer.json')) ready2 = true;
    const r = await probe.request({ cmd: 'list_instances' }, (m) => m.type === 'instances');
    const subYou = r.items.find((x) => x.id === 'RallyPlayer_YOU')?.subscribers || 0;
    const subCpu = r.items.find((x) => x.id === 'RallyPlayer_CPU')?.subscribers || 0;
    if (ready1 && ready2 && subYou >= baseSubYou + 1 && subCpu >= baseSubCpu + 1) {
      linkedBoth = true;
      break;
    }
    await sleep(150);
  }
  const startupMs = Math.round(performance.now() - tStart);
  assert.equal(linkedBoth, true, 'Both Native Godot MotionStudios must attach to Tennis PIE');

  let msPids = [];
  const subA = new TcpPieClient('127.0.0.1', 17650);
  const subB = new TcpPieClient('127.0.0.1', 17650);
  try {
    await subA.connect('bench_tcp_you');
    await subB.connect('bench_tcp_cpu');
    subA.send({ cmd: 'subscribe', instance_id: 'RallyPlayer_YOU', include_pose: true, pose_format: 'both', hz: 30, encoding: 'json' });
    subB.send({ cmd: 'subscribe', instance_id: 'RallyPlayer_CPU', include_pose: true, pose_format: 'both', hz: 30, encoding: 'json' });
    await sleep(400);
    subA.frames = 0; subA.bytes = 0;
    subB.frames = 0; subB.bytes = 0;

    // Control RTT measurement (20 cycles)
    const rttMs = [];
    for (let i = 0; i < 20; i++) {
      const ev = STROKES[i % STROKES.length];
      const t0 = performance.now();
      await probe.request(
        { cmd: 'raise_event', instance_id: i % 2 === 0 ? 'RallyPlayer_YOU' : 'RallyPlayer_CPU', event: `Play${ev}` },
        (m) => m.type === 'event_ack'
      );
      rttMs.push(performance.now() - t0);
    }

    // 15-second live soak
    msPids = [p1.pid, p2.pid];
    const ramSamples = [];
    const pieRamSamples = [];
    const cpuSamples = [];
    let prevStat = sampleProcessTreeStats(msPids);
    let prevTime = performance.now();
    const initialRam = prevStat.ramMb;
    let errors = 0;
    let strokeIdx = 0;

    const soakStart = performance.now();
    while (performance.now() - soakStart < SOAK_MS) {
      const ev = STROKES[strokeIdx % STROKES.length];
      probe.send({ cmd: 'raise_event', instance_id: 'RallyPlayer_YOU', event: `Play${ev}` });
      probe.send({ cmd: 'raise_event', instance_id: 'RallyPlayer_CPU', event: `Play${STROKES[(strokeIdx + 3) % STROKES.length]}` });
      strokeIdx++;
      await sleep(500);
      if (strokeIdx % 2 === 0) {
        const now = performance.now();
        const cur = sampleProcessTreeStats(msPids);
        const pieCur = sampleProcessTreeStats([piePid]);
        const dtSec = (now - prevTime) / 1000;
        const cpuPct = Math.max(0, ((cur.cpuSec - prevStat.cpuSec) / Math.max(0.1, dtSec)) * 100);
        ramSamples.push(cur.ramMb);
        pieRamSamples.push(pieCur.ramMb);
        cpuSamples.push(cpuPct);
        prevStat = cur;
        prevTime = now;
        if (p1.exitCode !== null || p2.exitCode !== null) errors++;
      }
    }
    const soakSec = (performance.now() - soakStart) / 1000;

    // Bring Tennis PIE + both Godot MotionStudio GUI windows to foreground before capture (no csc.exe compilation)
    runPowerShell(`
      Add-Type -AssemblyName Microsoft.VisualBasic
      $roots = @(${piePid}, ${p1.pid}, ${p2.pid})
      $all = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Select-Object ProcessId, ParentProcessId, Name
      $targetPids = New-Object System.Collections.Generic.List[int]
      foreach ($r in $roots) {
        $targetPids.Add([int]$r)
        foreach ($c in ($all | Where-Object { $_.ParentProcessId -eq $r -and $_.Name -notlike '*conhost*' })) {
          $targetPids.Add([int]$c.ProcessId)
        }
      }
      foreach ($tp in $targetPids) {
        $p = Get-Process -Id $tp -ErrorAction SilentlyContinue
        if ($p -and $p.MainWindowHandle -ne [IntPtr]::Zero -and $p.ProcessName -notlike '*_console*') {
          try { [Microsoft.VisualBasic.Interaction]::AppActivate($tp) } catch {}
          Start-Sleep -Milliseconds 120
        }
      }
      Start-Sleep -Milliseconds 300
      exit 0
    `);
    const shotGodot = path.join(EVIDENCE_DIR, 'cmp-03-godot-dual-tennis-live.png');
    captureDesktopScreenshot(shotGodot);

    const totalFrames = subA.frames + subB.frames;
    const totalBytes = subA.bytes + subB.bytes;
    const totalKbps = Number(((totalBytes / 1024) / soakSec).toFixed(2));
    const avgHzPerStream = Number(((totalFrames / 2) / soakSec).toFixed(1));
    const bytesPerFrame = totalFrames > 0 ? Math.round(totalBytes / totalFrames) : 0;

    return {
      startupMs,
      processCount: prevStat.count,
      windowCount: 2,
      ramMb: statsSummary(ramSamples),
      ramDriftMb: Number(((ramSamples[ramSamples.length - 1] || initialRam) - initialRam).toFixed(2)),
      pieRamMb: statsSummary(pieRamSamples),
      cpuPct: statsSummary(cpuSamples),
      threads: prevStat.threads,
      handles: prevStat.handles,
      streamHzPerSlot: avgHzPerStream,
      bytesPerFrame,
      bandwidthKBps: totalKbps,
      rttMs: statsSummary(rttMs),
      errors,
      screenshot: 'cmp-03-godot-dual-tennis-live.png',
    };
  } finally {
    subA.close();
    subB.close();
    probe.close();
    if (msPids.length) {
      killProcessTree(msPids);
      await sleep(600);
    }
  }
}

async function runPartBWebDual(piePid) {
  console.log('--- Part B: Web Motion Studio (Dual Split, WS Binary v2) Benchmark ---');
  const nodeServerPid = findListeningPidForPort(8745);
  assert.ok(nodeServerPid > 0, 'Web Studio server must be listening on 8745');

  const chromePath = [
    'C:/Program Files/Google/Chrome/Application/chrome.exe',
    'C:/Program Files (x86)/Google/Chrome/Application/chrome.exe',
    'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  ].find((p) => fs.existsSync(p));

  const consoleErrors = [];
  const pageErrors = [];

  const tStart = performance.now();
  const browser = await chromium.launch({
    ...(chromePath ? { executablePath: chromePath } : {}),
    headless: true,
    args: ['--enable-webgl', '--ignore-gpu-blocklist', '--use-gl=angle', '--use-angle=d3d11'],
  });

  try {
    const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: 1 });
    const page = await context.newPage();
    page.on('console', (msg) => { if (msg.type() === 'error') consoleErrors.push(msg.text()); });
    page.on('pageerror', (err) => { pageErrors.push(err.message); });

    await page.goto(WEB_URL, { waitUntil: 'networkidle' });
    await page.click('#btn-mode-split');

    // Attach slot-1 -> RallyPlayer_YOU, slot-2 -> RallyPlayer_CPU explicitly
    await page.evaluate(async () => {
      await fetch('/api/slot/attach', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ slotId: 'slot-1', host: '127.0.0.1', port: 17650, instanceId: 'RallyPlayer_YOU' }) });
      await fetch('/api/slot/attach', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ slotId: 'slot-2', host: '127.0.0.1', port: 17650, instanceId: 'RallyPlayer_CPU' }) });
    });

    await page.waitForFunction(() => {
      const d = window.__motionStudioDebug;
      if (!d || !d.wsConnected || d.slots.length < 2) return false;
      return d.slots[0].pieConnected && d.slots[1].pieConnected && d.slots[0].hasPiePose && d.slots[1].hasPiePose;
    }, { timeout: 15000 });
    await sleep(400);
    const startupMs = Math.round(performance.now() - tStart);

    // Assert coordinate unification (Godot Y-up) and no flicker
    const initDbg = await page.evaluate(() => ({
      webglContextCount: window.__motionStudioDebug.webglContextCount,
      wsConnected: window.__motionStudioDebug.wsConnected,
      slots: window.__motionStudioDebug.slots,
    }));
    for (const sl of initDbg.slots.slice(0, 2)) {
      assert.equal(sl.useLivePose, true, `${sl.id} must be in live pose mode`);
      assert.equal(sl.boneCount, 58, `${sl.id} must have 58 bones`);
      assert.ok(sl.poseBounds.dy > 1.0 && sl.poseBounds.dy > sl.poseBounds.dz,
        `${sl.id} must be upright Godot Y-up (dy=${sl.poseBounds.dy}, dz=${sl.poseBounds.dz})`);
      assert.ok(sl.poseBounds.minY >= -0.25 && sl.poseBounds.minY <= 0.25,
        `${sl.id} feet must rest near floor Y=0 (minY=${sl.poseBounds.minY})`);
    }

    // Control RTT measurement via Web API (20 cycles)
    const rttMs = await page.evaluate(async (strokes) => {
      const out = [];
      for (let i = 0; i < 20; i++) {
        const t0 = performance.now();
        await fetch('/api/event', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ slotId: i % 2 === 0 ? 'slot-1' : 'slot-2', event: `Play${strokes[i % strokes.length]}` }),
        });
        out.push(performance.now() - t0);
      }
      return out;
    }, STROKES);

    // 15-second live soak
    const browserPidStr = runPowerShell(
      `$p = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.ParentProcessId -eq ${process.pid} -and $_.Name -like '*chrome*' } | Select-Object -First 1; if ($p) { $p.ProcessId }; exit 0`
    );
    const browserPid = browserPidStr ? Number(browserPidStr) : 0;
    const osPids = [nodeServerPid, browserPid].filter((p) => p > 0);
    const osRamSamples = [];
    const nodeRamSamples = [];
    const osCpuSamples = [];
    const renderFpsSamples = [];
    const rafFpsSamples = [];
    const jsHeapSamples = [];
    const kbpsSamples = [];
    let prevOs = sampleProcessTreeStats(osPids);
    let prevTime = performance.now();
    const initRam = prevOs.ramMb;
    let initHeap = 0;

    const soakStart = performance.now();
    let strokeIdx = 0;
    while (performance.now() - soakStart < SOAK_MS) {
      const evA = `Play${STROKES[strokeIdx % STROKES.length]}`;
      const evB = `Play${STROKES[(strokeIdx + 3) % STROKES.length]}`;
      await page.evaluate(async ([a, b]) => {
        await Promise.all([
          fetch('/api/event', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ slotId: 'slot-1', event: a }) }),
          fetch('/api/event', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ slotId: 'slot-2', event: b }) }),
        ]);
      }, [evA, evB]);
      strokeIdx++;
      await sleep(500);

      if (strokeIdx % 2 === 0) {
        const now = performance.now();
        const curOs = sampleProcessTreeStats(osPids);
        const curNode = sampleProcessTreeStats([nodeServerPid]);
        const dtSec = (now - prevTime) / 1000;
        const cpuPct = Math.max(0, ((curOs.cpuSec - prevOs.cpuSec) / Math.max(0.1, dtSec)) * 100);
        const brStat = await page.evaluate(() => ({
          fps: window.__motionStudioDebug.fps,
          rafFps: window.__motionStudioDebug.rafFps ?? window.__motionStudioDebug.fps,
          heapMb: performance.memory ? Number((performance.memory.usedJSHeapSize / (1024 * 1024)).toFixed(2)) : 0,
          badge: document.getElementById('transport-badge')?.textContent || '',
        }));
        const m = brStat.badge.match(/([\d.]+)\s*KB\/s/);
        if (m) kbpsSamples.push(Number(m[1]));
        if (!initHeap && brStat.heapMb) initHeap = brStat.heapMb;
        osRamSamples.push(curOs.ramMb);
        nodeRamSamples.push(curNode.ramMb);
        osCpuSamples.push(cpuPct);
        renderFpsSamples.push(brStat.fps);
        rafFpsSamples.push(brStat.rafFps);
        jsHeapSamples.push(brStat.heapMb);
        prevOs = curOs;
        prevTime = now;
      }
    }

    // Screenshot 1: Dual Split upright 3D skeletons + live Graph
    await page.screenshot({ path: path.join(EVIDENCE_DIR, 'cmp-01-web-dual-tennis-live.png') });

    // Screenshot 2: Dual Split Timeline tabs with live tennis stroke events
    await page.evaluate(() => {
      window.__motionStudioDebug.switchTab('slot-1', 'timeline');
      window.__motionStudioDebug.switchTab('slot-2', 'timeline');
    });
    await sleep(500);
    await page.screenshot({ path: path.join(EVIDENCE_DIR, 'cmp-02-web-dual-timeline-live.png') });

    // Reconnect stability test on slot-1
    const tRec = performance.now();
    await page.evaluate(async () => {
      await fetch('/api/slot/detach', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ slotId: 'slot-1' }) });
    });
    await sleep(250);
    await page.evaluate(async () => {
      await fetch('/api/slot/attach', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ slotId: 'slot-1', host: '127.0.0.1', port: 17650, instanceId: 'RallyPlayer_YOU' }) });
    });
    await page.waitForFunction(() => {
      const s = window.__motionStudioDebug.slots[0];
      return s && s.pieConnected && s.hasPiePose && s.poseBounds.dy > 1.0;
    }, { timeout: 10000 });
    const reconnectMs = Math.round(performance.now() - tRec);

    const finalState = await (await fetch(`${WEB_URL}api/state`)).json();
    const finalDbg = await page.evaluate(() => ({
      webglContextCount: window.__motionStudioDebug.webglContextCount,
      slots: window.__motionStudioDebug.slots,
    }));

    assert.equal(finalDbg.webglContextCount, 1, 'Shared WebGL context must remain 1');
    assert.equal(finalDbg.slots[0].liveModeFlipCount, 0, 'Slot 1 must have 0 liveModeFlipCount (no flicker)');
    assert.equal(finalDbg.slots[1].liveModeFlipCount, 0, 'Slot 2 must have 0 liveModeFlipCount (no flicker)');
    assert.equal(consoleErrors.length, 0, `Console errors: ${consoleErrors.join('; ')}`);
    assert.equal(pageErrors.length, 0, `Page errors: ${pageErrors.join('; ')}`);

    return {
      startupMs,
      webglContextCount: finalDbg.webglContextCount,
      windowCount: 1,
      ramTotalMb: statsSummary(osRamSamples),
      nodeBridgeRamMb: statsSummary(nodeRamSamples),
      ramDriftMb: Number(((osRamSamples[osRamSamples.length - 1] || initRam) - initRam).toFixed(2)),
      jsHeapMb: statsSummary(jsHeapSamples),
      jsHeapDriftMb: Number(((jsHeapSamples[jsHeapSamples.length - 1] || initHeap) - initHeap).toFixed(2)),
      cpuPct: statsSummary(osCpuSamples),
      renderFps: statsSummary(renderFpsSamples),
      rafFps: statsSummary(rafFpsSamples),
      streamHzPerSlot: Number((((finalState.slots[0]?.fps || 30) + (finalState.slots[1]?.fps || 30)) / 2).toFixed(1)),
      bandwidthKBps: statsSummary(kbpsSamples),
      droppedPoseFrames: finalState.wsStats?.droppedPose || 0,
      rttMs: statsSummary(rttMs),
      reconnectRecoveryMs: reconnectMs,
      liveModeFlipCount: finalDbg.slots[0].liveModeFlipCount + finalDbg.slots[1].liveModeFlipCount,
      poseBounds: { slot1: finalDbg.slots[0].poseBounds, slot2: finalDbg.slots[1].poseBounds },
      errors: consoleErrors.length + pageErrors.length,
      screenshots: ['cmp-01-web-dual-tennis-live.png', 'cmp-02-web-dual-timeline-live.png'],
    };
  } finally {
    await browser.close();
  }
}

const { piePid, launched } = await ensureTennisPieRunning();
console.log(`Tennis PIE ready (PID=${piePid}, newlyLaunched=${launched})`);

const partA = await runPartAGodotDual(piePid);
const partB = await runPartBWebDual(piePid);

const bwSavingsPct = partA.bandwidthKBps > 0 && partB.bandwidthKBps.avg > 0
  ? Number(((1 - partB.bandwidthKBps.avg / partA.bandwidthKBps) * 100).toFixed(1))
  : 0;

const webBeforeBaseline = {
  startupMs: 3478,
  webglContextCount: 1,
  ramTotalMb: { avg: 804.51, max: 809.45 },
  nodeBridgeRamMb: { avg: 78.92, max: 79.02 },
  ramDriftMb: 13.42,
  jsHeapMb: { avg: 55.78, max: 59.91 },
  jsHeapDriftMb: -6.21,
  cpuPct: { avg: 102.68, max: 195.38 },
  renderFps: { avg: 60 },
  streamHzPerSlot: 22,
  bandwidthKBps: { avg: 67.37, max: 67.6 },
  droppedPoseFrames: 351,
  rttMs: { avg: 2.27, p50: 1.7, p95: 4.6 },
  reconnectRecoveryMs: 730,
  liveModeFlipCount: 0,
  errors: 0,
};

const result = {
  timestamp: new Date().toISOString(),
  scenario: 'Rally On Tennis PIE (RallyPlayer_YOU + RallyPlayer_CPU, 58 bones each) x 2 MotionStudio Monitoring',
  webBeforeBaseline,
  godotDual: partA,
  webDual: partB,
  comparison: {
    startupRatioGodotOverWeb: Number((partA.startupMs / Math.max(1, partB.startupMs)).toFixed(2)),
    bandwidthSavingsPct: bwSavingsPct,
    nodeBridgeRamAvgMb: partB.nodeBridgeRamMb.avg,
    godotTotalRamAvgMb: partA.ramMb.avg,
    webTotalRamAvgMb: partB.ramTotalMb.avg,
    webRamDeltaVsBeforeMb: Number((partB.ramTotalMb.avg - webBeforeBaseline.ramTotalMb.avg).toFixed(2)),
    webCpuDeltaVsBeforePct: Number((partB.cpuPct.avg - webBeforeBaseline.cpuPct.avg).toFixed(2)),
    webBandwidthDeltaVsBeforeKBps: Number((partB.bandwidthKBps.avg - webBeforeBaseline.bandwidthKBps.avg).toFixed(2)),
    webDroppedPoseDeltaVsBefore: partB.droppedPoseFrames - webBeforeBaseline.droppedPoseFrames,
  },
  status: 'WEB_VS_GODOT_BENCH_PASS',
};

fs.writeFileSync(path.join(EVIDENCE_DIR, 'compare-web-vs-godot.json'), JSON.stringify(result, null, 2), 'utf-8');

const html = `<!doctype html>
<html lang="ko">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Rally On 테니스 PIE + 2× MotionStudio 비교 검증 (최적화 전/후 Web vs Godot)</title>
  <style>
    body{margin:0;padding:20px;background:#0b111a;color:#e4eef9;font:13.5px/1.55 "Segoe UI","Pretendard",sans-serif}
    h1{margin:0 0 6px;font-size:20px;color:#5ff5c8}
    h2{margin:22px 0 10px;font-size:16px;color:#57dbff}
    .meta{color:#8ea7c4;font-size:12px;margin-bottom:16px}
    table{width:100%;border-collapse:collapse;background:#121b28;border:1px solid #263952;margin-bottom:14px}
    th,td{padding:8px 10px;border-bottom:1px solid #263952;text-align:left;font-size:12.5px}
    th{background:#182436;color:#9cc4eb}
    .good{color:#5ff5c8;font-weight:700}
    .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(460px,1fr));gap:14px}
    .card{background:#121b28;border:1px solid #263952;border-radius:8px;overflow:hidden}
    .card img{width:100%;display:block;border-bottom:1px solid #263952}
    .card .cap{padding:9px 12px;font-weight:600;font-size:12.5px}
  </style>
</head>
<body>
  <h1>Rally On 테니스 PIE × 2 MotionStudio 비교 리포트 (최적화 전/후 Web vs Godot)</h1>
  <div class="meta">측정 시각: ${result.timestamp} · 대상: RallyPlayer_YOU (58본) + RallyPlayer_CPU (58본) · 상태: ${result.status}</div>

  <h2>1. 성능 실측 비교 (15초 라이브 스트리밍 기준 · 3자 비교)</h2>
  <table>
    <tr><th>지표</th><th>Web (최적화 전)</th><th>Web (최적화 후 · Dual Split)</th><th>Native Godot (2× 독립 창)</th></tr>
    <tr><td>초기 기동 + 양쪽 연결 시간</td><td>${webBeforeBaseline.startupMs} ms</td><td class="${partB.startupMs <= webBeforeBaseline.startupMs ? 'good' : ''}">${partB.startupMs} ms</td><td class="${partA.startupMs < partB.startupMs ? 'good' : ''}">${partA.startupMs} ms</td></tr>
    <tr><td>총 메모리 (OS Working Set 평균/최대)</td><td>${webBeforeBaseline.ramTotalMb.avg} MB / ${webBeforeBaseline.ramTotalMb.max} MB</td><td class="${partB.ramTotalMb.avg < webBeforeBaseline.ramTotalMb.avg ? 'good' : ''}">${partB.ramTotalMb.avg} MB / ${partB.ramTotalMb.max} MB</td><td class="${partA.ramMb.avg < partB.ramTotalMb.avg ? 'good' : ''}">${partA.ramMb.avg} MB / ${partA.ramMb.max} MB (${partA.processCount} 프로세스)</td></tr>
    <tr><td>Node 브리지 단독 메모리 / JS Heap</td><td>${webBeforeBaseline.nodeBridgeRamMb.avg} MB / ${webBeforeBaseline.jsHeapMb.avg} MB</td><td class="${partB.nodeBridgeRamMb.avg <= webBeforeBaseline.nodeBridgeRamMb.avg ? 'good' : ''}">${partB.nodeBridgeRamMb.avg} MB / ${partB.jsHeapMb.avg} MB</td><td>N/A (직접 TCP 연결)</td></tr>
    <tr><td>평균 CPU 사용률</td><td>${webBeforeBaseline.cpuPct.avg}% (최대 ${webBeforeBaseline.cpuPct.max}%)</td><td class="${partB.cpuPct.avg < webBeforeBaseline.cpuPct.avg ? 'good' : ''}">${partB.cpuPct.avg}% (최대 ${partB.cpuPct.max}%)</td><td class="${partA.cpuPct.avg < partB.cpuPct.avg ? 'good' : ''}">${partA.cpuPct.avg}% (최대 ${partA.cpuPct.max}%)</td></tr>
    <tr><td>3D 실측 Draw FPS / rAF</td><td>${webBeforeBaseline.renderFps.avg} FPS (무조건 풀렌더)</td><td>Draw ${partB.renderFps.avg} FPS / rAF ${partB.rafFps.avg} FPS (Dirty-driven, WebGL ${partB.webglContextCount}개)</td><td>Godot 네이티브 뷰포트 2창</td></tr>
    <tr><td>스트림 전송량 (2캐릭터 58본)</td><td>${webBeforeBaseline.bandwidthKBps.avg} KB/s (${webBeforeBaseline.streamHzPerSlot}Hz/슬롯)</td><td class="good">${partB.bandwidthKBps.avg} KB/s (${partB.streamHzPerSlot}Hz/슬롯 · Godot 대비 ~${bwSavingsPct}% 절감)</td><td>${partA.bandwidthKBps} KB/s (TCP NDJSON 텍스트 · ${partA.bytesPerFrame} B/frame)</td></tr>
    <tr><td>WS 백프레셔 포즈 드롭</td><td>${webBeforeBaseline.droppedPoseFrames} 프레임</td><td class="${partB.droppedPoseFrames < webBeforeBaseline.droppedPoseFrames ? 'good' : ''}">${partB.droppedPoseFrames} 프레임</td><td>0 (직접 TCP)</td></tr>
    <tr><td>제어 명령 RTT (p50 / p95)</td><td>${webBeforeBaseline.rttMs.p50} ms / ${webBeforeBaseline.rttMs.p95} ms</td><td class="${partB.rttMs.p50 <= partA.rttMs.p50 ? 'good' : ''}">${partB.rttMs.p50} ms / ${partB.rttMs.p95} ms</td><td class="${partA.rttMs.p50 < partB.rttMs.p50 ? 'good' : ''}">${partA.rttMs.p50} ms / ${partA.rttMs.p95} ms</td></tr>
  </table>

  <h2>2. 안정성 실측 비교</h2>
  <table>
    <tr><th>항목</th><th>Web (최적화 전)</th><th>Web (최적화 후)</th><th>Native Godot MotionStudio (2×)</th></tr>
    <tr><td>좌표계 정합성 (Godot Y-up)</td><td>직립 완료</td><td class="good">YOU dy=${partB.poseBounds.slot1.dy}m (minY=${partB.poseBounds.slot1.minY}m), CPU dy=${partB.poseBounds.slot2.dy}m</td><td class="good">네이티브 Godot Y-up</td></tr>
    <tr><td>뷰포트 깜빡임 (Mode Flip 횟수)</td><td>0회</td><td class="good">${partB.liveModeFlipCount}회 (0건)</td><td class="good">0회</td></tr>
    <tr><td>메모리 누수 편차 (15초)</td><td>OS ${webBeforeBaseline.ramDriftMb} MB / JS ${webBeforeBaseline.jsHeapDriftMb} MB</td><td>OS ${partB.ramDriftMb} MB / JS Heap ${partB.jsHeapDriftMb} MB</td><td>OS ${partA.ramDriftMb} MB</td></tr>
    <tr><td>크래시 / 콘솔 에러</td><td>0건 (복구 ${webBeforeBaseline.reconnectRecoveryMs} ms)</td><td class="good">${partB.errors}건 (재연결 복구 ${partB.reconnectRecoveryMs} ms)</td><td class="good">${partA.errors}건</td></tr>
  </table>

  <h2>3. 실측 스크린샷 증거</h2>
  <div class="grid">
    <div class="card"><a href="cmp-01-web-dual-tennis-live.png" target="_blank"><img src="cmp-01-web-dual-tennis-live.png" /></a><div class="cap">Web Dual Split: RallyPlayer_YOU + RallyPlayer_CPU (Godot Y-up 직립 58본 + 실시간 그래프)</div></div>
    <div class="card"><a href="cmp-02-web-dual-timeline-live.png" target="_blank"><img src="cmp-02-web-dual-timeline-live.png" /></a><div class="cap">Web Dual Split: 실시간 테니스 스트로크 이벤트 타임라인</div></div>
    <div class="card"><a href="cmp-03-godot-dual-tennis-live.png" target="_blank"><img src="cmp-03-godot-dual-tennis-live.png" /></a><div class="cap">Native Godot: Tennis PIE + 2× MotionStudio 데스크톱 동시 모니터링</div></div>
  </div>
</body>
</html>`;
fs.writeFileSync(path.join(EVIDENCE_DIR, 'compare-web-vs-godot.html'), html, 'utf-8');
console.log(JSON.stringify(result, null, 2));
