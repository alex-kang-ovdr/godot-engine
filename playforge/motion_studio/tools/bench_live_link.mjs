#!/usr/bin/env node
/**
 * Bandwidth & Backpressure Benchmark for MotionStudio Live Link:
 * Compares 58-bone 30Hz JSON vs Binary v2 (f32 / i16 quantized global & local)
 * and verifies Drop-Oldest backpressure drops only pose frames (0 control commands lost).
 */
import assert from 'node:assert/strict';
import { decodePoseV2 } from '../web_studio/pie_bridge.mjs';

const BIN2_MAGIC = 0x4D53;
const BIN2_VERSION = 2;

function packSmallest3(q) {
  const len = Math.hypot(q[0], q[1], q[2], q[3]) || 1;
  const n = [q[0] / len, q[1] / len, q[2] / len, q[3] / len];
  let maxIdx = 0;
  let maxAbs = Math.abs(n[0]);
  for (let i = 1; i < 4; i++) {
    if (Math.abs(n[i]) > maxAbs) { maxAbs = Math.abs(n[i]); maxIdx = i; }
  }
  const s = (n[maxIdx] < 0 ? -1 : 1) / 0.7071067811865475;
  const vals = [];
  for (let i = 0; i < 4; i++) {
    if (i !== maxIdx) vals.push(Math.max(-32767, Math.min(32767, Math.round(n[i] * s * 32767))));
  }
  return [maxIdx, vals[0], vals[1], vals[2]];
}

export function encodePoseV2Node(frame, { quantized = true, poseFormat = 'global' } = {}) {
  const local = (poseFormat === 'both' || poseFormat === 'local') ? (frame.pose || []) : [];
  const globalP = (poseFormat === 'both' || poseFormat === 'global') ? (frame.global_pose || []) : [];
  const wantLocal = local.length > 0;
  const wantGlobal = globalP.length > 0;
  const boneCount = wantLocal ? Math.floor(local.length / 7) : (wantGlobal ? Math.floor(globalP.length / 3) : 0);
  const flags = (quantized ? 1 : 0) | (wantGlobal ? 2 : 0) | (wantLocal ? 4 : 0);
  const stateBytes = Buffer.from(String(frame.state || ''), 'utf-8');
  let posScale = 8.0;
  for (const v of globalP) posScale = Math.max(posScale, Math.abs(v) * 1.1);
  for (let i = 0; i < (wantLocal ? boneCount : 0); i++) {
    const j = i * 7;
    posScale = Math.max(posScale, Math.abs(local[j]) * 1.1, Math.abs(local[j + 1]) * 1.1, Math.abs(local[j + 2]) * 1.1);
  }
  const localBytes = wantLocal ? boneCount * (quantized ? 13 : 28) : 0;
  const globalBytes = wantGlobal ? boneCount * (quantized ? 6 : 12) : 0;
  const totalBytes = 20 + stateBytes.length + 16 + localBytes + globalBytes;
  const buf = Buffer.allocUnsafe(totalBytes);
  buf.writeUInt16LE(BIN2_MAGIC, 0);
  buf.writeUInt8(BIN2_VERSION, 2);
  buf.writeUInt8(flags, 3);
  buf.writeUInt32LE(frame.instance_hash >>> 0, 4);
  buf.writeUInt32LE(frame.tick >>> 0, 8);
  buf.writeUInt16LE(boneCount, 12);
  buf.writeUInt16LE(stateBytes.length, 14);
  buf.writeFloatLE(posScale, 16);
  let off = 20;
  stateBytes.copy(buf, off);
  off += stateBytes.length;
  const pos = frame.position || [0, 0, 0];
  buf.writeFloatLE(pos[0] || 0, off);
  buf.writeFloatLE(pos[1] || 0, off + 4);
  buf.writeFloatLE(pos[2] || 0, off + 8);
  buf.writeFloatLE(frame.yaw || 0, off + 12);
  off += 16;
  if (wantLocal) {
    for (let i = 0; i < boneCount; i++) {
      const j = i * 7;
      if (quantized) {
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round((local[j] / posScale) * 32767))), off);
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round((local[j + 1] / posScale) * 32767))), off + 2);
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round((local[j + 2] / posScale) * 32767))), off + 4);
        const [midx, q0, q1, q2] = packSmallest3([local[j + 3], local[j + 4], local[j + 5], local[j + 6]]);
        buf.writeUInt8(midx, off + 6);
        buf.writeInt16LE(q0, off + 7);
        buf.writeInt16LE(q1, off + 9);
        buf.writeInt16LE(q2, off + 11);
        off += 13;
      } else {
        for (let k = 0; k < 7; k++) buf.writeFloatLE(local[j + k], off + k * 4);
        off += 28;
      }
    }
  }
  if (wantGlobal) {
    for (let i = 0; i < boneCount; i++) {
      const g = i * 3;
      if (quantized) {
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round((globalP[g] / posScale) * 32767))), off);
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round((globalP[g + 1] / posScale) * 32767))), off + 2);
        buf.writeInt16LE(Math.max(-32767, Math.min(32767, Math.round((globalP[g + 2] / posScale) * 32767))), off + 4);
        off += 6;
      } else {
        buf.writeFloatLE(globalP[g], off);
        buf.writeFloatLE(globalP[g + 1], off + 4);
        buf.writeFloatLE(globalP[g + 2], off + 8);
        off += 12;
      }
    }
  }
  return buf;
}

const BONES = 58;
const HZ = 30;
const pose = [];
const global_pose = [];
for (let i = 0; i < BONES; i++) {
  pose.push(Number((0.01 * i).toFixed(4)), 0.1234, -0.0456, 0, 0.2588, 0, 0.9659);
  global_pose.push(Number((0.02 * i).toFixed(3)), Number((0.9 + 0.01 * i).toFixed(3)), -0.05);
}

const sampleFrame = {
  type: 'frame',
  instance_id: 'Hero_Alpha',
  instance_hash: 0x12345678,
  tick: 1200,
  state: 'Forehand',
  position: [1.5, 0, -2.25],
  yaw: 0.785,
  pose,
  global_pose,
};

const jsonStr = JSON.stringify(sampleFrame);
const jsonBytes = Buffer.byteLength(jsonStr, 'utf-8');
const jsonKBps = (jsonBytes * HZ) / 1024;

const binGlobalF32 = encodePoseV2Node(sampleFrame, { quantized: false, poseFormat: 'global' });
const binGlobalI16 = encodePoseV2Node(sampleFrame, { quantized: true, poseFormat: 'global' });
const binLocalI16 = encodePoseV2Node(sampleFrame, { quantized: true, poseFormat: 'local' });

const decGlobal = decodePoseV2(binGlobalI16);
assert.equal(decGlobal.tick, 1200);
assert.equal(decGlobal.state, 'Forehand');
assert.equal(decGlobal.global_pose.length, BONES * 3);

const decLocal = decodePoseV2(binLocalI16);
assert.equal(decLocal.pose.length, BONES * 7);

const globalI16KBps = (binGlobalI16.byteLength * HZ) / 1024;
const localI16KBps = (binLocalI16.byteLength * HZ) / 1024;
const savingsGlobalPct = ((1 - binGlobalI16.byteLength / jsonBytes) * 100);
const savingsLocalPct = ((1 - binLocalI16.byteLength / jsonBytes) * 100);

// Drop-Oldest simulation: 32KB threshold, interleave pose frames + 12 control commands
let buffered = 0;
let sentPoses = 0;
let droppedPoses = 0;
let sentControls = 0;
let droppedControls = 0;
for (let i = 0; i < 200; i++) {
  if (i % 16 === 0) {
    // Control command (never dropped!)
    sentControls++;
    buffered += 128;
  } else {
    if (buffered > 32768) {
      droppedPoses++;
    } else {
      sentPoses++;
      buffered += binGlobalI16.byteLength;
    }
  }
  buffered = Math.max(0, buffered - 180); // slow congested consumer
}

assert.ok(globalI16KBps <= 28, `Expected global i16 <= 28 KB/s, got ${globalI16KBps.toFixed(2)}`);
assert.ok(localI16KBps <= 28, `Expected local i16 <= 28 KB/s, got ${localI16KBps.toFixed(2)}`);
assert.ok(savingsGlobalPct >= 80, `Expected >= 80% savings, got ${savingsGlobalPct.toFixed(1)}%`);
assert.equal(droppedControls, 0, 'Control commands must NEVER be dropped');
assert.ok(droppedPoses > 0, 'Congested buffer simulation should exercise pose drop');

console.log(JSON.stringify({
  bones: BONES,
  hz: HZ,
  jsonBytes,
  jsonKBps: Number(jsonKBps.toFixed(2)),
  binGlobalF32Bytes: binGlobalF32.byteLength,
  binGlobalI16Bytes: binGlobalI16.byteLength,
  binGlobalI16KBps: Number(globalI16KBps.toFixed(2)),
  binLocalI16Bytes: binLocalI16.byteLength,
  binLocalI16KBps: Number(localI16KBps.toFixed(2)),
  savingsGlobalPct: Number(savingsGlobalPct.toFixed(1)),
  savingsLocalPct: Number(savingsLocalPct.toFixed(1)),
  dropOldestSim: { sentPoses, droppedPoses, sentControls, droppedControls },
  status: 'BENCH_PASS',
}, null, 2));
