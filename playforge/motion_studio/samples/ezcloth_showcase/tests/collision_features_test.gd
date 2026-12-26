extends SceneTree

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

var failures := 0
var VERTS := PackedVector3Array([
	Vector3(0.0, 0.0, 0.0), Vector3(0.08, 0.0, 0.0), Vector3(0.0, 0.08, 0.0),
])
var FACES := PackedInt32Array([0, 1, 2])
var WEIGHTS := PackedFloat32Array([1.0, 1.0, 1.0])

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _initialize() -> void:
	if not Cloth.available():
		push_error("EzClothSolver extension is unavailable")
		quit(1)
		return
	_test_modes_and_virtual_points()
	_test_static_sphere_moves_mesh()
	_test_virtual_edge_and_centroid_contacts()
	_test_moving_shapes()
	_test_pinch_priority()
	_test_friction_modes()
	_test_collision_order()
	print("COLLISION_FEATURES failures=", failures)
	quit(1 if failures else 0)

func _cloth(extra: Dictionary = {}, vertices: PackedVector3Array = VERTS,
		weights: PackedFloat32Array = WEIGHTS) -> RefCounted:
	var c := Cloth.new()
	var settings := {"gravity": {"z": 0.0}, "useFixedTimeStep": false,
		"targetFramerate": 60.0, "subSteps": 1}
	settings.merge(extra, true)
	check(c.configure(vertices, FACES, weights, settings), "configure " + str(extra))
	return c

func _advance(c: RefCounted, targets: PackedVector3Array = VERTS, reset := false,
		acceleration := Vector3.ZERO) -> PackedVector3Array:
	return c.solver.advance(targets, PackedVector4Array(), Transform3D.IDENTITY, acceleration, 1.0 / 60.0, reset)

func _sphere(at: Vector3, radius: float, priority := 0, enabled := true) -> Dictionary:
	return {"type": "sphere", "radius": radius, "transform": Transform3D(Basis.IDENTITY, at),
		"pinchPriority": priority, "pinchEnabled": enabled}

func _test_modes_and_virtual_points() -> void:
	var defaults := _cloth()
	check(defaults.solver.read_spring_counts().get("virtual_points", -1) == 0,
		"default virtual collision mode should be off")
	check(not defaults.solver.has_method("get_collision_stats") or defaults.solver.get_collision_stats().get("pinched_particles", 0) == 0,
		"default settings should not report pinched particles")
	for bad in ["", "vertices", "EDGE", 1, null]:
		var rejected := Cloth.new()
		check(not rejected.configure(VERTS, FACES, WEIGHTS, {"virtualCollisionMode": bad}),
			"invalid virtualCollisionMode accepted: " + str(bad))
	for bad in ["", "sliding", "HISTORY", 1, null]:
		var rejected := Cloth.new()
		check(not rejected.configure(VERTS, FACES, WEIGHTS, {"collisionFrictionMode": bad}),
			"invalid collisionFrictionMode accepted: " + str(bad))
	for bad in ["", "postpost", 1, null]:
		var rejected := Cloth.new()
		check(not rejected.configure(VERTS, FACES, WEIGHTS, {"collisionOrder": bad}),
			"invalid collisionOrder accepted: " + str(bad))
	for bad in ["false", 0, null]:
		var rejected := Cloth.new()
		check(not rejected.configure(VERTS, FACES, WEIGHTS, {"pinchDetection": bad}),
			"invalid pinchDetection accepted: " + str(bad))
	var pre_post := _cloth({"collisionOrder": "pre_post"})
	var post_only := _cloth({"collisionOrder": "post"})
	check(pre_post.solver != null and post_only.solver != null, "valid collision order was rejected")
	var off := _cloth({"virtualCollisionMode": "off"})
	var edge := _cloth({"virtualCollisionMode": "edge"})
	var triangle := _cloth({"virtualCollisionMode": "triangle"})
	var n_off: int = off.solver.read_spring_counts().get("virtual_points", -1)
	var n_edge: int = edge.solver.read_spring_counts().get("virtual_points", -1)
	var n_triangle: int = triangle.solver.read_spring_counts().get("virtual_points", -1)
	check(n_off == 0, "off mode must create no virtual points, got " + str(n_off))
	check(n_edge >= 3, "edge mode should create the three triangle edge midpoints, got " + str(n_edge))
	check(n_triangle > n_edge, "triangle mode should add a centroid to edge midpoints")

func _test_static_sphere_moves_mesh() -> void:
	var c := _cloth({"colliders": [_sphere(Vector3.ZERO, 0.035)], "virtualCollisionMode": "off"})
	var initial: PackedVector3Array = _advance(c, VERTS, true)
	var solved: PackedVector3Array = _advance(c)
	check(initial.size() == VERTS.size() and solved.size() == VERTS.size(), "sphere test returned wrong vertex count")
	if solved.size() == VERTS.size():
		check(solved[0].distance_to(VERTS[0]) > 0.01, "static sphere did not move an overlapping mesh vertex")

func _test_virtual_edge_and_centroid_contacts() -> void:
	# The edge fixture touches only the midpoint of edge 0-1. The centroid fixture
	# is farther than the contact radius from every edge midpoint and every vertex.
	var edge_center := Vector3(0.04, 0.0, 0.0)
	var center := (VERTS[0] + VERTS[1] + VERTS[2]) / 3.0
	var edge := _cloth({"particleRadius": 0.1, "virtualCollisionMode": "edge",
		"colliders": [_sphere(edge_center, 0.0)]})
	var edge_init: PackedVector3Array = _advance(edge, VERTS, true)
	var edge_result: PackedVector3Array = _advance(edge)
	var edge_stats: Dictionary = edge.solver.get_collision_stats()
	check(edge_init.size() == VERTS.size() and edge_result.size() == VERTS.size(), "edge fixture vertex count")
	check(edge_stats.get("virtual_contacts", 0) > 0, "edge midpoint collider did not produce a virtual contact")
	if edge_result.size() == VERTS.size():
		check(edge_result[0].distance_to(VERTS[0]) + edge_result[1].distance_to(VERTS[1]) > 0.001,
			"edge virtual contact did not move either endpoint")

	var edge_only := _cloth({"particleRadius": 0.1, "virtualCollisionMode": "edge",
		"colliders": [_sphere(center, 0.0)]})
	var triangle := _cloth({"particleRadius": 0.1, "virtualCollisionMode": "triangle",
		"colliders": [_sphere(center, 0.0)]})
	_advance(edge_only, VERTS, true)
	_advance(triangle, VERTS, true)
	_advance(edge_only)
	_advance(triangle)
	var edge_only_stats: Dictionary = edge_only.solver.get_collision_stats()
	var triangle_stats: Dictionary = triangle.solver.get_collision_stats()
	check(edge_only_stats.get("virtual_contacts", 0) == 0,
		"centroid-only collider unexpectedly hit an edge midpoint")
	check(triangle_stats.get("virtual_contacts", 0) > 0,
		"triangle centroid collider did not produce a virtual contact")

func _test_moving_shapes() -> void:
	for shape in [
		{"type": "plane", "source": 0, "transform": Transform3D.IDENTITY},
		{"type": "box", "halfExtents": Vector3(0.10, 0.04, 0.10), "source": 0},
	]:
		var c := _cloth({"colliders": [shape]})
		var start := Transform3D(Basis.IDENTITY, Vector3(0.0, -0.10, 0.0))
		check(c.solver.get_collision_set().set_driver_poses([start]), "set moving shape start")
		_advance(c, VERTS, true)
		var before: PackedVector3Array = c.solver.advance(VERTS, PackedVector4Array(), Transform3D.IDENTITY, Vector3.ZERO, 1.0 / 60.0, false)
		var finish := Transform3D(Basis.IDENTITY, Vector3(0.0, 0.03, 0.0))
		check(c.solver.get_collision_set().set_driver_poses([finish]), "set moving shape finish")
		var after: PackedVector3Array = c.solver.advance(VERTS, PackedVector4Array(), Transform3D.IDENTITY, Vector3.ZERO, 1.0 / 60.0, false)
		check(before.size() == VERTS.size() and after.size() == VERTS.size(), "moving shape returned wrong vertex count")
		if after.size() == VERTS.size():
			check(after[0].distance_to(before[0]) > 0.01, str(shape.type) + " did not move cloth with driver: before=" + str(before[0]) + " after=" + str(after[0]))

func _test_pinch_priority() -> void:
	var pair := [_sphere(Vector3(-0.03, 0.0, 0.0), 0.05, 1), _sphere(Vector3(0.03, 0.0, 0.0), 0.05, 9)]
	var pinch_weights := PackedFloat32Array([1.0, 0.0, 0.0])
	var c := _cloth({"colliders": pair, "pinchDetection": true, "pinchRadius": 0.02,
		"antiPinchStiffness": 1.0, "virtualCollisionMode": "off", "enableStandard": false,
		"enableStretch": false, "enableBend": false}, VERTS, pinch_weights)
	_advance(c, VERTS, true)
	var points: PackedVector3Array = _advance(c)
	var stats: Dictionary = c.solver.get_collision_stats()
	check(stats.get("pinched_particles", 0) > 0, "opposing spheres did not report pinched particles: " + str(stats) + " point=" + str(points[0]))
	if points.size() == VERTS.size():
		check(points[0].x < -0.01, "higher-priority right sphere did not win pinch resolution: " + str(points[0]))
	for invalid in [-0.01, 1.01, INF, NAN]:
		var rejected := Cloth.new()
		check(not rejected.configure(VERTS, FACES, WEIGHTS, {"antiPinchStiffness": invalid}),
			"invalid antiPinchStiffness accepted: " + str(invalid))
	var invalid_radius := Cloth.new()
	check(not invalid_radius.configure(VERTS, FACES, WEIGHTS, {"pinchRadius": -0.001}), "negative pinchRadius accepted")
	var no_pinch := _cloth({"colliders": pair, "pinchDetection": false, "pinchRadius": 0.02,
		"antiPinchStiffness": 1.0, "virtualCollisionMode": "off", "enableStandard": false,
		"enableStretch": false, "enableBend": false}, VERTS, pinch_weights)
	_advance(no_pinch, VERTS, true)
	var pinch_target := VERTS.duplicate()
	pinch_target[0] = Vector3(0.0, 0.10, 0.0)
	var no_pinch_points: PackedVector3Array = _advance(no_pinch, pinch_target)
	var no_pinch_stats: Dictionary = no_pinch.solver.get_collision_stats()
	check(no_pinch_stats.get("pinched_particles", 0) == 0, "disabled pinch detection reported a pinch")
	var no_anti := _cloth({"colliders": pair, "pinchDetection": true, "pinchRadius": 0.02,
		"antiPinchStiffness": 0.0, "virtualCollisionMode": "off", "enableStandard": false,
		"enableStretch": false, "enableBend": false}, VERTS, pinch_weights)
	_advance(no_anti, VERTS, true)
	var no_anti_points: PackedVector3Array = _advance(no_anti, pinch_target)
	var anti := _cloth({"colliders": pair, "pinchDetection": true, "pinchRadius": 0.02,
		"antiPinchStiffness": 1.0, "virtualCollisionMode": "off", "enableStandard": false,
		"enableStretch": false, "enableBend": false}, VERTS, pinch_weights)
	_advance(anti, VERTS, true)
	var anti_points: PackedVector3Array = _advance(anti, pinch_target)
	if no_pinch_points.size() == VERTS.size() and no_anti_points.size() == VERTS.size() and anti_points.size() == VERTS.size():
		check(anti_points[0].distance_to(no_anti_points[0]) > 0.001,
			"antiPinchStiffness did not alter the resolved point: anti=" + str(anti_points[0]) + " zero=" + str(no_anti_points[0]))
		check(no_pinch_points[0].distance_to(points[0]) > 0.001,
			"pinch detection did not alter the resolved point")

func _test_friction_modes() -> void:
	# A moving target provides reproducible tangential travel while the sphere supplies normal contact.
	var friction_verts := VERTS.duplicate()
	friction_verts[0] = Vector3(0.045, 0.0, 0.0)
	var friction_weights := PackedFloat32Array([1.0, 0.0, 0.0])
	var collider := [_sphere(Vector3.ZERO, 0.04)]
	var legacy := _cloth({"colliders": collider, "particleFriction": 0.9, "slidingContacts": true,
		"collisionFrictionMode": "legacy", "enableStandard": false,
		"enableStretch": false, "enableBend": false}, friction_verts, friction_weights)
	var history := _cloth({"colliders": collider, "particleFriction": 0.9, "slidingContacts": true,
		"collisionFrictionMode": "history", "enableStandard": false,
		"enableStretch": false, "enableBend": false}, friction_verts, friction_weights)
	_advance(legacy, friction_verts, true)
	_advance(history, friction_verts, true)
	var moved := friction_verts.duplicate()
	for i in moved.size():
		moved[i] = moved[i] + Vector3(0.0, 0.02, 0.0)
	var a: PackedVector3Array = _advance(legacy, moved, false, Vector3(-60.0, 60.0, 0.0))
	var b: PackedVector3Array = _advance(history, moved, false, Vector3(-60.0, 60.0, 0.0))
	check(a.size() == VERTS.size() and b.size() == VERTS.size(), "friction modes returned wrong vertex count")
	if a.size() == VERTS.size() and b.size() == VERTS.size():
		check(absf(a[0].y - b[0].y) > 0.001, "history friction matched legacy sliding position: a=" + str(a[0]) + " b=" + str(b[0]))
		check(b[0].y > a[0].y, "history friction should preserve tangential position while legacy slides: a=" + str(a[0]) + " b=" + str(b[0]))

func _test_collision_order() -> void:
	# A pre pass resolves before the backend. With a persistent triangle contact,
	# pre_post must record an additional real contact pass on the same frame.
	var sphere := [_sphere(Vector3(0.04, 0.0, 0.0), 0.0)]
	var post := _cloth({"particleRadius": 0.1, "virtualCollisionMode": "edge",
		"collisionOrder": "post", "colliders": sphere})
	var pre_post := _cloth({"particleRadius": 0.1, "virtualCollisionMode": "edge",
		"collisionOrder": "pre_post", "colliders": sphere})
	_advance(post, VERTS, true)
	_advance(pre_post, VERTS, true)
	_advance(post)
	_advance(pre_post)
	var post_stats: Dictionary = post.solver.get_collision_stats()
	var pre_stats: Dictionary = pre_post.solver.get_collision_stats()
	check(post_stats.get("virtual_contacts", 0) > 0, "post collision order did not project edge contact")
	check(pre_stats.get("virtual_contacts", 0) > post_stats.get("virtual_contacts", 0),
		"pre_post order did not execute an additional pre-simulation contact pass")
