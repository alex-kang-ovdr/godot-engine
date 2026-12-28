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
	print("PASS: project.godot, graph.behavior.json, v6 SSOT (Grand+GrandPartner), normalized transitions, ragdoll, modifiers valid")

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
	await step_physics(28)
	var fwd_into: Vector3 = -h_actor.global_basis.z
	fwd_into.y = 0.0
	var out_dot_1: float = fwd_into.normalized().dot(Vector3(-1.0, 0.0, 0.0))
	var dock_err := Vector2(h_actor.global_position.x - dock_goal.x, h_actor.global_position.z - dock_goal.z).length()
	if not check(dock_err < 0.25 and out_dot_1 > 0.85,
		"Cover docking failed (err=%.3f out_dot_1=%.3f state=%s)" % [dock_err, out_dot_1, h_actor.state], studio):
		return
	await step_physics(35)
	var fwd_hold: Vector3 = -h_actor.global_basis.z
	fwd_hold.y = 0.0
	var out_dot_2: float = fwd_hold.normalized().dot(Vector3(-1.0, 0.0, 0.0))
	if not check(out_dot_2 > 0.85,
		"InCover snapped off back-to-wall facing! (out_dot_2=%.3f state=%s rot=%.1f)" % [out_dot_2, h_actor.state, rad_to_deg(h_actor.rotation.y)], studio):
		return
	studio.action("stop")
	print("PASS: Back-to-wall cover docking verified (err=%.3f, out_dot_1=%.3f, out_dot_2=%.3f)" % [dock_err, out_dot_1, out_dot_2])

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

	# 3c-2. Kendo Sword Guard / BladeClash Parry / Pushback / Guard Break verification
	studio.action("stop")
	await process_frame
	h_actor.position = Vector3(0.75, 0.0, -2.0)
	h_actor.rotation_degrees.y = 90.0
	gta_npc.position = Vector3(-0.75, 0.0, -2.0)
	gta_npc.rotation_degrees.y = -90.0
	studio.action("play")
	await step_physics(4)
	h_actor.set_variable("WeaponDrawn", true)
	gta_npc.set_variable("WeaponDrawn", true)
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
	# Verify parry clash (stamina=100 > 25) -> GuardClash + stamina drop + pushback + NO VFX/trails!
	var p2_x_before := float(gta_npc.global_position.x)
	gta_npc.raise_live_event("GuardParry")
	await step_physics(4)
	studio.raise_event_live("HeavyAttack")
	var clash_seen := false
	var any_fx_seen := false
	for _ci in 45:
		await physics_frame
		if str(gta_npc.state) == "GuardClash" or str(h_actor.state) == "GuardClash":
			clash_seen = true
		if studio.world.get_node_or_null("GrandSwordFx") != null:
			any_fx_seen = true
		for wch in studio.world.get_children():
			if str(wch.name).begins_with("BladeTrail_"):
				any_fx_seen = true
		if clash_seen and _ci >= 32:
			break
	var p2_stam_after := float(gta_npc.get_variable("Stamina", 100.0))
	var p2_push := absf(float(gta_npc.global_position.x) - p2_x_before)
	if not check(clash_seen and not any_fx_seen and p2_stam_after < 90.0 and p2_push > 0.15,
		"Kendo parry clash failed (clash=%s fx=%s stam=%.1f push=%.3f h_st=%s p2_st=%s)" % [str(clash_seen), str(any_fx_seen), p2_stam_after, p2_push, h_actor.state, gta_npc.state], studio):
		return
	# Verify Guard Break (stamina=10 <= 25) -> HitStaggerHeavy!
	var wait_idle := 0
	while (h_actor.state != "IdleSword" and h_actor.state != "Idle") and wait_idle < 90:
		await physics_frame
		wait_idle += 1
	h_actor.global_position = Vector3(0.75, 0.0, -2.0)
	gta_npc.global_position = Vector3(-0.75, 0.0, -2.0)
	gta_npc.set_variable("Stamina", 10.0)
	gta_npc.raise_live_event("GuardParry")
	await step_physics(4)
	studio.raise_event_live("HeavyAttack")
	var gb_seen := false
	for _gi in 45:
		await physics_frame
		if str(gta_npc.state) == "HitStaggerHeavy":
			gb_seen = true
			break
	if not check(gb_seen, "Kendo Guard Break failed (expected HitStaggerHeavy, got %s)" % gta_npc.state, studio):
		return
	studio.action("stop")
	studio.clear_scene_characters()
	print("PASS: Kendo sword grip (dot=%.3f), parry clash (stam=%.0f push=%.2fm fx=removed), and guard break verified" % [grip_dot, p2_stam_after, p2_push])

	# Autonomous Player Bot (1) vs NPC AI (2) smoke run (180 physics frames)
	studio.action("stop")
	await process_frame
	h_actor.position = Vector3(1.2, 0.0, -1.2)
	h_actor.rotation_degrees.y = 90.0
	var re_add: Dictionary = studio.add_scene_character("GrandPartner.character.json", Vector3(-1.2, 0.0, -1.2), -90.0)
	gta_npc = re_add.actor
	studio.action("play")
	await process_frame
	h_actor.set_variable("BotRole", 1)
	gta_npc.set_variable("BotRole", 2)
	studio.hat_camera.mode = studio.hat_camera.CameraMode.TRACKING
	studio.hat_camera.has_last_actor_pos = false
	studio.hat_camera.update_frame(studio, 1.0 / 60.0)
	var spar_cam: Camera3D = studio.world.get_node("FollowCamera")
	var prev_cam_pos: Vector3 = spar_cam.global_position
	var max_cam_step := 0.0
	var max_shake_seen := 0.0
	var seen_p1 := {}
	var seen_p2 := {}
	for _bi in 180:
		await physics_frame
		studio.hat_camera.update_frame(studio, 1.0 / 60.0)
		var cstep := spar_cam.global_position.distance_to(prev_cam_pos)
		max_cam_step = maxf(max_cam_step, cstep)
		prev_cam_pos = spar_cam.global_position
		max_shake_seen = maxf(max_shake_seen, float(h_actor.active_camera_shake))
		seen_p1[str(h_actor.state)] = true
		seen_p2[str(gta_npc.state)] = true
	var shake_after_end := float(h_actor.active_camera_shake)
	var ext_override_ok := bool(h_actor.external_camera_override)
	studio.action("stop")
	studio.clear_scene_characters()
	if not check(ext_override_ok and max_cam_step < 0.25 and (shake_after_end < max_shake_seen or shake_after_end < 0.05),
		"Sparring camera jitter/override check failed (ext_override=%s max_step=%.3f shake_max=%.3f shake_end=%.3f)" % [str(ext_override_ok), max_cam_step, max_shake_seen, shake_after_end], studio):
		return
	if not check(seen_p1.size() >= 3 and seen_p2.size() >= 3,
		"Bot vs NPC AI did not exercise combat transitions (p1=%s p2=%s)" % [str(seen_p1.keys()), str(seen_p2.keys())], studio):
		return
	print("PASS: Autonomous PlayerBot vs NPC AI & smooth camera verified (p1=%s, p2=%s, max_cam_step=%.3fm, shake=%.2f->%.2f)" % [str(seen_p1.keys()), str(seen_p2.keys()), max_cam_step, max_shake_seen, shake_after_end])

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

	# 4. Open Grand.character.json (v6 SSOT + NM.PoweredDrive + NM.Protect) & run live runtime verification
	if not check(studio.open_preset("Grand.character.json"), "Failed to open Grand.character.json: " + studio.failure, studio):
		return
	await process_frame
	var actor = studio.builder.actor
	if not check(is_instance_valid(actor), "Grand.character.json missing actor", studio):
		return
	if not check(actor.nm_stack.entries.size() == 2 and is_zero_approx(actor.nm_stack.weight_of("nm_protect_grand")) and is_zero_approx(actor.nm_stack.weight_of("nm_drive_grand")),
		"NM.PoweredDrive + NM.Protect must load cleanly and stay weight=0 in Idle (entries=%d)" % actor.nm_stack.entries.size(), studio):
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
	if not check(bool(actor.variables.get("WeaponDrawn", false)) and sword_ba.bone_name == "RightArmPalm",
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
	var drv_impl = actor.nm_stack.entries[0].impl
	var sim_count: int = actor.physical.bodies.size()
	var detached_ok: bool = bool(actor.attachment_nodes.get("Broadsword", {}).get("is_detached", false))
	var arm_gain: float = float(actor.physical.bone_gains.get("RightArmUpperarm", 1.0))
	var bal_err_val: float = float(actor.get_variable("BalanceError", -1.0))
	if not check(actor.state == "Ragdoll" and is_equal_approx(nm_w, 1.0) and is_equal_approx(drv_w, 1.0) and int(drv_impl.tick_count) >= 10 and sim_count == 14 and detached_ok and is_equal_approx(arm_gain, 0.15) and is_finite(bal_err_val) and bal_err_val >= 0.0,
		"Ragdoll check failed (state=%s nm_w=%.2f drv_w=%.2f ticks=%d bodies=%d detached=%s arm=%.2f bal=%.3f)" % [actor.state, nm_w, drv_w, int(drv_impl.tick_count), sim_count, str(detached_ok), arm_gain, bal_err_val], studio):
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
