extends Node3D

const Arena = preload("arena.gd")
const SbMotion = preload("sb_motion.gd")
const VersusFighter = preload("versus_fighter.gd")
const GraphHud = preload("graph_hud.gd")
const EzClothTuner = preload("ezcloth_tuner.gd")
const TekkenCamera = preload("tekken_camera.gd")

const MODES := ["P1 vs CPU", "CPU vs CPU", "P1 vs P2"]

var arena := Arena.new()
var motions := SbMotion.new()
var eve := VersusFighter.new()
var tachy := VersusFighter.new()
var hud := GraphHud.new()
var ez_tuner := EzClothTuner.new()
var tekken_cam := TekkenCamera.new()

var mode_idx := 0
var nm_enabled := true
var match_timer := 99.0
var round_over := false
var winner := ""
var eve_wins := 0
var tachy_wins := 0
var hitstop_timer := 0.0
var shake_timer := 0.0
var shake_dur := 0.14
var shake_amp := 0.0
var shake_phase := 0.0
var last_event := ""
var _camera: Camera3D
var spark_ring: MeshInstance3D
var spark_rays: Array[MeshInstance3D] = []
var spark_age := 10.0
var spark_pos := Vector3.ZERO

# One-shot edge input queues for responsive fighting controls.
var _p1_q := {"light": false, "heavy": false, "evade": false, "sidestep": 0}
var _p2_q := {"light": false, "heavy": false, "evade": false, "sidestep": 0}

func _ready() -> void:
	add_child(arena)
	motions.load_file("res://local/nm/fighter_motions.json")
	add_child(eve)
	add_child(tachy)
	eve.setup("eve", 1.0, motions, -1.25)
	tachy.setup("tachy", -1.0, motions, 1.25)

	spark_ring = arena.ring(0.32, Color("ffd46b"))
	spark_ring.rotation.x = PI * 0.5
	spark_ring.visible = false
	for i in 8:
		var r := arena.box(Vector3(0.012, 0.16, 0.012), Vector3.ZERO, Color("ffe388") if i % 2 else Color.WHITE, true)
		r.visible = false
		spark_rays.append(r)

	_camera = get_viewport().get_camera_3d()
	add_child(hud)
	hud.setup(eve, tachy, tekken_cam, false)

	var hair_map := {}
	var avatar_map := {}
	if eve.avatar.hair:
		hair_map["EVE"] = eve.avatar.hair
	if tachy.avatar.hair:
		hair_map["TACHY"] = tachy.avatar.hair
	if not eve.avatar.hair_materials.is_empty():
		avatar_map["EVE"] = eve.avatar
	if not tachy.avatar.hair_materials.is_empty():
		avatar_map["TACHY"] = tachy.avatar
	add_child(ez_tuner)
	ez_tuner.setup(hair_map, false, avatar_map)
	ez_tuner.toggle_btn.position = Vector2(1006, 108)
	ez_tuner.toggle_btn.custom_minimum_size = Vector2(122, 30)
	ez_tuner.panel.position = Vector2(822, 142)

	_update_camera(1.0)
	hud.update_state(match_timer, MODES[mode_idx], _score_text(), 0.0)
	print("VERSUS_READY ", scene_file_path, " clips=", motions.clips.size(), " root_motion=", eve.graph.root_motion_enabled)

func _score_text() -> String:
	return "EVE %d  —  %d TACHY" % [eve_wins, tachy_wins]

func restart_round() -> void:
	match_timer = 99.0
	round_over = false
	winner = ""
	hitstop_timer = 0.0
	shake_timer = 0.0
	shake_dur = 0.14
	shake_amp = 0.0
	shake_phase = 0.0
	spark_age = 10.0
	last_event = ""
	_p1_q = {"light": false, "heavy": false, "evade": false, "sidestep": 0}
	_p2_q = {"light": false, "heavy": false, "evade": false, "sidestep": 0}
	tekken_cam.reset()
	eve.reset_match(-1.25, 1.0)
	tachy.reset_match(1.25, -1.0)
	spark_ring.visible = false
	for r in spark_rays:
		r.visible = false
	_update_camera(1.0)
	hud.show_callout("FIGHT!", Color("56efda"), 0.85)
	hud.update_state(match_timer, MODES[mode_idx], _score_text(), 0.0)

func _spawn_spark(pos: Vector3, col: Color, strength := 1.0) -> void:
	spark_pos = pos
	spark_age = 0.0
	spark_ring.material_override.albedo_color = col
	spark_ring.position = pos
	spark_ring.visible = true
	for r in spark_rays:
		r.material_override.albedo_color = col
		r.visible = true
	shake_dur = clampf(0.10 + 0.06 * strength, 0.10, 0.22)
	shake_timer = shake_dur
	shake_amp = clampf(0.020 * strength, 0.010, 0.038)

func _read_p1_input() -> Dictionary:
	var mv := 0.0
	if Input.is_key_pressed(KEY_A): mv -= 1.0
	if Input.is_key_pressed(KEY_D): mv += 1.0
	var inp := {
		"move_x": mv,
		"guard": Input.is_key_pressed(KEY_SPACE),
		"light": bool(_p1_q.light),
		"heavy": bool(_p1_q.heavy),
		"evade": bool(_p1_q.evade),
		"sidestep": int(_p1_q.sidestep),
	}
	_p1_q = {"light": false, "heavy": false, "evade": false, "sidestep": 0}
	return inp

func _read_p2_input() -> Dictionary:
	var mv := 0.0
	if Input.is_key_pressed(KEY_LEFT): mv -= 1.0
	if Input.is_key_pressed(KEY_RIGHT): mv += 1.0
	var inp := {
		"move_x": mv,
		"guard": Input.is_key_pressed(KEY_DOWN),
		"light": bool(_p2_q.light),
		"heavy": bool(_p2_q.heavy),
		"evade": bool(_p2_q.evade),
		"sidestep": int(_p2_q.sidestep),
	}
	_p2_q = {"light": false, "heavy": false, "evade": false, "sidestep": 0}
	return inp

func _resolve_attack(atk: VersusFighter, def: VersusFighter, atk_res: Dictionary, def_res: Dictionary) -> void:
	if not bool(atk_res.active_hitbox):
		return
	if atk.swing_token == def.last_hit_token:
		return
	var seg_a: Array[Vector3] = atk.blade_segment()
	var seg_b: Array[Vector3] = def.blade_segment()
	var pair: PackedVector3Array = Geometry3D.get_closest_points_between_segments(seg_a[0], seg_a[1], seg_b[0], seg_b[1])
	var blade_dist: float = pair[0].distance_to(pair[1])
	var delta_xz := Vector2(def.position.x - atk.position.x, def.position.z - atk.position.z)
	var atk_fwd := Vector2(sin(atk.facing_yaw), cos(atk.facing_yaw))
	var nd: Dictionary = atk_res.node
	var reach: float = float(nd.get("reach", 2.15))
	var facing_ok: bool = delta_xz.dot(atk_fwd) >= -0.35
	if not (facing_ok and (delta_xz.length() <= reach or blade_dist <= 0.55)):
		return

	def.last_hit_token = atk.swing_token
	var def_info: Dictionary = def.graph.phase_info()
	var is_evade: bool = bool(def_info.iframe)
	var is_sidestep: bool = bool(def_res.get("sidestep_active", false))
	var is_guarding: bool = (def.graph.state in ["GuardHold", "GuardHit"])
	var is_just_parry: bool = (def.parry_timer > 0.0 and def.guard_lock_timer <= 0.0 and def.graph.is_neutral()) or (is_guarding and def.parry_timer > 0.0)
	var hit_dir_xz: Vector2 = delta_xz.normalized() if delta_xz.length_squared() > 1e-6 else atk_fwd
	var dmg_mult: float = 1.20 if atk.sidestep_punish_timer > 0.0 else 1.0
	var result: String = def.apply_hit(nd, hit_dir_xz, is_guarding, is_just_parry, is_evade, is_sidestep, dmg_mult)
	var contact_pos: Vector3 = (atk.world_center() + def.world_center()) * 0.5 + Vector3(0.0, 0.2, 0.15)
	if blade_dist < 1.2:
		contact_pos = (pair[0] + pair[1]) * 0.5
	var cam_side: float = 1.0 if (def.position.z >= atk.position.z) else -1.0
	last_event = result

	match result:
		"SIDESTEP":
			_spawn_spark(def.world_center(), Color("5caeff"), 0.7)
			hud.show_callout("SIDESTEP!", Color("5caeff"), 0.65)
			tekken_cam.trigger("SIDE_PUNISH", 1.0 if def.position.z >= 0.0 else -1.0, def.world_center())
		"EVADE":
			_spawn_spark(def.world_center(), Color("5caeff"), 0.5)
			hud.show_callout("EVADE!", Color("5caeff"), 0.55)
		"JUST_PARRY":
			atk.apply_parry_stagger(-hit_dir_xz)
			_spawn_spark(contact_pos, Color("ffd46b"), 1.35)
			hitstop_timer = 0.095 * float(atk.graph.tuning.hitstop_scale)
			hud.show_callout("JUST PARRY!", Color("ffd46b"), 0.90)
			tekken_cam.trigger("JUST_PARRY", cam_side, contact_pos)
		"GUARD_BREAK":
			atk.graph.notify_hit_connected()
			atk.combo_count += 1
			atk.combo_timer = 1.6
			_spawn_spark(contact_pos, Color("ff5c6c"), 1.6)
			hitstop_timer = 0.11 * float(atk.graph.tuning.hitstop_scale)
			hud.show_callout("GUARD BREAK!", Color("ff5c6c"), 1.15)
			tekken_cam.trigger("GUARD_BREAK", -cam_side, contact_pos)
		"GUARD":
			_spawn_spark(contact_pos, Color("ffe29c"), 0.75)
			hitstop_timer = 0.04 * float(atk.graph.tuning.hitstop_scale)
		"KO":
			atk.graph.notify_hit_connected()
			atk.combo_count += 1
			atk.combo_timer = 2.0
			_spawn_spark(contact_pos, Color("ff5c6c"), 1.9)
			hitstop_timer = 0.16 * float(atk.graph.tuning.hitstop_scale)
			round_over = true
			winner = atk.role
			if winner == "eve": eve_wins += 1
			else: tachy_wins += 1
			hud.show_callout(("EVE" if winner == "eve" else "TACHY") + " WINS!", Color("56efda") if winner == "eve" else Color("ffa85b"), 4.0)
			tekken_cam.trigger("KO_ORBIT", 1.0 if winner == "eve" else -1.0, contact_pos)
		"HIT":
			atk.graph.notify_hit_connected()
			atk.combo_count += 1
			atk.combo_timer = 1.45
			var is_cnt: bool = (str(nd.get("level", "")) == "counter")
			var is_hvy: bool = (str(nd.get("level", "")) in ["heavy", "counter"])
			_spawn_spark(contact_pos, Color("56efda") if is_cnt else Color("ffa85b"), 1.25 if is_cnt else 0.90)
			hitstop_timer = float(nd.get("hitstop", 0.05)) * float(atk.graph.tuning.hitstop_scale)
			if dmg_mult > 1.05:
				hud.show_callout("SIDE PUNISH!", Color("56efda"), 0.75)
				tekken_cam.trigger("SIDE_PUNISH", cam_side, contact_pos)
			elif is_cnt:
				hud.show_callout("COUNTER!", Color("56efda"), 0.85)
				tekken_cam.trigger("COMBO_PUNCH", cam_side, contact_pos)
			elif is_hvy or atk.combo_count >= 2:
				tekken_cam.trigger("COMBO_PUNCH", cam_side, contact_pos)

func _transfer_corner_pushback(def: VersusFighter, atk: VersusFighter) -> void:
	var near_right: bool = (def.position.x >= 3.34 and def.push_vel_xz.x > 0.2)
	var near_left: bool = (def.position.x <= -3.34 and def.push_vel_xz.x < -0.2)
	if near_right or near_left:
		var blocked_vx: float = def.push_vel_xz.x
		atk.push_vel_xz.x -= blocked_vx * 0.55
		atk.push_vel = atk.push_vel_xz.x
		def.push_vel_xz.x = 0.0
		def.push_vel = 0.0

func _resolve_pushbox() -> void:
	var min_sep := 0.86
	var delta_xz := Vector2(tachy.position.x - eve.position.x, tachy.position.z - eve.position.z)
	var dist: float = delta_xz.length()
	if dist < min_sep:
		var dir: Vector2 = delta_xz / dist if dist > 1e-4 else Vector2(1.0, 0.0)
		var push: float = (min_sep - dist) * 0.5
		eve.position.x = clampf(eve.position.x - dir.x * push, -3.4, 3.4)
		eve.position.z = clampf(eve.position.z - dir.y * push, -1.05, 1.05)
		tachy.position.x = clampf(tachy.position.x + dir.x * push, -3.4, 3.4)
		tachy.position.z = clampf(tachy.position.z + dir.y * push, -1.05, 1.05)

func _update_fx(dt: float) -> void:
	if spark_age < 0.22:
		spark_age += dt
		spark_ring.scale = Vector3.ONE * (0.25 + spark_age * 4.5)
		spark_ring.visible = true
		for i in spark_rays.size():
			var ray: MeshInstance3D = spark_rays[i]
			ray.visible = true
			var ang: float = float(i) * TAU / spark_rays.size()
			ray.rotation.z = ang
			ray.position = spark_pos + Vector3(cos(ang), sin(ang), 0.0) * (0.08 + spark_age * 2.1)
			ray.scale.y = maxf(0.05, 1.0 - spark_age / 0.22)
	else:
		spark_ring.visible = false
		for r in spark_rays:
			r.visible = false

func _update_camera(dt: float) -> void:
	if not _camera:
		return
	var shake_vec := Vector3.ZERO
	if shake_timer > 0.0:
		shake_timer = maxf(0.0, shake_timer - dt)
		shake_phase += dt * 42.0
		var decay: float = smoothstep(0.0, 1.0, shake_timer / maxf(0.01, shake_dur))
		shake_vec = Vector3(sin(shake_phase) * shake_amp * decay, cos(shake_phase * 1.37) * shake_amp * 0.7 * decay, 0.0)
	var axis_yaw: float = atan2(tachy.position.z - eve.position.z, maxf(0.65, absf(tachy.position.x - eve.position.x)))
	tekken_cam.update(_camera, dt, eve.camera_core_points(), tachy.camera_core_points(), axis_yaw, shake_vec)

func _physics_process(dt: float) -> void:
	simulate(dt)

func simulate(dt: float, p1_override: Dictionary = {}, p2_override: Dictionary = {}) -> void:
	if not motions.loaded:
		return
	var sim_dt: float = dt * tekken_cam.effective_time_scale()
	_update_fx(sim_dt)
	if hitstop_timer > 0.0:
		hitstop_timer = maxf(0.0, hitstop_timer - sim_dt)
		_update_camera(dt)
		hud.update_state(match_timer, MODES[mode_idx], _score_text(), dt)
		return

	if not round_over:
		match_timer = maxf(0.0, match_timer - sim_dt)
		if match_timer <= 0.0:
			round_over = true
			winner = "eve" if eve.hp >= tachy.hp else "tachy"
			if winner == "eve": eve_wins += 1
			else: tachy_wins += 1
			hud.show_callout("TIME OVER  ·  " + winner.to_upper() + " WINS", Color("ffd46b"), 4.0)
			tekken_cam.trigger("KO_ORBIT", 1.0 if winner == "eve" else -1.0, (eve.world_center() + tachy.world_center()) * 0.5)

	var p1_in: Dictionary = p1_override if not p1_override.is_empty() else (
		eve.compute_ai_input(tachy, sim_dt) if mode_idx == 1 else _read_p1_input()
	)
	var p2_in: Dictionary = p2_override if not p2_override.is_empty() else (
		_read_p2_input() if mode_idx == 2 else tachy.compute_ai_input(eve, sim_dt)
	)

	var e_res: Dictionary = eve.step_fighter(sim_dt, p1_in, nm_enabled, tachy.position)
	var t_res: Dictionary = tachy.step_fighter(sim_dt, p2_in, nm_enabled, eve.position)
	_transfer_corner_pushback(eve, tachy)
	_transfer_corner_pushback(tachy, eve)
	_resolve_pushbox()

	if not round_over:
		_resolve_attack(eve, tachy, e_res, t_res)
	if not round_over:
		_resolve_attack(tachy, eve, t_res, e_res)

	_update_camera(dt)
	hud.update_state(match_timer, MODES[mode_idx], _score_text(), dt)

func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.keycode:
		KEY_J: _p1_q.light = true
		KEY_K: _p1_q.heavy = true
		KEY_L: _p1_q.evade = true
		KEY_W: _p1_q.sidestep = -1
		KEY_S: _p1_q.sidestep = 1
		KEY_KP_1: _p2_q.light = true
		KEY_KP_2: _p2_q.heavy = true
		KEY_KP_3: _p2_q.evade = true
		KEY_UP: _p2_q.sidestep = -1
		KEY_KP_0: _p2_q.sidestep = 1
		KEY_C:
			tekken_cam.params.enabled = not bool(tekken_cam.params.enabled)
			hud.sync_from_graph()
			hud.show_callout("TEKKEN CAM ON" if bool(tekken_cam.params.enabled) else "CLASSIC 2.5D", Color("56efda"), 0.85)
		KEY_G: hud.toggle_graph()
		KEY_M: hud.toggle_root_motion()
		KEY_T: ez_tuner.toggle_panel()
		KEY_V: ez_tuner.toggle_overlay()
		KEY_N: nm_enabled = not nm_enabled
		KEY_F1:
			mode_idx = (mode_idx + 1) % MODES.size()
			hud.show_callout(MODES[mode_idx], Color("56efda"), 0.85)
		KEY_R: restart_round()
