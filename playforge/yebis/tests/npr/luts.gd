extends SceneTree

const DEFAULT_LUT_COUNT := 112
const DEFAULT_AMPLIFY_LUT_COUNT := 207
const COLOR_TOLERANCE := 2.0 / 255.0
const LocalLuts := preload("res://addons/playforge_npr/local_luts.gd")
const LutBaker := preload("res://addons/playforge_yebis/grading/yebis_color_lut_baker.gd")
const GradingSettings := preload("res://addons/playforge_yebis/resources/yebis_grading_settings.gd")

var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	if OS.get_name() != "Windows":
		_fail("This local Colorama LUT test requires Windows filesystem paths.")
		quit(1)
		return

	var paths: PackedStringArray = LocalLuts.list_paths()
	if OS.get_environment("NPR_COLORAMA").strip_edges().is_empty():
		var colorama_count := 0
		for path in paths:
			if path.to_lower().contains("colorama"):
				colorama_count += 1
		if colorama_count != DEFAULT_LUT_COUNT:
			_fail("Expected %d default Colorama strips, found %d." % [DEFAULT_LUT_COUNT, colorama_count])
	if OS.get_environment("NPR_AMPLIFY_LUT").strip_edges().is_empty():
		var amplify_count := 0
		for path in paths:
			if path.replace("\\", "/").to_lower().contains("/private/amplify/"):
				amplify_count += 1
		if amplify_count != DEFAULT_AMPLIFY_LUT_COUNT:
			_fail("Expected %d default Amplify LUT strips, found %d." % [DEFAULT_AMPLIFY_LUT_COUNT, amplify_count])
	if paths.is_empty():
		_fail("No 256x16 Colorama PNG strips were discovered.")
		quit(1)
		return

	var baker = LutBaker.new()
	var settings = GradingSettings.new()
	settings.enabled = true
	settings.temperature_kelvin = 6500.0
	settings.tint = 0.0
	settings.saturation = 1.0
	settings.contrast = 1.0
	settings.lift = Color(1.0, 1.0, 1.0, 0.0)
	settings.gamma = Color(1.0, 1.0, 1.0, 0.0)
	settings.gain = Color(1.0, 1.0, 1.0, 0.0)
	settings.split_strength = 0.0
	settings.lut_strength = 1.0

	var sample_points := [
		Vector3i(0, 0, 0), Vector3i(15, 0, 0), Vector3i(0, 15, 0), Vector3i(0, 0, 15),
		Vector3i(15, 15, 0), Vector3i(15, 0, 15), Vector3i(0, 15, 15), Vector3i(15, 15, 15),
		Vector3i(8, 8, 8),
	]
	for path in paths:
		var source := Image.load_from_file(path)
		if source == null or source.is_empty() or not _supported_size(source.get_size()):
			_fail("Invalid source LUT: %s" % path)
			continue

		var cube_path: String = LocalLuts.bake(path)
		if cube_path.is_empty() or not FileAccess.file_exists(cube_path):
			_fail("Failed to bake a .cube LUT for %s" % path)
			continue
		settings.cube_lut_path = cube_path
		if not baker.ensure_baked(settings, false):
			_fail("YebisColorLutBaker did not rebuild from %s" % cube_path)
			continue
		var baked_strip: Image = baker.get_strip_image()
		if baked_strip == null or baked_strip.get_size() != Vector2i(1024, 32):
			_fail("YebisColorLutBaker returned an invalid strip for %s" % path)
			continue

		var source_size := source.get_height()
		# Validate all RGB-axis endpoints. This checks blue-slice tile order, green row
		# direction, red-fastest .cube ordering, and RGB channel order through YEBIS's parser.
		for point in sample_points:
			var out_r := 16 if point.x == 8 else roundi(float(point.x) * 31.0 / 15.0)
			var out_g := 16 if point.y == 8 else roundi(float(point.y) * 31.0 / 15.0)
			var out_b := 16 if point.z == 8 else roundi(float(point.z) * 31.0 / 15.0)
			var expected := _sample_source(source, source_size, out_r, out_g, out_b)
			var actual := baked_strip.get_pixel(out_b * 32 + out_r, out_g)
			if _color_error(expected, actual) > COLOR_TOLERANCE:
				_fail("LUT orientation/sample mismatch for %s at RGB %s: source=%s baked=%s" % [
					path, str(point), str(expected), str(actual),
				])

	print("NPR_LUTS_TEST paths=%d failures=%d" % [paths.size(), _failures])
	quit(1 if _failures > 0 else 0)


func _color_error(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


func _supported_size(size: Vector2i) -> bool:
	return size == Vector2i(256, 16) or size == Vector2i(1024, 32)


func _sample_source(source: Image, source_size: int, out_r: int, out_g: int, out_b: int) -> Color:
	var coordinate := Vector3(float(out_r), float(out_g), float(out_b)) * float(source_size - 1) / 31.0
	var low := Vector3i(floori(coordinate.x), floori(coordinate.y), floori(coordinate.z))
	var high := Vector3i(mini(low.x + 1, source_size - 1), mini(low.y + 1, source_size - 1), mini(low.z + 1, source_size - 1))
	var blend := coordinate - Vector3(low)
	var result := Color(0, 0, 0, 1)
	for b in 2:
		for g in 2:
			for r in 2:
				var weight := (blend.x if r == 1 else 1.0 - blend.x) * (blend.y if g == 1 else 1.0 - blend.y) * (blend.z if b == 1 else 1.0 - blend.z)
				var rr := high.x if r == 1 else low.x
				var gg := high.y if g == 1 else low.y
				var bb := high.z if b == 1 else low.z
				result += source.get_pixel(bb * source_size + rr, gg) * weight
	return result


func _fail(message: String) -> void:
	_failures += 1
	push_error(message)
