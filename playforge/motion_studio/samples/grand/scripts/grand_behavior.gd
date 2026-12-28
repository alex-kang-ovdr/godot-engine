@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Grand Demo Behavior Script — Pure MotionStudio + NM Extension (no demo-only addon edits).
# Features:
#   - Back-to-wall cover docking (probe_surface_fan + orbit lock so character stays outward-facing)
#   - Sword hit #1 triggers NM.ActiveBalance physical pushback (NMStagger), hit #2 collapses into ALS Ragdoll
#   - Overhead lift, carry (Hand IK + damped Pelvis/Ribcage tracking), and parabolic throw into LowVaultBarrier
#   - Auto-loads Grand.modifiers.json on History presets (Grand.json) so NM.ActiveBalance + NM.PoweredDrive + NM.Protect always run

const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")

const MELEE_STATES := ["MeleeKick", "SwordAttack", "SwordExtend", "WallPush"]
const SWORD_ATTACK_STATES := ["SwordAttack", "SwordExtend"]
const COVER_STATES := ["IntoCover", "InCover", "InCoverIdle", "InCoverWalk", "CoverStanding", "CoverStandingIdle", "CoverStandingWalk"]
const STAMINA_REGEN_STATES := ["Idle", "IdleSword", "LookAround", "Walk", "InCover", "InCoverIdle", "CoverStanding", "CoverStandingIdle"]
const CARRY_STATES := ["PickupBody", "CarryIdle", "CarryWalk", "ThrowBody"]
const ARCHETYPES := [
	{"name": "StreetBrawler", "bundle": "BaseExploration"},
	{"name": "Bladesman", "bundle": "CombatSword"},
	{"name": "AgileParkour", "bundle": "ParkourTraversal"},
]

const PHASE_STARTUP_END := 0.22
const PHASE_ACTIVE_END := 0.38
const PHASE_CHAIN_END := 0.65

# Per-actor runtime state keyed by actor.get_instance_id(); cross-actor dicts are static so separate instances communicate.
var _mod_checked := {}
var _cover_yaw := {}
var _swing_hit_done := {}
static var _pending_impulses := {}
var _carrying := {}           # carrier_id -> victim_actor
var _carry_thrown := {}       # carrier_id -> bool
static var _carry_exceptions := {}   # victim_id -> {"carrier": Node3D, "timer": float}
static var _thrown_lock := {}        # victim_id -> float (remaining seconds before recovery allowed)
static var _nm_stagger_window := {}  # victim_id -> float (remaining seconds where next sword hit collapses into Ragdoll)
var _mantle_ledge := {}       # actor_id -> {"edge": Vector3, "inward": Vector3, "right": Vector3, "top_y": float}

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
	for ch in parent.get_children():
		if ch != actor and ch is CharacterBody3D and ("state" in ch):
			return ch as CharacterBody3D
	return null

func _find_stage_node(actor, node_name: String) -> Node3D:
	if not is_instance_valid(actor):
		return null
	var parent := (actor as Node).get_parent()
	if parent == null:
		return null
	var course := parent.get_node_or_null("GrandCourse")
	if course == null:
		return null
	return course.get_node_or_null(node_name) as Node3D

func _ensure_modifiers_loaded(actor) -> void:
	var id := _aid(actor)
	if id == 0 or _mod_checked.has(id):
		return
	_mod_checked[id] = true
	if ("nm_stack" in actor) and actor.nm_stack != null and actor.nm_stack.is_empty() and actor.has_method("load_modifier_document"):
		var mp := ProjectSettings.globalize_path("res://Content/Modifiers/Grand.modifiers.json")
		if FileAccess.file_exists(mp):
			var parsed := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(mp))
			if parsed.ok:
				actor.load_modifier_document(parsed.data)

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
	elif state_id in ["Idle", "IdleSword", "LookAround", "InCoverIdle", "CoverStandingIdle", "CarryIdle"]:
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
	var hits := probe_surface_fan(actor, Vector3(0.0, 0.70, 0.0), fwd, 3.5, [-90.0, -60.0, -30.0, 0.0, 30.0, 60.0, 90.0])
	if hits.is_empty():
		var wall := _find_stage_node(actor, "CoverWall")
		if is_instance_valid(wall):
			var to_w := wall.global_position - actor3.global_position
			to_w.y = 0.0
			if to_w.length() > 0.05 and to_w.length() < 4.5:
				hits = probe_surface_fan(actor, Vector3(0.0, 0.70, 0.0), to_w.normalized(), 4.5, [-15.0, 0.0, 15.0])
	if hits.is_empty():
		set_var(actor, "DockingActive", false)
		return
	var best: Dictionary = hits[0]
	var hn := Vector3(best.normal.x, 0.0, best.normal.z)
	if hn.length_squared() < 0.0001:
		set_var(actor, "DockingActive", false)
		return
	hn = hn.normalized()
	var pos := Vector3(best.position.x, actor3.global_position.y, best.position.z) + hn * 0.44
	# Back-to-wall cover: character chest (-Z) faces outward along hn; back (+Z) rests flush against wall.
	var yaw := atan2(-hn.x, -hn.z)
	set_dock_target(actor, Transform3D(Basis(Vector3.UP, yaw), pos))
	_cover_yaw[_aid(actor)] = yaw
	if "orbit" in actor:
		actor.orbit = yaw
	if "heading" in actor:
		actor.heading = yaw
	if "face_view" in actor:
		actor.face_view = true
	set_var(actor, "DockingActive", true)
	log_script(actor, "Grand: Cover back-to-wall docked dist=%.2f yaw=%.1f" % [float(best.distance), rad_to_deg(yaw)])

func _try_dock_obstacle(actor, state_id: String) -> void:
	var actor3 := actor as Node3D
	if not is_instance_valid(actor3):
		return
	var fwd := -actor3.global_basis.z
	var y_off := 0.85 if state_id == "ClimbUp" else 0.50
	# ALS 2-step MantleCheck: (1) forward wall ray fan, (2) downward ledge-top probe
	var hits := probe_surface_fan(actor, Vector3(0.0, y_off, 0.0), fwd, 2.8, [-30.0, -15.0, 0.0, 15.0, 30.0])
	if not hits.is_empty():
		var best: Dictionary = hits[0]
		var hn := Vector3(best.normal.x, 0.0, best.normal.z)
		if hn.length_squared() > 0.0001:
			hn = hn.normalized()
			var space := actor3.get_world_3d().direct_space_state
			var down_xy: Vector3 = best.position - hn * 0.24
			var d_from := Vector3(down_xy.x, actor3.global_position.y + 2.45, down_xy.z)
			var d_to := Vector3(down_xy.x, actor3.global_position.y - 0.1, down_xy.z)
			var rq := PhysicsRayQueryParameters3D.create(d_from, d_to, 1, [actor3.get_rid()])
			var dhit := space.intersect_ray(rq)
			if not dhit.is_empty() and dhit.normal.y >= 0.7:
				var top_pos := Vector3(dhit.position.x, dhit.position.y, dhit.position.z)
				var face_yaw := atan2(hn.x, hn.z)
				set_dock_target(actor, Transform3D(Basis(Vector3.UP, face_yaw), top_pos))
				_mantle_ledge[_aid(actor)] = {
					"edge": Vector3(best.position.x, dhit.position.y, best.position.z),
					"inward": -hn,
					"right": Vector3.UP.cross(hn).normalized(),
					"top_y": float(dhit.position.y),
				}
				set_var(actor, "DockingActive", true)
				log_script(actor, "Grand: ALS %s docked onto ledge top y=%.2f dist=%.2f" % [state_id, top_pos.y, float(best.distance)])
				return
			var fallback_pos := Vector3(best.position.x, actor3.global_position.y, best.position.z) + hn * 0.52
			var fallback_yaw := atan2(hn.x, hn.z)
			set_dock_target(actor, Transform3D(Basis(Vector3.UP, fallback_yaw), fallback_pos))
			set_var(actor, "DockingActive", true)
			log_script(actor, "Grand: %s docked face fallback dist=%.2f" % [state_id, float(best.distance)])
			return
	if state_id == "ClimbUp" and "climb_to" in actor:
		var cto: Vector3 = actor.climb_to
		if cto.y > actor3.global_position.y + 0.35:
			set_dock_target(actor, Transform3D(Basis(Vector3.UP, actor3.rotation.y), cto))
			set_var(actor, "DockingActive", true)
			log_script(actor, "Grand: ClimbUp docked to %s" % str(cto))
			return
	set_var(actor, "DockingActive", false)

func _sync_arm_injury_gain(actor) -> void:
	if not ("physical" in actor) or actor.physical == null or actor.physical.bodies.is_empty():
		return
	if bool(get_var(actor, "RightArmInjured", false)):
		if not is_equal_approx(float(actor.physical.bone_gains.get("RightArmUpperarm", 1.0)), 0.15):
			actor.physical.set_chain_gain("RightArmUpperarm", 0.15)

func _compute_attack_direction(actor) -> int:
	var opp := _find_opponent(actor)
	if not is_instance_valid(opp):
		return 0
	var actor3 := actor as Node3D
	var to_opp := opp.global_position - actor3.global_position
	to_opp.y = 0.0
	if to_opp.length() < 0.05:
		return 0
	var loc: Vector3 = actor3.global_basis.inverse() * to_opp.normalized()
	var rel_deg := rad_to_deg(atan2(loc.x, -loc.z))
	if absf(rel_deg) <= 50.0:
		return 0
	elif rel_deg > 50.0 and rel_deg <= 135.0:
		return 1
	elif rel_deg < -50.0 and rel_deg >= -135.0:
		return 3
	return 2

func _find_closest_hit_bone(attacker, opp, state_id: String) -> String:
	var a_skel := _find_skeleton(attacker)
	var v_skel := _find_skeleton(opp)
	var opp3 := opp as Node3D
	var opp_torso: Vector3 = opp3.global_position + Vector3.UP * 1.0
	var strike_pos: Vector3 = opp3.global_position + Vector3.UP * 1.15
	if is_instance_valid(a_skel):
		if state_id == "MeleeKick":
			var best_fdist := INF
			for fname in ["LeftLegFoot", "RightLegFoot"]:
				var fidx := a_skel.find_bone(fname)
				if fidx >= 0:
					var fpos := a_skel.to_global(a_skel.get_bone_global_pose(fidx).origin)
					var fd := fpos.distance_to(opp_torso)
					if fd < best_fdist:
						best_fdist = fd
						strike_pos = fpos
		else:
			var sidx := a_skel.find_bone("RightArmPalm")
			if sidx >= 0:
				strike_pos = a_skel.to_global(a_skel.get_bone_global_pose(sidx).origin)
	var best_bone := "Ribcage"
	var best_dist := INF
	if is_instance_valid(v_skel):
		for cand in ["Head", "Ribcage", "Spine2", "LeftArmUpperarm", "RightArmUpperarm"]:
			var bi := v_skel.find_bone(cand)
			if bi < 0:
				continue
			var bpos: Vector3 = v_skel.to_global(v_skel.get_bone_global_pose(bi).origin)
			var d := bpos.distance_to(strike_pos)
			if d < best_dist:
				best_dist = d
				best_bone = cand
	return best_bone

func _apply_pending_ragdoll_impulse(actor, state_id: String) -> void:
	var id := _aid(actor)
	if not _pending_impulses.has(id):
		return
	if not ("physical" in actor) or actor.physical == null or actor.physical.bodies.is_empty():
		return
	var info: Dictionary = _pending_impulses[id]
	if str(info.get("target_state", state_id)) != state_id:
		return
	_pending_impulses.erase(id)
	var hit_bone: String = str(info.get("hit_bone", "Ribcage"))
	var target_bone: String = hit_bone if actor.physical.bodies.has(hit_bone) else "Ribcage"
	if str(info.get("kind", "knockdown")) == "nm_push":
		var pdir: Vector3 = info.get("dir", Vector3.LEFT)
		var pside: Vector3 = info.get("side", Vector3.FORWARD)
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
		log_script(actor, "Grand: NM active-balance pushback on %s dir=%s" % [target_bone, str(pdir)])
		return
	var imp: Vector3 = info.get("vel", Vector3.ZERO)
	for bk in ["Ribcage", "Spine2", "Pelvis", "Head", "LeftArmUpperarm", "RightArmUpperarm"]:
		if actor.physical.bodies.has(bk):
			var rb: RigidBody3D = actor.physical.bodies[bk]
			if is_instance_valid(rb):
				var scale := 1.5 if bk == target_bone else (0.65 if bk in ["Spine2", "Pelvis"] else 0.40)
				rb.apply_central_impulse(imp * scale)
	var injure_bone: String = str(info.get("injure_bone", "RightArmUpperarm"))
	if bool(info.get("arm_injury", false)):
		set_var(actor, "RightArmInjured", injure_bone == "RightArmUpperarm")
		actor.physical.set_chain_gain(injure_bone, 0.15)
	log_script(actor, "Grand: Euphoria hit impulse on %s %s" % [target_bone, str(imp)])

func _tick_mantle_hand_ik(actor, state_id: String) -> void:
	if bool(get_var(actor, "CarryingBody", false)):
		return
	var ledge: Dictionary = _mantle_ledge.get(_aid(actor), {})
	if ledge.is_empty():
		set_var(actor, "HandIkOn", false)
		set_var(actor, "HandIkWeight", 0.0)
		return
	var rig := _find_skeleton(actor)
	if not is_instance_valid(rig):
		return
	var l_idx := rig.find_bone("LeftArmPalm")
	var r_idx := rig.find_bone("RightArmPalm")
	if l_idx < 0 or r_idx < 0:
		return
	var u := clampf(float(actor.state_time) / _get_clip_length(actor, state_id), 0.0, 1.0)
	var l_w := 0.0
	var r_w := 0.0
	if state_id == "VaultWall":
		l_w = 0.92 * smoothstep(0.16, 0.23, u) * (1.0 - smoothstep(0.50, 0.60, u))
		r_w = 0.0
	elif state_id == "ClimbUp":
		l_w = 0.95 * smoothstep(0.16, 0.23, u) * (1.0 - smoothstep(0.66, 0.74, u))
		r_w = 0.95 * smoothstep(0.16, 0.23, u) * (1.0 - smoothstep(0.43, 0.50, u))
	if maxf(l_w, r_w) <= 0.01:
		set_var(actor, "HandIkOn", false)
		set_var(actor, "HandIkWeight", 0.0)
		return
	var cur_l: Vector3 = rig.get_bone_global_pose(l_idx).origin
	var cur_r: Vector3 = rig.get_bone_global_pose(r_idx).origin
	var edge: Vector3 = ledge["edge"]
	var inward: Vector3 = ledge["inward"]
	var right_v: Vector3 = ledge["right"]
	var l_goal_w: Vector3 = edge + inward * 0.06 - right_v * 0.18 + Vector3.UP * 0.045
	var r_goal_w: Vector3 = edge + inward * 0.06 + right_v * 0.18 + Vector3.UP * 0.045
	var l_tgt: Vector3 = cur_l.lerp(rig.to_local(l_goal_w), l_w) if l_w > 0.01 else cur_l
	var r_tgt: Vector3 = cur_r.lerp(rig.to_local(r_goal_w), r_w) if r_w > 0.01 else cur_r
	set_var(actor, "HandIkOn", true)
	set_var(actor, "HandIkWeight", 1.0)
	set_var(actor, "LeftHandTargetX", clampf(l_tgt.x, -2.0, 2.0))
	set_var(actor, "LeftHandTargetY", clampf(l_tgt.y, -1.0, 3.0))
	set_var(actor, "LeftHandTargetZ", clampf(l_tgt.z, -2.0, 2.0))
	set_var(actor, "RightHandTargetX", clampf(r_tgt.x, -2.0, 2.0))
	set_var(actor, "RightHandTargetY", clampf(r_tgt.y, -1.0, 3.0))
	set_var(actor, "RightHandTargetZ", clampf(r_tgt.z, -2.0, 2.0))

func _check_melee_hit(actor, state_id: String) -> void:
	if not (state_id in MELEE_STATES):
		return
	var id := _aid(actor)
	if bool(_swing_hit_done.get(id, false)):
		return
	var phase := int(get_var(actor, "CancelPhase", 0))
	if state_id == "WallPush":
		var u := clampf(float(actor.state_time) / _get_clip_length(actor, state_id), 0.0, 1.0)
		if u < 0.20 or u > 0.50:
			return
	elif phase != 1:
		return
	elif state_id == "MeleeKick":
		var ku := clampf(float(actor.state_time) / _get_clip_length(actor, state_id), 0.0, 1.0)
		if ku < 0.30:
			return
	var opp := _find_opponent(actor)
	if not is_instance_valid(opp):
		return
	if str(opp.state) == "Ragdoll" or str(opp.state) == "RunDiveRoll" or bool(get_var(opp, "IsBeingCarried", false)):
		return
	var actor3 := actor as Node3D
	var to_opp := opp.global_position - actor3.global_position
	to_opp.y = 0.0
	var dist := to_opp.length()
	var reach := 2.35 if state_id in SWORD_ATTACK_STATES else 1.60
	if dist < 0.05 or dist > reach:
		return
	var hit_dir := to_opp / dist
	var fwd := -actor3.global_basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return
	if fwd.normalized().dot(hit_dir) < 0.25:
		return
	_swing_hit_done[id] = true
	var opp_st := str(opp.state)
	var dmg := 40.0 if state_id in SWORD_ATTACK_STATES else 16.0
	var hp_after := clampf(float(get_var(opp, "HP", 100.0)) - dmg, 0.0, 100.0)
	set_var(opp, "HP", hp_after)
	var local_hit := opp.global_basis.inverse() * (-hit_dir)
	set_var(opp, "HitReactionDir", clampf(rad_to_deg(atan2(local_hit.x, -local_hit.z)), -180.0, 180.0))
	if "active_camera_shake" in actor and not bool(actor.suppress_camera):
		actor.active_camera_shake = 0.40
	var opp_staggered := (opp_st in ["HitStaggerLight", "HitStaggerHeavy", "NMStagger"]) or _nm_stagger_window.has(_aid(opp))
	if opp_st != "NMStagger":
		opp.rotation.y = atan2(hit_dir.x, hit_dir.z)
		if "orbit" in opp:
			opp.orbit = opp.rotation.y
	var hit_bone := _find_closest_hit_bone(actor, opp, state_id)
	var injure_bone := "LeftArmUpperarm" if "Left" in hit_bone else "RightArmUpperarm"
	if state_id in ["MeleeKick", "WallPush"] and hp_after > 45.0 and not opp_staggered:
		opp.velocity += hit_dir * 4.5
		if "modifier" in opp and is_instance_valid(opp.modifier):
			opp.modifier.impulse(-4.5)
		apply_hit_reaction(opp, hit_bone, hit_dir * 7.5 + Vector3.UP * 1.5, 1.0)
		fire_event(opp, "HitLight")
		log_script(actor, "Grand: HIT Light (%s -> %s bone=%s hp=%.0f)" % [state_id, opp.name, hit_bone, hp_after])
	elif state_id in SWORD_ATTACK_STATES and hp_after > 45.0 and not opp_staggered:
		_nm_stagger_window[_aid(opp)] = 3.5
		_pending_impulses[_aid(opp)] = {
			"target_state": "NMStagger",
			"kind": "nm_push",
			"dir": hit_dir,
			"side": actor3.global_basis.x,
			"hit_bone": hit_bone,
		}
		fire_event(opp, "HitNMPush")
		log_script(actor, "Grand: HIT NM Pushback (%s -> %s bone=%s hp=%.0f)" % [state_id, opp.name, hit_bone, hp_after])
	else:
		_nm_stagger_window.erase(_aid(opp))
		apply_hit_reaction(opp, hit_bone, hit_dir * 11.0 + Vector3.UP * 2.0, 1.3)
		_pending_impulses[_aid(opp)] = {
			"target_state": "Ragdoll",
			"kind": "knockdown",
			"vel": hit_dir * 46.0 + Vector3.UP * 14.0,
			"hit_bone": hit_bone,
			"injure_bone": injure_bone,
			"arm_injury": true,
		}
		set_var(opp, "HP", 100.0)
		fire_event(opp, "ImpactRagdoll")
		log_script(actor, "Grand: HIT Knockdown Ragdoll (%s -> %s bone=%s)" % [state_id, opp.name, hit_bone])

func _begin_overhead_pickup(actor) -> void:
	var id := _aid(actor)
	var opp := _find_opponent(actor)
	if not is_instance_valid(opp):
		return
	if str(opp.state) != "Ragdoll" or opp.physical == null or opp.physical.bodies.is_empty():
		return
	var dist := Vector2(opp.global_position.x - actor.global_position.x, opp.global_position.z - actor.global_position.z).length()
	if dist > 2.6:
		return
	_carrying[id] = opp
	_carry_thrown[id] = false
	set_var(actor, "CarryingBody", true)
	set_var(actor, "WeaponDrawn", false)
	set_var(actor, "WeaponType", 0)
	set_var(opp, "IsBeingCarried", true)
	var victim_id := _aid(opp)
	_carry_exceptions.erase(victim_id)
	for bk in opp.physical.bodies:
		var rb: RigidBody3D = opp.physical.bodies[bk]
		if is_instance_valid(rb):
			rb.add_collision_exception_with(actor)
	log_script(actor, "Grand: PickupBody overhead started (%s)" % opp.name)

func _release_carried_body(actor, throw_now: bool) -> void:
	var id := _aid(actor)
	if not _carrying.has(id):
		set_var(actor, "CarryingBody", false)
		set_var(actor, "HandIkOn", false)
		set_var(actor, "HandIkWeight", 0.0)
		return
	var opp: CharacterBody3D = _carrying[id]
	_carrying.erase(id)
	set_var(actor, "CarryingBody", false)
	set_var(actor, "HandIkOn", false)
	set_var(actor, "HandIkWeight", 0.0)
	if not is_instance_valid(opp):
		return
	var vid := _aid(opp)
	set_var(opp, "IsBeingCarried", false)
	if opp.physical == null or opp.physical.bodies.is_empty():
		return
	if throw_now:
		var actor3 := actor as Node3D
		var fwd: Vector3 = -actor3.global_basis.z
		fwd.y = 0.0
		var launch_dir: Vector3 = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD
		var wall := _find_stage_node(actor, "LowVaultBarrier")
		if is_instance_valid(wall):
			var to_w: Vector3 = wall.global_position - actor3.global_position
			to_w.y = 0.0
			if to_w.length() > 0.3 and to_w.length() < 6.8 and launch_dir.dot(to_w.normalized()) > 0.35:
				launch_dir = to_w.normalized()
		var launch_v: Vector3 = launch_dir * 8.4 + Vector3.UP * 4.8
		var tumble: Vector3 = actor3.global_basis.x * 4.2
		for bk in opp.physical.bodies:
			var rb: RigidBody3D = opp.physical.bodies[bk]
			if is_instance_valid(rb):
				rb.linear_velocity = launch_v
				rb.angular_velocity = tumble
		_thrown_lock[vid] = 1.8
		log_script(actor, "Grand: THROW body toward vault wall vel=%s" % str(launch_v))
	_carry_exceptions[vid] = {"carrier": actor, "timer": 0.25}

func _step_overhead_carry(actor, state_id: String) -> void:
	var id := _aid(actor)
	if not _carrying.has(id):
		return
	var opp: CharacterBody3D = _carrying[id]
	if not is_instance_valid(opp) or str(opp.state) != "Ragdoll" or opp.physical == null or opp.physical.bodies.is_empty():
		_release_carried_body(actor, false)
		return
	var actor3 := actor as CharacterBody3D
	var rig := _find_skeleton(actor)
	if state_id == "ThrowBody":
		# Let Mixamo-reference OverheadThrow animation drive arms cleanly without Hand IK override
		set_var(actor, "HandIkOn", false)
		set_var(actor, "HandIkWeight", 0.0)
		var u := clampf(float(actor.state_time) / _get_clip_length(actor, state_id), 0.0, 1.0)
		if u >= 0.54 and not bool(_carry_thrown.get(id, false)):
			_carry_thrown[id] = true
			_release_carried_body(actor, true)
			return
		var l_goal: Vector3 = actor3.global_position + Vector3.UP * 2.15 - actor3.global_basis.x * 0.24
		var r_goal: Vector3 = actor3.global_position + Vector3.UP * 2.15 + actor3.global_basis.x * 0.24
		if is_instance_valid(rig):
			var li := rig.find_bone("LeftArmPalm")
			var ri := rig.find_bone("RightArmPalm")
			if li >= 0 and ri >= 0:
				l_goal = rig.to_global(rig.get_bone_global_pose(li).origin) + Vector3.UP * 0.14
				r_goal = rig.to_global(rig.get_bone_global_pose(ri).origin) + Vector3.UP * 0.14
		if opp.physical.bodies.has("Pelvis"):
			var prb: RigidBody3D = opp.physical.bodies["Pelvis"]
			if is_instance_valid(prb):
				prb.linear_velocity = actor3.velocity + (l_goal - prb.global_position).limit_length(1.8) * 18.0 + Vector3.UP * 0.6
				prb.angular_velocity *= 0.78
		if opp.physical.bodies.has("Ribcage"):
			var rrb: RigidBody3D = opp.physical.bodies["Ribcage"]
			if is_instance_valid(rrb):
				rrb.linear_velocity = actor3.velocity + (r_goal - rrb.global_position).limit_length(1.8) * 18.0 + Vector3.UP * 0.6
				rrb.angular_velocity *= 0.78
		return
	var lift_t := 1.0
	if state_id == "PickupBody":
		lift_t = clampf(float(actor.state_time) / 0.55, 0.0, 1.0)
	var s := smoothstep(0.0, 1.0, lift_t)
	var fwd: Vector3 = -actor3.global_basis.z
	var overhead_center: Vector3 = actor3.global_position + Vector3.UP * lerpf(0.75, 2.22, s) + fwd * lerpf(0.45, 0.10, s)
	var side: Vector3 = actor3.global_basis.x
	var pelvis_goal: Vector3 = overhead_center - side * 0.24
	var rib_goal: Vector3 = overhead_center + side * 0.24
	if opp.physical.bodies.has("Pelvis"):
		var prb: RigidBody3D = opp.physical.bodies["Pelvis"]
		if is_instance_valid(prb):
			prb.linear_velocity = actor3.velocity + (pelvis_goal - prb.global_position).limit_length(1.6) * 14.0 + Vector3.UP * 0.8
			prb.angular_velocity *= 0.80
	if opp.physical.bodies.has("Ribcage"):
		var rrb: RigidBody3D = opp.physical.bodies["Ribcage"]
		if is_instance_valid(rrb):
			rrb.linear_velocity = actor3.velocity + (rib_goal - rrb.global_position).limit_length(1.6) * 14.0 + Vector3.UP * 0.8
			rrb.angular_velocity *= 0.80
	if is_instance_valid(rig):
		var l_loc := rig.to_local(pelvis_goal - Vector3.UP * 0.14)
		var r_loc := rig.to_local(rib_goal - Vector3.UP * 0.14)
		set_var(actor, "HandIkOn", true)
		set_var(actor, "HandIkWeight", lerpf(0.35, 1.0, s))
		set_var(actor, "LeftHandTargetX", clampf(l_loc.x, -2.0, 2.0))
		set_var(actor, "LeftHandTargetY", clampf(l_loc.y, -1.0, 3.0))
		set_var(actor, "LeftHandTargetZ", clampf(l_loc.z, -2.0, 2.0))
		set_var(actor, "RightHandTargetX", clampf(r_loc.x, -2.0, 2.0))
		set_var(actor, "RightHandTargetY", clampf(r_loc.y, -1.0, 3.0))
		set_var(actor, "RightHandTargetZ", clampf(r_loc.z, -2.0, 2.0))

func _tick_housekeeping(actor, dt: float) -> void:
	var id := _aid(actor)
	if _nm_stagger_window.has(id):
		var sw := float(_nm_stagger_window[id]) - dt
		if sw <= 0.0:
			_nm_stagger_window.erase(id)
		else:
			_nm_stagger_window[id] = sw
	if _thrown_lock.has(id):
		var rem := float(_thrown_lock[id]) - dt
		if rem <= 0.0:
			_thrown_lock.erase(id)
		else:
			_thrown_lock[id] = rem
	if _carry_exceptions.has(id):
		var entry: Dictionary = _carry_exceptions[id]
		var rem := float(entry.get("timer", 0.0)) - dt
		if rem <= 0.0:
			var carrier: Node3D = entry.get("carrier", null)
			if is_instance_valid(carrier) and ("physical" in actor) and actor.physical != null:
				for bk in actor.physical.bodies:
					var rb: RigidBody3D = actor.physical.bodies[bk]
					if is_instance_valid(rb):
						rb.remove_collision_exception_with(carrier)
			_carry_exceptions.erase(id)
		else:
			entry["timer"] = rem

func on_activate(actor, state_id: String) -> void:
	if not is_instance_valid(actor):
		return
	_ensure_modifiers_loaded(actor)
	var id := _aid(actor)
	if state_id in MELEE_STATES:
		_swing_hit_done[id] = false
	if state_id == "MeleeKick":
		set_var(actor, "AttackDirection", _compute_attack_direction(actor))
		_adjust_stamina(actor, -10.0)
		_apply_torso_impulse(actor, 2.2)
		set_var(actor, "CancelPhase", 0)
	elif state_id == "SwordAttack":
		set_var(actor, "AttackDirection", _compute_attack_direction(actor))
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
	elif state_id == "PickupBody":
		_begin_overhead_pickup(actor)
	elif state_id == "SwordDraw":
		set_var(actor, "WeaponDrawn", true)
		set_var(actor, "WeaponType", 1)
	elif state_id == "SwordSheath":
		set_var(actor, "WeaponDrawn", false)
		set_var(actor, "WeaponType", 0)
	elif state_id in COVER_STATES:
		set_var(actor, "CoverCrouched", state_id in ["IntoCover", "InCover", "InCoverIdle", "InCoverWalk"])
		if state_id == "IntoCover":
			_try_dock_cover(actor)
	elif state_id in ["OutOfCover"]:
		set_var(actor, "CoverCrouched", false)
		_cover_yaw.erase(id)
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
	elif state_id == "NMStagger":
		set_var(actor, "CancelPhase", 0)
		set_var(actor, "Airborne", false)
		set_var(actor, "DockingActive", false)
		if _carrying.has(id):
			_release_carried_body(actor, false)
	elif state_id == "Ragdoll":
		set_var(actor, "CancelPhase", 0)
		set_var(actor, "Airborne", false)
		set_var(actor, "DockingActive", false)
		if _carrying.has(id):
			_release_carried_body(actor, false)
		if ("physical" in actor) and actor.physical != null and not actor.physical.bodies.is_empty():
			_apply_pending_ragdoll_impulse(actor, "Ragdoll")
	log_script(actor, "on_activate(%s)" % state_id)

func on_pre_update(actor, state_id: String, dt: float) -> void:
	if not is_instance_valid(actor):
		return
	_ensure_modifiers_loaded(actor)
	_tick_housekeeping(actor, dt)
	_update_locomotion_vars(actor, state_id)
	_update_cancel_phase(actor, state_id)
	var id := _aid(actor)
	if state_id in COVER_STATES and _cover_yaw.has(id) and "orbit" in actor:
		actor.orbit = float(_cover_yaw[id])
		if "heading" in actor:
			actor.heading = float(_cover_yaw[id])
	if state_id == "RunSprint":
		_adjust_stamina(actor, -14.0 * dt)
	elif state_id in STAMINA_REGEN_STATES:
		_adjust_stamina(actor, 18.0 * dt)
	if state_id == "Falling":
		var ft := float(get_var(actor, "FallTime", 0.0)) + dt
		set_var(actor, "FallTime", ft)
		set_var(actor, "HardLandReady", ft > 0.55)
	elif state_id == "NMStagger":
		_apply_pending_ragdoll_impulse(actor, "NMStagger")
		var h_spd := 0.0
		if ("physical" in actor) and actor.physical != null and is_instance_valid(actor.physical.anchor):
			var av: Vector3 = actor.physical.anchor.linear_velocity
			h_spd = Vector2(av.x, av.z).length()
		if (float(actor.state_time) >= 1.05 and h_spd < 0.55) or float(actor.state_time) >= 1.65:
			fire_event(actor, "NMRecoverSword" if bool(get_var(actor, "WeaponDrawn", false)) else "NMRecoverIdle")
	elif state_id == "Ragdoll":
		_sync_arm_injury_gain(actor)
		_apply_pending_ragdoll_impulse(actor, "Ragdoll")
		# ALS-inspired velocity-mapped active drive (0..10 m/s): brace while moving fast, settle softly on floor
		if ("physical" in actor) and actor.physical != null and is_instance_valid(actor.physical.anchor) and not bool(get_var(actor, "IsBeingCarried", false)):
			var rspd: float = actor.physical.anchor.linear_velocity.length()
			actor.physical.drive_strength = clampf(remap(rspd, 0.15, 10.0, 0.15, 1.25), 0.15, 1.25)
	elif state_id in CARRY_STATES:
		_step_overhead_carry(actor, state_id)
	elif state_id in ["VaultWall", "ClimbUp"]:
		_tick_mantle_hand_ik(actor, state_id)
	_check_melee_hit(actor, state_id)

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
			var dir_idx := _compute_attack_direction(actor)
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
		_swing_hit_done[_aid(actor)] = false
	if state_id in ["IntoCover", "VaultWall", "ClimbUp"]:
		clear_dock_target(actor)
		set_var(actor, "DockingActive", false)
	if state_id in ["VaultWall", "ClimbUp"]:
		_mantle_ledge.erase(_aid(actor))
		if not bool(get_var(actor, "CarryingBody", false)):
			set_var(actor, "HandIkOn", false)
			set_var(actor, "HandIkWeight", 0.0)
	if state_id == "ThrowBody" and _carrying.has(_aid(actor)):
		_release_carried_body(actor, true)
