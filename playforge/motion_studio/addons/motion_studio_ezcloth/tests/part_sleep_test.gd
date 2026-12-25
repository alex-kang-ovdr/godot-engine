extends SceneTree

const DT := 1.0 / 60.0
const Cloth = preload("../runtime/cloth.gd")

func _initialize() -> void:
	if not _run() or ("--bench" in OS.get_cmdline_user_args() and not _bench()):
		push_error("Part sleep regression")
		quit(1)
		return
	print("PASS independent part sleep, immediate wake, bitwise reference positions")
	quit(0)

func _configure(points: PackedVector3Array, enabled: bool) -> RefCounted:
	var weights := PackedFloat32Array()
	for i in points.size():
		weights.append(0.0 if i < 8 else 1.0)
	var solver := ClassDB.instantiate("EzClothSolver") as RefCounted
	var settings := {"packedConstraints": true, "partialSleep": enabled, "sparseStretch": false,
		"enableBend": false, "particleRadius": 0.0, "damping": 0.0, "subSteps": 1}
	if not solver.configure(points, Cloth.grid_indices(8, 8), weights, settings):
		return null
	return solver

func _run() -> bool:
	var grid := PackedVector3Array()
	for y in 8:
		for x in 8:
			grid.append(Vector3((x + 8) * 0.02, (16 - y) * 0.02, 0))
	var part := _configure(grid, true)
	var reference := _configure(grid, false)
	var moving := _configure(grid, true)
	if not part or not reference or not moving:
		return false
	var pair := [part, reference]
	var slept := 0
	var last := PackedVector3Array()
	for f in 150:
		var target := grid.duplicate()
		var frame := Transform3D.IDENTITY
		var caps := PackedVector4Array()
		var force := Vector3.ZERO
		var dt := DT
		var reset := f % 10 == 0 and f < 120
		match f:
			5: force = Vector3(0, -2, 1)
			15: target[20] += Vector3(0.01, 0, 0)
			25: target[0] += Vector3(0.01, 0, 0)
			31, 32, 33, 34, 35:
				var x := 0.2 if f == 35 else 0.5
				caps = PackedVector4Array([Vector4(x, 0.22, 0.01, 0.03), Vector4(x, 0.24, 0.01, 0.03)])
			45: dt = DT * 0.5
			55: frame.origin.x = 0.02
			65, 75, 85, 95, 105:
				for solver in pair:
					match f:
						65:
							if not solver.set_mass_scale(1.25): return false
						75:
							if not solver.set_standard_rest_scale(1.1): return false
						85:
							if not solver.update_settings({"packedConstraints": true, "partialSleep": solver == part,
									"enableBend": false, "subSteps": 1, "stretchStiffness": 0.4}): return false
						95:
							if not solver.set_collision_lod(0): return false
						105:
							if not solver.set_collision_lod(-1): return false
			76:
				for solver in pair:
					if not solver.set_standard_rest_scale(1.0): return false
		if f >= 120:
			# Near zero, a standard spring can generate tiny nonzero velocities.
			# Keep resolving them instead of rounding a part into sleep.
			for i in target.size():
				target[i] = Vector3((i % 8) * 0.02, -floorf(i / 8.0) * 0.02, 0)
			reset = f == 120
		var actual: PackedVector3Array = part.advance(target, caps, frame, force, dt, reset)
		var expected: PackedVector3Array = reference.advance(target, caps, frame, force, dt, reset)
		if actual.size() != grid.size() or actual.to_byte_array() != expected.to_byte_array():
			push_error("Position mismatch at frame %d" % f)
			return false
		for point in actual:
			if not point.is_finite(): return false
		var sleeping: bool = part.get_collision_stats().part_sleeping
		if reference.get_collision_stats().part_sleeping or (sleeping and (reset or (f <= 105 and f % 10 == 5) or (f >= 95 and f < 105))):
			push_error("Missed wake at frame %d" % f)
			return false
		var other: PackedVector3Array = moving.advance(grid, PackedVector4Array(), Transform3D.IDENTITY,
				Vector3(0, -2, 0.5), DT, f == 0)
		if other.size() != grid.size(): return false
		if sleeping and other != last: slept += 1
		last = other
		if f in [4, 14, 24, 34, 44, 54, 64, 74] and not sleeping:
			push_error("Stationary part was not asleep at frame %d" % f)
			return false
	return slept > 0 and part.advance(grid, PackedVector4Array(), Transform3D.IDENTITY,
			Vector3.ZERO, -DT, false).is_empty()

func _bench() -> bool:
	var grid := PackedVector3Array()
	for y in 8:
		for x in 8:
			grid.append(Vector3((x + 8) * 0.02, (16 - y) * 0.02, 0))
	var empty := PackedVector4Array()
	for active in [0, 2, 10]:
		var parts := [[], []]
		var samples := [[], []]
		for mode in 2:
			for i in 10:
				var solver := _configure(grid, mode == 1)
				if not solver: return false
				parts[mode].append(solver)
		for f in 1100:
			var expected := []
			for order in 2:
				var mode := (f + order) % 2
				var elapsed := 0
				for i in 10:
					var solver: RefCounted = parts[mode][i]
					var force := Vector3(0, -2, sin(f * 0.1 + i)) if i < active else Vector3.ZERO
					var result: PackedVector3Array = solver.advance(grid, empty, Transform3D.IDENTITY, force, DT, f == 0)
					elapsed += solver.read_last_advance_ns()
					if order == 0:
						expected.append(result)
					elif result.size() != grid.size() or result.to_byte_array() != expected[i].to_byte_array():
						push_error("Benchmark A/B mismatch at frame %d" % f)
						return false
				if f >= 100: samples[mode].append(elapsed)
		for mode in 2:
			samples[mode].sort()
			print("BENCH active=%d/10 sleep=%d median_us=%.2f p95_us=%.2f" % [
				active, mode, samples[mode][500] * 0.001, samples[mode][950] * 0.001])
	return true
