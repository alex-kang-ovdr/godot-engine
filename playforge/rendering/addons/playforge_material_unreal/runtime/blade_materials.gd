class_name UnrealBladeMaterials
extends RefCounted
## Adapter for the Eve/Tachy GLB material slots. Never edits the source resource.

const STUDIO := preload("../shaders/blade/studio.gdshader")
const CORE := preload("../shaders/blade/hair_core.gdshader")
const WISP := preload("../shaders/blade/hair_wisp.gdshader")
const BANGS := preload("../shaders/blade/hair_bangs.gdshader")
const LASH := preload("../shaders/blade/eyelash.gdshader")

const HAIR_DEFAULTS := {
	"core_cutoff": 0.52, "wisp_u_cutoff": 0.5, "wisp_opacity": 1.0,
	"wisp_softness": 1.0, "bangs_opacity": 1.0, "tip_softness": 0.0,
	"rim_translucency": 0.24, "lash_opacity": 0.78, "show_stiff_map": 0.0,
	"alpha_curve_params": Vector4(0.08, 0.90, 0.48, 0.50), "alpha_free_floor": 0.12,
}


static func _pass(shader: Shader, source: BaseMaterial3D, eve: bool, options: Dictionary) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("backlight_col", Color(0.45, 0.25, 0.14) if eve else Color(0.24, 0.22, 0.26))
	if shader == LASH:
		mat.set_shader_parameter("albedo_col", source.albedo_color)
	else:
		mat.set_shader_parameter("albedo_tex", source.albedo_texture)
		mat.set_shader_parameter("eve", eve)
		mat.set_shader_parameter("studio", options.get("studio", true))
	for uniform in shader.get_shader_uniform_list():
		var key: String = uniform.name
		if HAIR_DEFAULTS.has(key):
			mat.set_shader_parameter(key, options.get(key, HAIR_DEFAULTS[key]))
	return mat


static func _hair(source: BaseMaterial3D, eve: bool, options: Dictionary) -> ShaderMaterial:
	var name := source.resource_name.to_lower()
	var wisps := "hair_new2" in name
	var bangs := "bangs" in name
	var fringe := _pass(WISP, source, eve, options)
	fringe.render_priority = 4 if bangs or wisps else 2
	fringe.set_shader_parameter("is_wisp_only", 1.0 if wisps else 0.0)
	fringe.set_shader_parameter("core_fringe_opacity", 0.0 if bangs or wisps else 1.0)
	if wisps:
		return fringe
	var first := _pass(BANGS if bangs else CORE, source, eve, options)
	first.render_priority = 3 if bangs else 0
	first.next_pass = fringe
	return first


static func _part(name: String) -> int:
	if "head_v02" in name or "na_21_head" in name or "09_skin" in name:
		return 0
	if "eyerefractive" in name or name.ends_with("_eye"):
		return 2
	for token in ["09_suit", "09_metal", "09_lace", "10_suit", "10_boost", "10_wire"]:
		if token in name and "emissive" not in name:
			return 3
	return -1


static func create(source: BaseMaterial3D, role: String, options: Dictionary = {}) -> Material:
	if not source or role not in ["eve", "tachy"]:
		return null
	var name := source.resource_name.to_lower()
	var eve := role == "eve"
	var translucent := bool(options.get("translucent", true))
	var part := _part(name)
	if "hair" in name or "hr_01" in name:
		if not source.albedo_texture:
			return null
		if translucent:
			return _hair(source, eve, options)
		part = 1
	elif "eyelash" in name or name.begins_with("newmaterial"):
		if translucent:
			var lash := _pass(LASH, source, eve, options)
			lash.render_priority = 2
			return lash
		var opaque := source.duplicate() as BaseMaterial3D
		opaque.cull_mode = BaseMaterial3D.CULL_DISABLED
		opaque.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		return opaque
	elif "eyebrow" in name or "eyeshadow" in name or "tearline" in name or "plastic_2_inst" in name:
		var overlay := source.duplicate() as BaseMaterial3D
		overlay.cull_mode = BaseMaterial3D.CULL_DISABLED
		overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		overlay.render_priority = 1 if "eyebrow" in name else 0
		if "plastic_2_inst" in name:
			overlay.albedo_color.a = options.get("cape_opacity", 0.16)
		return overlay
	elif "wireemissive" in name:
		var wire := source.duplicate() as BaseMaterial3D
		wire.emission_enabled = true
		wire.emission = Color(1.0, 0.18, 0.05)
		wire.emission_energy_multiplier = 1.4
		return wire
	if part < 0 or not source.albedo_texture:
		return null
	if not options.get("studio", true):
		if part != 1:
			return null
		var masked := source.duplicate() as BaseMaterial3D
		masked.cull_mode = BaseMaterial3D.CULL_DISABLED
		masked.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		masked.alpha_scissor_threshold = 0.40
		return masked
	var mat := ShaderMaterial.new()
	mat.shader = STUDIO
	mat.set_shader_parameter("base_map", source.albedo_texture)
	mat.set_shader_parameter("tint", source.albedo_color)
	mat.set_shader_parameter("normal_map", source.normal_texture)
	mat.set_shader_parameter("has_normal", source.normal_texture != null)
	mat.set_shader_parameter("orm", source.roughness_texture)
	mat.set_shader_parameter("has_orm", source.roughness_texture != null)
	mat.set_shader_parameter("metal", source.metallic)
	mat.set_shader_parameter("eve", eve)
	mat.set_shader_parameter("part", part)
	return mat
