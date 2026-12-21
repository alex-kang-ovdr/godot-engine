extends Node

func _enter_tree() -> void:
	add_to_group("motion_studio_features")

func describe() -> Dictionary:
	return {"api": 1, "id": "kawaii", "label": "Kawaii", "priority": 20,
		"effect": preload("runtime/bone_chain.gd"),
		"profile": preload("runtime/kawaii_profile.gd"),
		"modifier": preload("runtime/kawaii_physics_modifier.gd")}
