extends SceneTree

# Comprehensive headless test for MotionStudio HAT-native Phase 1, 2, and 3:
#   1) D6: Normalized trigger_interval (u in [0, 1]) in MotionGraph & MotionV6Codec byte-compatible round-trip
#   2) D2/D3: MotionBehaviorScript raycast_world / probe_surface_fan + generator.kind="docking" warp
#   3) D5: N-clip _score_clip_pose_match + zero-pop quintic inertialization ragdoll recovery blend
#   4) D6: Viewport overlays (docking_targets, physics_ragdoll, foot_ik_contacts) ImmediateMesh output
#   5) D1: HAT Multi-Character Scene Viewport (add/play/pair events/stop/clear)
#   6) D4: PoweredRagdoll local chain gain + balance error + NM.PoweredDrive modifier
#
# Run:
#   Godot_v4.8-stable_win64_console.exe --headless --path .../samples/grand -s res://addons/motion_studio/tools/hat_phase123_test.gd

const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")
const Codec := preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
const ModCodec := preload("res://addons/motion_studio/runtime/motion_modifiers_codec.gd")
const BehaviorScript := preload("res://addons/motion_studio/runtime/behavior_script.gd")

var _nm_provider: Node = null

func _initialize() -> void:
	run.call_deferred()

func _cleanup(studio = null) -> void:
	if is_instance_valid(studio):
		if studio.running:
			studio.action("stop")
		studio.clear_scene_characters()
		if studio.lease_role == "WRITER":
			studio.release_file_lock("hat_phase123_cleanup")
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

func _max_quat_deviation(skel: Skeleton3D) -> float:
	var m := 0.0
	for i in skel.get_bone_count():
		var q := skel.get_bone_pose_rotation(i)
		if not q.is_finite():
			return 999.0
		m = maxf(m, absf(q.length() - 1.0))
	return m

func _test_1_normalized_interval() -> bool:
	var doc := Graph.initial()
	doc.edges.clear()
	var err_e := Graph.edit(doc, {
		"op": "link", "id": "ChainNorm", "from": "Idle", "to": "Run",
		"when": "event", "event_name": "Chain", "priority": 20, "blend": 0.1, "value": 0.0,
		"trigger_enter": 0.38, "trigger_exit": 0.65, "trigger_normalized": true,
	})
	if not check(err_e == "", "normalized link edit failed: " + err_e):
		return false
	var err_s := Graph.edit(doc, {
		"op": "link", "id": "LegacySec", "from": "Idle", "to": "Walk",
		"when": "event", "event_name": "Step", "priority": 10, "blend": 0.15, "value": 0.0,
		"trigger_enter": 0.25, "trigger_exit": 0.75,
	})
	if not check(err_s == "", "legacy link edit failed: " + err_s):
		return false

	var c_low := Graph.evaluate(doc, "Idle", {"event": "Chain", "__state_time": 0.50, "__norm_time": 0.20})
	var c_mid := Graph.evaluate(doc, "Idle", {"event": "Chain", "__state_time": 0.10, "__norm_time": 0.50})
	var c_hi := Graph.evaluate(doc, "Idle", {"event": "Chain", "__state_time": 0.50, "__norm_time": 0.80})
	if not check(c_low.is_empty() and c_mid.get("to", "") == "Run" and c_hi.is_empty(),
		"Normalized interval check failed: low=%s mid=%s hi=%s" % [str(c_low), str(c_mid), str(c_hi)]):
		return false

	var v6 := Codec.graph_to_v6_st_and_layout(doc, "st_norm_test", "NormTest")
	var t_norm: Dictionary = v6.st.transitions["ChainNorm"]
	var t_leg: Dictionary = v6.st.transitions["LegacySec"]
	if not check(bool(t_norm.get("triggerNormalized", false)) and is_equal_approx(float(t_norm.get("triggerEnter", -1.0)), 0.38) and is_equal_approx(float(t_norm.get("triggerExit", -1.0)), 0.65),
		"v6 normalized transition fields invalid: " + str(t_norm)):
		return false
	if not check(not t_leg.has("triggerNormalized") and int(t_leg.get("triggerEnterMs", -1)) == 250 and int(t_leg.get("triggerExitMs", -1)) == 750,
		"v6 legacy transition must stay byte-compatible: " + str(t_leg)):
		return false
	var rt := Codec.v6_st_and_layout_to_graph(v6.st, v6.layout)
	var e_rt: Dictionary = rt.edges["ChainNorm"]
	if not check(bool(e_rt.get("trigger_normalized", false)) and is_equal_approx(float(e_rt.get("trigger_enter", -1.0)), 0.38) and is_equal_approx(float(e_rt.get("trigger_exit", -1.0)), 0.65),
		"v6 round-trip failed for normalized edge: " + str(e_rt)):
		return false
	print("PASS [1/6]: D6 normalized trigger_interval (u in [0,1]) & v6 byte-compatible round-trip")
	return true

func run() -> void:
	if not _test_1_normalized_interval():
		return

	_nm_provider = load("res://addons/motion_studio_nm/provider.gd").new()
	root.add_child(_nm_provider)

	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()

	# Test 2: D2/D3 Spatial Fan Probe & Docking Warp
	if not check(studio.open_preset("Grand.json"), "Failed to open Grand.json: " + studio.failure, studio):
		return
	await process_frame
	var actor = studio.builder.actor
	if not check(is_instance_valid(actor) and studio.world.get_node_or_null("GrandCourse") != null,
		"Grand.json missing actor or GrandCourse", studio):
		return

	# Temporarily tag ClimbUp as a docking state for warp test (in-memory only, never saved)
	actor.graph.nodes["ClimbUp"]["generator"] = {
		"kind": "docking",
		"clips": ["ClimbUp"],
		"params": {"u_start": 0.0, "u_end": 0.55, "warp_y": false, "warp_rotation": true},
	}
	actor.graph.revision += 1
	studio.action("play")
	await step_physics(6)

	var helper := BehaviorScript.new()
	var rc := helper.raycast_world(actor, Vector3(0.0, 0.5, 0.0), Vector3(0.0, 0.5, -8.0))
	if not check(not rc.is_empty() and str(rc.collider.name) == "LowVaultBarrier",
		"raycast_world expected LowVaultBarrier hit, got %s" % str(rc), studio):
		return
	var fan := helper.probe_surface_fan(actor, Vector3(0.0, 0.5, 0.0), Vector3(0.0, 0.0, -1.0), 8.0)
	if not check(fan.size() >= 3 and float(fan[0].distance) < 5.0,
		"probe_surface_fan expected >=3 hits on barrier, got %d" % fan.size(), studio):
		return

	var target_pos := Vector3(1.25, actor.global_position.y, -2.0)
	var target_yaw := deg_to_rad(90.0)
	var dxf := Transform3D(Basis(Vector3.UP, target_yaw), target_pos)
	helper.set_dock_target(actor, dxf)

	# Test 4a: Docking target viewport overlay renders cleanly
	studio.hat_camera.set_overlay("docking_targets", true)
	studio.hat_camera.update_frame(studio, 0.016)
	if not check(studio.hat_camera._immediate.get_surface_count() > 0,
		"docking_targets overlay must emit ImmediateMesh geometry", studio):
		return

	# Enter docking ClimbUp state (via Climb -> Continue) and verify warp converges!
	studio.raise_event_live("Climb")
	var wt := 0
	while actor.state != "ClimbHang" and wt < 160:
		await physics_frame
		wt += 1
	studio.raise_event_live("Continue")
	await step_physics(60)
	var pos_err := Vector2(actor.global_position.x - target_pos.x, actor.global_position.z - target_pos.z).length()
	var yaw_err := absf(wrapf(actor.rotation.y - target_yaw, -PI, PI))
	if not check(pos_err < 0.25 and yaw_err < 0.25,
		"docking generator warp failed to converge (pos_err=%.3f yaw_err=%.3f state=%s)" % [pos_err, yaw_err, actor.state], studio):
		return
	helper.clear_dock_target(actor)
	studio.hat_camera.set_overlay("docking_targets", false)
	studio.action("stop")
	print("PASS [2/6]: D2/D3 probe_surface_fan (hits=%d) & docking warp (pos_err=%.3f, yaw_err=%.3f)" % [fan.size(), pos_err, yaw_err])

	# Test 3 & 6: D5 N-clip pose matching + Zero-pop ragdoll recovery blend + D4 NM.PoweredDrive + D6 overlays
	if not check(studio.open_preset("Grand.character.json"), "Failed to open Grand.character.json: " + studio.failure, studio):
		return
	await process_frame
	actor = studio.builder.actor
	var drive_doc := {
		"version": 6,
		"kind": "Modifiers",
		"order": ["nm_drive_test"],
		"modifiers": {
			"nm_drive_test": {
				"type": "NM.PoweredDrive",
				"version": 1,
				"name": "Test Powered Drive",
				"enabled": true,
				"alpha": 1.0,
				"rootBone": "Pelvis",
				"states": ["Ragdoll"],
				"parameters": {"stiffness": 28.0, "damping": 3.0, "maxTorque": 35.0, "gravityComp": 1.0},
			},
		},
	}
	var loaded_mod: Dictionary = actor.load_modifier_document(drive_doc)
	if not check(bool(loaded_mod.get("ok", false)) and not actor.nm_stack.is_empty(),
		"NM.PoweredDrive document load failed: " + str(loaded_mod), studio):
		return
	var drive_impl = actor.nm_stack.entries[0].impl
	if not check(drive_impl != null and not actor.nm_stack.entries[0].idle,
		"NM.PoweredDrive must be registered and active", studio):
		return

	# Check N-clip pose matcher picks lowest-error clip among 3+ candidates
	var skel_pm: Skeleton3D = actor.get_node(studio.builder.skeleton_path)
	var ap_pm: AnimationPlayer = actor.get_node("AnimationPlayer")
	var c_idle: float = actor._score_clip_pose_match(skel_pm, ap_pm.get_animation("Idle"))
	var c_kick: float = actor._score_clip_pose_match(skel_pm, ap_pm.get_animation("MeleeKick0"))
	var c_roll: float = actor._score_clip_pose_match(skel_pm, ap_pm.get_animation("RunDiveRoll"))
	if not check(is_finite(c_idle) and is_finite(c_kick) and is_finite(c_roll) and c_idle <= c_kick,
		"Pose match scores invalid (idle=%.3f kick=%.3f roll=%.3f)" % [c_idle, c_kick, c_roll], studio):
		return

	# Configure RecoverFront & RecoverBack with pose_matching blend_sec=0.30
	actor.graph.nodes["RecoverFront"]["generator"] = {"kind": "pose_matching", "clips": ["OutOfCover", "LandStop", "Idle"], "params": {"blend_sec": 0.30}}
	actor.graph.nodes["RecoverBack"]["generator"] = {"kind": "pose_matching", "clips": ["LandStop", "OutOfCover", "Idle"], "params": {"blend_sec": 0.30}}

	studio.action("play")
	await step_physics(6)
	studio.hat_camera.set_overlay("foot_ik_contacts", true)
	studio.hat_camera.update_frame(studio, 0.016)
	if not check(studio.hat_camera._immediate.get_surface_count() > 0,
		"foot_ik_contacts overlay must emit ImmediateMesh geometry", studio):
		return
	studio.hat_camera.set_overlay("foot_ik_contacts", false)

	studio.raise_event_live("ImpactRagdoll")
	await step_physics(4)
	if not check(actor.state == "Ragdoll" and actor.physical.bodies.size() == 14,
		"Expected Ragdoll with 14 bodies (state=%s count=%d)" % [actor.state, actor.physical.bodies.size()], studio):
		return
	actor.physical.set_chain_gain("RightArmUpperarm", 0.15)
	await step_physics(12)

	var all_finite := true
	for bk in actor.physical.bodies:
		var rb: RigidBody3D = actor.physical.bodies[bk]
		if not rb.global_position.is_finite() or rb.global_position.length() > 100.0:
			all_finite = false
			break
	if not check(all_finite and int(drive_impl.tick_count) >= 10,
		"NM.PoweredDrive failed (ticks=%d finite=%s)" % [int(drive_impl.tick_count), str(all_finite)], studio):
		return
	if not check(is_equal_approx(float(actor.physical.bone_gains.get("RightArmUpperarm", -1.0)), 0.15) and actor.physical.last_balance_error.is_finite(),
		"chain gain or balance error invalid", studio):
		return

	# Verify physics_ragdoll viewport overlay renders cleanly while simulating
	studio.hat_camera.set_overlay("physics_ragdoll", true)
	studio.hat_camera.update_frame(studio, 0.016)
	if not check(studio.hat_camera._immediate.get_surface_count() > 0,
		"physics_ragdoll overlay must emit ImmediateMesh geometry", studio):
		return
	studio.hat_camera.set_overlay("physics_ragdoll", false)

	# Let ragdoll descend within options.recovery (0.96m) before testing RecoverFront/RecoverBack pose matching
	drive_impl.gravity_comp = 0.0
	var settle_t := 0
	while is_instance_valid(actor.physical.anchor) and actor.physical.anchor.global_position.y > 0.88 and settle_t < 90:
		await physics_frame
		settle_t += 1

	# Trigger ragdoll recovery and verify zero-pop quintic blend starts & finishes normalized!
	actor.set_key("X", true)
	await step_physics(2)
	actor.set_key("X", false)
	var rec_state := str(actor.state)
	var blend_seen := bool(actor.modifier.recovery_blend_active)
	var q_err_mid := _max_quat_deviation(actor.get_node(studio.builder.skeleton_path))
	await step_physics(28)
	var blend_done := not bool(actor.modifier.recovery_blend_active)
	var q_err_end := _max_quat_deviation(actor.get_node(studio.builder.skeleton_path))
	if not check(blend_seen and blend_done and q_err_mid < 0.002 and q_err_end < 0.002,
		"Zero-pop recovery blend failed (state=%s seen=%s done=%s q_mid=%.5f q_end=%.5f)" % [rec_state, str(blend_seen), str(blend_done), q_err_mid, q_err_end], studio):
		return
	if not check(actor.last_pose_match_clip != "" and actor.last_pose_match_costs.size() == 3,
		"N-clip pose matching did not evaluate 3 candidates (state=%s chosen=%s costs=%s)" % [rec_state, actor.last_pose_match_clip, str(actor.last_pose_match_costs)], studio):
		return
	studio.action("stop")
	print("PASS [3/6]: D5 N-clip pose_matching (chosen=%s) & zero-pop quintic recovery blend (q_err=%.5f)" % [actor.last_pose_match_clip, q_err_end])
	print("PASS [4/6]: D6 overlays (docking_targets, foot_ik_contacts, physics_ragdoll) emitted cleanly")
	print("PASS [6/6]: D4 NM.PoweredDrive (ticks=%d, RightArm=0.15, balance_err=%s)" % [int(drive_impl.tick_count), str(actor.physical.last_balance_error)])

	# Test 5: D1 HAT Multi-Character Scene Viewport (add -> play -> pair events -> stop -> clear)
	if not check(not studio.scene_actors_row.visible, "scene_actors_row must stay hidden in single-actor mode", studio):
		return
	var add_res: Dictionary = studio.add_scene_character("Grand.character.json", Vector3(-1.8, 0.0, 0.0), 90.0)
	if not check(bool(add_res.get("ok", false)) and studio.get_all_scene_actors().size() == 2 and studio.scene_actors_row.visible,
		"add_scene_character failed: " + str(add_res), studio):
		return
	var partner = add_res.actor
	studio.action("play")
	await step_physics(6)
	if not check(actor.running and partner.running and actor.state == "Idle" and partner.state == "Idle",
		"Both actors must run simultaneously in Idle", studio):
		return
	studio.raise_pair_events("LightAttack", "ToggleCover", 1)
	await step_physics(6)
	if not check(actor.state == "MeleeKick" and partner.state in ["IntoCover", "InCover", "CoverStanding"],
		"raise_pair_events failed (primary=%s partner=%s)" % [actor.state, partner.state], studio):
		return
	studio.action("stop")
	studio.clear_scene_characters()
	if not check(studio.get_all_scene_actors().size() == 1 and not studio.scene_actors_row.visible,
		"clear_scene_characters must restore single-actor mode", studio):
		return
	print("PASS [5/6]: D1 HAT Multi-Character Viewport (2 actors simultaneous, pair events -> MeleeKick + IntoCover/InCover)")

	_cleanup(studio)
	await process_frame
	print("ALL_HAT_PHASE123_PASS")
	quit(0)
