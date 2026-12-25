extends SceneTree

# Headless native feature checks; run with --script res://addons/motion_studio_ezcloth/tests/bone_features_test.gd
const LIBRARY := "res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension"
const CLASS_NAME := "EzClothBoneSolver"
const DT := 1.0 / 60.0
const ROOT_POSE := Transform3D.IDENTITY
const TIP := Vector3(0, 1, 0)
const BONE_RADIUS := 0.02

func _initialize() -> void:
	if not ClassDB.class_exists(CLASS_NAME):
		GDExtensionManager.load_extension(LIBRARY)
	if not ClassDB.class_exists(CLASS_NAME):
		push_error("Missing EzClothBoneSolver native extension")
		quit(1)
		return
	if not _test_shape_clearance("sphere", {"radius": 0.1, "transform": Transform3D(Basis.IDENTITY, Vector3(0.03, 0.5, 0))}):
		quit(1)
		return
	if not _test_shape_clearance("capsule", {"radius": 0.08, "height": 0.3, "transform": Transform3D(Basis.IDENTITY, Vector3(0.03, 0.5, 0))}):
		quit(1)
		return
	if not _test_shape_clearance("taperedCapsule", {"radius": 0.06, "endRadius": 0.1, "height": 0.3, "transform": Transform3D(Basis.IDENTITY, Vector3(0.03, 0.5, 0))}):
		quit(1)
		return
	if not _test_shape_clearance("box", {"halfExtents": Vector3(0.07, 0.06, 0.07), "transform": Transform3D(Basis.IDENTITY, Vector3(0.03, 0.5, 0))}):
		quit(1)
		return
	if not _test_shape_clearance("plane", {"transform": Transform3D(Basis(Vector3(0, 0, 1), deg_to_rad(-90.0)), Vector3(-0.01, 0.5, 0))}):
		quit(1)
		return
	if not _test_soft_contact() or not _test_inner_sphere():
		quit(1)
		return
	if not _test_sync_reset_and_axis():
		quit(1)
		return
	if not _test_sync_attenuation():
		quit(1)
		return
	if not _test_invalid_settings_and_drivers():
		quit(1)
		return
	print("PASS native bone collider shapes, sampled clearance, sync axes, attenuation, and validation")
	quit(0)

func _check(condition: bool, message: String) -> bool:
	if condition:
		return true
	push_error(message)
	return false

func _new_solver(settings: Dictionary) -> RefCounted:
	var solver := ClassDB.instantiate(CLASS_NAME) as RefCounted
	if solver == null or not solver.configure(PackedInt32Array([-1]), PackedVector3Array([TIP]), settings):
		return null
	return solver

func _base_settings(extra: Dictionary = {}) -> Dictionary:
	var settings := {
		"targetFramerate": 60.0,
		"damping": 0.2,
		"stiffness": 1.0,
		"angularLimit": 35.0,
		"alpha": 1.0,
		"teleportDistance": 2.0,
		"teleportRotation": 120.0,
		"boneRadius": BONE_RADIUS,
		"collisionSubdivisions": 4,
	}
	settings.merge(extra, true)
	return settings

func _advance_after_reset(solver: RefCounted, pose: Transform3D = ROOT_POSE) -> Array:
	var frame: Array = [pose]
	var reset_result: Array = solver.advance(frame, Vector3.ZERO, DT, true)
	if reset_result.size() != 1:
		return []
	return solver.advance(frame, Vector3.ZERO, DT, false)

func _shape_clearance(shape: Dictionary, point: Vector3) -> float:
	var xform: Transform3D = shape.get("transform", Transform3D.IDENTITY)
	var local := xform.affine_inverse() * point
	var kind: String = shape.get("type", "")
	if kind == "sphere":
		var radius: float = shape.get("radius", 0.0)
		if bool(shape.get("inner", false)):
			return radius - BONE_RADIUS - local.length()
		return local.length() - radius - BONE_RADIUS
	if kind == "capsule" or kind == "taperedCapsule":
		var half_height: float = float(shape.get("height", 0.0)) * 0.5
		var axis_y := clampf((local.y + half_height) / maxf(2.0 * half_height, 0.000001), 0.0, 1.0)
		var closest := Vector3(0, lerpf(-half_height, half_height, axis_y), 0)
		var radius: float = shape.get("radius", 0.0)
		if kind == "taperedCapsule":
			radius = lerpf(radius, float(shape.get("endRadius", radius)), axis_y)
		return local.distance_to(closest) - radius - BONE_RADIUS
	if kind == "box":
		var half_extents: Vector3 = shape.get("halfExtents", Vector3.ZERO)
		var q := local.abs() - half_extents
		var outside := Vector3(maxf(q.x, 0), maxf(q.y, 0), maxf(q.z, 0)).length()
		var inside := minf(maxf(q.x, maxf(q.y, q.z)), 0.0)
		return outside + inside - BONE_RADIUS
	if kind == "plane":
		return local.y - BONE_RADIUS
	return -INF

func _segment_min_clearance(shape: Dictionary, tip_world: Vector3, subdivisions: int) -> float:
	var result := INF
	# The pivot is intentionally excluded: it is the fixed skeleton anchor.
	for sample in range(1, subdivisions + 2):
		var point := tip_world * (float(sample) / float(subdivisions + 1))
		result = minf(result, _shape_clearance(shape, point))
	return result

func _test_soft_contact() -> bool:
	if _new_solver(_base_settings({"collisionSoftDepthM": BONE_RADIUS + 0.001})) != null:
		return _check(false, "soft band larger than bone")
	for penetration in [-0.002, 0.004, 0.015]:
		var center := TIP + Vector3.RIGHT * (0.05 + BONE_RADIUS - float(penetration))
		var shape := {"type": "sphere", "radius": 0.05, "transform": Transform3D(Basis.IDENTITY, center)}
		var solver := _new_solver(_base_settings({"colliders": [shape], "collisionSoftDepthM": 0.008}))
		if not _check(solver != null, "soft contact setup"):
			return false
		var result := _advance_after_reset(solver)
		if not _check(result.size() == 1, "soft contact advance"):
			return false
		var tip: Vector3 = result[0] * TIP
		var remaining := 0.05 + BONE_RADIUS - center.distance_to(tip)
		if penetration < 0:
			if not _check(tip.distance_to(TIP) < 0.00001, "contact before impact"):
				return false
		elif not _check(remaining > 0 and remaining < penetration and remaining <= 0.00801, "soft depth"):
			return false
	return true

func _test_shape_clearance(kind: String, shape_fields: Dictionary) -> bool:
	var shape := shape_fields.duplicate(true)
	shape["type"] = kind
	var solver := _new_solver(_base_settings({"colliders": [shape]}))
	if not _check(solver != null, "failed to configure %s collider" % kind):
		return false
	var result := _advance_after_reset(solver)
	if not _check(result.size() == 1, "%s collision advance returned invalid result" % kind):
		return false
	var output: Transform3D = result[0]
	var tip_world: Vector3 = output * TIP
	var clearance := _segment_min_clearance(shape, tip_world, 4)
	var angle := ROOT_POSE.basis.get_rotation_quaternion().angle_to(output.basis.get_rotation_quaternion())
	if not _check(output.is_finite(), "%s collision returned non-finite transform" % kind):
		return false
	if not _check(absf(tip_world.distance_to(output.origin) - TIP.length()) < 0.001, "%s collision changed fixed segment length" % kind):
		return false
	if not _check(angle <= deg_to_rad(35.5), "%s collision exceeded angular limit: %.3fdeg" % [kind, rad_to_deg(angle)]):
		return false
	if not _check(clearance >= -0.0001, "%s sampled segment remains inside collider by %.4fm" % [kind, -clearance]):
		return false
	print("PASS %s off-center sampled clearance %.4fm" % [kind, clearance])
	return true

func _test_inner_sphere() -> bool:
	var shape := {"type": "sphere", "inner": true, "radius": 0.58, "transform": Transform3D(Basis.IDENTITY, Vector3(0.02, 0.5, 0))}
	var solver := _new_solver(_base_settings({"colliders": [shape]}))
	if not _check(solver != null, "failed to configure inner sphere"):
		return false
	var result := _advance_after_reset(solver)
	if not _check(result.size() == 1, "inner sphere advance returned invalid result"):
		return false
	var output: Transform3D = result[0]
	var clearance := _segment_min_clearance(shape, output * TIP, 4)
	if not _check(clearance >= -0.01, "inner sphere failed to retain bone radius inside boundary: %.4fm" % clearance):
		return false
	print("PASS inner sphere containment clearance %.4fm" % clearance)
	return true

func _sync_settings(direction: Vector3, extra: Dictionary = {}) -> Dictionary:
	var sync := {
		"source": 0,
		"target": 0,
		"scale": Vector3(0, 0.25, 0),
		"direction": direction,
		"innerDistance": 0.0,
		"outerDistance": 1.0,
		"maxAttenuation": 1.0,
	}
	sync.merge(extra, true)
	return _base_settings({"syncBones": [sync]})

func _set_drivers(solver: RefCounted, driver: Transform3D, skeleton := Transform3D.IDENTITY) -> bool:
	return solver.set_driver_poses([driver], skeleton)

func _test_sync_reset_and_axis() -> bool:
	var solver := _new_solver(_sync_settings(Vector3.UP))
	if not _check(solver != null, "failed to configure sync axis test"):
		return false
	if not _check(_set_drivers(solver, Transform3D.IDENTITY), "failed to set initial driver pose"):
		return false
	var reset: Array = solver.advance([ROOT_POSE], Vector3.ZERO, DT, true)
	if not _check(reset.size() == 1 and reset[0].origin.is_equal_approx(Vector3.ZERO), "sync reset did not establish zero reference"):
		return false
	var moved_driver := Transform3D(Basis.IDENTITY, Vector3(0, 0, 0.5))
	if not _check(_set_drivers(solver, moved_driver), "failed to set moved driver pose"):
		return false
	var result: Array = solver.advance([ROOT_POSE], Vector3.ZERO, DT, false)
	if not _check(result.size() == 1, "sync advance returned invalid result"):
		return false
	if not _check(result[0].origin.distance_to(Vector3.ZERO) < 0.0001, "disabled Z sync axis moved target root"):
		return false
	if not _set_drivers(solver, Transform3D(Basis.IDENTITY, Vector3(0, 0.5, 0.5))):
		return false
	result = solver.advance([ROOT_POSE], Vector3.ZERO, DT, false)
	if not _check(result.size() == 1 and absf(result[0].origin.y - 0.125) < 0.002, "enabled Y sync axis did not apply scaled skeleton-space delta"):
		return false
	print("PASS sync reset and per-axis scale")
	return true

func _test_sync_attenuation() -> bool:
	var default_solver := _new_solver(_sync_settings(Vector3.UP))
	if not _check(default_solver != null, "failed to configure default sync attenuation test"):
		return false
	if not _set_drivers(default_solver, Transform3D.IDENTITY):
		return false
	default_solver.advance([ROOT_POSE], Vector3.ZERO, DT, true)
	if not _set_drivers(default_solver, Transform3D(Basis.IDENTITY, Vector3(0, 0.5, 0))):
		return false
	var default_result: Array = default_solver.advance([ROOT_POSE], Vector3.ZERO, DT, false)
	if not _check(default_result.size() == 1 and absf(default_result[0].origin.y - 0.125) < 0.002, "sync attenuation should default off"):
		return false
	var attenuated_solver := _new_solver(_sync_settings(Vector3.UP, {"attenuation": true}))
	if not _check(attenuated_solver != null, "failed to configure sync attenuation test"):
		return false
	if not _set_drivers(attenuated_solver, Transform3D.IDENTITY):
		return false
	attenuated_solver.advance([ROOT_POSE], Vector3.ZERO, DT, true)
	if not _set_drivers(attenuated_solver, Transform3D(Basis.IDENTITY, Vector3(0, 0.5, 0))):
		return false
	var attenuated_result: Array = attenuated_solver.advance([ROOT_POSE], Vector3.ZERO, DT, false)
	if not _check(attenuated_result.size() == 1, "attenuated sync returned invalid result"):
		return false
	if not _check(attenuated_result[0].origin.y >= -0.001 and attenuated_result[0].origin.y < default_result[0].origin.y, "enabled sync attenuation did not reduce offset"):
		return false
	print("PASS sync attenuation defaults off and can reduce scaled offset")
	return true

func _test_invalid_settings_and_drivers() -> bool:
	var base := _base_settings()
	var solver := ClassDB.instantiate(CLASS_NAME) as RefCounted
	if not _check(not solver.configure(PackedInt32Array([-1]), PackedVector3Array([TIP]), _base_settings({"boneRadius": -0.01})), "accepted negative boneRadius"):
		return false
	if not _check(not solver.configure(PackedInt32Array([-1]), PackedVector3Array([TIP]), _base_settings({"collisionSubdivisions": 9})), "accepted collisionSubdivisions above 8"):
		return false
	if not _check(not solver.configure(PackedInt32Array([-1]), PackedVector3Array([TIP]), _base_settings({"colliders": [{"type": "unknown"}]})), "accepted unknown collider shape"):
		return false
	if not _check(not solver.configure(PackedInt32Array([-1]), PackedVector3Array([TIP]), _base_settings({"colliders": [{"type": "sphere", "radius": -1.0}]})), "accepted negative collider radius"):
		return false
	if not _check(not solver.configure(PackedInt32Array([-1]), PackedVector3Array([TIP]), _base_settings({"syncBones": [{"source": -1, "target": 0, "scale": Vector3.ONE, "direction": Vector3.UP, "innerDistance": 0.0, "outerDistance": 1.0, "maxAttenuation": 1.0}]})), "accepted negative sync source"):
		return false
	if not _check(solver.configure(PackedInt32Array([-1]), PackedVector3Array([TIP]), base), "valid solver config rejected after invalid configs"):
		return false
	if not _check(not solver.set_driver_poses([Transform3D(Basis.from_scale(Vector3(0, 1, 1)), Vector3.ZERO)], Transform3D.IDENTITY), "accepted invalid external driver pose"):
		return false
	if not _check(not solver.set_driver_poses([Transform3D.IDENTITY], Transform3D(Basis.from_scale(Vector3(0, 1, 1)), Vector3.ZERO)), "accepted invalid skeleton frame"):
		return false
	if not _check(solver.set_driver_poses([Transform3D.IDENTITY], Transform3D.IDENTITY), "rejected valid external driver poses"):
		return false
	if not _check(solver.advance([ROOT_POSE], Vector3.ZERO, DT, true).size() == 1, "solver failed after invalid external driver calls"):
		return false
	print("PASS collision, sync mapping, and external driver validation")
	return true
