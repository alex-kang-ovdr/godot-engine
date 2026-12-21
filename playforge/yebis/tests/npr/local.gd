extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var lab = load("res://demo/npr/lab.tscn").instantiate()
	root.add_child(lab)
	lab.spinning = false
	lab.hud.visible = false
	var errors := 0
	var paths: PackedStringArray = lab.local.lut_paths()
	for index in [7,8,9]:
		if index > 7 and lab.local.model_path(index).is_empty():
			print("NPR_LOCAL_SKIP ",index)
			continue
		lab.select_stage(index)
		if lab.kit.active.is_empty():
			errors += 1
		for variant in ([0,1,2] if index == 9 else [0,1]):
			if index == 7:
				lab.lighting = variant + 1
			else:
				lab.close_up = variant == 2
			lab.subject.rotation.y = PI if variant == 1 else 0.0
			lab._update_view()
			for f in 8:
				await process_frame
			await RenderingServer.frame_post_draw
			var im := root.get_texture().get_image()
			if im.save_png("res://results/local_%d_%d.png" % [index,variant]) != OK:
				errors += 1
	if not paths.is_empty():
		lab.select_stage(0)
		lab.hud.visible = true
		lab.selected_lut = lab.local.lut(paths[0])
		if lab.selected_lut.is_empty():
			errors += 1
		lab._apply_fx()
		lab._update_view()
		for f in 12:
			await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://results/local_lut.png")
	print("NPR_LOCAL_DONE errors=",errors," LUTs=",paths.size())
	lab.queue_free()
	await process_frame
	await process_frame
	quit(mini(errors,1))

