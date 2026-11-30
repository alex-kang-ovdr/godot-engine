@tool
class_name MeshClothModifier3D
extends SkeletonModifier3D

enum TeleportMode {
	RESET = 0,
	KEEP = 1,
}

enum SimState {
	SIMULATE = 0,
	SKIN_ONLY = 1,
}

@export var target_mesh_path: NodePath = NodePath("")
@export var surface_index: int = 0
@export var cloth_data: ClothData = null

@export_group("Proxy Reduction")
@export var reduction_cell_size: float = 0.045

@export_group("Solver")
@export var substeps: int = 2
@export var iterations: int = 5
@export var gravity: float = 9.8
@export var gravity_dir: Vector3 = Vector3(0.0, -1.0, 0.0)
@export var damping: float = 3.0
@export var particle_radius: float = 0.015

@export_group("Constraints")
@export_range(0.0, 1.0) var stretch_stiffness: float = 0.98
@export_range(0.0, 1.0) var bend_stiffness: float = 0.55
@export_range(0.0, 1.0) var pose_stiffness: float = 0.04
@export var lra_max_ratio: float = 1.03
@export var use_geodesic_lra: bool = true

@export_group("Backstop & Collision")
@export var enable_backstop: bool = true
@export var backstop_distance: float = 0.015
@export var backstop_radius: float = 0.35
@export var max_distance: float = 0.0
@export var edge_collision: bool = true

@export_group("Inertia & Teleport")
@export_range(0.0, 1.0) var world_inertia: float = 0.85
@export var max_move_speed: float = 12.0
@export var max_rot_speed_deg: float = 720.0
@export var teleport_distance: float = 1.5
@export var teleport_angle_deg: float = 75.0
@export var teleport_mode: TeleportMode = TeleportMode.RESET
@export var anchor_node_path: NodePath = NodePath("")

@export_group("Culling & LOD State")
@export var sim_state: SimState = SimState.SIMULATE
@export var cull_distance: float = 35.0
@export var enable_camera_culling: bool = true
@export var managed_externally: bool = false

var _cloth_world: Object = null
var _instance_id: int = -1
var _last_stats: Dictionary = {}

var _target_mi: MeshInstance3D = null
var _original_mesh: Mesh = null
var _original_skin: Skin = null
var _dynamic_mesh: ArrayMesh = null
var _cached_surface_arrays: Array = []
var _is_using_dynamic_mesh: bool = false


static func is_native_available() -> bool:
	return ClassDB.class_exists(&"PlayForgeClothWorld")


func _exit_tree() -> void:
	_unregister()


func _unregister() -> void:
	if _cloth_world != null and _instance_id >= 0:
		_cloth_world.call("remove_mesh_cloth", _instance_id)
	_instance_id = -1
	_restore_original_mesh()


func get_cloth_world() -> Object:
	return _cloth_world


func get_mesh_instance_id_cloth() -> int:
	return _instance_id


func get_target_mesh_instance() -> MeshInstance3D:
	if _target_mi != null and is_instance_valid(_target_mi):
		return _target_mi
	if not target_mesh_path.is_empty():
		var nd: Node = get_node_or_null(target_mesh_path)
		if nd is MeshInstance3D:
			_target_mi = nd as MeshInstance3D
			return _target_mi
	return null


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
		"stretch_stiffness": stretch_stiffness,
		"bend_stiffness": bend_stiffness,
		"pose_stiffness": pose_stiffness,
		"lra_max_ratio": lra_max_ratio,
		"use_geodesic_lra": use_geodesic_lra,
		"enable_backstop": enable_backstop,
		"backstop_distance": backstop_distance,
		"backstop_radius": backstop_radius,
		"max_distance": max_distance,
		"edge_collision": edge_collision,
		"world_inertia": world_inertia,
		"max_move_speed": max_move_speed,
		"max_rot_speed_deg": max_rot_speed_deg,
		"teleport_distance": teleport_distance,
		"teleport_angle_deg": teleport_angle_deg,
		"teleport_mode": int(teleport_mode),
		"reduction_cell_size": reduction_cell_size,
		"cull_distance": cull_distance,
	}


func _prepare_dynamic_mesh(p_mi: MeshInstance3D) -> bool:
	if p_mi == null or p_mi.mesh == null:
		return false
	if _original_mesh == null:
		_original_mesh = p_mi.mesh
		_original_skin = p_mi.skin

	if surface_index < 0 or surface_index >= _original_mesh.get_surface_count():
		return false

	_cached_surface_arrays = _original_mesh.surface_get_arrays(surface_index)
	var dyn := ArrayMesh.new()
	for s in range(_original_mesh.get_surface_count()):
		var arr: Array = _original_mesh.surface_get_arrays(s)
		var blends: Array = _original_mesh.surface_get_blend_shape_arrays(s)
		var fmt: int = _original_mesh.surface_get_format(s)
		if s == surface_index:
			fmt |= Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE
			fmt &= ~Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
		dyn.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, blends, {}, fmt)
		var mat: Material = _original_mesh.surface_get_material(s)
		if mat != null:
			dyn.surface_set_material(s, mat)
	_dynamic_mesh = dyn
	_apply_mesh_binding_for_state(sim_state == SimState.SIMULATE)
	return true


func _apply_mesh_binding_for_state(p_simulate: bool) -> void:
	var mi := get_target_mesh_instance()
	if mi == null or _original_mesh == null or _dynamic_mesh == null:
		return
	if p_simulate:
		if not _is_using_dynamic_mesh:
			mi.mesh = _dynamic_mesh
			# C++ performs 4-bone LBS skinning + XPBD in skeleton-local space, so detach GPU skin to prevent double-skinning.
			mi.skin = null
			_is_using_dynamic_mesh = true
	else:
		if _is_using_dynamic_mesh:
			# Havok hclClothState SKIN_ONLY pattern: 0.000 ms CPU, hardware GPU skinning.
			mi.mesh = _original_mesh
			mi.skin = _original_skin
			_is_using_dynamic_mesh = false


func _restore_original_mesh() -> void:
	var mi := get_target_mesh_instance()
	if mi != null and _original_mesh != null:
		mi.mesh = _original_mesh
		mi.skin = _original_skin
	_is_using_dynamic_mesh = false


func rebuild() -> bool:
	if _cloth_world != null and _instance_id >= 0:
		_cloth_world.call("remove_mesh_cloth", _instance_id)
	_instance_id = -1

	if not is_native_available():
		return false
	var mi := get_target_mesh_instance()
	if mi == null:
		return false
	if not _prepare_dynamic_mesh(mi):
		return false

	if _cloth_world == null:
		_cloth_world = ClassDB.instantiate(&"PlayForgeClothWorld")

	var sk: Skeleton3D = get_skeleton()
	var masks: Dictionary = cloth_data.to_mask_dictionary() if cloth_data != null else {}
	_instance_id = int(_cloth_world.call(
		"create_mesh_cloth",
		_dynamic_mesh.get_rid(),
		surface_index,
		sk,
		_cached_surface_arrays,
		masks,
		build_config_dict()
	))
	if _instance_id < 0:
		return false
	_cloth_world.call("set_mesh_cloth_state", _instance_id, int(sim_state))
	sync_colliders()
	return true


func sync_masks_from_cloth_data() -> bool:
	if _cloth_world == null or _instance_id < 0 or cloth_data == null:
		return false
	return bool(_cloth_world.call("update_mesh_cloth_masks", _instance_id, cloth_data.to_mask_dictionary()))


func sync_colliders() -> void:
	if _cloth_world == null or _instance_id < 0:
		return
	var sk: Skeleton3D = get_skeleton()
	var descriptors: Array = []
	for child in get_children():
		if child is ClothCollider3D:
			descriptors.append((child as ClothCollider3D).to_descriptor(sk))
	_cloth_world.call("set_mesh_cloth_colliders", _instance_id, descriptors)


func reset_cloth() -> void:
	if _cloth_world == null or _instance_id < 0:
		return
	var sk: Skeleton3D = get_skeleton()
	var mi := get_target_mesh_instance()
	var root_xf: Transform3D = sk.global_transform if sk != null else (mi.global_transform if mi != null else global_transform)
	var anchor_info := _resolve_anchor()
	_cloth_world.call("reset_mesh_cloth", _instance_id, sk, root_xf, anchor_info["transform"], anchor_info["has_anchor"])


func save_cloth_state() -> PackedByteArray:
	if _cloth_world == null or _instance_id < 0:
		return PackedByteArray()
	return _cloth_world.call("save_mesh_cloth_state", _instance_id)


func restore_cloth_state(p_bytes: PackedByteArray) -> bool:
	if _cloth_world == null or _instance_id < 0:
		return false
	return bool(_cloth_world.call("restore_mesh_cloth_state", _instance_id, p_bytes))


func get_diagnostics() -> Dictionary:
	if _cloth_world == null or _instance_id < 0:
		return {"ok": false}
	return _cloth_world.call("get_mesh_cloth_diagnostics", _instance_id)


func get_render_vertices() -> PackedVector3Array:
	if _cloth_world == null or _instance_id < 0:
		return PackedVector3Array()
	return _cloth_world.call("get_mesh_cloth_render_vertices", _instance_id)


func get_proxy_positions() -> PackedVector3Array:
	if _cloth_world == null or _instance_id < 0:
		return PackedVector3Array()
	return _cloth_world.call("get_mesh_cloth_proxy_positions", _instance_id)


func get_original_rest_vertices() -> PackedVector3Array:
	if _cached_surface_arrays.size() > Mesh.ARRAY_VERTEX:
		return _cached_surface_arrays[Mesh.ARRAY_VERTEX]
	return PackedVector3Array()


func _resolve_anchor() -> Dictionary:
	if not anchor_node_path.is_empty():
		var nd: Node = get_node_or_null(anchor_node_path)
		if nd is Node3D:
			return {"has_anchor": true, "transform": (nd as Node3D).global_transform}
	return {"has_anchor": false, "transform": Transform3D.IDENTITY}


func _is_culled_by_camera(p_origin: Vector3) -> bool:
	if not enable_camera_culling or Engine.is_editor_hint():
		return false
	var vp: Viewport = get_viewport()
	if vp == null:
		return false
	var cam: Camera3D = vp.get_camera_3d()
	if cam == null:
		return false
	var dist: float = cam.global_position.distance_to(p_origin)
	if cull_distance > 0.0 and dist > cull_distance:
		return true
	if dist > 2.5 and not cam.is_position_in_frustum(p_origin + Vector3(0.0, 0.9, 0.0)):
		return true
	return false


func _process_modification_with_delta(p_delta: float) -> void:
	if managed_externally:
		return
	var sk: Skeleton3D = get_skeleton()
	var mi := get_target_mesh_instance()
	if mi == null:
		return
	if _instance_id < 0:
		if not rebuild():
			return

	var root_xf: Transform3D = sk.global_transform if sk != null else mi.global_transform
	var culled: bool = _is_culled_by_camera(root_xf.origin)
	var use_sim: bool = (sim_state == SimState.SIMULATE) and not culled
	_apply_mesh_binding_for_state(use_sim)
	_cloth_world.call("set_mesh_cloth_state", _instance_id, int(sim_state))
	sync_colliders()

	if not use_sim:
		_last_stats = {"ok": true, "culled": culled, "skin_only": sim_state == SimState.SKIN_ONLY, "solve_ms": 0.0, "upload_ms": 0.0, "total_ms": 0.0}
		return

	var anchor_info := _resolve_anchor()
	_last_stats = _cloth_world.call(
		"step_mesh_cloth",
		_instance_id,
		p_delta,
		sk,
		root_xf,
		anchor_info["transform"],
		anchor_info["has_anchor"],
		culled,
		true
	)
