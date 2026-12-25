extends RefCounted

# Shared runtime binding for native patch frames and palette output.
var rest := PackedVector3Array()
var parents := PackedInt32Array()
var indices := PackedInt32Array()
var weights := PackedFloat32Array()

var _patches: Array[Dictionary] = []
var _sim_count := 0
var _bone_map: RefCounted

func _begin_patch_layout(sim_count: int) -> bool:
	_sim_count = sim_count
	_patches.clear()
	_bone_map = null
	if not ClassDB.class_exists("EzClothBoneMap"):
		return false
	_bone_map = ClassDB.instantiate("EzClothBoneMap")
	return _bone_map != null

func _patch_frame(patch: Dictionary, points: PackedVector3Array, fallback: Basis) -> Transform3D:
	return _bone_map.patch_frame(patch, points, fallback)

func _finish_patch_layout(twist: bool = false) -> bool:
	return _bone_map != null and _bone_map.configure_patches(_patches, twist)

func append_pose(palette: Array[Transform3D], points: PackedVector3Array) -> void:
	if _bone_map == null or points.size() != _sim_count:
		return
	_bone_map.append_patches(palette, points)
