extends SceneTree

# A unit quad split across a UV seam. Lift one corner and verify that
# the two copies of the shared edge receive the same area-weighted frame.
func _initialize() -> void:
	var frame = ClassDB.instantiate("EzClothSurfaceFrame")
	var p := PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.UP,
		Vector3.RIGHT,Vector3(1,1,0),Vector3.UP])
	var n := PackedVector3Array()
	var ids := PackedInt32Array()
	var w := PackedFloat32Array()
	var links := PackedFloat32Array()
	for code in [0,255*256,255,255*256,65536,255]:
		n.append(Vector3.BACK)
		ids.append_array(PackedInt32Array([0,0,0,0]))
		w.append_array(PackedFloat32Array([1,0,0,0]))
		links.append_array(PackedFloat32Array([code,0,0,1]))
	var indices := PackedInt32Array([0,1,2,3,4,5])
	if not frame.bind_surface([p,n,indices,ids,w],links,0,2,4):
		quit(1)
		return
	var deltas := PackedVector3Array([Vector3.ZERO,Vector3.ZERO,Vector3.ZERO,Vector3.BACK])
	var data: PackedFloat32Array = frame.rotations([Transform3D.IDENTITY],deltas).to_float32_array()
	for i in 6:
		var q := Quaternion(data[4*i],data[4*i+1],data[4*i+2],data[4*i+3])
		var expected := Vector3(-1,-1,2).normalized()
		if i == 0: expected = Vector3.BACK
		if i == 4: expected = Vector3(-1,-1,1).normalized()
		var normal := q * Vector3.BACK
		var t := q * Vector3(1,0,0.1)
		var tangent := (t-normal*normal.dot(t)).normalized()
		if not q.is_normalized() or normal.distance_to(expected)>0.00001 or absf(tangent.dot(normal))>0.00001:
			quit(1)
			return
	print("PASS area-weighted normals, UV seam and tangent orthogonality")
	quit()
