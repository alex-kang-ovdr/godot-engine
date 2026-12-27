extends SceneTree

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

func _initialize() -> void:
	# One mobile vertex must not absorb three times the centroid penetration.
	var points := PackedVector3Array([Vector3.ZERO,Vector3(0.09,0,0),Vector3(0,0.09,0)])
	var center := (points[1] + points[2]) / 3.0 - Vector3.BACK * 0.003
	for bounded in [false, true]:
		var cloth := Cloth.new()
		var config := {
			"gravity":{"z":0.0}, "particleRadius":0.1, "virtualCollisionMode":"centroid",
			"contactIterations":2, "boundedVirtualContacts":bounded,
			"colliders":[{"type":"sphere", "radius":0.009, "transform":Transform3D(Basis.IDENTITY,center)}],
		}
		if not cloth.configure(points,PackedInt32Array([0,1,2]),PackedFloat32Array([0,0,1]),config):
			quit(1)
			return
		var solved: PackedVector3Array
		for reset in [true,false]:
			solved = cloth.solver.advance(points,PackedVector4Array(),Transform3D.IDENTITY,Vector3.ZERO,1.0/60,reset)
		var shift := solved[2].distance_to(points[2])
		print("bounded=", bounded, " move_mm=", shift*1000)
		var expected := 0.007 if bounded else 0.021
		if absf(shift - expected) > 0.00005 or not solved[0].is_equal_approx(points[0]) or not solved[1].is_equal_approx(points[1]):
			push_error("Centroid correction or pin drift")
			quit(1)
			return
	quit()
