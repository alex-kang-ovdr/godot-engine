extends SceneTree

const Cloth = preload("../runtime/cloth.gd")
const Lod = preload("../runtime/cloth_lod.gd")

func _initialize() -> void:
	var rest := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.DOWN])
	var mask := PackedFloat32Array([0, 1, 0])
	var expected := PackedVector3Array()
	for keys in [
		["enableDistanceSpring", "distanceSpringMask", "distanceSpringMaxCm", "distanceSpringStiffness"],
		["enableReferencePose", "referencePoseMask", "referencePoseMaxCm", "referencePoseStiffness"],
		["enable_reference_pose", "reference_pose_mask", "reference_pose_max_cm", "reference_pose_stiffness"],
		["enableDistance", "distanceMask", "distanceMaxCm", "distanceStiffness"],
		["enable_distance", "distance_mask", "distance_max_cm", "distance_stiffness"],
		["enableLocalRange", "localRangeMask", "localRangeMaxCm", "localRangeStiffness"],
		["enable_local_range", "local_range_mask", "local_range_max_cm", "local_range_stiffness"],
	]:
		var settings := {"travelCm": PackedFloat32Array([20, 20, 20]), "referencePoseNormalStiffness": 0.0,
			"enableStandard": false, "enableStretch": false, "enableBend": false}
		settings[keys[0]] = true
		settings[keys[1]] = mask
		settings[keys[2]] = 1.0
		settings[keys[3]] = 1.0
		var cloth := Cloth.new()
		if not cloth.configure(rest, PackedInt32Array([0, 1, 2]), PackedFloat32Array([1, 1, 1]), settings):
			fail("configuration", keys)
			return
		var counts: Dictionary = cloth.solver.read_spring_counts()
		if counts.distance_spring != 1 or counts.reference_pose != 1 or counts.distance != counts.reference_pose:
			fail("mask or telemetry", keys)
			return
		var lod := Lod.new()
		if not lod.set_preset(1, {keys[0]: false}) or lod.presets[1].get("enable_reference_pose") != false:
			fail("LOD alias", keys)
			return
		var empty := PackedVector4Array()
		cloth.solver.advance(rest, empty, Transform3D.IDENTITY, Vector3.ZERO, 1.0/60, true)
		var out: PackedVector3Array = cloth.solver.advance(rest, empty, Transform3D.IDENTITY, Vector3(0, 0, 100), 1.0/60, false)
		if out.size() != 3 or (not expected.is_empty() and out != expected):
			fail("solver output", keys)
			return
		expected = out
		if keys[0] == "enableDistanceSpring":
			settings.distanceSpringMask = PackedFloat32Array([1, 1, 0])
		settings.enableReferencePose = true
		settings.referencePoseMask = PackedFloat32Array([1, 1, 0])
		settings.enableDistance = false
		if not cloth.solver.update_settings(settings) or cloth.solver.read_spring_counts().reference_pose != 2:
			fail("canonical precedence", keys)
			return
	print("PASS reference pose aliases, masks, telemetry, LOD and update")
	quit(0)

func fail(reason: String, keys: Array) -> void:
	push_error(reason + " " + str(keys))
	quit(1)
