extends SceneTree

# Generic GPU screenshot capture helper for any Godot project using addons/motion_studio.
# Usage:
#   Godot --path <project> --rendering-driver opengl3 --script res://addons/motion_studio/tools/capture_behavior_shot.gd -- <Behavior.json> <output.png>

func _initialize() -> void:
	run.call_deferred()

func _wait_frames(n: int) -> void:
	for _i in n:
		await process_frame

func _step_physics(n: int) -> void:
	for _i in n:
		await physics_frame

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var preset_name := ""
	var out_path := ""
	var play_frames := 12
	var width := 1280
	var height := 720
	var i := 0
	while i < args.size():
		var a := str(args[i])
		if a == "--width" and i + 1 < args.size():
			width = clampi(int(args[i + 1]), 640, 2560)
			i += 2
		elif a == "--height" and i + 1 < args.size():
			height = clampi(int(args[i + 1]), 360, 1440)
			i += 2
		elif a == "--frames" and i + 1 < args.size():
			play_frames = clampi(int(args[i + 1]), 0, 120)
			i += 2
		elif preset_name == "":
			preset_name = a
			i += 1
		elif out_path == "":
			out_path = a
			i += 1
		else:
			i += 1

	if out_path == "":
		out_path = ProjectSettings.globalize_path("res://test-results/capture.png")
	DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())

	root.size = Vector2i(width, height)
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await _wait_frames(3)
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()

	if preset_name != "":
		if not preset_name.ends_with(".json"):
			preset_name += ".json"
		if not studio.open_preset(preset_name):
			printerr("CAPTURE_ERROR: failed to open preset ", preset_name)
			if studio.lease_role == "WRITER":
				studio.release_file_lock("capture_cleanup")
			studio.queue_free()
			quit(1)
			return
		await _wait_frames(4)
		if play_frames > 0 and is_instance_valid(studio.builder) and is_instance_valid(studio.builder.actor):
			studio.builder.actor.start()
			await _step_physics(play_frames)
			await _wait_frames(3)
	else:
		await _wait_frames(4)

	var img := root.get_texture().get_image()
	var err := img.save_png(out_path)
	print("CAPTURE_OK path=%s size=%dx%d err=%d" % [out_path, img.get_width(), img.get_height(), err])
	if is_instance_valid(studio.builder) and is_instance_valid(studio.builder.actor):
		studio.builder.actor.stop()
	if studio.lease_role == "WRITER":
		studio.release_file_lock("capture_cleanup")
	studio.queue_free()
	await _wait_frames(1)
	quit(0 if err == OK else 1)
