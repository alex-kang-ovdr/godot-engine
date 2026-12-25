extends SceneTree

const Cloth = preload("../runtime/cloth.gd")
const DT := 1.0 / 60.0

func _initialize() -> void:
	if not Cloth.available() or not _run():
		push_error("Shared driver, collision mask, pin, or collision routing mismatch")
		quit(1)
		return
	print("PASS shared animated colliders, inherited and explicit bindings, masks, pins, detach")
	quit(0)

func _run() -> bool:
	var bones := ClassDB.instantiate("EzClothBoneSolver") as RefCounted
	var surface := Cloth.new()
	var other := Cloth.new()
	var rest := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.DOWN, Vector3(1, -1, 0)])
	var cfg := {"particleRadius": 1, "collisionMask": PackedFloat32Array([1, 1, 1, 0]), "subSteps": 1}
	for cloth in [surface, other]:
		if not cloth.configure(rest, Cloth.grid_indices(2, 2), PackedFloat32Array([0, 0, 1, 1]), cfg):
			return false
		cloth.acceleration = Vector3.ZERO
	if not bones.configure(PackedInt32Array([-1]), PackedVector3Array([Vector3.RIGHT]), {
			"colliders": [{"type": "plane", "source": 0}], "stiffness": 1.0}):
		return false
	var shared: RefCounted = bones.get_collision_set()
	if not shared or not other.set_collision_set(shared) or other.get_collision_set() != shared:
		return false
	if not bones.bind_surface(PackedInt32Array([0, 0, 0, 0]), rest):
		return false
	if not bones.advance([Transform3D.IDENTITY], Vector3.ZERO, DT, true).is_empty():
		return false # animated shapes require a valid first pose
	for frame in 3:
		var z := float(frame) * 0.02
		var driver := Transform3D(Basis(Vector3.RIGHT, PI / 2), Vector3(0, 0, z))
		if not bones.set_driver_poses([driver], Transform3D.IDENTITY):
			return false
		var pose: Array = bones.advance([Transform3D.IDENTITY], Vector3.ZERO, DT, frame == 0)
		if pose.size() != 1:
			return false
		var points: PackedVector3Array = surface.solver.advance_from_bones(bones,
				PackedVector4Array(), Transform3D.IDENTITY, Vector3.ZERO, DT, false)
		if not other.step(rest, Transform3D.IDENTITY, [], DT, frame == 0) or points.size() != 4:
			return false
		if frame == 0:
			continue
		var tip: Vector3 = pose[0] * Vector3.RIGHT
		if absf(tip.z - z) > 0.0001:
			return false
		for result in [points, other.points]:
			if absf(result[2].z - z - 0.01) > 0.0001 or not result[0].is_equal_approx(Vector3.ZERO):
				return false
			if result[3].z >= z + 0.0099:
				return false
	if not other.set_collision_set(null) or other.get_collision_set() != null:
		return false
	return bones.get_collision_set() == shared
