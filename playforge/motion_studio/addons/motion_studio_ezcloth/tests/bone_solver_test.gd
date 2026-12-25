extends SceneTree

# Run headless with --script res://addons/motion_studio_ezcloth/tests/bone_solver_test.gd
const LIBRARY := "res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension"
const SOLVER_CLASS := "EzClothBoneSolver"

func _initialize() -> void:
	if not ClassDB.class_exists(SOLVER_CLASS):
		GDExtensionManager.load_extension(LIBRARY)
	if not ClassDB.class_exists(SOLVER_CLASS):
		push_error("Missing EzClothBoneSolver native extension")
		quit(1)
		return
	if not _test_invalid_data() or not _test_reset_chain_and_finite_output() or not _test_impulse_limit_and_length() or not _test_teleport_reset() or not _test_alpha_zero() or not _test_fixed_dt_consistency():
		quit(1)
		return
	print("PASS native bone solver validation, chain, impulse, bounds, resets, blend, and fixed-dt consistency")
	quit(0)

func _check(condition: bool, message: String) -> bool:
	if condition:
		return true
	push_error(message)
	return false

func _solver() -> RefCounted:
	return ClassDB.instantiate(SOLVER_CLASS) as RefCounted

func _settings(overrides: Dictionary = {}) -> Dictionary:
	var settings := {
		"targetFramerate": 60.0,
		"damping": 0.18,
		"stiffness": 0.8,
		"angularLimit": 80.0,
		"alpha": 1.0,
		"teleportDistance": 2.0,
		"teleportRotation": 120.0,
	}
	settings.merge(overrides, true)
	return settings

func _parents() -> PackedInt32Array:
	return PackedInt32Array([-1, 0])

func _tips() -> PackedVector3Array:
	return PackedVector3Array([Vector3(0, 1, 0), Vector3(0, 1, 0)])

func _pose(root := Transform3D.IDENTITY, child := Transform3D(Basis.IDENTITY, Vector3(0, 1, 0))) -> Array[Transform3D]:
	return [root, child]

func _configured(overrides: Dictionary = {}) -> RefCounted:
	var solver := _solver()
	if not solver.configure(_parents(), _tips(), _settings(overrides)):
		return null
	return solver

func _all_finite(transforms: Array) -> bool:
	for transform in transforms:
		if not transform.origin.is_finite():
			return false
		for axis in [transform.basis.x, transform.basis.y, transform.basis.z]:
			if not axis.is_finite():
				return false
	return true

func _test_invalid_data() -> bool:
	var solver := _solver()
	if not _check(not solver.configure(PackedInt32Array([-1, 0]), PackedVector3Array([Vector3.UP]), _settings()), "accepted mismatched hierarchy and tip counts"):
		return false
	if not _check(not solver.configure(PackedInt32Array([-1, 2]), _tips(), _settings()), "accepted a forward/out-of-range parent index"):
		return false
	if not _check(not solver.configure(PackedInt32Array([-1, 1]), _tips(), _settings()), "accepted a self-parenting bone"):
		return false
	if not _check(not solver.configure(_parents(), PackedVector3Array([Vector3.UP, Vector3.ZERO]), _settings()), "accepted a zero-length tip"):
		return false
	if not _check(not solver.configure(_parents(), PackedVector3Array([Vector3.UP, Vector3(INF, 0, 0)]), _settings()), "accepted a non-finite tip"):
		return false
	if not _check(not solver.configure(_parents(), _tips(), _settings({"targetFramerate": 0.0})), "accepted invalid targetFramerate"):
		return false
	if not _check(solver.configure(_parents(), _tips(), _settings()), "could not configure valid bone chain after rejected input"):
		return false
	if not _check(solver.advance([Transform3D.IDENTITY], Vector3.ZERO, 1.0 / 60.0, false).is_empty(), "accepted a pose with the wrong bone count"):
		return false
	if not _check(solver.advance(_pose(), Vector3.ZERO, -1.0 / 60.0, false).is_empty(), "accepted negative dt"):
		return false
	if not _check(solver.advance(_pose(), Vector3(INF, 0, 0), 1.0 / 60.0, false).is_empty(), "accepted non-finite acceleration"):
		return false
	print("PASS bone solver rejects invalid hierarchy, tips, settings, and advance inputs")
	return true

func _test_reset_chain_and_finite_output() -> bool:
	var solver := _configured()
	if not _check(solver != null, "could not configure reset/chain test"):
		return false
	var root_basis := Basis(Vector3.UP, deg_to_rad(90.0))
	var pose := _pose(Transform3D(root_basis, Vector3(2, 3, 4)), Transform3D(root_basis, Vector3(2, 4, 4)))
	var reset: Array = solver.advance(pose, Vector3(0, -9.81, 0), 1.0 / 60.0, true)
	if not _check(reset.size() == 2, "reset returned wrong transform count") or not _check(reset.size() == 2 and reset[0].is_equal_approx(pose[0]), "reset did not preserve root animation") or not _check(reset.size() == 2 and reset[1].is_equal_approx(pose[1]), "reset did not return animated child transform") or not _check(_all_finite(reset), "reset returned non-finite transforms"):
		return false
	var advanced: Array = solver.advance(pose, Vector3(0, -9.81, 0), 1.0 / 60.0, false)
	if not _check(advanced.size() == 2, "advance returned wrong transform count") or not _check(_all_finite(advanced), "advance returned non-finite transforms") or not _check(advanced.size() == 2 and advanced[0].origin.is_equal_approx(pose[0].origin), "root pivot moved"):
		return false
	var expected_child_head: Vector3 = advanced[0] * _tips()[0]
	if not _check(advanced[1].origin.distance_to(expected_child_head) < 0.015, "child head did not follow the transformed parent tip"):
		return false
	print("PASS bone solver reset preserves animation and chain heads remain attached")
	return true

func _test_impulse_limit_and_length() -> bool:
	var solver := _configured({"angularLimit": 18.0, "stiffness": 0.2, "damping": 0.08})
	if not _check(solver != null, "could not configure impulse test"):
		return false
	var pose := _pose()
	var result: Array = []
	for tick in 90:
		result = solver.advance(pose, Vector3(1000, 0, 0), 1.0 / 60.0, tick == 0)
	if not _check(result.size() == 2 and _all_finite(result), "strong root acceleration produced invalid output"):
		return false
	var simulated_tip: Vector3 = result[1] * _tips()[1]
	# The child limit is relative to the moving parent, not the world up axis.
	var rest_direction: Vector3 = result[0].basis * Vector3.UP
	var root_angle := rad_to_deg(Vector3.UP.angle_to(rest_direction))
	if not _check(absf(root_angle - 18.0) < 0.05, "root did not reach its angular stop"):
		return false
	var simulated_direction: Vector3 = (simulated_tip - result[1].origin).normalized()
	var swing := rad_to_deg(rest_direction.angle_to(simulated_direction))
	if not _check(swing > 0.25, "strong world acceleration produced no visible inertial swing"):
		return false
	if not _check(swing <= 18.75, "child swing exceeded the configured 18 degree angular cap: %.3f" % swing):
		return false
	if not _check(absf(result[1].origin.distance_to(result[1] * _tips()[1]) - _tips()[1].length()) < 0.001, "simulated segment length changed"):
		return false
	if not _check(result[0].origin.is_equal_approx(pose[0].origin), "root pivot moved under strong acceleration"):
		return false
	print("PASS bone solver strong-force swing=%.2fdeg within cap and segment length preserved" % swing)
	return true

func _test_teleport_reset() -> bool:
	var pose := _pose()
	var distance_solver := _configured({"teleportDistance": 0.25, "teleportRotation": 20.0})
	if not _check(distance_solver != null, "could not configure distance teleport test"):
		return false
	distance_solver.advance(pose, Vector3(20, 0, 0), 1.0 / 60.0, true)
	distance_solver.advance(pose, Vector3(20, 0, 0), 1.0 / 60.0, false)
	var moved_root := Transform3D(Basis.IDENTITY, Vector3(1, 0, 0))
	var moved_child := Transform3D(Basis.IDENTITY, Vector3(1, 1, 0))
	var moved_pose := _pose(moved_root, moved_child)
	var distance_result: Array = distance_solver.advance(moved_pose, Vector3.ZERO, 1.0 / 60.0, false)
	if not _check(distance_result.size() == 2 and _all_finite(distance_result), "distance teleport produced invalid output") or not _check(distance_result.size() == 2 and distance_result[0].is_equal_approx(moved_pose[0]) and distance_result[1].is_equal_approx(moved_pose[1]), "distance teleport did not reset to animation"):
		return false
	var rotation_solver := _configured({"teleportDistance": 10.0, "teleportRotation": 20.0})
	if not _check(rotation_solver != null, "could not configure rotation teleport test"):
		return false
	rotation_solver.advance(pose, Vector3(20, 0, 0), 1.0 / 60.0, true)
	rotation_solver.advance(pose, Vector3(20, 0, 0), 1.0 / 60.0, false)
	var rotated_root_basis := Basis(Vector3.UP, deg_to_rad(70.0))
	var rotated_root := Transform3D(rotated_root_basis, Vector3.ZERO)
	var rotated_child := Transform3D(rotated_root_basis, rotated_root_basis * Vector3(0, 1, 0))
	var rotated_pose := _pose(rotated_root, rotated_child)
	var rotation_result: Array = rotation_solver.advance(rotated_pose, Vector3.ZERO, 1.0 / 60.0, false)
	if not _check(rotation_result.size() == 2 and _all_finite(rotation_result), "rotation teleport produced invalid output") or not _check(rotation_result.size() == 2 and rotation_result[0].is_equal_approx(rotated_pose[0]) and rotation_result[1].is_equal_approx(rotated_pose[1]), "rotation teleport did not reset to animation"):
		return false
	print("PASS bone solver clears inertial state after distance and rotation teleports")
	return true

func _test_alpha_zero() -> bool:
	var solver := _configured({"alpha": 0.0})
	if not _check(solver != null, "could not configure alpha-zero test"):
		return false
	var pose := _pose()
	solver.advance(pose, Vector3.ZERO, 1.0 / 60.0, true)
	var result: Array = solver.advance(pose, Vector3(30, 0, 0), 1.0 / 60.0, false)
	if not _check(result.size() == pose.size(), "alpha zero returned wrong transform count"):
		return false
	for i in pose.size():
		if not _check(result[i].is_equal_approx(pose[i]), "alpha zero changed animated transform %d" % i):
			return false
	print("PASS bone solver alpha zero returns animation unchanged")
	return true

func _test_fixed_dt_consistency() -> bool:
	var whole := _configured({"damping": 0.25, "stiffness": 0.65})
	var split := _configured({"damping": 0.25, "stiffness": 0.65})
	if not _check(whole != null and split != null, "could not configure fixed-dt comparison solvers"):
		return false
	var pose := _pose()
	whole.advance(pose, Vector3(3, 0, 0), 1.0 / 60.0, true)
	split.advance(pose, Vector3(3, 0, 0), 1.0 / 60.0, true)
	var once: Array = whole.advance(pose, Vector3(3, 0, 0), 1.0 / 60.0, false)
	var twice: Array = split.advance(pose, Vector3(3, 0, 0), 1.0 / 120.0, false)
	twice = split.advance(pose, Vector3(3, 0, 0), 1.0 / 120.0, false)
	if not _check(once.size() == twice.size() and _all_finite(once) and _all_finite(twice), "fixed-dt comparison produced invalid output"):
		return false
	for i in once.size():
		if not _check(once[i].origin.distance_to(twice[i].origin) < 0.002, "fixed-dt origins diverged at bone %d" % i):
			return false
		if not _check(once[i].basis.get_rotation_quaternion().angle_to(twice[i].basis.get_rotation_quaternion()) < deg_to_rad(1.0), "fixed-dt rotations diverged at bone %d" % i):
			return false
	print("PASS bone solver fixed-dt split consistency")
	return true
