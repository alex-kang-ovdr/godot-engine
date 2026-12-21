extends SceneTree

const Npr := preload("res://addons/playforge_material_npr/materials.gd")
const LocalLuts := preload("res://addons/playforge_material_npr/local_luts.gd")
const SHADER_DIR := "res://addons/playforge_material_npr/shaders"
const TEST_STRIP := "user://npr_test_strip.png"


func _initialize() -> void:
	call_deferred("_run")


func _fail(msg: String) -> void:
	printerr("FAIL: " + msg)
	quit(1)


func _run() -> void:
	var npr := Npr.new()
	if npr.palette == null or npr.palette.maps.is_empty():
		_fail("Palette maps must be initialized")
		return
	if npr.line == null or npr.line.shader == null or npr.line.shader.code.is_empty():
		_fail("Outline shader must be loaded")
		return

	var created: Array[ShaderMaterial] = []
	for mode in 8:
		var lit := npr.make(mode, Color(0.85, 0.72, 0.65), 0.45, 0.1, false)
		var manual := npr.make(mode, Color(0.75, 0.80, 0.90), 0.35, 0.2, true)
		if lit == null or lit.shader == null or manual == null or manual.shader == null:
			_fail("Failed creating material for mode %d" % mode)
			return
		created.append(lit)
		created.append(manual)

	var sun := Vector3(0.3, 0.8, 0.5).normalized()
	npr.set_sun(sun)
	npr.set_width(3.25)
	if not is_equal_approx(float(npr.line.get_shader_parameter("width_px")), 3.25):
		_fail("set_width must update outline width_px")
		return
	if not created[0].get_shader_parameter("sun_direction").is_equal_approx(sun):
		_fail("set_sun must update active materials")
		return

	var files := DirAccess.get_files_at(SHADER_DIR)
	var shader_count := 0
	for name in files:
		if not name.ends_with(".gdshader"):
			continue
		var sh := load(SHADER_DIR.path_join(name)) as Shader
		if sh == null or sh.code.is_empty():
			_fail("Failed loading shader: " + name)
			return
		shader_count += 1
	if shader_count < 9:
		_fail("Expected at least 9 NPR shaders, got %d" % shader_count)
		return

	# Cross-platform LUT strip discovery/bake check without hardcoded machine paths.
	var empty_roots := LocalLuts.list_paths(PackedStringArray(["user://does_not_exist_npr_luts"]))
	if not empty_roots.is_empty():
		_fail("Non-existent extra root must yield empty list")
		return

	var img := Image.create(256, 16, false, Image.FORMAT_RGBA8)
	for b in 16:
		for g in 16:
			for r in 16:
				img.set_pixel(b * 16 + r, g, Color(r / 15.0, g / 15.0, b / 15.0, 1.0))
	if img.save_png(ProjectSettings.globalize_path(TEST_STRIP)) != OK:
		_fail("Failed saving temporary strip PNG")
		return
	var cube_path := LocalLuts.bake(TEST_STRIP)
	if cube_path.is_empty() or not FileAccess.file_exists(cube_path):
		_fail("LocalLuts.bake failed for generated identity strip")
		return
	var cube_text := FileAccess.get_file_as_string(cube_path)
	if not cube_text.contains("LUT_3D_SIZE 16"):
		_fail("Generated .cube missing LUT_3D_SIZE 16")
		return
	DirAccess.remove_absolute(ProjectSettings.globalize_path(TEST_STRIP))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(cube_path))

	print("NPR_STANDALONE_OK shaders=%d modes=8" % shader_count)
	quit(0)
