extends SceneTree

const Binding = preload("../runtime/binding.gd")

func _initialize() -> void:
	if not _check_bindings():
		quit(1)
		return
	print("PASS ezCloth graph, limits, skin and chain poses")
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and not _check_archive(args[0]):
		quit(1)
		return
	quit(0)

func _check_bindings() -> bool:
	var entry := {"type": "EzCloth.StaticMesh", "version": 1, "cloth": {}, "extra": "preserved"}
	var graph := {"modifiers": {"ok": entry, "off": entry.merged({"enabled": false}),
			"future": entry.merged({"version": 2}, true), "invalid": null}}
	assert(Binding.modifiers(graph) == [entry])
	assert(Binding.modifiers({}).is_empty())
	var cloth := {"limits": [
		{"type": "Sphere", "radius": 5, "offsetLocation": {"x": 15, "y": 25, "z": 35}},
		{"type": "TaperedCapsule", "drivingBone": "Head", "radius0": 12, "radius1": 6, "length": 50},
		{"type": "Capsule", "radius": 10, "length": 100, "offsetRotation": {"pitch": -90}},
		{"type": "Sphere", "drivingBone": "Missing", "radius": 9},
		{"type": "Sphere", "radius": -5}, {"type": "Capsule", "length": 1, "radius": NAN},
		{"type": "Sphere", "radius": 5, "offsetLocation": {"x": "invalid"}}]}
	var head := Transform3D(Basis(Vector3.RIGHT, PI / 2), Vector3.UP)
	var shapes := Binding.colliders(cloth, {"Head": head})
	assert(shapes.size() == 3)
	assert(shapes[0][0].is_equal_approx(Vector3(0.15, 0.35, 0.25)) and shapes[0][0] == shapes[0][1])
	var axis := Binding._axis({"pitch": -90, "yaw": 90})
	assert(axis.is_equal_approx(Vector3.BACK))
	assert(shapes[1][0].is_equal_approx(Vector3(0, 1, -0.25)))
	assert(shapes[1][1].is_equal_approx(Vector3(0, 1, 0.25)))
	assert(is_equal_approx(shapes[1][2], 0.06) and is_equal_approx(shapes[1][3], 0.12))
	assert(shapes[2][1].is_equal_approx(Vector3(0.5, 0, 0)))
	var vertices := PackedVector3Array([Vector3.UP, Vector3.LEFT])
	var joints := PackedInt32Array([0, 1, 1, -1])
	var weights := PackedFloat32Array([0.75, 0.25, 1, 0])
	var matrices: Array[Transform3D] = [Transform3D.IDENTITY, head]
	var skinned := Binding.skin(vertices, joints, weights, matrices)
	assert(skinned[0].is_equal_approx(Vector3(0, 1, 0.25)))
	assert(skinned[1].is_equal_approx(Vector3(-1, 1, 0)))
	weights[3] = 0.5
	assert(Binding.skin(vertices, joints, weights, matrices).is_empty())
	var rest := PackedVector3Array()
	var bent := PackedVector3Array()
	for row in 3:
		for side in [-1, 1]:
			rest.append(Vector3(side, -row, 0))
			bent.append(Vector3(row, 0, side))
	var swings := Binding.chain_rotations(rest, bent, 2, 45)
	assert(swings.size() == 2 and is_equal_approx(swings[0].get_angle(), PI / 4))
	var animated: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D(Basis.IDENTITY, Vector3.DOWN)]
	var poses := Binding.chain_poses(animated, rest, bent, 2, 0)
	assert(poses[0].origin == Vector3.ZERO and poses[1].origin.is_equal_approx(Vector3.RIGHT))
	assert((poses[0].basis * Vector3.DOWN).is_equal_approx(Vector3.RIGHT))
	assert(Binding.chain_poses(animated, rest, bent, 2, 0, 0) == animated)
	assert(Binding.chain_rotations(rest, bent, 0, 90).is_empty())
	assert((Binding.chain_rotations(vertices, vertices, 1, 90)[0]).is_equal_approx(Quaternion.IDENTITY))
	var reversed := PackedVector3Array([Vector3.ZERO, Vector3.UP])
	var forward := PackedVector3Array([Vector3.ZERO, Vector3.DOWN])
	assert((Binding.chain_rotations(forward, reversed, 1, 0)[0] * Vector3.DOWN).is_equal_approx(Vector3.UP))
	return true

# Optional 03-Demo-Maps-Graphs-Lua.zip, read in place without unpacking assets.
func _check_archive(path: String) -> bool:
	var zip := ZIPReader.new()
	assert(zip.open(path) == OK)
	var graphs := 0
	var profiles := 0
	var mapped := 0
	var limits := 0
	for file in zip.get_files():
		if not file.contains("/TEN_") or not file.ends_with("/graph.modifiers.json"):
			continue
		var graph: Dictionary = JSON.parse_string(zip.read_file(file).get_string_from_utf8())
		graphs += 1
		for entry in Binding.modifiers(graph):
			profiles += 1
			if entry.cloth.get("mapToBones", false):
				mapped += 1
			var bones := {}
			for shape in entry.cloth.limits:
				bones[shape.drivingBone] = Transform3D.IDENTITY
			var capsules := Binding.colliders(entry.cloth, bones)
			assert(capsules.size() == entry.cloth.limits.size())
			limits += capsules.size()
	zip.close()
	assert([graphs, profiles, mapped, limits] == [15, 26, 9, 146])
	print("PASS TEN graphs=%d profiles=%d mapped=%d limits=%d" % [graphs, profiles, mapped, limits])
	return true
