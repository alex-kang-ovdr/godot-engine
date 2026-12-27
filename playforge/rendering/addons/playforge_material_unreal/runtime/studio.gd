class_name UnrealMaterialStudio
extends RefCounted

# Reusable UE4/UE5 Paragon hero-select studio lighting + procedural studio IBL sky rig
# Uses Environment.BG_SKY with AT_CUBEMAP_PASS so gl_compatibility actually populates radiance_map
# AND avoids the GLES3 BG_COLOR 4x luminance_multiplier blowup.

const PRESET_UE4_STUDIO := 0
const PRESET_DRAMATIC_RIM := 1
const PRESET_NEUTRAL_LAB := 2
const PRESET_UE_HERO_SELECT := 3
const PRESET_ARENA := 4

const PRESET_LABELS := [
	"UE4 Studio",
	"Dramatic Rim",
	"Neutral Lab",
	"UE Hero Select",
	"Arena",
]

const VIEW_MODE_LIT := 0
const VIEW_MODE_ALBEDO := 1
const VIEW_MODE_LIGHTING := 2
const VIEW_MODE_DETAIL := 3
const VIEW_MODE_LABELS := [
	"Final Lit",
	"Albedo Only",
	"Lighting Only",
	"Detail Lighting",
]

const SKY_SHADER_CODE := """
shader_type sky;
uniform sampler2D panorama_tex : filter_linear, repeat_enable;
uniform float sky_yaw = 0.0;
uniform bool sky_flip_x = false;
uniform vec3 bg_bottom : source_color = vec3(0.065, 0.068, 0.074);
uniform vec3 bg_top : source_color = vec3(0.115, 0.118, 0.126);
uniform bool show_cubemap_bg = false;
uniform float bg_cubemap_gain = 1.0;
uniform float bg_cubemap_gamma = 2.2;
void sky() {
	float su = sky_flip_x ? (1.0 - SKY_COORDS.x) : SKY_COORDS.x;
	vec3 env_col = texture(panorama_tex, vec2(fract(su + sky_yaw), SKY_COORDS.y)).rgb;
	if (AT_CUBEMAP_PASS) {
		COLOR = env_col;
	} else if (show_cubemap_bg) {
		COLOR = pow(max(env_col, vec3(0.0)), vec3(bg_cubemap_gamma)) * bg_cubemap_gain;
	} else {
		float g = clamp(EYEDIR.y * 0.5 + 0.5, 0.0, 1.0);
		COLOR = mix(bg_bottom, bg_top, smoothstep(0.15, 0.85, g));
	}
}
"""


static var _hdri_cache := {}
static var _sky_shader: Shader = null

static func clear_cache() -> void:
	_hdri_cache.clear()
	_sky_shader = null

static func _get_sky_shader() -> Shader:
	if _sky_shader == null:
		_sky_shader = Shader.new()
		_sky_shader.code = SKY_SHADER_CODE
	return _sky_shader

static func _is_gl_compat() -> bool:
	return str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "gl_compatibility")) == "gl_compatibility"

static func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(edge1 - edge0, 1e-5), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

static func _rect_softbox(dir: Vector3, center: Vector3, half_w: float, half_h: float, softness: float) -> float:
	var up_ref := Vector3.UP if absf(center.y) < 0.92 else Vector3.FORWARD
	var right := center.cross(up_ref).normalized()
	var up := right.cross(center).normalized()
	var forward_dot := dir.dot(center)
	if forward_dot <= 0.05:
		return 0.0
	var u := dir.dot(right) / maxf(forward_dot, 0.25)
	var v := dir.dot(up) / maxf(forward_dot, 0.25)
	var du := 1.0 - _smoothstep(half_w, half_w + softness, absf(u))
	var dv := 1.0 - _smoothstep(half_h, half_h + softness, absf(v))
	return du * dv * _smoothstep(0.05, 0.45, forward_dot)

static func _build_hdri_texture(preset: int, raw_linear := false) -> ImageTexture:
	var cache_key := preset + (100 if raw_linear else 0)
	if _hdri_cache.has(cache_key):
		return _hdri_cache[cache_key]

	var w := 256
	var h := 128
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBAF)
	var compat := _is_gl_compat()
	# GLES3 sky.glsl runs srgb_to_linear() + ACES on COLOR before baking 8-bit radiance_map,
	# so keep GLES3 walls in sRGB (~0.04..0.16) and softbox peaks at <= 1.0 sRGB (avoid cubic blowup).
	var peak := 1.0 if compat else 2.0

	# Neutral-cool high-contrast studio cyclorama calibrated for metals, dark lacquer & clearcoat
	var sky_top := Color(0.22, 0.26, 0.34)
	var sky_mid := Color(0.16, 0.18, 0.22)
	var floor_col := Color(0.025, 0.028, 0.036)
	var bounce_col := Color(0.07, 0.075, 0.09)
	var key_dir := Vector3(0.45, 0.58, 0.68).normalized()
	var key_col := Color(1.0 * peak, 0.97 * peak, 0.92 * peak)
	var strip_l_dir := Vector3(-0.32, 0.18, 0.93).normalized()
	var strip_r_dir := Vector3(0.38, 0.22, 0.90).normalized()
	var strip_col := Color(0.96 * peak, 0.97 * peak, 1.0 * peak)
	var top_col := Color(0.96 * peak, 0.97 * peak, 1.0 * peak)
	var rim_dir := Vector3(-0.60, 0.36, -0.71).normalized()
	var rim_col := Color(0.86 * peak, 0.92 * peak, 1.0 * peak)
	var back_warm_dir := Vector3(0.62, 0.32, -0.70).normalized()
	var back_warm_col := Color(0.94 * peak, 0.92 * peak, 0.88 * peak)
	var fill_dir := Vector3(-0.52, 0.30, 0.80).normalized()
	var fill_col := Color(0.32 * peak, 0.35 * peak, 0.40 * peak)

	if preset == PRESET_UE4_STUDIO and raw_linear:
		sky_top = Color(0.22, 0.26, 0.34)
		sky_mid = Color(0.16, 0.18, 0.22)
		floor_col = Color(0.025, 0.028, 0.036)
		bounce_col = Color(0.07, 0.075, 0.09)
		key_col = Color(1.0, 0.97, 0.92)
		strip_col = Color(0.96, 0.97, 1.0)
		top_col = Color(0.96, 0.97, 1.0)
		rim_col = Color(0.86, 0.92, 1.0)
		back_warm_col = Color(0.94, 0.92, 0.88)
		fill_col = Color(0.32, 0.35, 0.40)
	elif preset == PRESET_DRAMATIC_RIM:
		sky_top = Color(0.055, 0.058, 0.068)
		sky_mid = Color(0.075, 0.078, 0.090)
		floor_col = Color(0.025, 0.026, 0.032)
		bounce_col = Color(0.095, 0.088, 0.085)
		key_col = Color(1.0 * peak, 0.92 * peak, 0.82 * peak)
		rim_col = Color(0.80 * peak, 0.90 * peak, 1.0 * peak)
		fill_col = Color(0.24 * peak, 0.25 * peak, 0.28 * peak)
		back_warm_col = Color(0.72 * peak, 0.62 * peak, 0.54 * peak)
	elif preset == PRESET_NEUTRAL_LAB:
		sky_top = Color(0.26, 0.265, 0.275)
		sky_mid = Color(0.32, 0.325, 0.335)
		floor_col = Color(0.14, 0.145, 0.155)
		bounce_col = Color(0.34, 0.335, 0.325)
		key_col = Color(0.98 * peak, 0.97 * peak, 0.95 * peak)
		rim_col = Color(0.90 * peak, 0.92 * peak, 0.96 * peak)
		fill_col = Color(0.60 * peak, 0.61 * peak, 0.63 * peak)
		back_warm_col = Color(0.82 * peak, 0.80 * peak, 0.78 * peak)
	elif preset == PRESET_UE_HERO_SELECT:
		sky_top = Color(0.30, 0.34, 0.42)
		sky_mid = Color(0.22, 0.24, 0.29)
		floor_col = Color(0.045, 0.048, 0.056)
		bounce_col = Color(0.12, 0.125, 0.14)
		key_col = Color(1.0 * peak, 0.97 * peak, 0.92 * peak)
		strip_col = Color(0.96 * peak, 0.98 * peak, 1.0 * peak)
		top_col = Color(0.96 * peak, 0.97 * peak, 1.0 * peak)
		rim_col = Color(0.88 * peak, 0.93 * peak, 1.0 * peak)
		fill_col = Color(0.40 * peak, 0.42 * peak, 0.46 * peak)
		back_warm_col = Color(0.92 * peak, 0.90 * peak, 0.86 * peak)
	elif preset == PRESET_ARENA:
		sky_top = Color(0.08, 0.13, 0.23)
		sky_mid = Color(0.13, 0.21, 0.35)
		floor_col = Color(0.05, 0.08, 0.14)
		bounce_col = Color(0.22, 0.40, 0.56)
		key_col = Color(0.95 * peak, 0.92 * peak, 0.86 * peak)
		strip_col = Color(0.45 * peak, 0.82 * peak, 0.98 * peak)
		top_col = Color(0.55 * peak, 0.78 * peak, 0.95 * peak)
		rim_col = Color(0.42 * peak, 0.86 * peak, 1.0 * peak)
		back_warm_col = Color(0.75 * peak, 0.84 * peak, 0.96 * peak)
		fill_col = Color(0.24 * peak, 0.38 * peak, 0.54 * peak)

	for y in h:
		var v := (float(y) + 0.5) / float(h)
		var phi := (v - 0.5) * PI
		var elev := -sin(phi)
		var cos_phi := cos(phi)
		var base_r := 0.0
		var base_g := 0.0
		var base_b := 0.0
		if elev >= 0.0:
			var t := pow(clampf(elev, 0.0, 1.0), 0.72)
			base_r = lerpf(sky_mid.r, sky_top.r, t)
			base_g = lerpf(sky_mid.g, sky_top.g, t)
			base_b = lerpf(sky_mid.b, sky_top.b, t)
		else:
			var t := pow(clampf(-elev, 0.0, 1.0), 0.65)
			base_r = lerpf(bounce_col.r, floor_col.r, t)
			base_g = lerpf(bounce_col.g, floor_col.g, t)
			base_b = lerpf(bounce_col.b, floor_col.b, t)

		for x in w:
			var u := (float(x) + 0.5) / float(w)
			var theta := (u - 0.5) * TAU
			var dir := Vector3(-sin(theta) * cos_phi, elev, -cos(theta) * cos_phi)

			var r := base_r
			var g := base_g
			var b := base_b

			# Overhead softbox strip (softened for UE4_STUDIO so upward-facing metals gleam without blowing out the floor)
			var top_band := _smoothstep(0.68, 0.94, elev) * (0.35 if preset == PRESET_UE4_STUDIO else 0.92)
			r += top_col.r * top_band
			g += top_col.g * top_band
			b += top_col.b * top_band

			# Warm rectangular Key Softbox (front-right)
			var key_w := _rect_softbox(dir, key_dir, 0.28, 0.24, 0.14)
			r += key_col.r * key_w
			g += key_col.g * key_w
			b += key_col.b * key_w

			# Two tall vertical specular reflection ribbons for black lacquer legs & armor
			var ribbon_h := 0.42 if preset == PRESET_UE4_STUDIO else 0.62
			var sl_w := _rect_softbox(dir, strip_l_dir, 0.11, ribbon_h, 0.08)
			var sr_w := _rect_softbox(dir, strip_r_dir, 0.11, ribbon_h, 0.08)
			var ribbon_w := sl_w + sr_w
			r += strip_col.r * ribbon_w
			g += strip_col.g * ribbon_w
			b += strip_col.b * ribbon_w

			# Cool-neutral Rim vertical strip (back-left)
			var rim_w := _rect_softbox(dir, rim_dir, 0.14, 0.56, 0.12)
			r += rim_col.r * rim_w
			g += rim_col.g * rim_w
			b += rim_col.b * rim_w

			# Warm-neutral back kicker so capes, rings & metals gleam from rear angles
			var bw_w := _rect_softbox(dir, back_warm_dir, 0.22, 0.38, 0.16)
			r += back_warm_col.r * bw_w
			g += back_warm_col.g * bw_w
			b += back_warm_col.b * bw_w

			# Soft front-left Fill panel
			var fill_w := _rect_softbox(dir, fill_dir, 0.38, 0.28, 0.24)
			r += fill_col.r * fill_w
			g += fill_col.g * fill_w
			b += fill_col.b * fill_w

			# Subtle warm horizon bounce ring
			var horizon := exp(-pow((elev + 0.04) * 5.2, 2.0)) * 0.40
			r += bounce_col.r * horizon
			g += bounce_col.g * horizon
			b += bounce_col.b * horizon

			if compat:
				img.set_pixel(x, y, Color(minf(r, 1.0), minf(g, 1.0), minf(b, 1.0), 1.0))
			else:
				img.set_pixel(x, y, Color(r, g, b, 1.0))

	var tex := ImageTexture.create_from_image(img)
	_hdri_cache[cache_key] = tex
	return tex

static func create_sky_material(preset: int, visible_cubemap := true, gain := 1.0, gamma := 2.2) -> ShaderMaterial:
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = _get_sky_shader()
	sky_mat.set_shader_parameter("panorama_tex", _build_hdri_texture(preset))
	sky_mat.set_shader_parameter("show_cubemap_bg", visible_cubemap)
	sky_mat.set_shader_parameter("bg_cubemap_gain", gain)
	sky_mat.set_shader_parameter("bg_cubemap_gamma", gamma)
	return sky_mat

static func setup(root: Node3D, camera: Camera3D, preset := PRESET_UE4_STUDIO) -> Dictionary:
	if camera.get_parent() == null:
		root.add_child(camera)
	camera.fov = 40.0
	camera.near = 0.05
	camera.far = 100.0

	var env := Environment.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = _get_sky_shader()
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	env.sky = sky
	camera.environment = env

	var key := DirectionalLight3D.new()
	key.name = "UnrealKeyLight"
	key.shadow_enabled = true
	key.shadow_bias = 0.06
	key.shadow_normal_bias = 1.1
	key.shadow_blur = 2.2
	key.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	key.directional_shadow_max_distance = 5.0
	key.directional_shadow_fade_start = 0.85
	key.shadow_opacity = 0.88
	root.add_child(key)
	key.look_at_from_position(Vector3(0.45, 0.58, 0.68) * 3.0, Vector3.ZERO, Vector3.UP)

	var rim := DirectionalLight3D.new()
	rim.name = "UnrealRimLight"
	rim.shadow_enabled = false
	root.add_child(rim)
	rim.look_at_from_position(Vector3(-0.60, 0.36, -0.71) * 3.0, Vector3.ZERO, Vector3.UP)

	var fill := DirectionalLight3D.new()
	fill.name = "UnrealFillLight"
	fill.shadow_enabled = false
	root.add_child(fill)
	fill.look_at_from_position(Vector3(-0.52, 0.30, 0.80) * 3.0, Vector3.ZERO, Vector3.UP)

	var rig := {
		"env": env,
		"sky": sky,
		"sky_mat": sky_mat,
		"key": key,
		"rim": rim,
		"fill": fill,
		"postprocess_enabled": true,
		"key_enabled": true,
		"sky_enabled": true,
	}
	apply_preset(rig, preset)
	return rig

static func apply_preset(rig: Dictionary, preset: int) -> void:
	var env: Environment = rig.env
	var sky_mat: ShaderMaterial = rig.sky_mat
	var key: DirectionalLight3D = rig.key
	var rim: DirectionalLight3D = rig.rim
	var fill: DirectionalLight3D = rig.fill

	sky_mat.set_shader_parameter("panorama_tex", _build_hdri_texture(preset))
	env.background_mode = Environment.BG_SKY
	env.background_energy_multiplier = 1.0
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_color = Color.WHITE
	env.ambient_light_sky_contribution = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.glow_bloom = 0.0
	env.adjustment_enabled = true

	if preset == PRESET_ARENA:
		sky_mat.set_shader_parameter("bg_bottom", Color("121c2c"))
		sky_mat.set_shader_parameter("bg_top", Color("172438"))
		env.ambient_light_energy = 0.44
		env.tonemap_exposure = 0.90
		env.glow_intensity = 0.16
		env.glow_strength = 0.42
		env.glow_hdr_threshold = 1.60
		env.adjustment_contrast = 1.04
		env.adjustment_saturation = 1.03
		key.light_color = Color("fff2df")
		key.light_energy = 1.15
		key.shadow_opacity = 0.86
		rim.light_color = Color("9adfff")
		rim.light_energy = 0.85
		fill.light_color = Color("ffeede")
		fill.light_energy = 0.35
	elif preset == PRESET_DRAMATIC_RIM:
		sky_mat.set_shader_parameter("bg_bottom", Color("090a0d"))
		sky_mat.set_shader_parameter("bg_top", Color("12141a"))
		env.ambient_light_energy = 0.42
		env.tonemap_exposure = 1.02
		env.glow_intensity = 0.20
		env.glow_strength = 0.50
		env.glow_hdr_threshold = 1.55
		env.adjustment_contrast = 1.06
		env.adjustment_saturation = 1.04
		key.light_color = Color("fff0dc")
		key.light_energy = 2.20
		key.shadow_opacity = 0.88
		rim.light_color = Color("d8e6f8")
		rim.light_energy = 1.35
		fill.light_color = Color("c8ccd2")
		fill.light_energy = 0.14
	elif preset == PRESET_NEUTRAL_LAB:
		sky_mat.set_shader_parameter("bg_bottom", Color("1e2024"))
		sky_mat.set_shader_parameter("bg_top", Color("2a2d33"))
		env.ambient_light_energy = 0.72
		env.tonemap_exposure = 0.98
		env.glow_intensity = 0.12
		env.glow_strength = 0.36
		env.glow_hdr_threshold = 1.85
		env.adjustment_contrast = 1.02
		env.adjustment_saturation = 1.02
		key.light_color = Color("fffaf2")
		key.light_energy = 1.65
		key.shadow_opacity = 0.82
		rim.light_color = Color("e6eaf0")
		rim.light_energy = 0.65
		fill.light_color = Color("e8eaee")
		fill.light_energy = 0.45
	elif preset == PRESET_UE_HERO_SELECT:
		sky_mat.set_shader_parameter("bg_bottom", Color("242830"))
		sky_mat.set_shader_parameter("bg_top", Color("404652"))
		env.ambient_light_energy = 0.55
		env.tonemap_exposure = 0.96
		env.glow_intensity = 0.14
		env.glow_strength = 0.40
		env.glow_hdr_threshold = 1.70
		env.adjustment_contrast = 1.05
		env.adjustment_saturation = 1.04
		key.light_color = Color(1.0, 0.97, 0.93)
		key.light_energy = 1.85
		key.shadow_opacity = 0.86
		rim.light_color = Color(0.88, 0.93, 1.0)
		rim.light_energy = 0.95
		fill.light_color = Color(0.90, 0.93, 0.98)
		fill.light_energy = 0.36
	else:
		# PRESET_UE4_STUDIO (high-contrast neutral-cool hero studio matching UE5 reflections)
		sky_mat.set_shader_parameter("bg_bottom", Color("0b0d12"))
		sky_mat.set_shader_parameter("bg_top", Color("181d26"))
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		env.ambient_light_color = Color.WHITE
		env.ambient_light_sky_contribution = 1.0
		env.ambient_light_energy = 0.48
		env.background_energy_multiplier = 1.0
		env.tonemap_exposure = 0.96
		env.glow_intensity = 0.14
		env.glow_strength = 0.40
		env.glow_hdr_threshold = 1.60
		env.adjustment_contrast = 1.05
		env.adjustment_saturation = 1.04
		key.light_color = Color(1.0, 0.97, 0.93)
		key.light_energy = 1.75
		key.shadow_opacity = 0.88
		rim.light_color = Color(0.84, 0.91, 1.0)
		rim.light_energy = 0.88
		fill.light_color = Color(0.90, 0.93, 0.98)
		fill.light_energy = 0.32

static func set_postprocess_enabled(rig: Dictionary, enabled: bool) -> void:
	rig["postprocess_enabled"] = enabled

static func set_light_toggles(rig: Dictionary, key_enabled: bool, sky_enabled: bool) -> void:
	rig["key_enabled"] = key_enabled
	rig["sky_enabled"] = sky_enabled

static func _apply_raw_linear_rig(rig: Dictionary, preset: int) -> void:
	var env: Environment = rig.env
	var sky_mat: ShaderMaterial = rig.sky_mat
	var key: DirectionalLight3D = rig.key
	var rim: DirectionalLight3D = rig.rim
	var fill: DirectionalLight3D = rig.fill
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.glow_enabled = false
	env.adjustment_enabled = false
	sky_mat.set_shader_parameter("panorama_tex", _build_hdri_texture(preset, true))
	if preset == PRESET_UE4_STUDIO:
		sky_mat.set_shader_parameter("bg_bottom", Color.BLACK)
		sky_mat.set_shader_parameter("bg_top", Color.BLACK)
		# GLES3 splits specular (radiance_map * background_energy_multiplier) and
		# diffuse ambient (mix(ambient_light_color * ambient_light_energy, cubemap, sky_contribution)).
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		env.ambient_light_color = Color.WHITE
		env.ambient_light_sky_contribution = 1.0
		env.background_energy_multiplier = 0.98
		key.light_color = Color(1.0, 0.96, 0.90)
		key.light_energy = 0.50
		key.shadow_opacity = 0.88
		rim.light_color = Color(0.88, 0.93, 1.0)
		rim.light_energy = 0.33
		fill.light_color = Color(0.95, 0.96, 0.98)
		fill.light_energy = 0.20

static func apply_view_mode(rig: Dictionary, floor_mi: MeshInstance3D, mode: int, preset := PRESET_UE4_STUDIO, postprocess_enabled: Variant = null) -> void:
	if postprocess_enabled == null:
		postprocess_enabled = rig.postprocess_enabled
	rig["postprocess_enabled"] = postprocess_enabled
	apply_preset(rig, preset)
	var env: Environment = rig.env
	var sky_mat: ShaderMaterial = rig.sky_mat
	var key: DirectionalLight3D = rig.key
	var rim: DirectionalLight3D = rig.rim
	var fill: DirectionalLight3D = rig.fill

	if mode == VIEW_MODE_ALBEDO:
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		env.tonemap_exposure = 1.0
		env.adjustment_enabled = false
		env.glow_enabled = false
		env.ambient_light_energy = 0.0
		sky_mat.set_shader_parameter("bg_bottom", Color.BLACK)
		sky_mat.set_shader_parameter("bg_top", Color.BLACK)
		key.light_energy = 0.0
		rim.light_energy = 0.0
		fill.light_energy = 0.0
	else:
		if not postprocess_enabled:
			_apply_raw_linear_rig(rig, preset)
		var key_on := bool(rig.get("key_enabled", true))
		var sky_on := bool(rig.get("sky_enabled", true))
		key.visible = key_on
		if not key_on:
			key.light_energy = 0.0
		if not sky_on:
			env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
			env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
			env.ambient_light_energy = 0.0
			env.background_energy_multiplier = 0.0

	if floor_mi != null and floor_mi.material_override is ShaderMaterial:
		(floor_mi.material_override as ShaderMaterial).set_shader_parameter("debug_view_mode", mode)

static func set_studio_floor_ue5_match(mi: MeshInstance3D, enabled: bool) -> void:
	if mi == null:
		return
	if mi.mesh is PlaneMesh:
		(mi.mesh as PlaneMesh).size = Vector2(25.0, 25.0) if enabled else Vector2(6.8, 6.8)
	if mi.material_override is ShaderMaterial:
		(mi.material_override as ShaderMaterial).set_shader_parameter("flat_ue5_stage", enabled)

static func create_studio_floor(radius := 3.4) -> MeshInstance3D:
	var plane := PlaneMesh.new()
	plane.size = Vector2(radius * 2.0, radius * 2.0)
	plane.subdivide_width = 1
	plane.subdivide_depth = 1

	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx, depth_draw_opaque;
uniform float floor_radius = 3.4;
uniform vec3 center_color : source_color = vec3(0.035, 0.034, 0.032);
uniform vec3 edge_color : source_color = vec3(0.006, 0.006, 0.007);
uniform bool flat_ue5_stage = false;
uniform vec3 flat_color : source_color = vec3(0.197, 0.200, 0.208);
uniform int debug_view_mode = 0;
varying vec3 v_local_pos;
void vertex() {
	v_local_pos = VERTEX;
}
void fragment() {
	if (flat_ue5_stage) {
		ALBEDO = flat_color;
		ROUGHNESS = 0.62;
		METALLIC = 0.0;
		SPECULAR = 0.32;
		ALPHA = 1.0;
	} else {
		float d = length(v_local_pos.xz);
		float t = clamp(d / max(floor_radius, 0.1), 0.0, 1.0);
		ALBEDO = mix(center_color, edge_color, smoothstep(0.0, 0.85, t));
		ROUGHNESS = mix(0.76, 0.94, t);
		METALLIC = 0.0;
		SPECULAR = 0.22;
		ALPHA = 1.0 - smoothstep(floor_radius * 0.35, floor_radius, d);
	}
	if (debug_view_mode == 1) {
		EMISSION = clamp(ALBEDO, vec3(0.0), vec3(1.0));
		ALBEDO = vec3(0.0);
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		AO = 0.0;
	} else if (debug_view_mode == 2) {
		ALBEDO = vec3(0.461);
		ROUGHNESS = 0.95;
		SPECULAR = 0.0;
		EMISSION = vec3(0.0);
	} else if (debug_view_mode == 3) {
		ALBEDO = vec3(0.461);
		ROUGHNESS = 0.50;
		SPECULAR = 0.50;
		EMISSION = vec3(0.0);
	}
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("floor_radius", radius)

	var mi := MeshInstance3D.new()
	mi.name = "ParagonStudioFloor"
	mi.mesh = plane
	mi.material_override = mat
	mi.position = Vector3(0.0, -0.002, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi
