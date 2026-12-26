extends RefCounted
## All centers use bind space. Pressure and pull offsets are world-space vectors.
const Limits = preload("deform_limits.gd")
const Profile = preload("deform_profile.gd")

static func apply_profile(mat: ShaderMaterial, profile: Profile) -> void:
	# Partial materials may opt into just one include. Never write unknown flags.
	var flags := {
		"deform_interaction_enabled": profile.interaction,
		"deform_damage_enabled": profile.damage,
		"deform_wetness_enabled": profile.wetness,
		"deform_regions_enabled": profile.regions,
		"deform_surface_enabled": profile.surface,
		"deform_quality": clampi(profile.quality, 0, 2)
	}
	for uniform in mat.shader.get_shader_uniform_list():
		if flags.has(uniform.name):
			mat.set_shader_parameter(uniform.name, flags[uniform.name])

static func press(mat: ShaderMaterial, center: Vector3, offset: Vector3) -> void:
	mat.set_shader_parameter("press_center", center)
	mat.set_shader_parameter("press_offset", offset)

static func pull(mat: ShaderMaterial, center: Vector3, radius: float, limit: float, offsets: PackedVector3Array, active: bool) -> bool:
	if offsets.size() != Limits.PULL_NODES or radius <= 0.0 or limit <= 0.0:
		mat.set_shader_parameter("pull_active", false)
		return false
	mat.set_shader_parameter("pull_center", center)
	mat.set_shader_parameter("pull_radius", radius)
	mat.set_shader_parameter("pull_limit", limit)
	mat.set_shader_parameter("pull_offsets", offsets)
	mat.set_shader_parameter("pull_active", active)
	return true

static func wet(mat: ShaderMaterial, spots: PackedVector4Array, count: int, elapsed: float) -> bool:
	if spots.size() != Limits.WET_SPOTS or count < 0 or count > Limits.WET_SPOTS:
		mat.set_shader_parameter("wet_count", 0)
		return false
	mat.set_shader_parameter("wet_spots", spots)
	mat.set_shader_parameter("wet_count", count)
	mat.set_shader_parameter("wet_time", elapsed)
	return true

static func cuts(mat: ShaderMaterial, paths: PackedVector4Array, bounds: PackedVector4Array, count: int) -> bool:
	if paths.size() != Limits.MAX_CUTS * Limits.PATH_SAMPLES or bounds.size() != Limits.MAX_CUTS or count < 0 or count > Limits.MAX_CUTS:
		mat.set_shader_parameter("cut_count", 0)
		return false
	mat.set_shader_parameter("paths", paths)
	mat.set_shader_parameter("bounds", bounds)
	mat.set_shader_parameter("cut_count", count)
	return true

static func closure(mat: ShaderMaterial, values: PackedFloat32Array) -> bool:
	if values.size() != Limits.MAX_CUTS:
		return false
	mat.set_shader_parameter("closure", values)
	return true

static func surface_lod(mat: ShaderMaterial, lod: int) -> void:
	mat.set_shader_parameter("surface_lod", lod if lod >= 0 and lod <= 2 else -1)

static func surface_motion(mat: ShaderMaterial, offsets: PackedVector3Array) -> bool:
	if offsets.size() != Limits.SURFACE_CAPACITY:
		return false
	mat.set_shader_parameter("surface_motion", offsets)
	return true
