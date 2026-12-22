class_name MmdInverseLut
extends RefCounted
## Builds cached 33x33x33 RGBA8 inverse 3D LUTs for Godot 4.7.2 ACES and AgX tonemappers.
## Constants match godot-engine/servers/rendering/renderer_rd/shaders/effects/tonemap.glsl
## and storage/environment_storage.cpp with SDR output_max_value = 1.0 and exposure = 1.0.

const SIZE := 33
const ACES_WHITE := 0.78107134
const AWP_CROSSOVER := 0.18

static var _cache: Dictionary = {}


static func clear_cache() -> void:
	_cache.clear()


static func get_aces_lut() -> ImageTexture3D:
	if _cache.has("aces"):
		return _cache["aces"]
	var slices: Array[Image] = []
	for z in SIZE:
		var image := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
		for y in SIZE:
			for x in SIZE:
				var display := Vector3(float(x), float(y), float(z)) / float(SIZE - 1)
				var source := inverse_aces_display(display)
				image.set_pixel(x, y, Color(source.x, source.y, source.z, 1.0))
		slices.append(image)
	var tex := ImageTexture3D.new()
	var err := tex.create(Image.FORMAT_RGBA8, SIZE, SIZE, SIZE, false, slices)
	if err != OK:
		push_error("Could not create ACES inverse LUT: %s" % error_string(err))
		return null
	_cache["aces"] = tex
	return tex


static func get_agx_lut(contrast := 1.25, white := 1.0) -> ImageTexture3D:
	var key := "agx_%.2f_%.2f" % [contrast, white]
	if _cache.has(key):
		return _cache[key]
	var slices: Array[Image] = []
	for z in SIZE:
		var image := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
		for y in SIZE:
			for x in SIZE:
				var display := Vector3(float(x), float(y), float(z)) / float(SIZE - 1)
				var source := inverse_agx_display(display, contrast, white)
				image.set_pixel(x, y, Color(source.x, source.y, source.z, 1.0))
		slices.append(image)
	var tex := ImageTexture3D.new()
	var err := tex.create(Image.FORMAT_RGBA8, SIZE, SIZE, SIZE, false, slices)
	if err != OK:
		push_error("Could not create AgX inverse LUT: %s" % error_string(err))
		return null
	_cache[key] = tex
	return tex


static func _aces_odt_basis() -> Basis:
	return Basis(
		Vector3(1.60475, -0.53108, -0.07367),
		Vector3(-0.10208, 1.10813, -0.00605),
		Vector3(-0.00327, -0.07276, 1.07602)
	).transposed()


static func _aces_rrt_basis() -> Basis:
	return Basis(
		Vector3(0.59719, 0.35458, 0.04823) * 1.8,
		Vector3(0.07600, 0.90834, 0.01566) * 1.8,
		Vector3(0.02840, 0.13383, 0.83777) * 1.8
	).transposed()


static func inverse_aces_display(display_srgb: Vector3) -> Vector3:
	if display_srgb.length_squared() < 1e-8:
		return Vector3.ZERO
	var odt := _aces_odt_basis()
	var rrt := _aces_rrt_basis()
	var out_lin := Vector3(
		_srgb_to_linear(display_srgb.x),
		_srgb_to_linear(display_srgb.y),
		_srgb_to_linear(display_srgb.z)
	)
	var curve_in := odt.inverse() * (out_lin * ACES_WHITE)
	var rrt_in := Vector3(
		_inverse_aces_curve(curve_in.x),
		_inverse_aces_curve(curve_in.y),
		_inverse_aces_curve(curve_in.z)
	)
	var src_lin := rrt.inverse() * rrt_in
	return Vector3(
		_linear_to_srgb(src_lin.x),
		_linear_to_srgb(src_lin.y),
		_linear_to_srgb(src_lin.z)
	).clamp(Vector3.ZERO, Vector3.ONE)


static func aces_display(source_srgb: Vector3) -> Vector3:
	var rrt := _aces_rrt_basis()
	var odt := _aces_odt_basis()
	var lin := Vector3(
		_srgb_to_linear(source_srgb.x),
		_srgb_to_linear(source_srgb.y),
		_srgb_to_linear(source_srgb.z)
	)
	var inp := rrt * lin
	var curved := Vector3(_aces_curve(inp.x), _aces_curve(inp.y), _aces_curve(inp.z))
	var out := (odt * curved) / ACES_WHITE
	return Vector3(
		_linear_to_srgb(out.x),
		_linear_to_srgb(out.y),
		_linear_to_srgb(out.z)
	).clamp(Vector3.ZERO, Vector3.ONE)


static func _agx_inset_basis() -> Basis:
	return Basis(
		Vector3(0.544814746488245, 0.140416948464053, 0.0888104196149096),
		Vector3(0.373787398372697, 0.754137554567394, 0.178871756420858),
		Vector3(0.0813978551390581, 0.105445496968552, 0.732317823964232)
	)


static func _agx_outset_basis() -> Basis:
	return Basis(
		Vector3(1.96488741169489, -0.299313364904742, -0.164352742528393),
		Vector3(-0.855988495690215, 1.32639796461980, -0.238183969428088),
		Vector3(-0.108898916004672, -0.0270845997150571, 1.40253671195648)
	)


static func _agx_curve_params(contrast: float, white: float) -> Vector3:
	var smax := 1.0 - AWP_CROSSOVER
	var agx_white := maxf(2.0, white)
	var toe_a := ((1.0 / AWP_CROSSOVER) - 1.0) * pow(AWP_CROSSOVER, contrast)
	var denom := pow(AWP_CROSSOVER, contrast) + toe_a
	var slope := (contrast * pow(AWP_CROSSOVER, contrast - 1.0) * toe_a) / (denom * denom)
	var w := (agx_white - AWP_CROSSOVER)
	w = (w * w / smax) * slope
	return Vector3(toe_a, slope, w)


static func _allenwp_curve(x_raw: float, contrast: float, params: Vector3) -> float:
	var x := maxf(x_raw, 0.0)
	if x < AWP_CROSSOVER:
		var t := pow(x, contrast)
		return t / (t + params.x)
	var smax := 1.0 - AWP_CROSSOVER
	var s := x - AWP_CROSSOVER
	var slope_s := params.y * s
	return AWP_CROSSOVER + slope_s * (1.0 + s / params.z) / (1.0 + slope_s / smax)


static func _inverse_allenwp_curve(y_raw: float, contrast: float, params: Vector3) -> float:
	var y := clampf(y_raw, 0.0, 0.9999)
	if y < AWP_CROSSOVER:
		var base := clampf(y * params.x / maxf(1.0 - y, 1e-6), 0.0, 1e6)
		return pow(base, 1.0 / maxf(contrast, 0.05))
	var smax := 1.0 - AWP_CROSSOVER
	var k := y - AWP_CROSSOVER
	var a := params.y / maxf(params.z, 1e-6)
	var b := params.y * (1.0 - k / smax)
	var c := -k
	var disc := maxf(b * b - 4.0 * a * c, 0.0)
	var s := (-b + sqrt(disc)) / maxf(2.0 * a, 1e-8)
	return AWP_CROSSOVER + maxf(s, 0.0)


static func agx_display(source_srgb: Vector3, contrast := 1.25, white := 1.0) -> Vector3:
	var inset := _agx_inset_basis()
	var outset := _agx_outset_basis()
	var params := _agx_curve_params(contrast, white)
	var lin := Vector3(
		_srgb_to_linear(source_srgb.x),
		_srgb_to_linear(source_srgb.y),
		_srgb_to_linear(source_srgb.z)
	)
	var p := inset * lin
	var curved := Vector3(
		minf(1.0, _allenwp_curve(p.x, contrast, params)),
		minf(1.0, _allenwp_curve(p.y, contrast, params)),
		minf(1.0, _allenwp_curve(p.z, contrast, params))
	)
	var out := outset * curved
	return Vector3(
		_linear_to_srgb(out.x),
		_linear_to_srgb(out.y),
		_linear_to_srgb(out.z)
	).clamp(Vector3.ZERO, Vector3.ONE)


static func inverse_agx_display(display_srgb: Vector3, contrast := 1.25, white := 1.0) -> Vector3:
	if display_srgb.length_squared() < 1e-8:
		return Vector3.ZERO
	var inset := _agx_inset_basis()
	var outset := _agx_outset_basis()
	var params := _agx_curve_params(contrast, white)
	var out_lin := Vector3(
		_srgb_to_linear(display_srgb.x),
		_srgb_to_linear(display_srgb.y),
		_srgb_to_linear(display_srgb.z)
	)
	var curved := outset.inverse() * out_lin
	var p := Vector3(
		_inverse_allenwp_curve(curved.x, contrast, params),
		_inverse_allenwp_curve(curved.y, contrast, params),
		_inverse_allenwp_curve(curved.z, contrast, params)
	)
	var src_lin := inset.inverse() * p
	return Vector3(
		_linear_to_srgb(src_lin.x),
		_linear_to_srgb(src_lin.y),
		_linear_to_srgb(src_lin.z)
	).clamp(Vector3.ZERO, Vector3.ONE)


static func _aces_curve(value: float) -> float:
	var x := maxf(value, 0.0)
	return (x * (x + 0.0245786) - 0.000090537) / (x * (0.983729 * x + 0.432951) + 0.238081)


static func _inverse_aces_curve(value: float) -> float:
	var y := clampf(value, 0.0, 1.0)
	var a := y * 0.983729 - 1.0
	var b := y * 0.432951 - 0.0245786
	var c := y * 0.238081 + 0.000090537
	var disc := maxf(b * b - 4.0 * a * c, 0.0)
	return maxf((-b - sqrt(disc)) / (2.0 * a), 0.0)


static func _srgb_to_linear(value: float) -> float:
	var c := clampf(value, 0.0, 1.0)
	return c / 12.92 if c < 0.04045 else pow((c + 0.055) / 1.055, 2.4)


static func _linear_to_srgb(value: float) -> float:
	var c := maxf(value, 0.0)
	return c * 12.92 if c < 0.0031308 else 1.055 * pow(c, 1.0 / 2.4) - 0.055
