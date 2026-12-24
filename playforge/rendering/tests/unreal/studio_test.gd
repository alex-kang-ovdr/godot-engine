extends SceneTree

const Studio = preload("res://addons/playforge_material_unreal/runtime/studio.gd")
const StageBackground = preload("res://addons/playforge_material_unreal/runtime/stage_background.gd")
const StageTurntable = preload("res://addons/playforge_material_unreal/runtime/stage_turntable.gd")

var errors := 0


func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var host := Node3D.new()
	var rig := Studio.setup(host, Camera3D.new())
	var floor_mesh := Studio.create_studio_floor(3.4)
	host.add_child(floor_mesh)
	check(Studio.PRESET_LABELS.size() == 5, "Expected 5 studio presets including Arena")
	for preset in Studio.PRESET_LABELS.size():
		Studio.set_light_toggles(rig, false, false)
		Studio.set_postprocess_enabled(rig, false)
		Studio.apply_view_mode(rig, floor_mesh, Studio.VIEW_MODE_DETAIL, preset)
		check(rig.env.tonemap_mode == Environment.TONE_MAPPER_LINEAR, "Detail linear tonemap preset=" + str(preset))
		check(not rig.key.visible and rig.env.reflected_light_source == Environment.REFLECTION_SOURCE_DISABLED, "Detail lights/sky off preset=" + str(preset))
		Studio.apply_view_mode(rig, floor_mesh, Studio.VIEW_MODE_ALBEDO, preset)
		check(rig.key.light_energy + rig.rim.light_energy + rig.fill.light_energy == 0.0, "Albedo zero lights preset=" + str(preset))
		Studio.set_light_toggles(rig, true, true)
		Studio.apply_view_mode(rig, floor_mesh, Studio.VIEW_MODE_LIT, preset, true)
		check(rig.key.visible and rig.key.light_energy > 0.0, "Lit key on preset=" + str(preset))
		check(rig.env.reflected_light_source == Environment.REFLECTION_SOURCE_SKY, "Lit sky on preset=" + str(preset))
		check(rig.env.tonemap_mode == Environment.TONE_MAPPER_ACES, "Lit ACES preset=" + str(preset))
	host.free()

	var sky_mat := Studio.create_sky_material(Studio.PRESET_ARENA, true, 0.45, 1.15)
	check(sky_mat != null and bool(sky_mat.get_shader_parameter("show_cubemap_bg")), "Arena cubemap sky flag")
	check(is_equal_approx(float(sky_mat.get_shader_parameter("bg_cubemap_gain")), 0.45), "Arena cubemap gain")
	check(is_equal_approx(float(sky_mat.get_shader_parameter("bg_cubemap_gamma")), 1.15), "Arena cubemap gamma")
	check(sky_mat.get_shader_parameter("panorama_tex") != null, "Arena cubemap panorama texture")

	var host_pbr := Node3D.new()
	var cam_pbr := Camera3D.new()
	host_pbr.add_child(cam_pbr)
	var pbr_rig := StageBackground.setup(host_pbr, cam_pbr, true, "arena")
	check((pbr_rig.arena_visuals as Node3D).get_child_count() == 2, "PBR arena visuals batched into 2 meshes")
	for bg_id in StageBackground.BG_IDS:
		var applied := StageBackground.apply(pbr_rig, bg_id)
		check(applied == bg_id and pbr_rig.current_bg == bg_id, "PBR stage apply " + bg_id)
		check(cam_pbr.environment != null and cam_pbr.environment.background_mode == Environment.BG_SKY, "PBR stage BG_SKY " + bg_id)
	host_pbr.free()

	var host_ue := Node3D.new()
	var cam_ue := Camera3D.new()
	host_ue.add_child(cam_ue)
	var ue_rig := StageBackground.setup(host_ue, cam_ue, false, "ue4_studio")
	check((ue_rig.arena_visuals as Node3D).get_child_count() == 2, "UE arena visuals batched into 2 meshes")
	for bg_id in StageBackground.BG_IDS:
		var applied := StageBackground.apply(ue_rig, bg_id)
		check(applied == bg_id and ue_rig.current_bg == bg_id, "UE stage apply " + bg_id)
		check(cam_ue.environment != null and cam_ue.environment.background_mode == Environment.BG_SKY, "UE stage BG_SKY " + bg_id)
	host_ue.free()

	var tt_host := Node3D.new()
	var tt_cam := Camera3D.new()
	tt_host.add_child(tt_cam)
	var tt := StageTurntable.new()
	tt_host.add_child(tt)
	root.add_child(tt_host)
	tt_cam.look_at_from_position(Vector3(0.0, 1.2, 2.4), Vector3(0.0, StageTurntable.TOP_Y, 0.0), Vector3.UP)
	tt.camera = tt_cam
	check(tt.get_child_count() == 6, "Turntable builds 6 child meshes")
	var center := root.get_visible_rect().size * 0.5
	check(tt.begin_pointer(center), "Turntable begin_pointer hits disc center")
	var start_yaw := tt.rotation.y
	check(tt.drag_pointer(center + Vector2(25.0, 0.0)), "Turntable drag_pointer accepted")
	check(not is_equal_approx(tt.rotation.y, start_yaw), "Turntable rotates on drag")
	tt.end_pointer()
	check(not tt.pointer_claimed, "Turntable end_pointer clears claim")

	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = center
	check(tt.handle_input(press) and tt.dragging_mouse, "Turntable mouse press starts drag")
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.relative = Vector2(-12.0, 0.0)
	check(tt.handle_input(motion), "Turntable mouse motion rotates")
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = center
	check(tt.handle_input(release) and not tt.dragging_mouse, "Turntable mouse release ends drag")

	root.remove_child(tt_host)
	tt_host.free()
	Studio.clear_cache()

	if errors > 0:
		quit(1)
		return
	print("PASS studio presets=", Studio.PRESET_LABELS.size(), " key/sky/linear/ACES stage=", StageBackground.BG_IDS.size(), " turntable=ok")
	quit(0)
