import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {stripDevOnly} from '../tools/strip_dev_only.mjs';

test('rejects missing, unmatched, nested and leaked editor blocks', () => {
  const start = '// DEV_ONLY_BEGIN\n', end = '// DEV_ONLY_END\n';
  for (const text of ['', end, start, start+start+end+end, start+end+'graph_open'])
    assert.throws(()=>stripDevOnly(text,'fixture'));
});

test('public controller retains playback and read-only profile loading', () => {
  const release = name => {
    const src = readFileSync(new URL('../demo/cutting_mobile/'+name,import.meta.url),'utf8');
    return stripDevOnly(src,name);
  };
  const html = release('index.html'), bridge = release('bridge.js'), gd = release('main.gd');
  for (const match of html.matchAll(/<script>([\s\S]*?)<\/script>/g)) new Function(match[1]);
  new Function(bridge);
  assert.match(html,/gizmo-view-mode/);
  assert.doesNotMatch(html,/physics-toggles|hair-physics|tie-physics|EzCloth 60Hz/);
  assert.match(bridge,/loadWalk/);
  assert.match(bridge,/loadGraphs/);
  assert.match(gd,/"view_mode":/);
  assert.match(gd,/"cloth_slomo"/);
  assert.doesNotMatch(gd,/graph_editing|walk_params|soft_stats|ez_fixed_pct_set|ez_standard_set/);
});

test('public suit keeps the spherical response without region editing', () => {
  const source = readFileSync(new URL('../scripts/suit_tear.gdshader',import.meta.url),'utf8');
  assert.match(source,/landing_preview/);
  const shader = stripDevOnly(source,'suit_tear.gdshader');
  assert.doesNotMatch(shader,/landing_preview|landing_weight|DEV_ONLY/);
  assert.match(shader,/msd_regions\(rest, landing_hip_region, landing_thigh_region,\s*hip_wave, thigh_wave,/);
});

test('both materials resolve the same standalone deformation library', () => {
  const root = 'res://addons/playforge_material_deform/shaders/';
  const growth = 'res://scripts/repair_growth.gdshaderinc';
  function dependencies(material) {
    const seen = new Set();
    function visit(src) {
      for (const [,path] of src.matchAll(/^\s*#include "([^"]+)"/gm)) {
        if (seen.has(path)) continue;
        if (path === growth && material === 'shogun') {
          const include = readFileSync(new URL('../'+path.slice(6), import.meta.url),'utf8');
          assert.match(include,/uniform float growth_clock/);
          assert.match(include,/varying float growth_depth/);
          assert.ok(readFileSync(new URL('../tools/build_cutting_web.ps1', import.meta.url),'utf8').includes(path.slice(6)));
          seen.add(path);
          continue;
        }
        assert.ok(path.startsWith(root), path);
        seen.add(path);
        const code = readFileSync(new URL('../../../../rendering/'+path.slice(6), import.meta.url),'utf8');
        assert.doesNotMatch(code,/landing_|shogun|tachy|\bsampler2D\b|DEV_ONLY/);
        visit(code);
      }
    }
    visit(readFileSync(new URL('../scripts/'+material+'_tear.gdshader',import.meta.url),'utf8'));
    return seen;
  }
  const shared = ['interaction','damage','noise','wetness','limits','quality'];
  const modules = names => new Set(names.map(name=>root+name+'.gdshaderinc'));
  assert.deepEqual(dependencies('shogun'), modules(shared).add(growth));
  assert.deepEqual(dependencies('suit'), modules([...shared,'regions','surface']));
});
