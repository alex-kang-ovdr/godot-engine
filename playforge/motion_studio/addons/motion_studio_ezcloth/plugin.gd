@tool
extends EditorPlugin

const AUTOLOAD := "MotionStudioEzCloth"
const PROVIDER := "res://addons/motion_studio_ezcloth/provider.gd"

func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD, PROVIDER)

func _disable_plugin() -> void:
	var source: String = ProjectSettings.get_setting("autoload/" + AUTOLOAD, "")
	if ResourceUID.ensure_path(source.trim_prefix("*")) == PROVIDER:
		remove_autoload_singleton(AUTOLOAD)
