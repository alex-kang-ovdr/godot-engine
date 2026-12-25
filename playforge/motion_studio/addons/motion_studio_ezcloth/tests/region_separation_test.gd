extends SceneTree

func _initialize() -> void:
	var solver := ClassDB.instantiate("EzClothSolver") as RefCounted
	var points := PackedVector3Array()
	for i in 2:
		points.append_array(PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP]))
	var faces := PackedInt32Array([0, 1, 2, 3, 4, 5])
	var weights := PackedFloat32Array([0, 1, 1, 0, 1, 1])
	var pair := {"regions": PackedInt32Array([0, 1]), "axisLocal": Vector3.BACK, "gapM": 0.012}
	var settings := {"softBody": {"volume": {"boundary": "back", "separation": [pair]}}}
	var ok: bool = solver.configure(points, faces, weights, settings)
	for enabled in [true, false, true]:
		solver.set_region_separation_enabled(enabled)
		var out: PackedVector3Array = solver.advance(points, PackedVector4Array(), Transform3D.IDENTITY, Vector3.ZERO, 0.0, true)
		var shift := Vector3.BACK * (0.006 if enabled else 0.0)
		ok = ok and out.size() == points.size() and solver.get_region_shift(0).is_equal_approx(shift)
		for k in out.size():
			ok = ok and out[k].is_equal_approx(points[k] + (shift if k < 3 else -shift))
	for invalid in [PackedInt32Array([0, 0]), PackedInt32Array([0, 2]), PackedInt32Array([-1, 0])]:
		pair.regions = invalid
		ok = ok and not solver.configure(points, faces, weights, settings)
	ok = ok and solver.configure(points, faces, weights, {}) and solver.get_region_shift(0) == Vector3.ZERO
	print("PASS region separation" if ok else "FAIL region separation")
	quit(0 if ok else 1)
