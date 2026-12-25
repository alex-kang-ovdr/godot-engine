@tool
extends EditorPlugin

const AUTOLOAD := "MotionStudioKawaii"
const PROVIDER := "res://addons/motion_studio_kawaii/provider.gd"
const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const KawaiiCodec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const KawaiiMod := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")
const InspectorPanel := preload("res://addons/motion_studio_kawaii/editor/kawaii_inspector_panel.gd")
const GizmoEmitter := preload("res://addons/motion_studio_kawaii/editor/kawaii_gizmo_emitter.gd")

func _enter_tree() -> void:
	ExtRegistry.register_extension({
		"api": 1,
		"id": "kawaii",
		"label": "KawaiiPhysics",
		"priority": 20,
		"modifier": KawaiiMod,
		"codec": KawaiiCodec,
	})
	KawaiiCodec.register_with_core()
	ExtRegistry.register_skeleton_modifier_factory("KawaiiPhysics", func() -> Node: return KawaiiMod.new())
	ExtRegistry.register_rig_import_hook("kawaii_glb_extras", _on_rig_import)
	ExtRegistry.register_inspector_panel(
		"kawaii",
		"KawaiiPhysics",
		20,
		Callable(InspectorPanel, "build_panel"),
		Callable(InspectorPanel, "refresh_panel")
	)
	ExtRegistry.register_gizmo_emitter(
		"kawaii",
		20,
		Callable(GizmoEmitter, "emit_gizmos"),
		Callable(GizmoEmitter, "get_bone_tags"),
		[["kawaii_colliders", "KawaiiPhysics Colliders"]]
	)

func _exit_tree() -> void:
	ExtRegistry.unregister_gizmo_emitter("kawaii")
	ExtRegistry.unregister_inspector_panel("kawaii")
	ExtRegistry.unregister_rig_import_hook("kawaii_glb_extras")
	ExtRegistry.unregister_skeleton_modifier_factory("KawaiiPhysics")
	KawaiiCodec.unregister_from_core()
	ExtRegistry.unregister_extension("kawaii")

static func _on_rig_import(glb_path: String, result: Dictionary) -> void:
	var chains := KawaiiCodec.extract_glb_kawaii_chains(glb_path)
	if not chains.get("modifiers", []).is_empty():
		var existing: Array = result.get("modifiers", [])
		existing.append_array(chains.get("modifiers", []))
		result["modifiers"] = existing
	if not chains.get("extras", {}).is_empty() and result.get("extras", {}).is_empty():
		result["extras"] = chains.get("extras", {})

func _enable_plugin() -> void:
	add_autoload_singleton(AUTOLOAD, PROVIDER)

func _disable_plugin() -> void:
	var source: String = ProjectSettings.get_setting("autoload/" + AUTOLOAD, "")
	if ResourceUID.ensure_path(source.trim_prefix("*")) == PROVIDER:
		remove_autoload_singleton(AUTOLOAD)
