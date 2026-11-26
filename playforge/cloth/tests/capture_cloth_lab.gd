extends SceneTree

## Runs cloth_lab.tscn for 45 ticks under live wind + leg kick and saves a PNG screenshot
## for visual A/B inspection (Left: SpringBoneSimulator3D vs Right: PlayForgeBoneCloth).

const OUT_PATH := "res://tests/cloth_lab_ab.png"


func _initialize() -> void:
	call_deferred("_run_capture")


func _run_capture() -> void:
	var packed := load("res://demo/cloth_lab.tscn") as PackedScene
	var lab := packed.instantiate()
	root.add_child(lab)
	lab.set("_paused", true)
	# Allow SpringBoneSimulator3D deferred joint setup to complete before stepping.
	await process_frame

	# Advance 25 deterministic ticks to peak leg kick + live wind so A/B difference is clearly visible.
	for _i in range(25):
		lab.call("step_simulation", 1.0 / 60.0)

	await process_frame
	await RenderingServer.frame_post_draw

	var img: Image = root.get_texture().get_image()
	var err := img.save_png(ProjectSettings.globalize_path(OUT_PATH))
	print("CAPTURE_DONE err=%d path=%s size=%dx%d" % [err, ProjectSettings.globalize_path(OUT_PATH), img.get_width(), img.get_height()])
	quit(0 if err == OK else 1)
