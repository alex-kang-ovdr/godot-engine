/**
 * PlayForge Motion Studio — Engine-Agnostic Core (Pure ES Module, Zero Engine Lock-In)
 * Canonical Contract: playforge.motion-document/v1 & playforge.motion-journal/v1
 * - Coordinate base: Right-Handed · Y-Up · Meter · Local TRS (ZYX Euler degrees)
 * - Deterministic FK, Analytic Two-Bone IK, Stateless Pose Graph, Graph Bake,
 *   Immutable Commit Journal (Undo/Redo/Review/Fork/Replay), Semantic Commands,
 *   and Universal Exporters (ASCII FBX 7.4, glTF 2.0, Canonical JSON + SHA-256).
 */

export const DOC_SCHEMA = 'playforge.motion-document/v1';
export const JOURNAL_SCHEMA = 'playforge.motion-journal/v1';
export const HASH_SCHEME = 'playforge.motion-document/canonical-json-number-v1';
const DEG2RAD = Math.PI / 180;
const RAD2DEG = 180 / Math.PI;

export const ENGINE_PROFILES = {
  canonical: {
    id: 'canonical',
    name: 'Universal Canonical (glTF / Godot / Blender)',
    shortName: 'Universal RH · Y-Up · m',
    upAxis: 'Y',
    handedness: 'RH',
    unitScale: 1.0,
    unitLabel: 'm',
    exportFormats: ['.gltf', '.fbx', '.motion.json'],
    bridgeProtocol: 'HTTP/SSE + MCP stdio',
  },
  unreal: {
    id: 'unreal',
    name: 'Unreal Engine 5 (Control Rig / Sequencer)',
    shortName: 'Unreal LH · Z-Up · cm',
    upAxis: 'Z',
    handedness: 'LH',
    unitScale: 100.0,
    unitLabel: 'cm',
    exportFormats: ['.fbx (Z-Up cm)', '.gltf', '.motion.json'],
    bridgeProtocol: 'HTTP/SSE LiveLink Bridge + Python Importer',
  },
  unity: {
    id: 'unity',
    name: 'Unity (Humanoid / Animator / Playables)',
    shortName: 'Unity LH · Y-Up · m',
    upAxis: 'Y',
    handedness: 'LH',
    unitScale: 1.0,
    unitLabel: 'm',
    exportFormats: ['.fbx (LH Y-Up)', '.gltf', '.motion.json'],
    bridgeProtocol: 'HTTP/SSE C# EditorWindow + FBX/glTF',
  },
  godot: {
    id: 'godot',
    name: 'Godot 4.x (Skeleton3D / AnimationPlayer)',
    shortName: 'Godot RH · Y-Up · m',
    upAxis: 'Y',
    handedness: 'RH',
    unitScale: 1.0,
    unitLabel: 'm',
    exportFormats: ['.gltf', '.fbx', '.motion.json'],
    bridgeProtocol: 'HTTP/SSE EditorPlugin + glTF/FBX',
  },
  threejs: {
    id: 'threejs',
    name: 'WebGL / Three.js / Babylon.js / WebGPU',
    shortName: 'WebGL RH · Y-Up · m',
    upAxis: 'Y',
    handedness: 'RH',
    unitScale: 1.0,
    unitLabel: 'm',
    exportFormats: ['.gltf', '.motion.json'],
    bridgeProtocol: 'EventSource SSE + GLTFLoader',
  },
  custom: {
    id: 'custom',
    name: 'Custom Engine (C++ / Rust / Proprietary)',
    shortName: 'Custom Configurable Basis',
    upAxis: 'Y',
    handedness: 'RH',
    unitScale: 1.0,
    unitLabel: 'm',
    exportFormats: ['.motion.json', '.gltf', '.fbx'],
    bridgeProtocol: 'Open JSON REST + SSE Stream',
  },
};

export function deepClone(v) {
  return JSON.parse(JSON.stringify(v));
}

// --- 3D Math (Vec3, Quat, Mat3/Transform) ---
export const v3 = (x = 0, y = 0, z = 0) => [x, y, z];
export const v3Add = (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
export const v3Sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
export const v3Scale = (a, s) => [a[0] * s, a[1] * s, a[2] * s];
export const v3Dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
export const v3Cross = (a, b) => [
  a[1] * b[2] - a[2] * b[1],
  a[2] * b[0] - a[0] * b[2],
  a[0] * b[1] - a[1] * b[0],
];
export const v3Len = (a) => Math.hypot(a[0], a[1], a[2]);
export const v3Dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);
export const v3Norm = (a) => {
  const l = v3Len(a);
  return l > 1e-8 ? [a[0] / l, a[1] / l, a[2] / l] : [0, 1, 0];
};
export const v3Lerp = (a, b, t) => [
  a[0] + (b[0] - a[0]) * t,
  a[1] + (b[1] - a[1]) * t,
  a[2] + (b[2] - a[2]) * t,
];

// Basis stored as 3 column vectors [cx, cy, cz] (right-handed, matching Godot/glTF)
export function basisIdentity() {
  return [[1, 0, 0], [0, 1, 0], [0, 0, 1]];
}

export function basisMul(A, B) {
  const mulCol = (col) => [
    A[0][0] * col[0] + A[1][0] * col[1] + A[2][0] * col[2],
    A[0][1] * col[0] + A[1][1] * col[1] + A[2][1] * col[2],
    A[0][2] * col[0] + A[1][2] * col[1] + A[2][2] * col[2],
  ];
  return [mulCol(B[0]), mulCol(B[1]), mulCol(B[2])];
}

export function basisXform(B, p) {
  return [
    B[0][0] * p[0] + B[1][0] * p[1] + B[2][0] * p[2],
    B[0][1] * p[0] + B[1][1] * p[1] + B[2][1] * p[2],
    B[0][2] * p[0] + B[1][2] * p[1] + B[2][2] * p[2],
  ];
}

export function basisTranspose(B) {
  return [
    [B[0][0], B[1][0], B[2][0]],
    [B[0][1], B[1][1], B[2][1]],
    [B[0][2], B[1][2], B[2][2]],
  ];
}

export function basisOrthonormalize(B) {
  const x = v3Norm(B[0]);
  const yRaw = v3Sub(B[1], v3Scale(x, v3Dot(x, B[1])));
  const y = v3Norm(yRaw);
  const z = v3Norm(v3Cross(x, y));
  return [x, y, z];
}

// ZYX Euler degrees -> Basis (Rz * Ry * Rx)
export function basisFromEulerZYXDeg(rotDeg) {
  const rx = (rotDeg[0] || 0) * DEG2RAD;
  const ry = (rotDeg[1] || 0) * DEG2RAD;
  const rz = (rotDeg[2] || 0) * DEG2RAD;
  const cx = Math.cos(rx), sx = Math.sin(rx);
  const cy = Math.cos(ry), sy = Math.sin(ry);
  const cz = Math.cos(rz), sz = Math.sin(rz);
  // R = Rz * Ry * Rx
  const c0 = [cz * cy, sz * cy, -sy];
  const c1 = [cz * sy * sx - sz * cx, sz * sy * sx + cz * cx, cy * sx];
  const c2 = [cz * sy * cx + sz * sx, sz * sy * cx - cz * sx, cy * cx];
  return [c0, c1, c2];
}

// Basis (orthonormal) -> ZYX Euler degrees
export function basisToEulerZYXDeg(B) {
  const O = basisOrthonormalize(B);
  const sy = Math.max(-1, Math.min(1, -O[0][2]));
  const ry = Math.asin(sy);
  let rx = 0, rz = 0;
  if (Math.abs(Math.cos(ry)) > 1e-6) {
    rx = Math.atan2(O[1][2], O[2][2]);
    rz = Math.atan2(O[0][1], O[0][0]);
  } else {
    rx = Math.atan2(-O[2][1], O[1][1]);
    rz = 0;
  }
  return [rx * RAD2DEG, ry * RAD2DEG, rz * RAD2DEG];
}

export function basisToQuat(B) {
  const O = basisOrthonormalize(B);
  const m00 = O[0][0], m01 = O[1][0], m02 = O[2][0];
  const m10 = O[0][1], m11 = O[1][1], m12 = O[2][1];
  const m20 = O[0][2], m21 = O[1][2], m22 = O[2][2];
  const tr = m00 + m11 + m22;
  let x, y, z, w;
  if (tr > 0) {
    const s = Math.sqrt(tr + 1.0) * 2;
    w = 0.25 * s;
    x = (m21 - m12) / s;
    y = (m02 - m20) / s;
    z = (m10 - m01) / s;
  } else if (m00 > m11 && m00 > m22) {
    const s = Math.sqrt(1.0 + m00 - m11 - m22) * 2;
    w = (m21 - m12) / s;
    x = 0.25 * s;
    y = (m01 + m10) / s;
    z = (m02 + m20) / s;
  } else if (m11 > m22) {
    const s = Math.sqrt(1.0 + m11 - m00 - m22) * 2;
    w = (m02 - m20) / s;
    x = (m01 + m10) / s;
    y = 0.25 * s;
    z = (m12 + m21) / s;
  } else {
    const s = Math.sqrt(1.0 + m22 - m00 - m11) * 2;
    w = (m10 - m01) / s;
    x = (m02 + m20) / s;
    y = (m12 + m21) / s;
    z = 0.25 * s;
  }
  const len = Math.hypot(x, y, z, w) || 1;
  return [x / len, y / len, z / len, w / len];
}

export function quatToBasis(q) {
  const [x, y, z, w] = q;
  const xx = x * x, yy = y * y, zz = z * z;
  const xy = x * y, xz = x * z, yz = y * z;
  const wx = w * x, wy = w * y, wz = w * z;
  return [
    [1 - 2 * (yy + zz), 2 * (xy + wz), 2 * (xz - wy)],
    [2 * (xy - wz), 1 - 2 * (xx + zz), 2 * (yz + wx)],
    [2 * (xz + wy), 2 * (yz - wx), 1 - 2 * (xx + yy)],
  ];
}

export function quatSlerp(a, b, t) {
  let [ax, ay, az, aw] = a;
  let [bx, by, bz, bw] = b;
  let dot = ax * bx + ay * by + az * bz + aw * bw;
  if (dot < 0) {
    dot = -dot;
    bx = -bx; by = -by; bz = -bz; bw = -bw;
  }
  if (dot > 0.9995) {
    const q = [
      ax + (bx - ax) * t,
      ay + (by - ay) * t,
      az + (bz - az) * t,
      aw + (bw - aw) * t,
    ];
    const l = Math.hypot(q[0], q[1], q[2], q[3]) || 1;
    return [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
  }
  const theta0 = Math.acos(Math.max(-1, Math.min(1, dot)));
  const theta = theta0 * t;
  const s0 = Math.cos(theta) - dot * Math.sin(theta) / Math.sin(theta0);
  const s1 = Math.sin(theta) / Math.sin(theta0);
  return [
    s0 * ax + s1 * bx,
    s0 * ay + s1 * by,
    s0 * az + s1 * bz,
    s0 * aw + s1 * bw,
  ];
}

export function quatFromTo(fromDir, toDir) {
  const f = v3Norm(fromDir);
  const t = v3Norm(toDir);
  const d = Math.max(-1, Math.min(1, v3Dot(f, t)));
  if (d > 0.999999) return [0, 0, 0, 1];
  if (d < -0.999999) {
    let axis = v3Cross([1, 0, 0], f);
    if (v3Len(axis) < 1e-4) axis = v3Cross([0, 1, 0], f);
    axis = v3Norm(axis);
    return [axis[0], axis[1], axis[2], 0];
  }
  const c = v3Cross(f, t);
  const s = Math.sqrt((1 + d) * 2);
  const inv = 1 / s;
  const q = [c[0] * inv, c[1] * inv, c[2] * inv, s * 0.5];
  const l = Math.hypot(q[0], q[1], q[2], q[3]) || 1;
  return [q[0] / l, q[1] / l, q[2] / l, q[3] / l];
}

export function localTransform(local) {
  const B = basisFromEulerZYXDeg(local.rotation);
  const s = local.scale || [1, 1, 1];
  const scaled = [
    v3Scale(B[0], s[0]),
    v3Scale(B[1], s[1]),
    v3Scale(B[2], s[2]),
  ];
  return { basis: scaled, origin: [local.translation[0], local.translation[1], local.translation[2]] };
}

export function xfMul(parent, child) {
  return {
    basis: basisMul(parent.basis, child.basis),
    origin: v3Add(parent.origin, basisXform(parent.basis, child.origin)),
  };
}

// Convert canonical point (RH Y-Up meters) into target engine coordinates for display / export
export function convertPointForEngine(pt, profile) {
  const s = profile.unitScale || 1.0;
  let [x, y, z] = pt;
  if (profile.upAxis === 'Z') {
    // Canonical RH (X right, Y up, Z forward) -> Unreal LH Z-Up (X forward, Y right, Z up)
    return [z * s, x * s, y * s];
  }
  if (profile.handedness === 'LH') {
    // Canonical RH Y-Up -> Unity LH Y-Up (mirror X)
    return [-x * s, y * s, z * s];
  }
  return [x * s, y * s, z * s];
}

// --- Track & Pose Sampling ---
export function sampleTrack(track, frame, fallback = 0.0) {
  const keys = track && track.keys ? track.keys : [];
  const n = keys.length;
  if (n === 0) return fallback;
  if (frame <= keys[0].frame) return Number(keys[0].value);
  if (frame >= keys[n - 1].frame) return Number(keys[n - 1].value);
  let lo = 0, hi = n - 1;
  while (lo + 1 < hi) {
    const mid = (lo + hi) >> 1;
    if (keys[mid].frame < frame) lo = mid;
    else hi = mid;
  }
  const b = keys[hi];
  if (frame === b.frame) return Number(b.value);
  const a = keys[lo];
  const span = b.frame - a.frame;
  const t = (frame - a.frame) / span;
  if (a.interpolation === 'step') return Number(a.value);
  if (a.interpolation === 'cubic') {
    const t2 = t * t, t3 = t2 * t;
    const av = Number(a.value), bv = Number(b.value);
    const outT = Number(a.outTangent || 0), inT = Number(b.inTangent || 0);
    return (2 * t3 - 3 * t2 + 1) * av + (t3 - 2 * t2 + t) * span * outT +
      (-2 * t3 + 3 * t2) * bv + (t3 - t2) * span * inT;
  }
  return Number(a.value) + (Number(b.value) - Number(a.value)) * t;
}

export function sampleLocals(skeleton, clip, frame) {
  const locals = {};
  for (const bone of skeleton.bones) {
    locals[bone.id] = {
      translation: [...bone.translation],
      rotation: [...bone.rotation],
      scale: [...bone.scale],
    };
  }
  for (const track of Object.values(clip.tracks || {})) {
    const target = locals[track.boneId];
    if (!target) continue;
    const ai = track.axis === 'x' ? 0 : track.axis === 'y' ? 1 : 2;
    target[track.property][ai] = sampleTrack(track, frame, target[track.property][ai]);
  }
  return locals;
}

export function worldFromLocals(skeleton, locals) {
  const world = {};
  let pending = [...skeleton.bones];
  for (let pass = 0; pass < skeleton.bones.length && pending.length > 0; pass++) {
    const next = [];
    for (const bone of pending) {
      const lxf = localTransform(locals[bone.id]);
      if (bone.parentId == null) {
        world[bone.id] = lxf;
      } else if (world[bone.parentId]) {
        world[bone.id] = xfMul(world[bone.parentId], lxf);
      } else {
        next.push(bone);
      }
    }
    pending = next;
  }
  return world;
}

export function samplePose(doc, clipId, frame, raw = false, computeWorld = true) {
  const lib = doc.animationLibrary;
  const clip = lib && lib.clips ? lib.clips[clipId] : null;
  if (!clip) return { ok: false, error: { code: 'CLIP_NOT_FOUND', message: '클립을 찾을 수 없습니다.' } };
  const skeleton = lib.skeletons[clip.skeletonId];
  const clamped = Math.max(0, Math.min(clip.durationFrames, frame));
  const locals = sampleLocals(skeleton, clip, clamped);
  const rootBone = skeleton.bones.find((b) => b.parentId == null) || skeleton.bones[0];
  const rootId = rootBone ? rootBone.id : '';
  let rootDelta = [0, 0, 0];
  let previewLocals = locals;
  if (rootId) {
    const baseT = [...rootBone.translation];
    for (const tr of Object.values(clip.tracks || {})) {
      if (tr.boneId === rootId && tr.property === 'translation') {
        const ai = tr.axis === 'x' ? 0 : tr.axis === 'y' ? 1 : 2;
        baseT[ai] = sampleTrack(tr, clip.rangeStart || 0, baseT[ai]);
      }
    }
    const curT = locals[rootId].translation;
    rootDelta = [curT[0] - baseT[0], curT[1] - baseT[1], curT[2] - baseT[2]];
    if (clip.rootMotion === 'in_place' || clip.rootMotion === 'extract') {
      previewLocals = { ...locals };
      previewLocals[rootId] = {
        ...locals[rootId],
        translation: [baseT[0], curT[1], baseT[2]],
      };
    }
  }
  const chosen = raw ? locals : previewLocals;
  const world = computeWorld ? worldFromLocals(skeleton, chosen) : {};
  return {
    ok: true,
    clip_id: clipId,
    frame: clamped,
    fps: clip.fps,
    seconds: clamped / clip.fps,
    locals,
    preview_locals: previewLocals,
    world,
    root_delta: rootDelta,
    root_id: rootId,
    skeleton,
  };
}

// --- Analytic Two-Bone IK (Exact Mirror of PlayForge Spec) ---
export function solveTwoBoneIK(skeleton, original, node) {
  const byId = {};
  for (const b of skeleton.bones) byId[b.id] = b;
  const rootB = byId[node.ikRootBone];
  const midB = byId[node.ikMidBone];
  const tipB = byId[node.ikTipBone];
  if (!rootB || !midB || !tipB || midB.parentId !== rootB.id || tipB.parentId !== midB.id) {
    return { ok: false, error: { code: 'IK_INVALID_CHAIN', message: 'Root → Mid → Tip 직접 연결 체인이 필요합니다.' }, diagnostics: [] };
  }
  const world = worldFromLocals(skeleton, original);
  const pRoot = world[rootB.id].origin;
  const pMid = world[midB.id].origin;
  const pTip = world[tipB.id].origin;
  const len1 = v3Dist(pRoot, pMid);
  const len2 = v3Dist(pMid, pTip);
  if (len1 < 1e-6 || len2 < 1e-6) {
    return { ok: false, error: { code: 'IK_ZERO_LENGTH', message: '본 길이는 0보다 커야 합니다.' }, diagnostics: [] };
  }
  const target = node.ikTarget;
  const pole = node.ikPole;
  const diagnostics = [];
  let dirVec = v3Sub(target, pRoot);
  const reqDist = v3Len(dirVec);
  if (reqDist < 1e-6) {
    dirVec = v3Sub(pTip, pRoot);
    if (v3Len(dirVec) < 1e-6) dirVec = v3Sub(pMid, pRoot);
    diagnostics.push({ level: 'warning', code: 'IK_TARGET_AT_ROOT', message: 'Target이 Root와 겹칩니다.' });
  }
  const dir = v3Norm(dirVec);
  const minD = Math.max(Math.abs(len1 - len2), 1e-6);
  const maxD = len1 + len2;
  const dist = Math.max(minD, Math.min(maxD, reqDist));
  const clamped = Math.abs(dist - reqDist) > 1e-5;
  if (clamped) diagnostics.push({ level: 'warning', code: 'IK_TARGET_CLAMPED', message: 'Target이 도달 범위를 벗어나 클램프되었습니다.' });

  let bend = v3Sub(pole, pRoot);
  bend = v3Sub(bend, v3Scale(dir, v3Dot(bend, dir)));
  if (v3Len(bend) < 1e-6) {
    bend = v3Sub(pMid, pRoot);
    bend = v3Sub(bend, v3Scale(dir, v3Dot(bend, dir)));
    if (v3Len(bend) < 1e-6) {
      const ref = Math.abs(dir[1]) > 0.8 ? [1, 0, 0] : [0, 1, 0];
      bend = v3Sub(ref, v3Scale(dir, v3Dot(ref, dir)));
    }
  }
  bend = v3Norm(bend);

  const along = (len1 * len1 + dist * dist - len2 * len2) / (2 * dist);
  const height = Math.sqrt(Math.max(0, len1 * len1 - along * along));
  const solvedMid = v3Add(v3Add(pRoot, v3Scale(dir, along)), v3Scale(bend, height));
  const solvedTip = v3Add(pRoot, v3Scale(dir, dist));

  const solved = { ...original };
  solved[rootB.id] = deepClone(original[rootB.id]);
  solved[midB.id] = deepClone(original[midB.id]);

  const setWorldRot = (bone, wMap, newWorldBasis) => {
    const pBasis = bone.parentId == null ? basisIdentity() : basisOrthonormalize(wMap[bone.parentId].basis);
    const localB = basisMul(basisTranspose(pBasis), newWorldBasis);
    solved[bone.id].rotation = basisToEulerZYXDeg(localB);
  };

  const qRoot = quatFromTo(v3Sub(pMid, pRoot), v3Sub(solvedMid, pRoot));
  setWorldRot(rootB, world, basisMul(quatToBasis(qRoot), basisOrthonormalize(world[rootB.id].basis)));

  const w2 = worldFromLocals(skeleton, solved);
  const cMid = w2[midB.id].origin;
  const cTip = w2[tipB.id].origin;
  const qMid = quatFromTo(v3Sub(cTip, cMid), v3Sub(solvedTip, cMid));
  setWorldRot(midB, w2, basisMul(quatToBasis(qMid), basisOrthonormalize(w2[midB.id].basis)));

  const weight = node.weight != null ? Number(node.weight) : 1.0;
  if (weight < 1.0) {
    for (const b of [rootB, midB]) {
      const qa = basisToQuat(basisFromEulerZYXDeg(original[b.id].rotation));
      const qb = basisToQuat(basisFromEulerZYXDeg(solved[b.id].rotation));
      solved[b.id].rotation = basisToEulerZYXDeg(quatToBasis(quatSlerp(qa, qb, weight)));
    }
  }

  const w3 = worldFromLocals(skeleton, solved);
  const actualTip = w3[tipB.id].origin;
  return {
    ok: true,
    locals: solved,
    diagnostics,
    info: {
      root_bone: rootB.id,
      mid_bone: midB.id,
      tip_bone: tipB.id,
      target: [...target],
      pole: [...pole],
      tip: [...actualTip],
      tip_distance: v3Dist(actualTip, target),
      clamped,
      weight,
    },
  };
}

// --- Stateless Motion Graph Evaluator ---
function maskDescendants(skeleton, roots) {
  const sel = new Set();
  if (!roots || roots.length === 0) {
    for (const b of skeleton.bones) sel.add(b.id);
    return sel;
  }
  for (const r of roots) sel.add(r);
  for (let pass = 0; pass < skeleton.bones.length; pass++) {
    let added = false;
    for (const b of skeleton.bones) {
      if (b.parentId && sel.has(b.parentId) && !sel.has(b.id)) {
        sel.add(b.id);
        added = true;
      }
    }
    if (!added) break;
  }
  return sel;
}

function blendPoses(a, b, weight, mask) {
  const sel = maskDescendants(a.skeleton, mask);
  const locals = { ...a.locals };
  let rootDelta = a.root_delta;
  for (const bone of a.skeleton.bones) {
    if (!sel.has(bone.id)) continue;
    const fa = a.locals[bone.id];
    const fb = b.locals[bone.id];
    const qa = basisToQuat(basisFromEulerZYXDeg(fa.rotation));
    const qb = basisToQuat(basisFromEulerZYXDeg(fb.rotation));
    locals[bone.id] = {
      translation: v3Lerp(fa.translation, fb.translation, weight),
      rotation: basisToEulerZYXDeg(quatToBasis(quatSlerp(qa, qb, weight))),
      scale: v3Lerp(fa.scale, fb.scale, weight),
    };
    if (bone.parentId == null) rootDelta = v3Lerp(a.root_delta, b.root_delta, weight);
  }
  return { kind: 'pose', locals, skeleton: a.skeleton, root_delta: rootDelta };
}

export function evaluateGraph(doc, seconds = 0, parameters = {}, outputId = '') {
  const settings = { ...doc.defaultParameters, ...parameters };
  const nodes = {};
  const outputs = [];
  for (const n of doc.nodes || []) {
    nodes[n.id] = n;
    if (n.type === 'output') outputs.push(n.id);
  }
  const inputs = {};
  for (const e of doc.edges || []) inputs[`${e.to}:${e.port}`] = e.from;
  const outId = outputId || (outputs.includes('output') ? 'output' : outputs[0] || '');
  const state = { doc, seconds: Math.max(0, Number(seconds) || 0), params: settings, nodes, inputs, cache: {}, weights: {}, samples: {}, ik: {}, diagnostics: [] };

  const evalInput = (nid, port) => {
    const src = inputs[`${nid}:${port}`];
    return src ? evalNode(src) : null;
  };

  const sampleClipNode = (node, restOnly = false) => {
    const cid = node.clipAssetId;
    const lib = doc.animationLibrary;
    const clip = lib.clips[cid];
    if (!clip) {
      state.diagnostics.push({ level: 'error', code: 'MISSING_CLIP', node_id: node.id, message: '클립이 바인딩되지 않았습니다.' });
      return null;
    }
    const skel = lib.skeletons[clip.skeletonId];
    if (restOnly) {
      const locals = {};
      for (const b of skel.bones) locals[b.id] = { translation: [...b.translation], rotation: [...b.rotation], scale: [...b.scale] };
      return { kind: 'pose', locals, skeleton: skel, root_delta: [0, 0, 0] };
    }
    const start = Number(clip.rangeStart || 0);
    const end = Number(clip.rangeEnd || clip.durationFrames);
    const span = Math.max(1, end - start);
    const speed = Number(node.playbackSpeed ?? 1.0);
    const phase = Number(node.phaseOffset ?? 0.0);
    const loop = node.loop ?? clip.loop;
    const elapsed = state.seconds * clip.fps * speed + phase * span;
    const offset = loop ? ((elapsed % span) + span) % span : Math.max(0, Math.min(span, elapsed));
    const frame = start + offset;
    const sp = samplePose(doc, cid, frame, false, false);
    if (!sp.ok) return null;
    state.samples[node.id] = { clip_id: cid, frame, loop, playback_speed: speed };
    return { kind: 'pose', locals: sp.preview_locals, skeleton: skel, root_delta: sp.root_delta };
  };

  function evalNode(id) {
    if (state.cache[id] !== undefined) return state.cache[id];
    const node = nodes[id];
    if (!node) return null;
    const enabled = node.enabled !== false;
    let res = null;
    if (node.type === 'clip') {
      res = sampleClipNode(node, !enabled);
    } else if (node.type === 'param') {
      res = { kind: 'float', value: enabled ? Number(settings[node.parameterName || 'speed'] || 0) : 0 };
    } else if (node.type === 'blend' || node.type === 'blend2') {
      let amounts;
      if (node.type === 'blend') {
        const inp = evalInput(id, 'speed');
        const val = inp ? inp.value : Number(settings.speed || 0);
        const pos = node.blendPositions || node.positions || [0.0, 2.2, 6.0];
        if (!enabled || val <= pos[0]) amounts = { a: 1, b: 0, c: 0 };
        else if (val >= pos[2]) amounts = { a: 0, b: 0, c: 1 };
        else if (val <= pos[1]) {
          const w = (val - pos[0]) / Math.max(1e-6, pos[1] - pos[0]);
          amounts = { a: 1 - w, b: w, c: 0 };
        } else {
          const w = (val - pos[1]) / Math.max(1e-6, pos[2] - pos[1]);
          amounts = { a: 0, b: 1 - w, c: w };
        }
      } else {
        const inp = evalInput(id, 'weight');
        const val = enabled ? Math.max(0, Math.min(1, inp ? inp.value : Number(node.weight ?? settings.blend ?? 0.5))) : 0;
        amounts = { a: 1 - val, b: val };
      }
      state.weights[id] = amounts;
      let acc = 0;
      for (const [port, w] of Object.entries(amounts)) {
        if (w <= 0) continue;
        const inc = evalInput(id, port);
        if (!inc) { res = null; break; }
        res = !res ? { ...inc, locals: deepClone(inc.locals) } : blendPoses(res, inc, w / (acc + w), []);
        acc += w;
      }
    } else if (node.type === 'layer') {
      res = evalInput(id, 'base');
      const w = enabled ? Math.max(0, Math.min(1, Number(node.weight ?? settings.blend ?? 0))) : 0;
      state.weights[id] = { base: 1 - w, overlay: w };
      if (res && w > 0 && node.clipAssetId) {
        const ov = sampleClipNode(node, false);
        if (ov) res = blendPoses(res, ov, w, node.maskBones || []);
      }
    } else if (node.type === 'ik') {
      res = evalInput(id, 'pose');
      if (enabled && res && node.ikRootBone && node.ikMidBone && node.ikTipBone && node.ikTarget && node.ikPole) {
        const solved = solveTwoBoneIK(res.skeleton, res.locals, node);
        if (solved.ok) {
          res = { ...res, locals: solved.locals };
          state.ik[id] = solved.info;
          state.weights[id] = { influence: solved.info.weight };
          state.diagnostics.push(...solved.diagnostics);
        } else {
          state.diagnostics.push({ level: 'error', ...solved.error, node_id: id });
        }
      }
    } else if (node.type === 'output') {
      res = evalInput(id, 'pose');
    }
    state.cache[id] = res;
    return res;
  }

  const finalPose = evalNode(outId);
  if (!finalPose || finalPose.kind !== 'pose') {
    return { ok: false, world: {}, locals: {}, skeleton: {}, weights: state.weights, ik: {}, diagnostics: state.diagnostics };
  }
  const world = worldFromLocals(finalPose.skeleton, finalPose.locals);
  return {
    ok: true,
    world,
    locals: finalPose.locals,
    skeleton: finalPose.skeleton,
    root_delta: finalPose.root_delta,
    weights: state.weights,
    samples: state.samples,
    ik: state.ik,
    diagnostics: state.diagnostics,
    output_id: outId,
    seconds: state.seconds,
    parameters: settings,
  };
}

// --- Graph Bake -> New Editable Clip ---
export function bakeGraphToClip(doc, { clipId, name, fps = 30, durationFrames = 60, parameters = {}, sourceCommitId = '' }) {
  const first = evaluateGraph(doc, 0, parameters);
  if (!first.ok) return { ok: false, error: { code: 'BAKE_FAILED', message: '그래프 포즈를 계산할 수 없습니다.' } };
  const skel = first.skeleton;
  const tracks = {};
  const axes = ['x', 'y', 'z'];
  const props = ['translation', 'rotation', 'scale'];
  for (const bone of skel.bones) {
    for (const prop of props) {
      for (let ai = 0; ai < 3; ai++) {
        const tid = `${bone.id}.${prop}.${axes[ai]}`;
        tracks[tid] = { id: tid, boneId: bone.id, property: prop, axis: axes[ai], keys: [] };
      }
    }
  }
  for (let f = 0; f <= durationFrames; f++) {
    const ev = evaluateGraph(doc, f / fps, parameters);
    if (!ev.ok) continue;
    for (const bone of skel.bones) {
      const loc = ev.locals[bone.id];
      for (const prop of props) {
        for (let ai = 0; ai < 3; ai++) {
          const tid = `${bone.id}.${prop}.${axes[ai]}`;
          tracks[tid].keys.push({
            id: `key_${f}`,
            frame: f,
            value: Number(loc[prop][ai]),
            interpolation: 'linear',
            inTangent: 0,
            outTangent: 0,
          });
        }
      }
    }
  }
  // Prune constant rest tracks to keep clip lean
  for (const tid of Object.keys(tracks)) {
    const tr = tracks[tid];
    const bone = skel.bones.find((b) => b.id === tr.boneId);
    const ai = tr.axis === 'x' ? 0 : tr.axis === 'y' ? 1 : 2;
    const rest = bone[tr.property][ai];
    const maxDev = tr.keys.reduce((m, k) => Math.max(m, Math.abs(k.value - rest)), 0);
    if (maxDev < 1e-4) delete tracks[tid];
  }
  const clip = {
    id: clipId,
    name,
    skeletonId: skel.id,
    fps,
    durationFrames,
    rangeStart: 0,
    rangeEnd: durationFrames,
    loop: true,
    rootMotion: 'in_place',
    tracks,
    source: {
      kind: 'graph-bake',
      sourceCommitId,
      parameters: { ...parameters },
      fps,
      durationFrames,
      engineAgnostic: true,
    },
  };
  return { ok: true, clip };
}

// --- Semantic Commands & Diff Engine ---
export function diffDocuments(before, after, path = '', target = 'document') {
  if (before === after) return [];
  if (before == null || after == null || typeof before !== 'object' || typeof after !== 'object') {
    return [{ target, path, op: before == null ? 'add' : after == null ? 'remove' : 'set', before, after }];
  }
  if (Array.isArray(before) && Array.isArray(after)) {
    const identified = (arr) => arr.every((x) => x && typeof x === 'object' && typeof x.id === 'string');
    if (identified(before) && identified(after)) {
      const o = Object.fromEntries(before.map((x) => [x.id, x]));
      const n = Object.fromEntries(after.map((x) => [x.id, x]));
      return diffDocuments(o, n, path, target);
    }
    if (JSON.stringify(before) === JSON.stringify(after)) return [];
    return [{ target, path, op: 'set', before, after }];
  }
  const changes = [];
  const keys = new Set([...Object.keys(before), ...Object.keys(after)]);
  for (const key of keys) {
    let nextTarget = target;
    if (path === 'animationLibrary.clips') nextTarget = `clip:${key}`;
    else if (path === 'animationLibrary.skeletons') nextTarget = `skeleton:${key}`;
    const nextPath = path ? `${path}.${key}` : key;
    changes.push(...diffDocuments(before[key], after[key], nextPath, nextTarget));
  }
  return changes;
}

function findOrCreateTrack(clip, boneId, property, axis) {
  for (const tr of Object.values(clip.tracks)) {
    if (tr.boneId === boneId && tr.property === property && tr.axis === axis) return tr;
  }
  const tid = `${boneId}.${property}.${axis}`;
  clip.tracks[tid] = { id: tid, boneId, property, axis, keys: [] };
  return clip.tracks[tid];
}

export function previewCommands(document, commands) {
  if (!Array.isArray(commands) || commands.length === 0) {
    return { ok: false, error: { code: 'INVALID_BATCH', message: '1개 이상의 JSON 명령 배열이 필요합니다.' } };
  }
  const draft = deepClone(document);
  for (let i = 0; i < commands.length; i++) {
    const c = commands[i];
    if (!c || typeof c !== 'object' || !c.op) {
      return { ok: false, error: { code: 'INVALID_COMMAND', message: `명령 #${i}에 op 필드가 필요합니다.` } };
    }
    const lib = draft.animationLibrary;
    const clip = c.clip_id ? lib.clips[c.clip_id] : null;
    switch (c.op) {
      case 'set_parameters':
        for (const [k, v] of Object.entries(c.values || {})) {
          if (['speed', 'turn', 'blend'].includes(k) && Number.isFinite(Number(v))) {
            draft.defaultParameters[k] = Number(v);
          }
        }
        break;
      case 'set_node': {
        const node = (draft.nodes || []).find((n) => n.id === c.node_id);
        if (!node) return { ok: false, error: { code: 'MISSING_NODE', message: `노드를 찾을 수 없습니다: ${c.node_id}` } };
        const vals = c.values || {};
        const keyMap = {
          clip_asset_id: 'clipAssetId',
          playback_speed: 'playbackSpeed',
          phase_offset: 'phaseOffset',
          blend_positions: 'blendPositions',
          mask_bones: 'maskBones',
          ik_root_bone: 'ikRootBone',
          ik_mid_bone: 'ikMidBone',
          ik_tip_bone: 'ikTipBone',
          ik_target: 'ikTarget',
          ik_pole: 'ikPole',
        };
        for (const [k, v] of Object.entries(vals)) {
          node[keyMap[k] || k] = deepClone(v);
        }
        break;
      }
      case 'set_event_range': {
        const ev = (draft.events || []).find((e) => e.id === c.event_id);
        if (!ev) return { ok: false, error: { code: 'MISSING_EVENT', message: `이벤트를 찾을 수 없습니다: ${c.event_id}` } };
        ev.start = Math.max(0, Math.min(179, Math.round(Number(c.start))));
        ev.end = Math.max(ev.start + 1, Math.min(180, Math.round(Number(c.end))));
        break;
      }
      case 'set_event_strength': {
        const ev = (draft.events || []).find((e) => e.id === c.event_id);
        if (!ev) return { ok: false, error: { code: 'MISSING_EVENT', message: `이벤트를 찾을 수 없습니다: ${c.event_id}` } };
        ev.strength = Math.max(0, Math.min(1, Number(c.value)));
        break;
      }
      case 'set_event_enabled': {
        const ev = (draft.events || []).find((e) => e.id === c.event_id);
        if (!ev) return { ok: false, error: { code: 'MISSING_EVENT', message: `이벤트를 찾을 수 없습니다: ${c.event_id}` } };
        ev.enabled = Boolean(c.enabled);
        break;
      }
      case 'set_physics':
        Object.assign(draft.physics, c.values || {});
        break;
      case 'asset_set_key': {
        if (!clip) return { ok: false, error: { code: 'CLIP_NOT_FOUND', message: '클립을 찾을 수 없습니다.' } };
        const tr = findOrCreateTrack(clip, c.bone_id, c.property, c.axis);
        const f = Math.max(0, Math.min(clip.durationFrames, Math.round(Number(c.frame))));
        let existing = tr.keys.find((k) => k.frame === f);
        if (existing) {
          existing.value = Number(c.value);
          if (c.interpolation) existing.interpolation = c.interpolation;
          if (c.in_tangent != null) existing.inTangent = Number(c.in_tangent);
          if (c.out_tangent != null) existing.outTangent = Number(c.out_tangent);
        } else {
          tr.keys.push({
            id: `key_${f}_${Date.now().toString(36).slice(-3)}`,
            frame: f,
            value: Number(c.value),
            interpolation: c.interpolation || 'cubic',
            inTangent: Number(c.in_tangent || 0),
            outTangent: Number(c.out_tangent || 0),
          });
          tr.keys.sort((a, b) => a.frame - b.frame);
        }
        break;
      }
      case 'asset_delete_key': {
        if (!clip) return { ok: false, error: { code: 'CLIP_NOT_FOUND', message: '클립을 찾을 수 없습니다.' } };
        const tr = clip.tracks[c.track_id];
        if (tr) tr.keys = tr.keys.filter((k) => k.id !== c.key_id);
        break;
      }
      case 'asset_transform_keys': {
        if (!clip) return { ok: false, error: { code: 'CLIP_NOT_FOUND', message: '클립을 찾을 수 없습니다.' } };
        const sel = c.selection || [];
        const offset = Math.round(Number(c.frame_offset || 0));
        const valOffset = Number(c.value_offset || 0);
        // Check collisions before applying atomically
        if (c.mode === 'move' || c.mode === 'duplicate') {
          for (const item of sel) {
            const tr = clip.tracks[item.track_id];
            if (!tr) continue;
            const k = tr.keys.find((x) => x.id === item.key_id);
            if (!k) continue;
            const nf = k.frame + offset;
            if (nf < 0 || nf > clip.durationFrames) {
              return { ok: false, error: { code: 'FRAME_OUT_OF_RANGE', message: `이동 후 프레임(${nf})이 클립 범위를 벗어납니다.` } };
            }
          }
        }
        for (const item of sel) {
          const tr = clip.tracks[item.track_id];
          if (!tr) continue;
          const idx = tr.keys.findIndex((x) => x.id === item.key_id);
          if (idx < 0) continue;
          const k = tr.keys[idx];
          if (c.mode === 'move') {
            k.frame += offset;
            k.value += valOffset;
          } else if (c.mode === 'duplicate') {
            const nf = k.frame + offset;
            if (!tr.keys.some((x) => x.frame === nf)) {
              tr.keys.push({ ...deepClone(k), id: `key_${nf}_${Math.random().toString(36).slice(2, 6)}`, frame: nf, value: k.value + valOffset });
            }
          } else if (c.mode === 'delete') {
            tr.keys.splice(idx, 1);
          } else if (c.mode === 'interpolation' && c.interpolation) {
            k.interpolation = c.interpolation;
          }
          tr.keys.sort((a, b) => a.frame - b.frame);
        }
        break;
      }
      case 'asset_paste_keys': {
        if (!clip || !c.clipboard || !Array.isArray(c.clipboard.keys)) {
          return { ok: false, error: { code: 'INVALID_CLIPBOARD', message: '붙여넣을 키 클립보드가 비어 있습니다.' } };
        }
        const baseFrame = Math.round(Number(c.frame || 0));
        for (const item of c.clipboard.keys) {
          const tr = findOrCreateTrack(clip, item.bone_id, item.property, item.axis);
          const nf = baseFrame + Math.round(Number(item.frame_delta || 0));
          if (nf < 0 || nf > clip.durationFrames) {
            return { ok: false, error: { code: 'PASTE_RANGE', message: `붙여넣기 프레임(${nf})이 범위를 벗어납니다.` } };
          }
          if (tr.keys.some((k) => k.frame === nf)) {
            return { ok: false, error: { code: 'KEY_COLLISION', message: `프레임 ${nf}에 이미 키가 있어 충돌합니다.` } };
          }
        }
        for (const item of c.clipboard.keys) {
          const tr = findOrCreateTrack(clip, item.bone_id, item.property, item.axis);
          const nf = baseFrame + Math.round(Number(item.frame_delta || 0));
          tr.keys.push({
            id: `key_${nf}_${Math.random().toString(36).slice(2, 6)}`,
            frame: nf,
            value: Number(item.value),
            interpolation: item.interpolation || 'cubic',
            inTangent: Number(item.inTangent || 0),
            outTangent: Number(item.outTangent || 0),
          });
          tr.keys.sort((a, b) => a.frame - b.frame);
        }
        break;
      }
      case 'asset_set_settings': {
        if (!clip) return { ok: false, error: { code: 'CLIP_NOT_FOUND', message: '클립을 찾을 수 없습니다.' } };
        const v = c.values || {};
        if (v.name) clip.name = String(v.name);
        if (v.fps) clip.fps = Math.max(1, Math.min(120, Math.round(Number(v.fps))));
        if (v.durationFrames) clip.durationFrames = Math.max(1, Math.min(36000, Math.round(Number(v.durationFrames))));
        if (v.rangeStart != null) clip.rangeStart = Math.max(0, Math.round(Number(v.rangeStart)));
        if (v.rangeEnd != null) clip.rangeEnd = Math.min(clip.durationFrames, Math.round(Number(v.rangeEnd)));
        if (v.loop != null) clip.loop = Boolean(v.loop);
        if (v.rootMotion) clip.rootMotion = String(v.rootMotion);
        break;
      }
      case 'asset_import_clip': {
        if (!c.clip || !c.clip.id) return { ok: false, error: { code: 'INVALID_CLIP', message: '가져올 클립 데이터가 올바르지 않습니다.' } };
        if (c.skeleton && c.skeleton.id) lib.skeletons[c.skeleton.id] = deepClone(c.skeleton);
        lib.clips[c.clip.id] = deepClone(c.clip);
        break;
      }
      case 'asset_duplicate_clip': {
        const src = lib.clips[c.source_clip_id];
        if (!src) return { ok: false, error: { code: 'CLIP_NOT_FOUND', message: '복제할 원본 클립이 없습니다.' } };
        const copy = deepClone(src);
        copy.id = c.clip_id;
        copy.name = c.name || `${src.name}_Copy`;
        lib.clips[copy.id] = copy;
        break;
      }
      default:
        return { ok: false, error: { code: 'UNSUPPORTED_OP', message: `지원하지 않는 명령: ${c.op}` } };
    }
  }
  return { ok: true, document: draft, changes: diffDocuments(document, draft) };
}

// --- Immutable Commit Journal (Undo / Redo / Review / Fork / Replay) ---
export class MotionJournal {
  constructor(initialDoc) {
    this.loadDocument(initialDoc);
  }

  loadDocument(initialDoc, label = '초기 문서 (Universal Canonical)') {
    const now = new Date().toISOString();
    this.sessionId = `web-universal-${Date.now()}`;
    this.createdAt = now;
    this.revision = 0;
    this.branchId = 'b000';
    this.cursorId = 'c000';
    this.reviewId = '';
    this.document = deepClone(initialDoc);
    this.entries = [{
      id: 'c000',
      parentId: null,
      branchId: 'b000',
      source: 'user',
      label,
      tool: 'baseline',
      arguments: {},
      revision: 0,
      createdAt: now,
      changes: [],
      snapshot: deepClone(initialDoc),
    }];
    this.branches = [{
      id: 'b000',
      label: 'Main',
      headId: 'c000',
      forkedFromId: null,
      parentBranchId: null,
      createdAt: now,
    }];
    this.artifacts = [];
  }

  loadSession(session) {
    if (!session || !Array.isArray(session.commits) || session.commits.length === 0) {
      return { ok: false, error: { code: 'INVALID_SESSION', message: '유효한 playforge.motion-journal/v1 세션이 아닙니다.' } };
    }
    this.sessionId = session.sessionId || `imported-${Date.now()}`;
    this.createdAt = session.createdAt || new Date().toISOString();
    this.revision = Number(session.revision || session.commits.length - 1);
    this.entries = deepClone(session.commits);
    this.branches = deepClone(session.branches || [{ id: 'b000', label: 'Main', headId: this.entries[this.entries.length - 1].id, forkedFromId: null, parentBranchId: null }]);
    this.branchId = session.branchId || this.branches[0].id;
    this.cursorId = session.cursorId || this.entries[this.entries.length - 1].id;
    this.reviewId = session.reviewId || '';
    this.artifacts = deepClone(session.artifactEvents || []);
    const cur = this.entry(this.cursorId) || this.entries[this.entries.length - 1];
    this.document = deepClone(cur.snapshot);
    return { ok: true, commits: this.entries.length, revision: this.revision };
  }

  exportSession() {
    return {
      schema: JOURNAL_SCHEMA,
      scope: 'universal-web-engine-agnostic',
      sessionId: this.sessionId,
      createdAt: this.createdAt,
      revision: this.revision,
      branchId: this.branchId,
      cursorId: this.cursorId,
      headId: this.branch(this.branchId)?.headId || this.cursorId,
      reviewId: this.reviewId || null,
      branches: deepClone(this.branches),
      commits: deepClone(this.entries),
      artifactEvents: deepClone(this.artifacts),
    };
  }

  entry(id) { return this.entries.find((e) => e.id === id) || null; }
  branch(id) { return this.branches.find((b) => b.id === id) || null; }
  selectedId() { return this.reviewId || this.cursorId; }
  activeDocument() {
    const e = this.entry(this.selectedId());
    return e ? e.snapshot : this.document;
  }
  parentDocument() {
    const e = this.entry(this.selectedId());
    if (!e || !e.parentId) return null;
    const p = this.entry(e.parentId);
    return p ? p.snapshot : null;
  }

  pathTo(commitId) {
    const out = [];
    const seen = new Set();
    let cur = this.entry(commitId);
    while (cur && !seen.has(cur.id)) {
      seen.add(cur.id);
      out.unshift(cur.id);
      cur = cur.parentId ? this.entry(cur.parentId) : null;
    }
    return out;
  }

  canUndo() {
    if (this.reviewId) return false;
    const b = this.branch(this.branchId);
    const path = this.pathTo(b ? b.headId : this.cursorId);
    return path.indexOf(this.cursorId) > 0;
  }

  canRedo() {
    if (this.reviewId) return false;
    const b = this.branch(this.branchId);
    const path = this.pathTo(b ? b.headId : this.cursorId);
    const idx = path.indexOf(this.cursorId);
    return idx >= 0 && idx < path.length - 1;
  }

  applyCommands(commands, label, source = 'user', expectedRevision = -1) {
    if (this.reviewId) {
      return { ok: false, error: { code: 'READ_ONLY', message: 'Review 모드입니다. Live로 복귀하거나 Fork하세요.' } };
    }
    if (expectedRevision >= 0 && expectedRevision !== this.revision) {
      return { ok: false, error: { code: 'STALE_REVISION', message: `문서 revision이 변경되었습니다 (요청 r${expectedRevision} ≠ 현재 r${this.revision}).` } };
    }
    const prev = previewCommands(this.document, commands);
    if (!prev.ok) return prev;
    if (prev.changes.length === 0) return { ok: true, unchanged: true, commitId: this.cursorId, revision: this.revision };
    const b = this.branch(this.branchId);
    if (b && b.headId !== this.cursorId) {
      this._createBranch(this.cursorId, '편집 분기');
    }
    const cid = `c${String(this.entries.length).padStart(3, '0')}`;
    const parentId = this.cursorId;
    this.revision += 1;
    const commit = {
      id: cid,
      parentId,
      branchId: this.branchId,
      source,
      label,
      tool: 'motion_apply_commands',
      arguments: { commands: deepClone(commands) },
      revision: this.revision,
      createdAt: new Date().toISOString(),
      changes: prev.changes,
      snapshot: deepClone(prev.document),
    };
    this.entries.push(commit);
    this.cursorId = cid;
    this.branch(this.branchId).headId = cid;
    this.document = deepClone(prev.document);
    return { ok: true, commitId: cid, revision: this.revision, changes: prev.changes };
  }

  undo() {
    if (!this.canUndo()) return { ok: false };
    const cur = this.entry(this.cursorId);
    this.cursorId = cur.parentId;
    this.document = deepClone(this.entry(this.cursorId).snapshot);
    this.revision += 1;
    return { ok: true, commitId: this.cursorId };
  }

  redo() {
    if (!this.canRedo()) return { ok: false };
    const b = this.branch(this.branchId);
    const path = this.pathTo(b.headId);
    const idx = path.indexOf(this.cursorId);
    this.cursorId = path[idx + 1];
    this.document = deepClone(this.entry(this.cursorId).snapshot);
    this.revision += 1;
    return { ok: true, commitId: this.cursorId };
  }

  review(commitId = '') {
    if (commitId && !this.entry(commitId)) return { ok: false };
    this.reviewId = commitId;
    return { ok: true, reviewId: this.reviewId };
  }

  _createBranch(fromCommitId, label) {
    const bid = `b${String(this.branches.length).padStart(3, '0')}`;
    const prev = this.branchId;
    this.branchId = bid;
    this.branches.push({
      id: bid,
      label,
      headId: fromCommitId,
      forkedFromId: fromCommitId,
      parentBranchId: prev,
      createdAt: new Date().toISOString(),
    });
    return bid;
  }

  fork(commitId, label = '수정안 분기') {
    const target = this.entry(commitId);
    if (!target) return { ok: false };
    const bid = this._createBranch(commitId, label);
    this.cursorId = commitId;
    this.reviewId = '';
    this.document = deepClone(target.snapshot);
    this.revision += 1;
    return { ok: true, branchId: bid, commitId };
  }
}

// --- SHA-256 Provenance Digest ---
export async function sha256Hex(text) {
  const bytes = new TextEncoder().encode(text);
  if (globalThis.crypto && globalThis.crypto.subtle) {
    const hash = await globalThis.crypto.subtle.digest('SHA-256', bytes);
    return [...new Uint8Array(hash)].map((b) => b.toString(16).padStart(2, '0')).join('');
  }
  // Deterministic fallback hash if non-HTTPS non-localhost context lacks subtle crypto
  let h1 = 0xdeadbeef, h2 = 0x41c6ce57;
  for (let i = 0; i < bytes.length; i++) {
    h1 = Math.imul(h1 ^ bytes[i], 2654435761);
    h2 = Math.imul(h2 ^ bytes[i], 1597334677);
  }
  return ((h1 >>> 0).toString(16).padStart(8, '0') + (h2 >>> 0).toString(16).padStart(8, '0')).repeat(4);
}

// --- Universal Exporters: ASCII FBX 7.4, glTF 2.0, Canonical JSON ---
export function exportAsciiFBX(doc, clipId, profileId = 'canonical', rootPolicy = 'in_place') {
  const profile = ENGINE_PROFILES[profileId] || ENGINE_PROFILES.canonical;
  const clip = doc.animationLibrary.clips[clipId];
  const skel = doc.animationLibrary.skeletons[clip.skeletonId];
  const frames = clip.durationFrames;
  const fps = clip.fps;
  const KTIME_SECOND = 46186158000;
  const stepTime = Math.round(KTIME_SECOND / fps);
  const upAxisInt = profile.upAxis === 'Z' ? 2 : 1;
  const unitCm = profile.unitScale === 100 ? 1.0 : 100.0;

  const lines = [
    '; FBX 7.4.0 project file',
    `; Generated by PlayForge Motion Studio (Engine-Agnostic Universal Web)`,
    `; Target Engine Profile: ${profile.name} | Clip: ${clip.name} | ${fps} FPS | ${frames}f | RootPolicy: ${rootPolicy}`,
    'FBXHeaderExtension:  {',
    '  FBXHeaderVersion: 1003',
    '  FBXVersion: 7400',
    '  Creator: "PlayForge Motion Studio Universal Web"',
    '}',
    'GlobalSettings:  {',
    '  Version: 1000',
    '  Properties70:  {',
    `    P: "UpAxis", "int", "Integer", "",${upAxisInt}`,
    '    P: "UpAxisSign", "int", "Integer", "",1',
    `    P: "UnitScaleFactor", "double", "Number", "",${unitCm}`,
    `    P: "CustomFrameRate", "double", "Number", "",${fps}`,
    '  }',
    '}',
    'Objects:  {',
  ];

  const baseId = 100000;
  const boneIds = {};
  skel.bones.forEach((b, idx) => {
    const mid = baseId + idx * 10;
    boneIds[b.id] = mid;
    const t = convertPointForEngine(b.translation, profile);
    const r = b.rotation;
    lines.push(
      `  Model: ${mid}, "Model::${b.id}", "LimbNode" {`,
      '    Version: 232',
      '    Properties70:  {',
      `      P: "Lcl Translation", "Lcl Translation", "", "A",${t[0].toFixed(6)},${t[1].toFixed(6)},${t[2].toFixed(6)}`,
      `      P: "Lcl Rotation", "Lcl Rotation", "", "A",${r[0].toFixed(4)},${r[1].toFixed(4)},${r[2].toFixed(4)}`,
      '    }',
      '  }',
    );
  });

  // Sample per-frame TRS curves for each bone
  const stackId = 900000;
  const layerId = 900001;
  lines.push(
    `  AnimationStack: ${stackId}, "AnimStack::${clip.name}", "" {`,
    '    Properties70:  {',
    `      P: "LocalStop", "KTime", "Time", "",${frames * stepTime}`,
    '    }',
    '  }',
    `  AnimationLayer: ${layerId}, "AnimLayer::BaseLayer", "" {}`,
  );

  const conns = [`  C: "OO",${layerId},${stackId}`];
  skel.bones.forEach((b) => {
    if (b.parentId && boneIds[b.parentId]) conns.push(`  C: "OO",${boneIds[b.id]},${boneIds[b.parentId]}`);
    else conns.push(`  C: "OO",${boneIds[b.id]},0`);
  });

  // Sample frames once
  const sampled = [];
  for (let f = 0; f <= frames; f++) {
    const sp = samplePose(doc, clipId, f, rootPolicy === 'preserve', false);
    sampled.push(rootPolicy === 'preserve' ? sp.locals : sp.preview_locals);
  }
  const times = sampled.map((_, f) => f * stepTime).join(',');

  let curveId = 200000;
  for (const b of skel.bones) {
    const cnT = curveId++;
    const cnR = curveId++;
    lines.push(`  AnimationCurveNode: ${cnT}, "AnimCurveNode::T", "" {}`);
    lines.push(`  AnimationCurveNode: ${cnR}, "AnimCurveNode::R", "" {}`);
    conns.push(`  C: "OO",${cnT},${layerId}`, `  C: "OP",${cnT},${boneIds[b.id]},"Lcl Translation"`);
    conns.push(`  C: "OO",${cnR},${layerId}`, `  C: "OP",${cnR},${boneIds[b.id]},"Lcl Rotation"`);

    const chNames = ['d|X', 'd|Y', 'd|Z'];
    for (let ai = 0; ai < 3; ai++) {
      const cT = curveId++;
      const valsT = sampled.map((loc) => convertPointForEngine(loc[b.id].translation, profile)[ai].toFixed(6)).join(',');
      lines.push(
        `  AnimationCurve: ${cT}, "AnimCurve::", "" {`,
        `    KeyTime: *${sampled.length} { a: ${times} }`,
        `    KeyValueFloat: *${sampled.length} { a: ${valsT} }`,
        '  }',
      );
      conns.push(`  C: "OP",${cT},${cnT},"${chNames[ai]}"`);

      const cR = curveId++;
      const valsR = sampled.map((loc) => Number(loc[b.id].rotation[ai]).toFixed(4)).join(',');
      lines.push(
        `  AnimationCurve: ${cR}, "AnimCurve::", "" {`,
        `    KeyTime: *${sampled.length} { a: ${times} }`,
        `    KeyValueFloat: *${sampled.length} { a: ${valsR} }`,
        '  }',
      );
      conns.push(`  C: "OP",${cR},${cnR},"${chNames[ai]}"`);
    }
  }

  lines.push('}', 'Connections:  {', ...conns, '}');
  return lines.join('\n') + '\n';
}

export function exportGltf2(doc, clipId, rootPolicy = 'in_place') {
  const clip = doc.animationLibrary.clips[clipId];
  const skel = doc.animationLibrary.skeletons[clip.skeletonId];
  const frames = clip.durationFrames;
  const fps = clip.fps;
  const numFrames = frames + 1;

  const boneIndex = {};
  skel.bones.forEach((b, i) => { boneIndex[b.id] = i; });
  const nodes = skel.bones.map((b) => {
    const q = basisToQuat(basisFromEulerZYXDeg(b.rotation));
    const children = skel.bones.filter((c) => c.parentId === b.id).map((c) => boneIndex[c.id]);
    const node = {
      name: b.id,
      translation: [...b.translation],
      rotation: q,
      scale: [...b.scale],
    };
    if (children.length) node.children = children;
    return node;
  });

  // Pack float32 buffers: [times (numFrames), for each bone: trans (numFrames*3), rot (numFrames*4)]
  const floatsPerBone = numFrames * 3 + numFrames * 4;
  const totalFloats = numFrames + skel.bones.length * floatsPerBone;
  const f32 = new Float32Array(totalFloats);
  for (let f = 0; f < numFrames; f++) f32[f] = f / fps;

  const sampled = [];
  for (let f = 0; f < numFrames; f++) {
    const sp = samplePose(doc, clipId, f, rootPolicy === 'preserve', false);
    sampled.push(rootPolicy === 'preserve' ? sp.locals : sp.preview_locals);
  }

  const bufferViews = [{ buffer: 0, byteOffset: 0, byteLength: numFrames * 4 }];
  const accessors = [{
    bufferView: 0,
    componentType: 5126,
    count: numFrames,
    type: 'SCALAR',
    min: [0],
    max: [frames / fps],
  }];
  const samplers = [];
  const channels = [];

  let cursor = numFrames;
  skel.bones.forEach((b, bi) => {
    const tOff = cursor;
    for (let f = 0; f < numFrames; f++) {
      const t = sampled[f][b.id].translation;
      f32[cursor++] = t[0]; f32[cursor++] = t[1]; f32[cursor++] = t[2];
    }
    const rOff = cursor;
    for (let f = 0; f < numFrames; f++) {
      const q = basisToQuat(basisFromEulerZYXDeg(sampled[f][b.id].rotation));
      f32[cursor++] = q[0]; f32[cursor++] = q[1]; f32[cursor++] = q[2]; f32[cursor++] = q[3];
    }
    const bvT = bufferViews.length;
    bufferViews.push({ buffer: 0, byteOffset: tOff * 4, byteLength: numFrames * 12 });
    const accT = accessors.length;
    accessors.push({ bufferView: bvT, componentType: 5126, count: numFrames, type: 'VEC3' });

    const bvR = bufferViews.length;
    bufferViews.push({ buffer: 0, byteOffset: rOff * 4, byteLength: numFrames * 16 });
    const accR = accessors.length;
    accessors.push({ bufferView: bvR, componentType: 5126, count: numFrames, type: 'VEC4' });

    const sT = samplers.length;
    samplers.push({ input: 0, interpolation: 'LINEAR', output: accT });
    channels.push({ sampler: sT, target: { node: bi, path: 'translation' } });

    const sR = samplers.length;
    samplers.push({ input: 0, interpolation: 'LINEAR', output: accR });
    channels.push({ sampler: sR, target: { node: bi, path: 'rotation' } });
  });

  const bytes = new Uint8Array(f32.buffer);
  let binStr = '';
  for (let i = 0; i < bytes.length; i += 8192) {
    binStr += String.fromCharCode(...bytes.subarray(i, i + 8192));
  }
  const b64 = btoa(binStr);
  const rootIndices = skel.bones.map((b, i) => (b.parentId == null ? i : -1)).filter((i) => i >= 0);

  return JSON.stringify({
    asset: {
      version: '2.0',
      generator: 'PlayForge Motion Studio Universal Web (Engine-Agnostic)',
    },
    scene: 0,
    scenes: [{ name: clip.name, nodes: rootIndices }],
    nodes,
    animations: [{ name: clip.name, channels, samplers }],
    buffers: [{ uri: `data:application/octet-stream;base64,${b64}`, byteLength: bytes.byteLength }],
    bufferViews,
    accessors,
  }, null, 2);
}

// --- Multi-Engine Live Integration Code Snippets ---
export function generateAdapterSnippet(engineId, originUrl) {
  const base = originUrl || 'http://127.0.0.1:4795';
  switch (engineId) {
    case 'unreal':
      return `# Unreal Engine 5 — Live Motion Bridge & FBX/JSON Importer (Editor Python)
import json, urllib.request, unreal

BRIDGE_URL = "${base}/api/universal/bridge/state"
state = json.loads(urllib.request.urlopen(BRIDGE_URL).read().decode("utf-8"))
print(f"[PlayForge -> UE5] Clip={state.get('clipId')} Frame={state.get('frame')} Revision=r{state.get('revision')}")

# Canonical (RH, Y-Up, m) -> UE5 (LH, Z-Up, cm): (x, y, z) -> (z*100, x*100, y*100)
for bone_id, trs in (state.get("locals") or {}).items():
    tx, ty, tz = trs["translation"]
    ue_pos = unreal.Vector(tz * 100.0, tx * 100.0, ty * 100.0)
    # Apply to Control Rig / LiveLink subject or import exported Z-Up ASCII FBX 7.4`;
    case 'unity':
      return `// Unity C# — Engine-Agnostic PlayForge Motion Bridge Client (Editor / Runtime)
using System.Net.Http;
using UnityEngine;

public class PlayForgeBridgeClient : MonoBehaviour {
    public string bridgeUrl = "${base}/api/universal/bridge/state";
    static readonly HttpClient Http = new HttpClient();

    // Canonical (RH, Y-Up, m) -> Unity (LH, Y-Up, m): mirror X axis
    public static Vector3 FromCanonicalPos(float x, float y, float z) => new Vector3(-x, y, z);

    public async void PullLatestPose() {
        string json = await Http.GetStringAsync(bridgeUrl);
        Debug.Log("[PlayForge -> Unity] Synced canonical pose payload (" + json.Length + " bytes)");
    }
}`;
    case 'godot':
      return `# Godot 4.x GDScript — Universal PlayForge Bridge Client (No Addon Lock-In)
extends Node
var http := HTTPRequest.new()

func _ready() -> void:
    add_child(http)
    http.request_completed.connect(_on_pose_received)
    http.request("${base}/api/universal/bridge/state")

func _on_pose_received(_res: int, code: int, _hdrs: PackedStringArray, body: PackedByteArray) -> void:
    if code == 200:
        var state: Dictionary = JSON.parse_string(body.get_string_from_utf8())
        print("[PlayForge -> Godot] Synced clip=%s frame=%s" % [state.get("clipId"), state.get("frame")])`;
    case 'threejs':
      return `// Three.js / WebGPU — Real-Time SSE Subscription & glTF 2.0 Loader
const stream = new EventSource("${base}/api/universal/bridge/events");
stream.addEventListener("pose", (ev) => {
  const { clipId, frame, locals, engineProfile } = JSON.parse(ev.data);
  // Canonical RH Y-Up meters maps 1:1 to Three.js / Babylon.js Skeleton bones!
  for (const [boneId, trs] of Object.entries(locals || {})) {
    const bone = skinnedMesh.skeleton.getBoneByName(boneId);
    if (bone) bone.position.set(...trs.translation);
  }
});`;
    default:
      return `// Custom C++ / Rust / Proprietary Engine — Open HTTP/SSE + Canonical JSON Contract
// 1. Poll or stream: GET ${base}/api/universal/bridge/state (or SSE /api/universal/bridge/events)
// 2. Schema: playforge.motion-document/v1 (meter / Y-up / ZYX Euler local TRS)
// 3. Or import standard glTF 2.0 (.gltf) / ASCII FBX 7.4 (.fbx) directly from Export panel.
curl -s "${base}/api/universal/bridge/state" | jq '{clipId, frame, revision, engineProfile}'`;
  }
}
