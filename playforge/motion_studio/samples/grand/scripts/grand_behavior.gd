@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Pure MotionStudio Behavior Script for samples/grand (reuses Hero 100-clip library).
# Uses ONLY built-in MotionStudio variables, animation sets/bundles, curves, and
# SkeletonModifier3D torso spring impulses. Zero demo-only systems.
#
# Dispatches via the 5 standard top-level hooks so behavior stays identical across:
#   - History (Maps/History/Grand.json)
#   - Authoring v6 SSOT (Content/Characters/Grand.character.json)
#   - Cooked binary (res://.cooked/Characters/char_grand.character.res)

const MELEE_STATES := ["MeleeKick", "SwordAttack", "SwordExtend"]
const STAMINA_REGEN_STATES := ["Idle", "IdleSword", "LookAround", "Walk", "InCover", "InCoverIdle", "CoverStanding", "CoverStandingIdle"]
const ARCHETYPES := [
	{"name": "StreetBrawler", "bundle": "BaseExploration"},
	{"name": "Bladesman", "bundle": "CombatSword"},
	{"name": "AgileParkour", "bundle": "ParkourTraversal"},
]

const PHASE_STARTUP_END := 0.22
const PHASE_ACTIVE_END := 0.38
const PHASE_CHAIN_END := 0.65

var _last_facing_yaw := 0.0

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
			var right_fwd: bool = (-r_pos.z) > (-l_pos.z)
			set_var(actor, "IsRightFootForward", right_fwd)
			return right_fwd
	var fallback_fwd := fmod(float(actor.state_time), 0.72) >= 0.36
	set_var(actor, "IsRightFootForward", fallback_fwd)
	return fallback_fwd

func _get_clip_length(actor, state_id: String) -> float:
	if not is_instance_valid(actor):
		return 1.0
	var ap: AnimationPlayer = (actor as Node).get_node_or_null("AnimationPlayer") as AnimationPlayer
	if is_instance_valid(ap) and ap.has_animation(state_id):
		return maxf(0.01, ap.get_animation(state_id).length)
	return 1.0

func _update_cancel_phase(actor, state_id: String) -> void:
	if not (state_id in MELEE_STATES):
		if int(get_var(actor, "CancelPhase", 0)) != 0:
			set_var(actor, "CancelPhase", 0)
		return
	var clip_len := _get_clip_length(actor, state_id)
	var u := clampf(float(actor.state_time) / clip_len, 0.0, 1.0)
	var phase := 0
	if u < PHASE_STARTUP_END:
		phase = 0
	elif u < PHASE_ACTIVE_END:
		phase = 1
	elif u < PHASE_CHAIN_END:
		phase = 2
	else:
		phase = 3
	set_var(actor, "CancelPhase", phase)

func _adjust_stamina(actor, delta_val: float) -> void:
	var cur := float(get_var(actor, "Stamina", 100.0))
	set_var(actor, "Stamina", clampf(cur + delta_val, 0.0, 100.0))

func _apply_torso_impulse(actor, amount: float) -> void:
	if is_instance_valid(actor) and "modifier" in actor and is_instance_valid(actor.modifier):
		if actor.modifier.has_method("impulse"):
			actor.modifier.impulse(amount)

func _update_locomotion_vars(actor, state_id: String) -> void:
	var actor3 := actor as CharacterBody3D
	if not is_instance_valid(actor3):
		return
	var hv := Vector2(actor3.velocity.x, actor3.velocity.z)
	var spd := hv.length()
	if spd > 0.05:
		set_var(actor, "WalkSpeed", clampf(spd, 0.0, 8.0))
		var local_v: Vector3 = actor3.global_basis.inverse() * Vector3(hv.x, 0.0, hv.y)
		var deg := rad_to_deg(atan2(local_v.x, -local_v.z))
		set_var(actor, "WalkDirection", clampf(deg, -180.0, 180.0))
	elif state_id in ["Idle", "IdleSword", "LookAround", "InCoverIdle", "CoverStandingIdle"]:
		set_var(actor, "WalkSpeed", 0.0)
	var mode := 0
	if state_id == "RunSprint":
		mode = 3
	elif spd > 3.6:
		mode = 2
	elif spd > 0.35:
		mode = 1
	set_var(actor, "SpeedMode", mode)
	_update_right_foot_forward(actor)

func _apply_archetype(actor, style_idx: int) -> void:
	if not is_instance_valid(actor):
		return
	var idx := posmod(style_idx, ARCHETYPES.size())
	var spec: Dictionary = ARCHETYPES[idx]
	set_var(actor, "ArchetypeStyle", idx)
	if "graph" in actor and actor.graph is Dictionary:
		var bundles: Dictionary = actor.graph.get("animation_bundles", {})
		var bname: String = str(spec.bundle)
		if bundles.has(bname) and actor.has_method("apply_animation_bundle"):
			actor.apply_animation_bundle(bname)
		var sets: Dictionary = actor.graph.get("animation_sets", {})
		var sname: String = str(spec.name)
		if sets.has(sname) and actor.has_method("apply_animation_set"):
			actor.apply_animation_set(sname)
	log_script(actor, "Grand: Archetype -> %s (idx=%d, bundle=%s)" % [spec.name, idx, spec.bundle])

func _try_dock_cover(actor) -> void:
	var actor3 := actor as Node3D
	if not is_instance_valid(actor3):
		return
	var fwd := -actor3.global_basis.z
	var hits := probe_surface_fan(actor, Vector3(0.0, 0.70, 0.0), fwd, 3.0, [-60.0, -30.0, 0.0, 30.0, 60.0])
	if hits.is_empty():
		set_var(actor, "DockingActive", false)
		return
	var best: Dictionary = hits[0]
	var hn: Vector3 = Vector3(best.normal.x, 0.0, best.normal.z)
	if hn.length_squared() < 0.0001:
		set_var(actor, "DockingActive", false)
		return
	hn = hn.normalized()
	var pos := Vector3(best.position.x, actor3.global_position.y, best.position.z) + hn * 0.48
	var yaw := atan2(-hn.x, -hn.z)
	set_dock_target(actor, Transform3D(Basis(Vector3.UP, yaw), pos))
	set_var(actor, "DockingActive", true)
	log_script(actor, "Grand: Cover docked dist=%.2f yaw=%.1f" % [float(best.distance), rad_to_deg(yaw)])

func _try_dock_obstacle(actor, state_id: String) -> void:
	var actor3 := actor as Node3D
	if not is_instance_valid(actor3):
		return
	if state_id == "ClimbUp" and "climb_to" in actor:
		var cto: Vector3 = actor.climb_to
		if cto.y > actor3.global_position.y + 0.35:
			set_dock_target(actor, Transform3D(Basis(Vector3.UP, actor3.rotation.y), cto))
			set_var(actor, "DockingActive", true)
			log_script(actor, "Grand: ClimbUp docked to %s" % str(cto))
			return
	var fwd := -actor3.global_basis.z
	var y_off := 0.85 if state_id == "ClimbUp" else 0.50
	var hits := probe_surface_fan(actor, Vector3(0.0, y_off, 0.0), fwd, 2.5, [-30.0, -15.0, 0.0, 15.0, 30.0])
	if hits.is_empty():
		set_var(actor, "DockingActive", false)
		return
	var best: Dictionary = hits[0]
	var hn: Vector3 = Vector3(best.normal.x, 0.0, best.normal.z)
	if hn.length_squared() < 0.0001:
		set_var(actor, "DockingActive", false)
		return
	hn = hn.normalized()
	var pos := Vector3(best.position.x, actor3.global_position.y, best.position.z) + hn * 0.52
	var yaw := atan2(hn.x, hn.z)
	set_dock_target(actor, Transform3D(Basis(Vector3.UP, yaw), pos))
	set_var(actor, "DockingActive", true)
	log_script(actor, "Grand: %s docked dist=%.2f" % [state_id, float(best.distance)])

func _sync_arm_injury_gain(actor) -> void:
	if not ("physical" in actor) or actor.physical == null or actor.physical.bodies.is_empty():
		return
	if bool(get_var(actor, "RightArmInjured", false)):
		if not is_equal_approx(float(actor.physical.bone_gains.get("RightArmUpperarm", 1.0)), 0.15):
			actor.physical.set_chain_gain("RightArmUpperarm", 0.15)

func on_activate(actor, state_id: String) -> void:
	if not is_instance_valid(actor):
		return
	if state_id == "MeleeKick":
		_adjust_stamina(actor, -10.0)
		_apply_torso_impulse(actor, 2.2)
		set_var(actor, "CancelPhase", 0)
	elif state_id == "SwordAttack":
		set_var(actor, "WeaponDrawn", true)
		set_var(actor, "WeaponType", 1)
		_adjust_stamina(actor, -14.0)
		_apply_torso_impulse(actor, 2.8)
		set_var(actor, "CancelPhase", 0)
	elif state_id == "SwordExtend":
		set_var(actor, "WeaponDrawn", true)
		set_var(actor, "WeaponType", 1)
		_adjust_stamina(actor, -18.0)
		_apply_torso_impulse(actor, 3.4)
		set_var(actor, "CancelPhase", 0)
	elif state_id == "RunDiveRoll":
		_adjust_stamina(actor, -12.0)
		set_var(actor, "CoverCrouched", false)
		set_var(actor, "CancelPhase", 0)
	elif state_id in ["VaultWall", "ClimbUp"]:
		_adjust_stamina(actor, -8.0)
		set_var(actor, "CoverCrouched", false)
		_try_dock_obstacle(actor, state_id)
	elif state_id == "WallPush":
		_apply_torso_impulse(actor, 3.2)
	elif state_id == "SwordDraw":
		set_var(actor, "WeaponDrawn", true)
		set_var(actor, "WeaponType", 1)
	elif state_id == "SwordSheath":
		set_var(actor, "WeaponDrawn", false)
		set_var(actor, "WeaponType", 0)
	elif state_id in ["IntoCover", "InCover", "InCoverIdle", "InCoverWalk"]:
		set_var(actor, "CoverCrouched", true)
		if state_id == "IntoCover":
			_try_dock_cover(actor)
	elif state_id in ["CoverStanding", "CoverStandingIdle", "CoverStandingWalk", "OutOfCover"]:
		set_var(actor, "CoverCrouched", false)
	elif state_id in ["JumpSpot", "RunJump", "Falling"]:
		set_var(actor, "Airborne", true)
	elif state_id == "LandHard":
		set_var(actor, "Airborne", false)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
		_apply_torso_impulse(actor, 4.5)
	elif state_id in ["LandStop", "LandRun"]:
		set_var(actor, "Airborne", false)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
	elif state_id in ["Idle", "IdleSword"]:
		set_var(actor, "CancelPhase", 0)
		set_var(actor, "Airborne", false)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
		_update_right_foot_forward(actor)
	elif state_id == "Ragdoll":
		set_var(actor, "CancelPhase", 0)
		set_var(actor, "Airborne", false)
		set_var(actor, "DockingActive", false)
	log_script(actor, "on_activate(%s)" % state_id)

func on_pre_update(actor, state_id: String, dt: float) -> void:
	if not is_instance_valid(actor):
		return
	_update_locomotion_vars(actor, state_id)
	_update_cancel_phase(actor, state_id)
	if state_id == "RunSprint":
		_adjust_stamina(actor, -14.0 * dt)
	elif state_id in STAMINA_REGEN_STATES:
		_adjust_stamina(actor, 18.0 * dt)
	if state_id == "Falling":
		var ft := float(get_var(actor, "FallTime", 0.0)) + dt
		set_var(actor, "FallTime", ft)
		set_var(actor, "HardLandReady", ft > 0.55)
	elif state_id == "Ragdoll":
		_sync_arm_injury_gain(actor)
	var actor3 := actor as Node3D
	if is_instance_valid(actor3):
		_last_facing_yaw = actor3.rotation.y

func on_generate(actor, state_id: String, _dt: float) -> void:
	if not is_instance_valid(actor):
		return
	_update_cancel_phase(actor, state_id)

func on_handle_event(actor, state_id: String, event_name: String) -> bool:
	if not is_instance_valid(actor):
		return false
	match event_name:
		"WeaponToggle":
			var drawn := not bool(get_var(actor, "WeaponDrawn", false))
			set_var(actor, "WeaponDrawn", drawn)
			set_var(actor, "WeaponType", 1 if drawn else 0)
			log_script(actor, "Grand: WeaponToggle -> drawn=%s (%s)" % [str(drawn), state_id])
			return true
		"CycleArchetype":
			var next_idx := (int(get_var(actor, "ArchetypeStyle", 0)) + 1) % ARCHETYPES.size()
			_apply_archetype(actor, next_idx)
			return true
		"ToggleArmInjury":
			var injured := not bool(get_var(actor, "RightArmInjured", false))
			set_var(actor, "RightArmInjured", injured)
			if injured:
				_sync_arm_injury_gain(actor)
			elif ("physical" in actor) and actor.physical != null and actor.physical.bone_gains.has("RightArmUpperarm"):
				actor.physical.clear_bone_gains()
			log_script(actor, "Grand: ToggleArmInjury -> injured=%s (%s)" % [str(injured), state_id])
			return true
		"ToggleCover":
			var crouched := not bool(get_var(actor, "CoverCrouched", true))
			set_var(actor, "CoverCrouched", crouched)
			log_script(actor, "Grand: ToggleCover -> crouched=%s" % str(crouched))
			return true
		"LightAttack", "HeavyAttack":
			var dir_idx := (int(get_var(actor, "AttackDirection", 0)) + 1) % 4
			set_var(actor, "AttackDirection", dir_idx)
			log_script(actor, "Grand: %s dir=%d (%s)" % [event_name, dir_idx, state_id])
			return true
		"ChainExtend":
			var step_idx := (int(get_var(actor, "ComboStep", 0)) + 1) % 3
			set_var(actor, "ComboStep", step_idx)
			log_script(actor, "Grand: ChainExtend combo=%d (%s)" % [step_idx, state_id])
			return true
	return false

func on_deactivate(actor, state_id: String) -> void:
	if not is_instance_valid(actor):
		return
	if state_id == "Falling":
		set_var(actor, "Airborne", false)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
	elif state_id in MELEE_STATES:
		set_var(actor, "CancelPhase", 0)
	if state_id in ["IntoCover", "VaultWall", "ClimbUp"]:
		clear_dock_target(actor)
		set_var(actor, "DockingActive", false)
