extends SceneTree

# Generic Project PIE Automated Test (supports both --headless and --rendering-driver RHI GPU modes).
# Usage:
#   Godot [--rendering-driver opengl3|vulkan|d3d12 | --headless] --path <project> \
#         --script res://addons/motion_studio/tools/pie_auto_test.gd -- [--preset <file.json>] [--all] [--shot <out.png>]

const Graph := preload("res://addons/motion_studio/runtime/motion_graph.gd")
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

func _pump_tcp(hub, studios: Array, frames: int) -> void:
	for _i in frames:
		if is_instance_valid(hub):
			hub.poll_once()
		for st in studios:
			if is_instance_valid(st) and st.live_client != null:
				st.live_client.poll()
		await physics_frame

func _load_actor_world(file_name: String) -> Dictionary:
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
		var tool_id: String = str(entry.tool).trim_prefix("map_")
		var args: Dictionary = entry.arguments
		var ok := true
		match tool_id:
			"floor": b.add_floor(w)
			"lighting": b.add_light(w)
			"camera": b.add_camera(w)
			"character": ok = b.add_actor(w, str(args.asset))
			"graph": ok = b.edit_graph(args)
			"bind": ok = b.bind_motion(str(args.slot), str(args.clip))
			"rig": ok = b.set_rig(str(args.sha256))
			"speed":
				if is_instance_valid(b.actor):
					b.actor.run_speed = float(args.value)
		if not ok:
			var be: String = b.error
			w.queue_free()
			return {"err": "%s step %d [%s]: %s" % [file_name, i, tool_id, be]}
	return {"world": w, "builder": b, "history": h, "err": ""}

func _collect_candidate_events(graph_doc: Dictionary) -> Array:
	var out: Array = []
	var seen := {}
	var transitions = graph_doc.get("transitions", [])
	if transitions is Array:
		for tr in transitions:
			if tr is Dictionary:
				var when_s := str(tr.get("when", ""))
				var ev := str(tr.get("event_name", ""))
				if ev == "" and when_s == "event":
					ev = str(tr.get("id", ""))
				if ev != "" and not seen.has(ev):
					seen[ev] = true
					out.append(ev)
	elif transitions is Dictionary:
		for tid in transitions.keys():
			var tr = transitions[tid]
			if tr is Dictionary:
				var when_s := str(tr.get("when", ""))
				var ev := str(tr.get("event_name", ""))
				if ev == "" and when_s == "event":
					ev = str(tid)
				if ev != "" and not seen.has(ev):
					seen[ev] = true
					out.append(ev)
	return out

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var preset_arg := ""
	var run_all := false
	var shot_path := ""
	var i := 0
	while i < args.size():
		var a := str(args[i])
		if a == "--preset" and i + 1 < args.size():
			preset_arg = str(args[i + 1])
			i += 2
		elif a == "--all":
			run_all = true
			i += 1
		elif a == "--shot" and i + 1 < args.size():
			shot_path = str(args[i + 1])
			i += 2
		elif not a.begins_with("--") and preset_arg == "":
			preset_arg = a
			i += 1
		else:
			i += 1

	var display_driver := DisplayServer.get_name()
	var rhi_active := display_driver != "headless"
	var video_adapter := RenderingServer.get_video_adapter_name()
	var video_vendor := RenderingServer.get_video_adapter_vendor()
	var proj_name := str(ProjectSettings.get_setting("application/config/name", "UnknownProject"))
	print("PIE_RHI_INFO project=%s display=%s rhi_active=%s adapter=%s vendor=%s" % [
		proj_name, display_driver, str(rhi_active), video_adapter, video_vendor
	])

	var hist_dir := ProjectSettings.globalize_path(History.DIR)
	var all_files: Array = []
	if DirAccess.dir_exists_absolute(hist_dir):
		for fn in DirAccess.get_files_at(hist_dir):
			if str(fn).ends_with(".json"):
				all_files.append(str(fn))
		all_files.sort()

	if not _check(not all_files.is_empty(), "No Maps/History/*.json behaviors found in project " + proj_name):
		return

	var target_files: Array = []
	if run_all:
		target_files = all_files.duplicate()
	elif preset_arg != "":
		var normalized := preset_arg if preset_arg.ends_with(".json") else (preset_arg + ".json")
		if not _check(normalized in all_files, "Preset not found: " + normalized):
			return
		target_files = [normalized]
	else:
		target_files = [all_files[0]]

	if rhi_active:
		root.size = Vector2i(1280, 720)

	# 1. Verify all target behaviors boot cleanly and have 0 unreachable states
	var verified_count := 0
	for fn in target_files:
		var loaded := _load_actor_world(fn)
		if not _check(loaded.err == "", "Load failed for %s: %s" % [fn, str(loaded.err)]):
			return
		var w: Node3D = loaded.world
		var b: Builder = loaded.builder
		await process_frame
		if not _check(is_instance_valid(b.actor), fn + ": missing actor"):
			w.queue_free(); return
		var unreach := Graph.unreachable(b.actor.graph)
		if not _check(unreach.is_empty(), fn + ": unreachable states " + str(unreach)):
			w.queue_free(); return
		if not _check(b.actor.ready_to_play(), fn + ": actor not ready_to_play"):
			w.queue_free(); return
		b.actor.start()
		for _f in 6:
			await physics_frame
		b.actor.stop()
		w.queue_free()
		await process_frame
		verified_count += 1
	print("PASS: PIE behaviors validated & stepped (%d/%d)" % [verified_count, target_files.size()])

	# 2. Live PIE + Real TCP PieLiveLink Hub + MotionStudio Live Attach + Input/Event Automation
	var primary_fn: String = str(target_files[0])
	var test_disc := "user://motion_studio_pie_auto_%d" % OS.get_process_id()
	PieLiveLink.discovery_dir_override = test_disc
	HatLiveLinkClient.discovery_dir_override = test_disc

	var pie_loaded := _load_actor_world(primary_fn)
	if not _check(pie_loaded.err == "", "Primary PIE actor load error: " + str(pie_loaded.err)):
		return
	var pie_world: Node3D = pie_loaded.world
	var pie_builder: Builder = pie_loaded.builder
	var pie_actor = pie_loaded.builder.actor
	await process_frame
	pie_actor.name = "PIE_Primary"
	pie_actor.character_debug_name = "PIE_Primary"
	pie_actor.controlled = true
	pie_actor.start()
	pie_actor.trace_enabled = true

	var hub = PieLiveLink.ensure_hub(self, true, 0)
	if not _check(is_instance_valid(hub) and hub.listen_port > 0, "PieLiveLink TCP hub failed to start"):
		pie_world.queue_free(); return
	var inst_id: String = hub.add_instance(pie_actor, "PIE_Primary", pie_builder.bindings)
	if not _check(inst_id == "PIE_Primary", "Failed to register PIE_Primary on hub"):
		pie_world.queue_free(); return

	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	if not _check(studio.open_preset(primary_fn), "Studio failed to open " + primary_fn):
		studio.queue_free(); pie_world.queue_free(); return
	await process_frame

	studio.attach_pie_instance("127.0.0.1", hub.listen_port, "PIE_Primary")
	await _pump_tcp(hub, [studio], 12)
	if not _check(studio.is_pie_attached() and studio.live_client.subscribed_id == "PIE_Primary" and studio.live_client.frame_count >= 1,
		"Studio failed to attach to PIE_Primary over TCP (port=%d frames=%d)" % [hub.listen_port, studio.live_client.frame_count]):
		studio.queue_free(); pie_world.queue_free(); return
	print("PASS: PIE Live Link TCP attached (port=%d, instance=PIE_Primary, frames=%d, initial_state=%s)" % [hub.listen_port, studio.live_client.frame_count, str(pie_actor.state)])

	# 3. Exercise live events & directional inputs over PIE Live Link
	var initial_state := str(pie_actor.state)
	var raised_events: Array = []
	var candidate_events := _collect_candidate_events(pie_actor.graph)
	for ev in candidate_events.slice(0, 3):
		studio.raise_event_live(str(ev))
		raised_events.append(str(ev))
		await _pump_tcp(hub, [studio], 6)
	# Also step a short movement key probe if accepted
	for k in ["W", "D", "Space"]:
		if pie_actor.accepts_key(k):
			pie_actor.set_key(k, true)
			await _pump_tcp(hub, [studio], 6)
			pie_actor.set_key(k, false)
			await _pump_tcp(hub, [studio], 4)
			break
	print("PASS: PIE live events & input automation stepped (events=%s, final_state=%s)" % [str(raised_events), str(pie_actor.state)])

	# 4. Verify 3D Viewport Expand ("크게 보기") and Restore inside live Studio
	studio.toggle_viewport_expand(true)
	await _pump_tcp(hub, [studio], 4)
	if not _check(studio.is_viewport_expanded(), "Studio toggle_viewport_expand(true) failed"):
		studio.queue_free(); pie_world.queue_free(); return
	studio.toggle_viewport_expand(false)
	await _pump_tcp(hub, [studio], 4)
	if not _check(not studio.is_viewport_expanded(), "Studio toggle_viewport_expand(false) failed"):
		studio.queue_free(); pie_world.queue_free(); return
	print("PASS: MotionStudio 3D Viewport Expand (크게 보기) toggle & restore verified")

	# 5. Capture real GPU RHI proof screenshot when non-headless
	var captured_shot := ""
	if rhi_active:
		for _f in 4:
			await process_frame
		var img := root.get_texture().get_image()
		if img:
			if shot_path == "":
				var stem := primary_fn.trim_suffix(".json")
				var default_dir := ProjectSettings.globalize_path("res://../../test-results/separated_gallery")
				if not DirAccess.dir_exists_absolute(default_dir.get_base_dir()):
					default_dir = ProjectSettings.globalize_path("res://test-results")
				shot_path = default_dir.path_join("pie_rhi_%s.png" % stem)
			DirAccess.make_dir_recursive_absolute(shot_path.get_base_dir())
			var serr := img.save_png(shot_path)
			if not _check(serr == OK, "Failed saving RHI PIE screenshot: " + str(serr)):
				studio.queue_free(); pie_world.queue_free(); return
			captured_shot = shot_path
			print("PASS: RHI GPU screenshot captured (%dx%d) -> %s" % [img.get_width(), img.get_height(), shot_path])

	# Clean shutdown
	studio.detach_pie_instance()
	if studio.lease_role == "WRITER":
		studio.release_file_lock("pie_auto_test_cleanup")
	studio.queue_free()
	pie_actor.stop()
	pie_world.queue_free()
	if is_instance_valid(hub):
		hub.queue_free()
	await process_frame

	var summary := {
		"project": proj_name,
		"primary_behavior": primary_fn,
		"behaviors_checked": verified_count,
		"display_driver": display_driver,
		"rhi_active": rhi_active,
		"video_adapter": video_adapter,
		"initial_state": initial_state,
		"final_state": str(pie_actor.state) if is_instance_valid(pie_actor) else "",
		"raised_events": raised_events,
		"screenshot": captured_shot,
	}
	print("PIE_AUTO_TEST_PASS " + JSON.stringify(summary))
	quit(0)
