@tool
extends RefCounted
## Standalone PlayForge Animation Runtime compiler & execution engine.
## Compiles any validated PlayForge Motion Studio document (playforge.motion-document/v1
## or playforge.motion-design/v2) into live PoseGraph (quintic inertialization,
## masked layer slots), SkeletonModifier3D, RewindRecorder, Behaviour Event scheduler,
## ActiveRagdollJoint PD physics drive, Analytic Two-Bone IK, and 16-bit QuantizedClip
## crowd evaluation — with zero dependency on any editor or tooltime UI.

const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const AnalyticIK = preload("res://addons/playforge_motion/core/analytic_ik.gd")
const IO = preload("res://addons/playforge_motion/io/motion_io.gd")

const PoseBuffer = preload("res://addons/playforge_motion/runtime/pose_buffer.gd")
const PoseGraph = preload("res://addons/playforge_motion/runtime/pose_graph.gd")
const PoseGraphModifier = preload("res://addons/playforge_motion/runtime/pose_graph_modifier.gd")
const RewindRecorder = preload("res://addons/playforge_motion/runtime/rewind_recorder.gd")
const CrowdEvaluator = preload("res://addons/playforge_motion/runtime/crowd_evaluator.gd")
const ActiveRagdollJoint = preload("res://addons/playforge_motion/runtime/active_ragdoll_joint.gd")

const RUNTIME_SCHEMA := "playforge.motion-runtime/v1"

var _document: Dictionary = {}
var _skeleton_dict: Dictionary = {}
var _skeleton: Skeleton3D = null
var _owns_skeleton: bool = false
var _bone_id_to_index: Dictionary = {}
var _bone_names: Dictionary = {}

var _animation_library: AnimationLibrary = null
var _clip_id_to_anim_name: Dictionary = {}
var _animations_by_clip_id: Dictionary = {}

var pose_graph: PoseGraph = null
var rewind: RewindRecorder = null
var _active_ragdoll: Node3D = null

var _state_meta: Dictionary = {} # state_id -> {node_id, label, clip_id, loop, speed}
var _blend_thresholds: Array = [] # [{state_id, speed}]
var _layer_nodes: Dictionary = {} # node_id -> {label, clip_id, mask, weight, enabled}
var _ik_nodes: Array = []
var _transitions: Array = []
var _events: Array = []
var _physics: Dictionary = {}
var _parameters: Dictionary = {"speed": 1.8, "turn": 0.0, "blend": 0.5}

var _runtime_time: float = 0.0
var _event_fps: float = 30.0
var _event_loop_frames: int = 180
var _prev_active_event_ids: Dictionary = {}

# Analytical 1-DOF active-ragdoll response state (mirrors ActiveRagdollJoint PD control
# even in headless/non-physics preview, and syncs to real ActiveRagdollJoint when attached).
var _pd_angle_rad: float = 0.0
var _pd_omega_rad: float = 0.0
var _pd_target_rad: float = 0.0
var _pd_last_torque: float = 0.0
var _pd_kp: float = 18.0
var _pd_kd: float = 3.2
var _pd_max_torque: float = 20.0
var _pd_limit_deg: float = 45.0
var _pd_balance: bool = true

var _quantized_cache: Dictionary = {} # clip_id -> QuantizedClip
var _last_step: Dictionary = {}


static func _fail(code: String, message: String) -> Dictionary:
	return {"ok": false, "error": {"code": code, "message": message}}


static func capabilities() -> Dictionary:
	return {
		"ok": true,
		"schema": RUNTIME_SCHEMA,
		"standalone": true,
		"tooltime_coupled": false,
		"features": {
			"pose_graph": true,
			"quintic_inertialization": true,
			"masked_layer_slots": true,
			"rewind_recorder": true,
			"two_bone_analytic_ik": true,
			"behaviour_event_scheduler": true,
			"active_ragdoll_pd": true,
			"quantized_16bit_clips": true,
			"parallel_crowd_evaluator": true,
			"native_cpp_gdextension": CrowdEvaluator.native_available(),
			"runtime_scene_export": true,
		},
	}


func dispose() -> void:
	if rewind != null:
		rewind.detach()
		rewind = null
	if _owns_skeleton and is_instance_valid(_skeleton):
		_skeleton.free()
	_skeleton = null
	_owns_skeleton = false
	_active_ragdoll = null
	pose_graph = null
	_quantized_cache.clear()
	_animations_by_clip_id.clear()
	_clip_id_to_anim_name.clear()
	_animation_library = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if _owns_skeleton and is_instance_valid(_skeleton):
			_skeleton.free()
		_skeleton = null
		_owns_skeleton = false
		rewind = null


func is_compiled() -> bool:
	return pose_graph != null and is_instance_valid(_skeleton) and not _state_meta.is_empty()


func get_skeleton() -> Skeleton3D:
	return _skeleton


func get_skeleton_dict() -> Dictionary:
	return _skeleton_dict.duplicate(true)


func get_state_ids() -> Array[String]:
	var ids: Array[String] = []
	for k in _state_meta.keys():
		ids.append(str(k))
	return ids


func get_layer_ids() -> Array[String]:
	var ids: Array[String] = []
	for k in _layer_nodes.keys():
		ids.append(str(k))
	return ids


func get_parameters() -> Dictionary:
	return _parameters.duplicate(true)


func get_last_step() -> Dictionary:
	return _last_step.duplicate(true)


func attach_active_ragdoll(ragdoll_node: Node3D) -> void:
	_active_ragdoll = ragdoll_node
	if is_instance_valid(_active_ragdoll) and _active_ragdoll.has_method("configure_from_physics"):
		_active_ragdoll.call("configure_from_physics", _physics)


func compile_document(document: Dictionary, options: Dictionary = {}) -> Dictionary:
	if not bool(options.get("skip_validation", false)):
		var issues := Model.validate_document(document)
		if not issues.is_empty():
			return {"ok": false, "error": issues[0], "diagnostics": issues}

	dispose()
	_document = document if bool(options.get("skip_validation", false)) else document.duplicate(true)
	var lib: Dictionary = _document.get("animationLibrary", {})
	var skeletons: Dictionary = lib.get("skeletons", {})
	var clips: Dictionary = lib.get("clips", {})
	if skeletons.is_empty() or clips.is_empty():
		return _fail("EMPTY_LIBRARY", "런타임 컴파일에 필요한 Skeleton 또는 Clip이 없습니다.")

	# Pick primary skeleton (requested or first clip's skeleton).
	var skeleton_id := str(options.get("skeleton_id", ""))
	if skeleton_id.is_empty() or not skeletons.has(skeleton_id):
		for cid in clips.keys():
			skeleton_id = str(clips[cid].get("skeletonId", ""))
			if skeletons.has(skeleton_id):
				break
	if not skeletons.has(skeleton_id):
		return _fail("SKELETON_NOT_FOUND", "대상 Skeleton을 찾을 수 없습니다.")
	_skeleton_dict = skeletons[skeleton_id].duplicate(true)

	# Build or bind Skeleton3D.
	var target_skeleton = options.get("skeleton", null)
	if target_skeleton is Skeleton3D and is_instance_valid(target_skeleton):
		_skeleton = target_skeleton
		_owns_skeleton = false
	else:
		_skeleton = _build_skeleton3d(_skeleton_dict)
		_owns_skeleton = true
	_map_bone_indices(_skeleton, _skeleton_dict)

	# Build native Godot AnimationLibrary from canonical document clips.
	var res_lib := IO._resource_library(lib, skeleton_id)
	if not res_lib.get("ok", false):
		dispose()
		return res_lib
	_animation_library = res_lib.resource
	_clip_id_to_anim_name = res_lib.mapping.duplicate(true)
	for cid in _clip_id_to_anim_name.keys():
		var anim_name: String = str(_clip_id_to_anim_name[cid])
		if _animation_library.has_animation(anim_name):
			_animations_by_clip_id[str(cid)] = _animation_library.get_animation(anim_name)

	# Compile PoseGraph states from clip nodes first, then any remaining clips.
	pose_graph = PoseGraph.new()
	pose_graph.configure(StringName(str(options.get("root_motion_bone", ""))))
	_state_meta.clear()
	_blend_thresholds.clear()
	_layer_nodes.clear()
	_ik_nodes.clear()

	var node_map: Dictionary = {}
	for n in _document.get("nodes", []):
		if n is Dictionary and n.has("id"):
			node_map[str(n.id)] = n

	for n in _document.get("nodes", []):
		if not (n is Dictionary):
			continue
		var ntype := str(n.get("type", ""))
		var nid := str(n.get("id", ""))
		if ntype == "clip":
			var cid := str(n.get("clipAssetId", ""))
			if _animations_by_clip_id.has(cid):
				var anim: Animation = _animations_by_clip_id[cid]
				var clip_dict: Dictionary = clips.get(cid, {})
				var loop_flag := bool(n.get("loop", clip_dict.get("loop", true)))
				var speed := float(n.get("playbackSpeed", 1.0))
				pose_graph.add_state(StringName(nid), anim, loop_flag, "loop" if loop_flag else "single", speed)
				_state_meta[nid] = {
					"node_id": nid,
					"label": str(n.get("label", nid)),
					"clip_id": cid,
					"loop": loop_flag,
					"speed": speed,
				}
		elif ntype == "layer":
			var cid := str(n.get("clipAssetId", ""))
			if _animations_by_clip_id.has(cid):
				var mask_bones: Array = n.get("maskBones", [])
				var mask: PackedFloat32Array
				if mask_bones.is_empty():
					mask = PoseBuffer.build_branch_mask(_skeleton, &"Spine")
				else:
					var resolved_names: Array = []
					for bid in mask_bones:
						resolved_names.append(_bone_names.get(str(bid), str(bid)))
					mask = PoseBuffer.build_bone_list_mask(_skeleton, resolved_names)
				_layer_nodes[nid] = {
					"id": nid,
					"label": str(n.get("label", nid)),
					"clip_id": cid,
					"animation": _animations_by_clip_id[cid],
					"mask": mask,
					"weight": clampf(float(n.get("weight", 1.0)), 0.0, 1.0),
					"enabled": bool(n.get("enabled", true)),
					"loop": bool(n.get("loop", true)),
				}
		elif ntype == "ik":
			_ik_nodes.append(n.duplicate(true))

	# Also register unbound clips (e.g., Jump) as directly callable states so transitions work.
	for cid in _animations_by_clip_id.keys():
		var already := false
		for sid in _state_meta.keys():
			if str(_state_meta[sid].clip_id) == str(cid):
				already = true
				break
		if already:
			continue
		var clip_dict: Dictionary = clips.get(cid, {})
		var state_id := str(clip_dict.get("name", cid)).to_lower().replace(" ", "_")
		if _state_meta.has(state_id):
			state_id = str(cid)
		var anim: Animation = _animations_by_clip_id[cid]
		var loop_flag := bool(clip_dict.get("loop", false))
		pose_graph.add_state(StringName(state_id), anim, loop_flag, "loop" if loop_flag else "single", 1.0)
		_state_meta[state_id] = {
			"node_id": "",
			"label": str(clip_dict.get("name", state_id)),
			"clip_id": str(cid),
			"loop": loop_flag,
			"speed": 1.0,
		}

	if _state_meta.is_empty():
		dispose()
		return _fail("NO_STATES", "PoseGraph에 등록할 수 있는 클립 상태가 없습니다.")

	# Extract speed thresholds from blend / blend2 nodes connected by edges.
	_compile_blend_thresholds(node_map)

	_transitions = _document.get("transitions", []).duplicate(true)
	_events = _document.get("events", []).duplicate(true)
	_physics = _document.get("physics", {}).duplicate(true)
	_parameters = _document.get("defaultParameters", {"speed": 1.8, "turn": 0.0, "blend": 0.5}).duplicate(true)
	_configure_pd_from_physics(_physics)

	# Initialize PoseGraph to initial state based on default speed or first state.
	var initial_state := _resolve_state_for_speed(float(_parameters.get("speed", 0.0)))
	if initial_state.is_empty():
		initial_state = str(_state_meta.keys()[0])
	pose_graph.reset(StringName(initial_state))

	# RewindRecorder (300 frames ring buffer).
	var rewind_cap := int(options.get("rewind_capacity", 300))
	rewind = RewindRecorder.new(rewind_cap)
	_runtime_time = 0.0
	_prev_active_event_ids.clear()
	_pd_angle_rad = 0.0
	_pd_omega_rad = 0.0
	_pd_target_rad = 0.0
	_pd_last_torque = 0.0

	# Auto-activate enabled layer slot if requested.
	if bool(options.get("activate_enabled_layers", false)):
		for lid in _layer_nodes.keys():
			if bool(_layer_nodes[lid].enabled) and float(_layer_nodes[lid].weight) > 0.01:
				play_layer(str(lid))
				break

	# Evaluate initial frame 0 so initial pose & rewind frame 0 are ready.
	var first := step(0.0, _parameters, false)
	return {
		"ok": true,
		"schema": RUNTIME_SCHEMA,
		"skeleton_id": skeleton_id,
		"bone_count": _skeleton.get_bone_count(),
		"states": get_state_ids(),
		"layers": get_layer_ids(),
		"ik_count": _ik_nodes.size(),
		"event_count": _events.size(),
		"transition_count": _transitions.size(),
		"initial_state": initial_state,
		"native_crowd_available": CrowdEvaluator.native_available(),
		"first_step": first,
	}


func transition_to(target_state: String, duration_override: float = -1.0, sync_phase: bool = true) -> Dictionary:
	if not is_compiled():
		return _fail("NOT_COMPILED", "MotionRuntime이 아직 컴파일되지 않았습니다.")
	var resolved := _resolve_state_id(target_state)
	if resolved.is_empty():
		return _fail("UNKNOWN_STATE", "상태를 찾을 수 없습니다: " + target_state)
	var cur := String(pose_graph.get_current_state())
	if cur == resolved:
		return {"ok": true, "unchanged": true, "state": cur}
	var dur := duration_override if duration_override >= 0.0 else _lookup_transition_duration(cur, resolved)
	var ok := pose_graph.transition_to(StringName(resolved), dur, sync_phase)
	return {
		"ok": ok,
		"from": cur,
		"to": resolved,
		"duration": dur,
		"sync_phase": sync_phase,
	}


func return_to_previous(duration_override: float = -1.0, sync_phase: bool = true) -> Dictionary:
	if not is_compiled():
		return _fail("NOT_COMPILED", "MotionRuntime이 아직 컴파일되지 않았습니다.")
	var prev := String(pose_graph.get_previous_state())
	if prev.is_empty():
		return _fail("NO_PREVIOUS_STATE", "이전 상태 기록이 없습니다.")
	var cur := String(pose_graph.get_current_state())
	var dur := duration_override if duration_override >= 0.0 else _lookup_transition_duration(cur, prev)
	var ok := pose_graph.return_to_previous(dur, sync_phase)
	return {"ok": ok, "from": cur, "to": prev, "duration": dur}


func play_layer(layer_id: String = "", blend_in: float = 0.08, blend_out: float = 0.12) -> Dictionary:
	if not is_compiled():
		return _fail("NOT_COMPILED", "MotionRuntime이 아직 컴파일되지 않았습니다.")
	var lid := layer_id
	if lid.is_empty() and not _layer_nodes.is_empty():
		lid = str(_layer_nodes.keys()[0])
	if not _layer_nodes.has(lid):
		return _fail("UNKNOWN_LAYER", "레이어 슬롯을 찾을 수 없습니다: " + lid)
	var entry: Dictionary = _layer_nodes[lid]
	var ok := pose_graph.play_slot(
		StringName(lid),
		entry.animation,
		entry.mask,
		blend_in,
		blend_out,
		bool(entry.loop),
		float(entry.weight)
	)
	return {"ok": ok, "layer_id": lid, "weight": float(entry.weight)}


func cancel_layer(blend_out: float = 0.08) -> Dictionary:
	if not is_compiled():
		return _fail("NOT_COMPILED", "MotionRuntime이 아직 컴파일되지 않았습니다.")
	pose_graph.cancel_slot(blend_out)
	return {"ok": true, "cancelling": true, "blend_out": blend_out}


func apply_physics_impulse(impulse_rad_per_sec: float = 2.8) -> Dictionary:
	_pd_omega_rad += impulse_rad_per_sec
	if is_instance_valid(_active_ragdoll) and _active_ragdoll.get("limb") is RigidBody3D:
		var limb: RigidBody3D = _active_ragdoll.get("limb")
		limb.angular_velocity += Vector3(0.0, 0.0, impulse_rad_per_sec)
	return {"ok": true, "omega_rad": _pd_omega_rad, "angle_deg": rad_to_deg(_pd_angle_rad)}


func update_physics_settings(physics: Dictionary) -> Dictionary:
	_physics = physics.duplicate(true)
	var cfg := _configure_pd_from_physics(_physics)
	if is_instance_valid(_active_ragdoll) and _active_ragdoll.has_method("configure_from_physics"):
		_active_ragdoll.call("configure_from_physics", _physics)
	return {"ok": true, "physics_drive": cfg}


func step(delta: float, params: Dictionary = {}, auto_speed_transition: bool = true) -> Dictionary:
	if not is_compiled():
		return _fail("NOT_COMPILED", "MotionRuntime이 아직 컴파일되지 않았습니다.")

	for k in params.keys():
		_parameters[k] = params[k]

	var dt := maxf(0.0, delta)
	var speed_val := float(_parameters.get("speed", 0.0))

	if auto_speed_transition and not _blend_thresholds.is_empty():
		var desired := _resolve_state_for_speed(speed_val)
		var cur := String(pose_graph.get_current_state())
		if not desired.is_empty() and desired != cur:
			var dur := _lookup_transition_duration(cur, desired)
			pose_graph.transition_to(StringName(desired), dur, true)

	var snap := pose_graph.evaluate(dt, _skeleton, true)
	var pose: PoseBuffer = pose_graph.last_pose
	if pose == null:
		return _fail("EVAL_FAILED", "PoseGraph 평가 결과가 비어 있습니다.")

	# Apply active Analytic Two-Bone IK nodes post-pose (skip dictionary conversion when no IK is enabled).
	var has_active_ik := false
	for ik_node in _ik_nodes:
		if bool(ik_node.get("enabled", false)) and ik_node.has("ikRootBone") and ik_node.has("ikMidBone") and ik_node.has("ikTipBone"):
			has_active_ik = true
			break
	var locals: Dictionary = {}
	var world: Dictionary = {}
	var ik_info: Dictionary = {}
	var ik_diagnostics: Array = []
	if has_active_ik:
		locals = pose.to_motion_locals(_skeleton_dict, _bone_id_to_index)
		for ik_node in _ik_nodes:
			if not bool(ik_node.get("enabled", false)):
				continue
			if not ik_node.has("ikRootBone") or not ik_node.has("ikMidBone") or not ik_node.has("ikTipBone"):
				continue
			var solved := AnalyticIK.solve(_skeleton_dict, locals, ik_node)
			if solved.get("ok", false):
				locals = solved.locals
				ik_info[str(ik_node.id)] = solved.info
				ik_diagnostics.append_array(solved.get("diagnostics", []))
			else:
				ik_diagnostics.append(solved.get("error", {}))
		if not ik_info.is_empty():
			pose.load_from_motion_locals(locals, _bone_id_to_index)
			pose.apply_to_skeleton(_skeleton)
		world = Graph.world_from_locals(_skeleton_dict, locals)
	else:
		world = _world_from_pose_buffer(pose)

	_runtime_time += dt
	var event_frame := int(floor(_runtime_time * _event_fps)) % _event_loop_frames
	var event_state := _evaluate_events(event_frame)
	var physics_state := _step_pd_response(dt, event_state.force_impulse)

	var meta := {
		"runtime_time": _runtime_time,
		"event_frame": event_frame,
		"state": snap.get("state", ""),
		"transition_from": snap.get("transition_from", ""),
		"inertial_active": snap.get("inertial_active", false),
		"inertial_progress": snap.get("inertial_progress", 1.0),
		"slot_name": snap.get("slot_name", ""),
		"slot_weight": snap.get("slot_weight", 0.0),
		"active_events": event_state.active_ids,
		"physics_angle_deg": physics_state.angle_deg,
		"physics_torque": physics_state.torque,
	}
	if rewind != null:
		rewind.record_snapshot(pose, meta)

	_last_step = {
		"ok": true,
		"runtime_time": _runtime_time,
		"event_frame": event_frame,
		"skeleton": _skeleton_dict,
		"locals": locals,
		"world": world,
		"pose_graph": snap,
		"state": snap.get("state", ""),
		"previous_state": snap.get("previous_state", ""),
		"transition_from": snap.get("transition_from", ""),
		"inertial_active": snap.get("inertial_active", false),
		"inertial_remaining": snap.get("inertial_remaining", 0.0),
		"inertial_progress": snap.get("inertial_progress", 1.0),
		"slot_name": snap.get("slot_name", ""),
		"slot_weight": snap.get("slot_weight", 0.0),
		"base_clips_evaluated": snap.get("base_clips_evaluated", 1),
		"slot_clips_evaluated": snap.get("slot_clips_evaluated", 0),
		"total_clips_evaluated": snap.get("total_clips_evaluated", 1),
		"active_nodes": snap.get("active_nodes", []),
		"ik": ik_info,
		"ik_diagnostics": ik_diagnostics,
		"events": event_state,
		"physics_drive": physics_state,
		"rewind_frames": rewind.get_frame_count() if rewind != null else 0,
		"parameters": _parameters.duplicate(true),
	}
	return _last_step


func _world_from_pose_buffer(pose: PoseBuffer) -> Dictionary:
	var world: Dictionary = {}
	var bones: Array = _skeleton_dict.get("bones", [])
	var deferred: Array = []
	for bone in bones:
		var bid := str(bone.id)
		var idx: int = int(_bone_id_to_index.get(bid, -1))
		if idx < 0 or idx >= pose.bone_count:
			continue
		var basis := Basis(pose.rotations[idx])
		var s: Vector3 = pose.scales[idx]
		if not s.is_equal_approx(Vector3.ONE):
			basis = basis.scaled_local(s)
		var lxf := Transform3D(basis, pose.positions[idx])
		var pid = bone.parentId
		if pid == null:
			world[bid] = lxf
		elif world.has(str(pid)):
			world[bid] = world[str(pid)] * lxf
		else:
			deferred.append([bone, lxf])
	if not deferred.is_empty():
		for _p in range(deferred.size()):
			var rem: Array = []
			for pair in deferred:
				var b: Dictionary = pair[0]
				var pid_s := str(b.parentId)
				if world.has(pid_s):
					world[str(b.id)] = world[pid_s] * (pair[1] as Transform3D)
				else:
					rem.append(pair)
			deferred = rem
			if deferred.is_empty():
				break
	return world


func rewind_to_frame(logical_index: int) -> Dictionary:
	if not is_compiled() or rewind == null:
		return _fail("NOT_COMPILED", "Rewind 버퍼가 준비되지 않았습니다.")
	var frame_data := rewind.get_frame(logical_index)
	if frame_data.is_empty():
		return _fail("OUT_OF_RANGE", "Rewind 프레임 인덱스가 범위를 벗어났습니다.")
	var pose: PoseBuffer = frame_data.pose
	pose.apply_to_skeleton(_skeleton)
	var locals := pose.to_motion_locals(_skeleton_dict, _bone_id_to_index)
	var world := Graph.world_from_locals(_skeleton_dict, locals)
	return {
		"ok": true,
		"logical_index": logical_index,
		"recorded_index": frame_data.get("index", logical_index),
		"meta": frame_data.get("meta", {}),
		"skeleton": _skeleton_dict,
		"locals": locals,
		"world": world,
	}


func bake_quantized(clip_id: String = "", fps: float = 60.0) -> Dictionary:
	if not is_compiled():
		return _fail("NOT_COMPILED", "MotionRuntime이 아직 컴파일되지 않았습니다.")
	var cid := clip_id
	if cid.is_empty():
		var cur_state := String(pose_graph.get_current_state())
		if _state_meta.has(cur_state):
			cid = str(_state_meta[cur_state].clip_id)
		elif not _animations_by_clip_id.is_empty():
			cid = str(_animations_by_clip_id.keys()[0])
	if not _animations_by_clip_id.has(cid):
		return _fail("CLIP_NOT_FOUND", "Quantized Bake 대상 클립을 찾을 수 없습니다: " + cid)
	var anim: Animation = _animations_by_clip_id[cid]
	var qclip := CrowdEvaluator.QuantizedClip.bake_from_animation(anim, _skeleton, fps)
	_quantized_cache[cid] = qclip
	var res_bytes := qclip.resident_bytes()
	var raw_bytes := CrowdEvaluator.QuantizedClip.uncompressed_bytes(qclip.bone_count, qclip.key_count, true)
	var saving_pct := (1.0 - float(res_bytes) / maxf(1.0, float(raw_bytes))) * 100.0
	return {
		"ok": true,
		"clip_id": cid,
		"bone_count": qclip.bone_count,
		"key_count": qclip.key_count,
		"duration": qclip.duration,
		"sample_rate": qclip.sample_rate,
		"resident_bytes": res_bytes,
		"uncompressed_bytes": raw_bytes,
		"memory_saving_pct": saving_pct,
		"quantized_clip": qclip,
	}


func run_crowd_benchmark(clip_id: String = "", agent_count: int = 200, steps: int = 12, prefer_native: bool = true) -> Dictionary:
	if not is_compiled():
		return _fail("NOT_COMPILED", "MotionRuntime이 아직 컴파일되지 않았습니다.")
	var count := clampi(agent_count, 1, 512)
	var step_count := clampi(steps, 1, 60)
	var baked := bake_quantized(clip_id, 60.0)
	if not baked.get("ok", false):
		return baked
	var qclip = baked.quantized_clip
	var eval := CrowdEvaluator.new()
	eval.setup(qclip, count, prefer_native)

	var skels: Array[Skeleton3D] = []
	skels.resize(count)
	for i in count:
		skels[i] = _build_skeleton3d(_skeleton_dict)

	var total_ms_list: Array[float] = []
	var wait_ms_list: Array[float] = []
	var apply_ms_list: Array[float] = []
	for _s in step_count:
		var m := eval.step_parallel(1.0 / 60.0, skels)
		total_ms_list.append(float(m.get("main_total_ms", 0.0)))
		wait_ms_list.append(float(m.get("worker_wait_ms", 0.0)))
		apply_ms_list.append(float(m.get("main_apply_ms", 0.0)))

	for s in skels:
		if is_instance_valid(s):
			s.free()

	total_ms_list.sort()
	wait_ms_list.sort()
	apply_ms_list.sort()
	var mid := total_ms_list.size() / 2
	return {
		"ok": true,
		"clip_id": baked.clip_id,
		"agent_count": count,
		"bone_count": qclip.bone_count,
		"bones_per_tick": count * qclip.bone_count,
		"steps": step_count,
		"native": eval.is_using_native(),
		"backend": "C++ GDExtension (8T)" if eval.is_using_native() else "GDScript WorkerThreadPool",
		"resident_bytes": baked.resident_bytes,
		"uncompressed_bytes": baked.uncompressed_bytes,
		"memory_saving_pct": baked.memory_saving_pct,
		"p50_main_total_ms": total_ms_list[mid],
		"p50_worker_wait_ms": wait_ms_list[mid],
		"p50_main_apply_ms": apply_ms_list[mid],
	}


static func build_runtime_scene(document: Dictionary, options: Dictionary = {}) -> Dictionary:
	var issues := Model.validate_document(document)
	if not issues.is_empty():
		return {"ok": false, "error": issues[0]}
	var lib: Dictionary = document.get("animationLibrary", {})
	var skeletons: Dictionary = lib.get("skeletons", {})
	var clips: Dictionary = lib.get("clips", {})
	if skeletons.is_empty() or clips.is_empty():
		return _fail("EMPTY_LIBRARY", "Runtime Scene 생성에 필요한 Skeleton/Clip이 없습니다.")

	var skeleton_id := str(options.get("skeleton_id", ""))
	if skeleton_id.is_empty() or not skeletons.has(skeleton_id):
		for cid in clips.keys():
			skeleton_id = str(clips[cid].get("skeletonId", ""))
			if skeletons.has(skeleton_id):
				break
	if not skeletons.has(skeleton_id):
		return _fail("SKELETON_NOT_FOUND", "Skeleton을 찾을 수 없습니다.")
	var skel_dict: Dictionary = skeletons[skeleton_id]

	var player_script = load("res://addons/playforge_motion/runtime/motion_runtime_player.gd")
	var root := Node3D.new()
	root.name = "PlayForgeMotionRuntimeScene"
	root.set_script(player_script)
	root.set("document_json", JSON.stringify(document))
	root.set("speed", float(options.get("speed", document.get("defaultParameters", {}).get("speed", 1.8))))
	root.set("playing", true)
	root.set("auto_speed_transitions", true)

	var skel := _build_skeleton3d(skel_dict)
	skel.name = "Skeleton3D"
	root.add_child(skel)
	skel.owner = root

	var mod := PoseGraphModifier.new()
	mod.name = "PoseGraphModifier"
	skel.add_child(mod)
	mod.owner = root

	# Attach real GLB skin when registered (e.g. Hero 85-bone), otherwise lightweight joint/limb geometry.
	var skinned := false
	if skeleton_id == "rig:hero_85" and FileAccess.file_exists("res://samples/hero/hero_skin.glb"):
		var hero_builder = load("res://samples/hero/hero_demo_builder.gd")
		if hero_builder != null:
			var skin_res: Dictionary = hero_builder.load_hero_skin_on_skeleton(skel, root)
			skinned = skin_res.get("ok", false)
	if not skinned:
		var names := IO._bone_names(skel_dict)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color("86cbb9")
		mat.metallic = 0.25
		mat.roughness = 0.4
		for bone in skel_dict.bones:
			var att := BoneAttachment3D.new()
			att.name = "Joint_" + str(names[bone.id])
			att.bone_name = str(names[bone.id])
			skel.add_child(att)
			att.owner = root
			var sph := MeshInstance3D.new()
			var sm := SphereMesh.new()
			sm.radius = 0.04
			sm.height = 0.08
			sph.mesh = sm
			sph.material_override = mat
			att.add_child(sph)
			sph.owner = root
			for child_bone in skel_dict.bones:
				if child_bone.parentId != bone.id:
					continue
				var d := _vec3(child_bone.translation)
				if d.length() < 0.001:
					continue
				var limb := MeshInstance3D.new()
				var cm := CylinderMesh.new()
				cm.top_radius = 0.025
				cm.bottom_radius = 0.035
				cm.height = d.length()
				limb.mesh = cm
				limb.material_override = mat
				limb.position = d * 0.5
				limb.quaternion = Quaternion(Vector3.UP, d.normalized())
				att.add_child(limb)
				limb.owner = root

	var cam := Camera3D.new()
	cam.name = "Camera3D"
	root.add_child(cam)
	cam.owner = root
	cam.position = Vector3(2.7, 1.8, 3.7)
	cam.transform = cam.transform.looking_at(Vector3(0.0, 0.9, 0.0), Vector3.UP)
	cam.current = true

	var light := DirectionalLight3D.new()
	light.name = "KeyLight"
	light.rotation_degrees = Vector3(-38, -30, 0)
	light.light_energy = 1.5
	root.add_child(light)
	light.owner = root

	var env_node := WorldEnvironment.new()
	env_node.name = "WorldEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("13222b")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("b4c7d6")
	env.ambient_light_energy = 0.75
	env_node.environment = env
	root.add_child(env_node)
	env_node.owner = root

	return {"ok": true, "scene": root, "skeleton_id": skeleton_id, "bone_count": skel.get_bone_count()}


static func save_runtime_scene(document: Dictionary, path: String, options: Dictionary = {}) -> Dictionary:
	if not path.get_extension().to_lower() in ["tscn", "scn"]:
		return _fail("INVALID_EXTENSION", "Runtime Scene은 .tscn 또는 .scn으로 저장하세요.")
	var built := build_runtime_scene(document, options)
	if not built.get("ok", false):
		return built
	var scene: Node3D = built.scene
	var packed := PackedScene.new()
	var err := packed.pack(scene)
	if err == OK:
		err = ResourceSaver.save(packed, path)
	scene.free()
	if err != OK:
		return _fail("SCENE_SAVE_FAILED", error_string(err))
	var bytes := FileAccess.get_file_as_bytes(path)
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(bytes)
	var sha := h.finish().hex_encode()
	var receipt := {
		"kind": "runtime-scene",
		"filename": path.get_file(),
		"bytes": bytes.size(),
		"sha256": sha,
		"profile": "PlayForge Animation Runtime (PoseGraphModifier + InertialBlender + Events)",
		"createdAt": Time.get_datetime_string_from_system(true) + "Z",
	}
	return {
		"ok": true,
		"path": path,
		"resource_type": "PackedScene",
		"runtime_compiled": true,
		"bone_count": built.bone_count,
		"receipt": receipt,
	}


func _compile_blend_thresholds(node_map: Dictionary) -> void:
	var edges: Array = _document.get("edges", [])
	for n in _document.get("nodes", []):
		if not (n is Dictionary):
			continue
		var ntype := str(n.get("type", ""))
		if ntype != "blend" and ntype != "blend2":
			continue
		var nid := str(n.get("id", ""))
		var port_sources: Dictionary = {}
		for e in edges:
			if e is Dictionary and str(e.get("to", "")) == nid:
				port_sources[str(e.get("port", ""))] = str(e.get("from", ""))
		var positions: Array = n.get("positions", [0.0, 1.8, 4.5] if ntype == "blend" else [0.0, 1.0])
		var ports := ["a", "b", "c"] if ntype == "blend" else ["a", "b"]
		var list: Array = []
		for i in range(ports.size()):
			var src_id := str(port_sources.get(ports[i], ""))
			if _state_meta.has(src_id):
				var pos_val := float(positions[i]) if i < positions.size() else float(i) * 1.8
				list.append({"state_id": src_id, "speed": pos_val})
		if not list.is_empty():
			list.sort_custom(func(a, b): return float(a.speed) < float(b.speed))
			_blend_thresholds = list
			return


func _resolve_state_for_speed(speed_val: float) -> String:
	if _blend_thresholds.is_empty():
		return ""
	var best_id := str(_blend_thresholds[0].state_id)
	var best_dist := absf(speed_val - float(_blend_thresholds[0].speed))
	for i in range(1, _blend_thresholds.size()):
		var d := absf(speed_val - float(_blend_thresholds[i].speed))
		if d < best_dist:
			best_dist = d
			best_id = str(_blend_thresholds[i].state_id)
	return best_id


func _resolve_state_id(query: String) -> String:
	if _state_meta.has(query):
		return query
	var low := query.strip_edges().to_lower()
	for sid in _state_meta.keys():
		if str(sid).to_lower() == low:
			return str(sid)
		var lbl := str(_state_meta[sid].get("label", "")).to_lower()
		if lbl == low or lbl.begins_with(low):
			return str(sid)
	# Semantic fallback for authored transition names like "Move" -> "walk", "Airborne" -> "jump".
	if low == "move" and _state_meta.has("walk"):
		return "walk"
	if low == "airborne":
		for sid in _state_meta.keys():
			if "jump" in str(sid).to_lower():
				return str(sid)
	return ""


func _lookup_transition_duration(from_state: String, to_state: String) -> float:
	var f_low := from_state.to_lower()
	var t_low := to_state.to_lower()
	for tr in _transitions:
		if not (tr is Dictionary):
			continue
		var tr_from := str(tr.get("from", "")).to_lower()
		var tr_to := str(tr.get("to", "")).to_lower()
		var from_match := tr_from == f_low or (tr_from == "move" and f_low in ["walk", "run"]) or (tr_from == "airborne" and "jump" in f_low)
		var to_match := tr_to == t_low or (tr_to == "move" and t_low in ["walk", "run"]) or (tr_to == "airborne" and "jump" in t_low)
		if from_match and to_match:
			return clampf(float(tr.get("duration", 0.2)), 0.01, 5.0)
	return 0.2


func _configure_pd_from_physics(physics: Dictionary) -> Dictionary:
	var strength := clampf(float(physics.get("strength", 0.65)), 0.0, 1.0)
	_pd_limit_deg = clampf(float(physics.get("limit", 45.0)), 1.0, 120.0)
	_pd_balance = bool(physics.get("balance", true))
	_pd_kp = lerpf(2.0, 28.0, strength) * (1.0 if _pd_balance else 0.25)
	_pd_kd = lerpf(0.6, 4.8, strength)
	_pd_max_torque = lerpf(1.0, 24.0, strength)
	return {
		"joint": str(physics.get("joint", "Pelvis")),
		"strength": strength,
		"limit_deg": _pd_limit_deg,
		"balance": _pd_balance,
		"kp": _pd_kp,
		"kd": _pd_kd,
		"max_torque": _pd_max_torque,
	}


func _evaluate_events(frame_idx: int) -> Dictionary:
	var active_ids: Array[String] = []
	var active_items: Array = []
	var entered_ids: Array[String] = []
	var force_impulse := 0.0
	var next_map: Dictionary = {}
	for ev in _events:
		if not (ev is Dictionary) or not bool(ev.get("enabled", true)):
			continue
		var s := int(ev.get("start", 0))
		var e := int(ev.get("end", 0))
		if frame_idx >= s and frame_idx <= e:
			var eid := str(ev.get("id", ""))
			active_ids.append(eid)
			next_map[eid] = true
			active_items.append({
				"id": eid,
				"label": str(ev.get("label", eid)),
				"kind": str(ev.get("kind", "Behaviour")),
				"track": int(ev.get("track", 0)),
				"strength": float(ev.get("strength", 0.5)),
			})
			if not _prev_active_event_ids.has(eid):
				entered_ids.append(eid)
			if int(ev.get("track", 0)) == 1 or str(ev.get("kind", "")).to_lower() == "force":
				force_impulse += float(ev.get("strength", 0.5)) * 12.0
	_prev_active_event_ids = next_map
	return {
		"frame": frame_idx,
		"active_ids": active_ids,
		"active_items": active_items,
		"entered_ids": entered_ids,
		"force_impulse": force_impulse,
	}


func _step_pd_response(dt: float, external_torque: float) -> Dictionary:
	var limit_rad := deg_to_rad(_pd_limit_deg)
	if dt > 0.0:
		var sub_steps := maxi(1, int(ceil(dt * 120.0)))
		var sub_dt := dt / float(sub_steps)
		for _i in sub_steps:
			var err := wrapf(_pd_target_rad - _pd_angle_rad, -PI, PI)
			var raw_torque := _pd_kp * err - _pd_kd * _pd_omega_rad
			_pd_last_torque = clampf(raw_torque, -_pd_max_torque, _pd_max_torque)
			var total_torque := _pd_last_torque + external_torque
			_pd_omega_rad += total_torque * sub_dt
			_pd_angle_rad += _pd_omega_rad * sub_dt
			if _pd_angle_rad > limit_rad:
				_pd_angle_rad = limit_rad
				if _pd_omega_rad > 0.0:
					_pd_omega_rad = 0.0
			elif _pd_angle_rad < -limit_rad:
				_pd_angle_rad = -limit_rad
				if _pd_omega_rad < 0.0:
					_pd_omega_rad = 0.0
	if is_instance_valid(_active_ragdoll) and _active_ragdoll.has_method("step_control"):
		_active_ragdoll.set("target_angle_rad", _pd_target_rad)
		_active_ragdoll.call("step_control")
	return {
		"joint": str(_physics.get("joint", "Pelvis")),
		"angle_deg": rad_to_deg(_pd_angle_rad),
		"omega_rad": _pd_omega_rad,
		"torque": _pd_last_torque,
		"external_torque": external_torque,
		"kp": _pd_kp,
		"kd": _pd_kd,
		"max_torque": _pd_max_torque,
		"limit_deg": _pd_limit_deg,
		"balance": _pd_balance,
	}


static func _vec3(arr: Array) -> Vector3:
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))


static func _build_skeleton3d(skeleton_dict: Dictionary) -> Skeleton3D:
	var node := Skeleton3D.new()
	var names := IO._bone_names(skeleton_dict)
	var indices: Dictionary = {}
	for bone in skeleton_dict.bones:
		node.add_bone(str(names[bone.id]))
		indices[bone.id] = node.get_bone_count() - 1
	for bone in skeleton_dict.bones:
		var i: int = int(indices[bone.id])
		if bone.parentId != null and indices.has(bone.parentId):
			node.set_bone_parent(i, int(indices[bone.parentId]))
		var rest := Transform3D(IO.rotation_basis(bone.rotation).scaled_local(_vec3(bone.scale)), _vec3(bone.translation))
		node.set_bone_rest(i, rest)
		node.set_bone_pose_position(i, rest.origin)
		node.set_bone_pose_rotation(i, rest.basis.orthonormalized().get_rotation_quaternion().normalized())
		node.set_bone_pose_scale(i, rest.basis.get_scale())
	return node


func _map_bone_indices(skel: Skeleton3D, skeleton_dict: Dictionary) -> void:
	_bone_id_to_index.clear()
	_bone_names = IO._bone_names(skeleton_dict)
	for bone in skeleton_dict.bones:
		var bid := str(bone.id)
		var bname := str(_bone_names.get(bid, bid))
		var idx := skel.find_bone(bname)
		if idx < 0:
			idx = skel.find_bone(bid)
		if idx >= 0:
			_bone_id_to_index[bid] = idx
