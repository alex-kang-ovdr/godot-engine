extends Node3D

const Avatar = preload("avatar.gd")
const Body = preload("full_body.gd")
const MotionGraph = preload("motion_graph.gd")
const SbMotion = preload("sb_motion.gd")

var role := "eve"
var facing := 1.0
var facing_yaw := PI * 0.5
var avatar := Avatar.new()
var body := Body.new()
var sword := Node3D.new()
var slash_fx := MeshInstance3D.new()
var graph := MotionGraph.new()

var hp := 100.0
var trail_hp := 100.0
var posture := 100.0
var stamina := 100.0
var guard_lock_timer := 0.0
var parry_timer := 0.0
var sidestep_punish_timer := 0.0
var combo_count := 0
var combo_timer := 0.0
var swing_token := 0
var last_hit_token := -1
var push_vel := 0.0
var push_vel_xz := Vector2.ZERO
var nm_age := 10.0
var nm_peak_delta := 0.0
var _last_state := "Idle"
var _was_sidestep := false
var _last_pts: Dictionary = {}
var _prev_guard_held := false
var sword_local_offset := Transform3D.IDENTITY

# AI state
var _ai_cooldown := 0.35
var _ai_move := 0.0
var _ai_guard := false
var _ai_guard_timer := 0.0
var _ai_rng := RandomNumberGenerator.new()

func setup(char_role: String, start_facing: float, motions: SbMotion, start_x: float) -> bool:
	role = char_role
	facing = start_facing
	position = Vector3(start_x, 0.0, 0.0)
	_ai_rng.seed = 4201 if char_role == "eve" else 7337
	add_child(body)
	add_child(avatar)
	var ok: bool = avatar.load_skin(char_role)
	if not ok:
		push_error("VersusFighter failed to load skin: " + char_role)
		return false
	graph.setup(char_role, motions, avatar)
	_build_sword()
	reset_match(start_x, start_facing)
	return true

func _build_sword() -> void:
	var blade_col := Color("c8f4f8") if role == "eve" else Color("2a3240")
	var trim_col := Color("72e0a8") if role == "eve" else Color("f2a93b")
	var hilt_col := Color("18262e") if role == "eve" else Color("1d191c")
	var emit_e := 0.28 if role == "eve" else 0.14
	var steel := StandardMaterial3D.new()
	steel.albedo_color = blade_col
	steel.metallic = 0.85
	steel.roughness = 0.28
	steel.emission_enabled = true
	steel.emission = blade_col if role == "eve" else trim_col
	steel.emission_energy_multiplier = emit_e
	var trim := StandardMaterial3D.new()
	trim.albedo_color = trim_col
	trim.metallic = 0.78
	trim.roughness = 0.35
	var cloth := StandardMaterial3D.new()
	cloth.albedo_color = hilt_col
	cloth.roughness = 0.78

	var parts := [
		[Vector3(0.026, 0.25, 0.030), Vector3(0.0, -0.060, 0.0), cloth, 1.0],
		[Vector3(0.032, 0.022, 0.036), Vector3(0.0, -0.194, 0.0), trim, 1.0],
		[Vector3(0.092, 0.016, 0.062), Vector3(0.0, 0.072, 0.0), trim, 0.90],
		[Vector3(0.034, 0.028, 0.018), Vector3(0.0, 0.094, 0.0), trim, 0.92],
		[Vector3(0.038, 0.88, 0.012), Vector3(0.0, 0.548, 0.0), steel, 0.62],
		[Vector3(0.024, 0.11, 0.009), Vector3(0.0, 1.043, 0.0), steel, 0.0],
	]
	for p in parts:
		var mi := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		var sz: Vector3 = p[0]
		cyl.radial_segments = 8
		cyl.height = sz.y
		cyl.bottom_radius = sz.x * 0.5
		cyl.top_radius = cyl.bottom_radius * float(p[3])
		mi.mesh = cyl
		mi.scale.z = sz.z / sz.x
		mi.material_override = p[2]
		mi.position = p[1]
		sword.add_child(mi)

	# Glowing slash trail sleeve active during hitbox frames.
	var fx_mat := StandardMaterial3D.new()
	fx_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fx_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fx_mat.albedo_color = Color(0.34, 0.96, 0.85, 0.36) if role == "eve" else Color(1.0, 0.64, 0.22, 0.36)
	var fx_mesh := BoxMesh.new()
	fx_mesh.size = Vector3(0.085, 0.88, 0.010)
	slash_fx.mesh = fx_mesh
	slash_fx.material_override = fx_mat
	slash_fx.position = Vector3(0.035, 0.56, 0.0)
	slash_fx.visible = false
	sword.add_child(slash_fx)
	sword.top_level = true
	add_child(sword)

func reset_match(start_x: float, start_facing: float) -> void:
	position = Vector3(start_x, 0.0, 0.0)
	facing = start_facing
	facing_yaw = start_facing * PI * 0.5
	hp = 100.0
	trail_hp = 100.0
	posture = 100.0
	stamina = 100.0
	guard_lock_timer = 0.0
	parry_timer = 0.0
	sidestep_punish_timer = 0.0
	combo_count = 0
	combo_timer = 0.0
	swing_token = 0
	last_hit_token = -1
	push_vel = 0.0
	push_vel_xz = Vector2.ZERO
	nm_age = 10.0
	nm_peak_delta = 0.0
	_prev_guard_held = false
	_was_sidestep = false
	_ai_cooldown = 0.30
	_ai_move = 0.0
	_ai_guard = false
	_ai_guard_timer = 0.0
	_last_state = "Idle"
	graph.reset()
	avatar.reset_pose()
	if avatar.hair:
		avatar.hair.reset_state()
	var step0: Dictionary = graph.step(0.0, 0.0, false, false, stamina)
	_last_pts = avatar.apply_animation_pose(step0.pose, facing, facing_yaw)
	body.setup(_world_pts(_last_pts))
	for part in body.parts.values():
		part.freeze = false
	_sync_sword(false)

func _world_pts(pts: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k in pts:
		out[k] = to_global(pts[k])
	return out

func _sync_sword(active_fx: bool) -> void:
	sword.global_transform = avatar.weapon_transform() * sword_local_offset
	slash_fx.visible = active_fx

func blade_segment() -> Array[Vector3]:
	var tf: Transform3D = sword.global_transform
	return [tf * Vector3(0.0, 0.09, 0.0), tf * Vector3(0.0, 1.10, 0.0)]

func world_center() -> Vector3:
	return global_position + Vector3(0.0, 1.05, 0.0)

func camera_core_points() -> PackedVector3Array:
	var foot := Vector3(global_position.x, 0.08, global_position.z)
	var pelvis: Vector3 = to_global(_last_pts["LowerTorso"]) if _last_pts.has("LowerTorso") else (global_position + Vector3(0.0, 0.95, 0.0))
	var head: Vector3 = to_global(_last_pts["Head"]) if _last_pts.has("Head") else (global_position + Vector3(0.0, 1.55, 0.0))
	return PackedVector3Array([foot, pelvis, head])

func world_skeleton_bounds() -> AABB:
	var keys := ["LowerTorso", "UpperTorso02", "Head", "Crown", "LeftFoot", "RightFoot"]
	var have := false
	var box := AABB()
	for k in keys:
		if _last_pts.has(k):
			var wp: Vector3 = to_global(_last_pts[k])
			if not have:
				box = AABB(wp, Vector3.ZERO)
				have = true
			else:
				box = box.expand(wp)
	if not have:
		box = AABB(global_position, Vector3(0.5, 1.75, 0.5))
	box.position -= Vector3(0.42, 0.16, 0.42)
	box.size += Vector3(0.84, 0.32, 0.84)
	return box

func step_fighter(dt: float, inp: Dictionary, nm_enabled: bool, opp_pos: Vector3) -> Dictionary:
	var move_world: float = float(inp.get("move_x", 0.0))
	var guard_held: bool = bool(inp.get("guard", false))
	var light_p: bool = bool(inp.get("light", false))
	var heavy_p: bool = bool(inp.get("heavy", false))
	var evade_p: bool = bool(inp.get("evade", false))
	var ss: int = int(inp.get("sidestep", 0))

	# 3D combat-axis tracking yaw toward opponent while in neutral/locomotion.
	var to_opp := Vector2(opp_pos.x - position.x, opp_pos.z - position.z)
	if graph.is_neutral() and to_opp.length() > 0.12:
		if absf(to_opp.x) > 0.06:
			facing = 1.0 if to_opp.x >= 0.0 else -1.0
		var target_yaw: float = atan2(to_opp.x, to_opp.y)
		facing_yaw = lerp_angle(facing_yaw, target_yaw, clampf(dt * 14.0, 0.0, 1.0))

	var move_rel: float = move_world * facing

	# Timers & regen.
	if guard_lock_timer > 0.0:
		guard_lock_timer = maxf(0.0, guard_lock_timer - dt)
	if parry_timer > 0.0:
		parry_timer = maxf(0.0, parry_timer - dt)
	if sidestep_punish_timer > 0.0:
		sidestep_punish_timer = maxf(0.0, sidestep_punish_timer - dt)
	if combo_timer > 0.0:
		combo_timer = maxf(0.0, combo_timer - dt)
		if combo_timer <= 0.0:
			combo_count = 0
	if hp < trail_hp:
		trail_hp = maxf(hp, trail_hp - dt * 38.0)
	if graph.state != "GuardHold" and graph.state != "Groggy" and not graph.is_attacking():
		posture = minf(100.0, posture + dt * 16.0)
	if not graph.is_attacking() and graph.state not in ["EvadeFwd", "EvadeBack", "SidestepIn", "SidestepOut"]:
		stamina = minf(100.0, stamina + dt * 28.0)

	# Detect fresh guard press -> activate Just Parry window!
	if guard_held and not _prev_guard_held and guard_lock_timer <= 0.0 and graph.is_neutral():
		parry_timer = float(graph.tuning.parry_window)
	_prev_guard_held = guard_held

	# Queue buffered actions into Motion Graph.
	if ss < 0:
		graph.queue_input("sidestep_in")
	elif ss > 0:
		graph.queue_input("sidestep_out")
	elif light_p:
		graph.queue_input("light")
	elif heavy_p:
		graph.queue_input("heavy")
	elif evade_p:
		graph.queue_input("evade_back" if move_rel < -0.2 else "evade_fwd")

	var res: Dictionary = graph.step(dt, move_rel, guard_held, guard_lock_timer > 0.0, stamina)
	var cur_state: String = str(res.state)
	if cur_state != _last_state:
		var nd: Dictionary = graph.nodes.get(cur_state, {})
		var cost: float = float(nd.get("stamina_cost", 0.0))
		if cost > 0.0:
			stamina = maxf(0.0, stamina - cost)
		if bool(nd.get("attack", false)):
			swing_token += 1
			if _was_sidestep:
				sidestep_punish_timer = 0.45
		_was_sidestep = cur_state in ["SidestepIn", "SidestepOut"]
		_last_state = cur_state

	# Integrate 3D combat-axis XZ root motion + lateral sidestep + pushback velocity.
	var fwd_xz := Vector2(sin(facing_yaw), cos(facing_yaw))
	var side_xz := Vector2(-fwd_xz.y, fwd_xz.x) * (1.0 if facing >= 0.0 else -1.0)
	position.x += fwd_xz.x * float(res.root_dx) + side_xz.x * float(res.side_dz) + push_vel_xz.x * dt
	position.z += fwd_xz.y * float(res.root_dx) + side_xz.y * float(res.side_dz) + push_vel_xz.y * dt
	push_vel_xz = push_vel_xz.move_toward(Vector2.ZERO, dt * 8.5)
	push_vel = push_vel_xz.x
	position.x = clampf(position.x, -3.4, 3.4)
	position.z = clampf(position.z, -1.05, 1.05)

	var pose_dict: Dictionary = res.pose
	if not pose_dict.is_empty():
		_last_pts = avatar.apply_animation_pose(pose_dict, facing, facing_yaw)

	# Active ragdoll NM 16-body tracking & layered impulse reaction.
	if not _last_pts.is_empty() and not body.parts.is_empty():
		var wpts: Dictionary = _world_pts(_last_pts)
		if nm_enabled:
			body.drive(wpts, dt)
			nm_age += dt
			var nm_w: float = 0.72 * (1.0 - smoothstep(0.16, 0.56, nm_age))
			if nm_w > 0.001:
				var sim_w: Dictionary = body.output()
				var pel_d: float = (sim_w.UpperTorso02 as Vector3).distance_to(wpts.UpperTorso02)
				nm_peak_delta = maxf(nm_peak_delta, pel_d)
				avatar.apply_nm_blend(_last_pts, sim_w, nm_w)
		else:
			body.reset_pose(wpts)

	# Ground-clearance clamp so NM crouch/recoil impulses never sink boots below Y=0.
	if avatar.rig and avatar.bones.has("LeftFoot") and avatar.bones.has("RightFoot") and avatar._root_idx >= 0 and graph.state != "KnockDown":
		var lf_y: float = avatar.rig.get_bone_global_pose(avatar.bones["LeftFoot"]).origin.y * avatar.unit
		var rf_y: float = avatar.rig.get_bone_global_pose(avatar.bones["RightFoot"]).origin.y * avatar.unit
		var min_fy: float = minf(lf_y, rf_y)
		var min_allowed: float = avatar.ankle_height() - 0.015
		if min_fy < min_allowed:
			var lift: float = (min_allowed - min_fy) / maxf(0.01, avatar.unit)
			var rp: Vector3 = avatar.rig.get_bone_pose_position(avatar._root_idx)
			avatar.rig.set_bone_pose_position(avatar._root_idx, rp + Vector3(0.0, lift, 0.0))

	_sync_sword(bool(res.active_hitbox))
	if avatar.hair and avatar.rig and avatar.bones.has("Head"):
		var hw: Transform3D = avatar.rig.global_transform * avatar.rig.get_bone_global_pose(avatar.bones.Head)
		avatar.hair.tick(hw, dt)

	return res

func apply_hit(atk_node: Dictionary, atk_dir_xz: Vector2, is_guarding: bool, is_just_parry: bool, is_evading: bool, is_sidestep := false, dmg_mult := 1.0) -> String:
	if graph.state == "KnockDown":
		return "DEAD"
	if is_sidestep and not bool(atk_node.get("tracking", true)):
		sidestep_punish_timer = 0.50
		return "SIDESTEP"
	if is_evading:
		return "EVADE"
	var dir_n: Vector2 = atk_dir_xz.normalized() if atk_dir_xz.length_squared() > 1e-6 else Vector2(1.0, 0.0)
	if is_just_parry:
		parry_timer = 0.0
		posture = minf(100.0, posture + 18.0)
		graph.transition_to("JustParry", true)
		nm_age = 0.0
		body.hit(Vector3(dir_n.x * 0.4, 0.2, dir_n.y * 0.4), 0.35)
		return "JUST_PARRY"

	var dmg: float = float(atk_node.get("dmg", 10.0)) * dmg_mult
	var p_dmg: float = float(atk_node.get("posture", 16.0))
	var lvl: String = str(atk_node.get("level", "light"))
	var push: float = float(atk_node.get("push", 0.25))

	if is_guarding and guard_lock_timer <= 0.0:
		posture -= p_dmg
		# Exact 8% Over Smash chip damage on guard!
		hp = maxf(0.0, hp - dmg * 0.08)
		nm_age = 0.0
		if posture <= 0.0:
			posture = 0.0
			guard_lock_timer = 1.0
			hp = maxf(0.0, hp - dmg * 0.22)
			push_vel_xz = dir_n * 3.1
			push_vel = push_vel_xz.x
			graph.transition_to("Groggy", true)
			body.hit(Vector3(dir_n.x, 0.15, dir_n.y + 0.12), 1.45)
			if hp <= 0.0:
				graph.transition_to("KnockDown", true)
				return "KO"
			return "GUARD_BREAK"
		push_vel_xz = dir_n * (1.05 + push * 0.9)
		push_vel = push_vel_xz.x
		graph.transition_to("GuardHit", true)
		body.hit(Vector3(dir_n.x, 0.1, dir_n.y + 0.08), 0.50)
		return "GUARD"

	# Direct hit!
	hp = maxf(0.0, hp - dmg)
	posture = maxf(0.0, posture - p_dmg * 0.45)
	nm_age = 0.0
	push_vel_xz = dir_n * (1.5 + push * 2.2)
	push_vel = push_vel_xz.x
	if hp <= 0.0:
		graph.transition_to("KnockDown", true)
		body.hit(Vector3(dir_n.x, 0.25, dir_n.y + 0.15), 1.55)
		return "KO"
	if lvl in ["heavy", "counter"]:
		graph.transition_to("HitHeavy", true)
		body.hit(Vector3(dir_n.x, 0.2, dir_n.y + 0.12), 1.25)
	else:
		graph.transition_to("HitLight", true)
		body.hit(Vector3(dir_n.x, 0.12, dir_n.y + 0.08), 0.85)
	return "HIT"

func apply_parry_stagger(dir_away_xz: Vector2) -> void:
	var dir_n: Vector2 = dir_away_xz.normalized() if dir_away_xz.length_squared() > 1e-6 else Vector2(-1.0, 0.0)
	graph.transition_to("ParryStagger", true)
	push_vel_xz = dir_n * 1.9
	push_vel = push_vel_xz.x
	nm_age = 0.0
	body.hit(Vector3(dir_n.x, 0.18, dir_n.y - 0.10), 1.05)

func compute_ai_input(opp: Node3D, dt: float) -> Dictionary:
	var out := {"move_x": 0.0, "guard": false, "light": false, "heavy": false, "evade": false, "sidestep": 0}
	if hp <= 0.0 or opp.hp <= 0.0 or graph.state == "KnockDown" or graph.is_in_reaction():
		return out
	var delta_xz := Vector2(opp.position.x - position.x, opp.position.z - position.z)
	var dist: float = delta_xz.length()
	var dir_to: float = 1.0 if delta_xz.x >= 0.0 else -1.0

	_ai_cooldown = maxf(0.0, _ai_cooldown - dt)
	if _ai_guard_timer > 0.0:
		_ai_guard_timer = maxf(0.0, _ai_guard_timer - dt)
		out.guard = true
		return out

	# Instant Parry Counter if AI landed a Just Parry!
	if graph.state == "JustParry":
		out.heavy = true
		return out

	# Immediate Side Punish after successful sidestep dodge!
	if graph.state in ["SidestepIn", "SidestepOut"] and bool(graph.phase_info().can_cancel) and dist < 2.6:
		out.heavy = (_ai_rng.randf() < 0.45)
		out.light = not out.heavy
		_ai_cooldown = 0.30
		return out

	# Defend incoming swings if in reach (with Tekken-style 3D sidestep vs linear attacks!).
	var opp_info: Dictionary = opp.graph.phase_info()
	var opp_node: Dictionary = opp.graph.current_node()
	if opp.graph.is_attacking() and dist < 2.60 and (opp_info.phase == "STARTUP" or opp_info.phase == "ACTIVE"):
		if _ai_cooldown <= 0.05:
			var roll: float = _ai_rng.randf()
			if not bool(opp_node.get("tracking", true)) and roll < 0.24 and stamina >= 14.0:
				out.sidestep = -1 if position.z >= 0.0 else 1
				_ai_cooldown = 0.48
				return out
			elif roll < 0.44 and guard_lock_timer <= 0.0:
				out.guard = true
				_ai_guard_timer = 0.22
				_ai_cooldown = 0.38
				return out
			elif roll < 0.70 and guard_lock_timer <= 0.0:
				out.guard = true
				_ai_guard_timer = 0.42
				_ai_cooldown = 0.50
				return out
			elif roll < 0.82 and stamina >= 18.0:
				out.evade = true
				out.move_x = -dir_to
				_ai_cooldown = 0.55
				return out

	# Punish Groggy / ParryStagger aggressively!
	if opp.graph.state in ["Groggy", "ParryStagger"]:
		if dist > 1.75:
			out.move_x = dir_to
		elif _ai_cooldown <= 0.0:
			out.heavy = true
			_ai_cooldown = 0.48
		return out

	# Continue active combo chain.
	if graph.is_attacking() and bool(opp.hp > 0.0):
		var my_info: Dictionary = graph.phase_info()
		if bool(my_info.can_cancel) and dist < 2.45 and _ai_rng.randf() < 0.65:
			if graph.state == "Light2" and _ai_rng.randf() < 0.40:
				out.heavy = true
			else:
				out.light = true
			_ai_cooldown = 0.28
		return out

	# Neutral spacing & offense.
	if dist > 2.05:
		out.move_x = dir_to
		if dist > 3.2 and _ai_cooldown <= 0.0 and _ai_rng.randf() < 0.04 and stamina >= 22.0:
			out.evade = true
			_ai_cooldown = 0.60
	elif dist < 1.15:
		out.move_x = -dir_to
	elif _ai_cooldown <= 0.0:
		var pick: float = _ai_rng.randf()
		if pick < 0.48:
			out.light = true
			_ai_cooldown = _ai_rng.randf_range(0.32, 0.52)
		elif pick < 0.72:
			out.heavy = true
			_ai_cooldown = _ai_rng.randf_range(0.55, 0.80)
		elif pick < 0.84:
			out.guard = true
			_ai_guard_timer = _ai_rng.randf_range(0.25, 0.45)
			_ai_cooldown = 0.50
		else:
			_ai_move = dir_to * (1.0 if _ai_rng.randf() < 0.6 else -1.0)
			out.move_x = _ai_move
			_ai_cooldown = _ai_rng.randf_range(0.25, 0.42)
	else:
		out.move_x = _ai_move * 0.5
	return out

func _exit_tree() -> void:
	pass
