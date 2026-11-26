extends SceneTree

const OUT_PATH := "res://tests/mesh_cloth_lab_ab.png"


func _initialize() -> void:
	call_deferred("_run_capture")


func _run_capture() -> void:
	var packed := load("res://demo/mesh_cloth_lab.tscn") as PackedScene
	var lab := packed.instantiate()
	root.add_child(lab)
	lab.set("_paused", true)
	await process_frame

	for _i in range(30):
		lab.call("step_simulation", 1.0 / 60.0)

	await process_frame
	await RenderingServer.frame_post_draw

	var img: Image = root.get_texture().get_image()
	var err := img.save_png(ProjectSettings.globalize_path(OUT_PATH))
	print("MESH_CAPTURE_DONE err=%d path=%s size=%dx%d" % [err, ProjectSettings.globalize_path(OUT_PATH), img.get_width(), img.get_height()])
	quit(0 if err == OK else 1)
