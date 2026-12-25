@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript port of Havok Animation Tool 2015.1 Soldier Scripts:
# Soldier/Scripts/{soldier.lua, soldierActionShooter.lua}

var idle_time: float = 0.0
var right_hand_ik_target: Vector3 = Vector3.ZERO
var gun_muzzle_pos: Vector3 = Vector3.ZERO
var gun_muzzle_dir: Vector3 = Vector3.FORWARD
var _saved_aim_weight: float = 0.0
var _logged_weapon_bones: bool = false

func _find_skeleton(actor) -> Skeleton3D:
	if not is_instance_valid(actor):
		return null
	var anode := actor as Node
	if anode == null:
		return null
	var skels: Array = anode.find_children("*", "Skeleton3D", true, false)
	return skels[0] as Skeleton3D if not skels.is_empty() else null

func _update_m4_weapon_anchors(actor) -> void:
	var rig := _find_skeleton(actor)
	if not is_instance_valid(rig):
		return
	var butt_idx := rig.find_bone("buttstock")
	if butt_idx < 0:
		butt_idx = rig.find_bone("M4_geo_grp")
	if butt_idx < 0:
		return
	var weapon_world: Transform3D = rig.global_transform * rig.get_bone_global_pose(butt_idx)
	var fwd := (weapon_world.basis * Vector3(-1.0, 0.0, 0.0)).normalized()
	right_hand_ik_target = weapon_world.origin + fwd * 0.30
	gun_muzzle_pos = weapon_world.origin + fwd * 0.59
	gun_muzzle_dir = fwd
	if not _logged_weapon_bones:
		_logged_weapon_bones = true
		log_script(actor, "Soldier: M4 buttstock muzzle/IK synced")

func on_activate(actor, state_id: String) -> void:
	log_script(actor, "onActivate(%s)" % state_id)

func on_idle_activate(actor, _state_id: String) -> void:
	idle_time = 0.0
	set_var(actor, "IsPlanted", true)
	set_var(actor, "IsKneeling", false)
	log_script(actor, "Soldier: Breathe ready stance")

func on_idle_update(actor, _state_id: String, dt: float) -> void:
	idle_time += dt
	set_var(actor, "IsPlanted", true)
	if is_instance_valid(actor) and "actions" in actor:
		set_var(actor, "WeaponMode", 1 if actor.actions.has("aim") else int(get_var(actor, "WeaponMode", 0)))

func on_idle_to_move_activate(actor, state_id: String) -> void:
	idle_time = 0.0
	set_var(actor, "IsPlanted", false)
	set_var(actor, "IsKneeling", false)
	log_script(actor, "Soldier: IdleToMove selector (%s, WeaponMode=%s)" % [state_id, str(get_var(actor, "WeaponMode", 0))])

func on_locomotion_update(actor, _state_id: String, _dt: float) -> void:
	if not is_instance_valid(actor):
		return
	idle_time = 0.0
	var spd := Vector2(actor.velocity.x, actor.velocity.z).length()
	set_var(actor, "IsPlanted", spd < 0.15)
	if spd > 0.15:
		set_var(actor, "LinearSpeed", clampf(spd, 0.0, 6.0))
	if "actions" in actor and actor.actions.has("aim"):
		set_var(actor, "WeaponMode", 1)

func on_locomotion_generate(actor, _state_id: String, _dt: float) -> void:
	_update_m4_weapon_anchors(actor)

func on_kneel_aim_activate(actor, _state_id: String) -> void:
	idle_time = 0.0
	set_var(actor, "IsKneeling", true)
	set_var(actor, "IsPlanted", true)
	set_var(actor, "WeaponMode", 1)
	log_script(actor, "Soldier: KneelAndAim engaged (M4 Aim IK)")

func on_kneel_aim_update(actor, _state_id: String, dt: float) -> void:
	set_var(actor, "IsKneeling", true)
	var cur_w: float = float(get_var(actor, "AimWeight", 0.0))
	set_var(actor, "AimWeight", move_toward(cur_w, 1.0, dt * 4.0))

func on_kneel_aim_generate(actor, _state_id: String, _dt: float) -> void:
	set_var(actor, "AimX", clampf(float(get_var(actor, "AimX", 0.0)), -1.0, 1.0))
	set_var(actor, "AimY", clampf(float(get_var(actor, "AimY", 0.0)), -1.0, 1.0))
	_update_m4_weapon_anchors(actor)

func on_kneel_aim_deactivate(actor, _state_id: String) -> void:
	set_var(actor, "IsKneeling", false)

func on_inspect_weapon_activate(actor, _state_id: String) -> void:
	_saved_aim_weight = float(get_var(actor, "AimWeight", 0.0))
	set_var(actor, "AimWeight", 0.0)
	set_var(actor, "IsPlanted", true)
	log_script(actor, "Soldier: Inspecting M4 carbine (cock/reload)")

func on_inspect_weapon_deactivate(actor, _state_id: String) -> void:
	set_var(actor, "AimWeight", _saved_aim_weight)
	log_script(actor, "Soldier: Finished M4 weapon inspection")

func on_activate_death(actor, _state_id: String) -> void:
	set_var(actor, "AimWeight", 0.0)
	set_var(actor, "IsKneeling", false)
	set_var(actor, "IsPlanted", false)
	log_script(actor, "Soldier: Death shot chest -> entering DeadState")

func on_activate_ragdoll(actor, _state_id: String) -> void:
	set_var(actor, "AimWeight", 0.0)
	set_var(actor, "IsKneeling", false)
	set_var(actor, "IsPlanted", false)
	log_script(actor, "Soldier: 15-Body Havok Ragdoll active (Root_M anchored)")

func on_handle_soldier_event(actor, state_id: String, event_name: String) -> bool:
	if event_name == "ToggleWeapon":
		var next_mode := 1 if int(get_var(actor, "WeaponMode", 0)) == 0 else 0
		set_var(actor, "WeaponMode", next_mode)
		log_script(actor, "Soldier: ToggleWeapon -> WeaponMode=%d" % next_mode)
		return true
	if event_name in ["ToggleKneel", "Die", "Revive", "IdleInspectWeapon", "FireWeapon"]:
		if event_name == "FireWeapon":
			set_var(actor, "Firing", true)
		log_script(actor, "Soldier: Handled event '%s' in %s" % [event_name, state_id])
		return true
	return false

# --- Soldier ActionShooter + AI + Stagger + Layers Parity Callbacks ---

func on_locomotion_update_as(actor, state_id: String, dt: float) -> void:
	on_locomotion_update(actor, state_id, dt)
	var damp := clampf(float(get_var(actor, "LinearSpeedDamping", 0.15)), 0.01, 1.0)
	var cur := float(get_var(actor, "LinearSpeed", 0.0))
	var target := float(get_var(actor, "LinearSpeedInput", cur))
	set_var(actor, "LinearSpeed", lerpf(cur, target, damp))

func on_locomotion_generate_as(actor, state_id: String, dt: float) -> void:
	on_locomotion_generate(actor, state_id, dt)
	set_var(actor, "AimX", clampf(float(get_var(actor, "AimX", 0.0)), -1.0, 1.0))
	set_var(actor, "AimY", clampf(float(get_var(actor, "AimY", 0.0)), -1.0, 1.0))

func on_move_update_as(actor, _state_id: String, _dt: float) -> void:
	on_locomotion_update(actor, _state_id, _dt)

func on_strafe_update_as(actor, _state_id: String, _dt: float) -> void:
	if is_instance_valid(actor):
		set_var(actor, "IsPlanted", false)

func on_regular_movement_generate(actor, _state_id: String, _dt: float) -> void:
	_update_m4_weapon_anchors(actor)

func on_strafe_generate(actor, _state_id: String, _dt: float) -> void:
	_update_m4_weapon_anchors(actor)

func on_ai_locomotion_update(actor, _state_id: String, dt: float) -> void:
	var desired := float(get_var(actor, "DesiredSpeed", 0.0))
	var actual := float(get_var(actor, "ActualSpeed", 0.0))
	actual = move_toward(actual, desired, maxf(dt, 0.016) * 2.0)
	set_var(actor, "ActualSpeed", actual)
	var dir := float(get_var(actor, "MovementDirection", 0.0))
	var cur_dir := float(get_var(actor, "ActualMovementDirection", 0.0))
	cur_dir = move_toward(cur_dir, dir, maxf(dt, 0.016) * 3.14159)
	set_var(actor, "ActualMovementDirection", wrapf(cur_dir, -180.0, 180.0))

func on_stagger_update(actor, _state_id: String, _dt: float) -> void:
	if not is_instance_valid(actor):
		return
	var v: Vector3 = actor.velocity if "velocity" in actor else Vector3.ZERO
	var dir_idx := 0
	if absf(v.x) > 0.25 or absf(v.z) > 0.25:
		if absf(v.x) > absf(v.z):
			dir_idx = 2 if v.x > 0.0 else 4
		else:
			dir_idx = 0 if v.z <= 0.0 else 6
	set_var(actor, "StaggerDirection", dir_idx)

func on_layers_update(actor, _state_id: String, dt: float) -> void:
	var mode := int(get_var(actor, "WeaponMode", 0))
	var target_w := 1.0 if mode > 0 else 0.0
	var cur_w := float(get_var(actor, "UpperBodyLayerWeight", target_w))
	set_var(actor, "UpperBodyLayerWeight", move_toward(cur_w, target_w, maxf(dt, 0.016) * 5.0))
