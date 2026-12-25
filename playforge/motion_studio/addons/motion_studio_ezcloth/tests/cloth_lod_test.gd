extends SceneTree

const ClothLod = preload("../runtime/cloth_lod.gd")
const Cloth = preload("../runtime/cloth.gd")

class FakeSolver extends RefCounted:
	var lod_settings: Dictionary
	var collision_lod := -9
	func set_lod_settings(value: Dictionary) -> bool:
		lod_settings = value.duplicate(true)
		return true
	func set_collision_lod(value: int) -> bool:
		collision_lod = value
		return true

func _initialize() -> void:
	var lod = ClothLod.new()
	assert(lod.resolve("", 0.0) == {"cloth": 0, "collision": 0})
	assert(lod.resolve("", 5.0).cloth == 1)
	assert(lod.resolve("", 35.0).collision == 4)
	lod.character_mappings["hero"] = {"cloth": 1, "collision": 2}
	assert(lod.resolve("hero", 99.0) == {"cloth": 1, "collision": 2})
	lod.global_cloth_override = 3
	lod.global_collision_override = 1
	assert(lod.resolve("hero", 0.0) == {"cloth": 3, "collision": 1})
	lod.part_overrides["cape"] = {"cloth": 2, "collision": 4}
	assert(lod.resolve("hero", 0.0, "cape") == {"cloth": 2, "collision": 4})
	lod.global_cloth_override = ClothLod.AUTO
	lod.global_collision_override = ClothLod.AUTO
	assert(lod.settings_for(0).is_empty())
	assert(lod.settings_for(4).is_empty())
	assert(lod.settings_for(2).has("sub_steps"))
	assert(lod.set_preset(2, {"target_framerate": 48, "sub_steps": 3, "iterations": 5, "enable_bend": true}))
	assert(lod.settings_for(2).target_framerate == 48)
	assert(not lod.set_preset(2, {"sub_steps": 0}))
	assert(lod.set_distance_thresholds(PackedFloat32Array([2, 4, 8, 16])))
	assert(lod.resolve("", 8.0).cloth == 3)
	lod.global_collision_override = -1
	assert(lod.resolve("", 0.0).collision == -1)
	lod.character_levels[2] = {"cloth": 1, "collision": 3}
	lod.part_overrides["skirt"] = {"collision": "auto"}
	assert(lod.resolve_level(2, "skirt") == {"cloth": 1, "collision": 3})
	assert(lod.resolve_level(2, "cape") == {"cloth": 2, "collision": 4})
	assert(lod.resolve_level(2, "hair") == {"cloth": 1, "collision": -1})
	var fake := FakeSolver.new()
	var applied := lod.apply(fake, "", 0.0)
	assert(applied.collision == -1 and fake.collision_lod == -1)
	assert(fake.lod_settings.is_empty())
	assert(not lod.set_distance_thresholds(PackedFloat32Array([2, 2, 8, 16])))
	var cloth = Cloth.new()
	assert(not cloth.apply_lod(0, 0))
	print("PASS cloth LOD mapping, overrides, presets, and thresholds")
	quit(0)
