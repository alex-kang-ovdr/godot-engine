extends Node3D

## PlayForge Cloth Phase 3 — Unified StaticMesh + SkeletalMesh Demo Lab
## Showcases 5 stations sharing the exact same PlayForgeCloth3D node, ClothAssetData,
## ClothSolverProfile, and PlayForgeClothWorld worker pool:
##   1. [StaticMesh] Vertex Color Flag + Rigid Pole + TransferMotion Ramp
##   2. [StaticMesh] Multi-Section UV-Seam Curtain + Moving Friction Sphere
##   3. [StaticMesh] Sim->Display Thick Cloak + Floating Badge Island
##   4. [SkeletalMesh] Multi-Section Character (RIGID GPU Body + SIM Skirt + Thigh Colliders)
##   5. [SkeletalMesh] Sim->Display Thick Cape + Rigid GPU Armor

var _cloth_world: Object = null
var _wind_zone: ClothWindZone3D = null
var _hud_label: Label = null

var _st_flag: Dictionary = {}
var _st_curtain: Dictionary = {}
var _st_cloak: Dictionary = {}
var _st_sk_skirt: Dictionary = {}
var _st_sk_cape: Dictionary = {}
var _all_cloths: Array[PlayForgeCloth3D] = []

var _sim_time: float = 0.0
var _paused: bool = false
var _wind_enabled: bool = true
var _motion_enabled: bool = true
var _show_sim_mesh: bool = false
var _explode_on: bool = false
var _bypass_mode: bool = false


func _ready() -> void:
	_setup_environment()
	_cloth_world = ClassDB.instantiate(&"PlayForgeClothWorld")
	_cloth_world.call("configure_worker_pool", 0)

	_wind_zone = ClothWindZone3D.new()
	_wind_zone.wind_direction = Vector3(0.75, 0.08, 0.65).normalized()
	_wind_zone.wind_speed = 6.5
	_wind_zone.turbulence = 0.40
	_wind_zone.frequency = 1.6
	_wind_zone.moving_wind_factor = 0.35
	add_child(_wind_zone)
	_wind_zone.apply_to_world(_cloth_world)

	# 3 StaticMesh Stations (Left)
	_st_flag = UnifiedClothBuilder.build_static_vertex_color_flag("Station1_StaticFlag")
	(_st_flag["root"] as Node3D).position = Vector3(-4.1, 0.0, 0.0)
	add_child(_st_flag["root"])
	_add_floor_label("1. [StaticMesh]\nVertexColor Flag", Vector3(-3.6, 0.30, 0.95))

	_st_curtain = UnifiedClothBuilder.build_static_uv_seam_curtain("Station2_StaticCurtain")
	(_st_curtain["root"] as Node3D).position = Vector3(-1.85, 0.0, 0.0)
	add_child(_st_curtain["root"])
	_add_floor_label("2. [StaticMesh]\nUV-Seam Curtain\n+ Friction Sphere", Vector3(-1.85, 0.32, 0.95))

	_st_cloak = UnifiedClothBuilder.build_static_sim_to_display_cloak("Station3_StaticSimDisplay")
	(_st_cloak["root"] as Node3D).position = Vector3(0.0, 0.0, 0.0)
	add_child(_st_cloak["root"])
	_add_floor_label("3. [StaticMesh]\nSim->Display Thick\n+ Floating Badge", Vector3(0.0, 0.32, 0.95))

	# 2 SkeletalMesh Stations (Right)
	_st_sk_skirt = UnifiedClothBuilder.build_skeletal_multi_section_character("Station4_SkeletalSkirt")
	(_st_sk_skirt["root"] as Node3D).position = Vector3(1.85, 0.0, 0.0)
	add_child(_st_sk_skirt["root"])
	_add_floor_label("4. [SkeletalMesh]\nRIGID GPU Body\n+ SIM Skirt", Vector3(1.85, 0.32, 0.95))

	_st_sk_cape = UnifiedClothBuilder.build_skeletal_sim_to_display_cape("Station5_SkeletalCape")
	(_st_sk_cape["root"] as Node3D).position = Vector3(3.6, 0.0, 0.0)
	add_child(_st_sk_cape["root"])
	_add_floor_label("5. [SkeletalMesh]\nSim->Display\nThick Cape", Vector3(3.6, 0.32, 0.95))

	_all_cloths = [
		_st_flag["cloth"] as PlayForgeCloth3D,
		_st_curtain["cloth"] as PlayForgeCloth3D,
		_st_cloak["cloth"] as PlayForgeCloth3D,
		_st_sk_skirt["cloth"] as PlayForgeCloth3D,
		_st_sk_cape["cloth"] as PlayForgeCloth3D,
	]
	for c in _all_cloths:
		c.managed_externally = true
		c.set_shared_world(_cloth_world)

	_setup_hud()


func _setup_environment() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.10, 0.12, 0.16)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.60, 0.68)
	e.ambient_light_energy = 0.75
	env.environment = e
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 28.0, 0.0)
	sun.light_energy = 1.45
	sun.shadow_enabled = true
	add_child(sun)

	var floor_mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(18.0, 10.0)
	floor_mi.mesh = pm
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(0.18, 0.21, 0.26)
	fmat.roughness = 0.85
	floor_mi.material_override = fmat
	add_child(floor_mi)

	var cam := Camera3D.new()
	cam.look_at_from_position(Vector3(0.0, 2.00, 5.4), Vector3(0.0, 1.15, 0.0), Vector3.UP)
	cam.current = true
	add_child(cam)


func _add_floor_label(p_text: String, p_pos: Vector3) -> void:
	var lbl := Label3D.new()
	lbl.text = p_text
	lbl.position = p_pos
	lbl.font_size = 30
	lbl.pixel_size = 0.0045
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.modulate = Color(0.92, 0.95, 1.0)
	add_child(lbl)


func _setup_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(14, 14)
	layer.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(margin)
	_hud_label = Label.new()
	_hud_label.add_theme_font_size_override("font_size", 14)
	margin.add_child(_hud_label)


func _unhandled_input(p_event: InputEvent) -> void:
	if not (p_event is InputEventKey and p_event.pressed and not p_event.echo):
		return
	match (p_event as InputEventKey).keycode:
		KEY_SPACE:
			_paused = not _paused
		KEY_W:
			_wind_enabled = not _wind_enabled
			_wind_zone.wind_speed = 6.5 if _wind_enabled else 0.0
			_wind_zone.apply_to_world(_cloth_world)
		KEY_M:
			_motion_enabled = not _motion_enabled
		KEY_S:
			_show_sim_mesh = not _show_sim_mesh
			for c in _all_cloths:
				c.show_sim_mesh = _show_sim_mesh
		KEY_E:
			_explode_on = not _explode_on
			var off: float = 0.06 if _explode_on else 0.0
			(_st_cloak["cloth"] as PlayForgeCloth3D).cloth_asset.sections[1].explode_preview_offset = off
			(_st_cloak["cloth"] as PlayForgeCloth3D).sync_config_live()
			(_st_sk_cape["cloth"] as PlayForgeCloth3D).cloth_asset.sections[2].explode_preview_offset = off
			(_st_sk_cape["cloth"] as PlayForgeCloth3D).sync_config_live()
		KEY_B:
			_bypass_mode = not _bypass_mode
			for c in _all_cloths:
				c.sim_state = PlayForgeCloth3D.SimState.BYPASS if _bypass_mode else PlayForgeCloth3D.SimState.SIMULATE
		KEY_R:
			for c in _all_cloths:
				c.reset_cloth()


func _process(p_delta: float) -> void:
	var dt := minf(p_delta, 1.0 / 30.0)
	if not _paused:
		_sim_time += dt
		if _motion_enabled:
			# Station 1: Flagpole swaying smoothly
			(_st_flag["root"] as Node3D).position.x = -4.2 + sin(_sim_time * 1.9) * 0.32
			(_st_flag["root"] as Node3D).rotation.z = sin(_sim_time * 1.9) * 0.14
			# Station 2: Moving friction sphere rubbing across curtain
			(_st_curtain["collider"] as ClothCollider3D).position.x = sin(_sim_time * 1.5) * 0.42
			(_st_curtain["collider"] as ClothCollider3D).position.z = -0.10 + cos(_sim_time * 1.5) * 0.18
			# Station 4: Skeletal character leg kicking + hip sway
			var sk4: Skeleton3D = _st_sk_skirt["skeleton"]
			var kick_l := sin(_sim_time * 3.1) * 0.62
			var kick_r := sin(_sim_time * 3.1 + PI) * 0.62
			sk4.set_bone_pose_rotation(int(_st_sk_skirt["b_thigh_l"]), Quaternion(Vector3.RIGHT, kick_l))
			sk4.set_bone_pose_rotation(int(_st_sk_skirt["b_thigh_r"]), Quaternion(Vector3.RIGHT, kick_r))
			sk4.set_bone_pose_rotation(int(_st_sk_skirt["b_pelvis"]), Quaternion(Vector3.UP, sin(_sim_time * 1.6) * 0.25))
			# Station 5: Skeletal character turning torso so thick cape sweeps
			var sk5: Skeleton3D = _st_sk_cape["skeleton"]
			sk5.set_bone_pose_rotation(int(_st_sk_cape["b_spine"]), Quaternion(Vector3.UP, sin(_sim_time * 2.0) * 0.55))

		for c in _all_cloths:
			c.step_simulation(dt, true)

	_update_hud()


func _update_hud() -> void:
	if _hud_label == null:
		return
	var total_solve := 0.0
	var total_upload := 0.0
	for c in _all_cloths:
		var st := c.get_last_stats()
		total_solve += float(st.get("solve_ms", 0.0))
		total_upload += float(st.get("upload_ms", 0.0))

	var d3 := (_st_cloak["cloth"] as PlayForgeCloth3D).get_diagnostics(0)
	var d4 := (_st_sk_skirt["cloth"] as PlayForgeCloth3D).get_diagnostics(1)
	var d5 := (_st_sk_cape["cloth"] as PlayForgeCloth3D).get_diagnostics(1)

	_hud_label.text = (
		"PlayForge Cloth Phase 3 — Unified StaticMesh (1~3) + SkeletalMesh (4~5) Lab\n"
		+ "[Space] Pause:%s | [W] Wind:%s | [M] Motion:%s | [S] SimMesh:%s | [E] Explode:%s | [B] Bypass:%s | [R] Reset\n"
		+ "5-Station Total: Solve %.3f ms | GPU Upload %.3f ms | StaticFloating:%d | SkelSkirt Proxy:%d/%d | SkelCape Deformed:%d"
	) % [
		str(_paused), str(_wind_enabled), str(_motion_enabled),
		str(_show_sim_mesh), str(_explode_on), str(_bypass_mode),
		total_solve, total_upload,
		int(d3.get("floating_island_count", 0)),
		int(d4.get("proxy_vertex_count", 0)), int(d4.get("render_vertex_count", 0)),
		int(d5.get("deformed_surface_count", 0)),
	]
