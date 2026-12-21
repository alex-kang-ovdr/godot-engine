extends SceneTree

const Materials := preload("res://addons/playforge_material_fortlab/library.gd")


func _initialize() -> void:
	assert(Materials.IDS.size() == 27)
	for id in Materials.IDS:
		var mat := Materials.create(id)
		assert(mat != null and mat.shader != null and not mat.shader.code.is_empty())
		assert(Materials.create(id) != mat)

	for key in ["skin_sss", "derez_holo", "superlevel_fx"]:
		var extra := Materials.create_extra(key)
		assert(extra != null and extra.shader != null and not extra.shader.code.is_empty())

	var bus := Materials.Bus.new()
	var cloth := Materials.create("MF_ClothSimWPO_v2")
	var sky := Materials.create("GlobalMaterialParameters_Bus")
	bus.bind(cloth)
	bus.bind(sky)
	bus.update(2.5, Vector3.RIGHT, 0.6, 0.7)
	assert(is_equal_approx(cloth.get_shader_parameter("ml_wind_amp"), 0.168))
	assert(is_equal_approx(sky.get_shader_parameter("ml_time"), 2.5))
	assert(sky.get_shader_parameter("sun") == Vector3.RIGHT)
	var noise := Materials.Textures.make("noise", 6).get_image().get_data()
	assert(noise == Materials.Textures.make("noise", 6).get_image().get_data())
	assert(noise != Materials.Textures.make("noise", 7).get_image().get_data())
	for group in Materials.Textures.COUNTS:
		var count: int = Materials.Textures.COUNTS[group]
		var palette := {}
		for i in count:
			palette[Materials.Textures.swatch(group, i).to_html()] = true
		assert(palette.size() == count)
	var quality := Materials.create("MF_Core_QualitySwitch")
	for i in 3:
		Materials.adjust(quality, "MF_Core_QualitySwitch", i * 0.5)
		assert(quality.get_shader_parameter("quality_tier") == i)
	print("STANDALONE_OK 27+3")
	quit(0)
