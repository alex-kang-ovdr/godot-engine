extends SceneTree

const ParagonLib = preload("res://addons/paragon_materials/runtime/paragon_material_library.gd")
const ParagonStudioEnv = preload("res://addons/paragon_materials/runtime/paragon_studio_env.gd")

const EXPECTED_SECTIONS := [
	"M00_Head",
	"M01_ChestAndPack",
	"M02_TorsoArms",
	"M03_LegsandHands",
	"M04_TeethAndTongue",
	"M05_EyeLash",
	"M06_InnerEye",
	"M08_Cloak",
	"M09_Hairsheets",
	"M14_CloakHood",
	"M16_CloakStraps",
]

const ALL_MANIFESTS := [
	"res://local/paragon_textures/sparrow_rogue/materials.json",
	"res://local/paragon_textures/countess_shogun/materials.json",
	"res://local/paragon_textures/countess_default/materials.json",
	"res://local/paragon_textures/sparrow_default/materials.json",
	"res://local/paragon_textures/gideon_default/materials.json",
]

func _init() -> void:
	var lib := ParagonLib.new()
	var total_mats := 0
	var sparrow_tex := 0
	var shared_tex := 0
	for mpath in ALL_MANIFESTS:
		if not lib.load_from_manifest(mpath):
			push_error("ParagonMaterialLibrary load failed (%s): %s" % [mpath, lib.last_error])
			quit(1)
			return
		if mpath.contains("sparrow_rogue"):
			sparrow_tex = lib.get_loaded_texture_count()
			for sec in EXPECTED_SECTIONS:
				var mat := lib.get_material(sec)
				if mat == null or mat.shader == null:
					push_error("Missing ShaderMaterial for section: " + sec)
					quit(1)
					return
		total_mats += lib.get_section_names().size()
		shared_tex = maxi(shared_tex, lib.get_shared_texture_count())

	var sh_count := lib.get_shader_count()
	if sh_count != 5:
		push_error("Expected 5 Paragon shaders, got %d" % sh_count)
		quit(1)
		return
	if sparrow_tex < 25:
		push_error("Expected >= 25 loaded Sparrow textures, got %d" % sparrow_tex)
		quit(1)
		return
	if shared_tex < 6:
		push_error("Expected >= 6 shared UE4 detail textures, got %d" % shared_tex)
		quit(1)
		return

	var host := Node3D.new()
	var cam := Camera3D.new()
	var rig := ParagonStudioEnv.setup(host, cam, ParagonStudioEnv.PRESET_UE4_STUDIO)
	var floor_mi := ParagonStudioEnv.create_studio_floor(3.4)
	host.add_child(floor_mi)
	if not rig.has("env") or (rig.env as Environment).tonemap_mode != Environment.TONE_MAPPER_ACES:
		push_error("ParagonStudioEnv did not configure ACES tonemapping")
		host.free()
		quit(1)
		return
	ParagonStudioEnv.apply_preset(rig, ParagonStudioEnv.PRESET_DRAMATIC_RIM)
	ParagonStudioEnv.apply_preset(rig, ParagonStudioEnv.PRESET_NEUTRAL_LAB)
	ParagonStudioEnv.apply_preset(rig, ParagonStudioEnv.PRESET_UE_HERO_SELECT)
	ParagonStudioEnv.clear_cache()
	host.free()

	print("PASS PARAGON_MATERIALS shaders=%d manifests=%d materials=%d sparrow_tex=%d shared_tex=%d studio_env=OK" % [sh_count, ALL_MANIFESTS.size(), total_mats, sparrow_tex, shared_tex])
	quit(0)
