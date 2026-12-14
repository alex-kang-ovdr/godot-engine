extends SceneTree

const HatLiveLinkClient = preload("res://addons/motion_studio/hat_live_link_client.gd")

func _initialize():
	open.call_deferred()

func open():
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("Usage: -- <history.json> [--mapping] [--pie-target=<instance_id|auto>] [--title=<text>]")
		quit(1)
		return
	var studio := preload("res://addons/motion_studio/map_studio.gd").new()
	studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(studio)
	await process_frame
	studio.load_history(args[0])
	if studio.failure or not studio.builder.actor:
		printerr(studio.failure if studio.failure else "캐릭터가 없는 이력입니다.")
		quit(1)
		return
	if studio.allowed("floor"): studio.perform("floor", {}, "UI")
	if studio.allowed("lighting"): studio.perform("lighting", {}, "UI")
	if studio.allowed("camera"): studio.perform("camera", {}, "UI")
	if "--mapping" in args:
		studio.action("graph")
		await process_frame
		studio.graph_panel.open_mapping()
	var pie_target := ""
	var custom_title := ""
	for a in args:
		if a.begins_with("--pie-target="):
			pie_target = a.substr("--pie-target=".length()).strip_edges()
		elif a.begins_with("--title="):
			custom_title = a.substr("--title=".length()).strip_edges()
	if custom_title != "":
		DisplayServer.window_set_title(custom_title)
	if pie_target != "":
		_auto_attach_pie(studio, pie_target, custom_title)
	print("MotionStudio ",args[0]," · ",studio.history.position," steps · ",studio.builder.folder)

func _auto_attach_pie(studio, target_id: String, custom_title: String):
	# Poll PIE Live Link discovery files for up to 12 seconds until the PIE process starts advertising
	for attempt in 34:
		var sessions := HatLiveLinkClient.discover_pie_sessions()
		for s in sessions:
			var sport: int = int(s.get("port", 0))
			if sport <= 0:
				continue
			for inst in s.get("instances", []):
				var iid: String = str(inst.get("id", ""))
				if iid != "" and (target_id == "auto" or iid == target_id):
					studio.attach_pie_instance("127.0.0.1", sport, iid)
					if custom_title == "":
						DisplayServer.window_set_title("MotionStudio · PIE LIVE: %s (@:%d)" % [iid, sport])
					print("MotionStudio Auto-Attached PIE: ", iid, " @ 127.0.0.1:", sport)
					return
		await create_timer(0.35).timeout
	print("MotionStudio Auto-Attach timed out waiting for PIE target: ", target_id)
