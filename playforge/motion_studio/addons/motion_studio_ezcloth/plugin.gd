@tool
extends EditorPlugin

const AUTOLOAD := "MotionStudioEzCloth"
const PROVIDER := "res://addons/motion_studio_ezcloth/provider.gd"
const REGISTRY_PATH := "res://addons/motion_studio/runtime/motion_extension_registry.gd"
var registry: Script

func _enter_tree() -> void:
	# The standalone showcase can run without the MotionStudio editor addon.
	if not ResourceLoader.exists(REGISTRY_PATH): return
	registry = load(REGISTRY_PATH) as Script
	if not registry: return
	registry.register_extension({
		"api": 1,
		"id": "ezcloth",
		"label": "ezCloth",
		"priority": 30,
		"native_available": _is_native_available(),
	})
	if not _is_native_available():
		registry.warn_once(
			"ezcloth_native_missing",
			"motion_studio_ezcloth: native GDExtension (ezcloth/ezcloth_sheet) unavailable on this platform; falling back to passthrough/preview grid."
		)

func _exit_tree() -> void:
	if registry: registry.unregister_extension("ezcloth")

static func _is_native_available() -> bool:
	return ClassDB.class_exists("EzClothSolver") or ClassDB.class_exists("EzClothFreeSheet") or FileAccess.file_exists("res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension")

func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD, PROVIDER)

func _disable_plugin() -> void:
	var source: String = ProjectSettings.get_setting("autoload/" + AUTOLOAD, "")
	if ResourceUID.ensure_path(source.trim_prefix("*")) == PROVIDER:
		remove_autoload_singleton(AUTOLOAD)
