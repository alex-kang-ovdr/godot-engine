import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const project = path.resolve(here, '../../..');
const assets = path.resolve(process.env.KAWAII_ASSETS || 'D:/Github/GoDotProjects-worktrees/Godot-Refactoring-MotionStudio/playforge/motion_studio/samples/kawaii_official/.local-assets');
const input = {
  gray: path.join(assets, 'ugc_kit/01_basic_hair/GrayChan.glb'),
  kano: path.join(assets, 'ugc_kit/05_full_setup_kano/test_kano1.glb'),
  idle: path.join(assets, 'ue_export/anims/ThirdPersonIdle.glb'),
};
const output = path.join(project, 'local/kawaii-map');

function readGlb(file) {
  const data = fs.readFileSync(file);
  if (data.length < 20 || data.readUInt32LE(0) !== 0x46546c67 || data.readUInt32LE(4) !== 2 || data.readUInt32LE(8) !== data.length) throw new Error(`Invalid GLB 2.0: ${file}`);
  let json; let bin;
  for (let p = 12; p + 8 <= data.length;) {
    const size = data.readUInt32LE(p); const type = data.readUInt32LE(p + 4); p += 8;
    if (p + size > data.length) throw new Error(`Truncated GLB chunk: ${file}`);
    if (type === 0x4e4f534a) json = JSON.parse(data.toString('utf8', p, p + size).trim());
    if (type === 0x004e4942) bin = data.subarray(p, p + size);
    p += size;
  }
  if (!json || !bin || json.buffers?.length !== 1 || (json.buffers[0].uri && !json.buffers[0].uri.startsWith('data:'))) throw new Error(`Expected one embedded GLB buffer: ${file}`);
  if (json.buffers[0].byteLength > bin.length) throw new Error(`Short GLB BIN chunk: ${file}`);
  return { json, bin };
}

function makeGlb(json, bin) {
  const jsonBytes = Buffer.from(JSON.stringify(json));
  const jsonPad = (4 - jsonBytes.length % 4) % 4;
  const binPad = (4 - bin.length % 4) % 4;
  const paddedJson = Buffer.concat([jsonBytes, Buffer.alloc(jsonPad, 0x20)]);
  const paddedBin = binPad ? Buffer.concat([bin, Buffer.alloc(binPad)]) : bin;
  const out = Buffer.alloc(12 + 8 + paddedJson.length + 8 + paddedBin.length);
  out.writeUInt32LE(0x46546c67, 0); out.writeUInt32LE(2, 4); out.writeUInt32LE(out.length, 8);
  out.writeUInt32LE(paddedJson.length, 12); out.writeUInt32LE(0x4e4f534a, 16); paddedJson.copy(out, 20);
  const bp = 20 + paddedJson.length;
  out.writeUInt32LE(paddedBin.length, bp); out.writeUInt32LE(0x004e4942, bp + 4); paddedBin.copy(out, bp + 8);
  return out;
}

function rootDescendants(doc) {
  const nodes = doc.nodes || [];
  const root = nodes.findIndex((n) => n.name === 'Root');
  if (root < 0) throw new Error('ThirdPersonIdle.glb has no node named Root');
  const included = new Set(); const stack = [root];
  while (stack.length) {
    const i = stack.pop();
    if (included.has(i)) continue;
    included.add(i);
    for (const child of nodes[i].children || []) stack.push(child);
  }
  return included;
}

function cloneAnimation(target, sourceGlb, animation, name, includedNodes) {
  const source = sourceGlb.json;
  const targetNames = new Map();
  for (let i = 0; i < (target.nodes || []).length; i++) {
    const nodeName = target.nodes[i].name;
    if (nodeName) {
      if (targetNames.has(nodeName)) throw new Error(`Duplicate target node name: ${nodeName}`);
      targetNames.set(nodeName, i);
    }
  }
  const sourceViews = new Map(); const accessorMap = new Map(); const copies = [];
  const cloneAccessor = (index) => {
    if (accessorMap.has(index)) return accessorMap.get(index);
    const old = source.accessors?.[index];
    if (!old) throw new Error(`Animation references missing accessor ${index}`);
    const copy = structuredClone(old);
    const remapView = (viewIndex) => {
      if (viewIndex === undefined) return undefined;
      if (!sourceViews.has(viewIndex)) {
        const view = source.bufferViews?.[viewIndex];
        if (!view || view.buffer !== undefined && view.buffer !== 0) throw new Error(`Unsupported animation bufferView ${viewIndex}`);
        const start = view.byteOffset || 0; const end = start + view.byteLength;
        if (end > sourceGlb.bin.length) throw new Error(`Animation bufferView ${viewIndex} exceeds source BIN`);
        const pad = (4 - copies.reduce((n, b) => n + b.length, 0) % 4) % 4;
        if (pad) copies.push(Buffer.alloc(pad));
        const offset = copies.reduce((n, b) => n + b.length, 0);
        copies.push(Buffer.from(sourceGlb.bin.subarray(start, end)));
        const v = structuredClone(view); v.buffer = 0; v.byteOffset = offset;
        delete v.extensions; delete v.extras;
        const newIndex = target.bufferViews.length; target.bufferViews.push(v);
        sourceViews.set(viewIndex, newIndex);
      }
      return sourceViews.get(viewIndex);
    };
    if (copy.bufferView !== undefined) copy.bufferView = remapView(copy.bufferView);
    if (copy.sparse) {
      copy.sparse.indices.bufferView = remapView(copy.sparse.indices.bufferView);
      copy.sparse.values.bufferView = remapView(copy.sparse.values.bufferView);
    }
    const newIndex = target.accessors.length; target.accessors.push(copy); accessorMap.set(index, newIndex);
    return newIndex;
  };
  const anim = structuredClone(animation); anim.name = name;
  let skippedUnmapped = 0;
  anim.channels = anim.channels.filter((channel) => {
    const sourceNode = channel.target?.node;
    if (sourceNode === undefined) return false;
    if (includedNodes && !includedNodes.has(sourceNode)) return false;
    const nodeName = source.nodes?.[sourceNode]?.name;
    if (!nodeName || !targetNames.has(nodeName)) { skippedUnmapped++; return false; }
    channel.target.node = targetNames.get(nodeName);
    return true;
  });
  if (!anim.channels.length) throw new Error(`No matching bone channels found for ${name}`);
  for (const sampler of anim.samplers) {
    sampler.input = cloneAccessor(sampler.input);
    sampler.output = cloneAccessor(sampler.output);
  }
  target.animations ||= []; target.animations.push(anim);
  return { animation: anim.channels.length, skippedUnmapped, views: sourceViews.size, copied: Buffer.concat(copies) };
}

function checkOutput(file) {
  const glb = readGlb(file);
  for (const [i, view] of (glb.json.bufferViews || []).entries()) {
    if ((view.byteOffset || 0) < 0 || view.byteLength < 0 || (view.byteOffset || 0) + view.byteLength > glb.json.buffers[0].byteLength) throw new Error(`Out-of-range bufferView ${i} in ${file}`);
  }
  for (const [i, accessor] of (glb.json.accessors || []).entries()) {
    if (accessor.bufferView !== undefined && !glb.json.bufferViews?.[accessor.bufferView]) throw new Error(`Bad accessor bufferView ${i} in ${file}`);
    for (const view of [accessor.sparse?.indices?.bufferView, accessor.sparse?.values?.bufferView]) if (view !== undefined && !glb.json.bufferViews?.[view]) throw new Error(`Bad sparse accessor bufferView ${i} in ${file}`);
  }
  for (const anim of glb.json.animations || []) for (const channel of anim.channels || []) {
    if (!glb.json.nodes?.[channel.target.node]) throw new Error(`Bad node reference in ${anim.name}`);
    const sampler = anim.samplers[channel.sampler];
    if (!sampler || !glb.json.accessors?.[sampler.input] || !glb.json.accessors?.[sampler.output]) throw new Error(`Bad sampler reference in ${anim.name}`);
  }
  return { nodes: glb.json.nodes?.length || 0, meshes: glb.json.meshes?.length || 0, animations: (glb.json.animations || []).map((a) => a.name), bufferBytes: glb.json.buffers[0].byteLength };
}

fs.mkdirSync(output, { recursive: true });
const gray = readGlb(input.gray); const idle = readGlb(input.idle);
if (!idle.json.animations?.length) throw new Error('ThirdPersonIdle.glb has no animations');
const before = (gray.json.animations || []).map((a) => a.name);
if (!before.includes('Run')) throw new Error(`GrayChan Run animation missing (found: ${before.join(', ')})`);
if (before.includes('Idle')) throw new Error('GrayChan already contains an Idle animation');
const copied = cloneAnimation(gray.json, idle, idle.json.animations[0], 'Idle', rootDescendants(idle.json));
if (!copied.animation) throw new Error('No Idle animation channels imported');
const oldBytes = gray.json.buffers[0].byteLength;
const alignedBytes = (oldBytes + 3) & ~3;
for (let i = gray.json.bufferViews.length - copied.views; i < gray.json.bufferViews.length; i++) gray.json.bufferViews[i].byteOffset += alignedBytes;
const grayBin = Buffer.concat([gray.bin.subarray(0, oldBytes), Buffer.alloc(alignedBytes - oldBytes), copied.copied]);
gray.json.buffers[0].byteLength = grayBin.length;
const grayPath = path.join(output, 'GrayChan.bytes');
fs.writeFileSync(grayPath, makeGlb(gray.json, grayBin));
const kanoPath = path.join(output, 'Kano.bytes');
fs.copyFileSync(input.kano, kanoPath);
const grayCheck = checkOutput(grayPath); const kanoCheck = checkOutput(kanoPath);
if (!grayCheck.animations.includes('Run') || !grayCheck.animations.includes('Idle') || !kanoCheck.animations.includes('Run')) throw new Error('Output animation validation failed');
console.log(JSON.stringify({ gray: { path: grayPath, ...grayCheck, importedIdleChannels: copied.animation, importedIdleBufferViews: copied.views }, kano: { path: kanoPath, ...kanoCheck, copiedByteForByte: true } }, null, 2));
