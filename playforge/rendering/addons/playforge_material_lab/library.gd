class_name PlayForgeMaterialLab
extends RefCounted

const IDS := preload("ids.gd").IDS
const Layers := preload("layers/entry.gd")
const Textures := preload("textures.gd")
const Bus := preload("bus.gd")
const Mannequin := preload("mannequin.gd")
const Parent := preload("shaders/ml_character_parent.gdshader")
const Anime := preload("shaders/ml_anime_shading.gdshader")
const Outline := preload("shaders/ml_anime_outline.gdshader")
const Resources := preload("shaders/resources.gdshader")
const EXTRA_SHADERS := {
	"skin_sss": preload("shaders/ml_skin_sss.gdshader"),
	"derez_holo": preload("shaders/ml_derez_holo.gdshader"),
	"superlevel_fx": preload("shaders/ml_superlevel_fx.gdshader"),
}
const PRESETS := {
	"M_CharacterParent_2023": [Parent, "body", "ml_rim_strength", 0.0, 2.5],
	"M_Character_Legacy_MASTER": [Parent, "body", "ml_role", 0, 2],
	"M_MASTER_AnimeShading": [Anime, "body", "ml_tones", 2, 4],
	"M_AnimeOutline": [Anime, "sphere", "ml_width_px", 0.5, 10.0],
	"VRM4U_MToon": [preload("shaders/ml_vrm_mtoon.gdshader"), "body", "ml_toony", 0.0, 1.0],
	"Eye_System": [preload("shaders/ml_eye_refraction.gdshader"), "eyes", "ml_pupil_radius", 0.04, 0.22],
	"M_Character_Hair_MASTER": [preload("shaders/ml_hair_aniso.gdshader"), "sphere", "ml_shift_1", -0.55, 0.55],
	"MF_ClothSimWPO_v2": [preload("shaders/ml_cloth_wpo.gdshader"), "cloth", "ml_wind_amp", 0.0, 0.48],
	"F_MED_Lexa": [Anime, "body", "ml_rim_strength", 0.0, 2.0],
	"Player_Base_Female_Male": [Parent, "pair", "ml_rim_strength", 0.0, 2.0],
}
const UTILITIES := {
	"GlobalMaterialParameters_Bus": 0, "Anime_CurveAtlas_TOD": 1,
	"CharacterColorSwatches_System": 2, "Global_Default_Textures_Noise": 3,
}


static func shape(id: String) -> String:
	if PRESETS.has(id):
		return PRESETS[id][1]
	if UTILITIES.has(id):
		return "sphere" if UTILITIES[id] == 1 else "cloth"
	return Layers.shape(id)


static func create(id: String, amount := 0.45) -> ShaderMaterial:
	if not IDS.has(id):
		push_error("Unknown MaterialLab preset: " + id)
		return null
	var mat := ShaderMaterial.new()
	if PRESETS.has(id):
		mat.shader = PRESETS[id][0]
		if id in ["M_AnimeOutline", "F_MED_Lexa"]:
			var ink := ShaderMaterial.new()
			ink.shader = Outline
			mat.next_pass = ink
		if id == "F_MED_Lexa":
			mat.set_shader_parameter("ml_base_color", Color("68ddca"))
			mat.set_shader_parameter("ml_tones", 2)
		if id == "Player_Base_Female_Male":
			mat.set_shader_parameter("ml_role", 2)
	elif UTILITIES.has(id):
		mat.shader = Resources
		mat.set_shader_parameter("mode", UTILITIES[id])
		match UTILITIES[id]:
			1: mat.set_shader_parameter("atlas", Textures.make("atlas"))
			2: mat.set_shader_parameter("atlas", Textures.make("palette"))
			3:
				mat.set_shader_parameter("speckle", Textures.make("noise"))
				mat.set_shader_parameter("rainbow", Textures.make("rainbow"))
	else:
		mat = Layers.create(id)
	adjust(mat, id, amount)
	return mat


static func create_extra(key: String) -> ShaderMaterial:
	if not EXTRA_SHADERS.has(key):
		push_error("Unknown MaterialLab extra shader: " + key)
		return null
	var mat := ShaderMaterial.new()
	mat.shader = EXTRA_SHADERS[key]
	return mat


static func adjust(mat: ShaderMaterial, id: String, amount: float) -> void:
	var t := clampf(amount, 0.0, 1.0)
	if PRESETS.has(id):
		var spec: Array = PRESETS[id]
		var value := lerpf(spec[3], spec[4], t)
		var target := mat.next_pass as ShaderMaterial if id == "M_AnimeOutline" else mat
		if id == "M_MASTER_AnimeShading":
			target.set_shader_parameter("ml_tones", 2 if t < .5 else 4)
		elif typeof(spec[3]) == TYPE_INT:
			target.set_shader_parameter(spec[2], roundi(value))
		else:
			target.set_shader_parameter(spec[2], value)
	else:
		mat.set_shader_parameter("phase", t)
		match id:
			"MF_Core_QualitySwitch":
				mat.set_shader_parameter("quality_tier", mini(2,int(t * 3)))
			"Core_HideElementsWithVertexColor":
				var channels := Vector4.ZERO
				channels[mini(3,int(t * 4))] = 1.0
				mat.set_shader_parameter("hide_channels",channels)
			"Base_CharacterGMapColor":
				for i in 4:
					var key: String = ["gmap_red","gmap_green","gmap_blue","gmap_alpha"][i]
					mat.set_shader_parameter(key,Textures.swatch("team",roundi(t*54.0)+i))
