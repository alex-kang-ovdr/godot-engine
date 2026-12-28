extends Node

const ExtRegistry := preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const NmStack := preload("res://addons/motion_studio/runtime/nm_modifier_stack.gd")
const FootContact := preload("res://addons/motion_studio_nm/runtime/foot_contact.gd")
const NmProtect := preload("res://addons/motion_studio_nm/runtime/nm_protect_modifier.gd")
const NmPoweredDrive := preload("res://addons/motion_studio_nm/runtime/nm_powered_drive_modifier.gd")
const NmActiveBalance := preload("res://addons/motion_studio_nm/runtime/nm_active_balance_modifier.gd")

func _enter_tree() -> void:
	add_to_group("motion_studio_features")
	ExtRegistry.register_extension(describe())
	NmStack.register_type("NM.Protect", NmProtect)
	NmStack.register_type("NM.PoweredDrive", NmPoweredDrive)
	NmStack.register_type("NM.ActiveBalance", NmActiveBalance)

func _exit_tree() -> void:
	NmStack.unregister_type("NM.ActiveBalance")
	NmStack.unregister_type("NM.PoweredDrive")
	NmStack.unregister_type("NM.Protect")
	ExtRegistry.unregister_extension("nm")

func describe() -> Dictionary:
	return {
		"api": 1,
		"id": "nm",
		"label": "NM · Active Physics",
		"priority": 10,
		"effect": FootContact,
	}
