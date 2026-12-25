@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript port of GameAssets/Hero/Scripts/tutorial_vaulting.lua,
# tutorial_climbing.lua, and LookAt.hkb helpers (06_Vaulting, 07_Climbing, 09_LookAt_FootIK)

func on_activate_undocked(actor, state_id: String) -> void:
	log_script(actor, "Parkour: Undocked (%s)" % state_id)

func on_activate_vault(actor, state_id: String) -> void:
	var is_fast := state_id.contains("Fast")
	set_var(actor, "SlowFastSelector", 1 if is_fast else 0)
	log_script(actor, "Vaulting: %s (mirrored=%s)" % [state_id, str(is_fast)])

func on_activate_climb_dock(actor, state_id: String) -> void:
	log_script(actor, "Climbing: Grabbed ledge (%s)" % state_id)

func on_activate_hang(actor, state_id: String) -> void:
	var dir_tag := "Right(Mirror)" if state_id.contains("Right") else ("Left" if state_id.contains("Left") else "Idle")
	log_script(actor, "Climbing: Hanging %s (%s)" % [dir_tag, state_id])

func on_activate_climb_exit(actor, state_id: String) -> void:
	log_script(actor, "Climbing: Exit ledge (%s)" % state_id)

func on_update_lookat(actor, _state_id: String, _dt: float) -> void:
	var in_cone := bool(get_var(actor, "LookAtIsInLimitCone", true))
	var yaw := float(get_var(actor, "LookYaw", 0.0))
	if not in_cone and int(actor.get("tick")) % 30 == 0:
		log_script(actor, "LookAt: yaw=%.1f deg outside 60 deg limit cone" % yaw)
