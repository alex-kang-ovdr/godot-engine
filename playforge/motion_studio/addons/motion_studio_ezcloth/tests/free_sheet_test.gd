extends SceneTree

# Run headless with --script res://addons/motion_studio_ezcloth/tests/free_sheet_test.gd
const LIBRARY := "res://addons/motion_studio_ezcloth/bin/ezcloth_sheet.gdextension"
const N := 32
const FRAMES := 660
const WARMUP := 60

func _initialize() -> void:
	var result := run_sheet()
	if result:
		push_error("Free sheet test failed at check %d" % result)
	quit(result)

func run_sheet() -> int:
	if not ClassDB.class_exists("EzClothFreeSheet"):
		GDExtensionManager.load_extension(LIBRARY)
	if not ClassDB.class_exists("EzClothFreeSheet"):
		return 1
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var inverse_mass := PackedFloat32Array()
	for u in N:
		for v in N:
			vertices.append(Vector3(u, -v, 0) * (10.0 / (N - 1)))
			inverse_mass.append(0.0 if v == 0 else 1.0 / 15.0)
			if u + 1 < N and v + 1 < N:
				var a := u * N + v
				indices.append_array([a, a+1, a+N+1, a, a+N+1, a+N])
	var sheet: RefCounted = ClassDB.instantiate("EzClothFreeSheet")
	if not sheet.configure(vertices, indices, inverse_mass):
		return 2
	var samples := PackedInt64Array()
	var low := 0.0
	for frame in FRAMES:
		if not sheet.step(1.0 / 60.0, Vector3(0, 0, -9.8)):
			return 3
		var ns: int = sheet.last_step_ns()
		var points: PackedVector3Array = sheet.positions()
		if ns <= 0 or points.size() != N * N:
			return 4
		if frame == 0 and absf(points[-1].z + 9.8 / 3600.0) > 0.000002:
			return 5
		for i in N:
			if not points[i*N].is_equal_approx(vertices[i*N]):
				return 6
		for point in points:
			if not point.is_finite():
				return 7
			low = minf(low, point.z)
		if frame >= WARMUP:
			samples.append(ns)
	if low < -10.001 or low > -9.9:
		return 8
	samples.sort()
	var middle := samples.size() >> 1
	var median_us := (samples[middle-1] + samples[middle]) / 2000.0
	print("PASS free sheet, %d steps, median %.2f us, lowest Z %.4f m" % [samples.size(), median_us, low])
	return 0
