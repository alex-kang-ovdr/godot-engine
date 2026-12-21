extends SceneTree

const Studio = preload("res://addons/playforge_material_unreal/runtime/studio.gd")

func _init() -> void:
	var host := Node3D.new()
	var rig := Studio.setup(host, Camera3D.new())
	var floor_mesh := Studio.create_studio_floor(3.4)
	host.add_child(floor_mesh)
	var failed := false
	for preset in Studio.PRESET_LABELS.size():
		Studio.set_light_toggles(rig, false, false)
		Studio.set_postprocess_enabled(rig, false)
		Studio.apply_view_mode(rig, floor_mesh, Studio.VIEW_MODE_DETAIL, preset)
		failed = failed or rig.env.tonemap_mode != Environment.TONE_MAPPER_LINEAR
		failed = failed or rig.key.visible or rig.env.reflected_light_source != Environment.REFLECTION_SOURCE_DISABLED
		Studio.apply_view_mode(rig, floor_mesh, Studio.VIEW_MODE_ALBEDO, preset)
		failed = failed or rig.key.light_energy + rig.rim.light_energy + rig.fill.light_energy > 0.0
		Studio.set_light_toggles(rig, true, true)
		Studio.apply_view_mode(rig, floor_mesh, Studio.VIEW_MODE_LIT, preset, true)
		failed = failed or not rig.key.visible or rig.key.light_energy <= 0.0
		failed = failed or rig.env.reflected_light_source != Environment.REFLECTION_SOURCE_SKY
		failed = failed or rig.env.tonemap_mode != Environment.TONE_MAPPER_ACES
	host.free()
	Studio.clear_cache()
	if failed:
		push_error("Studio light, sky or postprocess state did not round-trip")
		quit(1)
		return
	print("PASS studio presets=", Studio.PRESET_LABELS.size(), " key/sky/linear/ACES")
	quit()
