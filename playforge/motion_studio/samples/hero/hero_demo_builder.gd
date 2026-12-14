@tool
extends RefCounted
## Standalone 85-bone Hero Demo converter & 9-step Authoring Process Session builder
## for PlayForge Motion Studio (zero dependency on animation_studio or external SDKs).

const HeroMotionData = preload("res://samples/hero/hero_motion_data.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const Journal = preload("res://addons/playforge_motion/core/motion_journal.gd")
const IO = preload("res://addons/playforge_motion/io/motion_io.gd")

const HERO_RIG_ID := "rig:hero_85"
const HERO_SKIN_GLB := "res://samples/hero/hero_skin.glb"

static var _cached_session_result: Dictionary = {}
static var _cached_skin_templates: Array = [] # [{mesh, skin, bind_names}]
static var _cached_skin_stats: Dictionary = {}


static func clear_caches() -> void:
	_cached_session_result.clear()
	_cached_skin_templates.clear()
	_cached_skin_stats.clear()

const AUTHORING_STEP_META := [
	{"commit": "c000", "title": "01 · Hero 85본 리그 & Idle 베이스 구성", "role": "리그·에셋", "summary": "85본 Hero 스켈레톤(rig:hero_85) + hero_skin.glb(18,050정점) + Hero_Idle 베이스 클립"},
	{"commit": "c001", "title": "02 · Idle→Walk 진입 클립 추가", "role": "에셋", "summary": "Hero_Idle_To_Walk(17f) 클립 임포트 및 로코모션 진입 준비"},
	{"commit": "c002", "title": "03 · Walk 순환 클립 & 네트워크 바인딩", "role": "네트워크", "summary": "Hero_Walk(27f) 임포트 및 walk 노드 바인딩"},
	{"commit": "c003", "title": "04 · Run 질주 클립 & 3-Way Speed 블렌드", "role": "네트워크", "summary": "Hero_Run(19f) 임포트 및 Locomotion Speed(0.0 / 1.8 / 4.5) 연결"},
	{"commit": "c004", "title": "05 · Turn 클립 & 상체 마스크 Layer 슬롯", "role": "레이어", "summary": "Hero_Turn(11f) 임포트 및 Spine1~4·Ribcage·양팔 마스크 레이어 바인딩"},
	{"commit": "c005", "title": "06 · 발소리·전이 Behaviour Events & Pelvis 물리", "role": "물리·이벤트", "summary": "StartWalking / FootDown / FootUp / StartRunning 구간 및 Drive 0.72 · Limit 40° 설정"},
	{"commit": "c006", "title": "07 · Hero 로코모션 전이 시간 정밀 보정", "role": "상태머신", "summary": "Idle→Move 0.16s · Move→Idle 0.17s · Move→Airborne 0.10s 관성 전이 튜닝"},
	{"commit": "c007", "title": "08 · 85본 왼다리 Two-Bone Foot IK 구성", "role": "물리·IK", "summary": "LeftLegThigh3 → LeftLegCalf → LeftLegFoot 체인 Target/Pole 설정 및 활성화"},
	{"commit": "c008", "title": "09 · Agent 질주 튜닝 (Speed 3.4 · Blend 0.72)", "role": "Agent", "summary": "Agent 명령으로 질주 파라미터(Speed 3.4 / Blend 0.72)와 이벤트 강도 일괄 최적화"},
]


static func _quat_to_zyx_deg(q_arr: Array) -> Array:
	var q := Quaternion(float(q_arr[0]), float(q_arr[1]), float(q_arr[2]), float(q_arr[3])).normalized()
	var e := Basis(q).orthonormalized().get_euler(EULER_ORDER_ZYX) * (180.0 / PI)
	return [e.x, e.y, e.z]


static func _sample_raw_track(keys: Array, t: float) -> Dictionary:
	if keys.is_empty():
		return {}
	if keys.size() == 1 or t <= float(keys[0].time):
		return keys[0]
	var last_idx := keys.size() - 1
	if t >= float(keys[last_idx].time):
		return keys[last_idx]
	var lo := 0
	var hi := last_idx
	while lo + 1 < hi:
		var mid := (lo + hi) >> 1
		if float(keys[mid].time) <= t:
			lo = mid
		else:
			hi = mid
	var k0: Dictionary = keys[lo]
	var k1: Dictionary = keys[hi]
	var t0 := float(k0.time)
	var t1 := float(k1.time)
	var u := clampf((t - t0) / maxf(1e-6, t1 - t0), 0.0, 1.0)
	var p0 := Vector3(float(k0.translation[0]), float(k0.translation[1]), float(k0.translation[2]))
	var p1 := Vector3(float(k1.translation[0]), float(k1.translation[1]), float(k1.translation[2]))
	var p := p0.lerp(p1, u)
	var q0 := Quaternion(float(k0.rotation[0]), float(k0.rotation[1]), float(k0.rotation[2]), float(k0.rotation[3])).normalized()
	var q1 := Quaternion(float(k1.rotation[0]), float(k1.rotation[1]), float(k1.rotation[2]), float(k1.rotation[3])).normalized()
	if q0.dot(q1) < 0.0:
		q1 = -q1
	var q := q0.slerp(q1, u).normalized()
	return {
		"translation": [p.x, p.y, p.z],
		"rotation": [q.x, q.y, q.z, q.w],
		"scale": [1.0, 1.0, 1.0],
	}


static func build_hero_skeleton_dict(raw: Dictionary) -> Dictionary:
	var raw_bones: Array = raw.get("skeleton", {}).get("bones", [])
	var bones: Array = []
	bones.resize(raw_bones.size())
	for i in raw_bones.size():
		var rb: Dictionary = raw_bones[i]
		var pid := int(rb.parent)
		var bind: Dictionary = rb.bind
		var t: Array = bind.translation
		bones[i] = {
			"id": str(rb.name),
			"name": str(rb.name),
			"parentId": null if pid < 0 else str(raw_bones[pid].name),
			"translation": [float(t[0]), float(t[1]), float(t[2])],
			"rotation": _quat_to_zyx_deg(bind.rotation),
			"scale": [1.0, 1.0, 1.0],
		}
	return {
		"id": HERO_RIG_ID,
		"name": "Hero Biped · 85 bones",
		"unit": "m",
		"upAxis": "Y",
		"rotationOrder": "XYZ",
		"bones": bones,
	}


static func build_hero_clip_dict(raw: Dictionary, skeleton: Dictionary, clip_key: String, clip_id: String, clip_name: String, fps: int = 30, loop_flag: bool = true) -> Dictionary:
	var raw_clip: Dictionary = raw.get("clips", {}).get(clip_key, {})
	if raw_clip.is_empty():
		return {}
	var duration := maxf(0.05, float(raw_clip.get("duration", 1.0)))
	var duration_frames := maxi(2, int(round(duration * float(fps))))
	var bones: Array = skeleton.bones

	var tracks_by_bone: Dictionary = {}
	for tr in raw_clip.get("tracks", []):
		tracks_by_bone[int(tr.bone)] = tr.keys

	var out_tracks: Dictionary = {}
	var axes := ["x", "y", "z"]
	for bi in bones.size():
		if not tracks_by_bone.has(bi):
			continue
		var bone: Dictionary = bones[bi]
		var bid := str(bone.id)
		var raw_keys: Array = tracks_by_bone[bi]
		if raw_keys.is_empty():
			continue

		var pos_samples: Array = [[], [], []]
		var rot_samples: Array = [[], [], []]
		var prev_rot: Array = [0.0, 0.0, 0.0]
		for f in range(duration_frames + 1):
			var t := duration * float(f) / float(duration_frames)
			var s := _sample_raw_track(raw_keys, t)
			var p: Array = s.translation
			var r := _quat_to_zyx_deg(s.rotation)
			for ai in 3:
				pos_samples[ai].append(float(p[ai]))
				var rv := float(r[ai])
				if f > 0:
					rv = float(prev_rot[ai]) + wrapf(rv - float(prev_rot[ai]), -180.0, 180.0)
				prev_rot[ai] = rv
				rot_samples[ai].append(rv)

		# Prune static channels (staying within tolerance of bind pose) to keep 85-bone key count compact.
		for ai in 3:
			var rest_p := float(bone.translation[ai])
			var p_vals: Array = pos_samples[ai]
			var max_p_dev := 0.0
			for v in p_vals:
				max_p_dev = maxf(max_p_dev, absf(float(v) - rest_p))
			if max_p_dev > 0.0015:
				var tid := "hero_%s_%d_t_%s" % [clip_key, bi, axes[ai]]
				out_tracks[tid] = {
					"id": tid, "boneId": bid, "property": "translation", "axis": axes[ai],
					"keys": _compress_scalar_keys(p_vals, 0.0006),
				}

			var rest_r := float(bone.rotation[ai])
			var r_vals: Array = rot_samples[ai]
			var max_r_dev := 0.0
			for v in r_vals:
				max_r_dev = maxf(max_r_dev, absf(float(v) - rest_r))
			if max_r_dev > 0.35:
				var tid_r := "hero_%s_%d_r_%s" % [clip_key, bi, axes[ai]]
				out_tracks[tid_r] = {
					"id": tid_r, "boneId": bid, "property": "rotation", "axis": axes[ai],
					"keys": _compress_scalar_keys(r_vals, 0.20),
				}

	return {
		"id": clip_id,
		"name": clip_name,
		"skeletonId": HERO_RIG_ID,
		"fps": fps,
		"durationFrames": duration_frames,
		"rangeStart": 0,
		"rangeEnd": duration_frames,
		"loop": loop_flag,
		"rootMotion": "in_place" if loop_flag else "preserve",
		"tracks": out_tracks,
		"source": {"kind": "native-hero-port", "fileName": "hero_motion.res", "clipKey": clip_key},
	}


static func _compress_scalar_keys(values: Array, tol: float) -> Array:
	var n := values.size()
	if n == 0:
		return []
	if n <= 2:
		var tiny: Array = []
		for i in n:
			tiny.append({"id": "k_%d" % i, "frame": i, "value": float(values[i]), "interpolation": "linear", "inTangent": 0.0, "outTangent": 0.0})
		return tiny
	var keep: PackedInt32Array = PackedInt32Array([0])
	var anchor := 0
	for i in range(1, n - 1):
		var v_anchor := float(values[anchor])
		var v_next := float(values[i + 1])
		var u := float(i - anchor) / float(i + 1 - anchor)
		var interp := lerpf(v_anchor, v_next, u)
		if absf(float(values[i]) - interp) > tol or (i - anchor) >= 6:
			keep.append(i)
			anchor = i
	keep.append(n - 1)
	var out: Array = []
	out.resize(keep.size())
	for idx in keep.size():
		var f: int = keep[idx]
		out[idx] = {
			"id": "k_%d" % f,
			"frame": f,
			"value": float(values[f]),
			"interpolation": "linear",
			"inTangent": 0.0,
			"outTangent": 0.0,
		}
	return out


static func build_hero_authoring_session(force_rebuild: bool = false, readonly_ref: bool = false) -> Dictionary:
	if not force_rebuild and not _cached_session_result.is_empty():
		return _cached_session_result if readonly_ref else _cached_session_result.duplicate(true)
	var raw := HeroMotionData.load_motion_dict()
	if raw.is_empty():
		return {"ok": false, "error": {"code": "HERO_MISSING", "message": "res://samples/hero/hero_motion.res를 찾을 수 없습니다."}}
	var skel := build_hero_skeleton_dict(raw)

	var clip_idle := build_hero_clip_dict(raw, skel, "idle", "clip:hero_idle", "Hero_Idle", 15, true)
	var clip_i2w := build_hero_clip_dict(raw, skel, "idle_to_walk", "clip:hero_idle_to_walk", "Hero_Idle_To_Walk", 30, false)
	var clip_walk := build_hero_clip_dict(raw, skel, "walk", "clip:hero_walk", "Hero_Walk", 30, true)
	var clip_run := build_hero_clip_dict(raw, skel, "run", "clip:hero_run", "Hero_Run", 30, true)
	var clip_turn := build_hero_clip_dict(raw, skel, "turn", "clip:hero_turn", "Hero_Turn", 30, false)

	var upper_mask := [
		"Spine1", "Spine2", "Spine3", "Spine4", "Ribcage",
		"LeftArmCollarbone", "LeftArmUpperarm", "LeftArmForearm", "LeftArmPalm",
		"RightArmCollarbone", "RightArmUpperarm", "RightArmForearm", "RightArmPalm",
	]

	var baseline_doc := {
		"schema": "playforge.motion-document/v1",
		"title": "Hero_85Bone_Locomotion.motion",
		"description": "Hero 85-bone native Godot demo & 9-step authoring process replay.",
		"animationLibrary": {
			"schema": Model.LIBRARY_SCHEMA,
			"skeletons": {HERO_RIG_ID: skel},
			"clips": {"clip:hero_idle": clip_idle},
		},
		"defaultParameters": {"speed": 0.0, "turn": 0.0, "blend": 0.0},
		"nodes": [
			{"id": "idle", "type": "clip", "label": "Idle", "x": 40, "y": 40, "clipAssetId": "clip:hero_idle", "loop": true, "playbackSpeed": 1.0},
			{"id": "walk", "type": "clip", "label": "Walk", "x": 40, "y": 170, "clipAssetId": "clip:hero_idle", "loop": true, "playbackSpeed": 1.0},
			{"id": "run", "type": "clip", "label": "Run", "x": 40, "y": 300, "clipAssetId": "clip:hero_idle", "loop": true, "playbackSpeed": 1.0},
			{"id": "speed", "type": "param", "label": "Speed", "x": 40, "y": 430, "parameterName": "speed"},
			{"id": "locomotion", "type": "blend", "label": "Hero Locomotion", "x": 280, "y": 170, "positions": [0.0, 1.8, 4.5]},
			{"id": "upper", "type": "layer", "label": "Upper / Turn Layer", "x": 500, "y": 170, "clipAssetId": "clip:hero_idle", "weight": 0.0, "enabled": false, "maskBones": upper_mask},
			{"id": "footik", "type": "ik", "label": "Left Foot IK", "x": 700, "y": 170, "enabled": false},
			{"id": "output", "type": "output", "label": "Final Pose", "x": 910, "y": 170},
		],
		"edges": [
			{"id": "e1", "from": "idle", "to": "locomotion", "port": "a"},
			{"id": "e2", "from": "walk", "to": "locomotion", "port": "b"},
			{"id": "e3", "from": "run", "to": "locomotion", "port": "c"},
			{"id": "e4", "from": "speed", "to": "locomotion", "port": "speed"},
			{"id": "e5", "from": "locomotion", "to": "upper", "port": "base"},
			{"id": "e6", "from": "upper", "to": "footik", "port": "pose"},
			{"id": "e7", "from": "footik", "to": "output", "port": "pose"},
		],
		"transitions": [
			{"id": "idle-move", "from": "Idle", "to": "Move", "parameter": "Speed", "threshold": 0.15, "duration": 0.25},
			{"id": "move-idle", "from": "Move", "to": "Idle", "parameter": "Speed", "threshold": 0.15, "duration": 0.25},
			{"id": "move-air", "from": "Move", "to": "Airborne", "duration": 0.15},
			{"id": "air-recover", "from": "Airborne", "to": "Recover", "duration": 0.20},
			{"id": "recover-idle", "from": "Recover", "to": "Idle", "duration": 0.30},
		],
		"events": [
			{"id": "stabilise", "label": "Stabilise", "kind": "Behaviour", "track": 0, "start": 0, "end": 180, "strength": 0.65, "enabled": true},
			{"id": "push", "label": "StartWalking", "kind": "Force", "track": 1, "start": 10, "end": 26, "strength": 0.45, "enabled": true},
			{"id": "reach", "label": "FootDown", "kind": "Behaviour", "track": 2, "start": 30, "end": 75, "strength": 0.60, "enabled": true},
			{"id": "recover", "label": "StartRunning", "kind": "Behaviour", "track": 2, "start": 88, "end": 148, "strength": 0.70, "enabled": true},
		],
		"physics": {"joint": "Pelvis", "strength": 0.60, "balance": true, "limit": 45},
	}

	var j := Journal.new()
	var cfg := j.configure(baseline_doc)
	if not cfg.get("ok", false):
		return cfg
	j.entries[0]["label"] = AUTHORING_STEP_META[0].title

	# c001: Import Hero_Idle_To_Walk
	var r1 := j.apply_commands([{"op": "asset_import_clip", "clip": clip_i2w, "skeleton": skel}], AUTHORING_STEP_META[1].title, "user")
	if not r1.get("ok", false): return r1

	# c002: Import Hero_Walk & bind to walk node + set speed 1.8
	var r2 := j.apply_commands([
		{"op": "asset_import_clip", "clip": clip_walk, "skeleton": skel},
		{"op": "set_node", "node_id": "walk", "values": {"clip_asset_id": "clip:hero_walk"}},
		{"op": "set_parameters", "values": {"speed": 1.8}},
	], AUTHORING_STEP_META[2].title, "user")
	if not r2.get("ok", false): return r2

	# c003: Import Hero_Run & bind to run node + set speed 3.0
	var r3 := j.apply_commands([
		{"op": "asset_import_clip", "clip": clip_run, "skeleton": skel},
		{"op": "set_node", "node_id": "run", "values": {"clip_asset_id": "clip:hero_run"}},
		{"op": "set_parameters", "values": {"speed": 3.0}},
	], AUTHORING_STEP_META[3].title, "user")
	if not r3.get("ok", false): return r3

	# c004: Import Hero_Turn & bind upper layer slot
	var r4 := j.apply_commands([
		{"op": "asset_import_clip", "clip": clip_turn, "skeleton": skel},
		{"op": "set_node", "node_id": "upper", "values": {"clip_asset_id": "clip:hero_turn", "weight": 0.35, "enabled": true}},
	], AUTHORING_STEP_META[4].title, "user")
	if not r4.get("ok", false): return r4

	# c005: Configure Hero Behaviour Events & Pelvis PD physics
	var r5 := j.apply_commands([
		{"op": "set_event_range", "event_id": "push", "start": 12, "end": 34},
		{"op": "set_event_strength", "event_id": "push", "value": 0.62},
		{"op": "set_event_range", "event_id": "reach", "start": 38, "end": 86},
		{"op": "set_event_strength", "event_id": "reach", "value": 0.78},
		{"op": "set_physics", "values": {"strength": 0.72, "limit": 40, "balance": true}},
	], AUTHORING_STEP_META[5].title, "user")
	if not r5.get("ok", false): return r5

	# c006: Tune Hero locomotion transition durations (Havok parity: 4t..10t -> 0.10..0.17s)
	var r6 := j.apply_commands([
		{"op": "set_transition", "transition_id": "idle-move", "values": {"duration": 0.16}},
		{"op": "set_transition", "transition_id": "move-idle", "values": {"duration": 0.17}},
		{"op": "set_transition", "transition_id": "move-air", "values": {"duration": 0.10}},
	], AUTHORING_STEP_META[6].title, "user")
	if not r6.get("ok", false): return r6

	# c007: Evaluate current Hero pose to compute reachable LeftLegThigh3 -> LeftLegCalf -> LeftLegFoot IK target/pole
	var pre_ik := Graph.evaluate(j.document, 0.25, {"speed": 3.0})
	if not pre_ik.get("ok", false):
		return pre_ik
	var w: Dictionary = pre_ik.world
	var p_root: Vector3 = w["LeftLegThigh3"].origin
	var p_mid: Vector3 = w["LeftLegCalf"].origin
	var p_tip: Vector3 = w["LeftLegFoot"].origin
	var target := p_tip + Vector3(0.0, 0.08, 0.06)
	var dir := (target - p_root).normalized()
	var bend := p_mid - p_root - dir * (p_mid - p_root).dot(dir)
	if bend.length_squared() < 1e-6:
		bend = Vector3.FORWARD
	var pole := p_root + dir * p_root.distance_to(target) * 0.5 + bend.normalized() * 0.65

	var r7 := j.apply_commands([
		{
			"op": "set_node",
			"node_id": "footik",
			"values": {
				"enabled": true,
				"weight": 1.0,
				"ik_root_bone": "LeftLegThigh3",
				"ik_mid_bone": "LeftLegCalf",
				"ik_tip_bone": "LeftLegFoot",
				"ik_target": [target.x, target.y, target.z],
				"ik_pole": [pole.x, pole.y, pole.z],
			},
		},
	], AUTHORING_STEP_META[7].title, "user")
	if not r7.get("ok", false): return r7

	# c008: Agent sprint tuning commit
	var r8 := j.apply_commands([
		{"op": "set_parameters", "values": {"speed": 3.4, "blend": 0.72}},
		{"op": "set_event_strength", "event_id": "recover", "value": 0.85},
	], AUTHORING_STEP_META[8].title, "agent", j.revision, "hero_demo_agent_tune_v1")
	if not r8.get("ok", false): return r8

	var total_keys := 0
	for c in j.document.animationLibrary.clips.values():
		for tr in c.tracks.values():
			total_keys += tr.keys.size()

	var session_dict := {
		"schema": Journal.SCHEMA,
		"scope": "native-godot-editor",
		"sourceIdentity": "local source tag; not authenticated identity",
		"sessionId": j.session_id,
		"createdAt": j.created_at,
		"revision": j.revision,
		"branchId": j.branch_id,
		"cursorId": j.cursor_id,
		"headId": j.cursor_id,
		"reviewId": null,
		"branches": j.branches,
		"commits": j.entries,
		"navigation": j.navigation,
		"nativeRequestReceipts": j.request_receipts,
		"artifactEvents": j.artifact_events,
	}
	var out_res := {
		"ok": true,
		"session": session_dict,
		"document": j.document,
		"commit_count": j.entries.size(),
		"clip_count": j.document.animationLibrary.clips.size(),
		"bone_count": skel.bones.size(),
		"total_keys": total_keys,
		"steps_meta": AUTHORING_STEP_META,
	}
	_cached_session_result = out_res
	return out_res if readonly_ref else out_res.duplicate(true)


static func load_hero_skin_on_skeleton(skeleton: Skeleton3D, owner_node: Node = null, glb_path: String = HERO_SKIN_GLB) -> Dictionary:
	if not is_instance_valid(skeleton):
		return {"ok": false, "error": "Invalid Skeleton3D"}
	if not FileAccess.file_exists(glb_path):
		return {"ok": false, "error": "Missing GLB: " + glb_path}

	if glb_path == HERO_SKIN_GLB and not _cached_skin_templates.is_empty():
		var cached_nodes: Array[MeshInstance3D] = []
		for idx_t in _cached_skin_templates.size():
			var tpl: Dictionary = _cached_skin_templates[idx_t]
			var skin := (tpl.skin as Skin).duplicate() as Skin
			var bnames: PackedStringArray = tpl.bind_names
			for i in mini(skin.get_bind_count(), bnames.size()):
				var bn := bnames[i]
				var bi := skeleton.find_bone(bn)
				if bi >= 0:
					skin.set_bind_bone(i, bi)
					skin.set_bind_name(i, bn)
			var mi := MeshInstance3D.new()
			mi.name = "HeroSkin_" + str(idx_t)
			mi.mesh = tpl.mesh
			mi.skin = skin
			skeleton.add_child(mi)
			if owner_node != null:
				mi.owner = owner_node
			mi.skeleton = mi.get_path_to(skeleton)
			cached_nodes.append(mi)
		return {
			"ok": not cached_nodes.is_empty(),
			"meshes": int(_cached_skin_stats.get("meshes", cached_nodes.size())),
			"surfaces": int(_cached_skin_stats.get("surfaces", 0)),
			"vertices": int(_cached_skin_stats.get("vertices", 0)),
			"nodes": cached_nodes,
		}

	var bytes := FileAccess.get_file_as_bytes(glb_path)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.use_named_skin_binds = true
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	var err := doc.append_from_buffer(bytes, "", state)
	if err != OK:
		return {"ok": false, "error": "GLTF append failed: " + error_string(err)}
	var scene := doc.generate_scene(state)
	if scene == null:
		return {"ok": false, "error": "GLTF generate_scene failed"}

	var mesh_count := 0
	var surface_count := 0
	var vertex_count := 0
	var added_nodes: Array[MeshInstance3D] = []
	var new_templates: Array = []

	var sources: Array = []
	for m in scene.find_children("*", "MeshInstance3D", true, false):
		sources.append(m)
	for im in scene.find_children("*", "ImporterMeshInstance3D", true, false):
		sources.append(im)

	for src in sources:
		var mesh_res: Mesh = null
		if src is MeshInstance3D:
			mesh_res = (src as MeshInstance3D).mesh
		elif src.has_method("get_mesh"):
			var imp_mesh = src.call("get_mesh")
			if imp_mesh != null and imp_mesh.has_method("get_mesh"):
				mesh_res = imp_mesh.call("get_mesh")
		var src_skin: Skin = src.get("skin") as Skin
		if mesh_res == null or src_skin == null:
			continue
		var src_rig: Skeleton3D = null
		var skel_path = src.get("skeleton_path") if src.get("skeleton_path") != null else src.get("skeleton")
		if skel_path is NodePath and not (skel_path as NodePath).is_empty():
			src_rig = src.get_node_or_null(skel_path) as Skeleton3D
		if src_rig == null:
			var p = src.get_parent()
			while p != null:
				if p is Skeleton3D:
					src_rig = p
					break
				p = p.get_parent()
		var skin := src_skin.duplicate() as Skin
		var bnames := PackedStringArray()
		bnames.resize(skin.get_bind_count())
		for i in skin.get_bind_count():
			var bname: String = str(skin.get_bind_name(i))
			if bname.is_empty() and src_rig != null:
				var bind_idx := skin.get_bind_bone(i)
				if bind_idx >= 0 and bind_idx < src_rig.get_bone_count():
					bname = str(src_rig.get_bone_name(bind_idx))
			bnames[i] = bname
			var idx := skeleton.find_bone(bname)
			if idx >= 0:
				skin.set_bind_bone(i, idx)
				skin.set_bind_name(i, bname)
		new_templates.append({"mesh": mesh_res, "skin": skin.duplicate(), "bind_names": bnames})
		var mi := MeshInstance3D.new()
		mi.name = "HeroSkin_" + str(mesh_count)
		mi.mesh = mesh_res
		mi.skin = skin
		skeleton.add_child(mi)
		if owner_node != null:
			mi.owner = owner_node
		mi.skeleton = mi.get_path_to(skeleton)
		added_nodes.append(mi)
		mesh_count += 1
		surface_count += mesh_res.get_surface_count()
		for si in mesh_res.get_surface_count():
			var arr := mesh_res.surface_get_arrays(si)
			if arr.size() > Mesh.ARRAY_VERTEX and arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
				vertex_count += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()

	scene.free()
	if glb_path == HERO_SKIN_GLB and not new_templates.is_empty():
		_cached_skin_templates = new_templates
		_cached_skin_stats = {"meshes": mesh_count, "surfaces": surface_count, "vertices": vertex_count}
	return {
		"ok": mesh_count > 0,
		"meshes": mesh_count,
		"surfaces": surface_count,
		"vertices": vertex_count,
		"nodes": added_nodes,
	}
