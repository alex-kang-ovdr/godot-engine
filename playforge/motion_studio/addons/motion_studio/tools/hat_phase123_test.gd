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

func _test_7_anystate_and_nested_sm(studio) -> bool:
	# 7a. Scoped AnyState runtime, reachability, v6 round-trip, validation & MotionStateBatch
	var doc := {"version": 1, "revision": 0, "start": "Idle", "nodes": {}, "edges": {}, "variables": {}}
	for spec in [
		["Idle", "Locomotion", 80, 80],
		["Run", "Locomotion", 260, 80],
		["Hang", "Parkour/Hang", 80, 220],
		["Vault", "Parkour/Vault", 260, 220],
		["Extra", "ParkourExtra", 440, 220],
		["Dead", "System", 440, 80],
		["Fallback", "System", 620, 80],
	]:
		Graph.edit(doc, {"op": "state", "id": spec[0], "name": spec[0] + " Full", "x": spec[2], "y": spec[3]})
		Graph.edit(doc, {"op": "state_group", "id": spec[0], "group": spec[1]})
	var le1 := Graph.edit(doc, {
		"op": "link", "id": "AnyParkourDrop", "from": "*", "to": "Idle", "when": "event",
		"event_name": "Drop", "priority": 20, "blend": 0.1, "value": 0.0,
		"from_groups": ["Parkour"], "exclude_from": ["Vault"],
	})
	var le2 := Graph.edit(doc, {
		"op": "link", "id": "ExplicitHangDrop", "from": "Hang", "to": "Dead", "when": "event",
		"event_name": "Drop", "priority": 20, "blend": 0.1, "value": 0.0,
	})
	var le3 := Graph.edit(doc, {
		"op": "link", "id": "HighPrioAny", "from": "*", "to": "Fallback", "when": "event",
		"event_name": "Panic", "priority": 50, "blend": 0.1, "value": 0.0,
		"from_groups": ["Parkour"],
	})
	var le4 := Graph.edit(doc, {
		"op": "link", "id": "LowPrioHangPanic", "from": "Hang", "to": "Dead", "when": "event",
		"event_name": "Panic", "priority": 10, "blend": 0.1, "value": 0.0,
	})
	if not check(le1 == "" and le2 == "" and le3 == "" and le4 == "", "Scoped AnyState edits failed: %s %s %s %s" % [le1, le2, le3, le4], studio):
		return false
	if not check(Graph.group_matches("Parkour/Hang", "Parkour") and not Graph.group_matches("ParkourExtra", "Parkour"),
		"group_matches prefix boundary check failed", studio):
		return false
	if not check(Graph.edge_matches_source(doc, doc.edges["AnyParkourDrop"], "Hang")
		and not Graph.edge_matches_source(doc, doc.edges["AnyParkourDrop"], "Vault")
		and not Graph.edge_matches_source(doc, doc.edges["AnyParkourDrop"], "Extra")
		and not Graph.edge_matches_source(doc, doc.edges["AnyParkourDrop"], "Idle"),
		"edge_matches_source scoping/exclude check failed", studio):
		return false
	# Explicit beats wildcard on equal priority; higher-priority wildcard beats lower-priority explicit
	var eq_res := Graph.evaluate(doc, "Hang", {"event": "Drop", "__state_time": 0.1})
	var hi_res := Graph.evaluate(doc, "Hang", {"event": "Panic", "__state_time": 0.1})
	if not check(str(eq_res.get("id", "")) == "ExplicitHangDrop" and str(hi_res.get("id", "")) == "HighPrioAny",
		"Priority tie-break failed (eq=%s hi=%s)" % [str(eq_res), str(hi_res)], studio):
		return false
	# Reachability must NOT treat scoped AnyState targets as reachable from unrelated start
	var unreach := Graph.unreachable(doc)
	if not check("Dead" in unreach and "Fallback" in unreach and "Vault" in unreach,
		"unreachable() must respect scoped AnyState (got %s)" % str(unreach), studio):
		return false

	# v6 round-trip & validation rejection
	var v6 := Codec.graph_to_v6_st_and_layout(doc, "st_any_test", "AnyTest")
	var vst_ok := Codec.validate_st(v6.st)
	var bad_st: Dictionary = v6.st.duplicate(true)
	bad_st.transitions["AnyParkourDrop"]["excludeFrom"] = ["DoesNotExist"]
	var vst_bad := Codec.validate_st(bad_st)
	var rt := Codec.v6_st_and_layout_to_graph(v6.st, v6.layout)
	var rt_e: Dictionary = rt.edges["AnyParkourDrop"]
	if not check(vst_ok.ok and not vst_bad.ok and rt_e.get("from_groups", []) == ["Parkour"] and rt_e.get("exclude_from", []) == ["Vault"],
		"v6 fromGroups/excludeFrom round-trip or validation failed", studio):
		return false

	# MotionStateBatch scoping (skip cleanly if project lacks global script class cache for MotionStateBatch)
	var has_batch_class := false
	for gc in ProjectSettings.get_global_class_list():
		if str(gc.get("class", "")) == "MotionStateBatch":
			has_batch_class = true
			break
	if has_batch_class:
		var batch_scr := load("res://addons/motion_studio/runtime/motion_state_batch.gd")
		var batch = batch_scr.from_st_doc(v6.st)
		var hang_idx: int = batch.state_index("Hang Full")
		var extra_idx: int = batch.state_index("Extra Full")
		var vault_idx: int = batch.state_index("Vault Full")
		var hang_edges: int = batch.edge_begin[hang_idx + 1] - batch.edge_begin[hang_idx]
		var extra_edges: int = batch.edge_begin[extra_idx + 1] - batch.edge_begin[extra_idx]
		var vault_edges: int = batch.edge_begin[vault_idx + 1] - batch.edge_begin[vault_idx]
		if not check(batch != null and hang_edges >= 2 and extra_edges == 0 and vault_edges == 1,
			"MotionStateBatch scoped AnyState mismatch (hang=%d vault=%d extra=%d)" % [hang_edges, vault_edges, extra_edges], studio):
			return false

	# 7a-2. Guard expression parser, eval_guard, Kleene 3-valued static_eval_guard, state tags & v6 round-trip
	if not check(Graph.validate_guard_expr("tag('can_act') && !CarryingBody && Stamina >= 10") == ""
		and Graph.validate_guard_expr("tag('a'") != ""
		and Graph.validate_guard_expr("unknown_fn('x')") != "",
		"validate_guard_expr acceptance/rejection failed", studio):
		return false
	var gdoc := {"version": 1, "revision": 0, "start": "Idle", "nodes": {}, "edges": {}, "variables": {}}
	for gs in [
		["Idle", "Locomotion", ["can_act", "idle_ok"]],
		["CarryIdle", "Combat/Carry", ["carrying"]],
		["Hang", "Parkour/Hang", ["hanging"]],
		["Vault", "Parkour/Vault", []],
		["Locked", "System", []],
	]:
		Graph.edit(gdoc, {"op": "state", "id": gs[0], "name": gs[0], "x": 100, "y": 100})
		Graph.edit(gdoc, {"op": "state_group", "id": gs[0], "group": gs[1]})
		if not (gs[2] as Array).is_empty():
			Graph.edit(gdoc, {"op": "state_tags", "id": gs[0], "tags": gs[2]})
	var ge1 := Graph.edit(gdoc, {
		"op": "link", "id": "AnyAct", "from": "*", "to": "Vault", "when": "event",
		"event_name": "DoAct", "priority": 10, "blend": 0.1, "value": 0.0,
		"guard": "tag('can_act') && !CarryingBody && (Stamina >= -1 || in_group('Combat')) && sensor.ledge",
	})
	var ge2 := Graph.edit(gdoc, {
		"op": "link", "id": "AnyTagOnly", "from": "*", "to": "Locked", "when": "event",
		"event_name": "Drop", "priority": 10, "blend": 0.1, "value": 0.0,
		"guard": "has_tag('hanging') && !in_state('Idle')",
	})
	if not check(ge1 == "" and ge2 == "", "Guarded link edits failed: %s %s" % [ge1, ge2], studio):
		return false
	var ev_ok := Graph.evaluate(gdoc, "Idle", {"event": "DoAct", "var:CarryingBody": false, "var:Stamina": 12.0, "sensor:ledge": true})
	var ev_blk := Graph.evaluate(gdoc, "Idle", {"event": "DoAct", "var:CarryingBody": true, "var:Stamina": 12.0, "sensor:ledge": true})
	var ev_tag_blk := Graph.evaluate(gdoc, "CarryIdle", {"event": "DoAct", "var:CarryingBody": false, "var:Stamina": 12.0, "sensor:ledge": true})
	var ev_hang := Graph.evaluate(gdoc, "Hang", {"event": "Drop"})
	var ev_flag := Graph.eval_guard(gdoc, "Idle", {"flag:ready": true, "speed_above": 3.5, "__norm_time": 0.5}, "ready && speed > 2.0 && norm_time <= 0.6 && state == 'Idle' && group != 'Other'")
	if not check(str(ev_ok.get("id", "")) == "AnyAct" and ev_blk.is_empty() and ev_tag_blk.is_empty() and str(ev_hang.get("id", "")) == "AnyTagOnly" and ev_flag,
		"eval_guard/evaluate mismatch (ok=%s blk=%s tag=%s hang=%s flag=%s)" % [str(ev_ok), str(ev_blk), str(ev_tag_blk), str(ev_hang), str(ev_flag)], studio):
		return false
	# Kleene 3-valued static evaluation: 1=TRUE, 0=FALSE, -1=UNKNOWN
	var st_unk := Graph.static_eval_guard(gdoc, "Idle", "tag('can_act') && !CarryingBody")
	var st_false := Graph.static_eval_guard(gdoc, "CarryIdle", "tag('can_act') && !CarryingBody")
	var st_true := Graph.static_eval_guard(gdoc, "Idle", "tag('can_act') || CarryingBody")
	var st_eq_f := Graph.static_eval_guard(gdoc, "Idle", "state == 'CarryIdle'")
	var g_unreach := Graph.unreachable(gdoc)
	if not check(st_unk == -1 and st_false == 0 and st_true == 1 and st_eq_f == 0
		and not ("Vault" in g_unreach) and ("Locked" in g_unreach) and ("Hang" in g_unreach),
		"static_eval_guard/unreachable mismatch (unk=%d f=%d t=%d eq=%d unreach=%s)" % [st_unk, st_false, st_true, st_eq_f, str(g_unreach)], studio):
		return false
	# v6 tags & guard round-trip + invalid guard rejection
	var gv6 := Codec.graph_to_v6_st_and_layout(gdoc, "st_guard_test", "GuardTest")
	var gvst_ok := Codec.validate_st(gv6.st)
	var gbad_st: Dictionary = gv6.st.duplicate(true)
	gbad_st.transitions["AnyAct"]["guard"] = "bad_fn('x')"
	var gvst_bad := Codec.validate_st(gbad_st)
	var gbad_tags_st: Dictionary = gv6.st.duplicate(true)
	gbad_tags_st.states["Idle"]["tags"] = ["not valid!"]
	var gvst_bad_tags := Codec.validate_st(gbad_tags_st)
	var grt := Codec.v6_st_and_layout_to_graph(gv6.st, gv6.layout)
	if not check(gvst_ok.ok and not gvst_bad.ok and not gvst_bad_tags.ok
		and grt.nodes["Idle"].get("tags", []) == ["can_act", "idle_ok"]
		and str(grt.edges["AnyAct"].get("guard", "")).begins_with("tag('can_act')"),
		"v6 tags/guard round-trip or validation failed (ok=%s bad_g=%s bad_t=%s)" % [str(gvst_ok), str(gvst_bad), str(gvst_bad_tags)], studio):
		return false

	# 7b. GraphPanel Nested SM collapse/expand, mini-map live update & rich tooltip
	var gp = studio.graph_panel
	gp.reset_nested_sm_ui_state()
	gp.sync_graph(true)
	await process_frame
	var subsm_cnt := 0
	var has_any_hub := false
	for ch in gp.canvas.get_children():
		if str(ch.name).begins_with(gp.SUBSM_PREFIX):
			subsm_cnt += 1
		if str(ch.name) == gp.ANY_STATE_NODE:
			has_any_hub = true
	if not check(subsm_cnt >= 5 and has_any_hub and gp._minimap_controls.size() >= 5,
		"GraphPanel must auto-collapse >=5 Sub-SM cards with mini-maps and AnyState hub (sub=%d hub=%s mm=%d)" % [subsm_cnt, str(has_any_hub), gp._minimap_controls.size()], studio):
		return false
	var parkour_mm = null
	for mm in gp._minimap_controls:
		if str(mm.group_path) == "Parkour":
			parkour_mm = mm
			break
	if not check(parkour_mm != null and parkour_mm.mini_rects.has("ClimbHang"),
		"Parkour collapsed mini-map must contain ClimbHang", studio):
		return false
	gp.set_active_state_display("ClimbHang", "ClimbGrab")
	var r_hang: Rect2 = parkour_mm.mini_rects["ClimbHang"]
	var tip_txt: String = parkour_mm._get_tooltip(r_hang.get_center())
	var grp_tip: String = parkour_mm._get_tooltip(Vector2(2.0, 2.0))
	if not check(str(parkour_mm.active_state_id) == "ClimbHang" and tip_txt.contains("Climb Hang") and tip_txt.contains("Clip:") and tip_txt.contains("Tags: hanging") and tip_txt.contains("[if tag('hanging')]") and tip_txt.contains("LIVE ACTIVE") and grp_tip.contains("[Sub-SM] Parkour"),
		"Mini-map live highlight or tooltip failed (active=%s tip=%s grp=%s)" % [str(parkour_mm.active_state_id), tip_txt, grp_tip], studio):
		return false
	gp.set_group_collapsed("Parkour", false)
	await process_frame
	var frame_node_nm: String = gp._group_to_frame_node.get("Parkour", "")
	var has_parkour_frame: bool = frame_node_nm != "" and gp.canvas.has_node(NodePath(frame_node_nm))
	var nested_sub_cnt := 0
	for ch2 in gp.canvas.get_children():
		if str(ch2.name).begins_with(gp.SUBSM_PREFIX):
			var gp2 := str(gp._node_to_group.get(str(ch2.name), ""))
			if gp2.begins_with("Parkour/"):
				nested_sub_cnt += 1
	if not check(has_parkour_frame and nested_sub_cnt == 4,
		"Expanding Parkour must create GraphFrame with 4 nested sub-SM cards (frame=%s nested=%d)" % [str(has_parkour_frame), nested_sub_cnt], studio):
		return false

	# 7c. consolidate_to_anystate() on clean disposable graph
	studio.perform("graph", {"op": "clear"}, "UI")
	for sid_c in [["S1", "G"], ["S2", "G"], ["S3", "G"], ["Dst", "Out"]]:
		studio.perform("graph", {"op": "state", "id": sid_c[0], "name": sid_c[0], "x": 100, "y": 100}, "UI")
		studio.perform("graph", {"op": "state_group", "id": sid_c[0], "group": sid_c[1]}, "UI")
	for src_c in ["S1", "S2", "S3"]:
		studio.perform("graph", {"op": "link", "id": "E_" + src_c, "from": src_c, "to": "Dst", "when": "event", "event_name": "Go", "priority": 10, "blend": 0.1, "value": 0.0}, "UI")
	gp.sync_graph(true)
	var cres: Dictionary = gp.consolidate_to_anystate()
	var after_edges: int = studio.builder.actor.graph.edges.size()
	if not check(int(cres.get("removed", 0)) == 3 and int(cres.get("created", 0)) == 1 and after_edges == 1,
		"consolidate_to_anystate failed (res=%s edges=%d)" % [str(cres), after_edges], studio):
		return false
	print("PASS [7/7]: Scoped AnyState, guard parser/Kleene 3-valued static analysis, state tags, v6 round-trip, Nested SM collapse/expand, mini-map tooltip & consolidate_to_anystate verified")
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
	ap_pm.play("Idle")
	ap_pm.seek(0.0, true)
	ap_pm.pause()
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

	if not await _test_7_anystate_and_nested_sm(studio):
		return

	_cleanup(studio)
	await process_frame
	print("ALL_HAT_PHASE123_PASS")
	quit(0)
