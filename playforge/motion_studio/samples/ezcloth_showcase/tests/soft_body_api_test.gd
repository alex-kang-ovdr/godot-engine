extends SceneTree

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
var vertices := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3(1, 1, 0)])
var triangles := Cloth.grid_indices(2, 2)
var weights := PackedFloat32Array([0, 0.5, 1, 1])
var failures := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _initialize() -> void:
	var patch := Cloth.new()
	check(patch.configure(vertices, triangles, weights, {}), "baseline")
	check(patch.solver.get_soft_body_version() == 1, "version")
	check(patch.solver.get_soft_body_stats().mask == 0, "disabled by default")
	var previous_solver = patch.solver
	for invalid in [
		{"volume": {"boundary": "closed"}},
		{"volume": {"boundary": "back", "depthM": -0.1}},
		{"volume": {"boundary": "back", "strength": NAN}},
		{"nonlinearStretch": {"start": 0.3, "end": 0.1}},
		{"nonlinearStretch": {"low": 0.8, "high": 0.1}},
		{"restOffsetLocalM": Vector3(INF, 0, 0)},
		{"unknown": true},
	]:
		check(not patch.configure(vertices, triangles, weights, {"softBody": invalid}), str(invalid))
		check(patch.solver == previous_solver, "failed setup replaced working solver")
	var soft := {"restOffsetLocalM": Vector3(0, 0.003, 0),
		"nonlinearStretch": {}, "volume": {"boundary": "back", "strength": 0.8}}
	for packed in [false, true]:
		var settings := {"softBody": soft, "packedConstraints": packed, "subSteps": 1}
		check(patch.configure(vertices, triangles, weights, settings), "all options")
		var solver = patch.solver
		check(solver.get_soft_body_stats().mask == 7, "mask")
		var frame := Transform3D(Basis(Vector3.FORWARD, PI / 2), Vector3.ZERO)
		var target := frame * vertices
		for i in 2:
			var x: PackedVector3Array = solver.advance(target, PackedVector4Array(), frame, Vector3.ZERO, 1.0/60.0, true)
			for j in vertices.size():
				var expected := target[j] + frame.basis.y * weights[j] * 0.003
				check(x[j].distance_to(expected) < 0.000001, "rotated weighted reset")
		check(solver.set_standard_rest_scale(0.9), "wet scale")
		var points: PackedVector3Array = solver.advance(target, PackedVector4Array(), frame, Vector3.ZERO, 1.0/60.0, false)
		check(solver.get_soft_body_stats().maxStrain > 0.1, "effective wet rest length")
		check(points[0].distance_to(target[0]) < 0.000001, "pin")
		check(solver.get_soft_body_stats().regions == 1, "one volume")
	print("SOFT_BODY_API failures=", failures)
	quit(1 if failures else 0)
