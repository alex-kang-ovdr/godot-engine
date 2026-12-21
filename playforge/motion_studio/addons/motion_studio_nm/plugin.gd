@tool
extends EditorPlugin

const AUTOLOAD := "MotionStudioNM"
const PROVIDER := "res://addons/motion_studio_nm/provider.gd"
const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const NmStack := preload("res://addons/motion_studio/runtime/nm_modifier_stack.gd")
const NmProtect := preload("res://addons/motion_studio_nm/runtime/nm_protect_modifier.gd")

func _enter_tree() -> void:
	ExtRegistry.register_extension({
		"api": 1,
		"id": "nm",
		"label": "NM · Active Physics",
		"priority": 10,
	})
	NmStack.register_type("NM.Protect", NmProtect)

func _exit_tree() -> void:
	NmStack.unregister_type("NM.Protect")
	ExtRegistry.unregister_extension("nm")

func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD, PROVIDER)

func _disable_plugin() -> void:
	var source: String = ProjectSettings.get_setting("autoload/" + AUTOLOAD, "")
	if ResourceUID.ensure_path(source.trim_prefix("*")) == PROVIDER:
		remove_autoload_singleton(AUTOLOAD)
