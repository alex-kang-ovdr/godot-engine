@tool
class_name YebisVolume3D
extends Node3D

## Spatial Post-Process Volume with Priority, Box/Sphere bounds, and smooth Blend Distance (UE/Unity Volume style).

enum ShapeType {
	BOX = 0,
	SPHERE = 1,
}

@export var enabled: bool = true
@export var is_global: bool = false
@export var priority: int = 0
@export var shape: ShapeType = ShapeType.BOX
@export var box_extents: Vector3 = Vector3(5.0, 3.0, 5.0)
@export_range(0.1, 200.0, 0.1) var sphere_radius: float = 6.0
@export_range(0.0, 50.0, 0.1) var blend_distance: float = 2.0
@export_range(0.0, 1.0, 0.01) var weight: float = 1.0
@export var profile: YebisProfile


func _enter_tree() -> void:
	add_to_group(&"yebis_volumes")


func compute_blend_weight(world_pos: Vector3) -> float:
	if not enabled or profile == null or weight <= 0.0:
		return 0.0
	if is_global:
		return weight

	var local_pos := to_local(world_pos) if is_inside_tree() else (transform.affine_inverse() * world_pos)
	var dist := 0.0
	if shape == ShapeType.BOX:
		var q := local_pos.abs() - box_extents
		var outside := Vector3(maxf(q.x, 0.0), maxf(q.y, 0.0), maxf(q.z, 0.0)).length()
		dist = outside
	else:
		dist = maxf(local_pos.length() - sphere_radius, 0.0)

	if dist <= 0.0:
		return weight
	if blend_distance <= 0.0001 or dist >= blend_distance:
		return 0.0
	var t := 1.0 - (dist / blend_distance)
	return weight * (t * t * (3.0 - 2.0 * t))


static func evaluate_volumes(volumes: Array, camera_world_pos: Vector3, base_profile: YebisProfile) -> YebisProfile:
	var active: Array[Dictionary] = []
	for v in volumes:
		if v is YebisVolume3D:
			var w: float = v.compute_blend_weight(camera_world_pos)
			if w > 0.001 and v.profile != null:
				active.append({ "priority": v.priority, "weight": w, "profile": v.profile })

	if active.is_empty():
		return base_profile

	active.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["priority"]) < int(b["priority"])
	)

	var result: YebisProfile = base_profile.clone_profile() if base_profile != null else active[0]["profile"].clone_profile()
	for entry in active:
		result = YebisProfile.lerp_profile(result, entry["profile"], float(entry["weight"]))
	return result
