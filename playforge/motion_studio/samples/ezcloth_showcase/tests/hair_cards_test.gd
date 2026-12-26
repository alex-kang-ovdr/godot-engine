extends SceneTree

const Hair = preload("res://demo/web_debug/nm/hair.gd")

func _mesh(z: float) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-0.02,0.14,z),Vector3(0.02,0.14,z),
		Vector3(-0.02,-0.08,z),Vector3(0.02,-0.08,z)])
	data[Mesh.ARRAY_INDEX] = PackedInt32Array([0,1,2,2,1,3])
	node.mesh = ArrayMesh.new()
	node.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	return node

func _initialize() -> void:
	var hair := Hair.new()
	var cards := _mesh(0.04)
	var face := _mesh(0.0)
	var ok := hair.setup(cards, face) and hair.active_vertex_count() == 2
	if ok:
		for i in 120:
			hair.tick(Transform3D(Basis.IDENTITY, Vector3(0,0,0.05 * sin(0.1 * i))), 1.0 / 60.0)
			ok = ok and hair.audit_errors() == 0 and not hair.fresh
		ok = ok and hair.min_face_gap() >= 0.00099 and hair.peak_motion() > 0.0001
		hair.reset_state()
		hair.tick(Transform3D.IDENTITY, 1.0 / 60.0)
		ok = ok and hair.pos == hair.rest
	print("HAIR CARDS ok=", ok, " active=", hair.active_vertex_count())
	cards.free()
	face.free()
	quit(0 if ok else 1)
