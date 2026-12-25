@tool
class_name KawaiiPhysicsModifier
extends SkeletonModifier3D

# Godot 4 SkeletonModifier3D port of OVERDARE UE 5.6 AnimNode_KawaiiPhysics.
# Implements:
# - Multi-chain ordered evaluation (UE MotionStudio `graph.modifiers.json` v6 parity)
# - Bone chain DFS discovery (`rootBone`, `additionalRootBones`, `excludeBones`), per-root length rate, dummy tip bone, subdivision
# - Fixed-timestep substepping with pose interpolation, fractional component move consumption & output offset interpolation
# - Procedural bone displacement (`syncBones[]` with per-axis direction filter, globalScale, per-target-root length curve & distance attenuation)
# - Verlet integration + damping (with length curve) + stiffness pose pull (plus native `stiffnessPeriod`/`stiffnessPeak` sine cycle) + world-space inertia + teleport reset
# - Gravity, simple external force, and directional wind
# - Collision limits: Sphere (Outer/Inner), Capsule, TaperedCapsule, Box (OBB + inside push-out), Planar (incl. drivingBone="None" component space)
# - XPBD BoneConstraints (UE 5.6 compliance values, dual lambda reset) + Auto Sibling Net + inter-bone/tip dummy constraints + persistent bridge collision proxy dummies
# - `bBoneSubdivisionCollisionOnly` default with real-parent integration/restoration & residual push feedback
# - Cone angle limit (`limitAngle`) + exact parent->child bone length preservation
# - Minimal-arc quaternion pose writeback blended by `alpha`

const KawaiiCodec := preload("kawaii_modifiers_codec.gd")
const Profile := preload("kawaii_profile.gd")
const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const TELEPORT_DIST_M := 3.0        # UE 300 cm
const TELEPORT_ROT_DEG := 10.0      # UE 10 deg
const EPS := 1.0e-5
const KINDA_SMALL := 1.0e-4         # UE KINDA_SMALL_NUMBER
const ZERO_EPS := 1.0e-6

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

func _reset_chain_state(skel: Skeleton3D, chain: Dictionary) -> void:
	var fixed_dt := 1.0 / float(maxi(1, int(chain.spec.get("target_framerate", 60))))
	chain["initialized"] = false
	chain["warmed_up"] = false
	chain["substep_accum"] = 0.0
	chain["substep_pose_init"] = false
	chain["elapsed"] = 0.0
	chain["has_prev_skel_xf"] = false
	chain["prev_skel_xf"] = Transform3D.IDENTITY
	chain["prev_dt"] = fixed_dt
	chain.prev_planes.clear()
	if is_instance_valid(skel):
		_capture_chain_pose(skel, chain, true)

func reset_dynamics() -> void:
	var skel := get_skeleton()
	_has_prev_skel_xf = false
	_step_count = 0
	for chain in _chains:
		_reset_chain_state(skel, chain)

## NM port spec 2026-12-17 section 2: chains with a `states` scope run only in those states.
## "" (no state machine) runs every chain. A chain that becomes active again restarts from the pose.
var modifier_state := ""

func set_modifier_state(state_name: String) -> void:
	var skel := get_skeleton()
	for chain in _chains:
		var scope: Array = chain.spec.get("states", []) if chain.spec.get("states") is Array else []
		var was := state_name != modifier_state and modifier_state != "" and not KawaiiCodec.runs_in(scope, modifier_state)
		if was and KawaiiCodec.runs_in(scope, state_name):
			_reset_chain_state(skel, chain)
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

static func _is_identity_rest_skeleton(skel: Skeleton3D) -> bool:
	var count := skel.get_bone_count()
	if count <= 0:
		return true
	for i in count:
		if not skel.get_bone_global_rest(i).basis.orthonormalized().is_equal_approx(Basis.IDENTITY):
			return false
	return true

static func _angle_limit_parent_index(bones: Array, bone: Dictionary, collision_only: bool) -> int:
	var p_idx: int = int(bone.parent_idx)
	if collision_only and p_idx >= 0 and bool(bones[p_idx].is_inter_bone_dummy):
		return int(bones[p_idx].real_parent_idx)
	return p_idx

static func _is_angle_limit_target(bone: Dictionary, collision_only: bool) -> bool:
	return (not bool(bone.skip_simulate)) and (not bool(bone.is_bridge_dummy)) and ((not collision_only) or (not bool(bone.is_inter_bone_dummy)))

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
				var first_target := true
				for tr in sb.get("target_roots", []):
					var rm: int = int(tr.mod_idx)
					if rm >= 0 and rm < bones.size():
						sync_links.append({
							"source_pos": src_pos,
							"target_pos": Vector3(bones[rm].location),
							"enable_attenuation": first_target and bool(sb.enable_distance_attenuation),
							"inner_radius": float(sb.attenuation_inner_radius),
							"outer_radius": float(sb.attenuation_outer_radius),
						})
						first_target = false
					for child_entry in tr.get("children", []):
						var cm: int = int(child_entry.mod_idx)
						if cm >= 0 and cm < bones.size():
							sync_links.append({
								"source_pos": src_pos,
								"target_pos": Vector3(bones[cm].location),
								"enable_attenuation": false,
								"inner_radius": float(sb.attenuation_inner_radius),
								"outer_radius": float(sb.attenuation_outer_radius),
							})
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
	var subdiv: int = clampi(int(spec.get("bone_subdivision_count", 0)), 0, 10)
	var dummy_len: float = maxf(0.0, float(spec.get("dummy_bone_length", 0.05)))
	var is_ue_rig := not _is_identity_rest_skeleton(skel)

	for rname in root_names:
		var ridx := skel.find_bone(rname)
		if ridx < 0 or exclude_set.has(rname) or visited_skel_idx.has(ridx):
			continue
		var sub_bones: Array[Dictionary] = []
		_add_modify_bone_ue(skel, ridx, -1, exclude_set, visited_skel_idx, sub_bones, subdiv, dummy_len)
		if sub_bones.is_empty():
			continue
		var tot: Array = [0.0]
		_calc_bone_length_ue(skel, sub_bones, 0, dummy_len, tot)
		var total_len: float = float(tot[0])
		var boff := bones.size()
		for b in sub_bones:
			if total_len > 0.0 and float(b.length_from_root) > 0.0:
				b.length_rate = float(b.length_from_root) / total_len
			b.index = int(b.index) + boff
			if int(b.parent_idx) >= 0:
				b.parent_idx = int(b.parent_idx) + boff
			var ci_arr: Array[int] = b.child_indices
			for k in ci_arr.size():
				ci_arr[k] = ci_arr[k] + boff
			if int(b.real_parent_idx) >= 0:
				b.real_parent_idx = int(b.real_parent_idx) + boff
			if int(b.real_child_idx) >= 0:
				b.real_child_idx = int(b.real_child_idx) + boff
			bones.append(b)

	var fixed_dt := 1.0 / float(maxi(1, int(spec.get("target_framerate", 60))))
	var chain := {
		"spec": spec,
		"bones": bones,
		"is_ue_rig": is_ue_rig,
		"initialized": false,
		"warmed_up": false,
		"substep_accum": 0.0,
		"substep_pose_init": false,
		"elapsed": 0.0,
		"has_prev_skel_xf": false,
		"prev_skel_xf": Transform3D.IDENTITY,
		"prev_dt": fixed_dt,
		"prev_planes": {},
		"sync_bones": [] as Array[Dictionary],
		"constraints": [] as Array[Dictionary],
	}
	_resolve_skip_simulate_flags(chain)
	_init_chain_sync_bones(skel, chain)
	_init_chain_bone_constraints(skel, chain)
	_resolve_skip_simulate_flags(chain)
	return chain

func _make_modify_bone(bone_idx: int, parent_idx: int, length_from_parent: float, length_from_root: float, is_dummy: bool, dummy_offset_local: Vector3 = Vector3.ZERO, is_inter_bone_dummy: bool = false, is_bridge_dummy: bool = false) -> Dictionary:
	return {
		"index": 0,
		"bone_idx": bone_idx,
		"parent_idx": parent_idx,
		"child_indices": [] as Array[int],
		"is_dummy": is_dummy,
		"is_inter_bone_dummy": is_inter_bone_dummy,
		"is_bridge_dummy": is_bridge_dummy,
		"skip_simulate": false,
		"real_parent_idx": -1,
		"real_child_idx": -1,
		"inter_alpha": 0.0,
		"dummy_offset_local": dummy_offset_local,
		"length_from_parent": length_from_parent,
		"length_from_root": length_from_root,
		"length_rate": 0.0,
		"pose_location": Vector3.ZERO,
		"pose_rotation": Quaternion.IDENTITY,
		"pose_scale": Vector3.ONE,
		"location": Vector3.ZERO,
		"prev_location": Vector3.ZERO,
		"prev_pose_location": Vector3.ZERO,
		"prev_pose_rotation": Quaternion.IDENTITY,
		"cur_pose_location": Vector3.ZERO,
		"cur_pose_rotation": Quaternion.IDENTITY,
		"prev_step_offset": Vector3.ZERO,
		"last_step_offset": Vector3.ZERO,
		"output_location": Vector3.ZERO,
	}

func _insert_inter_bone_dummies(
	sub_bones: Array[Dictionary],
	parent_mod_idx: int,
	child_loc: Vector3,
	child_rot: Quaternion,
	child_scale: Vector3,
	distance: float,
	subdiv: int
) -> Dictionary:
	var eff := parent_mod_idx
	var inserted: Array[int] = []
	if subdiv <= 0 or distance <= ZERO_EPS:
		return {"eff": eff, "inserted": inserted}
	var parent_bone: Dictionary = sub_bones[parent_mod_idx]
	var ploc: Vector3 = parent_bone.location
	var prot: Quaternion = parent_bone.pose_rotation
	var pscale: Vector3 = parent_bone.pose_scale
	var seg_len := distance / float(subdiv + 1)
	for j in subdiv:
		var alpha := float(j + 1) / float(subdiv + 1)
		var db := _make_modify_bone(-1, eff, seg_len, 0.0, true, Vector3.ZERO, true, false)
		db.inter_alpha = alpha
		db.real_parent_idx = parent_mod_idx
		db.location = ploc.lerp(child_loc, alpha)
		db.prev_location = db.location
		db.output_location = db.location
		db.pose_location = db.location
		db.pose_rotation = prot.slerp(child_rot, alpha).normalized()
		db.pose_scale = pscale.lerp(child_scale, alpha)
		var idx := sub_bones.size()
		db.index = idx
		sub_bones.append(db)
		sub_bones[eff].child_indices.append(idx)
		eff = idx
		inserted.append(idx)
	return {"eff": eff, "inserted": inserted}

func _rollback_inter_bone_dummies(sub_bones: Array[Dictionary], parent_mod_idx: int, inserted: Array[int]) -> void:
	for k in range(inserted.size() - 1, -1, -1):
		var dummy_idx: int = inserted[k]
		if dummy_idx == sub_bones.size() - 1:
			sub_bones.remove_at(dummy_idx)
	var parent_children: Array[int] = sub_bones[parent_mod_idx].child_indices
	for dummy_idx in inserted:
		parent_children.erase(dummy_idx)

func _add_modify_bone_ue(
	skel: Skeleton3D,
	skel_idx: int,
	parent_mod_idx: int,
	exclude_set: Dictionary,
	visited: Dictionary,
	sub_bones: Array[Dictionary],
	subdiv: int,
	dummy_len: float
) -> int:
	if skel_idx < 0 or skel_idx >= skel.get_bone_count():
		return -1
	var bname := skel.get_bone_name(skel_idx)
	if exclude_set.has(bname) or visited.has(skel_idx):
		return -1
	visited[skel_idx] = true

	var xf := skel.get_bone_global_pose(skel_idx)
	var mb := _make_modify_bone(skel_idx, parent_mod_idx, 0.0, 0.0, false, Vector3.ZERO, false, false)
	mb.location = xf.origin
	mb.prev_location = xf.origin
	mb.output_location = xf.origin
	mb.pose_location = xf.origin
	mb.pose_rotation = xf.basis.orthonormalized().get_rotation_quaternion()
	mb.pose_scale = xf.basis.get_scale()
	var my_idx := sub_bones.size()
	mb.index = my_idx
	sub_bones.append(mb)

	var added_child := false
	for cidx in skel.get_bone_children(skel_idx):
		if exclude_set.has(skel.get_bone_name(cidx)) or visited.has(cidx):
			continue
		var cxf := skel.get_bone_global_pose(cidx)
		var crot := cxf.basis.orthonormalized().get_rotation_quaternion()
		var cscale := cxf.basis.get_scale()
		var dist := cxf.origin.distance_to(xf.origin)
		var ins := _insert_inter_bone_dummies(sub_bones, my_idx, cxf.origin, crot, cscale, dist, subdiv)
		var eff_parent: int = int(ins.eff)
		var inserted: Array[int] = ins.inserted
		var child_mod_idx := _add_modify_bone_ue(skel, cidx, eff_parent, exclude_set, visited, sub_bones, subdiv, dummy_len)
		if child_mod_idx >= 0:
			sub_bones[eff_parent].child_indices.append(child_mod_idx)
			sub_bones[child_mod_idx].parent_idx = eff_parent
			for di in inserted:
				sub_bones[di].real_child_idx = child_mod_idx
			added_child = true
		elif not inserted.is_empty():
			_rollback_inter_bone_dummies(sub_bones, my_idx, inserted)

	if not added_child and dummy_len > ZERO_EPS:
		var tip_loc: Vector3 = Vector3(mb.location) + Basis(Quaternion(mb.pose_rotation)).x.normalized() * dummy_len
		var ins := _insert_inter_bone_dummies(sub_bones, my_idx, tip_loc, mb.pose_rotation, mb.pose_scale, dummy_len, subdiv)
		var eff_parent: int = int(ins.eff)
		var inserted: Array[int] = ins.inserted
		var db := _make_modify_bone(-1, eff_parent, 0.0, 0.0, true, Vector3(dummy_len, 0.0, 0.0), false, false)
		db.location = tip_loc
		db.prev_location = tip_loc
		db.output_location = tip_loc
		db.pose_location = tip_loc
		db.pose_rotation = mb.pose_rotation
		db.pose_scale = mb.pose_scale
		if not inserted.is_empty():
			db.real_parent_idx = my_idx
			db.length_from_parent = dummy_len / float(inserted.size() + 1)
		var didx := sub_bones.size()
		db.index = didx
		sub_bones.append(db)
		sub_bones[eff_parent].child_indices.append(didx)
		for di in inserted:
			sub_bones[di].real_child_idx = didx

	return my_idx

func _calc_bone_length_ue(skel: Skeleton3D, sub_bones: Array[Dictionary], idx: int, dummy_len: float, tot: Array) -> void:
	var b: Dictionary = sub_bones[idx]
	var p_idx: int = int(b.parent_idx)
	if p_idx < 0:
		b.length_from_root = 0.0
		b.length_from_parent = 0.0
	else:
		var pb: Dictionary = sub_bones[p_idx]
		if not bool(b.is_dummy):
			if bool(pb.is_inter_bone_dummy):
				b.length_from_parent = float(pb.length_from_parent)
			else:
				b.length_from_parent = skel.get_bone_rest(int(b.bone_idx)).origin.length()
		elif not bool(b.is_inter_bone_dummy):
			if not bool(pb.is_inter_bone_dummy):
				b.length_from_parent = dummy_len
		b.length_from_root = float(pb.length_from_root) + float(b.length_from_parent)
		tot[0] = maxf(float(tot[0]), float(b.length_from_root))
	for ci in b.child_indices:
		_calc_bone_length_ue(skel, sub_bones, int(ci), dummy_len, tot)

func _resolve_skip_simulate_flags(chain: Dictionary) -> void:
	for b in chain.bones:
		if bool(b.is_bridge_dummy):
			b.skip_simulate = false
		elif int(b.bone_idx) < 0 and not bool(b.is_dummy):
			b.skip_simulate = true
		elif int(b.parent_idx) < 0:
			b.skip_simulate = true
		else:
			b.skip_simulate = false

func _init_chain_sync_bones(skel: Skeleton3D, chain: Dictionary) -> void:
	var spec: Dictionary = chain.spec
	var bones: Array = chain.bones
	var out: Array[Dictionary] = []
	var name_to_mod := {}
	for i in bones.size():
		var si: int = int(bones[i].bone_idx)
		if si >= 0:
			name_to_mod[skel.get_bone_name(si)] = i

	var sync_curve: Array = spec.get("sync_scale_by_length", []) if spec.get("sync_scale_by_length") is Array else []
	for raw_sb in spec.get("sync_bones", []):
		if not (raw_sb is Dictionary):
			continue
		var src_name := str(raw_sb.get("bone", ""))
		var src_idx := skel.find_bone(src_name) if src_name != "" else -1
		if src_idx < 0:
			continue
		var init_pos := skel.get_bone_global_rest(src_idx).origin
		var target_roots: Array[Dictionary] = []
		for tr in raw_sb.get("target_roots", []):
			if not (tr is Dictionary):
				continue
			var tname := str(tr.get("bone", ""))
			if not name_to_mod.has(tname):
				continue
			var root_mod: int = int(name_to_mod[tname])
			var start_len: float = float(bones[root_mod].length_from_root)
			var max_len: float = start_len
			var children: Array[Dictionary] = []
			if bool(tr.get("include_child_bones", true)):
				var stack: Array[int] = []
				for ci in bones[root_mod].child_indices:
					stack.append(int(ci))
				var seen := {}
				while not stack.is_empty():
					var cur_m: int = stack.pop_back()
					if cur_m < 0 or cur_m >= bones.size():
						continue
					var mb: Dictionary = bones[cur_m]
					var excluded := bool(mb.is_inter_bone_dummy) or bool(mb.is_bridge_dummy) or (bool(mb.is_dummy) and int(mb.real_parent_idx) >= 0)
					if not excluded and not seen.has(cur_m):
						seen[cur_m] = true
						children.append({"mod_idx": cur_m, "scale": 1.0})
						max_len = maxf(max_len, float(mb.length_from_root))
					for ci in mb.child_indices:
						stack.append(int(ci))
			var len_range := max_len - start_len
			for child_entry in children:
				var c_len: float = float(bones[int(child_entry.mod_idx)].length_from_root)
				var rate := (c_len - start_len) / len_range if len_range > KINDA_SMALL else 0.0
				child_entry.scale = _sample_length_curve(sync_curve, rate, 1.0)
			target_roots.append({
				"mod_idx": root_mod,
				"scale": _sample_length_curve(sync_curve, 0.0, 1.0),
				"children": children,
			})
		if target_roots.is_empty():
			continue
		var gs_val = raw_sb.get("global_scale", Vector3.ONE)
		var gs: Vector3 = gs_val if gs_val is Vector3 else Vector3.ONE
		out.append({
			"bone": src_name,
			"src_skel_idx": src_idx,
			"initial_pose_location": init_pos,
			"target_roots": target_roots,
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

func _collect_inter_bone_dummies(bones: Array, bone_idx: int) -> Array[int]:
	var dummies: Array[int] = []
	for ci in bones[bone_idx].child_indices:
		var c_idx := int(ci)
		if c_idx >= 0 and bool(bones[c_idx].is_inter_bone_dummy):
			var cur := c_idx
			while cur >= 0 and bool(bones[cur].is_inter_bone_dummy):
				dummies.append(cur)
				var nxt := -1
				for sub in bones[cur].child_indices:
					var sub_idx := int(sub)
					if sub_idx >= 0 and bool(bones[sub_idx].is_inter_bone_dummy):
						nxt = sub_idx
						break
				cur = nxt
			if not dummies.is_empty():
				var last_dummy: int = dummies[dummies.size() - 1]
				for sub in bones[last_dummy].child_indices:
					var sub_idx := int(sub)
					if sub_idx >= 0 and bool(bones[sub_idx].is_dummy) and not bool(bones[sub_idx].is_inter_bone_dummy):
						dummies.append(sub_idx)
						break
			break
	return dummies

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
	var global_comp_val := float(KawaiiCodec.COMPLIANCE_VALUES.get(global_comp, 1.0e-9))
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
		var rest_len := Vector3(bones[i1].location).distance_to(Vector3(bones[i2].location))
		if rest_len <= ZERO_EPS:
			continue
		var comp_type := str(bc.get("compliance_type", global_comp)) if bool(bc.get("override_compliance", false)) else global_comp
		var comp_val := float(KawaiiCodec.COMPLIANCE_VALUES.get(comp_type, 1.0e-9))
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
					var dlen := Vector3(bones[d1].location).distance_to(Vector3(bones[d2].location))
					if dlen > ZERO_EPS:
						dummy_pairs.append({
							"idx1": d1,
							"idx2": d2,
							"length": dlen,
							"compliance": global_comp_val,
							"compliance_type": global_comp,
							"exclude_from_subdivision": ex_subdiv,
							"is_dummy": true,
							"lambda": 0.0,
						})
			var inter1 := _collect_inter_bone_dummies(bones, i1)
			var inter2 := _collect_inter_bone_dummies(bones, i2)
			var pair_count := mini(inter1.size(), inter2.size())
			for k in pair_count:
				var a: int = inter1[k]
				var b: int = inter2[k]
				if a == b:
					continue
				var ikey := "%d:%d" % [mini(a, b), maxi(a, b)]
				if seen.has(ikey):
					continue
				seen[ikey] = true
				var ilen := Vector3(bones[a].location).distance_to(Vector3(bones[b].location))
				if ilen > ZERO_EPS:
					dummy_pairs.append({
						"idx1": a,
						"idx2": b,
						"length": ilen,
						"compliance": global_comp_val,
						"compliance_type": global_comp,
						"exclude_from_subdivision": ex_subdiv,
						"is_dummy": true,
						"lambda": 0.0,
					})

	resolved.append_array(dummy_pairs)
	chain["constraints"] = resolved
	_insert_bridge_dummies_for_constraints(chain)

func _insert_bridge_dummies_for_constraints(chain: Dictionary) -> void:
	var spec: Dictionary = chain.spec
	var bsub := clampi(int(spec.get("bone_constraint_subdivision_count", 0)), 0, 10)
	if bsub <= 0:
		return
	var bones: Array = chain.bones
	var constraints: Array = chain.get("constraints", [])
	var bone_radius := maxf(0.0, float(spec.get("radius", 0.03)))
	var radius_curve: Array = spec.get("radius_by_length", []) if spec.get("radius_by_length") is Array else []
	for bc in constraints:
		if bool(bc.get("exclude_from_subdivision", false)):
			continue
		var i1: int = int(bc.idx1)
		var i2: int = int(bc.idx2)
		if i1 < 0 or i1 >= bones.size() or i2 < 0 or i2 >= bones.size():
			continue
		var p1: Vector3 = bones[i1].location
		var p2: Vector3 = bones[i2].location
		var dist := p1.distance_to(p2)
		var lr1: float = float(bones[i1].length_rate)
		var lr2: float = float(bones[i2].length_rate)
		var r1 := bone_radius * _sample_length_curve(radius_curve, lr1, 1.0)
		var r2 := bone_radius * _sample_length_curve(radius_curve, lr2, 1.0)
		if dist <= maxf(r1 + r2, ZERO_EPS):
			continue
		var q1: Quaternion = bones[i1].pose_rotation
		var q2: Quaternion = bones[i2].pose_rotation
		var s1: Vector3 = bones[i1].pose_scale
		var s2: Vector3 = bones[i2].pose_scale
		var seg_len := dist / float(bsub + 1)
		for k in bsub:
			var alpha := float(k + 1) / float(bsub + 1)
			var bd := _make_modify_bone(-1, -1, seg_len, 0.0, true, Vector3.ZERO, false, true)
			bd.real_parent_idx = i1
			bd.real_child_idx = i2
			bd.inter_alpha = alpha
			bd.location = p1.lerp(p2, alpha)
			bd.prev_location = bd.location
			bd.output_location = bd.location
			bd.pose_location = bd.location
			bd.pose_rotation = q1.slerp(q2, alpha).normalized()
			bd.pose_scale = s1.lerp(s2, alpha)
			bd.length_rate = 0.5 * (lr1 + lr2)
			bd.index = bones.size()
			bones.append(bd)

func _capture_chain_pose(skel: Skeleton3D, chain: Dictionary, reset_sim: bool) -> void:
	var bones: Array = chain.bones
	var dummy_len := maxf(0.0, float(chain.spec.get("dummy_bone_length", 0.0)))
	# Pass 1: real bones and tip dummies
	for b in bones:
		if bool(b.is_bridge_dummy) or bool(b.is_inter_bone_dummy):
			continue
		if bool(b.is_dummy):
			var anc_idx: int = int(b.real_parent_idx) if int(b.real_parent_idx) >= 0 else int(b.parent_idx)
			if anc_idx >= 0 and anc_idx < bones.size():
				var ab: Dictionary = bones[anc_idx]
				b.pose_location = Vector3(ab.pose_location) + Basis(Quaternion(ab.pose_rotation)).x.normalized() * dummy_len
				b.pose_rotation = ab.pose_rotation
				b.pose_scale = ab.pose_scale
		else:
			var skel_idx: int = int(b.bone_idx)
			if skel_idx >= 0:
				var xf := skel.get_bone_global_pose(skel_idx)
				b.pose_location = xf.origin
				b.pose_rotation = xf.basis.orthonormalized().get_rotation_quaternion()
				b.pose_scale = xf.basis.get_scale()
	# Pass 2: inter-bone dummies interpolated between real endpoints
	for b in bones:
		if not bool(b.is_inter_bone_dummy):
			continue
		var rp_idx: int = int(b.real_parent_idx)
		var rc_idx: int = int(b.real_child_idx)
		if rp_idx >= 0 and rp_idx < bones.size() and rc_idx >= 0 and rc_idx < bones.size():
			var rp: Dictionary = bones[rp_idx]
			var rc: Dictionary = bones[rc_idx]
			var a: float = float(b.inter_alpha)
			b.pose_location = Vector3(rp.pose_location).lerp(Vector3(rc.pose_location), a)
			b.pose_rotation = Quaternion(rp.pose_rotation).slerp(Quaternion(rc.pose_rotation), a).normalized()
			b.pose_scale = Vector3(rp.pose_scale).lerp(Vector3(rc.pose_scale), a)
	# Pass 3: refresh segment length_from_parent from current pose (preserves exact checks on animated rigs)
	for b in bones:
		if bool(b.is_bridge_dummy):
			continue
		var p_idx: int = int(b.parent_idx)
		if p_idx >= 0 and p_idx < bones.size():
			b.length_from_parent = Vector3(b.pose_location).distance_to(Vector3(bones[p_idx].pose_location))
	if reset_sim:
		for b in bones:
			if bool(b.is_bridge_dummy):
				continue
			b.location = b.pose_location
			b.prev_location = b.pose_location
			b.output_location = b.pose_location
		for b in bones:
			if not bool(b.is_bridge_dummy):
				continue
			var rp_idx: int = int(b.real_parent_idx)
			var rc_idx: int = int(b.real_child_idx)
			if rp_idx >= 0 and rp_idx < bones.size() and rc_idx >= 0 and rc_idx < bones.size():
				var pos := Vector3(bones[rp_idx].location).lerp(Vector3(bones[rc_idx].location), float(b.inter_alpha))
				b.location = pos
				b.prev_location = pos
				b.pose_location = pos
				b.output_location = pos

static func _check_sync_dir(val: float, dir_mode: String) -> bool:
	if dir_mode == "Both":
		return true
	if dir_mode == "Positive":
		return val > 0.0
	if dir_mode == "Negative":
		return val < 0.0
	return false

func _apply_sync_target(bones: Array, mod_idx: int, length_scale: float, filtered_gd: Vector3, src_pos: Vector3, sb: Dictionary) -> void:
	if mod_idx < 0 or mod_idx >= bones.size():
		return
	var b: Dictionary = bones[mod_idx]
	if bool(b.skip_simulate):
		return
	var atten_mul := 1.0
	if bool(sb.enable_distance_attenuation):
		var dist := src_pos.distance_to(Vector3(b.location))
		var inner_r := float(sb.attenuation_inner_radius)
		var outer_r := maxf(float(sb.attenuation_outer_radius), inner_r)
		var max_rate := float(sb.max_attenuation_rate)
		var atten := 0.0
		if dist <= inner_r:
			atten = 0.0
		elif dist >= outer_r:
			atten = max_rate
		else:
			var denom := outer_r - inner_r
			var t := (dist - inner_r) / denom if denom > ZERO_EPS else 1.0
			atten = t * max_rate
		atten_mul = maxf(0.0, 1.0 - atten)
	var shift := filtered_gd * (atten_mul * length_scale)
	var p_idx: int = int(b.parent_idx)
	if p_idx >= 0 and p_idx < bones.size():
		var pb: Dictionary = bones[p_idx]
		var new_pose := Vector3(b.pose_location) + shift
		if bool(pb.is_inter_bone_dummy):
			var gp_idx: int = int(pb.real_parent_idx)
			var gp: Dictionary = bones[gp_idx]
			var denom := maxf(1.0 - float(pb.inter_alpha), ZERO_EPS)
			var target_len := float(b.length_from_parent) / denom
			var dir := (new_pose - Vector3(gp.pose_location)).normalized()
			if dir.is_zero_approx():
				dir = (Vector3(b.pose_location) - Vector3(gp.pose_location)).normalized()
			b.pose_location = Vector3(gp.pose_location) + dir * target_len if not dir.is_zero_approx() else new_pose
		else:
			var target_len := float(b.length_from_parent)
			var dir := (new_pose - Vector3(pb.pose_location)).normalized()
			if dir.is_zero_approx():
				dir = (Vector3(b.pose_location) - Vector3(pb.pose_location)).normalized()
			b.pose_location = Vector3(pb.pose_location) + dir * target_len if not dir.is_zero_approx() else new_pose
	else:
		b.pose_location = Vector3(b.pose_location) + shift

func _apply_sync_bones(skel: Skeleton3D, chain: Dictionary) -> void:
	var sync_list: Array = chain.get("sync_bones", [])
	if sync_list.is_empty():
		return
	var bones: Array = chain.bones
	var is_ue_rig := bool(chain.get("is_ue_rig", false))
	var dummy_len := maxf(0.0, float(chain.spec.get("dummy_bone_length", 0.0)))
	for sb in sync_list:
		var src_idx: int = int(sb.src_skel_idx)
		if src_idx < 0:
			continue
		var cur_pos: Vector3 = skel.get_bone_global_pose(src_idx).origin
		var delta_gd: Vector3 = cur_pos - Vector3(sb.initial_pose_location)
		var gs: Vector3 = sb.global_scale
		var dx_ue := delta_gd.x * gs.x
		var dy_ue := (delta_gd.z if is_ue_rig else -delta_gd.z) * gs.y
		var dz_ue := delta_gd.y * gs.z
		if not _check_sync_dir(dx_ue, str(sb.apply_direction_x)):
			dx_ue = 0.0
		if not _check_sync_dir(dy_ue, str(sb.apply_direction_y)):
			dy_ue = 0.0
		if not _check_sync_dir(dz_ue, str(sb.apply_direction_z)):
			dz_ue = 0.0
		var filtered_gd := Vector3(dx_ue, dz_ue, dy_ue if is_ue_rig else -dy_ue)
		if filtered_gd.length_squared() <= 1.0e-12:
			continue
		for tr in sb.target_roots:
			_apply_sync_target(bones, int(tr.mod_idx), float(tr.scale), filtered_gd, cur_pos, sb)
			for child_entry in tr.children:
				_apply_sync_target(bones, int(child_entry.mod_idx), float(child_entry.scale), filtered_gd, cur_pos, sb)
	# UpdateSubdivisionDummyPoseAfterSyncBones
	for b in bones:
		if bool(b.is_dummy) and not bool(b.is_inter_bone_dummy) and not bool(b.is_bridge_dummy) and int(b.real_parent_idx) >= 0:
			var ab: Dictionary = bones[int(b.real_parent_idx)]
			b.pose_location = Vector3(ab.pose_location) + Basis(Quaternion(ab.pose_rotation)).x.normalized() * dummy_len
			b.pose_rotation = ab.pose_rotation
			b.pose_scale = ab.pose_scale
	for b in bones:
		if not bool(b.is_inter_bone_dummy):
			continue
		var rp: Dictionary = bones[int(b.real_parent_idx)]
		var rc: Dictionary = bones[int(b.real_child_idx)]
		var a: float = float(b.inter_alpha)
		b.pose_location = Vector3(rp.pose_location).lerp(Vector3(rc.pose_location), a)
		b.pose_rotation = Quaternion(rp.pose_rotation).slerp(Quaternion(rc.pose_rotation), a).normalized()
		b.pose_scale = Vector3(rp.pose_scale).lerp(Vector3(rc.pose_scale), a)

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
	var cur_skel_xf := skel.global_transform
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

		# Native UE MotionStudio dynamic stiffness sine cycle (uses unscaled frame dt)
		var base_stiffness := float(spec.get("stiffness", 0.05))
		var stiff_period := float(spec.get("stiffness_period", 0.0))
		var eff_stiffness := base_stiffness
		if stiff_period > KINDA_SMALL:
			chain["elapsed"] = fposmod(float(chain.get("elapsed", 0.0)) + clamped_dt, stiff_period)
			var weight := 0.5 + 0.5 * sin(TAU * float(chain.elapsed) / stiff_period)
			eff_stiffness = lerpf(base_stiffness, float(spec.get("stiffness_peak", 0.5)), weight)
		eff_stiffness = clampf(eff_stiffness * global_stiffness_scale, 0.0, 1.0)

		var target_fps := maxi(1, int(spec.get("target_framerate", 60)))
		var fixed_dt := 1.0 / float(target_fps)
		var time_scale := maxf(0.0, float(spec.get("time_scale", 1.0)))
		var step_dt := clamped_dt * time_scale

		var move_vec_skel := Vector3.ZERO
		var move_rot_skel := Quaternion.IDENTITY
		var world_delta_pos := Vector3.ZERO
		var rotation_delta_deg := 0.0
		if bool(chain.get("has_prev_skel_xf", false)):
			var prev_xf: Transform3D = chain.prev_skel_xf
			world_delta_pos = cur_skel_xf.origin - prev_xf.origin
			move_vec_skel = -(inv_skel_rot * world_delta_pos)
			var q_prev := prev_xf.basis.orthonormalized().get_rotation_quaternion()
			var q_cur := cur_skel_xf.basis.orthonormalized().get_rotation_quaternion()
			var q_delta := (q_cur.inverse() * q_prev).normalized()
			move_rot_skel = q_delta
			rotation_delta_deg = rad_to_deg(2.0 * acos(clampf(absf(q_delta.w), 0.0, 1.0)))

		var teleported: bool = bool(chain.get("has_prev_skel_xf", false)) and _is_teleported(world_delta_pos.length(), rotation_delta_deg, spec)
		var need_reset: bool = (not bool(chain.initialized)) or (teleported and bool(spec.get("reset_after_teleport", true)))
		if need_reset:
			chain.prev_planes.clear()
			chain["substep_accum"] = 0.0
			chain["substep_pose_init"] = false
			chain["prev_dt"] = fixed_dt
			chain["prev_skel_xf"] = cur_skel_xf
			chain["has_prev_skel_xf"] = true

		_capture_chain_pose(skel, chain, need_reset)
		_apply_sync_bones(skel, chain)
		chain.initialized = true

		var limits := _resolve_limits_in_skeleton_space(skel, spec)
		if not bool(chain.warmed_up):
			chain.warmed_up = true
			var total_warm := clampi(int(spec.get("warm_up_frames", 0)), 0, 600) + _initial_extra_steps(spec)
			if total_warm > 0:
				var saved_accum := float(chain.get("substep_accum", 0.0))
				chain["substep_accum"] = 0.0
				for _wf in total_warm:
					_step_substeps(chain, fixed_dt, Vector3.ZERO, Quaternion.IDENTITY, inv_skel_rot, false, eff_stiffness, limits)
				chain["substep_accum"] = saved_accum

		var consume_fraction := 1.0
		if step_dt > 1.0e-6:
			consume_fraction = _step_substeps(chain, step_dt, move_vec_skel, move_rot_skel, inv_skel_rot, teleported, eff_stiffness, limits)

		if teleported or not bool(chain.get("has_prev_skel_xf", false)) or consume_fraction >= 1.0 - ZERO_EPS:
			chain["prev_skel_xf"] = cur_skel_xf
		elif consume_fraction > 0.0 and step_dt > 1.0e-6:
			var prev_xf: Transform3D = chain.prev_skel_xf
			var new_origin := prev_xf.origin.lerp(cur_skel_xf.origin, consume_fraction)
			var q_prev := prev_xf.basis.orthonormalized().get_rotation_quaternion()
			var q_cur := cur_skel_xf.basis.orthonormalized().get_rotation_quaternion()
			var s_prev := prev_xf.basis.get_scale()
			var s_cur := cur_skel_xf.basis.get_scale()
			var new_basis := Basis(q_prev.slerp(q_cur, consume_fraction).normalized()).scaled(s_prev.lerp(s_cur, consume_fraction))
			chain["prev_skel_xf"] = Transform3D(new_basis, new_origin)
		chain["has_prev_skel_xf"] = true

		_update_output_locations(chain)
		_apply_chain_result(skel, chain, alpha)

	_step_count += 1

func _step_substeps(
	chain: Dictionary,
	frame_dt: float,
	full_move_vec: Vector3,
	full_move_rot: Quaternion,
	inv_skel_rot: Basis,
	teleported: bool,
	eff_stiffness: float,
	limits: Array[Dictionary]
) -> float:
	var spec: Dictionary = chain.spec
	var bones: Array = chain.bones
	var use_fixed := bool(spec.get("use_fixed_substepping", true))
	var target_fps := maxi(1, int(spec.get("target_framerate", 60)))
	var max_substeps := clampi(int(spec.get("max_substeps", 4)), 1, 16)

	var initialized_pose := bool(chain.get("substep_pose_init", false))
	for b in bones:
		b.cur_pose_location = b.pose_location
		b.cur_pose_rotation = b.pose_rotation
		if not initialized_pose:
			b.prev_pose_location = b.pose_location
			b.prev_pose_rotation = b.pose_rotation
			var off := Vector3.ZERO if bool(b.is_bridge_dummy) else (Vector3(b.location) - Vector3(b.pose_location))
			b.last_step_offset = off
			b.prev_step_offset = off
	chain["substep_pose_init"] = true

	var consume_fraction := 1.0
	if not use_fixed:
		_simulate_chain_once(chain, frame_dt, full_move_vec, full_move_rot, inv_skel_rot, teleported, eff_stiffness, limits, false)
		chain["substep_pose_init"] = false
	else:
		var fixed_dt := 1.0 / float(target_fps)
		var raw_elapsed := maxf(float(chain.get("substep_accum", 0.0)) + frame_dt, KINDA_SMALL)
		var acc := minf(raw_elapsed, float(max_substeps) * fixed_dt)
		var dropped := raw_elapsed - acc
		var num_steps := int(floor(acc / fixed_dt))
		chain["substep_accum"] = acc - float(num_steps) * fixed_dt
		var move_frac := fixed_dt / raw_elapsed
		consume_fraction = clampf((float(num_steps) * fixed_dt + dropped) / raw_elapsed, 0.0, 1.0)
		chain["prev_dt"] = fixed_dt
		for s in num_steps:
			var sa := float(s + 1) / float(num_steps)
			for b in bones:
				b.pose_location = Vector3(b.prev_pose_location).lerp(Vector3(b.cur_pose_location), sa)
				b.pose_rotation = Quaternion(b.prev_pose_rotation).slerp(Quaternion(b.cur_pose_rotation), sa).normalized()
			var step_move := full_move_vec * move_frac
			var step_rot := Quaternion.IDENTITY.slerp(full_move_rot, move_frac).normalized()
			_simulate_chain_once(chain, fixed_dt, step_move, step_rot, inv_skel_rot, teleported, eff_stiffness, limits, true)
			for b in bones:
				b.prev_step_offset = b.last_step_offset
				b.last_step_offset = Vector3.ZERO if (bool(b.is_bridge_dummy) and bool(b.skip_simulate)) else (Vector3(b.location) - Vector3(b.pose_location))
		for b in bones:
			b.pose_location = b.cur_pose_location
			b.pose_rotation = b.cur_pose_rotation

	for b in bones:
		b.prev_pose_location = b.cur_pose_location
		b.prev_pose_rotation = b.cur_pose_rotation
	return consume_fraction

func _update_output_locations(chain: Dictionary) -> void:
	var spec: Dictionary = chain.spec
	var bones: Array = chain.bones
	var use_fixed := bool(spec.get("use_fixed_substepping", true))
	var collision_only := bool(spec.get("bone_subdivision_collision_only", true))
	if not use_fixed or not bool(chain.get("substep_pose_init", false)):
		for b in bones:
			b.output_location = b.location
		return
	var target_fps := float(maxi(1, int(spec.get("target_framerate", 60))))
	var output_alpha := clampf(float(chain.get("substep_accum", 0.0)) * target_fps, 0.0, 1.0)
	for b in bones:
		if bool(b.is_bridge_dummy):
			b.output_location = b.location
			continue
		b.output_location = Vector3(b.pose_location) + Vector3(b.prev_step_offset).lerp(Vector3(b.last_step_offset), output_alpha)
		if not _is_angle_limit_target(b, collision_only):
			continue
		var pb: Dictionary = bones[_angle_limit_parent_index(bones, b, collision_only)]
		var bone_len := Vector3(b.pose_location).distance_to(Vector3(pb.pose_location))
		if bone_len <= ZERO_EPS:
			b.output_location = pb.output_location
		else:
			var diff := Vector3(b.output_location) - Vector3(pb.output_location)
			var d_sq := diff.length_squared()
			b.output_location = Vector3(pb.output_location) + (diff / sqrt(d_sq) * bone_len if d_sq > 1.0e-12 else Vector3.ZERO)
	for b in bones:
		var is_col_inter := collision_only and bool(b.is_inter_bone_dummy)
		if not is_col_inter and not bool(b.is_bridge_dummy):
			continue
		var rp_idx: int = int(b.real_parent_idx)
		var rc_idx: int = int(b.real_child_idx)
		if rp_idx < 0 or rp_idx >= bones.size() or rc_idx < 0 or rc_idx >= bones.size():
			continue
		b.output_location = Vector3(bones[rp_idx].output_location).lerp(Vector3(bones[rc_idx].output_location), float(b.inter_alpha))
		if bool(b.is_bridge_dummy):
			b.output_location = Vector3(b.output_location) + Vector3(b.prev_step_offset).lerp(Vector3(b.last_step_offset), output_alpha)

func _adjust_by_bone_constraints(chain: Dictionary, step_dt: float) -> void:
	var constraints: Array = chain.get("constraints", [])
	if constraints.is_empty():
		return
	var bones: Array = chain.bones
	var dt_safe := maxf(step_dt, KINDA_SMALL)
	var inv_dt_sq := 1.0 / (dt_safe * dt_safe)
	for bc in constraints:
		var rest_len: float = float(bc.length)
		if rest_len <= 0.0:
			continue
		var i1: int = int(bc.idx1)
		var i2: int = int(bc.idx2)
		if i1 < 0 or i1 >= bones.size() or i2 < 0 or i2 >= bones.size():
			continue
		var b1: Dictionary = bones[i1]
		var b2: Dictionary = bones[i2]
		var diff := Vector3(b2.location) - Vector3(b1.location)
		var dist := diff.length()
		if dist <= 0.0:
			continue
		var alpha_tilde := float(bc.compliance) * inv_dt_sq
		var prev_lambda := float(bc.lambda)
		var d_lambda := ((dist - rest_len) - alpha_tilde * prev_lambda) / (2.0 + alpha_tilde)
		var corr := (diff / dist) * d_lambda
		b1.location = Vector3(b1.location) + corr
		b2.location = Vector3(b2.location) - corr
		bc.lambda = prev_lambda + d_lambda

func _apply_bridge_dummy_feedback(chain: Dictionary) -> void:
	var spec: Dictionary = chain.spec
	var bsub := clampi(int(spec.get("bone_constraint_subdivision_count", 0)), 0, 10)
	var fb_scale := clampf(float(spec.get("bone_constraint_subdivision_feedback_scale", 1.0)), 0.0, 2.0)
	if bsub <= 0 or fb_scale <= 0.0:
		return
	var bones: Array = chain.bones
	var num_bones := bones.size()
	var collision_only := bool(spec.get("bone_subdivision_collision_only", true))
	var push_acc: Array[Vector3] = []
	var weight_acc: Array[float] = []
	push_acc.resize(num_bones)
	weight_acc.resize(num_bones)
	for i in num_bones:
		push_acc[i] = Vector3.ZERO
		weight_acc[i] = 0.0
	for b in bones:
		if not bool(b.is_bridge_dummy) or bool(b.skip_simulate):
			continue
		var push := Vector3(b.location) - Vector3(b.pose_location)
		if push.length_squared() <= 1.0e-12:
			continue
		var rp_idx: int = int(b.real_parent_idx)
		var rc_idx: int = int(b.real_child_idx)
		var alpha: float = float(b.inter_alpha)
		for pair in [[rp_idx, 1.0 - alpha], [rc_idx, alpha]]:
			var ei: int = int(pair[0])
			var w: float = float(pair[1])
			if ei < 0 or ei >= num_bones:
				continue
			var ep: Dictionary = bones[ei]
			if collision_only and bool(ep.is_inter_bone_dummy):
				var ep_p: int = int(ep.real_parent_idx)
				var ep_c: int = int(ep.real_child_idx)
				if ep_p >= 0 and ep_p < num_bones and ep_c >= 0 and ep_c < num_bones:
					var ep_a: float = float(ep.inter_alpha)
					var pw := w * (1.0 - ep_a)
					var cw := w * ep_a
					push_acc[ep_p] += push * pw
					weight_acc[ep_p] += pw
					push_acc[ep_c] += push * cw
					weight_acc[ep_c] += cw
			else:
				push_acc[ei] += push * w
				weight_acc[ei] += w
	for i in num_bones:
		var w: float = weight_acc[i]
		if w > 0.0:
			bones[i].location = Vector3(bones[i].location) + (push_acc[i] / maxf(1.0, w)) * fb_scale

func _apply_collision_only_dummy_feedback(chain: Dictionary, pre_collision_loc: Array[Vector3]) -> void:
	var bones: Array = chain.bones
	var num_bones := bones.size()
	if pre_collision_loc.size() != num_bones:
		return
	var corr: Array[Vector3] = []
	corr.resize(num_bones)
	for i in num_bones:
		corr[i] = Vector3.ZERO
	var has_correction := false
	for i in num_bones:
		var d: Dictionary = bones[i]
		if not bool(d.is_inter_bone_dummy) or bool(d.skip_simulate):
			continue
		var rp_idx: int = int(d.real_parent_idx)
		var rc_idx: int = int(d.real_child_idx)
		if rp_idx < 0 or rp_idx >= num_bones or rc_idx < 0 or rc_idx >= num_bones:
			continue
		var rp: Dictionary = bones[rp_idx]
		var rc: Dictionary = bones[rc_idx]
		if bool(rc.skip_simulate):
			continue
		var push := Vector3(d.location) - pre_collision_loc[i]
		if push.length_squared() <= 1.0e-12:
			continue
		var pdir := push.normalized()
		var d_alpha: float = float(d.inter_alpha)
		var resid := Vector3(d.location) - Vector3(rp.location).lerp(Vector3(rc.location), d_alpha)
		var unres := resid.dot(pdir)
		if unres <= ZERO_EPS:
			continue
		var seg_len := Vector3(rc.pose_location).distance_to(Vector3(rp.pose_location))
		var cv := (pdir * (unres / maxf(d_alpha, 0.1))).limit_length(seg_len)
		if cv.length_squared() > corr[rc_idx].length_squared():
			corr[rc_idx] = cv
			has_correction = true
	if has_correction:
		for i in num_bones:
			bones[i].location = Vector3(bones[i].location) + corr[i]

func _simulate_chain_once(
	chain: Dictionary,
	step_dt: float,
	move_vec_skel: Vector3,
	move_rot_skel: Quaternion,
	inv_skel_rot: Basis,  # inverse component basis incl. scale (UE InverseTransformVector)
	teleported: bool,
	eff_stiffness: float,
	limits: Array[Dictionary],
	in_substep: bool
) -> void:
	var spec: Dictionary = chain.spec
	var bones: Array = chain.bones
	var target_fps := float(maxi(1, int(spec.get("target_framerate", 60))))
	var exponent := 1.0 if in_substep else (step_dt * target_fps)
	var prev_dt := step_dt if in_substep else maxf(float(chain.get("prev_dt", step_dt)), 1.0e-6)
	chain["prev_dt"] = step_dt

	var collision_only := bool(spec.get("bone_subdivision_collision_only", true))
	var damping := clampf(float(spec.get("damping", 0.1)) * global_damping_scale, 0.0, 1.0)
	var damping_curve: Array = spec.get("damping_by_length", []) if spec.get("damping_by_length") is Array else []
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
	var prev_planes: Dictionary = chain.prev_planes

	# Pass 1a: Root kinematic follow
	for b in bones:
		if int(b.parent_idx) < 0 and not bool(b.is_bridge_dummy) and not (int(b.bone_idx) < 0 and not bool(b.is_dummy)):
			b.prev_location = b.location
			b.location = b.pose_location

	# Pass 1b: Verlet + External Forces + World Inertia + Stiffness Pull
	var stiff_alpha := eff_stiffness if is_equal_approx(exponent, 1.0) else (1.0 - pow(1.0 - eff_stiffness, exponent))
	var scaled_move := _scale_component_move(move_vec_skel, spec)
	for b in bones:
		if bool(b.skip_simulate) or bool(b.is_bridge_dummy):
			continue
		if collision_only and bool(b.is_inter_bone_dummy):
			continue
		var p_idx := _angle_limit_parent_index(bones, b, collision_only)
		if p_idx < 0:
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
			loc += scaled_move * (1.0 - world_damp_loc)
			loc += (move_rot_skel * prev_loc - prev_loc) * (1.0 - world_damp_rot)

		var base_loc := Vector3(parent_b.location) + (Vector3(b.pose_location) - Vector3(parent_b.pose_location))
		loc += (base_loc - loc) * stiff_alpha

		b.prev_location = prev_loc
		b.location = loc

	# Pass 1c: Place collision-only inter-bone dummies between simulated real endpoints
	if collision_only:
		for b in bones:
			if not bool(b.is_inter_bone_dummy):
				continue
			var rp_idx: int = int(b.real_parent_idx)
			var rc_idx: int = int(b.real_child_idx)
			if rp_idx >= 0 and rp_idx < bones.size() and rc_idx >= 0 and rc_idx < bones.size():
				b.prev_location = b.location
				b.location = Vector3(bones[rp_idx].location).lerp(Vector3(bones[rc_idx].location), float(b.inter_alpha))

	# Pass 1d: Place persistent bridge dummies between constraint endpoints (saving LERP baseline in pose_location)
	for b in bones:
		if not bool(b.is_bridge_dummy):
			continue
		var rp_idx: int = int(b.real_parent_idx)
		var rc_idx: int = int(b.real_child_idx)
		if rp_idx >= 0 and rp_idx < bones.size() and rc_idx >= 0 and rc_idx < bones.size():
			b.prev_location = b.location
			b.location = Vector3(bones[rp_idx].location).lerp(Vector3(bones[rc_idx].location), float(b.inter_alpha))
			b.pose_location = b.location

	# Pass 2a: XPBD Bone Constraints (Before Collision)
	var constraints: Array = chain.get("constraints", [])
	var iters_before := clampi(int(spec.get("bone_constraint_iterations_before_collision", 1)), 0, 16)
	if iters_before > 0 and not constraints.is_empty():
		for bc in constraints:
			bc.lambda = 0.0
		for _it in iters_before:
			_adjust_by_bone_constraints(chain, step_dt)

	# Pass 2b: Collision Limits (real bones, tip dummies, inter-bone dummies, bridge dummies)
	var pre_collision_loc: Array[Vector3] = []
	if collision_only:
		pre_collision_loc.resize(bones.size())
		for i in bones.size():
			pre_collision_loc[i] = bones[i].location
	for b in bones:
		if bool(b.skip_simulate):
			continue
		var per_bone_radius := bone_radius * _sample_length_curve(radius_curve, float(b.get("length_rate", 0.0)))
		b.location = _adjust_by_limits(Vector3(b.location), Vector3(b.prev_location), per_bone_radius, limits, prev_planes)

	_apply_bridge_dummy_feedback(chain)
	if collision_only:
		_apply_collision_only_dummy_feedback(chain, pre_collision_loc)

	# Pass 2c: XPBD Bone Constraints (After Collision — UE resets Lambda again)
	var iters_after := clampi(int(spec.get("bone_constraint_iterations_after_collision", 1)), 0, 16)
	if iters_after > 0 and not constraints.is_empty():
		for bc in constraints:
			bc.lambda = 0.0
		for _it in iters_after:
			_adjust_by_bone_constraints(chain, step_dt)

	# Pass 3: Angle Limit + Exact Bone Length Preservation + Finite Guard
	for b in bones:
		if not _is_angle_limit_target(b, collision_only):
			continue
		var p_idx := _angle_limit_parent_index(bones, b, collision_only)
		if p_idx < 0:
			continue
		var parent_b: Dictionary = bones[p_idx]
		var loc: Vector3 = b.location
		if limit_angle_deg > EPS:
			loc = _adjust_by_angle_limit(loc, b, parent_b, limit_angle_deg)
		var target_len := Vector3(b.pose_location).distance_to(Vector3(parent_b.pose_location))
		if target_len <= ZERO_EPS:
			# Coincident helper joints (e.g. Kano skirt) must stay pinned even inside a collider.
			loc = parent_b.location
		else:
			var parent_loc: Vector3 = parent_b.location
			var diff := loc - parent_loc
			var d_sq := diff.length_squared()
			if d_sq > 1.0e-12:
				loc = parent_loc + (diff / sqrt(d_sq)) * target_len
			else:
				var fallback := (Vector3(b.pose_location) - Vector3(parent_b.pose_location)).normalized()
				if fallback.length_squared() <= EPS:
					fallback = Vector3(0.0, -1.0, 0.0)
				loc = parent_loc + fallback * target_len
		if not loc.is_finite():
			loc = b.pose_location
			b.prev_location = b.pose_location
		b.location = loc

	if collision_only:
		for b in bones:
			if not bool(b.is_inter_bone_dummy):
				continue
			var rp_idx: int = int(b.real_parent_idx)
			var rc_idx: int = int(b.real_child_idx)
			if rp_idx >= 0 and rp_idx < bones.size() and rc_idx >= 0 and rc_idx < bones.size():
				b.location = Vector3(bones[rp_idx].location).lerp(Vector3(bones[rc_idx].location), float(b.inter_alpha))

	prev_planes.clear()
	for idx in limits.size():
		if str(limits[idx].type) == "Planar":
			prev_planes[idx] = {
				"origin": limits[idx].origin,
				"normal": limits[idx].normal,
			}

func _resolve_limits_in_skeleton_space(skel: Skeleton3D, spec: Dictionary) -> Array[Dictionary]:
	var resolved: Array[Dictionary] = []
	var is_ue_rig := not _is_identity_rest_skeleton(skel)
	var refl_d := Basis(Vector3(1.0, 0.0, 0.0), Vector3(0.0, -1.0, 0.0), Vector3(0.0, 0.0, 1.0))
	var mat_m := Basis(Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, 1.0), Vector3(0.0, 1.0, 0.0))

	for lim in spec.get("limits", []):
		if not (lim is Dictionary) or not bool(lim.get("enabled", true)):
			continue
		var driving := str(lim.get("driving_bone", ""))
		var is_component_space := driving == "" or driving == "None"
		var ue_space := bool(lim.get("ue_space", false))
		var ltype := str(lim.get("type", "Sphere"))
		var origin := Vector3.ZERO
		var basis_ortho := Basis.IDENTITY
		var ext := Vector3(lim.get("extent", Vector3(0.05, 0.05, 0.05)))

		if ue_space and is_component_space:
			var ol_ue: Vector3 = lim.get("offset_location_ue", Vector3.ZERO)
			var or_ue: Quaternion = lim.get("offset_rotation_ue", Quaternion.IDENTITY)
			var r_ue := Basis(or_ue)
			origin = mat_m * ol_ue
			var ax_x := (mat_m * r_ue.x).normalized()
			var ax_y := (mat_m * r_ue.z).normalized() # UE +Z mapped to Godot +Y
			var ax_z := ax_x.cross(ax_y).normalized()
			basis_ortho = Basis(ax_x, ax_y, ax_z)
			if lim.has("extent_ue"):
				var e_ue: Vector3 = lim.extent_ue
				ext = Vector3(e_ue.x, e_ue.z, e_ue.y)
		elif ue_space and is_ue_rig:
			var bidx := skel.find_bone(driving)
			if bidx < 0:
				continue
			var bxf := skel.get_bone_global_pose(bidx)
			var bo := bxf.basis.orthonormalized()
			var ol_ue: Vector3 = lim.get("offset_location_ue", Vector3.ZERO)
			var or_ue: Quaternion = lim.get("offset_rotation_ue", Quaternion.IDENTITY)
			var r_ue := Basis(or_ue)
			origin = bxf.origin + bo * (refl_d * ol_ue)
			var ax_x := (bo * (refl_d * r_ue.x)).normalized()
			var ax_y := (bo * (refl_d * r_ue.z)).normalized() # UE +Z mapped to Godot +Y
			var ax_z := ax_x.cross(ax_y).normalized()
			basis_ortho = Basis(ax_x, ax_y, ax_z)
			if lim.has("extent_ue"):
				var e_ue: Vector3 = lim.extent_ue
				ext = Vector3(e_ue.x, e_ue.z, e_ue.y)
		else:
			var base_xf := Transform3D.IDENTITY
			if not is_component_space:
				var bidx := skel.find_bone(driving)
				if bidx < 0:
					continue
				base_xf = skel.get_bone_global_pose(bidx)
			var off_loc: Vector3 = lim.get("offset_location", Vector3.ZERO)
			var off_rot: Quaternion = lim.get("offset_rotation", Quaternion.IDENTITY)
			var xf := base_xf * Transform3D(Basis(off_rot), off_loc)
			origin = xf.origin
			basis_ortho = xf.basis.orthonormalized()

		var axis_up := basis_ortho.y.normalized() # UE +Z mapped to Godot +Y
		var shape := {
			"type": ltype,
			"driving_bone": driving,
			"origin": origin,
			"basis": basis_ortho,
			"xf": Transform3D(basis_ortho, origin),
			"radius": float(lim.get("radius", 0.05)),
			"radius0": maxf(0.0, float(lim.get("radius0", 0.05))),
			"radius1": maxf(0.0, float(lim.get("radius1", 0.05))),
			"length": maxf(0.0, float(lim.get("length", 0.10))),
			"extent": ext,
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
				shape.origin = origin + (half_axis if shape.radius0 >= shape.radius1 else -half_axis)
				shape.xf = Transform3D(basis_ortho, shape.origin)
				shape.fallback_dir = basis_ortho.x
			if shape.type != "Sphere":
				shape.start = origin + half_axis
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
	var collision_only := bool(chain.spec.get("bone_subdivision_collision_only", true))
	var out_transforms: Array[Transform3D] = []
	out_transforms.resize(bones.size())
	for i in bones.size():
		var b: Dictionary = bones[i]
		var basis := Basis(Quaternion(b.pose_rotation)).scaled(Vector3(b.pose_scale))
		out_transforms[i] = Transform3D(basis, Vector3(b.pose_location))

	for i in bones.size():
		var b: Dictionary = bones[i]
		if bool(b.is_bridge_dummy) or (collision_only and bool(b.is_inter_bone_dummy)):
			continue
		var p_idx := _angle_limit_parent_index(bones, b, collision_only)
		if p_idx < 0:
			continue
		var parent_b: Dictionary = bones[p_idx]
		if parent_b.child_indices.size() <= 1 and int(parent_b.bone_idx) >= 0:
			var pose_vec := Vector3(b.pose_location) - Vector3(parent_b.pose_location)
			var sim_vec := Vector3(b.output_location) - Vector3(parent_b.output_location)
			if pose_vec.length_squared() > EPS * EPS and sim_vec.length_squared() > EPS * EPS:
				var p_n := pose_vec.normalized()
				var s_n := sim_vec.normalized()
				if not p_n.is_equal_approx(s_n):
					var delta_q := Quaternion(p_n, s_n)
					var sim_q := (delta_q * Quaternion(parent_b.pose_rotation)).normalized()
					var blended_q := Quaternion(parent_b.pose_rotation).slerp(sim_q, alpha)
					out_transforms[p_idx].basis = Basis(blended_q).scaled(Vector3(parent_b.pose_scale))
		if int(b.bone_idx) >= 0 and not bool(b.is_dummy):
			out_transforms[i].origin = Vector3(b.pose_location).lerp(Vector3(b.output_location), alpha)

	for i in bones.size():
		if bool(bones[i].is_bridge_dummy):
			continue
		var skel_idx: int = int(bones[i].bone_idx)
		if skel_idx >= 0 and not bool(bones[i].is_dummy):
			skel.set_bone_global_pose(skel_idx, out_transforms[i])
