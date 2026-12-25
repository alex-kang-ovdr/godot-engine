class_name MmdEzClothSim
extends Node3D
## GDScript btCloth::Spring-style SimMesh solver with shared EzClothBoneMap
## segment mapping for planted Skeleton3D chains, including hair, skirt, and wings.
## Web builds load the shared EzCloth GDExtension from the exported .wasm library.

const FIXED_DT := 1.0 / 60.0
const PIN_EPSILON := 0.000001
const PART_ANCHORS := {"hair": "Head", "skirt": "Hips", "wing": "Chest", "tail": "Hips"}
const PART_WIRE_COLORS := {
	"hair": Color(0.28, 0.88, 1.0, 0.92),
	"skirt": Color(1.0, 0.68, 0.24, 0.92),
	"wing": Color(0.91, 0.48, 0.98, 0.92),
	"tail": Color(0.48, 0.98, 0.65, 0.92),
}
const SPRING_PARAM_RANGES := {
	"stiffness": Vector2(0.0, 1.0), "lateral_stiffness": Vector2(0.0, 1.0),
	"shear_stiffness": Vector2(0.0, 1.0), "stretch_limit": Vector2(0.5, 2.0),
	"compression_limit": Vector2(0.5, 1.0), "stretch_stiffness": Vector2(0.0, 1.0),
	"allowed_stretch": Vector2(0.0, 0.5), "stretch_rigid_factor": Vector2(0.0, 1.0),
	"bend_stiffness": Vector2(0.0, 1.0), "bend_curvature": Vector2(0.0, 2.0),
	"bend_flatness": Vector2(0.0, 1.0), "bend_max_angle_deg": Vector2(1.0, 180.0),
	"stitch_stiffness": Vector2(0.0, 1.0), "allowed_stitch_distance": Vector2(0.0, 0.5),
	"local_range_scale": Vector2(0.2, 3.0), "local_range_max_cm": Vector2(0.0, 100.0),
	"local_range_stiffness": Vector2(0.0, 1.0), "min_normal_dist": Vector2(-0.20, 0.05),
	"max_normal_dist": Vector2(0.0, 0.35), "normal_stiffness": Vector2(0.0, 1.0),
}
const EXTRA_PART_PARAMS := {
	"standard_use_substep": true, "stretch_use_substep": true,
	"bend_use_substep": true, "stitch_use_substep": true, "use_substep_collidable": true,
	"pin_mode": 0, "fixed_vertex_alpha": 10.0, "top_pin_band": 0.10, "particle_mass": 15.0,
	"use_mesh_topology": true, "use_fixed_timestep": true,
	"slow_motion_factor": 1.0, "target_framerate": 60.0,
	"teleport_velocity": 1500.0, "reset_after_teleport": true,
	"use_blend_translation": false, "min_translation_blend": 0.0, "max_translation_blend": 1.0,
}

var _skeleton: Skeleton3D = null
var _model_root: Node3D = null
var _active := false
var _enabled := true
var _motion_mode := "idle_breeze"
var _clock := 0.0
var _last_solve_us := 0

var _debug_sim_mesh := false
var _debug_bones := false
var _debug_colliders := false

var _gravity_scale := 1.0
var _wind_strength := 1.0
var _wind_az_deg := 0.0
var _wind_el_deg := 8.0
var _wind_gust := 0.45
var _wind_freq := 3.6
var _radius_scale := 1.0

var _parts: Dictionary = {}
var _spec: Dictionary = {}
var _body_bones: Dictionary = {} # canon_name -> { idx, rest_pos, rest_rot, rest_g, rest_g_basis, parent_rest_basis }
var _body_bone_names := [
	"Hips", "Spine", "Chest", "Neck", "Head",
	"L_UpperArm", "L_LowerArm", "L_Hand",
	"R_UpperArm", "R_LowerArm", "R_Hand",
	"L_UpperLeg", "L_LowerLeg", "L_Foot",
	"R_UpperLeg", "R_LowerLeg", "R_Foot",
]
var _collider_defs: Array[Dictionary] = []
var _live_colliders: Array[Dictionary] = []
var _ground_enabled := true
var _ground_y := 0.0
var _collider_counts := {"total": 0, "boxes": 0, "spheres": 0, "tapered": 0}

# Debug visualization (unshaded, no depth test, top-level synced to skeleton)
var _dbg_sim_mi: MeshInstance3D = null
var _dbg_sim_imm: ImmediateMesh = null
var _dbg_bones_mi: MeshInstance3D = null
var _dbg_bones_imm: ImmediateMesh = null
var _dbg_col_mi: MeshInstance3D = null
var _dbg_col_imm: ImmediateMesh = null


func _init() -> void:
	name = "MmdEzClothSim"
	_dbg_sim_mi = _make_debug_mesh("EzDbgSimMesh", true)
	_dbg_sim_imm = _dbg_sim_mi.mesh as ImmediateMesh
	add_child(_dbg_sim_mi)

	_dbg_bones_mi = _make_debug_mesh("EzDbgBones", true)
	_dbg_bones_imm = _dbg_bones_mi.mesh as ImmediateMesh
	add_child(_dbg_bones_mi)

	_dbg_col_mi = _make_debug_mesh("EzDbgColliders", true)
	_dbg_col_imm = _dbg_col_mi.mesh as ImmediateMesh
	add_child(_dbg_col_mi)


func _make_debug_mesh(nm: String, no_depth: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = nm
	var imm := ImmediateMesh.new()
	mi.mesh = imm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = no_depth
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	mi.top_level = true
	return mi


func is_active() -> bool:
	return _active


func get_stats() -> Dictionary:
	var stats := {
		"active": _active,
		"enabled": _enabled,
		"motionMode": _motion_mode,
		"totalBones": 0,
		"partRoots": {},
		"collidersTotal": int(_collider_counts["total"]),
		"colliderBoxes": int(_collider_counts["boxes"]),
		"colliderSpheres": int(_collider_counts["spheres"]),
		"colliderTapered": int(_collider_counts["tapered"]),
		"groundPlane": _ground_enabled,
		"lastSolveUs": _last_solve_us,
	}
	for part_id: String in PART_ANCHORS.merged(_parts):
		var part: Dictionary = _parts.get(part_id, {})
		var bone_count := int(part.get("bone_count", 0))
		stats[part_id + "Verts"] = int(part.get("vert_count", 0))
		stats[part_id + "Tris"] = int(part.get("tri_count", 0))
		stats[part_id + "Bones"] = bone_count
		stats[part_id + "Chains"] = int(part.get("chain_count", 0))
		stats["totalBones"] += bone_count
		if not part.is_empty():
			var roots: Array[String] = []
			for chain: Dictionary in part["chains"]:
				roots.append(str(chain["name"]))
			stats["partRoots"][part_id] = roots
	return stats


func get_applied_config() -> Dictionary:
	var applied_parts := {}
	for pid in _parts:
		var part: Dictionary = _parts[pid]
		var roots: Array[String] = []
		for chain: Dictionary in part["chains"]:
			var root_name := str(chain["name"])
			if not (part["disabled_roots"] as Dictionary).has(root_name):
				roots.append(root_name)
		applied_parts[pid] = {
			"enabled": part["enabled"], "params": (part["params"] as Dictionary).duplicate(true),
			"alphaCurve": (part["alpha_curve"] as Dictionary).duplicate(true), "rootBones": roots,
			"paramCurveKeys": (part["applied_param_curve_keys"] as Array).duplicate(),
		}
	return {
		"enabled": _enabled, "motionMode": _motion_mode, "gravityScale": _gravity_scale,
		"wind": {"strength": _wind_strength, "azimuth_deg": _wind_az_deg, "elevation_deg": _wind_el_deg, "gust": _wind_gust, "freq": _wind_freq},
		"globalParams": {"radius_scale": _radius_scale}, "appliedParts": applied_parts,
	}


func _find_body_bone_indices(canon_name: String) -> Array[int]:
	var result: Array[int] = []
	if _skeleton == null:
		return result
	var leg_aliases := {
		"L_UpperLeg": ["UpperLeg.L", "UpperLegD.L", "UpperLegD.L_1", "L_UpperLegD"],
		"L_LowerLeg": ["LowerLeg.L", "LowerLegD.L", "L_LowerLegD"],
		"L_Foot": ["Foot.L", "FootD.L", "L_FootD"],
		"R_UpperLeg": ["UpperLeg.R", "UpperLegD.R", "UpperLegD.R_1", "R_UpperLegD"],
		"R_LowerLeg": ["LowerLeg.R", "LowerLegD.R", "R_LowerLegD"],
		"R_Foot": ["Foot.R", "FootD.R", "R_FootD"],
	}
	var bmap_v: Variant = _spec.get("bodyBoneMap")
	if bmap_v is Dictionary:
		var mapped := str((bmap_v as Dictionary).get(canon_name, ""))
		if not mapped.is_empty():
			var mi := _skeleton.find_bone(mapped)
			if mi >= 0:
				result.append(mi)
	var exact := _skeleton.find_bone(canon_name)
	if exact >= 0 and not result.has(exact):
		result.append(exact)
	var aliases := {
		"L_UpperArm": ["UpperArm.L"],
		"L_LowerArm": ["LowerArm.L"],
		"L_Hand": ["Hand.L"],
		"R_UpperArm": ["UpperArm.R"],
		"R_LowerArm": ["LowerArm.R_1", "LowerArm.R"],
		"R_Hand": ["Hand.R"],
	}
	if result.is_empty():
		for alt_n in leg_aliases.get(canon_name, aliases.get(canon_name, [])):
			var ai := _skeleton.find_bone(str(alt_n))
			if ai >= 0:
				result.append(ai)
				break
	if result.is_empty():
		return result

	# Add same-pivot leg deform siblings, including D chains under a different
	# parent. Position matching prevents similarly named opposite-side helpers
	# (such as *_1) from crossing to the other hip.
	if leg_aliases.has(canon_name):
		var pivot: Vector3 = _skeleton.get_bone_global_rest(result[0]).origin
		var side := "L" if canon_name.begins_with("L_") else "R"
		var segment := "UpperLeg" if "UpperLeg" in canon_name else ("LowerLeg" if "LowerLeg" in canon_name else "Foot")
		for bi in _skeleton.get_bone_count():
			var bone_name := _skeleton.get_bone_name(bi)
			var lower := bone_name.to_lower()
			if not lower.contains(segment.to_lower()) or lower.contains("shadow") or lower.contains("ik") or lower.contains("tip"):
				continue
			var has_side := bone_name.contains("." + side) or bone_name.contains("_" + side) or bone_name.begins_with(side + "_")
			if not has_side:
				continue
			if _skeleton.get_bone_global_rest(bi).origin.distance_to(pivot) <= 0.025 and not result.has(bi) and not _bones_are_ancestor_related(bi, result[0]):
				result.append(bi)
	return result


func _bones_are_ancestor_related(a: int, b: int) -> bool:
	var cursor := a
	while cursor >= 0:
		if cursor == b:
			return true
		cursor = _skeleton.get_bone_parent(cursor)
	cursor = b
	while cursor >= 0:
		if cursor == a:
			return true
		cursor = _skeleton.get_bone_parent(cursor)
	return false


func _find_body_bone(canon_name: String) -> int:
	var indices := _find_body_bone_indices(canon_name)
	return indices[0] if not indices.is_empty() else -1


func setup(model_root: Node3D, spec_override: Dictionary = {}) -> bool:
	_active = false
	_parts.clear()
	_body_bones.clear()
	_collider_defs.clear()
	_live_colliders.clear()
	_collider_counts = {"total": 0, "boxes": 0, "spheres": 0, "tapered": 0}
	_model_root = model_root
	_spec = spec_override.duplicate(true) if not spec_override.is_empty() else {}
	if model_root == null:
		return false

	var skels := model_root.find_children("*", "Skeleton3D", true, false)
	if model_root is Skeleton3D:
		skels.push_front(model_root)
	if skels.is_empty():
		return false
	_skeleton = skels[0] as Skeleton3D

	# Always hide SimMesh_* authoring proxy meshes from main render
	var meshes := model_root.find_children("*", "MeshInstance3D", true, false)
	if model_root is MeshInstance3D:
		meshes.push_front(model_root)
	var sim_nodes := {}
	for n in meshes:
		var mi := n as MeshInstance3D
		if mi.name.begins_with("SimMesh_"):
			mi.visible = false
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			sim_nodes[str(mi.name)] = mi

	if sim_nodes.is_empty():
		return false

	_skeleton.reset_bone_poses()
	_skeleton.force_update_all_bone_transforms()

	# Cache canonical body bone rest poses + global/parent bases (roll-independent!)
	for bn in _body_bone_names:
		var indices := _find_body_bone_indices(bn)
		if not indices.is_empty():
			var bi := indices[0]
			var rxf := _skeleton.get_bone_rest(bi)
			var rg := _skeleton.get_bone_global_rest(bi)
			var pbi := _skeleton.get_bone_parent(bi)
			var p_basis := _skeleton.get_bone_global_rest(pbi).basis.orthonormalized() if pbi >= 0 else Basis.IDENTITY
			var bone_data: Array[Dictionary] = []
			for motion_bi in indices:
				var motion_rest := _skeleton.get_bone_rest(motion_bi)
				var motion_global := _skeleton.get_bone_global_rest(motion_bi)
				var motion_parent := _skeleton.get_bone_parent(motion_bi)
				var motion_parent_basis := _skeleton.get_bone_global_rest(motion_parent).basis.orthonormalized() if motion_parent >= 0 else Basis.IDENTITY
				bone_data.append({
					"idx": motion_bi,
					"rest_pos": motion_rest.origin,
					"rest_rot": motion_rest.basis.get_rotation_quaternion().normalized(),
					"rest_g_basis": motion_global.basis.orthonormalized(),
					"parent_rest_basis": motion_parent_basis,
				})
			_body_bones[bn] = {
				"idx": bi,
				"indices": indices,
				"bone_data": bone_data,
				"rest_pos": rxf.origin,
				"rest_rot": rxf.basis.get_rotation_quaternion().normalized(),
				"rest_g": rg,
				"rest_g_inv": rg.affine_inverse(),
				"rest_g_basis": rg.basis.orthonormalized(),
				"parent_rest_basis": p_basis,
			}

	var part_specs: Dictionary = _spec.get("parts", {})
	# Resolve the main tail before its child fins even if JSON keys were sorted.
	for part_id: String in PART_ANCHORS.merged(part_specs):
		var part_spec: Dictionary = part_specs.get(part_id, {})
		var label := part_id.capitalize()
		var mesh_name := str(part_spec.get("simMeshNode", "SimMesh_" + label))
		if not sim_nodes.has(mesh_name):
			continue
		var anchor_name := str(part_spec.get("anchorBone", PART_ANCHORS.get(part_id, "")))
		var anchor_idx := _find_body_bone(anchor_name)
		if anchor_idx < 0:
			push_error("Missing cloth anchor %s for %s" % [anchor_name, part_id])
			continue
		var prefix := str(part_spec.get("bonePrefix", "Ez" + label + "_"))
		var part := _build_part(part_id, sim_nodes[mesh_name], prefix, anchor_idx, part_spec)
		if not part.is_empty():
			_parts[part_id] = part

	_active = not _parts.is_empty()
	_clock = 0.0
	if _active:
		_compute_colliders_rest()
		_update_live_colliders(0.0)
		_update_debug_overlays()
	return _active


func _default_part_params(part_id: String) -> Dictionary:
	if part_id == "hair":
		return {
			"stiffness": 0.85,
			"lateral_stiffness": 0.52,
			"shear_stiffness": 0.42,
			"stretch_limit": 1.0,
			"compression_limit": 1.0,
			"stretch_stiffness": 0.92,
			"allowed_stretch": 0.04,
			"stretch_rigid_factor": 0.0,
			"bend_stiffness": 0.20,
			"bend_curvature": 1.0,
			"bend_flatness": 0.0,
			"bend_max_angle_deg": 95.0,
			"stitch_stiffness": 0.35,
			"allowed_stitch_distance": 0.03,
			"local_range_scale": 1.15,
			"local_range_max_cm": -1.0,
			"local_range_stiffness": 0.14,
			"min_normal_dist": -0.02,
			"max_normal_dist": 0.12,
			"normal_stiffness": 0.55,
			"use_min_normal_dist": false,
			"use_max_normal_dist": false,
			"damping": 0.036,
			"particle_friction": 0.30,
			"particle_radius": 0.8,
			"world_damp_loc": 0.35,
			"world_damp_rot": 0.45,
			"wind_scale": 1.05,
			"iterations": 3,
			"substeps": 2,
			"limit_angle": 75.0,
			"enable_standard": true,
			"enable_stretch": true,
			"enable_bend": true,
			"enable_stitch": true,
			"enable_local_range": true,
		}
	return {
		"stiffness": 0.88,
		"lateral_stiffness": 0.72,
		"shear_stiffness": 0.58,
		"stretch_limit": 1.0,
		"compression_limit": 1.0,
		"stretch_stiffness": 0.94,
		"allowed_stretch": 0.08,
		"stretch_rigid_factor": 0.0,
		"bend_stiffness": 0.18,
		"bend_curvature": 1.0,
		"bend_flatness": 0.0,
		"bend_max_angle_deg": 110.0,
		"stitch_stiffness": 0.65,
		"allowed_stitch_distance": 0.02,
		"local_range_scale": 1.30,
		"local_range_max_cm": -1.0,
		"local_range_stiffness": 0.10,
		"min_normal_dist": -0.02,
		"max_normal_dist": 0.18,
		"normal_stiffness": 0.65,
		"use_min_normal_dist": false,
		"use_max_normal_dist": false,
		"damping": 0.032,
		"particle_friction": 0.35,
		"particle_radius": 0.9,
		"world_damp_loc": 0.30,
		"world_damp_rot": 0.40,
		"wind_scale": 1.25,
		"iterations": 4,
		"substeps": 2,
		"limit_angle": 85.0,
		"enable_standard": true,
		"enable_stretch": true,
		"enable_bend": true,
		"enable_stitch": true,
		"enable_local_range": true,
	}


func _build_part(part_id: String, sim_mi: MeshInstance3D, prefix: String, anchor_bi: int, part_spec: Dictionary) -> Dictionary:
	if not ClassDB.class_exists("EzClothBoneMap"):
		push_error("EzClothBoneMap extension is required to build MMD cloth parts")
		return {}
	var bone_map: Object = ClassDB.instantiate("EzClothBoneMap")
	if bone_map == null:
		push_error("Could not instantiate EzClothBoneMap")
		return {}
	if sim_mi.mesh == null or sim_mi.mesh.get_surface_count() == 0:
		return {}

	var arr := sim_mi.mesh.surface_get_arrays(0)
	var raw_verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var raw_idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var raw_cols: PackedColorArray = arr[Mesh.ARRAY_COLOR] if arr[Mesh.ARRAY_COLOR] is PackedColorArray else PackedColorArray()
	if raw_verts.size() < 4 or raw_idx.size() < 6:
		return {}

	# Skinned glTF proxies can be stored outside armature space. Apply their
	# inverse binds to recover the same rest positions as the displayed skeleton.
	var n_verts := raw_verts.size()
	var rest_local := _proxy_rest_vertices(sim_mi, arr, raw_verts)
	var base_alpha := PackedFloat32Array()
	base_alpha.resize(n_verts)
	for i in n_verts:
		base_alpha[i] = clampf(raw_cols[i].a, 0.0, 1.0) if i < raw_cols.size() else 1.0

	# Older Blender exports stored COLOR_0 as RGB. Godot fills the missing
	# channel with 1, which would detach every ribbon as soon as range is off.
	var missing_pin_mask := not base_alpha.has(0.0) and base_alpha.count(1.0) == n_verts

	# Discover planted bones matching prefix (e.g. EzHair_00_00..EzHair_10_04)
	var chain_map := {} # chain_id (int) -> Array of { row, bi, name }
	for bi in _skeleton.get_bone_count():
		var bn := _skeleton.get_bone_name(bi)
		if not bn.begins_with(prefix):
			continue
		var segs := bn.trim_prefix(prefix).split("_")
		if segs.size() < 2 or not segs[0].is_valid_int() or not segs[1].is_valid_int():
			continue
		var ci := int(segs[0])
		var ri := int(segs[1])
		if not chain_map.has(ci):
			chain_map[ci] = []
		(chain_map[ci] as Array).append({"row": ri, "bi": bi, "name": bn})

	if chain_map.is_empty():
		return {}

	var sorted_cids := chain_map.keys()
	sorted_cids.sort()
	for cid in sorted_cids:
		var bones: Array = chain_map[cid]
		bones.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["row"]) < int(b["row"]))
	if anchor_bi < 0:
		anchor_bi = _skeleton.get_bone_parent(int(chain_map[sorted_cids[0]][0]["bi"]))
	if anchor_bi < 0:
		return {}
	var closed_loop := bool(part_spec.get("closedLoop", part_id == "skirt"))
	var shared_grid := part_spec.has("gridRows")
	var quad_mesh: Dictionary
	if shared_grid:
		quad_mesh = _rebuild_shared_grid(part_spec, rest_local, raw_cols, chain_map, sorted_cids, closed_loop)
		if quad_mesh.is_empty():
			push_warning("Invalid EZCloth skirt grid in %s" % str(sim_mi.name))
			return {}
	else:
		quad_mesh = _rebuild_ribbon_mesh(rest_local, base_alpha, raw_idx, chain_map, sorted_cids)
	var quad_rows: Dictionary = quad_mesh.get("rows", {})
	var quads: Array[Vector4i] = []
	if not quad_rows.is_empty():
		rest_local = quad_mesh["verts"]
		base_alpha = quad_mesh["alpha"]
		raw_idx = quad_mesh["indices"]
		quads = quad_mesh["quads"]
		n_verts = rest_local.size()
		closed_loop = shared_grid and closed_loop
	# Root rails measured on the render surface in model space. Apply after
	# glTF seam welding and before building spring lengths and bind offsets.
	if part_spec.has("rootRails"):
		var to_sk := _skeleton.global_transform.affine_inverse() * _model_root.global_transform
		for key in part_spec.rootRails:
			var rows: Array = quad_rows.get(int(key), [])
			var rails: Array = part_spec.rootRails[key]
			# Each pair locates a row at rest. Mobility still comes from the active preset.
			if rails.is_empty() or rails.size() % 2 != 0 or rails.size() > rows.size() * 2:
				push_error("Invalid root rails for %s chain %s" % [part_id, key])
				return {}
			for k in range(0, rails.size(), 2):
				var row: Vector2i = rows[k >> 1]
				rest_local[row.x] = to_sk * _arr_to_vec3(rails[k], Vector3.ZERO)
				rest_local[row.y] = to_sk * _arr_to_vec3(rails[k + 1], Vector3.ZERO)
	var chains: Array[Dictionary] = []
	var all_bone_count := 0

	# Older SimMeshes place each bone head on a single vertex of a shared grid.
	var find_nearest_vert := func(p: Vector3, exclude: int = -1) -> int:
		var best := -1
		var best_d2 := INF
		for vi in n_verts:
			if vi == exclude:
				continue
			var d2 := p.distance_squared_to(rest_local[vi])
			if d2 < best_d2:
				best_d2 = d2
				best = vi
		return best

	for cid_v in sorted_cids:
		var cid := int(cid_v)
		var list: Array = chain_map[cid]
		var bones_arr: Array[Dictionary] = []
		var rows: Array = quad_rows.get(cid, [])
		var has_quad_rows := not rows.is_empty()
		for k in list.size():
			var item: Dictionary = list[k]
			var bi := int(item["bi"])
			var b_head_rest := _skeleton.get_bone_global_rest(bi).origin
			if not has_quad_rows:
				var hv: int = find_nearest_vert.call(b_head_rest, -1)
				rows.append(Vector2i(hv, -1))
			bones_arr.append({
				"bi": bi,
				"name": str(item["name"]),
				"row": int(item["row"]),
				"parent_bi": _skeleton.get_bone_parent(bi),
				"head_row": rows[k],
				"tail_row": Vector2i(-1, -1),
				"side_v": -1,
				"rest_g": _skeleton.get_bone_global_rest(bi),
				"rest_local_xf": _skeleton.get_bone_rest(bi),
				"rest_frame": Basis.IDENTITY,
				"rest_rel_rot": Basis.IDENTITY,
			})
			all_bone_count += 1
		if not has_quad_rows:
			var last_row: Vector2i = rows[-1]
			var prev_pos := rest_local[last_row.x]
			var prev_dir := Vector3.DOWN
			if rows.size() >= 2:
				var previous_row: Vector2i = rows[-2]
				prev_dir = (prev_pos - rest_local[previous_row.x]).normalized()
			var guess_tip := prev_pos + prev_dir * 0.055
			var best_tip := -1
			var best_score := INF
			var used_set := {}
			for row: Vector2i in rows:
				used_set[row.x] = true
			for vi in n_verts:
				if used_set.has(vi):
					continue
				var d := rest_local[vi].distance_squared_to(guess_tip)
				if d < best_score:
					best_score = d
					best_tip = vi
			rows.append(Vector2i(best_tip, -1))
		for k in bones_arr.size():
			bones_arr[k]["tail_row"] = rows[k + 1]
		chains.append({
			"cid": cid,
			"name": str(bones_arr[0]["name"]),
			"bones": bones_arr,
			"rows": rows,
		})

	# Identify vertical chain edges so we can distinguish vertical (chain) vs lateral (rung) vs shear (diag)
	var vert_chain_row := {} # vi -> Vector2i(chain_idx, row_idx)
	var vert_is_chain_edge := {}
	for ci_idx in chains.size():
		var rows: Array = chains[ci_idx]["rows"]
		for ri in rows.size():
			var row: Vector2i = rows[ri]
			for side in 2:
				var vi := row[side]
				if vi < 0:
					continue
				vert_chain_row[vi] = Vector2i(ci_idx, ri)
				if ri + 1 < rows.size():
					var next_row: Vector2i = rows[ri + 1]
					var vn := next_row[side]
					if vn >= 0:
						vert_is_chain_edge[_edge_key(vi, vn)] = true

	# Find lateral side vertex for each planted bone orthonormal frame
	var part_center := Vector3.ZERO
	for i in n_verts:
		part_center += rest_local[i]
	part_center /= float(maxi(1, n_verts))

	for ci_idx in chains.size():
		var b_list: Array = chains[ci_idx]["bones"]
		var next_ci := (ci_idx + 1) % chains.size() if closed_loop else (ci_idx + 1 if ci_idx + 1 < chains.size() else ci_idx - 1)
		for k in b_list.size():
			var bd: Dictionary = b_list[k]
			var head_row: Vector2i = bd["head_row"]
			var tail_row: Vector2i = bd["tail_row"]
			var head := _row_center(rest_local, head_row, Vector3.ZERO)
			var tail := _row_center(rest_local, tail_row, head + Vector3.DOWN * 0.05)
			var sv := head_row.y
			if sv < 0 and next_ci >= 0 and next_ci < chains.size():
				var next_rows: Array = chains[next_ci]["rows"]
				if k < next_rows.size():
					var next_row: Vector2i = next_rows[k]
					sv = next_row.x
			bd["side_v"] = sv
			var side_point := rest_local[sv] if sv >= 0 else Vector3.INF
			if shared_grid:
				side_point = _quad_side_point(rest_local, head_row, tail_row, head)
			var rf: Basis = bone_map.call("segment_frame", head, tail, side_point, part_center)
			bd["rest_frame"] = rf
			bd["rest_head_offset"] = (bd["rest_g"] as Transform3D).origin - head
			if k > 0:
				var pf: Basis = b_list[k - 1]["rest_frame"]
				bd["rest_rel_rot"] = (pf.transposed() * rf).orthonormalized()
			else:
				bd["rest_rel_rot"] = Basis.IDENTITY

	# Build unique triangle edges
	var unique_edges := {}
	for t in range(0, raw_idx.size() - 2, 3):
		var i0 := raw_idx[t]
		var i1 := raw_idx[t + 1]
		var i2 := raw_idx[t + 2]
		for p in [[i0, i1], [i1, i2], [i2, i0]]:
			var a := int(p[0])
			var b := int(p[1])
			var ek := _edge_key(a, b)
			unique_edges[ek] = true
	if shared_grid:
		# The render triangles contribute one diagonal; constrain both for shear.
		for quad in quads:
			unique_edges[_edge_key(quad.y, quad.w)] = true

	var std_vertical: Array = [] # [a, b, rest_len]
	var std_lateral: Array = []
	var std_shear: Array = []
	var stitch_links: Array = []
	var bend_links: Array = []
	var chain_bend_links: Array = []
	var span_midpoints := PackedInt32Array()
	var stretch_links: Array = [] # [root_vi, vi, rest_len]

	for ek_v in unique_edges.keys():
		var ek: Vector2i = ek_v
		var a := ek.x
		var b := ek.y
		var rl := rest_local[a].distance_to(rest_local[b])
		if rl < (0.00001 if shared_grid else 0.002):
			continue
		if vert_is_chain_edge.has(ek):
			std_vertical.append([a, b, rl])
		elif vert_chain_row.has(a) and vert_chain_row.has(b):
			var ra: Vector2i = vert_chain_row[a]
			var rb: Vector2i = vert_chain_row[b]
			if ra.y == rb.y:
				std_lateral.append([a, b, rl])
				if closed_loop and not shared_grid and absi(ra.x - rb.x) == chains.size() - 1:
					stitch_links.append([a, b, rl])
			else:
				std_shear.append([a, b, rl])
		else:
			std_shear.append([a, b, rl])

	# Also add 2-hop bend links & root-to-vertex stretch tethers along each chain
	var depth_t := PackedFloat32Array()
	depth_t.resize(n_verts)
	depth_t.fill(0.0)
	var shared_rails := {}
	for ci_idx in chains.size():
		var rows: Array = chains[ci_idx]["rows"]
		var root: Vector2i = rows[0]
		for side in 2:
			if root[side] < 0:
				continue
			if shared_grid:
				if shared_rails.has(root[side]):
					continue
				shared_rails[root[side]] = true
			var cum_len := 0.0
			for ri in rows.size():
				var row: Vector2i = rows[ri]
				var vi := row[side]
				if vi < 0:
					break
				depth_t[vi] = float(ri) / float(maxi(1, rows.size() - 1))
				if not quad_rows.is_empty() and (missing_pin_mask or ri == 0):
					base_alpha[vi] = depth_t[vi]
				if ri > 0:
					var previous_row: Vector2i = rows[ri - 1]
					cum_len += rest_local[previous_row[side]].distance_to(rest_local[vi])
					stretch_links.append([root[side], vi, cum_len])
				if ri + 2 < rows.size():
					var bend_row: Vector2i = rows[ri + 2]
					var v2 := bend_row[side]
					if v2 >= 0:
						var link := [vi, v2, rest_local[vi].distance_to(rest_local[v2])]
						bend_links.append(link)
						chain_bend_links.append(link)
						span_midpoints.append(rows[ri + 1][side])
		# Bend across two neighboring quad widths, stopping at an open edge.
		if shared_grid and (closed_loop or ci_idx + 1 < chains.size()):
			var next_rows: Array = chains[(ci_idx + 1) % chains.size()]["rows"]
			if rows[0].y != next_rows[0].x:
				continue # End of an independent fabric island.
			for ri in range(1, rows.size()):
				var row: Vector2i = rows[ri]
				var next_row: Vector2i = next_rows[ri]
				bend_links.append([row.x, next_row.y, rest_local[row.x].distance_to(rest_local[next_row.y])])
		elif closed_loop:
			var c_next2 := (ci_idx + 2) % chains.size()
			var next_rows: Array = chains[c_next2]["rows"]
			for ri in range(1, mini(rows.size(), next_rows.size())):
				var row: Vector2i = rows[ri]
				var next_row: Vector2i = next_rows[ri]
				if row.x >= 0 and next_row.x >= 0:
					bend_links.append([row.x, next_row.x, rest_local[row.x].distance_to(rest_local[next_row.x])])

	var pos := rest_local.duplicate()
	var prev := rest_local.duplicate()
	var targets := rest_local.duplicate()
	var params := _default_part_params(part_id)
	params.merge(EXTRA_PART_PARAMS)
	var to_skeleton := _skeleton.global_transform.affine_inverse() * _model_root.global_transform
	var outward := (to_skeleton.basis * _arr_to_vec3(part_spec.get("outwardNormal"))).normalized()

	var backstop_normals := PackedVector3Array()
	if part_spec.has("normalOrigin"):
		var origin := to_skeleton * _arr_to_vec3(part_spec.normalOrigin)
		for point in rest_local:
			var radial := point - origin
			radial.y = 0.0
			backstop_normals.append(radial.normalized())
	var panel_edges: Array[Vector2i] = []
	# Triangle indices cover both rails and the actual triangulation diagonal.
	var seen := {}
	for j in range(0, raw_idx.size(), 3):
		for k in 3:
			var a := int(raw_idx[j + k])
			var b := int(raw_idx[j + (k + 1) % 3])
			var edge := Vector2i(mini(a,b), maxi(a,b))
			if not seen.has(edge):
				seen[edge] = true
				panel_edges.append(edge)
	var part := {
		"panel_edges": panel_edges,
		"detail": bool(part_spec.get("detail", false)),
		"outward": outward,
		"backstop_normals": backstop_normals,
		"leg_guard": bool(part_spec.get("legGuard", false)),
		"id": part_id,
		"enabled": true,
		"anchor_bi": anchor_bi,
		"closed_loop": closed_loop,
		"shared_grid": shared_grid,
		"vert_count": n_verts,
		"tri_count": raw_idx.size() / 3,
		"bone_count": all_bone_count,
		"chain_count": chains.size(),
		"rest_local": rest_local,
		"indices": raw_idx,
		"ribbon_quads": quads,
		"base_alpha": base_alpha,
		"eff_alpha": base_alpha.duplicate(),
		"depth_t": depth_t,
		"max_travel_m": 0.14 if part_id == "hair" else 0.19,
		"pos": pos,
		"prev": prev,
		"targets": targets,
		"chains": chains,
		"std_vertical": std_vertical,
		"std_lateral": std_lateral,
		"std_shear": std_shear,
		"bend_links": bend_links,
		"chain_bend_links": chain_bend_links,
		"span_midpoints": span_midpoints,
		"bend_hinges": _make_bend_hinges(raw_idx),
		"stretch_links": stretch_links,
		"stitch_links": stitch_links,
		"params": params,
		"param_curves": {},
		"alpha_curve": {},
		"disabled_roots": {},
		"part_center": part_center,
		"bone_map": bone_map,
		"bend_direction_gain": clampf(float(part_spec.get("bendDirectionGain", 0.0)), 0.0, 0.3),
		"flow_exponent": clampf(float(part_spec.get("flowExponent", 0.02 if part_id == "tail" else 0.5)), 0.01, 1.0),
		"flow_turn": clampf(float(part_spec.get("flowTurn", 0.0)), 0.0, 0.25),
		"release_speed": maxf(0.0, float(part_spec.get("releaseSpeed", 1.27 if part_id == "hair" else 0.0))),
		"edge_restore": clampf(float(part_spec.get("edgeRestore", 0.0)), 0.0, 0.85),
		"flow_rate": clampf(float(part_spec.get("flowRate", 1.0)), 0.1, 10.0),
		"flow_damping": clampf(float(part_spec.get("flowDrag", 0.0)), 0.0, 40.0),
		"bridge_thighs": bool(part_spec.get("bridgeThighs", false)),
		"skin_clearance": float(part_spec.get("skinClearanceM", .009 if part_id == "hair" else 0.0)),
		"back_clearance": float(part_spec.get("backClearanceM", 0.0)),
		"last_anchor_pos": _skeleton.get_bone_global_rest(anchor_bi).origin,
		"last_anchor_basis": _skeleton.get_bone_global_rest(anchor_bi).basis,
		"last_skeleton_transform": _skeleton.global_transform,
		"step_accum": 0.0,
		"fresh_pose": true,
	}
	_refresh_spring_settings(part)
	_refresh_part_alpha(part)
	if not part.detail and part_spec.has("centerlines"):
		_prepare_skin_support(part)
	var follow := 0.38 if part_id == "hair" else 0.32
	if not bool(bone_map.call("configure_segments", part.chains, shared_grid, part_center, follow)):
		push_error("EzClothBoneMap could not configure %s bone chains" % part_id)
		return {}
	return part


static func _edge_key(a: int, b: int) -> Vector2i:
	return Vector2i(mini(a, b), maxi(a, b))


static func _make_bend_hinges(indices: PackedInt32Array) -> Array[Vector4i]:
	var wings := {}
	var hinges: Array[Vector4i] = []
	for t in range(0, indices.size() - 2, 3):
		for corner in 3:
			var edge := _edge_key(indices[t + corner], indices[t + (corner + 1) % 3])
			var opposite := indices[t + (corner + 2) % 3]
			if wings.has(edge):
				var other := int(wings[edge])
				if other != opposite:
					hinges.append(Vector4i(edge.x, edge.y, other, opposite))
			else:
				wings[edge] = opposite
	return hinges


static func _row_center(verts: PackedVector3Array, row: Vector2i, fallback: Vector3) -> Vector3:
	if row.x < 0:
		return fallback
	if row.y < 0:
		return verts[row.x]
	return (verts[row.x] + verts[row.y]) * 0.5


static func _quad_side_point(verts: PackedVector3Array, head_row: Vector2i, tail_row: Vector2i, head: Vector3) -> Vector3:
	var head_width := verts[head_row.y] - verts[head_row.x]
	var tail_width := verts[tail_row.y] - verts[tail_row.x]
	return head + (head_width + tail_width) * 0.25


static func _ribbon_row_connection(previous: Vector2i, candidate: Vector2i, edges: Dictionary) -> Vector2i:
	var xx := edges.has(_edge_key(previous.x, candidate.x))
	var xy := edges.has(_edge_key(previous.x, candidate.y))
	var yx := edges.has(_edge_key(previous.y, candidate.x))
	var yy := edges.has(_edge_key(previous.y, candidate.y))
	# Both rails and a diagonal belong to the two triangles between these rows.
	if xx and yy and (xy or yx):
		return candidate
	if xy and yx and (xx or yy):
		return Vector2i(candidate.y, candidate.x)
	return Vector2i(-1, -1)


func _proxy_rest_vertices(mesh: MeshInstance3D, arrays: Array, raw: PackedVector3Array) -> PackedVector3Array:
	var mesh_to_skeleton := _skeleton.global_transform.affine_inverse() * mesh.global_transform
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES] if arrays[Mesh.ARRAY_BONES] is PackedInt32Array else PackedInt32Array()
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS] if arrays[Mesh.ARRAY_WEIGHTS] is PackedFloat32Array else PackedFloat32Array()
	var binds := {}
	var influences := 0
	if mesh.skin != null and not bones.is_empty() and bones.size() == weights.size():
		influences = int(float(bones.size()) / float(raw.size()))
		for bind_index in mesh.skin.get_bind_count():
			var bone_index := mesh.skin.get_bind_bone(bind_index)
			if bone_index < 0:
				bone_index = _skeleton.find_bone(mesh.skin.get_bind_name(bind_index))
			if bone_index >= 0 and bone_index < _skeleton.get_bone_count():
				binds[bind_index] = _skeleton.get_bone_global_rest(bone_index) * mesh.skin.get_bind_pose(bind_index)
	var rest := PackedVector3Array()
	rest.resize(raw.size())
	for vi in raw.size():
		var weighted := Vector3.ZERO
		var total_weight := 0.0
		for influence in influences:
			var slot := vi * influences + influence
			var weight := weights[slot]
			if weight <= 0.0 or not binds.has(bones[slot]):
				continue
			var bind: Transform3D = binds[bones[slot]]
			weighted += (bind * raw[vi]) * weight
			total_weight += weight
		rest[vi] = weighted / total_weight if total_weight > 0.0 else mesh_to_skeleton * raw[vi]
	return rest


func _rebuild_shared_grid(part_spec: Dictionary, source: PackedVector3Array, source_colors: PackedColorArray, chain_map: Dictionary, chain_ids: Array, closed_loop: bool) -> Dictionary:
	var grid_rows: Variant = part_spec.get("gridRows")
	var grid_vertices: Variant = part_spec.get("gridVertices")
	if not grid_rows is Array or grid_rows.size() != chain_ids.size() or not grid_vertices is Array:
		return {}
	if closed_loop and chain_ids.size() < 3:
		return {}
	var vertex_count: int = grid_vertices.size()
	var alpha := PackedFloat32Array()
	alpha.resize(vertex_count)
	alpha.fill(-1.0)
	var rows_by_chain := {}
	var triangles := PackedInt32Array()
	var quads: Array[Vector4i] = []
	var panel_starts := PackedInt32Array(part_spec.get("panelStarts", [0]))
	if panel_starts.is_empty() or panel_starts[0] != 0 or (closed_loop and panel_starts.size() > 1):
		return {}
	var prior_column: Array[Vector2i] = []
	for ci in chain_ids.size():
		var cid: int = chain_ids[ci]
		var raw_rows: Variant = grid_rows[ci]
		var bone_count: int = chain_map[cid].size()
		if not raw_rows is Array or raw_rows.size() != bone_count + 1:
			return {}
		if not prior_column.is_empty() and raw_rows.size() != prior_column.size():
			return {}
		var rows: Array[Vector2i] = []
		for ri in raw_rows.size():
			var raw_row: Variant = raw_rows[ri]
			if not raw_row is Array or raw_row.size() != 2:
				return {}
			var row := Vector2i(int(raw_row[0]), int(raw_row[1]))
			if row.x < 0 or row.x >= vertex_count or row.y < 0 or row.y >= vertex_count or row.x == row.y:
				return {}
			if ci > 0 and ((prior_column[ri].y == row.x) == panel_starts.has(ci)):
				return {}
			var depth := float(ri) / float(bone_count)
			for vi in [row.x, row.y]:
				if alpha[vi] >= 0.0 and not is_equal_approx(alpha[vi], depth):
					return {}
				alpha[vi] = depth
			if not rows.is_empty():
				var prior := rows[-1]
				quads.append(Vector4i(prior.x, prior.y, row.y, row.x))
				triangles.append_array(PackedInt32Array([prior.x, prior.y, row.y, prior.x, row.y, row.x]))
			rows.append(row)
		rows_by_chain[cid] = rows
		prior_column = rows
	var first_column: Array[Vector2i] = rows_by_chain[chain_ids[0]]
	for ri in first_column.size():
		if (first_column[ri].x == prior_column[ri].y) != closed_loop:
			return {}

	# The authored grid supplies particle identity; glTF may duplicate the same
	# particle across several normals. Recover skinned rest coordinates and alpha.
	var verts := PackedVector3Array()
	verts.resize(vertex_count)
	var model_to_skeleton := _skeleton.global_transform.affine_inverse() * _model_root.global_transform
	for vi in vertex_count:
		var authored := _arr_to_vec3(grid_vertices[vi], Vector3.INF)
		if not authored.is_finite() or alpha[vi] < 0.0:
			return {}
		var point := model_to_skeleton * authored
		verts[vi] = point
		var nearest := -1
		var best_d2 := 0.001 * 0.001
		for si in source.size():
			var d2 := point.distance_squared_to(source[si])
			if d2 < best_d2:
				nearest = si
				best_d2 = d2
		if nearest >= 0:
			verts[vi] = source[nearest]
			if alpha[vi] > 0.0 and nearest < source_colors.size():
				alpha[vi] = clampf(source_colors[nearest].a, 0.0, 1.0)
	return {"verts": verts, "alpha": alpha, "indices": triangles, "quads": quads, "rows": rows_by_chain}


static func _walk_ribbon(candidates_by_row: Array, edges: Dictionary, path: Array[Vector2i], used: Dictionary) -> bool:
	if path.size() == candidates_by_row.size():
		return true
	for candidate: Dictionary in candidates_by_row[path.size()]:
		var edge: Vector2i = candidate["edge"]
		if used.has(edge.x) or used.has(edge.y):
			continue
		if not path.is_empty():
			edge = _ribbon_row_connection(path[-1], edge, edges)
			if edge.x < 0:
				continue
		used[edge.x] = true
		used[edge.y] = true
		path.append(edge)
		if _walk_ribbon(candidates_by_row, edges, path, used):
			return true
		path.pop_back()
		used.erase(edge.x)
		used.erase(edge.y)
	return false


func _rebuild_ribbon_mesh(source: PackedVector3Array, alphas: PackedFloat32Array, indices: PackedInt32Array, chain_map: Dictionary, chain_ids: Array) -> Dictionary:
	# glTF can split the normals of a ribbon at a quad boundary. Match positions
	# during discovery, then allocate particles independently for each chain.
	var positions := {}
	var weld := PackedInt32Array()
	weld.resize(source.size())
	for vi in source.size():
		var key := Vector3i((source[vi] * 100000.0).round())
		if not positions.has(key):
			positions[key] = vi
		weld[vi] = int(positions[key])
	var edges := {}
	var edge_centers := {}
	for t in range(0, indices.size() - 2, 3):
		for e in 3:
			var a := weld[indices[t + e]]
			var b := weld[indices[t + (e + 1) % 3]]
			if a != b:
				var edge := _edge_key(a, b)
				edges[edge] = true
				edge_centers[edge] = (source[a] + source[b]) * 0.5

	var rows_by_chain := {}
	var verts := PackedVector3Array()
	var alpha := PackedFloat32Array()
	var triangles := PackedInt32Array()
	var quads: Array[Vector4i] = []
	for cid in chain_ids:
		var bones: Array = chain_map[cid]
		var candidates_by_row := []
		for row_index in range(bones.size() + 1):
			var bone_rest := _skeleton.get_bone_global_rest(int(bones[mini(row_index, bones.size() - 1)]["bi"]))
			var is_tip := row_index == bones.size()
			var candidates: Array[Dictionary] = []
			for candidate: Vector2i in edges:
				var center: Vector3 = edge_centers[candidate]
				var score := bone_rest.origin.distance_squared_to(center)
				if not is_tip and score > 0.000001:
					continue
				if is_tip:
					var direction := (center - bone_rest.origin).normalized()
					score += (1.0 - direction.dot(bone_rest.basis.y.normalized())) * 0.01
				candidates.append({"edge": candidate, "score": score})
			if candidates.is_empty():
				return {}
			candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) < float(b["score"]))
			candidates_by_row.append(candidates)

		# Distinct roots can occupy the same point. Continue along connected
		# triangles before deciding which root edge belongs to this bone chain.
		var source_rows: Array[Vector2i] = []
		if not _walk_ribbon(candidates_by_row, edges, source_rows, {}):
			return {}
		var rows: Array[Vector2i] = []
		for chosen in source_rows:
			var new_row := Vector2i(verts.size(), verts.size() + 1)
			verts.append(source[chosen.x])
			verts.append(source[chosen.y])
			alpha.append(alphas[chosen.x])
			alpha.append(alphas[chosen.y])
			if not rows.is_empty():
				var prior := rows[-1]
				quads.append(Vector4i(prior.x, prior.y, new_row.y, new_row.x))
				triangles.append_array(PackedInt32Array([prior.x, prior.y, new_row.y, prior.x, new_row.y, new_row.x]))
			rows.append(new_row)
		rows_by_chain[cid] = rows
	return {"verts": verts, "alpha": alpha, "indices": triangles, "quads": quads, "rows": rows_by_chain}


func apply_config(cfg: Dictionary) -> void:
	if cfg.is_empty():
		return
	if cfg.has("ezEnabled"):
		_enabled = bool(cfg["ezEnabled"])
	elif cfg.has("enabled"):
		_enabled = bool(cfg["enabled"])
	if cfg.has("motionMode"):
		_motion_mode = str(cfg["motionMode"])
	elif cfg.has("motion_mode"):
		_motion_mode = str(cfg["motion_mode"])
	if cfg.has("debugSimMesh"):
		_debug_sim_mesh = bool(cfg["debugSimMesh"])
	elif cfg.has("debug_sim_mesh"):
		_debug_sim_mesh = bool(cfg["debug_sim_mesh"])
	if cfg.has("debugBones"):
		_debug_bones = bool(cfg["debugBones"])
	elif cfg.has("debug_bones"):
		_debug_bones = bool(cfg["debug_bones"])
	if cfg.has("debugColliders"):
		_debug_colliders = bool(cfg["debugColliders"])
	elif cfg.has("debug_colliders"):
		_debug_colliders = bool(cfg["debug_colliders"])
	if cfg.has("gravityScale"):
		_gravity_scale = clampf(float(cfg["gravityScale"]), 0.0, 2.5)
	elif cfg.has("gravity_scale"):
		_gravity_scale = clampf(float(cfg["gravity_scale"]), 0.0, 2.5)
	if cfg.has("wind") and cfg["wind"] is Dictionary:
		var wd: Dictionary = cfg["wind"]
		if wd.has("strength"): _wind_strength = clampf(float(wd["strength"]), 0.0, 3.0)
		if wd.has("azimuth_deg"): _wind_az_deg = float(wd["azimuth_deg"])
		if wd.has("elevation_deg"): _wind_el_deg = clampf(float(wd["elevation_deg"]), -60.0, 60.0)
		if wd.has("gust"): _wind_gust = clampf(float(wd["gust"]), 0.0, 2.0)
		if wd.has("freq"): _wind_freq = clampf(float(wd["freq"]), 0.2, 16.0)
	if cfg.has("globalParams") and cfg["globalParams"] is Dictionary:
		var gp: Dictionary = cfg["globalParams"]
		if gp.has("radius_scale"):
			_radius_scale = clampf(float(gp["radius_scale"]), 0.75, 1.35)
	if cfg.has("parts") and cfg["parts"] is Dictionary:
		var pd_in: Dictionary = cfg["parts"]
		for pid in _parts:
			var src_v: Variant = pd_in.get(pid)
			if not (src_v is Dictionary):
				continue
			var src: Dictionary = src_v
			var part: Dictionary = _parts[pid]
			if src.has("enabled"):
				part["enabled"] = bool(src["enabled"])
			if src.has("params") and src["params"] is Dictionary:
				var dst_p: Dictionary = part["params"]
				var src_p: Dictionary = src["params"]
				if src_p.has("enable_local_range") and bool(src_p["enable_local_range"]) != bool(dst_p["enable_local_range"]):
					part["prev"] = (part["pos"] as PackedVector3Array).duplicate()
				for k in src_p.keys():
					if dst_p.has(k):
						dst_p[k] = src_p[k]
			if src.has("paramCurves") and src["paramCurves"] is Dictionary:
				part["param_curves"] = (src["paramCurves"] as Dictionary).duplicate(true)
			if src.has("params") or src.has("paramCurves"):
				_refresh_spring_settings(part)
			if src.has("alphaCurve") and src["alphaCurve"] is Dictionary:
				part["alpha_curve"] = (src["alphaCurve"] as Dictionary).duplicate(true)
			if src.has("rootBones") and src["rootBones"] is Array:
				var dis_map := {}
				var rb_list: Array = src["rootBones"]
				if not rb_list.is_empty():
					var allow_set := {}
					for rb_n in rb_list:
						allow_set[str(rb_n)] = true
					for ch in part["chains"]:
						var cname := str(ch["name"])
						if not allow_set.has(cname):
							dis_map[cname] = true
				part["disabled_roots"] = dis_map
			_refresh_part_alpha(part)
			var samples: Variant = src.get("heatPreview", [])
			part["heat_preview"] = samples if samples is Array and samples.size() == 33 else []

	if not _enabled and _active:
		_reset_to_rest()
	if _active:
		_update_live_colliders(0.0)
	_update_debug_overlays()


func reset_sim() -> void:
	_clock = 0.0
	if _active:
		_reset_to_rest()
		_update_live_colliders(0.0)
		_update_debug_overlays()


func _reset_to_rest() -> void:
	if _skeleton == null:
		return
	for bn in _body_bones.keys():
		var binfo: Dictionary = _body_bones[bn]
		for motion_d: Dictionary in binfo["bone_data"]:
			var bi := int(motion_d["idx"])
			_skeleton.set_bone_pose_position(bi, motion_d["rest_pos"])
			_skeleton.set_bone_pose_rotation(bi, motion_d["rest_rot"])
	_skeleton.force_update_all_bone_transforms()
	for pid in _parts.keys():
		var part: Dictionary = _parts[pid]
		var rest_l: PackedVector3Array = part["rest_local"]
		part["flow_drag"] = 0.0
		part["release_time"] = 0.0
		part["flow"] = Vector3.ZERO
		part["pos"] = rest_l.duplicate()
		part["prev"] = rest_l.duplicate()
		part["targets"] = rest_l.duplicate()
		part["step_accum"] = 0.0
		part["fresh_pose"] = true
		for ch in part["chains"]:
			for bd in ch["bones"]:
				var bi := int(bd["bi"])
				var rxf: Transform3D = bd["rest_local_xf"]
				_skeleton.set_bone_pose_position(bi, rxf.origin)
				_skeleton.set_bone_pose_rotation(bi, rxf.basis.get_rotation_quaternion().normalized())
	_skeleton.force_update_all_bone_transforms()


func simulate_to_time(time_s: float) -> void:
	if not _active:
		return
	reset_sim()
	if not _enabled:
		return
	var steps := clampi(int(round(time_s / FIXED_DT)), 1, 180)
	for i in steps:
		_step_fixed(FIXED_DT)
	_update_debug_overlays()


func step(delta: float) -> void:
	if not _active or _skeleton == null:
		return
	if not _enabled:
		_update_debug_overlays()
		return
	var dt := clampf(delta, 0.0, 0.05)
	if dt > 0.0:
		_step_fixed(dt)
		_update_debug_overlays()


func _refresh_part_alpha(part: Dictionary) -> void:
	var curve: Dictionary = part["alpha_curve"]
	var points := _curve_points(curve)
	if points.size() < 3 and not curve.is_empty():
		points = [
			Vector2(float(curve.get("fixed_end", 0.10)), 1.0),
			Vector2(float(curve.get("mid_x", 0.34)), clampf(float(curve.get("mid_y", 0.42)), 0.0, 1.0)),
			Vector2(float(curve.get("free_start", 0.56)), clampf(float(curve.get("free_floor", 0.20)), 0.0, 1.0)),
		]
	points.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)

	var base_alpha: PackedFloat32Array = part["base_alpha"]
	var effective := base_alpha.duplicate()
	var depth_t: PackedFloat32Array = part["depth_t"]
	var params: Dictionary = part["params"]
	if int(params.get("pin_mode", 0)) == 1:
		var rest: PackedVector3Array = part["rest_local"]
		var hi := -INF
		var lo := INF
		for point in rest:
			hi = maxf(hi, point.y)
			lo = minf(lo, point.y)
		var pin_y := lerpf(hi, lo, clampf(float(params.get("top_pin_band", 0.10)), 0.0, 0.5))
		for vi in effective.size():
			effective[vi] = 0.0 if depth_t[vi] == 0.0 or rest[vi].y >= pin_y else 1.0
	else:
		var cutoff := clampf(float(params.get("fixed_vertex_alpha", 10.0)), 0.0, 255.0) / 255.0
		for vi in effective.size():
			if effective[vi] <= cutoff:
				effective[vi] = 0.0
	if points.size() >= 3:
		var slopes := _curve_slopes(points)
		for vi in effective.size():
			effective[vi] *= 1.0 - _eval_alpha_curve(depth_t[vi], points, slopes)
	var disabled_roots: Dictionary = part["disabled_roots"]
	for chain: Dictionary in part["chains"]:
		if disabled_roots.has(chain["name"]):
			for row: Vector2i in chain["rows"]:
				if row.x >= 0:
					effective[row.x] = 0.0
				if row.y >= 0:
					effective[row.y] = 0.0
	var previous_alpha: PackedFloat32Array = part["eff_alpha"]
	var positions: PackedVector3Array = part["pos"]
	var previous_positions: PackedVector3Array = part["prev"]
	var targets: PackedVector3Array = part["targets"]
	for vi in effective.size():
		if not is_equal_approx(previous_alpha[vi], effective[vi]):
			if effective[vi] <= PIN_EPSILON or previous_alpha[vi] <= PIN_EPSILON:
				positions[vi] = targets[vi]
			previous_positions[vi] = positions[vi]
	part["pos"] = positions
	part["prev"] = previous_positions
	part["eff_alpha"] = effective


static func _curve_points(curve: Dictionary) -> Array[Vector2]:
	var points: Array[Vector2] = []
	var raw_points: Variant = curve.get("points")
	if raw_points is Array:
		for raw: Variant in raw_points:
			if raw is Dictionary and points.size() < 5:
				points.append(Vector2(clampf(float(raw.get("x", 0.0)), 0.0, 1.0), clampf(float(raw.get("y", 0.0)), 0.0, 1.0)))
	points.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	return points


static func _curve_slopes(points: Array[Vector2]) -> PackedFloat32Array:
	var secants := PackedFloat32Array()
	for i in range(points.size() - 1):
		var diff := points[i + 1] - points[i]
		secants.append(diff.y / maxf(1e-6, diff.x))
	var slopes := PackedFloat32Array([secants[0]])
	for i in range(1, secants.size()):
		var a := secants[i - 1]
		var b := secants[i]
		slopes.append(2.0 / (1.0 / a + 1.0 / b) if a * b > 0.0 else 0.0)
	slopes.append(secants[-1])
	return slopes


static func _spring_value(key: String, params: Dictionary, samples: Dictionary, a: int, b := -1) -> float:
	var value := float(params[key])
	if key == "local_range_max_cm" and value < 0.0:
		return -1.0
	if samples.has(key):
		var scale: PackedFloat32Array = samples[key]
		value *= (scale[a] + scale[b]) * 0.5 if b >= 0 else scale[a]
	var bounds: Vector2 = SPRING_PARAM_RANGES[key]
	return clampf(value, bounds.x, bounds.y)


func _refresh_spring_settings(part: Dictionary) -> void:
	var depths: PackedFloat32Array = part["depth_t"]
	var curves: Dictionary = part["param_curves"]
	var samples := {}
	for key in curves:
		if not SPRING_PARAM_RANGES.has(key) or not curves[key] is Dictionary:
			continue
		var curve: Dictionary = curves[key]
		var points := _curve_points(curve)
		if points.size() < 3:
			continue
		var lower := float(curve.get("y_min", 0.0))
		var upper := float(curve.get("y_max", 1.0))
		if not is_finite(lower) or not is_finite(upper) or upper <= lower:
			continue
		var slopes := _curve_slopes(points)
		var values := PackedFloat32Array()
		for depth in depths:
			values.append(lerpf(lower, upper, _eval_alpha_curve(depth, points, slopes)))
		samples[key] = values
	part["applied_param_curve_keys"] = samples.keys()

	var params: Dictionary = part["params"]
	var settings := {}
	for family in [["std_vertical", "stiffness", 0.85], ["std_lateral", "lateral_stiffness", 0.65], ["std_shear", "shear_stiffness", 0.55]]:
		var weights := PackedVector3Array()
		var active := PackedInt32Array()
		for link: Array in part[family[0]]:
			var a := int(link[0])
			var b := int(link[1])
			var stiffness := _spring_value(family[1], params, samples, a, b) * float(family[2])
			var stretch := _spring_value("stretch_limit", params, samples, a, b)
			var compression := _spring_value("compression_limit", params, samples, a, b)
			weights.append(Vector3(stiffness, stretch, minf(stretch, compression)))
		settings[family[0]] = weights
		for i in weights.size():
			if weights[i].x > 0.002:
				active.append(i)
		settings[family[0] + "_active"] = active
	for family in ["bend_links", "chain_bend_links"]:
		var bend := PackedVector3Array()
		var active := PackedInt32Array()
		for link: Array in part[family]:
			var a := int(link[0])
			var b := int(link[1])
			var stiffness := _spring_value("bend_stiffness", params, samples, a, b) * 0.55
			var curvature := _spring_value("bend_curvature", params, samples, a, b)
			var flatness := _spring_value("bend_flatness", params, samples, a, b)
			var extent := lerpf(curvature, 1.15, flatness)
			bend.append(Vector3(stiffness, extent, minf(extent, 1.0)))
		settings[family] = bend
		for i in bend.size():
			if bend[i].x > 0.002:
				active.append(i)
		settings[family + "_active"] = active
	var hinges := PackedVector2Array()
	var hinges_active := PackedInt32Array()
	for edge: Vector4i in part["bend_hinges"]:
		var stiffness := _spring_value("bend_stiffness", params, samples, edge.x, edge.y)
		var max_angle := _spring_value("bend_max_angle_deg", params, samples, edge.x, edge.y)
		hinges.append(Vector2(stiffness, deg_to_rad(max_angle)))
		if stiffness > 0.005 and max_angle < 179.999:
			hinges_active.append(hinges.size() - 1)
	settings["bend_hinges"] = hinges
	settings["bend_hinges_active"] = hinges_active
	var stretch := PackedVector2Array()
	var stretch_active := PackedInt32Array()
	for link: Array in part["stretch_links"]:
		var vi := int(link[1])
		var stiffness := _spring_value("stretch_stiffness", params, samples, vi)
		var rigid := _spring_value("stretch_rigid_factor", params, samples, vi)
		var allowed := _spring_value("allowed_stretch", params, samples, vi)
		stretch.append(Vector2(lerpf(stiffness, 1.0, rigid) * 0.7 if stiffness > 0.002 else 0.0, 1.0 + allowed))
		if stiffness > 0.002:
			stretch_active.append(stretch.size() - 1)
	settings["stretch_links"] = stretch
	settings["stretch_links_active"] = stretch_active
	var stitch := PackedVector2Array()
	var stitch_active := PackedInt32Array()
	for link: Array in part["stitch_links"]:
		var a := int(link[0])
		var b := int(link[1])
		var stiffness := _spring_value("stitch_stiffness", params, samples, a, b) * 0.75
		var allowed := _spring_value("allowed_stitch_distance", params, samples, a, b)
		stitch.append(Vector2(stiffness, allowed))
		if stiffness > 0.002:
			stitch_active.append(stitch.size() - 1)
	settings["stitch_links"] = stitch
	settings["stitch_links_active"] = stitch_active
	var local := PackedVector3Array()
	var normal := PackedVector3Array()
	var local_active := PackedInt32Array()
	for vi in depths.size():
		local.append(Vector3(_spring_value("local_range_scale", params, samples, vi),
			_spring_value("local_range_max_cm", params, samples, vi), _spring_value("local_range_stiffness", params, samples, vi)))
		if local[vi].z > 0.0:
			local_active.append(vi)
		normal.append(Vector3(_spring_value("min_normal_dist", params, samples, vi),
			_spring_value("max_normal_dist", params, samples, vi), _spring_value("normal_stiffness", params, samples, vi)))
	settings["local_range"] = local
	settings["local_range_active"] = local_active
	settings["normal"] = normal
	part["spring_settings"] = settings


static func _eval_alpha_curve(t: float, points: Array[Vector2], slopes: PackedFloat32Array) -> float:
	if t <= points[0].x:
		return points[0].y
	for i in range(points.size() - 1):
		if t > points[i + 1].x:
			continue
		var width := maxf(1e-6, points[i + 1].x - points[i].x)
		var u := (t - points[i].x) / width
		var s := u * u * (3.0 - 2.0 * u)
		var y := lerpf(points[i].y, points[i + 1].y, s)
		y += width * u * (1.0 - u) * ((1.0 - u) * slopes[i] - u * slopes[i + 1])
		return clampf(y, 0.0, 1.0)
	return points[-1].y


func _apply_body_motion(t: float) -> void:
	# Reset core bones relative to rest poses first
	for bn in _body_bones.keys():
		var bi_d: Dictionary = _body_bones[bn]
		for motion_d: Dictionary in bi_d["bone_data"]:
			var motion_bi := int(motion_d["idx"])
			_skeleton.set_bone_pose_position(motion_bi, motion_d["rest_pos"])
			_skeleton.set_bone_pose_rotation(motion_bi, motion_d["rest_rot"])

	var rot_add := func(bn: String, axis_sk: Vector3, ang_deg: float) -> void:
		if not _body_bones.has(bn) or absf(ang_deg) < 0.001:
			return
		var bd: Dictionary = _body_bones[bn]
		for motion_d: Dictionary in bd["bone_data"]:
			var bi := int(motion_d["idx"])
			var rgb: Basis = motion_d["rest_g_basis"]
			# Transform desired skeleton-space axis into bone-local space so motion is roll-independent!
			var local_ax := (rgb.transposed() * axis_sk).normalized()
			var base_q: Quaternion = _skeleton.get_bone_pose_rotation(bi)
			var dq := Quaternion(local_ax, deg_to_rad(ang_deg))
			_skeleton.set_bone_pose_rotation(bi, (base_q * dq).normalized())

	var pos_add := func(bn: String, offset_sk: Vector3) -> void:
		if not _body_bones.has(bn):
			return
		var bd: Dictionary = _body_bones[bn]
		var bi := int(bd["idx"])
		var pb: Basis = bd["parent_rest_basis"]
		_skeleton.set_bone_pose_position(bi, (bd["rest_pos"] as Vector3) + pb.transposed() * offset_sk)

	match _motion_mode:
		"static":
			pass
		"idle_breeze":
			var b1 := sin(t * 1.45)
			var b2 := sin(t * 0.90)
			pos_add.call("Hips", Vector3(b2 * 0.014, b1 * 0.008, 0.0))
			rot_add.call("Hips", Vector3.FORWARD, b2 * 2.5)
			rot_add.call("Spine", Vector3.UP, b2 * 3.8)
			rot_add.call("Chest", Vector3.RIGHT, b1 * 2.2)
			rot_add.call("Head", Vector3.UP, sin(t * 1.05 + 0.5) * 6.5)
			rot_add.call("Head", Vector3.FORWARD, sin(t * 0.72) * 2.8)
		"turn_sway":
			var sw := sin(t * 2.35)
			var sw2 := sin(t * 4.70)
			pos_add.call("Hips", Vector3(sw * 0.055, absf(sw2) * 0.014, 0.0))
			rot_add.call("Hips", Vector3.UP, sw * 28.0)
			rot_add.call("Hips", Vector3.FORWARD, sw * 5.0)
			rot_add.call("Spine", Vector3.UP, sw * 14.0)
			rot_add.call("Head", Vector3.UP, -sw * 18.0)
			rot_add.call("L_UpperLeg", Vector3.RIGHT, sw * 10.0)
			rot_add.call("R_UpperLeg", Vector3.RIGHT, -sw * 10.0)
		"walk_cycle":
			var w := t * 4.8
			var ph := sin(w)
			var bo := absf(sin(w))
			pos_add.call("Hips", Vector3(sin(w) * 0.018, bo * 0.024 - 0.008, 0.0))
			rot_add.call("Hips", Vector3.UP, ph * 9.0)
			rot_add.call("Hips", Vector3.FORWARD, ph * 4.5)
			rot_add.call("Spine", Vector3.UP, -ph * 10.0)
			rot_add.call("Head", Vector3.UP, ph * 4.0)
			rot_add.call("L_UpperLeg", Vector3.RIGHT, ph * 34.0)
			rot_add.call("L_LowerLeg", Vector3.RIGHT, -maxf(0.0, -cos(w)) * 42.0)
			rot_add.call("R_UpperLeg", Vector3.RIGHT, -ph * 34.0)
			rot_add.call("R_LowerLeg", Vector3.RIGHT, -maxf(0.0, cos(w)) * 42.0)
			rot_add.call("L_UpperArm", Vector3.RIGHT, -ph * 18.0)
			rot_add.call("R_UpperArm", Vector3.RIGHT, ph * 18.0)
		"jump_bounce":
			var j := absf(sin(t * 3.1))
			pos_add.call("Hips", Vector3(0.0, j * 0.14, 0.0))
			rot_add.call("Spine", Vector3.RIGHT, (1.0 - j) * 7.0)
			rot_add.call("Head", Vector3.RIGHT, -(1.0 - j) * 5.0)
			rot_add.call("L_UpperLeg", Vector3.RIGHT, j * 22.0)
			rot_add.call("L_LowerLeg", Vector3.RIGHT, -j * 36.0)
			rot_add.call("R_UpperLeg", Vector3.RIGHT, j * 22.0)
			rot_add.call("R_LowerLeg", Vector3.RIGHT, -j * 36.0)
			rot_add.call("L_UpperArm", Vector3.FORWARD, -j * 22.0)
			rot_add.call("R_UpperArm", Vector3.FORWARD, j * 22.0)

	_skeleton.force_update_all_bone_transforms()


func _bone_world_pos(bname: String, offset := Vector3.ZERO) -> Vector3:
	var bi := _skeleton.find_bone(bname)
	if bi < 0:
		return Vector3.ZERO
	return _skeleton.get_bone_global_pose(bi) * offset


func _arr_to_vec3(v: Variant, fallback := Vector3.ZERO) -> Vector3:
	if v is Array and (v as Array).size() >= 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	return fallback


func _compute_colliders_rest() -> void:
	# Authored collider coordinates share the model frame with gridVertices.
	# Bone poses and solver particles live in Skeleton3D-local coordinates.
	var to_sk := _skeleton.global_transform.affine_inverse() * _model_root.global_transform
	var unit := to_sk.basis.x.length()
	var rotation := to_sk.basis.orthonormalized()
	_collider_defs.clear()
	_collider_counts = {"total": 0, "boxes": 0, "spheres": 0, "tapered": 0}
	var gp_v: Variant = _spec.get("groundPlane")
	if gp_v is Dictionary:
		var gp: Dictionary = gp_v
		_ground_enabled = bool(gp.get("enabled", true))
		_ground_y = float(gp.get("y", 0.0))
	else:
		_ground_enabled = true
		_ground_y = 0.0

	_ground_y = (to_sk * Vector3(0, _ground_y, 0)).y
	var cols_v: Variant = _spec.get("colliders")
	if not (cols_v is Array) or (cols_v as Array).is_empty():
		return
	var head_center_rest := Vector3.ZERO
	var has_head_sph := false
	for raw_v in (cols_v as Array):
		if not (raw_v is Dictionary):
			continue
		var raw: Dictionary = raw_v
		var ctype := str(raw.get("type", "sphere"))
		var cid := str(raw.get("id", ctype))
		var def := {
			"id": cid,
			"part": str(raw.get("part", "all")),
			"type": ctype,
		}
		if ctype == "sphere":
			var bn := str(raw.get("bone", "Head"))
			if not _body_bones.has(bn):
				continue
			var bd: Dictionary = _body_bones[bn]
			var ctr := to_sk * _arr_to_vec3(raw.center_rest, Vector3.ZERO) if raw.has("center_rest") else (bd["rest_g"] as Transform3D).origin
			var use_clamp := bool(raw.get("use_head_rest_clamp", false))
			def["bone_idx"] = int(bd["idx"])
			def["bone_rest_inv"] = bd["rest_g_inv"]
			def["center_rest"] = ctr
			def["radius"] = float(raw.get("radius", 0.06)) * unit
			def["use_head_rest_clamp"] = use_clamp
			_collider_defs.append(def)
			_collider_counts["spheres"] = int(_collider_counts["spheres"]) + 1
			if use_clamp:
				head_center_rest = ctr
				has_head_sph = true
		elif ctype == "box":
			var bn := str(raw.get("bone", "Chest"))
			if not _body_bones.has(bn):
				continue
			var bd: Dictionary = _body_bones[bn]
			var ctr := to_sk * _arr_to_vec3(raw.center_rest, Vector3.ZERO) if raw.has("center_rest") else (bd["rest_g"] as Transform3D).origin
			var half := _arr_to_vec3(raw.get("half_extents"), Vector3(0.09, 0.08, 0.06))
			var pitch_deg := float(raw.get("pitch_deg", 0.0))
			def["bone_idx"] = int(bd["idx"])
			def["bone_rest_inv"] = bd["rest_g_inv"]
			def["rest_xf"] = Transform3D(rotation * Basis(Vector3.RIGHT, deg_to_rad(pitch_deg)), ctr)
			def["half_extents"] = half * unit
			def["hair_z_bias"] = int(raw.get("hair_z_bias", 0))
			_collider_defs.append(def)
			_collider_counts["boxes"] = int(_collider_counts["boxes"]) + 1
		elif ctype == "tapered_capsule" or ctype == "capsule":
			var bna := str(raw.get("bone_a", "Hips"))
			var bnb := str(raw.get("bone_b", bna))
			if not _body_bones.has(bna) or not _body_bones.has(bnb):
				continue
			var bda: Dictionary = _body_bones[bna]
			var bdb: Dictionary = _body_bones[bnb]
			def["type"] = "tapered_capsule"
			def["bone_a_idx"] = int(bda["idx"])
			def["bone_b_idx"] = int(bdb["idx"])
			def["bone_a_rest_inv"] = bda["rest_g_inv"]
			def["bone_b_rest_inv"] = bdb["rest_g_inv"]
			def["p0_rest"] = to_sk * _arr_to_vec3(raw.p0_rest, Vector3.ZERO) if raw.has("p0_rest") else (bda["rest_g"] as Transform3D).origin
			def["p1_rest"] = to_sk * _arr_to_vec3(raw.p1_rest, Vector3.ZERO) if raw.has("p1_rest") else (bdb["rest_g"] as Transform3D).origin
			def["radius_a"] = float(raw.get("radius_a", 0.05)) * unit
			def["radius_b"] = float(raw.get("radius_b", 0.04)) * unit
			_collider_defs.append(def)
			_collider_counts["tapered"] = int(_collider_counts["tapered"]) + 1
	_collider_counts["total"] = _collider_defs.size()

	# Eve-style per-vertex rest radius clamp on head cranium sphere so bangs/scalp never pop outward
	for pid in _parts.keys():
		var part: Dictionary = _parts[pid]
		var rest_l: PackedVector3Array = part["rest_local"]
		var hr := PackedFloat32Array()
		hr.resize(rest_l.size())
		if has_head_sph and pid == "hair":
			for i in rest_l.size():
				hr[i] = maxf(0.0, rest_l[i].distance_to(head_center_rest) - 0.002)
		else:
			hr.fill(99.0)
		part["head_r_rest"] = hr


func _update_live_colliders(p_rad: float) -> void:
	_live_colliders.clear()
	if _skeleton == null:
		return
	var rs := _radius_scale
	for def in _collider_defs:
		var ct := str(def["type"])
		if ct == "sphere":
			var bi := int(def["bone_idx"])
			var gxf := _skeleton.get_bone_global_pose(bi)
			var ctr := gxf * ((def["bone_rest_inv"] as Transform3D) * (def["center_rest"] as Vector3))
			_live_colliders.append({
				"id": str(def["id"]),
				"part": str(def["part"]),
				"type": "sphere",
				"p0": ctr,
				"r0": float(def["radius"]) * rs + p_rad,
				"r_draw": float(def["radius"]) * rs,
				"use_head_rest_clamp": bool(def.get("use_head_rest_clamp", false)),
			})
		elif ct == "box":
			var bi := int(def["bone_idx"])
			var gxf := _skeleton.get_bone_global_pose(bi)
			var xf_live := (gxf * (def["bone_rest_inv"] as Transform3D)) * (def["rest_xf"] as Transform3D)
			var h_draw := (def["half_extents"] as Vector3) * rs
			var h_eff := h_draw + Vector3(p_rad, p_rad, p_rad)
			_live_colliders.append({
				"id": str(def["id"]),
				"part": str(def["part"]),
				"type": "box",
				"xf": xf_live,
				"inv_xf": xf_live.affine_inverse(),
				"half": h_eff,
				"half_draw": h_draw,
				"hair_z_bias": int(def.get("hair_z_bias", 0)),
			})
		else:
			var bia := int(def["bone_a_idx"])
			var bib := int(def["bone_b_idx"])
			var gxfa := _skeleton.get_bone_global_pose(bia)
			var gxfb := _skeleton.get_bone_global_pose(bib)
			var p0 := gxfa * ((def["bone_a_rest_inv"] as Transform3D) * (def["p0_rest"] as Vector3))
			var p1 := gxfb * ((def["bone_b_rest_inv"] as Transform3D) * (def["p1_rest"] as Vector3))
			_live_colliders.append({
				"id": str(def["id"]),
				"part": str(def["part"]),
				"type": "tapered_capsule",
				"p0": p0,
				"p1": p1,
				"r0": float(def["radius_a"]) * rs + p_rad,
				"r1": float(def["radius_b"]) * rs + p_rad,
				"r0_draw": float(def["radius_a"]) * rs,
				"r1_draw": float(def["radius_b"]) * rs,
			})


func _step_fixed(dt: float) -> void:
	var t0_us := Time.get_ticks_usec()
	_clock += dt
	_apply_body_motion(_clock)
	_update_live_colliders(0.0)

	var az := deg_to_rad(_wind_az_deg)
	var el := deg_to_rad(_wind_el_deg)
	var wind_dir := Vector3(cos(el) * sin(az), sin(el), cos(el) * cos(az)).normalized()
	# Convert world wind direction into Skeleton3D-local space
	var sk_inv_basis := _skeleton.global_transform.basis.orthonormalized().transposed()
	var wind_local_dir := (sk_inv_basis * wind_dir).normalized()
	var gust_wave := 1.0 + _wind_gust * (0.65 * sin(_clock * _wind_freq) + 0.35 * cos(_clock * _wind_freq * 1.73 + 1.1))
	var wind_vec_base := wind_local_dir * (_wind_strength * maxf(0.0, gust_wave) * 3.4)
	var grav_base := (sk_inv_basis * Vector3(0.0, -9.81 * _gravity_scale, 0.0))

	for pid in _parts:
		var part: Dictionary = _parts[pid]
		var pr: Dictionary = part["params"]
		var p_rad := clampf(float(pr.get("particle_radius", 0.8)), 0.0, 5.0) * 0.01
		_update_live_colliders(p_rad)

		if not bool(part["enabled"]):
			part["fresh_pose"] = true
			part["step_accum"] = 0.0
			for ch in part["chains"]:
				for bd in ch["bones"]:
					var bi := int(bd["bi"])
					var rxf: Transform3D = bd["rest_local_xf"]
					_skeleton.set_bone_pose_position(bi, rxf.origin)
					_skeleton.set_bone_pose_rotation(bi, rxf.basis.get_rotation_quaternion().normalized())
			continue

		var scaled_delta := dt * clampf(float(pr["slow_motion_factor"]), 0.05, 2.0)
		if bool(pr["use_fixed_timestep"]):
			var fixed_delta := 1.0 / clampf(float(pr["target_framerate"]), 15.0, 240.0)
			var accum := float(part["step_accum"]) + scaled_delta
			var tick_count := floori((accum + 0.00000001) / fixed_delta)
			part["step_accum"] = maxf(0.0, accum - tick_count * fixed_delta)
			for tick in tick_count:
				_solve_part(part, _live_colliders, grav_base, wind_vec_base, p_rad, fixed_delta)
			if tick_count > 0:
				_apply_part_bones(part)
		else:
			part["step_accum"] = 0.0
			_solve_part(part, _live_colliders, grav_base, wind_vec_base, p_rad, scaled_delta)
			_apply_part_bones(part)

	_skeleton.force_update_all_bone_transforms()
	_update_live_colliders(0.0)
	_last_solve_us = Time.get_ticks_usec() - t0_us


# Keep each side of a continuous skirt on its original side of a moving
# thigh. A nearest-point collision alone can push a panel through the leg
# when a long stride carries the capsule past the previous particle.
func _skirt_contacts(part: Dictionary, colliders: Array, anchor_delta: Transform3D) -> Array[Vector4]:
	var planes: Array[Vector4] = []
	var rest: PackedVector3Array = part.rest_local
	var center: Vector3 = part.part_center
	var inverse := anchor_delta.affine_inverse()
	for c: Dictionary in colliders:
		if not str(c.id).ends_with("_thigh"):
			continue
		var hip: Vector3 = inverse * c.p0
		var knee: Vector3 = inverse * c.p1
		var axis := knee - hip
		if absf(axis.y) < 0.001:
			continue
		var swing := smoothstep(0.035, 0.12, absf(axis.z))
		var back_clearance := float(part.get("back_clearance", 0.0)) * swing
		if swing <= 0.0 and not part.bridge_thighs:
			continue
		for i in rest.size():
			var v := rest[i]
			if v.y > hip.y + 0.02:
				continue
			var t := clampf((v.y - hip.y) / axis.y, 0.0, 1.0)
			var radius := lerpf(c.r0, c.r1, t)
			# Keep a continuous skirt from folding between the two thigh capsules.
			# A shared edge must clear the tangent even if both vertices are outside.
			if part.bridge_thighs and (v.x - center.x) * (hip.x - center.x) >= 0.0:
				var centerline := hip + axis * t
				var outside := maxf(0.0, absf(v.x - center.x) - absf(centerline.x - center.x))
				var face := signf(v.z - center.z)
				if outside < radius and absf(v.z - center.z) > 0.035:
					var limit := sqrt(radius * radius - outside * outside) + 0.007
					planes.append(Vector4(i, face, limit + (centerline.z - v.z) * face, 0))
			var dx := absf(v.x - hip.x)
			if dx >= radius:
				continue
			var side := signf(v.z - center.z)
			var gap := back_clearance * smoothstep(0.0, 0.035, radius - dx) * (1.0 - smoothstep(0.10, 0.21, hip.y - v.y))
			if side < 0.0 and gap > 0.0:
				planes.append(Vector4(i, side, gap, 0))
			if side * axis.z <= 0.0 or swing <= 0.0:
				continue
			var sign_z := signf(axis.z)
			var surface := (hip.z + axis.z * t) * sign_z + sqrt(radius * radius - dx * dx) * axis.length() / absf(axis.y)
			# Preserve the cloth's clearance on asymmetric thighs. Their joint
			# axis need not pass through the centre of the visible leg.
			var follow := absf(axis.z) * t * smoothstep(0.0, radius * 0.55, radius - dx)
			var travel := maxf(surface - v.z * sign_z, follow * 0.88) * swing + gap * swing
			if travel > 0:
				planes.append(Vector4(i, sign_z, travel, 0))
	return planes


# Vertex contacts alone miss coarse cells straddling a limb. Reject distant
# shapes before computing closest points. Move Verlet history with the edge.
func _solve_panel_edges(part: Dictionary, colliders: Array, pos: PackedVector3Array, prev: PackedVector3Array, pinned: PackedByteArray, pad: float, anchor: Transform3D) -> void:
	var edges: Array[Vector2i] = part.panel_edges
	var head: PackedFloat32Array = part.head_r_rest
	var bounds := AABB(pos[0], Vector3.ZERO)
	for point in pos:
		bounds = bounds.expand(point)
	for c: Dictionary in colliders:
		if c.part != "all" and c.part != part.id:
			continue
		var box: bool = c.type == "box"
		var sphere: bool = c.type == "sphere"
		var clamp_head: bool = sphere and part.id == "hair" and c.get("use_head_rest_clamp", false)
		var p0: Vector3 = c.get("p0", Vector3.ZERO)
		var p1: Vector3 = c.get("p1", p0)
		var r0 := float(c.get("r0", 0.0))
		var r1 := float(c.get("r1", r0))
		var axis := p1 - p0
		var inv_len := 1.0 / maxf(axis.length_squared(), 1e-8)
		var half: Vector3 = c.get("half", Vector3.ZERO)
		var xf: Transform3D = c.get("xf", Transform3D.IDENTITY)
		var inv: Transform3D = c.get("inv_xf", Transform3D.IDENTITY)
		var region := xf * AABB(-half, 2.0 * half) if box else AABB(p0, Vector3.ZERO).expand(p1).grow(maxf(r0, r1))
		if not region.intersects(bounds):
			continue
		var low := region.position
		var high := region.end
		# Keep wide open panels on their authored side of the legs. An edge
		# test alone cannot see a capsule passing through a triangle interior.
		if part.leg_guard and str(c.id).begins_with("leg_"):
			var inv_anchor := anchor.affine_inverse()
			var top := inv_anchor * p0
			var bottom := inv_anchor * p1
			var rest: PackedVector3Array = part.rest_local
			for i in pos.size():
				if pinned[i]:
					continue
				var pt := inv_anchor * pos[i]
				var t := clampf((pt.y-top.y)/(bottom.y-top.y),0.0,1.0) if absf(bottom.y-top.y)>0.001 else 0.0
				var center := top.lerp(bottom,t)
				var r := lerpf(r0,r1,t)
				var side := rest[i]-center
				var n := Vector3.ZERO
				if part.id == "tail":
					# Keep the trailing panel behind the hips as it lifts past the knee.
					n.z = -1.0
				elif absf(pt.y-center.y) > r:
					continue
				elif absf(side.z)>0.062:
					n.z = signf(side.z)
				elif rest[i].x * center.x > 0.0:
					n.x = signf(center.x)
				else:
					continue
				var extra := absf(pt.x-center.x) if n.z != 0.0 else absf(pt.z-center.z)
				var weight := 1.0 - smoothstep(r+0.025,r+0.13,extra)
				if part.id == "tail":
					weight = 1.0 - smoothstep(0.32,0.52,absf(pt.x))
				var depth := r - n.dot(pt-center) + (0.004 if part.id == "tail" else 0.0)
				if depth>0 and weight>0.0:
					var shift := anchor.basis * n * (minf(depth * weight,0.04) if part.id == "tail" else depth * weight)
					pos[i] += shift
					prev[i] += shift
		for edge in edges:
			var a := edge.x
			var b := edge.y
			if pinned[a] and pinned[b]:
				continue
			var start := pos[a]
			var end := pos[b]
			var hi := start.max(end)
			var lo := start.min(end)
			if hi.x < low.x or lo.x > high.x or hi.y < low.y or lo.y > high.y or hi.z < low.z or lo.z > high.z:
				continue
			var ab := end - start
			var u := 0.0
			var correction := Vector3.ZERO
			if box:
				var local := inv * start
				var delta := inv.basis * ab
				var enter := 0.0
				var leave := 1.0
				for k in 3:
					if absf(delta[k]) < 1e-8:
						if absf(local[k]) >= half[k]:
							leave = -1.0
							break
						continue
					var t0 := (-half[k] - local[k]) / delta[k]
					var t1 := (half[k] - local[k]) / delta[k]
					enter = maxf(enter, minf(t0,t1))
					leave = minf(leave, maxf(t0,t1))
				if leave <= enter:
					continue
				u = (enter + leave) * 0.5
				var hit := local + delta * u
				var gap := half - hit.abs()
				var face := gap.min_axis_index()
				var depth := gap[face] - (0.5 * pad if part.closed_loop else 0.0)
				if depth <= 0.0:
					continue
				correction = xf.basis[face] * (depth if hit[face] >= 0 else -depth)
			else:
				var t := 0.0
				var inv_ab := 1.0 / maxf(ab.length_squared(), 1e-8)
				if sphere:
					u = clampf((p0 - start).dot(ab) * inv_ab, 0.0, 1.0)
					if clamp_head:
						# Minimise distance squared minus interpolated rest radius squared.
						var dr := head[b] - head[a]
						var denom := ab.length_squared() - dr*dr
						if denom > 1e-8:
							var candidate := clampf(((p0-start).dot(ab)+head[a]*dr)/denom,0.0,1.0)
							var cap := r0 - 0.5*pad
							if head[a]+candidate*dr > cap and absf(dr)>1e-8:
								candidate = clampf((cap-head[a])/dr,0.0,1.0)
							if head[a]+u*dr < cap:
								u = candidate
				else:
					var pair := Geometry3D.get_closest_points_between_segments(start, end, p0, p1)
					u = clampf((pair[0] - start).dot(ab) * inv_ab, 0.0, 1.0)
					t = clampf((pair[1] - p0).dot(axis) * inv_len, 0.0, 1.0)
				var normal := start + ab * u - (p0 + axis * t)
				var radius := lerpf(r0, r1, t) - 0.5 * pad
				if clamp_head:
					radius = minf(radius,lerpf(head[a],head[b],u))
					if radius < 0.015:
						continue
				var depth := radius - normal.length()
				if depth <= 0.0:
					continue
				if normal.length_squared() < 1e-12:
					normal = prev[a].lerp(prev[b],u) - (p0 + axis * t)
				correction = normal.normalized() * depth
			var wa := 1.0 - u if pinned[a] == 0 else 0.0
			var wb := u if pinned[b] == 0 else 0.0
			correction /= maxf(wa * wa + wb * wb, 0.25)
			pos[a] += correction * wa
			pos[b] += correction * wb
			prev[a] += correction * wa
			prev[b] += correction * wb

	# A shoulder capsule can push a strand back into the torso on the last
	# iteration. Resolve the remaining box depth without adding velocity.
	if part.id == "hair":
		for c: Dictionary in colliders:
			if c.type != "box" or (c.part != "all" and c.part != part.id):
				continue
			var xf: Transform3D = c.xf
			var inv: Transform3D = c.inv_xf
			var half: Vector3 = c.half
			for i in pos.size():
				if pinned[i]:
					continue
				var local := inv * pos[i]
				var gap := half - local.abs()
				var face := gap.min_axis_index()
				if gap[face] <= 0:
					continue
				var shift := xf.basis[face] * (gap[face] if local[face] >= 0 else -gap[face])
				pos[i] += shift
				prev[i] += shift


func _solve_part(part: Dictionary, colliders: Array, grav_base: Vector3, wind_vec_base: Vector3, p_rad: float, dt: float) -> void:
	var pr: Dictionary = part["params"]
	var anchor_bi := int(part["anchor_bi"])
	var anchor_g := _skeleton.get_bone_global_pose(anchor_bi)
	var anchor_rest := _skeleton.get_bone_global_rest(anchor_bi)
	var anchor_delta := anchor_g * anchor_rest.affine_inverse()

	var rest_l: PackedVector3Array = part["rest_local"]
	var pos: PackedVector3Array = part["pos"]
	var prev: PackedVector3Array = part["prev"]
	var targets: PackedVector3Array = part["targets"]
	var eff_alpha: PackedFloat32Array = part["eff_alpha"]
	var max_travel_m := float(part["max_travel_m"])

	var n_verts := rest_l.size()

	var pinned := PackedByteArray()
	pinned.resize(n_verts)
	var cur_anchor_pos := anchor_g.origin
	var prev_anchor_pos: Vector3 = part["last_anchor_pos"]
	var w_damp_loc := clampf(float(pr.get("world_damp_loc", 0.35)), 0.0, 1.0)
	if bool(pr["use_blend_translation"]):
		var low := clampf(float(pr["min_translation_blend"]), 0.0, 1.0)
		var high := clampf(float(pr["max_translation_blend"]), low, 1.0)
		w_damp_loc = clampf(w_damp_loc, low, high)
	var w_damp_rot := clampf(float(pr.get("world_damp_rot", 0.4)), 0.0, 1.0)
	var skeleton_transform := _skeleton.global_transform
	var previous_skeleton_transform: Transform3D = part["last_skeleton_transform"]
	var prev_anchor_basis: Basis = part["last_anchor_basis"]
	var fresh_pose := bool(part["fresh_pose"])
	var teleport_velocity := clampf(float(pr["teleport_velocity"]), 0.0, 5000.0) * 0.01
	var previous_clock := float(part.get("last_step_clock", _clock - dt))
	if not fresh_pose and bool(pr["reset_after_teleport"]) and teleport_velocity > 0.0:
		var travel := (skeleton_transform * cur_anchor_pos).distance_to(previous_skeleton_transform * prev_anchor_pos)
		fresh_pose = travel / maxf(dt, _clock - previous_clock) >= teleport_velocity
	part["last_step_clock"] = _clock
	part["fresh_pose"] = false
	var pos_follow := cur_anchor_pos
	var rot_follow := Basis.IDENTITY
	if not fresh_pose:
		var previous_to_current := skeleton_transform.affine_inverse() * previous_skeleton_transform
		pos_follow = (previous_to_current * prev_anchor_pos).lerp(cur_anchor_pos, w_damp_loc)
		var frame_delta := previous_to_current.basis.orthonormalized()
		var previous_basis := frame_delta * prev_anchor_basis.orthonormalized()
		var anchor_turn := anchor_g.basis.orthonormalized() * previous_basis.transposed()
		rot_follow = Basis(Quaternion.IDENTITY.slerp(anchor_turn.get_rotation_quaternion(), w_damp_rot)) * frame_delta
	part["last_anchor_pos"] = cur_anchor_pos
	part["last_anchor_basis"] = anchor_g.basis
	part["last_skeleton_transform"] = skeleton_transform
	var substeps := clampi(int(pr.get("substeps", 2)), 1, 4)
	var iterations := clampi(int(pr.get("iterations", 3)), 1, 6)
	var sdt := dt / float(substeps)
	var previous_sdt := float(part.get("last_substep_dt", sdt))
	part["last_substep_dt"] = sdt

	for i in n_verts:
		targets[i] = anchor_delta * rest_l[i]
		if eff_alpha[i] <= PIN_EPSILON:
			pinned[i] = 1
			pos[i] = targets[i]
			prev[i] = targets[i]
		else:
			pinned[i] = 0
			if fresh_pose:
				pos[i] = targets[i]
				prev[i] = targets[i]
			else:
				var old_velocity := (pos[i] - prev[i]) * (sdt / previous_sdt)
				pos[i] = pos_follow + rot_follow * (pos[i] - prev_anchor_pos)
				prev[i] = pos[i] - rot_follow * old_velocity
	var damping := clampf(float(pr.get("damping", 0.035)), 0.0, 0.45)
	var friction := clampf(float(pr.get("particle_friction", 0.35)), 0.0, 1.0)
	var wind_scale := clampf(float(pr.get("wind_scale", 1.0)), 0.0, 3.0)
	var force_to_accel := 15.0 / clampf(float(pr["particle_mass"]), 0.01, 50.0)
	var use_topology := bool(pr["use_mesh_topology"])

	var en_std := bool(pr.get("enable_standard", true))
	var en_str := bool(pr.get("enable_stretch", true))
	var en_bnd := bool(pr.get("enable_bend", true))
	var en_stc := bool(pr.get("enable_stitch", true))
	var en_loc := bool(pr.get("enable_local_range", true))
	var sub_std := bool(pr.get("standard_use_substep", true))
	var sub_str := bool(pr.get("stretch_use_substep", true))
	var sub_bnd := bool(pr.get("bend_use_substep", true))
	var sub_stc := bool(pr.get("stitch_use_substep", true))
	var sub_col := bool(pr.get("use_substep_collidable", true))

	var use_min_n := bool(pr.get("use_min_normal_dist", false))
	var use_max_n := bool(pr.get("use_max_normal_dist", false))
	var settings: Dictionary = part["spring_settings"]
	var local_settings: PackedVector3Array = settings["local_range"]
	var normal_settings: PackedVector3Array = settings["normal"]

	var std_v: Array = part["std_vertical"]
	var std_l: Array = part["std_lateral"]
	var std_s: Array = part["std_shear"]
	var bend_family := "bend_links" if use_topology else "chain_bend_links"
	var bnd_l: Array = part[bend_family]
	var bnd_h: Array[Vector4i] = part["bend_hinges"]
	var str_l: Array = part["stretch_links"]
	var stc_l: Array = part["stitch_links"]
	var anchor_center := anchor_g.origin
	var authored_normal := (anchor_delta.basis * (part.outward as Vector3)).normalized()
	var backstops: PackedVector3Array = part.backstop_normals
	var pid_str := str(part["id"])
	var head_r_rest: PackedFloat32Array = part.get("head_r_rest", PackedFloat32Array())
	# Restore the direction of a bent span without changing its length or
	# applying Local Range to free tips. Scale with the local bend graph.
	var angular_gain := 0.0
	if en_bnd:
		angular_gain = float(part.bend_direction_gain) * minf(2.0, sdt * 120.0)
	var flow := Vector3.ZERO
	if angular_gain > 0.0:
		var target_flow := wind_vec_base * (wind_scale * force_to_accel)
		var load_factor := smoothstep(1.5, 8.0, target_flow.length())
		flow = (part.get("flow", Vector3.ZERO) as Vector3).move_toward(target_flow.normalized() * load_factor, dt * float(part.flow_rate))
	if pid_str == "tail":
		angular_gain *= lerpf(0.62, 1.0, smoothstep(0.0, 1.0, flow.length()))
	part["flow"] = flow
	# Keep damping for a short time after the wind load reaches zero.
	var loaded := flow.length_squared() > 0.0
	var drag := move_toward(float(part.get("flow_drag", 0.0)), 1.0 if loaded else 0.0, dt * (8.0 if loaded else 2.5))
	part["flow_drag"] = drag
	# Restore relative rail directions on unloading, independent of absolute Local Range.
	var restore := float(part.edge_restore) * (1.0 - smoothstep(0.0, 0.85, flow.length())) if en_std and angular_gain > 0.0 else 0.0
	# Limit only the release transient. Ordinary motion in calm air stays unrestricted.
	var releasing := wind_vec_base.is_zero_approx() or wind_scale == 0.0
	var release_time := maxf(0.0, float(part.get("release_time", 0.0)) - dt)
	if not releasing and loaded:
		release_time = 1.5
	part["release_time"] = release_time
	var max_step := float(part.release_speed) * sdt if releasing and release_time > 0.0 else 0.0
	# Ease the cap out after the transient rather than releasing it in a single step.
	if max_step > 0.0:
		max_step /= maxf(0.05, smoothstep(0.0, 0.25, release_time))
	var skirt_contacts: Array[Vector4] = []
	var skirt_forward := anchor_delta.basis.z.normalized()
	if pid_str == "skirt" and part.closed_loop:
		skirt_contacts = _skirt_contacts(part, colliders, anchor_delta)
	var y_floor := _ground_y + maxf(0.003, p_rad)

	for sub in substeps:
		var step_start := pos.duplicate() if max_step > 0.0 else PackedVector3Array()
		var final_substep := sub == substeps - 1
		var solve_collisions := sub_col or final_substep
		var active_colliders := colliders if solve_collisions else []
		# 1) Verlet integrate with gravity & turbulent wind
		var damp_mul := 1.0 - clampf(damping * (sdt / FIXED_DT) * 1.6, 0.0, 0.85)
		if angular_gain > 0.0 and drag > 0.0:
			damp_mul *= exp(-sdt * float(part.flow_damping) * drag)
		var sdt2 := sdt * sdt
		for i in n_verts:
			if pinned[i] == 1:
				pos[i] = targets[i]
				prev[i] = targets[i]
				continue
			var vel := (pos[i] - prev[i]) * damp_mul
			prev[i] = pos[i]
			# Subtle spatial phase variation so pleats & hair locks ripple organically
			var spatial := 0.72 + 0.56 * sin(float(i) * 0.93 + _clock * 3.1)
			var acc := (grav_base + wind_vec_base * (wind_scale * spatial * force_to_accel)) * eff_alpha[i]
			pos[i] += vel + acc * sdt2

		if angular_gain > 0.0:
			var spans: Array = part["chain_bend_links"]
			var strengths: PackedVector3Array = settings["chain_bend_links"]
			for idx in settings["chain_bend_links_active"]:
				var start := int(part.span_midpoints[idx]) if pid_str == "hair" else int(spans[idx][0])
				var end := int(spans[idx][1])
				if pinned[end] != 0:
					continue
				var span := pos[end] - pos[start]
				var rest_direction := (targets[end] - targets[start]).normalized()
				var pressure := flow.length() * pow(eff_alpha[end], float(part.flow_exponent))
				var heading := rest_direction.slerp(flow.normalized(), pressure * (0.92 if pid_str == "hair" else 1.0)) if pressure > 0.0001 else rest_direction
				var gain := angular_gain * strengths[idx].x
				if pid_str == "skirt":
					var depth := float(part.depth_t[end])
					gain = minf(0.35, gain * (1.0 + 7.5 * depth * depth * flow.length()))
				if float(part.flow_turn) > 0.0:
					gain += float(part.flow_turn) * flow.length()
				var desired := span.lerp(heading * span.length(), gain)
				pos[end] = pos[start] + desired.normalized() * span.length()

			# Preserve the card width orientation to prevent rail inversion on release.
			if pid_str in ["hair", "tail"]:
				for link in std_l:
					var a := int(link[0])
					var b := int(link[1])
					if pinned[a] == 1 or pinned[b] == 1:
						continue
					var twist := ((targets[b] - targets[a]) - (pos[b] - pos[a])) * angular_gain * (0.3 if pid_str == "hair" else 0.22)
					pos[a] -= twist
					pos[b] += twist

		# 2) Constraint relaxation iterations
		for _it in iterations:
			if en_std and (sub_std or final_substep):
				_solve_dist_links(pos, eff_alpha, std_v, settings["std_vertical"], settings["std_vertical_active"])
				if use_topology:
					_solve_dist_links(pos, eff_alpha, std_l, settings["std_lateral"], settings["std_lateral_active"])
					_solve_dist_links(pos, eff_alpha, std_s, settings["std_shear"], settings["std_shear_active"])
			if en_bnd and (sub_bnd or final_substep):
				_solve_dist_links(pos, eff_alpha, bnd_l, settings[bend_family], settings[bend_family + "_active"])
				if use_topology:
					_solve_bend_hinges(pos, eff_alpha, bnd_h, settings["bend_hinges"], settings["bend_hinges_active"])
			if en_stc and (sub_stc or final_substep):
				_solve_stitch_links(pos, eff_alpha, stc_l, settings["stitch_links"], settings["stitch_links_active"])
			if en_str and (sub_str or final_substep):
				_solve_tether_links(pos, eff_alpha, str_l, settings["stretch_links"], settings["stretch_links_active"])

			if restore > 0.0:
				for family in ["std_vertical", "std_lateral"]:
					var edges: Array = part[family]
					var weights: PackedVector3Array = settings[family]
					for ei in settings[family + "_active"]:
						var a := int(edges[ei][0])
						var b := int(edges[ei][1])
						if part.depth_t[a] > part.depth_t[b]:
							var swap := a
							a = b
							b = swap
						var correction := (targets[b] - targets[a] - (pos[b] - pos[a])) * restore * weights[ei].x
						if family == "std_lateral":
							correction *= 0.5
							if pinned[a] == 0:
								pos[a] -= correction
						if pinned[b] == 0:
							pos[b] += correction
			# Bound release speed relative to the moving anchor before body contact.
			if max_step > 0.0 and _it == iterations - 1:
				for vi in n_verts:
					if pinned[vi] == 0:
						pos[vi] = step_start[vi] + (pos[vi] - step_start[vi]).limit_length(max_step)
			# Collision against Eve-style tight colliders (3 spheres + 2 OBB boxes + 9 tapered capsules + ground plane)
			for c in active_colliders:
				var cpart := str(c.get("part", "all"))
				if cpart != "all" and cpart != pid_str:
					continue
				var ct := str(c["type"])
				if ct == "sphere":
					var cp0: Vector3 = c["p0"]
					var r_base := float(c["r0"])
					var use_hclamp := bool(c.get("use_head_rest_clamp", false)) and pid_str == "hair"
					for i in n_verts:
						if pinned[i] == 1:
							continue
						var r_eff := r_base
						if use_hclamp and i < head_r_rest.size():
							r_eff = minf(r_eff, head_r_rest[i])
							if r_eff < 0.015:
								continue
						var d := pos[i] - cp0
						var dist := d.length()
						if dist < r_eff:
							var n := d / maxf(dist, 1e-5) if dist > 1e-5 else Vector3.UP
							pos[i] = cp0 + n * r_eff
							var v_prev := pos[i] - prev[i]
							prev[i] = pos[i] - v_prev * (1.0 - friction * 0.35)
				elif ct == "box":
					var xf_b: Transform3D = c["xf"]
					var inv_b: Transform3D = c["inv_xf"]
					var half: Vector3 = c["half"]
					var z_bias := int(c.get("hair_z_bias", 0))
					for i in n_verts:
						if pinned[i] == 1:
							continue
						var lp := inv_b * pos[i]
						if absf(lp.x) < half.x and absf(lp.y) < half.y and absf(lp.z) < half.z:
							var dx := half.x - absf(lp.x)
							var dy := half.y - absf(lp.y)
							var dz := half.z - absf(lp.z)
							if pid_str == "hair" and z_bias == -1 and lp.z <= 0.015 and dz <= dx + 0.028:
								# Eve-style back-biased torso push so back hair glides behind torso cleanly
								lp.z = -half.z
							elif dx <= dz and dx <= dy:
								lp.x = half.x if lp.x >= 0.0 else -half.x
							elif dz <= dy:
								lp.z = half.z if lp.z >= 0.0 else -half.z
							else:
								lp.y = half.y if lp.y >= 0.0 else -half.y
							pos[i] = xf_b * lp
							var v_prev := pos[i] - prev[i]
							prev[i] = pos[i] - v_prev * (1.0 - friction * 0.35)
				else:
					var cp0: Vector3 = c["p0"]
					var cp1: Vector3 = c["p1"]
					var r0 := float(c["r0"])
					var r1 := float(c["r1"])
					var ab := cp1 - cp0
					var l2 := ab.length_squared()
					for i in n_verts:
						if pinned[i] == 1:
							continue
						var u := clampf((pos[i] - cp0).dot(ab) / l2, 0.0, 1.0) if l2 > 1e-8 else 0.0
						var center := cp0 + ab * u
						var rad := lerpf(r0, r1, u)
						var d := pos[i] - center
						var dist := d.length()
						if dist < rad:
							var n := d / maxf(dist, 1e-5) if dist > 1e-5 else Vector3.BACK
							pos[i] = center + n * rad
							var v_prev := pos[i] - prev[i]
							prev[i] = pos[i] - v_prev * (1.0 - friction * 0.35)

			# Local Range restore + Backstop / Normal Distance clamp
			if en_loc:
				for i in settings["local_range_active"]:
					if pinned[i] == 1:
						continue
					var tgt := targets[i]
					var diff := pos[i] - tgt
					var local := local_settings[i]
					var loc_stiff := local.z
					if loc_stiff > 0.002:
						pos[i] -= diff * (loc_stiff * 0.16)
						diff = pos[i] - tgt
					var max_r := eff_alpha[i] * max_travel_m * local.x
					if local.y >= 0.0:
						max_r = minf(max_r, local.y * 0.01)
					var dlen := diff.length()
					if dlen > max_r:
						pos[i] = tgt + diff * (max_r / dlen)
				if (use_min_n or use_max_n) and authored_normal.is_zero_approx():
					for i in n_verts:
						if pinned[i] == 1:
							continue
						var tgt := targets[i]
						var normal := normal_settings[i]
						var k_norm := normal.z
						if k_norm > 0.005:
							var out_n := tgt - anchor_center
							out_n.y = 0.0
							if out_n.length_squared() > 1e-6:
								out_n = out_n.normalized()
								var proj := (pos[i] - tgt).dot(out_n)
								if use_min_n and proj < normal.x:
									pos[i] += out_n * ((normal.x - proj) * k_norm)
								elif use_max_n and proj > normal.y:
									pos[i] += out_n * ((normal.y - proj) * k_norm)

			if solve_collisions and _it == iterations - 1 and not part.panel_edges.is_empty():
				_solve_panel_edges(part, active_colliders, pos, prev, pinned, p_rad, anchor_delta)
				# Contacts run after the release limiter. Preserve its velocity budget.
				if max_step > 0.0 and (pid_str == "hair" or part.leg_guard):
					for vi in n_verts:
						if pinned[vi] == 0:
							var capped := step_start[vi] + (pos[vi] - step_start[vi]).limit_length(max_step)
							prev[vi] += capped - pos[vi]
							pos[vi] = capped

			if solve_collisions and not skirt_contacts.is_empty():
				for contact in skirt_contacts:
					var index := int(contact.x)
					if pinned[index] != 0:
						continue
					var normal := skirt_forward * contact.y
					var gap := contact.z - (pos[index] - targets[index]).dot(normal)
					if gap > 0.0:
						pos[index] += normal * gap
						# Cancel inward velocity instead of accumulating a correction
						# in Verlet history on every solver iteration.
						prev[index] += normal * (pos[index] - prev[index]).dot(normal)

			# Keep above ground plane
			if _ground_enabled and solve_collisions:
				for i in n_verts:
					if pinned[i] == 0 and pos[i].y < y_floor:
						pos[i].y = y_floor
						var v_prev := pos[i] - prev[i]
						prev[i] = pos[i] - v_prev * (1.0 - friction * 0.45)

		# Edge contacts run after local springs. A small accessory must not
		# be pushed farther from its fitted surface than its authored cap.
		if en_loc and part.detail:
			for i in settings["local_range_active"]:
				var cap := local_settings[i].y
				if pinned[i] != 0 or cap < 0.0:
					continue
				var offset := pos[i] - targets[i]
				var correction := offset.limit_length(cap * .01) - offset
				pos[i] += correction
				prev[i] += correction

		# A detail can hang away from the body. Keep its original gap after
		# contact correction, in the rotating attachment frame, even on a hand.
		if en_loc and not authored_normal.is_zero_approx() and (use_min_n or use_max_n):
			for i in n_verts:
				if pinned[i] != 0:
					continue
				var limits := normal_settings[i]
				var axis := authored_normal if backstops.is_empty() else (anchor_delta.basis * backstops[i]).normalized()
				var projection := (pos[i] - targets[i]).dot(axis)
				var bound := projection
				if use_min_n:
					bound = maxf(bound, limits.x)
				if use_max_n:
					bound = minf(bound, limits.y)
				if bound != projection:
					var correction := axis * ((bound - projection) * limits.z)
					pos[i] += correction
					prev[i] += correction

	part["pos"] = pos
	part["prev"] = prev
	part["targets"] = targets


func _solve_dist_links(pos: PackedVector3Array, mobility: PackedFloat32Array, links: Array, settings: PackedVector3Array, active: PackedInt32Array) -> void:
	for i in active:
		var cfg := settings[i]
		var lk: Array = links[i]
		var a := int(lk[0])
		var b := int(lk[1])
		var wa := _inverse_mass(mobility[a])
		var wb := _inverse_mass(mobility[b])
		var total := wa + wb
		if total <= 0.0:
			continue
		var rest_len := float(lk[2])
		var d := pos[b] - pos[a]
		var dist := d.length()
		if dist < 1e-5:
			continue
		var target_len := clampf(dist, rest_len * cfg.z, rest_len * cfg.y)
		var err := dist - target_len
		if absf(err) < 1e-5:
			continue
		var corr := (d / dist) * (err * cfg.x / total)
		pos[a] += corr * wa
		pos[b] -= corr * wb


static func _inverse_mass(alpha: float) -> float:
	return alpha if alpha > PIN_EPSILON else 0.0


func _solve_bend_hinges(pos: PackedVector3Array, mobility: PackedFloat32Array, hinges: Array[Vector4i], settings: PackedVector2Array, active: PackedInt32Array) -> void:
	for i in active:
		var cfg := settings[i]
		var h := hinges[i]
		var wa := _inverse_mass(mobility[h.z])
		var wb := _inverse_mass(mobility[h.w])
		var total := wa + wb
		var origin := pos[h.x]
		var axis := pos[h.y] - origin
		if total <= 0.0 or axis.length_squared() < 1e-8:
			continue
		axis = axis.normalized()
		var first := pos[h.z] - origin
		var second := pos[h.w] - origin
		var along_first := axis * first.dot(axis)
		var along_second := axis * second.dot(axis)
		var radial_first := first - along_first
		var radial_second := second - along_second
		if minf(radial_first.length_squared(), radial_second.length_squared()) < 1e-8:
			continue
		var angle := atan2(axis.dot(radial_first.cross(-radial_second)), radial_first.dot(-radial_second))
		var excess := angle - clampf(angle, -cfg.y, cfg.y)
		if absf(excess) <= 0.00001:
			continue
		var correction := excess * cfg.x * 0.55 / total
		pos[h.z] = origin + along_first + radial_first.rotated(axis, correction * wa)
		pos[h.w] = origin + along_second + radial_second.rotated(axis, -correction * wb)


func _solve_stitch_links(pos: PackedVector3Array, mobility: PackedFloat32Array, links: Array, settings: PackedVector2Array, active: PackedInt32Array) -> void:
	for i in active:
		var cfg := settings[i]
		var lk: Array = links[i]
		var a := int(lk[0])
		var b := int(lk[1])
		var wa := _inverse_mass(mobility[a])
		var wb := _inverse_mass(mobility[b])
		var total := wa + wb
		if total <= 0.0:
			continue
		var max_len := float(lk[2]) + cfg.y
		var d := pos[b] - pos[a]
		var dist := d.length()
		if dist <= max_len or dist < 1e-5:
			continue
		var corr := (d / dist) * ((dist - max_len) * cfg.x / total)
		pos[a] += corr * wa
		pos[b] -= corr * wb


func _solve_tether_links(pos: PackedVector3Array, mobility: PackedFloat32Array, links: Array, settings: PackedVector2Array, active: PackedInt32Array) -> void:
	for i in active:
		var cfg := settings[i]
		var lk: Array = links[i]
		var root_vi := int(lk[0])
		var vi := int(lk[1])
		var weight := _inverse_mass(mobility[vi])
		if weight <= 0.0:
			continue
		var max_len := float(lk[2]) * cfg.y
		var d := pos[vi] - pos[root_vi]
		var dist := d.length()
		if dist > max_len and dist > 1e-5:
			pos[vi] -= (d / dist) * ((dist - max_len) * cfg.x * weight)


# Skinning can fold a wide card through its neighbour even when the two
# centre lines miss. Couple nearby render supports in bind space, retaining
# the independent particle dynamics and the pinned attachment.
func _prepare_skin_support(part: Dictionary) -> void:
	var supports: Array[Dictionary] = []
	var locations := PackedVector3Array()
	var normals := PackedVector3Array()
	var center := _skeleton.get_bone_global_rest(part.anchor_bi).origin
	for ch in part.chains:
		for bd in ch.bones:
			bd["support"] = supports.size()
			supports.append(bd)
			locations.append(bd.rest_g.origin)
			var radial: Vector3 = bd.rest_g.origin - center
			radial.y = 0.0
			normals.append(radial.normalized())
	var neighbors: Array[PackedVector3Array] = []
	var radius := .085 if part.id == "hair" else .095
	for i in supports.size():
		var nearby := PackedVector3Array()
		for j in supports.size():
			if i != j and locations[i].distance_squared_to(locations[j]) < radius * radius:
				var d := locations[i].distance_to(locations[j])
				nearby.append(Vector3(j, .9 * (1.0 - d / .1), d * .38))
		neighbors.append(nearby)
	part["skin_supports"] = supports
	part["skin_neighbors"] = neighbors
	part["skin_normals"] = normals


func _skin_offsets(part: Dictionary, anchor: Transform3D) -> PackedVector3Array:
	var raw := PackedVector3Array()
	var corrected := PackedVector3Array()
	var supports: Array = part.skin_supports
	var normals: PackedVector3Array = part.skin_normals
	var rest: PackedVector3Array = part.rest_local
	var pos: PackedVector3Array = part.pos
	for bd in supports:
		var pair: Vector2i = bd.head_row
		raw.append(_row_center(pos, pair, Vector3.ZERO) - anchor * _row_center(rest, pair, Vector3.ZERO))
	for i in supports.size():
		var offset := raw[i]
		var pair: Vector2i = supports[i].head_row
		if part.eff_alpha[pair.x] > 0.0:
			var total := 1.0
			for link: Vector3 in part.skin_neighbors[i]:
				offset += raw[int(link.x)] * link.y
				total += link.y
			offset /= total
		corrected.append(offset)
	# Limit differential motion across nearby skin influences without linking particles.
	for iteration in 2:
		var previous := corrected.duplicate()
		for i in supports.size():
			if part.eff_alpha[supports[i].head_row.x] <= 0.0:
				continue
			var change := Vector3.ZERO
			var count := 0
			for link: Vector3 in part.skin_neighbors[i]:
				var diff := previous[int(link.x)] - previous[i]
				if diff.length_squared() > link.z * link.z:
					change += diff - diff.limit_length(link.z)
					count += 1
			if count:
				corrected[i] += change * (.65 / count)
	# Apply the body-facing limit last so strain smoothing cannot pull a layer back inside.
	for i in supports.size():
		var vi: int = supports[i].head_row.x
		if part.eff_alpha[vi] <= 0.0:
			continue
		var normal := (anchor.basis * normals[i]).normalized()
		var depth: float = part.depth_t[vi]
		var allowance := .001 + .020 * depth * depth
		var clearance := float(part.skin_clearance) * smoothstep(.005, .065, corrected[i].length())
		var inward := corrected[i].dot(normal)
		if inward < clearance - allowance:
			corrected[i] += normal * (clearance - allowance - inward)
	return corrected


func _apply_part_bones(part: Dictionary) -> void:
	var pos: PackedVector3Array = part["pos"]
	var limit_deg := clampf(float((part["params"] as Dictionary).get("limit_angle", 85.0)), 0.0, 180.0)
	var anchor: Transform3D = _skeleton.get_bone_global_pose(part.anchor_bi) * _skeleton.get_bone_global_rest(part.anchor_bi).affine_inverse()
	var offsets := _skin_offsets(part, anchor) if part.has("skin_supports") else PackedVector3Array()
	var roots: Array[Transform3D] = []
	for ch in part["chains"]:
		var b_list: Array = ch["bones"]
		var root_parent := int(b_list[0]["parent_bi"])
		roots.append(_skeleton.get_bone_global_pose(root_parent) if root_parent >= 0 else Transform3D.IDENTITY)
	var local_poses: Array = part.bone_map.call("segment_poses", pos, offsets, anchor, roots, limit_deg)
	var pose_index := 0
	for ch in part["chains"]:
		for bd: Dictionary in ch["bones"]:
			if pose_index >= local_poses.size():
				push_error("EzClothBoneMap returned too few poses for %s" % str(part.id))
				return
			var local_xf: Transform3D = local_poses[pose_index]
			if local_xf.is_finite():
				var bi := int(bd["bi"])
				_skeleton.set_bone_pose_position(bi, local_xf.origin)
				_skeleton.set_bone_pose_rotation(bi, local_xf.basis.get_rotation_quaternion().normalized())
			pose_index += 1
	if pose_index != local_poses.size():
		push_error("EzClothBoneMap returned extra poses for %s" % str(part.id))


func _heat_color(a: float) -> Color:
	var t := clampf(a, 0.0, 1.0)
	if t < 0.5:
		return Color(1.0, t * 2.0, 0.14, 0.42)
	var u := (t - 0.5) * 2.0
	return Color(1.0 - u, 1.0, 0.14 + 0.86 * u, 0.42)


func _update_debug_overlays() -> void:
	if _skeleton == null or not _active:
		_dbg_sim_mi.visible = false
		_dbg_bones_mi.visible = false
		_dbg_col_mi.visible = false
		return

	var sk_xf := _skeleton.global_transform
	_dbg_sim_mi.global_transform = sk_xf
	_dbg_bones_mi.global_transform = sk_xf
	_dbg_col_mi.global_transform = sk_xf

	# 1) SimMesh translucent alpha heatmap + crisp wireframe
	_dbg_sim_mi.visible = _debug_sim_mesh
	if _debug_sim_mesh:
		_dbg_sim_imm.clear_surfaces()
		var drew_any := false
		for pid in _parts:
			var part: Dictionary = _parts[pid]
			var pos: PackedVector3Array = part["pos"]
			var idx: PackedInt32Array = part["indices"]
			var ea: PackedFloat32Array = part["eff_alpha"]
			var preview: Array = part.get("heat_preview", [])
			if not preview.is_empty():
				ea = ea.duplicate()
				var depth: PackedFloat32Array = part["depth_t"]
				for vi in ea.size():
					var x := clampf(depth[vi], 0.0, 1.0) * 32.0
					var lo := mini(floori(x), 31)
					ea[vi] = lerpf(float(preview[lo]), float(preview[lo + 1]), x - lo)
			if idx.size() < 3:
				continue
			drew_any = true
			_dbg_sim_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
			for t in range(0, idx.size() - 2, 3):
				for corner in [0, 1, 2]:
					var vi := idx[t + corner]
					_dbg_sim_imm.surface_set_color(_heat_color(ea[vi]))
					_dbg_sim_imm.surface_add_vertex(pos[vi])
			_dbg_sim_imm.surface_end()

			var wire_col: Color = PART_WIRE_COLORS.get(pid, Color(0.9, 0.65, 1.0))
			_dbg_sim_imm.surface_begin(Mesh.PRIMITIVE_LINES)
			var quads: Array[Vector4i] = part["ribbon_quads"]
			if quads.is_empty() or bool(part["shared_grid"]):
				for link: Array in part["std_vertical"]:
					_draw_sim_wire(pos[link[0]], pos[link[1]], wire_col)
				for link: Array in part["std_lateral"]:
					_draw_sim_wire(pos[link[0]], pos[link[1]], wire_col)
			else:
				for quad in quads:
					for corner in 4:
						_draw_sim_wire(pos[quad[corner]], pos[quad[(corner + 1) % 4]], wire_col)
			_dbg_sim_imm.surface_end()
		if not drew_any:
			_dbg_sim_mi.visible = false

	# 2) Planted cloth bone chains
	_dbg_bones_mi.visible = _debug_bones
	if _debug_bones:
		_dbg_bones_imm.clear_surfaces()
		_dbg_bones_imm.surface_begin(Mesh.PRIMITIVE_LINES)
		for pid in _parts:
			var part: Dictionary = _parts[pid]
			var pos: PackedVector3Array = part["pos"]
			var col: Color = PART_WIRE_COLORS.get(pid, Color(0.9, 0.65, 1.0))
			var tip_col := Color(0.95, 1.0, 1.0, 1.0)
			for ch in part["chains"]:
				var b_list: Array = ch["bones"]
				for k in b_list.size():
					var bi := int(b_list[k]["bi"])
					var p0 := _skeleton.get_bone_global_pose(bi).origin
					var p1 := _row_center(pos, b_list[k]["tail_row"], p0)
					_dbg_bones_imm.surface_set_color(col)
					_dbg_bones_imm.surface_add_vertex(p0)
					_dbg_bones_imm.surface_set_color(tip_col)
					_dbg_bones_imm.surface_add_vertex(p1)
					# Small joint tick cross
					var r := 0.008
					_dbg_bones_imm.surface_set_color(tip_col)
					_dbg_bones_imm.surface_add_vertex(p0 + Vector3(-r, 0, 0))
					_dbg_bones_imm.surface_set_color(tip_col)
					_dbg_bones_imm.surface_add_vertex(p0 + Vector3(r, 0, 0))
		_dbg_bones_imm.surface_end()

	# 3) Live Eve-style colliders (3 spheres + 2 OBB boxes + 9 tapered capsules + ground plane grid)
	_dbg_col_mi.visible = _debug_colliders
	if _debug_colliders:
		_dbg_col_imm.clear_surfaces()
		_dbg_col_imm.surface_begin(Mesh.PRIMITIVE_LINES)
		var col_cap := Color(0.22, 0.96, 0.56, 0.85)
		var col_box := Color(0.28, 0.92, 1.0, 0.92)
		var col_leg := Color(0.38, 0.96, 0.68, 0.82)
		var box_edges := [
			[0, 1], [1, 3], [3, 2], [2, 0],
			[4, 5], [5, 7], [7, 6], [6, 4],
			[0, 4], [1, 5], [2, 6], [3, 7],
		]
		for c in _live_colliders:
			var ct := str(c["type"])
			var cid := str(c.get("id", ""))
			if ct == "sphere":
				var c_draw := col_box if cid.begins_with("bust") else col_cap
				_draw_sphere_wire(c["p0"], float(c.get("r_draw", c["r0"])), c_draw)
			elif ct == "box":
				var xf_w: Transform3D = c["xf"]
				var h: Vector3 = c.get("half_draw", c["half"])
				var corners: Array[Vector3] = []
				for sx in [-1.0, 1.0]:
					for sy in [-1.0, 1.0]:
						for sz in [-1.0, 1.0]:
							corners.append(xf_w * Vector3(sx * h.x, sy * h.y, sz * h.z))
				for e in box_edges:
					_dbg_col_imm.surface_set_color(col_box)
					_dbg_col_imm.surface_add_vertex(corners[int(e[0])])
					_dbg_col_imm.surface_set_color(col_box)
					_dbg_col_imm.surface_add_vertex(corners[int(e[1])])
			else:
				var c_draw := col_leg if cid.begins_with("leg") else col_cap
				_draw_tapered_capsule_wire(c["p0"], c["p1"], float(c.get("r0_draw", c["r0"])), float(c.get("r1_draw", c["r1"])), c_draw)

		if _ground_enabled:
			var y_g := _ground_y + 0.002
			var half_g := 0.78
			var divs := 8
			var step_g := (half_g * 2.0) / float(divs)
			var col_grid := Color(0.20, 0.94, 0.78, 0.62)
			var col_border := Color(0.32, 1.0, 0.84, 0.95)
			var col_norm := Color(0.45, 1.0, 0.88, 0.98)
			for gi in range(divs + 1):
				var off := -half_g + step_g * float(gi)
				var lc := col_border if (gi == 0 or gi == divs) else col_grid
				_dbg_col_imm.surface_set_color(lc); _dbg_col_imm.surface_add_vertex(Vector3(-half_g, y_g, off))
				_dbg_col_imm.surface_set_color(lc); _dbg_col_imm.surface_add_vertex(Vector3(half_g, y_g, off))
				_dbg_col_imm.surface_set_color(lc); _dbg_col_imm.surface_add_vertex(Vector3(off, y_g, -half_g))
				_dbg_col_imm.surface_set_color(lc); _dbg_col_imm.surface_add_vertex(Vector3(off, y_g, half_g))
			_dbg_col_imm.surface_set_color(col_norm); _dbg_col_imm.surface_add_vertex(Vector3(-0.08, y_g, 0.0))
			_dbg_col_imm.surface_set_color(col_norm); _dbg_col_imm.surface_add_vertex(Vector3(0.08, y_g, 0.0))
			_dbg_col_imm.surface_set_color(col_norm); _dbg_col_imm.surface_add_vertex(Vector3(0.0, y_g, -0.08))
			_dbg_col_imm.surface_set_color(col_norm); _dbg_col_imm.surface_add_vertex(Vector3(0.0, y_g, 0.08))
			var tip := Vector3(0.0, y_g + 0.14, 0.0)
			_dbg_col_imm.surface_set_color(col_norm); _dbg_col_imm.surface_add_vertex(Vector3(0.0, y_g, 0.0))
			_dbg_col_imm.surface_set_color(col_norm); _dbg_col_imm.surface_add_vertex(tip)
			for hp in [Vector3(0.025, -0.035, 0.0), Vector3(-0.025, -0.035, 0.0), Vector3(0.0, -0.035, 0.025), Vector3(0.0, -0.035, -0.025)]:
				_dbg_col_imm.surface_set_color(col_norm); _dbg_col_imm.surface_add_vertex(tip)
				_dbg_col_imm.surface_set_color(col_norm); _dbg_col_imm.surface_add_vertex(tip + hp)
		_dbg_col_imm.surface_end()


func _draw_sim_wire(p0: Vector3, p1: Vector3, color: Color) -> void:
	_dbg_sim_imm.surface_set_color(color)
	_dbg_sim_imm.surface_add_vertex(p0)
	_dbg_sim_imm.surface_set_color(color)
	_dbg_sim_imm.surface_add_vertex(p1)


func _draw_tapered_capsule_wire(wa: Vector3, wb: Vector3, ra: float, rb: float, col: Color) -> void:
	var axis := wb - wa
	if axis.length_squared() < 1e-8:
		_draw_sphere_wire(wa, maxf(ra, rb), col)
		return
	axis = axis.normalized()
	var ref_up := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.92 else Vector3.RIGHT
	var u := axis.cross(ref_up).normalized()
	var v := axis.cross(u).normalized()
	for dir_u in [u, -u, v, -v]:
		_dbg_col_imm.surface_set_color(col); _dbg_col_imm.surface_add_vertex(wa + dir_u * ra)
		_dbg_col_imm.surface_set_color(col); _dbg_col_imm.surface_add_vertex(wb + dir_u * rb)
	var segs := 14
	for pair in [[wa, ra, -axis], [wb, rb, axis]]:
		var c: Vector3 = pair[0]
		var rad := float(pair[1])
		var cap_dir: Vector3 = pair[2]
		for s in segs:
			var a0 := TAU * float(s) / float(segs)
			var a1 := TAU * float(s + 1) / float(segs)
			_dbg_col_imm.surface_set_color(col); _dbg_col_imm.surface_add_vertex(c + (u * cos(a0) + v * sin(a0)) * rad)
			_dbg_col_imm.surface_set_color(col); _dbg_col_imm.surface_add_vertex(c + (u * cos(a1) + v * sin(a1)) * rad)
		for side_vec in [u, v]:
			for s in 6:
				var a0 := PI * float(s) / 6.0
				var a1 := PI * float(s + 1) / 6.0
				_dbg_col_imm.surface_set_color(col); _dbg_col_imm.surface_add_vertex(c + (side_vec * cos(a0) + cap_dir * sin(a0)) * rad)
				_dbg_col_imm.surface_set_color(col); _dbg_col_imm.surface_add_vertex(c + (side_vec * cos(a1) + cap_dir * sin(a1)) * rad)


func _draw_sphere_wire(center_w: Vector3, rad: float, col: Color) -> void:
	var segs := 16
	for axes in [[Vector3.RIGHT, Vector3.UP], [Vector3.RIGHT, Vector3.BACK], [Vector3.UP, Vector3.BACK]]:
		var ax0: Vector3 = axes[0]
		var ax1: Vector3 = axes[1]
		for s in segs:
			var a0 := TAU * float(s) / float(segs)
			var a1 := TAU * float(s + 1) / float(segs)
			_dbg_col_imm.surface_set_color(col); _dbg_col_imm.surface_add_vertex(center_w + (ax0 * cos(a0) + ax1 * sin(a0)) * rad)
			_dbg_col_imm.surface_set_color(col); _dbg_col_imm.surface_add_vertex(center_w + (ax0 * cos(a1) + ax1 * sin(a1)) * rad)
