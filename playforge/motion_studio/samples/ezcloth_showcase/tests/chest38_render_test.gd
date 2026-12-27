extends SceneTree

# Run with a rendering driver and --disable-vsync. GPU times are whole-viewport.
const Scene = preload("res://demo/chest38_lab.tscn")

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var lab := Scene.instantiate()
	lab.embedded = true
	root.add_child(lab)
	if not lab.ready_to_run:
		quit(1)
		return
	lab.set_process(false)
	lab.camera.look_at_from_position(Vector3.BACK*0.6,Vector3.ZERO)
	var rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid,true)
	var out := OS.get_cmdline_user_args()
	for id in [0,1,2,2,1,0,1,0,2]:
		lab.configure({"mode":4,"mapping":id,"debug":0})
		lab._restart()
		var gpu := PackedFloat32Array()
		var cpu := PackedFloat32Array()
		for f in 150:
			lab.time += lab.DT
			lab._step(false)
			await RenderingServer.frame_post_draw
			if f<30: continue
			gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
			cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
		gpu.sort()
		cpu.sort()
		print("RENDER mapping=",id," gpu_ms=",gpu[60]," gpu_p95_ms=",gpu[114]," cpu_ms=",cpu[60])
		if not out.is_empty():
			root.get_texture().get_image().save_png(out[0].path_join("mapping%d.png"%id))
	RenderingServer.viewport_set_measure_render_time(rid,false)
	quit()
