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
	var armor := RepairFold.material_for(source, true)
	check(armor.shader != tie.shader, "triangle reveal leaked into smooth fold")
	check(armor.shader == RepairFold.material_for(source, true).shader, "armor shader cache missed")
	check(armor.shader.code.contains("#define ARMOR_TRIANGLES"), "missing per-face reveal")
	check(not tie.shader.code.contains("#define ARMOR_TRIANGLES"), "tie must keep smooth reveal")
