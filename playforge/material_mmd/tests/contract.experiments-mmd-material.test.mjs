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
