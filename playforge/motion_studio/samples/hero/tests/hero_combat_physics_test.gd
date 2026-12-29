extends SceneTree

# Comprehensive end-to-end test for Hero Combat Demo (incl. OVDR Combat v2 Guard & 3-Hit Launch):
#   1) v6 SSOT & cooked assets (110 clips incl. Hero_Guard, Hero_HitReact, Hero_AirRecoil)
#   2) GuardIdle entry & finite skeleton quaternions
#   3) OVDR 3-Hit Stagger -> Launch Combo ("3단 피격 띄우기"):
#        - Hit 1 -> NMGuardPush (partial Spine2, 7 dyn + 1 kin, 0.24m slide, planted feet, upper tilt >= 5°)
#        - Hit 2 -> NMHitReact (partial Spine2, 0.42m slide, planted feet, upper tilt >= 8°)
#        - Hit 3 -> NMAirHitReact (full-body 2-group Powered air launch >= 2.0m) -> AirAttack juggle -> AirSlam / Ragdoll
#   4) Hit-3 SpinKickYaw ragdoll profile + explicit NMStagger (NM.ActiveBalance)
#   5) 4-Direction Fallen Pose Matching & Dedicated Get-Up Clips (Front, Back, Left, Right at arbitrary yaws)

const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
const ModCodec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")
const Builder := preload("res://addons/motion_studio/map_builder.gd")

var _nm_provider: Node
var _active_world: Node3D

func _initialize() -> void:
	run.call_deferred()

func fail(msg: String) -> void:
	printerr("FAIL: ", msg)
	if is_instance_valid(_active_world):
		for ch in _active_world.get_children():
			if ch.has_method("stop"):
				ch.stop()
		_active_world.free()
		_active_world = null
	if is_instance_valid(_nm_provider):
		_nm_provider.free()
		_nm_provider = null
	quit(1)

func check(cond: bool, msg: String) -> bool:
	if not cond:
		fail(msg)
		return false
	return true

func step_physics(n: int) -> void:
	for _i in n:
		await physics_frame

func _max_quat_deviation(skel: Skeleton3D) -> float:
	var m := 0.0
	for i in skel.get_bone_count():
		var q := skel.get_bone_pose_rotation(i)
		if not q.is_finite():
			return 999.0
		m = maxf(m, absf(q.length() - 1.0))
	return m

func _skel_of(actor: Node) -> Skeleton3D:
	var s := actor.find_children("*", "Skeleton3D", true, false)
	return s[0] as Skeleton3D if not s.is_empty() else null

func _bone_world_pos(actor: Node, bone_name: String) -> Vector3:
	var sk := _skel_of(actor)
	if not is_instance_valid(sk):
		return (actor as Node3D).global_position
	var bi := sk.find_bone(bone_name)
	if bi < 0:
		return (actor as Node3D).global_position
	return sk.global_transform * sk.get_bone_global_pose(bi).origin

func _pelvis_world(actor: CharacterBody3D) -> Transform3D:
	if ("physical" in actor) and actor.physical != null and is_instance_valid(actor.physical.anchor):
		var a_xf: Transform3D = actor.physical.anchor.global_transform
		var off: Transform3D = actor.physical.offsets.get("Pelvis", Transform3D.IDENTITY)
		return a_xf * off
	var sk := _skel_of(actor)
	if is_instance_valid(sk):
		var pi := sk.find_bone("Pelvis")
		if pi >= 0:
			return sk.global_transform * sk.get_bone_global_pose(pi)
	return actor.global_transform

func _upper_tilt_deg(actor: CharacterBody3D, ref_vec: Vector3) -> float:
	var cur := (_bone_world_pos(actor, "Ribcage") - _bone_world_pos(actor, "Pelvis")).normalized()
	return rad_to_deg(ref_vec.normalized().angle_to(cur))

func _spawn_v6_actor(world: Node3D, char_path: String, node_name: String, pos: Vector3, yaw_rad: float):
	var b := Builder.new()
	var res := b.load_v6_character(world, char_path)
	if not bool(res.get("ok", false)):
		push_error("load_v6_character failed: %s -> %s" % [char_path, str(res)])
		return null
	var actor = b.actor
	actor.name = node_name
	actor.suppress_camera = true
	actor.global_position = pos
	actor.rotation.y = yaw_rad
	if "orbit" in actor: actor.orbit = yaw_rad
	if "heading" in actor: actor.heading = yaw_rad
	PhysicsServer3D.body_set_state(actor.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, actor.global_transform)
	actor.start()
	return actor

func _sync_actor(actor: CharacterBody3D, pos: Vector3, yaw_rad: float) -> void:
	actor.global_position = pos
	actor.rotation.y = yaw_rad
	actor.velocity = Vector3.ZERO
	if "orbit" in actor: actor.orbit = yaw_rad
	if "heading" in actor: actor.heading = yaw_rad
	PhysicsServer3D.body_set_state(actor.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, actor.global_transform)

func _pair_actors(a: CharacterBody3D, b: CharacterBody3D) -> void:
	if is_instance_valid(a) and is_instance_valid(b):
		a.add_collision_exception_with(b)
		b.add_collision_exception_with(a)

func _orient_ragdoll(actor: CharacterBody3D, tip_basis: Basis, yaw_deg: float, drop_y: float = 0.28) -> void:
	if actor.physical == null or actor.physical.bodies.is_empty():
		return
	var target_root_b := Basis(Vector3.UP, deg_to_rad(yaw_deg)) * tip_basis
	var bodies_src: Dictionary = actor.physical.source.get("bodies", {})
	var oh := float(actor.physical.origin_height)
	var ar: Array = bodies_src["Pelvis"]["rest"]
	var anc_src_p := Vector3(float(ar[0]), float(ar[1]) - oh, float(ar[2]))
	var pivot := Vector3(actor.global_position.x, drop_y, actor.global_position.z)
	for bk in actor.physical.bodies:
		var rb: RigidBody3D = actor.physical.bodies[bk]
		if not is_instance_valid(rb) or not bodies_src.has(bk):
			continue
		var rs: Array = bodies_src[bk]["rest"]
		var rp := Vector3(float(rs[0]), float(rs[1]) - oh, float(rs[2])) - anc_src_p
		var rq := Quaternion(float(rs[3]), float(rs[4]), float(rs[5]), float(rs[6])).normalized()
		rb.global_transform = Transform3D((target_root_b * Basis(rq)).orthonormalized(), pivot + target_root_b * rp)
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO

func run() -> void:
	var prov_script = load("res://addons/motion_studio_nm/provider.gd")
	if not check(prov_script != null, "motion_studio_nm provider.gd must exist"):
		return
	_nm_provider = prov_script.new()
	root.add_child(_nm_provider)
	await process_frame

	# 1. Validate v6 SSOT & 110 cooked clips
	var st_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/StateMachines/Hero.st.json")))
	var ch_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Characters/Hero.character.json")))
	var pch_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Characters/HeroPartner.character.json")))
	var rag_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Ragdolls/Hero.ragdoll.json")))
	var mod_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Modifiers/Hero.modifiers.json")))
	if not check(st_r.ok and ch_r.ok and pch_r.ok and rag_r.ok and mod_r.ok, "Hero v6 SSOT JSON validation failed"):
		return
	var mod_parsed := ModCodec.parse_document(mod_r.data, ModCodec.known_states_from_st(st_r.data))
	if not check(mod_parsed.ok, "Hero.modifiers.json validation failed: %s" % str(mod_parsed.get("error", ""))):
		return
	var clips_meta = JSON.parse_string(FileAccess.get_file_as_string("res://Content/Clips/Hero.clips.json"))
	var clips_d: Dictionary = clips_meta.get("clips", {}) if clips_meta is Dictionary else {}
	for req in ["Hero_GetUp_Front", "Hero_GetUp_Back", "Hero_GetUp_Left", "Hero_GetUp_Right", "Hero_AirLauncher", "Hero_AirAttack", "Hero_AirSlam", "Hero_Guard", "Hero_HitReact", "Hero_AirRecoil"]:
		if not check(clips_d.has(req), "Hero.clips.json missing " + req):
			return
	if not check(clips_d.size() == 110, "Expected 110 clips in Hero.clips.json, got %d" % clips_d.size()):
		return
	print("PASS: [1] v6 SSOT, NM modifiers & 110 cooked clips validated")

	# Build test arena
	var world := Node3D.new()
	world.name = "HeroCombatArena"
	root.add_child(world)
	_active_world = world
	var floor_b := Builder.new()
	floor_b.add_floor(world)
	floor_b.add_light(world)
	floor_b.add_camera(world)

	var hero = _spawn_v6_actor(world, "res://Content/Characters/Hero.character.json", "Hero", Vector3(0.0, 0.0, 0.0), 0.0)
	var partner = _spawn_v6_actor(world, "res://Content/Characters/HeroPartner.character.json", "HeroPartner", Vector3(0.0, 0.0, -1.45), PI)
	_pair_actors(hero, partner)
	if not check(is_instance_valid(hero) and is_instance_valid(partner), "Failed to spawn Hero & HeroPartner"):
		world.queue_free(); return
	await step_physics(12)
	if not check(not hero.nm_stack.is_empty() and not partner.nm_stack.is_empty(), "NM modifier stack must be loaded on both actors"):
		world.queue_free(); return

	# 2. GuardIdle entry
	partner.raise_live_event("PlayGuardIdle")
	await step_physics(18)
	var p_skel := _skel_of(partner)
	if not check(str(partner.state) == "GuardIdle" and _max_quat_deviation(p_skel) < 0.002,
		"GuardIdle failed (st=%s q_err=%.5f)" % [str(partner.state), _max_quat_deviation(p_skel)]):
		return
	var base_lf_y := _bone_world_pos(partner, "LeftLegFoot").y
	var base_rf_y := _bone_world_pos(partner, "RightLegFoot").y
	var base_torso_v := (_bone_world_pos(partner, "Ribcage") - _bone_world_pos(partner, "Pelvis")).normalized()
	print("PASS: [2] GuardIdle entered cleanly (lf_y=%.3fm rf_y=%.3fm)" % [base_lf_y, base_rf_y])

	# 3a. Hit 1 -> NMGuardPush (partial Spine2, 7 dyn + 1 kin, 0.24m slide, planted feet, tilt >= 5 deg)
	var p_start_z := float(partner.global_position.z)
	var h1_entered := false
	var h1_partial := false
	var h1_bodies := 0
	var h1_root := ""
	var h1_max_foot_lift := 0.0
	var h1_max_tilt := 0.0
	var h1_recovered_guard := false
	hero.raise_live_event("MeleeAttack")
	for _i in 105:
		await physics_frame
		if str(partner.state) == "NMGuardPush":
			h1_entered = true
			if partner.physical != null:
				h1_partial = h1_partial or partner.physical.is_partial()
				h1_bodies = maxi(h1_bodies, partner.physical.bodies.size())
				if h1_root == "":
					h1_root = str(partner.physical.physics_root)
			var fl := maxf(absf(_bone_world_pos(partner, "LeftLegFoot").y - base_lf_y), absf(_bone_world_pos(partner, "RightLegFoot").y - base_rf_y))
			h1_max_foot_lift = maxf(h1_max_foot_lift, fl)
			h1_max_tilt = maxf(h1_max_tilt, _upper_tilt_deg(partner, base_torso_v))
		elif h1_entered and str(partner.state) == "GuardIdle":
			h1_recovered_guard = true
			break
	var h1_disp := absf(float(partner.global_position.z) - p_start_z)
	var h1_stage := int(partner.get_variable("ComboStage", -1))
	if not check(h1_entered and h1_partial and h1_root == "Spine2" and h1_bodies == 8 and h1_disp >= 0.18 and h1_disp <= 0.30 and h1_max_foot_lift < 0.02 and h1_max_tilt >= 5.0 and h1_recovered_guard and h1_stage == 1,
		"Hit #1 NMGuardPush failed (entered=%s partial=%s root=%s bodies=%d disp=%.3f footLift=%.4f tilt=%.2f rec=%s stage=%d st=%s)" % [
			str(h1_entered), str(h1_partial), h1_root, h1_bodies, h1_disp, h1_max_foot_lift, h1_max_tilt, str(h1_recovered_guard), h1_stage, str(partner.state)
		]):
		return
	print("PASS: [3a] Hit #1 NMGuardPush (root=%s, bodies=%d [7 dyn + 1 kin], disp=%.3fm, footLift=%.4fm, tilt=%.1f°, stage=%d)" % [h1_root, h1_bodies, h1_disp, h1_max_foot_lift, h1_max_tilt, h1_stage])

	# 3b. Hit 2 -> NMHitReact (partial Spine2, 0.42m slide, planted feet, tilt >= 8 deg)
	await step_physics(35)
	_sync_actor(hero, Vector3(partner.global_position.x, 0.0, partner.global_position.z + 1.45), 0.0)
	await step_physics(6)
	var h2_base_z := float(partner.global_position.z)
	var h2_base_lf := _bone_world_pos(partner, "LeftLegFoot").y
	var h2_base_rf := _bone_world_pos(partner, "RightLegFoot").y
	var h2_base_v := (_bone_world_pos(partner, "Ribcage") - _bone_world_pos(partner, "Pelvis")).normalized()
	var h2_entered := false
	var h2_partial := false
	var h2_max_foot_lift := 0.0
	var h2_max_tilt := 0.0
	var h2_recovered_guard := false
	hero.raise_live_event("SwordAttack")
	for _i in 125:
		await physics_frame
		if str(partner.state) == "NMHitReact":
			h2_entered = true
			if partner.physical != null:
				h2_partial = h2_partial or partner.physical.is_partial()
			var fl2 := maxf(absf(_bone_world_pos(partner, "LeftLegFoot").y - h2_base_lf), absf(_bone_world_pos(partner, "RightLegFoot").y - h2_base_rf))
			h2_max_foot_lift = maxf(h2_max_foot_lift, fl2)
			h2_max_tilt = maxf(h2_max_tilt, _upper_tilt_deg(partner, h2_base_v))
		elif h2_entered and str(partner.state) == "GuardIdle":
			h2_recovered_guard = true
			break
	var h2_disp := absf(float(partner.global_position.z) - h2_base_z)
	var h2_stage := int(partner.get_variable("ComboStage", -1))
	if not check(h2_entered and h2_partial and h2_disp >= 0.32 and h2_disp <= 0.52 and h2_max_foot_lift < 0.05 and h2_max_tilt >= 8.0 and h2_recovered_guard and h2_stage == 2,
		"Hit #2 NMHitReact failed (entered=%s partial=%s disp=%.3f footLift=%.4f tilt=%.2f rec=%s stage=%d st=%s)" % [
			str(h2_entered), str(h2_partial), h2_disp, h2_max_foot_lift, h2_max_tilt, str(h2_recovered_guard), h2_stage, str(partner.state)
		]):
		return
	print("PASS: [3b] Hit #2 NMHitReact (disp=%.3fm, footLift=%.4fm, tilt=%.1f°, stage=%d)" % [h2_disp, h2_max_foot_lift, h2_max_tilt, h2_stage])

	# 3c. Hit 3 -> 3단 피격 띄우기 (NMAirHitReact w/ 2 Powered groups -> AirAttack juggle -> AirSlam / Ragdoll)
	await step_physics(35)
	_sync_actor(hero, Vector3(partner.global_position.x, 0.0, partner.global_position.z + 1.45), 0.0)
	hero.set_variable("Hit3Profile", 0)
	await step_physics(4)
	var h3_entered := false
	var h3_full := false
	var h3_bodies := 0
	var h3_peak_py := 0.0
	var h3_air_atk_fired := false
	var h3_air_atk_entered := false
	var h3_combo := 0
	var h3_peak_ang := 0.0
	var h3_slam_fired := false
	var h3_ragdoll := false
	hero.raise_live_event("SwordAttack")
	for tick_i in 220:
		await physics_frame
		var h_st := str(hero.state)
		var p_st := str(partner.state)
		var p_py := float(partner.physical.anchor.global_position.y) if (partner.physical != null and is_instance_valid(partner.physical.anchor)) else float(partner.global_position.y)
		if p_st == "NMAirHitReact":
			h3_entered = true
			if partner.physical != null:
				h3_full = h3_full or (not partner.physical.is_partial())
				h3_bodies = maxi(h3_bodies, partner.physical.bodies.size())
				if is_instance_valid(partner.physical.anchor):
					h3_peak_ang = maxf(h3_peak_ang, partner.physical.anchor.angular_velocity.length())
			h3_peak_py = maxf(h3_peak_py, p_py)
		if h3_entered and not h3_air_atk_fired and p_py >= 1.35:
			hero.raise_live_event("AirAttack")
			h3_air_atk_fired = true
		if h_st == "AirAttack":
			h3_air_atk_entered = true
		h3_combo = maxi(h3_combo, int(hero.get_variable("AirComboCount", 0)))
		if h3_air_atk_entered and h3_combo >= 1 and not h3_slam_fired and float(hero.state_time) >= 0.25:
			hero.raise_live_event("AirSlam")
			h3_slam_fired = true
		if p_st == "Ragdoll" and h3_entered:
			h3_ragdoll = true
			if is_instance_valid(partner.physical.anchor):
				h3_peak_ang = maxf(h3_peak_ang, partner.physical.anchor.angular_velocity.length())
			if h3_slam_fired and tick_i > 120:
				break
	if not check(h3_entered and h3_full and h3_bodies == 14 and h3_peak_py >= 2.0 and h3_air_atk_entered and h3_combo >= 1 and h3_peak_ang >= 4.0 and h3_ragdoll,
		"Hit #3 3-Hit Air Launch failed (entered=%s full=%s bodies=%d peak_py=%.2f airAtk=%s combo=%d peak_ang=%.2f rag=%s p_st=%s)" % [
			str(h3_entered), str(h3_full), h3_bodies, h3_peak_py, str(h3_air_atk_entered), h3_combo, h3_peak_ang, str(h3_ragdoll), str(partner.state)
		]):
		return
	print("PASS: [3c] Hit #3 3-Hit Air Launch -> NMAirHitReact (peak=%.2fm, bodies=%d, combo=%d, peak_ang=%.2frad/s -> Ragdoll)" % [h3_peak_py, h3_bodies, h3_combo, h3_peak_ang])

	# 4a. Hit-3 SpinKickYaw ragdoll profile
	hero.stop(); hero.queue_free(); partner.stop(); partner.queue_free()
	await process_frame
	hero = _spawn_v6_actor(world, "res://Content/Characters/Hero.character.json", "Hero", Vector3(0.0, 0.0, 0.0), 0.0)
	partner = _spawn_v6_actor(world, "res://Content/Characters/HeroPartner.character.json", "HeroPartner", Vector3(0.0, 0.0, -1.45), PI)
	_pair_actors(hero, partner)
	await step_physics(10)
	hero.set_variable("Hit3Profile", 2) # SpinKickYaw
	partner.set_variable("ComboStage", 2)
	partner.raise_live_event("PlayGuardIdle")
	await step_physics(6)
	var spin_entered := false
	var spin_peak_yaw := 0.0
	hero.raise_live_event("SwordAttack")
	for _i in 70:
		await physics_frame
		if str(partner.state) == "Ragdoll":
			spin_entered = true
			if partner.physical != null and is_instance_valid(partner.physical.anchor):
				spin_peak_yaw = maxf(spin_peak_yaw, absf(partner.physical.anchor.angular_velocity.y))
	if not check(spin_entered and spin_peak_yaw >= 8.0,
		"Hit #3 SpinKickYaw failed (entered=%s peak_yaw=%.2f rad/s)" % [str(spin_entered), spin_peak_yaw]):
		return
	print("PASS: [4a] Hit #3 SpinKickYaw Ragdoll (peak_yaw=%.2f rad/s)" % spin_peak_yaw)

	# 4b. Explicit NMStagger (NM.ActiveBalance)
	partner.stop(); partner.queue_free()
	await process_frame
	partner = _spawn_v6_actor(world, "res://Content/Characters/HeroPartner.character.json", "HeroPartner", Vector3(0.0, 0.0, -1.45), PI)
	_pair_actors(hero, partner)
	await step_physics(10)
	partner.raise_live_event("HitNMPush")
	var nm_ok := false
	var nm_w := 0.0
	for _i in 20:
		await physics_frame
		if str(partner.state) == "NMStagger":
			nm_ok = true
			nm_w = maxf(nm_w, float(partner.nm_stack.weight_of("nm_balance_hero")))
	if not check(nm_ok and is_equal_approx(nm_w, 1.0), "Explicit NMStagger failed (ok=%s w=%.2f)" % [str(nm_ok), nm_w]):
		return
	print("PASS: [4b] Explicit NMStagger NM.ActiveBalance (w=%.2f)" % nm_w)

	# 5. 4-Direction Fallen Pose Matching & Dedicated Get-Up Clips at Arbitrary World Yaws
	var cases := [
		["Front", Basis(Vector3.RIGHT, -PI * 0.5), 35.0, "Hero_GetUp_Front"],
		["Back", Basis(Vector3.RIGHT, PI * 0.5), -110.0, "Hero_GetUp_Back"],
		["Left", Basis(Vector3.BACK, PI * 0.5), 145.0, "Hero_GetUp_Left"],
		["Right", Basis(Vector3.BACK, -PI * 0.5), -65.0, "Hero_GetUp_Right"],
	]
	for c in cases:
		var cname: String = c[0]
		var tip_b: Basis = c[1]
		var yaw_deg: float = c[2]
		var expected_clip: String = c[3]
		partner.stop(); partner.queue_free()
		await process_frame
		partner = _spawn_v6_actor(world, "res://Content/Characters/HeroPartner.character.json", "HeroPartner", Vector3(3.0, 0.0, -3.0), 0.0)
		_pair_actors(hero, partner)
		await step_physics(8)
		partner.raise_live_event("ImpactRagdoll")
		await step_physics(5)
		if not check(str(partner.state) == "Ragdoll" and partner.physical.bodies.size() == 14,
			"[5:%s] Failed entering Ragdoll (st=%s)" % [cname, str(partner.state)]):
			return
		_orient_ragdoll(partner, tip_b, yaw_deg, 0.28)
		await step_physics(6 if cname in ["Left", "Right"] else 45)
		var pel_before := _pelvis_world(partner)
		p_skel = _skel_of(partner)
		var pel_bi := p_skel.find_bone("Pelvis")
		var sampled_after := {"done": false, "pos": Vector3.ZERO, "basis": Basis.IDENTITY}
		var cb := func():
			if not sampled_after["done"] and pel_bi >= 0 and str(partner.state) == "Recover":
				var gw := p_skel.global_transform * p_skel.get_bone_global_pose(pel_bi)
				sampled_after["pos"] = gw.origin
				sampled_after["basis"] = gw.basis.orthonormalized()
				sampled_after["done"] = true
		p_skel.skeleton_updated.connect(cb)
		partner.raise_live_event("Recover")
		var rec_entered := false
		var blend_on := false
		for _t in 10:
			await physics_frame
			if str(partner.state) == "Recover":
				rec_entered = true
				blend_on = bool(partner.modifier.recovery_blend_active)
				break
		await process_frame
		await process_frame
		if p_skel.skeleton_updated.is_connected(cb):
			p_skel.skeleton_updated.disconnect(cb)
		if not check(rec_entered, "[5:%s] Did not enter Recover (st=%s)" % [cname, str(partner.state)]):
			return
		var costs: Dictionary = partner.last_pose_match_costs
		var chosen := str(partner.last_pose_match_clip)
		var win_cost := float(costs.get(chosen, INF))
		var strictly_best := true
		for ck in costs:
			if str(ck) != chosen and float(costs[ck]) <= win_cost:
				strictly_best = false
		var pos_err := pel_before.origin.distance_to(sampled_after["pos"]) if bool(sampled_after["done"]) else 99.0
		var q_delta := (pel_before.basis.orthonormalized().inverse() * (sampled_after["basis"] as Basis).orthonormalized()).orthonormalized().get_rotation_quaternion()
		var rot_err := 2.0 * acos(clampf(absf(q_delta.w), 0.0, 1.0)) if bool(sampled_after["done"]) else 99.0
		if not check(costs.size() == 4 and chosen == expected_clip and strictly_best and blend_on and pos_err < 0.08 and rot_err < 0.12,
			"[5:%s] Pose match/blend failed (chosen=%s expected=%s best=%s blend=%s pos_err=%.4f rot_err=%.4f)" % [
				cname, chosen, expected_clip, str(strictly_best), str(blend_on), pos_err, rot_err
			]):
			return
		var back_idle := false
		for _t in 170:
			await physics_frame
			if str(partner.state) == "Idle":
				back_idle = true
				break
		var end_py := _pelvis_world(partner).origin.y
		var q_err := _max_quat_deviation(p_skel)
		if not check(back_idle and end_py >= 0.90 and q_err < 0.002,
			"[5:%s] Recovery did not finish upright in Idle (idle=%s st=%s end_py=%.3f q_err=%.5f)" % [cname, str(back_idle), str(partner.state), end_py, q_err]):
			return
		print("PASS: [5:%s @ %.0f°] %s (pos_err=%.4fm, rot_err=%.4frad, end_py=%.2fm)" % [cname, yaw_deg, chosen, pos_err, rot_err, end_py])

	hero.stop(); partner.stop()
	world.queue_free()
	if is_instance_valid(_nm_provider):
		_nm_provider.queue_free()
	await process_frame
	print("ALL_HERO_COMBAT_PHYSICS_TESTS_PASS")
	quit(0)
