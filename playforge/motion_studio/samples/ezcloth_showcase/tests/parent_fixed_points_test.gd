extends SceneTree

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

func rest_points() -> PackedVector3Array:
	return PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP, Vector3(1, 1, 0)])

func triangle_indices() -> PackedInt32Array:
	return PackedInt32Array([0, 1, 2, 1, 3, 2])

func pinned_mobility() -> PackedFloat32Array:
	return PackedFloat32Array([0.0, 1.0, 1.0, 1.0])

func free_mobility() -> PackedFloat32Array:
	return PackedFloat32Array([1.0, 1.0, 1.0, 1.0])

var failures := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func make_solver(weights: PackedFloat32Array) -> RefCounted:
	var cloth := Cloth.new()
	check(cloth.configure(rest_points(), triangle_indices(), weights, {"subSteps": 1}), "configure solver")
	return cloth.solver

func advance(solver: RefCounted, targets: PackedVector3Array, reset: bool = true) -> PackedVector3Array:
	return solver.advance(targets, PackedVector4Array(), Transform3D.IDENTITY, Vector3.ZERO, 1.0 / 60.0, reset)

func _initialize() -> void:
	if not Cloth.available():
		push_error("EzClothSolver extension unavailable")
		quit(1)
		return

	var parent := make_solver(pinned_mobility())
	var child := make_solver(pinned_mobility())
	check(child.bind_parent_fixed_points(parent, PackedInt32Array([0]), PackedInt32Array([0])), "valid fixed point binding")

	# Bind validation covers alpha/mobility, duplicate and out of range indices,
	# mismatched arrays, and dependency cycles. Failed binds must preserve the
	# previous valid relationship.
	var free_child := make_solver(free_mobility())
	check(not free_child.bind_parent_fixed_points(parent, PackedInt32Array([0]), PackedInt32Array([0])), "reject non-fixed child point")
	check(not child.bind_parent_fixed_points(parent, PackedInt32Array([0, 0]), PackedInt32Array([0, 1])), "reject duplicate child index")
	check(not child.bind_parent_fixed_points(parent, PackedInt32Array([4]), PackedInt32Array([0])), "reject invalid child index")
	check(not child.bind_parent_fixed_points(parent, PackedInt32Array([0]), PackedInt32Array([4])), "reject invalid parent index")
	check(not child.bind_parent_fixed_points(parent, PackedInt32Array([0, 1]), PackedInt32Array([0])), "reject mismatched index arrays")
	check(not parent.bind_parent_fixed_points(child, PackedInt32Array([0]), PackedInt32Array([0])), "reject dependency cycle")

	var rest := rest_points()
	var moved := rest.duplicate()
	moved[0] = Vector3(3, 2, 1)
	var parent_points := advance(parent, moved)
	check(parent_points.size() == rest.size(), "parent advance succeeds")
	var child_points := advance(child, rest)
	check(child_points.size() == rest.size(), "child advance succeeds after parent")
	if child_points.size() == rest.size():
		check(child_points[0].distance_to(moved[0]) < 0.00001, "fixed child point follows moved parent on reset")

	var moved_again := moved.duplicate()
	moved_again[0] += Vector3(0.5, -0.25, 0.75)
	parent_points = advance(parent, moved_again, false)
	check(parent_points.size() == rest.size(), "parent non-reset advance succeeds")
	child_points = advance(child, rest, false)
	check(child_points.size() == rest.size(), "child non-reset advance succeeds after parent")
	if child_points.size() == rest.size():
		check(child_points[0].distance_to(moved_again[0]) < 0.00001, "fixed child point follows parent on non-reset advance")

	check(child.bind_parent_fixed_points(parent, PackedInt32Array([0]), PackedInt32Array([1])), "rebind to movable source")
	child_points = advance(child, rest, false)
	check(child_points.size() == rest.size() and child_points[0].distance_to(parent_points[1]) < 0.00001, "follow solved free particle")

	# Reconfiguration invalidates the stored parent binding and blocks child
	# advance until the relationship is explicitly cleared.
	check(parent.configure(rest, triangle_indices(), free_mobility(), {}), "reconfigure parent")
	advance(parent, rest)
	check(advance(child, rest).is_empty(), "child advance fails after parent reconfiguration")
	child.clear_parent_fixed_points()
	check(advance(child, rest).size() == rest.size(), "child advance succeeds after clear")

	# A freed parent also invalidates the child until clear.
	var ephemeral_parent := make_solver(pinned_mobility())
	var orphan := make_solver(pinned_mobility())
	check(orphan.bind_parent_fixed_points(ephemeral_parent, PackedInt32Array([0]), PackedInt32Array([0])), "bind ephemeral parent")
	ephemeral_parent = null
	check(advance(orphan, rest).is_empty(), "child advance fails after parent is freed")
	orphan.clear_parent_fixed_points()
	check(advance(orphan, rest).size() == rest.size(), "orphan advances after clear")

	print("PARENT_FIXED_POINTS failures=", failures)
	quit(1 if failures else 0)
