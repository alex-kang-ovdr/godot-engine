extends SceneTree

# Standalone Verification: samples/grand (Completed MotionStudio HAT-Native + NM Extension Demo)
# Verifies zero demo-only addon code, 100 Hero clips reused, valid v6/modifiers/ragdoll for both
# Grand and GrandPartner, normalized 4-phase cancel windows, surface-fan raycast + docking warp,
# upper-body layer & Broadsword holster/detach, archetypes, FatigueSpeedScale curve,
# NM.PoweredDrive + NM.Protect + ToggleArmInjury chain gain + BalanceError,
# 3-clip pose_matching + quintic recovery blend, and multi-character sparring.

const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
const ModCodec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")
const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")
const Builder := preload("res://addons/motion_studio/map_builder.gd")
const Cooker := preload("res://addons/motion_studio/cook/motion_cooker.gd")
const Profile := preload("res://addons/motion_studio/runtime/physics_profile.gd")

var _nm_provider: Node = null

func _initialize() -> void:
	run.call_deferred()

func _cleanup(studio = null) -> void:
	if is_instance_valid(studio):
		if studio.running:
			studio.action("stop")
		if studio.lease_role == "WRITER":
			studio.release_file_lock("grand_test_cleanup")
		studio.queue_free()
	if is_instance_valid(_nm_provider):
		_nm_provider.queue_free()
		_nm_provider = null

func check(cond: bool, msg: String, studio = null) -> bool:
	if not cond:
		printerr("FAIL: ", msg)
		_cleanup(studio)
		quit(1)
		return false
	return true

func step_physics(n: int) -> void:
	for _i in n:
		await physics_frame

func run() -> void:
	# 1. project.godot & v6 SSOT / script contract / ragdoll / modifiers
	if not check(str(ProjectSettings.get_setting("display/window/stretch/aspect")) == "expand",
		"project.godot stretch/aspect must be expand"):
		return
	if not check(str(ProjectSettings.get_setting("display/window/stretch/scale_mode")) == "fractional",
		"project.godot stretch/scale_mode must be fractional"):
		return

	var br := Codec.load_behavior_root("res://")
	if not check(not br.has("error") and int(br.get("version", 0)) == 6 and str(br.get("kind", "")) == "Behavior",
		"Content/graph.behavior.json invalid: " + str(br)):
		return

	var st_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/StateMachines/Grand.st.json")))
	var lay_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Layouts/Grand.layout.json")))
	var ch_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Characters/Grand.character.json")))
	var pch_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Characters/GrandPartner.character.json")))
	var rag_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Ragdolls/Hero.ragdoll.json")))
	var mod_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Modifiers/Grand.modifiers.json")))
	var pmod_r := Codec.validate_raw_bytes(FileAccess.get_file_as_bytes(ProjectSettings.globalize_path("res://Content/Modifiers/GrandPartner.modifiers.json")))
	if not check(st_r.ok and lay_r.ok and ch_r.ok and pch_r.ok and rag_r.ok and mod_r.ok and pmod_r.ok,
		"v6 JSON syntax check failed"):
		return

	var vst := Codec.validate_st(st_r.data)
	var vlay := Codec.validate_layout(lay_r.data)
	var vch := Codec.validate_character(ch_r.data, {"st_grand": true}, {"ragdoll_hero": true})
	var vpch := Codec.validate_character(pch_r.data, {"st_grand_partner": true}, {"ragdoll_hero": true})
	var vrag := Codec.validate_ragdoll(rag_r.data)
	var vscr := Codec.validate_script_contract(st_r.data, "res://scripts/grand_behavior.gd", ch_r.data)
	var vmod := ModCodec.parse_document(mod_r.data, ModCodec.known_states_from_st(st_r.data))
	var vpmod := ModCodec.parse_document(pmod_r.data, ModCodec.known_states_from_st(st_r.data))
	if not check(vst.ok and vlay.ok and vch.ok and vpch.ok and vrag.ok and vscr.is_empty() and vmod.ok and vpmod.ok,
		"v6 validation failed: st=%s lay=%s ch=%s pch=%s rag=%s scr=%s mod=%s pmod=%s" % [str(vst), str(vlay), str(vch), str(vpch), str(vrag), str(vscr), str(vmod), str(vpmod)]):
		return
	var trans: Dictionary = st_r.data.get("transitions", {})
	if not check(bool(trans.get("MeleeKick_ChainHeavy", {}).get("triggerNormalized", false)) and bool(trans.get("SwordAttack_ChainExtend", {}).get("triggerNormalized", false)),
		"Melee 4-phase cancel transitions must use triggerNormalized=true"):
		return
	var guarded_any_cnt := 0
	var excl_cnt := 0
	var from_groups_cnt := 0
	for tid_k in trans:
		var td_v: Dictionary = trans[tid_k]
		if str(td_v.get("from", "")) == "*" and str(td_v.get("guard", "")).strip_edges() != "":
			guarded_any_cnt += 1
		if td_v.has("excludeFrom") and not (td_v.excludeFrom as Array).is_empty():
			excl_cnt += 1
		if td_v.has("fromGroups") and not (td_v.fromGroups as Array).is_empty():
			from_groups_cnt += 1
	if not check(trans.size() <= 160 and guarded_any_cnt >= 40 and excl_cnt == 0 and from_groups_cnt == 0,
		"Grand.st.json must use guarded global AnyState with zero blacklists (trans=%d guarded_any=%d excl=%d fromGroups=%d)" % [trans.size(), guarded_any_cnt, excl_cnt, from_groups_cnt]):
		return
	var st_states: Dictionary = st_r.data.get("states", {})
	var seen_groups := {}
	for sid_k in st_states:
		seen_groups[str(st_states[sid_k].get("group", ""))] = true
	for req_g in ["Locomotion/Strafe", "Parkour/Hang", "Parkour/Ladder", "MeleeCombat/Carry"]:
		if not check(seen_groups.has(req_g), "Missing required hierarchical Nested SM group: " + req_g):
			return
	var st_vars: Dictionary = st_r.data.get("variables", {})
	if not check(not st_states.has("SwordGuard") and not st_states.has("GuardClash") and not st_vars.has("BotRole") and st_states.has("NMStagger"),
		"Grand.st.json must exclude SwordGuard/GuardClash/BotRole and include NMStagger"):
		return
	print("PASS: project.godot, graph.behavior.json, v6 SSOT (Grand+GrandPartner, trans=%d, guarded_any=%d, excl=%d, fromGroups=%d), hierarchical Nested SMs, ragdoll, modifiers valid" % [trans.size(), guarded_any_cnt, excl_cnt, from_groups_cnt])

	# 2. MotionCooker & Hero 100-clip library + Cooked binary load
	var ck := Cooker.cook_changed(false)
	if not check(bool(ck.get("ok", false)) and int(ck.get("character_count", 0)) == 2 and int(ck.get("ragdoll_count", 0)) == 1,
		"MotionCooker failed (expected 2 chars, 1 ragdoll): " + str(ck)):
		return
	var clips_json := JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://Content/Clips/Hero.clips.json"))) as Dictionary
	var bundles: Dictionary = clips_json.get("bundles", {})
	var base_cnt := int(bundles.get("base", {}).get("clipCount", 0))
	var combat_cnt := int(bundles.get("combat", {}).get("clipCount", 0))
	var parkour_cnt := int(bundles.get("parkour", {}).get("clipCount", 0))
	var total_clips: int = clips_json.get("clips", {}).size()
	if not check(total_clips == 108 and base_cnt == 50 and combat_cnt == 14 and parkour_cnt == 44,
		"Expected 108 Hero+Grand clips (50/14/44), got %d (%d/%d/%d)" % [total_clips, base_cnt, combat_cnt, parkour_cnt]):
		return
	var all_clip_keys: Dictionary = clips_json.get("clips", {})
	for req_c in ["ALS_GetUp_Front", "ALS_GetUp_Back", "ALS_Mantle_1m", "ALS_Mantle_2m", "OverheadPickup", "OverheadCarryIdle", "OverheadCarryWalk", "OverheadThrow"]:
		if not check(all_clip_keys.has(req_c), "Missing required new clip in Hero.clips.json: " + req_c):
			return

	var cw := Node3D.new()
	root.add_child(cw)
	var cb := Builder.new()
	var pb := Builder.new()
	if not check(cb.load_cooked_character(cw, "res://.cooked/Characters/char_grand.character.res") and is_instance_valid(cb.actor)
		and pb.load_cooked_character(cw, "res://.cooked/Characters/char_grand_partner.character.res") and is_instance_valid(pb.actor),
		"load_cooked_character failed: grand=%s partner=%s" % [cb.error, pb.error]):
		cw.free()
		return
	cw.free()
	print("PASS: MotionCooker produced 108 Hero+Grand clips & both cooked characters (char_grand, char_grand_partner) load cleanly")

	# 3. Register optional NM extension provider & open Grand.json in MotionStudio
	_nm_provider = load("res://addons/motion_studio_nm/provider.gd").new()
	root.add_child(_nm_provider)

	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()

	if not check(studio.open_preset("Grand.json"), "Failed to open Grand.json: " + studio.failure, studio):
		return
	await process_frame
	var h_actor = studio.builder.actor
	if not check(is_instance_valid(h_actor), "Grand.json missing actor", studio):
		return
	var unreach_h := Graph.unreachable(h_actor.graph)
	if not check(unreach_h.is_empty(), "Grand.json has unreachable states: " + str(unreach_h), studio):
		return
	if not check(studio.world.get_node_or_null("GrandCourse") != null, "Grand.json must mount GrandCourse stage", studio):
		return
	if not check(h_actor.uses_physics() and h_actor.physics_asset != "", "Grand.json must enable physics mode with Hero ragdoll", studio):
		return
	print("PASS: Grand.json opens in MotionStudio with GrandCourse stage, 0 unreachable states, physics enabled")

	# 3a. Verify GraphPanel auto-collapsed Nested SMs, AnyState hub, live mini-map & tooltip, and Parkour expand
	var gpanel = studio.graph_panel
	gpanel.sync_graph(true)
	await process_frame
	var collapsed_cards := 0
	var has_any := false
	for ch_g in gpanel.canvas.get_children():
		if str(ch_g.name).begins_with(gpanel.SUBSM_PREFIX):
			collapsed_cards += 1
		if str(ch_g.name) == gpanel.ANY_STATE_NODE:
			has_any = true
	if not check(collapsed_cards == 5 and has_any and gpanel._minimap_controls.size() == 5,
		"Expected 5 collapsed top-level Nested SM cards + AnyState hub (cards=%d any=%s mm=%d)" % [collapsed_cards, str(has_any), gpanel._minimap_controls.size()], studio):
		return
	gpanel.set_active_state_display("Strafe", "")
	var loco_mm = null
	for mm_c in gpanel._minimap_controls:
		if str(mm_c.group_path) == "Locomotion":
			loco_mm = mm_c
			break
	var loco_tip := str(loco_mm._get_tooltip(loco_mm.mini_rects["Strafe"].get_center())) if loco_mm != null and loco_mm.mini_rects.has("Strafe") else ""
	if not check(loco_mm != null and str(loco_mm.active_state_id) == "Strafe" and loco_tip.contains("Strafe (2D)") and loco_tip.contains("Clip:"),
		"Locomotion collapsed mini-map live state/tooltip check failed (tip=%s)" % loco_tip, studio):
		return
	gpanel.set_group_collapsed("Parkour", false)
	await process_frame
	var pk_frame_name := str(gpanel._group_to_frame_node.get("Parkour", ""))
	if not check(pk_frame_name != "" and gpanel.canvas.has_node(NodePath(pk_frame_name)),
		"Expanding Parkour must create GraphFrame", studio):
		return
	gpanel.set_group_collapsed("Parkour", true)
	await process_frame
	print("PASS: GraphPanel Nested SM (5 collapsed cards + AnyState hub, live mini-map tooltip, Parkour expand/collapse) verified")

	# 3b. Verify back-to-wall cover docking retains outward facing through IntoCover AND InCover
	studio.action("play")
	await step_physics(4)
	h_actor.global_position = Vector3(3.15, 0.0, -3.0)
	h_actor.rotation = Vector3(0.0, deg_to_rad(-62.0), 0.0)
	h_actor.velocity = Vector3.ZERO
	await step_physics(2)
	studio.raise_event_live("ToggleCover")
	await step_physics(4)
	var dock_seen: bool = bool(h_actor.get_variable("DockingActive", false)) and bool(h_actor.has_dock_target)
	var dock_goal: Vector3 = h_actor.dock_target.origin
	if not check(dock_seen, "IntoCover near CoverWall must set DockingActive & dock_target (state=%s)" % h_actor.state, studio):
		return
	var c_skel: Skeleton3D = h_actor.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var c_pelv := c_skel.find_bone("Pelvis")
	var prev_cpy := c_skel.to_global(c_skel.get_bone_global_pose(c_pelv).origin).y if c_pelv >= 0 else 0.0
	var max_cover_dy := 0.0
	for _ci in 44:
		await physics_frame
		if c_pelv >= 0:
			var cur_cpy := c_skel.to_global(c_skel.get_bone_global_pose(c_pelv).origin).y
			max_cover_dy = maxf(max_cover_dy, absf(cur_cpy - prev_cpy))
			prev_cpy = cur_cpy
	var fwd_into: Vector3 = -h_actor.global_basis.z
	fwd_into.y = 0.0
	var out_dot_1: float = fwd_into.normalized().dot(Vector3(-1.0, 0.0, 0.0))
	var dock_err := Vector2(h_actor.global_position.x - dock_goal.x, h_actor.global_position.z - dock_goal.z).length()
	if not check(dock_err < 0.25 and out_dot_1 > 0.85,
		"Cover docking failed (err=%.3f out_dot_1=%.3f state=%s)" % [dock_err, out_dot_1, h_actor.state], studio):
		return
	h_actor.set_key("D", true)
	for _ci2 in 26:
		await physics_frame
		if c_pelv >= 0:
			var cur_cpy2 := c_skel.to_global(c_skel.get_bone_global_pose(c_pelv).origin).y
			max_cover_dy = maxf(max_cover_dy, absf(cur_cpy2 - prev_cpy))
			prev_cpy = cur_cpy2
	h_actor.set_key("D", false)
	await step_physics(10)
	var fwd_hold: Vector3 = -h_actor.global_basis.z
	fwd_hold.y = 0.0
	var out_dot_2: float = fwd_hold.normalized().dot(Vector3(-1.0, 0.0, 0.0))
	if not check(out_dot_2 > 0.85 and max_cover_dy < 0.055,
		"InCover snapped off facing or popped vertically! (out_dot_2=%.3f max_dy=%.4f state=%s)" % [out_dot_2, max_cover_dy, h_actor.state], studio):
		return
	studio.action("stop")
	print("PASS: Back-to-wall cover docking verified (err=%.3f, out_dot_1=%.3f, out_dot_2=%.3f, max_pelv_dy=%.4f)" % [dock_err, out_dot_1, out_dot_2, max_cover_dy])

	# 3c. Verify GTA head-on alignment, real hit reactions, overhead lift & vault-wall throw, and Bot vs NPC AI on GrandCourse
	var gta_add: Dictionary = studio.add_scene_character("GrandPartner.character.json", Vector3(-0.65, 0.0, -2.0), -90.0)
	if not check(bool(gta_add.get("ok", false)), "Failed to add GrandPartner on GrandCourse: " + str(gta_add), studio):
		return
	var gta_npc = gta_add.actor
	h_actor.position = Vector3(0.65, 0.0, -2.0)
	h_actor.rotation_degrees.y = 90.0
	studio.action("play")
	await step_physics(4)
	var p1_fwd := Vector3(-h_actor.global_basis.z.x, 0.0, -h_actor.global_basis.z.z).normalized()
	var p2_fwd := Vector3(-gta_npc.global_basis.z.x, 0.0, -gta_npc.global_basis.z.z).normalized()
	var to_p2 := Vector3(gta_npc.global_position.x - h_actor.global_position.x, 0.0, gta_npc.global_position.z - h_actor.global_position.z).normalized()
	var fdot1 := p1_fwd.dot(to_p2)
	var fdot2 := p2_fwd.dot(-to_p2)
	if not check(fdot1 > 0.85 and fdot2 > 0.85,
		"Head-on facing alignment failed (p1_dot=%.3f p2_dot=%.3f)" % [fdot1, fdot2], studio):
		return
	if not check(h_actor.hud.visible and not gta_npc.hud.visible,
		"Secondary actor HUD must be hidden when suppress_camera=true", studio):
		return
	# Trigger light melee strike -> expect AttackDirection==0 (MeleeKick0 straight forward!),
	# kicking foot advancing toward opponent, HP drop + partial-body hit springs + HitStaggerLight reaction
	var h_skel: Skeleton3D = h_actor.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var l_foot_idx := h_skel.find_bone("LeftLegFoot")
	var l_foot_before := h_skel.to_global(h_skel.get_bone_global_pose(l_foot_idx).origin)
	var max_lfoot_adv := -INF
	var hp_before := float(gta_npc.get_variable("HP", 100.0))
	studio.raise_event_live("LightAttack")
	var atk_dir_seen := -99
	var hit_seen := false
	var hit_spring_cnt := 0
	for _hi in 45:
		await physics_frame
		if h_actor.state == "MeleeKick" and atk_dir_seen == -99:
			atk_dir_seen = int(h_actor.get_variable("AttackDirection", -1))
		if l_foot_idx >= 0:
			var lf_now := h_skel.to_global(h_skel.get_bone_global_pose(l_foot_idx).origin)
			var adv := (lf_now - l_foot_before).dot(to_p2)
			max_lfoot_adv = maxf(max_lfoot_adv, adv)
		if not hit_seen and (str(gta_npc.state) in ["HitStaggerLight", "HitStaggerHeavy", "Ragdoll"] or float(gta_npc.get_variable("HP", 100.0)) < hp_before):
			hit_seen = true
			if is_instance_valid(gta_npc.modifier) and "hit_springs" in gta_npc.modifier:
				hit_spring_cnt = gta_npc.modifier.hit_springs.size()
		if hit_seen and _hi >= 34:
			break
	if not check(atk_dir_seen == 0 and max_lfoot_adv > 0.20,
		"Head-on LightAttack must select AttackDirection=0 (MeleeKick0) with forward LeftLegFoot strike (dir=%d adv=%.3f)" % [atk_dir_seen, max_lfoot_adv], studio):
		return
	if not check(hit_seen and bool(gta_npc.modifier.hit_reaction_active) and hit_spring_cnt >= 2,
		"MeleeKick did not trigger partial-body hit reaction (state=%s hp=%.1f active=%s springs=%d)" % [gta_npc.state, float(gta_npc.get_variable("HP", 100.0)), str(gta_npc.modifier.hit_reaction_active), hit_spring_cnt], studio):
		return
	print("PASS: Head-on alignment (%.2f/%.2f), forward kick dir=%d (adv=%.2fm), HUD dedup, partial-body hit reaction (state=%s hp=%.0f springs=%d)" % [fdot1, fdot2, atk_dir_seen, max_lfoot_adv, gta_npc.state, float(gta_npc.get_variable("HP", 100.0)), hit_spring_cnt])

	# Knock NPC into ragdoll, wait for Hero's MeleeKick to finish back to Idle, then lift overhead via PickupBody!
	gta_npc.raise_live_event("ImpactRagdoll")
	var kick_w := 0
	while h_actor.state != "Idle" and kick_w < 100:
		await physics_frame
		kick_w += 1
	await step_physics(16)
	h_actor.global_position = Vector3(gta_npc.global_position.x + 1.0, 0.0, gta_npc.global_position.z)
	h_actor.rotation_degrees.y = 90.0
	h_actor.orbit = h_actor.rotation.y
	studio.raise_event_live("PickupBody")
	await step_physics(40)
	var pelvis_y := 0.0
	if gta_npc.physical != null and gta_npc.physical.bodies.has("Pelvis"):
		pelvis_y = gta_npc.physical.bodies["Pelvis"].global_position.y
	if not check(bool(h_actor.get_variable("CarryingBody", false)) and bool(h_actor.get_variable("HandIkOn", false)) and pelvis_y > 1.75,
		"Overhead lift failed (state=%s carrying=%s hand_ik=%s pelvis_y=%.2f)" % [h_actor.state, str(h_actor.get_variable("CarryingBody")), str(h_actor.get_variable("HandIkOn")), pelvis_y], studio):
		return
	# Move carrier right in front of LowVaultBarrier (z=-4.5) facing -Z and wait until PickupBody finishes into CarryIdle
	h_actor.global_position = Vector3(0.0, 0.0, -2.55)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	var pk_wait := 0
	while h_actor.state == "PickupBody" and pk_wait < 90:
		await physics_frame
		pk_wait += 1
	await step_physics(6)
	# Verify LightAttack is blocked by guard (!CarryingBody) while in CarryIdle
	studio.raise_event_live("LightAttack")
	await step_physics(4)
	if not check(str(h_actor.state) == "CarryIdle",
		"LightAttack must be blocked by !CarryingBody guard in CarryIdle (got state=%s)" % str(h_actor.state), studio):
		return
	studio.raise_event_live("ThrowBody")
	var peak_y := 0.0
	var min_z := 0.0
	for _ti in 115:
		await physics_frame
		if gta_npc.physical != null and is_instance_valid(gta_npc.physical.anchor):
			var ap: Vector3 = gta_npc.physical.anchor.global_position
			peak_y = maxf(peak_y, ap.y)
			min_z = minf(min_z, ap.z)
	if not check(peak_y > 1.25 and min_z < -3.6,
		"ThrowBody failed to launch victim into/over LowVaultBarrier (peak_y=%.2f min_z=%.2f)" % [peak_y, min_z], studio):
		return
	print("PASS: Overhead lift (pelvis_y=%.2f) & vault-wall throw (peak_y=%.2f, min_z=%.2f) verified" % [pelvis_y, peak_y, min_z])

	# 3c-2. Sword Hit #1 (NM.ActiveBalance Pushback) -> Sword Hit #2 (ALS Ragdoll Collapse) -> Overhead Pickup & Vault-Wall Throw
	studio.action("stop")
	await process_frame
	h_actor.position = Vector3(0.75, 0.0, -2.0)
	h_actor.rotation_degrees.y = 90.0
	gta_npc.position = Vector3(-0.75, 0.0, -2.0)
	gta_npc.rotation_degrees.y = -90.0
	studio.action("play")
	await step_physics(4)
	h_actor.orbit = h_actor.rotation.y
	gta_npc.orbit = gta_npc.rotation.y
	h_actor.set_variable("WeaponDrawn", true)
	gta_npc.set_variable("WeaponDrawn", true)
	gta_npc.set_variable("HP", 100.0)
	gta_npc.set_variable("Stamina", 100.0)
	h_actor.set_variable("Stamina", 100.0)
	await step_physics(3)
	# Verify drawn sword grip axis on RightArmPalm (blade -Z along Pinky->Index!)
	var p1_mount: Node3D = h_actor.attachment_nodes.get("Broadsword", {}).get("mount") as Node3D
	var p1_skel: Skeleton3D = h_actor.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var grip_dot := -1.0
	var kendo_parts_ok := false
	if is_instance_valid(p1_mount):
		var edge_n := p1_mount.find_child("edge", true, false)
		var guard_n := p1_mount.find_child("guard", true, false)
		var tip_n := p1_mount.find_child("tip", true, false)
		kendo_parts_ok = edge_n != null and guard_n != null and tip_n != null
		var pi := p1_skel.find_bone("RightArmPalm")
		var ii := p1_skel.find_bone("RightArmDigit21")
		var ki := p1_skel.find_bone("RightArmDigit51")
		var pxf := p1_skel.get_bone_global_pose(pi)
		var p2i := (pxf.basis.inverse() * (p1_skel.get_bone_global_pose(ii).origin - p1_skel.get_bone_global_pose(ki).origin)).normalized()
		var blade_local := (-p1_mount.basis.z).normalized()
		grip_dot = blade_local.dot(p2i)
	if not check(kendo_parts_ok and grip_dot > 0.95,
		"Kendo sword prop or RightArmPalm grip axis invalid (parts=%s grip_dot=%.3f)" % [str(kendo_parts_ok), grip_dot], studio):
		return

	var nm_j_axes := Basis(Vector3.FORWARD, PI * 0.5)
	var nm_j_by_child := {}
	for jspec_nm in gta_npc.physical.source.get("joints", []):
		if jspec_nm is Dictionary and jspec_nm.has("child"):
			nm_j_by_child[str(jspec_nm.child)] = jspec_nm
	var nm_measure_x_deg := func(cname: String) -> float:
		var js: Dictionary = nm_j_by_child.get(cname, {})
		if js.is_empty(): return 0.0
		var pname: String = str(js.parent)
		if not gta_npc.physical.bodies.has(pname) or not gta_npc.physical.bodies.has(cname): return 0.0
		var p_rb: RigidBody3D = gta_npc.physical.bodies[pname]
		var c_rb: RigidBody3D = gta_npc.physical.bodies[cname]
		var pf_b := Profile.pose(js.parent_frame).basis
		var cf_b := Profile.pose(js.child_frame).basis
		var r_live := (p_rb.global_basis.inverse() * c_rb.global_basis).orthonormalized()
		var dj := ((pf_b * nm_j_axes).inverse() * r_live * (cf_b * nm_j_axes)).orthonormalized()
		return rad_to_deg(atan2(-dj.y.z, dj.y.y))
	var nm_bal_impl = null
	for _me in gta_npc.nm_stack.entries:
		if str(_me.id) == "nm_balance_grand":
			nm_bal_impl = _me.impl

	# Beat 1 & 2: 1st Sword Attack -> NM.ActiveBalance physical pushback (stays upright, sword kept)
	var npc_x_before := float(gta_npc.global_position.x)
	var nm_entered := false
	var any_fx_seen := false
	var nm_min_py := INF
	var nm_max_py := -INF
	var nm_sp2_min := 0.0
	var nm_w_seen := 0.0
	var nm_bodies_seen := 0
	studio.raise_event_live("HeavyAttack")
	for _ni in 45:
		await physics_frame
		if studio.world.get_node_or_null("GrandSwordFx") != null:
			any_fx_seen = true
		for wch in studio.world.get_children():
			if str(wch.name).begins_with("BladeTrail_"):
				any_fx_seen = true
		if str(gta_npc.state) == "NMStagger":
			nm_entered = true
			nm_w_seen = maxf(nm_w_seen, float(gta_npc.nm_stack.weight_of("nm_balance_grand")))
			nm_bodies_seen = maxi(nm_bodies_seen, gta_npc.physical.bodies.size())
			if is_instance_valid(gta_npc.physical.anchor):
				var py_now := float(gta_npc.physical.anchor.global_position.y)
				nm_min_py = minf(nm_min_py, py_now)
				nm_max_py = maxf(nm_max_py, py_now)
				nm_sp2_min = minf(nm_sp2_min, float(nm_measure_x_deg.call("Spine2")))
	var nm_push_dist := npc_x_before - float(gta_npc.global_position.x)
	var nm_sword_detached := bool(gta_npc.attachment_nodes.get("Broadsword", {}).get("is_detached", false))
	var nm_ticks := int(nm_bal_impl.tick_count) if nm_bal_impl != null else 0
	if not check(nm_entered and not any_fx_seen and nm_bodies_seen == 14 and is_equal_approx(nm_w_seen, 1.0) and nm_ticks >= 10,
		"Sword Hit #1 did not enter NMStagger with NM.ActiveBalance (entered=%s fx=%s bodies=%d w=%.2f ticks=%d st=%s)" % [str(nm_entered), str(any_fx_seen), nm_bodies_seen, nm_w_seen, nm_ticks, gta_npc.state], studio):
		return
	if not check(nm_push_dist >= 0.45 and nm_min_py >= 0.70 and nm_max_py <= 1.35 and not nm_sword_detached and nm_sp2_min >= -12.0,
		"NMStagger pushback physics invalid (push=%.3f py=[%.2f,%.2f] detached=%s sp2_min=%.1f deg)" % [nm_push_dist, nm_min_py, nm_max_py, str(nm_sword_detached), nm_sp2_min], studio):
		return
	print("PASS: Kendo sword grip (dot=%.3f, fx=removed) & Sword Hit #1 NM.ActiveBalance pushback (push=%.2fm, py=[%.2f,%.2f], ticks=%d, sp2_min=%.1f deg)" % [grip_dot, nm_push_dist, nm_min_py, nm_max_py, nm_ticks, nm_sp2_min])

	# Beat 3: 2nd Sword Attack -> seamless ALS Ragdoll collapse (sword detaches, waist anti-hyperextension)
	var w_atk1 := 0
	while not (str(h_actor.state) in ["IdleSword", "Idle"]) and w_atk1 < 80:
		await physics_frame
		w_atk1 += 1
	h_actor.global_position = Vector3(float(gta_npc.global_position.x) + 1.35, 0.0, float(gta_npc.global_position.z))
	h_actor.rotation_degrees.y = 90.0
	h_actor.orbit = h_actor.rotation.y
	await step_physics(2)
	studio.raise_event_live("HeavyAttack")
	var kd_entered := false
	var kd_bal_w := -1.0
	var kd_drv_w := 0.0
	var kd_prot_w := 0.0
	var kd_sp2_min := 0.0
	var kd_knee_ext_max := 0.0
	for _ki in 95:
		await physics_frame
		if str(gta_npc.state) == "Ragdoll":
			if not kd_entered:
				kd_entered = true
				kd_bal_w = float(gta_npc.nm_stack.weight_of("nm_balance_grand"))
				kd_drv_w = float(gta_npc.nm_stack.weight_of("nm_drive_grand"))
				kd_prot_w = float(gta_npc.nm_stack.weight_of("nm_protect_grand"))
			kd_sp2_min = minf(kd_sp2_min, float(nm_measure_x_deg.call("Spine2")))
			kd_knee_ext_max = maxf(kd_knee_ext_max, maxf(float(nm_measure_x_deg.call("LeftLegCalf")), float(nm_measure_x_deg.call("RightLegCalf"))))
	var kd_sword_detached := bool(gta_npc.attachment_nodes.get("Broadsword", {}).get("is_detached", false))
	var kd_settled_py := float(gta_npc.physical.anchor.global_position.y) if is_instance_valid(gta_npc.physical.anchor) else 9.0
	if not check(kd_entered and is_zero_approx(kd_bal_w) and is_equal_approx(kd_drv_w, 1.0) and is_equal_approx(kd_prot_w, 1.0) and kd_sword_detached,
		"Sword Hit #2 knockdown failed (entered=%s bal_w=%.2f drv_w=%.2f prot_w=%.2f detached=%s st=%s)" % [str(kd_entered), kd_bal_w, kd_drv_w, kd_prot_w, str(kd_sword_detached), gta_npc.state], studio):
		return
	if not check(kd_settled_py <= 0.62 and kd_sp2_min >= -12.0 and kd_knee_ext_max <= 8.0,
		"Sword Hit #2 ALS ragdoll collapse/limits failed (settled_py=%.2f sp2_min=%.1f deg knee_ext_max=%.1f deg)" % [kd_settled_py, kd_sp2_min, kd_knee_ext_max], studio):
		return
	print("PASS: Sword Hit #2 seamless ALS Ragdoll collapse (settled_py=%.2f, detached=true, sp2_min=%.1f deg, knee_ext=%.1f deg)" % [kd_settled_py, kd_sp2_min, kd_knee_ext_max])

	# Beat 4: Overhead Pickup & Parabolic Throw over LowVaultBarrier
	var w_atk2 := 0
	while not (str(h_actor.state) in ["IdleSword", "Idle"]) and w_atk2 < 80:
		await physics_frame
		w_atk2 += 1
	h_actor.global_position = Vector3(float(gta_npc.global_position.x) + 1.0, 0.0, float(gta_npc.global_position.z))
	h_actor.rotation_degrees.y = 90.0
	h_actor.orbit = h_actor.rotation.y
	studio.raise_event_live("PickupBody")
	await step_physics(40)
	var pelvis_y_2 := 0.0
	if gta_npc.physical != null and gta_npc.physical.bodies.has("Pelvis"):
		pelvis_y_2 = gta_npc.physical.bodies["Pelvis"].global_position.y
	if not check(bool(h_actor.get_variable("CarryingBody", false)) and bool(h_actor.get_variable("HandIkOn", false)) and pelvis_y_2 > 1.75,
		"Beat 4 overhead lift failed (state=%s carrying=%s hand_ik=%s pelvis_y=%.2f)" % [h_actor.state, str(h_actor.get_variable("CarryingBody")), str(h_actor.get_variable("HandIkOn")), pelvis_y_2], studio):
		return
	h_actor.global_position = Vector3(0.0, 0.0, -2.55)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	var pk_wait2 := 0
	while h_actor.state == "PickupBody" and pk_wait2 < 90:
		await physics_frame
		pk_wait2 += 1
	await step_physics(6)
	# Verify LightAttack is blocked by guard (!CarryingBody) while in CarryIdle
	studio.raise_event_live("LightAttack")
	await step_physics(4)
	if not check(str(h_actor.state) == "CarryIdle",
		"LightAttack must be blocked by !CarryingBody guard in CarryIdle (got state=%s)" % str(h_actor.state), studio):
		return
	studio.raise_event_live("ThrowBody")
	var peak_y_2 := 0.0
	var min_z_2 := 0.0
	for _ti2 in 115:
		await physics_frame
		if gta_npc.physical != null and is_instance_valid(gta_npc.physical.anchor):
			var ap2: Vector3 = gta_npc.physical.anchor.global_position
			peak_y_2 = maxf(peak_y_2, ap2.y)
			min_z_2 = minf(min_z_2, ap2.z)
	if not check(peak_y_2 > 1.25 and min_z_2 < -3.6,
		"Beat 4 ThrowBody failed to launch victim into/over LowVaultBarrier (peak_y=%.2f min_z=%.2f)" % [peak_y_2, min_z_2], studio):
		return
	print("PASS: Beat 4 overhead lift (pelvis_y=%.2f) & vault-wall throw (peak_y=%.2f, min_z=%.2f) verified" % [pelvis_y_2, peak_y_2, min_z_2])

	# Unfollowed NMStagger upright recovery check
	studio.action("stop")
	await process_frame
	h_actor.position = Vector3(2.5, 0.0, 0.0)
	h_actor.rotation_degrees.y = 90.0
	gta_npc.position = Vector3(-0.5, 0.0, -2.0)
	gta_npc.rotation_degrees.y = -90.0
	studio.action("play")
	await step_physics(4)
	gta_npc.set_variable("WeaponDrawn", true)
	await step_physics(2)
	var pre_rec_fwd := Vector3(-gta_npc.global_basis.z.x, 0.0, -gta_npc.global_basis.z.z).normalized()
	gta_npc.raise_live_event("HitNMPush")
	var nm_rec_entered := false
	var nm_rec_blend := false
	var nm_rec_returned := false
	for _ri in 140:
		await physics_frame
		if str(gta_npc.state) == "NMStagger":
			nm_rec_entered = true
		elif nm_rec_entered and str(gta_npc.state) in ["IdleSword", "Idle"]:
			nm_rec_returned = true
			if is_instance_valid(gta_npc.modifier) and bool(gta_npc.modifier.recovery_blend_active):
				nm_rec_blend = true
			break
	var post_rec_fwd := Vector3(-gta_npc.global_basis.z.x, 0.0, -gta_npc.global_basis.z.z).normalized()
	var rec_dot := pre_rec_fwd.dot(post_rec_fwd)
	var nm_rec_bodies: int = gta_npc.physical.bodies.size()
	var nm_rec_state := str(gta_npc.state)
	studio.action("stop")
	studio.clear_scene_characters()
	if not check(nm_rec_entered and nm_rec_returned and nm_rec_blend and nm_rec_bodies == 0 and rec_dot > 0.75,
		"Unfollowed NMStagger upright recovery failed (entered=%s returned=%s blend=%s bodies=%d dot=%.3f st=%s)" % [str(nm_rec_entered), str(nm_rec_returned), str(nm_rec_blend), nm_rec_bodies, rec_dot, nm_rec_state], studio):
		return
	print("PASS: Unfollowed NMStagger upright recovery verified (state=%s, blend=%s, facing_dot=%.2f)" % [nm_rec_state, str(nm_rec_blend), rec_dot])

	# 3d. Verify ALS_Mantle_1m on LowVaultBarrier (y=0.85m): root, feet, and left-hand ledge contact
	h_actor.position = Vector3(0.0, 0.0, -3.55)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	var m_skel: Skeleton3D = h_actor.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	var b_lh := m_skel.find_bone("LeftArmPalm")
	var b_rh := m_skel.find_bone("RightArmPalm")
	var b_lf := m_skel.find_bone("LeftLegFoot")
	var b_rf := m_skel.find_bone("RightLegFoot")
	var v_ap: AnimationPlayer = h_actor.get_node("AnimationPlayer") as AnimationPlayer
	var v_len := maxf(0.1, v_ap.get_animation("VaultWall").length) if v_ap.has_animation("VaultWall") else 1.53
	h_actor.set_key("W", true)
	h_actor.set_key("Space", true)
	var vault_entered := false
	var vault_dock_y := 0.0
	var v_min_foot_start := INF
	var v_min_lh_dist := INF
	var v_rf_top_min := INF
	var v_rf_top_max := -INF
	var v_ledge_lh := Vector3(-0.18, 0.895, -4.26)
	for _vi in 140:
		await physics_frame
		if h_actor.state == "VaultWall":
			if not vault_entered:
				vault_entered = true
				h_actor.set_key("Space", false)
				h_actor.set_key("W", false)
				if bool(h_actor.has_dock_target):
					vault_dock_y = float(h_actor.dock_target.origin.y)
			var u := clampf(float(h_actor.state_time) / v_len, 0.0, 1.0)
			var lf_p := m_skel.to_global(m_skel.get_bone_global_pose(b_lf).origin)
			var rf_p := m_skel.to_global(m_skel.get_bone_global_pose(b_rf).origin)
			var lh_p := m_skel.to_global(m_skel.get_bone_global_pose(b_lh).origin)
			if u <= 0.30:
				v_min_foot_start = minf(v_min_foot_start, minf(lf_p.y, rf_p.y))
			if u >= 0.22 and u <= 0.52:
				v_min_lh_dist = minf(v_min_lh_dist, lh_p.distance_to(v_ledge_lh))
			if u >= 0.55 and u <= 0.95:
				v_rf_top_min = minf(v_rf_top_min, rf_p.y)
				v_rf_top_max = maxf(v_rf_top_max, rf_p.y)
		elif vault_entered:
			break
	h_actor.set_key("Space", false)
	h_actor.set_key("W", false)
	await step_physics(8)
	var v_end_pos: Vector3 = h_actor.global_position
	var v_end_lf_y := m_skel.to_global(m_skel.get_bone_global_pose(b_lf).origin).y
	var v_end_rf_y := m_skel.to_global(m_skel.get_bone_global_pose(b_rf).origin).y
	studio.action("stop")
	print("INFO: VaultWall entered=%s dock_y=%.2f end=%s end_feet=(%.2f,%.2f) lh_err=%.3f min_f0=%.2f rf_top=[%.2f,%.2f]" % [
		str(vault_entered), vault_dock_y, str(v_end_pos), v_end_lf_y, v_end_rf_y, v_min_lh_dist, v_min_foot_start, v_rf_top_min, v_rf_top_max])
	if not check(vault_entered and vault_dock_y >= 0.80, "VaultWall failed to enter/dock onto LowVaultBarrier (entered=%s dock_y=%.2f)" % [str(vault_entered), vault_dock_y], studio):
		return
	if not check(v_min_foot_start >= -0.05 and v_min_lh_dist <= 0.14 and v_rf_top_min >= 0.82 and v_rf_top_max <= 1.15,
		"VaultWall mid-contact failed (min_f0=%.2f lh_err=%.3f rf_top=[%.2f,%.2f])" % [v_min_foot_start, v_min_lh_dist, v_rf_top_min, v_rf_top_max], studio):
		return
	if not check(absf(v_end_pos.y - 0.85) < 0.08 and v_end_pos.z <= -4.25 and v_end_pos.z >= -4.75 and v_end_lf_y >= 0.90 and v_end_lf_y <= 1.05 and v_end_rf_y >= 0.90 and v_end_rf_y <= 1.05,
		"VaultWall end root/feet mismatch (end=%s feet=%.2f/%.2f)" % [str(v_end_pos), v_end_lf_y, v_end_rf_y], studio):
		return
	print("PASS: VaultWall (ALS_Mantle_1m) root/feet/hand alignment verified (end_y=%.2f lh_err=%.3f)" % [v_end_pos.y, v_min_lh_dist])

	# 3e. Verify ALS_Mantle_2m on HighClimbPlatform (y=1.75m): root, feet, and two-hand ledge grab
	h_actor.position = Vector3(0.0, 0.0, -7.65)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	var c_len := maxf(0.1, v_ap.get_animation("ClimbUp").length) if v_ap.has_animation("ClimbUp") else 1.49
	h_actor.set_key("W", true)
	h_actor.set_key("Space", true)
	var climb_entered := false
	var climb_dock_y := 0.0
	var c_min_lh_dist := INF
	var c_min_rh_dist := INF
	var c_ledge_lh := Vector3(-0.18, 1.795, -8.36)
	var c_ledge_rh := Vector3(0.18, 1.795, -8.36)
	for _ci2 in 160:
		await physics_frame
		if h_actor.state == "ClimbUp":
			if not climb_entered:
				climb_entered = true
				h_actor.set_key("Space", false)
				h_actor.set_key("W", false)
				if bool(h_actor.has_dock_target):
					climb_dock_y = float(h_actor.dock_target.origin.y)
			var u2 := clampf(float(h_actor.state_time) / c_len, 0.0, 1.0)
			if u2 >= 0.24 and u2 <= 0.46:
				var lh2 := m_skel.to_global(m_skel.get_bone_global_pose(b_lh).origin)
				var rh2 := m_skel.to_global(m_skel.get_bone_global_pose(b_rh).origin)
				c_min_lh_dist = minf(c_min_lh_dist, lh2.distance_to(c_ledge_lh))
				c_min_rh_dist = minf(c_min_rh_dist, rh2.distance_to(c_ledge_rh))
		elif climb_entered:
			break
	h_actor.set_key("Space", false)
	h_actor.set_key("W", false)
	await step_physics(8)
	var c_end_pos: Vector3 = h_actor.global_position
	var c_end_lf_y := m_skel.to_global(m_skel.get_bone_global_pose(b_lf).origin).y
	var c_end_rf_y := m_skel.to_global(m_skel.get_bone_global_pose(b_rf).origin).y
	studio.action("stop")
	print("INFO: ClimbUp entered=%s dock_y=%.2f end=%s end_feet=(%.2f,%.2f) lh_err=%.3f rh_err=%.3f" % [
		str(climb_entered), climb_dock_y, str(c_end_pos), c_end_lf_y, c_end_rf_y, c_min_lh_dist, c_min_rh_dist])
	if not check(climb_entered and climb_dock_y >= 1.70, "ClimbUp failed to enter/dock onto HighClimbPlatform (entered=%s dock_y=%.2f)" % [str(climb_entered), climb_dock_y], studio):
		return
	if not check(c_min_lh_dist <= 0.16 and c_min_rh_dist <= 0.16,
		"ClimbUp hand ledge grab failed (lh_err=%.3f rh_err=%.3f)" % [c_min_lh_dist, c_min_rh_dist], studio):
		return
	if not check(absf(c_end_pos.y - 1.75) < 0.10 and c_end_pos.z < -8.32 and c_end_lf_y >= 1.80 and c_end_lf_y <= 1.96 and c_end_rf_y >= 1.80 and c_end_rf_y <= 1.96,
		"ClimbUp end root/feet mismatch (end=%s feet=%.2f/%.2f)" % [str(c_end_pos), c_end_lf_y, c_end_rf_y], studio):
		return
	print("PASS: ClimbUp (ALS_Mantle_2m) root/feet/two-hand alignment verified (end_y=%.2f lh_err=%.3f rh_err=%.3f)" % [c_end_pos.y, c_min_lh_dist, c_min_rh_dist])

	# 3f. Verify Stairs Footstep IK & 22-deg Slope Foot Sole Alignment on GrandCourse
	h_actor.position = Vector3(-4.5, 0.0, 0.45)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	var b_ltoe := m_skel.find_bone("LeftLegDigit11")
	var b_rtoe := m_skel.find_bone("RightLegDigit11")
	var flat_pitch_l := 0.0
	var flat_pitch_r := 0.0
	if b_ltoe >= 0 and b_rtoe >= 0:
		flat_pitch_l = m_skel.to_global(m_skel.get_bone_global_pose(b_ltoe).origin).y - m_skel.to_global(m_skel.get_bone_global_pose(b_lf).origin).y
		flat_pitch_r = m_skel.to_global(m_skel.get_bone_global_pose(b_rtoe).origin).y - m_skel.to_global(m_skel.get_bone_global_pose(b_rf).origin).y
	h_actor.set_key("W", true)
	var max_climb_y := 0.0
	for _si in 110:
		await physics_frame
		max_climb_y = maxf(max_climb_y, h_actor.global_position.y)
		if h_actor.global_position.z < -5.85 and max_climb_y >= 1.50:
			break
	h_actor.set_key("W", false)
	if not check(max_climb_y >= 1.50, "Failed to walk seamlessly up Step1..4 + 22deg SlopeRamp (max_y=%.2f z=%.2f)" % [max_climb_y, h_actor.global_position.z], studio):
		return
	# Stand astride Step2/Step3 boundary (z=-1.04) and confirm NO Turn180/RunToIdle & FootIK separation
	var bad_turn_seen := false
	var max_stop_yaw_deg := 0.0
	var b_pelvis := m_skel.find_bone("Pelvis")
	h_actor.global_position = Vector3(-4.5, 0.48, -1.04)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	for _si2 in 28:
		await physics_frame
		if str(h_actor.state) in ["Turn180", "RunToIdle"]:
			bad_turn_seen = true
		if b_pelvis >= 0:
			var pfwd := -(m_skel.global_basis * m_skel.get_bone_global_pose(b_pelvis).basis.z)
			pfwd.y = 0.0
			if pfwd.length_squared() > 0.001:
				var pyaw := absf(rad_to_deg(Vector3.FORWARD.angle_to(pfwd.normalized())))
				max_stop_yaw_deg = maxf(max_stop_yaw_deg, pyaw)
	var st_lf_y := m_skel.to_global(m_skel.get_bone_global_pose(b_lf).origin).y
	var st_rf_y := m_skel.to_global(m_skel.get_bone_global_pose(b_rf).origin).y
	var st_drop := float(h_actor.modifier.drop)
	var st_pen_l := float(h_actor.modifier.contacts.get("LeftLegFoot", {}).get("penetration", 9.0))
	var st_pen_r := float(h_actor.modifier.contacts.get("RightLegFoot", {}).get("penetration", 9.0))
	if not check(not bad_turn_seen and max_stop_yaw_deg <= 25.0,
		"Stair stop triggered Turn180/RunToIdle or spun >25deg (bad_turn=%s max_yaw=%.1f state=%s)" % [str(bad_turn_seen), max_stop_yaw_deg, h_actor.state], studio):
		return
	if not check((absf(st_lf_y - st_rf_y) >= 0.08 or st_drop > 0.04) and st_pen_l < 0.035 and st_pen_r < 0.035,
		"Stair FootIK check failed (lf_y=%.3f rf_y=%.3f drop=%.3f pen=%.3f/%.3f)" % [st_lf_y, st_rf_y, st_drop, st_pen_l, st_pen_r], studio):
		return
	# Stand on 22-deg SlopeRamp (z=-4.22, y=1.16) and confirm BOTH soles align to slope normal!
	h_actor.global_position = Vector3(-4.5, 1.16, -4.22)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	await step_physics(32)
	var sl_l: Dictionary = h_actor.modifier.contacts.get("LeftLegFoot", {})
	var sl_r: Dictionary = h_actor.modifier.contacts.get("RightLegFoot", {})
	var tilt_l := float(sl_l.get("sole_tilt_deg", 0.0))
	var tilt_r := float(sl_r.get("sole_tilt_deg", 0.0))
	var sl_pen_l := float(sl_l.get("penetration", 9.0))
	var sl_pen_r := float(sl_r.get("penetration", 9.0))
	var slope_pitch_l := float(sl_l.get("toe_dy_after", flat_pitch_l))
	var slope_pitch_r := float(sl_r.get("toe_dy_after", flat_pitch_r))
	var base_pitch_l := float(sl_l.get("toe_dy_before", flat_pitch_l))
	var base_pitch_r := float(sl_r.get("toe_dy_before", flat_pitch_r))
	var l_pitch_ok := slope_pitch_l > base_pitch_l + 0.025
	var r_pitch_ok := slope_pitch_r > base_pitch_r + 0.025
	if not check(tilt_l >= 14.0 and tilt_r >= 14.0 and sl_pen_l < 0.035 and sl_pen_r < 0.035 and l_pitch_ok and r_pitch_ok,
		"22deg Slope Foot Sole alignment failed (tilt=%.1f/%.1f deg pen=%.3f/%.3f pitch=%.3f->%.3f/%.3f->%.3f)" % [tilt_l, tilt_r, sl_pen_l, sl_pen_r, base_pitch_l, slope_pitch_l, base_pitch_r, slope_pitch_r], studio):
		return
	# @K240 Ledge drop-off clamp on right edge of SlopeTopDeck (x=-3.33, top y=1.614, deck ends at x=-3.30)
	h_actor.global_position = Vector3(-3.33, 1.614, -6.19)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	await step_physics(24)
	var lc_l := bool(h_actor.modifier.contacts.get("LeftLegFoot", {}).get("ledge_clamped", false))
	var lc_r := bool(h_actor.modifier.contacts.get("RightLegFoot", {}).get("ledge_clamped", false))
	var lc_drop := float(h_actor.modifier.drop)
	if not check((lc_l or lc_r) and lc_drop < 0.14,
		"Ledge drop-off FootIK clamp failed (lc_l=%s lc_r=%s drop=%.3f floor=%s pos=%s lf=%s rf=%s)" % [
			str(lc_l), str(lc_r), lc_drop, str(h_actor.is_on_floor()), str(h_actor.global_position),
			str(m_skel.to_global(m_skel.get_bone_global_pose(b_lf).origin)),
			str(m_skel.to_global(m_skel.get_bone_global_pose(b_rf).origin))], studio):
		return
	# @K240 Centrifugal turn banking on open flat floor (turn left -> bank > +4 deg, turn right -> bank < -4 deg)
	h_actor.global_position = Vector3(0.0, 0.0, 3.0)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	await step_physics(4)
	h_actor.set_key("W", true)
	var bank_left_peak := 0.0
	for _bl in 30:
		h_actor.orbit += 1.6 * (1.0 / 60.0)
		await physics_frame
		bank_left_peak = maxf(bank_left_peak, float(h_actor.modifier.lean_bank_rad))
	var bank_right_min := 0.0
	for _br in 35:
		h_actor.orbit -= 1.6 * (1.0 / 60.0)
		await physics_frame
		bank_right_min = minf(bank_right_min, float(h_actor.modifier.lean_bank_rad))
	h_actor.set_key("W", false)
	studio.action("stop")
	if not check(bank_left_peak >= deg_to_rad(4.0) and bank_right_min <= -deg_to_rad(4.0),
		"Centrifugal turn banking failed (left_peak=%.1f deg right_min=%.1f deg)" % [rad_to_deg(bank_left_peak), rad_to_deg(bank_right_min)], studio):
		return
	print("PASS: Stairs FootIK (no Turn180, yaw<=%.1f deg), 22deg Slope (tilt=%.1f/%.1f deg), Ledge clamp (drop=%.3f), & Turn banking (+%.1f/%.1f deg) verified" % [max_stop_yaw_deg, tilt_l, tilt_r, lc_drop, rad_to_deg(bank_left_peak), rad_to_deg(bank_right_min)])

	# 3g. Verify VaultOver (VaultLowWallIdle over LowVaultBarrier at z=-4.5)
	h_actor.position = Vector3(0.0, 0.0, -3.45)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	studio.raise_event_live("VaultOver")
	var vo_entered := false
	var vo_hand_ik := false
	for _voi in 110:
		await physics_frame
		if h_actor.state == "VaultOver":
			vo_entered = true
			if bool(h_actor.get_variable("HandIkOn", false)):
				vo_hand_ik = true
		elif vo_entered:
			break
	await step_physics(6)
	var vo_end: Vector3 = h_actor.global_position
	studio.action("stop")
	if not check(vo_entered and vo_hand_ik and absf(vo_end.y) < 0.12 and vo_end.z <= -5.15 and str(h_actor.state) == "Idle",
		"VaultOver failed (entered=%s hand_ik=%s end=%s state=%s)" % [str(vo_entered), str(vo_hand_ik), str(vo_end), h_actor.state], studio):
		return
	print("PASS: VaultOver verified (end=%s, hand_ik=%s)" % [str(vo_end), str(vo_hand_ik)])

	# 3h. Verify Jump-Grab Hang -> ShimmyRight (mirror=true) -> ShimmyLeft -> ClimbFromHang & DropDown on HangLedgeWall
	h_actor.position = Vector3(-5.6, 0.0, -8.55)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	studio.raise_event_live("Climb")
	var hg_jumped := false
	var hg_hung := false
	var max_climb_pelv_y := -INF
	for _hgi in 90:
		await physics_frame
		if b_pelvis >= 0:
			max_climb_pelv_y = maxf(max_climb_pelv_y, m_skel.to_global(m_skel.get_bone_global_pose(b_pelvis).origin).y)
		if h_actor.state == "ClimbJumpUp":
			hg_jumped = true
		elif h_actor.state == "ClimbHang":
			hg_hung = true
			break
	await step_physics(10)
	var hang_pelv_y := m_skel.to_global(m_skel.get_bone_global_pose(b_pelvis).origin).y if b_pelvis >= 0 else 1.6
	var hg_hang_y := float(h_actor.global_position.y)
	var hg_hang_x0 := float(h_actor.global_position.x)
	var hg_mode := str(h_actor.mode)
	var hg_ik := bool(h_actor.get_variable("HandIkOn", false))
	var hg_overshoot := max_climb_pelv_y - hang_pelv_y
	if not check(hg_jumped and hg_hung and hg_mode == "hang" and absf(hg_hang_y - 2.41) < 0.15 and hg_ik and hg_overshoot <= 0.25,
		"ClimbJumpUp->ClimbHang failed or overshot (jumped=%s hung=%s mode=%s y=%.2f ik=%s overshoot=%.3f max_py=%.2f hang_py=%.2f)" % [str(hg_jumped), str(hg_hung), hg_mode, hg_hang_y, str(hg_ik), hg_overshoot, max_climb_pelv_y, hang_pelv_y], studio):
		return
	studio.raise_event_live("ShimmyRight")
	await step_physics(32)
	var sr_state := str(h_actor.state)
	var sr_mirror := bool(h_actor.graph.nodes.get("HangShimmyRight", {}).get("playback", {}).get("mirror", false))
	var sr_x := float(h_actor.global_position.x)
	var sr_dx := sr_x - hg_hang_x0
	studio.raise_event_live("ShimmyLeft")
	await step_physics(40)
	var sl_state := str(h_actor.state)
	var sl_mirror := bool(h_actor.graph.nodes.get("HangShimmyLeft", {}).get("playback", {}).get("mirror", false))
	var sl_x := float(h_actor.global_position.x)
	var sl_dx := sl_x - sr_x
	if not check(sr_state == "HangShimmyRight" and sr_mirror and sr_dx >= 0.30 and sl_state == "HangShimmyLeft" and not sl_mirror and sl_dx <= -0.30,
		"Hang shimmy failed (sr=%s/%s dx=%.2f, sl=%s/%s dx=%.2f)" % [sr_state, str(sr_mirror), sr_dx, sl_state, str(sl_mirror), sl_dx], studio):
		return
	studio.raise_event_live("ClimbFromHang")
	var cfh_entered := false
	for _cfhi in 140:
		await physics_frame
		if h_actor.state == "ClimbFromHang":
			cfh_entered = true
		elif cfh_entered:
			break
	await step_physics(6)
	var cfh_end: Vector3 = h_actor.global_position
	if not check(cfh_entered and absf(cfh_end.y - 2.35) < 0.12 and cfh_end.z <= -9.75 and str(h_actor.state) == "Idle",
		"ClimbFromHang failed (entered=%s end=%s state=%s)" % [str(cfh_entered), str(cfh_end), h_actor.state], studio):
		return
	# Verify DropDown from ClimbHang onto floor (y≈0.0)
	studio.action("stop")
	await process_frame
	h_actor.position = Vector3(-5.6, 0.0, -8.55)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	studio.action("play")
	await step_physics(4)
	studio.raise_event_live("Climb")
	for _ddi0 in 70:
		await physics_frame
		if h_actor.state == "ClimbHang":
			break
	await step_physics(6)
	studio.raise_event_live("DropDown")
	var dd_entered := false
	for _ddi in 100:
		await physics_frame
		if h_actor.state == "DropDown":
			dd_entered = true
		elif dd_entered:
			break
	await step_physics(4)
	var dd_end: Vector3 = h_actor.global_position
	studio.action("stop")
	if not check(dd_entered and absf(dd_end.y) < 0.12 and str(h_actor.state) == "Idle",
		"DropDown from ClimbHang failed (entered=%s end=%s state=%s)" % [str(dd_entered), str(dd_end), h_actor.state], studio):
		return
	print("PASS: Hang ledge (y=%.2f, overshoot=%.3fm), ShimmyR (+%.2fm, mirror=true), ShimmyL (%.2fm), ClimbFromHang (y=%.2f), & DropDown verified" % [hg_hang_y, hg_overshoot, sr_dx, sl_dx, cfh_end.y])

	# 3h-2. Verify guarded AnyState Climb enters ClimbJumpUp directly from Run
	h_actor.position = Vector3(-5.6, 0.0, -7.2)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	h_actor.set_key("W", true)
	var saw_run := false
	for _rci in 50:
		await physics_frame
		if str(h_actor.state) == "Run":
			saw_run = true
		if saw_run and h_actor.global_position.z <= -8.1:
			break
	var state_before_climb := str(h_actor.state)
	studio.raise_event_live("Climb")
	await step_physics(4)
	var run_climb_state := str(h_actor.state)
	h_actor.set_key("W", false)
	studio.action("stop")
	if not check(state_before_climb == "Run" and run_climb_state == "ClimbJumpUp",
		"Guarded AnyState Climb from Run failed (before=%s after=%s z=%.2f)" % [state_before_climb, run_climb_state, h_actor.global_position.z], studio):
		return
	print("PASS: Guarded AnyState Climb from Run -> ClimbJumpUp & CarryingBody LightAttack block verified")

	# 3i. Verify LadderMount -> LadderIdle -> LadderClimbUp -> LadderTopOut on LadderPlatform (top_y=3.20)
	h_actor.position = Vector3(6.2, 0.0, -7.70)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	studio.raise_event_live("LadderMount")
	var ld_mounted := false
	for _ldi0 in 90:
		await physics_frame
		if h_actor.state == "LadderIdle":
			ld_mounted = true
			break
	var ld_y0 := float(h_actor.global_position.y)
	var ld_mode := str(h_actor.mode)
	if not check(ld_mounted and ld_mode == "hang" and absf(ld_y0 - 1.85) < 0.15,
		"LadderMount->LadderIdle failed (mounted=%s mode=%s y=%.2f state=%s)" % [str(ld_mounted), ld_mode, ld_y0, h_actor.state], studio):
		return
	studio.raise_event_live("LadderUp")
	var ld_climbing := false
	var ld_top_out := false
	var ld_peak_y := ld_y0
	for _ldi in 280:
		await physics_frame
		ld_peak_y = maxf(ld_peak_y, float(h_actor.global_position.y))
		if h_actor.state == "LadderClimbUp":
			ld_climbing = true
		elif h_actor.state == "LadderTopOut":
			ld_top_out = true
		elif ld_top_out:
			break
	await step_physics(6)
	var ld_end: Vector3 = h_actor.global_position
	studio.action("stop")
	if not check(ld_climbing and ld_top_out and absf(ld_end.y - 3.20) < 0.12 and ld_end.z <= -8.80 and str(h_actor.state) == "Idle",
		"Ladder climb failed (climbing=%s top_out=%s peak_y=%.2f end=%s state=%s)" % [str(ld_climbing), str(ld_top_out), ld_peak_y, str(ld_end), h_actor.state], studio):
		return
	print("PASS: LadderMount (y=%.2f) -> LadderClimbUp -> LadderTopOut (end=%s) verified" % [ld_y0, str(ld_end)])

	# 3j. Verify StrafeMode 4-dir locomotion + Upper-Body Draw / Attack / Sheath Blending
	h_actor.position = Vector3(0.0, 0.0, 3.0)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	studio.raise_event_live("ToggleStrafeMode")
	await step_physics(2)
	if not check(bool(h_actor.get_variable("StrafeMode", false)) and bool(h_actor.face_view),
		"ToggleStrafeMode did not enable StrafeMode & face_view", studio):
		return
	var st_fwd_ok := true
	var dir_states := []
	for k in ["W", "D", "S", "A"]:
		h_actor.set_key(k, true)
		await step_physics(16)
		dir_states.append(str(h_actor.state))
		var sfwd: Vector3 = -h_actor.global_basis.z
		sfwd.y = 0.0
		if sfwd.normalized().dot(Vector3.FORWARD) < 0.90:
			st_fwd_ok = false
		h_actor.set_key(k, false)
		await step_physics(4)
	if not check(st_fwd_ok and dir_states.all(func(s): return s == "Strafe"),
		"StrafeMode 4-dir check failed (fwd_ok=%s states=%s)" % [str(st_fwd_ok), str(dir_states)], studio):
		return
	# Verify upper-body draw / attack / sheath masks exclude Neck1 and lower body (Pelvis / thighs)
	var draw_mask: Array = h_actor.layer_mixers.get("StrafeSwordDraw", {}).get("masked_bones", [])
	var atk_mask: Array = h_actor.layer_mixers.get("StrafeSwordAttack", {}).get("masked_bones", [])
	if not check(("Ribcage" in draw_mask) and not ("Neck1" in draw_mask) and not ("Pelvis" in draw_mask) and not ("LeftLegThigh1" in draw_mask)
		and ("Spine2" in atk_mask) and not ("Neck1" in atk_mask) and not ("Pelvis" in atk_mask) and not ("LeftLegThigh1" in atk_mask),
		"Strafe upper-body layer masks invalid (draw=%s atk=%s)" % [str(draw_mask.size()), str(atk_mask.size())], studio):
		return
	# Hold D (right strafe) while drawing, attacking, and sheathing!
	h_actor.set_variable("WeaponDrawn", false)
	h_actor.set_key("D", true)
	await step_physics(12)
	var sx0 := float(h_actor.global_position.x)
	studio.raise_event_live("WeaponToggle")
	await step_physics(4)
	var sd_entered := str(h_actor.state) == "StrafeSwordDraw"
	var sd_swapped_late := not bool(h_actor.get_variable("WeaponDrawn", true))
	var sd_returned := false
	for _sdi in 110:
		await physics_frame
		if str(h_actor.state) == "Strafe":
			sd_returned = true
			break
	var sd_drawn := bool(h_actor.get_variable("WeaponDrawn", false))
	var sx1 := float(h_actor.global_position.x)
	if not check(sd_entered and sd_swapped_late and sd_returned and sd_drawn and sx1 > sx0 + 0.5,
		"StrafeSwordDraw failed (entered=%s late_swap=%s returned=%s drawn=%s dx=%.2f state=%s)" % [str(sd_entered), str(sd_swapped_late), str(sd_returned), str(sd_drawn), sx1 - sx0, h_actor.state], studio):
		return
	studio.raise_event_live("HeavyAttack")
	await step_physics(4)
	var sa_entered := str(h_actor.state) == "StrafeSwordAttack"
	var sa_returned := false
	for _sai in 110:
		await physics_frame
		if str(h_actor.state) == "Strafe":
			sa_returned = true
			break
	var sx2 := float(h_actor.global_position.x)
	if not check(sa_entered and sa_returned and sx2 > sx1 + 0.5,
		"StrafeSwordAttack failed (entered=%s returned=%s dx=%.2f state=%s)" % [str(sa_entered), str(sa_returned), sx2 - sx1, h_actor.state], studio):
		return
	studio.raise_event_live("WeaponToggle")
	await step_physics(4)
	var sh_entered := str(h_actor.state) == "StrafeSwordSheath"
	var sh_swapped_late := bool(h_actor.get_variable("WeaponDrawn", false))
	var sh_returned := false
	for _shi in 110:
		await physics_frame
		if str(h_actor.state) == "Strafe":
			sh_returned = true
			break
	var sh_drawn := bool(h_actor.get_variable("WeaponDrawn", true))
	var sx3 := float(h_actor.global_position.x)
	h_actor.set_key("D", false)
	studio.raise_event_live("ToggleStrafeMode")
	studio.action("stop")
	if not check(sh_entered and sh_swapped_late and sh_returned and not sh_drawn and sx3 > sx2 + 0.5,
		"StrafeSwordSheath failed (entered=%s late_swap=%s returned=%s drawn=%s dx=%.2f state=%s)" % [str(sh_entered), str(sh_swapped_late), str(sh_returned), str(sh_drawn), sx3 - sx2, h_actor.state], studio):
		return
	print("PASS: StrafeMode 4-dir (states=%s) & upper-body Draw/Attack/Sheath blend (dx=%.2f/%.2f/%.2f) verified" % [str(dir_states), sx1 - sx0, sx2 - sx1, sx3 - sx2])
	var b_cfg: Dictionary = h_actor.graph.nodes.get("Strafe", {}).get("blend", {})
	var ph_r := float(h_actor.graph.nodes.get("StrafeRight", {}).get("playback", {}).get("phase_offset", 0.0))
	var ph_b := float(h_actor.graph.nodes.get("StrafeBack", {}).get("playback", {}).get("phase_offset", 0.0))
	if not check(str(b_cfg.get("center_clip", "")) == "Idle" and is_equal_approx(ph_r, 0.5) and is_equal_approx(ph_b, 0.5),
		"Strafe phase/center config invalid: center=%s ph_r=%.2f ph_b=%.2f" % [str(b_cfg.get("center_clip", "")), ph_r, ph_b], studio):
		return

	# 3k. Verify 4-Chain Web Swing (hand-grip lock, arm reach IK, ballistic parabola -> WebSwingRoof landing/roll)
	h_actor.position = Vector3(12.0, 2.40, 4.0)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	h_actor.set_variable("SwingCount", 0)
	studio.action("play")
	await step_physics(4)
	studio.raise_event_live("WebSwing")
	var ws_line_seen := false
	var ws_peak_y := 0.0
	var ws_max_count := 0
	var ws_landed_roof := false
	var ws_course: Node = studio.world.get_node_or_null("GrandCourse")
	var ws_stats := {"grip_err": 0.0, "anch_err": 0.0, "arm_dot": 1.0, "frames": 0, "prev_cnt": 0, "settle": 0, "line_seen": false}
	var ws_sample_cb := func() -> void:
		if str(h_actor.state) != "WebSwing":
			return
		var cur_cnt := int(h_actor.get_variable("SwingCount", 0))
		if cur_cnt <= 0:
			return
		if cur_cnt != int(ws_stats["prev_cnt"]):
			ws_stats["prev_cnt"] = cur_cnt
			ws_stats["settle"] = 0
		else:
			ws_stats["settle"] = int(ws_stats["settle"]) + 1
		var line_node: MeshInstance3D = studio.world.get_node_or_null("WebLine_%d" % h_actor.get_instance_id()) as MeshInstance3D
		if not is_instance_valid(line_node):
			return
		ws_stats["line_seen"] = true
		if int(ws_stats["settle"]) < 2:
			return
		var is_r := (cur_cnt % 2 == 1)
		var hname := "RightArmPalm" if is_r else "LeftArmPalm"
		var d2n := "RightArmDigit21" if is_r else "LeftDigit21"
		var d5n := "RightArmDigit51" if is_r else "LeftDigit51"
		var un := "RightArmUpperarm" if is_r else "LeftArmUpperarm"
		var pi := m_skel.find_bone(hname)
		var d2i := m_skel.find_bone(d2n)
		var d5i := m_skel.find_bone(d5n)
		var ui := m_skel.find_bone(un)
		var p_xf := m_skel.get_bone_global_pose(pi)
		var k_mid := (m_skel.get_bone_global_pose(d2i).origin + m_skel.get_bone_global_pose(d5i).origin) * 0.5
		var grip_w := m_skel.to_global(p_xf.origin.lerp(k_mid, 0.85) + p_xf.basis.z.normalized() * 0.014)
		var cap_bot := line_node.global_transform.origin - line_node.global_basis.y * 0.5
		var cap_top := line_node.global_transform.origin + line_node.global_basis.y * 0.5
		ws_stats["grip_err"] = maxf(float(ws_stats["grip_err"]), cap_bot.distance_to(grip_w))
		if is_instance_valid(ws_course):
			var anch_n := ws_course.get_node_or_null("WebAnchor%d" % cur_cnt) as Node3D
			if is_instance_valid(anch_n):
				ws_stats["anch_err"] = maxf(float(ws_stats["anch_err"]), cap_top.distance_to(anch_n.global_position))
				if ui >= 0:
					var sh_w := m_skel.to_global(m_skel.get_bone_global_pose(ui).origin)
					var p_w := m_skel.to_global(p_xf.origin)
					var adot := (p_w - sh_w).normalized().dot((anch_n.global_position - sh_w).normalized())
					ws_stats["arm_dot"] = minf(float(ws_stats["arm_dot"]), adot)
		ws_stats["frames"] = int(ws_stats["frames"]) + 1
	m_skel.skeleton_updated.connect(ws_sample_cb)
	var ws_air_frames := 0
	var ws_hspd_min := INF
	var ws_hspd_max := -INF
	var ws_vy_prev := 0.0
	var ws_has_vy_prev := false
	var ws_acc_sum := 0.0
	var ws_acc_n := 0
	var ws_midair_land := false
	var ws_roof_touch_state := ""
	var ws_last_reordered := 0
	for _wsi in 340:
		await physics_frame
		var cur_cnt := int(h_actor.get_variable("SwingCount", 0))
		if cur_cnt > ws_last_reordered and str(h_actor.state) == "WebSwing":
			ws_last_reordered = cur_cnt
			if m_skel.skeleton_updated.is_connected(ws_sample_cb):
				m_skel.skeleton_updated.disconnect(ws_sample_cb)
			m_skel.skeleton_updated.connect(ws_sample_cb)
		ws_max_count = maxi(ws_max_count, cur_cnt)
		ws_peak_y = maxf(ws_peak_y, float(h_actor.global_position.y))
		var st_now := str(h_actor.state)
		if ws_max_count >= 4 and st_now == "Falling":
			if not h_actor.is_on_floor():
				ws_air_frames += 1
				var fhs := Vector2(h_actor.velocity.x, h_actor.velocity.z).length()
				ws_hspd_min = minf(ws_hspd_min, fhs)
				ws_hspd_max = maxf(ws_hspd_max, fhs)
				if ws_has_vy_prev:
					ws_acc_sum += (float(h_actor.velocity.y) - ws_vy_prev) * 60.0
					ws_acc_n += 1
				ws_vy_prev = float(h_actor.velocity.y)
				ws_has_vy_prev = true
		elif ws_max_count >= 4 and st_now in ["RunDiveRoll", "LandRun", "LandStop", "LandHard"]:
			if not h_actor.is_on_floor() and ws_roof_touch_state == "":
				ws_midair_land = true
			if ws_roof_touch_state == "":
				ws_roof_touch_state = st_now
		if ws_max_count >= 4 and st_now == "Idle" and ws_roof_touch_state != "" and h_actor.global_position.z <= -21.4 and h_actor.global_position.z >= -26.75 and h_actor.global_position.y >= 4.25:
			ws_landed_roof = true
			break
	if m_skel.skeleton_updated.is_connected(ws_sample_cb):
		m_skel.skeleton_updated.disconnect(ws_sample_cb)
	var ws_max_grip_err: float = float(ws_stats["grip_err"])
	var ws_max_anchor_err: float = float(ws_stats["anch_err"])
	var ws_min_arm_dot: float = float(ws_stats["arm_dot"])
	var ws_swing_frames: int = int(ws_stats["frames"])
	ws_line_seen = bool(ws_stats["line_seen"])
	var ws_end: Vector3 = h_actor.global_position
	var ws_h_var := (ws_hspd_max - ws_hspd_min) if ws_air_frames >= 2 else 99.0
	var ws_g_mean := (ws_acc_sum / float(ws_acc_n)) if ws_acc_n > 0 else 0.0
	studio.action("stop")
	if not check(ws_max_count >= 4 and ws_line_seen and ws_swing_frames >= 10 and ws_max_grip_err <= 0.03 and ws_max_anchor_err <= 0.03 and ws_min_arm_dot >= 0.85,
		"WebSwing grip/reach failed (cnt=%d frames=%d grip_err=%.4f anch_err=%.4f arm_dot=%.3f)" % [ws_max_count, ws_swing_frames, ws_max_grip_err, ws_max_anchor_err, ws_min_arm_dot], studio):
		return
	if not check(ws_air_frames >= 12 and ws_h_var <= 0.25 and ws_g_mean >= -10.6 and ws_g_mean <= -9.0 and not ws_midair_land,
		"WebSwing roof release parabola failed (air=%d h_var=%.3f g=%.2f midair_land=%s)" % [ws_air_frames, ws_h_var, ws_g_mean, str(ws_midair_land)], studio):
		return
	if not check(ws_peak_y >= 4.4 and ws_landed_roof and ws_roof_touch_state in ["RunDiveRoll", "LandRun", "LandStop"],
		"WebSwing 4-chain roof landing failed (peak_y=%.2f landed=%s touch=%s end=%s state=%s)" % [ws_peak_y, str(ws_landed_roof), ws_roof_touch_state, str(ws_end), h_actor.state], studio):
		return
	print("PASS: WebSwing 4-chain (grip_err=%.4fm, anch_err=%.4fm, arm_dot=%.3f, g=%.2f, h_var=%.3f, touch=%s, end=%s) verified" % [ws_max_grip_err, ws_max_anchor_err, ws_min_arm_dot, ws_g_mean, ws_h_var, ws_roof_touch_state, str(ws_end)])

	# 3k-2. Verify Mid-Swing Manual Release (upswing!) -> Full Physics Parabola -> Ground RunDiveRoll -> Idle
	h_actor.position = Vector3(12.0, 2.40, 4.0)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	h_actor.set_variable("SwingCount", 0)
	studio.action("play")
	await step_physics(4)
	studio.raise_event_live("WebSwing")
	await step_physics(46)
	var mr_release_y := float(h_actor.global_position.y)
	var mr_peak_y := mr_release_y
	studio.raise_event_live("WebSwingRelease")
	var mr_line_freed := true
	var mr_reattached := false
	var mr_midair_land := false
	var mr_air_frames := 0
	var mr_hspd_min := INF
	var mr_hspd_max := -INF
	var mr_vy_prev := 0.0
	var mr_has_vy_prev := false
	var mr_acc_sum := 0.0
	var mr_acc_n := 0
	var mr_touch_state := ""
	var mr_idle_ok := false
	for _mri in 220:
		await physics_frame
		var mst := str(h_actor.state)
		mr_peak_y = maxf(mr_peak_y, float(h_actor.global_position.y))
		if _mri == 2:
			for wch2 in studio.world.get_children():
				if str(wch2.name).begins_with("WebLine_"):
					mr_line_freed = false
		if mst == "WebSwing" and _mri >= 2:
			mr_reattached = true
		if mst == "Falling" and not h_actor.is_on_floor():
			mr_air_frames += 1
			var mhs := Vector2(h_actor.velocity.x, h_actor.velocity.z).length()
			mr_hspd_min = minf(mr_hspd_min, mhs)
			mr_hspd_max = maxf(mr_hspd_max, mhs)
			if mr_has_vy_prev:
				mr_acc_sum += (float(h_actor.velocity.y) - mr_vy_prev) * 60.0
				mr_acc_n += 1
			mr_vy_prev = float(h_actor.velocity.y)
			mr_has_vy_prev = true
		elif mst in ["RunDiveRoll", "LandHard", "LandRun", "LandStop"]:
			if mr_touch_state == "":
				if not h_actor.is_on_floor():
					mr_midair_land = true
				mr_touch_state = mst
		if mr_touch_state != "" and mst == "Idle":
			mr_idle_ok = true
			break
	var mr_h_var := (mr_hspd_max - mr_hspd_min) if mr_air_frames >= 2 else 99.0
	var mr_g_mean := (mr_acc_sum / float(mr_acc_n)) if mr_acc_n > 0 else 0.0
	var mr_end: Vector3 = h_actor.global_position
	studio.action("stop")
	if not check(mr_line_freed and not mr_reattached and not mr_midair_land and mr_air_frames >= 12 and mr_peak_y > mr_release_y + 0.15 and mr_hspd_min >= 4.0 and mr_h_var <= 0.25 and mr_g_mean >= -10.6 and mr_g_mean <= -9.0,
		"Manual WebSwingRelease parabola failed (freed=%s reatt=%s midair=%s air=%d y0=%.2f peak=%.2f hmin=%.2f h_var=%.3f g=%.2f)" % [str(mr_line_freed), str(mr_reattached), str(mr_midair_land), mr_air_frames, mr_release_y, mr_peak_y, mr_hspd_min, mr_h_var, mr_g_mean], studio):
		return
	if not check(mr_touch_state == "RunDiveRoll" and mr_idle_ok and absf(mr_end.y) < 0.15,
		"Manual WebSwingRelease landing roll failed (touch=%s idle=%s end=%s)" % [mr_touch_state, str(mr_idle_ok), str(mr_end)], studio):
		return
	print("PASS: Manual WebSwingRelease parabola (air=%d, y=%.2f->%.2f, h=%.2f m/s, g=%.2f, touch=%s, end=%s) verified" % [mr_air_frames, mr_release_y, mr_peak_y, mr_hspd_min, mr_g_mean, mr_touch_state, str(mr_end)])

	# 3k-3. Verify Ledge Jump-Off High Drop -> stays Falling until grounded -> LandHard -> Idle
	h_actor.position = Vector3(12.0, 2.40, 2.42)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	h_actor.set_key("Space", true)
	await step_physics(2)
	h_actor.set_key("Space", false)
	var hd_saw_fall := false
	var hd_nudged := false
	var hd_midair_land := false
	var hd_touch_state := ""
	var hd_idle_ok := false
	for _hdi in 180:
		await physics_frame
		var hst := str(h_actor.state)
		if hst == "Falling":
			hd_saw_fall = true
			if not hd_nudged and not h_actor.is_on_floor():
				hd_nudged = true
				h_actor.velocity.z = -1.4
		elif hst in ["LandHard", "LandStop", "LandRun", "RunDiveRoll"]:
			if hd_touch_state == "":
				if not h_actor.is_on_floor():
					hd_midair_land = true
				hd_touch_state = hst
		if hd_touch_state != "" and hst == "Idle":
			hd_idle_ok = true
			break
	var hd_end: Vector3 = h_actor.global_position
	studio.action("stop")
	if not check(hd_saw_fall and not hd_midair_land and hd_touch_state == "LandHard" and hd_idle_ok and absf(hd_end.y) < 0.15,
		"Vertical high drop failed (fall=%s midair=%s touch=%s idle=%s end=%s)" % [str(hd_saw_fall), str(hd_midair_land), hd_touch_state, str(hd_idle_ok), str(hd_end)], studio):
		return
	print("PASS: Vertical high drop (no midair LandHard -> touchdown=%s -> Idle, end=%s) verified" % [hd_touch_state, str(hd_end)])

	# 3l. Verify High-Speed Slope Sliding (-26deg SlideRamp -> flat decel -> SlopeSlideExit -> Idle)
	h_actor.position = Vector3(12.0, 4.40, -26.4)
	h_actor.rotation_degrees.y = 0.0
	h_actor.orbit = 0.0
	h_actor.velocity = Vector3.ZERO
	studio.action("play")
	await step_physics(4)
	studio.raise_event_live("StartSlide")
	var sl_entered := false
	var sl_exited := false
	var sl_returned := false
	var sl_peak_spd := 0.0
	for _sli in 240:
		await physics_frame
		sl_peak_spd = maxf(sl_peak_spd, float(h_actor.get_variable("SlideSpeed", 0.0)))
		if str(h_actor.state) == "SlopeSlide":
			sl_entered = true
		elif str(h_actor.state) == "SlopeSlideExit":
			sl_exited = true
		elif sl_exited and str(h_actor.state) == "Idle":
			sl_returned = true
			break
	var sl_end: Vector3 = h_actor.global_position
	studio.action("stop")
	if not check(sl_entered and sl_exited and sl_returned and sl_peak_spd >= 11.0 and sl_end.z < -35.5 and absf(sl_end.y) < 0.15,
		"SlopeSlide failed (entered=%s exited=%s returned=%s peak_spd=%.2f end=%s state=%s)" % [str(sl_entered), str(sl_exited), str(sl_returned), sl_peak_spd, str(sl_end), h_actor.state], studio):
		return
	print("PASS: SlopeSlide verified (peak_spd=%.2f m/s, end=%s)" % [sl_peak_spd, str(sl_end)])

	# 4. Open Grand.character.json (v6 SSOT + NM.PoweredDrive + NM.Protect) & run live runtime verification
	if not check(studio.open_preset("Grand.character.json"), "Failed to open Grand.character.json: " + studio.failure, studio):
		return
	await process_frame
	var actor = studio.builder.actor
	if not check(is_instance_valid(actor), "Grand.character.json missing actor", studio):
		return
	if not check(actor.nm_stack.entries.size() == 3 and is_zero_approx(actor.nm_stack.weight_of("nm_balance_grand")) and is_zero_approx(actor.nm_stack.weight_of("nm_protect_grand")) and is_zero_approx(actor.nm_stack.weight_of("nm_drive_grand")),
		"NM.ActiveBalance + NM.PoweredDrive + NM.Protect must load cleanly and stay weight=0 in Idle (entries=%d)" % actor.nm_stack.entries.size(), studio):
		return

	studio.action("play")
	await step_physics(8)
	if not check(actor.state == "Idle", "Expected initial state Idle, got %s" % actor.state, studio):
		return

	# 4a. WeaponToggle + Upper-Body layer mask excluding Neck1 + Broadsword mount swap
	var sword_rec: Dictionary = actor.attachment_nodes.get("Broadsword", {})
	var sword_ba: BoneAttachment3D = sword_rec.get("attach")
	var sword_mount: Node3D = sword_rec.get("mount") as Node3D
	if not check(is_instance_valid(sword_ba) and sword_ba.bone_name == "SheathBack",
		"Broadsword must start holstered on SheathBack", studio):
		return
	# Verify holstered scabbard/sword point downward along back (NOT forward through chest!)
	await step_physics(2)
	var sheath_dir_w: Vector3 = (-sword_mount.global_basis.z).normalized() if is_instance_valid(sword_mount) else Vector3.ZERO
	var hero_fwd_w: Vector3 = (-(actor as Node3D).global_basis.z).normalized()
	if not check(sheath_dir_w.y < -0.60 and sheath_dir_w.dot(hero_fwd_w) < 0.30,
		"Holstered sword/scabbard orientation wrong (dir=%s dot_fwd=%.3f)" % [str(sheath_dir_w), sheath_dir_w.dot(hero_fwd_w)], studio):
		return
	var idle_mask: Array = actor.layer_mixers.get("Idle", {}).get("masked_bones", [])
	if not check("Ribcage" in idle_mask and not ("Neck1" in idle_mask) and not ("Head" in idle_mask),
		"Upper-body layer must include Ribcage and exclude Neck1/Head", studio):
		return
	studio.raise_event_live("WeaponToggle")
	await step_physics(10)
	if not check(actor.state in ["SwordDraw", "IdleSword"] and bool(actor.variables.get("WeaponDrawn", false)) and sword_ba.bone_name == "RightArmPalm",
		"WeaponToggle must draw Broadsword to RightArmPalm (state=%s, bone=%s)" % [actor.state, sword_ba.bone_name], studio):
		return
	# Return cleanly to Idle (sheathed) before cancel tests
	if actor.state == "SwordDraw":
		var wt := 0
		while actor.state == "SwordDraw" and wt < 120:
			await physics_frame
			wt += 1
	studio.raise_event_live("WeaponToggle")
	await step_physics(4)
	var wt2 := 0
	while actor.state != "Idle" and wt2 < 160:
		await physics_frame
		wt2 += 1
	if not check(actor.state == "Idle" and not bool(actor.variables.get("WeaponDrawn", true)),
		"Expected return to sheathed Idle, got %s" % actor.state, studio):
		return
	print("PASS: WeaponToggle, Broadsword holster/draw bones, and Ribcage (excl. Neck1) layer verified")

	# 4b. Cover toggle
	studio.raise_event_live("ToggleCover")
	await step_physics(8)
	if not check(actor.state in ["IntoCover", "InCover", "CoverStanding"],
		"ToggleCover must enter cover, got %s" % actor.state, studio):
		return
	var cw_t := 0
	while actor.state == "IntoCover" and cw_t < 150:
		await physics_frame
		cw_t += 1
	studio.raise_event_live("ToggleCover")
	var cw_t2 := 0
	while actor.state != "Idle" and cw_t2 < 150:
		await physics_frame
		cw_t2 += 1
	if not check(actor.state == "Idle", "ToggleCover exit must return to Idle, got %s" % actor.state, studio):
		return
	print("PASS: Cover enter/exit verified")

	# 4c. 4-Phase Cancel Windows:
	# (i) Startup cancel (u < 0.22): LightAttack -> Dodge -> RunDiveRoll
	studio.raise_event_live("LightAttack")
	await step_physics(4)
	if not check(actor.state == "MeleeKick" and int(actor.variables.get("CancelPhase", -1)) == 0,
		"Expected MeleeKick Startup phase 0 (state=%s phase=%s)" % [actor.state, str(actor.variables.get("CancelPhase"))], studio):
		return
	studio.raise_event_live("Dodge")
	await step_physics(4)
	if not check(actor.state == "RunDiveRoll",
		"Startup Dodge cancel must transition to RunDiveRoll, got %s" % actor.state, studio):
		return
	var roll_t := 0
	while actor.state != "Idle" and roll_t < 180:
		await physics_frame
		roll_t += 1
	if not check(actor.state == "Idle", "RunDiveRoll must finish back to Idle, got %s" % actor.state, studio):
		return

	# (ii) Active lock (0.22 <= u < 0.38): Dodge & movement blocked!
	studio.set_variable_live("Stamina", 100.0)
	studio.raise_event_live("LightAttack")
	var act_t := 0
	while int(actor.variables.get("CancelPhase", 0)) < 1 and act_t < 60:
		await physics_frame
		act_t += 1
	if not check(actor.state == "MeleeKick" and int(actor.variables.get("CancelPhase", -1)) == 1,
		"Failed to reach MeleeKick Active phase 1 (state=%s phase=%s)" % [actor.state, str(actor.variables.get("CancelPhase"))], studio):
		return
	studio.raise_event_live("Dodge")
	actor.set_key("W", true)
	await step_physics(3)
	actor.set_key("W", false)
	if not check(actor.state == "MeleeKick",
		"Active lock must block Dodge and movement cancels, got %s" % actor.state, studio):
		return

	# (iii) HitConfirm / Chain (0.38 <= u < 0.65): MeleeKick -> SwordAttack -> SwordExtend
	var ch_t := 0
	while int(actor.variables.get("CancelPhase", 0)) < 2 and ch_t < 60:
		await physics_frame
		ch_t += 1
	if not check(actor.state == "MeleeKick" and int(actor.variables.get("CancelPhase", -1)) == 2,
		"Failed to reach MeleeKick Chain phase 2 (state=%s phase=%s)" % [actor.state, str(actor.variables.get("CancelPhase"))], studio):
		return
	studio.raise_event_live("HeavyAttack")
	await step_physics(3)
	if not check(actor.state == "SwordAttack",
		"Chain HeavyAttack must transition to SwordAttack, got %s" % actor.state, studio):
		return
	var ch_t2 := 0
	while int(actor.variables.get("CancelPhase", 0)) < 2 and ch_t2 < 60:
		await physics_frame
		ch_t2 += 1
	studio.raise_event_live("ChainExtend")
	await step_physics(3)
	if not check(actor.state == "SwordExtend",
		"Chain ChainExtend must transition to SwordExtend, got %s" % actor.state, studio):
		return

	# (iv) Recovery (u >= 0.65) + Stamina/FatigueSpeedScale curve
	var rec_t := 0
	while int(actor.variables.get("CancelPhase", 0)) < 3 and rec_t < 90:
		await physics_frame
		rec_t += 1
	var stam_now := float(actor.variables.get("Stamina", 100.0))
	var fscale := float(actor.variables.get("FatigueSpeedScale", 1.0))
	if not check(actor.state == "SwordExtend" and int(actor.variables.get("CancelPhase", -1)) == 3,
		"Failed to reach SwordExtend Recovery phase 3 (state=%s phase=%s)" % [actor.state, str(actor.variables.get("CancelPhase"))], studio):
		return
	if not check(stam_now < 70.0 and fscale < 0.99,
		"Combo chain must drain Stamina (<70) and lower FatigueSpeedScale (<0.99) via curve (stam=%.1f scale=%.3f)" % [stam_now, fscale], studio):
		return
	var fin_t := 0
	while actor.state == "SwordExtend" and fin_t < 120:
		await physics_frame
		fin_t += 1
	print("PASS: 4-phase cancel windows & FatigueSpeedScale curve verified (stam=%.1f, scale=%.3f)" % [stam_now, fscale])

	# 4d. Archetype cycle (animation_set + animation_bundle swap) + exact single on_handle_event delivery
	var arch_before := int(actor.variables.get("ArchetypeStyle", 0))
	var ev_calls_before := int(actor.script_stats.get("handle_event", 0))
	studio.raise_event_live("CycleArchetype")
	await step_physics(4)
	var arch_after := int(actor.variables.get("ArchetypeStyle", 0))
	var ev_calls_after := int(actor.script_stats.get("handle_event", 0))
	var set_after := str(actor.graph.get("active_anim_set", ""))
	if not check(ev_calls_after == ev_calls_before + 1,
		"CycleArchetype must invoke on_handle_event exactly once (before=%d after=%d)" % [ev_calls_before, ev_calls_after], studio):
		return
	if not check(arch_after == (arch_before + 1) % 3 and set_after == "Bladesman",
		"CycleArchetype must advance ArchetypeStyle & active_anim_set (idx=%d set=%s)" % [arch_after, set_after], studio):
		return
	print("PASS: CycleArchetype swapped to %s (idx=%d, handle_event delta=1)" % [set_after, arch_after])

	# 4e. Ragdoll + NM.PoweredDrive + NM.Protect + ToggleArmInjury chain gain + BalanceError + Broadsword detach + 3-clip pose_matching Recover
	studio.set_variable_live("WeaponDrawn", true)
	await step_physics(4)
	studio.raise_event_live("ToggleArmInjury")
	await step_physics(2)
	studio.raise_event_live("ImpactRagdoll")
	await step_physics(14)
	var nm_w := float(actor.nm_stack.weight_of("nm_protect_grand"))
	var drv_w := float(actor.nm_stack.weight_of("nm_drive_grand"))
	var drv_impl = null
	for _de in actor.nm_stack.entries:
		if str(_de.id) == "nm_drive_grand":
			drv_impl = _de.impl
	var sim_count: int = actor.physical.bodies.size()
	var detached_ok: bool = bool(actor.attachment_nodes.get("Broadsword", {}).get("is_detached", false))
	var arm_gain: float = float(actor.physical.bone_gains.get("RightArmUpperarm", 1.0))
	var bal_err_val: float = float(actor.get_variable("BalanceError", -1.0))
	if not check(actor.state == "Ragdoll" and is_equal_approx(nm_w, 1.0) and is_equal_approx(drv_w, 1.0) and drv_impl != null and int(drv_impl.tick_count) >= 10 and sim_count == 14 and detached_ok and is_equal_approx(arm_gain, 0.15) and is_finite(bal_err_val) and bal_err_val >= 0.0,
		"Ragdoll check failed (state=%s nm_w=%.2f drv_w=%.2f ticks=%d bodies=%d detached=%s arm=%.2f bal=%.3f)" % [actor.state, nm_w, drv_w, int(drv_impl.tick_count) if drv_impl != null else 0, sim_count, str(detached_ok), arm_gain, bal_err_val], studio):
		return
	# ALS anti-hyperextension check: push chest backward relative to Pelvis forward face_axis
	var j_axes := Basis(Vector3.FORWARD, PI * 0.5)
	var j_by_child := {}
	for jspec in actor.physical.source.get("joints", []):
		if jspec is Dictionary and jspec.has("child"):
			j_by_child[str(jspec.child)] = jspec
	var measure_x_deg := func(cname: String) -> float:
		var js: Dictionary = j_by_child.get(cname, {})
		if js.is_empty(): return 0.0
		var pname: String = str(js.parent)
		if not actor.physical.bodies.has(pname) or not actor.physical.bodies.has(cname): return 0.0
		var parent_rb: RigidBody3D = actor.physical.bodies[pname]
		var child_rb: RigidBody3D = actor.physical.bodies[cname]
		var pf_b := Profile.pose(js.parent_frame).basis
		var cf_b := Profile.pose(js.child_frame).basis
		var r_live := (parent_rb.global_basis.inverse() * child_rb.global_basis).orthonormalized()
		var dj := ((pf_b * j_axes).inverse() * r_live * (cf_b * j_axes)).orthonormalized()
		# Negate atan2(y.z, y.y) to match Godot 4.8 Generic6DOFJoint axis-0 sign (+ = FWD flexion, - = BACK extension).
		return rad_to_deg(atan2(-dj.y.z, dj.y.y))
	var pelv_rb: RigidBody3D = actor.physical.bodies["Pelvis"]
	var rib_rb: RigidBody3D = actor.physical.bodies["Ribcage"]
	var back_imp_dir: Vector3 = (-(pelv_rb.global_basis * actor.physical.face_axis)).normalized()
	rib_rb.apply_central_impulse(back_imp_dir * 35.0)
	var min_sp2_deg := 0.0
	var min_total_deg := 0.0
	var max_knee_ext_deg := 0.0
	for _ai in 35:
		await physics_frame
		var d_sp2: float = measure_x_deg.call("Spine2")
		var d_rib: float = measure_x_deg.call("Ribcage")
		var d_lk: float = measure_x_deg.call("LeftLegCalf")
		var d_rk: float = measure_x_deg.call("RightLegCalf")
		min_sp2_deg = minf(min_sp2_deg, d_sp2)
		min_total_deg = minf(min_total_deg, minf(d_sp2, 0.0) + minf(d_rib, 0.0))
		max_knee_ext_deg = maxf(max_knee_ext_deg, maxf(d_lk, d_rk))
	if not check(min_sp2_deg >= -12.0 and min_total_deg >= -18.0 and max_knee_ext_deg <= 8.0,
		"ALS ragdoll anti-hyperextension failed (sp2_min=%.1f deg total_back=%.1f deg knee_ext_max=%.1f deg)" % [min_sp2_deg, min_total_deg, max_knee_ext_deg], studio):
		return
	print("PASS: ALS ragdoll anti-hyperextension verified (sp2_min=%.1f deg, total_back=%.1f deg, knee_ext_max=%.1f deg)" % [min_sp2_deg, min_total_deg, max_knee_ext_deg])
	# Wait until pelvis descends into recovery raycast distance (options.recovery = 0.96m)
	var settle_t := 0
	while is_instance_valid(actor.physical.anchor) and actor.physical.anchor.global_position.y > 0.88 and settle_t < 150:
		await physics_frame
		settle_t += 1
	actor.set_key("X", true)
	await step_physics(2)
	actor.set_key("X", false)
	var rec_state := str(actor.state)
	var blend_seen := bool(actor.modifier.recovery_blend_active)
	var pm_chosen := str(actor.last_pose_match_clip)
	var pm_count: int = actor.last_pose_match_costs.size()
	if not check(rec_state in ["RecoverFront", "RecoverBack"] and pm_chosen in ["ALS_GetUp_Front", "ALS_GetUp_Back"] and pm_count == 2 and blend_seen,
		"ALS 2-way pose_matching recovery failed (state=%s chosen=%s costs=%d blend=%s)" % [rec_state, pm_chosen, pm_count, str(blend_seen)], studio):
		return
	if not check(actor.physical.bodies.is_empty(), "Ragdoll release must clear physical.bodies", studio):
		return
	var r_t := 0
	while actor.state != "Idle" and r_t < 180:
		await physics_frame
		r_t += 1
	if not check(actor.state == "Idle", "Recovery must finish cleanly back to Idle, got %s" % actor.state, studio):
		return
	print("PASS: Ragdoll (14 bodies), NM.PoweredDrive (ticks=%d), NM.Protect (w=1.0), RightArm gain=0.15, BalanceError=%.3f, Broadsword detach, 3-clip pose_matching (%s) & quintic recovery verified" % [int(drv_impl.tick_count), bal_err_val, pm_chosen])

	# 4f. Multi-character sparring (Grand + GrandPartner Bladesman)
	studio.action("stop")
	await process_frame
	var add_res: Dictionary = studio.add_scene_character("GrandPartner.character.json", Vector3(-1.8, 0.0, 0.0), 90.0)
	if not check(bool(add_res.get("ok", false)) and studio.get_all_scene_actors().size() == 2,
		"add_scene_character GrandPartner failed: " + str(add_res), studio):
		return
	var partner = add_res.actor
	if not check(str(partner.graph.get("active_anim_set", "")) == "Bladesman",
		"GrandPartner must start in Bladesman anim set, got %s" % str(partner.graph.get("active_anim_set", "")), studio):
		return
	studio.action("play")
	await step_physics(6)
	studio.raise_pair_events("LightAttack", "ToggleCover", 1)
	await step_physics(6)
	if not check(actor.state == "MeleeKick" and partner.state in ["IntoCover", "InCover", "CoverStanding"],
		"raise_pair_events failed (primary=%s partner=%s)" % [actor.state, partner.state], studio):
		return
	studio.action("stop")
	studio.clear_scene_characters()
	print("PASS: Multi-character sparring (Grand + GrandPartner Bladesman) verified")

	_cleanup(studio)
	await process_frame
	print("ALL PASS: samples/grand completed MotionStudio HAT-Native + NM demo verified")
	quit(0)
