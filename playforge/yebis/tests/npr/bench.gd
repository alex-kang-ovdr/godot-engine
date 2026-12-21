extends SceneTree

## Deterministic NPR A/B and scaling benchmark.
## CLI: godot --path <project> --script res://tests/npr/bench.gd [-- --quick --out user://npr.json]
## Reusable from a running project: instantiate Runner, add it to the tree, then await
## runner.run_benchmark(lab, {"quick": true, "output": "user://npr.json"}).

const LAB_SCENE := "res://demo/npr/lab.tscn"
const DEFAULT_OUTPUT := "user://npr_benchmark.json"
const DEFAULT_WARMUP_FRAMES := 120
const DEFAULT_SAMPLE_FRAMES := 600
const DEFAULT_REPEATS := 3
const QUICK_WARMUP_FRAMES := 8
const QUICK_SAMPLE_FRAMES := 30
const QUICK_REPEATS := 1

const STAGE_NAMES := ["toon", "skin", "outline", "pbr", "anime", "gallery"]
const STRESS_COUNTS := [1, 10, 30, 50]


class Runner extends Node:
	## Runs asynchronously in an existing SceneTree, including device/Android projects.
	## The supplied lab must expose hud, spinning, baseline, count, ink, fx and select_stage().
	func run_benchmark(lab: Node, options: Dictionary = {}) -> Dictionary:
		var quick: bool = bool(options.get("quick", false))
		var warmup_frames: int = int(options.get("warmup_frames", QUICK_WARMUP_FRAMES if quick else DEFAULT_WARMUP_FRAMES))
		var sample_frames: int = int(options.get("sample_frames", QUICK_SAMPLE_FRAMES if quick else DEFAULT_SAMPLE_FRAMES))
		var repeats: int = int(options.get("repeats", QUICK_REPEATS if quick else DEFAULT_REPEATS))
		var output_path: String = str(options.get("output", DEFAULT_OUTPUT))
		var records: Array[Dictionary] = []

		if lab == null or not is_instance_valid(lab):
			return {"ok": false, "error": "A valid NPR lab node is required."}
		if warmup_frames < 0 or sample_frames < 1 or repeats < 1:
			return {"ok": false, "error": "Frame and repeat counts must be positive."}
		lab.get("hud").visible = false
		lab.set("spinning",false)

		var view_rid := get_viewport().get_viewport_rid()
		var gpu_timing_supported := RenderingServer.has_method("viewport_set_measure_render_time") \
			and RenderingServer.has_method("viewport_get_measured_render_time_gpu")
		if gpu_timing_supported:
			RenderingServer.viewport_set_measure_render_time(view_rid, true)

		for test_case in _make_cases():
			var result: Dictionary = await _measure_case(
				lab, test_case, warmup_frames, sample_frames, repeats, gpu_timing_supported
			)
			records.append(result)
			print("NPR_BENCH %s baseline=%s count=%d ink=%s fx=%s wall_p50=%.3fms wall_p95=%.3fms gpu_p50=%s draw_p50=%.1f" % [
				result["case"], str(result["baseline"]), int(result["count"]), str(result["ink"]),
				str(result["fx"]), float(result["wall_ms"]["median"]), float(result["wall_ms"]["p95"]),
				str(result["gpu_ms"]["median"]), float(result["draw_calls"]["median"]),
			])

		var payload := {
			"benchmark": "playforge_npr",
			"timestamp_utc": Time.get_datetime_string_from_system(true, true),
			"godot_version": Engine.get_version_info(),
			"renderer": {
				"method": RenderingServer.get_current_rendering_method(),
				"adapter_name": RenderingServer.get_video_adapter_name(),
				"adapter_vendor": RenderingServer.get_video_adapter_vendor(),
				"gpu_timing_supported": gpu_timing_supported,
			},
			"hardware": {
				"os": OS.get_name(),
				"os_version": OS.get_version(),
				"cpu": OS.get_processor_name(),
				"cpu_logical_threads": OS.get_processor_count(),
				"device_model": OS.get_model_name(),
			},
			"viewport": {
				"width": get_viewport().get_visible_rect().size.x,
				"height": get_viewport().get_visible_rect().size.y,
				"window_width": DisplayServer.window_get_size().x,
				"window_height": DisplayServer.window_get_size().y,
			},
			"settings": {
				"warmup_frames": warmup_frames,
				"sample_frames_per_repeat": sample_frames,
				"repeats": repeats,
				"vsync_mode": DisplayServer.window_get_vsync_mode(),
				"gpu_timing_note": "Null when the renderer does not expose a positive GPU render-time measurement; wall time is never substituted.",
			},
			"results": records,
		}

		var absolute_output := ProjectSettings.globalize_path(output_path)
		var directory := absolute_output.get_base_dir()
		var mkdir_error := DirAccess.make_dir_recursive_absolute(directory)
		if mkdir_error != OK and mkdir_error != ERR_ALREADY_EXISTS:
			return {"ok": false, "error": "Could not create output directory: %s" % directory, "results": records}
		var file := FileAccess.open(absolute_output, FileAccess.WRITE)
		if file == null:
			return {"ok": false, "error": "Could not open output file: %s" % absolute_output, "results": records}
		file.store_string(JSON.stringify(payload, "\t"))
		file.close()
		print("NPR_BENCH_SAVED path=%s" % absolute_output)
		return {"ok": true, "output": absolute_output, "results": records}


	func _make_cases() -> Array[Dictionary]:
		var cases: Array[Dictionary] = []
		# Each visual stage is measured as a deterministic baseline/effect pair.
		for stage in range(STAGE_NAMES.size()):
			var effect_ink := stage == 2
			cases.append({
				"case": "%02d_%s_baseline" % [stage, STAGE_NAMES[stage]],
				"stage": stage,
				"baseline": true,
				"count": 1,
				"ink": false,
				"fx": false,
			})
			cases.append({
				"case": "%02d_%s_effect" % [stage, STAGE_NAMES[stage]],
				"stage": stage,
				"baseline": false,
				"count": 1,
				"ink": effect_ink,
				"fx": false,
			})
		# The stress stage forms a complete 4-count x outline x YEBIS matrix.
		for count in STRESS_COUNTS:
			for ink in [false, true]:
				for fx in [false, true]:
					cases.append({
						"case": "06_stress_%d_%s_%s" % [count, "outline" if ink else "no_outline", "yebis" if fx else "no_yebis"],
						"stage": 6,
						"baseline": false,
						"count": count,
						"ink": ink,
						"fx": fx,
					})
		return cases


	func _measure_case(lab: Node, test_case: Dictionary, warmup_frames: int, sample_frames: int, repeats: int, gpu_timing_supported: bool) -> Dictionary:
		# Set all exported controls before switching the stage, so select_stage observes a full config.
		lab.set("baseline", bool(test_case["baseline"]))
		lab.set("count", int(test_case["count"]))
		lab.set("ink", bool(test_case["ink"]))
		lab.set("fx", bool(test_case["fx"]))
		lab.call("select_stage", int(test_case["stage"]))
		if lab.get("spinning") != null:
			lab.set("spinning", false)
		for _warmup in range(warmup_frames):
			await get_tree().process_frame

		var wall_samples: Array[float] = []
		var gpu_samples: Array[float] = []
		var draw_samples: Array[float] = []
		for _repeat in range(repeats):
			for _sample in range(sample_frames):
				var start_us := Time.get_ticks_usec()
				await get_tree().process_frame
				wall_samples.append(float(Time.get_ticks_usec() - start_us) / 1000.0)
				if gpu_timing_supported:
					var gpu_ms := RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
					if gpu_ms > 0.0:
						gpu_samples.append(gpu_ms)
				draw_samples.append(float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)))

		return {
			"case": test_case["case"],
			"stage": int(test_case["stage"]),
			"baseline": bool(test_case["baseline"]),
			"count": int(test_case["count"]),
			"ink": bool(test_case["ink"]),
			"fx": bool(test_case["fx"]),
			"sample_count": wall_samples.size(),
			"gpu_sample_count": gpu_samples.size(),
			"wall_ms": _summary(wall_samples),
			"gpu_ms": _summary(gpu_samples) if gpu_timing_supported and not gpu_samples.is_empty() else {"median": null, "p95": null},
			"draw_calls": _summary(draw_samples),
		}


	func _summary(values: Array[float]) -> Dictionary:
		if values.is_empty():
			return {"median": null, "p95": null}
		var sorted := values.duplicate()
		sorted.sort()
		return {
			"median": snappedf(_percentile(sorted, 0.50), 0.001),
			"p95": snappedf(_percentile(sorted, 0.95), 0.001),
		}


	func _percentile(sorted_values: Array[float], percentile: float) -> float:
		var index := clampi(int(ceil(float(sorted_values.size() - 1) * percentile)), 0, sorted_values.size() - 1)
		return sorted_values[index]


func _initialize() -> void:
	call_deferred("_run_cli")


func _run_cli() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	var quick := OS.get_cmdline_user_args().has("--quick")
	var output := _command_line_output()
	var packed := load(LAB_SCENE) as PackedScene
	if packed == null:
		push_error("NPR benchmark could not load %s" % LAB_SCENE)
		quit(1)
		return
	var lab := packed.instantiate()
	root.add_child(lab)
	await process_frame
	var runner := Runner.new()
	root.add_child(runner)
	var report: Dictionary = await runner.run_benchmark(lab, {"quick": quick, "output": output})
	if not bool(report.get("ok", false)):
		push_error("NPR benchmark failed: %s" % str(report.get("error", "unknown error")))
		quit(1)
		return
	runner.queue_free()
	lab.queue_free()
	await process_frame
	quit(0)


func _command_line_output() -> String:
	var args := OS.get_cmdline_user_args()
	for i in range(args.size()):
		if args[i].begins_with("--out="):
			return args[i].trim_prefix("--out=")
		if args[i] == "--out" and i + 1 < args.size():
			return args[i + 1]
	return DEFAULT_OUTPUT


