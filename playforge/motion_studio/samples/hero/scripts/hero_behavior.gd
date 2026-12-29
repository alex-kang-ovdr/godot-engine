@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Native GDScript port of Havok Animation Tool 2015.1 Hero Lua scripts
# PLUS full Hero Combat Demo behavior:
#   - Ground attacks (MeleeKick, SwordAttack, SwordExtend) with hit_springs + NM.ActiveBalance pushback + Ragdoll
#   - AirLauncher uppercut -> AirJuggled ragdoll launch + AirAttack chase/juggle + AirSlam spike
#   - 4-direction fallen orientation tracking & pose-matched get-up recovery (Front / Back / Left / Right)

const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")

const COMBAT_STATES := ["MeleeKick", "SwordAttack", "SwordExtend", "AirLauncher", "AirAttack", "AirSlam"]
const SWORD_GROUND_STATES := ["SwordAttack", "SwordExtend"]
const GETUP_DIR_MAP := {
	"Hero_GetUp_Front": 0,
	"Hero_GetUp_Back": 1,
	"Hero_GetUp_Left": 2,
	"Hero_GetUp_Right": 3,
}

var _determinism_step := 0
var _camera_mode := 0 # 0: default, 1: strafe, 2: climbing_ledge
var _docked_param := 0.0
var _leaping_active := false

var _mod_checked := {}
var _swing_hit_done := {}
var _launch_chain_window := {}
static var _pending_impulses := {}
static var _nm_stagger_window := {}

func _aid(actor) -> int:
	return actor.get_instance_id() if is_instance_valid(actor) else 0

func _find_skeleton(actor) -> Skeleton3D:
	if not is_instance_valid(actor):
		return null
	var anode := actor as Node
	if anode == null:
		return null
	var skels: Array = anode.find_children("*", "Skeleton3D", true, false)
	return skels[0] as Skeleton3D if not skels.is_empty() else null

func _find_opponent(actor) -> CharacterBody3D:
	if not is_instance_valid(actor):
		return null
	var parent := (actor as Node).get_parent()
	if parent == null:
		return null
	var actor3 := actor as Node3D
	var best: CharacterBody3D = null
	var best_d := INF
	for ch in parent.get_children():
		if ch != actor and ch is CharacterBody3D and ("state" in ch):
			var d := actor3.global_position.distance_to((ch as Node3D).global_position)
			if d < best_d:
				best_d = d
				best = ch as CharacterBody3D
	return best

func _ensure_modifiers_loaded(actor) -> void:
	var id := _aid(actor)
	if id == 0 or _mod_checked.has(id):
		return
	_mod_checked[id] = true
	if ("nm_stack" in actor) and actor.nm_stack != null and actor.nm_stack.is_empty() and actor.has_method("load_modifier_document"):
		var mp := ProjectSettings.globalize_path("res://Content/Modifiers/Hero.modifiers.json")
		if FileAccess.file_exists(mp):
			var parsed := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(mp))
			if parsed.ok:
				actor.load_modifier_document(parsed.data)

func _get_clip_length(actor, state_id: String) -> float:
	if not is_instance_valid(actor):
		return 1.0
	var ap: AnimationPlayer = (actor as Node).get_node_or_null("AnimationPlayer") as AnimationPlayer
	if is_instance_valid(ap):
		if ap.has_animation(state_id):
			return maxf(0.01, ap.get_animation(state_id).length)
		if state_id == "SwordAttack" and ap.has_animation("SwordAttack0"):
			return maxf(0.01, ap.get_animation("SwordAttack0").length)
		if state_id == "MeleeKick" and ap.has_animation("MeleeKick0"):
			return maxf(0.01, ap.get_animation("MeleeKick0").length)
	return 1.0

func _find_closest_hit_bone(actor, opp: CharacterBody3D, state_id: String) -> String:
	var opp_skel := _find_skeleton(opp)
	var atk_skel := _find_skeleton(actor)
	if not is_instance_valid(opp_skel):
		return "Ribcage"
	var probe_pos: Vector3 = (actor as Node3D).global_position + Vector3.UP * 1.25 - (actor as Node3D).global_basis.z * 0.9
	if is_instance_valid(atk_skel):
		var bone_name := "RightLegFoot" if state_id == "MeleeKick" else "RightArmPalm"
		var bidx := atk_skel.find_bone(bone_name)
		if bidx >= 0:
			probe_pos = atk_skel.to_global(atk_skel.get_bone_global_pose(bidx).origin)
	var best_name := "Ribcage"
	var best_d := INF
	for cand in ["Ribcage", "Spine2", "Pelvis", "Head", "LeftArmUpperarm", "RightArmUpperarm"]:
		var ci := opp_skel.find_bone(cand)
		if ci < 0:
			continue
		var wp := opp_skel.to_global(opp_skel.get_bone_global_pose(ci).origin)
		var d := wp.distance_to(probe_pos)
		if d < best_d:
			best_d = d
			best_name = cand
	return best_name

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

func _classify_fallen_dir(actor) -> int:
	if not ("physical" in actor) or actor.physical == null or not is_instance_valid(actor.physical.anchor):
		return int(get_var(actor, "FallenDir", 0))
	var b: Basis = actor.physical.anchor.global_basis
	var f_ax: Vector3 = actor.physical.face_axis.normalized()
	var r_ax: Vector3 = actor.physical.right_axis.normalized() if ("right_axis" in actor.physical) else Vector3.RIGHT
	var face_y: float = (b * f_ax).y
	var right_y: float = (b * r_ax).y
	if absf(face_y) >= absf(right_y):
		return 1 if face_y > 0.0 else 0
	return 2 if right_y > 0.0 else 3

func _apply_pending_impulse(actor, state_id: String) -> void:
	var id := _aid(actor)
	if not _pending_impulses.has(id):
		return
	var info: Dictionary = _pending_impulses[id]
	if str(info.get("target_state", "")) != state_id:
		return
	if not ("physical" in actor) or actor.physical == null or actor.physical.bodies.is_empty():
		return
	_pending_impulses.erase(id)
	var kind: String = str(info.get("kind", "knockdown"))
	var target_bone: String = str(info.get("hit_bone", "Ribcage"))
	if kind == "nm_push":
		var pdir: Vector3 = info.get("dir", Vector3.FORWARD)
		var pside: Vector3 = info.get("side", Vector3.RIGHT)
		var push_map := {
			"Pelvis": pdir * 50.0 + Vector3.UP * 2.0,
			"Spine2": pdir * 34.0,
			"Ribcage": pdir * 56.0 + pside * 12.0 + Vector3.UP * 5.0,
			"Head": pdir * 12.0,
			"LeftArmUpperarm": pdir * 10.0 + Vector3.UP * 4.0,
			"RightArmUpperarm": pdir * 10.0 + Vector3.UP * 4.0,
			"LeftLegThigh1": pdir * 22.0,
			"RightLegThigh1": pdir * 22.0,
			"LeftLegCalf": pdir * 11.0,
			"RightLegCalf": pdir * 11.0,
		}
		for bk in push_map:
			if actor.physical.bodies.has(bk):
				var rb: RigidBody3D = actor.physical.bodies[bk]
				if is_instance_valid(rb):
					rb.apply_central_impulse(push_map[bk])
		log_script(actor, "Hero: NM active-balance pushback on %s dir=%s" % [target_bone, str(pdir)])
		return
	if kind == "air_launch":
		var launch_v: Vector3 = info.get("vel", Vector3(0.0, 7.6, 0.0))
		var spin_v: Vector3 = info.get("spin", Vector3.ZERO)
		for bk in actor.physical.bodies:
			var rb: RigidBody3D = actor.physical.bodies[bk]
			if is_instance_valid(rb):
				rb.linear_velocity = launch_v
				rb.angular_velocity = spin_v
		log_script(actor, "Hero: AirJuggled launch vel=%s spin=%s" % [str(launch_v), str(spin_v)])
		return
	if kind == "air_slam":
		var slam_v: Vector3 = info.get("vel", Vector3(0.0, -9.8, 0.0))
		var slam_spin: Vector3 = info.get("spin", Vector3.ZERO)
		for bk in actor.physical.bodies:
			var rb: RigidBody3D = actor.physical.bodies[bk]
			if is_instance_valid(rb):
				rb.linear_velocity = slam_v
				rb.angular_velocity = slam_spin
		log_script(actor, "Hero: AirSlam spike vel=%s" % str(slam_v))
		return
	var imp: Vector3 = info.get("vel", Vector3.ZERO)
	for bk in ["Ribcage", "Spine2", "Pelvis", "Head", "LeftArmUpperarm", "RightArmUpperarm"]:
		if actor.physical.bodies.has(bk):
			var rb: RigidBody3D = actor.physical.bodies[bk]
			if is_instance_valid(rb):
				var scale := 1.5 if bk == target_bone else (0.65 if bk in ["Spine2", "Pelvis"] else 0.40)
				rb.apply_central_impulse(imp * scale)
	log_script(actor, "Hero: Ragdoll knockdown impulse on %s %s" % [target_bone, str(imp)])

func _check_combat_hit(actor, state_id: String) -> void:
	if not (state_id in COMBAT_STATES):
		return
	var id := _aid(actor)
	if bool(_swing_hit_done.get(id, false)):
		return
	var u := clampf(float(actor.state_time) / _get_clip_length(actor, state_id), 0.0, 1.0)
	var active := false
	if state_id == "MeleeKick":
		active = u >= 0.28 and u <= 0.58
	elif state_id in SWORD_GROUND_STATES:
		active = u >= 0.20 and u <= 0.48
	elif state_id == "AirLauncher":
		active = u >= 0.26 and u <= 0.58
	elif state_id == "AirAttack":
		active = u >= 0.16 and u <= 0.62
	elif state_id == "AirSlam":
		active = u >= 0.20 and u <= 0.72
	if not active:
		return
	var opp := _find_opponent(actor)
	if not is_instance_valid(opp):
		return
	var opp_st := str(opp.state)
	var actor3 := actor as Node3D
	var opp_pos: Vector3 = opp.global_position
	var opp_has_phys: bool = ("physical" in opp) and opp.physical != null and not opp.physical.bodies.is_empty() and is_instance_valid(opp.physical.anchor)
	if opp_has_phys:
		opp_pos = opp.physical.anchor.global_position
	var delta_3d: Vector3 = opp_pos - actor3.global_position
	var delta_xz := Vector3(delta_3d.x, 0.0, delta_3d.z)
	var horiz_dist := delta_xz.length()
	var fwd := -actor3.global_basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return
	var fwd_n := fwd.normalized()
	var hit_dir := (delta_xz / horiz_dist) if horiz_dist > 0.05 else fwd_n

	if state_id == "AirAttack":
		var opp_py := opp_pos.y
		var opp_airborne := (opp_st in ["AirJuggled", "Falling", "JumpSpot", "RunJump"]) or (opp_st == "Ragdoll" and opp_py >= 0.78)
		if not opp_airborne:
			return
		if delta_3d.length() > 3.20 or absf(delta_3d.y) > 2.60:
			return
		if horiz_dist > 0.25 and fwd_n.dot(hit_dir) < 0.05:
			return
		_swing_hit_done[id] = true
		var hp_a := clampf(float(get_var(opp, "HP", 100.0)) - 14.0, 0.0, 100.0)
		set_var(opp, "HP", hp_a)
		set_var(opp, "JuggleCount", int(get_var(opp, "JuggleCount", 0)) + 1)
		set_var(actor, "AirComboCount", int(get_var(actor, "AirComboCount", 0)) + 1)
		if "active_camera_shake" in actor and not bool(actor.suppress_camera):
			actor.active_camera_shake = 0.36
		if actor is CharacterBody3D:
			(actor as CharacterBody3D).velocity.y = maxf((actor as CharacterBody3D).velocity.y, 2.2)
		if opp_has_phys:
			var jug_spin: Vector3 = actor3.global_basis.x * 1.3 + Vector3.UP * 0.7
			for bk in opp.physical.bodies:
				var rb: RigidBody3D = opp.physical.bodies[bk]
				if is_instance_valid(rb):
					var vy_new := maxf(rb.linear_velocity.y, 0.0) * 0.25 + 5.2
					rb.linear_velocity = Vector3(hit_dir.x * 1.2, vy_new, hit_dir.z * 1.2)
					rb.angular_velocity = jug_spin
		else:
			_pending_impulses[_aid(opp)] = {
				"target_state": "AirJuggled",
				"kind": "air_launch",
				"vel": hit_dir * 1.2 + Vector3.UP * 5.8,
				"spin": actor3.global_basis.x * 1.1,
			}
			fire_event(opp, "LaunchAir")
		log_script(actor, "Hero: AirAttack HIT %s (air_combo=%d, opp_y=%.2f)" % [opp.name, int(get_var(actor, "AirComboCount", 0)), opp_py])
		return

	if state_id == "AirSlam":
		if opp_st == "Ragdoll" and not opp_has_phys:
			return
		if delta_3d.length() > 3.40 or absf(delta_3d.y) > 2.80:
			return
		if horiz_dist > 0.25 and fwd_n.dot(hit_dir) < 0.0:
			return
		_swing_hit_done[id] = true
		var hp_s := clampf(float(get_var(opp, "HP", 100.0)) - 26.0, 0.0, 100.0)
		set_var(opp, "HP", hp_s)
		set_var(actor, "AirComboCount", int(get_var(actor, "AirComboCount", 0)) + 1)
		if "active_camera_shake" in actor and not bool(actor.suppress_camera):
			actor.active_camera_shake = 0.55
		var slam_vel := hit_dir * 3.8 + Vector3.DOWN * 9.8
		var slam_spin: Vector3 = actor3.global_basis.z * 2.8 + actor3.global_basis.x * 2.2
		if opp_has_phys:
			for bk in opp.physical.bodies:
				var rb: RigidBody3D = opp.physical.bodies[bk]
				if is_instance_valid(rb):
					rb.linear_velocity = slam_vel
					rb.angular_velocity = slam_spin
			if opp_st != "Ragdoll":
				fire_event(opp, "SlamDown")
		else:
			_pending_impulses[_aid(opp)] = {
				"target_state": "Ragdoll",
				"kind": "air_slam",
				"vel": slam_vel,
				"spin": slam_spin,
			}
			fire_event(opp, "ImpactRagdoll")
		log_script(actor, "Hero: AirSlam HIT %s slam_vel=%s" % [opp.name, str(slam_vel)])
		return

	# Ground attacks: MeleeKick, SwordAttack, SwordExtend, AirLauncher
	if opp_st in ["Ragdoll", "AirJuggled"]:
		return
	var reach := 1.80 if state_id == "MeleeKick" else (2.65 if state_id == "AirLauncher" else 2.50)
	if horiz_dist < 0.05 or horiz_dist > reach:
		return
	if fwd_n.dot(hit_dir) < (0.15 if state_id == "AirLauncher" else 0.20):
		return
	_swing_hit_done[id] = true
	var local_hit := opp.global_basis.inverse() * (-hit_dir)
	set_var(opp, "HitReactionDir", clampf(rad_to_deg(atan2(local_hit.x, -local_hit.z)), -180.0, 180.0))
	if "active_camera_shake" in actor and not bool(actor.suppress_camera):
		actor.active_camera_shake = 0.42 if state_id == "AirLauncher" else 0.38
	var hit_bone := _find_closest_hit_bone(actor, opp, state_id)
	var opp_staggered := (opp_st in ["HitStaggerLight", "NMStagger"]) or _nm_stagger_window.has(_aid(opp))
	if opp_st != "NMStagger":
		opp.rotation.y = atan2(hit_dir.x, hit_dir.z)
		if "orbit" in opp:
			opp.orbit = opp.rotation.y

	if state_id == "AirLauncher":
		_nm_stagger_window.erase(_aid(opp))
		set_var(actor, "LaunchChainReady", true)
		_launch_chain_window[id] = 0.90
		var hp_l := clampf(float(get_var(opp, "HP", 100.0)) - 20.0, 0.0, 100.0)
		set_var(opp, "HP", hp_l)
		set_var(opp, "JuggleCount", int(get_var(opp, "JuggleCount", 0)) + 1)
		apply_hit_reaction(opp, hit_bone, Vector3.UP * 10.0 + hit_dir * 4.5, 1.2)
		var launch_vel := Vector3.UP * 7.8 + hit_dir * 1.4
		var launch_spin: Vector3 = actor3.global_basis.x * 1.15
		if opp_has_phys:
			for bk in opp.physical.bodies:
				var rb: RigidBody3D = opp.physical.bodies[bk]
				if is_instance_valid(rb):
					rb.linear_velocity = launch_vel
					rb.angular_velocity = launch_spin
		else:
			_pending_impulses[_aid(opp)] = {
				"target_state": "AirJuggled",
				"kind": "air_launch",
				"vel": launch_vel,
				"spin": launch_spin,
			}
		fire_event(opp, "LaunchAir")
		log_script(actor, "Hero: AirLauncher HIT %s -> AirJuggled vel=%s" % [opp.name, str(launch_vel)])
		return

	if state_id == "MeleeKick":
		var hp_k := clampf(float(get_var(opp, "HP", 100.0)) - 16.0, 0.0, 100.0)
		set_var(opp, "HP", hp_k)
		opp.velocity += hit_dir * 4.5
		if "modifier" in opp and is_instance_valid(opp.modifier):
			opp.modifier.impulse(-4.5)
		apply_hit_reaction(opp, hit_bone, hit_dir * 7.5 + Vector3.UP * 1.5, 1.0)
		fire_event(opp, "HitLight")
		log_script(actor, "Hero: MeleeKick HIT Light -> %s bone=%s hp=%.0f" % [opp.name, hit_bone, hp_k])
		return

	# SwordAttack / SwordExtend
	var dmg := 40.0 if state_id == "SwordAttack" else 48.0
	var hp_after := clampf(float(get_var(opp, "HP", 100.0)) - dmg, 0.0, 100.0)
	set_var(opp, "HP", hp_after)
	if state_id == "SwordAttack" and not opp_staggered and hp_after > 45.0:
		_nm_stagger_window[_aid(opp)] = 3.5
		_pending_impulses[_aid(opp)] = {
			"target_state": "NMStagger",
			"kind": "nm_push",
			"dir": hit_dir,
			"side": actor3.global_basis.x,
			"hit_bone": hit_bone,
		}
		fire_event(opp, "HitNMPush")
		log_script(actor, "Hero: SwordAttack HIT #1 NM Pushback -> %s hp=%.0f" % [opp.name, hp_after])
	else:
		_nm_stagger_window.erase(_aid(opp))
		apply_hit_reaction(opp, hit_bone, hit_dir * 11.0 + Vector3.UP * 2.0, 1.3)
		_pending_impulses[_aid(opp)] = {
			"target_state": "Ragdoll",
			"kind": "knockdown",
			"vel": hit_dir * 46.0 + Vector3.UP * 14.0,
			"hit_bone": hit_bone,
		}
		set_var(opp, "HP", 100.0)
		fire_event(opp, "ImpactRagdoll")
		log_script(actor, "Hero: Sword HIT #2 Knockdown Ragdoll -> %s" % opp.name)

func _tick_housekeeping(actor, dt: float) -> void:
	var id := _aid(actor)
	if _nm_stagger_window.has(id):
		var sw := float(_nm_stagger_window[id]) - dt
		if sw <= 0.0:
			_nm_stagger_window.erase(id)
		else:
			_nm_stagger_window[id] = sw
	if _launch_chain_window.has(id):
		var lw := float(_launch_chain_window[id]) - dt
		if lw <= 0.0:
			_launch_chain_window.erase(id)
			set_var(actor, "LaunchChainReady", false)
		else:
			_launch_chain_window[id] = lw

func on_activate(actor, state_id: String) -> void:
	if not is_instance_valid(actor):
		return
	_ensure_modifiers_loaded(actor)
	var id := _aid(actor)
	if state_id in COMBAT_STATES:
		_swing_hit_done[id] = false
	if state_id in ["SwordAttack", "SwordExtend", "AirLauncher"]:
		set_var(actor, "WeaponDrawn", true)
		set_var(actor, "WeaponType", 1)
	elif state_id == "AirAttack":
		set_var(actor, "WeaponDrawn", true)
		set_var(actor, "WeaponType", 1)
		set_var(actor, "Airborne", true)
		if actor is CharacterBody3D:
			var cb := actor as CharacterBody3D
			if bool(get_var(actor, "LaunchChainReady", false)) and cb.is_on_floor():
				cb.velocity.y = 6.6
				set_var(actor, "LaunchChainReady", false)
				_launch_chain_window.erase(id)
			elif cb.is_on_floor():
				cb.velocity.y = 5.4
			else:
				cb.velocity.y = maxf(cb.velocity.y, 2.4)
	elif state_id == "AirSlam":
		set_var(actor, "WeaponDrawn", true)
		set_var(actor, "WeaponType", 1)
		set_var(actor, "Airborne", true)
		if actor is CharacterBody3D:
			(actor as CharacterBody3D).velocity.y = minf((actor as CharacterBody3D).velocity.y, -4.5)
	elif state_id == "AirChase":
		set_var(actor, "WeaponDrawn", true)
		set_var(actor, "WeaponType", 1)
		set_var(actor, "Airborne", true)
		set_var(actor, "LaunchChainReady", false)
		_launch_chain_window.erase(id)
	elif state_id in ["Idle", "IdleSword", "LandStop", "LandRun", "LandHard"]:
		set_var(actor, "Airborne", false)
		if state_id in ["LandStop", "LandRun", "LandHard"]:
			set_var(actor, "AirComboCount", 0)
	elif state_id == "NMStagger":
		set_var(actor, "RagdollSettleTime", 0.0)
	elif state_id == "AirJuggled":
		set_var(actor, "Airborne", true)
		set_var(actor, "RagdollSettleTime", 0.0)
	elif state_id == "Ragdoll":
		set_var(actor, "RagdollSettleTime", 0.0)
		set_var(actor, "FallenDir", _classify_fallen_dir(actor))
	elif state_id == "Recover":
		set_var(actor, "RagdollSettleTime", 0.0)
		set_var(actor, "JuggleCount", 0)
		var chosen := str(actor.last_pose_match_clip) if ("last_pose_match_clip" in actor) else ""
		var dir_idx := int(GETUP_DIR_MAP.get(chosen, _classify_fallen_dir(actor)))
		set_var(actor, "LastGetUpDir", dir_idx)
		set_var(actor, "FallenDir", dir_idx)
		var yaw_deg := rad_to_deg(float(actor.last_pose_match_yaw)) if ("last_pose_match_yaw" in actor and is_finite(float(actor.last_pose_match_yaw))) else rad_to_deg(float(actor.rotation.y))
		log_script(actor, "Hero: 4-Way PoseMatch Recover -> %s (dir=%d, yaw=%.1f deg)" % [chosen, dir_idx, yaw_deg])
	log_script(actor, "onActivate(%s)" % state_id)

func on_pre_update(actor, state_id: String, dt: float) -> void:
	if not is_instance_valid(actor):
		return
	_ensure_modifiers_loaded(actor)
	_tick_housekeeping(actor, dt)
	if state_id in COMBAT_STATES:
		_check_combat_hit(actor, state_id)
	elif state_id == "NMStagger":
		_apply_pending_impulse(actor, state_id)
		var py := 1.0
		if ("physical" in actor) and actor.physical != null and is_instance_valid(actor.physical.anchor):
			py = actor.physical.anchor.global_position.y
		if float(actor.state_time) >= 0.35 and py < 0.55:
			_nm_stagger_window.erase(_aid(actor))
			fire_event(actor, "ImpactRagdoll")
		elif float(actor.state_time) >= 1.15 and py >= 0.65:
			fire_event(actor, "NMRecoverSword" if bool(get_var(actor, "WeaponDrawn", false)) else "NMRecoverIdle")
	elif state_id == "AirJuggled":
		_apply_pending_impulse(actor, state_id)
		if ("physical" in actor) and actor.physical != null and is_instance_valid(actor.physical.anchor):
			var py: float = float(actor.physical.anchor.global_position.y)
			var vy: float = float(actor.physical.anchor.linear_velocity.y)
			if float(actor.state_time) >= 0.40 and py <= 0.62 and vy <= 0.6:
				fire_event(actor, "TouchDown")
	elif state_id == "Ragdoll":
		_apply_pending_impulse(actor, state_id)
		if ("physical" in actor) and actor.physical != null and is_instance_valid(actor.physical.anchor):
			var anc: RigidBody3D = actor.physical.anchor
			set_var(actor, "FallenDir", _classify_fallen_dir(actor))
			var settled := anc.global_position.y < 0.60 and anc.linear_velocity.length() < 0.35 and anc.angular_velocity.length() < 0.55
			var st_time := (float(get_var(actor, "RagdollSettleTime", 0.0)) + dt) if settled else 0.0
			set_var(actor, "RagdollSettleTime", st_time)
			if bool(get_var(actor, "AutoRecover", false)) and st_time >= 0.55:
				fire_event(actor, "Recover")

func on_activate_idle(actor, state_id: String) -> void:
	_ensure_modifiers_loaded(actor)
	set_var(actor, "Airborne", false)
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
	_ensure_modifiers_loaded(actor)
	_swing_hit_done[_aid(actor)] = false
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
