extends SceneTree

const Library = preload("res://addons/playforge_material_unreal/runtime/material_library.gd")
const FIXTURE := "user://unreal_material_test"
var errors := 0


func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1


func _init() -> void:
	for shader in Library.SHADERS.values() + [Library.FRINGE]:
		check(not shader.get_shader_uniform_list().is_empty(), shader.resource_path)
	DirAccess.make_dir_recursive_absolute(FIXTURE)
	var image := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.37, 0.52, 0.4, 0.8))
	check(image.save_png(FIXTURE + "/map.png") == OK, "fixture PNG")
	var lib := Library.new()
	var manifest := FIXTURE + "/materials.json"
	var sections := {
		"Coat": {"textures": {"tex_pbr_mrsa": "map.png", "tex_pbr_custom": "map.png"},
			"params": {"ue5_shading_model": 2},
			"layers": {"l1_m1r": {"color": [0.25, 0.5, 1.0], "pbr": [0, 0.4, 0.2, 1], "src": "M2.G"}}},
		"Hair": {"shader": "hair", "textures": {"tex_alpha": "map.png"}, "params": {"core_cutoff": 0.57}}
	}
	write_json(manifest, sections)
	if not lib.load_from_manifest(manifest):
		push_error(lib.last_error)
		quit(1)
		return
	var coat := lib.get_material("Coat")
	check(lib.get_loaded_texture_count() == 1, "reuse texture")
	check(coat.get_shader_parameter("use_tex_pbr_mrsa") and coat.get_shader_parameter("use_tex_pbr_custom"), "PBR maps")
	check(coat.get_shader_parameter("l1_src") == 5, "channel mapping")
	check(coat.get_shader_parameter("l1_m1r_color").is_equal_approx(Color(0.25, 0.5, 1.0).linear_to_srgb()), "linear tint")
	var hair := lib.get_material("Hair")
	lib.set_debug_view_mode(3)
	var fringe := hair.next_pass as ShaderMaterial
	check(fringe != null and fringe.shader == Library.FRINGE, "hair fringe")
	if fringe:
		for key in ["tex_alpha", "core_cutoff", "debug_view_mode"]:
			check(hair.get_shader_parameter(key) == fringe.get_shader_parameter(key), key)
	for bad in [{}, {"Bad": {"shader": "unknown"}}, {"Bad": {"textures": {"tex_rgb": "missing.png"}}},
			{"Bad": {"params": {"tint": [1]}}}, {"Bad": {"layers": {"l0_bg": {"pbr": [1]}}}}]:
		write_json(manifest, bad)
		check(not lib.load_from_manifest(manifest) and not lib.last_error.is_empty(), "bad manifest accepted")
		check(lib.get_material("Coat") == coat and lib.get_loaded_texture_count() == 1, "partial reload")
	DirAccess.remove_absolute(manifest)
	DirAccess.remove_absolute(FIXTURE + "/map.png")
	DirAccess.remove_absolute(FIXTURE)
	check(Library.BUILTIN_PRESETS.has("countess_shogun"), "countess_shogun builtin preset registered")
	var preset_path := str(Library.BUILTIN_PRESETS.get("countess_shogun", ""))
	var preset_data: Variant = null
	if FileAccess.file_exists(preset_path):
		preset_data = JSON.parse_string(FileAccess.get_file_as_string(preset_path))
		if preset_data is Dictionary and preset_data.get("materials") is Dictionary and preset_data.materials.size() == 14:
			var layered_names := PackedStringArray()
			for u in Library.SHADERS["layered_pbr"].get_shader_uniform_list():
				layered_names.append(str(u.name))
			for sec_name in preset_data.materials:
				var sec_spec: Dictionary = preset_data.materials[sec_name]
				for slot_name in sec_spec.get("layers", {}):
					if sec_spec.layers[slot_name].has("color"):
						check((slot_name + "_color") in layered_names, "%s invalid layer slot %s" % [sec_name, slot_name])
		else:
			check(false, "countess_shogun preset has 14 sections")
	else:
		check(false, "missing builtin preset json: " + preset_path)
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		var total := 0
		for character in ["countess_default", "countess_shogun", "sparrow_default", "sparrow_rogue", "gideon_default"]:
			var path := args[0].path_join(character).path_join("materials.json")
			var loaded := lib.load_from_manifest(path)
			check(loaded, path + " " + lib.last_error)
			if loaded:
				total += lib.get_section_names().size()
				print(character, " sections=", lib.get_section_names().size(), " textures=", lib.get_loaded_texture_count(), " shared=", lib.get_shared_texture_count())
		check(total == 63, "expected 63 sections")
		var shogun_dir := args[0].path_join("countess_shogun")
		var preset_loaded := lib.load_preset("countess_shogun", shogun_dir)
		check(preset_loaded, "load_preset countess_shogun: " + lib.last_error)
		if preset_loaded:
			check(lib.get_section_names().size() == 14, "preset loaded 14 sections")
			var lower := lib.get_material("M01_lowerbody")
			check(lower != null and is_equal_approx(float(lower.get_shader_parameter("mask_harden")), 2.0), "preset mask_harden=2")
			check(lower != null and is_equal_approx(float(lower.get_shader_parameter("clearcoat_strength")), 1.0), "preset clearcoat_strength=1")
			var skin := lib.get_material("M14_Shogun_ShoulderSkin")
			check(skin != null and bool(skin.get_shader_parameter("ao_from_rgba_alpha")), "preset shoulder skin uses rgba alpha AO")
	if errors == 0:
		print("PASS manifest, PBR, hair passes, reload, shaders=", lib.get_shader_count())
	quit(1 if errors else 0)


func write_json(path: String, sections: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"materials": sections}))
	file.close()
