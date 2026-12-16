extends SceneTree

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var lab := preload("res://demo/material_lab_poc.tscn").instantiate()
	root.add_child(lab)
	lab.set_manual_step(true)
	assert(lab.STAGES.size() == 10)
	for index in 10:
		lab.set_stage(index)
		lab.step_time(.25)
		await process_frame
		await RenderingServer.frame_post_draw
		assert(lab._stage_roots[index].visible)
		assert(lab._stage_roots[index].get_child_count() > 0)
	print("LEGACY_OK 10")
	quit()
