extends Node

## Standalone viewport timing. No screenshots, JPEG encoding or HTTP requests in the sample loop.
const Studio := preload("res://demo/studio.gd")
const WARMUP := 20
const FRAMES := 48
signal finished(report: Dictionary)

var run_id := Crypto.new().generate_random_bytes(16).hex_encode()


func measure(studio: Node3D, destination: String) -> void:
	var view := studio.get_viewport()
	var rid := view.get_viewport_rid()
	var prior_vsync := DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	RenderingServer.viewport_set_measure_render_time(rid,true)
	var report := {
		"run_id": run_id,
		"instanced": studio.specimen.instanced,
		"device": OS.get_name() + " · " + RenderingServer.get_video_adapter_name(),
		"resolution": [view.size.x,view.size.y],
		"frames": FRAMES, "warmup": WARMUP, "items": {},
		"updated": Time.get_datetime_string_from_system(true) + "Z"
	}
	var spec = studio.specimen
	spec.show_hero = false
	studio.post.set_mode(0)
	for id in Studio.IDS:
		spec.amount = .45
		spec.select(id)
		var times: Array[float] = []
		var calls: Array[int] = []
		var start := 0
		for i in WARMUP+FRAMES:
			spec.step(i/60.0)
			spec.rotation.y = .18*sin(i/30.0)
			await RenderingServer.frame_post_draw
			if i == WARMUP-1:
				start = Time.get_ticks_usec()
			if i >= WARMUP:
				var gpu := RenderingServer.viewport_get_measured_render_time_gpu(rid)
				if gpu > 0.0 and is_finite(gpu):
					times.append(gpu)
				calls.append(view.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME))
		var elapsed := Time.get_ticks_usec()-start
		times.sort()
		calls.sort()
		var row := {"fps":snappedf(1000000.0*FRAMES/maxi(1,elapsed),.1),
			"gpu_ms":null, "gpu_samples":times.size(),"draw_calls":calls[FRAMES/2],
			"status":"GPU 시간 미지원"}
		if not times.is_empty():
			row.gpu_ms = snappedf(times[times.size()/2],.001)
			row.status = "측정 완료"
		if row.draw_calls <= 0:
			row.status = "그리기 확인 필요"
		report.items[id] = row
		print("LAB_METRIC ",id," ",JSON.stringify(row))
	RenderingServer.viewport_set_measure_render_time(rid,false)
	DisplayServer.window_set_vsync_mode(prior_vsync)
	report.updated = Time.get_datetime_string_from_system(true) + "Z"
	var file := FileAccess.open(destination+".tmp",FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report,"  "))
		file.close()
		var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(destination+".tmp"),ProjectSettings.globalize_path(destination))
		if err != OK:
			push_error("Cannot publish profile: "+str(err))
	else:
		push_error("Cannot write profile")
	finished.emit(report)
