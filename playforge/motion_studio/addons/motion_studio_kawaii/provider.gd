extends Node

const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const KawaiiCodec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const KawaiiMod := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")
const BoneChain := preload("res://addons/motion_studio_kawaii/runtime/bone_chain.gd")
const KawaiiProfile := preload("res://addons/motion_studio_kawaii/runtime/kawaii_profile.gd")

func _enter_tree() -> void:
	add_to_group("motion_studio_features")
	ExtRegistry.register_extension(describe())
	KawaiiCodec.register_with_core()
	ExtRegistry.register_skeleton_modifier_factory("KawaiiPhysics", func() -> Node: return KawaiiMod.new())
	ExtRegistry.register_rig_import_hook("kawaii_glb_extras", _on_rig_import)

func _exit_tree() -> void:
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

func describe() -> Dictionary:
	return {
		"api": 1,
		"id": "kawaii",
		"label": "KawaiiPhysics",
		"priority": 20,
		"effect": BoneChain,
		"profile": KawaiiProfile,
		"modifier": KawaiiMod,
		"codec": KawaiiCodec,
	}
