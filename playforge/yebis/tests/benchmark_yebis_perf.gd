extends SceneTree

## Automated per-feature On/Off GPU/CPU/VRAM performance benchmark across Forward+, Mobile, and GLES3.
## Usage: Godot_v4.7.2-stable_win64_console.exe --path <proj> --rendering-method <method> --script res://tests/benchmark_yebis_perf.gd -- --out perf_desktop.json

const OUT_DIR := "res://docs/showcase/"
const WARMUP_FRAMES := 20
const SAMPLE_FRAMES := 60

const FEATURE_CASES := [
	["00_baseline_off", "Baseline (YEBIS OFF)"],
	["01_composite_lut_lens", "Composite + ACES 2.0 + 2D Strip LUT + Optical Lens"],
	["02_glare_flare", "HDR Optical Glare (Bloom + Star/Anamorphic + Ghost)"],
	["03_bokeh_dof", "Physically-Based Bokeh DoF (N-Blade + Squeeze + Cat's Eye)"],
	["04_exposure_local", "64-bin Histogram Auto Exposure + Local Exposure"],
	["05_motion_blur", "Motion Blur (Per-Object JFA / Camera Depth)"],
	["06_cinematic_stack", "Cinematic Integrated Stack (Glare + Bokeh + AE + LUT + Lens)"],
	["07_full_all_on", "Full Stack ALL ON (Cinematic + Motion Blur)"],
]


func _initialize() -> void:
	call_deferred("_run_benchmark")


func _get_out_name() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			return arg.split("=", false)[1]
	var args := OS.get_cmdline_user_args()
	for i in range(args.size() - 1):
		if args[i] == "--out":
			return args[i + 1]
	return "perf_out.json"


func _percentile(sorted_vals: Array[float], pct: float) -> float:
	if sorted_vals.is_empty():
		return 0.0
	var idx := clampi(int(round(float(sorted_vals.size() - 1) * pct)), 0, sorted_vals.size() - 1)
	return sorted_vals[idx]


func _mean(vals: Array[float]) -> float:
	if vals.is_empty():
		return 0.0
	var s := 0.0
	for v in vals:
		s += v
	return s / float(vals.size())


func _run_benchmark() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var packed := load("res://demo/yebis_optical_lab.tscn") as PackedScene
	var lab := packed.instantiate()
	root.add_child(lab)
	lab.call("set_hud_visible", false)
	lab.set("_manual_step", true)

	var vp_rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp_rid, true)

	await process_frame
	await process_frame
	lab.call("apply_showcase_pair", "01_cinematic", false)
	await process_frame
	var base_cam_xf: Transform3D = lab.camera.transform
	var base_cam_fov: float = lab.camera.fov
	# Pre-warm shaders and GPU boost clocks so case 00_baseline_off is not penalized by cold-start clocks
	for _pw in range(60):
		lab.call("step_showcase", 1.0 / 60.0)
		await process_frame
	var scene_draw_calls := 0
	var scene_primitives := 0

	var method := RenderingServer.get_current_rendering_method()
	var is_mobile := (method == "mobile")
	var is_gles3 := method.begins_with("gl_compatibility")
	var gpu_name := RenderingServer.get_video_adapter_name()
	var win_size := root.size

	var records: Array[Dictionary] = []
	var base_gpu_avg := 0.0
	var base_cpu_avg := 0.0
	var base_vram_mb := 0.0

	for pair in FEATURE_CASES:
		var fkey: String = pair[0]
		var flabel: String = pair[1]
		var prof := YebisProfile.create_isolated_profile(fkey, is_mobile)
		if is_gles3 and prof.enabled:
			prof.quality_tier = YebisProfile.QualityTier.COMPAT_LITE
		lab.world_env.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR

		lab.call("reset_kinetic_pose")
		lab.camera.transform = base_cam_xf
		lab.camera.fov = base_cam_fov
		lab.yebis_effect.profile = prof
		lab.yebis_effect.notify_camera_cut()
		lab.compat_overlay.profile = prof

		for _w in range(WARMUP_FRAMES):
			lab.call("step_showcase", 1.0 / 60.0)
			if fkey == "05_motion_blur" or fkey == "07_full_all_on":
				lab.camera.rotate_y(0.008)
			await process_frame

		var gpu_samples: Array[float] = []
		var cpu_samples: Array[float] = []
		var wall_samples: Array[float] = []
		var prev_us := Time.get_ticks_usec()

		for _s in range(SAMPLE_FRAMES):
			lab.call("step_showcase", 1.0 / 60.0)
			if fkey == "05_motion_blur" or fkey == "07_full_all_on":
				lab.camera.rotate_y(0.008)
			await process_frame
			var now_us := Time.get_ticks_usec()
			var wall_ms := float(now_us - prev_us) / 1000.0
			prev_us = now_us

			var g_ms := RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)
			var c_ms := RenderingServer.viewport_get_measured_render_time_cpu(vp_rid) + RenderingServer.get_frame_setup_time_cpu()
			gpu_samples.append(g_ms if g_ms > 0.001 else wall_ms)
			cpu_samples.append(c_ms)
			wall_samples.append(wall_ms)

		gpu_samples.sort()
		cpu_samples.sort()
		wall_samples.sort()

		var gpu_avg := _mean(gpu_samples)
		var gpu_p50 := _percentile(gpu_samples, 0.50)
		var gpu_p95 := _percentile(gpu_samples, 0.95)
		var cpu_avg := _mean(cpu_samples)
		var cpu_p95 := _percentile(cpu_samples, 0.95)
		var wall_avg := _mean(wall_samples)
		var vram_mb := float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)) / (1024.0 * 1024.0)

		if fkey == "00_baseline_off":
			base_gpu_avg = gpu_avg
			base_cpu_avg = cpu_avg
			base_vram_mb = vram_mb
			scene_draw_calls = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
			scene_primitives = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))

		var gpu_diff := gpu_avg - base_gpu_avg
		var gpu_diff_pct := (gpu_diff / maxf(base_gpu_avg, 0.001)) * 100.0
		var cpu_diff := cpu_avg - base_cpu_avg
		var vram_diff := vram_mb - base_vram_mb

		var rec := {
			"key": fkey,
			"label": flabel,
			"gpu_avg_ms": snappedf(gpu_avg, 0.001),
			"gpu_p50_ms": snappedf(gpu_p50, 0.001),
			"gpu_p95_ms": snappedf(gpu_p95, 0.001),
			"cpu_avg_ms": snappedf(cpu_avg, 0.001),
			"cpu_p95_ms": snappedf(cpu_p95, 0.001),
			"wall_avg_ms": snappedf(wall_avg, 0.001),
			"est_fps": snappedf(1000.0 / maxf(gpu_avg, 0.05), 0.1),
			"vram_mb": snappedf(vram_mb, 0.01),
			"gpu_diff_ms": snappedf(gpu_diff, 0.001),
			"gpu_diff_pct": snappedf(gpu_diff_pct, 0.1),
			"cpu_diff_ms": snappedf(cpu_diff, 0.001),
			"vram_diff_mb": snappedf(vram_diff, 0.01),
			"passes": Array(lab.yebis_effect.get_last_schedule_names()),
		}
		records.append(rec)
		print("PERF [%s] %-22s gpu=%.3fms (diff=%+.3fms / %+.1f%%) cpu=%.3fms (diff=%+.3fms) vram=%.1fMB (%+.2fMB)" % [
			method, fkey, gpu_avg, gpu_diff, gpu_diff_pct, cpu_avg, cpu_diff, vram_mb, vram_diff
		])

	var payload := {
		"engine": "Godot 4.7.2-stable",
		"scene_name": "01_cinematic (Grand Sunset Courtyard PBR)",
		"scene_draw_calls": scene_draw_calls,
		"scene_primitives": scene_primitives,
		"rendering_method": method,
		"adapter": gpu_name,
		"resolution": "%dx%d" % [win_size.x, win_size.y],
		"warmup_frames": WARMUP_FRAMES,
		"sample_frames": SAMPLE_FRAMES,
		"note": "Measured on PC GPU with VSync disabled; Forward Mobile measures mobile render-path parity on desktop GPU.",
		"features": records,
	}

	var out_path := ProjectSettings.globalize_path(OUT_DIR + _get_out_name())
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(payload, "\t"))
		f.close()
		print("PERF_SAVED path=%s" % out_path)

	if lab.yebis_effect != null:
		lab.yebis_effect.cleanup()
	lab.queue_free()
	await process_frame
	quit(0)
