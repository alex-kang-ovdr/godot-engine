import assert from 'node:assert/strict';
import { mkdtempSync, writeFileSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { once } from 'node:events';
import { createServer, request as httpRequest } from 'node:http';
import { after, before, test } from 'node:test';
import { handleProfile, readProfile } from '../tools/cutting_profile.mjs';

let directory;
let file;
let server;
let base;

before(async () => {
  directory = mkdtempSync(join(tmpdir(), 'cutting-profile-'));
  file = join(directory, 'profile.json');
  server = createServer((req, res) => {
    if (!handleProfile(req, res, file)) {
      res.writeHead(404).end();
    }
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  server.close();
  await once(server, 'close');
  rmSync(directory, { recursive: true, force: true });
});

async function post(body, extraHeaders = {}) {
  return fetch(`${base}/api/cutting-profile`, {
    method: 'POST',
    headers: {
      origin: base,
      'content-type': 'application/json',
      ...extraHeaders,
    },
    body: JSON.stringify(body),
  });
}

const walk = { enabled: true, values: [1, 1, 1, 0, 1.25, 0.75, 2, 2, 0.5] };
const newWalk = {
  parts: 0,
  hip: { values: [1, 1, 1, 0, 1.25, 0.75, 2, 2, 0.5], offset: [-10, 0, 10], range: 0.5 },
  thigh: { values: [1, 1, 1, 0, 1.25, 0.75, 2, 2, 0.5], offset: [0.25, -0.25, 1], range: 1.5 },
};
const curve = { points: [{ x: 0, y: 1 }, { x: 0.5, y: 0.6 }, { x: 1, y: 0.2 }] };

test('GET returns empty profile when file is missing', async () => {
  assert.deepEqual(readProfile(file), {});
  const response = await fetch(`${base}/api/cutting-profile`);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {});
});

test('POST merges valid walk and sparse role graph overrides', async () => {
  const walkResponse = await post({ walk });
  assert.equal(walkResponse.status, 200);
  assert.deepEqual((await walkResponse.json()).walk, walk);

  assert.equal((await post({ role: 'tachy', graphs: { fringe: { standard: 0.51 } } })).status, 400);
  assert.equal((await post({ role: 'eve', graphs: { chest: { wind_scale: 2.01 } } })).status, 400);
  assert.equal((await post({ role: 'eve', graphs: { hair: { reference_mode: 'rest' } } })).status, 400);
  assert.equal((await post({ role: 'eve', graphs: { chest: { reference_mode: 'world' } } })).status, 400);
  assert.equal((await post({role:'eve',graphs:{hair:{use_rest_pos:true}}})).status,400);
  assert.equal((await post({role:'eve',graphs:{chest:{use_rest_pos:1}}})).status,400);
  const graphOverride = { fringe: { wind_scale: 1.35, standard: 0.51 }, chest: { wind_scale: 0, standard: 0.17, use_rest_pos:true, reference_mode: 'rest', bone: { enabled:false, stiffness:0.05, sync:1.2 } }, hair: { base: curve, standard: 0.37 }, tie: { min_normal: false, bend_enabled: false, standard_enabled: false, stretch_enabled: false, ref_enabled: false, volume_enabled: true, volume: 0.43 } };
  const graphResponse = await post({ role: 'eve', graphs: graphOverride });
  assert.equal(graphResponse.status, 200);
  const merged = await graphResponse.json();
  assert.deepEqual(merged.walk, walk);
  assert.deepEqual(merged.graphs.eve, graphOverride);
  assert.deepEqual(readProfile(file), merged);
  assert.deepEqual(JSON.parse(readFileSync(file, 'utf8')), merged);
});

test('POST accepts and roundtrips the segmented walk format alongside legacy walk data', async () => {
  const response = await post({ walk: newWalk });
  assert.equal(response.status, 200);
  assert.deepEqual((await response.json()).walk, newWalk);
  assert.deepEqual(readProfile(file).walk, newWalk);

  const legacyResponse = await post({ walk });
  assert.equal(legacyResponse.status, 200);
  assert.deepEqual((await legacyResponse.json()).walk, walk);
  assert.deepEqual(readProfile(file).walk, walk);
});

test('rejects cross-origin, non JSON, invalid values, arbitrary fields and oversized bodies', async () => {
  assert.equal((await post({ walk }, { origin: 'http://attacker.invalid' })).status, 403);
  assert.equal((await post({ walk }, { 'content-type': 'text/plain' })).status, 415);
  assert.equal((await post({ walk: { ...walk, values: [1, 1, 1, 1, 1, 1, 1, 1, 3] } })).status, 400);
  assert.equal((await post({ walk: { ...newWalk, parts: 4 } })).status, 400);
  assert.equal((await post({ walk: { ...newWalk, parts: 1.5 } })).status, 400);
  assert.equal((await post({ walk: { ...newWalk, enabled: true } })).status, 400);
  assert.equal((await post({ walk: { ...newWalk, hip: { ...newWalk.hip, offset: [0, 11, 0] } } })).status, 400);
  assert.equal((await post({ walk: { ...newWalk, thigh: { ...newWalk.thigh, range: 1.51 } } })).status, 400);
  assert.equal((await post({ walk: { ...newWalk, hip: { ...newWalk.hip, extra: true } } })).status, 400);
  assert.equal((await post({ role: 'eve', graphs: { hair: { base: { ...curve, points: [{ x: 0, y: 0 }, { x: 1, y: 1 }] } } } })).status, 400);
  assert.equal((await post({ role: 'eve', graphs: { hair: { base: { points: curve.points }, path: 'C:/secret' } } })).status, 400);
  const large = await fetch(`${base}/api/cutting-profile`, {
    method: 'POST',
    headers: { origin: base, 'content-type': 'application/json' },
    body: JSON.stringify({ padding: 'x'.repeat(70 * 1024) }),
  });
  assert.equal(large.status, 413);
});

test('readProfile fails closed on invalid stored data', async () => {
  const { writeFileSync } = await import('node:fs');
  writeFileSync(file, JSON.stringify({ walk: { enabled: true, values: [9] } }));
  assert.throws(() => readProfile(file), /Invalid cutting profile data/);
  const response = await fetch(`${base}/api/cutting-profile`);
  assert.equal(response.status, 500);
  assert.deepEqual(await response.json(), { error: 'invalid_profile_file' });
});

test('accepts an HTTPS Cloudflare origin forwarded to the local HTTP backend', async () => {
  rmSync(file, { force: true });
  const response = await new Promise((resolve, reject) => {
    const body = JSON.stringify({ walk });
    const req = httpRequest(`${base}/api/cutting-profile`, {
      method: 'POST',
      headers: {
        host: 'sample.trycloudflare.com',
        origin: 'https://sample.trycloudflare.com',
        'x-forwarded-proto': 'https',
        'content-type': 'application/json',
        'content-length': Buffer.byteLength(body),
      },
    }, res => {
      const chunks = [];
      res.on('data', chunk => chunks.push(chunk));
      res.on('end', () => resolve({ status: res.statusCode, json: () => JSON.parse(Buffer.concat(chunks).toString()) }));
    });
    req.on('error', reject);
    req.end(body);
  });
  assert.equal(response.status, 200);
  assert.deepEqual(response.json().walk, walk);
});

test('handler leaves other routes to the caller', () => {
  let wrote = false;
  const req = { url: '/api/other', method: 'GET', headers: {}, socket: {} };
  const res = { writeHead() { wrote = true; }, end() { wrote = true; } };
  assert.equal(handleProfile(req, res, file), false);
  assert.equal(wrote, false);
});

test('collision tab saves independent shape IDs and binary particle masks', async () => {
  const contact = {radius:[0,0.3,2.1,5],use:[1,0,1,0]};
  const chest = {contact,colliders:{bone:[0,1,4],cloth:[2,3,5]}};
  const submit = () => post({role:'eve',graphs:{chest}});
  assert.equal((await submit()).status,200);
  assert.deepEqual(readProfile(file).graphs.eve.chest,chest);
  contact.use[2]=0.5;
  assert.equal((await submit()).status,400);
  assert.equal(readProfile(file).graphs.eve.chest.contact.use[2],1);
});

test('contact depths are ordered, masks are binary and iteration counts are bounded', async () => {
  const contact={depth:[0,.1,.3,.6,1],radius:[0,.2,.5,.6,1],use:[1,1,0,0,1]};
  const tie={contact,standard_iterations:3,volume_iterations:2};
  const submit=()=>post({role:'eve',graphs:{tie}});
  assert.equal((await submit()).status,200);
  assert.deepEqual(readProfile(file).graphs.eve.tie,tie);
  for(const n of [0,1.5,4,9]) {
    tie.standard_iterations=n;
    assert.equal((await submit()).status,400);
  }
  tie.standard_iterations=2;
  contact.useDepth=[0,.2,.7,1];
  assert.equal((await submit()).status,400);
  contact.use=[0,1,1,0];
  assert.equal((await submit()).status,200);
  assert.deepEqual(readProfile(file).graphs.eve.tie,tie);
  contact.depth[2]=.1;
  assert.equal((await submit()).status,400);
});

test('fixed range uses a single authored unit and excludes derived display lengths', async () => {
  const submit = tie => post({role:'eve', graphs:{tie}});
  assert.equal((await submit({fixed_cm:3.5})).status, 200);
  assert.deepEqual(readProfile(file).graphs.eve.tie, {fixed_cm:3.5});
  for (const bad of [{fixed_cm:-1},{fixed_cm:1001},{fixed_cm:4,fixed_pct:10},{fixed_span_cm:25}])
    assert.equal((await submit(bad)).status, 400);
  assert.equal((await submit({fixed_pct:25})).status, 200);
});

test('fixed range saves together with the active VCP selection and collider layout', async () => {
  const tie = {fixed_cm:3.5, virtual_collision_mode:0, colliders:{layout:2,cloth:[0,3],vcp:[3]}};
  const submit = () => post({role:'eve', graphs:{tie}});
  assert.equal((await submit()).status,200);
  assert.deepEqual(readProfile(file).graphs.eve.tie, tie);
  tie.colliders.vcp = [3,3];
  assert.equal((await submit()).status,400);
  tie.colliders.vcp = [];
  tie.virtual_collision_mode = 3;
  assert.equal((await submit()).status,400);
});

test('spring passes round trip and prior selector values migrate on read', async () => {
  const tie = {standard_iterations:1,stretch_iterations:2,ref_iterations:3,bend_enabled:false,volume_iterations:3};
  assert.equal((await post({role:'eve',graphs:{tie}})).status,200);
  assert.deepEqual(readProfile(file).graphs.eve.tie,tie);
  for (const key of ['stretch','ref','bend','volume','standard']) {
    assert.equal((await post({role:'eve',graphs:{tie:{[key+'_iterations']:4}}})).status,400);
  }
  const legacy = join(directory,'legacy-passes.json');
  writeFileSync(legacy,JSON.stringify({graphs:{eve:{tie:{volume_enabled:false,volume_iterations:5,standard_iterations:8}}}}));
  assert.deepEqual(readProfile(legacy).graphs.eve.tie,{volume_enabled:false,volume_iterations:3,standard_iterations:3});
});

test('Shogun chest Cloth profile persists only supported tuning data', async () => {
  const chest = {standard:0.31, volume_enabled:true, volume_iterations:2, reference_pose:curve};
  assert.equal((await post({role:'shogun',graphs:{chest}})).status,200);
  assert.deepEqual(readProfile(file).graphs.shogun.chest, chest);
  assert.equal((await post({role:'shogun',graphs:{chest:{preview:true}}})).status,400);
});
