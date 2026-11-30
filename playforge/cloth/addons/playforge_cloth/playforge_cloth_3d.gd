@tool
class_name PlayForgeCloth3D
extends Node3D

## Unified StaticMesh + SkeletalMesh Cloth Component (PlayForgeCloth Phase 3).
## - Automatically detects StaticMesh vs SkeletalMesh from the target MeshInstance3D.
## - Multi-surface Split Render Proxy:
##     * RIGID surfaces remain on the source MeshInstance3D (0.000 ms CPU, GPU static/skinned).
##     * SIM_AND_RENDER / DEFORMED_BY_SIM surfaces update on a managed dynamic ArrayMesh.
##     * SIM_ONLY surfaces drive DEFORMED_BY_SIM surfaces and toggle debug visibility via show_sim_mesh.
## - Zero-frame-lag SkeletalMesh execution via Skeleton3D.skeleton_updated;
##   Post-physics StaticMesh execution via _process(priority=100).

enum MeshBindingMode {
	AUTO = 0,
	STATIC_MESH = 1,
	SKELETAL_MESH = 2,
}

enum SimState {
	SIMULATE = 0,
	BYPASS = 1, # Restores original StaticMesh or GPU-skinned SkeletalMesh at 0.000 ms CPU.
}

@export var target_mesh_path: NodePath = NodePath("")
@export var cloth_asset: ClothAssetData = null
@export var binding_mode: MeshBindingMode = MeshBindingMode.AUTO
@export var sim_state: SimState = SimState.SIMULATE
@export var show_sim_mesh: bool = false:
	set(v):
		show_sim_mesh = v
		_apply_sim_mesh_visibility()

@export_group("Attachment & Colliders")
@export var anchor_node_path: NodePath = NodePath("")
@export var extra_collider_paths: Array[NodePath] = []

@export_group("LOD & Runtime")
@export var enable_camera_culling: bool = true
@export var managed_externally: bool = false
@export var editor_live_simulation: bool = false

var _cloth_world: Object = null
var _target_mi: MeshInstance3D = null
var _skeleton: Skeleton3D = null
var _is_skeletal: bool = false
var _connected_skeleton: Skeleton3D = null

var _original_mesh: Mesh = null
var _original_skin: Skin = null
var _rigid_mesh: ArrayMesh = null
var _dynamic_render_mesh: ArrayMesh = null
var _sim_debug_mesh: ArrayMesh = null

var _cloth_render_mi: MeshInstance3D = null
var _sim_debug_mi: MeshInstance3D = null
var _is_using_split_proxy: bool = false

# Maps source surface_index -> solver instance_id (for SIM_AND_RENDER and SIM_ONLY surfaces).
var _sim_surface_to_id: Dictionary = {}
# Maps source surface_index -> {"sim_surface": int, "sim_id": int, "target_id": int, "dyn_surface": int}
var _deformed_surface_info: Dictionary = {}
# Ordered list of active solver instance IDs.
var _active_instance_ids: PackedInt32Array = PackedInt32Array()
var _last_stats: Dictionary = {}
var _pending_delta: float = 0.0
var _stepped_via_skeleton_signal: bool = false


static func is_native_available() -> bool:
	return ClassDB.class_exists(&"PlayForgeClothWorld")


func _ready() -> void:
	# Run after AnimationPlayer / Physics / Transform updates (EzCloth PostPhysicsTick parity).
	process_priority = 100
	if not Engine.is_editor_hint() and not managed_externally:
		call_deferred("_ensure_built")


func _exit_tree() -> void:
	_unregister()


func _disconnect_skeleton_signal() -> void:
	if _connected_skeleton != null and is_instance_valid(_connected_skeleton):
		if _connected_skeleton.skeleton_updated.is_connected(_on_skeleton_updated):
			_connected_skeleton.skeleton_updated.disconnect(_on_skeleton_updated)
	_connected_skeleton = null


func _cleanup_render_proxies() -> void:
	if _cloth_render_mi != null and is_instance_valid(_cloth_render_mi):
		_cloth_render_mi.queue_free()
	_cloth_render_mi = null
	if _sim_debug_mi != null and is_instance_valid(_sim_debug_mi):
		_sim_debug_mi.queue_free()
	_sim_debug_mi = null


func _restore_original_mesh() -> void:
	var mi := get_target_mesh_instance()
	if mi != null and _original_mesh != null:
		mi.mesh = _original_mesh
		mi.skin = _original_skin
	if _cloth_render_mi != null and is_instance_valid(_cloth_render_mi):
		_cloth_render_mi.visible = false
	if _sim_debug_mi != null and is_instance_valid(_sim_debug_mi):
		_sim_debug_mi.visible = false
	_is_using_split_proxy = false


func _unregister() -> void:
	_disconnect_skeleton_signal()
	if _cloth_world != null:
		for id in _active_instance_ids:
			_cloth_world.call("remove_mesh_cloth", id)
	_sim_surface_to_id.clear()
	_deformed_surface_info.clear()
	_active_instance_ids = PackedInt32Array()
	_restore_original_mesh()
	_cleanup_render_proxies()


func get_cloth_world() -> Object:
	return _cloth_world


func set_shared_world(p_world: Object) -> void:
	if _cloth_world == p_world:
		return
	_unregister()
	_cloth_world = p_world
	rebuild()


func get_target_mesh_instance() -> MeshInstance3D:
	if _target_mi != null and is_instance_valid(_target_mi):
		return _target_mi
	if not target_mesh_path.is_empty():
		var nd: Node = get_node_or_null(target_mesh_path)
		if nd is MeshInstance3D:
			_target_mi = nd as MeshInstance3D
			return _target_mi
	if get_parent() is MeshInstance3D:
		_target_mi = get_parent() as MeshInstance3D
		return _target_mi
	return null


func get_original_mesh() -> Mesh:
	if _original_mesh != null:
		return _original_mesh
	var mi := get_target_mesh_instance()
	return mi.mesh if mi != null else null


func get_resolved_skeleton() -> Skeleton3D:
	return _skeleton


func is_skeletal_mesh() -> bool:
	return _is_skeletal


func get_active_instance_ids() -> PackedInt32Array:
	return _active_instance_ids


func get_sim_instance_id(p_surface_index: int = -1) -> int:
	if p_surface_index >= 0:
		return int(_sim_surface_to_id.get(p_surface_index, -1))
	return _active_instance_ids[0] if not _active_instance_ids.is_empty() else -1


func get_deformed_target_info(p_surface_index: int) -> Dictionary:
	return _deformed_surface_info.get(p_surface_index, {})


func get_last_stats() -> Dictionary:
	return _last_stats


func _resolve_skeleton_and_mode(p_mi: MeshInstance3D, p_mesh: Mesh) -> void:
	_skeleton = null
	_is_skeletal = false
	if p_mi == null or p_mesh == null:
		return

	var candidate_sk: Skeleton3D = null
	if not p_mi.skeleton.is_empty():
		var nd: Node = p_mi.get_node_or_null(p_mi.skeleton)
		if nd is Skeleton3D:
			candidate_sk = nd as Skeleton3D
	if candidate_sk == null and p_mi.get_parent() is Skeleton3D:
		candidate_sk = p_mi.get_parent() as Skeleton3D

	var mesh_has_bones: bool = false
	for s in range(p_mesh.get_surface_count()):
		var arr: Array = p_mesh.surface_get_arrays(s)
		if arr.size() > Mesh.ARRAY_WEIGHTS and arr[Mesh.ARRAY_BONES] != null and arr[Mesh.ARRAY_WEIGHTS] != null:
			var bones: PackedInt32Array = arr[Mesh.ARRAY_BONES]
			if not bones.is_empty():
				mesh_has_bones = true
				break

	match binding_mode:
		MeshBindingMode.STATIC_MESH:
			_is_skeletal = false
			_skeleton = null
		MeshBindingMode.SKELETAL_MESH:
			_skeleton = candidate_sk
			_is_skeletal = (_skeleton != null)
		MeshBindingMode.AUTO:
			_skeleton = candidate_sk if mesh_has_bones else null
			_is_skeletal = (_skeleton != null and mesh_has_bones)


func _build_sim_debug_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.15, 0.92, 0.95, 0.38)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


func _apply_sim_mesh_visibility() -> void:
	if _sim_debug_mi != null and is_instance_valid(_sim_debug_mi):
		_sim_debug_mi.visible = show_sim_mesh and _is_using_split_proxy
	if _cloth_world != null and cloth_asset != null:
		for sec in cloth_asset.sections:
			if sec != null and sec.role == ClothSectionConfig.SectionRole.SIM_ONLY:
				var sid: int = int(_sim_surface_to_id.get(sec.surface_index, -1))
				if sid >= 0:
					_cloth_world.call("set_mesh_cloth_upload_primary", sid, show_sim_mesh)


func _apply_proxy_binding(p_simulate: bool) -> void:
	var mi := get_target_mesh_instance()
	if mi == null or _original_mesh == null:
		return
	if p_simulate:
		if not _is_using_split_proxy:
			mi.mesh = _rigid_mesh
			mi.skin = _original_skin if _is_skeletal else null
			if _cloth_render_mi != null and is_instance_valid(_cloth_render_mi):
				_cloth_render_mi.visible = true
			_is_using_split_proxy = true
			_apply_sim_mesh_visibility()
	else:
		if _is_using_split_proxy:
			_restore_original_mesh()


func _ensure_built() -> bool:
	if not _active_instance_ids.is_empty():
		return true
	return rebuild()


func rebuild() -> bool:
	_unregister()
	if not is_native_available():
		return false

	var mi := get_target_mesh_instance()
	if mi == null:
		return false
	if _original_mesh == null:
		_original_mesh = mi.mesh
		_original_skin = mi.skin
	if _original_mesh == null:
		return false

	_resolve_skeleton_and_mode(mi, _original_mesh)

	if cloth_asset == null:
		cloth_asset = ClothAssetData.new()
	cloth_asset.ensure_profile()
	if cloth_asset.sections.is_empty():
		cloth_asset.scan_from_mesh(_original_mesh, ClothSectionConfig.SectionRole.SIM_AND_RENDER)

	if _cloth_world == null:
		_cloth_world = ClassDB.instantiate(&"PlayForgeClothWorld")

	# 1. Partition surfaces into Rigid (stays on source MI with GPU skinning), Dynamic Render, and Sim Debug.
	_rigid_mesh = ArrayMesh.new()
	_dynamic_render_mesh = ArrayMesh.new()
	_sim_debug_mesh = ArrayMesh.new()

	var scount: int = _original_mesh.get_surface_count()
	var dyn_surface_map: Dictionary = {} # source surface_index -> surface_index inside _dynamic_render_mesh
	var sim_debug_surface_map: Dictionary = {} # source surface_index -> surface_index inside _sim_debug_mesh
	var has_sim_only_surfaces: bool = false

	for s in range(scount):
		var sec := cloth_asset.get_section_config(s)
		var role := sec.role if sec != null else ClothSectionConfig.SectionRole.RIGID
		var arr: Array = _original_mesh.surface_get_arrays(s)
		var blends: Array = _original_mesh.surface_get_blend_shape_arrays(s)
		var fmt: int = _original_mesh.surface_get_format(s)
		var mat: Material = mi.get_surface_override_material(s)
		if mat == null:
			mat = _original_mesh.surface_get_material(s)

		if role == ClothSectionConfig.SectionRole.RIGID:
			var r_idx: int = _rigid_mesh.get_surface_count()
			_rigid_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, blends, {}, fmt)
			if mat != null:
				_rigid_mesh.surface_set_material(r_idx, mat)
		elif role == ClothSectionConfig.SectionRole.SIM_ONLY:
			var d_fmt: int = (fmt | Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE) & ~Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
			var sd_idx: int = _sim_debug_mesh.get_surface_count()
			_sim_debug_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, d_fmt)
			_sim_debug_mesh.surface_set_material(sd_idx, _build_sim_debug_material())
			sim_debug_surface_map[s] = sd_idx
			has_sim_only_surfaces = true
		else:
			# SIM_AND_RENDER or DEFORMED_BY_SIM
			var d_fmt: int = (fmt | Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE) & ~Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
			var dyn_idx: int = _dynamic_render_mesh.get_surface_count()
			_dynamic_render_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, d_fmt)
			if mat != null:
				_dynamic_render_mesh.surface_set_material(dyn_idx, mat)
			dyn_surface_map[s] = dyn_idx

	# 2. Spawn managed internal render proxies in the exact solver output space (Skeleton3D for Skeletal, Target MI for Static).
	var proxy_parent: Node = _skeleton if (_is_skeletal and _skeleton != null) else mi
	if _dynamic_render_mesh.get_surface_count() > 0:
		_cloth_render_mi = MeshInstance3D.new()
		_cloth_render_mi.name = "__PlayForgeClothRenderProxy"
		_cloth_render_mi.mesh = _dynamic_render_mesh
		_cloth_render_mi.skin = null
		_cloth_render_mi.cast_shadow = mi.cast_shadow
		_cloth_render_mi.layers = mi.layers
		proxy_parent.add_child(_cloth_render_mi)
		_cloth_render_mi.owner = null

	if has_sim_only_surfaces and _sim_debug_mesh.get_surface_count() > 0:
		_sim_debug_mi = MeshInstance3D.new()
		_sim_debug_mi.name = "__PlayForgeClothSimDebugProxy"
		_sim_debug_mi.mesh = _sim_debug_mesh
		_sim_debug_mi.skin = null
		_sim_debug_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_sim_debug_mi.visible = show_sim_mesh
		proxy_parent.add_child(_sim_debug_mi)
		_sim_debug_mi.owner = null

	# 3. Create native XPBDMeshClothInstance for each SIM_AND_RENDER and SIM_ONLY surface.
	var base_cfg: Dictionary = cloth_asset.solver_profile.to_config_dict()
	base_cfg["cull_distance"] = cloth_asset.lod_bypass_distance
	if _is_skeletal and _skeleton != null:
		if _original_skin != null:
			base_cfg["skin"] = _original_skin
		if not cloth_asset.reference_bone_name.is_empty():
			base_cfg["reference_bone_index"] = _skeleton.find_bone(cloth_asset.reference_bone_name)

	for sec in cloth_asset.sections:
		if sec == null:
			continue
		if sec.role != ClothSectionConfig.SectionRole.SIM_AND_RENDER and sec.role != ClothSectionConfig.SectionRole.SIM_ONLY:
			continue
		if sec.surface_index < 0 or sec.surface_index >= scount:
			continue

		var mask_res: ClothData = cloth_asset.ensure_section_mask(_original_mesh, sec.surface_index)
		var masks: Dictionary = mask_res.to_mask_dictionary() if mask_res != null else {}
		var sec_cfg: Dictionary = base_cfg.duplicate()
		sec_cfg["reduction_cell_size"] = sec.reduction_cell_size
		sec_cfg["seam_weld_epsilon"] = sec.seam_weld_epsilon
		sec_cfg["auto_bind_floating_islands"] = sec.auto_bind_floating_islands

		var target_rid: RID
		var target_sidx: int = 0
		if sec.role == ClothSectionConfig.SectionRole.SIM_ONLY:
			target_rid = _sim_debug_mesh.get_rid()
			target_sidx = int(sim_debug_surface_map.get(sec.surface_index, 0))
			sec_cfg["upload_primary"] = show_sim_mesh
		else:
			target_rid = _dynamic_render_mesh.get_rid()
			target_sidx = int(dyn_surface_map.get(sec.surface_index, 0))
			sec_cfg["upload_primary"] = true

		var arr: Array = _original_mesh.surface_get_arrays(sec.surface_index)
		var sid: int = int(_cloth_world.call(
			"create_mesh_cloth",
			target_rid,
			target_sidx,
			_skeleton,
			arr,
			masks,
			sec_cfg
		))
		if sid >= 0:
			_sim_surface_to_id[sec.surface_index] = sid
			_active_instance_ids.append(sid)

	# 4. Attach DEFORMED_BY_SIM display surfaces to their driving Sim instance.
	for sec in cloth_asset.sections:
		if sec == null or sec.role != ClothSectionConfig.SectionRole.DEFORMED_BY_SIM:
			continue
		if sec.surface_index < 0 or sec.surface_index >= scount:
			continue
		var sim_id: int = int(_sim_surface_to_id.get(sec.sim_surface_index, -1))
		if sim_id < 0:
			continue
		var dyn_idx: int = int(dyn_surface_map.get(sec.surface_index, -1))
		if dyn_idx < 0:
			continue
		var arr: Array = _original_mesh.surface_get_arrays(sec.surface_index)
		var tid: int = int(_cloth_world.call(
			"attach_deformed_surface",
			sim_id,
			_dynamic_render_mesh.get_rid(),
			dyn_idx,
			arr,
			sec.max_triangles_per_vertex,
			sec.deform_influence_radius,
			sec.allow_skin_fallback and _is_skeletal
		))
		if tid >= 0:
			if absf(sec.explode_preview_offset) > 1e-5:
				_cloth_world.call("set_deformed_surface_explode", sim_id, tid, sec.explode_preview_offset)
			_deformed_surface_info[sec.surface_index] = {
				"sim_surface": sec.sim_surface_index,
				"sim_id": sim_id,
				"target_id": tid,
				"dyn_surface": dyn_idx,
			}

	if _active_instance_ids.is_empty():
		_restore_original_mesh()
		return false

	# 5. Connect 0-frame-lag Skeleton3D.skeleton_updated hook for SkeletalMesh.
	if _is_skeletal and _skeleton != null and not managed_externally:
		if not _skeleton.skeleton_updated.is_connected(_on_skeleton_updated):
			_skeleton.skeleton_updated.connect(_on_skeleton_updated)
		_connected_skeleton = _skeleton

	_apply_proxy_binding(sim_state == SimState.SIMULATE)
	sync_colliders()
	reset_cloth()
	return true


func sync_config_live() -> void:
	if _cloth_world == null or cloth_asset == null:
		return
	var base_cfg: Dictionary = cloth_asset.ensure_profile().to_config_dict()
	base_cfg["cull_distance"] = cloth_asset.lod_bypass_distance
	if _is_skeletal and _skeleton != null and not cloth_asset.reference_bone_name.is_empty():
		base_cfg["reference_bone_index"] = _skeleton.find_bone(cloth_asset.reference_bone_name)
	for sec in cloth_asset.sections:
		if sec == null:
			continue
		if _sim_surface_to_id.has(sec.surface_index):
			var sid: int = int(_sim_surface_to_id[sec.surface_index])
			var scfg := base_cfg.duplicate()
			scfg["auto_bind_floating_islands"] = sec.auto_bind_floating_islands
			_cloth_world.call("update_mesh_cloth_config", sid, scfg)
		if _deformed_surface_info.has(sec.surface_index):
			var info: Dictionary = _deformed_surface_info[sec.surface_index]
			_cloth_world.call("set_deformed_surface_explode", int(info["sim_id"]), int(info["target_id"]), sec.explode_preview_offset)


func sync_masks_from_asset(p_surface_index: int = -1) -> bool:
	if _cloth_world == null or cloth_asset == null:
		return false
	var any_ok: bool = false
	for sec in cloth_asset.sections:
		if sec == null or sec.mask_data == null:
			continue
		if p_surface_index >= 0 and sec.surface_index != p_surface_index:
			continue
		if _sim_surface_to_id.has(sec.surface_index):
			var sid: int = int(_sim_surface_to_id[sec.surface_index])
			if bool(_cloth_world.call("update_mesh_cloth_masks", sid, sec.mask_data.to_mask_dictionary())):
				any_ok = true
	return any_ok


func sync_colliders() -> void:
	if _cloth_world == null or _active_instance_ids.is_empty():
		return
	var descriptors: Array = []
	for child in get_children():
		if child is ClothCollider3D:
			descriptors.append((child as ClothCollider3D).to_descriptor(_skeleton))
	for cpath in extra_collider_paths:
		if cpath.is_empty():
			continue
		var nd: Node = get_node_or_null(cpath)
		if nd is ClothCollider3D:
			descriptors.append((nd as ClothCollider3D).to_descriptor(_skeleton))
	for sid in _active_instance_ids:
		_cloth_world.call("set_mesh_cloth_colliders", sid, descriptors)


func _resolve_root_transform() -> Transform3D:
	if _is_skeletal and _skeleton != null:
		return _skeleton.global_transform
	var mi := get_target_mesh_instance()
	return mi.global_transform if mi != null else global_transform


func _resolve_anchor() -> Dictionary:
	if not anchor_node_path.is_empty():
		var nd: Node = get_node_or_null(anchor_node_path)
		if nd is Node3D:
			return {"has_anchor": true, "transform": (nd as Node3D).global_transform}
	return {"has_anchor": false, "transform": Transform3D.IDENTITY}


func reset_cloth() -> void:
	if _cloth_world == null or _active_instance_ids.is_empty():
		return
	var root_xf := _resolve_root_transform()
	var anchor := _resolve_anchor()
	for sid in _active_instance_ids:
		_cloth_world.call("reset_mesh_cloth", sid, _skeleton, root_xf, anchor["transform"], anchor["has_anchor"])


func save_cloth_state(p_surface_index: int = -1) -> PackedByteArray:
	var sid := get_sim_instance_id(p_surface_index)
	if _cloth_world == null or sid < 0:
		return PackedByteArray()
	return _cloth_world.call("save_mesh_cloth_state", sid)


func restore_cloth_state(p_bytes: PackedByteArray, p_surface_index: int = -1) -> bool:
	var sid := get_sim_instance_id(p_surface_index)
	if _cloth_world == null or sid < 0:
		return false
	return bool(_cloth_world.call("restore_mesh_cloth_state", sid, p_bytes))


func get_diagnostics(p_surface_index: int = -1) -> Dictionary:
	var sid := get_sim_instance_id(p_surface_index)
	if _cloth_world == null or sid < 0:
		return {"ok": false}
	return _cloth_world.call("get_mesh_cloth_diagnostics", sid)


func get_debug_data(p_surface_index: int = -1) -> Dictionary:
	var sid := get_sim_instance_id(p_surface_index)
	if _cloth_world == null or sid < 0:
		return {"ok": false}
	return _cloth_world.call("get_mesh_cloth_debug_data", sid)


func get_render_vertices(p_surface_index: int = -1) -> PackedVector3Array:
	if _cloth_world == null:
		return PackedVector3Array()
	if p_surface_index >= 0 and _deformed_surface_info.has(p_surface_index):
		var info: Dictionary = _deformed_surface_info[p_surface_index]
		return _cloth_world.call("get_mesh_cloth_deformed_vertices", int(info["sim_id"]), int(info["target_id"]))
	var sid := get_sim_instance_id(p_surface_index)
	if sid < 0:
		return PackedVector3Array()
	return _cloth_world.call("get_mesh_cloth_render_vertices", sid)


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
	var cull_d: float = cloth_asset.lod_bypass_distance if cloth_asset != null else 35.0
	if cull_d > 0.0 and dist > cull_d:
		return true
	if dist > 2.5 and not cam.is_position_in_frustum(p_origin + Vector3(0.0, 0.9, 0.0)):
		return true
	return false


func step_simulation(p_delta: float, p_upload_to_gpu: bool = true) -> Dictionary:
	if _active_instance_ids.is_empty():
		if not rebuild():
			return {"ok": false}

	var root_xf := _resolve_root_transform()
	var culled: bool = _is_culled_by_camera(root_xf.origin)
	var use_sim: bool = (sim_state == SimState.SIMULATE) and not culled
	_apply_proxy_binding(use_sim)

	if not use_sim:
		for sid in _active_instance_ids:
			_cloth_world.call("set_mesh_cloth_state", sid, 1)
		_last_stats = {"ok": true, "culled": culled, "bypass": sim_state == SimState.BYPASS, "solve_ms": 0.0, "upload_ms": 0.0, "total_ms": 0.0}
		return _last_stats

	sync_colliders()
	var anchor := _resolve_anchor()
	var total_solve: float = 0.0
	var total_upload: float = 0.0
	var total_ms: float = 0.0
	var any_tp: bool = false
	for sid in _active_instance_ids:
		_cloth_world.call("set_mesh_cloth_state", sid, 0)
		var st: Dictionary = _cloth_world.call(
			"step_mesh_cloth",
			sid,
			p_delta,
			_skeleton,
			root_xf,
			anchor["transform"],
			anchor["has_anchor"],
			false,
			p_upload_to_gpu
		)
		total_solve += float(st.get("solve_ms", 0.0))
		total_upload += float(st.get("upload_ms", 0.0))
		total_ms += float(st.get("total_ms", 0.0))
		if bool(st.get("teleported", false)):
			any_tp = true

	_last_stats = {
		"ok": true,
		"culled": false,
		"bypass": false,
		"teleported": any_tp,
		"is_skeletal": _is_skeletal,
		"sim_surface_count": _active_instance_ids.size(),
		"solve_ms": total_solve,
		"upload_ms": total_upload,
		"total_ms": total_ms,
	}
	return _last_stats


func _on_skeleton_updated() -> void:
	if managed_externally:
		return
	if Engine.is_editor_hint() and not editor_live_simulation:
		return
	if _pending_delta > 0.0:
		step_simulation(_pending_delta, true)
		_pending_delta = 0.0
		_stepped_via_skeleton_signal = true


func _process(p_delta: float) -> void:
	if managed_externally:
		return
	if Engine.is_editor_hint() and not editor_live_simulation:
		return
	if _active_instance_ids.is_empty():
		if not rebuild():
			return

	if _is_skeletal and _connected_skeleton != null:
		# If Skeleton3D emitted skeleton_updated earlier this frame, we already stepped at 0-frame lag.
		# Otherwise (e.g. idle skeleton without pose changes), step now so wind/gravity keep running!
		if _stepped_via_skeleton_signal:
			_stepped_via_skeleton_signal = false
			_pending_delta = p_delta
			return
		_pending_delta = 0.0
		step_simulation(p_delta, true)
	else:
		step_simulation(p_delta, true)
