import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const VIEWER_DIR = path.dirname(__filename);
const PROJ_DIR = path.resolve(VIEWER_DIR, '..', '..', '..', '..');
const CAPTURES_DIR = path.join(PROJ_DIR, 'captures');
const OUT_FILE = path.join(VIEWER_DIR, 'metrics.json');

const GODOT_BIN = process.env.GODOT_BIN || 'D:\\Github\\GoDot-Engine\\Godot_v4.7.2-stable_win64_console.exe';

const CHARACTERS = [
  { id: 'sparrow_rogue', label: 'Sparrow (Rogue)', hasUeMaterials: true, defaultFront: 'sparrow_rogue_front34', defaultCloseup: 'sparrow_rogue_closeup', note: '' },
  { id: 'sparrow_default', label: 'Sparrow (Default)', hasUeMaterials: true, defaultFront: 'sparrow_default_front34', defaultCloseup: 'sparrow_default_closeup', note: '' },
  { id: 'countess_shogun', label: 'Countess (Shogun)', hasUeMaterials: true, defaultFront: 'countess_shogun_front34', defaultCloseup: 'countess_shogun_closeup', note: '' },
  { id: 'countess_default', label: 'Countess (Default)', hasUeMaterials: true, defaultFront: 'countess_default_front34', defaultCloseup: 'countess_default_closeup', note: '' },
  { id: 'gideon_default', label: 'Gideon (Default)', hasUeMaterials: false, defaultFront: 'gideon_default_front34', defaultCloseup: 'gideon_default_closeup', note: 'UE5 원본 텍스처 미수집(지오메트리·라이팅 비교)' },
];

const SHOTS = [
  { id: 'sparrow_rogue_front34', charId: 'sparrow_rogue', char: 'Sparrow (Rogue)', angle: 'Front 3/4', hasUeMaterials: true },
  { id: 'sparrow_rogue_back34', charId: 'sparrow_rogue', char: 'Sparrow (Rogue)', angle: 'Back 3/4', hasUeMaterials: true },
  { id: 'sparrow_rogue_closeup', charId: 'sparrow_rogue', char: 'Sparrow (Rogue)', angle: 'Closeup', hasUeMaterials: true },
  { id: 'sparrow_default_front34', charId: 'sparrow_default', char: 'Sparrow (Default)', angle: 'Front 3/4', hasUeMaterials: true },
  { id: 'sparrow_default_closeup', charId: 'sparrow_default', char: 'Sparrow (Default)', angle: 'Closeup', hasUeMaterials: true },
  { id: 'countess_shogun_front34', charId: 'countess_shogun', char: 'Countess (Shogun)', angle: 'Front 3/4', hasUeMaterials: true },
  { id: 'countess_shogun_back34', charId: 'countess_shogun', char: 'Countess (Shogun)', angle: 'Back 3/4', hasUeMaterials: true },
  { id: 'countess_shogun_closeup', charId: 'countess_shogun', char: 'Countess (Shogun)', angle: 'Closeup', hasUeMaterials: true },
  { id: 'countess_default_front34', charId: 'countess_default', char: 'Countess (Default)', angle: 'Front 3/4', hasUeMaterials: true },
  { id: 'countess_default_closeup', charId: 'countess_default', char: 'Countess (Default)', angle: 'Closeup', hasUeMaterials: true },
  { id: 'gideon_default_front34', charId: 'gideon_default', char: 'Gideon (Default)', angle: 'Front 3/4', hasUeMaterials: false },
  { id: 'gideon_default_closeup', charId: 'gideon_default', char: 'Gideon (Default)', angle: 'Closeup', hasUeMaterials: false },
];

const MODES = [
  { id: 'albedo', label: 'Albedo Only (Unlit)', sub: 'albedo' },
  { id: 'lighting', label: 'Lighting Only', sub: 'lighting' },
  { id: 'detail', label: 'Detail Lighting', sub: 'detail' },
  { id: 'lit', label: 'Final Lit', sub: '' },
];

const DATASETS = [
  { id: 'raw_after', pipeline: 'raw', variant: 'after', light: 'k1_s1', ueDir: 'ue5_engine_ref_raw', gdDir: 'godot_ue5match_raw_after', modes: MODES },
  { id: 'raw_after_k1_s0', pipeline: 'raw', variant: 'after', light: 'k1_s0', ueDir: 'ue5_engine_ref_raw/k1_s0', gdDir: 'godot_ue5match_raw_after/k1_s0', modes: MODES.filter((m) => m.id !== 'albedo') },
  { id: 'raw_after_k0_s1', pipeline: 'raw', variant: 'after', light: 'k0_s1', ueDir: 'ue5_engine_ref_raw/k0_s1', gdDir: 'godot_ue5match_raw_after/k0_s1', modes: MODES.filter((m) => m.id !== 'albedo') },
  { id: 'raw_after_k0_s0', pipeline: 'raw', variant: 'after', light: 'k0_s0', ueDir: 'ue5_engine_ref_raw/k0_s0', gdDir: 'godot_ue5match_raw_after/k0_s0', modes: MODES.filter((m) => m.id !== 'albedo') },
  { id: 'raw_before', pipeline: 'raw', variant: 'before', light: 'k1_s1', ueDir: 'ue5_engine_ref_raw', gdDir: 'godot_ue5match_raw_before', modes: MODES },
  { id: 'aces_after', pipeline: 'aces', variant: 'after', light: 'k1_s1', ueDir: 'ue5_engine_ref', gdDir: 'godot_ue5match_aces_after', modes: MODES },
];

function parseOutput(stdout) {
  const shots = {};
  let summary = null;
  for (const rawLine of stdout.split(/\r?\n/)) {
    const line = rawLine.trim();
    const sm = line.match(
      /^SUMMARY\s+n=(\d+)\s+mean_IoU=([\d.]+)\s+mean_bgDiff=([\d.]+)\s+mean_fgMAE=([\d.]+)\s+mean_allMAE=([\d.]+)\s+mean_dRGB=([\d.]+)\s+mean_dL=([\d.]+)\s+mean_dS=([\d.]+)\s+mean_ang=([\d.]+)deg$/
    );
    if (sm) {
      summary = {
        n: Number(sm[1]),
        iou: Number(sm[2]),
        bgDiff: Number(sm[3]),
        fgMAE: Number(sm[4]),
        allMAE: Number(sm[5]),
        dRGB: Number(sm[6]),
        dL: Number(sm[7]),
        dS: Number(sm[8]),
        ang: Number(sm[9]),
      };
      continue;
    }
    const pm = line.match(
      /^([a-z0-9_]+)\s+\|\s+IoU=([\d.]+)\s+\|\s+bgDiff=([\d.]+)\s+\|\s+fgMAE=([\d.]+)\s+\|\s+allMAE=([\d.]+)\s+\|\s+dRGB=([\d.]+)\s+\|\s+dL=([\d.]+)\s+\|\s+dS=([\d.]+)\s+\|\s+ang=([\d.]+)deg/
    );
    if (pm) {
      shots[pm[1]] = {
        iou: Number(pm[2]),
        bgDiff: Number(pm[3]),
        fgMAE: Number(pm[4]),
        allMAE: Number(pm[5]),
        dRGB: Number(pm[6]),
        dL: Number(pm[7]),
        dS: Number(pm[8]),
        ang: Number(pm[9]),
      };
    }
  }
  return { shots, summary };
}

function avgMetrics(rows) {
  if (!rows.length) return null;
  const keys = ['iou', 'bgDiff', 'fgMAE', 'allMAE', 'dRGB', 'dL', 'dS', 'ang'];
  const out = { n: rows.length };
  for (const k of keys) {
    const sum = rows.reduce((acc, r) => acc + r[k], 0);
    const digits = k === 'ang' ? 1 : 3;
    out[k] = Number((sum / rows.length).toFixed(digits));
  }
  return out;
}

const tmpOut = fs.mkdtempSync(path.join(os.tmpdir(), 'paragon-cmp-metrics-'));
const result = {
  generatedAt: new Date().toISOString(),
  characters: CHARACTERS,
  shots: SHOTS,
  modes: MODES,
  datasets: {},
  availability: {},
};

try {
  for (const ds of DATASETS) {
    result.datasets[ds.id] = {
      pipeline: ds.pipeline,
      variant: ds.variant,
      light: ds.light,
      ueDir: ds.ueDir,
      gdDir: ds.gdDir,
      modes: {},
    };
    result.availability[ds.id] = {};
    for (const mode of ds.modes) {
      const ueSub = ds.light !== 'k1_s1'
        ? path.join(CAPTURES_DIR, ds.ueDir, mode.id)
        : (mode.sub ? path.join(CAPTURES_DIR, ds.ueDir, mode.sub) : path.join(CAPTURES_DIR, ds.ueDir));
      const gdSub = ds.light !== 'k1_s1'
        ? path.join(CAPTURES_DIR, ds.gdDir, mode.id)
        : (mode.sub ? path.join(CAPTURES_DIR, ds.gdDir, mode.sub) : path.join(CAPTURES_DIR, ds.gdDir));
      const outSub = path.join(tmpOut, `${ds.id}_${mode.id}`);
      const avail = {};
      for (const s of SHOTS) {
        const ueFile = path.join(ueSub, `ue5_${s.id}.png`);
        const gdFile = path.join(gdSub, `godot_${s.id}.png`);
        avail[s.id] = {
          ue: fs.existsSync(ueFile),
          gd: fs.existsSync(gdFile),
        };
      }
      result.availability[ds.id][mode.id] = avail;

      const res = spawnSync(
        GODOT_BIN,
        [
          '--headless',
          '--path',
          PROJ_DIR,
          '--script',
          'res://addons/paragon_materials/tools/compare_ue_godot.gd',
          '--',
          '--ue',
          ueSub,
          '--godot',
          gdSub,
          '--out',
          outSub,
        ],
        { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 }
      );
      if (res.status !== 0) {
        throw new Error(`compare_ue_godot failed for ${ds.id}/${mode.id}: exit=${res.status}\n${res.stderr}\n${res.stdout}`);
      }
      const parsed = parseOutput(res.stdout || '');
      if (!parsed.summary || parsed.summary.n !== SHOTS.length) {
        throw new Error(`Unexpected summary for ${ds.id}/${mode.id}: ${JSON.stringify(parsed.summary)}\n${res.stdout}`);
      }
      const fullAssetRows = SHOTS.filter((s) => s.hasUeMaterials).map((s) => parsed.shots[s.id]).filter(Boolean);
      const byChar = {};
      for (const ch of CHARACTERS) {
        const chRows = SHOTS.filter((s) => s.charId === ch.id).map((s) => parsed.shots[s.id]).filter(Boolean);
        byChar[ch.id] = avgMetrics(chRows);
      }
      result.datasets[ds.id].modes[mode.id] = {
        shots: parsed.shots,
        summary: avgMetrics(fullAssetRows),
        summaryAll: parsed.summary,
        byChar,
      };
      const sm = result.datasets[ds.id].modes[mode.id].summary;
      const sa = parsed.summary;
      console.log(
        `${ds.id.padEnd(15)} ${mode.id.padEnd(9)} n=${sm.n}/${sa.n} IoU=${sm.iou.toFixed(3)}(${sa.iou.toFixed(3)}) fgMAE=${sm.fgMAE.toFixed(3)}(${sa.fgMAE.toFixed(3)}) allMAE=${sm.allMAE.toFixed(3)} dRGB=${sm.dRGB.toFixed(3)} dL=${sm.dL.toFixed(3)} dS=${sm.dS.toFixed(3)} ang=${sm.ang.toFixed(1)}deg`
      );
    }
  }
  fs.writeFileSync(OUT_FILE, JSON.stringify(result, null, 2) + '\n', 'utf8');
  console.log(`WROTE ${OUT_FILE}`);
} finally {
  fs.rmSync(tmpOut, { recursive: true, force: true });
}
