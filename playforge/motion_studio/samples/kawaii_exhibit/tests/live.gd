extends SceneTree

# Exercise the Godot-managed modifier path, not the manual sample clock.
const Profile := preload("res://addons/motion_studio_kawaii/runtime/kawaii_profile.gd")
const Solver := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")
var count := 0
var tip := Vector3.ZERO

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var rig := Skeleton3D.new()
	root.add_child(rig)
	rig.add_bone("Anchor")
	rig.add_bone("Leaf")
	rig.set_bone_parent(1, 0)
	rig.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3.RIGHT * 0.2))
	rig.reset_bone_poses()
	var profile := Profile.new()
	assert(profile.decode({"schemaVersion": 6, "modifiers": [{
		"id": "a", "rootBone": "Anchor", "stiffness": 0.01, "dummyBoneLength": 0, "warmUpFrames": 8
	}]}))
	var modifier := Solver.new()
	modifier.profile = profile
	rig.add_child(modifier)
	modifier.modification_processed.connect(func():
		tip = rig.get_bone_global_pose(1).origin
		count += 1)
	for i in 12:
		await process_frame
	assert(count > 0 and tip.y < -0.001)
	assert(absf(tip.length() - 0.2) < 0.00001)
	var displacement := tip.y
	assert(profile.tune("a", "alpha", 0.0))
	for i in 3:
		await process_frame
	assert(tip.is_equal_approx(Vector3.RIGHT * 0.2))
	print("PASS engine callbacks=", count, " tip_y_m=", displacement, " alpha zero restored input")
	quit()
