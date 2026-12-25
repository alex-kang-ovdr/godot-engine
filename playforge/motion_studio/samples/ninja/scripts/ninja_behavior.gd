@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript controller for Havok Animation Tool 2015.1 Ninja Demo
# (ProxyControlsWithJump + Combat Fighting + 18-Body Ragdoll & Getup).

func on_activate(actor, state_id: String) -> void:
	log_script(actor, "onActivate(%s)" % state_id)

func on_activate_idle(actor, _state_id: String) -> void:
	set_var(actor, "waitTimeWhileIdle", 0.0)
	set_var(actor, "combatStance", false)
	if is_instance_valid(actor):
		set_var(actor, "isTouchingGround", actor.is_on_floor())

func on_update_idle(actor, _state_id: String, dt: float) -> void:
	var w: float = float(get_var(actor, "waitTimeWhileIdle", 0.0)) + dt
	set_var(actor, "waitTimeWhileIdle", clampf(w, 0.0, 5.0))
	if is_instance_valid(actor):
		set_var(actor, "isTouchingGround", actor.is_on_floor())

func on_deactivate_idle(actor, _state_id: String) -> void:
	set_var(actor, "waitTimeWhileIdle", 0.0)

func on_update_alive(actor, _state_id: String, _dt: float) -> void:
	if is_instance_valid(actor):
		set_var(actor, "isTouchingGround", actor.is_on_floor())
		var spd := Vector2(actor.velocity.x, actor.velocity.z).length()
		if spd > 0.15:
			set_var(actor, "MoveSpeed", clampf(spd, 0.0, 6.0))

func on_generate_locomotion(_actor, _state_id: String, _dt: float) -> void:
	pass

func on_activate_combat(actor, state_id: String) -> void:
	set_var(actor, "combatStance", true)
	log_script(actor, "Ninja: Combat stance/strike (%s)" % state_id)

func on_deactivate_combat(actor, _state_id: String) -> void:
	if is_instance_valid(actor) and str(actor.state) not in ["FightIdle", "KickLeft", "KickRight"]:
		set_var(actor, "combatStance", false)

func on_handle_combat_event(actor, state_id: String, event_name: String) -> bool:
	if event_name in ["to_kick_left", "to_kick_right", "StrikeImpact"]:
		log_script(actor, "Ninja: Combat event '%s' on %s" % [event_name, state_id])
		return true
	return false

func on_activate_knockdown(actor, _state_id: String) -> void:
	set_var(actor, "combatStance", false)
	set_var(actor, "isTouchingGround", false)
	log_script(actor, "Ninja: Knockdown -> 18-Body Havok Ragdoll engaged")

func on_activate_getup(actor, state_id: String) -> void:
	set_var(actor, "isTouchingGround", true)
	set_var(actor, "RagdollActive", false)
	log_script(actor, "Ninja: Getup recovery from floor (%s)" % state_id)

func on_activate_attachment(actor, state_id: String) -> void:
	set_var(actor, "StaffAttached", true)
	log_script(actor, "Ninja: Staff/Sword attached (%s)" % state_id)

func on_update_hand_ik(actor, _state_id: String, dt: float) -> void:
	var t := float(actor.state_time if is_instance_valid(actor) else 0.0) + dt
	set_var(actor, "HandIkOn", true)
	set_var(actor, "LeftHandTargetX", 0.28 * cos(t * 2.0))
	set_var(actor, "LeftHandTargetY", 1.15 + 0.14 * sin(t * 2.5))
	set_var(actor, "RightHandTargetX", -0.28 * cos(t * 2.0))
	set_var(actor, "RightHandTargetY", 1.18 + 0.14 * cos(t * 2.5))

func on_update_look_at(actor, _state_id: String, dt: float) -> void:
	var t := float(actor.state_time if is_instance_valid(actor) else 0.0) + dt
	set_var(actor, "LookAtOn", true)
	set_var(actor, "LookAtTargetX", sin(t * 1.4) * 1.6)
	set_var(actor, "LookAtTargetY", 1.55 + 0.2 * cos(t * 1.1))
	set_var(actor, "LookAtTargetZ", -2.5)

func on_activate_powered_ragdoll(actor, state_id: String) -> void:
	set_var(actor, "PoweredRagdoll", true)
	set_var(actor, "RagdollGain", 0.85)
	log_script(actor, "Ninja: Powered Ragdoll (%s)" % state_id)

func on_activate_random_select(actor, state_id: String) -> void:
	var next_idx := (int(get_var(actor, "RandomIndex", 0)) + 1) % 3
	set_var(actor, "RandomIndex", next_idx)
	log_script(actor, "Ninja: Random selector (%s) idx=%d" % [state_id, next_idx])
