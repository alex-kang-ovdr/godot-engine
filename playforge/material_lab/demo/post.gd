extends CanvasLayer

## PlayForge YEBIS compatibility pass. The HUD renders after this layer.
var effect := ShaderMaterial.new()


func _ready() -> void:
	layer = -1
	var screen := ColorRect.new()
	screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	effect.shader = preload("res://shaders/yebis_compat_post.gdshader")
	effect.set_shader_parameter("grading_enabled", 0.0)
	effect.set_shader_parameter("film_grain_intensity", 0.0)
	effect.set_shader_parameter("vignette_intensity", .18)
	effect.set_shader_parameter("halation_intensity", .42)
	screen.material = effect
	add_child(screen)
	visible = false


func set_mode(mode: int) -> void:
	visible = mode > 0
	effect.set_shader_parameter("split_ratio", .5 if mode == 1 else 0.0)
