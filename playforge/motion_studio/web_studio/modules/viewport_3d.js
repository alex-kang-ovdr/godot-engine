/**
 * Shared-Context Three.js WebGL2 Multi-Viewport 3D Renderer
 *
 * Uses a SINGLE THREE.WebGLRenderer with setViewport + setScissor across all Studio slots
 * (preventing browser 8-16 WebGL context limits and VRAM duplication).
 * Supports:
 * - Real GLB skinned meshes (Hero 85 bones, Ninja 69 bones, Soldier 114 bones) + procedural fallback
 * - HAT 2015.1 Camera (LMB Orbit, MMB Pan, RMB/Wheel Dolly, WASDQZ, T Track, Y Zoom-to-AABB)
 * - 7 Debug Overlays: mesh, skel, joints, names, frames, tripod, bbox (+ root trail)
 * - Standalone AnimationMixer driver + PIE Live Link Binary v2 pose mirroring
 */

import * as THREE from 'three';
import { GLTFLoader } from '/vendor/three/loaders/GLTFLoader.js';

const MAX_DEBUG_BONES = 256;
const _tmpVec = new THREE.Vector3();
const _tmpVec2 = new THREE.Vector3();
const _tmpBox = new THREE.Box3();
const _tmpMat = new THREE.Matrix4();
const _tmpX = new THREE.Vector3();
const _tmpY = new THREE.Vector3();
const _tmpZ = new THREE.Vector3();

function createProceduralHumanoid() {
  const root = new THREE.Group();
  root.name = 'ProceduralRallyRig';
  const matBody = new THREE.MeshStandardMaterial({ color: 0x3b82f6, roughness: 0.45, metalness: 0.1 });
  const matAccent = new THREE.MeshStandardMaterial({ color: 0x4bd7af, roughness: 0.35, metalness: 0.2 });
  const matSkin = new THREE.MeshStandardMaterial({ color: 0xe6c2a5, roughness: 0.6 });
  const matGold = new THREE.MeshStandardMaterial({ color: 0xfde578, roughness: 0.3, metalness: 0.5 });

  const defs = [
    ['Root', -1, [0, 0, 0], null],
    ['Pelvis', 0, [0, 0.92, 0], [0.28, 0.14, 0.18], matBody],
    ['Spine', 1, [0, 0.22, 0], [0.26, 0.28, 0.18], matBody],
    ['Chest', 2, [0, 0.25, 0], [0.32, 0.24, 0.2], matAccent],
    ['Head', 3, [0, 0.26, 0], [0.18, 0.2, 0.18], matSkin],
    ['LeftUpperArm', 3, [-0.22, 0.08, 0], [0.09, 0.26, 0.09], matSkin],
    ['LeftForeArm', 5, [0, -0.26, 0], [0.08, 0.24, 0.08], matSkin],
    ['RightUpperArm', 3, [0.22, 0.08, 0], [0.09, 0.26, 0.09], matSkin],
    ['RightForeArm', 7, [0, -0.26, 0], [0.08, 0.24, 0.08], matSkin],
    ['Racquet', 8, [0, -0.28, 0.12], [0.04, 0.36, 0.2], matGold],
    ['LeftThigh', 1, [-0.11, -0.1, 0], [0.11, 0.38, 0.11], matBody],
    ['LeftShin', 10, [0, -0.4, 0], [0.09, 0.38, 0.09], matSkin],
    ['LeftFoot', 11, [0, -0.38, 0.06], [0.1, 0.07, 0.2], matAccent],
    ['RightThigh', 1, [0.11, -0.1, 0], [0.11, 0.38, 0.11], matBody],
    ['RightShin', 13, [0, -0.4, 0], [0.09, 0.38, 0.09], matSkin],
    ['RightFoot', 14, [0, -0.38, 0.06], [0.1, 0.07, 0.2], matAccent],
  ];

  const bones = [];
  const boneParents = [];
  for (let i = 0; i < defs.length; i++) {
    const [name, pIdx, pos, boxSize, mat] = defs[i];
    const b = new THREE.Bone();
    b.name = name;
    b.position.set(pos[0], pos[1], pos[2]);
    if (boxSize && mat) {
      const m = new THREE.Mesh(new THREE.BoxGeometry(boxSize[0], boxSize[1], boxSize[2]), mat);
      m.position.y = name === 'Head' ? 0.08 : (name.includes('Arm') || name.includes('Shin') || name.includes('Thigh') ? -boxSize[1] * 0.45 : 0);
      b.add(m);
    }
    if (pIdx >= 0) bones[pIdx].add(b);
    else root.add(b);
    bones.push(b);
    boneParents.push(pIdx);
  }
  return { root, bones, boneParents, clips: [], isProcedural: true };
}

class SlotViewportScene {
  constructor(slotId) {
    this.slotId = slotId;
    this.stageEl = null;
    this.hud2dCanvas = null;

    this.scene = new THREE.Scene();
    this.camera = new THREE.PerspectiveCamera(44, 1.5, 0.05, 500);
    this.cam = {
      yaw: 0.48,
      pitch: 0.24,
      dist: 3.1,
      target: new THREE.Vector3(0, 0.95, 0),
      tracking: false,
      mode: 'Orbit', // Orbit | Tracking | InputControl
    };
    this.overlays = {
      mesh: true,
      skel: true,
      joints: true,
      names: false,
      frames: false,
      tripod: true,
      bbox: true,
      trail: false,
    };

    // Lighting & Floor
    const hemi = new THREE.HemisphereLight(0xcbe2ff, 0x162233, 1.25);
    const key = new THREE.DirectionalLight(0xfff1dc, 2.2);
    key.position.set(3.5, 6.0, 4.5);
    const rim = new THREE.DirectionalLight(0x57dbff, 0.95);
    rim.position.set(-4.0, 3.0, -3.5);
    this.scene.add(hemi, key, rim);

    this.grid = new THREE.GridHelper(10, 20, 0x365b84, 0x1a2a40);
    this.scene.add(this.grid);

    // Character holder
    this.modelGroup = new THREE.Group();
    this.scene.add(this.modelGroup);
    this.loadedCharacter = '';
    this.loadedAssetUrl = '';
    this.bones = [];
    this.boneParents = [];
    this.mixer = null;
    this.actions = new Map();
    this.activeAction = null;
    this.activeClipName = '';
    this.clipNames = [];
    this.clipDurations = new Map();
    this.isProcedural = false;
    this._procTime = 0;

    // Pre-allocated GPU debug overlay geometries (Zero-GC per frame)
    this.skelPositions = new Float32Array(MAX_DEBUG_BONES * 2 * 3);
    this.skelGeo = new THREE.BufferGeometry();
    this.skelAttr = new THREE.BufferAttribute(this.skelPositions, 3);
    this.skelAttr.setUsage(THREE.DynamicDrawUsage);
    this.skelGeo.setAttribute('position', this.skelAttr);
    this.skelGeo.setDrawRange(0, 0);
    this.skelLines = new THREE.LineSegments(
      this.skelGeo,
      new THREE.LineBasicMaterial({ color: 0x57dbff, depthTest: false, transparent: true, opacity: 0.92 })
    );
    this.skelLines.frustumCulled = false;
    this.skelLines.renderOrder = 10;
    this.scene.add(this.skelLines);

    this.jointPositions = new Float32Array(MAX_DEBUG_BONES * 3);
    this.jointGeo = new THREE.BufferGeometry();
    this.jointAttr = new THREE.BufferAttribute(this.jointPositions, 3);
    this.jointAttr.setUsage(THREE.DynamicDrawUsage);
    this.jointGeo.setAttribute('position', this.jointAttr);
    this.jointGeo.setDrawRange(0, 0);
    this.jointPoints = new THREE.Points(
      this.jointGeo,
      new THREE.PointsMaterial({ color: 0x4bd7af, size: 5.5, sizeAttenuation: false, depthTest: false })
    );
    this.jointPoints.frustumCulled = false;
    this.jointPoints.renderOrder = 11;
    this.scene.add(this.jointPoints);

    // Local Bone Frames (3 axes * 2 verts * 3 floats per bone)
    this.framePositions = new Float32Array(MAX_DEBUG_BONES * 6 * 3);
    this.frameColors = new Float32Array(MAX_DEBUG_BONES * 6 * 3);
    this.frameGeo = new THREE.BufferGeometry();
    this.frameAttr = new THREE.BufferAttribute(this.framePositions, 3);
    this.frameAttr.setUsage(THREE.DynamicDrawUsage);
    this.frameColorAttr = new THREE.BufferAttribute(this.frameColors, 3);
    this.frameGeo.setAttribute('position', this.frameAttr);
    this.frameGeo.setAttribute('color', this.frameColorAttr);
    this.frameGeo.setDrawRange(0, 0);
    this.frameLines = new THREE.LineSegments(
      this.frameGeo,
      new THREE.LineBasicMaterial({ vertexColors: true, depthTest: false })
    );
    this.frameLines.frustumCulled = false;
    this.frameLines.renderOrder = 12;
    this.scene.add(this.frameLines);

    // World Tripod
    this.worldTripod = new THREE.AxesHelper(0.55);
    this.scene.add(this.worldTripod);

    // Bounding Box
    this.aabbBox = new THREE.Box3(new THREE.Vector3(-0.4, 0, -0.4), new THREE.Vector3(0.4, 1.8, 0.4));
    this.bboxHelper = new THREE.Box3Helper(this.aabbBox, 0x4bd7af);
    this.scene.add(this.bboxHelper);

    // Root Trail
    this.trailPoints = new Float32Array(120 * 3);
    this.trailCount = 0;
    this.trailGeo = new THREE.BufferGeometry();
    this.trailAttr = new THREE.BufferAttribute(this.trailPoints, 3);
    this.trailGeo.setAttribute('position', this.trailAttr);
    this.trailGeo.setDrawRange(0, 0);
    this.trailLine = new THREE.Line(
      this.trailGeo,
      new THREE.LineBasicMaterial({ color: 0xfde578 })
    );
    this.trailLine.frustumCulled = false;
    this.scene.add(this.trailLine);

    this.modelSpan = 1.8;
    this.liveBoneGlobalPose = null;
    this.liveBoneParents = [];
    this.liveBoneNames = [];
    this.useLivePose = false;
    this._framedLiveMode = false;
    this._camDirty = true;
    this._lastSyncedPoseSeq = -1;
    this._hud2dHasLabels = false;
    this.lastBounds = { dx: 0.8, dy: 1.8, dz: 0.8, minY: 0, maxY: 1.8 };
    this.poseScratch = new Float32Array(MAX_DEBUG_BONES * 3);
    this.lastBoneWorldCount = 0;
    this.hasAutoFramed = false;
  }

  markDirty() {
    this._camDirty = true;
  }

  clearModel() {
    if (this.mixer) {
      this.mixer.stopAllAction();
      this.mixer = null;
    }
    this.actions.clear();
    this.activeAction = null;
    this.activeClipName = '';
    this.clipNames = [];
    this.clipDurations.clear();
    this.bones = [];
    this.boneParents = [];
    while (this.modelGroup.children.length > 0) {
      const ch = this.modelGroup.children[0];
      this.modelGroup.remove(ch);
      ch.traverse((o) => {
        if (o.geometry) o.geometry.dispose?.();
        if (o.material) {
          const mats = Array.isArray(o.material) ? o.material : [o.material];
          for (const m of mats) m.dispose?.();
        }
      });
    }
  }

  installGltf(characterName, gltf) {
    this.clearModel();
    this.loadedCharacter = characterName;
    this.isProcedural = false;
    const root = gltf.scene || gltf.scenes?.[0];
    if (!root) return;

    const boneIdxMap = new Map();
    const collectedBones = [];
    root.traverse((obj) => {
      if (obj.isMesh || obj.isSkinnedMesh) {
        obj.frustumCulled = false;
        obj.castShadow = false;
        obj.receiveShadow = false;
        const mats = Array.isArray(obj.material) ? obj.material : [obj.material];
        for (const m of mats) {
          if (m && m.isMeshStandardMaterial) {
            m.roughness = Math.max(0.35, m.roughness ?? 0.65);
          }
        }
      }
      if (obj.isBone && !boneIdxMap.has(obj)) {
        boneIdxMap.set(obj, collectedBones.length);
        collectedBones.push(obj);
      }
    });

    // If GLTF didn't tag joints as THREE.Bone directly (e.g., SkinnedMesh.skeleton.bones), collect from Skeletons
    if (!collectedBones.length) {
      root.traverse((obj) => {
        if (obj.isSkinnedMesh && obj.skeleton) {
          for (const b of obj.skeleton.bones) {
            if (!boneIdxMap.has(b)) {
              boneIdxMap.set(b, collectedBones.length);
              collectedBones.push(b);
            }
          }
        }
      });
    }

    this.bones = collectedBones;
    this.boneParents = collectedBones.map((b) => (b.parent && boneIdxMap.has(b.parent)) ? boneIdxMap.get(b.parent) : -1);
    this.modelGroup.add(root);

    this.mixer = new THREE.AnimationMixer(root);
    const clips = Array.isArray(gltf.animations) ? gltf.animations : [];
    for (const clip of clips) {
      const action = this.mixer.clipAction(clip);
      this.actions.set(clip.name, action);
      this.clipNames.push(clip.name);
      this.clipDurations.set(clip.name, clip.duration || 1.0);
    }

    // Play an idle clip initially so the character stands naturally
    const idleClip = this.findMatchingClip('Idle') || this.clipNames[0];
    if (idleClip) this.playClip(idleClip, 0.0, true, 1.0);

    root.updateMatrixWorld(true);
    this.zoomToAabb();
    this.hasAutoFramed = true;
  }

  installProcedural(characterName) {
    this.clearModel();
    this.loadedCharacter = characterName || 'RallyPlayer';
    this.isProcedural = true;
    const proc = createProceduralHumanoid();
    this.bones = proc.bones;
    this.boneParents = proc.boneParents;
    this.modelGroup.add(proc.root);
    this.zoomToAabb();
    this.hasAutoFramed = true;
  }

  findMatchingClip(desiredName) {
    if (!desiredName || !this.clipNames.length) return '';
    if (this.actions.has(desiredName)) return desiredName;
    const low = desiredName.toLowerCase();
    for (const name of this.clipNames) {
      if (name.toLowerCase() === low) return name;
    }
    for (const name of this.clipNames) {
      if (name.toLowerCase().includes(low) || low.includes(name.toLowerCase())) return name;
    }
    if (low.includes('idle') || low.includes('ready') || low.includes('wait')) {
      const idle = this.clipNames.find((c) => c.toLowerCase().includes('idle') || c.toLowerCase().includes('breathe'));
      if (idle) return idle;
    }
    if (low.includes('run') || low.includes('walk') || low.includes('move') || low.includes('sprint')) {
      const run = this.clipNames.find((c) => /run|walk|sprint|forward/i.test(c));
      if (run) return run;
    }
    return this.clipNames[0];
  }

  playClip(clipName, blendSec = 0.15, loop = true, speed = 1.0) {
    if (!this.mixer) return '';
    const resolved = this.findMatchingClip(clipName);
    if (!resolved) return '';
    const nextAction = this.actions.get(resolved);
    if (!nextAction) return '';

    nextAction.setLoop(loop ? THREE.LoopRepeat : THREE.LoopOnce, loop ? Infinity : 1);
    nextAction.clampWhenFinished = !loop;
    nextAction.timeScale = Number.isFinite(speed) && speed > 0 ? speed : 1.0;

    if (this.activeAction === nextAction) {
      return resolved;
    }

    nextAction.reset();
    nextAction.enabled = true;
    nextAction.play();
    if (this.activeAction && blendSec > 0.01) {
      this.activeAction.crossFadeTo(nextAction, Math.min(1.0, blendSec), false);
    } else if (this.activeAction) {
      this.activeAction.stop();
    }
    this.activeAction = nextAction;
    this.activeClipName = resolved;
    return resolved;
  }

  seekClipTime(clipName, localTime, loop = true) {
    if (!this.mixer) return;
    const resolved = this.findMatchingClip(clipName);
    const action = resolved ? this.actions.get(resolved) : this.activeAction;
    if (!action) return;
    if (this.activeAction !== action) {
      if (this.activeAction) this.activeAction.stop();
      action.reset();
      action.enabled = true;
      action.play();
      this.activeAction = action;
      this.activeClipName = resolved;
    }
    const dur = Math.max(0.05, action.getClip().duration || 1.0);
    action.time = loop ? (localTime % dur) : Math.min(localTime, dur);
    this.mixer.update(0);
  }

  stepProcedural(dt, stateName = '') {
    if (!this.isProcedural || !this.bones.length) return;
    this._procTime += dt;
    const t = this._procTime * 3.2;
    const low = String(stateName || '').toLowerCase();
    const swing = low.includes('forehand') || low.includes('backhand') || low.includes('serve') || low.includes('smash') || low.includes('slice');
    const move = low.includes('forward') || low.includes('back') || low.includes('left') || low.includes('right') || low.includes('run');
    const amp = swing ? 0.65 : (move ? 0.45 : 0.12);
    // Pelvis bob, Spine twist, RightArm swing, Legs stride
    if (this.bones[1]) this.bones[1].position.y = 0.92 + Math.abs(Math.sin(t)) * (move ? 0.06 : 0.015);
    if (this.bones[2]) this.bones[2].rotation.y = Math.sin(t) * (swing ? 0.45 : 0.08);
    if (this.bones[7]) this.bones[7].rotation.x = -0.35 + Math.sin(t * (swing ? 1.8 : 1.0)) * amp;
    if (this.bones[8]) this.bones[8].rotation.x = -0.5 + Math.cos(t) * 0.25;
    if (this.bones[10]) this.bones[10].rotation.x = Math.sin(t) * (move ? 0.55 : 0.06);
    if (this.bones[13]) this.bones[13].rotation.x = -Math.sin(t) * (move ? 0.55 : 0.06);
  }

  zoomToAabb() {
    this._computeCurrentBounds();
    const center = new THREE.Vector3();
    const size = new THREE.Vector3();
    this.aabbBox.getCenter(center);
    this.aabbBox.getSize(size);
    const span = Math.max(0.4, size.x, size.y, size.z);
    this.modelSpan = span;
    this.cam.target.copy(center);
    this.cam.dist = span * 2.15;
    this.grid.scale.setScalar(Math.max(0.25, span * 0.55));
    this.worldTripod.scale.setScalar(Math.max(0.2, span * 0.35));
    this._camDirty = true;
    this.updateCameraTransform();
  }

  _computeCurrentBounds() {
    this.aabbBox.makeEmpty();
    if (this.useLivePose && this.liveBoneGlobalPose && this.liveBoneGlobalPose.length >= 3) {
      const cnt = Math.floor(this.liveBoneGlobalPose.length / 3);
      for (let i = 0; i < cnt; i++) {
        _tmpVec.set(this.liveBoneGlobalPose[i * 3], this.liveBoneGlobalPose[i * 3 + 1], this.liveBoneGlobalPose[i * 3 + 2]);
        this.aabbBox.expandByPoint(_tmpVec);
      }
    } else if (this.bones.length > 0) {
      this.modelGroup.updateMatrixWorld(true);
      for (const b of this.bones) {
        b.getWorldPosition(_tmpVec);
        this.aabbBox.expandByPoint(_tmpVec);
      }
    }
    if (this.aabbBox.isEmpty()) {
      this.aabbBox.set(new THREE.Vector3(-0.4, 0, -0.4), new THREE.Vector3(0.4, 1.8, 0.4));
    } else {
      this.aabbBox.expandByScalar(0.08);
    }
    this.lastBounds = {
      dx: Number((this.aabbBox.max.x - this.aabbBox.min.x).toFixed(3)),
      dy: Number((this.aabbBox.max.y - this.aabbBox.min.y).toFixed(3)),
      dz: Number((this.aabbBox.max.z - this.aabbBox.min.z).toFixed(3)),
      minY: Number(this.aabbBox.min.y.toFixed(3)),
      maxY: Number(this.aabbBox.max.y.toFixed(3)),
    };
  }

  updateCameraTransform() {
    if (this.cam.tracking && this.bones[0]) {
      this.bones[0].getWorldPosition(_tmpVec);
      this.cam.target.lerp(_tmpVec, 0.15);
    }
    const cosP = Math.cos(this.cam.pitch);
    const sinP = Math.sin(this.cam.pitch);
    const cosY = Math.cos(this.cam.yaw);
    const sinY = Math.sin(this.cam.yaw);
    const d = this.cam.dist;
    this.camera.position.set(
      this.cam.target.x + d * cosP * sinY,
      this.cam.target.y + d * sinP,
      this.cam.target.z + d * cosP * cosY
    );
    this.camera.lookAt(this.cam.target);
    this.camera.near = Math.max(0.01, this.modelSpan * 0.02);
    this.camera.far = Math.max(200, this.modelSpan * 120);
    this.camera.updateProjectionMatrix();
  }

  syncOverlaysAndPose({ dt = 0, paused = false, forceLiveMode = false, poseSeq = -1, stateName = '', movieFrame = null, livePose = null, liveBones = null, liveParents = null } = {}) {
    const prevLive = this.useLivePose;
    if (forceLiveMode && prevLive && !this._camDirty && poseSeq >= 0 && poseSeq === this._lastSyncedPoseSeq) {
      return false;
    }
    if (livePose && livePose.global_pose && livePose.global_pose.length >= 3) {
      this.useLivePose = true;
      this.liveBoneGlobalPose = livePose.global_pose;
      if (liveBones) this.liveBoneNames = liveBones;
      if (liveParents) this.liveBoneParents = liveParents;
    } else if (movieFrame && movieFrame.global_pose && movieFrame.global_pose.length >= 3) {
      this.useLivePose = true;
      this.liveBoneGlobalPose = movieFrame.global_pose;
    } else if (forceLiveMode) {
      this.useLivePose = true;
      if (liveBones) this.liveBoneNames = liveBones;
      if (liveParents) this.liveBoneParents = liveParents;
      if (prevLive && !this._camDirty) return false;
    } else {
      this.useLivePose = false;
      this.liveBoneGlobalPose = null;
      this._framedLiveMode = false;
      if (paused && !prevLive && !this._camDirty && dt === 0) return false;
      if (!paused && dt > 0) {
        if (this.mixer) this.mixer.update(dt);
        if (this.isProcedural) this.stepProcedural(dt, stateName);
      }
    }
    this._lastSyncedPoseSeq = poseSeq;
    this._camDirty = false;

    if (this.useLivePose && this.liveBoneGlobalPose && this.liveBoneGlobalPose.length >= 3 && !this._framedLiveMode) {
      this._framedLiveMode = true;
      this.zoomToAabb();
    } else if (!this.useLivePose && prevLive && this.bones.length > 0) {
      this.zoomToAabb();
    }

    // Mesh visibility
    this.modelGroup.visible = Boolean(this.overlays.mesh) && !this.useLivePose;
    this.worldTripod.visible = Boolean(this.overlays.tripod);
    this.bboxHelper.visible = Boolean(this.overlays.bbox);
    this.skelLines.visible = Boolean(this.overlays.skel);
    this.jointPoints.visible = Boolean(this.overlays.joints);
    this.frameLines.visible = Boolean(this.overlays.frames);
    this.trailLine.visible = Boolean(this.overlays.trail);

    // Populate poseScratch (world XYZ) and update GPU debug geometries
    let boneCount = 0;
    let parents = this.boneParents;
    let boneNames = null;

    if (this.useLivePose && this.liveBoneGlobalPose) {
      boneCount = Math.min(MAX_DEBUG_BONES, Math.floor(this.liveBoneGlobalPose.length / 3));
      this.poseScratch.set(this.liveBoneGlobalPose.subarray(0, boneCount * 3));
      parents = this.liveBoneParents;
      boneNames = this.liveBoneNames;
      if (!this.hasAutoFramed && boneCount > 0) {
        this.zoomToAabb();
        this.hasAutoFramed = true;
      }
    } else if (this.bones.length > 0) {
      this.modelGroup.updateMatrixWorld(true);
      boneCount = Math.min(MAX_DEBUG_BONES, this.bones.length);
      for (let i = 0; i < boneCount; i++) {
        this.bones[i].getWorldPosition(_tmpVec);
        const o = i * 3;
        this.poseScratch[o] = _tmpVec.x;
        this.poseScratch[o + 1] = _tmpVec.y;
        this.poseScratch[o + 2] = _tmpVec.z;
      }
    }
    this.lastBoneWorldCount = boneCount;

    // Update bounds
    this._computeCurrentBounds();

    // Update Skeleton Lines
    let lineVerts = 0;
    if (this.overlays.skel && boneCount > 0) {
      for (let i = 0; i < boneCount; i++) {
        const pi = parents[i];
        if (pi === undefined || pi < 0 || pi >= boneCount) continue;
        const a = pi * 3;
        const b = i * 3;
        const out = lineVerts * 3;
        this.skelPositions[out] = this.poseScratch[a];
        this.skelPositions[out + 1] = this.poseScratch[a + 1];
        this.skelPositions[out + 2] = this.poseScratch[a + 2];
        this.skelPositions[out + 3] = this.poseScratch[b];
        this.skelPositions[out + 4] = this.poseScratch[b + 1];
        this.skelPositions[out + 5] = this.poseScratch[b + 2];
        lineVerts += 2;
      }
      this.skelAttr.needsUpdate = true;
    }
    this.skelGeo.setDrawRange(0, lineVerts);

    // Update Joint Points
    if (this.overlays.joints && boneCount > 0) {
      this.jointPositions.set(this.poseScratch.subarray(0, boneCount * 3));
      this.jointAttr.needsUpdate = true;
      this.jointGeo.setDrawRange(0, boneCount);
    } else {
      this.jointGeo.setDrawRange(0, 0);
    }

    // Update Local Bone Frames (sampled every 2nd bone if > 40 bones to stay crisp)
    let frameVerts = 0;
    if (this.overlays.frames && !this.useLivePose && boneCount > 0) {
      const axisLen = Math.max(0.04, this.modelSpan * 0.055);
      const step = boneCount > 45 ? 2 : 1;
      for (let i = 0; i < boneCount; i += step) {
        const b = this.bones[i];
        _tmpMat.copy(b.matrixWorld);
        _tmpMat.extractBasis(_tmpX, _tmpY, _tmpZ);
        _tmpX.normalize().multiplyScalar(axisLen);
        _tmpY.normalize().multiplyScalar(axisLen);
        _tmpZ.normalize().multiplyScalar(axisLen);
        const bx = this.poseScratch[i * 3];
        const by = this.poseScratch[i * 3 + 1];
        const bz = this.poseScratch[i * 3 + 2];
        const axes = [
          [_tmpX, 1, 0.3, 0.35],
          [_tmpY, 0.35, 0.95, 0.5],
          [_tmpZ, 0.35, 0.65, 1],
        ];
        for (const [vec, r, g, bl] of axes) {
          const vo = frameVerts * 3;
          this.framePositions[vo] = bx;
          this.framePositions[vo + 1] = by;
          this.framePositions[vo + 2] = bz;
          this.framePositions[vo + 3] = bx + vec.x;
          this.framePositions[vo + 4] = by + vec.y;
          this.framePositions[vo + 5] = bz + vec.z;
          this.frameColors[vo] = r; this.frameColors[vo + 1] = g; this.frameColors[vo + 2] = bl;
          this.frameColors[vo + 3] = r; this.frameColors[vo + 4] = g; this.frameColors[vo + 5] = bl;
          frameVerts += 2;
        }
      }
      this.frameAttr.needsUpdate = true;
      this.frameColorAttr.needsUpdate = true;
    }
    this.frameGeo.setDrawRange(0, frameVerts);

    // Update Root Trail
    if (this.overlays.trail && boneCount > 0 && !paused) {
      const rx = this.poseScratch[0];
      const ry = Math.max(0.02, this.aabbBox.min.y + 0.02);
      const rz = this.poseScratch[2];
      if (this.trailCount < 120) {
        const to = this.trailCount * 3;
        this.trailPoints[to] = rx; this.trailPoints[to + 1] = ry; this.trailPoints[to + 2] = rz;
        this.trailCount++;
      } else {
        this.trailPoints.copyWithin(0, 3);
        const to = 119 * 3;
        this.trailPoints[to] = rx; this.trailPoints[to + 1] = ry; this.trailPoints[to + 2] = rz;
      }
      this.trailAttr.needsUpdate = true;
      this.trailGeo.setDrawRange(0, this.trailCount);
    }

    // Update 2D Bone Name Labels overlay if enabled
    this._draw2dBoneNames(boneCount, boneNames);

    this.updateCameraTransform();
    return true;
  }

  _draw2dBoneNames(boneCount, liveNames) {
    const cvs = this.hud2dCanvas;
    if (!cvs || !this.stageEl) return;
    if (!this.overlays.names && !this._hud2dHasLabels) return;
    const rect = this.stageEl.getBoundingClientRect();
    const w = Math.max(10, Math.floor(rect.width));
    const h = Math.max(10, Math.floor(rect.height));
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    if (cvs.width !== Math.floor(w * dpr) || cvs.height !== Math.floor(h * dpr)) {
      cvs.width = Math.floor(w * dpr);
      cvs.height = Math.floor(h * dpr);
    }
    const ctx = cvs.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);
    if (!this.overlays.names || boneCount <= 0) {
      this._hud2dHasLabels = false;
      return;
    }
    this._hud2dHasLabels = true;

    ctx.font = '600 9.5px Consolas, monospace';
    const step = boneCount > 24 ? Math.ceil(boneCount / 18) : 1;
    for (let i = 0; i < boneCount; i += step) {
      const name = liveNames ? (liveNames[i] || `B${i}`) : (this.bones[i]?.name || `B${i}`);
      _tmpVec2.set(this.poseScratch[i * 3], this.poseScratch[i * 3 + 1], this.poseScratch[i * 3 + 2]);
      _tmpVec2.project(this.camera);
      if (_tmpVec2.z > 1 || _tmpVec2.z < -1) continue;
      const sx = (_tmpVec2.x * 0.5 + 0.5) * w;
      const sy = (-_tmpVec2.y * 0.5 + 0.5) * h;
      if (sx < 8 || sx > w - 30 || sy < 8 || sy > h - 8) continue;
      ctx.fillStyle = 'rgba(11, 18, 30, 0.72)';
      ctx.fillRect(sx + 4, sy - 9, name.length * 5.8 + 6, 12);
      ctx.fillStyle = '#9be8ff';
      ctx.fillText(name, sx + 7, sy);
    }
  }

  getFlatPoseSlice() {
    if (this.lastBoneWorldCount <= 0) return null;
    return this.poseScratch.subarray(0, this.lastBoneWorldCount * 3);
  }
}

export class SharedViewport3DManager {
  constructor(canvasEl, scrollContainerEl) {
    this.canvas = canvasEl;
    this.scrollContainer = scrollContainerEl;
    this.renderer = new THREE.WebGLRenderer({
      canvas: this.canvas,
      antialias: true,
      alpha: true,
      powerPreference: 'high-performance',
      preserveDrawingBuffer: true,
    });
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.08;
    this.renderer.setPixelRatio(Math.min(2, window.devicePixelRatio || 1));

    this.loader = new GLTFLoader();
    this.glbBufferCache = new Map(); // url -> Promise<ArrayBuffer>
    this.scenes = new Map(); // slotId -> SlotViewportScene
    this.webglContextCount = 1;
    this._layoutDirty = true;
  }

  markAllDirty() {
    this._layoutDirty = true;
    for (const sc of this.scenes.values()) sc.markDirty();
  }

  getOrCreateScene(slotId) {
    if (!this.scenes.has(slotId)) {
      this.scenes.set(slotId, new SlotViewportScene(slotId));
    }
    return this.scenes.get(slotId);
  }

  removeScene(slotId) {
    const sc = this.scenes.get(slotId);
    if (sc) {
      sc.clearModel();
      this.scenes.delete(slotId);
    }
  }

  attachDOM(slotId, stageEl, hud2dCanvas) {
    const sc = this.getOrCreateScene(slotId);
    sc.stageEl = stageEl;
    sc.hud2dCanvas = hud2dCanvas;
    return sc;
  }

  async ensureCharacterAsset(slotId, characterName, assetUrl) {
    const sc = this.getOrCreateScene(slotId);
    const key = `${characterName}|${assetUrl || 'proc'}`;
    if (sc.loadedAssetUrl === key) return sc;
    sc.loadedAssetUrl = key;

    if (!assetUrl) {
      sc.installProcedural(characterName || 'RallyPlayer');
      return sc;
    }

    try {
      let bufPromise = this.glbBufferCache.get(assetUrl);
      if (!bufPromise) {
        bufPromise = fetch(assetUrl).then((r) => {
          if (!r.ok) throw new Error(`HTTP ${r.status}`);
          return r.arrayBuffer();
        });
        this.glbBufferCache.set(assetUrl, bufPromise);
      }
      const arrBuf = await bufPromise;
      const gltf = await new Promise((resolve, reject) => {
        this.loader.parse(arrBuf.slice(0), '', resolve, reject);
      });
      sc.installGltf(characterName, gltf);
    } catch (err) {
      console.warn('[Viewport3D] GLB load fallback to procedural:', characterName, err);
      sc.installProcedural(characterName);
    }
    return sc;
  }

  resizeIfNeeded() {
    const w = window.innerWidth;
    const h = window.innerHeight;
    const dpr = Math.min(2, window.devicePixelRatio || 1);
    if (this.canvas.width !== Math.floor(w * dpr) || this.canvas.height !== Math.floor(h * dpr)) {
      this.renderer.setPixelRatio(dpr);
      this.renderer.setSize(w, h, false);
      this._layoutDirty = true;
      return true;
    }
    return false;
  }

  renderVisibleSlots(visibleSlotIds, anyDirty = true) {
    const resized = this.resizeIfNeeded();
    if (!anyDirty && !this._layoutDirty && !resized) return false;
    this._layoutDirty = false;
    const w = window.innerWidth;
    const h = window.innerHeight;
    const containerRect = this.scrollContainer
      ? this.scrollContainer.getBoundingClientRect()
      : { left: 0, top: 0, right: w, bottom: h };

    this.renderer.setScissorTest(false);
    this.renderer.setClearColor(0x000000, 0);
    this.renderer.clear();

    for (const slotId of visibleSlotIds) {
      const sc = this.scenes.get(slotId);
      if (!sc || !sc.stageEl || !sc.stageEl.isConnected) continue;
      const r = sc.stageEl.getBoundingClientRect();
      const left = Math.max(r.left, containerRect.left);
      const right = Math.min(r.right, containerRect.right);
      const top = Math.max(r.top, containerRect.top);
      const bottom = Math.min(r.bottom, containerRect.bottom);
      const vw = right - left;
      const vh = bottom - top;
      if (vw < 8 || vh < 8) continue;

      sc.camera.aspect = r.width / Math.max(1, r.height);
      sc.camera.updateProjectionMatrix();

      // Viewport uses full stage rect for projection consistency; scissor clips to visible scroll rect
      const fullBottomY = h - r.bottom;
      const clipBottomY = h - bottom;
      this.renderer.setViewport(r.left, fullBottomY, r.width, r.height);
      this.renderer.setScissor(left, clipBottomY, vw, vh);
      this.renderer.setScissorTest(true);
      this.renderer.setClearColor(0x0b121e, 1);
      this.renderer.clear(true, true, false);
      this.renderer.render(sc.scene, sc.camera);
    }

    this.renderer.setScissorTest(false);
    return true;
  }
}
