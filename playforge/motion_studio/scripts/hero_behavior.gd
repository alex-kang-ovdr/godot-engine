@tool
extends "res://runtime/behavior_script.gd"

# Native GDScript port of Havok Animation Tool 2015.1 Hero Lua scripts:
# Hero/Scripts/{hero.lua, hero_locomotion.lua, hero_cover.lua, hero_vaulting.lua}

func _find_skeleton(actor) -> Skeleton3D:
	if not is_instance_valid(actor):
		return null
	var anode := actor as Node
	if anode == null:
		return null
	var skels: Array = anode.find_children("*", "Skeleton3D", true, false)
	return skels[0] as Skeleton3D if not skels.is_empty() else null

func _update_right_foot_forward(actor) -> bool:
	var rig := _find_skeleton(actor)
	var actor3 := actor as Node3D
	if is_instance_valid(rig) and is_instance_valid(actor3):
		var l_idx := rig.find_bone("LeftLegCalf")
		var r_idx := rig.find_bone("RightLegCalf")
		if l_idx >= 0 and r_idx >= 0:
			var inv: Transform3D = actor3.global_transform.affine_inverse()
			var l_pos: Vector3 = inv * rig.to_global(rig.get_bone_global_pose(l_idx).origin)
			var r_pos: Vector3 = inv * rig.to_global(rig.get_bone_global_pose(r_idx).origin)
			# Character forward is -Z in actor local space
			var right_fwd: bool = (-r_pos.z) > (-l_pos.z)
			set_var(actor, "IsRightFootForward", right_fwd)
			return right_fwd
	var fallback_fwd := fmod(float(actor.state_time), 0.72) >= 0.36
	set_var(actor, "IsRightFootForward", fallback_fwd)
	return fallback_fwd

func on_activate(actor, state_id: String) -> void:
	log_script(actor, "onActivate(%s)" % state_id)

func on_activate_idle(actor, state_id: String) -> void:
	_update_right_foot_forward(actor)
	log_script(actor, "Idle active (%s)" % state_id)

func on_update_idle(actor, _state_id: String, dt: float) -> void:
	var spd: float = actor.velocity.length() if is_instance_valid(actor) else 0.0
	if spd > 0.05:
		set_var(actor, "WalkSpeed", lerpf(float(get_var(actor, "WalkSpeed", 0.0)), spd, clampf(dt * 8.0, 0.0, 1.0)))

func on_update_locomotion(actor, _state_id: String, _dt: float) -> void:
	if is_instance_valid(actor):
		var spd := Vector2(actor.velocity.x, actor.velocity.z).length()
		if spd > 0.15:
			set_var(actor, "WalkSpeed", clampf(spd, 0.0, 6.0))
		_update_right_foot_forward(actor)

func on_generate_locomotion(actor, _state_id: String, _dt: float) -> void:
	if is_instance_valid(actor):
		var ws: float = float(get_var(actor, "WalkSpeed", 0.0))
		set_var(actor, "SpeedMode", 2 if ws > 3.6 else (1 if ws > 0.4 else 0))

func on_update_running(actor, state_id: String, dt: float) -> void:
	on_update_locomotion(actor, state_id, dt)

func on_update_strafing(actor, _state_id: String, _dt: float) -> void:
	if is_instance_valid(actor):
		_update_right_foot_forward(actor)

func on_activate_cover(actor, state_id: String) -> void:
	set_var(actor, "CoverCrouched", true)
	log_script(actor, "Hero: Entered cover (%s)" % state_id)

func on_update_in_cover(_actor, _state_id: String, _dt: float) -> void:
	pass

func on_deactivate_cover(actor, state_id: String) -> void:
	set_var(actor, "CoverCrouched", false)
	log_script(actor, "Hero: Exited cover (%s)" % state_id)

func on_activate_vault(actor, state_id: String) -> void:
	var from_right := _update_right_foot_forward(actor)
	set_var(actor, "CoverCrouched", false)
	if bool(get_var(actor, "WeaponDrawn", false)):
		set_var(actor, "WeaponDrawn", false)
		set_var(actor, "WeaponType", 0)
	log_script(actor, "Hero: VaultWall (%s, foot=%s)" % [state_id, "R" if from_right else "L"])

func on_activate_climb(actor, state_id: String) -> void:
	set_var(actor, "CoverCrouched", false)
	log_script(actor, "Hero: ClimbJumpUp (%s)" % state_id)

func on_activate_falling(actor, state_id: String) -> void:
	log_script(actor, "Hero: Airborne Falling (%s)" % state_id)

func on_activate_weapon_draw(actor, _state_id: String) -> void:
	set_var(actor, "WeaponDrawn", true)
	set_var(actor, "WeaponType", 1)
	log_script(actor, "Hero: Broadsword drawn (UpperLayer=1.0)")

func on_activate_weapon_sheath(actor, _state_id: String) -> void:
	set_var(actor, "WeaponDrawn", false)
	set_var(actor, "WeaponType", 0)
	log_script(actor, "Hero: Broadsword sheathed (UpperLayer=0.0)")

func on_activate_attack(actor, state_id: String) -> void:
	set_var(actor, "WeaponDrawn", true)
	set_var(actor, "WeaponType", 1)
	log_script(actor, "Hero: SwordAttack dir=%s (%s)" % [str(get_var(actor, "AttackDirection", 0)), state_id])

func on_handle_weapon_event(actor, state_id: String, event_name: String) -> bool:
	if event_name == "WeaponToggle":
		log_script(actor, "Hero: Handled WeaponToggle in %s" % state_id)
		return true
	return false
