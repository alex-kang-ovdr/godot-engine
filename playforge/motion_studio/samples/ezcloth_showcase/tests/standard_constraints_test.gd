extends SceneTree

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

const DT := 1.0 / 60.0
const EPS := 0.0001
const FACES := [0, 1, 2]

var errors := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1

func run() -> void:
	if not Cloth.available():
		push_error("Missing EzClothSolver native extension")
		quit(1)
		return
	_test_stitches()
	_test_ground_plane()
	print("STANDARD CONSTRAINTS errors=", errors)
	quit(1 if errors else 0)

func _rest_pair(distance: float = 0.2, height: float = 1.0) -> PackedVector3Array:
	return PackedVector3Array([
		Vector3(0.0, height, 0.0),
		Vector3(distance, height, 0.0),
		Vector3(0.0, height, 0.2),
	])

func _new_cloth(vertices: PackedVector3Array, particle_radius_cm := 0.0, pin_first := false) -> RefCounted:
	var cloth := Cloth.new()
	var ok: bool = cloth.configure(vertices, PackedInt32Array(FACES), PackedFloat32Array([0.0 if pin_first else 1.0, 1.0, 1.0]), {
		"particleMass": 1.0,
		"particleRadius": particle_radius_cm,
		"targetFramerate": 60,
		"subSteps": 1,
		"enableStandard": false,
		"enableStretch": false,
		"enableBend": false,
		"stiffness": 0.0,
		"damping": 0.0,
		"simulationMethod": 1,
		"maxTravelCm": 300.0,
	})
	check(ok, "cloth configure")
	return cloth if ok else null

func _step(cloth: RefCounted, vertices: PackedVector3Array, acceleration := Vector3.ZERO, reset := false) -> bool:
	cloth.acceleration = acceleration
	return cloth.step(vertices, Transform3D.IDENTITY, [], DT, reset)

func _test_stitches() -> void:
	var initial := _rest_pair()
	var extension := _new_cloth(initial)
	if extension == null:
		return
	var solver: RefCounted = extension.solver
	check(solver.has_method("set_stitches"), "EzClothSolver.set_stitches is missing")
	if not solver.has_method("set_stitches"):
		return
	check(_step(extension, initial, Vector3.ZERO, true), "stitch reset step")
	check(solver.set_stitches(PackedFloat32Array([0, 1, 0.1, 1.0])), "valid stitch config rejected")
	check(solver.apply_local_force(1, Vector3.RIGHT * 1000.0), "extension force rejected")
	check(_step(extension, initial), "stitch extension step")
	var extended: float = extension.points[0].distance_to(extension.points[1])
	check(extended <= 0.1001, "stitch allowed extension beyond its maximum: %.6f m" % extended)

	var anchored := _new_cloth(initial, 0.0, true)
	if anchored != null:
		_step(anchored, initial, Vector3.ZERO, true)
		check(anchored.solver.set_stitches(PackedFloat32Array([0, 1, 0.1, 1.0])), "anchored stitch")
		for frame in 4:
			check(_step(anchored, initial), "anchored stitch step")
			check(anchored.points[0].is_equal_approx(initial[0]), "stitch moved a pin")
			check(absf(anchored.points[1].distance_to(initial[0]) - 0.1) < EPS, "stitch added velocity")

	var compressed := _new_cloth(initial)
	if compressed != null:
		var compressed_solver: RefCounted = compressed.solver
		_step(compressed, initial, Vector3.ZERO, true)
		check(compressed_solver.set_stitches(PackedFloat32Array([0, 1, 0.3, 1.0])), "compression stitch config rejected")
		check(compressed_solver.apply_local_force(1, Vector3.LEFT * 1000.0), "compression force rejected")
		check(_step(compressed, initial), "stitch compression step")
		var short_distance: float = compressed.points[0].distance_to(compressed.points[1])
		check(short_distance < 0.2 - EPS, "stitch pushed a compressed seam apart: %.6f m" % short_distance)
		check(short_distance <= 0.3001, "compressed seam exceeded stitch maximum")

	var preserved := _new_cloth(initial)
	if preserved != null:
		var preserved_solver: RefCounted = preserved.solver
		_step(preserved, initial, Vector3.ZERO, true)
		check(preserved_solver.set_stitches(PackedFloat32Array([0, 1, 0.1, 1.0])), "preserve stitch setup rejected")
		check(not preserved_solver.set_stitches(PackedFloat32Array([0, 1, -0.1, 1.0])), "negative stitch maximum accepted")
		check(not preserved_solver.set_stitches(PackedFloat32Array([0, 1, 0.1, 1.1])), "out-of-range stitch strength accepted")
		check(not preserved_solver.set_stitches(PackedFloat32Array([0, 1, 0.1])), "incomplete stitch row accepted")
		check(not preserved_solver.set_stitches(PackedFloat32Array([0, 9, 0.1, 1.0])), "out-of-range stitch index accepted")
		check(not preserved_solver.set_stitches(PackedFloat32Array([0, 1, INF, 1.0])), "non-finite stitch maximum accepted")
		check(preserved_solver.apply_local_force(1, Vector3.RIGHT * 1000.0), "preserve extension force rejected")
		check(_step(preserved, initial), "preserved stitch step")
		var kept_distance: float = preserved.points[0].distance_to(preserved.points[1])
		check(kept_distance <= 0.1001, "invalid stitch update discarded the previous valid config")
		check(preserved_solver.set_stitches(PackedFloat32Array()), "empty stitch config rejected")
		check(preserved_solver.apply_local_force(1, Vector3.RIGHT * 1000.0), "cleared extension force rejected")
		check(_step(preserved, initial), "cleared stitch step")
		var cleared_distance: float = preserved.points[0].distance_to(preserved.points[1])
		check(cleared_distance > 0.1001, "empty stitch config did not clear constraints")

func _test_ground_plane() -> void:
	var rest := _rest_pair(0.2, 0.8)
	var cloth := _new_cloth(rest, 0.5)
	if cloth == null:
		return
	var custom: RefCounted = ClassDB.instantiate("EzClothCollisionSet")
	if custom == null:
		check(false, "EzClothCollisionSet is missing")
		return
	check(custom.configure([{"type": "sphere", "transform": Transform3D.IDENTITY, "radius": 0.2}]), "custom collision set configure")
	check(cloth.set_collision_set(custom), "custom collision set rejected")
	check(not cloth.set_ground_plane(true, 0.0), "ground plane replaced a custom collision set")
	check(cloth.get_collision_set() == custom, "ground plane changed the custom collision set")
	check(cloth.set_ground_plane(false, 0.0), "ground plane disable rejected with custom set")
	check(cloth.get_collision_set() == custom, "disabling ground plane removed a custom collision set")
	check(cloth.set_collision_set(null), "custom collision set detach failed")
	check(cloth.set_ground_plane(true, 0.0), "owned ground plane setup failed")
	check(cloth.get_collision_set() != null, "owned ground plane was not installed")
	var floor_targets := rest.duplicate()
	for frame in 180:
		check(_step(cloth, floor_targets, Vector3.DOWN * 9.81, frame == 0), "ground plane cloth step %d failed" % frame)
	var lowest := INF
	for point in cloth.points:
		lowest = minf(lowest, point.y)
	check(lowest < 0.02, "cloth did not reach the floor: %.6f m" % lowest)
	check(lowest >= -EPS, "falling cloth crossed the ground plane: %.6f m" % lowest)
	check(cloth.set_ground_plane(false, 0.0), "owned ground plane disable failed")
	check(cloth.get_collision_set() == null, "disabling owned ground plane left its collision set attached")
