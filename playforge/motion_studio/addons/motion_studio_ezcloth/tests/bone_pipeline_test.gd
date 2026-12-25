extends SceneTree

const Modifier = preload("../runtime/bone_modifier.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var rig := Skeleton3D.new()
	root.add_child(rig)
	rig.global_transform = Transform3D(Basis(Vector3.UP, 0.3), Vector3(2, 1, 0))
	rig.add_bone("anchor")
	rig.add_bone("tip")
	rig.set_bone_parent(1, 0)
	rig.set_bone_pose_position(1, Vector3.DOWN)
	var modifier := Modifier.new()
	rig.add_child(modifier)
	var tips := PackedVector3Array([Vector3.DOWN, Vector3.DOWN])
	if modifier.configure(["tip", "anchor"], tips, {}) or not modifier.configure(["anchor", "tip"], tips, {}):
		push_error("Bone ordering or modifier setup failed")
		quit(1)
		return
	modifier.acceleration = Vector3(80, 0, 0)
	modifier._process_modification_with_delta(1.0 / 60)
	modifier._process_modification_with_delta(1.0 / 60)
	var head := rig.get_bone_global_pose(0)
	if head.basis.is_equal_approx(Basis.IDENTITY) or not (head * Vector3.DOWN).is_equal_approx(rig.get_bone_global_pose(1).origin):
		push_error("World-to-skeleton conversion failed")
		quit(1)
		return
	if not _test_surface(modifier.solver):
		push_error("Bone-driven surface reset or binding failed")
		quit(1)
		return
	print("PASS EzCloth skeleton pose, surface binding, independent acceleration and teleport reset")
	quit(0)

func _test_surface(bones: RefCounted) -> bool:
	var rest := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.DOWN])
	if bones.bind_surface(PackedInt32Array([0, 0, 2]), rest):
		return false
	if not bones.bind_surface(PackedInt32Array([0, 0, 0]), rest):
		return false
	var cloth := ClassDB.instantiate("EzClothSolver") as RefCounted
	if not cloth.configure(rest, PackedInt32Array([0, 2, 1]), PackedFloat32Array([0, 0, 1]), {}):
		return false
	var dt := 1.0 / 60
	var caps := PackedVector4Array()
	var force := Vector3(0, 0, 10)
	for frame in 4:
		var pose := Transform3D.IDENTITY
		if frame == 3:
			pose.origin.x = 5.0
		var animated := [pose, pose.translated(Vector3.DOWN)]
		if bones.advance(animated, Vector3.ZERO, dt, frame == 0).size() != 2:
			return false
		var points: PackedVector3Array = cloth.advance_from_bones(bones, caps, pose, force, dt, false)
		var targets: PackedVector3Array = bones.surface_targets()
		if points.size() != 3 or targets.size() != 3 or not points[0].is_equal_approx(pose.origin):
			return false
		if frame == 2 and points[2].is_equal_approx(targets[2]):
			return false
		if frame == 3 and not points[2].is_equal_approx(targets[2]):
			return false
	return true
