@tool
class_name KawaiiPhysicsModifier
extends SkeletonModifier3D

# Godot 4 SkeletonModifier3D port of OVERDARE UE 5.6 AnimNode_KawaiiPhysics.
# Implements:
# - Multi-chain ordered evaluation (UE MotionStudio `graph.modifiers.json` v6 parity)
# - Bone chain DFS discovery (`rootBone`, `additionalRootBones`, `excludeBones`), dummy tip bone, subdivision
# - Procedural bone displacement (`syncBones[]` with per-axis direction filter, globalScale & distance attenuation)
# - Framerate-compensated Verlet integration + damping + stiffness pose pull + world-space inertia + teleport reset
# - Gravity, simple external force, and directional wind
# - Collision limits: Sphere (Outer/Inner), Capsule, TaperedCapsule, Box (OBB + inside push-out), Planar
# - XPBD BoneConstraints + Auto Sibling Net (open/closed loop) + child dummy pairs + bridge collision proxy dummies
# - Cone angle limit (`limitAngle`) + exact parent->child bone length preservation
# - Minimal-arc quaternion pose writeback blended by `alpha`

const KawaiiCodec := preload("kawaii_modifiers_codec.gd")
const Profile := preload("kawaii_profile.gd")
const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const TELEPORT_DIST_M := 3.0        # UE 300 cm
const TELEPORT_ROT_DEG := 10.0      # UE 10 deg
const EPS := 1.0e-5

@export var simulation_enabled: bool = true
@export var profile: Profile:
	set(value):
		if profile != null and profile.changed.is_connected(_reload_profile):
			profile.changed.disconnect(_reload_profile)
		profile = value
		if profile != null:
			profile.changed.connect(_reload_profile)
		_reload_profile()
@export_range(0.0, 4.0, 0.05) var global_damping_scale: float = 1.0
@export_range(0.0, 4.0, 0.05) var global_stiffness_scale: float = 1.0
@export_range(0.0, 4.0, 0.05) var global_limit_angle_scale: float = 1.0
@export var global_wind_velocity: Vector3 = Vector3.ZERO
@export var global_gravity_override_enabled: bool = false
@export var global_gravity_override: Vector3 = Vector3(0.0, -9.8, 0.0)

var modifier_specs: Array[Dictionary] = []
var _chains: Array[Dictionary] = []
var _has_prev_skel_xf: bool = false
var _prev_skel_xf: Transform3D = Transform3D.IDENTITY
var _initialized_skeleton_id: int = 0
var _step_count: int = 0

func _reload_profile() -> void:
	set_modifiers(profile.chains() if profile else [])

func clear_modifiers() -> void:
	modifier_specs.clear()
	_chains.clear()
	_has_prev_skel_xf = false
	_step_count = 0

func set_modifiers(specs: Array) -> void:
	modifier_specs.clear()
	for entry in specs:
		if entry is Dictionary:
			modifier_specs.append(entry.duplicate(true))
	rebuild_chains()

func load_from_json_file(path: String) -> Dictionary:
	var parsed: Dictionary = KawaiiCodec.load_json_file(path)
	if parsed.get("ok", false):
		set_modifiers(parsed.get("modifiers", []))
	return parsed

func load_from_glb_extras(glb_path: String) -> Dictionary:
	var parsed: Dictionary = KawaiiCodec.extract_glb_kawaii_chains(glb_path)
	if parsed.get("ok", false):
		set_modifiers(parsed.get("modifiers", []))
	return parsed

func reset_dynamics() -> void:
	var skel := get_skeleton()
	_has_prev_skel_xf = false
	_step_count = 0
	for chain in _chains:
		chain["initialized"] = false
		chain["warmed_up"] = false
		chain.prev_planes.clear()
		if is_instance_valid(skel):
			_capture_chain_pose(skel, chain, true)

## NM port spec 2026-12-17 section 2: chains with a `states` scope run only in those states.
## "" (no state machine) runs every chain. A chain that becomes active again restarts from the pose.
var modifier_state := ""

func set_modifier_state(state_name: String) -> void:
	var skel := get_skeleton()
	for chain in _chains:
		var scope: Array = chain.spec.get("states", []) if chain.spec.get("states") is Array else []
		var was := state_name != modifier_state and modifier_state != "" and not KawaiiCodec.runs_in(scope, modifier_state)
		if was and KawaiiCodec.runs_in(scope, state_name):
			chain["initialized"] = false
			chain["warmed_up"] = false
			if is_instance_valid(skel):
				_capture_chain_pose(skel, chain, true)
	modifier_state = state_name

func _is_teleported(distance_m: float, rotation_deg: float, spec: Dictionary) -> bool:
	var distance_threshold := maxf(0.0, float(spec.get("teleport_distance_threshold", TELEPORT_DIST_M)))
	var rotation_threshold := maxf(0.0, float(spec.get("teleport_rotation_threshold", TELEPORT_ROT_DEG)))
	return (distance_threshold > 0.0 and distance_m >= distance_threshold) or (rotation_threshold > 0.0 and rotation_deg >= rotation_threshold)

func _scale_component_move(move_vec_skel: Vector3, spec: Dictionary) -> Vector3:
	return move_vec_skel * float(spec.get("skel_comp_move_scale", 1.0))

func _sample_damping_by_length(curve: Array, length_rate: float) -> float:
	if curve.is_empty():
		return 1.0
	if curve.size() == 1:
		return clampf(float(curve[0]), 0.0, 1.0)
	var sample_pos := clampf(length_rate, 0.0, 1.0) * float(curve.size() - 1)
	var lower := int(floor(sample_pos))
	var upper := mini(lower + 1, curve.size() - 1)
	return clampf(lerpf(float(curve[lower]), float(curve[upper]), sample_pos - float(lower)), 0.0, 1.0)

func _sample_length_curve(curve: Array, length_rate: float, default_value: float = 1.0) -> float:
	if curve.is_empty():
		return default_value
	var x := clampf(length_rate, 0.0, 1.0)
	if curve.size() == 1:
		return maxf(0.0, float(curve[0].get("y", default_value)))
	var first: Dictionary = curve[0]
	if x <= float(first.get("x", 0.0)):
		return maxf(0.0, float(first.get("y", default_value)))
	for i in range(1, curve.size()):
		var right: Dictionary = curve[i]
		var right_x := float(right.get("x", 1.0))
		if x <= right_x:
			var left: Dictionary = curve[i - 1]
			var left_x := float(left.get("x", 0.0))
			var span := right_x - left_x
			var t := (x - left_x) / span if span > EPS else 1.0
			return maxf(0.0, lerpf(float(left.get("y", default_value)), float(right.get("y", default_value)), t))
	return maxf(0.0, float(curve[curve.size() - 1].get("y", default_value)))

func _initial_extra_steps(spec: Dictionary) -> int:
	return clampi(int(spec.get("initial_extra_steps", 0)), 0, 600)

func _chain_in_scope(spec: Dictionary) -> bool:
	if modifier_state == "":
		return true
	var scope: Array = spec.get("states", []) if spec.get("states") is Array else []
	return KawaiiCodec.runs_in(scope, modifier_state)

func get_chain_count() -> int:
	return _chains.size()

func get_total_simulated_bones() -> int:
	var total := 0
	for chain in _chains:
		for b in chain.bones:
			if not bool(b.is_dummy) and int(b.bone_idx) >= 0:
				total += 1
	return total

static func build_sibling_net_pairs(skel: Skeleton3D, spec: Dictionary) -> Array[Dictionary]:
	var pairs: Array[Dictionary] = []
	if not is_instance_valid(skel):
		return pairs
	var exclude_set := {}
	for ex in spec.get("exclude_bones", []):
		exclude_set[str(ex)] = true

	var root_indices: Array[int] = []
	var primary := str(spec.get("root_bone", ""))
	if primary != "":
		var r0 := skel.find_bone(primary)
		if r0 >= 0 and not exclude_set.has(primary):
			root_indices.append(r0)
	for extra in spec.get("additional_root_bones", []):
		var s := str(extra)
		if s != "" and not exclude_set.has(s):
			var ri := skel.find_bone(s)
			if ri >= 0 and not root_indices.has(ri):
				root_indices.append(ri)
	if root_indices.is_empty():
		return pairs

	# Collect depth-indexed bone name strands
	var strands: Array = []
	var start_depth := 1
	var collect_strand := func(start_idx: int) -> Array[String]:
		var strand: Array[String] = []
		var cur := start_idx
		var guard := 0
		while cur >= 0 and guard < 128:
			guard += 1
			var bn := skel.get_bone_name(cur)
			if exclude_set.has(bn):
				break
			strand.append(bn)
			var next_child := -1
			for ch in skel.get_bone_children(cur):
				if not exclude_set.has(skel.get_bone_name(ch)):
					next_child = ch
					break
			cur = next_child
		return strand

	if root_indices.size() >= 2:
		# Multi-root: connect adjacent strands at depth d >= 1
		start_depth = 1
		for ri in root_indices:
			var st: Array[String] = collect_strand.call(ri)
			if st.size() > 1:
				strands.append(st)
	else:
		# Single root with >= 2 direct child branches: connect sibling branches from depth d >= 0
		start_depth = 0
		var direct_children: Array[int] = []
		for ch in skel.get_bone_children(root_indices[0]):
			if not exclude_set.has(skel.get_bone_name(ch)):
				direct_children.append(ch)
		if direct_children.size() < 2:
			return pairs
		for ch in direct_children:
			var st: Array[String] = collect_strand.call(ch)
			if not st.is_empty():
				strands.append(st)

	if strands.size() < 2:
		return pairs

	var closed_loop := bool(spec.get("auto_sibling_net_closed_loop", false))
	var seen := {}
	var add_pair := func(a: String, b: String):
		if a == "" or b == "" or a == b:
			return
		var key := (a + "|" + b) if a < b else (b + "|" + a)
		if seen.has(key):
			return
		seen[key] = true
		pairs.append({
			"bone1": a,
			"bone2": b,
			"override_compliance": false,
			"compliance_type": str(spec.get("bone_constraint_compliance", "Leather")),
			"exclude_from_subdivision": false,
		})

	var strand_count := strands.size()
	var edge_count := strand_count if (closed_loop and strand_count >= 3) else (strand_count - 1)
	for s_i in edge_count:
		var sa: Array = strands[s_i]
		var sb: Array = strands[(s_i + 1) % strand_count]
		var max_d := mini(sa.size(), sb.size())
		for d in range(start_depth, max_d):
			add_pair.call(str(sa[d]), str(sb[d]))
	return pairs

func get_debug_chain_info() -> Dictionary:
	var anchor_bones := {}
	var dynamic_bones := {}
	var chain_summaries: Array[Dictionary] = []
	var active_limits: Array[Dictionary] = []
	var sync_links: Array[Dictionary] = []
	var constraint_links: Array[Dictionary] = []
	var skel := get_skeleton()
	for chain in _chains:
		var spec: Dictionary = chain.spec
		var bones: Array = chain.bones
		var b_indices: Array[int] = []
		for b in bones:
			var idx: int = int(b.bone_idx)
			if idx < 0:
				continue
			b_indices.append(idx)
			if int(b.parent_idx) < 0:
				anchor_bones[idx] = true
			else:
				dynamic_bones[idx] = true
		var resolved_constraints: Array = chain.get("constraints", [])
		chain_summaries.append({
			"id": str(spec.get("id", "")),
			"name": str(spec.get("name", "")),
			"enabled": bool(spec.get("enabled", true)),
			"root_bone": str(spec.get("root_bone", "")),
			"bone_indices": b_indices,
			"total_nodes": bones.size(),
			"constraint_count": resolved_constraints.size(),
			"sync_bone_count": chain.get("sync_bones", []).size(),
		})
		if is_instance_valid(skel) and bool(spec.get("enabled", true)):
			for lim in _resolve_limits_in_skeleton_space(skel, spec):
				active_limits.append(lim)
			for sb in chain.get("sync_bones", []):
				var src_idx: int = int(sb.src_skel_idx)
				if src_idx < 0:
					continue
				var src_pos: Vector3 = skel.get_bone_global_pose(src_idx).origin
				var targets: Array = sb.targets
				var first_target := true
				for mod_idx in targets:
					var mi: int = int(mod_idx)
					if mi >= 0 and mi < bones.size():
						sync_links.append({
							"source_pos": src_pos,
							"target_pos": Vector3(bones[mi].location),
							"enable_attenuation": first_target and bool(sb.enable_distance_attenuation),
							"inner_radius": float(sb.attenuation_inner_radius),
							"outer_radius": float(sb.attenuation_outer_radius),
						})
						first_target = false
			for bc in resolved_constraints:
				var i1: int = int(bc.idx1)
				var i2: int = int(bc.idx2)
				if i1 >= 0 and i1 < bones.size() and i2 >= 0 and i2 < bones.size():
					constraint_links.append({
						"pos1": Vector3(bones[i1].location),
						"pos2": Vector3(bones[i2].location),
						"is_dummy": bool(bc.is_dummy),
					})
	return {
		"anchor_bones": anchor_bones,
		"dynamic_bones": dynamic_bones,
		"chains": chain_summaries,
		"limits": active_limits,
		"sync_links": sync_links,
		"constraint_links": constraint_links,
	}

func _exit_tree() -> void:
	if _initialized_skeleton_id != 0:
		ExtRegistry.release_skeleton_claims("kawaii", _initialized_skeleton_id)

func rebuild_chains() -> void:
	if _initialized_skeleton_id != 0:
		ExtRegistry.release_skeleton_claims("kawaii", _initialized_skeleton_id)
	_chains.clear()
	_has_prev_skel_xf = false
	var skel := get_skeleton()
	if not is_instance_valid(skel):
		_initialized_skeleton_id = 0
		return
	_initialized_skeleton_id = skel.get_instance_id()
	for spec in modifier_specs:
		var chain := _build_chain_for_spec(skel, spec)
		if not chain.bones.is_empty():
			var claimed_names: Array = []
			for b in chain.bones:
				var bi := int(b.get("bone_idx", -1))
				if bi >= 0 and not bool(b.get("is_dummy", false)):
					claimed_names.append(skel.get_bone_name(bi))
			if ExtRegistry.claim_bone_chain("kawaii", _initialized_skeleton_id, claimed_names):
				_chains.append(chain)

func _build_chain_for_spec(skel: Skeleton3D, spec: Dictionary) -> Dictionary:
	var exclude_set := {}
	for ex in spec.get("exclude_bones", []):
		exclude_set[str(ex)] = true

	var root_names: Array[String] = []
	var primary := str(spec.get("root_bone", ""))
	if primary != "":
		root_names.append(primary)
	for extra in spec.get("additional_root_bones", []):
		var s := str(extra)
		if s != "" and not root_names.has(s):
			root_names.append(s)

	var bones: Array[Dictionary] = []
	var visited_skel_idx := {}
	var subdiv: int = clampi(int(spec.get("bone_subdivision_count", 0)), 0, 16)
	var dummy_len: float = maxf(0.0, float(spec.get("dummy_bone_length", 0.05)))

	for rname in root_names:
		var ridx := skel.find_bone(rname)
		if ridx < 0 or visited_skel_idx.has(ridx):
			continue
		_dfs_collect_bones(skel, ridx, -1, 0.0, exclude_set, visited_skel_idx, bones, subdiv, dummy_len)

	var max_len := 0.0
	for b in bones:
		max_len = maxf(max_len, float(b.length_from_root))
	if max_len > EPS:
		for b in bones:
			b.length_rate = float(b.length_from_root) / max_len

	var chain := {
		"spec": spec,
		"bones": bones,
		"initialized": false,
		"warmed_up": false,
		"prev_planes": {},
		"sync_bones": [] as Array[Dictionary],
		"constraints": [] as Array[Dictionary],
	}
	_capture_chain_pose(skel, chain, true)
	_init_chain_sync_bones(skel, chain)
	_init_chain_bone_constraints(skel, chain)
	return chain

func _make_modify_bone(bone_idx: int, parent_idx: int, length_from_parent: float, length_from_root: float, is_dummy: bool, dummy_offset_local: Vector3 = Vector3.ZERO, is_inter_bone_dummy: bool = false) -> Dictionary:
	return {
		"bone_idx": bone_idx,
		"parent_idx": parent_idx,
		"child_indices": [] as Array[int],
		"is_dummy": is_dummy,
		"is_inter_bone_dummy": is_inter_bone_dummy,
		"dummy_offset_local": dummy_offset_local,
		"length_from_parent": length_from_parent,
		"length_from_root": length_from_root,
		"length_rate": 0.0,
		"pose_location": Vector3.ZERO,
		"pose_rotation": Quaternion.IDENTITY,
		"pose_scale": Vector3.ONE,
		"location": Vector3.ZERO,
		"prev_location": Vector3.ZERO,
	}

func _dfs_collect_bones(
	skel: Skeleton3D,
	skel_idx: int,
	parent_mod_idx: int,
	parent_dist_from_root: float,
	exclude_set: Dictionary,
	visited: Dictionary,
	bones: Array[Dictionary],
	subdiv: int,
	dummy_len: float
) -> void:
	var bname := skel.get_bone_name(skel_idx)
	if exclude_set.has(bname) or visited.has(skel_idx):
		return
	visited[skel_idx] = true

	var rest_xf := skel.get_bone_global_rest(skel_idx)
	var parent_rest_pos := rest_xf.origin
	var seg_len := 0.0
	if parent_mod_idx >= 0:
		var p_skel_idx: int = int(bones[parent_mod_idx].bone_idx)
		if p_skel_idx >= 0:
			parent_rest_pos = skel.get_bone_global_rest(p_skel_idx).origin
		else:
			parent_rest_pos = bones[parent_mod_idx].pose_location
		seg_len = rest_xf.origin.distance_to(parent_rest_pos)

	var cur_parent := parent_mod_idx
	var cur_root_dist := parent_dist_from_root

	if parent_mod_idx >= 0 and subdiv > 0 and seg_len > EPS:
		var step_len := seg_len / float(subdiv + 1)
		for s in range(1, subdiv + 1):
			var frac := float(s) / float(subdiv + 1)
			var mid_pos := parent_rest_pos.lerp(rest_xf.origin, frac)
			var sub_idx := bones.size()
			var sub_b := _make_modify_bone(-1, cur_parent, step_len, cur_root_dist + step_len, true, Vector3.ZERO, true)
			sub_b["from_bone"] = parent_mod_idx
			sub_b["to_skeleton"] = skel_idx
			sub_b["fraction"] = frac
			sub_b.pose_location = mid_pos
			sub_b.location = mid_pos
			sub_b.prev_location = mid_pos
			bones.append(sub_b)
			bones[cur_parent].child_indices.append(sub_idx)
			cur_parent = sub_idx
			cur_root_dist += step_len
		seg_len = step_len

	var my_idx := bones.size()
	var my_dist := cur_root_dist + seg_len
	var mb := _make_modify_bone(skel_idx, cur_parent, seg_len, my_dist, false, Vector3.ZERO, false)
	mb.pose_location = rest_xf.origin
	mb.pose_rotation = rest_xf.basis.get_rotation_quaternion()
	mb.pose_scale = rest_xf.basis.get_scale()
	mb.location = rest_xf.origin
	mb.prev_location = rest_xf.origin
	bones.append(mb)
	if cur_parent >= 0:
		bones[cur_parent].child_indices.append(my_idx)

	var children := skel.get_bone_children(skel_idx)
	var added_child := false
	for cidx in children:
		var cname := skel.get_bone_name(cidx)
		if exclude_set.has(cname):
			continue
		var before := bones.size()
		_dfs_collect_bones(skel, cidx, my_idx, my_dist, exclude_set, visited, bones, subdiv, dummy_len)
		if bones.size() > before:
			added_child = true

	if not added_child and dummy_len > EPS:
		var tip_dir := Vector3(0.0, -1.0, 0.0)
		if cur_parent >= 0:
			var from_p: Vector3 = rest_xf.origin - Vector3(bones[cur_parent].pose_location)
			if from_p.length_squared() > EPS * EPS:
				tip_dir = from_p.normalized()
		elif skel.get_bone_parent(skel_idx) >= 0:
			var sk_p := skel.get_bone_global_rest(skel.get_bone_parent(skel_idx)).origin
			var from_p := rest_xf.origin - sk_p
			if from_p.length_squared() > EPS * EPS:
				tip_dir = from_p.normalized()
		var local_offset := rest_xf.basis.inverse() * (tip_dir * dummy_len)
		var dummy_idx := bones.size()
		var db := _make_modify_bone(-1, my_idx, dummy_len, my_dist + dummy_len, true, local_offset, false)
		var dummy_pos := rest_xf.origin + tip_dir * dummy_len
		db.pose_location = dummy_pos
		db.location = dummy_pos
		db.prev_location = dummy_pos
		bones.append(db)
		bones[my_idx].child_indices.append(dummy_idx)

func _init_chain_sync_bones(skel: Skeleton3D, chain: Dictionary) -> void:
	var spec: Dictionary = chain.spec
	var bones: Array = chain.bones
	var out: Array[Dictionary] = []
	var name_to_mod := {}
	for i in bones.size():
		var si: int = int(bones[i].bone_idx)
		if si >= 0:
			name_to_mod[skel.get_bone_name(si)] = i

	for raw_sb in spec.get("sync_bones", []):
		if not (raw_sb is Dictionary):
			continue
		var src_name := str(raw_sb.get("bone", ""))
		var src_idx := skel.find_bone(src_name) if src_name != "" else -1
		if src_idx < 0:
			continue
		var init_pos := skel.get_bone_global_rest(src_idx).origin
		var targets: Array[int] = []
		var seen_t := {}
		for tr in raw_sb.get("target_roots", []):
			if not (tr is Dictionary):
				continue
			var tname := str(tr.get("bone", ""))
			if not name_to_mod.has(tname):
				continue
			var root_mod: int = int(name_to_mod[tname])
			if not seen_t.has(root_mod):
				seen_t[root_mod] = true
				targets.append(root_mod)
			if bool(tr.get("include_child_bones", true)):
				var queue: Array[int] = []
				for ci in bones[root_mod].child_indices:
					queue.append(int(ci))
				while not queue.is_empty():
					var cur_m: int = queue.pop_front()
					if cur_m < 0 or cur_m >= bones.size():
						continue
					if not bool(bones[cur_m].is_inter_bone_dummy) and not seen_t.has(cur_m):
						seen_t[cur_m] = true
						targets.append(cur_m)
					for ci in bones[cur_m].child_indices:
						queue.append(int(ci))
		if targets.is_empty():
			continue
		var gs_val = raw_sb.get("global_scale", Vector3.ONE)
		var gs: Vector3 = gs_val if gs_val is Vector3 else Vector3.ONE
		out.append({
			"bone": src_name,
			"src_skel_idx": src_idx,
			"initial_pose_location": init_pos,
			"targets": targets,
			"global_scale": gs,
			"apply_direction_x": str(raw_sb.get("apply_direction_x", "Both")),
			"apply_direction_y": str(raw_sb.get("apply_direction_y", "Both")),
			"apply_direction_z": str(raw_sb.get("apply_direction_z", "Both")),
			"enable_distance_attenuation": bool(raw_sb.get("enable_distance_attenuation", false)),
			"attenuation_inner_radius": float(raw_sb.get("attenuation_inner_radius", 0.0)),
			"attenuation_outer_radius": float(raw_sb.get("attenuation_outer_radius", 0.0)),
			"max_attenuation_rate": float(raw_sb.get("max_attenuation_rate", 1.0)),
		})
	chain["sync_bones"] = out

func _init_chain_bone_constraints(skel: Skeleton3D, chain: Dictionary) -> void:
	var spec: Dictionary = chain.spec
	var bones: Array = chain.bones
	var name_to_mod := {}
	for i in bones.size():
		var si: int = int(bones[i].bone_idx)
		if si >= 0:
			name_to_mod[skel.get_bone_name(si)] = i

	var raw_pairs: Array[Dictionary] = []
	for bc in spec.get("bone_constraints", []):
		if bc is Dictionary:
			raw_pairs.append(bc)
	if bool(spec.get("auto_sibling_net", false)):
		for sp in build_sibling_net_pairs(skel, spec):
			raw_pairs.append(sp)

	var global_comp := str(spec.get("bone_constraint_compliance", "Leather"))
	var auto_dummy := bool(spec.get("auto_add_child_dummy_bone_constraint", true))
	var resolved: Array[Dictionary] = []
	var dummy_pairs: Array[Dictionary] = []
	var seen := {}

	for bc in raw_pairs:
		var b1 := str(bc.get("bone1", ""))
		var b2 := str(bc.get("bone2", ""))
		if not name_to_mod.has(b1) or not name_to_mod.has(b2):
			continue
		var i1: int = int(name_to_mod[b1])
		var i2: int = int(name_to_mod[b2])
		if i1 == i2:
			continue
		var pkey := "%d:%d" % [mini(i1, i2), maxi(i1, i2)]
		if seen.has(pkey):
			continue
		seen[pkey] = true
		var rest_len := Vector3(bones[i1].pose_location).distance_to(Vector3(bones[i2].pose_location))
		if rest_len <= EPS:
			continue
		var comp_type := str(bc.get("compliance_type", global_comp)) if bool(bc.get("override_compliance", false)) else global_comp
		var comp_val := float(KawaiiCodec.COMPLIANCE_VALUES.get(comp_type, 1.0e-4))
		var ex_subdiv := bool(bc.get("exclude_from_subdivision", false))
		resolved.append({
			"idx1": i1,
			"idx2": i2,
			"length": rest_len,
			"compliance": comp_val,
			"compliance_type": comp_type,
			"exclude_from_subdivision": ex_subdiv,
			"is_dummy": false,
			"lambda": 0.0,
		})
		if auto_dummy:
			var d1 := -1
			var d2 := -1
			for ci in bones[i1].child_indices:
				var c_idx := int(ci)
				if bool(bones[c_idx].is_dummy) and not bool(bones[c_idx].is_inter_bone_dummy):
					d1 = c_idx
					break
			for ci in bones[i2].child_indices:
				var c_idx := int(ci)
				if bool(bones[c_idx].is_dummy) and not bool(bones[c_idx].is_inter_bone_dummy):
					d2 = c_idx
					break
			if d1 >= 0 and d2 >= 0 and d1 != d2:
				var dkey := "%d:%d" % [mini(d1, d2), maxi(d1, d2)]
				if not seen.has(dkey):
					seen[dkey] = true
					var dlen := Vector3(bones[d1].pose_location).distance_to(Vector3(bones[d2].pose_location))
					if dlen > EPS:
						dummy_pairs.append({
							"idx1": d1,
							"idx2": d2,
							"length": dlen,
							"compliance": float(KawaiiCodec.COMPLIANCE_VALUES.get(global_comp, 1.0e-4)),
							"compliance_type": global_comp,
							"exclude_from_subdivision": ex_subdiv,
							"is_dummy": true,
							"lambda": 0.0,
						})

	for dp in dummy_pairs:
		resolved.append(dp)
	chain["constraints"] = resolved

func _capture_chain_pose(skel: Skeleton3D, chain: Dictionary, reset_sim: bool) -> void:
	var bones: Array = chain.bones
	for i in bones.size():
		var b: Dictionary = bones[i]
		var skel_idx: int = int(b.bone_idx)
		if skel_idx >= 0:
			var xf := skel.get_bone_global_pose(skel_idx)
			b.pose_location = xf.origin
			b.pose_rotation = xf.basis.orthonormalized().get_rotation_quaternion()
			b.pose_scale = xf.basis.get_scale()
			var p_idx: int = int(b.parent_idx)
			if p_idx >= 0:
				var p_pos: Vector3 = bones[p_idx].pose_location
				b.length_from_parent = xf.origin.distance_to(p_pos)
		else:
			var pb: Dictionary = bones[b.parent_idx]
			if b.is_inter_bone_dummy:
				var start: Vector3 = bones[b.from_bone].pose_location
				var end := skel.get_bone_global_pose(b.to_skeleton).origin
				b.pose_location = start.lerp(end, b.fraction)
				b.length_from_parent = Vector3(b.pose_location).distance_to(pb.pose_location)
			else:
				b.pose_location = Vector3(pb.pose_location) + Quaternion(pb.pose_rotation) * Vector3(b.dummy_offset_local)
			b.pose_rotation = pb.pose_rotation
			b.pose_scale = Vector3.ONE
		if reset_sim:
			b.location = b.pose_location
			b.prev_location = b.pose_location

static func _check_sync_dir(val: float, dir_mode: String) -> bool:
	if dir_mode == "Both":
		return true
	if dir_mode == "Positive":
		return val > 0.0
	if dir_mode == "Negative":
		return val < 0.0
	return false

func _apply_sync_bones(skel: Skeleton3D, chain: Dictionary) -> void:
	var sync_list: Array = chain.get("sync_bones", [])
	if sync_list.is_empty():
		return
	var bones: Array = chain.bones
	for sb in sync_list:
		var src_idx: int = int(sb.src_skel_idx)
		if src_idx < 0:
			continue
		var cur_pos: Vector3 = skel.get_bone_global_pose(src_idx).origin
		var delta_gd: Vector3 = cur_pos - Vector3(sb.initial_pose_location)
		# Map Godot Y-up delta -> UE Z-up axes (x_ue=x, y_ue=-z, z_ue=y) for exact axis filter & globalScale parity
		var gs: Vector3 = sb.global_scale
		var dx_ue := delta_gd.x * gs.x
		var dy_ue := -delta_gd.z * gs.y
		var dz_ue := delta_gd.y * gs.z
		if not _check_sync_dir(dx_ue, str(sb.apply_direction_x)):
			dx_ue = 0.0
		if not _check_sync_dir(dy_ue, str(sb.apply_direction_y)):
			dy_ue = 0.0
		if not _check_sync_dir(dz_ue, str(sb.apply_direction_z)):
			dz_ue = 0.0
		var filtered_gd := Vector3(dx_ue, dz_ue, -dy_ue)
		if filtered_gd.length_squared() <= EPS * EPS:
			continue
		var enable_atten := bool(sb.enable_distance_attenuation)
		var inner_r := float(sb.attenuation_inner_radius)
		var outer_r := maxf(float(sb.attenuation_outer_radius), inner_r)
		var max_rate := float(sb.max_attenuation_rate)

		for raw_mi in sb.targets:
			var mi: int = int(raw_mi)
			if mi < 0 or mi >= bones.size():
				continue
			var b: Dictionary = bones[mi]
			var alpha_mul := 1.0
			alpha_mul *= _sample_length_curve(chain.spec.get("sync_scale_by_length", []), float(b.get("length_rate", 0.0)))
			if enable_atten:
				var dist := cur_pos.distance_to(Vector3(b.location))
				var atten := 0.0
				if dist <= inner_r:
					atten = 0.0
				elif dist >= outer_r:
					atten = max_rate
				else:
					var denom := outer_r - inner_r
					var t := (dist - inner_r) / denom if denom > EPS else 1.0
					atten = t * max_rate
				alpha_mul *= maxf(0.0, 1.0 - atten)
			if alpha_mul <= EPS:
				continue
			var shift := filtered_gd * alpha_mul
			var new_pose: Vector3 = Vector3(b.pose_location) + shift
			var p_idx: int = int(b.parent_idx)
			if p_idx >= 0 and p_idx < bones.size() and float(b.length_from_parent) > EPS:
				var p_pose: Vector3 = bones[p_idx].pose_location
				var dir := new_pose - p_pose
				if dir.length_squared() > EPS * EPS:
					b.pose_location = p_pose + dir.normalized() * float(b.length_from_parent)
				else:
					b.pose_location = new_pose
			else:
				b.pose_location = new_pose

func _process_modification_with_delta(delta: float) -> void:
	step_simulation(delta)

func step_simulation(delta: float) -> void:
	if not simulation_enabled or modifier_specs.is_empty():
		return
	var skel := get_skeleton()
	if not is_instance_valid(skel):
		return
	if _initialized_skeleton_id != skel.get_instance_id() or _chains.is_empty():
		rebuild_chains()
	if _chains.is_empty():
		return

	var clamped_dt := clampf(delta, 0.0, 0.1)
	if clamped_dt <= 1.0e-6:
		return

	var cur_skel_xf := skel.global_transform
	var move_vec_skel := Vector3.ZERO
	var move_rot_skel := Quaternion.IDENTITY
	var world_delta_pos := Vector3.ZERO
	var rotation_delta_deg := 0.0
	if _has_prev_skel_xf:
		world_delta_pos = cur_skel_xf.origin - _prev_skel_xf.origin
		# UE: ComponentTransform.InverseTransformPosition -> includes component scale.
		var inv_cur_basis := cur_skel_xf.basis.inverse()
		move_vec_skel = -(inv_cur_basis * world_delta_pos)
		var q_prev := _prev_skel_xf.basis.orthonormalized().get_rotation_quaternion()
		var q_cur := cur_skel_xf.basis.orthonormalized().get_rotation_quaternion()
		var q_delta := (q_cur.inverse() * q_prev).normalized()
		move_rot_skel = q_delta
		rotation_delta_deg = rad_to_deg(2.0 * acos(clampf(absf(q_delta.w), 0.0, 1.0)))
	_prev_skel_xf = cur_skel_xf
	_has_prev_skel_xf = true

	# UE converts gravity / external force / wind with ComponentTransform.InverseTransformVector, which
	# includes component scale (a x2 scaled mesh feels half the gravity in component space).
	var inv_skel_rot := cur_skel_xf.basis.inverse()

	for chain in _chains:
		var spec: Dictionary = chain.spec
		if not bool(spec.get("enabled", true)) or not _chain_in_scope(spec):
			continue
		var alpha := clampf(float(spec.get("alpha", 1.0)), 0.0, 1.0)
		if alpha <= EPS:
			continue
		var time_scale := maxf(0.0, float(spec.get("time_scale", 1.0)))
		var step_dt := clamped_dt * time_scale
		if step_dt <= 1.0e-6:
			continue

		var teleported := _is_teleported(world_delta_pos.length(), rotation_delta_deg, spec)
		var need_reset: bool = (not bool(chain.initialized)) or (teleported and bool(spec.get("reset_after_teleport", true)))
		if need_reset:
			chain.prev_planes.clear()
			chain["prev_dt"] = step_dt
		_capture_chain_pose(skel, chain, need_reset)
		_apply_sync_bones(skel, chain)
		chain.initialized = true

		if not bool(chain.warmed_up):
			chain.warmed_up = true
			var initial_extra_steps := _initial_extra_steps(spec)
			var initial_step_dt := 1.0 / float(maxi(1, int(spec.get("target_framerate", 60))))
			for _initial_step in initial_extra_steps:
				_simulate_chain_once(skel, chain, initial_step_dt, Vector3.ZERO, Quaternion.IDENTITY, inv_skel_rot, false)
			var warm_frames := clampi(int(spec.get("warm_up_frames", 0)), 0, 600)
			for _wf in warm_frames:
				_simulate_chain_once(skel, chain, initial_step_dt, Vector3.ZERO, Quaternion.IDENTITY, inv_skel_rot, false)

		_simulate_chain_once(skel, chain, step_dt, move_vec_skel, move_rot_skel, inv_skel_rot, teleported)
		_apply_chain_result(skel, chain, alpha)

	_step_count += 1

func _adjust_by_bone_constraints(chain: Dictionary, step_dt: float) -> void:
	var constraints: Array = chain.get("constraints", [])
	if constraints.is_empty():
		return
	var bones: Array = chain.bones
	var dt_safe := maxf(step_dt, EPS)
	var inv_dt_sq := 1.0 / (dt_safe * dt_safe)
	for bc in constraints:
		var i1: int = int(bc.idx1)
		var i2: int = int(bc.idx2)
		var rest_len: float = float(bc.length)
		if rest_len <= EPS or i1 < 0 or i1 >= bones.size() or i2 < 0 or i2 >= bones.size():
			continue
		var b1: Dictionary = bones[i1]
		var b2: Dictionary = bones[i2]
		var w1 := 0.0 if int(b1.parent_idx) < 0 else 1.0
		var w2 := 0.0 if int(b2.parent_idx) < 0 else 1.0
		var w_sum := w1 + w2
		if w_sum <= EPS:
			continue
		var diff: Vector3 = Vector3(b2.location) - Vector3(b1.location)
		var dist := diff.length()
		if dist <= EPS:
			continue
		var c_val := dist - rest_len
		var alpha_tilde := float(bc.compliance) * inv_dt_sq
		var prev_lambda := float(bc.lambda)
		var d_lambda := (c_val - alpha_tilde * prev_lambda) / (w_sum + alpha_tilde)
		var corr := (diff / dist) * d_lambda
		if w1 > 0.0:
			b1.location = Vector3(b1.location) + corr * w1
		if w2 > 0.0:
			b2.location = Vector3(b2.location) - corr * w2
		bc.lambda = prev_lambda + d_lambda

func _apply_bridge_dummy_collisions(chain: Dictionary, bone_radius: float, radius_curve: Array, limits: Array[Dictionary], prev_planes: Dictionary) -> void:
	var spec: Dictionary = chain.spec
	var subdiv := clampi(int(spec.get("bone_constraint_subdivision_count", 0)), 0, 10)
	var fb_scale := clampf(float(spec.get("bone_constraint_subdivision_feedback_scale", 1.0)), 0.0, 2.0)
	if subdiv <= 0 or fb_scale <= EPS or limits.is_empty():
		return
	var constraints: Array = chain.get("constraints", [])
	if constraints.is_empty():
		return
	var bones: Array = chain.bones
	var push_acc: Array[Vector3] = []
	var weight_acc: Array[float] = []
	push_acc.resize(bones.size())
	weight_acc.resize(bones.size())
	for i in bones.size():
		push_acc[i] = Vector3.ZERO
		weight_acc[i] = 0.0

	for bc in constraints:
		if bool(bc.get("exclude_from_subdivision", false)):
			continue
		var i1: int = int(bc.idx1)
		var i2: int = int(bc.idx2)
		if i1 < 0 or i1 >= bones.size() or i2 < 0 or i2 >= bones.size():
			continue
		var p1: Vector3 = bones[i1].location
		var p2: Vector3 = bones[i2].location
		for s in range(1, subdiv + 1):
			var alpha_t := float(s) / float(subdiv + 1)
			var proxy_pos := p1.lerp(p2, alpha_t)
			var proxy_rate := lerpf(float(bones[i1].get("length_rate", 0.0)), float(bones[i2].get("length_rate", 0.0)), alpha_t)
			var proxy_radius := bone_radius * _sample_length_curve(radius_curve, proxy_rate)
			var pushed := _adjust_by_limits(proxy_pos, proxy_pos, proxy_radius, limits, prev_planes)
			var delta := pushed - proxy_pos
			if delta.length_squared() > EPS * EPS:
				var w1 := 1.0 - alpha_t
				var w2 := alpha_t
				push_acc[i1] += delta * w1
				weight_acc[i1] += w1
				push_acc[i2] += delta * w2
				weight_acc[i2] += w2

	for i in bones.size():
		if int(bones[i].parent_idx) < 0:
			continue
		var w: float = weight_acc[i]
		if w > EPS:
			bones[i].location = Vector3(bones[i].location) + (push_acc[i] / maxf(1.0, w)) * fb_scale

func _simulate_chain_once(
	skel: Skeleton3D,
	chain: Dictionary,
	step_dt: float,
	move_vec_skel: Vector3,
	move_rot_skel: Quaternion,
	inv_skel_rot: Basis,  # inverse component basis incl. scale (UE InverseTransformVector)
	teleported: bool
) -> void:
	var spec: Dictionary = chain.spec
	var bones: Array = chain.bones
	var target_fps := float(maxi(1, int(spec.get("target_framerate", 60))))
	var exponent := step_dt * target_fps
	var prev_dt := maxf(chain.get("prev_dt", step_dt), 1.0e-6)
	chain["prev_dt"] = step_dt

	var damping := clampf(float(spec.get("damping", 0.1)) * global_damping_scale, 0.0, 1.0)
	var damping_curve: Array = spec.get("damping_by_length", []) if spec.get("damping_by_length") is Array else []
	var stiffness := clampf(float(spec.get("stiffness", 0.05)) * global_stiffness_scale, 0.0, 1.0)
	var world_damp_loc := clampf(float(spec.get("world_damping_location", 0.8)), 0.0, 1.0)
	var world_damp_rot := clampf(float(spec.get("world_damping_rotation", 0.8)), 0.0, 1.0)
	var bone_radius := maxf(0.0, float(spec.get("radius", 0.03)))
	var radius_curve: Array = spec.get("radius_by_length", []) if spec.get("radius_by_length") is Array else []
	var limit_angle_deg := clampf(float(spec.get("limit_angle", 0.0)) * global_limit_angle_scale, 0.0, 180.0)

	var gravity_world: Vector3 = global_gravity_override if global_gravity_override_enabled else Vector3(spec.get("gravity", Vector3(0.0, -9.8, 0.0)))
	var gravity_sim := inv_skel_rot * gravity_world
	var ext_force_sim := inv_skel_rot * Vector3(spec.get("simple_external_force", Vector3.ZERO))
	var wind_scale := float(spec.get("wind_scale", 1.0))
	var wind_sim := inv_skel_rot * (global_wind_velocity * wind_scale)

	var limits := _resolve_limits_in_skeleton_space(skel, spec)
	var prev_planes: Dictionary = chain.prev_planes

	# Pass 1: Verlet + External Forces + World Inertia + Stiffness Pull for all bones in chain
	for i in bones.size():
		var b: Dictionary = bones[i]
		var p_idx: int = int(b.parent_idx)
		if p_idx < 0:
			b.prev_location = b.location
			b.location = b.pose_location
			continue

		var parent_b: Dictionary = bones[p_idx]
		var loc: Vector3 = b.location
		var prev_loc: Vector3 = b.prev_location

		var velocity := (loc - prev_loc) / prev_dt
		prev_loc = loc
		var length_damping := _sample_damping_by_length(damping_curve, float(b.get("length_rate", 0.0)))
		velocity *= (1.0 - damping * length_damping)
		velocity += wind_sim
		velocity += gravity_sim * step_dt
		loc += velocity * step_dt

		if ext_force_sim.length_squared() > EPS * EPS:
			loc += ext_force_sim * step_dt

		if not teleported:
			loc += _scale_component_move(move_vec_skel, spec) * (1.0 - world_damp_loc)
			loc += (move_rot_skel * prev_loc - prev_loc) * (1.0 - world_damp_rot)

		var base_loc: Vector3 = Vector3(parent_b.location) + (Vector3(b.pose_location) - Vector3(parent_b.pose_location))
		var stiff_alpha := 1.0 - pow(1.0 - stiffness, exponent)
		loc += (base_loc - loc) * stiff_alpha

		b.prev_location = prev_loc
		b.location = loc

	# Pass 2a: XPBD Bone Constraints (Before Collision)
	var constraints: Array = chain.get("constraints", [])
	for bc in constraints:
		bc.lambda = 0.0
	var iters_before := clampi(int(spec.get("bone_constraint_iterations_before_collision", 1)), 0, 16)
	if not constraints.is_empty():
		for _it in iters_before:
			_adjust_by_bone_constraints(chain, step_dt)

	# Pass 2b: Collision Limits (Sphere, Capsule, TaperedCapsule, Box, Planar) + Bridge Collision Proxy Dummies
	for i in bones.size():
		var b: Dictionary = bones[i]
		if int(b.parent_idx) < 0:
			continue
		var per_bone_radius := bone_radius * _sample_length_curve(radius_curve, float(b.get("length_rate", 0.0)))
		b.location = _adjust_by_limits(Vector3(b.location), Vector3(b.prev_location), per_bone_radius, limits, prev_planes)
	_apply_bridge_dummy_collisions(chain, bone_radius, radius_curve, limits, prev_planes)

	# Pass 2c: XPBD Bone Constraints (After Collision)
	var iters_after := clampi(int(spec.get("bone_constraint_iterations_after_collision", 1)), 0, 16)
	if not constraints.is_empty():
		for _it in iters_after:
			_adjust_by_bone_constraints(chain, step_dt)

	# Pass 3: Angle Limit + Exact Bone Length Preservation + Finite Guard
	for i in bones.size():
		var b: Dictionary = bones[i]
		var p_idx: int = int(b.parent_idx)
		if p_idx < 0:
			continue
		var parent_b: Dictionary = bones[p_idx]
		var loc: Vector3 = b.location

		if limit_angle_deg > EPS:
			loc = _adjust_by_angle_limit(loc, b, parent_b, limit_angle_deg)

		var target_len: float = float(b.length_from_parent)
		if target_len <= EPS:
			# Coincident helper joints (e.g. Kano skirt) must stay pinned even inside a collider.
			loc = parent_b.location
		else:
			var parent_loc: Vector3 = parent_b.location
			var diff := loc - parent_loc
			var cur_len := diff.length()
			if cur_len > EPS:
				loc = parent_loc + (diff / cur_len) * target_len
			else:
				var fallback := (Vector3(b.pose_location) - Vector3(parent_b.pose_location)).normalized()
				if fallback.length_squared() <= EPS:
					fallback = Vector3(0.0, -1.0, 0.0)
				loc = parent_loc + fallback * target_len

		if not loc.is_finite():
			loc = b.pose_location
			b.prev_location = b.pose_location
		b.location = loc

	prev_planes.clear()
	for idx in limits.size():
		if str(limits[idx].type) == "Planar":
			prev_planes[idx] = {
				"origin": limits[idx].origin,
				"normal": limits[idx].normal,
			}

func _resolve_limits_in_skeleton_space(skel: Skeleton3D, spec: Dictionary) -> Array[Dictionary]:
	var resolved: Array[Dictionary] = []
	for lim in spec.get("limits", []):
		if not (lim is Dictionary) or not bool(lim.get("enabled", true)):
			continue
		var driving := str(lim.get("driving_bone", ""))
		var base_xf := Transform3D.IDENTITY
		if driving != "":
			var bidx := skel.find_bone(driving)
			if bidx < 0:
				continue
			base_xf = skel.get_bone_global_pose(bidx)
		var off_loc: Vector3 = lim.get("offset_location", Vector3.ZERO)
		var off_rot: Quaternion = lim.get("offset_rotation", Quaternion.IDENTITY)
		var xf := base_xf * Transform3D(Basis(off_rot), off_loc)
		var basis_ortho := xf.basis.orthonormalized()
		var axis_up := basis_ortho.y.normalized() # UE +Z mapped to Godot +Y
		var shape := {
			"type": str(lim.get("type", "Sphere")),
			"driving_bone": driving,
			"origin": xf.origin,
			"basis": basis_ortho,
			"xf": Transform3D(basis_ortho, xf.origin),
			"radius": float(lim.get("radius", 0.05)),
			"radius0": maxf(0.0, float(lim.get("radius0", 0.05))),
			"radius1": maxf(0.0, float(lim.get("radius1", 0.05))),
			"length": maxf(0.0, float(lim.get("length", 0.10))),
			"extent": Vector3(lim.get("extent", Vector3(0.05, 0.05, 0.05))),
			"limit_type": str(lim.get("limit_type", "Outer")),
			"axis": axis_up,
			"normal": axis_up,
		}
		# Resolve the effective collider once per pose for both contacts and debug drawing.
		if shape.type == "TaperedCapsule" or shape.type == "Capsule":
			var half_axis := axis_up * (float(shape.length) * 0.5)
			if shape.type == "Capsule":
				if shape.length <= 0.0 or shape.radius <= 0.0:
					continue
				shape.radius0 = shape.radius
				shape.radius1 = shape.radius
			elif shape.radius0 <= 0.0 and shape.radius1 <= 0.0:
				continue
			elif shape.length <= absf(shape.radius0 - shape.radius1) + 0.000001:
				# UE KINDA_SMALL_NUMBER in centimetres, converted to metres.
				shape.type = "Sphere"
				shape.limit_type = "Outer"
				shape.radius = maxf(shape.radius0, shape.radius1)
				shape.origin = xf.origin + (half_axis if shape.radius0 >= shape.radius1 else -half_axis)
				shape.xf = Transform3D(basis_ortho, shape.origin)
				shape.fallback_dir = basis_ortho.x
			if shape.type != "Sphere":
				shape.start = xf.origin + half_axis
				shape.segment = -2.0 * half_axis
				shape.inv_length_sq = 1.0 / (shape.length * shape.length)
		resolved.append(shape)
	return resolved

func _adjust_by_limits(loc: Vector3, prev_loc: Vector3, bone_radius: float, limits: Array[Dictionary], prev_planes: Dictionary) -> Vector3:
	var p := loc
	for idx in limits.size():
		var lim: Dictionary = limits[idx]
		var ltype: String = lim.type
		if ltype == "Sphere":
			var r: float = lim.radius
			if r <= 0.0:
				continue
			var center: Vector3 = lim.origin
			var delta := p - center
			var dist_sq := delta.length_squared()
			if str(lim.limit_type) == "Inner":
				var limit_inner := maxf(r - bone_radius, 0.0)
				if dist_sq > limit_inner * limit_inner:
					var dist := sqrt(dist_sq)
					p = center + (delta / dist) * limit_inner if dist > EPS else center
			else:
				var limit_outer := r + bone_radius
				if dist_sq < limit_outer * limit_outer:
					var dist := sqrt(dist_sq)
					if dist > EPS:
						p = center + (delta / dist) * limit_outer
					else:
						p = center + Vector3(lim.get("fallback_dir", Vector3.UP)) * limit_outer
		elif ltype == "Capsule" or ltype == "TaperedCapsule":
			var start: Vector3 = lim.start
			var segment: Vector3 = lim.segment
			var t := clampf((p - start).dot(segment) * float(lim.inv_length_sq), 0.0, 1.0)
			var closest := start + segment * t
			var limit_dist := bone_radius + lerpf(lim.radius0, lim.radius1, t)
			var push := p - closest
			var d_sq := push.length_squared()
			if d_sq < limit_dist * limit_dist:
				var push_dir := push.normalized() if d_sq > EPS * EPS else Basis(lim.basis).x
				p = closest + push_dir * limit_dist
		elif ltype == "Box":
			var ext: Vector3 = lim.extent
			if ext.x <= 0.0 and ext.y <= 0.0 and ext.z <= 0.0:
				continue
			var box_xf: Transform3D = lim.xf
			var local_p := box_xf.affine_inverse() * p
			var closest := Vector3(
				clampf(local_p.x, -ext.x, ext.x),
				clampf(local_p.y, -ext.y, ext.y),
				clampf(local_p.z, -ext.z, ext.z)
			)
			var push_vec := local_p - closest
			var dist := push_vec.length()
			var inside := (absf(local_p.x) <= ext.x and absf(local_p.y) <= ext.y and absf(local_p.z) <= ext.z) or dist <= EPS
			if inside:
				var pen := ext - local_p.abs()
				var new_local := local_p
				if pen.x <= pen.y and pen.x <= pen.z:
					new_local.x = (1.0 if local_p.x >= 0.0 else -1.0) * (ext.x + bone_radius)
				elif pen.y <= pen.z:
					new_local.y = (1.0 if local_p.y >= 0.0 else -1.0) * (ext.y + bone_radius)
				else:
					new_local.z = (1.0 if local_p.z >= 0.0 else -1.0) * (ext.z + bone_radius)
				p = box_xf * new_local
			elif dist < bone_radius:
				var new_local := closest + (push_vec / dist) * bone_radius
				p = box_xf * new_local
		elif ltype == "Planar":
			var origin: Vector3 = lim.origin
			var normal: Vector3 = lim.normal
			var signed_dist := (p - origin).dot(normal)
			var prev_signed := (prev_loc - origin).dot(normal)
			var overtaken := false
			if prev_planes.has(idx):
				var pp: Dictionary = prev_planes[idx]
				overtaken = (prev_loc - Vector3(pp.origin)).dot(Vector3(pp.normal)) > 0.0 and signed_dist < 0.0
			var crossed := (prev_signed >= 0.0 and signed_dist < 0.0)
			if signed_dist < bone_radius or crossed or overtaken:
				var proj := p - normal * signed_dist
				p = proj + normal * bone_radius
	return p

func _adjust_by_angle_limit(loc: Vector3, bone: Dictionary, parent_bone: Dictionary, limit_angle_deg: float) -> Vector3:
	var parent_loc: Vector3 = parent_bone.location
	var offset := loc - parent_loc
	var cur_len := offset.length()
	if cur_len <= EPS:
		return loc
	var bone_dir := offset / cur_len
	var pose_off := Vector3(bone.pose_location) - Vector3(parent_bone.pose_location)
	if pose_off.length_squared() <= EPS * EPS:
		return loc
	var pose_dir := pose_off.normalized()
	var axis := pose_dir.cross(bone_dir)
	var angle_rad := atan2(axis.length(), pose_dir.dot(bone_dir))
	var limit_rad := deg_to_rad(limit_angle_deg)
	var over_rad := angle_rad - limit_rad
	if over_rad <= 0.0:
		return loc
	var rot_axis := axis.normalized()
	if axis.length_squared() <= EPS * EPS:
		rot_axis = pose_dir.cross(Vector3.UP if absf(pose_dir.y) < 0.9 else Vector3.RIGHT).normalized()
	var clamped_dir := bone_dir.rotated(rot_axis, -over_rad)
	return parent_loc + clamped_dir * cur_len

func _apply_chain_result(skel: Skeleton3D, chain: Dictionary, alpha: float) -> void:
	var bones: Array = chain.bones
	var out_transforms: Array[Transform3D] = []
	out_transforms.resize(bones.size())
	for i in bones.size():
		var b: Dictionary = bones[i]
		var basis := Basis(Quaternion(b.pose_rotation)).scaled(Vector3(b.pose_scale))
		out_transforms[i] = Transform3D(basis, Vector3(b.pose_location))

	for i in bones.size():
		var b: Dictionary = bones[i]
		var p_idx: int = int(b.parent_idx)
		if p_idx < 0:
			continue
		var parent_b: Dictionary = bones[p_idx]
		if parent_b.child_indices.size() <= 1 and int(parent_b.bone_idx) >= 0:
			var pose_vec := Vector3(b.pose_location) - Vector3(parent_b.pose_location)
			var sim_vec := Vector3(b.location) - Vector3(parent_b.location)
			if pose_vec.length_squared() > EPS * EPS and sim_vec.length_squared() > EPS * EPS:
				var p_n := pose_vec.normalized()
				var s_n := sim_vec.normalized()
				if not p_n.is_equal_approx(s_n):
					var delta_q := Quaternion(p_n, s_n)
					var sim_q := (delta_q * Quaternion(parent_b.pose_rotation)).normalized()
					var blended_q := Quaternion(parent_b.pose_rotation).slerp(sim_q, alpha)
					out_transforms[p_idx].basis = Basis(blended_q).scaled(Vector3(parent_b.pose_scale))
		if int(b.bone_idx) >= 0 and not bool(b.is_dummy):
			out_transforms[i].origin = Vector3(b.pose_location).lerp(Vector3(b.location), alpha)

	for i in bones.size():
		var skel_idx: int = int(bones[i].bone_idx)
		if skel_idx >= 0 and not bool(bones[i].is_dummy):
			skel.set_bone_global_pose(skel_idx, out_transforms[i])
