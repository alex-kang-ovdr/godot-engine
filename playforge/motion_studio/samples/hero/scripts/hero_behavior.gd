@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript port of Havok Animation Tool 2015.1 Hero Lua scripts:
# Hero/Scripts/{hero.lua, hero_camera.lua, hero_climbing.lua, hero_cover.lua,
#   hero_docking.lua, hero_leaping.lua, hero_lines.lua, hero_locomotion.lua,
#   hero_onDemandLoading.lua, hero_vaulting.lua}
# Also handles DeterminismTest SelectNewIndex() and AnimationBundles onDemandBundlesUpdate().

var _determinism_step := 0
var _camera_mode := 0 # 0: default, 1: strafe, 2: climbing_ledge
var _docked_param := 0.0
var _leaping_active := false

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
	set_var(actor, "Airborne", true)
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
		var drawn := not bool(get_var(actor, "WeaponDrawn", false))
		set_var(actor, "WeaponDrawn", drawn)
		set_var(actor, "WeaponType", 1 if drawn else 0)
		log_script(actor, "Hero: Handled WeaponToggle (%s -> drawn=%s)" % [state_id, str(drawn)])
		return true
	return false

# --- Havok Hero/AnimationBundles Full Graph Script Callbacks ---

func on_demand_bundles_update(actor, _state_id: String, dt: float) -> void:
	if not is_instance_valid(actor):
		return
	var drawn := bool(get_var(actor, "WeaponDrawn", false))
	var target_bundle := "CombatSword" if drawn else "BaseExploration"
	if actor.has_method("apply_animation_bundle"):
		var cur_bundle := str(actor.get("active_bundle")) if "active_bundle" in actor else ""
		if cur_bundle != target_bundle and actor.get("graph") != null and not actor.graph.get("animation_bundles", {}).is_empty():
			actor.apply_animation_bundle(target_bundle)
	_camera_mode = 1 if bool(get_var(actor, "Strafing", false)) else (2 if bool(get_var(actor, "IsClimbing", false)) else 0)
	if dt > 0.0:
		_docked_param = clampf(_docked_param + dt * 0.25, 0.0, 1.0)

func on_root_event_raised(actor, state_id: String, event_name: String) -> bool:
	if on_handle_weapon_event(actor, state_id, event_name):
		return true
	if event_name in ["Jump", "Leap", "CatchPlatform", "TakeCover", "Vault", "ClimbUp", "DropDown"]:
		log_script(actor, "Hero: onRootEventRaised('%s') at %s" % [event_name, state_id])
		return true
	return false

func on_update_idle_to_run(actor, _state_id: String, dt: float) -> void:
	if is_instance_valid(actor):
		_update_right_foot_forward(actor)
		var ws: float = float(get_var(actor, "WalkSpeed", 0.0))
		set_var(actor, "WalkSpeed", move_toward(ws, maxf(ws, 1.5), dt * 4.0))

func on_generate_running(actor, state_id: String, dt: float) -> void:
	on_generate_locomotion(actor, state_id, dt)
	var dir_deg: float = float(get_var(actor, "WalkDirection", 0.0))
	var slice := int(round((wrapf(dir_deg + 180.0, 0.0, 360.0)) / 45.0)) % 8
	set_var(actor, "RadialSlice", slice)

func on_generate_strafing(actor, _state_id: String, _dt: float) -> void:
	_camera_mode = 1
	_update_right_foot_forward(actor)

func on_update_falling(actor, _state_id: String, dt: float) -> void:
	var ft: float = float(get_var(actor, "FallTime", 0.0)) + dt
	set_var(actor, "FallTime", ft)

func on_generate_falling(actor, _state_id: String, _dt: float) -> void:
	set_var(actor, "HardLandReady", float(get_var(actor, "FallTime", 0.0)) > 0.65)

func on_deactivate_falling(actor, _state_id: String) -> void:
	set_var(actor, "Airborne", false)
	set_var(actor, "FallTime", 0.0)

func on_activate_run_jump_intro(actor, state_id: String) -> void:
	_update_right_foot_forward(actor)
	set_var(actor, "Airborne", true)
	log_script(actor, "Hero: RunJumpIntro (%s)" % state_id)

func on_generate_run_jump_intro(actor, _state_id: String, _dt: float) -> void:
	_update_right_foot_forward(actor)

func on_handle_run_jump_events(actor, state_id: String, event_name: String) -> bool:
	log_script(actor, "Hero: RunJump event '%s' in %s" % [event_name, state_id])
	return true

func on_deactivate_run_jump_intro(actor, _state_id: String) -> void:
	set_var(actor, "Airborne", false)

func on_docked_platform_updated(actor, _state_id: String, dt: float) -> void:
	_camera_mode = 2
	_docked_param = clampf(_docked_param + dt * 0.5, 0.0, 1.0)
	set_var(actor, "DockParam", _docked_param)

func on_platform_event_raised(actor, state_id: String, event_name: String) -> bool:
	if event_name in ["ClimbUp", "DropDown", "JumpLeft", "JumpRight"]:
		log_script(actor, "Hero: Platform event '%s' (%s)" % [event_name, state_id])
		return true
	return false

func on_deactivate_climb_up(actor, _state_id: String) -> void:
	_camera_mode = 0
	set_var(actor, "IsClimbing", false)

func on_deactivate_post_platform_idle(actor, _state_id: String) -> void:
	set_var(actor, "IsClimbing", false)

func on_handle_event_leap(actor, state_id: String, event_name: String) -> bool:
	_leaping_active = true
	log_script(actor, "Hero: Leap docking event '%s' in %s" % [event_name, state_id])
	return true

func on_activate_end_vault(actor, state_id: String) -> void:
	_leaping_active = false
	set_var(actor, "CoverCrouched", false)
	log_script(actor, "Hero: EndVault (%s)" % state_id)

func on_end_vault_handle_event(actor, state_id: String, event_name: String) -> bool:
	log_script(actor, "Hero: EndVault event '%s' (%s)" % [event_name, state_id])
	return true

func on_determinism_select_new_index(actor, _state_id: String, dt: float) -> void:
	_determinism_step += 1
	var idx := (_determinism_step / 45) % 4
	set_var(actor, "SelectorIndex", idx)
	set_var(actor, "DeterminismTick", float(_determinism_step) * maxf(dt, 0.016))
