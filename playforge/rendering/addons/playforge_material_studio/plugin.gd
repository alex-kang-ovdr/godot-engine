@tool
extends EditorPlugin

const StudioBridge := preload("runtime/studio_bridge.gd")


func _enter_tree() -> void:
	var icon := EditorInterface.get_editor_theme().get_icon("ShaderMaterial", "EditorIcons")
	add_custom_type("PlayForgeMaterialStudioBridge", "Node", StudioBridge, icon)


func _exit_tree() -> void:
	remove_custom_type("PlayForgeMaterialStudioBridge")
