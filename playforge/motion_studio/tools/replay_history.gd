extends SceneTree

func _initialize():
	open.call_deferred()

func open():
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Maps/History 폴더의 이력 파일명을 입력하세요.")
		quit(1)
		return
	var editor = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(editor)
	await process_frame
	editor.load_history(args[0])
	if not editor.failure: editor.begin_replay()
	if editor.failure:
		push_error(editor.failure)
		quit(1)
		return
	var applied := []
	editor.action_applied.connect(func(id): applied.append(id))
	var end := Vector3.ZERO
	while editor.replaying:
		if editor.running: end = editor.builder.actor.position
		await process_frame
	print("REPLAY count=",applied.size()," final=",end," error=",editor.failure)
	if editor.failure or applied.size()!=editor.history.position:
		if "--exit" in args: quit(1)
	elif "--exit" in args:
		await create_timer(0.65).timeout
		quit(0)
