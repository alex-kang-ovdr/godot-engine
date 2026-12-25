@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript behavior controller for Havok ToolAssets AnimatedAttachments
# (animatedGun.hkb + simpleGunAttachment.hkb: SenseHandle/GetHandleOnBone/EvaluateHandle).

func on_activate(actor, state_id: String) -> void:
	log_script(actor, "AnimatedAttachments: onActivate(%s)" % state_id)

func on_pre_update(actor, state_id: String, _dt: float) -> void:
	var attached := state_id in ["Attached", "GunAttached", "Firing", "IdleAttached"]
	set_var(actor, "GunAttached", attached)
	set_var(actor, "HandleValid", attached)

func on_handle_event(actor, state_id: String, event_name: String) -> bool:
	if event_name in ["AttachGun", "DetachGun", "FireGun"]:
		if event_name == "AttachGun":
			set_var(actor, "GunAttached", true)
		elif event_name == "DetachGun":
			set_var(actor, "GunAttached", false)
		elif event_name == "FireGun":
			set_var(actor, "ShotsFired", int(get_var(actor, "ShotsFired", 0)) + 1)
		log_script(actor, "AnimatedAttachments: '%s' at %s" % [event_name, state_id])
		return true
	return false
