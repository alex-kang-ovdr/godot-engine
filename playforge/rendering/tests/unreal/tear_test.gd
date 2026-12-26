extends SceneTree

const Library = preload("res://addons/playforge_material_unreal/runtime/material_library.gd")
const TearMaterials = preload("res://addons/playforge_material_unreal/runtime/tear_materials.gd")
const FIXTURE := "user://unreal_tear_test"
const REQUIRED_UNIFORMS := [
	"cut_count", "closure", "bounds", "paths",
	"wet_count", "wet_spots", "press_offset",
	"pull_active", "pull_offsets", "has_skin", "torso_frame",
	"deform_interaction_enabled", "deform_wetness_enabled", "deform_damage_enabled",
]

var errors := 0


func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1


func _init() -> void:
	for shader in [TearMaterials.LAYERED_PBR_TEAR_SHADER, TearMaterials.SUIT_TEAR_SHADER]:
		var names := PackedStringArray()
		for u in shader.get_shader_uniform_list():
			names.append(str(u.name))
		for req in REQUIRED_UNIFORMS:
			check(req in names, "%s missing uniform %s" % [shader.resource_path, req])

	DirAccess.make_dir_recursive_absolute(FIXTURE)
	var image := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.3, 0.5, 0.7, 1.0))
	var rgb_img := Image.create_empty(4, 4, false, Image.FORMAT_RGB8)
	rgb_img.fill(Color(0.4, 0.6, 0.2, 1.0))
	check(image.save_png(FIXTURE + "/albedo.png") == OK, "save png fixture")
	check(rgb_img.save_jpg(FIXTURE + "/normal.jpg") == OK, "save jpg fixture")
	check(image.save_webp(FIXTURE + "/mask.webp") == OK, "save webp fixture")

	var manifest_path := FIXTURE + "/materials.json"
	var file := FileAccess.open(manifest_path, FileAccess.WRITE)
	file.store_string(JSON.stringify({
		"materials": {
			"Armor": {
				"shader": "layered_pbr_tear",
				"textures": {
					"tex_rgb": "albedo.png",
					"tex_normal": "normal.jpg",
					"tex_mask1": "mask.webp",
				},
				"layers": {
					"l0_bg": {"color": [0.2, 0.3, 0.4]},
					"l1_m1r": {"src": "M1.R", "color": [0.5, 0.1, 0.1]},
				},
			},
		},
	}))
	file.close()

	var lib := Library.new()
	if not lib.load_from_manifest(manifest_path):
		check(false, "layered_pbr_tear manifest failed: " + lib.last_error)
	else:
		check(lib.get_loaded_texture_count() == 3, "Expected PNG/JPG/WebP buffer decode to load 3 textures")
		var src_mat := lib.get_material("Armor")
		check(src_mat != null and src_mat.shader == TearMaterials.LAYERED_PBR_TEAR_SHADER, "Armor uses layered_pbr_tear shader")
		if src_mat != null:
			src_mat.resource_name = "M01_Armor"
			src_mat.set_shader_parameter("debug_view_mode", 2)
			src_mat.set_shader_parameter("clearcoat_strength", 0.88)
			src_mat.set_shader_parameter("clearcoat_roughness", 0.09)
			src_mat.set_shader_parameter("mask_harden", 2.0)
			src_mat.set_shader_parameter("cloth_fuzz_strength", 0.72)
			var skin_tex := ImageTexture.create_from_image(image)
			var converted := TearMaterials.convert_layered_pbr(src_mat, skin_tex, skin_tex)
			check(converted.resource_name == "M01_Armor", "convert_layered_pbr preserves resource_name")
			check(converted.get_shader_parameter("l0_bg_color").is_equal_approx(src_mat.get_shader_parameter("l0_bg_color")), "l0_bg_color copied")
			check(bool(converted.get_shader_parameter("l1_enabled")), "l1_enabled copied")
			check(int(converted.get_shader_parameter("l1_src")) == 0, "l1_src copied")
			check(converted.get_shader_parameter("tex_rgb") == src_mat.get_shader_parameter("tex_rgb"), "tex_rgb copied")
			check(int(converted.get_shader_parameter("debug_view_mode")) == 2, "debug_view_mode copied")
			check(is_equal_approx(float(converted.get_shader_parameter("clearcoat_strength")), 0.88), "clearcoat_strength copied")
			check(is_equal_approx(float(converted.get_shader_parameter("clearcoat_roughness")), 0.09), "clearcoat_roughness copied")
			check(is_equal_approx(float(converted.get_shader_parameter("mask_harden")), 2.0), "mask_harden copied")
			check(is_equal_approx(float(converted.get_shader_parameter("cloth_fuzz_strength")), 0.72), "cloth_fuzz_strength copied")
			check(bool(converted.get_shader_parameter("has_skin")), "has_skin enabled")
			check(int(converted.get_shader_parameter("cut_count")) == 0, "cut_count reset")
			check((converted.get_shader_parameter("bounds") as PackedVector4Array).size() == 8, "bounds size 8")
			check((converted.get_shader_parameter("paths") as PackedVector4Array).size() == 72, "paths size 72")

			converted.set_shader_parameter("cut_count", 3)
			converted.set_shader_parameter("wet_count", 4)
			converted.set_shader_parameter("pull_active", true)
			converted.set_shader_parameter("press_offset", Vector3(0.01, 0.02, 0.03))
			TearMaterials.reset_interactions(converted)
			check(int(converted.get_shader_parameter("cut_count")) == 0, "reset cut_count")
			check(int(converted.get_shader_parameter("wet_count")) == 0, "reset wet_count")
			check(not bool(converted.get_shader_parameter("pull_active")), "reset pull_active")
			check((converted.get_shader_parameter("press_offset") as Vector3).is_equal_approx(Vector3.ZERO), "reset press_offset")

	var std := StandardMaterial3D.new()
	std.resource_name = "MI_Suit"
	var suit_tex := ImageTexture.create_from_image(image)
	std.albedo_texture = suit_tex
	std.normal_texture = suit_tex
	std.roughness_texture = suit_tex
	std.normal_scale = 0.65
	std.vertex_color_use_as_albedo = true
	var suit_mat := TearMaterials.create_suit_tear(std, suit_tex, suit_tex)
	check(suit_mat.resource_name == "MI_Suit", "suit resource_name")
	check(suit_mat.get_shader_parameter("diffuse_map") == suit_tex, "suit diffuse_map")
	check(suit_mat.get_shader_parameter("normal_map") == suit_tex, "suit normal_map")
	check(suit_mat.get_shader_parameter("orm_map") == suit_tex, "suit orm_map")
	check(is_equal_approx(float(suit_mat.get_shader_parameter("normal_depth")), 0.65), "suit normal_depth")
	check(bool(suit_mat.get_shader_parameter("use_color")), "suit use_color")
	check(bool(suit_mat.get_shader_parameter("has_skin")), "suit has_skin")
	check(int(suit_mat.get_shader_parameter("cut_count")) == 0, "suit cut_count reset")

	var box := BoxMesh.new()
	var array_mesh := ArrayMesh.new()
	array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	array_mesh.surface_set_material(0, std)
	array_mesh.surface_set_name(0, "BodySurface")
	var baked := TearMaterials.bake_rest_positions_to_custom0(array_mesh)
	check(baked != null and baked.get_surface_count() == 1, "baked surface count")
	if baked != null:
		var fmt := baked.surface_get_format(0)
		var c0_fmt := (fmt >> Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) & Mesh.ARRAY_FORMAT_CUSTOM_MASK
		check(c0_fmt == Mesh.ARRAY_CUSTOM_RGB_FLOAT, "CUSTOM0 format RGB_FLOAT")
		var arrays := baked.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var custom0: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
		check(custom0.size() == verts.size() * 3, "CUSTOM0 float count matches vertices * 3")
		if custom0.size() >= 3 and verts.size() >= 1:
			check(Vector3(custom0[0], custom0[1], custom0[2]).is_equal_approx(verts[0]), "CUSTOM0 matches vertex[0]")
		check(baked.surface_get_material(0) == std, "baked preserves material")
		check(baked.surface_get_name(0) == "BodySurface", "baked preserves surface name")

	for fname in ["materials.json", "albedo.png", "normal.jpg", "mask.webp"]:
		DirAccess.remove_absolute(FIXTURE + "/" + fname)
	DirAccess.remove_absolute(FIXTURE)

	if errors > 0:
		quit(1)
		return
	print("PASS tear shaders=2 png/jpg/webp=3 convert=ok suit=ok custom0=ok")
	quit(0)
