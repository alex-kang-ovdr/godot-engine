extends SceneTree
## Reproducible GPU render QA tool for Countess Shogun (Paragon) under gl_compatibility / OpenGL3.
## Usage:
##   godot --rendering-driver opengl3 --path <playforge/rendering> --script res://tools/render_shogun_qa.gd -- \
##     --mesh <path/to/countess_shogun.json> \
##     --textures <path/to/paragon_textures/countess_shogun> \
##     --out <output_dir> \
##     [--preset ue4_studio|hero_select|dramatic_rim|neutral_lab|arena] \
##     [--mode manifest|shogun_preset] \
##     [--size 1024]

const Library := preload("res://addons/playforge_material_unreal/runtime/material_library.gd")
const Studio := preload("res://addons/playforge_material_unreal/runtime/studio.gd")

const PRESET_MAP := {
	"ue4_studio": Studio.PRESET_UE4_STUDIO,
	"dramatic_rim": Studio.PRESET_DRAMATIC_RIM,
	"neutral_lab": Studio.PRESET_NEUTRAL_LAB,
	"hero_select": Studio.PRESET_UE_HERO_SELECT,
	"arena": Studio.PRESET_ARENA,
}


static func _parse_args() -> Dictionary:
	var out := {
		"mesh": "",
		"textures": "",
		"out": "results/shogun_qa/run",
		"preset": "ue4_studio",
		"mode": "manifest",
		"size": 1024,
	}
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var k := args[i]
		if k.begins_with("--") and i + 1 < args.size():
			var key := k.substr(2)
			if key == "size":
				out[key] = maxi(256, int(args[i + 1]))
			elif out.has(key):
				out[key] = args[i + 1]
			i += 2
		else:
			i += 1
	return out


static func _vec2_array(raw: PackedByteArray, offset: int, byte_len: int) -> PackedVector2Array:
	var floats := raw.slice(offset, offset + byte_len).to_float32_array()
	var out := PackedVector2Array()
	@warning_ignore("integer_division")
	var count := floats.size() / 2
	out.resize(count)
	for i in count:
		var k := i * 2
		out[i] = Vector2(floats[k], floats[k + 1])
	return out


static func _vec3_array(raw: PackedByteArray, offset: int, byte_len: int, negate := false) -> PackedVector3Array:
	var floats := raw.slice(offset, offset + byte_len).to_float32_array()
	var out := PackedVector3Array()
	@warning_ignore("integer_division")
	var count := floats.size() / 3
	out.resize(count)
	var s := -1.0 if negate else 1.0
	for i in count:
		var k := i * 3
		out[i] = Vector3(floats[k] * s, floats[k + 1] * s, floats[k + 2] * s)
	return out


static func _build_character(mesh_json_path: String, lib: Library) -> Node3D:
	if not FileAccess.file_exists(mesh_json_path):
		push_error("Missing mesh JSON: " + mesh_json_path)
		return null
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(mesh_json_path))
	if not parsed is Dictionary:
		push_error("Invalid mesh JSON: " + mesh_json_path)
		return null
	var bin_path := mesh_json_path.get_base_dir().path_join(str(parsed.get("binFile", "countess_shogun.bin")))
	if not FileAccess.file_exists(bin_path):
		push_error("Missing mesh bin: " + bin_path)
		return null
	var raw := FileAccess.get_file_as_bytes(bin_path)
	if raw.is_empty():
		push_error("Empty mesh bin: " + bin_path)
		return null

	var char_root := Node3D.new()
	char_root.name = "CountessShogunQA"
	var built := 0
	for sec in parsed.get("sections", []):
		if not bool(sec.get("visibleByDefault", true)):
			continue
		var sname := str(sec.get("name", ""))
		if sname == "PROCEDURAL_SKIRT":
			continue
		var bufs: Dictionary = sec.get("buffers", {})
		var v_b: Array = bufs.get("vertices", [0, 0])
		var n_b: Array = bufs.get("normals", [0, 0])
		var uv_b: Array = bufs.get("uvs", [0, 0])
		var t_b: Array = bufs.get("tangents", [0, 0])
		var idx_b: Array = bufs.get("indices", [0, 0])

		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		var verts := _vec3_array(raw, int(v_b[0]), int(v_b[1]), false)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_INDEX] = raw.slice(int(idx_b[0]), int(idx_b[0]) + int(idx_b[1])).to_int32_array()
		if int(n_b[1]) > 0:
			# UE winding fix matching MotionStudio shogun_cutting_actor.gd
			arrays[Mesh.ARRAY_NORMAL] = _vec3_array(raw, int(n_b[0]), int(n_b[1]), true)
		if int(uv_b[1]) > 0:
			arrays[Mesh.ARRAY_TEX_UV] = _vec2_array(raw, int(uv_b[0]), int(uv_b[1]))
		if int(t_b[1]) > 0:
			var tangents := raw.slice(int(t_b[0]), int(t_b[0]) + int(t_b[1])).to_float32_array()
			if tangents.size() == verts.size() * 4:
				for i in range(3, tangents.size(), 4):
					tangents[i] = -tangents[i]
				arrays[Mesh.ARRAY_TANGENT] = tangents

		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mat: Material = lib.get_material(sname)
		if mat == null:
			var fallback := StandardMaterial3D.new()
			fallback.cull_mode = BaseMaterial3D.CULL_DISABLED
			fallback.albedo_color = Color("7b8490")
			mat = fallback
		am.surface_set_material(0, mat)
		am.surface_set_name(0, sname)

		var mi := MeshInstance3D.new()
		mi.name = sname
		mi.mesh = am
		char_root.add_child(mi)
		built += 1
	print("Built Shogun sections=", built)
	return char_root


func _init() -> void:
	_run.call_deferred()


func _wait_frames(count: int) -> void:
	for _i in count:
		await process_frame


func _run() -> void:
	var cfg := _parse_args()
	if cfg.mesh.is_empty() or cfg.textures.is_empty():
		push_error("Usage: -- --mesh <countess_shogun.json> --textures <countess_shogun_tex_dir> --out <dir>")
		quit(1)
		return

	var size := int(cfg.size)
	root.size = Vector2i(size, size)
	root.content_scale_size = Vector2i(size, size)

	var lib := Library.new()
	var loaded := false
	if cfg.mode == "shogun_preset" and lib.has_method("load_preset"):
		loaded = bool(lib.call("load_preset", "countess_shogun", cfg.textures))
	else:
		var manifest_path := str(cfg.textures).path_join("materials.json")
		loaded = lib.load_from_manifest(manifest_path)
	if not loaded:
		push_error("Failed loading Shogun materials: " + lib.last_error)
		quit(1)
		return
	print("Loaded materials mode=", cfg.mode, " sections=", lib.get_section_names().size(), " textures=", lib.get_loaded_texture_count(), " shared=", lib.get_shared_texture_count())

	var stage := Node3D.new()
	root.add_child(stage)

	var char_root := _build_character(cfg.mesh, lib)
	if char_root == null:
		quit(1)
		return
	stage.add_child(char_root)

	var cam := Camera3D.new()
	var preset_id: int = int(PRESET_MAP.get(str(cfg.preset), Studio.PRESET_UE4_STUDIO))
	var rig := Studio.setup(stage, cam, preset_id)
	cam.current = true
	var floor_mi := Studio.create_studio_floor(3.4)
	stage.add_child(floor_mi)
	Studio.apply_view_mode(rig, floor_mi, Studio.VIEW_MODE_LIT, preset_id, true)

	var out_dir: String = str(cfg.out)
	if not out_dir.is_absolute_path():
		out_dir = ProjectSettings.globalize_path("res://" + out_dir)
	var mk_err := DirAccess.make_dir_recursive_absolute(out_dir)
	if mk_err != OK:
		push_error("Cannot create output dir: " + out_dir)
		quit(1)
		return

	var views := [
		{"name": "front34", "pos": Vector3(1.52, 1.18, 2.66), "tgt": Vector3(0.0, 0.96, 0.04)},
		{"name": "front", "pos": Vector3(0.0, 1.14, 3.05), "tgt": Vector3(0.0, 0.96, 0.04)},
		{"name": "back34", "pos": Vector3(-1.72, 1.24, -2.48), "tgt": Vector3(0.0, 0.96, 0.02)},
		{"name": "closeup", "pos": Vector3(0.24, 1.66, 0.88), "tgt": Vector3(0.0, 1.56, 0.04)},
		{"name": "back_hair", "pos": Vector3(-0.28, 1.66, -0.78), "tgt": Vector3(0.0, 1.58, -0.02)},
		{"name": "legs_detail", "pos": Vector3(0.45, 0.62, 1.55), "tgt": Vector3(0.0, 0.52, 0.04)},
	]

	await _wait_frames(8)
	var vp_tex := root.get_texture()
	for v in views:
		cam.look_at_from_position(v.pos, v.tgt, Vector3.UP)
		await _wait_frames(4)
		RenderingServer.force_draw(false)
		var img := vp_tex.get_image()
		if img == null or img.is_empty():
			push_error("Empty capture for " + str(v.name))
			quit(1)
			return
		var save_path := out_dir.path_join(str(v.name) + ".png")
		var err := img.save_png(save_path)
		if err != OK:
			push_error("Failed saving " + save_path)
			quit(1)
			return
		print("SAVED ", save_path, " ", img.get_width(), "x", img.get_height())

	Studio.clear_cache()
	stage.free()
	quit(0)
