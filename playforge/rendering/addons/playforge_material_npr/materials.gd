class_name PlayForgeMaterialNpr
extends RefCounted

const Lit = preload("shaders/npr.gdshader")
const Manual = preload("shaders/unlit.gdshader")
const Outline = preload("shaders/outline.gdshader")
var palette := preload("palette.gd").new()
var active: Array[ShaderMaterial] = []
var quality := 1
var compensation := true
var use_ibl := true
var thickness := 0.65
var width := 2.0
var line := ShaderMaterial.new()

func _init() -> void:
	line.shader = Outline
	line.set_shader_parameter("ink_color",Color("19162e"))

func make(mode: int, tint: Color, rough: float, metal: float, manual := false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = Manual if manual else Lit
	var params := {
		"tint": tint, "mode": mode, "roughness_value": rough, "metallic_value": metal,
		"rim_strength": 0.0 if mode in [0,2,3,4] else 0.075 * quality,
		"matcap_strength": 0.09 * quality if mode in [5,6,7] else 0.0,
		"steps": 2 if quality == 0 else 3, "thickness": thickness,
		"skin_strength": [0.0,0.75,1.0][quality],
		"energy_compensation": float(compensation)
	}
	params.merge(palette.maps)
	if manual:
		params["environment_map"] = palette.sky
		params["ibl_strength"] = 0.38 if use_ibl else 0.0
	for key in params:
		mat.set_shader_parameter(key,params[key])
	active.append(mat)
	return mat

func set_sun(direction: Vector3) -> void:
	for mat in active:
		mat.set_shader_parameter("sun_direction",direction)

func set_width(pixels: float) -> void:
	width = pixels
	line.set_shader_parameter("width_px",pixels)

