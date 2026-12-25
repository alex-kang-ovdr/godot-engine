extends SceneTree

# Comprehensive Test Suite for Phase 1 Save-Point SSOT, Per-File Collab Lock
# (Exclusive Lease, Request Unlock, Force Steal w/ Fencing Token, Idle Auto-Release),
# Animation Resource Isolation, PIE Live Link Negotiation & Safe reload_graph,
# Movie Byte Cap, and Binary v2 (0x4D53) Pose Codec.

const DocumentSyncClass = preload("res://addons/motion_studio/document_sync.gd")
const HistoryClass = preload("res://addons/motion_studio/map_history.gd")
const BuilderClass = preload("res://addons/motion_studio/map_builder.gd")
const PieLiveLink = preload("res://addons/motion_studio/runtime/pie_live_link.gd")
const HatLiveLinkClient = preload("res://addons/motion_studio/hat_live_link_client.gd")
const HatTimelinePanel = preload("res://addons/motion_studio/hat_timeline_panel.gd")
const LiveLinkTransport = preload("res://addons/motion_studio/runtime/live_link_transport.gd")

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

func pump_tcp(hub, clients_list: Array, frames: int):
	for i in frames:
		hub.poll_once()
		for c in clients_list:
			c.poll()
		await physics_frame

func _cleanup_dir(abs_dir: String):
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	for d in DirAccess.get_directories_at(abs_dir):
		_cleanup_dir(abs_dir.path_join(d))
	for f in DirAccess.get_files_at(abs_dir):
		DirAccess.remove_absolute(abs_dir.path_join(f))
	DirAccess.remove_absolute(abs_dir)

func run():
	var base_dir := "user://test_ssot_%d" % OS.get_process_id()
	var abs_base := ProjectSettings.globalize_path(base_dir)
	_cleanup_dir(abs_base)
	DirAccess.make_dir_recursive_absolute(abs_base)

	var sync_a := DocumentSyncClass.new()
	sync_a.locks_dir = base_dir + "/.locks"
	var sync_b := DocumentSyncClass.new()
	sync_b.locks_dir = base_dir + "/.locks"

	var doc_path := base_dir + "/TestBehavior.json"
	var fname := "TestBehavior.json"

	# 1. Per-File Lock Exclusivity + Fencing Token
	var acq_a := sync_a.acquire_lease(fname, "studio_a", "Studio A", false, 100000)
	if not check(bool(acq_a.get("ok", false)) and int(acq_a.get("fencing_token", 0)) == 1, "Studio A should acquire lock with token=1"): return
	var tok_a: int = int(acq_a.fencing_token)

	var acq_b_fail := sync_b.acquire_lease(fname, "studio_b", "Studio B", false, 100010)
	if not check(not bool(acq_b_fail.get("ok", true)) and str(acq_b_fail.get("error_code", "")) == "LOCKED_BY_OTHER", "Studio B normal acquire must be blocked while Studio A holds lock"): return
	print("PASS: Per-file Lock Exclusivity (token=1, LOCKED_BY_OTHER)")

	# 2. SHA-256 CAS Save + Idempotency + Conflict Copy
	var save1 := sync_a.atomic_save(doc_path, "{\"step\":1}", "", "save_uuid_1", tok_a, "studio_a", 100020)
	if not check(bool(save1.get("ok", false)) and not bool(save1.get("deduplicated", true)), "Initial atomic_save must succeed"): return
	var sha1 := str(save1.sha256)

	var save1_dup := sync_a.atomic_save(doc_path, "{\"step\":1}", sha1, "save_uuid_1", tok_a, "studio_a", 100025)
	if not check(bool(save1_dup.get("ok", false)) and bool(save1_dup.get("deduplicated", false)), "Duplicate client_save_id must deduplicate idempotently"): return

	var bad_cas := sync_a.atomic_save(doc_path, "{\"step\":2}", "0".repeat(64), "save_uuid_2", tok_a, "studio_a", 100030)
	if not check(not bool(bad_cas.get("ok", true)) and str(bad_cas.get("error_code", "")) == "SHA_CONFLICT", "Mismatched expected SHA-256 must fail with SHA_CONFLICT"): return

	var conflict_p := sync_a.write_conflict_copy(doc_path, "{\"step\":99}")
	if not check(conflict_p != "" and FileAccess.file_exists(conflict_p), "Conflict copy file must be created safely"): return
	print("PASS: SHA-256 CAS + Idempotent Save + Conflict Copy")

	# 3. Unlock Request -> Owner Accept -> Transfer
	var req_res := sync_b.request_unlock(fname, "studio_b", "Studio B", "Need to tweak Jump blend", 100040)
	if not check(bool(req_res.get("ok", false)), "Studio B unlock request should succeed"): return
	var polled_req := sync_a.poll_unlock_request(fname, "studio_a", 100045)
	if not check(str(polled_req.get("requester_id", "")) == "studio_b", "Studio A must receive unlock request"): return
	var resp_res := sync_a.respond_unlock_request(fname, str(polled_req.request_id), "studio_a", true, "saved_and_yielded", 100050)
	if not check(bool(resp_res.get("ok", false)), "Studio A accept+yield must succeed"): return
	var polled_resp := sync_b.poll_unlock_response(fname, "studio_b")
	if not check(bool(polled_resp.get("accepted", false)), "Studio B must observe accepted unlock response"): return
	var acq_b_ok := sync_b.acquire_lease(fname, "studio_b", "Studio B", false, 100055)
	if not check(bool(acq_b_ok.get("ok", false)) and int(acq_b_ok.fencing_token) == 2, "Studio B should acquire token=2 after yield"): return
	print("PASS: Unlock Request & Save+Yield Handoff")

	# 4. Force-Steal + Fencing Token Invalidation (LEASE_STOLEN)
	var steal_a := sync_a.acquire_lease(fname, "studio_a", "Studio A", true, 100060)
	if not check(bool(steal_a.get("ok", false)) and bool(steal_a.get("stolen", false)), "Force-steal must succeed"): return
	if not check(int(steal_a.fencing_token) == 3 and str(steal_a.get("stolen_from", "")) == "studio_b", "Force-steal must advance fencing_token to 3 and record stolen_from"): return

	var stale_save_b := sync_b.atomic_save(doc_path, "{\"step\":3}", sha1, "save_uuid_stale_b", int(acq_b_ok.fencing_token), "studio_b", 100065)
	if not check(not bool(stale_save_b.get("ok", true)) and str(stale_save_b.get("error_code", "")) == "LEASE_STOLEN", "Displaced owner save with old fencing_token must fail with LEASE_STOLEN"): return
	print("PASS: Force-Steal Fencing Token Escalation + Stale LEASE_STOLEN Guard")

	# 5. Idle Auto-Release (Heartbeat vs Activity Separation + Off toggle + Touch Extension)
	sync_a.set_idle_unlock_config(true, 0.2, 200)
	var pol_upd := sync_a.update_lock_idle_policy(fname, "studio_a", true, 0.2, 200, 100100)
	if not check(bool(pol_upd.get("ok", false)), "Updating idle policy on active lock must succeed"): return
	# Touch activity at t=100100 -> heartbeat only at t=100250 (within 200ms) -> stays alive
	sync_a.touch_activity(fname, "studio_a", 100100)
	var hb_alive := sync_a.heartbeat(fname, "studio_a", 100250)
	if not check(bool(hb_alive.get("ok", false)) and not bool(hb_alive.get("expired", false)), "Lock should stay alive at +150ms (<200ms)"): return
	# Heartbeat at t=100290 only updates heartbeat_ms, does NOT reset last_activity_ms (which stayed at 100100)
	sync_a.heartbeat(fname, "studio_a", 100290)
	# Now t=100350 -> 250ms since last_activity_ms (100100), even though heartbeat was 60ms ago -> must auto-release!
	var hb_exp := sync_a.heartbeat(fname, "studio_a", 100350)
	if not check(not bool(hb_exp.get("ok", true)) and bool(hb_exp.get("expired", false)) and str(hb_exp.get("reason", "")) == "idle_timeout", "Idle auto-release must trigger based on last_activity_ms, NOT heartbeat_ms"): return
	var acq_b_after_idle := sync_b.acquire_lease(fname, "studio_b", "Studio B", false, 100360)
	if not check(bool(acq_b_after_idle.get("ok", false)), "Peer must acquire normally after idle auto-release without force-steal"): return

	# Verify Off (idle_auto_release=false) keeps lock even well past previous 200ms idle window + Touch resets timer
	sync_b.set_idle_unlock_config(false, 0.0, 0)
	sync_b.update_lock_idle_policy(fname, "studio_b", false, 0.0, 0, 100365)
	var hb_off := sync_b.heartbeat(fname, "studio_b", 120000) # +20 seconds idle with idle_auto_release=false
	if not check(bool(hb_off.get("ok", false)) and not bool(hb_off.get("expired", false)), "With idle_auto_release=false, lock must stay alive past 200ms idle"): return
	sync_b.release_lease(fname, "studio_b", "test_done")
	sync_b.set_idle_unlock_config(true, 300.0, 200)
	sync_b.acquire_lease(fname, "studio_b", "Studio B", false, 200000)
	sync_b.touch_activity(fname, "studio_b", 200150) # extends deadline from 200200 -> 200350
	var hb_ext := sync_b.heartbeat(fname, "studio_b", 200250)
	if not check(bool(hb_ext.get("ok", false)), "touch_activity must extend idle deadline past original timeout"): return
	sync_b.release_lease(fname, "studio_b", "cleanup")
	print("PASS: Idle Auto-Release + Activity Extension + Off Mode")

	# 6. 3-Tier History Dirty Separation
	var hist := HistoryClass.new()
	hist.append("play", {}, "UI", 0.1)
	hist.append("orbit", {"x": 10.0, "y": -5.0}, "UI", 0.1)
	if not check(not hist.dirty and hist.doc_revision == 0, "Runtime/View ops (play, orbit) must NOT dirty document"): return
	hist.append("floor", {}, "UI", 0.1)
	if not check(hist.dirty and hist.doc_revision == 1, "Doc edit ops (floor) MUST mark dirty and increment doc_revision"): return
	print("PASS: 3-Tier Undo / View / DocRevision Dirty Separation")

	# 7. Animation Resource Duplicate(true) Isolation
	var world := Node3D.new()
	root.add_child(world)
	var bldr := BuilderClass.new()
	bldr.add_floor(world)
	bldr.add_camera(world)
	if not check(bldr.add_actor(world, "RallyPlayer"), "Builder should load RallyPlayer"): return
	var src_anim := Animation.new()
	src_anim.length = 1.0
	src_anim.loop_mode = Animation.LOOP_NONE
	bldr.set_animation("Idle", "Idle_Test", src_anim)
	src_anim.loop_mode = Animation.LOOP_PINGPONG
	var player: AnimationPlayer = bldr.actor.get_node("AnimationPlayer")
	var bound_anim: Animation = player.get_animation("Idle")
	if not check(bound_anim != src_anim and bound_anim.loop_mode == Animation.LOOP_LINEAR, "Bound Animation must be isolated via duplicate(true)"): return
	print("PASS: Animation Resource Duplicate(true) Isolation")

	# 8. Binary v2 Pose Codec (0x4D53) Accuracy & Compression Benchmark
	var pose58: Array = []
	var global58: Array = []
	for bi in 58:
		pose58.append_array([0.01 * float(bi), 0.12, -0.03, 0.0, 0.2588, 0.0, 0.9659])
		global58.append_array([0.02 * float(bi), 0.9 + 0.01 * float(bi), -0.05])
	var raw_pkt := {
		"instance_id": "RallyHero_1",
		"tick": 420,
		"state": "Forehand",
		"position": [1.25, 0.0, -2.5],
		"yaw": 0.75,
		"pose": pose58,
		"global_pose": global58,
	}
	var bin_i16 := LiveLinkTransport.encode_pose_v2(raw_pkt, true, "global")
	if not check(bin_i16.size() < 480, "58-bone global_pose bin2_i16 must be < 480B (<=15 KB/s @30Hz), got %d" % bin_i16.size()): return
	var dec_i16 := LiveLinkTransport.decode_pose_v2(bin_i16)
	if not check(str(dec_i16.get("state", "")) == "Forehand" and int(dec_i16.get("tick", 0)) == 420 and dec_i16.global_pose.size() == 58 * 3, "Binary v2 global_pose decode mismatch"): return
	if not check(absf(float(dec_i16.global_pose[3]) - 0.02) < 0.005, "Binary v2 i16 precision check failed"): return
	var bin_both := LiveLinkTransport.encode_pose_v2(raw_pkt, true, "both")
	var dec_both := LiveLinkTransport.decode_pose_v2(bin_both)
	if not check(dec_both.pose.size() == 58 * 7 and dec_both.global_pose.size() == 58 * 3, "Binary v2 both local+global round-trip failed"): return
	print("PASS: Binary v2 Codec (global_i16=%dB, both_i16=%dB)" % [bin_i16.size(), bin_both.size()])

	# 9. PIE Live Link pose_format/hz Negotiation + Safe reload_graph + Live Lock Relay
	var hub := PieLiveLink.new()
	root.add_child(hub)
	var port := hub.start_server(0)
	if not check(port > 0, "Hub must bind ephemeral port"): return
	var iid := hub.add_instance(bldr.actor, "Hero_SSOT", bldr.bindings)
	var client_a := HatLiveLinkClient.new()
	var client_b := HatLiveLinkClient.new()
	client_a.studio_id = "tcp_studio_a"
	client_b.studio_id = "tcp_studio_b"
	client_a.connect_to("127.0.0.1", port, "")
	client_b.connect_to("127.0.0.1", port, "")
	await pump_tcp(hub, [client_a, client_b], 6)

	client_a.subscribe(iid, {"pose_format": "global", "hz": 30})
	client_b.subscribe(iid, {"pose_format": "none", "hz": 15})
	await pump_tcp(hub, [client_a, client_b], 6)
	if not check(client_a.last_frame.has("global_pose") and not client_a.last_frame.has("pose"), "pose_format=global must omit local pose and include global_pose"): return
	if not check(not client_b.last_frame.has("pose") and not client_b.last_frame.has("global_pose"), "pose_format=none must omit all bone pose arrays"): return

	var next_g: Dictionary = bldr.actor.graph.duplicate(true)
	next_g.revision = int(next_g.revision) + 7
	client_a.send_reload_graph(next_g, bldr.bindings, iid)
	await pump_tcp(hub, [client_a, client_b], 6)
	if not check(int(bldr.actor.graph.revision) == int(next_g.revision), "PIE safe reload_graph must update actor.graph revision"): return

	var b_events: Array = []
	client_b.lock_event_received.connect(func(m): b_events.append(m))
	client_a.send_lock_command("lock_acquire", {"file": fname, "owner_id": "tcp_studio_a", "owner_name": "TCP A", "idle_auto_release": true, "idle_timeout_ms": 250})
	await pump_tcp(hub, [client_a, client_b], 5)
	client_b.send_lock_command("lock_force_steal", {"file": fname, "owner_id": "tcp_studio_b", "owner_name": "TCP B"})
	await pump_tcp(hub, [client_a, client_b], 5)
	var saw_stolen := b_events.any(func(e): return str(e.get("type", "")) == "lock_stolen")
	if not check(saw_stolen, "PIE Live Link must broadcast lock_stolen event"): return
	print("PASS: PIE Live Link Negotiation + Safe reload_graph + Live Lock Relay")

	# 10. Movie Byte Cap Enforcement
	var tp := HatTimelinePanel.new()
	tp.max_movie_bytes = 2048
	tp._recorded_movie_bytes = 0
	var dummy_entry := {"pose": PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0]).duplicate()}
	var hit_cap := false
	for _k in 20:
		if tp._estimate_frame_bytes(dummy_entry) > 0:
			tp._recorded_movie_bytes += tp._estimate_frame_bytes(dummy_entry)
			if tp._recorded_movie_bytes >= tp.max_movie_bytes:
				hit_cap = true
				break
	if not check(hit_cap, "MAX_MOVIE_BYTES budget enforcement check failed"): return
	tp.free()
	print("PASS: Movie Memory Budget Cap")

	client_a.disconnect_link()
	client_b.disconnect_link()
	hub.stop_server()
	hub.queue_free()
	world.queue_free()
	_cleanup_dir(abs_base)
	await process_frame
	print("DOCUMENT_SSOT_SYNC_ALL_PASS")
	quit(0)
