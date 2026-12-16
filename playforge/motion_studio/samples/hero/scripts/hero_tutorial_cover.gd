@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript port of GameAssets/Hero/Scripts/tutorial_takingCover.lua
# (05_TakingCover.hkb)

func on_activate_undocked(actor, state_id: String) -> void:
	set_var(actor, "MovementSpeed", 0.0)
	log_script(actor, "TakingCover: Undocked (%s)" % state_id)

func on_handle_undocked_event(actor, state_id: String, event_name: String) -> bool:
	if event_name == "Dock":
		set_var(actor, "ShortTallSelector", 0)
		set_var(actor, "SlowFastSelector", 0)
		log_script(actor, "TakingCover: Dock requested in %s -> CommitDocking" % state_id)
		return true
	return false

func on_activate_docking(actor, state_id: String) -> void:
	log_script(actor, "TakingCover: Docking entry (%s, short/tall=%s)" % [state_id, str(get_var(actor, "ShortTallSelector", 0))])

func on_activate_docked(actor, state_id: String) -> void:
	var lr := 1 if state_id.contains("Right") else 0
	set_var(actor, "LeftRightSelector", lr)
	log_script(actor, "TakingCover: Docked (%s, LeftRight=%d)" % [state_id, lr])

func on_update_docked(actor, state_id: String, _dt: float) -> void:
	var spd: float = clampf(float(get_var(actor, "MovementSpeed", 0.0)), -2.5, 2.5)
	if spd < -0.15 and state_id == "DockedRight":
		set_var(actor, "LeftRightSelector", 0)
		fire_event(actor, "MoveLeft")
	elif spd > 0.15 and state_id == "DockedLeft":
		set_var(actor, "LeftRightSelector", 1)
		fire_event(actor, "MoveRight")

func on_deactivate_docked(actor, state_id: String) -> void:
	log_script(actor, "TakingCover: Undocking from %s" % state_id)
