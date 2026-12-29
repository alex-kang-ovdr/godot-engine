extends SceneTree

# Comprehensive end-to-end test for Hero Combat Demo:
#   1) v6 SSOT & cooked assets (Hero.json, Hero/HeroPartner.character.json, Hero.ragdoll.json, Hero.modifiers.json, 107 clips)
#   2) Ground Attacks & Hit Physics:
#        - MeleeKick -> HitStaggerLight + multi-bone hit_springs
#        - SwordAttack #1 -> NMStagger w/ NM.ActiveBalance physical pushback (stays upright)
#        - SwordAttack #2 -> Ragdoll w/ NM.PoweredDrive + NM.Protect
#   3) Air Launcher + Mid-Air Attack + Air Slam:
#        - AirLauncher -> AirJuggled (peak Pelvis.y >= 2.0 m)
#        - AirAttack -> Hero rises airborne (>= 1.1 m), juggles airborne opponent mid-air
#        - AirSlam -> downward spike (vy < -4.0 m/s) into Ragdoll, Hero lands cleanly
#   4) 4-Direction Fallen Pose Matching & Dedicated Get-Up Clips (Front, Back, Left, Right at arbitrary yaws):
#        - Exact match across all 4 orientations, strictly lowest cost, zero-pop frame-0 blend, upright Idle finish

const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")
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
	if "orbit" in actor:
		actor.orbit = yaw_rad
	if "heading" in actor:
		actor.heading = yaw_rad
	PhysicsServer3D.body_set_state(actor.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, actor.global_transform)
	actor.start()
	return actor

func _pair_actors(a: CharacterBody3D, b: CharacterBody3D) -> void:
	if is_instance_valid(a) and is_instance_valid(b):
		a.add_collision_exception_with(b)
		b.add_collision_exception_with(a)

func _orient_ragdoll(actor: CharacterBody3D, tip_basis: Basis, yaw_deg: float, drop_y: float = 0.28) -> void:
	if actor.physical == null or actor.physical.bodies.is_empty():
		return
	var target_root_b := Basis(Vector3.UP, deg_to_rad(yaw_deg)) * tip_basis
	var anc_rest := Transform3D.IDENTITY
	var bodies_src: Dictionary = actor.physical.source.get("bodies", {})
	var oh := float(actor.physical.origin_height)
	var anc_src_p := Vector3.ZERO
	if bodies_src.has("Pelvis"):
		var ar: Array = bodies_src["Pelvis"]["rest"]
		anc_src_p = Vector3(float(ar[0]), float(ar[1]) - oh, float(ar[2]))
		anc_rest = Transform3D(Basis(Quaternion(float(ar[3]), float(ar[4]), float(ar[5]), float(ar[6])).normalized()), anc_src_p)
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
	# Register NM active-physics provider for headless run
	var prov_script = load("res://addons/motion_studio_nm/provider.gd")
	if not check(prov_script != null, "motion_studio_nm provider.gd must exist"):
		return
	_nm_provider = prov_script.new()
	root.add_child(_nm_provider)
	await process_frame

	# 1. Validate v6 SSOT & cooked manifest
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
	for req in ["Hero_GetUp_Front", "Hero_GetUp_Back", "Hero_GetUp_Left", "Hero_GetUp_Right", "Hero_AirLauncher", "Hero_AirAttack", "Hero_AirSlam"]:
		if not check(clips_d.has(req), "Hero.clips.json missing " + req):
			return
	if not check(clips_d.size() == 107, "Expected 107 clips in Hero.clips.json, got %d" % clips_d.size()):
		return
	print("PASS: [1] v6 SSOT, NM modifiers & 107 cooked clips validated")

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

	# 2a. Ground MeleeKick -> HitStaggerLight + multi-bone hit_springs
	var hit_spring_seen := false
	var light_hit_seen := false
	var h_st_seen := ""
	var h_t_max := 0.0
	hero.raise_live_event("MeleeAttack")
	for _i in 65:
		await physics_frame
		if str(hero.state) != "Idle":
			h_st_seen = str(hero.state)
			h_t_max = maxf(h_t_max, float(hero.state_time))
		if is_instance_valid(partner.modifier) and bool(partner.modifier.hit_reaction_active):
			hit_spring_seen = true
		if str(partner.state) == "HitStaggerLight":
			light_hit_seen = true
			if hit_spring_seen:
				break
	var hp_after_kick := float(partner.get_variable("HP", 100.0))
	if not check(light_hit_seen and hit_spring_seen and hp_after_kick < 100.0,
		"MeleeKick failed (light=%s spring=%s hp=%.1f p_st=%s h_st=%s h_seen=%s h_tmax=%.2f h_pos=%s p_pos=%s h_fwd=%s h_scr=%s)" % [
			str(light_hit_seen), str(hit_spring_seen), hp_after_kick, str(partner.state), str(hero.state),
			h_st_seen, h_t_max, str(hero.global_position), str(partner.global_position), str(-hero.global_basis.z),
			str(hero.graph.nodes.get("MeleeKick", {}).get("script", {}))
		]):
		world.queue_free(); return
	print("PASS: [2a] Ground MeleeKick -> HitStaggerLight + hit_springs (HP=%.0f)" % hp_after_kick)

	# Reset for SwordAttack #1 -> NMStagger (wait for kick & stagger to return to Idle)
	await step_physics(85)
	hero.global_position = Vector3(0.0, 0.0, 0.0)
	hero.rotation.y = 0.0
	partner.global_position = Vector3(0.0, 0.0, -1.45)
	partner.rotation.y = PI
	partner.set_variable("HP", 100.0)
	await step_physics(8)

	# 2b. SwordAttack #1 -> NMStagger with NM.ActiveBalance physical pushback
	var p_start_z := float(partner.global_position.z)
	var nm_entered := false
	var nm_w := 0.0
	var nm_bodies := 0
	var nm_min_py := 99.0
	var nm_max_push := 0.0
	hero.raise_live_event("SwordAttack")
	for _i in 105:
		await physics_frame
		if str(partner.state) == "NMStagger":
			nm_entered = true
			nm_w = maxf(nm_w, float(partner.nm_stack.weight_of("nm_balance_hero")))
			nm_bodies = maxi(nm_bodies, partner.physical.bodies.size())
			if is_instance_valid(partner.physical.anchor):
				var py := float(partner.physical.anchor.global_position.y)
				nm_min_py = minf(nm_min_py, py)
				nm_max_push = maxf(nm_max_push, absf(float(partner.physical.anchor.global_position.z) - p_start_z))
		if nm_entered and nm_max_push > 0.25 and _i > 45:
			break
	if not check(nm_entered and is_equal_approx(nm_w, 1.0) and nm_bodies == 14 and nm_max_push > 0.15 and nm_min_py >= 0.55,
		"Sword #1 NMStagger failed (entered=%s nm_w=%.2f bodies=%d push=%.3f min_py=%.2f st=%s)" % [str(nm_entered), nm_w, nm_bodies, nm_max_push, nm_min_py, str(partner.state)]):
		world.queue_free(); return
	print("PASS: [2b] SwordAttack #1 -> NMStagger NM.ActiveBalance (push=%.3fm, min_py=%.2fm, bodies=%d)" % [nm_max_push, nm_min_py, nm_bodies])

	# 2c. SwordAttack #2 -> Ragdoll collapse w/ NM.PoweredDrive + NM.Protect
	hero.global_position = Vector3(partner.global_position.x, 0.0, partner.global_position.z + 1.45)
	hero.rotation.y = 0.0
	await step_physics(55)
	var kd_entered := false
	var drv_w := 0.0
	var prt_w := 0.0
	var kd_bodies := 0
	hero.raise_live_event("SwordAttack")
	for _i in 95:
		await physics_frame
		if str(partner.state) == "Ragdoll":
			kd_entered = true
			drv_w = maxf(drv_w, float(partner.nm_stack.weight_of("nm_drive_hero")))
			prt_w = maxf(prt_w, float(partner.nm_stack.weight_of("nm_protect_hero")))
			kd_bodies = maxi(kd_bodies, partner.physical.bodies.size())
			if _i > 35:
				break
	if not check(kd_entered and is_equal_approx(drv_w, 1.0) and is_equal_approx(prt_w, 1.0) and kd_bodies == 14,
		"Sword #2 Ragdoll failed (entered=%s drv=%.2f prt=%.2f bodies=%d st=%s)" % [str(kd_entered), drv_w, prt_w, kd_bodies, str(partner.state)]):
		world.queue_free(); return
	print("PASS: [2c] SwordAttack #2 -> ALS Ragdoll (NM.PoweredDrive=%.1f, NM.Protect=%.1f, bodies=%d)" % [drv_w, prt_w, kd_bodies])

	# Respawn cleanly for Air Launcher + Mid-Air Attack + Air Slam
	hero.stop(); hero.queue_free()
	partner.stop(); partner.queue_free()
	await process_frame
	hero = _spawn_v6_actor(world, "res://Content/Characters/Hero.character.json", "Hero", Vector3(0.0, 0.0, 0.0), 0.0)
	partner = _spawn_v6_actor(world, "res://Content/Characters/HeroPartner.character.json", "HeroPartner", Vector3(0.0, 0.0, -1.50), PI)
	_pair_actors(hero, partner)
	await step_physics(12)

	# 3. Air Launcher -> AirAttack mid-air juggle -> AirSlam downward spike
	var partner_juggled := false
	var partner_peak_y := 0.0
	var hero_air_atk_fired := false
	var hero_air_atk_entered := false
	var hero_peak_y := 0.0
	var air_hit_py := 0.0
	var air_combo_seen := 0
	var air_slam_fired := false
	var air_slam_entered := false
	var slam_min_vy := 99.0
	var slam_ragdoll := false

	hero.raise_live_event("AirLaunch")
	for tick_i in 220:
		await physics_frame
		var h_st := str(hero.state)
		var p_st := str(partner.state)
		hero_peak_y = maxf(hero_peak_y, float(hero.global_position.y))
		var p_py := float(partner.physical.anchor.global_position.y) if (partner.physical != null and is_instance_valid(partner.physical.anchor)) else float(partner.global_position.y)
		if p_st == "AirJuggled":
			partner_juggled = true
			partner_peak_y = maxf(partner_peak_y, p_py)
		if partner_juggled and not hero_air_atk_fired and p_py >= 1.35:
			hero.raise_live_event("AirAttack")
			hero_air_atk_fired = true
		if h_st == "AirAttack":
			hero_air_atk_entered = true
		var cur_combo := int(hero.get_variable("AirComboCount", 0))
		if cur_combo > air_combo_seen:
			air_combo_seen = cur_combo
			air_hit_py = p_py
		if hero_air_atk_entered and air_combo_seen >= 1 and not air_slam_fired and float(hero.state_time) >= 0.25:
			hero.raise_live_event("AirSlam")
			air_slam_fired = true
		if h_st == "AirSlam":
			air_slam_entered = true
		if air_slam_entered and partner.physical != null and is_instance_valid(partner.physical.anchor):
			slam_min_vy = minf(slam_min_vy, float(partner.physical.anchor.linear_velocity.y))
			if p_st == "Ragdoll":
				slam_ragdoll = true
		if slam_ragdoll and h_st in ["Idle", "IdleSword"] and tick_i > 120:
			break

	if not check(partner_juggled and partner_peak_y >= 2.0,
		"AirLauncher failed (juggled=%s peak_y=%.2f st=%s)" % [str(partner_juggled), partner_peak_y, str(partner.state)]):
		world.queue_free(); return
	if not check(hero_air_atk_entered and hero_peak_y >= 1.1 and air_combo_seen >= 1 and air_hit_py >= 1.3,
		"AirAttack mid-air juggle failed (entered=%s h_peak=%.2f combo=%d hit_py=%.2f)" % [str(hero_air_atk_entered), hero_peak_y, air_combo_seen, air_hit_py]):
		world.queue_free(); return
	if not check(air_slam_entered and slam_min_vy < -4.0 and slam_ragdoll,
		"AirSlam spike failed (entered=%s min_vy=%.2f ragdoll=%s p_st=%s h_st=%s)" % [str(air_slam_entered), slam_min_vy, str(slam_ragdoll), str(partner.state), str(hero.state)]):
		world.queue_free(); return
	print("PASS: [3] AirLauncher (peak=%.2fm) -> AirAttack (h_peak=%.2fm, combo=%d, hit_py=%.2fm) -> AirSlam (vy=%.2fm/s -> Ragdoll)" % [partner_peak_y, hero_peak_y, air_combo_seen, air_hit_py, slam_min_vy])

	# 4. 4-Direction Fallen Pose Matching & Dedicated Get-Up Clips at Arbitrary World Yaws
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
			"[4:%s] Failed entering Ragdoll (st=%s)" % [cname, str(partner.state)]):
			world.queue_free(); return
		_orient_ragdoll(partner, tip_b, yaw_deg, 0.28)
		var settle_ticks := 6 if cname in ["Left", "Right"] else 45
		await step_physics(settle_ticks)
		var anc_b: Basis = partner.physical.anchor.global_basis
		var f_ax: Vector3 = partner.physical.face_axis.normalized()
		var r_ax: Vector3 = partner.physical.right_axis.normalized()
		var face_y: float = (anc_b * f_ax).y
		var right_y: float = (anc_b * r_ax).y
		if cname == "Front":
			if not check(absf(face_y) >= absf(right_y) and face_y < -0.55, "[4:Front] Expected prone face_y<-0.55 (got face_y=%.2f right_y=%.2f)" % [face_y, right_y]):
				return
		elif cname == "Back":
			if not check(absf(face_y) >= absf(right_y) and face_y > 0.55, "[4:Back] Expected supine face_y>0.55 (got face_y=%.2f right_y=%.2f)" % [face_y, right_y]):
				return
		elif cname == "Left":
			if not check(absf(right_y) > absf(face_y) and right_y > 0.55, "[4:Left] Expected left-side right_y>0.55 (got face_y=%.2f right_y=%.2f)" % [face_y, right_y]):
				return
		elif cname == "Right":
			if not check(absf(right_y) > absf(face_y) and right_y < -0.55, "[4:Right] Expected right-side right_y<-0.55 (got face_y=%.2f right_y=%.2f)" % [face_y, right_y]):
				return
		var pel_before := _pelvis_world(partner)
		var root_before_y := float(partner.rotation.y)
		var p_skel := _skel_of(partner)
		var pel_bi := p_skel.find_bone("Pelvis")
		var root_bi := p_skel.find_bone("Root")
		var sampled_after := {"done": false, "pos": Vector3.ZERO, "basis": Basis.IDENTITY, "root_p": Vector3.ZERO, "root_q": Quaternion.IDENTITY, "alpha_t": -1.0}
		var cb := func():
			if not sampled_after["done"] and pel_bi >= 0 and str(partner.state) == "Recover":
				var gw := p_skel.global_transform * p_skel.get_bone_global_pose(pel_bi)
				sampled_after["pos"] = gw.origin
				sampled_after["basis"] = gw.basis.orthonormalized()
				sampled_after["root_p"] = p_skel.get_bone_pose_position(root_bi) if root_bi >= 0 else Vector3.ZERO
				sampled_after["root_q"] = p_skel.get_bone_pose_rotation(root_bi) if root_bi >= 0 else Quaternion.IDENTITY
				sampled_after["alpha_t"] = float(partner.modifier._blend_elapsed)
				sampled_after["done"] = true
		p_skel.skeleton_updated.connect(cb)
		var root_p_bef := p_skel.get_bone_pose_position(root_bi) if root_bi >= 0 else Vector3.ZERO
		var root_q_bef := p_skel.get_bone_pose_rotation(root_bi) if root_bi >= 0 else Quaternion.IDENTITY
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
		if not check(rec_entered, "[4:%s] Did not enter Recover (st=%s)" % [cname, str(partner.state)]):
			world.queue_free(); return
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
		print("  [4:%s @ %.0f°] chosen=%s costs=%s blend=%s pos_err=%.4fm rot_err=%.4frad pel_bef=%s pel_aft=%s r_bef=%s/%s r_aft=%s/%s actor_y=%.2f->%.2f bt=%.3f" % [
			cname, yaw_deg, chosen, str(costs), str(blend_on), pos_err, rot_err,
			str(pel_before.origin), str(sampled_after["pos"]),
			str(root_p_bef), str(root_q_bef), str(sampled_after["root_p"]), str(sampled_after["root_q"]),
			rad_to_deg(root_before_y), rad_to_deg(float(partner.rotation.y)), float(sampled_after["alpha_t"])
		])
		if not check(costs.size() == 4 and chosen == expected_clip and strictly_best and blend_on,
			"[4:%s] Pose match failed (chosen=%s expected=%s strictly_best=%s blend=%s costs=%s)" % [cname, chosen, expected_clip, str(strictly_best), str(blend_on), str(costs)]):
			return
		if not check(pos_err < 0.08 and rot_err < 0.12,
			"[4:%s] Frame-0 recovery pop too large (pos_err=%.4fm rot_err=%.4frad)" % [cname, pos_err, rot_err]):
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
			"[4:%s] Recovery did not finish upright in Idle (idle=%s st=%s end_py=%.3f q_err=%.5f)" % [cname, str(back_idle), str(partner.state), end_py, q_err]):
			world.queue_free(); return
		print("PASS: [4:%s] %s matched & recovered upright (end_py=%.2fm, q_err=%.5f)" % [cname, chosen, end_py, q_err])

	hero.stop(); partner.stop()
	world.queue_free()
	if is_instance_valid(_nm_provider):
		_nm_provider.queue_free()
	await process_frame
	print("ALL_HERO_COMBAT_PHYSICS_TESTS_PASS")
	quit(0)
