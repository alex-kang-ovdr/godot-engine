@tool
extends EditorPlugin

const Binder = preload("runtime/mmd_material_binder.gd")


func _enter_tree() -> void:
	var icon := EditorInterface.get_editor_theme().get_icon("ShaderMaterial", "EditorIcons")
	add_custom_type("MmdMaterialBinder", "Node", Binder, icon)


func _exit_tree() -> void:
	remove_custom_type("MmdMaterialBinder")
