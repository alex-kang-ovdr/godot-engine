extends Node3D

## PlayForge YEBIS Optical Showcase Studio featuring 7 dedicated YEBIS / UE5 / Unity 6 stages
## across Forward+, Forward Mobile, and Compatibility (GLES3).

const YebisShowcaseStagesScript := preload("res://demo/yebis_showcase_stages.gd")

const STAGE_ORDER: Array[String] = [
	"01_cinematic",
	"02_glare",
	"03_bokeh",
	"04_motion",
	"05_grading",
	"06_mobile",
	"07_compat",
]

var world_env: WorldEnvironment
var camera: Camera3D
var yebis_effect: YebisCompositorEffect
var compat_overlay: YebisCompatOverlay
var hud_label: Label

var _hud_canvas: CanvasLayer
var _stages_builder: YebisShowcaseStagesScript
var _stages: Dictionary = {}
var _active_stage_id: String = "01_cinematic"
var _yebis_active: bool = true
var _manual_step: bool = false
var _elapsed: float = 0.0
var _base_cam_pos: Vector3 = Vector3(0.0, 1.85, 1.45)


func _ready() -> void:
	_build_environment()
	_build_camera()
	_build_all_showcase_stages()
	_build_volumes_and_hud()
	apply_showcase_pair("01_cinematic", true)
	# Default to continuous animation when run directly (scripts override _manual_step = true)
	_manual_step = false


func _exit_tree() -> void:
	if yebis_effect != null:
		yebis_effect.cleanup()


func _process(delta: float) -> void:
	if not _manual_step:
		step_showcase(delta)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var ke := event as InputEventKey
		if ke.keycode >= KEY_1 and ke.keycode <= KEY_7:
			var idx := ke.keycode - KEY_1
			apply_showcase_pair(STAGE_ORDER[idx], _yebis_active)
			_manual_step = false
		elif ke.keycode == KEY_SPACE:
			apply_showcase_pair(_active_stage_id, not _yebis_active)
			_manual_step = false


func step_showcase(dt: float) -> void:
	_elapsed += dt
	if not _stages.has(_active_stage_id):
		return
	var st: Dictionary = _stages[_active_stage_id]
	var step_fn: Callable = st.get("step_fn", Callable())
	if step_fn.is_valid():
		step_fn.call(dt, _elapsed)


func reset_kinetic_pose() -> void:
	_elapsed = 0.0
	for k in _stages.keys():
		var st: Dictionary = _stages[k]
		var reset_fn: Callable = st.get("reset_fn", Callable())
		if reset_fn.is_valid():
			reset_fn.call()


func _build_environment() -> void:
	world_env = WorldEnvironment.new()
	world_env.name = "WorldEnvironment"

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.85
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	world_env.environment = env

	yebis_effect = YebisCompositorEffect.new()
	yebis_effect.profile = YebisProfile.create_preset_cinematic()
	var comp := Compositor.new()
	comp.compositor_effects = [yebis_effect]
	world_env.compositor = comp
	add_child(world_env)

	compat_overlay = YebisCompatOverlay.new()
	compat_overlay.name = "YebisCompatOverlay"
	compat_overlay.profile = yebis_effect.profile
	add_child(compat_overlay)


func _build_camera() -> void:
	camera = Camera3D.new()
	camera.name = "MainCamera"
	camera.position = _base_cam_pos
	camera.fov = 44.0
	camera.near = 0.1
	camera.far = 160.0
	camera.current = true
	add_child(camera)


func _build_all_showcase_stages() -> void:
	_stages_builder = YebisShowcaseStagesScript.new()
	var container := Node3D.new()
	container.name = "ShowcaseStagesRoot"
	add_child(container)
	_stages = _stages_builder.build_all_stages(container)


func _build_volumes_and_hud() -> void:
	var vol := YebisVolume3D.new()
	vol.name = "GlobalCinematicVolume"
	vol.is_global = true
	vol.priority = 0
	vol.profile = YebisProfile.create_preset_cinematic()
	add_child(vol)

	_hud_canvas = CanvasLayer.new()
	_hud_canvas.layer = 60
	add_child(_hud_canvas)

	var panel := PanelContainer.new()
	panel.position = Vector2(18, 16)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.10, 0.78)
	style.border_color = Color(0.28, 0.64, 0.95, 0.65)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", style)
	_hud_canvas.add_child(panel)

	hud_label = Label.new()
	hud_label.text = "PlayForge YEBIS Optical Lab [1-7 Stage | Space On/Off]"
	hud_label.add_theme_font_size_override("font_size", 15)
	hud_label.add_theme_color_override("font_color", Color(0.94, 0.97, 1.0))
	panel.add_child(hud_label)


func set_hud_visible(v: bool) -> void:
	if _hud_canvas != null:
		_hud_canvas.visible = v


func _activate_stage(stage_id: String) -> void:
	var chosen := stage_id if _stages.has(stage_id) else "01_cinematic"
	_active_stage_id = chosen
	for k in _stages.keys():
		(_stages[k]["root"] as Node3D).visible = (k == chosen)

	var st: Dictionary = _stages[chosen]
	reset_kinetic_pose()

	var cam_pos: Vector3 = st["cam_pos"]
	var cam_target: Vector3 = st["cam_target"]
	var fov: float = float(st["fov"])
	camera.position = cam_pos
	camera.fov = fov
	if camera.is_inside_tree():
		camera.look_at(cam_target, Vector3.UP)

	var sky: Sky = _stages_builder.make_hdri_sky(str(st["hdri"]), float(st["hdri_energy"]))
	world_env.environment.sky = sky
	world_env.environment.ambient_light_energy = float(st["ambient_energy"])


func apply_showcase_pair(case_id: String, yebis_on: bool) -> void:
	_manual_step = true
	_yebis_active = yebis_on
	_activate_stage(case_id)
	var method := RenderingServer.get_current_rendering_method()

	var p: YebisProfile
	if not yebis_on:
		p = YebisProfile.create_preset_vanilla()
		world_env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		hud_label.text = "%s [OFF · Vanilla] [%s] (1-7 / Space)" % [case_id, method]
	else:
		match case_id:
			"01_cinematic":
				p = YebisProfile.create_preset_cinematic()
				p.dof.focus_distance = 6.2
				p.dof.f_stop = 4.6
				p.dof.max_blur_radius = 6.5
				p.exposure.center_weight = 0.25
				p.exposure.exposure_compensation_ev = 1.15
				p.local_exposure.highlight_contrast = 0.72
				p.local_exposure.shadow_contrast = 0.78
				p.glare.threshold = 2.20
				p.glare.bloom_intensity = 0.28
				p.glare.anamorphic_intensity = 0.22
				p.glare.star_intensity = 0.20
				p.grading.contrast = 1.12
				p.grading.saturation = 1.16
				p.motion_lens.vignette_intensity = 0.16
				p.motion_lens.halation_intensity = 0.10
				world_env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			"02_glare":
				p = YebisProfile.create_preset_glare_showcase()
				p.exposure.exposure_compensation_ev = 0.90
				p.local_exposure.highlight_contrast = 0.68
				p.glare.threshold = 1.85
				p.glare.bloom_intensity = 0.36
				p.glare.anamorphic_intensity = 0.80
				p.glare.star_intensity = 0.72
				p.glare.star_length = 1.45
				p.glare.ghost_intensity = 0.32
				p.glare.halo_intensity = 0.15
				p.grading.contrast = 1.14
				p.grading.saturation = 1.15
				p.motion_lens.vignette_intensity = 0.18
				p.motion_lens.halation_intensity = 0.10
				world_env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			"03_bokeh":
				p = YebisProfile.create_preset_bokeh_showcase()
				p.dof.focus_distance = 4.20
				p.dof.focal_length_mm = 70.0
				p.dof.f_stop = 2.8
				p.dof.near_blur_scale = 0.14
				p.dof.far_blur_scale = 0.90
				p.dof.max_blur_radius = 26.0
				p.dof.bokeh_highlight_boost = 2.2
				p.glare.threshold = 2.40
				p.exposure.exposure_compensation_ev = 1.25
				p.grading.contrast = 1.12
				p.grading.saturation = 1.18
				p.motion_lens.vignette_intensity = 0.18
				world_env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			"04_motion":
				p = YebisProfile.create_preset_motion_showcase()
				p.motion_lens.shutter_angle = 240.0
				p.motion_lens.motion_blur_samples = 16
				p.motion_lens.max_velocity = 0.052
				p.motion_lens.velocity_scale = 1.05
				p.glare.threshold = 2.00
				p.glare.anamorphic_intensity = 0.48
				p.exposure.exposure_compensation_ev = 1.18
				p.grading.contrast = 1.14
				p.grading.saturation = 1.16
				p.motion_lens.vignette_intensity = 0.18
				world_env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			"05_grading":
				p = YebisProfile.create_preset_cinematic()
				p.dof.enabled = false
				p.glare.threshold = 3.20
				p.glare.bloom_intensity = 0.16
				p.glare.anamorphic_intensity = 0.0
				p.glare.star_intensity = 0.0
				p.motion_lens.halation_intensity = 0.08
				p.motion_lens.vignette_intensity = 0.16
				p.exposure.auto_exposure_enabled = true
				p.exposure.center_weight = 0.0
				p.exposure.exposure_compensation_ev = 0.72
				p.exposure.low_percentile = 0.15
				p.exposure.high_percentile = 0.90
				p.local_exposure.enabled = true
				p.local_exposure.detail_strength = 1.40
				p.local_exposure.highlight_contrast = 0.36
				p.local_exposure.shadow_contrast = 0.46
				p.grading.temperature_kelvin = 6200.0
				p.grading.contrast = 1.14
				p.grading.saturation = 1.20
				p.grading.split_shadow_color = Color(0.88, 0.96, 1.08)
				p.grading.split_highlight_color = Color(1.05, 0.99, 0.92)
				p.grading.split_strength = 0.22
				world_env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			"06_mobile":
				p = YebisProfile.create_preset_mobile_balanced()
				p.dof.focus_distance = 5.3
				p.dof.f_stop = 4.6
				p.dof.max_blur_radius = 6.5
				p.glare.threshold = 2.10
				p.glare.bloom_intensity = 0.26
				p.glare.anamorphic_intensity = 0.28
				p.exposure.exposure_compensation_ev = 1.08
				p.local_exposure.highlight_contrast = 0.72
				p.grading.contrast = 1.12
				p.grading.saturation = 1.16
				p.grading.split_strength = 0.16
				p.motion_lens.vignette_intensity = 0.18
				p.motion_lens.halation_intensity = 0.08
				p.motion_lens.motion_blur_enabled = false
				world_env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			"07_compat":
				p = YebisProfile.create_preset_cinematic()
				p.quality_tier = YebisProfile.QualityTier.COMPAT_LITE
				p.grading.temperature_kelvin = 6550.0
				p.grading.saturation = 1.24
				p.grading.contrast = 1.15
				p.grading.split_shadow_color = Color(0.88, 0.96, 1.10)
				p.grading.split_highlight_color = Color(1.05, 1.01, 0.97)
				p.grading.split_strength = 0.22
				p.motion_lens.radial_ca_intensity = 0.0024
				p.motion_lens.halation_intensity = 0.10
				p.motion_lens.vignette_intensity = 0.16
				p.motion_lens.film_grain_intensity = 0.010
				world_env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			_:
				p = YebisProfile.create_preset_cinematic()
		hud_label.text = "%s [ON · PlayForge YEBIS] [%s] (1-7 / Space)" % [case_id, method]

	yebis_effect.profile = p
	yebis_effect.notify_camera_cut()
	compat_overlay.profile = p
