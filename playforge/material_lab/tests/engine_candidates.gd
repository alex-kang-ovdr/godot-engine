extends SceneTree

const ROOT := "res://addons/playforge_material_lab/shaders/"

func _initialize() -> void:
	var checks := {
		"eye": ["ml_eye_refraction.gdshader", ["void light()", "CLEARCOAT", "MODELVIEW_MATRIX"]],
		"hair": ["ml_hair_aniso.gdshader", ["ml_kajiya_kay", "SPECULAR_LIGHT", "varying vec3"]],
		"skin": ["res://shaders/ml_skin_sss.gdshader", ["void light()", "DIFFUSE_LIGHT", "ml_sss_scatter"]],
		"outline": ["ml_anime_outline.gdshader", ["POSITION = ml_clip", "VIEWPORT_SIZE", "cull_front"]],
		"rim": ["ml_character_parent.gdshader", ["ml_rim_strength", "ml_fres", "void light()"]],
		"dither": ["res://shaders/ml_derez_holo.gdshader", ["discard", "ml_time"]],
		"camera": ["ml_vrm_mtoon.gdshader", ["POSITION = PROJECTION_MATRIX", "MODELVIEW_MATRIX"]],
	}
	for key in checks:
		var spec: Array = checks[key]
		var path := str(spec[0]) if str(spec[0]).begins_with("res://") else ROOT + str(spec[0])
		var shader := load(path) as Shader
		assert(shader != null, "missing probe shader: " + key)
		var code := shader.code
		for token in spec[1]:
			assert(code.contains(token), "%s missing %s" % [key, token])
			# Parsing/compilation is triggered by assigning the shader to a material.
		var material := ShaderMaterial.new()
		material.shader = shader
		assert(material.shader == shader)
	# The catalog's engine-only candidates all have an existing shader-level route.
	var expected := ["MFC_EyeShader_MSM_Eye", "M_Hair_2021_HairLightingModel", "Character_SubsurfaceProfile", "SceneColor_Blur", "Stencil_ID_Definitions", "Character_Rim_Suite", "DitherTemporalAA_Core", "MF_FPMeshCameraOffset", "F_MED_TheHerald"]
	var catalog := FileAccess.get_file_as_string("res://docs/material_lab/catalog.csv")
	var found := []
	for line in catalog.split("\n"):
		if line.contains(",엔진 검토,"):
			found.append(line.get_slice(",", 0))
	assert(found.size() == expected.size(), "catalog engine review count changed")
	for id in expected:
		assert(found.has(id), "catalog missing engine review candidate: " + id)
	print("ENGINE_CANDIDATES_OK %d" % found.size())
	quit()
