extends RefCounted

const IDS := preload("ids.gd").IDS
const Materials := preload("res://addons/playforge_material_lab/library.gd")
const Surface := preload("surface/entry.gd")
const Styles := preload("styles/entry.gd")
const STUDIES := {
	"Characters_Mannequins_UE5": [0, "pair"],
	"Accessories_Capes": [1, "cloth"],
	"Enemies_Husk_Family": [2, "body"],
	"Enemies_MistMonsters": [3, "sphere"],
	"Pets_Stylized_Companions": [4, "pet"],
	"ArtTools_LUT_DirectFX": [5, "cloth"],
}


static func shape(id: String) -> String:
	if STUDIES.has(id):
		return STUDIES[id][1]
	return Styles.shape(id) if Styles.STYLE_DATA.has(id) else Surface.shape(id)


static func create(id: String, amount := 0.45) -> ShaderMaterial:
	if not IDS.has(id):
		push_error("Unknown sample: " + id)
		return null
	var mat: ShaderMaterial
	if id == "Accessories_Capes":
		mat = Materials.create("MF_ClothSimWPO_v2", amount)
		mat.set_shader_parameter("ml_cloth_color", Color("22336c"))
		mat.set_shader_parameter("ml_trim_color", Color("81efde"))
	elif STUDIES.has(id):
		mat = ShaderMaterial.new()
		mat.shader = preload("studies.gdshader")
		mat.set_shader_parameter("study", STUDIES[id][0])
		if id == "ArtTools_LUT_DirectFX":
			mat.set_shader_parameter("inverse_curve", Materials.Textures.make("atlas"))
	elif Styles.STYLE_DATA.has(id):
		mat = Styles.create(id)
	else:
		mat = Surface.create(id)
	adjust(mat, id, amount)
	return mat


static func adjust(mat: ShaderMaterial, id: String, amount: float) -> void:
	if id == "Accessories_Capes":
		Materials.adjust(mat, "MF_ClothSimWPO_v2", amount)
	else:
		mat.set_shader_parameter("phase", clampf(amount,0.0,1.0))

		match id:
			"Common_Mouth_Eyes_Legacy":
				mat.set_shader_parameter("mode", int(amount > .65))
			"Enemy_Elemental_Modifiers":
				mat.set_shader_parameter("element_mode", mini(3, int(amount * 4)))
				mat.set_shader_parameter("phase", clampf((amount-.75)*4.0,0.0,1.0))
			"MF_VertexColorFaces_Flipbook":
				mat.set_shader_parameter("frame_set",mini(2,int(amount*3)))
