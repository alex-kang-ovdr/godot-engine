@tool
extends "res://addons/motion_studio/runtime/behavior_script.gd"

# Grand Demo Behavior Script — Pure MotionStudio + NM Extension (no demo-only addon edits).
# Features:
#   - Back-to-wall cover docking (probe_surface_fan + orbit lock so character stays outward-facing)
#   - Sword hit #1 triggers NM.ActiveBalance physical pushback (NMStagger), hit #2 collapses into ALS Ragdoll
#   - Overhead lift, carry (Hand IK + damped Pelvis/Ribcage tracking), and parabolic throw into LowVaultBarrier
#   - Auto-loads Grand.modifiers.json on History presets (Grand.json) so NM.ActiveBalance + NM.PoweredDrive + NM.Protect always run

const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")

const MELEE_STATES := ["MeleeKick", "SwordAttack", "SwordExtend", "WallPush", "StrafeSwordAttack"]
const SWORD_ATTACK_STATES := ["SwordAttack", "SwordExtend", "StrafeSwordAttack"]
const HANG_STATES := ["ClimbHang", "HangShimmyLeft", "HangShimmyRight"]
const LADDER_STATES := ["LadderIdle", "LadderClimbUp"]
const STRAFE_OVERLAY_STATES := ["StrafeSwordDraw", "StrafeSwordSheath", "StrafeSwordAttack"]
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
var _vault_ledge := {}        # actor_id -> {"edge": Vector3, "inward": Vector3, "right": Vector3, "top_y": float}
var _hang_ledge := {}         # actor_id -> {"edge": Vector3, "normal": Vector3, "inward": Vector3, "right": Vector3, "top_y": float, "min_s": float, "max_s": float, "origin": Vector3, "offset": float}
var _ladder_info := {}        # actor_id -> {"x": float, "z": float, "normal": Vector3, "inward": Vector3, "right": Vector3, "top_y": float, "y": float}
var _strafe_weapon_swapped := {} # actor_id -> bool
var _web_swing := {}          # actor_id -> {"anchor": Node3D, "anchor_idx": int, "rope_len": float, "target_len": float, "time": float, "hand": String, "vel": Vector3, "line": MeshInstance3D, "rig": Skeleton3D, "sync_cb": Callable}
var _web_reattach := {}       # actor_id -> {"timer": float, "next_idx": int}
var _web_auto_release := {}   # actor_id -> bool
var _fall_peak_down := {}     # actor_id -> float
var _fall_down_time := {}     # actor_id -> float
var _slope_slide := {}        # actor_id -> {"speed": float, "on_slope": bool, "dir": Vector3}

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
	var lookup := state_id
	if state_id == "StrafeSwordDraw" or state_id == "StrafeSwordSheath":
		lookup = "SwordDraw"
	elif state_id == "StrafeSwordAttack":
		lookup = "SwordAttack0"
	if is_instance_valid(ap):
		if ap.has_animation(lookup):
			return maxf(0.01, ap.get_animation(lookup).length)
		if ap.has_animation(state_id):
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

func _update_locomotion_vars(actor, state_id: String, dt: float = 0.0167) -> void:
	var actor3 := actor as CharacterBody3D
	if not is_instance_valid(actor3):
		return
	var hv := Vector2(actor3.velocity.x, actor3.velocity.z)
	var spd := hv.length()
	if state_id in COVER_STATES:
		var cur_ws := float(get_var(actor, "WalkSpeed", 0.0))
		var target_ws := clampf(spd, 0.0, 2.0) if spd > 0.05 else 0.0
		var sm_ws := lerpf(cur_ws, target_ws, 1.0 - exp(-dt * 7.0))
		set_var(actor, "WalkSpeed", 0.0 if sm_ws < 0.02 and target_ws == 0.0 else sm_ws)
		if spd > 0.05:
			var local_vc: Vector3 = actor3.global_basis.inverse() * Vector3(hv.x, 0.0, hv.y)
			set_var(actor, "WalkDirection", clampf(rad_to_deg(atan2(local_vc.x, -local_vc.z)), -180.0, 180.0))
	elif spd > 0.05:
		set_var(actor, "WalkSpeed", clampf(spd, 0.0, 8.0))
		var local_v: Vector3 = actor3.global_basis.inverse() * Vector3(hv.x, 0.0, hv.y)
		var deg := rad_to_deg(atan2(local_v.x, -local_v.z))
		set_var(actor, "WalkDirection", clampf(deg, -180.0, 180.0))
	elif state_id in ["Idle", "IdleSword", "LookAround", "CarryIdle"] or state_id in HANG_STATES or state_id in LADDER_STATES:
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

func _try_dock_vault_over(actor) -> void:
	var actor3 := actor as Node3D
	if not is_instance_valid(actor3):
		return
	var id := _aid(actor)
	var fwd := -actor3.global_basis.z
	var hits := probe_surface_fan(actor, Vector3(0.0, 0.50, 0.0), fwd, 2.8, [-30.0, -15.0, 0.0, 15.0, 30.0])
	if hits.is_empty():
		set_var(actor, "DockingActive", false)
		return
	var best: Dictionary = hits[0]
	var hn := Vector3(best.normal.x, 0.0, best.normal.z)
	if hn.length_squared() < 0.0001:
		set_var(actor, "DockingActive", false)
		return
	hn = hn.normalized()
	var inward := -hn
	var space := actor3.get_world_3d().direct_space_state
	var d_xy: Vector3 = best.position + inward * 0.25
	var dhit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(d_xy.x, actor3.global_position.y + 1.85, d_xy.z),
		Vector3(d_xy.x, actor3.global_position.y + 0.10, d_xy.z), 1, [actor3.get_rid()]))
	var top_y := float(dhit.position.y) if not dhit.is_empty() else 0.85
	var land_dist := 1.45
	for probe_d in [0.75, 1.00, 1.25, 1.50, 1.85]:
		var p_xy: Vector3 = best.position + inward * float(probe_d)
		var phit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
			Vector3(p_xy.x, top_y + 0.50, p_xy.z),
			Vector3(p_xy.x, actor3.global_position.y - 0.15, p_xy.z), 1, [actor3.get_rid()]))
		if phit.is_empty() or float(phit.position.y) < top_y - 0.45:
			land_dist = float(probe_d) + 0.45
			break
	var land_pos := Vector3(best.position.x, actor3.global_position.y, best.position.z) + inward * land_dist
	var face_yaw := atan2(hn.x, hn.z)
	set_dock_target(actor, Transform3D(Basis(Vector3.UP, face_yaw), land_pos))
	_vault_ledge[id] = {
		"edge": Vector3(best.position.x, top_y, best.position.z),
		"inward": inward,
		"right": Vector3.UP.cross(hn).normalized(),
		"top_y": top_y,
	}
	set_var(actor, "DockingActive", true)
	log_script(actor, "Grand: VaultOver docked land=%s top_y=%.2f" % [str(land_pos), top_y])

func _tick_vault_hand_ik(actor) -> void:
	var ledge: Dictionary = _vault_ledge.get(_aid(actor), {})
	if ledge.is_empty():
		set_var(actor, "HandIkOn", false)
		set_var(actor, "HandIkWeight", 0.0)
		return
	var rig := _find_skeleton(actor)
	if not is_instance_valid(rig):
		return
	var l_idx := rig.find_bone("LeftArmPalm")
	if l_idx < 0:
		return
	var u := clampf(float(actor.state_time) / _get_clip_length(actor, "VaultOver"), 0.0, 1.0)
	var l_w := 0.90 * smoothstep(0.24, 0.34, u) * (1.0 - smoothstep(0.54, 0.66, u))
	if l_w <= 0.01:
		set_var(actor, "HandIkOn", false)
		set_var(actor, "HandIkWeight", 0.0)
		return
	var cur_l: Vector3 = rig.get_bone_global_pose(l_idx).origin
	var edge: Vector3 = ledge["edge"]
	var inward: Vector3 = ledge["inward"]
	var right_v: Vector3 = ledge["right"]
	var l_goal_w: Vector3 = edge + inward * 0.25 - right_v * 0.22 + Vector3.UP * 0.04
	var l_tgt: Vector3 = cur_l.lerp(rig.to_local(l_goal_w), l_w)
	var r_idx := rig.find_bone("RightArmPalm")
	var r_tgt: Vector3 = rig.get_bone_global_pose(r_idx).origin if r_idx >= 0 else Vector3.ZERO
	set_var(actor, "HandIkOn", true)
	set_var(actor, "HandIkWeight", 1.0)
	set_var(actor, "LeftHandTargetX", clampf(l_tgt.x, -2.0, 2.0))
	set_var(actor, "LeftHandTargetY", clampf(l_tgt.y, -1.0, 3.0))
	set_var(actor, "LeftHandTargetZ", clampf(l_tgt.z, -2.0, 2.0))
	set_var(actor, "RightHandTargetX", clampf(r_tgt.x, -2.0, 2.0))
	set_var(actor, "RightHandTargetY", clampf(r_tgt.y, -1.0, 3.0))
	set_var(actor, "RightHandTargetZ", clampf(r_tgt.z, -2.0, 2.0))

func _try_dock_hang_ledge(actor) -> void:
	var actor3 := actor as Node3D
	if not is_instance_valid(actor3):
		return
	var id := _aid(actor)
	var fwd := -actor3.global_basis.z
	var hits := probe_surface_fan(actor, Vector3(0.0, 1.35, 0.0), fwd, 2.6, [-25.0, -12.0, 0.0, 12.0, 25.0])
	if hits.is_empty():
		return
	var best: Dictionary = hits[0]
	var hn := Vector3(best.normal.x, 0.0, best.normal.z)
	if hn.length_squared() < 0.0001:
		return
	hn = hn.normalized()
	var inward := -hn
	var space := actor3.get_world_3d().direct_space_state
	var down_xy: Vector3 = best.position + inward * 0.25
	var dhit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(down_xy.x, actor3.global_position.y + 3.20, down_xy.z),
		Vector3(down_xy.x, actor3.global_position.y + 1.20, down_xy.z), 1, [actor3.get_rid()]))
	if dhit.is_empty() or dhit.normal.y < 0.7:
		return
	var rel_h := float(dhit.position.y) - actor3.global_position.y
	if rel_h < 1.85 or rel_h > 2.85:
		return
	var right_v := Vector3.UP.cross(hn).normalized()
	var top_y := float(dhit.position.y)
	var edge := Vector3(best.position.x, top_y, best.position.z)
	var span_min := 0.0
	var span_max := 0.0
	for step_i in range(1, 9):
		var off := float(step_i) * 0.35
		var p_r := edge + right_v * off + hn * 0.50
		var rh := space.intersect_ray(PhysicsRayQueryParameters3D.create(
			Vector3(p_r.x, top_y - 0.35, p_r.z),
			Vector3(p_r.x, top_y - 0.35, p_r.z) + inward * 1.1, 1, [actor3.get_rid()]))
		if not rh.is_empty():
			span_max = off
		else:
			break
	for step_i in range(1, 9):
		var off := float(step_i) * 0.35
		var p_l := edge - right_v * off + hn * 0.50
		var lh := space.intersect_ray(PhysicsRayQueryParameters3D.create(
			Vector3(p_l.x, top_y - 0.35, p_l.z),
			Vector3(p_l.x, top_y - 0.35, p_l.z) + inward * 1.1, 1, [actor3.get_rid()]))
		if not lh.is_empty():
			span_min = -off
		else:
			break
	var hang_pos := edge + inward * 0.14 + Vector3.UP * 0.06
	var face_yaw := atan2(hn.x, hn.z)
	set_dock_target(actor, Transform3D(Basis(Vector3.UP, face_yaw), hang_pos))
	_hang_ledge[id] = {
		"edge": edge,
		"normal": hn,
		"inward": inward,
		"right": right_v,
		"top_y": top_y,
		"min_s": span_min + 0.45,
		"max_s": span_max - 0.45,
		"origin": hang_pos,
		"offset": 0.0,
	}
	set_var(actor, "DockingActive", true)
	log_script(actor, "Grand: HangLedge docked top_y=%.2f span=[%.2f,%.2f]" % [top_y, span_min, span_max])

func _tick_hang_and_shimmy(actor, state_id: String, dt: float) -> void:
	var id := _aid(actor)
	if not _hang_ledge.has(id):
		return
	var info: Dictionary = _hang_ledge[id]
	var right_v: Vector3 = info["right"]
	var inward: Vector3 = info["inward"]
	var off: float = float(info["offset"])
	var min_s: float = float(info["min_s"])
	var max_s: float = float(info["max_s"])
	if state_id == "HangShimmyLeft":
		off = clampf(off - 0.85 * dt, min_s, max_s)
	elif state_id == "HangShimmyRight":
		off = clampf(off + 0.85 * dt, min_s, max_s)
	info["offset"] = off
	var origin: Vector3 = info["origin"]
	var actor3 := actor as Node3D
	actor3.global_position = origin + right_v * off
	var hn: Vector3 = info["normal"]
	actor3.rotation.y = atan2(hn.x, hn.z)
	if "orbit" in actor:
		actor.orbit = actor3.rotation.y
	if "heading" in actor:
		actor.heading = actor3.rotation.y
	var rig := _find_skeleton(actor)
	if is_instance_valid(rig):
		var edge_now: Vector3 = (info["edge"] as Vector3) + right_v * off
		var l_goal_w := edge_now + inward * 0.02 - right_v * 0.30
		var r_goal_w := edge_now + inward * 0.02 + right_v * 0.30
		var l_tgt := rig.to_local(l_goal_w)
		var r_tgt := rig.to_local(r_goal_w)
		var w := 0.85 if state_id == "ClimbHang" else 0.55
		set_var(actor, "HandIkOn", true)
		set_var(actor, "HandIkWeight", w)
		set_var(actor, "LeftHandTargetX", clampf(l_tgt.x, -2.0, 2.0))
		set_var(actor, "LeftHandTargetY", clampf(l_tgt.y, -1.0, 3.0))
		set_var(actor, "LeftHandTargetZ", clampf(l_tgt.z, -2.0, 2.0))
		set_var(actor, "RightHandTargetX", clampf(r_tgt.x, -2.0, 2.0))
		set_var(actor, "RightHandTargetY", clampf(r_tgt.y, -1.0, 3.0))
		set_var(actor, "RightHandTargetZ", clampf(r_tgt.z, -2.0, 2.0))

func _try_dock_climb_from_hang(actor) -> void:
	var id := _aid(actor)
	if not _hang_ledge.has(id):
		return
	var info: Dictionary = _hang_ledge[id]
	var right_v: Vector3 = info["right"]
	var inward: Vector3 = info["inward"]
	var hn: Vector3 = info["normal"]
	var off: float = float(info["offset"])
	var edge_now: Vector3 = (info["edge"] as Vector3) + right_v * off
	var top_pos := Vector3(edge_now.x, float(info["top_y"]), edge_now.z) + inward * 0.48
	set_dock_target(actor, Transform3D(Basis(Vector3.UP, atan2(hn.x, hn.z)), top_pos))
	set_var(actor, "DockingActive", true)
	log_script(actor, "Grand: ClimbFromHang docked top=%s" % str(top_pos))

func _try_dock_drop_down(actor) -> void:
	var id := _aid(actor)
	var actor3 := actor as Node3D
	if not is_instance_valid(actor3):
		return
	var out_dir := actor3.global_basis.z
	var start_xz := actor3.global_position + out_dir * 0.48
	if _hang_ledge.has(id):
		var info: Dictionary = _hang_ledge[id]
		var edge_now: Vector3 = (info["edge"] as Vector3) + (info["right"] as Vector3) * float(info["offset"])
		start_xz = edge_now + (info["normal"] as Vector3) * 0.62
	elif _ladder_info.has(id):
		var linfo: Dictionary = _ladder_info[id]
		start_xz = Vector3(float(linfo["x"]), actor3.global_position.y, float(linfo["z"])) + (linfo["normal"] as Vector3) * 0.62
	var space := actor3.get_world_3d().direct_space_state
	var fhit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(start_xz.x, actor3.global_position.y + 0.50, start_xz.z),
		Vector3(start_xz.x, -0.50, start_xz.z), 1, [actor3.get_rid()]))
	var floor_y := float(fhit.position.y) if not fhit.is_empty() else 0.0
	var drop_pos := Vector3(start_xz.x, floor_y, start_xz.z)
	set_dock_target(actor, Transform3D(actor3.global_basis, drop_pos))
	set_var(actor, "DockingActive", true)

func _try_dock_ladder_mount(actor) -> void:
	var id := _aid(actor)
	var actor3 := actor as Node3D
	if not is_instance_valid(actor3):
		return
	var ladder_node := _find_stage_node(actor, "Ladder")
	var plat_node := _find_stage_node(actor, "LadderPlatform")
	var lx := actor3.global_position.x
	var lz := actor3.global_position.z - 1.0
	var hn := Vector3(0.0, 0.0, 1.0)
	var top_y := 3.20
	var matched := false
	if is_instance_valid(ladder_node):
		var d_lad := Vector2(ladder_node.global_position.x - actor3.global_position.x, ladder_node.global_position.z - actor3.global_position.z).length()
		if d_lad <= 3.6:
			lx = ladder_node.global_position.x
			lz = ladder_node.global_position.z
			matched = true
	if is_instance_valid(plat_node) and matched:
		var p_box := plat_node.get_node_or_null("Shape") as CollisionShape3D
		if p_box != null and p_box.shape is BoxShape3D:
			top_y = plat_node.global_position.y + (p_box.shape as BoxShape3D).size.y * 0.5
	if not matched:
		var fwd := -actor3.global_basis.z
		var hits := probe_surface_fan(actor, Vector3(0.0, 1.20, 0.0), fwd, 2.8, [-20.0, 0.0, 20.0])
		if hits.is_empty():
			return
		var best: Dictionary = hits[0]
		hn = Vector3(best.normal.x, 0.0, best.normal.z).normalized()
		lx = float(best.position.x) + hn.x * 0.08
		lz = float(best.position.z) + hn.z * 0.08
		var space := actor3.get_world_3d().direct_space_state
		var dhit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
			Vector3(best.position.x - hn.x * 0.30, actor3.global_position.y + 4.5, best.position.z - hn.z * 0.30),
			Vector3(best.position.x - hn.x * 0.30, actor3.global_position.y + 0.5, best.position.z - hn.z * 0.30), 1, [actor3.get_rid()]))
		if not dhit.is_empty():
			top_y = float(dhit.position.y)
	var inward := -hn
	var right_v := Vector3.UP.cross(hn).normalized()
	var mount_pos := Vector3(lx, 1.85, lz) + inward * 0.14
	var face_yaw := atan2(hn.x, hn.z)
	set_dock_target(actor, Transform3D(Basis(Vector3.UP, face_yaw), mount_pos))
	_ladder_info[id] = {
		"x": lx,
		"z": lz,
		"normal": hn,
		"inward": inward,
		"right": right_v,
		"top_y": top_y,
		"y": 1.85,
	}
	set_var(actor, "DockingActive", true)
	log_script(actor, "Grand: LadderMount docked (%s) top_y=%.2f" % [str(mount_pos), top_y])

func _tick_ladder(actor, state_id: String, dt: float) -> void:
	var id := _aid(actor)
	if not _ladder_info.has(id):
		return
	var info: Dictionary = _ladder_info[id]
	var hn: Vector3 = info["normal"]
	var inward: Vector3 = info["inward"]
	var right_v: Vector3 = info["right"]
	var lx: float = float(info["x"])
	var lz: float = float(info["z"])
	var top_y: float = float(info["top_y"])
	var cur_y: float = float(info["y"])
	if state_id == "LadderClimbUp":
		cur_y += 0.62 * dt
		info["y"] = cur_y
	var actor3 := actor as Node3D
	actor3.global_position = Vector3(lx, cur_y, lz) + inward * 0.14
	actor3.rotation.y = atan2(hn.x, hn.z)
	if "orbit" in actor:
		actor.orbit = actor3.rotation.y
	if "heading" in actor:
		actor.heading = actor3.rotation.y
	var rig := _find_skeleton(actor)
	if is_instance_valid(rig):
		var phase := fmod(float(actor.state_time) * 1.25 / 1.50, 1.0) if state_id == "LadderClimbUp" else 0.0
		var base_ry := snappedf(cur_y - 0.09, 0.36)
		var l_ry := clampf(base_ry + (0.36 if phase > 0.5 else 0.0), 0.32, top_y)
		var r_ry := clampf(base_ry + (0.0 if phase > 0.5 else 0.36), 0.32, top_y)
		var l_goal := Vector3(lx, l_ry, lz) - right_v * 0.22
		var r_goal := Vector3(lx, r_ry, lz) + right_v * 0.22
		var l_tgt := rig.to_local(l_goal)
		var r_tgt := rig.to_local(r_goal)
		set_var(actor, "HandIkOn", true)
		set_var(actor, "HandIkWeight", 0.50 if state_id == "LadderClimbUp" else 0.78)
		set_var(actor, "LeftHandTargetX", clampf(l_tgt.x, -2.0, 2.0))
		set_var(actor, "LeftHandTargetY", clampf(l_tgt.y, -1.0, 3.0))
		set_var(actor, "LeftHandTargetZ", clampf(l_tgt.z, -2.0, 2.0))
		set_var(actor, "RightHandTargetX", clampf(r_tgt.x, -2.0, 2.0))
		set_var(actor, "RightHandTargetY", clampf(r_tgt.y, -1.0, 3.0))
		set_var(actor, "RightHandTargetZ", clampf(r_tgt.z, -2.0, 2.0))
	if state_id == "LadderClimbUp" and cur_y >= top_y + 0.08:
		fire_event(actor, "LadderTopOut")

func _try_dock_ladder_top_out(actor) -> void:
	var id := _aid(actor)
	if not _ladder_info.has(id):
		return
	var info: Dictionary = _ladder_info[id]
	var hn: Vector3 = info["normal"]
	var inward: Vector3 = info["inward"]
	var top_pos := Vector3(float(info["x"]), float(info["top_y"]), float(info["z"])) + inward * 0.60
	set_dock_target(actor, Transform3D(Basis(Vector3.UP, atan2(hn.x, hn.z)), top_pos))
	set_var(actor, "DockingActive", true)
	log_script(actor, "Grand: LadderTopOut docked top=%s" % str(top_pos))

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
	if _web_reattach.has(id):
		if str(actor.state) == "Falling":
			var entry_w: Dictionary = _web_reattach[id]
			var wr := float(entry_w.get("timer", 0.0)) - dt
			if wr <= 0.0:
				fire_event(actor, "WebSwing")
			else:
				entry_w["timer"] = wr
		elif str(actor.state) != "WebSwing":
			_web_reattach.erase(id)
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
		_web_reattach.erase(id)
		_fall_peak_down.erase(id)
		_fall_down_time.erase(id)
		set_var(actor, "Airborne", false)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
		var roll_model := (actor as Node3D).get_node_or_null("Model") as Node3D
		if is_instance_valid(roll_model):
			roll_model.rotation.x = 0.0
		_adjust_stamina(actor, -12.0)
		set_var(actor, "CoverCrouched", false)
		set_var(actor, "CancelPhase", 0)
	elif state_id in ["VaultWall", "ClimbUp"]:
		_adjust_stamina(actor, -8.0)
		set_var(actor, "CoverCrouched", false)
		_try_dock_obstacle(actor, state_id)
	elif state_id == "VaultOver":
		_adjust_stamina(actor, -8.0)
		set_var(actor, "CoverCrouched", false)
		_try_dock_vault_over(actor)
	elif state_id == "ClimbJumpUp":
		_adjust_stamina(actor, -6.0)
		set_var(actor, "CoverCrouched", false)
		_try_dock_hang_ledge(actor)
	elif state_id == "ClimbFromHang":
		_adjust_stamina(actor, -8.0)
		_try_dock_climb_from_hang(actor)
	elif state_id == "LadderMount":
		_adjust_stamina(actor, -5.0)
		set_var(actor, "CoverCrouched", false)
		_try_dock_ladder_mount(actor)
	elif state_id == "LadderTopOut":
		_adjust_stamina(actor, -6.0)
		_try_dock_ladder_top_out(actor)
	elif state_id == "DropDown":
		_try_dock_drop_down(actor)
	elif state_id == "StrafeSwordDraw":
		_strafe_weapon_swapped[id] = false
	elif state_id == "StrafeSwordSheath":
		_strafe_weapon_swapped[id] = false
	elif state_id == "StrafeSwordAttack":
		set_var(actor, "WeaponDrawn", true)
		set_var(actor, "WeaponType", 1)
		_adjust_stamina(actor, -14.0)
		_apply_torso_impulse(actor, 2.4)
		set_var(actor, "CancelPhase", 0)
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
		if "face_view" in actor:
			actor.face_view = bool(get_var(actor, "StrafeMode", false))
	elif state_id == "WebSwing":
		_begin_web_swing(actor)
	elif state_id == "SlopeSlide":
		_begin_slope_slide(actor)
	elif state_id == "Falling":
		set_var(actor, "Airborne", true)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
		var init_vy := float((actor as CharacterBody3D).velocity.y) if actor is CharacterBody3D else 0.0
		_fall_peak_down[id] = maxf(0.0, -init_vy)
		_fall_down_time[id] = 0.0
	elif state_id in ["JumpSpot", "RunJump"]:
		set_var(actor, "Airborne", true)
	elif state_id == "LandHard":
		_web_reattach.erase(id)
		_fall_peak_down.erase(id)
		_fall_down_time.erase(id)
		set_var(actor, "Airborne", false)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
		var lh_model := (actor as Node3D).get_node_or_null("Model") as Node3D
		if is_instance_valid(lh_model):
			lh_model.rotation.x = 0.0
		_apply_torso_impulse(actor, 4.5)
	elif state_id == "NMStagger":
		_web_reattach.erase(id)
		set_var(actor, "CancelPhase", 0)
		set_var(actor, "Airborne", false)
		set_var(actor, "DockingActive", false)
		if _carrying.has(id):
			_release_carried_body(actor, false)
	elif state_id == "Ragdoll":
		_web_reattach.erase(id)
		set_var(actor, "CancelPhase", 0)
		set_var(actor, "Airborne", false)
		set_var(actor, "DockingActive", false)
		if _carrying.has(id):
			_release_carried_body(actor, false)
		if ("physical" in actor) and actor.physical != null and not actor.physical.bodies.is_empty():
			_apply_pending_ragdoll_impulse(actor, "Ragdoll")
	elif state_id in ["LandStop", "LandRun"]:
		_web_reattach.erase(id)
		_fall_peak_down.erase(id)
		_fall_down_time.erase(id)
		set_var(actor, "Airborne", false)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
		var ls_model := (actor as Node3D).get_node_or_null("Model") as Node3D
		if is_instance_valid(ls_model):
			ls_model.rotation.x = 0.0
	elif state_id in ["Idle", "IdleSword"]:
		_web_reattach.erase(id)
		_fall_peak_down.erase(id)
		_fall_down_time.erase(id)
		set_var(actor, "CancelPhase", 0)
		set_var(actor, "Airborne", false)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
		var id_model := (actor as Node3D).get_node_or_null("Model") as Node3D
		if is_instance_valid(id_model):
			id_model.rotation.x = 0.0
		_update_right_foot_forward(actor)
	log_script(actor, "on_activate(%s)" % state_id)

func on_pre_update(actor, state_id: String, dt: float) -> void:
	if not is_instance_valid(actor):
		return
	_ensure_modifiers_loaded(actor)
	_tick_housekeeping(actor, dt)
	_update_locomotion_vars(actor, state_id, dt)
	_update_cancel_phase(actor, state_id)
	var id := _aid(actor)
	if state_id in COVER_STATES and _cover_yaw.has(id) and "orbit" in actor:
		actor.orbit = float(_cover_yaw[id])
		if "heading" in actor:
			actor.heading = float(_cover_yaw[id])
	if bool(get_var(actor, "StrafeMode", false)) and state_id in ["Idle", "IdleSword", "Walk", "Run", "Strafe", "StrafeSwordDraw", "StrafeSwordSheath", "StrafeSwordAttack"]:
		if "face_view" in actor:
			actor.face_view = true
		var moving_any: bool = false
		var sprinting: bool = false
		if "actions" in actor:
			var acts = actor.actions
			moving_any = acts.has("forward") or acts.has("back") or acts.has("left") or acts.has("right")
			sprinting = acts.has("sprint")
		if state_id in ["Idle", "IdleSword", "Walk", "Run"] and moving_any and not sprinting:
			fire_event(actor, "EnterStrafe")
		elif state_id == "Strafe" and not moving_any and bool(get_var(actor, "WeaponDrawn", false)):
			fire_event(actor, "StrafeIdleSword")
	if state_id in STRAFE_OVERLAY_STATES:
		var olen := _get_clip_length(actor, state_id)
		var ou := clampf(float(actor.state_time) / olen, 0.0, 1.0)
		if state_id == "StrafeSwordDraw" and not bool(_strafe_weapon_swapped.get(id, false)) and ou >= 0.30:
			_strafe_weapon_swapped[id] = true
			set_var(actor, "WeaponDrawn", true)
			set_var(actor, "WeaponType", 1)
		elif state_id == "StrafeSwordSheath" and not bool(_strafe_weapon_swapped.get(id, false)) and ou >= 0.42:
			_strafe_weapon_swapped[id] = true
			set_var(actor, "WeaponDrawn", false)
			set_var(actor, "WeaponType", 0)
		if float(actor.state_time) >= olen:
			fire_event(actor, "StrafeActionDone")
	if state_id == "RunSprint":
		_adjust_stamina(actor, -14.0 * dt)
	elif state_id in STAMINA_REGEN_STATES:
		_adjust_stamina(actor, 18.0 * dt)
	if state_id == "Falling":
		var ft := float(get_var(actor, "FallTime", 0.0)) + dt
		set_var(actor, "FallTime", ft)
		var actor_f := actor as CharacterBody3D
		if is_instance_valid(actor_f):
			var fvel := actor_f.velocity
			if fvel.y <= 0.5:
				_fall_down_time[id] = float(_fall_down_time.get(id, 0.0)) + dt
			_fall_peak_down[id] = maxf(float(_fall_peak_down.get(id, 0.0)), -fvel.y)
			var hard_ready := float(_fall_peak_down.get(id, 0.0)) >= 7.2 or float(_fall_down_time.get(id, 0.0)) >= 0.68
			set_var(actor, "HardLandReady", hard_ready)
			var fh_vel := Vector3(fvel.x, 0.0, fvel.z)
			var fh_spd := fh_vel.length()
			if fh_spd > 1.5 and not bool(get_var(actor, "StrafeMode", false)):
				var f_yaw := atan2(-fh_vel.x, -fh_vel.z)
				actor_f.rotation.y = lerp_angle(actor_f.rotation.y, f_yaw, 1.0 - exp(-dt * 10.0))
				if "orbit" in actor:
					actor.orbit = actor_f.rotation.y
				if "heading" in actor:
					actor.heading = actor_f.rotation.y
			var f_model := actor_f.get_node_or_null("Model") as Node3D
			if is_instance_valid(f_model):
				var f_pitch := clampf(atan2(fvel.y, maxf(2.0, fh_spd)) * 0.18, -0.20, 0.20)
				f_model.rotation.x = lerpf(f_model.rotation.x, f_pitch, 1.0 - exp(-dt * 8.0))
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
	elif state_id == "VaultOver":
		_tick_vault_hand_ik(actor)
	elif state_id in HANG_STATES:
		_tick_hang_and_shimmy(actor, state_id, dt)
	elif state_id in LADDER_STATES:
		_tick_ladder(actor, state_id, dt)
	elif state_id == "WebSwing":
		_tick_web_swing(actor, dt)
	elif state_id == "SlopeSlide":
		_tick_slope_slide(actor, dt)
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
			if state_id == "Strafe":
				var cur_drawn := bool(get_var(actor, "WeaponDrawn", false))
				fire_event(actor, "StrafeSheath" if cur_drawn else "StrafeDraw")
				log_script(actor, "Grand: Strafe WeaponToggle -> %s" % ("StrafeSheath" if cur_drawn else "StrafeDraw"))
				return true
			if state_id in ["StrafeSwordDraw", "StrafeSwordSheath"]:
				return true
			var drawn := not bool(get_var(actor, "WeaponDrawn", false))
			set_var(actor, "WeaponDrawn", drawn)
			set_var(actor, "WeaponType", 1 if drawn else 0)
			log_script(actor, "Grand: WeaponToggle -> drawn=%s (%s)" % [str(drawn), state_id])
			return true
		"ToggleStrafeMode":
			var sm := not bool(get_var(actor, "StrafeMode", false))
			set_var(actor, "StrafeMode", sm)
			if "face_view" in actor:
				actor.face_view = sm
			log_script(actor, "Grand: StrafeMode -> %s (%s)" % [str(sm), state_id])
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
		"WebSwingRelease":
			var aid_w := _aid(actor)
			if not bool(_web_auto_release.get(aid_w, false)):
				_web_reattach.erase(aid_w)
				if _web_swing.has(aid_w) and actor is CharacterBody3D:
					(actor as CharacterBody3D).velocity = _web_swing[aid_w]["vel"]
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
		_fall_peak_down.erase(_aid(actor))
		_fall_down_time.erase(_aid(actor))
		var fm_end := (actor as Node3D).get_node_or_null("Model") as Node3D
		if is_instance_valid(fm_end):
			fm_end.rotation.x = 0.0
		set_var(actor, "Airborne", false)
		set_var(actor, "FallTime", 0.0)
		set_var(actor, "HardLandReady", false)
	elif state_id in MELEE_STATES:
		set_var(actor, "CancelPhase", 0)
		_swing_hit_done[_aid(actor)] = false
	if state_id in ["IntoCover", "VaultWall", "ClimbUp", "VaultOver", "ClimbFromHang", "DropDown", "LadderMount", "LadderTopOut"]:
		clear_dock_target(actor)
		set_var(actor, "DockingActive", false)
	if state_id == "ClimbJumpUp" and _hang_ledge.has(_aid(actor)):
		clear_dock_target(actor)
		set_var(actor, "DockingActive", false)
	if state_id in ["VaultWall", "ClimbUp", "VaultOver"]:
		_mantle_ledge.erase(_aid(actor))
		_vault_ledge.erase(_aid(actor))
		if not bool(get_var(actor, "CarryingBody", false)):
			set_var(actor, "HandIkOn", false)
			set_var(actor, "HandIkWeight", 0.0)
	if state_id in ["ClimbFromHang", "DropDown"]:
		_hang_ledge.erase(_aid(actor))
		_ladder_info.erase(_aid(actor))
		if not bool(get_var(actor, "CarryingBody", false)):
			set_var(actor, "HandIkOn", false)
			set_var(actor, "HandIkWeight", 0.0)
	if state_id == "LadderTopOut":
		_ladder_info.erase(_aid(actor))
		if not bool(get_var(actor, "CarryingBody", false)):
			set_var(actor, "HandIkOn", false)
			set_var(actor, "HandIkWeight", 0.0)
	if state_id == "WebSwing":
		_end_web_swing(actor)
	if state_id == "SlopeSlide":
		_end_slope_slide(actor)
	if state_id in ["StrafeSwordDraw", "StrafeSwordSheath"]:
		_strafe_weapon_swapped.erase(_aid(actor))
	if state_id == "ThrowBody" and _carrying.has(_aid(actor)):
		_release_carried_body(actor, true)

func _collect_web_anchors(actor) -> Array:
	var out := []
	if not is_instance_valid(actor):
		return out
	var parent := (actor as Node).get_parent()
	if parent == null:
		return out
	var course := parent.get_node_or_null("GrandCourse")
	if course == null:
		return out
	for ch in course.get_children():
		if ch is Node3D and str(ch.name).begins_with("WebAnchor"):
			out.append(ch)
	out.sort_custom(func(a: Node3D, b: Node3D) -> bool: return str(a.name) < str(b.name))
	return out

func _ensure_web_line_mesh(actor, existing = null) -> MeshInstance3D:
	if is_instance_valid(existing):
		return existing as MeshInstance3D
	var parent := (actor as Node).get_parent()
	if parent == null:
		return null
	var mi := MeshInstance3D.new()
	mi.name = "WebLine_%d" % _aid(actor)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.022
	cyl.bottom_radius = 0.022
	cyl.height = 1.0
	cyl.radial_segments = 6
	mi.mesh = cyl
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("d8fff8")
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _compute_hand_grip_world(rig: Skeleton3D, hand_name: String) -> Vector3:
	if not is_instance_valid(rig):
		return Vector3.ZERO
	var p_idx := rig.find_bone(hand_name)
	if p_idx < 0:
		return rig.global_position
	var p_xf := rig.get_bone_global_pose(p_idx)
	var d2_name := "RightArmDigit21" if hand_name == "RightArmPalm" else "LeftDigit21"
	var d5_name := "RightArmDigit51" if hand_name == "RightArmPalm" else "LeftDigit51"
	var d2_idx := rig.find_bone(d2_name)
	var d5_idx := rig.find_bone(d5_name)
	var grip_loc: Vector3
	if d2_idx >= 0 and d5_idx >= 0:
		var knuck_mid := (rig.get_bone_global_pose(d2_idx).origin + rig.get_bone_global_pose(d5_idx).origin) * 0.5
		grip_loc = p_xf.origin.lerp(knuck_mid, 0.85) + p_xf.basis.z.normalized() * 0.014
	else:
		var y_off := -0.006 if hand_name == "RightArmPalm" else 0.006
		grip_loc = p_xf * Vector3(0.086, y_off, 0.014)
	return rig.to_global(grip_loc)

func _place_web_line(line_mi: MeshInstance3D, grip_w: Vector3, anchor_pos: Vector3) -> void:
	if not is_instance_valid(line_mi):
		return
	var span := anchor_pos - grip_w
	var span_len := maxf(0.05, span.length())
	var up_d := span / span_len
	var mid := (grip_w + anchor_pos) * 0.5
	var ref := Vector3.RIGHT if absf(up_d.x) < 0.9 else Vector3.FORWARD
	var x_ax := ref.cross(up_d).normalized()
	var z_ax := x_ax.cross(up_d).normalized()
	line_mi.global_transform = Transform3D(Basis(x_ax, up_d * span_len, z_ax), mid)
	line_mi.visible = true

func _sync_web_line_to_hand(actor) -> void:
	if not is_instance_valid(actor):
		return
	var id := _aid(actor)
	if not _web_swing.has(id):
		return
	var st_w: Dictionary = _web_swing[id]
	var line_mi: MeshInstance3D = st_w.get("line", null)
	var anchor: Node3D = st_w.get("anchor", null)
	if not is_instance_valid(line_mi) or not is_instance_valid(anchor):
		return
	var rig: Skeleton3D = st_w.get("rig", null)
	if not is_instance_valid(rig):
		rig = _find_skeleton(actor)
	var grip_w := _compute_hand_grip_world(rig, str(st_w.get("hand", "RightArmPalm")))
	_place_web_line(line_mi, grip_w, anchor.global_position)

func _begin_web_swing(actor) -> void:
	var id := _aid(actor)
	var actor3 := actor as CharacterBody3D
	if not is_instance_valid(actor3):
		return
	_web_auto_release.erase(id)
	var anchors := _collect_web_anchors(actor)
	if anchors.is_empty():
		return
	var preferred_idx := -1
	if _web_reattach.has(id):
		preferred_idx = int(_web_reattach[id].get("next_idx", -1))
		_web_reattach.erase(id)
	var chosen: Node3D = null
	var chosen_idx := -1
	if preferred_idx >= 0 and preferred_idx < anchors.size():
		chosen = anchors[preferred_idx] as Node3D
		chosen_idx = preferred_idx
	else:
		var best_score := INF
		for ai in anchors.size():
			var a_n := anchors[ai] as Node3D
			var d := actor3.global_position.distance_to(a_n.global_position)
			if d <= 11.5 and a_n.global_position.z < actor3.global_position.z + 1.0 and a_n.global_position.y > actor3.global_position.y + 1.0:
				var score := d + absf(a_n.global_position.x - actor3.global_position.x) * 0.5
				if score < best_score:
					best_score = score
					chosen = a_n
					chosen_idx = ai
	if chosen == null:
		return
	var count := int(get_var(actor, "SwingCount", 0)) + 1
	set_var(actor, "SwingCount", count)
	set_var(actor, "WebSwingActive", true)
	set_var(actor, "Airborne", true)
	set_var(actor, "CoverCrouched", false)
	var hand_name := "RightArmPalm" if (count % 2 == 1) else "LeftArmPalm"
	var pivot_off := Vector3.UP * 1.55
	var raw_d := (actor3.global_position + pivot_off).distance_to(chosen.global_position)
	var v0 := actor3.velocity
	var r_hat := ((actor3.global_position + pivot_off) - chosen.global_position).normalized()
	var v_tan := v0 - r_hat * v0.dot(r_hat)
	if v_tan.length() < 4.5:
		var dir_to := Vector3(chosen.global_position.x - actor3.global_position.x, 0.0, chosen.global_position.z - actor3.global_position.z)
		dir_to = dir_to.normalized() if dir_to.length_squared() > 0.001 else Vector3.FORWARD
		v_tan = dir_to * 5.2 + Vector3.DOWN * 1.2
		v_tan = v_tan - r_hat * v_tan.dot(r_hat)
	var prev_entry: Dictionary = _web_swing.get(id, {})
	var prev_rig: Skeleton3D = prev_entry.get("rig", null)
	var prev_cb: Variant = prev_entry.get("sync_cb", Callable())
	if is_instance_valid(prev_rig) and prev_cb is Callable and (prev_cb as Callable).is_valid():
		if prev_rig.skeleton_updated.is_connected(prev_cb as Callable):
			prev_rig.skeleton_updated.disconnect(prev_cb as Callable)
	var prev_line = prev_entry.get("line", null)
	var line_mi := _ensure_web_line_mesh(actor, prev_line)
	var rig := _find_skeleton(actor)
	var sync_cb := Callable(self, "_sync_web_line_to_hand").bind(actor)
	if is_instance_valid(rig) and not rig.skeleton_updated.is_connected(sync_cb):
		rig.skeleton_updated.connect(sync_cb)
	_web_swing[id] = {
		"anchor": chosen,
		"anchor_idx": chosen_idx,
		"rope_len": clampf(raw_d, 4.0, 8.6),
		"target_len": 3.95 if chosen_idx == anchors.size() - 1 else 5.15,
		"time": 0.0,
		"hand": hand_name,
		"vel": v_tan,
		"line": line_mi,
		"rig": rig,
		"sync_cb": sync_cb,
	}
	_sync_web_line_to_hand(actor)
	log_script(actor, "Grand: WebSwing #%d -> %s (len=%.2f)" % [count, chosen.name, raw_d])

func _tick_web_swing(actor, dt: float) -> void:
	var id := _aid(actor)
	if not _web_swing.has(id):
		return
	var st_w: Dictionary = _web_swing[id]
	var anchor: Node3D = st_w.get("anchor", null)
	if not is_instance_valid(anchor):
		fire_event(actor, "WebSwingRelease")
		return
	var actor3 := actor as CharacterBody3D
	var t_elapsed := float(st_w["time"]) + dt
	st_w["time"] = t_elapsed
	var anchor_pos := anchor.global_position
	var pivot_off := Vector3.UP * 1.55
	var pivot_pos := actor3.global_position + pivot_off
	var rope_len := lerpf(float(st_w["rope_len"]), float(st_w["target_len"]), 1.0 - exp(-dt * 4.5))
	st_w["rope_len"] = rope_len
	var vel: Vector3 = st_w["vel"]
	var fwd := Vector3(anchor_pos.x - pivot_pos.x, 0.0, -1.0).normalized()
	# Gravity + smooth pendulum pumping (ramp initial launch over 0.15s so there is zero snap!)
	vel += Vector3(0.0, -15.5, 0.0) * dt
	var pump_ramp := clampf(t_elapsed / 0.15, 0.25, 1.0)
	if vel.length() < 9.6:
		vel += fwd * (4.6 * pump_ramp) * dt
	pivot_pos += vel * dt
	var offset := pivot_pos - anchor_pos
	var dist := offset.length()
	if dist < 0.001:
		offset = Vector3.DOWN * rope_len
		dist = rope_len
	var r_hat := offset / dist
	if dist > rope_len:
		pivot_pos = anchor_pos + r_hat * rope_len
		var vr := vel.dot(r_hat)
		if vr > 0.0:
			vel -= r_hat * vr
	# Clamp safely above ground (feet >= 0.40m)
	if pivot_pos.y < 1.95:
		pivot_pos.y = 1.95
		if vel.y < 0.0:
			vel.y = 0.0
	var target_spd := clampf(maxf(vel.length(), lerpf(5.2, 9.2, clampf(t_elapsed / 0.25, 0.0, 1.0))), 0.0, 10.8)
	var v_tan := vel - r_hat * vel.dot(r_hat)
	if v_tan.length_squared() > 0.001:
		vel = v_tan.normalized() * lerpf(v_tan.length(), target_spd, 1.0 - exp(-dt * 4.0))
	st_w["vel"] = vel
	actor3.global_position = pivot_pos - pivot_off
	actor3.velocity = vel
	var h_vel := Vector3(vel.x, 0.0, vel.z)
	if h_vel.length() > 0.3:
		var tyaw := atan2(-h_vel.x, -h_vel.z)
		actor3.rotation.y = lerp_angle(actor3.rotation.y, tyaw, 1.0 - exp(-dt * 10.0))
		if "orbit" in actor:
			actor.orbit = actor3.rotation.y
		if "heading" in actor:
			actor.heading = actor3.rotation.y
	var model_n := actor3.get_node_or_null("Model") as Node3D
	if is_instance_valid(model_n):
		var pitch_goal := clampf(atan2(vel.y, maxf(1.0, h_vel.length())) * 0.45, -0.42, 0.52)
		model_n.rotation.x = lerpf(model_n.rotation.x, pitch_goal, 1.0 - exp(-dt * 9.0))
	# Alternating HandIK clamped inside exact arm reach (upper + lower) * 0.93 toward anchor
	var rig := _find_skeleton(actor)
	if is_instance_valid(rig):
		var hname: String = str(st_w["hand"])
		var is_right := (hname == "RightArmPalm")
		var upper_idx := rig.find_bone("RightArmUpperarm" if is_right else "LeftArmUpperarm")
		var fore_idx := rig.find_bone("RightArmForearm" if is_right else "LeftArmForearm")
		var palm_idx := rig.find_bone(hname)
		var other_idx := rig.find_bone("LeftArmPalm" if is_right else "RightArmPalm")
		if upper_idx >= 0 and fore_idx >= 0 and palm_idx >= 0:
			var arm_len := rig.get_bone_global_rest(upper_idx).origin.distance_to(rig.get_bone_global_rest(fore_idx).origin) \
				+ rig.get_bone_global_rest(fore_idx).origin.distance_to(rig.get_bone_global_rest(palm_idx).origin)
			var shoulder_w := rig.to_global(rig.get_bone_global_pose(upper_idx).origin)
			var dir_sa := (anchor_pos - shoulder_w).normalized()
			var palm_goal_w := shoulder_w + dir_sa * (arm_len * 0.93)
			var active_loc := rig.to_local(palm_goal_w)
			var other_loc := rig.get_bone_global_pose(other_idx).origin if other_idx >= 0 else Vector3.ZERO
			var l_tgt: Vector3 = other_loc if is_right else active_loc
			var r_tgt: Vector3 = active_loc if is_right else other_loc
			set_var(actor, "HandIkOn", true)
			set_var(actor, "HandIkWeight", 1.0)
			set_var(actor, "LeftHandTargetX", clampf(l_tgt.x, -2.0, 2.0))
			set_var(actor, "LeftHandTargetY", clampf(l_tgt.y, -1.0, 3.0))
			set_var(actor, "LeftHandTargetZ", clampf(l_tgt.z, -2.0, 2.0))
			set_var(actor, "RightHandTargetX", clampf(r_tgt.x, -2.0, 2.0))
			set_var(actor, "RightHandTargetY", clampf(r_tgt.y, -1.0, 3.0))
			set_var(actor, "RightHandTargetZ", clampf(r_tgt.z, -2.0, 2.0))
	_sync_web_line_to_hand(actor)
	# Auto-release past anchor upswing: chain into next overhead anchor or arc ballistically onto WebSwingRoof!
	var anchors := _collect_web_anchors(actor)
	var cur_idx := int(st_w["anchor_idx"])
	if cur_idx + 1 < anchors.size():
		var past_anchor := (actor3.global_position.z <= anchor_pos.z - 2.15) and (vel.y > 0.6 or t_elapsed > 0.55)
		if past_anchor and t_elapsed >= 0.30:
			var next_a := anchors[cur_idx + 1] as Node3D
			var to_next := Vector3(next_a.global_position.x - actor3.global_position.x, 0.0, next_a.global_position.z - actor3.global_position.z).normalized()
			var hop_h := clampf(Vector2(vel.x, vel.z).length(), 8.0, 9.2)
			var hop_vel := to_next * hop_h + Vector3.UP * maxf(vel.y, 3.6)
			actor3.velocity = hop_vel
			st_w["vel"] = hop_vel
			_web_auto_release[id] = true
			_web_reattach[id] = {"timer": 0.18, "next_idx": cur_idx + 1}
			fire_event(actor, "WebSwingRelease")
	else:
		var past_last := (actor3.global_position.z <= anchor_pos.z - 2.05) and (vel.y > 1.2 or t_elapsed > 0.50)
		if past_last and t_elapsed >= 0.30:
			var vx_roof := clampf((12.0 - actor3.global_position.x) * 1.2, -1.5, 1.5)
			var vz_roof := clampf(vel.z, -3.50, -3.40)
			var vy_roof := clampf(vel.y, 4.75, 4.95)
			var roof_vel := Vector3(vx_roof, vy_roof, vz_roof)
			actor3.velocity = roof_vel
			st_w["vel"] = roof_vel
			_web_auto_release[id] = true
			fire_event(actor, "WebSwingRelease")

func _end_web_swing(actor) -> void:
	var id := _aid(actor)
	if _web_swing.has(id):
		var st_w: Dictionary = _web_swing[id]
		var rig_w: Skeleton3D = st_w.get("rig", null)
		var cb_w: Variant = st_w.get("sync_cb", Callable())
		if is_instance_valid(rig_w) and cb_w is Callable and (cb_w as Callable).is_valid():
			if rig_w.skeleton_updated.is_connected(cb_w as Callable):
				rig_w.skeleton_updated.disconnect(cb_w as Callable)
		var line_mi = st_w.get("line", null)
		if is_instance_valid(line_mi):
			line_mi.queue_free()
		_web_swing.erase(id)
	_web_auto_release.erase(id)
	set_var(actor, "WebSwingActive", false)
	if not bool(get_var(actor, "CarryingBody", false)):
		set_var(actor, "HandIkOn", false)
		set_var(actor, "HandIkWeight", 0.0)

func _begin_slope_slide(actor) -> void:
	var id := _aid(actor)
	var actor3 := actor as CharacterBody3D
	if not is_instance_valid(actor3):
		return
	var hspd := Vector2(actor3.velocity.x, actor3.velocity.z).length()
	var spd := maxf(5.5, hspd)
	var fwd := Vector3(-actor3.global_basis.z.x, 0.0, -actor3.global_basis.z.z)
	fwd = fwd.normalized() if fwd.length_squared() > 0.001 else Vector3.FORWARD
	_slope_slide[id] = {"speed": spd, "on_slope": false, "dir": fwd}
	set_var(actor, "SlideSpeed", spd)
	set_var(actor, "CoverCrouched", false)
	log_script(actor, "Grand: SlopeSlide started spd=%.2f" % spd)

func _tick_slope_slide(actor, dt: float) -> void:
	var id := _aid(actor)
	if not _slope_slide.has(id):
		_begin_slope_slide(actor)
	var st_s: Dictionary = _slope_slide[id]
	var actor3 := actor as CharacterBody3D
	var space := actor3.get_world_3d().direct_space_state
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		actor3.global_position + Vector3.UP * 0.85,
		actor3.global_position - Vector3.UP * 1.80, 1, [actor3.get_rid()]))
	var spd := float(st_s["speed"])
	var model_n := actor3.get_node_or_null("Model") as Node3D
	var on_slope_now: bool = not hit.is_empty() and float(hit.normal.y) < 0.96
	if on_slope_now:
		st_s["on_slope"] = true
		var n: Vector3 = (hit.normal as Vector3).normalized()
		var slope_dir := Vector3.DOWN.slide(n).normalized()
		var sin_t := clampf(sqrt(maxf(0.0, 1.0 - n.y * n.y)), 0.1, 0.95)
		spd = minf(14.5, spd + (23.0 * sin_t - 0.12 * spd) * dt)
		st_s["speed"] = spd
		st_s["dir"] = slope_dir
		set_var(actor, "SlideSpeed", spd)
		var carve := 0.0
		if "actions" in actor:
			var acts = actor.actions
			carve = (float(acts.has("right")) - float(acts.has("left"))) * 2.0
		var side := Vector3.UP.cross(slope_dir).normalized()
		var next_pos := actor3.global_position + (slope_dir * spd + side * carve) * dt
		var snap := space.intersect_ray(PhysicsRayQueryParameters3D.create(
			Vector3(next_pos.x, next_pos.y + 1.0, next_pos.z),
			Vector3(next_pos.x, next_pos.y - 2.0, next_pos.z), 1, [actor3.get_rid()]))
		if not snap.is_empty():
			next_pos.y = float(snap.position.y)
		actor3.global_position = next_pos
		actor3.velocity = slope_dir * spd
		var hdir := Vector3(slope_dir.x, 0.0, slope_dir.z)
		if hdir.length_squared() > 0.001:
			var tyaw := atan2(-hdir.x, -hdir.z)
			actor3.rotation.y = lerp_angle(actor3.rotation.y, tyaw, 1.0 - exp(-dt * 12.0))
			if "orbit" in actor:
				actor.orbit = actor3.rotation.y
			if "heading" in actor:
				actor.heading = actor3.rotation.y
		if is_instance_valid(model_n):
			model_n.rotation.x = lerpf(model_n.rotation.x, asin(sin_t), 1.0 - exp(-dt * 10.0))
	else:
		var fwd: Vector3 = st_s["dir"]
		var hfwd := Vector3(fwd.x, 0.0, fwd.z)
		hfwd = hfwd.normalized() if hfwd.length_squared() > 0.001 else Vector3.FORWARD
		if bool(st_s["on_slope"]):
			spd = move_toward(spd, 0.0, 14.5 * dt)
			st_s["speed"] = spd
			set_var(actor, "SlideSpeed", spd)
		var next_flat := actor3.global_position + hfwd * spd * dt
		if not hit.is_empty():
			next_flat.y = float(hit.position.y)
		actor3.global_position = next_flat
		actor3.velocity = hfwd * spd
		if is_instance_valid(model_n):
			model_n.rotation.x = lerpf(model_n.rotation.x, 0.0, 1.0 - exp(-dt * 10.0))
		if bool(st_s["on_slope"]) and spd <= 2.4:
			fire_event(actor, "SlideDone")

func _end_slope_slide(actor) -> void:
	_slope_slide.erase(_aid(actor))
	var actor3 := actor as Node3D
	if is_instance_valid(actor3):
		var model_n := actor3.get_node_or_null("Model") as Node3D
		if is_instance_valid(model_n):
			model_n.rotation.x = 0.0
	set_var(actor, "SlideSpeed", 0.0)
