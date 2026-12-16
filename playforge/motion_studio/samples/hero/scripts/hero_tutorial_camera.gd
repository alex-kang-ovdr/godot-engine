@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript port of Havok Animation Tool 2015.1 Hero Tutorial Scripts:
# Hero/Scripts/{tutorial_camera.lua, tutorial_locomotion.lua,
#   tutorial_takingCover.lua, tutorial_vaulting.lua, tutorial_climbing.lua}

var _dock_progress: float = 0.0
var _undock_timer: float = 0.0

func on_activate(actor, state_id: String) -> void:
	log_script(actor, "HeroTutorial: onActivate(%s)" % state_id)

func on_idle_update(actor, _state_id: String, dt: float) -> void:
	if is_instance_valid(actor):
		var spd := Vector2(actor.velocity.x, actor.velocity.z).length()
		var ws := float(get_var(actor, "WalkSpeed", 0.0))
		set_var(actor, "WalkSpeed", move_toward(ws, spd, maxf(dt, 0.016) * 5.0))

func on_run_update(actor, _state_id: String, dt: float) -> void:
	if is_instance_valid(actor):
		var spd := Vector2(actor.velocity.x, actor.velocity.z).length()
		if spd > 0.1:
			set_var(actor, "WalkSpeed", clampf(spd, 0.0, 6.0))
		set_var(actor, "CameraOrbitYaw", wrapf(float(get_var(actor, "CameraOrbitYaw", 0.0)) + dt * 5.0, -180.0, 180.0))

func on_run_generate(actor, _state_id: String, _dt: float) -> void:
	var dir_deg := float(get_var(actor, "WalkDirection", 0.0))
	set_var(actor, "TurnDelta", clampf(dir_deg / 180.0, -1.0, 1.0))

func on_idle_to_run_update(actor, _state_id: String, dt: float) -> void:
	var ws := float(get_var(actor, "WalkSpeed", 0.0))
	set_var(actor, "WalkSpeed", move_toward(ws, 2.0, maxf(dt, 0.016) * 4.0))

func on_locomotion_update(actor, state_id: String, dt: float) -> void:
	on_run_update(actor, state_id, dt)

func on_update_main(actor, _state_id: String, _dt: float) -> void:
	if is_instance_valid(actor):
		set_var(actor, "NearDockTarget", true)

func on_event_undocked(actor, state_id: String, event_name: String) -> bool:
	_undock_timer = 0.0
	set_var(actor, "IsDocked", false)
	log_script(actor, "HeroTutorial: Undocked by '%s' (%s)" % [event_name, state_id])
	return true

func on_update_docked(actor, _state_id: String, dt: float) -> void:
	_dock_progress = clampf(_dock_progress + maxf(dt, 0.016) * 0.4, 0.0, 1.0)
	set_var(actor, "IsDocked", true)
	set_var(actor, "DockProgress", _dock_progress)

func on_deactivate_docked(actor, _state_id: String) -> void:
	set_var(actor, "IsDocked", false)
	_dock_progress = 0.0

func on_activate_out_of_vault(actor, state_id: String) -> void:
	set_var(actor, "IsVaulting", false)
	log_script(actor, "HeroTutorial: OutOfVault (%s)" % state_id)

func on_deactivate_out_of_vault(actor, _state_id: String) -> void:
	set_var(actor, "IsVaulting", false)

func on_activate_undocking(actor, state_id: String) -> void:
	_undock_timer = 0.0
	set_var(actor, "IsClimbing", false)
	log_script(actor, "HeroTutorial: Undocking (%s)" % state_id)

func on_deactivate_undocking(actor, _state_id: String) -> void:
	_dock_progress = 0.0
