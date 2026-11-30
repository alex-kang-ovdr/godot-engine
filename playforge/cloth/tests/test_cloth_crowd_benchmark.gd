extends SceneTree

## Crowd benchmark: 100 characters x 32 skirt cloth bones (= 3,200 simulated cloth bones + 500 colliders)
## Compares:
##   1. Godot built-in SpringBoneSimulator3D (main thread)
##   2. PlayForgeClothWorld C++ 1-thread
##   3. PlayForgeClothWorld C++ persistent worker pool (8 threads)
##   4. PlayForgeClothWorld C++ 8-thread + Distance/Frustum Culling (50% visible)

const AGENT_COUNT := 100
const WARMUP_TICKS := 15
const MEASURE_TICKS := 60
const DT := 1.0 / 60.0


func _initialize() -> void:
	print("PFTEST " + JSON.stringify({"status": "START", "suite": "playforge_cloth_crowd_benchmark"}))
	call_deferred("_run_benchmark")


func _percentile(p_sorted: Array, p_q: float) -> float:
	if p_sorted.is_empty():
		return 0.0
	var idx: int = clamp(int(round(float(p_sorted.size() - 1) * p_q)), 0, p_sorted.size() - 1)
	return float(p_sorted[idx])


func _run_benchmark() -> void:
	if not ClothModifier3D.is_native_available():
		print("PFTEST " + JSON.stringify({"status": "FAIL", "test": "native_available", "detail": "PlayForgeClothWorld missing"}))
		quit(1)
		return

	# 1. Measure Godot built-in SpringBoneSimulator3D (100 chars x 32 bones = 3,200 cloth bones).
	var spring_holder := Node3D.new()
	root.add_child(spring_holder)
	var spring_chars: Array = []
	for i in range(AGENT_COUNT):
		var ch := ClothCharacterBuilder.build_character("SB_%d" % i, "springbone", Color.ORANGE, Color.RED, false, false)
		(ch["root"] as Node3D).position = Vector3(float(i % 10) * 1.8, 0.0, -float(i / 10) * 1.8)
		spring_holder.add_child(ch["root"])
		spring_chars.append(ch)
	await process_frame
	for ch in spring_chars:
		(ch["spring_sim"] as SpringBoneSimulator3D).reset()

	for tick in range(WARMUP_TICKS):
		var t := float(tick) * DT
		for ch in spring_chars:
			ClothCharacterBuilder.apply_animated_motion(ch, t, true)
			ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)

	var sb_ms: Array = []
	for tick in range(MEASURE_TICKS):
		var t := float(WARMUP_TICKS + tick) * DT
		for ch in spring_chars:
			ClothCharacterBuilder.apply_animated_motion(ch, t, true)
		var t0 := Time.get_ticks_usec()
		for ch in spring_chars:
			ClothCharacterBuilder.step_skeleton_modifiers_sync(ch["skeleton"] as Skeleton3D, DT)
		var t1 := Time.get_ticks_usec()
		sb_ms.append(float(t1 - t0) / 1000.0)
	sb_ms.sort()
	spring_holder.queue_free()

	# 2. Build 100 PlayForgeBoneCloth characters for 1T / 8T / 8T+Culling measurements.
	var pf_holder := Node3D.new()
	root.add_child(pf_holder)
	var world: Object = ClassDB.instantiate(&"PlayForgeClothWorld")
	world.call("set_wind", Vector3(1.0, 0.0, 0.2).normalized(), 5.0, 0.3, 1.5, 0.35)

	var pf_chars: Array = []
	var ids := PackedInt32Array()
	var skels: Array = []
	for i in range(AGENT_COUNT):
		var ch := ClothCharacterBuilder.build_character("PF_%d" % i, "playforge", Color.CORNFLOWER_BLUE, Color.RED, false, false)
		# Half within 25m, half beyond 45m for culling benchmark.
		var z_pos := -float(i % 10) * 2.2 - (4.0 if i < 50 else 42.0)
		(ch["root"] as Node3D).position = Vector3(float(i % 10 - 5) * 1.5, 0.0, z_pos)
		pf_holder.add_child(ch["root"])
		var mod: ClothModifier3D = ch["skirt_modifier"]
		mod.managed_externally = true
		mod.cull_distance = 35.0
		mod.set_shared_world(world)
		pf_chars.append(ch)
		ids.append(mod.get_instance_id_cloth())
		skels.append(ch["skeleton"])

	# 2a. 1-Thread C++ XPBD.
	world.call("configure_worker_pool", 1)
	var pf_1t_total: Array = []
	var pf_1t_worker: Array = []
	for tick in range(WARMUP_TICKS + MEASURE_TICKS):
		var t := float(tick) * DT
		for ch in pf_chars:
			ClothCharacterBuilder.apply_animated_motion(ch, t, true)
		var st: Dictionary = world.call("step_batch_parallel", DT, ids, skels, false, Vector3.ZERO, Vector3(0, 0, -1), 0.0)
		if tick >= WARMUP_TICKS:
			pf_1t_total.append(float(st["total_ms"]))
			pf_1t_worker.append(float(st["worker_ms"]))
	pf_1t_total.sort()
	pf_1t_worker.sort()

	# 2b. 8-Thread Persistent Worker Pool C++ XPBD.
	world.call("configure_worker_pool", 8)
	var pf_8t_total: Array = []
	var pf_8t_worker: Array = []
	var pf_8t_ingest: Array = []
	var pf_8t_apply: Array = []
	for tick in range(WARMUP_TICKS + MEASURE_TICKS):
		var t := float(tick) * DT
		for ch in pf_chars:
			ClothCharacterBuilder.apply_animated_motion(ch, t, true)
		var st: Dictionary = world.call("step_batch_parallel", DT, ids, skels, false, Vector3.ZERO, Vector3(0, 0, -1), 0.0)
		if tick >= WARMUP_TICKS:
			pf_8t_total.append(float(st["total_ms"]))
			pf_8t_worker.append(float(st["worker_ms"]))
			pf_8t_ingest.append(float(st["ingest_ms"]))
			pf_8t_apply.append(float(st["apply_ms"]))
	pf_8t_total.sort()
	pf_8t_worker.sort()
	pf_8t_ingest.sort()
	pf_8t_apply.sort()

	# 2c. 8-Thread + Distance/Frustum Culling (50% active).
	var pf_cull_total: Array = []
	var last_sim := 0
	var last_cull := 0
	for tick in range(WARMUP_TICKS + MEASURE_TICKS):
		var t := float(tick) * DT
		for ch in pf_chars:
			ClothCharacterBuilder.apply_animated_motion(ch, t, true)
		var st: Dictionary = world.call("step_batch_parallel", DT, ids, skels, true, Vector3.ZERO, Vector3(0, 0, -1), -0.5)
		if tick >= WARMUP_TICKS:
			pf_cull_total.append(float(st["total_ms"]))
			last_sim = int(st["simulated_count"])
			last_cull = int(st["culled_count"])
	pf_cull_total.sort()

	var sb_p50 := _percentile(sb_ms, 0.5)
	var sb_p95 := _percentile(sb_ms, 0.95)
	var p1_p50 := _percentile(pf_1t_total, 0.5)
	var p1_w50 := _percentile(pf_1t_worker, 0.5)
	var p8_p50 := _percentile(pf_8t_total, 0.5)
	var p8_p95 := _percentile(pf_8t_total, 0.95)
	var p8_w50 := _percentile(pf_8t_worker, 0.5)
	var p8_i50 := _percentile(pf_8t_ingest, 0.5)
	var p8_a50 := _percentile(pf_8t_apply, 0.5)
	var pc_p50 := _percentile(pf_cull_total, 0.5)

	var pass_ok := p8_w50 < p1_w50 and p8_p50 < 2.5 and last_sim == 50 and last_cull == 50
	var detail := (
		"100 chars x 32 bones (3,200 bones + 500 colliders) | " +
		"SpringBone3D p50=%.3fms p95=%.3fms | " +
		"PlayForge 1T total=%.3fms (solve=%.3fms) | " +
		"PlayForge 8T total p50=%.3fms p95=%.3fms (ingest=%.3f solve=%.3f apply=%.3f, %.2fx solve speedup) | " +
		"8T+Cull(50/50) p50=%.3fms"
	) % [
		sb_p50, sb_p95,
		p1_p50, p1_w50,
		p8_p50, p8_p95, p8_i50, p8_w50, p8_a50, (p1_w50 / max(0.001, p8_w50)),
		pc_p50,
	]
	print("PFTEST " + JSON.stringify({"status": "PASS" if pass_ok else "FAIL", "test": "crowd_100_chars_benchmark", "detail": detail}))
	print("PFTEST " + JSON.stringify({"status": "SUMMARY", "pass": 1 if pass_ok else 0, "fail": 0 if pass_ok else 1}))
	pf_holder.queue_free()
	quit(0 if pass_ok else 1)
