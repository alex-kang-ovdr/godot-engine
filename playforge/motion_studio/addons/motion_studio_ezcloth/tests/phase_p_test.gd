extends SceneTree

const Cloth = preload("../runtime/cloth.gd")
const Preview = preload("../runtime/preview.gd")

func _initialize() -> void:
	if not Cloth.available():
		push_error("Missing EzClothSolver native extension")
		quit(1)
		return
	if not _solver():
		quit(1)
		return
	if not OS.get_cmdline_user_args().is_empty() and ResourceLoader.exists("res://core/oda_motion.gd"):
		if not _motion():
			quit(1)
			return
	else:
		print("SKIP ODA clip sweep (optional oda_motion.gd / motion json not passed)")
	quit(0)

func _solver() -> bool:
	var grid := PackedVector3Array()
	var weights := PackedFloat32Array()
	for i in 24:
		grid.append(Vector3(i % 3, -floorf(i / 3.0), 0) * 0.05)
		weights.append(0 if i < 3 else 1)
	var tri := Cloth.grid_indices(3, 8)
	var reference := PackedVector3Array()
	for width in [1, 4, 8]:
		var solver := Cloth.new()
		assert(not solver.configure(grid, [-1, 1, 2], weights, {}))
		assert(not solver.configure(grid, [0, 1, 24], weights, {}))
		assert(not solver.configure(grid, tri, weights, {"travelCm": PackedFloat32Array([0.0])}))
		assert(solver.configure(grid, tri, weights, {"particleWidth": width, "maxTravelCm": 8}))
		solver.acceleration = Vector3(0, -2, 6)
		var colliders := [[Vector3(0, -0.2, 0.05), Vector3(0.1, -0.2, 0.05), 0.03, 0.025]]
		var frame := Transform3D.IDENTITY
		for tick in 120:
			assert(solver.step(grid, frame, colliders, 1.0 / 60, false))
			for i in grid.size():
				assert(solver.points[i].is_finite())
				assert(grid[i].distance_to(solver.points[i]) < 0.08001)
				if i < 3:
					assert(grid[i].is_equal_approx(solver.points[i]))
		assert(solver.points[-1].z > 0.005)
		if not reference.is_empty():
			for i in grid.size():
				assert(reference[i].distance_to(solver.points[i]) < 0.001)
		reference = solver.points
		frame.origin.x = 5.0
		assert(solver.step(frame * grid, frame, colliders, 1.0 / 60, false))
		for i in grid.size():
			assert(solver.points[i].is_equal_approx(frame * grid[i]))
		assert(solver.step(grid, Transform3D.IDENTITY, [], 0.0, true))
		assert(solver.points[-1].is_equal_approx(grid[-1]))
		print("PASS EzClothSolver width=%d tip_z=%.6fm" % [width, reference[-1].z])
	return true

func _motion() -> bool:
	var motion_script := load("res://core/oda_motion.gd")
	var rig = motion_script.new()
	assert(rig.read_file(OS.get_cmdline_user_args()[0]))
	var effect := Preview.new()
	assert(effect.using_native)
	var mesh := ImmediateMesh.new()
	var samples := 0
	var max_lag := 0.0
	for key in rig.names:
		var clip: Dictionary = rig.clips[key]
		for j in clip.frames.size():
			var pose: Dictionary = rig.sample(key, clip.duration * j / clip.frames.size())
			var frame := Preview.torso_frame(pose).translated_local(Vector3(0, 0.18, -0.13))
			var targets: PackedVector3Array = frame * effect.rest
			mesh.clear_surfaces()
			assert(effect.preview(pose, 0, 1.0 / 60, j == 0, Callable(), mesh).contains("ezCloth"))
			for i in targets.size():
				var d := targets[i].distance_to(effect.points[i])
				assert(is_finite(d) and d <= 0.4501)
				if j == 0 or i < 7:
					assert(d < 0.00001)
				max_lag = maxf(max_lag, d)
			samples += 1
	assert(max_lag > 0.001)
	print("PASS ODA EzClothSolver clips=%d samples=%d max_offset=%.6fm" % [rig.names.size(), samples, max_lag])
	return true
