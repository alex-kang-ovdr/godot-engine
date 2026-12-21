extends SceneTree
## Fixed camera and pose. The main and mask viewports have separate GPU timers.
const WARMUP := 30
const SAMPLES := 120
const MODES := ["half","full","off","material"]

func _initialize() -> void:
	call_deferred("run")

func summary(values: Array[float]) -> Dictionary:
	values.sort()
	if values.is_empty():
		return {"samples":0,"p50":null,"p95":null}
	return {"samples":values.size(),"p50":values[values.size()/2],"p95":values[ceili(values.size()*0.95)-1]}

func run() -> void:
	var lab = load("res://demo/npr/lab.tscn").instantiate()
	root.add_child(lab)
	lab.hud.visible = false
	lab.spinning = false
	var main := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(main,true)
	var records := []
	for index in [17,18]:
		for mode in ([2,0,1] if index == 17 else [2,3,0,1]):
			lab.mask_mode.select(mode)
			lab.select_stage(index)
			var mask := RID()
			if is_instance_valid(lab.selection.viewport):
				mask = lab.selection.viewport.get_viewport_rid()
				RenderingServer.viewport_set_measure_render_time(mask,true)
			var wall: Array[float] = []
			var scene_gpu: Array[float] = []
			var mask_gpu: Array[float] = []
			var draws: Array[float] = []
			for f in WARMUP:
				await process_frame
			for f in SAMPLES:
				var start := Time.get_ticks_usec()
				await process_frame
				wall.append((Time.get_ticks_usec()-start)/1000.0)
				draws.append(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
				var gpu := RenderingServer.viewport_get_measured_render_time_gpu(main)
				if gpu > 0:
					scene_gpu.append(gpu)
				if mask.is_valid():
					gpu = RenderingServer.viewport_get_measured_render_time_gpu(mask)
					if gpu > 0:
						mask_gpu.append(gpu)
			var row := {"stage":index+1,"mode":MODES[mode],"wall_ms":summary(wall),"main_gpu_ms":summary(scene_gpu),"mask_gpu_ms":summary(mask_gpu),"draws":summary(draws)}
			print("P1_MEASURE ",JSON.stringify(row))
			records.append(row)
	var report := {"renderer":RenderingServer.get_current_rendering_method(),"gpu":RenderingServer.get_video_adapter_name(),"size":str(root.size),"warmup":WARMUP,"samples":SAMPLES,"results":records}
	var output := FileAccess.open("res://results/selection_bench.json",FileAccess.WRITE)
	output.store_string(JSON.stringify(report,"  "))
	output.close()
	lab.queue_free()
	await process_frame
	await process_frame
	quit()
