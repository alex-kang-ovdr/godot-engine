extends SkeletonModifier3D

# Attach to a Skeleton3D, then call configure() once in parent-first order.
# The engine restores the animation pose after its modifier pass.
const LIBRARY := "res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension"

var solver: RefCounted
var acceleration := Vector3.ZERO
var _ids := PackedInt32Array()
var _driver_ids := PackedInt32Array()
var _input: Array[Transform3D] = []
var _drivers: Array[Transform3D] = []
var _version := -1
var _rig_id := 0
var _reset := true

func configure(names: PackedStringArray, local_tips: PackedVector3Array, settings: Dictionary,
		driver_names: PackedStringArray = PackedStringArray()) -> bool:
	var rig := get_skeleton()
	if not rig or names.is_empty() or names.size() != local_tips.size():
		return false
	if not _valid_driver_settings(settings, names.size(), driver_names.size()):
		return false
	if not ClassDB.class_exists("EzClothBoneSolver") and FileAccess.file_exists(LIBRARY):
		GDExtensionManager.load_extension(LIBRARY)
	if not ClassDB.class_exists("EzClothBoneSolver"):
		return false
	var ids := PackedInt32Array()
	var parents := PackedInt32Array()
	for bone_name in names:
		var id := rig.find_bone(bone_name)
		if id < 0 or ids.has(id):
			return false
		ids.append(id)
	for i in ids.size():
		var parent := rig.get_bone_parent(ids[i])
		while parent >= 0 and not ids.has(parent):
			parent = rig.get_bone_parent(parent)
		var index := ids.find(parent)
		if index >= i:
			return false
		parents.append(index)
	var driver_ids := PackedInt32Array()
	for bone_name in driver_names:
		var id := rig.find_bone(bone_name)
		if id < 0:
			return false
		driver_ids.append(id)
	var candidate := ClassDB.instantiate("EzClothBoneSolver") as RefCounted
	if not candidate.configure(parents, local_tips, settings):
		return false
	solver = candidate
	_ids = ids
	_driver_ids = driver_ids
	_input.resize(ids.size())
	_drivers.resize(driver_ids.size())
	_rig_id = rig.get_instance_id()
	_version = rig.get_version()
	_reset = true
	return true

func _valid_driver_settings(settings: Dictionary, joint_count: int, driver_count: int) -> bool:
	var sync_bones: Variant = settings.get("syncBones", [])
	if not sync_bones is Array:
		return false
	for link in sync_bones:
		if not link is Dictionary:
			return false
		var source: Variant = link.get("source")
		var target: Variant = link.get("target")
		if not source is int or source < 0 or source >= driver_count:
			return false
		if not target is int or target < 0 or target >= joint_count:
			return false
	var colliders: Variant = settings.get("colliders", [])
	if not colliders is Array:
		return false
	for collider in colliders:
		if not collider is Dictionary:
			return false
		if collider.has("source"):
			var source: Variant = collider.get("source")
			if not source is int or source < 0 or source >= driver_count:
				return false
	return true

func reset_simulation() -> void:
	_reset = true

func get_collision_set() -> RefCounted:
	if not solver:
		return null
	return solver.get_collision_set()

func _process_modification_with_delta(delta: float) -> void:
	var rig := get_skeleton()
	if not solver or not rig or rig.get_instance_id() != _rig_id or rig.get_version() != _version:
		return
	var world := rig.global_transform
	for i in _ids.size():
		_input[i] = world * rig.get_bone_global_pose(_ids[i])
	if not _driver_ids.is_empty():
		for i in _driver_ids.size():
			_drivers[i] = world * rig.get_bone_global_pose(_driver_ids[i])
		if not solver.set_driver_poses(_drivers, world):
			_reset = true
			return
	var result: Array = solver.advance(_input, acceleration, delta, _reset)
	_reset = result.size() != _ids.size()
	if _reset:
		return
	var inverse := world.affine_inverse()
	for i in _ids.size():
		rig.set_bone_global_pose(_ids[i], inverse * result[i])

\n