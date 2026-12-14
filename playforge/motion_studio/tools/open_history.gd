extends SceneTree

func _initialize():
	open.call_deferred()

func open():
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		printerr("Usage: -- <history.json> [--mapping]")
		quit(1)
		return
	var studio := preload("res://addons/motion_studio/map_studio.gd").new()
	root.add_child(studio)
	await process_frame
	studio.load_history(args[0])
	if studio.failure or not studio.builder.actor:
		printerr(studio.failure if studio.failure else "캐릭터가 없는 이력입니다.")
		quit(1)
		return
	if "--mapping" in args:
		studio.action("graph")
		await process_frame
		studio.graph_panel.open_mapping()
	print("MotionStudio ",args[0]," · ",studio.history.position," steps · ",studio.builder.folder)
