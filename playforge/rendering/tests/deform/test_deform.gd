extends SceneTree

const Binder = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")
const Profile = preload("res://addons/playforge_material_deform/runtime/deform_profile.gd")
const Limits = preload("res://addons/playforge_material_deform/runtime/deform_limits.gd")
const Combined = preload("all_modules.gdshader")
const FEATURES := ["interaction", "damage", "regions", "surface", "wetness"]
const INCLUDE := '#include "res://addons/playforge_material_deform/shaders/%s.gdshaderinc"\n'

var checks := 0
var failures := 0


func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(label)


func test_modules() -> void:
	var profile := Profile.new()
	profile.quality = Profile.Quality.LOW
	for module in FEATURES + ["noise", "quality", "limits"]:
		var shader := Shader.new()
		shader.code = "shader_type spatial;\n" + INCLUDE % module + "uniform float test_marker;\n"
		var uniforms := shader.get_shader_uniform_list().map(func(prop): return str(prop.name))
		check(uniforms.has("test_marker"), "%s compiles alone" % module)
		if module not in FEATURES:
			continue
		var partial := ShaderMaterial.new()
		partial.shader = shader
		profile.set(module, false)
		Binder.apply_profile(partial, profile)
		var flag := "deform_%s_enabled" % module
		check(uniforms.has(flag) and partial.get_shader_parameter(flag) == false, flag)
		check(partial.get_shader_parameter("deform_quality") == 0, module + " quality")
		for other in FEATURES:
			if other != module:
				var absent := "deform_%s_enabled" % other
				check(partial.get_shader_parameter(absent) == null, module + " skipped " + absent)


func test_profile(mat: ShaderMaterial) -> void:
	var profile := Profile.new()
	Binder.apply_profile(mat, profile)
	check(mat.get_shader_parameter("deform_quality") == 2, "default high quality")
	for feature in FEATURES:
		var flag := "deform_%s_enabled" % feature
		check(mat.get_shader_parameter(flag) == true, flag + " default")
		profile.set(feature, false)
		Binder.apply_profile(mat, profile)
		for other in FEATURES:
			var name := "deform_%s_enabled" % other
			check(mat.get_shader_parameter(name) == (feature != other), "toggle %s affects %s" % [feature, name])
		profile.set(feature, true)
	for level in [-1, 0, 1, 2, 3]:
		profile.set("quality", level)
		Binder.apply_profile(mat, profile)
		check(mat.get_shader_parameter("deform_quality") == clampi(level, 0, 2), "quality %d" % level)


func test_interaction(mat: ShaderMaterial) -> void:
	var center := Vector3(0.25, 1.5, 0.125)
	var offset := Vector3(0.0, -0.125, 0.0)
	Binder.press(mat, center, offset)
	check(mat.get_shader_parameter("press_center") == center, "pressure center")
	check(mat.get_shader_parameter("press_offset") == offset, "pressure offset")
	var offsets := PackedVector3Array()
	offsets.resize(Limits.PULL_NODES)
	offsets[0] = offset
	check(Binder.pull(mat, center, 0.25, 0.5, offsets, true), "valid pull")
	check(mat.get_shader_parameter("pull_active") == true, "active pull")
	check(mat.get_shader_parameter("pull_offsets") == offsets, "pull offsets")
	check(mat.get_shader_parameter("pull_center") == center, "pull center")
	check(mat.get_shader_parameter("pull_radius") == 0.25, "pull radius")
	check(mat.get_shader_parameter("pull_limit") == 0.5, "pull limit")
	check(not Binder.pull(mat, center, 0.25, 0.5, offsets.slice(1), true), "short pull array")
	check(mat.get_shader_parameter("pull_active") == false, "invalid pull deactivates")
	check(not Binder.pull(mat, center, 0.0, 0.5, offsets, true), "zero radius")
	check(not Binder.pull(mat, center, 0.25, -0.5, offsets, true), "negative limit")


func test_wetness(mat: ShaderMaterial) -> void:
	var spots := PackedVector4Array()
	spots.resize(Limits.WET_SPOTS)
	spots[0] = Vector4(1.0, 2.0, 3.0, 0.5)
	for n in [0, 1, Limits.WET_SPOTS]:
		check(Binder.wet(mat, spots, n, 0.25), "valid wet count %d" % n)
		check(mat.get_shader_parameter("wet_count") == n, "wet count %d" % n)
	check(mat.get_shader_parameter("wet_spots") == spots, "wet spots")
	check(mat.get_shader_parameter("wet_time") == 0.25, "elapsed time")
	for n in [-1, Limits.WET_SPOTS + 1]:
		check(not Binder.wet(mat, spots, n, 0.5), "invalid wet count %d" % n)
		check(mat.get_shader_parameter("wet_count") == 0, "invalid count clears wetness")
	check(not Binder.wet(mat, spots.slice(1), 1, 0.25), "short wet array")


func test_damage(mat: ShaderMaterial) -> void:
	var paths := PackedVector4Array()
	var bounds := PackedVector4Array()
	var closures := PackedFloat32Array()
	paths.resize(Limits.MAX_CUTS * Limits.PATH_SAMPLES)
	bounds.resize(Limits.MAX_CUTS)
	closures.resize(Limits.MAX_CUTS)
	paths[0] = Vector4(0.25, 0.5, 0.125, -0.125)
	bounds[0] = Vector4(0.25, 0.5, 0.125, 0.25)
	closures[0] = 0.5
	for n in [0, 1, Limits.MAX_CUTS]:
		check(Binder.cuts(mat, paths, bounds, n), "valid cut count %d" % n)
		check(mat.get_shader_parameter("cut_count") == n, "cut count %d" % n)
	check(mat.get_shader_parameter("paths") == paths, "cut paths")
	check(mat.get_shader_parameter("bounds") == bounds, "cut bounds")
	for n in [-1, Limits.MAX_CUTS + 1]:
		check(not Binder.cuts(mat, paths, bounds, n), "invalid cut count %d" % n)
		check(mat.get_shader_parameter("cut_count") == 0, "invalid count clears damage")
	check(not Binder.cuts(mat, paths.slice(1), bounds, 1), "short path array")
	check(not Binder.cuts(mat, paths, bounds.slice(1), 1), "short bounds array")
	check(Binder.closure(mat, closures), "valid closure")
	check(not Binder.closure(mat, closures.slice(1)), "short closure array")
	check(mat.get_shader_parameter("closure") == closures, "invalid closure keeps previous data")


func test_surface(mat: ShaderMaterial) -> void:
	for lod in [-2, -1, 0, 1, 2, 3]:
		Binder.surface_lod(mat, lod)
		var expected: int = lod if lod >= 0 and lod <= 2 else -1
		check(mat.get_shader_parameter("surface_lod") == expected, "surface LOD %d" % lod)
	var offsets := PackedVector3Array()
	offsets.resize(Limits.SURFACE_CAPACITY)
	offsets[-1] = Vector3(0.125, 0.0, 0.0)
	check(Binder.surface_motion(mat, offsets), "valid surface array")
	check(not Binder.surface_motion(mat, offsets.slice(1)), "short surface array")
	check(mat.get_shader_parameter("surface_motion") == offsets, "invalid motion keeps previous data")


func _initialize() -> void:
	test_modules()
	var mat := ShaderMaterial.new()
	mat.shader = Combined
	test_profile(mat)
	test_interaction(mat)
	test_wetness(mat)
	test_damage(mat)
	test_surface(mat)
	print("Deform checks: %d, failures: %d" % [checks, failures])
	if failures == 0:
		print("DEFORM TESTS PASSED")
	quit(1 if failures else 0)
