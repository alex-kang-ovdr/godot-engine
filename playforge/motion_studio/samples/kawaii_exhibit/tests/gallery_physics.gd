extends SceneTree

const Codec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const Modifier := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, message: String) -> bool:
	if ok:
		return true
	printerr("FAIL: ", message)
	quit(1)
	return false

func _near(a: float, b: float, epsilon: float = 0.0001) -> bool:
	return absf(a - b) <= epsilon

func _run() -> void:
	var source := {
		"kind": "Modifiers", "version": 6, "order": ["m"],
		"modifiers": {"m": {
			"name": "GalleryChain", "rootBone": "Root", "resetAfterTeleport": false,
			"teleportDistanceThreshold": 50.0, "teleportRotationThreshold": 1.0,
			"skelCompMoveScale": 0.35, "damping": 0.5, "dampingByLength": [0.1, 0.9],
			"radius": 4.5,
			"radiusByLength": [{"x": 0.0, "y": 0.444444}, {"x": 0.208776, "y": 0.444444}, {"x": 0.417723, "y": 0.666667}, {"x": 0.626805, "y": 0.888889}, {"x": 1.0, "y": 1.0}],
			"syncScaleByLength": [{"x": 0.0, "y": 0.0}, {"x": 0.5, "y": 1.0}, {"x": 1.0, "y": 1.0}],
			"initialExtraSteps": 120,
		}}
	}
	var parsed: Dictionary = Codec.parse_document(source)
	if not _check(bool(parsed.get("ok", false)) and parsed.modifiers.size() == 1, "v6 modifier did not parse"): return
	var spec: Dictionary = parsed.modifiers[0]
	if not _check(_near(float(spec.teleport_distance_threshold), 0.50) and _near(float(spec.teleport_rotation_threshold), 1.0), "UE teleport thresholds did not normalize cm/degrees"): return
	if not _check(_near(float(spec.skel_comp_move_scale), 0.35) and spec.damping_by_length.size() == 2 and not bool(spec.reset_after_teleport), "New fields or resetAfterTeleport were not preserved"): return
	if not _check(_near(float(spec.radius), 0.045) and spec.radius_by_length.size() == 5 and spec.sync_scale_by_length.size() == 3 and int(spec.initial_extra_steps) == 120, "v6 radius/sync length curves or initialExtraSteps did not normalize"): return
	var encoded: Dictionary = Codec.to_ue_v6_document(parsed.modifiers, "gallery")
	var roundtrip: Dictionary = Codec.parse_document(encoded)
	if not _check(bool(roundtrip.get("ok", false)) and roundtrip.modifiers.size() == 1, "v6 modifier round-trip did not parse"): return
	var rt: Dictionary = roundtrip.modifiers[0]
	var raw: Dictionary = encoded.modifiers[encoded.order[0]]
	if not _check(_near(float(raw.teleportDistanceThreshold), 50.0) and _near(float(raw.teleportRotationThreshold), 1.0) and _near(float(raw.skelCompMoveScale), 0.35), "v6 serialized thresholds or move scale mismatch"): return
	if not _check(rt.damping_by_length == [0.1, 0.9] and not bool(rt.reset_after_teleport), "v6 serialized damping curve/reset mismatch"): return
	if not _check(rt.radius_by_length == spec.radius_by_length and rt.sync_scale_by_length == spec.sync_scale_by_length and int(rt.initial_extra_steps) == 120, "v6 serialized radius/sync curves or initialExtraSteps mismatch"): return
	print("PASS v6 codec cm/degrees/curve/move scale round-trip")

	var defaults: Dictionary = Codec.parse_document({"kind": "Modifiers", "version": 6, "order": ["m"], "modifiers": {"m": {"rootBone": "Root"}}})
	var default_spec: Dictionary = defaults.modifiers[0]
	if not _check(bool(defaults.ok) and _near(float(default_spec.teleport_distance_threshold), 3.0) and _near(float(default_spec.teleport_rotation_threshold), 10.0) and _near(float(default_spec.skel_comp_move_scale), 1.0), "Compatibility defaults changed"): return

	var modifier := Modifier.new()
	# 120 cm movement crosses 50 cm but remains below 300 cm.
	var threshold_50 := {"teleport_distance_threshold": 0.50, "teleport_rotation_threshold": 10.0}
	var threshold_300 := {"teleport_distance_threshold": 3.0, "teleport_rotation_threshold": 10.0}
	if not _check(modifier._is_teleported(1.20, 0.0, threshold_50), "120cm movement should exceed 50cm threshold"): return
	if not _check(not modifier._is_teleported(1.20, 0.0, threshold_300), "120cm movement should remain under 300cm threshold"): return
	if not _check(not modifier._is_teleported(1.20, 0.0, {"teleport_distance_threshold": 0.0, "teleport_rotation_threshold": 0.0}), "Zero thresholds must disable both teleport tests"): return
	# 7 degrees is ignored at 0 and 10, detected at 1 degree.
	if not _check(not modifier._is_teleported(0.0, 7.0, {"teleport_distance_threshold": 0.0, "teleport_rotation_threshold": 0.0}), "Zero rotation threshold should disable rotation teleport"): return
	if not _check(modifier._is_teleported(0.0, 7.0, {"teleport_distance_threshold": 0.0, "teleport_rotation_threshold": 1.0}), "7 degree rotation should exceed 1 degree threshold"): return
	if not _check(not modifier._is_teleported(0.0, 7.0, {"teleport_distance_threshold": 0.0, "teleport_rotation_threshold": 10.0}), "7 degree rotation should remain under 10 degree threshold"): return
	print("PASS teleport thresholds: 120cm vs 50/300cm; 7deg vs 0/1/10deg")

	var curve: Array = [0.1, 0.9]
	if not _check(_near(modifier._sample_damping_by_length(curve, 0.0), 0.1)
		and _near(modifier._sample_damping_by_length(curve, 0.25), 0.3)
		and _near(modifier._sample_damping_by_length(curve, 0.5), 0.5)
		and _near(modifier._sample_damping_by_length(curve, 1.0), 0.9), "Uniform damping curve interpolation mismatch"): return
	if not _check(_near(modifier._sample_damping_by_length([], 0.5), 1.0), "Absent damping curve should preserve old damping"): return
	var radius_curve: Array = [{"x": 0.0, "y": 0.444444}, {"x": 0.208776, "y": 0.444444}, {"x": 0.417723, "y": 0.666667}, {"x": 0.626805, "y": 0.888889}, {"x": 1.0, "y": 1.0}]
	var sync_curve: Array = [{"x": 0.0, "y": 0.0}, {"x": 0.5, "y": 1.0}, {"x": 1.0, "y": 1.0}]
	if not _check(_near(modifier._sample_length_curve(radius_curve, 0.1), 0.444444)
		and _near(modifier._sample_length_curve(radius_curve, 0.3132495), 0.5555555)
		and _near(modifier._sample_length_curve(radius_curve, 0.8), 0.9404, 0.001), "Non-uniform radiusByLength interpolation mismatch"): return
	if not _check(_near(modifier._sample_length_curve(sync_curve, 0.0), 0.0)
		and _near(modifier._sample_length_curve(sync_curve, 0.25), 0.5)
		and _near(modifier._sample_length_curve(sync_curve, 0.75), 1.0)
		and _near(modifier._sample_length_curve([], 0.5), 1.0), "syncScaleByLength interpolation/default mismatch"): return
	if not _check(modifier._initial_extra_steps(spec) == 120 and modifier._initial_extra_steps({"initial_extra_steps": 999}) == 600, "initialExtraSteps was not bounded/applied as initialization steps"): return
	var move := Vector3(1.2, -0.4, 0.0)
	var no_move := modifier._scale_component_move(move, {"skel_comp_move_scale": 0.0})
	var half_move := modifier._scale_component_move(move, {"skel_comp_move_scale": 0.5})
	var normal_move := modifier._scale_component_move(move, {"skel_comp_move_scale": 1.0})
	if not _check(no_move.is_zero_approx() and half_move.is_equal_approx(move * 0.5) and normal_move.is_equal_approx(move), "Skeleton component movement scale did not affect world movement"): return
	if not _check(modifier._scale_component_move(move, {}).is_equal_approx(move), "Absent movement scale should preserve prior behavior"): return
	print("PASS damping curve interpolation and skeleton component movement scale")
	modifier.free()
	print("PASS gallery physics modifiers")
	quit(0)
