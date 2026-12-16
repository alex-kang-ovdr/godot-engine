@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript behavior controller for Havok ToolAssets SiegeFiend Quadruped
# (4-Leg Foot IK, slope_align, and world_gain tuning).

func on_activate(actor, state_id: String) -> void:
	log_script(actor, "SiegeFiend: onActivate(%s)" % state_id)

func on_pre_update(actor, _state_id: String, _dt: float) -> void:
	if not is_instance_valid(actor):
		return
	var spd := Vector2(actor.velocity.x, actor.velocity.z).length()
	if spd > 0.05:
		set_var(actor, "WalkSpeed", clampf(spd, 0.0, 5.0))
	set_var(actor, "FootIkEnabled", bool(get_var(actor, "FootIkEnabled", true)))

func on_generate(actor, _state_id: String, dt: float) -> void:
	var slope := clampf(float(get_var(actor, "SlopePitchDeg", 0.0)), -30.0, 30.0)
	set_var(actor, "SlopePitchDeg", move_toward(slope, clampf(slope, -25.0, 25.0), maxf(dt, 0.016) * 20.0))
