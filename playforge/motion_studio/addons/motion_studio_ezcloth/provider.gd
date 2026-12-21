extends Node

const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const PreviewEffect := preload("res://addons/motion_studio_ezcloth/runtime/preview.gd")

func _enter_tree() -> void:
	add_to_group("motion_studio_features")
	var desc := describe()
	ExtRegistry.register_extension(desc)
	if not bool(desc.get("native_available", false)):
		ExtRegistry.warn_once(
			"ezcloth_native_missing",
			"motion_studio_ezcloth: native GDExtension unavailable on this platform; EzCloth modifiers stay in passthrough."
		)

func _exit_tree() -> void:
	ExtRegistry.unregister_extension("ezcloth")

static func is_native_available() -> bool:
	return ClassDB.class_exists("EzClothPhaseP") or ClassDB.class_exists("EzClothFreeSheet") or ClassDB.class_exists("EzClothTen") or FileAccess.file_exists("res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension")

func describe() -> Dictionary:
	return {
		"api": 1,
		"id": "ezcloth",
		"label": "ezCloth",
		"priority": 30,
		"effect": PreviewEffect,
		"native_available": is_native_available(),
	}
