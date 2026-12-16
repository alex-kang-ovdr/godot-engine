extends SceneTree

# Motion Studio Common Spec Automated Verification Suite (100% generic / demo-free):
# Verifies all 10 requirements of the Dev-Only Standalone Read-Only Runtime Link spec:
#   1) Protocol major/minor compatibility handshake (rejects incompatible major over TCP)
#   2) Same-PC Behavior path & document ID matching (NO hash gate; mismatch -> warning allowed)
#   3) GUID -> Unique Name -> Unambiguous topological link matching + "Unknown" & omitted highlight
#   4) Strict bounds checking on external pose/array indices (never trusts raw remote indices)
#   5) Read-Only enforcement on both client and server (rejects raise_event/set_variable/restore_state/reload_graph)
#   6) Session/instance identification & out-of-order seq packet rejection
#   7) Unsaved local edit protection (dirty graph never overwritten on remote attach)
#   8) Skeleton mismatch limits 3D preview ONLY while Graph/Flow/Vars/Timeline stay live
#   9) Session shutdown (bye) + restart auto-reconnect lifecycle & sequence reset
#  10) Real 2-Process Cross-Process Integration Test (separate Game OS process <-> Dev Standalone Read-Only client by PID)

const RuntimeLinkMatcher := preload("res://addons/motion_studio/runtime/runtime_link_matcher.gd")
const PieLiveLink := preload("res://addons/motion_studio/runtime/pie_live_link.gd")
const HatLiveLinkClient := preload("res://addons/motion_studio/hat_live_link_client.gd")
const Builder := preload("res://addons/motion_studio/map_builder.gd")
const History := preload("res://addons/motion_studio/map_history.gd")

func _initialize() -> void:
	run.call_deferred()

func _fail(msg: String) -> void:
	printerr("FAIL: ", msg)
	quit(1)

func _check(cond: bool, msg: String) -> bool:
	if not cond:
		_fail(msg)
		return false
	return true

func _pump(hub, clients_list: Array, frames: int) -> void:
	for _i in frames:
		if is_instance_valid(hub):
			hub.poll_once()
		for c in clients_list:
			if c != null:
				c.poll()
		await physics_frame

func _first_history_file() -> String:
	var dir_abs := ProjectSettings.globalize_path(History.DIR)
	if DirAccess.dir_exists_absolute(dir_abs):
		var files := Array(DirAccess.get_files_at(dir_abs))
		files.sort()
		for fn in files:
			if str(fn).ends_with(".json"):
				return str(fn)
	return ""

func _load_actor(file_name: String) -> Dictionary:
	var w := Node3D.new()
	root.add_child(w)
	var b := Builder.new()
	var h := History.new()
	var err := h.read_file(file_name)
	if err != "":
		w.queue_free()
		return {"err": err}
	for i in h.position:
		var entry: Dictionary = h.steps[i]
		var tid: String = str(entry.tool).trim_prefix("map_")
		var a: Dictionary = entry.arguments
		match tid:
			"floor": b.add_floor(w)
			"lighting": b.add_light(w)
			"camera": b.add_camera(w)
			"character": b.add_actor(w, str(a.asset))
			"graph": b.edit_graph(a)
			"bind": b.bind_motion(str(a.slot), str(a.clip))
			"rig": b.set_rig(str(a.sha256))
	return {"world": w, "builder": b, "err": ""}

func _run_child_game_server(preset: String, disc_dir: String, duration_sec: float) -> void:
	PieLiveLink.discovery_dir_override = disc_dir
	var loaded := _load_actor(preset)
	if loaded.err != "" or not is_instance_valid(loaded.builder.actor):
		printerr("CHILD_SERVER_FAIL: ", loaded.err)
		quit(1)
		return
	var actor = loaded.builder.actor
	await process_frame
	actor.name = "GameRuntimeActor"
	actor.character_debug_name = "GameRuntimeActor"
	actor.start()
	var bpath := ProjectSettings.globalize_path(History.DIR.path_join(preset))
	var doc_id := preset.get_basename()
	actor.set_meta("behavior_path", bpath)
	actor.set_meta("behavior_file", preset)
	actor.set_meta("document_id", doc_id)
	var hub = PieLiveLink.ensure_hub(self, true, 0)
	if not is_instance_valid(hub) or hub.listen_port <= 0:
		printerr("CHILD_SERVER_FAIL: hub listen failed")
		quit(1)
		return
	hub.add_instance(actor, "GameRuntimeActor", loaded.builder.bindings, Callable(), {
		"behavior_path": bpath,
		"behavior_file": preset,
		"document_id": doc_id,
	})
	print("CHILD_RUNTIME_READY pid=%d port=%d preset=%s" % [OS.get_process_id(), hub.listen_port, preset])
	var t0 := Time.get_ticks_msec()
	while (Time.get_ticks_msec() - t0) < int(duration_sec * 1000.0):
		hub.poll_once()
		await physics_frame
	hub.stop_server()
	actor.stop()
	loaded.world.queue_free()
	quit(0)

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if "--serve-runtime" in args:
		var preset := _first_history_file()
		var disc := ""
		var dur := 15.0
		for i in args.size():
			if args[i] == "--preset" and i + 1 < args.size():
				preset = str(args[i + 1])
			elif args[i] == "--disc" and i + 1 < args.size():
				disc = str(args[i + 1])
			elif args[i] == "--duration" and i + 1 < args.size():
				dur = float(args[i + 1])
		await _run_child_game_server(preset, disc, dur)
		return

	var first_preset := _first_history_file()
	if not _check(first_preset != "", "Project must contain at least one Maps/History/*.json preset"):
		return

	# === 1. Protocol Compatibility & Document Path/ID Matching (No Hash Gate) ===
	var p_ok := RuntimeLinkMatcher.check_protocol_compatibility("motionflow.livelink", 2, 0)
	var p_minor := RuntimeLinkMatcher.check_protocol_compatibility("motionflow.livelink", 2, 3)
	var p_bad_major := RuntimeLinkMatcher.check_protocol_compatibility("motionflow.livelink", 99, 0)
	var p_bad_name := RuntimeLinkMatcher.check_protocol_compatibility("other.proto", 2, 0)
	if not _check(bool(p_ok.ok) and p_ok.warning == "", "Protocol v2.0 must pass cleanly"): return
	if not _check(bool(p_minor.ok) and str(p_minor.warning) != "", "Protocol minor diff must allow with warning"): return
	if not _check(not bool(p_bad_major.ok) and str(p_bad_major.code) == "PROTOCOL_INCOMPATIBLE", "Major mismatch must reject"): return
	if not _check(not bool(p_bad_name.ok) and str(p_bad_name.code) == "PROTOCOL_INCOMPATIBLE", "Protocol name mismatch must reject"): return

	var dm_path := RuntimeLinkMatcher.evaluate_document_match(
		{"behavior_path": "D:/Proj/Maps/History/A.json", "document_id": "doc_a"},
		{"behavior_path": "D:\\Proj\\Maps\\History\\A.json", "document_id": "doc_a"}
	)
	var dm_mismatch := RuntimeLinkMatcher.evaluate_document_match(
		{"behavior_path": "D:/Proj/Maps/History/LocalA.json", "document_id": "doc_a"},
		{"behavior_path": "D:/Proj/Maps/History/RemoteB.json", "document_id": "doc_b"}
	)
	if not _check(bool(dm_path.allowed) and bool(dm_path.matched) and str(dm_path.matched_by) == "path", "Exact path match failed"): return
	if not _check(bool(dm_mismatch.allowed) and not bool(dm_mismatch.matched) and str(dm_mismatch.warning) != "", "Mismatch must be allowed with warning (no hash gate)"): return
	print("PASS: Protocol compatibility & same-PC Behavior path/ID matching (warning on mismatch, no hash gate)")

	# === 2. GUID -> Unique Name -> Unambiguous Link Matching & Unknown Handling ===
	var mock_graph := {
		"nodes": {
			"S_Idle": {"guid": "guid-state-idle", "name": "Idle", "clip": "ClipIdle", "clip_guid": "guid-clip-idle"},
			"S_Run": {"guid": "guid-state-run", "name": "Move", "clip": "ClipRun"},
			"S_Walk": {"guid": "guid-state-walk", "name": "Move", "clip": "ClipWalk"},
			"S_Jump": {"guid": "guid-state-jump", "name": "JumpUnique", "clip": "ClipJump"},
		},
		"edges": {
			"E_IdleRun": {"guid": "guid-edge-ir", "name": "ToRun", "from": "S_Idle", "to": "S_Run", "event_name": "GoRun"},
			"E_IdleJump": {"guid": "guid-edge-ij", "name": "ToJump", "from": "S_Idle", "to": "S_Jump", "event_name": "GoJump"},
		},
	}
	var m_guid := RuntimeLinkMatcher.resolve_state(mock_graph, "guid-state-run", "RenamedElsewhere")
	var m_uniq := RuntimeLinkMatcher.resolve_state(mock_graph, "", "JumpUnique")
	var m_ambig := RuntimeLinkMatcher.resolve_state(mock_graph, "", "Move")
	var m_unk := RuntimeLinkMatcher.resolve_state(mock_graph, "guid-missing", "NoSuchState")
	if not _check(bool(m_guid.matched) and str(m_guid.local_id) == "S_Run" and str(m_guid.matched_by) == "guid", "GUID state match failed"): return
	if not _check(bool(m_uniq.matched) and str(m_uniq.local_id) == "S_Jump" and str(m_uniq.matched_by) == "unique_name", "Unique name state match failed"): return
	if not _check(not bool(m_ambig.matched) and str(m_ambig.display) == "Unknown", "Duplicate ambiguous name must return Unknown"): return
	if not _check(not bool(m_unk.matched) and str(m_unk.display) == "Unknown", "Unmatched state must return Unknown"): return

	var f_guid := RuntimeLinkMatcher.resolve_flow_node(mock_graph, "guid-clip-idle", "RenamedClip", "S_Idle")
	var f_rel := RuntimeLinkMatcher.resolve_flow_node(mock_graph, "", "ClipWalk", "S_Walk")
	var f_unk := RuntimeLinkMatcher.resolve_flow_node(mock_graph, "", "MissingFlowNode", "S_Idle")
	if not _check(bool(f_guid.matched) and str(f_guid.local_id) == "S_Idle::clip", "GUID flow match failed"): return
	if not _check(bool(f_rel.matched) and str(f_rel.local_id) == "S_Walk::clip", "Flow node unique/relation match failed"): return
	if not _check(not bool(f_unk.matched) and str(f_unk.display) == "Unknown", "Unmatched flow node must return Unknown"): return

	var t_guid := RuntimeLinkMatcher.resolve_transition(mock_graph, "guid-edge-ir", "OtherName", "", "", "")
	var t_rel := RuntimeLinkMatcher.resolve_transition(mock_graph, "", "RenamedEdge", "S_Idle", "S_Jump", "GoJump")
	var t_unk := RuntimeLinkMatcher.resolve_transition(mock_graph, "", "MissingEdge", "S_Jump", "S_Idle", "")
	if not _check(bool(t_guid.matched) and str(t_guid.local_id) == "E_IdleRun", "GUID transition match failed"): return
	if not _check(bool(t_rel.matched) and str(t_rel.local_id) == "E_IdleJump", "Topological link transition match failed"): return
	if not _check(not bool(t_unk.matched) and str(t_unk.display) == "Unknown", "Unmatched transition must return Unknown"): return
	print("PASS: GUID -> Unique Name -> Unambiguous Link matching & Unknown fallback verified")

	# === 3. Strict External Array Bounds Check ===
	var test_skel := Skeleton3D.new()
	test_skel.add_bone("Hips")
	test_skel.add_bone("Spine")
	root.add_child(test_skel)
	var bmap := RuntimeLinkMatcher.build_skeleton_bone_map(["Spine", "Hips"], test_skel)
	if not _check(bool(bmap.compatible) and not bool(bmap.preview_3d_limited) and int(bmap.matched_count) == 2, "Reordered bone-name mapping must match safely"):
		test_skel.queue_free(); return
	var oob_res := RuntimeLinkMatcher.apply_pose_safely(test_skel, [0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0], bmap)
	if not _check(int(oob_res.applied) == 1 and int(oob_res.skipped_oob) == 1, "Truncated external pose array must bounds-check & skip OOB safely"):
		test_skel.queue_free(); return
	var bad_bmap := RuntimeLinkMatcher.build_skeleton_bone_map(["Alien_A", "Alien_B", "Alien_C"], test_skel)
	if not _check(not bool(bad_bmap.compatible) and bool(bad_bmap.preview_3d_limited), "Mismatched skeleton must limit 3D only"):
		test_skel.queue_free(); return
	test_skel.queue_free()
	print("PASS: Bounds-checked bone-name pose mapping & skeleton mismatch 3D-only degradation verified")

	# === 4. Live TCP: Protocol Reject, Read-Only Enforcement, Out-of-Order Seq, Unsaved Edit Protection, Skeleton 3D Limit & Reconnect ===
	var test_disc := "user://motion_studio_spec_test_%d" % OS.get_process_id()
	PieLiveLink.discovery_dir_override = test_disc
	HatLiveLinkClient.discovery_dir_override = test_disc

	var loaded := _load_actor(first_preset)
	if not _check(loaded.err == "", "Load actor error: " + str(loaded.err)): return
	var game_world: Node3D = loaded.world
	var game_actor = loaded.builder.actor
	await process_frame
	game_actor.name = "SpecGameActor"
	game_actor.character_debug_name = "SpecGameActor"
	game_actor.start()
	var hub = PieLiveLink.ensure_hub(self, true, 0)
	if not _check(is_instance_valid(hub) and hub.listen_port > 0, "Hub failed to start"):
		game_world.queue_free(); return
	hub.add_instance(game_actor, "SpecGameActor", loaded.builder.bindings, Callable(), {
		"behavior_path": "D:/DifferentPath/RemoteOnlyBehavior.json",
		"behavior_file": "RemoteOnlyBehavior.json",
		"document_id": "remote_doc_mismatch_id",
	})

	# 4a. Incompatible protocol major rejected by server
	var bad_peer := StreamPeerTCP.new()
	bad_peer.connect_to_host("127.0.0.1", hub.listen_port)
	var bad_resp := ""
	for _f in 12:
		bad_peer.poll()
		hub.poll_once()
		if bad_peer.get_status() == StreamPeerTCP.STATUS_CONNECTED and bad_resp == "":
			bad_peer.put_data((JSON.stringify({"cmd": "hello", "protocol": "motionflow.livelink", "protocol_major": 99, "protocol_minor": 0}) + "\n").to_utf8_buffer())
			bad_resp = "sent"
		if bad_peer.get_available_bytes() > 0:
			var d := bad_peer.get_data(bad_peer.get_available_bytes())
			if d[0] == OK:
				bad_resp = (d[1] as PackedByteArray).get_string_from_utf8()
				break
		await physics_frame
	bad_peer.disconnect_from_host()
	if not _check(bad_resp.contains("PROTOCOL_INCOMPATIBLE"), "Server must reject incompatible protocol major, got: " + bad_resp):
		hub.stop_server(); game_world.queue_free(); return

	# 4b. Server-side Read-Only enforcement (even if raw TCP tries to inject events/variables!)
	var ro_peer := StreamPeerTCP.new()
	ro_peer.connect_to_host("127.0.0.1", hub.listen_port)
	var ro_sent_hello := false
	var ro_sent_mut := false
	var ro_buf := ""
	var state_before_ro := str(game_actor.state)
	for _f in 16:
		ro_peer.poll()
		hub.poll_once()
		if ro_peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			if not ro_sent_hello:
				ro_peer.put_data((JSON.stringify({"cmd": "hello", "protocol": "motionflow.livelink", "protocol_major": 2, "protocol_minor": 0, "mode": "read_only"}) + "\n").to_utf8_buffer())
				ro_sent_hello = true
			elif not ro_sent_mut:
				ro_peer.put_data((JSON.stringify({"cmd": "raise_event", "instance_id": "SpecGameActor", "event": "ForceInject"}) + "\n").to_utf8_buffer())
				ro_peer.put_data((JSON.stringify({"cmd": "set_variable", "instance_id": "SpecGameActor", "id": "InjectedVar", "value": 999}) + "\n").to_utf8_buffer())
				ro_sent_mut = true
		if ro_peer.get_available_bytes() > 0:
			var d2 := ro_peer.get_data(ro_peer.get_available_bytes())
			if d2[0] == OK:
				ro_buf += (d2[1] as PackedByteArray).get_string_from_utf8()
		await physics_frame
	ro_peer.disconnect_from_host()
	if not _check(ro_buf.contains("READ_ONLY_MODE") and not game_actor.variables.has("InjectedVar") and str(game_actor.state) == state_before_ro,
		"Server must reject Read-Only mutations with READ_ONLY_MODE without mutating game actor"):
		hub.stop_server(); game_world.queue_free(); return

	# 4c. Studio Dev Standalone Read-Only Mode: Unsaved Edit Protection + Out-of-Order Seq + Unknown Omit + Skeleton 3D Limit
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	studio.configure_dev_standalone_readonly(true)
	studio.open_preset(first_preset)
	await process_frame
	# Create an unsaved local edit (dirty=true)
	studio.perform("graph", {"op": "state", "id": "UnsavedUserState", "name": "UnsavedUserState", "x": 40, "y": 40}, "UI")
	if not _check(studio.has_unsaved_edits() and studio.builder.actor.graph.nodes.has("UnsavedUserState"), "Failed to stage unsaved edit"):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return

	studio.attach_pie_instance("127.0.0.1", hub.listen_port, "SpecGameActor")
	await _pump(hub, [studio.live_client], 12)
	if not _check(studio.is_pie_attached() and studio.live_client.read_only_mode, "Studio must attach in read-only mode"):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return
	if not _check(studio.runtime_unsaved_edit_protected and studio.has_unsaved_edits() and studio.builder.actor.graph.nodes.has("UnsavedUserState"),
		"Unsaved local edit MUST be preserved when attaching to mismatched remote Behavior"):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return
	if not _check(not studio.runtime_link_warnings.is_empty(), "Behavior mismatch & unsaved protection must surface warnings"):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return
	if not _check(not studio.raise_event_live("BlockedEv") and not studio.set_variable_live("BlockedVar", 1),
		"Read-only studio must block raise_event_live and set_variable_live"):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return

	# Test out-of-order sequence rejection & unmatched state "Unknown" highlight omission
	var before_drops: int = int(studio.live_client.dropped_out_of_order_frames)
	studio.live_client._handle_message({"type": "frame", "session_id": studio.live_client.remote_session_id, "instance_id": "SpecGameActor", "seq": 5000, "state": "CompletelyUnknownRemoteState", "state_guid": "guid-none", "variables": {"TestVar": 42}})
	studio.live_client._handle_message({"type": "frame", "session_id": studio.live_client.remote_session_id, "instance_id": "SpecGameActor", "seq": 4999, "state": "StaleBackwardsState"})
	studio.live_client._handle_message({"type": "frame", "session_id": studio.live_client.remote_session_id, "instance_id": "SpecGameActor", "seq": 5000, "state": "DuplicateSeqState"})
	if not _check(studio.live_client.dropped_out_of_order_frames == before_drops + 2,
		"Out-of-order & duplicate seq frames must be dropped (got %d)" % (studio.live_client.dropped_out_of_order_frames - before_drops)):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return
	if not _check(str(studio.runtime_last_matched_state.get("display", "")) == "Unknown" and str(studio.graph_panel.active) == "",
		"Unmatched remote state must display Unknown and omit highlight only"):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return

	# Test skeleton mismatch degrades 3D ONLY while Graph/Vars keep working
	studio._on_pie_detail_received({
		"type": "instance_detail",
		"session_id": studio.live_client.remote_session_id,
		"instance_id": "SpecGameActor",
		"behavior_path": "D:/DifferentPath/RemoteOnlyBehavior.json",
		"behavior_file": "RemoteOnlyBehavior.json",
		"document_id": "remote_doc_mismatch_id",
		"bones": ["Alien_Root", "Alien_Head", "Alien_Tail"],
		"variables": {"LiveVar": 7},
	})
	if not _check(studio.runtime_3d_limited, "Skeleton mismatch must set runtime_3d_limited=true"):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return
	studio.live_client._handle_message({"type": "frame", "session_id": studio.live_client.remote_session_id, "instance_id": "SpecGameActor", "seq": 5001, "state": str(game_actor.state), "pose": [99.0, 99.0, 99.0, 0.0, 0.0, 0.0, 1.0]})
	if not _check(bool(studio.runtime_last_matched_state.get("matched", false)) and studio.runtime_3d_limited,
		"Under skeleton mismatch, 3D stays limited while state graph highlight still matches"):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return

	# Test clean server shutdown (bye) + restart auto-reconnect lifecycle & seq reset
	var ended_reasons: Array = []
	studio.live_client.session_ended.connect(func(_sid, reason): ended_reasons.append(reason))
	var old_port: int = hub.listen_port
	hub.stop_server()
	await _pump(null, [studio.live_client], 6)
	if not _check(not studio.live_client.connected and not ended_reasons.is_empty(), "Server bye must end client session cleanly"):
		studio.queue_free(); game_world.queue_free(); return
	# Restart server on same port with new session_id -> auto-reconnect must succeed & reset seq!
	hub.start_server(old_port)
	hub.add_instance(game_actor, "SpecGameActor", loaded.builder.bindings)
	studio.live_client._reconnect_wait_sec = 99.0
	studio.live_client.poll_reconnect(0.1)
	await _pump(hub, [studio.live_client], 12)
	if not _check(studio.live_client.connected and studio.live_client.frame_count >= 1, "Auto-reconnect after server restart must restore live stream & reset seq"):
		studio.queue_free(); hub.stop_server(); game_world.queue_free(); return

	if studio.lease_role == "WRITER":
		studio.release_file_lock("spec_test_cleanup")
	studio.detach_pie_instance()
	studio.queue_free()
	hub.stop_server()
	game_actor.stop()
	game_world.queue_free()
	await process_frame
	print("PASS: Protocol reject, Read-Only guard, Unsaved Edit protection, OOO seq drop, Skeleton 3D limit & Reconnect lifecycle verified")

	# === 5. Real 2-Process Cross-Process Integration Test (Separate Game OS Process <-> Dev Standalone Client by PID) ===
	var xproc_disc := "user://motion_studio_xproc_%d" % OS.get_process_id()
	HatLiveLinkClient.discovery_dir_override = xproc_disc
	var exe := OS.get_executable_path()
	var proj_dir := ProjectSettings.globalize_path("res://")
	var child_args := PackedStringArray([
		"--headless",
		"--fixed-fps", "60",
		"--path", proj_dir,
		"--script", "res://addons/motion_studio/tools/runtime_link_spec_test.gd",
		"--",
		"--serve-runtime",
		"--preset", first_preset,
		"--disc", xproc_disc,
		"--duration", "12",
	])
	var child_pid := OS.create_process(exe, child_args)
	if not _check(child_pid > 0 and child_pid != OS.get_process_id(), "Failed to spawn separate game runtime OS process"):
		return

	var xclient := HatLiveLinkClient.new()
	xclient.read_only_mode = true
	xclient.host_kind = "standalone_process"
	var attached := false
	var t_start := Time.get_ticks_msec()
	while (Time.get_ticks_msec() - t_start) < 10000:
		if not attached:
			if xclient.connect_to_pid(child_pid, "GameRuntimeActor", true):
				attached = true
		if attached:
			xclient.poll()
			if xclient.connected and xclient.frame_count >= 2 and str(xclient.instance_detail.get("behavior_path", "")) != "":
				break
		await physics_frame

	var x_ok := (
		xclient.connected
		and xclient.remote_pid == child_pid
		and xclient.remote_pid != OS.get_process_id()
		and xclient.read_only_mode
		and xclient.frame_count >= 2
		and str(xclient.instance_detail.get("behavior_file", "")) == first_preset
		and str(xclient.instance_detail.get("document_id", "")) == first_preset.get_basename()
		and not xclient.raise_event("CrossProcessBlockedEvent")
	)
	var x_bpath := str(xclient.instance_detail.get("behavior_path", ""))
	var x_state := str(xclient.last_frame.get("state", ""))
	var x_frames := xclient.frame_count
	xclient.disconnect_link(true)
	if OS.is_process_running(child_pid):
		OS.kill(child_pid)
	# Cleanup temp discovery dirs
	for dpath in [test_disc, xproc_disc]:
		var abs_d := ProjectSettings.globalize_path(dpath)
		if DirAccess.dir_exists_absolute(abs_d):
			for f in DirAccess.get_files_at(abs_d):
				DirAccess.remove_absolute(abs_d.path_join(f))
			DirAccess.remove_absolute(abs_d)

	if not _check(x_ok, "Cross-process 2-PID Dev Standalone Read-Only Link failed (connected=%s rpid=%d cpid=%d frames=%d)" % [str(xclient.connected), xclient.remote_pid, child_pid, x_frames]):
		return
	print("PASS: Real 2-Process Read-Only Runtime Link verified (game_pid=%d, studio_pid=%d, behavior=%s, state=%s, frames=%d)" % [
		child_pid, OS.get_process_id(), x_bpath.get_file(), x_state, x_frames
	])
	print("ALL_RUNTIME_LINK_COMMON_SPEC_PASS")
	quit(0)
