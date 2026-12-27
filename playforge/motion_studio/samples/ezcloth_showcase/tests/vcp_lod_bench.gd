extends SceneTree

## Tachy D/ARM_FOLD benchmark across real mesh LODs and native VCP masks.
## Run headless after the updated EzCloth DLL is available.
const Scene = preload("res://demo/cutting_lab.tscn")
const Idle = preload("res://scripts/cutting_idle.gd")
const Dynamics = preload("res://scripts/chest_dynamics.gd")
const DT := 1.0 / 60.0
const WARMUP := 30
const SAMPLES := 100
const VCP_COUNT := 36
const VCP_CASES := ["all", "hands_fingers", "disabled"]

var failed := false

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var lab: Variant = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.hud.hide()
	if lab.role != "tachy":
		lab.load_actor("tachy")
	if not lab.set_chest_mode("D"):
		_fail("Could not select D chest mode")
		lab.free()
		quit(1)
		return
	lab.idle.set_clip(Idle.ARM_FOLD)
	lab.elapsed = 0.0
	print("VCP_BENCH role=tachy mode=D clip=ARM_FOLD vcp_count=36 warmup=", WARMUP, " samples=", SAMPLES,
		" fixed_dt_ms=", DT * 1000.0)
	for lod in [0, 1, 2]:
		if not lab.set_lod_level(lod) or lab.lod_level != lod:
			_fail("Could not apply real model LOD%d" % lod)
			continue
		var model_triangles: int = lab.model_lod.triangles
		var dynamics: Dynamics = lab.dynamics
		if dynamics.mode != Dynamics.Mode.COMBINED or dynamics.patches.is_empty():
			_fail("D LOD%d did not produce a combined chest surface" % lod)
			continue
		var virtual_mode: int = lod
		var solver = dynamics.patches[0].solver
		var collision_set = solver.get_collision_set()
		var mode: String = dynamics.patches[0].settings.get("virtualCollisionMode","off")
		if mode != ["centroid","centroid","off"][lod] or collision_set == null:
			_fail("Automatic LOD%d: %s" % [lod,mode])
			continue
		print("VCP_SETUP lod=",lod," particles=",dynamics.surface_rest.size()," samples=",solver.read_spring_counts().virtual_points," mode=",mode)
		# Rotate case order to balance warm caches and CPU frequency drift.
		for trial in 3:
			for index in VCP_CASES.size():
				var case_name: String = VCP_CASES[(index+trial)%VCP_CASES.size()]
				if not _set_vcp_mask(collision_set, case_name):
					_fail("Could not apply VCP mask " + case_name)
					continue
				var expected_enabled: int = 36 if case_name == "all" else (32 if case_name == "hands_fingers" else 0)
				var actual_enabled: int = collision_set.get_vcp_count()
				if actual_enabled != expected_enabled:
					_fail("LOD%d mode%d %s has %d enabled VCPs, expected %d" % [lod, virtual_mode, case_name, actual_enabled, expected_enabled])
					continue
				lab.elapsed = 0.0
				lab.pose(0.0)
				var timings: Array[float] = []
				var virtual_contacts := 0
				var native_contact_us := 0.0
				var valid_steps := 0
				for frame in WARMUP + SAMPLES:
					var begin_us: int = Time.get_ticks_usec()
					lab._step_chest(DT, true)
					var elapsed_us: int = Time.get_ticks_usec() - begin_us
					var frame_dynamics: Dynamics = lab.dynamics
					var stats: Dictionary = frame_dynamics.patches[0].solver.get_collision_stats()
					if frame >= WARMUP:
						virtual_contacts += int(stats.get("virtual_contacts", 0))
						if stats.has("collision_us"):
							native_contact_us += float(stats["collision_us"])
					if elapsed_us > 0 and frame_dynamics.last_step_us > 0 and stats.has("virtual_contacts"):
						valid_steps += 1
					if frame >= WARMUP:
						timings.append(float(elapsed_us))
					if not _valid_points(frame_dynamics.patches[0].points):
						_fail("LOD%d mode%d %s produced non-finite positions at frame %d" % [lod, virtual_mode, case_name, frame])
				var sorted_us: Array[float] = timings.duplicate()
				sorted_us.sort()
				var median_us: float = _percentile(sorted_us, 0.50)
				var p95_us: float = _percentile(sorted_us, 0.95)
				print("VCP_RESULT lod=", lod, " model_triangles=", model_triangles, " virtual_mode=", virtual_mode,
					" case=", case_name, " n=", timings.size(), " median_step_us=", median_us,
					" p95_step_us=", p95_us, " mean_last_substep_collision_us=", native_contact_us/SAMPLES,
					" virtual_contacts=", virtual_contacts, " valid=", valid_steps, "/", WARMUP + SAMPLES)
				if timings.size() != SAMPLES or valid_steps != WARMUP + SAMPLES:
					_fail("Incomplete valid sample set for LOD%d mode%d %s" % [lod, virtual_mode, case_name])
	lab.free()
	print("VCP_BENCH ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)

func _set_vcp_mask(collision_set: Variant, case_name: String) -> bool:
	for index in VCP_COUNT:
		var enabled: bool = case_name == "all" or (case_name == "hands_fingers" and index >= 4)
		if not collision_set.set_vcp_enabled(index, enabled): return false
	return true

func _valid_points(points: PackedVector3Array) -> bool:
	if points.is_empty():
		return false
	for point in points:
		if not point.is_finite():
			return false
	return true

func _percentile(sorted_values: Array[float], fraction: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	var index: int = clampi(ceili(fraction * sorted_values.size()) - 1, 0, sorted_values.size() - 1)
	return sorted_values[index]

func _fail(message: String) -> void:
	failed = true
	push_error(message)
