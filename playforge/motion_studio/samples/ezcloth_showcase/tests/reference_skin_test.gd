extends SceneTree

const EPS := 0.00001

var failures := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _initialize() -> void:
	call_deferred("run")

func _new_solver() -> RefCounted:
	var solver: RefCounted = ClassDB.instantiate("EzClothSolver")
	var rest := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	var faces := PackedInt32Array([0, 1, 2])
	var weights := PackedFloat32Array([1.0, 1.0, 1.0])
	var configured: bool = solver.configure(rest, faces, weights, {
		"enableStandard": false,
		"enableStretch": false,
		"enableBend": false,
		"subSteps": 1,
	})
	check(configured, "EzClothSolver.configure failed")
	return solver if configured else null

func _assert_arrays(solver: RefCounted, expected_positions: PackedVector3Array,
		expected_normals: PackedVector3Array, label: String) -> void:
	var positions: PackedVector3Array = solver.get_reference_positions()
	var normals: PackedVector3Array = solver.get_reference_normals()
	check(positions.size() == expected_positions.size(), label + " position count")
	check(normals.size() == expected_normals.size(), label + " normal count")
	if positions.size() != expected_positions.size() or normals.size() != expected_normals.size():
		return
	for i in expected_positions.size():
		check(positions[i].distance_to(expected_positions[i]) < EPS,
			label + " position %d: %s != %s" % [i, positions[i], expected_positions[i]])
		check(normals[i].distance_to(expected_normals[i]) < EPS,
			label + " normal %d: %s != %s" % [i, normals[i], expected_normals[i]])
		check(absf(normals[i].length() - 1.0) < EPS, label + " normal %d is not normalized" % i)

func run() -> void:
	if not ClassDB.class_exists("EzClothSolver"):
		push_error("EzClothSolver native extension is unavailable")
		quit(1)
		return
	_test_reference_skin()
	_test_constraints()
	print("REFERENCE SKIN failures=", failures)
	quit(1 if failures else 0)

func _test_reference_skin() -> void:
	var solver := _new_solver()
	if solver == null:
		return
	for method_name in ["bind_reference_skin", "update_reference_pose",
			"get_reference_positions", "get_reference_normals"]:
		check(solver.has_method(method_name), "EzClothSolver.%s is missing" % method_name)
	if not solver.has_method("bind_reference_skin") or not solver.has_method("update_reference_pose"):
		return

	var rest_positions := PackedVector3Array([Vector3(1, 0, 0), Vector3(0, 2, 0), Vector3(0, 0, 3)])
	var rest_normals := PackedVector3Array([Vector3.UP, Vector3.RIGHT, Vector3.BACK])
	var bone_ids := PackedInt32Array([
		0, 1, 0, 0,
		1, 0, 0, 0,
		0, 1, 0, 0,
	])
	var skin_weights := PackedFloat32Array([
		0.25, 0.75, 0.0, 0.0,
		1.0, 0.0, 0.0, 0.0,
		1.0, 0.0, 0.0, 0.0,
	])
	check(solver.bind_reference_skin(rest_positions, rest_normals, bone_ids, skin_weights),
		"valid reference skin bind rejected")

	var rest_transform := Transform3D(Basis(Vector3.FORWARD, PI / 2.0), Vector3(4, 5, 6))
	var palette: Array[Transform3D] = [rest_transform, Transform3D.IDENTITY]
	check(solver.update_reference_pose(palette, false), "RestPos update rejected")
	var rest_expected_positions := PackedVector3Array()
	var rest_expected_normals := PackedVector3Array()
	for i in rest_positions.size():
		rest_expected_positions.append(rest_transform * rest_positions[i])
		rest_expected_normals.append((rest_transform.basis * rest_normals[i]).normalized())
	_assert_arrays(solver, rest_expected_positions, rest_expected_normals, "RestPos palette[0]")

	var bone_a := Transform3D(Basis(Vector3.FORWARD, PI / 2.0), Vector3(2, 0, 0))
	var bone_b := Transform3D(Basis.IDENTITY, Vector3(0, 4, 0))
	palette = [bone_a, bone_b]
	check(solver.update_reference_pose(palette, true), "skinned update rejected")
	var weighted_positions := PackedVector3Array()
	var weighted_normals := PackedVector3Array()
	for i in rest_positions.size():
		var pos := Vector3.ZERO
		var normal := Vector3.ZERO
		for slot in 4:
			var w := skin_weights[i * 4 + slot]
			if w > 0.0:
				var transform: Transform3D = palette[bone_ids[i * 4 + slot]]
				pos += transform * rest_positions[i] * w
				normal += transform.basis * rest_normals[i] * w
		weighted_positions.append(pos)
		weighted_normals.append(normal.normalized())
	_assert_arrays(solver, weighted_positions, weighted_normals, "weighted palette")

	check(not solver.bind_reference_skin(rest_positions, rest_normals,
		PackedInt32Array([0]), PackedFloat32Array([1.0])), "short fixed-stride arrays accepted")
	check(not solver.bind_reference_skin(rest_positions, PackedVector3Array([Vector3.UP]),
		bone_ids, skin_weights), "mismatched rest arrays accepted")
	check(not solver.bind_reference_skin(rest_positions, rest_normals,
		PackedInt32Array([0, 0, 0, 0]), PackedFloat32Array([1, 0, 0, 0])),
		"wrong particle count accepted")
	var invalid_ids := bone_ids.duplicate()
	invalid_ids[0] = -1
	check(not solver.bind_reference_skin(rest_positions, rest_normals, invalid_ids, skin_weights),
		"negative bone id accepted")
	var invalid_weights := skin_weights.duplicate()
	invalid_weights[0] = -0.1
	check(not solver.bind_reference_skin(rest_positions, rest_normals, bone_ids, invalid_weights),
		"negative skin weight accepted")

	check(not solver.update_reference_pose([], true), "empty palette accepted")
	var too_short: Array[Transform3D] = [Transform3D.IDENTITY]
	check(not solver.update_reference_pose(too_short, true), "palette missing referenced bone accepted")
	var invalid_pose: Array[Transform3D] = [Transform3D(Basis.IDENTITY, Vector3(INF, 0, 0)), Transform3D.IDENTITY]
	check(not solver.update_reference_pose(invalid_pose, true), "non-finite palette accepted")

# Drive a one-sided plane along +X on a +Z-wound triangle. Recomputing the
# triangle normal or taking the animated target as centre would both fail.
func _test_constraints() -> void:
	var rest := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	var ns := PackedVector3Array([Vector3.RIGHT,Vector3.RIGHT,Vector3.RIGHT])
	var ids := PackedInt32Array([1,1,1])
	var weights := PackedFloat32Array([1,1,1])
	var palette := [Transform3D.IDENTITY,Transform3D(Basis.IDENTITY,Vector3(0.04,0,0))]
	for plane in [false,true]:
		var solver: RefCounted = ClassDB.instantiate("EzClothSolver")
		var settings := {"enableStandard":false,"enableBend":false,"enableStretch":false,
			"maxTravelCm":1.0,"stiffness":0.0,"subSteps":1}
		if plane:
			settings.enableDistanceSpring = false
			settings.minNormalSlackCm = 0.0
		check(solver.configure(rest,PackedInt32Array([0,1,2]),weights,settings),"constraint configuration")
		check(solver.bind_reference_skin(rest,ns,ids,weights),"constraint binding")
		for skinned in [false,true]:
			check(solver.update_reference_pose(palette,skinned),"constraint pose")
			solver.advance(rest,PackedVector4Array(),Transform3D.IDENTITY,Vector3.ZERO,1.0/60,true)
			var pts: PackedVector3Array = solver.advance(rest,PackedVector4Array(),Transform3D.IDENTITY,Vector3.ZERO,1.0/60,false)
			var expected := (0.04 if plane else 0.03) if skinned else 0.0
			check(pts.size()==3 and absf(pts[0].x-expected)<EPS,"constraint x plane=%s skin=%s got=%s" % [plane,skinned,pts])
		solver.clear_reference_skin()
		check(solver.get_reference_positions().is_empty(),"stale references")
