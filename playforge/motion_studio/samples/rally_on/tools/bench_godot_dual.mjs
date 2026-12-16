import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';

const MOTION_ROOT = path.resolve(import.meta.dirname, '..');
const EVIDENCE_DIR = path.join(MOTION_ROOT, 'test-results', 'MotionStudio-Web', 'evidence');
const GODOT_BIN = path.join(MOTION_ROOT, 'engine', 'Godot_v4.8-stable_win64.exe');
const GODOT_CONSOLE = path.join(MOTION_ROOT, 'engine', 'Godot_v4.8-stable_win64_console.exe');

const SOAK_MS = 15000;
const STROKES = ['Forehand', 'Backhand', 'Serve', 'Slice', 'Drop', 'Volley', 'Smash'];
const BIN2_WIRE_MAGIC = 0x02;

const BEFORE_BASELINE = {
  cpuPct: { avg: 116.39, p50: 81.3 },
  ramMb: { avg: 619.96 },
  streamHzPerSlot: 18.8,
  bytesPerFrame: 4034,
  bandwidthKBps: 148.47,
  rttMs: { avg: 16.62 },
};

function percentile(arr, p) {
  if (!arr.length) return 0;
  const sorted = [...arr].sort((a, b) => a - b);
  const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil((p / 100) * sorted.length) - 1));
  return Number(sorted[idx].toFixed(2));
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

class TcpPieClient {
  constructor(host = '127.0.0.1', port = 17650) {
    this.host = host;
    this.port = port;
    this.sock = null;
    this.rawBuf = Buffer.alloc(0);
    this.waiters = [];
    this.frames = 0;
    this.bin2Frames = 0;
    this.jsonFrames = 0;
    this.metaFrames = 0;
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
        this.rawBuf = Buffer.concat([this.rawBuf, chunk]);
        while (this.rawBuf.length > 0) {
          const b0 = this.rawBuf[0];
          if (b0 === BIN2_WIRE_MAGIC) {
            if (this.rawBuf.length < 5) break;
            const plen = this.rawBuf.readUInt32LE(1);
            if (plen <= 0 || plen > 1048576) {
              this.rawBuf = this.rawBuf.subarray(1);
              continue;
            }
            if (this.rawBuf.length < 5 + plen) break;
            this.rawBuf = this.rawBuf.subarray(5 + plen);
            this.frames++;
            this.bin2Frames++;
          } else if (b0 === 10 || b0 === 13) {
            this.rawBuf = this.rawBuf.subarray(1);
          } else {
            const nl = this.rawBuf.indexOf(10);
            if (nl < 0) break;
            const line = this.rawBuf.subarray(0, nl).toString('utf-8').trim();
            this.rawBuf = this.rawBuf.subarray(nl + 1);
            if (!line) continue;
            let msg;
            try { msg = JSON.parse(line); } catch { continue; }
            if (msg.type === 'welcome' && !resolved) {
              resolved = true;
              this.lastInstances = msg.instances || [];
              resolve(msg);
            } else if (msg.type === 'frame') {
              this.frames++;
              this.jsonFrames++;
            } else if (msg.type === 'frame_meta') {
              this.metaFrames++;
            } else if (msg.type === 'instances') {
              this.lastInstances = msg.items || [];
            }
            for (let i = this.waiters.length - 1; i >= 0; i--) {
              if (this.waiters[i].pred(msg)) {
                const w = this.waiters.splice(i, 1)[0];
                w.resolve(msg);
              }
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
    try {
      const probe = new TcpPieClient('127.0.0.1', 17650);
      const w = await probe.connect('bench_check');
      probe.close();
      const ids = (w.instances || []).map((x) => x.id);
      if (ids.includes('RallyPlayer_YOU') && ids.includes('RallyPlayer_CPU')) {
        return { piePid, launched: false };
      }
    } catch { /* fallthrough */ }
  }
  const proc = spawn(GODOT_BIN, ['--rendering-driver', 'opengl3', '--path', MOTION_ROOT, '--position', '420,40', '--resolution', '1040x620'], {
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

async function runGodotDualBench(piePid) {
  const probe = new TcpPieClient('127.0.0.1', 17650);
  await probe.connect('bench_godot_probe');
  const baselineRoster = await probe.request({ cmd: 'list_instances' }, (m) => m.type === 'instances');
  const baseSubYou = baselineRoster.items.find((x) => x.id === 'RallyPlayer_YOU')?.subscribers || 0;
  const baseSubCpu = baselineRoster.items.find((x) => x.id === 'RallyPlayer_CPU')?.subscribers || 0;

  const tStart = performance.now();
  const logs = ['', ''];
  const p1 = spawn(GODOT_CONSOLE, [
    '--rendering-driver', 'opengl3',
    '--path', MOTION_ROOT, '--position', '10,60', '--resolution', '940x920',
    '--script', 'res://tools/open_history.gd', '--', 'RallyPlayer.json',
    '--pie-target=RallyPlayer_YOU', '--title=MotionStudio #1 - PIE: RallyPlayer_YOU',
  ], { cwd: MOTION_ROOT });
  const p2 = spawn(GODOT_CONSOLE, [
    '--rendering-driver', 'opengl3',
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

  const msPids = [p1.pid, p2.pid];
  const subA = new TcpPieClient('127.0.0.1', 17650);
  const subB = new TcpPieClient('127.0.0.1', 17650);
  try {
    await subA.connect('bench_bin2_you');
    await subB.connect('bench_bin2_cpu');
    subA.send({ cmd: 'subscribe', instance_id: 'RallyPlayer_YOU', include_pose: true, pose_format: 'local', hz: 30, encoding: 'bin2' });
    subB.send({ cmd: 'subscribe', instance_id: 'RallyPlayer_CPU', include_pose: true, pose_format: 'local', hz: 30, encoding: 'bin2' });
    await sleep(400);
    subA.frames = 0; subA.bin2Frames = 0; subA.metaFrames = 0; subA.bytes = 0;
    subB.frames = 0; subB.bin2Frames = 0; subB.metaFrames = 0; subB.bytes = 0;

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
    fs.mkdirSync(EVIDENCE_DIR, { recursive: true });
    captureDesktopScreenshot(path.join(EVIDENCE_DIR, 'cmp-03-godot-dual-tennis-live.png'));

    const totalFrames = subA.frames + subB.frames;
    const totalBin2 = subA.bin2Frames + subB.bin2Frames;
    const totalMeta = subA.metaFrames + subB.metaFrames;
    const totalBytes = subA.bytes + subB.bytes;
    const totalKbps = Number(((totalBytes / 1024) / soakSec).toFixed(2));
    const avgHzPerStream = Number(((totalFrames / 2) / soakSec).toFixed(1));
    const bytesPerFrame = totalFrames > 0 ? Math.round(totalBytes / totalFrames) : 0;

    assert.ok(totalBin2 > 0, 'Expected Binary v2 (0x02) frames during live subscribe');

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
      bin2Frames: totalBin2,
      metaFrames: totalMeta,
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
    killProcessTree(msPids);
  }
}

const { piePid, launched } = await ensureTennisPieRunning();
try {
  const after = await runGodotDualBench(piePid);
  const cpuSavedPct = Number((((BEFORE_BASELINE.cpuPct.avg - after.cpuPct.avg) / BEFORE_BASELINE.cpuPct.avg) * 100).toFixed(1));
  const bytesSavedPct = Number((((BEFORE_BASELINE.bytesPerFrame - after.bytesPerFrame) / BEFORE_BASELINE.bytesPerFrame) * 100).toFixed(1));
  const bwSavedPct = Number((((BEFORE_BASELINE.bandwidthKBps - after.bandwidthKBps) / BEFORE_BASELINE.bandwidthKBps) * 100).toFixed(1));
  const report = {
    timestamp: new Date().toISOString(),
    scenario: 'Rally On Tennis PIE x 2 Native Godot MotionStudio (Binary v2 + Dirty SubViewport + Incremental UI)',
    piePid,
    pieNewlyLaunched: launched,
    before: BEFORE_BASELINE,
    after,
    delta: {
      cpuAvgDeltaPct: Number((after.cpuPct.avg - BEFORE_BASELINE.cpuPct.avg).toFixed(2)),
      cpuReductionPct: cpuSavedPct,
      ramAvgDeltaMb: Number((after.ramMb.avg - BEFORE_BASELINE.ramMb.avg).toFixed(2)),
      bytesPerFrameReductionPct: bytesSavedPct,
      bandwidthReductionPct: bwSavedPct,
      streamHzDelta: Number((after.streamHzPerSlot - BEFORE_BASELINE.streamHzPerSlot).toFixed(1)),
      rttAvgDeltaMs: Number((after.rttMs.avg - BEFORE_BASELINE.rttMs.avg).toFixed(2)),
    },
    status: 'GODOT_DUAL_BENCH_PASS',
  };
  fs.mkdirSync(EVIDENCE_DIR, { recursive: true });
  fs.writeFileSync(path.join(EVIDENCE_DIR, 'bench-godot-dual.json'), JSON.stringify(report, null, 2), 'utf-8');
  console.log(JSON.stringify(report, null, 2));
  console.log('GODOT_DUAL_BENCH_PASS');
} finally {
  if (launched) {
    killProcessTree([piePid]);
  }
}
