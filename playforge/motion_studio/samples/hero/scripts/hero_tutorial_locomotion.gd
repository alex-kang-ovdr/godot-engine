@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript port of GameAssets/Hero/Scripts/tutorial_locomotion.lua
# (01_Locomotion, 02_Interactive3rdPerson, 03_Camera3rdPerson, 04_Mirroring)

var _idle_hold: float = 0.0
var _run_hold: float = 0.0

func _find_skeleton(actor) -> Skeleton3D:
	if not is_instance_valid(actor):
		return null
	var anode := actor as Node
	if anode == null:
		return null
	var skels: Array = anode.find_children("*", "Skeleton3D", true, false)
	return skels[0] as Skeleton3D if not skels.is_empty() else null

func _sync_foot_forward(actor) -> bool:
	var rig := _find_skeleton(actor)
	var actor3 := actor as Node3D
	if is_instance_valid(rig) and is_instance_valid(actor3):
		var l_idx := rig.find_bone("LeftLegCalf")
		var r_idx := rig.find_bone("RightLegCalf")
		if l_idx >= 0 and r_idx >= 0:
			var inv: Transform3D = actor3.global_transform.affine_inverse()
			var l_pos: Vector3 = inv * rig.to_global(rig.get_bone_global_pose(l_idx).origin)
			var r_pos: Vector3 = inv * rig.to_global(rig.get_bone_global_pose(r_idx).origin)
			var right_fwd := (-r_pos.z) > (-l_pos.z)
			set_var(actor, "IsRightFootForward", right_fwd)
			return right_fwd
	return false

func _stick_vector(actor) -> Vector2:
	var sx := float(get_var(actor, "LeftStickX", 0.0))
	var sy := float(get_var(actor, "LeftStickY", 0.0))
	return Vector2(sx, sy)

func on_activate_idle(actor, state_id: String) -> void:
	_idle_hold = 0.0
	_sync_foot_forward(actor)
	log_script(actor, "TutorialLocomotion: Idle active (%s)" % state_id)

func on_idle_update(actor, _state_id: String, dt: float) -> void:
	var stick := _stick_vector(actor)
	var mag := stick.length()
	if mag > 0.5:
		_idle_hold += dt
		var angle := atan2(stick.x, stick.y)
		var dir_idx := int(floor(angle / (PI / 4.0) + 0.5))
		if dir_idx < 0:
			dir_idx += 8
		set_var(actor, "DirectionAnimation", clampi(dir_idx, 0, 7))
		fire_event(actor, "Go")
		log_script(actor, "TutorialLocomotion: stick mag=%.2f dir=%d -> Go" % [mag, dir_idx])

func on_idle_to_run_update(actor, _state_id: String, _dt: float) -> void:
	var stick := _stick_vector(actor)
	if stick.length() < 0.2 and float(actor.get("state_time")) > 0.12:
		fire_event(actor, "Stop")

func on_run_update(actor, _state_id: String, dt: float) -> void:
	_sync_foot_forward(actor)
	var stick := _stick_vector(actor)
	var mag := stick.length()
	var actor_moving: bool = is_instance_valid(actor) and Vector2(actor.velocity.x, actor.velocity.z).length() > 0.25
	if mag < 0.5 and not actor_moving:
		_run_hold += dt
		if _run_hold > 0.12:
			_run_hold = 0.0
			fire_event(actor, "Stop")
			log_script(actor, "TutorialLocomotion: Stick released -> Stop")
	else:
		_run_hold = 0.0
		if mag > 0.5 and stick.y < -0.75:
			fire_event(actor, "Turn180")
			log_script(actor, "TutorialLocomotion: Back input -> Turn180")

func on_run_generate(actor, _state_id: String, _dt: float) -> void:
	_sync_foot_forward(actor)

func on_activate_mirror(actor, state_id: String) -> void:
	set_var(actor, "MirrorEnabled", true)
	log_script(actor, "Mirroring: MirrorEnabled=true (%s)" % state_id)

func on_deactivate_mirror(actor, state_id: String) -> void:
	log_script(actor, "Mirroring: Left %s" % state_id)
