extends SceneTree

const Studio := preload("res://addons/playforge_material_mmd/runtime/mmd_studio.gd")
const Binder := preload("res://addons/playforge_material_mmd/runtime/mmd_material_binder.gd")


func _fail(msg: String) -> void:
	push_error("FAIL: " + msg)
	quit(1)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var root := Node3D.new()
	get_root().add_child(root)
	var cam := Camera3D.new()
	var rig := Studio.setup(root, cam, Studio.PRESET_BLENDER_TOON_PARITY)

	var env: Environment = rig.env
	var key: DirectionalLight3D = rig.key
	var fill: DirectionalLight3D = rig.fill
	var rim: DirectionalLight3D = rig.rim

	if env.tonemap_mode != Environment.TONE_MAPPER_LINEAR:
		_fail("Expected LINEAR tonemap in BLENDER_TOON_PARITY")
		return
	if env.background_mode != Environment.BG_COLOR:
		_fail("Expected BG_COLOR in BLENDER_TOON_PARITY")
		return
	if env.glow_enabled or env.ssao_enabled or env.ssr_enabled or env.sdfgi_enabled:
		_fail("Expected post-process disabled in BLENDER_TOON_PARITY")
		return

	var expected_bg := Studio.BLENDER_BG_LINEAR.linear_to_srgb()
	if absf(env.background_color.r - expected_bg.r) > 0.005 or absf(env.background_color.g - expected_bg.g) > 0.005 or absf(env.background_color.b - expected_bg.b) > 0.005:
		_fail("Background color mismatch: got %s expected %s" % [str(env.background_color), str(expected_bg)])
		return

	if not key.visible or fill.visible or rim.visible:
		_fail("Expected only KeySun visible in BLENDER_TOON_PARITY")
		return
	var eff_bias_m := (key.shadow_bias / 100.0) * (key.directional_shadow_max_distance + key.directional_shadow_pancake_size) * (key.shadow_blur * 2.0)
	if key.directional_shadow_pancake_size > 2.0 or key.shadow_blur > 0.7 or eff_bias_m > 0.0055:
		_fail("Shadow bias/pancake settings too loose: pancake=%.3f bias=%.4f blur=%.3f eff_mm=%.2f" % [key.directional_shadow_pancake_size, key.shadow_bias, key.shadow_blur, eff_bias_m * 1000.0])
		return

	# Apply lighting override and verify exact basis alignment
	var custom_dir := Vector3(0.32, 0.41, 0.85).normalized()
	Studio.apply_lighting_override(rig, {
		"key_dir_godot": [custom_dir.x, custom_dir.y, custom_dir.z],
		"fill_dir_godot": [-0.5, 0.4, -0.7],
		"world_ambient_linear": [0.104, 0.1235, 0.156],
	})
	var dot_align := key.global_basis.z.normalized().dot(custom_dir)
	if dot_align < 0.999:
		_fail("KeySun basis misalignment dot=%f" % dot_align)
		return

	# Switch through all presets
	for p in [Studio.PRESET_UE4_STUDIO, Studio.PRESET_DRAMATIC_RIM, Studio.PRESET_NEUTRAL_LAB, Studio.PRESET_BLENDER_TOON_PARITY]:
		Studio.apply_preset(rig, p)
		if p == Studio.PRESET_BLENDER_TOON_PARITY:
			if env.tonemap_mode != Environment.TONE_MAPPER_LINEAR:
				_fail("Preset revert lost LINEAR tonemap")
				return
		else:
			if env.background_mode != Environment.BG_SKY:
				_fail("Studio preset %d expected BG_SKY" % p)
				return

	# Debug view mode check with binder stub
	var binder := Binder.new()
	root.add_child(binder)
	for mode in [0, 1, 2, 3]:
		Studio.apply_view_mode(rig, binder, mode)
		if binder.view != mode:
			_fail("Binder view mode mismatch for %d" % mode)
			return

	# Light toggles must keep key.visible=true while turning off shadow_enabled
	Studio.set_light_toggles(rig, false, true)
	Studio.apply_view_mode(rig, binder, Studio.VIEW_MODE_LIGHTING)
	if not key.visible or key.shadow_enabled:
		_fail("Expected key.visible=true and shadow_enabled=false when key_enabled=false")
		return
	if binder.key_enabled or not binder.sky_enabled:
		_fail("Expected light toggles propagated to binder")
		return

	# AgX postprocess toggle: active on non-albedo, stays LINEAR on albedo
	Studio.set_light_toggles(rig, true, true)
	Studio.set_postprocess_enabled(rig, true)
	Studio.apply_view_mode(rig, binder, Studio.VIEW_MODE_LIT)
	if env.tonemap_mode != Environment.TONE_MAPPER_AGX:
		_fail("Expected TONE_MAPPER_AGX when postprocess_enabled=true on LIT")
		return
	Studio.apply_view_mode(rig, binder, Studio.VIEW_MODE_ALBEDO)
	if env.tonemap_mode != Environment.TONE_MAPPER_LINEAR:
		_fail("Expected TONE_MAPPER_LINEAR on ALBEDO even when postprocess_enabled=true")
		return
	Studio.set_postprocess_enabled(rig, false)
	Studio.apply_view_mode(rig, binder, Studio.VIEW_MODE_DETAIL)
	if env.tonemap_mode != Environment.TONE_MAPPER_LINEAR:
		_fail("Expected TONE_MAPPER_LINEAR when postprocess_enabled=false")
		return

	print("MMD_STUDIO_TEST_PASS presets=4 view_modes=4 light_toggles=ok agx=ok key_dot=%.6f" % dot_align)
	quit(0)
