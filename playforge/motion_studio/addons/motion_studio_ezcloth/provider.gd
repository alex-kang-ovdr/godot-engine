extends Node

const REGISTRY_PATH := "res://addons/motion_studio/runtime/motion_extension_registry.gd"
var registry: Script
const PreviewEffect := preload("res://addons/motion_studio_ezcloth/runtime/preview.gd")

func _enter_tree() -> void:
	add_to_group("motion_studio_features")
	var desc := describe()
	# The standalone showcase can run without the MotionStudio editor addon.
	if not ResourceLoader.exists(REGISTRY_PATH): return
	registry = load(REGISTRY_PATH) as Script
	if not registry: return
	registry.register_extension(desc)
	if not bool(desc.get("native_available", false)):
		registry.warn_once(
			"ezcloth_native_missing",
			"motion_studio_ezcloth: native GDExtension unavailable on this platform; EzCloth modifiers stay in passthrough."
		)

func _exit_tree() -> void:
	if registry: registry.unregister_extension("ezcloth")

static func is_native_available() -> bool:
	return ClassDB.class_exists("EzClothSolver") or ClassDB.class_exists("EzClothFreeSheet") or FileAccess.file_exists("res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension")

func describe() -> Dictionary:
	return {
		"api": 1,
		"id": "ezcloth",
		"label": "ezCloth",
		"priority": 30,
		"effect": PreviewEffect,
		"native_available": is_native_available(),
	}
