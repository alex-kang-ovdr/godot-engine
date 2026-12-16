@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript behavior controller for Havok ToolAssets LayeringBehavior
# (Upper/Lower bone partition layering: Walk + Sing + SingArms).

func on_activate(actor, state_id: String) -> void:
	log_script(actor, "Layering: onActivate(%s)" % state_id)

func on_pre_update(actor, _state_id: String, dt: float) -> void:
	var sing_on := bool(get_var(actor, "SingEnabled", true))
	var arms_on := bool(get_var(actor, "ArmsEnabled", true))
	var sw := float(get_var(actor, "SingWeight", 1.0 if sing_on else 0.0))
	var aw := float(get_var(actor, "ArmsWeight", 1.0 if arms_on else 0.0))
	set_var(actor, "SingWeight", move_toward(sw, 1.0 if sing_on else 0.0, maxf(dt, 0.016) * 4.0))
	set_var(actor, "ArmsWeight", move_toward(aw, 1.0 if arms_on else 0.0, maxf(dt, 0.016) * 4.0))

func on_handle_event(actor, state_id: String, event_name: String) -> bool:
	if event_name in ["ToggleSing", "ToggleArms"]:
		if event_name == "ToggleSing":
			set_var(actor, "SingEnabled", not bool(get_var(actor, "SingEnabled", true)))
		else:
			set_var(actor, "ArmsEnabled", not bool(get_var(actor, "ArmsEnabled", true)))
		log_script(actor, "Layering: '%s' (%s)" % [event_name, state_id])
		return true
	return false
