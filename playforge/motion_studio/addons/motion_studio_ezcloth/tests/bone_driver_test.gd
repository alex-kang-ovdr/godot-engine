extends SceneTree

const Modifier = preload("../runtime/bone_modifier.gd")
const LIBRARY := "res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension"

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if not ClassDB.class_exists("EzClothBoneSolver"):
		GDExtensionManager.load_extension(LIBRARY)
	if not ClassDB.class_exists("EzClothBoneSolver"):
		push_error("Missing EzClothBoneSolver native extension")
		quit(1)
		return
	var rig := Skeleton3D.new()
	root.add_child(rig)
	rig.add_bone("root")
	rig.add_bone("shoulder")
	rig.set_bone_parent(1, 0)
	rig.set_bone_pose_position(0, Vector3.ZERO)
	rig.set_bone_pose_position(1, Vector3(0, 1, 0))
	var settings := {
		"targetFramerate": 60.0,
		"damping": 0.0,
		"stiffness": 1.0,
		"angularLimit": 180.0,
		"alpha": 1.0,
		"teleportDistance": 0.0,
		"teleportRotation": 0.0,
		"syncBones": [{"source": 0, "target": 0, "scale": Vector3(0, 0.25, 0)}],
		"colliders": [{
			"type": "sphere",
			"source": 0,
			"transform": Transform3D(Basis.IDENTITY, Vector3(10, 0, 0)),
			"radius": 0.05,
		}],
	}
	var invalid := Modifier.new()
	rig.add_child(invalid)
	if invalid.configure(PackedStringArray(["root"]), PackedVector3Array([Vector3.UP]), settings):
		push_error("Accepted a syncBones source without an external driver")
		quit(1)
		return
	if invalid.configure(PackedStringArray(["root"]), PackedVector3Array([Vector3.UP]), settings, PackedStringArray(["missing"])):
		push_error("Accepted an unresolved external driver bone name")
		quit(1)
		return
	var bad_target := settings.duplicate(true)
	bad_target.syncBones = [{"source": 0, "target": 1, "scale": Vector3(0, 0.25, 0)}]
	if invalid.configure(PackedStringArray(["root"]), PackedVector3Array([Vector3.UP]), bad_target, PackedStringArray(["shoulder"])):
		push_error("Accepted a syncBones target outside the simulated joint set")
		quit(1)
		return
	var bad_collider := settings.duplicate(true)
	bad_collider.colliders[0].source = 1
	if invalid.configure(PackedStringArray(["root"]), PackedVector3Array([Vector3.UP]), bad_collider, PackedStringArray(["shoulder"])):
		push_error("Accepted a collider source outside the external driver array")
		quit(1)
		return
	var modifier := Modifier.new()
	rig.add_child(modifier)
	if not modifier.configure(PackedStringArray(["root"]), PackedVector3Array([Vector3.UP]), settings, PackedStringArray(["shoulder"])):
		push_error("Could not configure a separate external shoulder driver")
		quit(1)
		return
	if modifier.get_collision_set() == null:
		push_error("Source-attached collider set was not created")
		quit(1)
		return
	modifier._process_modification_with_delta(1.0 / 60.0)
	modifier.reset_simulation()
	rig.global_position += Vector3(4, 0, 0)
	modifier._process_modification_with_delta(1.0 / 60.0)
	if not _close(rig.get_bone_pose_position(0), Vector3.ZERO, 0.0001):
		push_error("Skeleton root motion leaked into the target root pose")
		quit(1)
		return
	rig.set_bone_pose_position(1, Vector3(0, 1, 0))
	modifier.reset_simulation()
	modifier._process_modification_with_delta(1.0 / 60.0)
	rig.set_bone_pose_position(1, Vector3(0, 1.02, 0))
	modifier._process_modification_with_delta(1.0 / 60.0)
	var target_shift := rig.get_bone_pose_position(0)
	if not _close(target_shift, Vector3(0, 0.005, 0), 0.0002):
		push_error("Two centimeter external shoulder motion did not map to a five millimeter target root shift: %s" % target_shift)
		quit(1)
		return
	print("PASS external driver validation, root-motion isolation, scaled sync, and source-attached collision updates")
	quit(0)

func _close(a: Vector3, b: Vector3, tolerance: float) -> bool:
	return a.distance_to(b) <= tolerance
