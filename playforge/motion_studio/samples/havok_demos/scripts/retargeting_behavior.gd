@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript behavior controller for Havok ToolAssets Retargeting
# (DifferentSize / SimilarTrunkDifferentLeafBones / SupersetSubsetBones).

func on_activate(actor, state_id: String) -> void:
	log_script(actor, "Retargeting: onActivate(%s)" % state_id)

func on_pre_update(actor, _state_id: String, _dt: float) -> void:
	set_var(actor, "RetargetActive", true)

func on_handle_event(actor, state_id: String, event_name: String) -> bool:
	if event_name in ["NextClip", "Walk", "WalkSlow", "WalkBack", "RunJump", "Dive", "CapeWalk", "NinjaWalk"]:
		log_script(actor, "Retargeting: '%s' at %s" % [event_name, state_id])
		return true
	return false
