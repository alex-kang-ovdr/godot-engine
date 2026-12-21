extends Node

func _enter_tree() -> void:
	add_to_group("motion_studio_features")

func describe() -> Dictionary:
	return {"api": 1, "id": "nm", "label": "NM · Feet", "priority": 10,
		"effect": preload("runtime/foot_contact.gd")}
