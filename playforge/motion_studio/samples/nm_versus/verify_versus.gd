extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func _place_close(game, dist := 1.55) -> void:
	game.restart_round()
	game.eve.position.x = -dist * 0.5
	game.tachy.position.x = dist * 0.5

func _idle() -> Dictionary:
	return {"move_x": 0.0, "guard": false, "light": false, "heavy": false, "evade": false, "sidestep": 0}

func _measure_graph_travel(graph, state_name: String, enabled: bool, scale: float, fps: int) -> Vector2:
	# Walking transitions intentionally preserve stride phase. Start each trial at rest.
	graph.reset()
	graph.root_motion_enabled = enabled
	graph.tuning.root_motion_scale = scale
	graph.transition_to(state_name, true)
	var move_dir := 1.0 if state_name == "WalkFwd" else (-1.0 if state_name == "WalkBack" else 0.0)
	var total := Vector2.ZERO
	for _i in fps * 2:
		var res: Dictionary = graph.step(1.0 / float(fps), move_dir, false, false, 100.0)
		total += Vector2(float(res.root_dx), float(res.side_dz))
	return total

func _verify_root_motion_travel(game) -> bool:
	var states := ["WalkFwd", "WalkBack", "EvadeFwd", "EvadeBack", "DashAttack", "SidestepIn", "SidestepOut"]
	var all_ok := true
	for graph in [game.eve.graph, game.tachy.graph]:
		var saved_enabled: bool = graph.root_motion_enabled
		var saved_scale: float = float(graph.tuning.root_motion_scale)
		for state_name in states:
			var on30 := _measure_graph_travel(graph, state_name, true, 1.0, 30)
			var on60 := _measure_graph_travel(graph, state_name, true, 1.0, 60)
			var zero := _measure_graph_travel(graph, state_name, true, 0.0, 60)
			var off := _measure_graph_travel(graph, state_name, false, 1.0, 60)
			var sideways: bool = state_name in ["SidestepIn", "SidestepOut"]
			var forward: bool = state_name in ["WalkFwd", "EvadeFwd", "DashAttack", "SidestepOut"]
			var actual: float = on60.y if sideways else on60.x
			var old_actual: float = off.y if sideways else off.x
			var expected_sign := 1.0 if forward else -1.0
			var axis_ok: bool = actual * expected_sign > 0.015 and old_actual * expected_sign > 0.015
			var cross_axis: float = on60.x if sideways else on60.y
			var state_ok: bool = axis_ok and absf(cross_axis) < 0.0001 and zero.length() < 0.0001 \
				and on30.distance_to(on60) < 0.0001
			print("ROOT_TRAVEL role=", graph.role, " state=", state_name, " on30=", on30, " on60=", on60, " scale0=", zero, " off=", off, " ok=", state_ok)
			all_ok = all_ok and state_ok
		graph.root_motion_enabled = saved_enabled
		graph.tuning.root_motion_scale = saved_scale
		graph.reset()
	return all_ok

func run() -> void:
	var game := preload("character_versus.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	var errors := 0
	var dt := 1.0 / 60.0

	if game.motions.clips.size() != 41:
		push_error("Expected 41 fighter clips, got " + str(game.motions.clips.size()))
		errors += 1
	if game.eve.avatar.rig.get_bone_count() != 288 or game.tachy.avatar.rig.get_bone_count() != 213:
		push_error("Unexpected bone counts")
		errors += 1
	if game.eve.avatar.hair.bone_count() != 95 or game.tachy.avatar.hair.bone_count() != 40:
		push_error("Unexpected EzCloth hair bone counts")
		errors += 1

	# 0. Root-motion toggle: exercise the real M key and HUD button, and measure graph displacement.
	var rm_scale: float = float(game.eve.graph.tuning.root_motion_scale)
	var rm_button: Button = game.hud.root_motion_btn
	var rm_default := rm_button.button_pressed and rm_button.text.ends_with("ON")
	var rm_key := InputEventKey.new()
	rm_key.pressed = true
	rm_key.keycode = KEY_M
	game._unhandled_key_input(rm_key)
	game.restart_round()
	var rm_off_by_key: bool = not game.eve.graph.root_motion_enabled and not game.tachy.graph.root_motion_enabled \
		and not rm_button.button_pressed and rm_button.text.ends_with("OFF")
	var attack_rm_off := 0.0
	game.eve.graph.transition_to("Heavy", true)
	for _i in 80:
		var rm_res: Dictionary = game.eve.graph.step(dt, 0.0, false, false, 100.0)
		attack_rm_off += float(rm_res.root_dx)
	var walk_rm_off := 0.0
	game.eve.graph.transition_to("Idle", true)
	for _i in 12:
		var walk_res: Dictionary = game.eve.graph.step(dt, 1.0, false, false, 100.0)
		walk_rm_off += float(walk_res.root_dx)
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = rm_button.get_global_rect().get_center()
		click.pressed = down
		root.push_input(click, true)
	var rm_on_by_button: bool = game.eve.graph.root_motion_enabled and game.tachy.graph.root_motion_enabled \
		and rm_button.button_pressed and rm_button.text.ends_with("ON")
	var attack_rm_on := 0.0
	game.eve.graph.transition_to("Heavy", true)
	for _i in 80:
		var rm_res: Dictionary = game.eve.graph.step(dt, 0.0, false, false, 100.0)
		attack_rm_on += float(rm_res.root_dx)
	game.restart_round()
	var rm_ok: bool = rm_default and rm_off_by_key and rm_on_by_button \
		and absf(attack_rm_off) < 0.00001 and attack_rm_on > 0.01 and walk_rm_off > 0.0 \
		and is_equal_approx(float(game.eve.graph.tuning.root_motion_scale), rm_scale) \
		and game.eve.graph.root_motion_enabled and game.tachy.graph.root_motion_enabled
	print("SCENARIO 0 ROOT_MOTION key_off=", rm_off_by_key, " button_on=", rm_on_by_button, " attack_dx_off=", snappedf(attack_rm_off, 0.0001), " attack_dx_on=", snappedf(attack_rm_on, 0.0001), " walk_dx_off=", snappedf(walk_rm_off, 0.0001), " scale=", rm_scale, " restart_on=", game.eve.graph.root_motion_enabled and game.tachy.graph.root_motion_enabled, " ok=", rm_ok)
	if not rm_ok: errors += 1
	var rm_travel_ok: bool = _verify_root_motion_travel(game)
	print("SCENARIO 0B ROOT_MOTION_TRAVEL ok=", rm_travel_ok)
	if not rm_travel_ok: errors += 1

	# 1. Combo Graph: Idle -> Light1 -> Light2 -> Light3
	_place_close(game, 1.55)
	var saw_l1 := false
	var saw_l2 := false
	var saw_l3 := false
	for t in 130:
		await physics_frame
		var p1 := _idle()
		if t == 1:
			p1.light = true
		elif t >= 12 and t <= 80 and t % 6 == 0:
			if game.eve.graph.state in ["Light1", "Light2"]:
				p1.light = true
		game.simulate(dt, p1, _idle())
		if game.eve.graph.state == "Light1": saw_l1 = true
		if game.eve.graph.state == "Light2": saw_l2 = true
		if game.eve.graph.state == "Light3": saw_l3 = true
	var s1_ok: bool = saw_l1 and saw_l2 and saw_l3 and game.tachy.hp < 95.0
	print("SCENARIO 1 COMBO l1=", saw_l1, " l2=", saw_l2, " l3=", saw_l3, " tachy_hp=", snappedf(game.tachy.hp, 0.1), " ok=", s1_ok)
	if not s1_ok: errors += 1

	# 2. Guard & exact 8% chip damage + NM reaction
	_place_close(game, 1.50)
	var s2_guard := false
	for t in 60:
		await physics_frame
		var p1 := _idle()
		var p2 := {"move_x": 0.0, "guard": true, "light": false, "heavy": false, "evade": false}
		if t == 18: # Just Parry window expired!
			p1.light = true
		game.simulate(dt, p1, p2)
		if game.last_event == "GUARD":
			s2_guard = true
	var expected_chip_hp: float = 100.0 - 9.0 * 0.08
	var s2_ok: bool = s2_guard and absf(game.tachy.hp - expected_chip_hp) < 0.08 and game.tachy.posture < 100.0 and game.tachy.nm_peak_delta > 0.002
	print("SCENARIO 2 GUARD event=", s2_guard, " tachy_hp=", snappedf(game.tachy.hp, 0.01), " exp=", snappedf(expected_chip_hp, 0.01), " posture=", snappedf(game.tachy.posture, 0.1), " nm_peak=", snappedf(game.tachy.nm_peak_delta, 0.001), " ok=", s2_ok)
	if not s2_ok: errors += 1

	# 3. Just Parry -> Parry Counter
	_place_close(game, 1.55)
	var saw_parry := false
	var saw_stagger := false
	var saw_counter := false
	var parry_t := -1
	for t in 130:
		await physics_frame
		var p1 := _idle()
		var p2 := _idle()
		if t == 1:
			p1.heavy = true
		if t >= 10 and not saw_parry and t <= 18:
			p2.guard = true
		if saw_parry and t >= parry_t + 6 and t <= parry_t + 20 and not saw_counter:
			p2.heavy = true
		game.simulate(dt, p1, p2)
		if game.last_event == "JUST_PARRY" and not saw_parry:
			saw_parry = true
			parry_t = t
		if game.eve.graph.state == "ParryStagger":
			saw_stagger = true
		if game.tachy.graph.state == "ParryCounter":
			saw_counter = true
	var s3_ok: bool = saw_parry and saw_stagger and saw_counter and is_equal_approx(game.tachy.hp, 100.0) and game.eve.hp < 90.0
	print("SCENARIO 3 PARRY jp=", saw_parry, " stagger=", saw_stagger, " counter=", saw_counter, " tachy_hp=", snappedf(game.tachy.hp, 0.1), " eve_hp=", snappedf(game.eve.hp, 0.1), " ok=", s3_ok)
	if not s3_ok: errors += 1

	# 4. Guard Break (posture depleted -> Groggy + guard_lock_timer >= 0.9s)
	_place_close(game, 1.50)
	var saw_gb := false
	var saw_groggy := false
	var max_lock := 0.0
	for t in 260:
		await physics_frame
		var p1 := _idle()
		var p2 := {"move_x": 0.0, "guard": true, "light": false, "heavy": false, "evade": false}
		# Keep Tachy pinned at close range for reliable 3-heavy guard-break check.
		if t >= 20 and game.eve.graph.is_neutral() and not saw_gb:
			if absf(game.tachy.position.x - game.eve.position.x) > 1.7:
				p1.move_x = 1.0
			else:
				p1.heavy = true
		game.simulate(dt, p1, p2)
		if game.last_event == "GUARD_BREAK": saw_gb = true
		if game.tachy.graph.state == "Groggy": saw_groggy = true
		max_lock = maxf(max_lock, game.tachy.guard_lock_timer)
		if saw_gb and saw_groggy:
			break
	var s4_ok: bool = saw_gb and saw_groggy and max_lock >= 0.90
	print("SCENARIO 4 GUARD_BREAK gb=", saw_gb, " groggy=", saw_groggy, " max_lock=", snappedf(max_lock, 0.02), " posture=", snappedf(game.tachy.posture, 0.1), " ok=", s4_ok)
	if not s4_ok: errors += 1

	# 5. Evade i-frames
	_place_close(game, 1.50)
	var saw_evade := false
	for t in 45:
		await physics_frame
		var p1 := _idle()
		var p2 := _idle()
		if t == 1:
			p1.light = true
			p2.evade = true
			p2.move_x = 1.0
		game.simulate(dt, p1, p2)
		if game.last_event == "EVADE":
			saw_evade = true
	var s5_ok: bool = saw_evade and is_equal_approx(game.tachy.hp, 100.0) and is_equal_approx(game.tachy.posture, 100.0)
	print("SCENARIO 5 EVADE ev=", saw_evade, " tachy_hp=", snappedf(game.tachy.hp, 0.1), " posture=", snappedf(game.tachy.posture, 0.1), " ok=", s5_ok)
	if not s5_ok: errors += 1

	# 6. Full CPU vs CPU match to KO + camera smoothness gate
	game.mode_idx = 1
	game.restart_round()
	var hair_errs := 0
	var out_of_bounds := false
	var non_finite := false
	var ticks := 0
	var prev_cam_pos: Vector3 = game._camera.position
	var prev_cam_dp_vec := Vector3.ZERO
	var prev_cam_yaw: float = float(game.tekken_cam.telemetry().yaw_deg)
	var prev_cam_dist: float = float(game.tekken_cam.telemetry().dist)
	var max_cam_dp := 0.0
	var max_cam_acc := 0.0
	var max_cam_dy := 0.0
	var max_cam_dd := 0.0
	while ticks < 3600 and not game.round_over:
		await physics_frame
		game.simulate(dt)
		ticks += 1
		var cpos: Vector3 = game._camera.position
		var ctm: Dictionary = game.tekken_cam.telemetry()
		var dp_vec: Vector3 = cpos - prev_cam_pos
		if ticks >= 2:
			max_cam_dp = maxf(max_cam_dp, dp_vec.length())
			if ticks >= 3:
				max_cam_acc = maxf(max_cam_acc, (dp_vec - prev_cam_dp_vec).length())
			max_cam_dy = maxf(max_cam_dy, absf(float(ctm.yaw_deg) - prev_cam_yaw))
			max_cam_dd = maxf(max_cam_dd, absf(float(ctm.dist) - prev_cam_dist))
		prev_cam_pos = cpos
		prev_cam_dp_vec = dp_vec
		prev_cam_yaw = float(ctm.yaw_deg)
		prev_cam_dist = float(ctm.dist)
		if absf(game.eve.position.x) > 3.45 or absf(game.tachy.position.x) > 3.45 or absf(game.eve.position.z) > 1.10 or absf(game.tachy.position.z) > 1.10:
			out_of_bounds = true
		hair_errs += game.eve.avatar.hair.audit_errors() + game.tachy.avatar.hair.audit_errors()
	# Step 10 more frames so KO knockdown settles cleanly.
	for _k in 10:
		await physics_frame
		game.simulate(dt)
		hair_errs += game.eve.avatar.hair.audit_errors() + game.tachy.avatar.hair.audit_errors()
	for f in [game.eve, game.tachy]:
		for k in f._last_pts:
			if not (f._last_pts[k] as Vector3).is_finite():
				non_finite = true
	var loser = game.tachy if game.winner == "eve" else game.eve
	var eg: float = game.eve.avatar.hair.min_face_gap()
	var tg: float = game.tachy.avatar.hair.min_face_gap()
	var cam_smooth_ok: bool = max_cam_dp < 0.14 and max_cam_acc < 0.10 and max_cam_dy < 1.15 and max_cam_dd < 0.10
	var s6_ok: bool = game.round_over and game.winner in ["eve", "tachy"] and is_equal_approx(loser.hp, 0.0) and loser.graph.state == "KnockDown" and not out_of_bounds and not non_finite and hair_errs == 0 and eg >= 0.00149 and tg >= 0.00149 and cam_smooth_ok
	print("SCENARIO 6 CPU_VS_CPU ticks=", ticks, " winner=", game.winner, " eve_hp=", snappedf(game.eve.hp, 0.1), " tachy_hp=", snappedf(game.tachy.hp, 0.1), " loser_st=", loser.graph.state, " hair_errs=", hair_errs, " gaps_mm=", snappedf(eg*1000.0,0.01), "/", snappedf(tg*1000.0,0.01), " cam_dp=", snappedf(max_cam_dp,0.001), " cam_acc=", snappedf(max_cam_acc,0.001), " cam_dy=", snappedf(max_cam_dy,0.01), " cam_dd=", snappedf(max_cam_dd,0.001), " smooth_ok=", cam_smooth_ok, " ok=", s6_ok)
	if not s6_ok: errors += 1

	# 7A. Sword Grip Calibration Audit (Eve & Tachy across Idle/Light1/Heavy/GuardHold)
	game.mode_idx = 0
	game.restart_round()
	var grip_max_dist := 0.0
	var grip_min_dot := 1.0
	for st_name in ["Idle", "Light1", "Heavy", "GuardHold"]:
		game.eve.graph.transition_to(st_name, true)
		game.tachy.graph.transition_to(st_name, true)
		var g_in := _idle()
		g_in.guard = (st_name == "GuardHold")
		for _f in 6:
			await physics_frame
			game.simulate(dt, g_in, g_in)
		for f in [game.eve, game.tachy]:
			var fist_c: Vector3 = f.avatar.right_fist_center_world()
			var hilt_o: Vector3 = f.sword.global_position
			var g_axis: Vector3 = f.avatar.right_grip_axis_world()
			var b_axis: Vector3 = f.sword.global_transform.basis.y.normalized()
			var gd: float = hilt_o.distance_to(fist_c)
			var ga: float = b_axis.dot(g_axis)
			grip_max_dist = maxf(grip_max_dist, gd)
			grip_min_dot = minf(grip_min_dot, ga)
	var s7a_ok: bool = grip_max_dist < 0.045 and grip_min_dot > 0.88
	print("SCENARIO 7A SWORD_GRIP max_dist_m=", snappedf(grip_max_dist, 0.001), " min_axis_dot=", snappedf(grip_min_dot, 0.001), " ok=", s7a_ok)
	if not s7a_ok: errors += 1

	# 7B. 3D Sidestep Dodge against linear non-tracking Heavy
	_place_close(game, 1.50)
	var saw_ss := false
	for t in 48:
		await physics_frame
		var p1 := _idle()
		var p2 := _idle()
		if t == 1:
			p1.heavy = true
		if t == 10:
			p2.sidestep = -1
		game.simulate(dt, p1, p2)
		if game.last_event == "SIDESTEP":
			saw_ss = true
	var s7b_ok: bool = saw_ss and is_equal_approx(game.tachy.hp, 100.0) and absf(game.tachy.position.z) > 0.22
	print("SCENARIO 7B SIDESTEP ev=", saw_ss, " tachy_hp=", snappedf(game.tachy.hp, 0.1), " tachy_z=", snappedf(game.tachy.position.z, 0.01), " ok=", s7b_ok)
	if not s7b_ok: errors += 1

	# 7C. Tekken Cam Orbit + Slow-Mo + Corner KO Framing + Smoothness
	game.restart_round()
	game.eve.position = Vector3(2.15, 0.0, 0.0)
	game.tachy.position = Vector3(3.30, 0.0, 0.0)
	game.tachy.hp = 10.0
	game._update_camera(1.0)
	var min_ts := 1.0
	var ko_ticks := 0
	var ko_prev_pos: Vector3 = game._camera.position
	var ko_max_dp := 0.0
	for t in 85:
		await physics_frame
		var p1 := _idle()
		if t == 2:
			p1.heavy = true
		game.simulate(dt, p1, _idle())
		if t >= 1:
			ko_max_dp = maxf(ko_max_dp, game._camera.position.distance_to(ko_prev_pos))
		ko_prev_pos = game._camera.position
		min_ts = minf(min_ts, float(game.tekken_cam.telemetry().time_scale))
		if game.round_over:
			ko_ticks += 1
			if ko_ticks >= 45:
				break
	var tm: Dictionary = game.tekken_cam.telemetry()
	var cam: Camera3D = game._camera
	var frame_ok := true
	var out_coords := []
	for f in [game.eve, game.tachy]:
		for k in ["Head", "LowerTorso"]:
			var wp: Vector3 = f.to_global(f._last_pts[k])
			if cam.is_position_behind(wp):
				frame_ok = false
			var sp: Vector2 = cam.unproject_position(wp)
			out_coords.append([f.role, k, int(sp.x), int(sp.y)])
			if sp.x < 0.0 or sp.x > 1152.0 or sp.y < 0.0 or sp.y > 720.0:
				frame_ok = false
	var half_h_rad: float = atan(tan(deg_to_rad(cam.fov * 0.5)) * (1152.0 / 720.0))
	var yr: float = deg_to_rad(float(tm.yaw_deg))
	var dz_wall: float = maxf(0.1, cam.position.z + 4.8)
	var x_left: float = cam.position.x + dz_wall * tan(-yr - half_h_rad)
	var x_right: float = cam.position.x + dz_wall * tan(-yr + half_h_rad)
	var wall_ok: bool = (x_left >= -6.82 and x_right <= 6.82)
	var s7c_ok: bool = str(tm.event) == "KO_ORBIT" and absf(float(tm.yaw_deg)) > 4.0 and min_ts < 0.75 and frame_ok and wall_ok and ko_max_dp < 0.14
	print("SCENARIO 7C TEKKEN_KO ev=", tm.event, " yaw=", snappedf(float(tm.yaw_deg), 0.1), " min_ts=", snappedf(min_ts, 0.02), " ko_dp=", snappedf(ko_max_dp, 0.001), " wall_x=[", snappedf(x_left, 0.01), ",", snappedf(x_right, 0.01), "] wall_ok=", wall_ok, " frame_ok=", frame_ok, " pts=", out_coords, " ok=", s7c_ok)
	if not s7c_ok: errors += 1

	print("VERSUS_VERIFY errors=", errors)
	quit(1 if errors else 0)
