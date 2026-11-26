@tool
class_name ClothModifier3D
extends SkeletonModifier3D

enum TeleportMode {
	RESET = 0,
	KEEP = 1,
}

enum SimState {
	SIMULATE = 0,
	SKIN_ONLY = 1,
}

## Array of PackedStringArray or PackedInt32Array defining each cloth bone chain (root -> tip).
@export var chain_bone_names: Array = []
@export var wrap_loop: bool = false
@export var end_bone_length: float = 0.14

@export_group("Solver")
@export var substeps: int = 2
@export var iterations: int = 5
@export var gravity: float = 9.8
@export var gravity_dir: Vector3 = Vector3(0.0, -1.0, 0.0)
@export var damping: float = 3.2
@export var particle_radius: float = 0.025

@export_group("Constraints")
@export_range(0.0, 1.0) var structural_stiffness: float = 1.0
@export_range(0.0, 1.0) var lateral_stiffness: float = 0.92
@export_range(0.0, 1.0) var shear_stiffness: float = 0.65
@export_range(0.0, 1.0) var bend_stiffness: float = 0.35
@export_range(0.0, 1.0) var pose_stiffness: float = 0.12
@export var lra_max_ratio: float = 1.03

@export_group("Backstop & Limits")
@export var enable_backstop: bool = true
@export var backstop_distance: float = 0.02
@export var backstop_radius: float = 0.35
@export var max_distance: float = 0.0
@export var cone_angle_deg: float = 0.0
@export var edge_collision: bool = true

@export_group("Inertia & Teleport")
@export_range(0.0, 1.0) var world_inertia: float = 0.85
@export var max_move_speed: float = 12.0
@export var max_rot_speed_deg: float = 720.0
@export var teleport_distance: float = 1.5
@export var teleport_angle_deg: float = 75.0
@export var teleport_mode: TeleportMode = TeleportMode.RESET
@export var anchor_node_path: NodePath = NodePath("")

@export_group("Culling & State")
@export var sim_state: SimState = SimState.SIMULATE
@export var cull_distance: float = 35.0
@export var enable_camera_culling: bool = true
@export var managed_externally: bool = false

var _cloth_world: Object = null
var _instance_id: int = -1
var _last_stats: Dictionary = {}


static func is_native_available() -> bool:
	return ClassDB.class_exists(&"PlayForgeClothWorld")


func _exit_tree() -> void:
	_unregister()


func _unregister() -> void:
	if _cloth_world != null and _instance_id >= 0:
		_cloth_world.call("remove_bone_cloth", _instance_id)
	_instance_id = -1


func get_cloth_world() -> Object:
	return _cloth_world


func get_instance_id_cloth() -> int:
	return _instance_id


func get_last_stats() -> Dictionary:
	return _last_stats


func set_shared_world(p_world: Object) -> void:
	if _cloth_world == p_world:
		return
	_unregister()
	_cloth_world = p_world
	rebuild()


func build_config_dict() -> Dictionary:
	return {
		"substeps": substeps,
		"iterations": iterations,
		"gravity": gravity,
		"gravity_dir": gravity_dir,
		"damping": damping,
		"particle_radius": particle_radius,
		"structural_stiffness": structural_stiffness,
		"lateral_stiffness": lateral_stiffness,
		"shear_stiffness": shear_stiffness,
		"bend_stiffness": bend_stiffness,
		"pose_stiffness": pose_stiffness,
		"lra_max_ratio": lra_max_ratio,
		"enable_backstop": enable_backstop,
		"backstop_distance": backstop_distance,
		"backstop_radius": backstop_radius,
		"max_distance": max_distance,
		"cone_angle_deg": cone_angle_deg,
		"edge_collision": edge_collision,
		"world_inertia": world_inertia,
		"max_move_speed": max_move_speed,
		"max_rot_speed_deg": max_rot_speed_deg,
		"teleport_distance": teleport_distance,
		"teleport_angle_deg": teleport_angle_deg,
		"teleport_mode": int(teleport_mode),
		"wrap_loop": wrap_loop,
		"end_bone_length": end_bone_length,
		"cull_distance": cull_distance,
	}


func rebuild() -> bool:
	_unregister()
	if not is_native_available():
		return false
	var sk: Skeleton3D = get_skeleton()
	if sk == null or chain_bone_names.is_empty():
		return false
	if _cloth_world == null:
		_cloth_world = ClassDB.instantiate(&"PlayForgeClothWorld")
	var chain_indices: Array = []
	for ch in chain_bone_names:
		var ids := PackedInt32Array()
		if ch is PackedInt32Array:
			ids = ch
		else:
			for entry in ch:
				var idx: int = int(entry) if entry is int else sk.find_bone(String(entry))
				if idx >= 0:
					ids.append(idx)
		if not ids.is_empty():
			chain_indices.append(ids)
	if chain_indices.is_empty():
		return false

	_instance_id = int(_cloth_world.call("create_bone_cloth", sk, chain_indices, build_config_dict()))
	if _instance_id < 0:
		return false
	_cloth_world.call("set_instance_state", _instance_id, int(sim_state))
	sync_colliders()
	return true


func sync_colliders() -> void:
	if _cloth_world == null or _instance_id < 0:
		return
	var sk: Skeleton3D = get_skeleton()
	var descriptors: Array = []
	for child in get_children():
		if child is ClothCollider3D:
			descriptors.append((child as ClothCollider3D).to_descriptor(sk))
	_cloth_world.call("set_instance_colliders", _instance_id, descriptors)


func reset_cloth() -> void:
	if _cloth_world == null or _instance_id < 0:
		return
	var sk: Skeleton3D = get_skeleton()
	var anchor_info := _resolve_anchor()
	_cloth_world.call("reset_instance", _instance_id, sk, anchor_info["transform"], anchor_info["has_anchor"])


func save_cloth_state() -> PackedByteArray:
	if _cloth_world == null or _instance_id < 0:
		return PackedByteArray()
	return _cloth_world.call("save_instance_state", _instance_id)


func restore_cloth_state(p_bytes: PackedByteArray) -> bool:
	if _cloth_world == null or _instance_id < 0:
		return false
	return bool(_cloth_world.call("restore_instance_state", _instance_id, p_bytes))


func get_diagnostics() -> Dictionary:
	if _cloth_world == null or _instance_id < 0:
		return {"ok": false}
	return _cloth_world.call("get_instance_diagnostics", _instance_id)


func get_particle_positions() -> PackedVector3Array:
	if _cloth_world == null or _instance_id < 0:
		return PackedVector3Array()
	return _cloth_world.call("get_instance_particle_positions", _instance_id)


func _resolve_anchor() -> Dictionary:
	if not anchor_node_path.is_empty():
		var nd: Node = get_node_or_null(anchor_node_path)
		if nd is Node3D:
			return {"has_anchor": true, "transform": (nd as Node3D).global_transform}
	return {"has_anchor": false, "transform": Transform3D.IDENTITY}


func _is_culled_by_camera(sk: Skeleton3D) -> bool:
	if not enable_camera_culling or Engine.is_editor_hint():
		return false
	var vp: Viewport = get_viewport()
	if vp == null:
		return false
	var cam: Camera3D = vp.get_camera_3d()
	if cam == null:
		return false
	var dist: float = cam.global_position.distance_to(sk.global_position)
	if cull_distance > 0.0 and dist > cull_distance:
		return true
	if dist > 2.5 and not cam.is_position_in_frustum(sk.global_position + Vector3(0.0, 0.9, 0.0)):
		return true
	return false


func _process_modification_with_delta(p_delta: float) -> void:
	if managed_externally:
		return
	var sk: Skeleton3D = get_skeleton()
	if sk == null:
		return
	if _instance_id < 0:
		if not rebuild():
			return
	_cloth_world.call("set_instance_state", _instance_id, int(sim_state))
	sync_colliders()
	var anchor_info := _resolve_anchor()
	var culled: bool = _is_culled_by_camera(sk)
	_last_stats = _cloth_world.call(
		"step_instance",
		_instance_id,
		p_delta,
		sk,
		anchor_info["transform"],
		anchor_info["has_anchor"],
		culled
	)
