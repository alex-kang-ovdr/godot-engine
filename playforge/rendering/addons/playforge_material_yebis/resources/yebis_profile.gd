@tool
class_name YebisProfile
extends Resource

## Master YEBIS optical post-processing profile supporting 3-Tier Desktop / Mobile / GLES3 auto-scaling.

enum QualityTier {
	AUTO = 0,
	DESKTOP_ULTRA = 1,
	DESKTOP_HIGH = 2,
	MOBILE_BALANCED = 3,
	COMPAT_LITE = 4,
}

enum TonemapMode {
	ENGINE_PASSTHROUGH = 0,
	AGX = 1,
	ACES_1_3 = 2,
	ACES_2_0 = 3,
	YEBIS_FILMIC = 4,
}

@export var enabled: bool = true
@export var quality_tier: QualityTier = QualityTier.AUTO
@export var tonemap_mode: TonemapMode = TonemapMode.ACES_2_0
@export var preserve_alpha: bool = false
@export var inject_native_lut_to_environment: bool = false
@export_range(0.0, 1.0, 0.01) var split_compare_ratio: float = 0.0

@export var glare: YebisGlareSettings = YebisGlareSettings.new()
@export var dof: YebisDofSettings = YebisDofSettings.new()
@export var exposure: YebisExposureSettings = YebisExposureSettings.new()
@export var local_exposure: YebisLocalExposureSettings = YebisLocalExposureSettings.new()
@export var grading: YebisGradingSettings = YebisGradingSettings.new()
@export var motion_lens: YebisMotionLensSettings = YebisMotionLensSettings.new()


func ensure_subresources() -> void:
	if glare == null:
		glare = YebisGlareSettings.new()
	if dof == null:
		dof = YebisDofSettings.new()
	if exposure == null:
		exposure = YebisExposureSettings.new()
	if local_exposure == null:
		local_exposure = YebisLocalExposureSettings.new()
	if grading == null:
		grading = YebisGradingSettings.new()
	if motion_lens == null:
		motion_lens = YebisMotionLensSettings.new()


func resolve_tier(rendering_method: String) -> int:
	if quality_tier != QualityTier.AUTO:
		return quality_tier
	match rendering_method:
		"mobile":
			return QualityTier.MOBILE_BALANCED
		"gl_compatibility", "gl_compatibility_angle":
			return QualityTier.COMPAT_LITE
		_:
			return QualityTier.DESKTOP_HIGH


func clone_profile() -> YebisProfile:
	ensure_subresources()
	var copy := YebisProfile.new()
	copy.enabled = enabled
	copy.quality_tier = quality_tier
	copy.tonemap_mode = tonemap_mode
	copy.preserve_alpha = preserve_alpha
	copy.inject_native_lut_to_environment = inject_native_lut_to_environment
	copy.split_compare_ratio = split_compare_ratio
	copy.glare = glare.duplicate(true)
	copy.dof = dof.duplicate(true)
	copy.exposure = exposure.duplicate(true)
	copy.local_exposure = local_exposure.duplicate(true)
	copy.grading = grading.duplicate(true)
	copy.motion_lens = motion_lens.duplicate(true)
	return copy


static func _lerp_object_props(target: Object, from_obj: Object, to_obj: Object, weight: float, props: Array[String]) -> void:
	for p in props:
		var a = from_obj.get(p)
		var b = to_obj.get(p)
		if a is float and b is float:
			target.set(p, lerpf(a, b, weight))
		elif a is Color and b is Color:
			target.set(p, a.lerp(b, weight))
		elif a is bool and b is bool:
			target.set(p, b if weight >= 0.5 else a)
		elif a is int and b is int:
			target.set(p, int(round(lerpf(float(a), float(b), weight))))


static func lerp_profile(from_p: YebisProfile, to_p: YebisProfile, weight: float) -> YebisProfile:
	var w := clampf(weight, 0.0, 1.0)
	if w <= 0.001:
		return from_p.clone_profile()
	if w >= 0.999:
		return to_p.clone_profile()

	from_p.ensure_subresources()
	to_p.ensure_subresources()
	var out := from_p.clone_profile()
	out.enabled = to_p.enabled if w >= 0.5 else from_p.enabled
	out.tonemap_mode = to_p.tonemap_mode if w >= 0.5 else from_p.tonemap_mode
	out.preserve_alpha = to_p.preserve_alpha if w >= 0.5 else from_p.preserve_alpha
	out.split_compare_ratio = lerpf(from_p.split_compare_ratio, to_p.split_compare_ratio, w)

	_lerp_object_props(out.glare, from_p.glare, to_p.glare, w, [
		"enabled", "threshold", "soft_knee", "bloom_intensity", "bloom_radius", "bloom_tint",
		"anamorphic_intensity", "anamorphic_stretch", "anamorphic_tint",
		"star_intensity", "star_rays", "star_angle_deg", "star_length",
		"ghost_intensity", "ghost_count", "ghost_dispersal", "halo_intensity", "halo_radius",
		"ghost_chromatic_shift", "lens_dirt_intensity"
	])
	_lerp_object_props(out.dof, from_p.dof, to_p.dof, w, [
		"enabled", "focus_distance", "focal_length_mm", "f_stop", "sensor_width_mm",
		"max_blur_radius", "near_blur_scale", "far_blur_scale",
		"blade_count", "blade_curvature", "blade_rotation_deg", "anamorphic_squeeze",
		"cats_eye_strength", "onion_ring_strength", "longitudinal_ca", "bokeh_highlight_boost"
	])
	_lerp_object_props(out.exposure, from_p.exposure, to_p.exposure, w, [
		"auto_exposure_enabled", "min_ev", "max_ev", "low_percentile", "high_percentile",
		"exposure_compensation_ev", "speed_up", "speed_down", "center_weight", "key_value"
	])
	_lerp_object_props(out.local_exposure, from_p.local_exposure, to_p.local_exposure, w, [
		"enabled", "highlight_contrast", "shadow_contrast", "detail_strength", "middle_grey_bias"
	])
	_lerp_object_props(out.grading, from_p.grading, to_p.grading, w, [
		"enabled", "temperature_kelvin", "tint", "saturation", "contrast",
		"lift", "gamma", "gain", "split_shadow_color", "split_highlight_color",
		"split_balance", "split_strength", "lut_strength"
	])
	_lerp_object_props(out.motion_lens, from_p.motion_lens, to_p.motion_lens, w, [
		"motion_blur_enabled", "shutter_angle", "motion_blur_samples", "max_velocity", "velocity_scale",
		"radial_ca_intensity", "lens_distortion", "vignette_intensity", "vignette_roundness",
		"halation_intensity", "halation_threshold", "film_grain_intensity", "film_grain_size"
	])
	return out


static func create_preset_vanilla() -> YebisProfile:
	var p := YebisProfile.new()
	p.enabled = false
	p.tonemap_mode = TonemapMode.ENGINE_PASSTHROUGH
	p.glare.enabled = false
	p.dof.enabled = false
	p.exposure.auto_exposure_enabled = false
	p.local_exposure.enabled = false
	p.grading.enabled = false
	p.motion_lens.motion_blur_enabled = false
	p.motion_lens.radial_ca_intensity = 0.0
	p.motion_lens.lens_distortion = 0.0
	p.motion_lens.vignette_intensity = 0.0
	p.motion_lens.halation_intensity = 0.0
	p.motion_lens.film_grain_intensity = 0.0
	return p


static func create_preset_cinematic() -> YebisProfile:
	var p := YebisProfile.new()
	p.enabled = true
	p.tonemap_mode = TonemapMode.ACES_2_0
	p.glare.enabled = true
	p.glare.threshold = 2.10
	p.glare.bloom_intensity = 0.28
	p.glare.anamorphic_intensity = 0.22
	p.glare.star_intensity = 0.20
	p.glare.ghost_intensity = 0.12
	p.glare.halo_intensity = 0.08
	p.glare.ghost_chromatic_shift = 0.012
	p.glare.lens_dirt_intensity = 0.22
	p.dof.enabled = true
	p.dof.focus_distance = 5.0
	p.dof.f_stop = 3.2
	p.dof.max_blur_radius = 10.0
	p.dof.blade_count = 6
	p.dof.cats_eye_strength = 0.45
	p.dof.onion_ring_strength = 0.28
	p.exposure.auto_exposure_enabled = true
	p.exposure.exposure_compensation_ev = 1.05
	p.local_exposure.enabled = true
	p.local_exposure.detail_strength = 1.12
	p.grading.enabled = true
	p.grading.temperature_kelvin = 6350.0
	p.grading.contrast = 1.12
	p.grading.saturation = 1.15
	p.grading.split_strength = 0.20
	p.motion_lens.motion_blur_enabled = false
	p.motion_lens.radial_ca_intensity = 0.0018
	p.motion_lens.vignette_intensity = 0.24
	p.motion_lens.halation_intensity = 0.10
	p.motion_lens.film_grain_intensity = 0.009
	return p


static func create_preset_glare_showcase() -> YebisProfile:
	var p := create_preset_cinematic()
	p.dof.enabled = false
	p.glare.threshold = 1.65
	p.glare.bloom_intensity = 0.38
	p.glare.anamorphic_intensity = 0.85
	p.glare.anamorphic_stretch = 5.8
	p.glare.star_intensity = 0.78
	p.glare.star_rays = 6
	p.glare.star_length = 1.85
	p.glare.ghost_intensity = 0.34
	p.glare.ghost_count = 6
	p.glare.halo_intensity = 0.18
	p.glare.ghost_chromatic_shift = 0.014
	p.glare.lens_dirt_intensity = 0.35
	p.motion_lens.halation_intensity = 0.12
	return p


static func create_preset_bokeh_showcase() -> YebisProfile:
	var p := create_preset_cinematic()
	p.glare.bloom_intensity = 0.26
	p.glare.anamorphic_intensity = 0.16
	p.glare.star_intensity = 0.14
	p.glare.ghost_intensity = 0.08
	p.glare.halo_intensity = 0.05
	p.dof.enabled = true
	p.dof.focus_distance = 5.0
	p.dof.focal_length_mm = 70.0
	p.dof.f_stop = 1.4
	p.dof.max_blur_radius = 26.0
	p.dof.blade_count = 6
	p.dof.blade_curvature = 0.10
	p.dof.anamorphic_squeeze = 1.35
	p.dof.cats_eye_strength = 0.72
	p.dof.onion_ring_strength = 0.55
	p.dof.longitudinal_ca = 0.42
	p.dof.bokeh_highlight_boost = 2.0
	return p


static func create_preset_motion_showcase() -> YebisProfile:
	var p := create_preset_cinematic()
	p.dof.enabled = false
	p.motion_lens.motion_blur_enabled = true
	p.motion_lens.shutter_angle = 180.0
	p.motion_lens.motion_blur_samples = 16
	p.motion_lens.max_velocity = 0.040
	p.motion_lens.velocity_scale = 0.85
	p.motion_lens.radial_ca_intensity = 0.0042
	p.motion_lens.lens_distortion = -0.03
	return p


static func create_preset_mobile_balanced() -> YebisProfile:
	var p := create_preset_cinematic()
	p.quality_tier = QualityTier.MOBILE_BALANCED
	p.glare.bloom_intensity = 0.45
	p.glare.anamorphic_intensity = 0.40
	p.glare.star_intensity = 0.0
	p.glare.ghost_intensity = 0.25
	p.glare.ghost_count = 3
	p.glare.lens_dirt_intensity = 0.35
	p.dof.enabled = true
	p.dof.max_blur_radius = 12.0
	p.dof.onion_ring_strength = 0.0
	p.motion_lens.motion_blur_enabled = true
	p.motion_lens.motion_blur_samples = 6
	p.motion_lens.max_velocity = 0.025
	p.motion_lens.velocity_scale = 0.55
	p.motion_lens.film_grain_intensity = 0.012
	return p


static func create_isolated_profile(feature_key: String, is_mobile: bool = false) -> YebisProfile:
	var p := create_preset_vanilla()
	p.quality_tier = QualityTier.MOBILE_BALANCED if is_mobile else QualityTier.DESKTOP_HIGH
	if feature_key == "00_baseline_off":
		return p

	p.enabled = true
	p.tonemap_mode = TonemapMode.ACES_2_0
	p.glare.enabled = false
	p.dof.enabled = false
	p.exposure.auto_exposure_enabled = false
	p.local_exposure.enabled = false
	p.grading.enabled = false
	p.motion_lens.motion_blur_enabled = false
	p.motion_lens.radial_ca_intensity = 0.0
	p.motion_lens.lens_distortion = 0.0
	p.motion_lens.vignette_intensity = 0.0
	p.motion_lens.halation_intensity = 0.0
	p.motion_lens.film_grain_intensity = 0.0

	match feature_key:
		"01_composite_lut_lens":
			p.grading.enabled = true
			p.motion_lens.radial_ca_intensity = 0.0030
			p.motion_lens.vignette_intensity = 0.32
			p.motion_lens.film_grain_intensity = 0.014
		"02_glare_flare":
			p.glare.enabled = true
			p.glare.bloom_intensity = 0.45
			p.glare.anamorphic_intensity = 0.45
			p.glare.star_intensity = 0.0 if is_mobile else 0.42
			p.glare.ghost_intensity = 0.25 if is_mobile else 0.32
			p.glare.ghost_count = 3 if is_mobile else 6
			p.glare.halo_intensity = 0.16
		"03_bokeh_dof":
			p.dof.enabled = true
			p.dof.f_stop = 1.8
			p.dof.max_blur_radius = 12.0 if is_mobile else 22.0
			p.dof.onion_ring_strength = 0.0 if is_mobile else 0.45
		"04_exposure_local":
			p.exposure.auto_exposure_enabled = true
			p.local_exposure.enabled = true
		"05_motion_blur":
			p.motion_lens.motion_blur_enabled = true
			p.motion_lens.motion_blur_samples = 6 if is_mobile else 16
		"06_cinematic_stack":
			var cin := create_preset_mobile_balanced() if is_mobile else create_preset_cinematic()
			cin.motion_lens.motion_blur_enabled = false
			return cin
		"07_full_all_on":
			var full := create_preset_mobile_balanced() if is_mobile else create_preset_cinematic()
			full.motion_lens.motion_blur_enabled = true
			full.motion_lens.motion_blur_samples = 6 if is_mobile else 16
			return full

	return p
