@tool
extends EditorPlugin

const AUTOLOAD := "MotionStudioKawaii"
const PROVIDER := "res://addons/motion_studio_kawaii/provider.gd"
const MENU := "Kawaii Physics Preview"

func _enter_tree() -> void:
	add_tool_menu_item(MENU, _open_demo)

func _exit_tree() -> void:
	remove_tool_menu_item(MENU)

func _open_demo() -> void:
	EditorInterface.play_custom_scene("res://addons/motion_studio_kawaii/demo/kawaii.tscn")

func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD, PROVIDER)

func _disable_plugin() -> void:
	var source: String = ProjectSettings.get_setting("autoload/" + AUTOLOAD, "")
	if ResourceUID.ensure_path(source.trim_prefix("*")) == PROVIDER:
		remove_autoload_singleton(AUTOLOAD)
