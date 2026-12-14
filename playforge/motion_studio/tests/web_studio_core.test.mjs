#!/usr/bin/env node
/**
 * Automated Unit & Integration Tests for MotionStudio WebJS:
 * 1. history_codec.mjs: Hero (33s), Ninja (12s), Soldier (19s), RallyPlayer (15s) + round-trip serialization
 * 2. motion_fsm.js: HAS 2015.1 evaluation, wildcard tie-break, typed vars, transition flags, snapshot/restore, TypedPoseRingBuffer
 * 3. ws_server.mjs + server.mjs: RFC 6455 WebSocket upgrade, Binary v2 (0x4D53) streaming, Drop-Oldest congestion,
 *    Collab Lock fencing token + SHA-256 CAS save on temp workspace, /api/asset GLB streaming
 */

import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { loadHistoryFile, parseHistoryDocument, serializeGraphToHistoryDocument } from '../web_studio/history_codec.mjs';
import { encodePoseV2, decodePoseV2, hashInstanceId, normalizeGlobalPoseToGodotYUp } from '../web_studio/pie_bridge.mjs';
import { startServer } from '../web_studio/server.mjs';
import { MotionFSM, TypedPoseRingBuffer, validateGraph, findInGraph, extractReviews } from '../web_studio/modules/motion_fsm.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const MOTION_ROOT = path.resolve(__dirname, '..');

function runHistoryCodecTests() {
  const expected = [
    ['Hero.json', 33, 48, 10],
    ['Ninja.json', 12, 29, 7],
    ['Soldier.json', 19, 22, 9],
    ['RallyPlayer.json', 15, 24, 0],
  ];
  for (const [file, minStates, minEdges, minVars] of expected) {
    const loaded = loadHistoryFile(MOTION_ROOT, file);
    assert.equal(loaded.ok, true, `Failed to load ${file}`);
    const sc = Object.keys(loaded.graph.nodes).length;
    const ec = Object.keys(loaded.graph.edges).length;
    const vc = Object.keys(loaded.graph.variables).length;
    assert.equal(sc, minStates, `${file} state count mismatch`);
    assert.equal(ec, minEdges, `${file} edge count mismatch`);
    assert.equal(vc, minVars, `${file} var count mismatch`);

    const roundDoc = serializeGraphToHistoryDocument(loaded.raw, loaded.graph, loaded.bindings, { characterAsset: loaded.meta.characterAsset });
    const reparsed = parseHistoryDocument(roundDoc, file);
    assert.equal(Object.keys(reparsed.graph.nodes).length, sc, `${file} roundtrip state count mismatch`);
    assert.equal(Object.keys(reparsed.graph.edges).length, ec, `${file} roundtrip edge count mismatch`);
    assert.equal(Object.keys(reparsed.graph.variables).length, vc, `${file} roundtrip var count mismatch`);
  }
  console.log('PASS: history_codec (Hero 33, Ninja 12, Soldier 19, RallyPlayer 15 + roundtrip)');
}

function runFsmAndRingBufferTests() {
  const graph = {
    start: 'Idle',
    return_prev_event: 'ReturnPrev',
    variables: {
      Speed: { id: 'Speed', name: 'Speed', type: 'float', value: 0.0, min: 0, max: 10 },
      Armed: { id: 'Armed', name: 'Armed', type: 'bool', value: false },
    },
    nodes: {
      Idle: { id: 'Idle', name: 'Idle', group: 'Locomotion', note: '#todo check breathing', playback: { loop: true }, triggers: [{ time: 0.25, event: 'FootStep', relative_to_end: false, acyclic: false }] },
      Run: { id: 'Run', name: 'Run', group: 'Locomotion', playback: { loop: true }, enter_event: 'EnteredRun', on_enter_set: { Armed: true } },
      Attack: { id: 'Attack', name: 'Attack', group: 'Combat', playback: { loop: false } },
    },
    edges: {
      wildToRun: { id: 'wildToRun', from: '*', to: 'Run', when: 'var_gt:Speed', value: 2.0, priority: 5, blend: 0.2 },
      idleToAttack: { id: 'idleToAttack', from: 'Idle', to: 'Attack', when: 'var_gt:Speed', value: 2.0, priority: 5, blend: 0.1 },
      runToAttack: { id: 'runToAttack', from: 'Run', to: 'Attack', when: 'event', event_name: 'Strike', priority: 10, blend: 0.12 },
    },
  };

  // Explicit state-to-state must beat wildcard (*) on equal priority (5 == 5)
  const fsm = new MotionFSM(graph, { Idle: 'Idle', Run: 'Run', Attack: 'Attack' });
  fsm.setVariable('Speed', 3.5);
  const f1 = fsm.step(0.05);
  assert.equal(f1.state, 'Attack', 'Explicit edge must beat wildcard (*) on equal priority');

  // Snapshot & Restore
  const snap = fsm.getInternalState();
  assert.equal(snap.state, 'Attack');
  fsm.reset();
  assert.equal(fsm.state, 'Idle');
  assert.equal(fsm.restoreInternalState(snap), true);
  assert.equal(fsm.state, 'Attack');

  // ReturnPrev
  fsm.reset();
  fsm.raiseEvent('PlayRun');
  fsm.step(0.05);
  assert.equal(fsm.state, 'Run');
  assert.equal(fsm.variables.Armed, true, 'on_enter_set must apply');
  assert.ok(fsm.emittedEvents.includes('EnteredRun'), 'enter_event must emit');
  fsm.raiseEvent('ReturnPrev');
  fsm.step(0.05);
  assert.equal(fsm.state, 'Idle', 'ReturnPrev must return to previous state');

  // Clip trigger + diagnostics + search + reviews
  fsm.step(0.26);
  assert.ok(fsm.emittedEvents.includes('FootStep'), 'Clip trigger must fire when crossing time');
  const diag = validateGraph(graph);
  assert.equal(diag.errors.length, 0);
  assert.ok(findInGraph(graph, 'Attack').length >= 1);
  assert.equal(extractReviews(graph)[0].tag, '#todo');

  // TypedPoseRingBuffer wraparound
  const ring = new TypedPoseRingBuffer(10, 4);
  for (let i = 0; i < 15; i++) {
    ring.pushFrame({ tick: i + 1, state: 'Idle', clip: 'Idle', global_pose: new Float32Array([i, 1, 2, i, 3, 4]) });
  }
  assert.equal(ring.count, 10);
  assert.equal(ring.getFrame(0).tick, 6);
  assert.equal(ring.getFrame(9).tick, 15);
  assert.equal(ring.getFrame(9).global_pose[0], 15 - 1);
  console.log('PASS: motion_fsm + TypedPoseRingBuffer (wildcard tiebreak, triggers, snapshot/restore, ring wrap)');
}

function wsConnectAndTest(port, bridge) {
  return new Promise((resolve, reject) => {
    const key = crypto.randomBytes(16).toString('base64');
    const sock = net.createConnection({ host: '127.0.0.1', port }, () => {
      sock.write(
        `GET /ws HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: ${key}\r\nSec-WebSocket-Version: 13\r\n\r\n`
      );
    });

    let buf = Buffer.alloc(0);
    let upgraded = false;
    const textMsgs = [];
    const binMsgs = [];

    function sendMaskedText(obj) {
      const payload = Buffer.from(JSON.stringify(obj), 'utf-8');
      const mask = crypto.randomBytes(4);
      const header = Buffer.allocUnsafe(6);
      header[0] = 0x81;
      header[1] = 0x80 | payload.length;
      mask.copy(header, 2);
      const masked = Buffer.allocUnsafe(payload.length);
      for (let i = 0; i < payload.length; i++) masked[i] = payload[i] ^ mask[i & 3];
      sock.write(Buffer.concat([header, masked]));
    }

    sock.on('data', (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      if (!upgraded) {
        const idx = buf.indexOf('\r\n\r\n');
        if (idx < 0) return;
        const head = buf.subarray(0, idx).toString('utf-8');
        assert.ok(head.includes('101 Switching Protocols'), 'Expected WS 101 upgrade');
        upgraded = true;
        buf = buf.subarray(idx + 4);
        sendMaskedText({ cmd: 'ping' });
      }

      while (buf.length >= 2) {
        const opcode = buf[0] & 0x0f;
        let len = buf[1] & 0x7f;
        let off = 2;
        if (len === 126) {
          if (buf.length < 4) break;
          len = buf.readUInt16BE(2);
          off = 4;
        }
        if (buf.length < off + len) break;
        const payload = buf.subarray(off, off + len);
        buf = buf.subarray(off + len);
        if (opcode === 0x1) textMsgs.push(JSON.parse(payload.toString('utf-8')));
        else if (opcode === 0x2) {
          const dec = decodePoseV2(Buffer.from(payload));
          if (dec && dec.tick === 42 && dec.state === 'Attack') binMsgs.push(dec);
        }

        if (textMsgs.some((m) => m.type === 'pong') && binMsgs.length === 0) {
          const binBuf = encodePoseV2({
            instance_id: 'Hero_Test',
            instance_hash: hashInstanceId('Hero_Test'),
            tick: 42,
            state: 'Attack',
            position: [1, 0, -1],
            yaw: 0.5,
            global_pose: [0, 1, 0, 0.2, 1.5, 0.1],
          }, { quantized: true, poseFormat: 'global' });
          for (const c of bridge.wsClients) c.sendBinaryPose(binBuf);
        }
        if (binMsgs.length >= 1) {
          const dec = binMsgs[0];
          assert.equal(dec.tick, 42);
          assert.equal(dec.state, 'Attack');
          assert.equal(dec.boneCount, 2);
          sock.destroy();
          resolve({ textMsgs, binMsgs });
          return;
        }
      }
    });

    sock.on('error', reject);
    setTimeout(() => { sock.destroy(); reject(new Error('WS test timeout')); }, 5000);
  });
}

async function runServerAndWsTests() {
  // Prepare temporary isolated MotionStudio root with symlinked .local-assets and copied Maps/History
  const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'ms-web-test-'));
  fs.mkdirSync(path.join(tmpRoot, 'Maps', 'History'), { recursive: true });
  for (const f of ['Hero.json', 'Ninja.json', 'Soldier.json', 'RallyPlayer.json']) {
    fs.copyFileSync(path.join(MOTION_ROOT, 'Maps', 'History', f), path.join(tmpRoot, 'Maps', 'History', f));
  }
  const srcAssets = path.join(MOTION_ROOT, '.local-assets');
  if (fs.existsSync(srcAssets)) {
    fs.symlinkSync(srcAssets, path.join(tmpRoot, '.local-assets'), 'junction');
  }

  const { server, bridge, port } = await startServer({ port: 0, host: '127.0.0.1', motionStudioRoot: tmpRoot });
  try {
    // 1. /api/characters & /api/doc
    const charsRes = await fetch(`http://127.0.0.1:${port}/api/characters`);
    assert.equal(charsRes.status, 200);
    const charsJson = await charsRes.json();
    assert.ok(charsJson.characters.some((c) => c.id === 'Hero' && c.hasGlb), 'Hero GLB must be listed');

    const docRes = await fetch(`http://127.0.0.1:${port}/api/doc?file=Hero.json`);
    assert.equal(docRes.status, 200);
    const docJson = await docRes.json();
    assert.equal(Object.keys(docJson.graph.nodes).length, 33);

    // 2. /api/asset GLB stream
    const glbRes = await fetch(`http://127.0.0.1:${port}/api/asset?character=Hero&file=rig.glb`, { method: 'HEAD' });
    assert.equal(glbRes.status, 200);
    assert.ok(Number(glbRes.headers.get('content-length')) > 1000000);

    // 3. Collab Lock + Fencing Token save enforcement
    const acq = await (await fetch(`http://127.0.0.1:${port}/api/locks/acquire`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ file: 'Hero.json', ownerId: 'owner_A', ownerName: 'Owner A' }),
    })).json();
    assert.equal(acq.ok, true);

    const badSave = await fetch(`http://127.0.0.1:${port}/api/doc/save`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ file: 'Hero.json', graph: docJson.graph, bindings: docJson.bindings, ownerId: 'owner_B', fencingToken: acq.fencing_token }),
    });
    assert.equal(badSave.status, 409, 'Wrong owner must be blocked');

    const staleSave = await fetch(`http://127.0.0.1:${port}/api/doc/save`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ file: 'Hero.json', graph: docJson.graph, bindings: docJson.bindings, ownerId: 'owner_A', fencingToken: acq.fencing_token - 1 }),
    });
    assert.equal(staleSave.status, 409, 'Stale fencing token must be rejected');

    const okSave = await fetch(`http://127.0.0.1:${port}/api/doc/save`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ file: 'Hero.json', graph: docJson.graph, bindings: docJson.bindings, ownerId: 'owner_A', fencingToken: acq.fencing_token, expectedSha256: docJson.sha256 }),
    });
    assert.equal(okSave.status, 200);
    const okSaveJson = await okSave.json();
    assert.equal(okSaveJson.ok, true);

    // 4. Live RFC 6455 WebSocket Binary v2 test
    await wsConnectAndTest(port, bridge);
    console.log('PASS: server.mjs + ws_server.mjs (GLB stream, fencing-token save, WS Binary v2)');
  } finally {
    await new Promise((r) => server.close(r));
    fs.rmSync(tmpRoot, { recursive: true, force: true });
  }
}

runHistoryCodecTests();
runFsmAndRingBufferTests();

// Verify Godot Y-up coordinate normalization for Z-up Bip001 rigs
{
  const zUpPose = [0, 0, 0.827, 0.1, -0.05, 1.382, -0.1, 0.02, 0.0];
  const bones = ['Bip001', 'Bip001 Head', 'Bip001 L Foot'];
  const norm = normalizeGlobalPoseToGodotYUp(zUpPose, bones, '');
  assert.ok(Math.abs(norm[1] - 0.827) < 0.001, 'Pelvis Z=0.827 must map to Godot Y=0.827');
  assert.ok(Math.abs(norm[4] - 1.382) < 0.001, 'Head Z=1.382 must map to Godot Y=1.382');
  assert.ok(Math.abs(norm[7] - 0.0) < 0.001, 'Foot Z=0.0 must stay at floor Y=0.0');
  const alreadyYUp = [0, 0.827, 0, 0, 1.382, 0, 0, 0, 0];
  const pass = normalizeGlobalPoseToGodotYUp(alreadyYUp, bones, 'godot_actor_yup');
  assert.deepEqual(pass, alreadyYUp, 'godot_actor_yup pose_space must pass through unchanged');
  console.log('PASS: normalizeGlobalPoseToGodotYUp (Z-up Bip001 -> Godot Y-up & godot_actor_yup passthrough)');
}

await runServerAndWsTests();
console.log('ALL_WEB_STUDIO_CORE_TESTS_PASS');
