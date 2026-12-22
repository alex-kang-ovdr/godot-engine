import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '../..');
const EXP_DIR = path.join(REPO_ROOT, 'hub', 'web', 'user', 'Experiments', 'godot-material-mmd');
const MANIFEST_PATH = path.join(REPO_ROOT, 'hub', 'web', 'user', 'Experiments', 'manifest.json');
const PROJECT_DIR = path.join(REPO_ROOT, 'forge', 'Projects', 'Godot-Material-MMD');

test('godot-material-mmd experiment.json and manifest entry are valid', () => {
  const meta = JSON.parse(fs.readFileSync(path.join(EXP_DIR, 'experiment.json'), 'utf8'));
  assert.equal(meta.category, 'report');
  assert.equal(meta.status, 'active');
  assert.equal(meta.entry, 'index.html');
  assert.equal(meta.thumbnail, 'thumbnail.png');

  const manifest = JSON.parse(fs.readFileSync(MANIFEST_PATH, 'utf8'));
  const entry = manifest.items.find(item => item.slug === 'godot-material-mmd');
  assert.ok(entry, 'godot-material-mmd missing from Experiments manifest.json');
  assert.equal(entry.updatedAt, meta.updatedAt);
  assert.equal(entry.warnings.length, 0);
});

test('parity-report.json proves Pass 3 improvement across 10 characters / 30 shots', () => {
  const report = JSON.parse(fs.readFileSync(path.join(EXP_DIR, 'data', 'parity-report.json'), 'utf8'));
  assert.equal(report.characters.length, 10);
  const p1 = report.passes.pass1;
  const p3 = report.passes.pass3;
  assert.equal(p1.shots.length, 30);
  assert.equal(p3.shots.length, 30);
  assert.ok(p3.summary.mean_fg_mae < p1.summary.mean_fg_mae, 'Pass 3 MAE must improve over Pass 1');
  assert.ok(p3.summary.mean_ssim > p1.summary.mean_ssim, 'Pass 3 SSIM must improve over Pass 1');
  assert.ok(p3.summary.mean_silhouette_iou >= 0.92, 'Pass 3 IoU must be >= 0.92');
});

test('all referenced showcase images and marmoset drop-in slots exist', () => {
  const report = JSON.parse(fs.readFileSync(path.join(EXP_DIR, 'data', 'parity-report.json'), 'utf8'));
  const marmoset = JSON.parse(fs.readFileSync(path.join(EXP_DIR, 'data', 'marmoset-slots.json'), 'utf8'));
  assert.equal(marmoset.totalSlots, 30);
  assert.equal(marmoset.slots.length, 30);
  assert.ok(fs.existsSync(path.join(EXP_DIR, 'thumbnail.png')));
  assert.ok(fs.existsSync(path.join(EXP_DIR, 'shots', 'contact_pass3_vs_blender.webp')));

  for (const c of report.characters) {
    for (const view of ['front', 'face', 'back']) {
      for (const bucket of ['blender', 'godot_pass1', 'godot_final', 'diff']) {
        const p = path.join(EXP_DIR, 'shots', bucket, `${c.slug}_${view}.webp`);
        assert.ok(fs.existsSync(p), `Missing showcase image: ${p}`);
      }
    }
  }
});

test('no copyrighted 3D model binaries exist in repo folders', () => {
  const banned = new Set(['.glb', '.gltf', '.pmx', '.pmd', '.fbx', '.blend']);
  const walk = (dir) => {
    if (!fs.existsSync(dir)) return;
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      if (entry.name === '.godot' || entry.name === 'node_modules') continue;
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(full);
      else assert.ok(!banned.has(path.extname(entry.name).toLowerCase()), `Banned 3D binary in repo: ${full}`);
    }
  };
  walk(PROJECT_DIR);
  walk(EXP_DIR);
});

test('data/metrics.json contains full Paragon matrix proving After improves over Before', () => {
  const metrics = JSON.parse(fs.readFileSync(path.join(EXP_DIR, 'data', 'metrics.json'), 'utf8'));
  const expectedDatasets = [
    'raw_after_k1_s1',
    'raw_after_k1_s0',
    'raw_after_k0_s1',
    'raw_after_k0_s0',
    'raw_before_k1_s1',
    'before_vs_after_k1_s1',
    'agx_after_k1_s1',
    'after_vs_face_toon_k1_s1',
    'blender_vs_face_toon_k1_s1',
  ];
  const expectedModes = ['albedo', 'lighting', 'detail', 'lit'];
  assert.equal(metrics.shotCount, 30);
  for (const ds of expectedDatasets) {
    assert.ok(metrics.datasets[ds], `Missing dataset ${ds}`);
    for (const mode of expectedModes) {
      assert.equal(metrics.datasets[ds].modes[mode].shots.length, 30, `Expected 30 shots in ${ds}.${mode}`);
    }
  }
  const aft = metrics.datasets.raw_after_k1_s1.modes.lit.summary;
  const bef = metrics.datasets.raw_before_k1_s1.modes.lit.summary;
  assert.ok(aft.fgMAE < bef.fgMAE, `After fgMAE (${aft.fgMAE}) must beat Before (${bef.fgMAE})`);
  assert.ok(aft.dRGB < bef.dRGB, `After dRGB (${aft.dRGB}) must beat Before (${bef.dRGB})`);
  assert.ok(aft.hueAng < bef.hueAng, `After hueAng (${aft.hueAng}) must beat Before (${bef.hueAng})`);
  assert.ok(aft.ssim > bef.ssim, `After ssim (${aft.ssim}) must beat Before (${bef.ssim})`);
});

test('all static shots/matrix WebP assets exist', () => {
  const metrics = JSON.parse(fs.readFileSync(path.join(EXP_DIR, 'data', 'metrics.json'), 'utf8'));
  const matrixDir = path.join(EXP_DIR, 'shots', 'matrix');
  const subdirs = [
    'blender/raw/albedo',
    'godot_after/raw/albedo',
    'godot_before/raw/albedo',
    'godot_before/raw/k1_s1/lighting',
    'godot_before/raw/k1_s1/detail',
    'godot_before/raw/k1_s1/lit',
  ];
  for (const side of ['blender', 'godot_after']) {
    for (const combo of ['k1_s1', 'k1_s0', 'k0_s1', 'k0_s0']) {
      for (const mode of ['lighting', 'detail', 'lit']) subdirs.push(`${side}/raw/${combo}/${mode}`);
    }
    for (const mode of ['lighting', 'detail', 'lit']) subdirs.push(`${side}/agx/k1_s1/${mode}`);
  }
  for (const sub of subdirs) {
    for (const c of metrics.characters) {
      for (const view of ['front', 'face', 'back']) {
        const p = path.join(matrixDir, sub, `${c.slug}_${view}.webp`);
        assert.ok(fs.existsSync(p), `Missing matrix WebP: ${p}`);
      }
    }
  }
  for (const c of metrics.characters) {
    for (const view of ['front', 'face', 'back']) {
      const p = path.join(matrixDir, 'godot_face_toon', 'raw', 'k1_s1', 'lit', `${c.slug}_${view}.webp`);
      assert.ok(fs.existsSync(p), `Missing Face+ matrix WebP: ${p}`);
    }
  }
});

test('compare_viewer/serve.mjs serves live assets and blocks path traversal', async (t) => {
  const modPath = path.join(PROJECT_DIR, 'tools', 'compare_viewer', 'serve.mjs');
  const { createCompareServer } = await import(`file:///${modPath.replace(/\\/g, '/')}`);
  const capturesDir = path.join(process.env.MMD_ASSETS_ROOT || 'D:\\Github\\output\\godot-material-mmd', 'captures');
  const hasCaptures = fs.existsSync(path.join(capturesDir, 'metrics.json'));
  const srv = createCompareServer({ capturesDir });
  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => srv.close(resolve)));
  const port = srv.address().port;
  const base = `http://127.0.0.1:${port}`;

  for (const route of ['/', '/app.js', '/style.css', '/api/health']) {
    const res = await fetch(base + route);
    assert.equal(res.status, 200, `Expected 200 for ${route}`);
  }
  const trav = await fetch(`${base}/captures/../shot_spec.json`);
  assert.equal(trav.status, 404, 'Path traversal must return 404');
  const travEnc = await fetch(`${base}/captures/%2e%2e/shot_spec.json`);
  assert.equal(travEnc.status, 404, 'Encoded path traversal must return 404');

  if (hasCaptures) {
    const mRes = await fetch(`${base}/metrics.json`);
    assert.equal(mRes.status, 200);
    const pngRes = await fetch(`${base}/captures/blender/raw/k1_s1/lit/furina_face.png`);
    assert.equal(pngRes.status, 200);
  }
});
