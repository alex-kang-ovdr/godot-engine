extends SceneTree

func _initialize() -> void:
	var contacts: RefCounted = ClassDB.instantiate("EzClothCollisionSet")
	var box := {"type":"box", "source":0, "halfExtents":Vector3(0.04,0.03,0.012)}
	assert(contacts.configure([box]))
	contacts.bind_strip(PackedVector3Array([Vector3.ZERO]), PackedInt32Array([1,0,0,0]),
		PackedFloat32Array([1,0,0,0]), 2)
	var poses := [Transform3D.IDENTITY, Transform3D.IDENTITY]
	for angle in [0.0, PI/4.0, PI/2.0]:
		var basis := Basis(Vector3.UP,angle)
		assert(contacts.set_driver_poses([Transform3D(basis,Vector3.ZERO)]))
		var shifts: PackedFloat32Array = contacts.project_strip(poses,Vector3.BACK,0.001,0.01)
		assert(shifts.size() == 2 and shifts[0] == 0.0)
		var local: Vector3 = (basis.inverse() * (Vector3.BACK*shifts[1])).abs() - box.halfExtents
		assert(local[local.max_axis_index()] >= 0.00099 and local[local.max_axis_index()] < 0.0011)
	assert(contacts.set_driver_poses([Transform3D(Basis.IDENTITY,Vector3.RIGHT)]))
	assert(contacts.project_strip(poses,Vector3.BACK,0.001,0.01)[1] == 0.0)
	print("PASS rotated box strip contact, pinned root and no-contact case")
	quit()
