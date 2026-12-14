@tool
extends "res://runtime/behavior_script.gd"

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
	log_script(actor, "Ninja: Getup recovery from floor (%s)" % state_id)
