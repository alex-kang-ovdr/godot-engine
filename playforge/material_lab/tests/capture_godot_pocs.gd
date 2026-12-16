extends SceneTree

## Deterministic GPU capture for all 10 Material Lab PoC stages in Forward Mobile.

const OUT_DIR := "res://results/report_web/godot_shots/"


func _initialize() -> void:
	call_deferred("_run_capture")


func _run_capture() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var packed := load("res://demo/material_lab_poc.tscn") as PackedScene
	var lab := packed.instantiate()
	root.add_child(lab)
	lab.call("set_manual_step", true)
	lab.call("set_hud_mode", true)

	await process_frame
	await process_frame

	var stages: Array = lab.get("STAGES")
	var all_ok := true
	for idx in range(stages.size()):
		var meta: Dictionary = stages[idx]
		var shot_id: String = meta["id"]
		lab.call("set_stage", idx)
		for _f in range(10):
			lab.call("step_time", 1.0 / 30.0)
			await process_frame

		await RenderingServer.frame_post_draw
		var img: Image = root.get_texture().get_image()
		if img == null or img.is_empty():
			push_error("Empty image captured for %s" % shot_id)
			all_ok = false
			continue
		if img.get_width() != 960 or img.get_height() != 540:
			img.resize(960, 540, Image.INTERPOLATE_LANCZOS)

		var out_path := ProjectSettings.globalize_path(OUT_DIR + shot_id + ".png")
		var err := img.save_png(out_path)
		print("LAB_POC_SHOT file=%s.png err=%d size=%dx%d" % [shot_id, err, img.get_width(), img.get_height()])
		if err != OK:
			all_ok = false

	lab.queue_free()
	await process_frame
	quit(0 if all_ok else 1)
