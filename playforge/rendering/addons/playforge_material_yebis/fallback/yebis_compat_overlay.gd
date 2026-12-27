@tool
class_name YebisCompatOverlay
extends CanvasLayer

## Compatibility (GLES3) Tier 3 fallback overlay supporting 2D Strip LUT, Halation, Radial CA, Distortion, Vignette, and Grain.

@export var profile: YebisProfile
@export var auto_activate_on_gles3_only: bool = true

var _rect: ColorRect
var _mat: ShaderMaterial
var _baker: YebisColorLutBaker = YebisColorLutBaker.new()
var _time_acc: float = 0.0


func _ready() -> void:
	layer = 50
	_rect = ColorRect.new()
	_rect.name = "YebisCompatRect"
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var sh := load("res://addons/playforge_material_yebis/fallback/yebis_compat_post.gdshader") as Shader
	_mat = ShaderMaterial.new()
	_mat.shader = sh
	_rect.material = _mat
	add_child(_rect)
	_sync_visibility_and_params(0.0)


func _process(delta: float) -> void:
	_sync_visibility_and_params(delta)


func _sync_visibility_and_params(delta: float) -> void:
	if _rect == null or _mat == null:
		return
	var method := RenderingServer.get_current_rendering_method()
	var is_gles3 := method.begins_with("gl_compatibility")
	var should_show := (profile != null and profile.enabled) and (not auto_activate_on_gles3_only or is_gles3)
	_rect.visible = should_show
	if not should_show:
		return

	_time_acc += delta
	profile.ensure_subresources()
	_baker.ensure_baked(profile.grading, false)
	_mat.set_shader_parameter("lut_strip", _baker.get_strip_texture())
	_mat.set_shader_parameter("grading_enabled", 1.0 if profile.grading.enabled else 0.0)
	_mat.set_shader_parameter("radial_ca", profile.motion_lens.radial_ca_intensity)
	_mat.set_shader_parameter("lens_distortion", profile.motion_lens.lens_distortion)
	_mat.set_shader_parameter("vignette_intensity", profile.motion_lens.vignette_intensity)
	_mat.set_shader_parameter("vignette_roundness", profile.motion_lens.vignette_roundness)
	_mat.set_shader_parameter("halation_intensity", profile.motion_lens.halation_intensity)
	_mat.set_shader_parameter("film_grain_intensity", profile.motion_lens.film_grain_intensity)
	_mat.set_shader_parameter("split_ratio", profile.split_compare_ratio)
	_mat.set_shader_parameter("time_sec", _time_acc)
