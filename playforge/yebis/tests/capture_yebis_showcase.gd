extends SceneTree

## Deterministic 1:1 On/Off Pair GPU Showcase capture across Forward+, Forward Mobile, and Compatibility (GLES3).

const OUT_DIR := "res://docs/showcase/"


func _initialize() -> void:
	call_deferred("_run_capture")


func _get_shot_group() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shot-group="):
			return arg.split("=", false)[1]
	var args := OS.get_cmdline_user_args()
	for i in range(args.size() - 1):
		if args[i] == "--shot-group":
			return args[i + 1]
	return "desktop"


func _run_capture() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var packed := load("res://demo/yebis_optical_lab.tscn") as PackedScene
	var lab := packed.instantiate()
	root.add_child(lab)
	lab.call("set_hud_visible", false)
	await process_frame
	await process_frame

	var group := _get_shot_group()
	var cases: Array[String] = []
	match group:
		"mobile":
			cases = ["06_mobile"]
		"compat":
			cases = ["07_compat"]
		_:
			cases = [
				"01_cinematic",
				"02_glare",
				"03_bokeh",
				"04_motion",
				"05_grading",
			]

	var all_ok := true
	for case_id in cases:
		for is_on in [false, true]:
			var suffix := "on" if is_on else "off"
			lab.call("apply_showcase_pair", case_id, is_on)

			if case_id == "04_motion":
				# Identical high-speed car/drone/tunnel tracking frames for 1:1 OFF/ON frame match
				for _step_i in range(8):
					lab.call("step_showcase", 1.0 / 60.0)
					await process_frame
			elif case_id == "06_mobile":
				# Advance orbiting rune sparks identically without blurring foreground characters
				for _step_i in range(10):
					lab.call("step_showcase", 1.0 / 60.0)
					await process_frame
			else:
				# 14 frames allows histogram auto-exposure & temporal buffers to settle cleanly
				for _f in range(14):
					await process_frame

			await RenderingServer.frame_post_draw
			var img: Image = root.get_texture().get_image()
			var fname := "%s_%s.png" % [case_id, suffix]
			var out_path := ProjectSettings.globalize_path(OUT_DIR + fname)
			var err := img.save_png(out_path)
			print("PAIR_SHOT_SAVED file=%s err=%d size=%dx%d" % [fname, err, img.get_width(), img.get_height()])
			if err != OK:
				all_ok = false

	if lab.yebis_effect != null:
		lab.yebis_effect.cleanup()
	lab.queue_free()
	await process_frame
	quit(0 if all_ok else 1)
