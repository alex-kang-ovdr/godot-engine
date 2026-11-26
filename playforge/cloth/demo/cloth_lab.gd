extends Node3D

var _left_char: Dictionary = {}
var _right_char: Dictionary = {}
var _rest_lat_left := PackedFloat32Array()
var _rest_lat_right := PackedFloat32Array()
var _cloth_world: Object = null
var _wind_zone: ClothWindZone3D = null
var _hud_label: Label = null

var _sim_time: float = 0.0
var _wind_enabled: bool = true
var _kick_enabled: bool = true
var _paused: bool = false


func _ready() -> void:
	_setup_environment()
	_setup_characters()
	_setup_hud()


func _setup_environment() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.look_at_from_position(Vector3(0.35, 1.38, 3.05), Vector3(0.0, 0.88, 0.0), Vector3.UP)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38.0, 32.0, 0.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	add_child(sun)

	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-15.0, -135.0, 0.0)
	fill.light_energy = 0.45
	add_child(fill)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.11, 0.13, 0.17)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.28, 0.32, 0.40)
	env.ambient_light_energy = 0.75
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var floor_mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12.0, 12.0)
	floor_mi.mesh = plane
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.17, 0.19, 0.24)
	floor_mat.roughness = 0.85
	floor_mi.material_override = floor_mat
	add_child(floor_mi)


func _setup_characters() -> void:
	if ClothModifier3D.is_native_available():
		_cloth_world = ClassDB.instantiate(&"PlayForgeClothWorld")
		_cloth_world.call("configure_worker_pool", 4)

	_wind_zone = ClothWindZone3D.new()
	_wind_zone.wind_direction = Vector3(1.0, 0.05, 0.25).normalized()
	_wind_zone.wind_speed = 6.5
	_wind_zone.turbulence = 0.45
	_wind_zone.frequency = 1.6
	_wind_zone.moving_wind_factor = 0.4
	add_child(_wind_zone)

	# Left: Stock Godot SpringBoneSimulator3D (no lateral cloth links).
	_left_char = ClothCharacterBuilder.build_character(
		"GodotSpringBoneChar",
		"springbone",
		Color(0.86, 0.56, 0.22),
		Color(0.68, 0.34, 0.24),
		true,
		true
	)
	(_left_char["root"] as Node3D).position = Vector3(-0.95, 0.0, 0.0)
	add_child(_left_char["root"])
	(_left_char["spring_sim"] as SpringBoneSimulator3D).reset()
	_rest_lat_left = ClothCharacterBuilder.capture_skirt_rest_lateral_lengths(_left_char)

	# Right: PlayForge BoneCloth C++ XPBD (lateral + shear + bend + backstop + edge collision).
	_right_char = ClothCharacterBuilder.build_character(
		"PlayForgeBoneClothChar",
		"playforge",
		Color(0.24, 0.62, 0.96),
		Color(0.85, 0.25, 0.35),
		true,
		true
	)
	(_right_char["root"] as Node3D).position = Vector3(0.95, 0.0, 0.0)
	add_child(_right_char["root"])
	_rest_lat_right = ClothCharacterBuilder.capture_skirt_rest_lateral_lengths(_right_char)

	if _cloth_world != null:
		(_right_char["skirt_modifier"] as ClothModifier3D).set_shared_world(_cloth_world)
		(_right_char["cape_modifier"] as ClothModifier3D).set_shared_world(_cloth_world)

	_add_world_label("Godot SpringBoneSimulator3D\n(단선 체인 · 횡방향 제약 없음)", Vector3(-0.95, 1.98, 0.0))
	_add_world_label("PlayForge BoneCloth (C++ XPBD)\n(횡방향·전단·백스톱·엣지 충돌)", Vector3(0.95, 1.98, 0.0))


func _add_world_label(p_text: String, p_pos: Vector3) -> void:
	var lbl := Label3D.new()
	lbl.text = p_text
	lbl.position = p_pos
	lbl.font_size = 28
	lbl.pixel_size = 0.0042
	lbl.outline_size = 8
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(lbl)


func _setup_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(16, 16)
	layer.add_child(panel)
	_hud_label = Label.new()
	_hud_label.text = "Initializing PlayForge Cloth Lab..."
	panel.add_child(_hud_label)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_W:
				_wind_enabled = not _wind_enabled
			KEY_K:
				_kick_enabled = not _kick_enabled
			KEY_SPACE:
				_paused = not _paused
			KEY_T:
				_trigger_teleport_demo()
			KEY_R:
				_sim_time = 0.0
				(_right_char["skirt_modifier"] as ClothModifier3D).reset_cloth()
				(_right_char["cape_modifier"] as ClothModifier3D).reset_cloth()
				(_left_char["spring_sim"] as SpringBoneSimulator3D).reset()


func _trigger_teleport_demo() -> void:
	var right_root: Node3D = _right_char["root"]
	right_root.position.x = 0.95 if abs(right_root.position.x - 0.95) > 0.5 else 3.45


var _last_left_lat: float = 0.0
var _last_right_lat: float = 0.0


func step_simulation(p_delta: float) -> void:
	_sim_time += p_delta
	if _cloth_world != null and _wind_zone != null:
		_wind_zone.wind_speed = 6.5 if _wind_enabled else 0.0
		_wind_zone.apply_to_world(_cloth_world)

	var spring_sim: SpringBoneSimulator3D = _left_char["spring_sim"]
	spring_sim.external_force = Vector3(1.2, 0.05, 0.3) if _wind_enabled else Vector3.ZERO

	ClothCharacterBuilder.apply_animated_motion(_left_char, _sim_time, _kick_enabled)
	ClothCharacterBuilder.apply_animated_motion(_right_char, _sim_time, _kick_enabled)

	_last_left_lat = ClothCharacterBuilder.step_and_measure_skirt_lateral_stretch(_left_char, _rest_lat_left, p_delta)
	_last_right_lat = ClothCharacterBuilder.step_and_measure_skirt_lateral_stretch(_right_char, _rest_lat_right, p_delta)


func _physics_process(delta: float) -> void:
	if not _paused:
		step_simulation(delta)

	var right_mod: ClothModifier3D = _right_char["skirt_modifier"]
	var diag: Dictionary = right_mod.get_diagnostics()
	var stats: Dictionary = right_mod.get_last_stats()
	_hud_label.text = (
		"PlayForge Cloth Phase 1 Lab  |  [W] Wind: %s  [K] Kick: %s  [T] Teleport  [R] Reset\n" +
		"Left  (SpringBone3D):    Skirt Lateral Stretch = %.1f%%\n" +
		"Right (PlayForge XPBD):  Skirt Lateral Stretch = %.1f%%  |  Max Pen = %.4f m  |  Solve = %.3f ms"
	) % [
		"ON" if _wind_enabled else "OFF",
		"ON" if _kick_enabled else "OFF",
		_last_left_lat * 100.0,
		_last_right_lat * 100.0,
		float(diag.get("max_collider_penetration", 0.0)),
		float(stats.get("solve_ms", 0.0)),
	]
