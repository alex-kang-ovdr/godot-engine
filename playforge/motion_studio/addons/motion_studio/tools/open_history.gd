extends SceneTree

# Standalone MotionStudio launcher (Independent OS Process — distinct from in-editor UnDock OS Window).
# Supports Dev-only Read-Only Runtime Link mode (`--dev-standalone` / `--read-only-link` / `--pid=<game_pid>`).

const HatLiveLinkClient = preload("res://addons/motion_studio/hat_live_link_client.gd")

func _initialize():
	open.call_deferred()

func open():
	var args := OS.get_cmdline_user_args()
	var history_arg := ""
	var pie_target := ""
	var target_pid := 0
	var target_port := 0
	var custom_title := ""
	var swap_rig_name := ""
	var auto_play := false
	var front_view := false
	var no_auto_attach := false
	var dev_standalone := false
	var read_only_link := false
	var auto_reconnect := false
	var open_mapping := false

	for a in args:
		if a.begins_with("--pie-target="):
			pie_target = a.substr("--pie-target=".length()).strip_edges()
		elif a.begins_with("--pid="):
			target_pid = int(a.substr("--pid=".length()).strip_edges())
		elif a.begins_with("--port="):
			target_port = int(a.substr("--port=".length()).strip_edges())
		elif a.begins_with("--title="):
			custom_title = a.substr("--title=".length()).strip_edges()
		elif a.begins_with("--swap-rig="):
			swap_rig_name = a.substr("--swap-rig=".length()).strip_edges()
		elif a == "--play":
			auto_play = true
		elif a == "--front-view":
			front_view = true
		elif a == "--no-auto-attach":
			no_auto_attach = true
		elif a == "--dev-standalone":
			dev_standalone = true
			read_only_link = true
			auto_reconnect = true
		elif a == "--read-only-link":
			read_only_link = true
		elif a == "--auto-reconnect":
			auto_reconnect = true
		elif a == "--mapping":
			open_mapping = true
		elif not a.begins_with("--") and history_arg == "":
			history_arg = a

	if history_arg == "" and not dev_standalone and not read_only_link and target_pid <= 0 and target_port <= 0:
		printerr("Usage: -- [<history.json>] [--dev-standalone] [--read-only-link] [--pid=<game_pid>] [--port=<port>] [--pie-target=<id>] [--title=<text>]")
		quit(1)
		return

	var studio := preload("res://addons/motion_studio/map_studio.gd").new()
	studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(studio)
	await process_frame

	if dev_standalone or read_only_link:
		studio.configure_dev_standalone_readonly(true)
		studio.live_client.auto_reconnect = auto_reconnect or dev_standalone

	if history_arg != "":
		studio.load_history(history_arg, read_only_link)
		if studio.failure:
			printerr(studio.failure)
			quit(1)
			return
		if studio.allowed("floor"): studio.perform("floor", {}, "UI")
		if studio.allowed("lighting"): studio.perform("lighting", {}, "UI")
		if studio.allowed("camera"): studio.perform("camera", {}, "UI")

	if open_mapping:
		studio.action("graph")
		await process_frame
		studio.graph_panel.open_mapping()

	if no_auto_attach:
		studio.set_auto_attach(false, false)
		studio.detach_pie_instance()
	if swap_rig_name != "":
		if not studio.swap_rig(swap_rig_name):
			printerr("Swap Rig failed: ", studio.builder.error)
			quit(1)
			return
		await process_frame
	if front_view and studio.hat_camera:
		studio.hat_camera.yaw = PI - 0.28
		studio.hat_camera.pitch = 0.24
		studio.hat_camera.distance = 3.35
		studio.hat_camera.pivot = Vector3(0.0, 0.95, 0.0)
		studio.hat_camera.has_last_actor_pos = true
		studio.hat_camera.last_actor_pos = Vector3.ZERO
		studio.hat_camera.user_overriding_play_camera = true
		studio.mark_viewport_dirty()
		await process_frame
	if auto_play and not read_only_link and studio.allowed("play"):
		studio.action("play")

	if custom_title != "":
		DisplayServer.window_set_title(custom_title)
	elif dev_standalone or read_only_link:
		DisplayServer.window_set_title("MotionStudio [Dev Standalone Process · Read-Only · PID %d]" % OS.get_process_id())

	if target_pid > 0:
		studio.set_auto_attach(false, false)
		studio.live_client.connect_to_pid(target_pid, pie_target, read_only_link or dev_standalone)
	elif target_port > 0:
		studio.set_auto_attach(false, false)
		if read_only_link or dev_standalone:
			studio.live_client.connect_read_only("127.0.0.1", target_port, pie_target)
		else:
			studio.attach_pie_instance("127.0.0.1", target_port, pie_target)
	elif pie_target != "":
		studio.preferred_pie_target = pie_target
		studio.set_auto_attach(true)

	print("MotionStudio standalone pid=%d read_only=%s history=%s" % [OS.get_process_id(), str(read_only_link), history_arg])
