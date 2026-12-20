extends Node3D

const Arena = preload("arena.gd")
const Avatar = preload("avatar.gd")
const Body = preload("full_body.gd")
const SbMotion = preload("sb_motion.gd")
const EzClothTuner = preload("ezcloth_tuner.gd")

const TEAL := Color("56efda")
const ORANGE := Color("ffa85b")

const REELS := [
	{
		"label": "LINK COMBO",
		"duration": 6.4,
		"eve": [{"at": 0.0, "clip": "Eve_Sword_Beta_Link_Attack"}],
		"tachy": [{"at": 0.0, "clip": "M_Tachy_ComboAttack"}],
		"hits": [0.92, 1.88, 3.02, 4.18, 5.25],
	},
	{
		"label": "CRESCENT  /  PARRY",
		"duration": 3.0,
		"eve": [{"at": 0.0, "clip": "Eve_Sword_CrescentSlash"}],
		"tachy": [{"at": 0.0, "clip": "M_Tachy_ParrySlash"}],
		"hits": [0.62, 1.48],
	},
	{
		"label": "PARRY  /  STRONG",
		"duration": 3.2,
		"eve": [
			{"at": 0.0, "clip": "P_Eve_Sword_Normal_JustParryLeft"},
			{"at": 1.25, "clip": "P_Eve_Guard_Hit_Strong_Back"},
		],
		"tachy": [
			{"at": 0.0, "clip": "M_Tachy_StrongSlash"},
			{"at": 1.95, "clip": "Result_Hit_Stand_Strong_Bw"},
		],
		"hits": [0.55, 1.30, 2.02],
	},
]

@export_group("EzCloth Live Tuning")
@export var ezcloth_enabled := true:
	set(v):
		ezcloth_enabled = v
		_push_export_param("enabled", v)
@export var sim_mesh_overlay := false:
	set(v):
		sim_mesh_overlay = v
		_push_export_param("debug_sim_mesh", v)
@export_range(0.10, 1.00, 0.01) var stiffness := 0.78:
	set(v):
		stiffness = v
		_push_export_param("stiffness", v)
@export_range(0.00, 1.00, 0.01) var lateral_stiffness := 0.42:
	set(v):
		lateral_stiffness = v
		_push_export_param("lateral_stiffness", v)
@export_range(0.00, 1.00, 0.01) var bend_stiffness := 0.30:
	set(v):
		bend_stiffness = v
		_push_export_param("bend_stiffness", v)
@export_range(0.01, 0.45, 0.01) var damping := 0.12:
	set(v):
		damping = v
		_push_export_param("damping", v)
@export_range(0.20, 2.00, 0.05) var local_range_scale := 1.00:
	set(v):
		local_range_scale = v
		_push_export_param("local_range_scale", v)
@export_range(0.00, 1.00, 0.01) var local_range_stiffness := 0.30:
	set(v):
		local_range_stiffness = v
		_push_export_param("local_range_stiffness", v)
@export_range(1.00, 8.00, 0.25) var face_clearance_mm := 1.50:
	set(v):
		face_clearance_mm = v
		_push_export_param("face_clearance_mm", v)
@export_range(0.00, 2.00, 0.05) var gravity_scale := 1.00:
	set(v):
		gravity_scale = v
		_push_export_param("gravity_scale", v)
@export_range(0.00, 2.50, 0.05) var wind_strength := 0.00:
	set(v):
		wind_strength = v
		_push_export_param("wind_strength", v)
@export_range(1, 6, 1) var iterations := 3:
	set(v):
		iterations = v
		_push_export_param("iterations", v)

@export_group("Hair Translucency")
@export_range(0.25, 1.00, 0.01) var bangs_opacity := 1.0:
	set(v):
		bangs_opacity = v
		_push_hair_mat_param("bangs_opacity", v)
@export_range(0.15, 1.00, 0.01) var wisp_opacity := 1.0:
	set(v):
		wisp_opacity = v
		_push_hair_mat_param("wisp_opacity", v)
@export_range(0.60, 2.20, 0.05) var wisp_softness := 1.0:
	set(v):
		wisp_softness = v
		_push_hair_mat_param("wisp_softness", v)
@export_range(0.25, 0.85, 0.02) var wisp_u_cutoff := 0.50:
	set(v):
		wisp_u_cutoff = v
		_push_hair_mat_param("wisp_u_cutoff", v)
@export_range(0.00, 0.60, 0.02) var rim_translucency := 0.24:
	set(v):
		rim_translucency = v
		_push_hair_mat_param("rim_translucency", v)

var arena := Arena.new()
var motions := SbMotion.new()
var eve := Avatar.new()
var tachy := Avatar.new()
var eve_body := Body.new()
var tachy_body := Body.new()
var eve_sword := Node3D.new()
var tachy_sword := Node3D.new()
var ez_tuner := EzClothTuner.new()

var reel := 0
var elapsed := 0.0
var nm_active := true
var slow := false
var looping := true
var cam_mode := 0
var _hit_cursor := 0
var _last_clip_eve := ""
var _last_clip_tachy := ""
var _eve_pts: Dictionary = {}
var _tachy_pts: Dictionary = {}
var _eve_nm_age := 10.0
var _tachy_nm_age := 10.0
var _ready_done := false
var _hud_layer := CanvasLayer.new()
var readout := Label.new()
var _btn_row := HBoxContainer.new()
var _buttons: Array[Button] = []
var _status := Label.new()
var _camera: Camera3D
var sword_local_offset := Transform3D.IDENTITY

func _push_export_param(key: String, value: Variant) -> void:
	if not _ready_done:
		return
	for av in [eve, tachy]:
		if av.hair:
			av.hair.params[key] = value
	if ez_tuner.is_inside_tree():
		ez_tuner.sync_from_target()

func _push_hair_mat_param(key: String, value: float) -> void:
	if not _ready_done:
		return
	for av in [eve, tachy]:
		if av.has_method("set_hair_material_param"):
			av.set_hair_material_param(key, value)
	if ez_tuner.is_inside_tree():
		ez_tuner.sync_from_target()

func _build_katana(blade_col: Color, trim_col: Color, hilt_col: Color, emit_e: float) -> Node3D:
	var root_n := Node3D.new()
	var steel := StandardMaterial3D.new()
	steel.albedo_color = blade_col
	steel.metallic = 0.85
	steel.roughness = 0.30
	steel.emission_enabled = emit_e > 0.0
	steel.emission = blade_col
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
		root_n.add_child(mi)
	return root_n

func _ready() -> void:
	add_child(arena)
	add_child(eve_body)
	add_child(tachy_body)
	add_child(eve)
	add_child(tachy)

	motions.load_file("res://local/nm/character_motions.json")
	if not eve.load_skin("eve"):
		push_error("Failed to load eve.glb")
	if not tachy.load_skin("tachy"):
		push_error("Failed to load tachy.glb")
	eve.position = Vector3(-1.02, 0.0, 0.0)
	tachy.position = Vector3(1.02, 0.0, 0.0)

	eve_sword = _build_katana(Color("c8f4f8"), Color("72e0a8"), Color("18262e"), 0.22)
	tachy_sword = _build_katana(Color("2a3240"), Color("f2a93b"), Color("1d191c"), 0.06)
	add_child(eve_sword)
	add_child(tachy_sword)

	_camera = get_viewport().get_camera_3d()
	_hud()
	var hair_map: Dictionary = {}
	var avatar_map: Dictionary = {}
	if eve.hair:
		hair_map["EVE"] = eve.hair
	if tachy.hair:
		hair_map["TACHY"] = tachy.hair
	if not eve.hair_materials.is_empty():
		avatar_map["EVE"] = eve
	if not tachy.hair_materials.is_empty():
		avatar_map["TACHY"] = tachy
	add_child(ez_tuner)
	ez_tuner.setup(hair_map, true, avatar_map)
	_ready_done = true

	restart()
	print("SB_MOTION_READY ", scene_file_path, " clips=", motions.clips.size())

func _active_clip(track: Array, t: float) -> Dictionary:
	var chosen: Dictionary = track[0]
	for entry in track:
		var ed: Dictionary = entry
		if t >= float(ed.at):
			chosen = ed
	return chosen

func _actor_world_pts(av: Node3D, pts: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k in pts:
		out[k] = av.to_global(pts[k])
	return out

func restart() -> void:
	elapsed = 0.0
	_hit_cursor = 0
	_last_clip_eve = ""
	_last_clip_tachy = ""
	_eve_nm_age = 10.0
	_tachy_nm_age = 10.0
	eve.position = Vector3(-1.02, 0.0, 0.0)
	tachy.position = Vector3(1.02, 0.0, 0.0)
	eve.reset_pose()
	tachy.reset_pose()
	if eve.hair:
		eve.hair.reset_state()
	if tachy.hair:
		tachy.hair.reset_state()
	_sample_both(0.0)
	if not _eve_pts.is_empty():
		eve_body.setup(_actor_world_pts(eve, _eve_pts))
	if not _tachy_pts.is_empty():
		tachy_body.setup(_actor_world_pts(tachy, _tachy_pts))
	for part in eve_body.parts.values():
		part.freeze = not nm_active
	for part in tachy_body.parts.values():
		part.freeze = not nm_active
	_update_swords()
	_update_labels()

func _sample_both(t: float) -> void:
	var spec: Dictionary = REELS[reel]
	var ec: Dictionary = _active_clip(spec.eve, t)
	var tc: Dictionary = _active_clip(spec.tachy, t)
	var e_name: String = str(ec.clip)
	var t_name: String = str(tc.clip)
	if e_name != _last_clip_eve:
		eve.reset_pose()
		_last_clip_eve = e_name
	if t_name != _last_clip_tachy:
		tachy.reset_pose()
		_last_clip_tachy = t_name
	var ef := motions.sample(e_name, maxf(0.0, t - float(ec.at)))
	var tf := motions.sample(t_name, maxf(0.0, t - float(tc.at)))
	_eve_pts = eve.apply_animation_pose(ef, 1.0)
	_tachy_pts = tachy.apply_animation_pose(tf, -1.0)

func _update_swords() -> void:
	eve_sword.global_transform = eve.weapon_transform() * sword_local_offset
	tachy_sword.global_transform = tachy.weapon_transform() * sword_local_offset

func _physics_process(dt: float) -> void:
	simulate(dt)

func simulate(dt: float) -> void:
	if not motions.loaded:
		return
	elapsed += dt
	var spec: Dictionary = REELS[reel]
	if looping and elapsed >= float(spec.duration):
		restart()
		return
	_sample_both(elapsed)

	var hits: Array = spec.hits
	if nm_active and _hit_cursor < hits.size() and elapsed >= float(hits[_hit_cursor]):
		_hit_cursor += 1
		trigger_hit()

	var eve_w := _actor_world_pts(eve, _eve_pts)
	var tachy_w := _actor_world_pts(tachy, _tachy_pts)
	if nm_active and not eve_body.parts.is_empty() and not tachy_body.parts.is_empty():
		eve_body.drive(eve_w, dt)
		tachy_body.drive(tachy_w, dt)
		_eve_nm_age += dt
		_tachy_nm_age += dt
		var ew: float = 0.65 * (1.0 - smoothstep(0.18, 0.56, _eve_nm_age))
		var tw: float = 0.65 * (1.0 - smoothstep(0.18, 0.56, _tachy_nm_age))
		if ew > 0.001:
			eve.apply_nm_blend(_eve_pts, eve_body.output(), ew)
		if tw > 0.001:
			tachy.apply_nm_blend(_tachy_pts, tachy_body.output(), tw)

	_update_swords()
	for av in [eve, tachy]:
		if av.hair and av.rig and av.bones.has("Head"):
			var hw: Transform3D = av.rig.global_transform * av.rig.get_bone_global_pose(av.bones.Head)
			av.hair.tick(hw, dt)

	_update_camera()
	_update_readout()

func trigger_hit(strength := 0.85) -> void:
	if not nm_active or eve_body.parts.is_empty() or tachy_body.parts.is_empty():
		return
	_eve_nm_age = 0.0
	_tachy_nm_age = 0.0
	eve_body.hit(Vector3(-1.0, 0.15, 0.2), strength * 0.72)
	tachy_body.hit(Vector3(1.0, 0.15, -0.2), strength)

func _update_camera() -> void:
	if not _camera or cam_mode == 0:
		return
	if cam_mode == 1 and eve.rig and eve.bones.has("Head"):
		var hp: Vector3 = (eve.rig.global_transform * eve.rig.get_bone_global_pose(eve.bones.Head)).origin
		_camera.fov = 22.0
		_camera.position = hp + Vector3(0.46, 0.06, 0.92)
		_camera.look_at(hp + Vector3(0.0, 0.01, 0.0))
	elif cam_mode == 2 and tachy.rig and tachy.bones.has("Head"):
		var hp: Vector3 = (tachy.rig.global_transform * tachy.rig.get_bone_global_pose(tachy.bones.Head)).origin
		_camera.fov = 22.0
		_camera.position = hp + Vector3(-0.46, 0.06, 0.92)
		_camera.look_at(hp + Vector3(0.0, 0.01, 0.0))

func _hud() -> void:
	add_child(_hud_layer)
	var title := Label.new()
	title.text = "CHARACTER MOTION"
	title.position = Vector2(38, 22)
	title.add_theme_font_size_override("font_size", 28)
	_hud_layer.add_child(title)
	var sub := Label.new()
	sub.text = "UE ANIM  +  NM 16-BODY  +  EZCLOTH SIMMESH → BONE"
	sub.position = Vector2(40, 62)
	sub.modulate = TEAL
	sub.add_theme_font_size_override("font_size", 13)
	_hud_layer.add_child(sub)

	readout.position = Vector2(40, 582)
	readout.add_theme_font_size_override("font_size", 14)
	readout.modulate = ORANGE
	_hud_layer.add_child(readout)

	_status.position = Vector2(40, 86)
	_status.add_theme_font_size_override("font_size", 13)
	_status.modulate = Color("c8ddf0")
	_hud_layer.add_child(_status)

	_btn_row.position = Vector2(40, 626)
	_btn_row.add_theme_constant_override("separation", 8)
	_hud_layer.add_child(_btn_row)
	for i in 6:
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(150, 48)
		b.pressed.connect(_action.bind(i))
		var style := StyleBoxFlat.new()
		style.bg_color = TEAL if i == 0 else Color("14283e")
		style.set_corner_radius_all(7)
		b.add_theme_stylebox_override("normal", style)
		if i == 0:
			b.add_theme_color_override("font_color", Color("0e1b2c"))
		_btn_row.add_child(b)
		_buttons.append(b)
	_update_labels()

func _update_labels() -> void:
	if _buttons.is_empty():
		return
	var spec: Dictionary = REELS[reel]
	var ez_on := bool(eve.hair.params.enabled) if eve.hair else false
	var names := [
		"Space  Replay",
		"P  " + str(spec.label),
		"N  NM " + ("ON" if nm_active else "OFF"),
		"E  EzCloth " + ("ON" if ez_on else "OFF"),
		"V  simMesh",
		"C  Cam " + ["DUEL", "EVE", "TACHY"][cam_mode],
	]
	for i in 6:
		_buttons[i].text = names[i]

func _update_readout() -> void:
	var spec: Dictionary = REELS[reel]
	readout.text = "REEL %d/3  %s   t=%.2f/%.2fs   |   EVE: %s   |   TACHY: %s" % [
		reel + 1, str(spec.label), elapsed, float(spec.duration), _last_clip_eve, _last_clip_tachy
	]
	var ep: float = eve.hair.peak_motion() * 1000.0 if eve.hair else 0.0
	var tp: float = tachy.hair.peak_motion() * 1000.0 if tachy.hair else 0.0
	_status.text = "Eve 225 bones (24 planted EzHair + 9 tail) peak=%.1fmm   |   Tachy 213 bones (40 Ab_Hair) peak=%.1fmm" % [ep, tp]

func _action(i: int) -> void:
	match i:
		0:
			restart()
		1:
			reel = (reel + 1) % REELS.size()
			restart()
		2:
			nm_active = not nm_active
			restart()
		3:
			var next_e := not (bool(eve.hair.params.enabled) if eve.hair else false)
			for av in [eve, tachy]:
				if av.hair:
					av.hair.params.enabled = next_e
			ez_tuner.sync_from_target()
		4:
			ez_tuner.toggle_overlay()
		5:
			cam_mode = (cam_mode + 1) % 3
			if cam_mode == 0 and _camera:
				_camera.fov = 31.0
				_camera.position = Vector3(0.0, 2.05, 5.95)
				_camera.look_at(Vector3(0.0, 1.0, 0.0))
	_update_labels()

func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.keycode:
		KEY_SPACE: _action(0)
		KEY_P: _action(1)
		KEY_1:
			reel = 0
			restart()
		KEY_2:
			reel = 1
			restart()
		KEY_3:
			reel = 2
			restart()
		KEY_N: _action(2)
		KEY_E: _action(3)
		KEY_V: _action(4)
		KEY_C: _action(5)
		KEY_T: ez_tuner.toggle_panel()
		KEY_S:
			slow = not slow
			Engine.time_scale = 0.25 if slow else 1.0
		KEY_L:
			looping = not looping

func _exit_tree() -> void:
	if slow:
		Engine.time_scale = 1.0
