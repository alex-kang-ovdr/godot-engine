/** Run with Node 18+ and ffmpeg on PATH. Inputs are the original local/nm GLBs. */
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { resolve, sep } from 'node:path';
import { gzipSync } from 'node:zlib';

const source = new URL('../local/nm/', import.meta.url);
const target = process.argv[2] ? pathToFileURL(resolve(process.argv[2]) + sep) : new URL('../local/cutting-web/assets/', import.meta.url);
const padding = size => (4 - size % 4) % 4;

function parse(bytes) {
  assert.equal(bytes.toString('ascii', 0, 4), 'glTF');
  assert.equal(bytes.readUInt32LE(4), 2);
  assert.equal(bytes.readUInt32LE(8), bytes.length);
  assert.equal(bytes.toString('ascii', 16, 20), 'JSON');
  const end = 20 + bytes.readUInt32LE(12);
  const json = JSON.parse(bytes.subarray(20, end));
  assert.equal(bytes.toString('ascii', end + 4, end + 8), 'BIN\0');
  const bin = bytes.subarray(end + 8);
  assert.equal(bytes.readUInt32LE(end), bin.length);
  assert.equal(json.buffers.length, 1);
  assert.equal(json.buffers[0].byteLength, bin.length);
  const views = json.bufferViews.map(({ buffer, byteOffset = 0, byteLength }) => {
    assert.equal(buffer, 0);
    assert.equal(byteOffset % 4, 0);
    assert.ok(byteOffset + byteLength <= bin.length);
    return bin.subarray(byteOffset, byteOffset + byteLength);
  });
  return { json, views };
}

function encode(json, bin) {
  json.buffers[0].byteLength = bin.length;
  const body = Buffer.from(JSON.stringify(json));
  const size = body.length + padding(body.length);
  const header = Buffer.alloc(28 + size, 0x20);
  header.write('glTF');
  header.writeUInt32LE(2, 4);
  header.writeUInt32LE(header.length + bin.length, 8);
  header.writeUInt32LE(size, 12);
  header.write('JSON', 16);
  body.copy(header, 20);
  header.writeUInt32LE(bin.length, 20 + size);
  header.write('BIN\0', 24 + size);
  return Buffer.concat([header, bin]);
}

function jpeg(input, side, dataMap) {
  const scale = `scale='min(${side},iw)':'min(${side},ih)':force_original_aspect_ratio=decrease:flags=lanczos`;
  const result = spawnSync(process.env.FFMPEG || 'ffmpeg', [
    '-v', 'error', '-i', 'pipe:0', '-vf', scale, '-frames:v', '1',
    // Avoid chroma subsampling for packed PBR channels and tangent-space normals.
    '-c:v', 'mjpeg', '-pix_fmt', dataMap ? 'yuvj444p' : 'yuvj420p',
    '-q:v', '4', '-threads', '1', '-f', 'image2pipe', 'pipe:1',
  ], { input, windowsHide: true, maxBuffer: 16 * 1024 * 1024 });
  if (result.error) throw result.error;
  assert.equal(result.status, 0, result.stderr.toString());
  assert.equal(result.stdout.readUInt16BE(), 0xffd8);
  assert.equal(result.stdout.readUInt16BE(result.stdout.length - 2), 0xffd9);
  return result.stdout;
}

function optimizeImages(json, views) {
  const keep = new Set();
  const large = new Set();
  const color = new Set();
  for (const mat of json.materials) {
    const texture = mat.pbrMetallicRoughness?.baseColorTexture;
    if (!texture) continue;
    const image = json.textures[texture.index].source;
    color.add(image);
    if (mat.alphaMode && mat.alphaMode !== 'OPAQUE') keep.add(image);
    if (/skin|face|head|suit|hair|_hr_/i.test(mat.name)) large.add(image);
  }
  for (const [i, image] of json.images.entries()) {
    const raw = views[image.bufferView];
    assert.equal(image.mimeType, 'image/png');
    // Hair and facial cards are already <=1024. Preserve their original alpha exactly.
    if (keep.has(i) || /hair|lash|brow|shadow|tear|plastic|rgba/i.test(image.name)) continue;
    if (raw.length < 1024) continue;
    views[image.bufferView] = jpeg(raw, large.has(i) ? 1024 : 512, !color.has(i));
    image.mimeType = 'image/jpeg';
  }
}

function pack(json, views) {
  // Repeated UV sets can share bytes. Each bufferView keeps its original index,
  // target and length. Empty UV sets can all point into the same zero-filled run.
  const offsets = new Map();
  const parts = [];
  let length = 0;
  let zeroBytes = 0;
  const zeros = [];
  for (const [i, raw] of views.entries()) {
    const view = json.bufferViews[i];
    view.byteLength = raw.length;
    if (raw.every(byte => byte === 0)) {
      zeroBytes = Math.max(zeroBytes, raw.length);
      zeros.push(view);
      continue;
    }
    const key = createHash('sha256').update(raw).digest('hex');
    if (!offsets.has(key)) {
      offsets.set(key, length);
      parts.push(raw, Buffer.alloc(padding(raw.length)));
      length += raw.length + padding(raw.length);
    }
    view.byteOffset = offsets.get(key);
  }
  for (const view of zeros) view.byteOffset = length;
  parts.push(Buffer.alloc(zeroBytes + padding(zeroBytes)));
  return Buffer.concat(parts);
}

mkdirSync(target, { recursive: true });
for (const name of ['eve.glb', 'tachy.glb']) {
  if (process.argv[2] && existsSync(new URL(name, target))) continue;
  const original = readFileSync(new URL(name, source));
  const { json, views } = parse(original);
  optimizeImages(json, views);
  const result = encode(json, pack(json, views));
  const check = parse(result);
  assert.deepEqual(check.json, json);
  for (const [i, data] of views.entries()) {
    assert.ok(check.views[i].equals(data), `Corrupt bufferView ${i} in ${name}`);
  }
  const path = fileURLToPath(new URL(name, target));
  writeFileSync(path, result);
  console.log(path, `${original.length} -> ${result.length} bytes (${gzipSync(result).length} gzipped)`);
}
