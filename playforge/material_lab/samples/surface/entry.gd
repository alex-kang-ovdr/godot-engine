extends RefCounted

const SHADERS := {
	"CharacterDeRezShader": preload("res://samples/surface/01_derez.gdshader"),
	"M_MED_Glass_Master": preload("res://samples/surface/02_glass.gdshader"),
	"Common_Mouth_Eyes_Legacy": preload("res://samples/surface/03_eyes.gdshader"),
	"M_Mannequin_Diffraction": preload("res://samples/surface/04_diffraction.gdshader"),
	"M_Chracter_Mud_Decal": preload("res://samples/surface/05_mud.gdshader"),
	"ReactivityExample_System": preload("res://samples/surface/06_reactive.gdshader"),
	"Enemy_Elemental_Modifiers": preload("res://samples/surface/07_elemental.gdshader"),
	"PhysicalRimlight_Rig": preload("res://samples/surface/08_rimlight.gdshader"),
	"MF_ClearCoat_TechArt": preload("res://samples/surface/09_clearcoat.gdshader"),
	"MF_Gem_TechArt": preload("res://samples/surface/10_gem.gdshader"),
	"MF_VertexColorFaces_Flipbook": preload("res://samples/surface/11_flipbook.gdshader"),
	"MF_S22ChromeCharacters": preload("res://samples/surface/12_chrome.gdshader"),
	"MF_HitGlow_Fringe": preload("res://samples/surface/13_hitglow.gdshader"),
	"MF_SquashStretch_WPO": preload("res://samples/surface/14_squash.gdshader"),
	"Superlevel_Galaxy": preload("res://samples/surface/15_galaxy.gdshader"),
	"SuperPrisma_AnodizedRainbow": preload("res://samples/surface/16_prisma.gdshader"),
	"Superlevel_DigitalCamo": preload("res://samples/surface/17_digital_camo.gdshader"),
}

const SHAPES := {
	"CharacterDeRezShader": "body", "M_MED_Glass_Master": "sphere",
	"Common_Mouth_Eyes_Legacy": "eyes", "M_Mannequin_Diffraction": "body",
	"M_Chracter_Mud_Decal": "body", "ReactivityExample_System": "body",
	"Enemy_Elemental_Modifiers": "body", "PhysicalRimlight_Rig": "sphere",
	"MF_ClearCoat_TechArt": "box", "MF_Gem_TechArt": "torus",
	"MF_VertexColorFaces_Flipbook": "cloth", "MF_S22ChromeCharacters": "sphere",
	"MF_HitGlow_Fringe": "body", "MF_SquashStretch_WPO": "body",
	"Superlevel_Galaxy": "body", "SuperPrisma_AnodizedRainbow": "torus",
	"Superlevel_DigitalCamo": "cloth",
}

static func create(id: String) -> ShaderMaterial:
	if not SHADERS.has(id):
		return null
	var material := ShaderMaterial.new()
	material.shader = SHADERS[id]
	material.set_shader_parameter("phase", 0.0)
	return material

static func shape(id: String) -> String:
	return SHAPES.get(id, "sphere")
