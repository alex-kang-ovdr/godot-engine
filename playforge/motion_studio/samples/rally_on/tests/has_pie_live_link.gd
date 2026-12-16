extends SceneTree

# Comprehensive Regression Suite for:
# 1. HAS 2015.1 Runtime Feature Parity (typed bool/int/float variables, numeric comparisons,
#    wildcard tie-break, disabled/delay_state_change/uninterruptible/abut_end/allow_self/self_mode,
#    trigger intervals, Event+Condition conjunction, Enter/Exit notify events, cyclic/acyclic clip triggers,
#    return-to-previous-state, random transition, start state modes, internal state snapshot/restore)
# 2. PIE Multi-Instance Live Link Server + Dual Simultaneous MotionStudio Clients over REAL TCP:
#    - 2 live PIE character instances (Hero_Alpha, Hero_Beta) running concurrently
#    - 2 simultaneous MotionStudio instances (Studio A, Studio B) independently discovering, attaching,
#      real-time monitoring, sending events (Events dock + Shift+LMB), modifying bool/int/float variables,
#      capturing/restoring HAS internal state, recording PIE stream to Movie timeline, and hot-switching
#      to share the same PIE instance concurrently.

const Graph = preload("res://addons/motion_studio/runtime/motion_graph.gd")
const PieLiveLink = preload("res://addons/motion_studio/runtime/pie_live_link.gd")
const HatLiveLinkClient = preload("res://addons/motion_studio/hat_live_link_client.gd")
const Builder = preload("res://addons/motion_studio/map_builder.gd")
const History = preload("res://addons/motion_studio/map_history.gd")

func _initialize():
	run.call_deferred()

func fail(msg: String):
	printerr("FAIL: ", msg)
	quit(1)

func check(cond: bool, msg: String) -> bool:
	if not cond:
		fail(msg)
		return false
	return true

func pump_tcp(hub, studios: Array, frames: int):
	for i in frames:
		hub.poll_once()
		for st in studios:
			st.live_client.poll()
		await physics_frame

func spawn_pie_actor(parent_world: Node3D, history_name: String, debug_name: String) -> Dictionary:
	var hist := History.new()
	var err := hist.read_file(history_name)
	if err != "":
		fail("read history: " + err)
		return {}
	var b := Builder.new()
	b.add_floor(parent_world)
	b.add_camera(parent_world)
	for s in hist.steps.slice(0, hist.position):
		var a: Dictionary = s.arguments
		match s.tool:
			"map_character": b.add_actor(parent_world, a.asset)
			"map_graph": b.edit_graph(a)
			"map_bind": b.bind_motion(a.slot, a.clip)
	var actor = b.actor
	actor.name = debug_name
	actor.character_debug_name = debug_name
	actor.controlled = true
	# Add HAS typed variables (float, int, bool) + numeric var transition + notify events + clip triggers
	b.edit_graph({"op": "variable", "id": "power_level", "name": "Power Level", "type": "float", "value": 1.0})
	b.edit_graph({"op": "variable", "id": "combo_count", "name": "Combo Count", "type": "int", "value": 0})
	b.edit_graph({"op": "variable", "id": "enraged", "name": "Enraged", "type": "bool", "value": false})
	b.edit_graph({"op": "link", "id": "PowerToSmash", "from": "Ready", "to": "Smash", "when": "var_gt:power_level", "priority": 80, "blend": 0.1, "value": 5.0})
	b.edit_graph({"op": "state_notify", "id": "Serve", "enter_event": "OnEnterServe", "exit_event": "OnExitServe"})
	b.edit_graph({"op": "triggers", "id": "Serve", "items": [{"time": 0.05, "event": "ServeTossPeak", "relative_to_end": false, "acyclic": true}]})
	b.edit_graph({"op": "sm_config", "start_mode": "default", "return_prev_event": "ReturnPrev", "random_trans_event": "RandomNext"})
	actor.start()
	actor.trace_enabled = true
	return {"actor": actor, "bindings": b.bindings}

func run():
	# === PART 1: Pure HAS 2015.1 Graph Evaluation Semantics ===
	var doc := Graph.initial()
	check(Graph.edit(doc, {"op": "variable", "id": "speed_f", "name": "SpeedF", "type": "float", "value": 2.5}) == "", "add float var")
	check(Graph.edit(doc, {"op": "variable", "id": "tier_i", "name": "TierI", "type": "int", "value": 3}) == "", "add int var")
	check(Graph.edit(doc, {"op": "variable", "id": "armed", "name": "Armed", "type": "bool", "value": true}) == "", "add bool var")

	# Numeric comparisons (var_gt, var_eq, var_lt)
	check(Graph.edit(doc, {"op": "link", "id": "NumGT", "from": "Idle", "to": "Run", "when": "var_gt:speed_f", "priority": 20, "blend": 0.1, "value": 2.0}) == "", "add var_gt edge")
	var eval_gt := Graph.evaluate(doc, "Idle", {"var:speed_f": 2.5, "event": ""})
	if not check(eval_gt.get("id") == "NumGT", "var_gt:speed_f should pass when 2.5 > 2.0"): return
	var eval_gt_fail := Graph.evaluate(doc, "Idle", {"var:speed_f": 1.5, "event": ""})
	if not check(eval_gt_fail.get("id", "") != "NumGT", "var_gt:speed_f should fail when 1.5 <= 2.0"): return

	# Disabled flag
	check(Graph.edit(doc, {"op": "link", "id": "NumGT", "from": "Idle", "to": "Run", "when": "var_gt:speed_f", "priority": 20, "blend": 0.1, "value": 2.0, "disabled": true}) == "", "disable edge")
	if not check(Graph.evaluate(doc, "Idle", {"var:speed_f": 9.0, "event": ""}).is_empty(), "disabled edge must not fire"): return

	# Wildcard (*) lower tie-break priority than explicit state-to-state (HAS Manual p.38)
	check(Graph.edit(doc, {"op": "link", "id": "WildTie", "from": "*", "to": "Walk", "when": "flag:armed", "priority": 30, "blend": 0.1, "value": 0.0}) == "", "add wildcard tie")
	check(Graph.edit(doc, {"op": "link", "id": "ExplicitTie", "from": "Idle", "to": "Jump", "when": "flag:armed", "priority": 30, "blend": 0.1, "value": 0.0}) == "", "add explicit tie")
	var tie_win := Graph.evaluate(doc, "Idle", {"flag:armed": true, "event": ""})
	if not check(tie_win.get("id") == "ExplicitTie", "Explicit state-to-state transition must beat wildcard (*) on equal priority"): return

	# Trigger Interval [enter, exit] + Event+Condition conjunction (HAS Manual p.39, p.44)
	check(Graph.edit(doc, {"op": "link", "id": "WinEvCond", "from": "Walk", "to": "Run", "when": "var_gte:tier_i", "priority": 50, "blend": 0.1, "value": 3.0, "trigger_enter": 0.2, "trigger_exit": 0.6, "event_name": "Boost"}) == "", "add interval+event+cond edge")
	if not check(Graph.evaluate(doc, "Walk", {"var:tier_i": 3, "event": "Boost", "__state_time": 0.1}).is_empty(), "before trigger_enter must fail"): return
	if not check(Graph.evaluate(doc, "Walk", {"var:tier_i": 3, "event": "", "__state_time": 0.4}).is_empty(), "missing event_name must fail"): return
	if not check(Graph.evaluate(doc, "Walk", {"var:tier_i": 2, "event": "Boost", "__state_time": 0.4}).is_empty(), "failing var_gte condition must fail"): return
	var hit_evc := Graph.evaluate(doc, "Walk", {"var:tier_i": 3, "event": "Boost", "__state_time": 0.4})
	if not check(hit_evc.get("id") == "WinEvCond", "Event+Condition inside trigger interval should succeed"): return

	# Self-transition allow_self + self_mode (HAS Manual p.45-46)
	check(Graph.edit(doc, {"op": "link", "id": "SelfReset", "from": "Run", "to": "Run", "when": "event", "priority": 40, "blend": 0.1, "value": 0.0, "allow_self": true, "self_mode": "reset"}) == "", "add self transition")
	var self_hit := Graph.evaluate(doc, "Run", {"event": "SelfReset"})
	if not check(self_hit.get("id") == "SelfReset" and self_hit.get("self_mode") == "reset", "self-transition with allow_self should fire"): return
	print("PASS: HAS 2015.1 Graph Semantics (Typed Vars, Wildcard Tie-Break, Disabled, Trigger Interval, Event+Cond, Self-Transition)")

	# === PART 2: Live PIE Runtime (2 Character Instances + Clip Triggers + Notify Events + ReturnPrev + Snapshot/Restore) ===
	var pie_world_a := SubViewport.new()
	pie_world_a.own_world_3d = true
	pie_world_a.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(pie_world_a)
	var root_a := Node3D.new()
	pie_world_a.add_child(root_a)

	var pie_world_b := SubViewport.new()
	pie_world_b.own_world_3d = true
	pie_world_b.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(pie_world_b)
	var root_b := Node3D.new()
	pie_world_b.add_child(root_b)

	var inst_a := spawn_pie_actor(root_a, "RallyPlayer.json", "Hero_Alpha")
	var inst_b := spawn_pie_actor(root_b, "RallyPlayer.json", "Hero_Beta")
	var actor_a = inst_a.actor
	var actor_b = inst_b.actor
	await physics_frame

	# Verify Enter Notify Event + Clip Trigger + Return to Previous State locally on Hero_Alpha
	actor_a.raise_live_event("PlayServe")
	var saw_enter := false
	var saw_trigger := false
	for i in 12:
		await physics_frame
		if "OnEnterServe" in actor_a.emitted_events:
			saw_enter = true
		if "ServeTossPeak" in actor_a.emitted_events:
			saw_trigger = true
	if not check(actor_a.state == "Serve" and saw_enter, "State Enter Notify event OnEnterServe should emit"): return
	if not check(saw_trigger, "Acyclic Clip Trigger ServeTossPeak at 0.05s should fire"): return

	# Return to previous state (HAS m_returnToPreviousStateEventId) + verify Exit Notify Event
	var prev_before := str(actor_a.previous_state)
	actor_a.raise_live_event("ReturnPrev")
	var saw_exit := false
	for i in 3:
		await physics_frame
		if "OnExitServe" in actor_a.emitted_events:
			saw_exit = true
	if not check(actor_a.state == prev_before, "ReturnPrev should return Hero_Alpha to previous state " + prev_before): return
	if not check(saw_exit, "State Exit Notify event OnExitServe should emit on leaving Serve"): return

	# Verify HAS Delay State Change + Uninterruptible-While-Playing runtime semantics
	if not check(Graph.edit(actor_a.graph, {"op": "link", "id": "DelayUnint", "from": "Ready", "to": "Split", "when": "event", "priority": 75, "blend": 0.12, "value": 0.0, "delay_state_change": true, "uninterruptible": true}) == "", "add DelayUnint"): return
	if not check(Graph.edit(actor_a.graph, {"op": "link", "id": "LowInterrupt", "from": "Ready", "to": "Slice", "when": "event", "priority": 40, "blend": 0.05, "value": 0.0}) == "", "add LowInterrupt"): return
	actor_a.rebuild()
	actor_a.raise_live_event("DelayUnint")
	await physics_frame
	if not check(actor_a.state == "Ready", "FLAG_DELAY_STATE_CHANGE should keep logical state in Ready while blend runs, got: " + actor_a.state): return
	# Attempt lower-priority interruption during uninterruptible blend -> MUST be blocked!
	actor_a.raise_live_event("LowInterrupt")
	await physics_frame
	if not check(actor_a.state == "Ready", "Uninterruptible transition (prio 75) must block LowInterrupt (prio 40), got: " + actor_a.state): return
	# Wait for blend (0.12s ~ 8 physics frames) to complete -> logical state should commit to Split!
	for i in 12:
		await physics_frame
	if not check(actor_a.state == "Split", "After delayed blend completes, state must commit to Split, got: " + actor_a.state): return

	# Verify HAS Random Transition Event (m_randomTransitionEventId)
	var before_rand: String = str(actor_a.state)
	actor_a.raise_live_event("RandomNext")
	await physics_frame
	await physics_frame
	if not check(actor_a.state != before_rand, "RandomNext should transition away from " + before_rand): return
	# Reset Hero_Alpha cleanly back to Ready for PIE Live Link tests
	actor_a.raise_live_event("PlayReady")
	await physics_frame
	await physics_frame

	# Isolate discovery dir for deterministic test runs even when live Demo PIE processes exist
	var test_disc := "user://motion_studio_live_test_%d" % OS.get_process_id()
	PieLiveLink.discovery_dir_override = test_disc
	HatLiveLinkClient.discovery_dir_override = test_disc

	# Start PIE Live Link Hub on dynamic loopback port & register BOTH instances
	var hub = PieLiveLink.ensure_hub(self, true, 0)
	if not check(is_instance_valid(hub) and hub.listen_port > 0, "PieLiveLink TCP hub should start listening"): return
	var id_a: String = hub.add_instance(actor_a, "Hero_Alpha", inst_a.bindings)
	var id_b: String = hub.add_instance(actor_b, "Hero_Beta", inst_b.bindings)
	if not check(id_a == "Hero_Alpha" and id_b == "Hero_Beta", "Both PIE instances should register cleanly"): return

	# Verify session auto-discovery finds both instances
	var sessions := HatLiveLinkClient.discover_pie_sessions()
	var found_a := false
	var found_b := false
	for s in sessions:
		if int(s.get("port", 0)) == hub.listen_port:
			for it in s.get("instances", []):
				if it.get("id") == "Hero_Alpha": found_a = true
				if it.get("id") == "Hero_Beta": found_b = true
	if not check(found_a and found_b, "Session discovery should advertise both Hero_Alpha and Hero_Beta"): return
	print("PASS: HAS Clip Triggers, Enter/Exit Notify, ReturnPrev & PIE Multi-Instance Discovery (port=%d)" % hub.listen_port)

	# === PART 3: Spawn 2 Simultaneous MotionStudio Instances & Attach Each to a Different PIE Instance ===
	var studio_a = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	var studio_b = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio_a)
	root.add_child(studio_b)
	await process_frame
	studio_a.load_history("RallyPlayer.json")
	studio_b.load_history("RallyPlayer.json")
	await process_frame

	# Attach Studio A -> Hero_Alpha AND Studio B -> Hero_Beta concurrently!
	studio_a.attach_pie_instance("127.0.0.1", hub.listen_port, "Hero_Alpha")
	studio_b.attach_pie_instance("127.0.0.1", hub.listen_port, "Hero_Beta")
	await pump_tcp(hub, [studio_a, studio_b], 10)
	if not check(studio_a.is_pie_attached() and studio_a.live_client.subscribed_id == "Hero_Alpha", "Studio A should be attached to Hero_Alpha"): return
	if not check(studio_b.is_pie_attached() and studio_b.live_client.subscribed_id == "Hero_Beta", "Studio B should be attached to Hero_Beta"): return
	var test_clients: Array = hub.clients.filter(func(c): return c.studio_id == studio_a.live_client.studio_id or c.studio_id == studio_b.live_client.studio_id)
	if not check(test_clients.size() == 2 and hub.clients.size() >= 2, "PIE Live Link server should hold both test MotionStudio clients concurrently"): return
	if not check(studio_a.live_client.frame_count >= 1 and studio_b.live_client.frame_count >= 1, "Both MotionStudios should receive live telemetry frames"): return
	if not check(str(studio_a.live_client.last_subscribe_opts.get("encoding", "")) == "bin2" and str(studio_a.live_client.last_subscribe_opts.get("pose_format", "")) == "local", "MotionStudio live client should default to Binary v2 local-pose subscribe options"): return
	if not check(str(studio_a.live_client.last_frame.get("codec", "")) in ["bin2_i16", "bin2_f32"] and studio_a.live_client.last_frame.has("pose"), "Studio A should decode 0x02 Binary v2 live frames cleanly"): return
	if not check(studio_a.live_client.last_frame.has("variables") and not bool(studio_a.live_client.last_frame.get("_pose_coalesced", false)), "frame_meta should merge variables into decoded bin2 frames without marking latest frame coalesced"): return
	print("PASS: Dual Simultaneous MotionStudio Instances Attached Concurrently to 2 Different PIE Instances (Binary v2 + frame_meta)")

	# === PART 4: Independent Real-Time Event Dispatch (Studio A -> Hero_Alpha, Studio B -> Hero_Beta) ===
	studio_a.raise_event_live("PlayForehand")
	studio_b.raise_event_live("PlayBackhand")
	await pump_tcp(hub, [studio_a, studio_b], 8)
	if not check(actor_a.state == "Forehand", "Studio A event should transition Hero_Alpha to Forehand, got: " + actor_a.state): return
	if not check(actor_b.state == "Backhand", "Studio B event should transition Hero_Beta to Backhand, got: " + actor_b.state): return
	if not check(studio_a.live_client.last_frame.get("state") == "Forehand", "Studio A live monitor should reflect Hero_Alpha=Forehand"): return
	if not check(studio_b.live_client.last_frame.get("state") == "Backhand", "Studio B live monitor should reflect Hero_Beta=Backhand"): return

	# Also verify GraphView Shift+LMB (raise_event_for_state) routes to PIE!
	studio_a.graph_panel.raise_event_for_state("Ready")
	await pump_tcp(hub, [studio_a, studio_b], 8)
	if not check(actor_a.state == "Ready", "Studio A Graph Shift+LMB should transition Hero_Alpha to Ready in PIE"): return
	print("PASS: Independent Real-Time PIE Event Dispatch (Events Dock + Shift+LMB) Across Multiple Studios")

	# === PART 5: Independent Real-Time Variable Changes (float/int/bool) Triggering Live PIE Behavior ===
	# Studio A sets float power_level=8.5 on Hero_Alpha -> triggers PowerToSmash (var_gt:power_level > 5.0)!
	studio_a.set_variable_live("power_level", 8.5)
	# Studio B sets int combo_count=7 and bool enraged=true on Hero_Beta
	studio_b.set_variable_live("combo_count", 7)
	studio_b.set_variable_live("enraged", true)
	await pump_tcp(hub, [studio_a, studio_b], 10)

	if not check(is_equal_approx(float(actor_a.get_variable("power_level", 0.0)), 8.5), "Hero_Alpha float power_level should be 8.5"): return
	if not check(actor_a.state == "Smash", "Changing power_level=8.5 from Studio A should trigger Hero_Alpha PowerToSmash -> Smash, got: " + actor_a.state): return
	if not check(is_equal_approx(float(actor_b.get_variable("power_level", 0.0)), 1.0), "Hero_Beta power_level must stay isolated at 1.0"): return
	if not check(int(actor_b.get_variable("combo_count", 0)) == 7 and bool(actor_b.get_variable("enraged", false)) == true, "Hero_Beta int/bool variables should update from Studio B"): return
	if not check(int(actor_a.get_variable("combo_count", 0)) == 0 and bool(actor_a.get_variable("enraged", false)) == false, "Hero_Alpha int/bool variables must remain isolated"): return
	studio_b.hat_docks.refresh_static(true)
	studio_b.hat_docks.sync_variable_values({"combo_count": 7, "enraged": true})
	var combo_ctrl: Dictionary = studio_b.hat_docks._var_row_controls.get("combo_count", {})
	var enraged_ctrl: Dictionary = studio_b.hat_docks._var_row_controls.get("enraged", {})
	if not check(is_instance_valid(combo_ctrl.get("spin")) and int(round(combo_ctrl.spin.value)) == 7 and is_instance_valid(enraged_ctrl.get("check")) and bool(enraged_ctrl.check.button_pressed), "sync_variable_values should update variable dock controls in-place without full rebuild"): return
	print("PASS: Independent Real-Time PIE Typed Variable Editing (bool/int/float) & Transition Triggering")

	# === PART 6: PIE Internal State Snapshot & Restore + Live PIE Recording -> Movie Mode ===
	studio_a.snapshot_state_live()
	await pump_tcp(hub, [studio_a, studio_b], 6)
	if not check(not studio_a._local_snapshot.is_empty() and studio_a._local_snapshot.get("state") == "Smash", "Studio A should capture PIE snapshot of Hero_Alpha in Smash"): return
	studio_a.set_variable_live("power_level", 0.5)
	studio_a.raise_event_live("PlayServe")
	await pump_tcp(hub, [studio_a, studio_b], 6)
	if not check(actor_a.state == "Serve", "Hero_Alpha should move to Serve before restore"): return
	studio_a.restore_state_live()
	await pump_tcp(hub, [studio_a, studio_b], 6)
	if not check(actor_a.state == "Smash", "PIE Restore should return Hero_Alpha to Smash, got: " + actor_a.state): return

	# Record live PIE frames directly into Studio A's HAT Timeline, then stop -> auto Movie mode
	if not check(studio_a.hat_timeline.start_recording(), "Studio A should start recording live PIE stream"): return
	studio_a.set_variable_live("power_level", 1.0)
	studio_a.raise_event_live("PlayForehand")
	await pump_tcp(hub, [studio_a, studio_b], 12)
	studio_a.hat_timeline.toggle_movie_state()
	if not check(studio_a.hat_timeline.is_movie_loaded() and studio_a.hat_timeline.get_total_frames() >= 4, "Stopping PIE recording should auto-enter Movie mode with recorded PIE frames"): return
	studio_a.hat_timeline.unload_movie()

	# Hot-switch Studio B to also monitor Hero_Alpha concurrently with Studio A!
	studio_b.attach_pie_instance("127.0.0.1", hub.listen_port, "Hero_Alpha")
	await pump_tcp(hub, [studio_a, studio_b], 6)
	studio_b.raise_event_live("PlaySlice")
	await pump_tcp(hub, [studio_a, studio_b], 8)
	if not check(actor_a.state == "Slice", "Studio B hot-switched to Hero_Alpha should raise PlaySlice"): return
	if not check(studio_a.live_client.last_frame.get("state") == "Slice" and studio_b.live_client.last_frame.get("state") == "Slice", "Both Studio A and Studio B should concurrently observe Hero_Alpha=Slice"): return
	print("PASS: PIE Internal State Snapshot/Restore, PIE Timeline Movie Recording & Shared Multi-Studio Monitoring")

	# === PART 7: Singleton Hub Deduplication + Auto-Attach Toggle & Unclaimed Multi-Character Distribution ===
	# Verify registering same actor twice reuses its slot instead of creating a duplicate or second hub
	var hub2 = PieLiveLink.ensure_hub(self, true, 0)
	if not check(hub2 == hub and hub2.listen_port == hub.listen_port, "PieLiveLink.ensure_hub must reuse singleton hub on the same port"): return
	var dup_id: String = hub.add_instance(actor_a, "Hero_Alpha_Dup", inst_a.bindings)
	if not check(dup_id == "Hero_Alpha" and hub.instances.size() == 2, "Duplicate actor registration must deduplicate cleanly"): return

	# Detach both studios, clear preferred targets, then toggle Auto-Attach ON sequentially:
	# Studio A should auto-claim Hero_Alpha (subscribers=0 -> 1), and Studio B should auto-claim Hero_Beta (subscribers=0 -> 1)!
	studio_a.detach_pie_instance()
	studio_b.detach_pie_instance()
	studio_a.preferred_pie_target = ""
	studio_b.preferred_pie_target = ""
	await pump_tcp(hub, [studio_a, studio_b], 4)

	studio_a.set_auto_attach(true)
	await pump_tcp(hub, [studio_a, studio_b], 10)
	if not check(studio_a.auto_attach_enabled and studio_a.auto_attach_btn.button_pressed, "Auto-Attach toggle button should reflect enabled state"): return
	if not check(studio_a.is_pie_attached(), "Studio A should auto-attach when Auto-Attach is toggled ON"): return
	var first_claimed: String = studio_a.live_client.subscribed_id

	studio_b.set_auto_attach(true)
	await pump_tcp(hub, [studio_a, studio_b], 10)
	if not check(studio_b.is_pie_attached(), "Studio B should auto-attach when Auto-Attach is toggled ON"): return
	var second_claimed: String = studio_b.live_client.subscribed_id
	if not check(first_claimed != second_claimed and (first_claimed in ["Hero_Alpha", "Hero_Beta"]) and (second_claimed in ["Hero_Alpha", "Hero_Beta"]), "Two Auto-Attach studios must automatically attach to 2 DIFFERENT characters, got: " + first_claimed + " & " + second_claimed): return
	print("PASS: Singleton Hub Deduplication + Auto-Attach Toggle & Dual-Character Distribution (%s / %s)" % [first_claimed, second_claimed])

	# Clean teardown
	studio_a.set_auto_attach(false)
	studio_b.set_auto_attach(false)
	studio_a.detach_pie_instance()
	studio_b.detach_pie_instance()
	hub.stop_server()
	PieLiveLink.discovery_dir_override = ""
	HatLiveLinkClient.discovery_dir_override = ""
	var td_abs := ProjectSettings.globalize_path("user://motion_studio_live_test_%d" % OS.get_process_id())
	if DirAccess.dir_exists_absolute(td_abs):
		for tf in DirAccess.get_files_at(td_abs):
			DirAccess.remove_absolute(td_abs.path_join(tf))
		DirAccess.remove_absolute(td_abs)
	studio_a.queue_free()
	studio_b.queue_free()
	pie_world_a.queue_free()
	pie_world_b.queue_free()
	await process_frame
	print("HAS_PIE_LIVE_LINK_ALL_PASS")
	quit(0)
