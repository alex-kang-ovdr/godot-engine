extends SceneTree

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var studio := preload("res://demo/studio.gd").new()
	root.add_child(studio)
	Engine.time_scale = 0
	var checked := 0
	for id in studio.IDS:
		var spec = studio.specimen
		spec.instanced = true
		spec.select(id)
		if not spec.model.get_child(0) is MultiMeshInstance3D:
			continue
		await process_frame
		await RenderingServer.frame_post_draw
		var batched := root.get_texture().get_image()
		var optimized := root.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
		spec.instanced = false
		spec.select(id)
		await process_frame
		await RenderingServer.frame_post_draw
		var original := root.get_texture().get_image()
		var baseline := root.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
		var count := 0
		var error := 0.0
		var background := original.get_pixel(0,0)
		for y in range(0,original.get_height(),2):
			for x in range(0,original.get_width(),2):
				var a := original.get_pixel(x,y)
				var b := batched.get_pixel(x,y)
				if a == background and b == background:
					continue
				error += (absf(a.r-b.r)+absf(a.g-b.g)+absf(a.b-b.b))/3.0
				count += 1
		var mae := error/maxi(1,count)
		print("BATCH ",id," ",baseline," -> ",optimized," foreground_mae=",mae)
		if optimized >= baseline or count < 100 or mae > .075:
			push_error("Batch regression "+id)
			quit(1)
			return
		checked += 1
	print("BATCH_OK ",checked)
	quit(0 if checked == 28 else 1)
