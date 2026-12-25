import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const PROJECT_DIR = path.resolve(__dirname, '..');
const EXP_DIR = path.join(PROJECT_DIR, 'web');
const MOTION_STUDIO_EZCLOTH_DIR = path.resolve(PROJECT_DIR, '..', 'motion_studio', 'addons', 'motion_studio_ezcloth');

test('web/experiment.json metadata is valid', () => {
  const meta = JSON.parse(fs.readFileSync(path.join(EXP_DIR, 'experiment.json'), 'utf8'));
  assert.equal(meta.category, 'report');
  assert.equal(meta.status, 'active');
  assert.equal(meta.entry, 'index.html');
  assert.equal(meta.thumbnail, 'thumbnail.png');
  assert.ok(meta.title && meta.updatedAt);
});

test('shared motion_studio_ezcloth GDExtension and export paths use engine-relative layout', () => {
  const gdext = fs.readFileSync(path.join(PROJECT_DIR, 'addons', 'playforge_material_mmd', 'playforge_material_mmd.gdextension'), 'utf8');
  assert.match(gdext, /windows\.x86_64\s*=\s*"res:\/\/addons\/playforge_material_mmd\/bin\/ezcloth\.dll"/);
  assert.match(gdext, /web\.wasm32\s*=\s*"res:\/\/addons\/playforge_material_mmd\/bin\/ezcloth\.wasm"/);

  const syncPy = fs.readFileSync(path.join(PROJECT_DIR, 'tools', 'sync_ezcloth_extension.py'), 'utf8');
  assert.match(syncPy, /"motion_studio"/);
  assert.match(syncPy, /"motion_studio_ezcloth"/);
  assert.ok(fs.existsSync(path.join(MOTION_STUDIO_EZCLOTH_DIR, 'native', 'extension.cpp')), 'Missing shared motion_studio_ezcloth native/extension.cpp');

  const preset = fs.readFileSync(path.join(PROJECT_DIR, 'export_presets.cfg'), 'utf8');
  assert.match(preset, /variant\/extensions_support=true/);
  assert.match(preset, /export_path="web\/godot-web\/mmd_web\.html"/);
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
  assert.equal(metrics.shotCount, metrics.characters.length * 3);
  assert.ok(metrics.characters.length >= 16, `Expected >= 16 characters, got ${metrics.characters.length}`);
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
      if ((c.slug === 'nocturne' || c.staticScope === 'lit_only') && !['blender/raw/k1_s1/lit', 'godot_after/raw/k1_s1/lit'].includes(sub)) continue;
      for (const view of ['front', 'face', 'back']) {
        const p = path.join(matrixDir, sub, `${c.slug}_${view}.webp`);
        assert.ok(fs.existsSync(p), `Missing matrix WebP: ${p}`);
      }
    }
  }
  for (const c of metrics.characters) {
    if (c.slug === 'nocturne' || c.staticScope === 'lit_only') continue;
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

test('compare_viewer/serve.mjs proxies /api/godot/health and /api/godot/render cleanly', async (t) => {
  const modPath = path.join(PROJECT_DIR, 'tools', 'compare_viewer', 'serve.mjs');
  const { createCompareServer } = await import(`file:///${modPath.replace(/\\/g, '/')}`);

  // 1) Offline Godot daemon returns 503 JSON without crashing.
  const offlineSrv = createCompareServer({ godotPort: 1 });
  await new Promise((resolve) => offlineSrv.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => offlineSrv.close(resolve)));
  const offBase = `http://127.0.0.1:${offlineSrv.address().port}`;
  const offHealth = await fetch(`${offBase}/api/godot/health`);
  assert.equal(offHealth.status, 503);
  const offHealthJson = await offHealth.json();
  assert.equal(offHealthJson.ok, false);
  const offRender = await fetch(`${offBase}/api/godot/render?slug=furina&view=face`);
  assert.equal(offRender.status, 503);

  // 2) Online mock Godot daemon proxies health, query string, bytes, and X-Render-Ms.
  let lastReqUrl = '';
  const mockBytes = Buffer.from([0x52, 0x49, 0x46, 0x46, 0x01, 0x02, 0x03, 0x04]);
  const mockGodot = http.createServer((req, res) => {
    lastReqUrl = req.url || '';
    if (lastReqUrl === '/health') {
      const body = Buffer.from(JSON.stringify({ ok: true, engine: 'mock-godot' }));
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': body.length });
      res.end(body);
      return;
    }
    if (lastReqUrl.startsWith('/render?')) {
      res.writeHead(200, {
        'Content-Type': 'image/webp',
        'Content-Length': mockBytes.length,
        'X-Render-Ms': '42',
        'X-Godot-Slug': 'furina',
      });
      res.end(mockBytes);
      return;
    }
    res.writeHead(404);
    res.end();
  });
  await new Promise((resolve) => mockGodot.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => mockGodot.close(resolve)));

  const proxySrv = createCompareServer({ godotPort: mockGodot.address().port });
  await new Promise((resolve) => proxySrv.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => proxySrv.close(resolve)));
  const proxyBase = `http://127.0.0.1:${proxySrv.address().port}`;

  const hRes = await fetch(`${proxyBase}/api/godot/health`);
  assert.equal(hRes.status, 200);
  const hj = await hRes.json();
  assert.equal(hj.ok, true);
  assert.equal(hj.engine, 'mock-godot');

  const rRes = await fetch(`${proxyBase}/api/godot/render?slug=furina&view=face&ft_preset=1&fmt=webp`);
  assert.equal(rRes.status, 200);
  assert.equal(rRes.headers.get('content-type'), 'image/webp');
  assert.equal(rRes.headers.get('x-render-ms'), '42');
  assert.equal(rRes.headers.get('x-godot-slug'), 'furina');
  assert.equal(rRes.headers.get('cache-control'), 'no-store');
  assert.equal(lastReqUrl, '/render?slug=furina&view=face&ft_preset=1&fmt=webp');
  const got = Buffer.from(await rRes.arrayBuffer());
  assert.deepEqual(got, mockBytes);
});

test('compare_viewer/serve.mjs proxies /api/blender/health and /api/blender/render cleanly', async (t) => {
  const modPath = path.join(PROJECT_DIR, 'tools', 'compare_viewer', 'serve.mjs');
  const { createCompareServer } = await import(`file:///${modPath.replace(/\\/g, '/')}`);

  // 1) Offline Blender daemon returns 503 JSON without crashing.
  const offlineSrv = createCompareServer({ blenderPort: 1 });
  await new Promise((resolve) => offlineSrv.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => offlineSrv.close(resolve)));
  const offBase = `http://127.0.0.1:${offlineSrv.address().port}`;
  const offHealth = await fetch(`${offBase}/api/blender/health`);
  assert.equal(offHealth.status, 503);
  const offHealthJson = await offHealth.json();
  assert.equal(offHealthJson.ok, false);
  const offRender = await fetch(`${offBase}/api/blender/render?slug=furina&view=face`);
  assert.equal(offRender.status, 503);

  // 2) Online mock Blender daemon proxies health, query string, bytes, X-Render-Ms, X-Blender-Slug.
  let lastReqUrl = '';
  const mockBytes = Buffer.from([0x52, 0x49, 0x46, 0x46, 0x11, 0x22, 0x33, 0x44]);
  const mockBlender = http.createServer((req, res) => {
    lastReqUrl = req.url || '';
    if (lastReqUrl === '/health') {
      const body = Buffer.from(JSON.stringify({ ok: true, engine: 'mock-blender' }));
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': body.length });
      res.end(body);
      return;
    }
    if (lastReqUrl.startsWith('/render?')) {
      res.writeHead(200, {
        'Content-Type': 'image/webp',
        'Content-Length': mockBytes.length,
        'X-Render-Ms': '310',
        'X-Blender-Slug': 'furina',
      });
      res.end(mockBytes);
      return;
    }
    res.writeHead(404);
    res.end();
  });
  await new Promise((resolve) => mockBlender.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => mockBlender.close(resolve)));

  const proxySrv = createCompareServer({ blenderPort: mockBlender.address().port });
  await new Promise((resolve) => proxySrv.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => proxySrv.close(resolve)));
  const proxyBase = `http://127.0.0.1:${proxySrv.address().port}`;

  const hRes = await fetch(`${proxyBase}/api/blender/health`);
  assert.equal(hRes.status, 200);
  const hj = await hRes.json();
  assert.equal(hj.ok, true);
  assert.equal(hj.engine, 'mock-blender');

  const rRes = await fetch(`${proxyBase}/api/blender/render?slug=furina&view=face&key_yaw_deg=65&bl_look=agx_punchy&fmt=webp`);
  assert.equal(rRes.status, 200);
  assert.equal(rRes.headers.get('content-type'), 'image/webp');
  assert.equal(rRes.headers.get('x-render-ms'), '310');
  assert.equal(rRes.headers.get('x-blender-slug'), 'furina');
  assert.equal(rRes.headers.get('cache-control'), 'no-store');
  assert.equal(lastReqUrl, '/render?slug=furina&view=face&key_yaw_deg=65&bl_look=agx_punchy&fmt=webp');
  const got = Buffer.from(await rRes.arrayBuffer());
  assert.deepEqual(got, mockBytes);
});

test('compare_viewer/serve.mjs serves .wasm MIME and guards /api/web-assets/', async (t) => {
  const os = await import('node:os');
  const tmpAssets = fs.mkdtempSync(path.join(os.tmpdir(), 'mmd-assets-test-'));
  t.after(() => fs.rmSync(tmpAssets, { recursive: true, force: true }));
  fs.writeFileSync(path.join(tmpAssets, 'shot_spec.json'), '{}', 'utf8');
  fs.writeFileSync(path.join(tmpAssets, 'secret.blend'), 'blend-data', 'utf8');
  fs.mkdirSync(path.join(tmpAssets, 'assets', 'demo'), { recursive: true });
  fs.writeFileSync(path.join(tmpAssets, 'assets', 'demo', 'demo.glb'), Buffer.from('glTF'));

  const tmpFrontend = fs.mkdtempSync(path.join(os.tmpdir(), 'mmd-front-test-'));
  t.after(() => fs.rmSync(tmpFrontend, { recursive: true, force: true }));
  fs.writeFileSync(path.join(tmpFrontend, 'index.html'), '<html></html>', 'utf8');
  fs.writeFileSync(path.join(tmpFrontend, 'test.wasm'), Buffer.from([0x00, 0x61, 0x73, 0x6d]));

  const modPath = path.join(PROJECT_DIR, 'tools', 'compare_viewer', 'serve.mjs');
  const { createCompareServer } = await import(`file:///${modPath.replace(/\\/g, '/')}`);
  const srv = createCompareServer({ assetsRoot: tmpAssets, frontendDir: tmpFrontend });
  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => srv.close(resolve)));
  const base = `http://127.0.0.1:${srv.address().port}`;

  const hRes = await fetch(`${base}/api/health`);
  const hj = await hRes.json();
  assert.equal(hj.webAssetsAvailable, true);

  const wasmRes = await fetch(`${base}/test.wasm`);
  assert.equal(wasmRes.status, 200);
  assert.equal(wasmRes.headers.get('content-type'), 'application/wasm');

  const glbRes = await fetch(`${base}/api/web-assets/assets/demo/demo.glb`);
  assert.equal(glbRes.status, 200);
  assert.equal(glbRes.headers.get('content-type'), 'model/gltf-binary');

  const blendRes = await fetch(`${base}/api/web-assets/secret.blend`);
  assert.equal(blendRes.status, 404);

  const travRes = await fetch(`${base}/api/web-assets/../shot_spec.json`);
  assert.equal(travRes.status, 404);

  const encTravRes = await fetch(`${base}/api/web-assets/%2e%2e/shot_spec.json`);
  assert.equal(encTravRes.status, 404);
});
