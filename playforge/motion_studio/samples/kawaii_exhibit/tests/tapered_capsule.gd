extends SceneTree

const Codec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const Modifier := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")
const Overlay := preload("../demo/overlay.gd")
const EPSILON := 0.000001

func _initialize() -> void:
	run.call_deferred()

func _check(ok: bool, message: String) -> bool:
	if ok:
		return true
	printerr("FAIL: ", message)
	quit(1)
	return false

func _near(a: float, b: float, epsilon: float = EPSILON) -> bool:
	return absf(a - b) <= epsilon

func _resolved(modifier: SkeletonModifier3D, skeleton: Skeleton3D, raw_limit: Dictionary) -> Dictionary:
	var spec := {"limits": [Codec.normalize_limit_dict(raw_limit, false)]}
	var limits: Array[Dictionary] = modifier._resolve_limits_in_skeleton_space(skeleton, spec)
	return limits[0] if not limits.is_empty() else {}

func _project(modifier: SkeletonModifier3D, point: Vector3, radius: float, limit: Dictionary) -> Vector3:
	var limits: Array[Dictionary] = [limit]
	return modifier._adjust_by_limits(point, point, radius, limits, {})

func run() -> void:
	# UE v6 stores dimensions in centimetres; decoding and encoding must retain both end radii.
	var input_doc := {
		"kind": "Modifiers", "version": 6, "order": ["hair"],
		"modifiers": {"hair": {"name": "Hair", "rootBone": "Body", "gravity": {"x": 0.0, "y": 0.0, "z": -980.0},
			"limits": [{"type": "TaperedCapsule", "drivingBone": "Body", "radius": 5.0,
				"radius0": 12.0, "radius1": 4.0, "length": 40.0,
				"offsetLocation": {"x": 0.0, "y": 0.0, "z": 0.0},
				"offsetRotation": {"pitch": 0.0, "yaw": 0.0, "roll": 0.0}}]}}
	}
	var parsed: Dictionary = Codec.parse_document(input_doc)
	if not _check(bool(parsed.get("ok", false)) and parsed.modifiers.size() == 1, "UE v6 tapered capsule document failed to parse"): return
	var original_limit: Dictionary = parsed.modifiers[0].limits[0]
	if not _check(_near(float(original_limit.radius0), 0.12) and _near(float(original_limit.radius1), 0.04) and _near(float(original_limit.length), 0.40), "UE centimetre dimensions did not decode to metres"): return
	var encoded: Dictionary = Codec.to_ue_v6_document(parsed.modifiers, "tapered_test")
	var reparsed: Dictionary = Codec.parse_document(encoded)
	if not _check(bool(reparsed.get("ok", false)) and reparsed.modifiers.size() == 1, "UE v6 tapered capsule round-trip failed to parse"): return
	var round_limit: Dictionary = reparsed.modifiers[0].limits[0]
	if not _check(_near(float(round_limit.radius0), 0.12) and _near(float(round_limit.radius1), 0.04) and _near(float(round_limit.length), 0.40), "UE v6 radius0/radius1 round-trip mismatch"): return
	var raw_out: Dictionary = encoded.modifiers[encoded.order[0]].limits[0]
	if not _check(_near(float(raw_out.radius0), 12.0) and _near(float(raw_out.radius1), 4.0), "Encoded UE values are not centimetres"): return

	var skeleton := Skeleton3D.new()
	root.add_child(skeleton)
	skeleton.add_bone("Body")
	skeleton.set_bone_rest(0, Transform3D.IDENTITY)
	skeleton.reset_bone_poses()
	var modifier := Modifier.new()
	modifier.active = false
	skeleton.add_child(modifier)
	var limit := _resolved(modifier, skeleton, {
		"type": "TaperedCapsule", "driving_bone": "Body", "radius0": 0.12, "radius1": 0.04,
		"length": 0.40, "offset_location": Vector3.ZERO, "offset_rotation": Quaternion.IDENTITY,
	})
	if not _check(not limit.is_empty() and Vector3(limit.axis).is_equal_approx(Vector3.UP), "Unrotated capsule axis should point along Godot +Y"): return

	# Interior interpolation and both end caps use radius0 at +Y and radius1 at -Y.
	var mid := _project(modifier, Vector3(0.05, 0.0, 0.0), 0.01, limit)
	if not _check(_near(mid.x, 0.09), "Expected 0.08m collider + 0.01m bone at midpoint: %s" % mid): return
	var top := _project(modifier, Vector3(0.05, 0.20, 0.0), 0.01, limit)
	if not _check(_near(top.x, 0.13) and _near(top.y, 0.20), "+Y radius0 end cap wrong: %s" % top): return
	var bottom := _project(modifier, Vector3(0.02, -0.20, 0.0), 0.01, limit)
	if not _check(_near(bottom.x, 0.05) and _near(bottom.y, -0.20), "-Y radius1 end cap wrong: %s" % bottom): return

	# A point exactly on the centerline needs a stable deterministic fallback direction.
	var axis_point := _project(modifier, Vector3.ZERO, 0.01, limit)
	if not _check(axis_point.is_equal_approx(Vector3.RIGHT * 0.09), "Unexpected axis fallback: %s" % axis_point): return

	# Rotating the collider 90 degrees around Z maps its local +Y axis to world -X.
	var rotated := _resolved(modifier, skeleton, {
		"type": "TaperedCapsule", "driving_bone": "Body", "radius0": 0.12, "radius1": 0.04,
		"length": 0.40, "offset_location": Vector3.ZERO,
		"offset_rotation": Quaternion(Vector3.BACK, PI * 0.5),
	})
	if not _check(not rotated.is_empty() and Vector3(rotated.axis).dot(Vector3.LEFT) > 0.999, "Resolved rotated axis mismatch: %s" % rotated.get("axis")): return
	var rotated_top := _project(modifier, Vector3(-0.20, 0.0, 0.05), 0.01, rotated)
	if not _check(_near(rotated_top.z, 0.13) and _near(rotated_top.x, -0.20), "Rotated radius0 end cap response wrong: %s" % rotated_top): return

	# Length at or below the radius difference collapses to the larger end sphere.
	# Verify geometry by the output distance, independent of the resolver's representation.
	var r0_fallback := _resolved(modifier, skeleton, {
		"type": "TaperedCapsule", "driving_bone": "Body", "radius0": 0.14, "radius1": 0.04,
		"length": 0.04, "offset_location": Vector3.ZERO, "offset_rotation": Quaternion.IDENTITY,
	})
	var r0_center := Vector3.UP * 0.02
	var from_r0_center := _project(modifier, r0_center, 0.01, r0_fallback)
	if not _check(from_r0_center.is_finite() and _near(from_r0_center.distance_to(r0_center), 0.15), "radius0-larger sphere fallback clearance wrong: %s" % from_r0_center): return
	var r1_fallback := _resolved(modifier, skeleton, {
		"type": "TaperedCapsule", "driving_bone": "Body", "radius0": 0.04, "radius1": 0.14,
		"length": 0.04, "offset_location": Vector3.ZERO, "offset_rotation": Quaternion.IDENTITY,
	})
	var r1_center := Vector3.DOWN * 0.02
	var from_r1_center := _project(modifier, r1_center, 0.01, r1_fallback)
	if not _check(from_r1_center.is_finite() and _near(from_r1_center.distance_to(r1_center), 0.15), "radius1-larger sphere fallback clearance wrong: %s" % from_r1_center): return
	var boundary := _resolved(modifier, skeleton, {
		"type": "TaperedCapsule", "radius0": 0.14, "radius1": 0.04, "length": 0.10,
	})
	var pole := _project(modifier, Vector3.DOWN * 0.05, 0.01, boundary)
	if not _check(pole.is_equal_approx(Vector3.DOWN * 0.10), "At exact containment the lower pole must use the larger sphere"): return

	# Both zero radii are a no-op, and one zero radius remains numerically safe.
	var zero_limit := _resolved(modifier, skeleton, {
		"type": "TaperedCapsule", "driving_bone": "Body", "radius0": 0.0, "radius1": 0.0,
		"length": 0.40, "offset_location": Vector3.ZERO, "offset_rotation": Quaternion.IDENTITY,
	})
	if not _check(zero_limit.is_empty(), "Zero-radius tapered capsule should be skipped"): return
	var one_zero := _resolved(modifier, skeleton, {
		"type": "TaperedCapsule", "driving_bone": "Body", "radius0": 0.0, "radius1": 0.10,
		"length": 0.40, "offset_location": Vector3.ZERO, "offset_rotation": Quaternion.IDENTITY,
	})
	var finite_result := _project(modifier, Vector3.ZERO, 0.01, one_zero)
	if not _check(finite_result.is_finite() and _near(finite_result.x, 0.06), "Single zero radius projection is wrong"): return

	var overlay := Overlay.new()
	skeleton.add_child(overlay)
	modifier.set_modifiers(parsed.modifiers)
	overlay.draw_debug(modifier, false, true, false)
	var box := overlay.mesh.get_aabb()
	# ImmediateMesh adds a small non-zero extent at its first vertex.
	if not _check(_near(box.end.y, 0.32, 0.00002) and _near(box.position.y, -0.24, 0.00002), "Missing rounded ends: %s" % box): return
	parsed.modifiers[0].limits[0].length = 0.04
	modifier.set_modifiers(parsed.modifiers)
	overlay.draw_debug(modifier, false, true, false)
	box = overlay.mesh.get_aabb()
	if not _check(box.get_center().distance_to(r0_center) < 0.00002 and box.size.distance_to(Vector3.ONE * 0.24) < 0.00002,
			"Debug fallback must draw the enclosing sphere: %s" % box): return
	skeleton.free()
	print("PASS tapered capsule: UE v6 units/round-trip, interpolation, endpoints, axis fallback, rotation, sphere fallbacks and zero radii")
	quit(0)
