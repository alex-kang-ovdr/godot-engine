@tool
class_name YebisColorLutBaker
extends RefCounted

## Bakes Color Grading + optional .cube LUT into 32^3 ImageTexture3D (Desktop/Env) and 1024x32 2D Strip LUT (RD/Mobile/GLES3).

const LUT_SIZE: int = 32

var _cached_hash: int = 0
var _strip_image: Image = null
var _strip_texture: ImageTexture = null
var _texture_3d: ImageTexture3D = null
var _cube_cache_path: String = ""
var _cube_size: int = 0
var _cube_data: PackedColorArray = PackedColorArray()


func get_strip_image() -> Image:
	return _strip_image


func get_strip_texture() -> ImageTexture:
	return _strip_texture


func get_texture_3d() -> ImageTexture3D:
	return _texture_3d


func ensure_baked(grading: YebisGradingSettings, build_3d_texture: bool = false) -> bool:
	if grading == null:
		return false

	var h := _compute_hash(grading)
	if h == _cached_hash and _strip_image != null and (not build_3d_texture or _texture_3d != null):
		return false

	if grading.cube_lut_path != _cube_cache_path:
		_load_cube_file(grading.cube_lut_path)

	var strip := Image.create(LUT_SIZE * LUT_SIZE, LUT_SIZE, false, Image.FORMAT_RGBA8)
	var slices: Array[Image] = []
	if build_3d_texture:
		for _b in range(LUT_SIZE):
			slices.append(Image.create(LUT_SIZE, LUT_SIZE, false, Image.FORMAT_RGBA8))

	var wb := _kelvin_to_rgb_balance(grading.temperature_kelvin, grading.tint)
	var inv_size := 1.0 / float(LUT_SIZE - 1)
	var use_cube := _cube_size > 1 and _cube_data.size() == _cube_size * _cube_size * _cube_size and grading.lut_strength > 0.001

	for b in range(LUT_SIZE):
		var bf := float(b) * inv_size
		for g in range(LUT_SIZE):
			var gf := float(g) * inv_size
			for r in range(LUT_SIZE):
				var rf := float(r) * inv_size
				var col := Color(rf, gf, bf, 1.0)
				if grading.enabled:
					col = _apply_grading(col, grading, wb)
					if use_cube:
						var cube_c := _sample_cube_trilinear(col)
						col = col.lerp(cube_c, grading.lut_strength)
				col = Color(clampf(col.r, 0.0, 1.0), clampf(col.g, 0.0, 1.0), clampf(col.b, 0.0, 1.0), 1.0)
				strip.set_pixel(b * LUT_SIZE + r, g, col)
				if build_3d_texture:
					slices[b].set_pixel(r, g, col)

	_strip_image = strip
	if _strip_texture == null:
		_strip_texture = ImageTexture.create_from_image(strip)
	else:
		_strip_texture.update(strip)

	if build_3d_texture:
		if _texture_3d == null:
			_texture_3d = ImageTexture3D.new()
			_texture_3d.create(Image.FORMAT_RGBA8, LUT_SIZE, LUT_SIZE, LUT_SIZE, false, slices)
		else:
			_texture_3d.update(slices)

	_cached_hash = h
	return true


func _compute_hash(g: YebisGradingSettings) -> int:
	return hash([
		g.enabled,
		snappedf(g.temperature_kelvin, 1.0),
		snappedf(g.tint, 0.001),
		snappedf(g.saturation, 0.001),
		snappedf(g.contrast, 0.001),
		g.lift, g.gamma, g.gain,
		g.split_shadow_color, g.split_highlight_color,
		snappedf(g.split_balance, 0.001),
		snappedf(g.split_strength, 0.001),
		g.cube_lut_path,
		snappedf(g.lut_strength, 0.001),
	])


static func _apply_grading(c: Color, g: YebisGradingSettings, wb: Vector3) -> Color:
	var v := Vector3(c.r * wb.x, c.g * wb.y, c.b * wb.z)

	# Lift / Gamma / Gain in sRGB-encoded LUT space
	var lift_offset := Vector3(g.lift.r - 1.0, g.lift.g - 1.0, g.lift.b - 1.0) + Vector3.ONE * (g.lift.a * 0.25)
	var gain_mul := Vector3(g.gain.r, g.gain.g, g.gain.b) * (1.0 + g.gain.a * 0.5)
	v = v * gain_mul + lift_offset * 0.25
	v = Vector3(maxf(v.x, 0.0), maxf(v.y, 0.0), maxf(v.z, 0.0))

	var gamma_pow := Vector3(
		1.0 / maxf(g.gamma.r + g.gamma.a * 0.3, 0.2),
		1.0 / maxf(g.gamma.g + g.gamma.a * 0.3, 0.2),
		1.0 / maxf(g.gamma.b + g.gamma.a * 0.3, 0.2)
	)
	v = Vector3(pow(v.x, gamma_pow.x), pow(v.y, gamma_pow.y), pow(v.z, gamma_pow.z))

	# Contrast around perceptual mid-grey (0.415 in sRGB ~ 0.18 linear)
	var pivot := 0.415
	v = (v - Vector3(pivot, pivot, pivot)) * g.contrast + Vector3(pivot, pivot, pivot)

	# Split toning
	var luma := clampf(v.x * 0.2126 + v.y * 0.7152 + v.z * 0.0722, 0.0, 1.0)
	var bal := clampf(luma + g.split_balance * 0.5, 0.0, 1.0)
	var sh := Vector3(g.split_shadow_color.r, g.split_shadow_color.g, g.split_shadow_color.b)
	var hi := Vector3(g.split_highlight_color.r, g.split_highlight_color.g, g.split_highlight_color.b)
	var split_mul := sh.lerp(hi, smoothstep(0.15, 0.85, bal))
	v = v.lerp(v * split_mul, g.split_strength)

	# Saturation
	luma = v.x * 0.2126 + v.y * 0.7152 + v.z * 0.0722
	v = Vector3(luma, luma, luma).lerp(v, g.saturation)
	return Color(v.x, v.y, v.z, 1.0)


static func _kelvin_to_rgb_balance(kelvin: float, tint_val: float) -> Vector3:
	# Relative to 6500K neutral white point
	var k := clampf(kelvin, 2000.0, 12000.0)
	var t := (6500.0 - k) / 4500.0
	var r := 1.0 + t * 0.24
	var b := 1.0 - t * 0.26
	var g := 1.0 - tint_val * 0.16
	var avg := (r + g + b) / 3.0
	return Vector3(r / avg, g / avg, b / avg)


func _load_cube_file(path: String) -> void:
	_cube_cache_path = path
	_cube_size = 0
	_cube_data.clear()
	if path.is_empty() or not FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		if line.begins_with("LUT_3D_SIZE"):
			var parts := line.split(" ", false)
			if parts.size() >= 2:
				_cube_size = int(parts[1])
			continue
		if line.begins_with("TITLE") or line.begins_with("DOMAIN_"):
			continue
		var nums := line.split(" ", false)
		if nums.size() >= 3 and nums[0].is_valid_float():
			_cube_data.append(Color(float(nums[0]), float(nums[1]), float(nums[2]), 1.0))


func _sample_cube_trilinear(c: Color) -> Color:
	var n := _cube_size
	var x := clampf(c.r, 0.0, 1.0) * float(n - 1)
	var y := clampf(c.g, 0.0, 1.0) * float(n - 1)
	var z := clampf(c.b, 0.0, 1.0) * float(n - 1)
	var x0 := mini(int(floor(x)), n - 1)
	var y0 := mini(int(floor(y)), n - 1)
	var z0 := mini(int(floor(z)), n - 1)
	var x1 := mini(x0 + 1, n - 1)
	var y1 := mini(y0 + 1, n - 1)
	var z1 := mini(z0 + 1, n - 1)
	var tx := x - float(x0)
	var ty := y - float(y0)
	var tz := z - float(z0)

	var c000 := _cube_at(x0, y0, z0, n)
	var c100 := _cube_at(x1, y0, z0, n)
	var c010 := _cube_at(x0, y1, z0, n)
	var c110 := _cube_at(x1, y1, z0, n)
	var c001 := _cube_at(x0, y0, z1, n)
	var c101 := _cube_at(x1, y0, z1, n)
	var c011 := _cube_at(x0, y1, z1, n)
	var c111 := _cube_at(x1, y1, z1, n)

	var c00 := c000.lerp(c100, tx)
	var c10 := c010.lerp(c110, tx)
	var c01 := c001.lerp(c101, tx)
	var c11 := c011.lerp(c111, tx)
	var c0 := c00.lerp(c10, ty)
	var c1 := c01.lerp(c11, ty)
	return c0.lerp(c1, tz)


func _cube_at(r: int, g: int, b: int, n: int) -> Color:
	return _cube_data[b * n * n + g * n + r]
