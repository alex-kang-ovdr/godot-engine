@tool
extends SkeletonModifier3D

# 발목과 두 상위 본을 하나의 다리로 취급한다. 지면 탐색은 물리 틱에서만 수행한다.
var actor: CharacterBody3D
var feet := []
var anchors := {}
var foot_rest_heights := {}
var foot_pos_offset := {}
var foot_rot_offset := {}
var foot_toes := {}
var contacts := {}
var clearance := 0.0
var strength := 0.0
var torso := -1
var bend := 0.0
var angular_speed := 0.0
var pose := PackedFloat32Array()
var capture := false
var pelvis := -1
var drop := 0.0
var look_bone := -1
var spine_bone := -1
var aim_x_var := ""
var aim_y_var := ""
var aim_weight := 0.0
var aim_max_yaw := 55.0
var aim_max_pitch := 35.0
var look_yaw := 0.0
var look_pitch := 0.0
var mirror_pairs := {}      # bone_idx -> companion_idx (L<->R)
var mirror_center := {}     # bone_idx -> true
var mirror_order: Array[int] = []
var mirror_active := false
var hand_left := -1
var hand_right := -1
var hand_weight := 0.0
var hand_ik_active := false
var hand_targets := {}
var front_left := -1
var front_right := -1
var quadruped_active := false
var world_gain := 1.0
var slope_align := false
var jiggler_bones: Array[int] = []
var jiggler_vels: Array[Vector3] = []
var jiggler_active := false
var _last_actor_vel := Vector3.ZERO
var twist_bone := -1
var twist_active := false
var _blend_from_pose: Dictionary = {}
var _blend_from_pos: Dictionary = {}
var _blend_duration := 0.0
var _blend_elapsed := 0.0
var recovery_blend_active := false
var hit_springs: Dictionary = {}
var hit_reaction_active := false
var lean_bank_rad := 0.0
var lean_pitch_rad := 0.0
var lean_balance_dir := Vector3.UP
var _prev_yaw := 0.0
var _has_prev_yaw := false
var _prev_horiz_vel := Vector3.ZERO
var bank_weight := 1.0

func configure(body: CharacterBody3D,settings: Dictionary):
	actor = body
	var rig := get_skeleton()
	feet.clear()
	anchors.clear()
	foot_rest_heights.clear()
	foot_pos_offset.clear()
	foot_rot_offset.clear()
	foot_toes.clear()
	contacts = {}
	pose = PackedFloat32Array()
	capture = false
	for key in ["left","right"]:
		var index := rig.find_bone(settings.get(key,""))
		if index>=0: feet.append(index)
	pelvis = -1
	drop = 0
	if feet.size()==2:
		var ancestors := []
		var other := rig.get_bone_parent(feet[1])
		while other>=0:
			ancestors.append(other)
			other = rig.get_bone_parent(other)
		var parent := rig.get_bone_parent(feet[0])
		while parent>=0:
			if parent in ancestors:
				pelvis = parent
				break
			parent = rig.get_bone_parent(parent)
	clearance = settings.get("height",0)
	strength = settings.get("weight",0)
	var model_n := body.get_node_or_null("Model") as Node3D if is_instance_valid(body) else null
	for fidx in feet:
		var rest_in_rig: Vector3 = rig.get_bone_global_rest(fidx).origin
		var rest_y := float(clearance)
		if is_instance_valid(body) and body.is_inside_tree() and rig.is_inside_tree():
			rest_y = (body.global_transform.affine_inverse() * rig.to_global(rest_in_rig)).y
		elif is_instance_valid(model_n):
			rest_y = (model_n.transform * rig.transform * rest_in_rig).y
		foot_rest_heights[fidx] = rest_y if (rest_y >= 0.03 and rest_y <= 0.22) else float(clearance)
		var fchildren: PackedInt32Array = rig.get_bone_children(fidx)
		foot_toes[fidx] = int(fchildren[0]) if not fchildren.is_empty() else -1
		foot_pos_offset[fidx] = 0.0
		foot_rot_offset[fidx] = Quaternion.IDENTITY
	torso = rig.find_bone(settings.get("torso",""))
	bend = 0
	angular_speed = 0
	look_bone = rig.find_bone(str(settings.get("look_bone", ""))) if settings.get("look_bone", "") != "" else -1
	spine_bone = -1
	if look_bone >= 0:
		var lpar := rig.get_bone_parent(look_bone)
		if lpar >= 0 and lpar != torso:
			spine_bone = lpar
	aim_x_var = str(settings.get("aim_x_var", ""))
	aim_y_var = str(settings.get("aim_y_var", ""))
	aim_weight = float(settings.get("aim_weight", 1.0 if look_bone >= 0 else 0.0))
	aim_max_yaw = float(settings.get("aim_max_yaw", 55.0))
	aim_max_pitch = float(settings.get("aim_max_pitch", 35.0))
	look_yaw = 0.0
	look_pitch = 0.0
	mirror_active = false
	_build_mirror_map(rig)
	for extra_foot_key in ["front_left", "front_right", "back_left", "back_right"]:
		var fbn := str(settings.get(extra_foot_key, ""))
		if fbn != "":
			var fidx := rig.find_bone(fbn)
			if fidx >= 0 and not feet.has(fidx):
				feet.append(fidx)
	front_left = rig.find_bone(str(settings.get("front_left", ""))) if str(settings.get("front_left", "")) != "" else -1
	front_right = rig.find_bone(str(settings.get("front_right", ""))) if str(settings.get("front_right", "")) != "" else -1
	quadruped_active = (front_left >= 0 and front_right >= 0) or feet.size() >= 4
	world_gain = float(settings.get("world_gain", 1.0))
	slope_align = bool(settings.get("slope_align", quadruped_active))
	hand_left = rig.find_bone(str(settings.get("hand_left", ""))) if str(settings.get("hand_left", "")) != "" else -1
	hand_right = rig.find_bone(str(settings.get("hand_right", ""))) if str(settings.get("hand_right", "")) != "" else -1
	hand_weight = float(settings.get("hand_weight", 0.0 if (hand_left < 0 and hand_right < 0) else 1.0))
	hand_ik_active = false
	hand_targets.clear()
	jiggler_bones.clear()
	jiggler_vels.clear()
	for jb in settings.get("jiggler_bones", []):
		var jidx := rig.find_bone(str(jb))
		if jidx >= 0:
			jiggler_bones.append(jidx)
			jiggler_vels.append(Vector3.ZERO)
	jiggler_active = false
	twist_bone = rig.find_bone(str(settings.get("twist_bone", ""))) if str(settings.get("twist_bone", "")) != "" else -1
	twist_active = twist_bone >= 0
	_last_actor_vel = Vector3.ZERO
	lean_bank_rad = 0.0
	lean_pitch_rad = 0.0
	lean_balance_dir = Vector3.UP
	_prev_yaw = 0.0
	_has_prev_yaw = false
	_prev_horiz_vel = Vector3.ZERO
	bank_weight = float(settings.get("bank_weight", 1.0))
	clear_pose_blend()
	active = not feet.is_empty() or torso>=0 or look_bone>=0 or hand_left>=0 or hand_right>=0 or not jiggler_bones.is_empty() or twist_bone>=0 or not mirror_pairs.is_empty()

func begin_pose_blend(rig: Skeleton3D, duration: float = 0.30) -> void:
	_blend_from_pose.clear()
	_blend_from_pos.clear()
	if not is_instance_valid(rig):
		return
	for i in rig.get_bone_count():
		_blend_from_pose[i] = rig.get_bone_pose_rotation(i).normalized()
	if pelvis >= 0 and pelvis < rig.get_bone_count():
		_blend_from_pos[pelvis] = rig.get_bone_pose_position(pelvis)
		var p_anc := rig.get_bone_parent(pelvis)
		while p_anc >= 0:
			_blend_from_pos[p_anc] = rig.get_bone_pose_position(p_anc)
			p_anc = rig.get_bone_parent(p_anc)
	_blend_duration = maxf(0.05, duration)
	_blend_elapsed = 0.0
	recovery_blend_active = true
	active = true

func clear_pose_blend() -> void:
	_blend_from_pose.clear()
	_blend_from_pos.clear()
	_blend_duration = 0.0
	_blend_elapsed = 0.0
	recovery_blend_active = false
	clear_hit_reactions()

func clear_hit_reactions() -> void:
	hit_springs.clear()
	hit_reaction_active = false

func apply_hit_reaction(hit_bone_name: String, world_impulse: Vector3, strength: float = 1.0) -> bool:
	var rig := get_skeleton()
	if not is_instance_valid(rig) or world_impulse.length_squared() < 0.0001:
		return false
	var hit_idx := rig.find_bone(hit_bone_name) if hit_bone_name != "" else torso
	if hit_idx < 0:
		hit_idx = torso
	if hit_idx < 0:
		return false
	var mag := clampf(world_impulse.length() * strength, 0.6, 16.0)
	var imp_dir := world_impulse.normalized()
	# Build hierarchical reaction chain: struck bone (1.0), up to 2 parent torso/spine bones, plus child whiplash.
	var chain: Array = [[hit_idx, 1.0, 14.0, 0.58]]
	var p1 := rig.get_bone_parent(hit_idx)
	if p1 >= 0:
		var pn1 := rig.get_bone_name(p1).to_lower()
		if not ("root" in pn1 or "pelvis" in pn1):
			chain.append([p1, 0.55, 11.5, 0.52])
			var p2 := rig.get_bone_parent(p1)
			if p2 >= 0:
				var pn2 := rig.get_bone_name(p2).to_lower()
				if not ("root" in pn2 or "pelvis" in pn2):
					chain.append([p2, 0.28, 10.0, 0.42])
	for ci in rig.get_bone_count():
		if rig.get_bone_parent(ci) == hit_idx:
			var cn := rig.get_bone_name(ci).to_lower()
			if "head" in cn or "neck" in cn:
				chain.append([ci, -0.42, 16.0, 0.62])
			elif "upperarm" in cn or "arm" in cn or "clavicle" in cn or "shoulder" in cn:
				chain.append([ci, 0.42, 14.5, 0.56])
	for entry in chain:
		var bi: int = int(entry[0])
		var wt: float = float(entry[1])
		var freq: float = float(entry[2])
		var max_rad: float = float(entry[3])
		var g_basis: Basis = (rig.global_transform.basis * rig.get_bone_global_pose(bi).basis).orthonormalized()
		var loc_imp: Vector3 = g_basis.inverse() * imp_dir
		var bone_axis := Vector3.UP
		var axis_vec := bone_axis.cross(loc_imp)
		var twist_amt := loc_imp.x * 0.45
		var torque_vec := axis_vec + Vector3(0.0, twist_amt, 0.0)
		if torque_vec.length_squared() < 0.0001:
			torque_vec = Vector3.RIGHT
		var kick := torque_vec.normalized() * (mag * 0.85 * wt)
		var cur: Dictionary = hit_springs.get(bi, {
			"rot": Vector3.ZERO,
			"vel": Vector3.ZERO,
			"freq": freq,
			"zeta": 0.68,
			"max_rad": max_rad,
		})
		cur["vel"] = (cur["vel"] as Vector3 + kick).limit_length(18.0)
		cur["freq"] = freq
		cur["max_rad"] = max_rad
		hit_springs[bi] = cur
	hit_reaction_active = not hit_springs.is_empty()
	active = true
	return hit_reaction_active

static func _mirror_companion_name(bname: String) -> String:
	if "Left" in bname: return bname.replace("Left", "Right")
	if "Right" in bname: return bname.replace("Right", "Left")
	if bname.ends_with("_L"): return bname.left(bname.length() - 2) + "_R"
	if bname.ends_with("_R"): return bname.left(bname.length() - 2) + "_L"
	if "_L_" in bname: return bname.replace("_L_", "_R_")
	if "_R_" in bname: return bname.replace("_R_", "_L_")
	if " L " in bname: return bname.replace(" L ", " R ")
	if " R " in bname: return bname.replace(" R ", " L ")
	if bname.begins_with("L_"): return "R_" + bname.substr(2)
	if bname.begins_with("R_"): return "L_" + bname.substr(2)
	return ""

func _build_mirror_map(rig: Skeleton3D):
	mirror_pairs.clear()
	mirror_center.clear()
	mirror_order.clear()
	if not is_instance_valid(rig):
		return
	var depths := {}
	for i in rig.get_bone_count():
		var d := 0
		var p := rig.get_bone_parent(i)
		while p >= 0:
			d += 1
			p = rig.get_bone_parent(p)
		depths[i] = d
		mirror_order.append(i)
		var comp := _mirror_companion_name(rig.get_bone_name(i))
		if comp != "":
			var ci := rig.find_bone(comp)
			if ci >= 0 and ci != i:
				mirror_pairs[i] = ci
				continue
		mirror_center[i] = true
	mirror_order.sort_custom(func(a: int, b: int) -> bool:
		if depths[a] != depths[b]: return depths[a] < depths[b]
		return a < b)

func _apply_pose_mirror(rig: Skeleton3D):
	var sagittal := Basis(Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1))
	var global_targets := {}
	for i in rig.get_bone_count():
		var src_idx: int = int(mirror_pairs.get(i, i))
		var src_g: Basis = rig.get_bone_global_pose(src_idx).basis.orthonormalized()
		var src_r: Basis = rig.get_bone_global_rest(src_idx).basis.orthonormalized()
		var dst_r: Basis = rig.get_bone_global_rest(i).basis.orthonormalized()
		var delta_global: Basis = src_g * src_r.inverse()
		var mirrored_delta: Basis = sagittal * delta_global * sagittal
		global_targets[i] = (mirrored_delta * dst_r).orthonormalized()
	var mirrored_global := {}
	for i in mirror_order:
		var p_idx := rig.get_bone_parent(i)
		var p_basis: Basis = mirrored_global.get(p_idx, Basis.IDENTITY) if p_idx >= 0 else Basis.IDENTITY
		var target_g: Basis = global_targets[i]
		mirrored_global[i] = target_g
		var local_q: Quaternion = (p_basis.inverse() * target_g).orthonormalized().get_rotation_quaternion()
		rig.set_bone_pose_rotation(i, local_q)

func impulse(speed: float):
	if torso>=0 and is_finite(speed): angular_speed = clampf(angular_speed+speed,-10,10)

func _process_modification_with_delta(delta: float):
	if not actor or not actor.running or actor.paused or delta<=0: return
	if actor.get("mode") == "ragdoll" or ("physical" in actor and actor.physical != null and not actor.physical.bodies.is_empty()):
		contacts = {}
		anchors.clear()
		if ("physical" in actor) and actor.physical != null and actor.physical.is_partial():
			actor.physical.capture_animated_targets_from_skeleton()
			actor.physical.sync_partial()
		return
	var rig := get_skeleton()
	if not rig: return
	mirror_active = false
	if "graph" in actor and actor.graph is Dictionary:
		var st_def: Dictionary = actor.graph.get("nodes", {}).get(str(actor.get("state")), {})
		var clip_mirror: bool = bool(st_def.get("playback", {}).get("mirror", false))
		var var_mirror: bool = bool(actor.variables.get("MirrorEnabled", false)) if "variables" in actor else false
		mirror_active = clip_mirror or var_mirror
		if mirror_active:
			_apply_pose_mirror(rig)
	if _blend_duration > 0.0 and not _blend_from_pose.is_empty():
		var u := clampf(_blend_elapsed / _blend_duration, 0.0, 1.0)
		var alpha := 1.0 - (u * u * u * (u * (u * 6.0 - 15.0) + 10.0))
		for bi in _blend_from_pose:
			if bi >= 0 and bi < rig.get_bone_count():
				var cur_q: Quaternion = rig.get_bone_pose_rotation(bi).normalized()
				var src_q: Quaternion = _blend_from_pose[bi]
				if cur_q.dot(src_q) < 0.0:
					src_q = Quaternion(-src_q.x, -src_q.y, -src_q.z, -src_q.w)
				rig.set_bone_pose_rotation(bi, cur_q.slerp(src_q, alpha).normalized())
		for bi_p in _blend_from_pos:
			if bi_p >= 0 and bi_p < rig.get_bone_count():
				rig.set_bone_pose_position(bi_p, rig.get_bone_pose_position(bi_p).lerp(_blend_from_pos[bi_p], alpha))
		_blend_elapsed += delta
		if _blend_elapsed >= _blend_duration:
			clear_pose_blend()
	var actor_mode := str(actor.get("mode")) if ("mode" in actor) else ""
	var horiz_vel := Vector3(actor.velocity.x, 0.0, actor.velocity.z)
	var horiz_spd := horiz_vel.length()
	var cur_yaw := actor.global_basis.get_euler().y
	var yaw_rate := 0.0
	if _has_prev_yaw:
		var dyaw := angle_difference(_prev_yaw, cur_yaw)
		if absf(dyaw) <= 1.2:
			yaw_rate = dyaw / maxf(0.004, delta)
	_prev_yaw = cur_yaw
	_has_prev_yaw = true
	var dvel := horiz_vel - _prev_horiz_vel
	var horiz_acc := (dvel / maxf(0.004, delta)) if dvel.length() <= 8.0 else Vector3.ZERO
	_prev_horiz_vel = horiz_vel
	var dock_active := bool(actor.get("_dock_active")) if ("_dock_active" in actor) else false
	var turn_lean_on: bool = (bool(actor.variables.get("TurnLeanOn", true)) if ("variables" in actor and actor.variables.has("TurnLeanOn")) else true)
	var target_bank := 0.0
	var target_lean_pitch := 0.0
	var target_balance_dir := Vector3.UP
	if not quadruped_active and pelvis >= 0 and bank_weight > 0.01 and actor.is_on_floor() and not (actor_mode in ["climb", "recover", "roll", "ragdoll", "hang", "custom"]) and not dock_active and horiz_spd > 0.55 and turn_lean_on:
		var v_loc: Vector3 = actor.global_basis.inverse() * horiz_vel
		var v_fwd := -v_loc.z
		var a_loc: Vector3 = actor.global_basis.inverse() * horiz_acc
		var a_lat := clampf((-v_fwd * yaw_rate) * 0.85 + a_loc.x * 0.35, -9.5, 9.5)
		var world_centrip: Vector3 = actor.global_basis.x * a_lat
		target_balance_dir = (Vector3.UP + world_centrip / 9.81).normalized()
		target_bank = clampf(atan2(-a_lat, 9.81), -deg_to_rad(24.0), deg_to_rad(24.0)) * bank_weight
		var a_fwd := clampf(-a_loc.z, -6.0, 6.0)
		target_lean_pitch = clampf(atan2(a_fwd, 9.81) * 0.45, -deg_to_rad(10.0), deg_to_rad(10.0)) * bank_weight
	var bank_alpha := 1.0 - exp(-delta * 9.0)
	lean_bank_rad = lerpf(lean_bank_rad, target_bank, bank_alpha)
	lean_pitch_rad = lerpf(lean_pitch_rad, target_lean_pitch, bank_alpha)
	lean_balance_dir = lean_balance_dir.lerp(target_balance_dir, bank_alpha).normalized()
	if (absf(lean_bank_rad) > 0.002 or absf(lean_pitch_rad) > 0.002) and pelvis >= 0 and not quadruped_active:
		var q_pelvis_w := (Quaternion(actor.global_basis.z, lean_bank_rad * 0.55) * Quaternion(actor.global_basis.x, -lean_pitch_rad * 0.35)).normalized()
		var pg := rig.get_bone_global_pose(pelvis)
		var p_rot := (rig.global_basis.inverse() * Basis(q_pelvis_w) * rig.global_basis).orthonormalized()
		pg.basis = (p_rot * pg.basis).orthonormalized()
		pg.origin += rig.global_basis.inverse() * (-actor.global_basis.x * sin(lean_bank_rad) * 0.065)
		rig.set_bone_global_pose(pelvis, pg)
		if torso >= 0:
			var q_torso_w := (Quaternion(actor.global_basis.z, lean_bank_rad * 0.45) * Quaternion(actor.global_basis.x, -lean_pitch_rad * 0.65)).normalized()
			var tg := rig.get_bone_global_pose(torso)
			var t_rot := (rig.global_basis.inverse() * Basis(q_torso_w) * rig.global_basis).orthonormalized()
			tg.basis = (t_rot * tg.basis).orthonormalized()
			rig.set_bone_global_pose(torso, tg)
		if look_bone >= 0 and absf(lean_bank_rad) > 0.002:
			var q_head_w := Quaternion(actor.global_basis.z, -lean_bank_rad * 0.40).normalized()
			var hg := rig.get_bone_global_pose(look_bone)
			var h_rot := (rig.global_basis.inverse() * Basis(q_head_w) * rig.global_basis).orthonormalized()
			hg.basis = (h_rot * hg.basis).orthonormalized()
			rig.set_bone_global_pose(look_bone, hg)
	var foot_ik_enabled: bool = (bool(actor.variables.get("FootIkOn", true)) if ("variables" in actor and actor.variables.has("FootIkOn")) else true) and not (actor_mode in ["climb", "recover", "hang", "custom"])
	var alpha_ik := 1.0 - exp(-delta * 18.0)
	if not foot_ik_enabled:
		anchors.clear()
		drop = move_toward(drop, 0.0, delta * 8.0)
		for fi in feet:
			foot_pos_offset[fi] = lerpf(float(foot_pos_offset.get(fi, 0.0)), 0.0, alpha_ik)
			foot_rot_offset[fi] = (foot_rot_offset.get(fi, Quaternion.IDENTITY) as Quaternion).slerp(Quaternion.IDENTITY, alpha_ik).normalized()
	contacts = {}
	var targets := {}
	var eff_clears := {}
	var min_off := INF
	var max_off := -INF
	var space_ik := rig.get_world_3d().direct_space_state
	var excl_ik: Array[RID] = [actor.get_rid()]
	var actor_fwd := -actor.global_basis.z
	actor_fwd.y = 0.0
	actor_fwd = actor_fwd.normalized() if actor_fwd.length_squared() > 0.0001 else Vector3.FORWARD
	var max_tilt_rad := deg_to_rad(40.0)
	var ledge_drop_limit := 0.26
	for index in (feet if foot_ik_enabled else []):
		var eff_clear := maxf(clearance, float(foot_rest_heights.get(index, clearance)))
		eff_clears[index] = eff_clear
		var anim_ankle := rig.to_global(rig.get_bone_global_pose(index).origin)
		var anim_lift := maxf(0.0, anim_ankle.y - (actor.global_position.y + eff_clear))
		var hit_a := space_ik.intersect_ray(
			PhysicsRayQueryParameters3D.create(anim_ankle + Vector3.UP * 0.55, anim_ankle - Vector3.UP * 0.75, 1, excl_ik))
		var void_ledge: bool = (not hit_a or hit_a.normal.y < 0.55) and actor.is_on_floor()
		if (not hit_a or hit_a.normal.y < 0.55) and not void_ledge:
			anchors.erase(index)
			foot_pos_offset[index] = lerpf(float(foot_pos_offset.get(index, 0.0)), 0.0, alpha_ik)
			foot_rot_offset[index] = (foot_rot_offset.get(index, Quaternion.IDENTITY) as Quaternion).slerp(Quaternion.IDENTITY, alpha_ik).normalized()
			continue
		var is_ledge_drop: bool = void_ledge or (actor.is_on_floor() and (float(hit_a.position.y) < actor.global_position.y - ledge_drop_limit))
		var toe_idx: int = int(foot_toes.get(index, -1))
		var toe_pos: Vector3 = rig.to_global(rig.get_bone_global_pose(toe_idx).origin) if toe_idx >= 0 else (anim_ankle + actor_fwd * 0.14)
		var surf_y: float = (actor.global_position.y - 0.08) if void_ledge else (maxf(float(hit_a.position.y), actor.global_position.y - 0.10) if is_ledge_drop else float(hit_a.position.y))
		var surf_n: Vector3 = Vector3.UP if is_ledge_drop else (hit_a.normal as Vector3).normalized()
		if not is_ledge_drop:
			var hit_t := space_ik.intersect_ray(
				PhysicsRayQueryParameters3D.create(toe_pos + Vector3.UP * 0.55, toe_pos - Vector3.UP * 0.75, 1, excl_ik))
			if hit_t and hit_t.normal.y >= 0.55:
				var ht_y: float = float(hit_t.position.y)
				var ht_n: Vector3 = (hit_t.normal as Vector3).normalized()
				if absf(ht_y - surf_y) < 0.14 and ht_n.dot(surf_n) > 0.90:
					# Continuous slope: blend ankle+toe normals and prevent uphill toe dip
					surf_n = (surf_n + ht_n).normalized()
					surf_y = maxf(surf_y, ht_y - 0.015)
				elif ht_y > surf_y + 0.04 and ht_y <= surf_y + 0.36 and anim_lift > 0.015:
					# Stair running swing-foot nosing clearance (supports 1-step and 2-step climbs)
					surf_y = maxf(surf_y, ht_y + 0.025) if horiz_spd > 0.55 else lerpf(surf_y, ht_y, 0.5)
		var desired_y := surf_y + eff_clear + anim_lift
		var raw_off := clampf(desired_y - anim_ankle.y, -0.36, 0.36)
		var sm_off := lerpf(float(foot_pos_offset.get(index, 0.0)), raw_off, alpha_ik)
		foot_pos_offset[index] = sm_off
		if not is_ledge_drop:
			min_off = minf(min_off, sm_off)
			max_off = maxf(max_off, sm_off)
		var raw_tilt := Quaternion(Vector3.UP, surf_n).normalized()
		var tilt_ang := 2.0 * acos(clampf(absf(raw_tilt.w), 0.0, 1.0))
		var clamped_tilt := raw_tilt if tilt_ang <= max_tilt_rad else Quaternion.IDENTITY.slerp(raw_tilt, max_tilt_rad / maxf(0.0001, tilt_ang)).normalized()
		var sole_w := clampf(strength, 0.0, 1.0) * clampf(1.0 - anim_lift / 0.12, 0.0, 1.0)
		var sm_rot: Quaternion = (foot_rot_offset.get(index, Quaternion.IDENTITY) as Quaternion).slerp(
			Quaternion.IDENTITY.slerp(clamped_tilt, sole_w), alpha_ik).normalized()
		foot_rot_offset[index] = sm_rot
		if strength > 0.0:
			targets[index] = Vector3(anim_ankle.x, anim_ankle.y + sm_off * strength, anim_ankle.z)
		var depth: float = surf_y + eff_clear - anim_ankle.y
		var planted: bool = actor.is_on_floor() and anim_lift < 0.07 and not is_ledge_drop
		var tilt_deg := rad_to_deg(2.0 * acos(clampf(absf(sm_rot.w), 0.0, 1.0)))
		contacts[rig.get_bone_name(index)] = {
			"touch": planted,
			"ledge_clamped": is_ledge_drop,
			"before": anim_ankle,
			"after": anim_ankle,
			"normal": surf_n,
			"sole_tilt_deg": tilt_deg,
			"toe_dy_before": toe_pos.y - anim_ankle.y,
			"toe_dy_after": toe_pos.y - anim_ankle.y,
			"penetration": maxf(0.0, depth),
			"raw_depth": maxf(0.0, depth),
			"clearance": -depth,
		}
	# UE5/ALS biomechanics: drop pelvis to follow the lowest non-overhanging foot; keep upright while running
	if foot_ik_enabled and pelvis >= 0 and strength > 0.0 and is_finite(min_off):
		var max_drop := 0.14 if (horiz_spd > 2.2) else 0.34
		var lower_by := clampf(-min_off, 0.0, max_drop) if min_off < 0.0 else 0.0
		var lift_by := clampf(max_off - 0.34, 0.0, 0.18) if max_off > 0.34 else 0.0
		drop = lerpf(drop, (lower_by - lift_by) * strength, 1.0 - exp(-delta * 16.0))
		var eff_drop := drop * clampf(world_gain, 0.1, 1.5)
		var root := rig.get_bone_global_pose(pelvis)
		root.origin += rig.global_basis.inverse() * (Vector3.DOWN * eff_drop)
		rig.set_bone_global_pose(pelvis, root)
	for index in feet:
		var key := rig.get_bone_name(index)
		if not contacts.has(key): continue
		if targets.has(index): solve(rig, index, rig.to_local(targets[index]))
		var rq: Quaternion = foot_rot_offset.get(index, Quaternion.IDENTITY)
		if absf(rq.w) < 0.99999:
			var fg := rig.get_bone_global_pose(index)
			var loc_tilt := (rig.global_basis.inverse() * Basis(rq) * rig.global_basis).orthonormalized()
			fg.basis = (loc_tilt * fg.basis).orthonormalized()
			rig.set_bone_global_pose(index, fg)
		var result := rig.to_global(rig.get_bone_global_pose(index).origin)
		var toe_after_idx: int = int(foot_toes.get(index, -1))
		if toe_after_idx >= 0:
			var toe_after_pos := rig.to_global(rig.get_bone_global_pose(toe_after_idx).origin)
			contacts[key].toe_dy_after = toe_after_pos.y - result.y
		var eff_c := float(eff_clears.get(index, clearance))
		var check := space_ik.intersect_ray(
			PhysicsRayQueryParameters3D.create(result + Vector3.UP * 0.55, result - Vector3.UP * 0.75, 1, excl_ik))
		if not check:
			if bool(contacts[key].get("ledge_clamped", false)):
				contacts[key].penetration = 0.0
				contacts[key].after = result
			else:
				contacts.erase(key)
			continue
		contacts[key].penetration = maxf(0.0, float(check.position.y) + eff_c - result.y)
		contacts[key].after = result
	if torso>=0:
		# 임계 감쇠 회전 스프링, 가변 틱에서도 제한 각도로 복귀한다.
		var v := angular_speed+12.0*bend
		var decay := exp(-12.0*delta)
		bend = clampf((bend+v*delta)*decay,-0.55,0.55)
		angular_speed = (angular_speed-12.0*v*delta)*decay
		rig.set_bone_pose_rotation(torso,rig.get_bone_pose_rotation(torso)*Quaternion(Vector3.RIGHT,bend))
	# Multi-bone 3-axis partial-body hit-reaction damped harmonic springs
	if not hit_springs.is_empty():
		var hdt := minf(delta, 0.033)
		var settled := []
		for bi in hit_springs:
			if bi < 0 or bi >= rig.get_bone_count():
				settled.append(bi)
				continue
			var hs: Dictionary = hit_springs[bi]
			var rot_v: Vector3 = hs["rot"]
			var vel_v: Vector3 = hs["vel"]
			var freq_h: float = float(hs["freq"])
			var zeta_h: float = float(hs["zeta"])
			var max_r: float = float(hs["max_rad"])
			var acc_v: Vector3 = -(freq_h * freq_h) * rot_v - (2.0 * zeta_h * freq_h) * vel_v
			vel_v += acc_v * hdt
			rot_v = (rot_v + vel_v * hdt).limit_length(max_r)
			hs["rot"] = rot_v
			hs["vel"] = vel_v
			var rlen := rot_v.length()
			if rlen > 0.0005:
				rig.set_bone_pose_rotation(bi, (rig.get_bone_pose_rotation(bi) * Quaternion(rot_v / rlen, rlen)).normalized())
			if rlen < 0.002 and vel_v.length() < 0.01:
				settled.append(bi)
		for sbi in settled:
			hit_springs.erase(sbi)
		hit_reaction_active = not hit_springs.is_empty()
	if look_bone >= 0 and aim_weight > 0.0 and "variables" in actor:
		var vx: float = float(actor.variables.get(aim_x_var, 0.0)) if aim_x_var != "" else 0.0
		var vy: float = float(actor.variables.get(aim_y_var, 0.0)) if aim_y_var != "" else 0.0
		var vspec_x: Dictionary = actor.graph.get("variables", {}).get(aim_x_var, {})
		var vspec_y: Dictionary = actor.graph.get("variables", {}).get(aim_y_var, {})
		var max_spec_x: float = float(vspec_x.get("max", 1.0))
		var max_spec_y: float = float(vspec_y.get("max", 1.0))
		var raw_yaw_deg: float = vx if max_spec_x > 2.0 else vx * aim_max_yaw
		var raw_pitch_deg: float = vy if max_spec_y > 2.0 else vy * aim_max_pitch
		var in_limit_cone: bool = absf(raw_yaw_deg) <= aim_max_yaw + 0.01 and absf(raw_pitch_deg) <= aim_max_pitch + 0.01
		if actor.variables.has("LookAtIsInLimitCone") and actor.has_method("set_variable"):
			actor.set_variable("LookAtIsInLimitCone", in_limit_cone)
		var look_enabled: bool = bool(actor.variables.get("LookAtOn", true)) if actor.variables.has("LookAtOn") else true
		var eff_weight: float = aim_weight if look_enabled else 0.0
		var target_yaw: float = clampf(deg_to_rad(raw_yaw_deg), -deg_to_rad(aim_max_yaw), deg_to_rad(aim_max_yaw))
		var target_pitch: float = clampf(deg_to_rad(raw_pitch_deg), -deg_to_rad(aim_max_pitch), deg_to_rad(aim_max_pitch))
		var t_alpha: float = 1.0 - exp(-10.0 * delta)
		look_yaw = lerpf(look_yaw, target_yaw * eff_weight, t_alpha)
		look_pitch = lerpf(look_pitch, target_pitch * eff_weight, t_alpha)
		if spine_bone >= 0:
			var sq := Quaternion(Vector3.UP, look_yaw * 0.4) * Quaternion(Vector3.RIGHT, look_pitch * 0.4)
			rig.set_bone_pose_rotation(spine_bone, rig.get_bone_pose_rotation(spine_bone) * sq)
			var lq := Quaternion(Vector3.UP, look_yaw * 0.6) * Quaternion(Vector3.RIGHT, look_pitch * 0.6)
			rig.set_bone_pose_rotation(look_bone, rig.get_bone_pose_rotation(look_bone) * lq)
		else:
			var lq := Quaternion(Vector3.UP, look_yaw) * Quaternion(Vector3.RIGHT, look_pitch)
			rig.set_bone_pose_rotation(look_bone, rig.get_bone_pose_rotation(look_bone) * lq)

	# Hand IK Controls Modifier (2-bone arm solver driven by HandIkOn & target variables)
	hand_targets.clear()
	hand_ik_active = false
	var hik_on: bool = (bool(actor.variables.get("HandIkOn", true)) if ("variables" in actor and actor.variables.has("HandIkOn")) else true) and (hand_left >= 0 or hand_right >= 0)
	var hik_w: float = float(actor.variables.get("HandIkWeight", hand_weight)) if ("variables" in actor and actor.variables.has("HandIkWeight")) else hand_weight
	if hik_on and hik_w > 0.01:
		hand_ik_active = true
		var vars_d: Dictionary = actor.variables if "variables" in actor else {}
		for hpair in [[hand_left, "LeftHand", Vector3(-0.32, 1.15, -0.45)], [hand_right, "RightHand", Vector3(0.32, 1.15, -0.45)]]:
			var hidx: int = int(hpair[0])
			if hidx < 0: continue
			var pfx: String = str(hpair[1])
			var dpos: Vector3 = hpair[2]
			var has_custom: bool = vars_d.has(pfx + "TargetX") or vars_d.has(pfx + "TargetY") or vars_d.has(pfx + "TargetZ")
			var tx: float = float(vars_d.get(pfx + "TargetX", dpos.x))
			var ty: float = float(vars_d.get(pfx + "TargetY", dpos.y))
			var tz: float = float(vars_d.get(pfx + "TargetZ", dpos.z))
			if not has_custom and actor.is_inside_tree():
				var cur_local: Vector3 = rig.get_bone_global_pose(hidx).origin
				tx = cur_local.x
				ty = cur_local.y + 0.08 * sin(float(actor.tick) * 0.08)
				tz = cur_local.z - 0.12
			var local_goal := Vector3(tx, ty, tz)
			var cur_pos: Vector3 = rig.get_bone_global_pose(hidx).origin
			if cur_pos.distance_squared_to(local_goal) > 0.00001:
				solve(rig, hidx, cur_pos.lerp(local_goal, clampf(hik_w, 0.0, 1.0)))
			hand_targets[pfx] = rig.to_global(rig.get_bone_global_pose(hidx).origin)

	# Twist Modifier (distributed axial twist on forearm / spine)
	if twist_bone >= 0 and "variables" in actor:
		var tw_ang: float = float(actor.variables.get("TwistAngle", 0.0))
		if absf(tw_ang) > 0.001:
			var t_q := Quaternion(Vector3.UP, deg_to_rad(clampf(tw_ang, -90.0, 90.0)))
			rig.set_bone_pose_rotation(twist_bone, rig.get_bone_pose_rotation(twist_bone) * t_q)

	# Jiggler Modifier (damped secondary spring motion on ponytail / cape / tail)
	var accel_vec := (actor.velocity - _last_actor_vel) / maxf(0.001, delta)
	_last_actor_vel = actor.velocity
	jiggler_active = false
	if not jiggler_bones.is_empty():
		var jig_en: bool = bool(actor.variables.get("JigglerEnabled", true)) if ("variables" in actor and actor.variables.has("JigglerEnabled")) else true
		if jig_en:
			jiggler_active = true
			var drive := rig.global_basis.inverse() * (-accel_vec.limit_length(18.0) * 0.015)
			for ji in jiggler_bones.size():
				var jb_idx := jiggler_bones[ji]
				var jv := jiggler_vels[ji] + drive * delta * 8.0
				jv *= exp(-delta * 5.0)
				jiggler_vels[ji] = jv
				var jq := Quaternion(Vector3.RIGHT, clampf(jv.z, -0.35, 0.35)) * Quaternion(Vector3.FORWARD, clampf(jv.x, -0.35, 0.35))
				rig.set_bone_pose_rotation(jb_idx, rig.get_bone_pose_rotation(jb_idx) * jq)

	# Quadruped Slope Align (tilt Pelvis/Root to match ground normal)
	if quadruped_active and slope_align and pelvis >= 0 and actor.is_on_floor():
		var qhit := rig.get_world_3d().direct_space_state.intersect_ray(
			PhysicsRayQueryParameters3D.create(actor.global_position + Vector3.UP * 0.6, actor.global_position - Vector3.UP * 0.8, 1, [actor.get_rid()]))
		if qhit and qhit.normal.y > 0.45:
			var local_n: Vector3 = (rig.global_basis.inverse() * qhit.normal).normalized()
			var pitch_a: float = clampf(atan2(local_n.z, local_n.y), -0.35, 0.35) * world_gain
			var roll_a: float = clampf(atan2(-local_n.x, local_n.y), -0.35, 0.35) * world_gain
			var sq_align := Quaternion(Vector3.RIGHT, pitch_a) * Quaternion(Vector3.FORWARD, roll_a)
			rig.set_bone_pose_rotation(pelvis, rig.get_bone_pose_rotation(pelvis) * sq_align)

	if capture:
		pose = PackedFloat32Array()
		for i in rig.get_bone_count():
			var p := rig.get_bone_pose_position(i)
			var q := rig.get_bone_pose_rotation(i)
			pose.append_array([p.x,p.y,p.z,q.x,q.y,q.z,q.w])

func solve(rig: Skeleton3D,foot: int,goal: Vector3):
	var knee := rig.get_bone_parent(foot)
	if knee<0: return
	var hip := rig.get_bone_parent(knee)
	if hip<0: return
	var top := rig.get_bone_global_pose(hip)
	var mid := rig.get_bone_global_pose(knee)
	var end := rig.get_bone_global_pose(foot)
	var upper := top.origin.distance_to(mid.origin)
	var lower := mid.origin.distance_to(end.origin)
	var axis := goal-top.origin
	var span := axis.length()
	if minf(upper,lower)<0.001 or span<0.001: return
	axis /= span
	var distance := clampf(span,absf(upper-lower)+0.0001,upper+lower-0.0001)
	var original := end.origin-top.origin
	if original.length_squared()<0.000001: return
	var forward := (mid.origin-top.origin).slide(original.normalized()).slide(axis)
	if forward.length_squared()<0.000001:
		forward = (rig.global_basis.inverse()*(-actor.global_basis.z)).slide(axis)
	if forward.length_squared()<0.000001: return
	var along := (upper*upper+distance*distance-lower*lower)/(2*distance)
	var pivot := top.origin+axis*along+forward.normalized()*sqrt(maxf(0,upper*upper-along*along))
	var weight := clampf(1.0-absf(distance-span)/(0.2*(upper+lower)),0,1)
	top.basis = Basis(Quaternion((mid.origin-top.origin).normalized(),(pivot-top.origin).normalized()).slerp(Quaternion.IDENTITY,1-weight))*top.basis
	rig.set_bone_global_pose(hip,top)
	mid = rig.get_bone_global_pose(knee)
	var tip := rig.get_bone_global_pose(foot).origin
	var desired := top.origin+axis*distance-mid.origin
	if desired.length_squared()<0.000001: return
	mid.basis = Basis(Quaternion((tip-mid.origin).normalized(),desired.normalized()).slerp(Quaternion.IDENTITY,1-weight))*mid.basis
	rig.set_bone_global_pose(knee,mid)
	end.origin = rig.get_bone_global_pose(foot).origin
	rig.set_bone_global_pose(foot,end)
