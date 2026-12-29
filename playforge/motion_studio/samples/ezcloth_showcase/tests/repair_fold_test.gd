extends SceneTree

const RepairFold = preload("res://scripts/repair_fold.gd")

var failed := false

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok and not failed:
		push_error(label)
		failed = true

func run() -> void:
	_test_reveal_variants()
	_test_shared_panel_hinge()
	_test_disconnected_piece_hinge()
	_test_seam_edge_preference()
	print("FAIL" if failed else "PASS repair fold")
	quit(1 if failed else 0)

func _test_shared_panel_hinge() -> void:
	var vertices := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(1, 0, 0),
		Vector3(1, 1, 0), Vector3(0, 1, 0),
	])
	var ids := PackedInt32Array([0, 1, 2, 0, 2, 3])
	var depth := PackedFloat32Array([0, 0, 1, 1])
	var hinge := RepairFold.piece_hinge(vertices, ids, depth)
	check(hinge.pivot.distance_to(Vector3(0.5, 0, 0)) < 0.0001, "panel hinge should lie on the intact seam")
	check(absf(hinge.axis.dot(Vector3.RIGHT)) > 0.999, "both square triangles should share the intact seam axis")
	check(is_equal_approx(hinge.axis.length(), 1.0), "panel hinge axis should be normalized")

func _test_disconnected_piece_hinge() -> void:
	var vertices := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0),
		Vector3(3, 0, 0), Vector3(4, 0, 0), Vector3(3, 1, 0),
	])
	var depth := PackedFloat32Array([0, 0, 1, 0, 0, 1])
	var first := RepairFold.piece_hinge(vertices, PackedInt32Array([0, 1, 2]), depth)
	var second := RepairFold.piece_hinge(vertices, PackedInt32Array([3, 4, 5]), depth)
	check(first.pivot.distance_to(second.pivot) > 2.0, "disconnected repair pieces should get independent hinges")
	check(absf(first.axis.dot(second.axis)) > 0.999, "matching pieces should derive the same seam direction")

func _test_seam_edge_preference() -> void:
	# The mesh is folded at the seam; its hinge still comes from the intact edge.
	var vertices := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(1, 0, 0),
		Vector3(0, 1, 0), Vector3(0, 0, 1),
	])
	var ids := PackedInt32Array([0, 1, 2, 1, 0, 3])
	var depth := PackedFloat32Array([0, 0, 1, 1])
	var hinge := RepairFold.piece_hinge(vertices, ids, depth)
	check(hinge.pivot.distance_to(Vector3(0.5, 0, 0)) < 0.0001, "folded panel should retain the shared intact seam pivot")
	check(absf(hinge.axis.dot(Vector3.RIGHT)) > 0.999, "folded panel should use its shared seam as axis")

func _test_reveal_variants() -> void:
	var source := ShaderMaterial.new()
	source.shader = Shader.new()
	source.shader.code = "shader_type spatial;\nvoid fragment() {\n ALBEDO = vec3(1.0);\n}"
	var tie := RepairFold.material_for(source)
	check(tie.shader.code.contains("fold_rotate"), "tie must keep smooth reveal")
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3(1,1,0)])
	var piece := {"ids": PackedInt32Array([0,1,2, 2,1,3]), "depth": PackedFloat32Array([0,0,0.25,0.75])}
	source.shader = preload("res://scripts/shogun_tear.gdshader")
	for last_corner in [false, true]:
		var builder := RepairFold.new()
		builder.setup(data, 0, source, PackedInt32Array(), {0:[piece]})
		builder._last_corner = last_corner
		check(builder.advance_until(Time.get_ticks_usec()+100000), "armor preparation timeout")
		var mesh: ArrayMesh = builder.result.mesh
		var arrays := mesh.surface_get_arrays(0)
		var times: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM2]
		var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		check(arrays[Mesh.ARRAY_CUSTOM3] == null and builder._hinge.is_empty(), "unexpected armor hinge")
		check(ids.size() == 6 and piece.bands.size() == 2, "incorrect triangle bands")
		check(times.size() == 4, "armor must reuse the four original vertices")
		check(source.get_shader_parameter("growth_triangles") == true, "armor must use flat interpolation")
		for i in [0,3]:
			var tip := ids[i + (2 if builder._last_corner else 0)]
			check(times[tip] == (0.25 if i == 0 else 0.75), "wrong triangle threshold")
			var offset: int = piece.ids.slice(i,i+3).find(ids[i])
			for k in 3:
				check(ids[i+k] == piece.ids[i+(offset+k)%3], "armor winding changed")
