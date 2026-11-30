@tool
class_name ClothCollider3D
extends Node3D

enum ShapeType {
	SPHERE = 0,
	TAPERED_CAPSULE = 1,
	PLANE = 2,
}

@export var shape_type: ShapeType = ShapeType.TAPERED_CAPSULE
@export var bone_name: String = ""
@export var local_p0: Vector3 = Vector3.ZERO
@export var local_p1: Vector3 = Vector3(0.0, -0.4, 0.0)
@export var radius_0: float = 0.11
@export var radius_1: float = 0.075
@export var inside: bool = false
@export_range(-1.0, 1.0) var friction: float = -1.0 # < 0 uses cloth profile contact_friction; 0..1 overrides.


func to_descriptor(skeleton: Skeleton3D) -> Dictionary:
	var bone_idx: int = -1
	if skeleton != null and not bone_name.is_empty():
		bone_idx = skeleton.find_bone(bone_name)

	var p0: Vector3 = local_p0
	var p1: Vector3 = local_p1
	if bone_idx < 0:
		# World-space collider derived from Node3D transform.
		p0 = global_transform * local_p0
		if shape_type == ShapeType.PLANE:
			p1 = (global_transform.basis * local_p1).normalized()
		else:
			p1 = global_transform * local_p1

	return {
		"type": int(shape_type),
		"p0": p0,
		"p1": p1,
		"r0": radius_0,
		"r1": radius_1,
		"inside": inside,
		"bone_index": bone_idx,
		"friction": friction,
	}
