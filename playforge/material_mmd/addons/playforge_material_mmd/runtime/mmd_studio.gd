class_name MmdMaterialStudio
extends RefCounted

# Migrated & adapted from UnrealMaterialStudio (Godot-UnrealMaterial/forge/Godot/addons/unreal_material/runtime/studio.gd).
# Adds PRESET_BLENDER_TOON_PARITY matching Blender 4.3 EEVEE Next StudioWorld + Standard view transform (linear -> sRGB).

const PRESET_BLENDER_TOON_PARITY := 0
const PRESET_UE4_STUDIO := 1
const PRESET_DRAMATIC_RIM := 2
const PRESET_NEUTRAL_LAB := 3

const PRESET_LABELS := [
	"Blender Toon Parity",
	"UE4 Studio",
	"Dramatic Rim",
	"Neutral Lab",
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

# Blender StudioWorld linear background = (0.16, 0.19, 0.24) * 0.65 = (0.104, 0.1235, 0.156)
const BLENDER_BG_LINEAR := Color(0.104, 0.1235, 0.156, 1.0)
const DEFAULT_KEY_DIR := Vector3(0.417574, 0.615661, 0.668265)
const DEFAULT_FILL_DIR := Vector3(-0.519837, 0.422618, -0.742404)

const SKY_SHADER_CODE := """
shader_type sky;
uniform sampler2D panorama_tex : filter_linear, repeat_enable;
uniform float sky_yaw = 0.0;
uniform bool sky_flip_x = false;
uniform vec3 bg_bottom : source_color = vec3(0.065, 0.068, 0.074);
uniform vec3 bg_top : source_color = vec3(0.115, 0.118, 0.126);
void sky() {
	if (AT_CUBEMAP_PASS) {
		float su = sky_flip_x ? (1.0 - SKY_COORDS.x) : SKY_COORDS.x;
		COLOR = texture(panorama_tex, vec2(fract(su + sky_yaw), SKY_COORDS.y)).rgb;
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


static func _build_hdri_texture(preset: int) -> ImageTexture:
	if _hdri_cache.has(preset):
		return _hdri_cache[preset]
	var w := 128
	var h := 64
	var is_web := OS.has_feature("web")
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8 if is_web else Image.FORMAT_RGBAF)
	var sky_top := Color(0.26, 0.265, 0.275)
	var sky_mid := Color(0.32, 0.325, 0.335)
	var floor_col := Color(0.14, 0.145, 0.155)
	var bounce_col := Color(0.34, 0.335, 0.325)
	var key_dir := Vector3(0.45, 0.58, 0.68).normalized()
	var key_col := Color(1.0, 0.95, 0.88)
	var rim_dir := Vector3(-0.60, 0.36, -0.71).normalized()
	var rim_col := Color(0.90, 0.92, 0.96)
	var fill_dir := Vector3(-0.52, 0.30, 0.80).normalized()
	var fill_col := Color(0.60, 0.61, 0.63)

	if preset == PRESET_UE4_STUDIO:
		sky_top = Color(0.82, 0.52, 0.18)
		sky_mid = Color(0.78, 0.48, 0.16)
		floor_col = Color(0.20, 0.12, 0.04)
		bounce_col = Color(0.50, 0.30, 0.10)
		key_col = Color(1.0, 0.94, 0.84)
		rim_col = Color(0.92, 0.84, 0.70)
		fill_col = Color(0.72, 0.56, 0.38)
	elif preset == PRESET_DRAMATIC_RIM:
		sky_top = Color(0.055, 0.058, 0.068)
		sky_mid = Color(0.075, 0.078, 0.090)
		floor_col = Color(0.025, 0.026, 0.032)
		bounce_col = Color(0.095, 0.088, 0.085)
		key_col = Color(1.0, 0.92, 0.82)
		rim_col = Color(0.80, 0.90, 1.0)
		fill_col = Color(0.24, 0.25, 0.28)

	for y in h:
		var v := (float(y) + 0.5) / float(h)
		var phi := (v - 0.5) * PI
		var elev := -sin(phi)
		var cos_phi := cos(phi)
		var base_c := Color()
		if elev >= 0.0:
			var t := pow(clampf(elev, 0.0, 1.0), 0.72)
			base_c = sky_mid.lerp(sky_top, t)
		else:
			var t := pow(clampf(-elev, 0.0, 1.0), 0.65)
			base_c = bounce_col.lerp(floor_col, t)
		for x in w:
			var u := (float(x) + 0.5) / float(w)
			var theta := (u - 0.5) * TAU
			var dir := Vector3(-sin(theta) * cos_phi, elev, -cos(theta) * cos_phi)
			var c := base_c
			c += key_col * _rect_softbox(dir, key_dir, 0.28, 0.24, 0.14)
			c += rim_col * _rect_softbox(dir, rim_dir, 0.14, 0.56, 0.12)
			c += fill_col * _rect_softbox(dir, fill_dir, 0.38, 0.28, 0.24)
			c.a = 1.0
			if is_web:
				c = Color(clampf(c.r, 0.0, 1.0), clampf(c.g, 0.0, 1.0), clampf(c.b, 0.0, 1.0), 1.0)
			img.set_pixel(x, y, c)

	var tex := ImageTexture.create_from_image(img)
	_hdri_cache[preset] = tex
	return tex


static func linear_to_srgb_color(lin: Color) -> Color:
	return lin.linear_to_srgb()


static func set_directional_to_light(light: DirectionalLight3D, dir_to_light: Vector3) -> void:
	var d := dir_to_light.normalized()
	if d.length_squared() < 1e-6:
		d = DEFAULT_KEY_DIR.normalized()
	var up := Vector3.UP if absf(d.y) < 0.99 else Vector3.FORWARD
	light.transform = Transform3D(Basis.looking_at(-d, up), d * 3.0)


static func setup(root: Node3D, camera: Camera3D, preset := PRESET_BLENDER_TOON_PARITY) -> Dictionary:
	if camera.get_parent() == null:
		root.add_child(camera)
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.fov = 39.5978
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
	key.name = "MmdKeyLight"
	key.shadow_enabled = true
	key.shadow_bias = 0.070
	key.shadow_normal_bias = 1.2
	key.shadow_blur = 0.30
	key.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	key.directional_shadow_max_distance = 5.8
	key.directional_shadow_pancake_size = 1.5
	key.directional_shadow_fade_start = 0.95
	key.shadow_opacity = 1.0
	root.add_child(key)
	set_directional_to_light(key, DEFAULT_KEY_DIR)

	var fill := DirectionalLight3D.new()
	fill.name = "MmdFillLight"
	fill.shadow_enabled = false
	root.add_child(fill)
	set_directional_to_light(fill, DEFAULT_FILL_DIR)

	var rim := DirectionalLight3D.new()
	rim.name = "MmdRimLight"
	rim.shadow_enabled = false
	root.add_child(rim)
	set_directional_to_light(rim, Vector3(-0.60, 0.36, -0.71))

	var rig := {
		"env": env,
		"sky": sky,
		"sky_mat": sky_mat,
		"key": key,
		"fill": fill,
		"rim": rim,
		"preset": preset,
		"key_dir": DEFAULT_KEY_DIR.normalized(),
		"fill_dir": DEFAULT_FILL_DIR.normalized(),
		"bg_linear": BLENDER_BG_LINEAR,
		"postprocess_enabled": false,
		"key_enabled": true,
		"sky_enabled": true,
	}
	apply_preset(rig, preset)
	return rig


static func apply_lighting_override(rig: Dictionary, lighting: Dictionary) -> void:
	if lighting.is_empty():
		return
	var key: DirectionalLight3D = rig.key
	var fill: DirectionalLight3D = rig.fill
	var kd_arr: Array = lighting.get("key_dir_godot", [])
	if kd_arr.size() == 3:
		var kd := Vector3(float(kd_arr[0]), float(kd_arr[1]), float(kd_arr[2])).normalized()
		set_directional_to_light(key, kd)
		rig["key_dir"] = kd
	var fd_arr: Array = lighting.get("fill_dir_godot", [])
	if fd_arr.size() == 3:
		var fd := Vector3(float(fd_arr[0]), float(fd_arr[1]), float(fd_arr[2])).normalized()
		set_directional_to_light(fill, fd)
		rig["fill_dir"] = fd
	var wa_arr: Array = lighting.get("world_ambient_linear", [])
	if wa_arr.size() == 3:
		var bg_lin := Color(float(wa_arr[0]), float(wa_arr[1]), float(wa_arr[2]), 1.0)
		rig["bg_linear"] = bg_lin
		if int(rig.get("preset", PRESET_BLENDER_TOON_PARITY)) == PRESET_BLENDER_TOON_PARITY:
			var env: Environment = rig.env
			# Godot Color in BG_COLOR is sRGB-encoded in inspector / converted to linear on GPU.
			# Setting Color.linear_to_srgb() ensures the rendered sRGB framebuffer equals Blender Standard view output!
			env.background_color = bg_lin.linear_to_srgb()


static func apply_preset(rig: Dictionary, preset: int) -> void:
	rig["preset"] = preset
	var env: Environment = rig.env
	var sky_mat: ShaderMaterial = rig.sky_mat
	var key: DirectionalLight3D = rig.key
	var fill: DirectionalLight3D = rig.fill
	var rim: DirectionalLight3D = rig.rim

	env.glow_enabled = false
	env.ssao_enabled = false
	env.ssr_enabled = false
	env.sdfgi_enabled = false
	env.fog_enabled = false
	env.adjustment_enabled = false

	if preset == PRESET_BLENDER_TOON_PARITY:
		var bg_lin: Color = rig.get("bg_linear", BLENDER_BG_LINEAR)
		env.background_mode = Environment.BG_COLOR
		env.background_color = bg_lin.linear_to_srgb()
		env.background_energy_multiplier = 1.0
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = bg_lin.linear_to_srgb()
		env.ambient_light_energy = 1.0
		env.ambient_light_sky_contribution = 0.0
		env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		env.tonemap_exposure = 1.0
		env.tonemap_white = 1.0

		key.visible = true
		key.shadow_enabled = true
		key.light_color = Color.WHITE
		key.light_energy = 1.0
		fill.visible = false
		rim.visible = false
		set_directional_to_light(key, rig.get("key_dir", DEFAULT_KEY_DIR))
		return

	sky_mat.set_shader_parameter("panorama_tex", _build_hdri_texture(preset))
	env.background_mode = Environment.BG_SKY
	env.background_energy_multiplier = 1.0
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_color = Color.WHITE
	env.ambient_light_sky_contribution = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 6.0
	env.adjustment_enabled = true
	key.visible = true
	fill.visible = true
	rim.visible = true

	if preset == PRESET_DRAMATIC_RIM:
		sky_mat.set_shader_parameter("bg_bottom", Color("090a0d"))
		sky_mat.set_shader_parameter("bg_top", Color("12141a"))
		env.ambient_light_energy = 0.42
		env.tonemap_exposure = 1.02
		env.adjustment_contrast = 1.06
		env.adjustment_saturation = 1.04
		key.light_color = Color("fff0dc")
		key.light_energy = 2.0
		fill.light_color = Color("c8ccd2")
		fill.light_energy = 0.20
		rim.light_color = Color("d8e6f8")
		rim.light_energy = 1.35
	elif preset == PRESET_NEUTRAL_LAB:
		sky_mat.set_shader_parameter("bg_bottom", Color("1e2024"))
		sky_mat.set_shader_parameter("bg_top", Color("2a2d33"))
		env.ambient_light_energy = 0.72
		env.tonemap_exposure = 0.98
		env.adjustment_contrast = 1.02
		env.adjustment_saturation = 1.02
		key.light_color = Color("fffaf2")
		key.light_energy = 1.65
		fill.light_color = Color("e8eaee")
		fill.light_energy = 0.45
		rim.light_color = Color("e6eaf0")
		rim.light_energy = 0.65
	else:
		sky_mat.set_shader_parameter("bg_bottom", Color("1b1e24"))
		sky_mat.set_shader_parameter("bg_top", Color("282d36"))
		env.ambient_light_energy = 0.55
		env.tonemap_exposure = 0.96
		env.adjustment_contrast = 1.04
		env.adjustment_saturation = 1.02
		key.light_color = Color(1.0, 0.96, 0.90)
		key.light_energy = 1.4
		fill.light_color = Color(0.92, 0.94, 0.98)
		fill.light_energy = 0.35
		rim.light_color = Color(0.88, 0.93, 1.0)
		rim.light_energy = 0.65


static func set_postprocess_enabled(rig: Dictionary, enabled: bool) -> void:
	rig["postprocess_enabled"] = enabled


static func set_light_toggles(rig: Dictionary, key_enabled: bool, sky_enabled: bool) -> void:
	rig["key_enabled"] = key_enabled
	rig["sky_enabled"] = sky_enabled


static func apply_view_mode(rig: Dictionary, binder: Node, mode: int) -> void:
	var clamped_mode := clampi(mode, VIEW_MODE_LIT, VIEW_MODE_DETAIL)
	var key_on := bool(rig.get("key_enabled", true))
	var sky_on := bool(rig.get("sky_enabled", true))
	var pp_on := bool(rig.get("postprocess_enabled", false))
	if binder != null:
		if "key_enabled" in binder:
			binder.key_enabled = key_on
		if "sky_enabled" in binder:
			binder.sky_enabled = sky_on
		if "view" in binder:
			binder.view = clamped_mode
	var env: Environment = rig.env
	var key: DirectionalLight3D = rig.key
	if int(rig.get("preset", PRESET_BLENDER_TOON_PARITY)) == PRESET_BLENDER_TOON_PARITY:
		# Keep key.visible = true so Godot runs void light() even when direct lights are disabled (k0_s1 / albedo).
		key.visible = true
		key.shadow_enabled = key_on
		if clamped_mode == VIEW_MODE_ALBEDO or not pp_on:
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			env.tonemap_exposure = 1.0
			env.tonemap_white = 1.0
		else:
			env.tonemap_mode = Environment.TONE_MAPPER_AGX
			env.tonemap_exposure = 1.0
			env.tonemap_white = 1.0
	elif clamped_mode != VIEW_MODE_LIT:
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		env.tonemap_exposure = 1.0
	else:
		apply_preset(rig, int(rig.get("preset", PRESET_BLENDER_TOON_PARITY)))
