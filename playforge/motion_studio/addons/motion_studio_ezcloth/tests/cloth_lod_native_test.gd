extends SceneTree

const Cloth = preload("../runtime/cloth.gd")

func _initialize() -> void:
	if not Cloth.available():
		push_error("Missing EzClothSolver native extension")
		quit(1)
		return
	if not _lod_contact_modes() or not _lod_settings_restore() or not _collision_set_types_and_masks() or not _triangle_contact():
		quit(1)
		return
	print("PASS native cloth collision LOD modes, settings, collider masks, and triangle contact")
	quit(0)

func _check(ok: bool, message: String) -> bool:
	if not ok:
		push_error(message)
	return ok

func _vertices() -> PackedVector3Array:
	return PackedVector3Array([Vector3(-0.12, 0.12, 0), Vector3(0.12, 0.12, 0), Vector3(0, -0.18, 0)])

func _configured(settings: Dictionary = {}) -> RefCounted:
	var cloth := Cloth.new()
	var cfg := {"targetFramerate": 60, "subSteps": 1, "particleRadius": 0.0, "simulationMethod": 0}
	for key in settings:
		cfg[key] = settings[key]
	if not cloth.configure(_vertices(), PackedInt32Array([0, 1, 2]), PackedFloat32Array([1, 1, 1]), cfg):
		return null
	return cloth

func _step(cloth: RefCounted, targets: PackedVector3Array, caps: Array = []) -> bool:
	return cloth.step(targets, Transform3D.IDENTITY, caps, 1.0 / 60.0, false)

func _capsule(radius: float = 0.3) -> Array:
	return [[Vector3.ZERO, Vector3.ZERO, radius, radius]]

func _lod_contact_modes() -> bool:
	var cloth := _configured()
	if not _check(cloth != null, "could not configure contact-mode cloth"):
		return false
	var solver: Object = cloth.solver
	solver.set_collision_measurement(true)
	var targets := _vertices()
	if not _step(cloth, targets):
		return _check(false, "contact-mode reset step failed")
	var modes := [64, 32, 16, "simple"]
	for level in 4:
		if not _check(solver.set_collision_lod(level), "rejected collision LOD %d" % level):
			return false
		if not _step(cloth, targets, _capsule()):
			return _check(false, "collision step failed at mode %s" % str(modes[level]))
		var stats: Dictionary = solver.get_collision_stats()
		if not _check(int(stats.level) == level, "wrong collision mode reported for LOD %d" % level):
			return false
		if not _check(int(stats.samples) > 0 and int(stats.contacts) > 0, "no measured contacts for %s mode" % str(modes[level])):
			return false
	if not _check(solver.set_collision_lod(4), "could not set collision OFF"):
		return false
	if not _step(cloth, targets, _capsule()):
		return _check(false, "collision OFF step failed")
	var off: Dictionary = solver.get_collision_stats()
	return _check(int(off.level) == 4 and int(off.contacts) == 0, "collision OFF still generated contacts")

func _lod_settings_restore() -> bool:
	var cloth := _configured({"targetFramerate": 60, "subSteps": 2})
	if not _check(cloth != null, "could not configure LOD settings cloth"):
		return false
	var solver: Object = cloth.solver
	var baseline: Dictionary = solver.get_collision_stats()
	if not _check(int(baseline.hz) == 60 and int(baseline.sub_steps) == 2, "unexpected native baseline Hz/substeps"):
		return false
	if not _check(solver.set_lod_settings({"target_framerate": 30, "sub_steps": 1, "iterations": 5, "enable_bend": false}), "LOD settings rejected"):
		return false
	var lowered: Dictionary = solver.get_collision_stats()
	if not _check(int(lowered.hz) == 30 and int(lowered.sub_steps) == 1 and int(lowered.iterations) == 5, "LOD Hz/substeps/iterations were not applied"):
		return false
	if not _check(solver.set_lod_settings({}), "empty settings failed to restore baseline"):
		return false
	var restored: Dictionary = solver.get_collision_stats()
	if not _check(int(restored.hz) == 60 and int(restored.sub_steps) == 2, "empty settings did not restore baseline"):
		return false
	if not _check(solver.set_collision_lod(-1), "legacy collision mode rejected"):
		return false
	return _check(int(solver.get_collision_stats().level) == -1, "legacy collision mode not reported")

func _collision_set_types_and_masks() -> bool:
	if not ClassDB.class_exists("EzClothCollisionSet"):
		return _check(false, "EzClothCollisionSet class is missing")
	var shared: Object = ClassDB.instantiate("EzClothCollisionSet")
	var cube := PackedVector3Array()
	for x in [-0.2, 0.2]:
		for y in [-0.2, 0.2]:
			for z in [-0.2, 0.2]:
				cube.append(Vector3(x, y, z))
	var poses: Array[Transform3D] = [Transform3D.IDENTITY]
	var generated := Cloth.ClothLod.skin_hulls(cube, PackedInt32Array([0,0,0,0,0,0,0,0]),
		PackedFloat32Array([1,1,1,1,1,1,1,1]), poses, PackedInt32Array([0]))
	if not _check(generated.size() == 3 and generated[0].planes == 64 and generated[2].lod_mask == 4
			and shared.configure(generated) and shared.set_driver_poses(poses), "skin hull bake failed"):
		return false
	var colliders := [
		{"type": "hull", "points": cube, "planes": 16, "lod_mask": 1},
		{"type": "hull", "points": cube, "planes": 32, "lod_mask": 2},
		{"type": "hull", "points": cube, "planes": 64, "lod_mask": 4},
		{"type": "plane", "transform": Transform3D.IDENTITY, "lod_mask": 8}
	]
	if not _check(shared.configure(colliders), "hull points/planes/LOD masks failed to configure"):
		return false
	var cloth := _configured()
	if not _check(cloth != null and cloth.set_collision_set(shared), "shared collision set type was not accepted"):
		return false
	var targets := PackedVector3Array([Vector3.ZERO, Vector3(0.15, 0, 0), Vector3(0, 0.15, 0)])
	if not _step(cloth, targets):
		return _check(false, "shared hull set reset failed")
	for level in 4:
		cloth.solver.set_collision_lod(level)
		if not _step(cloth, targets):
			return _check(false, "shared collider set failed at mask level %d" % level)
		var stats: Dictionary = cloth.solver.get_collision_stats()
		if not _check(int(stats.level) == level, "shared collider mask level was not applied"):
			return false
	return _check(cloth.get_collision_set() == shared, "shared collision set handle changed")

func _triangle_contact() -> bool:
	var cloth := _configured()
	if not _check(cloth != null, "could not configure triangle-contact cloth"):
		return false
	var solver: Object = cloth.solver
	solver.set_collision_measurement(true)
	solver.set_collision_lod(3)
	solver.set_triangle_contact(false)
	var targets := _vertices()
	if not _step(cloth, targets):
		return _check(false, "triangle-contact reset failed")
	if not _step(cloth, targets, _capsule(0.1)):
		return _check(false, "triangle-contact baseline step failed")
	var vertex_stats: Dictionary = solver.get_collision_stats()
	solver.set_triangle_contact(true)
	if not _step(cloth, targets, _capsule(0.1)):
		return _check(false, "triangle-centroid step failed")
	var triangle_stats: Dictionary = solver.get_collision_stats()
	if not _check(int(triangle_stats.samples) == 4, "measured samples did not include the three vertices and triangle centroid"):
		return false
	return _check(int(vertex_stats.contacts) == 0 and int(triangle_stats.contacts) > 0, "triangle centroid did not generate a contact independently of vertices")
