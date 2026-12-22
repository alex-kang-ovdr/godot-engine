class_name MmdEzClothSim
extends Node3D
## Pure-GDScript btCloth::Spring-style SimMesh -> Skeleton3D bone solver for
## planted Hayakawa Hair (11 chains / 55 bones) and Skirt (16 chains / 80 bones).
## Runs identically on Godot 4.7.2 Vulkan Forward+ and WebGL2/WASM (no native DLL needed).

const FIXED_DT := 1.0 / 60.0

var _skeleton: Skeleton3D = null
var _model_root: Node3D = null
var _active := false
var _enabled := true
var _motion_mode := "idle_breeze"
var _clock := 0.0
var _sim_accum := 0.0
var _fresh := true
var _last_solve_us := 0

var _debug_sim_mesh := false
var _debug_bones := false
var _debug_colliders := false

var _gravity_scale := 1.0
var _wind_strength := 0.55
var _wind_az_deg := 25.0
var _wind_el_deg := 8.0
var _wind_gust := 0.45
var _wind_freq := 3.6
var _radius_scale := 1.0

var _parts: Dictionary = {} # "hair" | "skirt" -> part dict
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
	var h: Dictionary = _parts.get("hair", {})
	var s: Dictionary = _parts.get("skirt", {})
	var hb := int(h.get("bone_count", 0))
	var sb := int(s.get("bone_count", 0))
	return {
		"active": _active,
		"enabled": _enabled,
		"motionMode": _motion_mode,
		"hairVerts": int(h.get("vert_count", 0)),
		"hairTris": int(h.get("tri_count", 0)),
		"hairBones": hb,
		"hairChains": int(h.get("chain_count", 0)),
		"skirtVerts": int(s.get("vert_count", 0)),
		"skirtTris": int(s.get("tri_count", 0)),
		"skirtBones": sb,
		"skirtChains": int(s.get("chain_count", 0)),
		"totalBones": hb + sb,
		"collidersTotal": int(_collider_counts["total"]),
		"colliderBoxes": int(_collider_counts["boxes"]),
		"colliderSpheres": int(_collider_counts["spheres"]),
		"colliderTapered": int(_collider_counts["tapered"]),
		"groundPlane": _ground_enabled,
		"lastSolveUs": _last_solve_us,
	}


func _find_body_bone(canon_name: String) -> int:
	if _skeleton == null:
		return -1
	var bmap_v: Variant = _spec.get("bodyBoneMap")
	if bmap_v is Dictionary:
		var mapped := str((bmap_v as Dictionary).get(canon_name, ""))
		if not mapped.is_empty():
			var mi := _skeleton.find_bone(mapped)
			if mi >= 0:
				return mi
	var exact := _skeleton.find_bone(canon_name)
	if exact >= 0:
		return exact
	var aliases := {
		"L_UpperArm": ["UpperArm.L"],
		"L_LowerArm": ["LowerArm.L"],
		"L_Hand": ["Hand.L"],
		"R_UpperArm": ["UpperArm.R"],
		"R_LowerArm": ["LowerArm.R_1", "LowerArm.R"],
		"R_Hand": ["Hand.R"],
		"L_UpperLeg": ["UpperLeg.L"],
		"L_LowerLeg": ["LowerLeg.L"],
		"L_Foot": ["Foot.L"],
		"R_UpperLeg": ["UpperLeg.R"],
		"R_LowerLeg": ["LowerLeg.R"],
		"R_Foot": ["Foot.R"],
	}
	for alt_n in aliases.get(canon_name, []):
		var ai := _skeleton.find_bone(str(alt_n))
		if ai >= 0:
			return ai
	return -1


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

	if not sim_nodes.has("SimMesh_Hair") and not sim_nodes.has("SimMesh_Skirt"):
		return false

	_skeleton.reset_bone_poses()
	_skeleton.force_update_all_bone_transforms()

	# Cache canonical body bone rest poses + global/parent bases (roll-independent!)
	for bn in _body_bone_names:
		var bi := _find_body_bone(bn)
		if bi >= 0:
			var rxf := _skeleton.get_bone_rest(bi)
			var rg := _skeleton.get_bone_global_rest(bi)
			var pbi := _skeleton.get_bone_parent(bi)
			var p_basis := _skeleton.get_bone_global_rest(pbi).basis.orthonormalized() if pbi >= 0 else Basis.IDENTITY
			_body_bones[bn] = {
				"idx": bi,
				"rest_pos": rxf.origin,
				"rest_rot": rxf.basis.get_rotation_quaternion().normalized(),
				"rest_g": rg,
				"rest_g_inv": rg.affine_inverse(),
				"rest_g_basis": rg.basis.orthonormalized(),
				"parent_rest_basis": p_basis,
			}

	var head_anchor_name := _skeleton.get_bone_name(int(_body_bones["Head"]["idx"])) if _body_bones.has("Head") else "Head"
	var hips_anchor_name := _skeleton.get_bone_name(int(_body_bones["Hips"]["idx"])) if _body_bones.has("Hips") else "Hips"

	var ok_any := false
	if sim_nodes.has("SimMesh_Hair"):
		var hp := _build_part("hair", sim_nodes["SimMesh_Hair"], "EzHair_", head_anchor_name, false)
		if not hp.is_empty():
			_parts["hair"] = hp
			ok_any = true
	if sim_nodes.has("SimMesh_Skirt"):
		var sp := _build_part("skirt", sim_nodes["SimMesh_Skirt"], "EzSkirt_", hips_anchor_name, true)
		if not sp.is_empty():
			_parts["skirt"] = sp
			ok_any = true

	_active = ok_any
	_fresh = true
	_clock = 0.0
	_sim_accum = 0.0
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


func _build_part(part_id: String, sim_mi: MeshInstance3D, prefix: String, anchor_name: String, closed_loop: bool) -> Dictionary:
	if sim_mi.mesh == null or sim_mi.mesh.get_surface_count() == 0:
		return {}
	var anchor_bi := _skeleton.find_bone(anchor_name)
	if anchor_bi < 0:
		return {}

	var arr := sim_mi.mesh.surface_get_arrays(0)
	var raw_verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var raw_idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var raw_cols: PackedColorArray = arr[Mesh.ARRAY_COLOR] if arr[Mesh.ARRAY_COLOR] is PackedColorArray else PackedColorArray()
	if raw_verts.size() < 4 or raw_idx.size() < 6:
		return {}

	# Convert SimMesh rest vertices into Skeleton3D-local space
	# Since glTF exports skinned SimMesh in Armature space, usually sk.affine_inverse * mi == Identity
	var mi_to_sk := _skeleton.global_transform.affine_inverse() * sim_mi.global_transform
	var n_verts := raw_verts.size()
	var rest_local := PackedVector3Array()
	rest_local.resize(n_verts)
	var base_alpha := PackedFloat32Array()
	base_alpha.resize(n_verts)
	for i in n_verts:
		rest_local[i] = mi_to_sk * raw_verts[i]
		base_alpha[i] = clampf(raw_cols[i].a, 0.0, 1.0) if i < raw_cols.size() else 1.0

	# Discover planted bones matching prefix (e.g. EzHair_00_00..EzHair_10_04)
	var chain_map := {} # chain_id (int) -> Array of { row, bi, name }
	for bi in _skeleton.get_bone_count():
		var bn := _skeleton.get_bone_name(bi)
		if not bn.begins_with(prefix):
			continue
		var segs := bn.trim_prefix(prefix).split("_")
		if segs.size() < 2:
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
	var chains: Array[Dictionary] = []
	var all_bone_count := 0

	# Map each planted bone to its closest SimMesh vertices (head_v = bone head, tail_v = next bone head / nearest lower)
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
		list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["row"]) < int(b["row"]))
		var bones_arr: Array[Dictionary] = []
		var col_verts: Array[int] = []
		for k in list.size():
			var item: Dictionary = list[k]
			var bi := int(item["bi"])
			var b_head_rest := _skeleton.get_bone_global_rest(bi).origin
			var hv: int = find_nearest_vert.call(b_head_rest, -1)
			if col_verts.is_empty() or col_verts[-1] != hv:
				col_verts.append(hv)
			bones_arr.append({
				"bi": bi,
				"name": str(item["name"]),
				"row": int(item["row"]),
				"parent_bi": _skeleton.get_bone_parent(bi),
				"head_v": hv,
				"tail_v": -1,
				"side_v": -1,
				"rest_g": _skeleton.get_bone_global_rest(bi),
				"rest_local_xf": _skeleton.get_bone_rest(bi),
				"rest_frame": Basis.IDENTITY,
				"rest_rel_rot": Basis.IDENTITY,
			})
			all_bone_count += 1
		# Infer tip vertex for last bone using bone tail (local +Y * seg_len)
		var last_b: Dictionary = bones_arr[-1]
		var prev_pos := rest_local[int(last_b["head_v"])]
		var prev_dir := Vector3.DOWN
		if bones_arr.size() >= 2:
			prev_dir = (prev_pos - rest_local[int(bones_arr[-2]["head_v"])]).normalized()
		var guess_tip := prev_pos + prev_dir * 0.055
		var best_tip := -1
		var best_score := INF
		var used_set := {}
		for b0 in bones_arr:
			used_set[int(b0["head_v"])] = true
		for vi in n_verts:
			if used_set.has(vi):
				continue
			var d := rest_local[vi].distance_to(guess_tip)
			if d < best_score:
				best_score = d
				best_tip = vi
		for k in bones_arr.size():
			bones_arr[k]["tail_v"] = int(bones_arr[k + 1]["head_v"]) if (k + 1 < bones_arr.size()) else best_tip
		if best_tip >= 0:
			col_verts.append(best_tip)
		chains.append({
			"cid": cid,
			"name": str(bones_arr[0]["name"]),
			"bones": bones_arr,
			"verts": col_verts,
		})

	# Compute vertex adjacency & lateral/structural edges from triangle mesh
	var edge_adj := {}
	for vi in n_verts:
		edge_adj[vi] = []
	var add_edge_adj := func(a: int, b: int) -> void:
		if a == b:
			return
		var la: Array = edge_adj[a]
		if not la.has(b):
			la.append(b)
		var lb: Array = edge_adj[b]
		if not lb.has(a):
			lb.append(a)

	# Identify vertical chain edges so we can distinguish vertical (chain) vs lateral (rung) vs shear (diag)
	var chain_vert_set := {}
	var vert_chain_row := {} # vi -> Vector2i(chain_idx, row_idx)
	var vert_is_chain_edge := {}
	for ci_idx in chains.size():
		var cverts: Array = chains[ci_idx]["verts"]
		for ri in cverts.size():
			var vi := int(cverts[ri])
			chain_vert_set[vi] = true
			vert_chain_row[vi] = Vector2i(ci_idx, ri)
			if ri + 1 < cverts.size():
				var vn := int(cverts[ri + 1])
				var ek := Vector2i(mini(vi, vn), maxi(vi, vn))
				vert_is_chain_edge[ek] = true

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
			var hv := int(bd["head_v"])
			var tv := int(bd["tail_v"])
			var sv := -1
			if next_ci >= 0 and next_ci < chains.size():
				var n_verts_c: Array = chains[next_ci]["verts"]
				if k < n_verts_c.size():
					sv = int(n_verts_c[k])
			bd["side_v"] = sv
			var rf := _compute_segment_frame(rest_local[hv], rest_local[tv] if tv >= 0 else rest_local[hv] + Vector3.DOWN * 0.05, rest_local[sv] if sv >= 0 else Vector3.INF, part_center)
			bd["rest_frame"] = rf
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
		add_edge_adj.call(i0, i1)
		add_edge_adj.call(i1, i2)
		add_edge_adj.call(i2, i0)
		for p in [[i0, i1], [i1, i2], [i2, i0]]:
			var a := int(p[0])
			var b := int(p[1])
			var ek := Vector2i(mini(a, b), maxi(a, b))
			if not unique_edges.has(ek):
				unique_edges[ek] = 1
			else:
				unique_edges[ek] = int(unique_edges[ek]) + 1

	var std_vertical: Array = [] # [a, b, rest_len]
	var std_lateral: Array = []
	var std_shear: Array = []
	var stitch_links: Array = []
	var bend_links: Array = []
	var stretch_links: Array = [] # [root_vi, vi, rest_len]

	for ek_v in unique_edges.keys():
		var ek: Vector2i = ek_v
		var a := ek.x
		var b := ek.y
		var rl := rest_local[a].distance_to(rest_local[b])
		if rl < 0.002:
			continue
		if vert_is_chain_edge.has(ek):
			std_vertical.append([a, b, rl])
		elif vert_chain_row.has(a) and vert_chain_row.has(b):
			var ra: Vector2i = vert_chain_row[a]
			var rb: Vector2i = vert_chain_row[b]
			if ra.y == rb.y:
				std_lateral.append([a, b, rl])
				if closed_loop and absi(ra.x - rb.x) == chains.size() - 1:
					stitch_links.append([a, b, rl])
			else:
				std_shear.append([a, b, rl])
		else:
			std_shear.append([a, b, rl])

	# Also add 2-hop bend links & root-to-vertex stretch tethers along each chain
	var depth_t := PackedFloat32Array()
	depth_t.resize(n_verts)
	depth_t.fill(0.0)
	for ci_idx in chains.size():
		var cverts: Array = chains[ci_idx]["verts"]
		var n_cv := cverts.size()
		if n_cv < 2:
			continue
		var root_vi := int(cverts[0])
		var cum_len := 0.0
		for ri in n_cv:
			var vi := int(cverts[ri])
			depth_t[vi] = float(ri) / float(maxi(1, n_cv - 1))
			if ri > 0:
				cum_len += rest_local[int(cverts[ri - 1])].distance_to(rest_local[vi])
				stretch_links.append([root_vi, vi, cum_len])
			if ri + 2 < n_cv:
				var v2 := int(cverts[ri + 2])
				bend_links.append([vi, v2, rest_local[vi].distance_to(rest_local[v2])])
		# Lateral 2-hop bend links across adjacent columns for smooth pleated skirt stiffness
		if closed_loop:
			var c_next2 := (ci_idx + 2) % chains.size()
			var cv2: Array = chains[c_next2]["verts"]
			for ri in range(1, mini(n_cv, cv2.size())):
				var va := int(cverts[ri])
				var vb := int(cv2[ri])
				bend_links.append([va, vb, rest_local[va].distance_to(rest_local[vb])])

	# Precompute rest travel (cm -> m) proportional to chain depth
	var max_travel_m := 0.14 if part_id == "hair" else 0.19
	var travel_m := PackedFloat32Array()
	travel_m.resize(n_verts)
	for i in n_verts:
		var a := base_alpha[i]
		travel_m[i] = 0.0 if a <= 0.04 else a * max_travel_m

	var pos := rest_local.duplicate()
	var prev := rest_local.duplicate()
	var targets := rest_local.duplicate()

	return {
		"id": part_id,
		"enabled": true,
		"anchor_bi": anchor_bi,
		"anchor_name": anchor_name,
		"closed_loop": closed_loop,
		"vert_count": n_verts,
		"tri_count": raw_idx.size() / 3,
		"bone_count": all_bone_count,
		"chain_count": chains.size(),
		"rest_local": rest_local,
		"indices": raw_idx,
		"base_alpha": base_alpha,
		"eff_alpha": base_alpha.duplicate(),
		"depth_t": depth_t,
		"travel_m": travel_m,
		"pos": pos,
		"prev": prev,
		"targets": targets,
		"chains": chains,
		"std_vertical": std_vertical,
		"std_lateral": std_lateral,
		"std_shear": std_shear,
		"bend_links": bend_links,
		"stretch_links": stretch_links,
		"stitch_links": stitch_links,
		"params": _default_part_params(part_id),
		"alpha_curve": {},
		"disabled_roots": {},
		"part_center": part_center,
		"last_anchor_pos": _skeleton.get_bone_global_rest(anchor_bi).origin,
		"last_anchor_basis": _skeleton.get_bone_global_rest(anchor_bi).basis,
	}


static func _compute_segment_frame(p_head: Vector3, p_tail: Vector3, p_side: Vector3, fallback_center: Vector3) -> Basis:
	var y_ax := (p_tail - p_head)
	if y_ax.length_squared() < 1e-8:
		y_ax = Vector3.DOWN
	else:
		y_ax = y_ax.normalized()
	var side_ref := Vector3.RIGHT
	if p_side.is_finite() and p_side.distance_squared_to(p_head) > 1e-7:
		side_ref = (p_side - p_head).normalized()
	else:
		var out_v := p_head - fallback_center
		out_v.y = 0.0
		if out_v.length_squared() > 1e-6:
			side_ref = out_v.normalized().cross(y_ax)
			if side_ref.length_squared() > 1e-6:
				side_ref = side_ref.normalized()
	var z_ax := side_ref.cross(y_ax)
	if z_ax.length_squared() < 1e-7:
		var alt := Vector3.BACK if absf(y_ax.z) < 0.85 else Vector3.RIGHT
		z_ax = alt.cross(y_ax)
	z_ax = z_ax.normalized()
	var x_ax := y_ax.cross(z_ax).normalized()
	return Basis(x_ax, y_ax, z_ax)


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
		if wd.has("strength"): _wind_strength = clampf(float(wd["strength"]), 0.0, 4.0)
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
		for pid in ["hair", "skirt"]:
			if not _parts.has(pid):
				continue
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
				for k in src_p.keys():
					dst_p[k] = src_p[k]
			if src.has("alphaCurve") and src["alphaCurve"] is Dictionary:
				part["alpha_curve"] = (src["alphaCurve"] as Dictionary).duplicate(true)
			var dis_map := {}
			if src.has("rootBones") and src["rootBones"] is Array:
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

	if not _enabled and _active:
		_reset_to_rest()
	if _active:
		_update_live_colliders(0.0)
	_update_debug_overlays()


func reset_sim() -> void:
	_clock = 0.0
	_sim_accum = 0.0
	_fresh = true
	if _active:
		_reset_to_rest()
		_update_live_colliders(0.0)
		_update_debug_overlays()


func _reset_to_rest() -> void:
	if _skeleton == null:
		return
	for bn in _body_bones.keys():
		var binfo: Dictionary = _body_bones[bn]
		var bi := int(binfo["idx"])
		_skeleton.set_bone_pose_position(bi, binfo["rest_pos"])
		_skeleton.set_bone_pose_rotation(bi, binfo["rest_rot"])
	_skeleton.force_update_all_bone_transforms()
	for pid in _parts.keys():
		var part: Dictionary = _parts[pid]
		var rest_l: PackedVector3Array = part["rest_local"]
		part["pos"] = rest_l.duplicate()
		part["prev"] = rest_l.duplicate()
		part["targets"] = rest_l.duplicate()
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
	_sim_accum += dt
	var ran := false
	var max_ticks := 3
	while _sim_accum >= FIXED_DT and max_ticks > 0:
		_sim_accum -= FIXED_DT
		_step_fixed(FIXED_DT)
		max_ticks -= 1
		ran = true
	if ran or _fresh:
		_update_debug_overlays()


func _eval_alpha_curve(t: float, curve: Dictionary) -> float:
	if curve.is_empty():
		return t
	var pts_v: Variant = curve.get("points")
	if pts_v is Array and (pts_v as Array).size() >= 3:
		var pts: Array = (pts_v as Array).duplicate(true)
		pts.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.get("x", 0.0)) < float(b.get("x", 0.0)))
		var n := pts.size()
		if t <= float(pts[0].get("x", 0.0)):
			return clampf(float(pts[0].get("y", 0.0)), 0.0, 1.0)
		if t >= float(pts[n - 1].get("x", 1.0)):
			return clampf(float(pts[n - 1].get("y", 1.0)), 0.0, 1.0)
		for i in n - 1:
			var x0 := float(pts[i].get("x", 0.0))
			var x1 := float(pts[i + 1].get("x", 1.0))
			if t >= x0 and t <= x1:
				var u := (t - x0) / maxf(1e-5, x1 - x0)
				var s := u * u * (3.0 - 2.0 * u)
				return clampf(lerpf(float(pts[i].get("y", 0.0)), float(pts[i + 1].get("y", 1.0)), s), 0.0, 1.0)
	return t


func _apply_body_motion(t: float) -> void:
	# Reset core bones relative to rest poses first
	for bn in _body_bones.keys():
		var bi_d: Dictionary = _body_bones[bn]
		var bi := int(bi_d["idx"])
		_skeleton.set_bone_pose_position(bi, bi_d["rest_pos"])
		_skeleton.set_bone_pose_rotation(bi, bi_d["rest_rot"])

	var rot_add := func(bn: String, axis_sk: Vector3, ang_deg: float) -> void:
		if not _body_bones.has(bn) or absf(ang_deg) < 0.001:
			return
		var bd: Dictionary = _body_bones[bn]
		var bi := int(bd["idx"])
		var rgb: Basis = bd["rest_g_basis"]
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
			var ctr := _arr_to_vec3(raw.get("center_rest"), (bd["rest_g"] as Transform3D).origin)
			var use_clamp := bool(raw.get("use_head_rest_clamp", false))
			def["bone_idx"] = int(bd["idx"])
			def["bone_rest_inv"] = bd["rest_g_inv"]
			def["center_rest"] = ctr
			def["radius"] = float(raw.get("radius", 0.06))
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
			var ctr := _arr_to_vec3(raw.get("center_rest"), (bd["rest_g"] as Transform3D).origin)
			var half := _arr_to_vec3(raw.get("half_extents"), Vector3(0.09, 0.08, 0.06))
			var pitch_deg := float(raw.get("pitch_deg", 0.0))
			def["bone_idx"] = int(bd["idx"])
			def["bone_rest_inv"] = bd["rest_g_inv"]
			def["rest_xf"] = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(pitch_deg)), ctr)
			def["half_extents"] = half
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
			def["p0_rest"] = _arr_to_vec3(raw.get("p0_rest"), (bda["rest_g"] as Transform3D).origin)
			def["p1_rest"] = _arr_to_vec3(raw.get("p1_rest"), (bdb["rest_g"] as Transform3D).origin)
			def["radius_a"] = float(raw.get("radius_a", 0.05))
			def["radius_b"] = float(raw.get("radius_b", 0.04))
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

	for pid in ["hair", "skirt"]:
		if not _parts.has(pid):
			continue
		var part: Dictionary = _parts[pid]
		var pr: Dictionary = part["params"]
		var p_rad := clampf(float(pr.get("particle_radius", 0.8)), 0.0, 5.0) * 0.01
		_update_live_colliders(p_rad)

		if not bool(part["enabled"]):
			for ch in part["chains"]:
				for bd in ch["bones"]:
					var bi := int(bd["bi"])
					var rxf: Transform3D = bd["rest_local_xf"]
					_skeleton.set_bone_pose_position(bi, rxf.origin)
					_skeleton.set_bone_pose_rotation(bi, rxf.basis.get_rotation_quaternion().normalized())
			continue

		_solve_part(part, _live_colliders, grav_base, wind_vec_base, p_rad, dt)
		_apply_part_bones(part)

	_skeleton.force_update_all_bone_transforms()
	_update_live_colliders(0.0)
	_fresh = false
	_last_solve_us = Time.get_ticks_usec() - t0_us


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
	var base_alpha: PackedFloat32Array = part["base_alpha"]
	var eff_alpha: PackedFloat32Array = part["eff_alpha"]
	var depth_t: PackedFloat32Array = part["depth_t"]
	var travel_m: PackedFloat32Array = part["travel_m"]
	var alpha_curve: Dictionary = part["alpha_curve"]
	var dis_roots: Dictionary = part["disabled_roots"]

	var n_verts := rest_l.size()
	var disabled_verts := {}
	if not dis_roots.is_empty():
		for ch in part["chains"]:
			if dis_roots.has(str(ch["name"])):
				for vi in ch["verts"]:
					disabled_verts[int(vi)] = true

	var pinned := PackedByteArray()
	pinned.resize(n_verts)
	var cur_anchor_pos := anchor_g.origin
	var prev_anchor_pos: Vector3 = part["last_anchor_pos"]
	var anchor_shift := cur_anchor_pos - prev_anchor_pos
	var w_damp_loc := clampf(float(pr.get("world_damp_loc", 0.35)), 0.0, 1.0)
	part["last_anchor_pos"] = cur_anchor_pos
	part["last_anchor_basis"] = anchor_g.basis

	for i in n_verts:
		targets[i] = anchor_delta * rest_l[i]
		var a0 := base_alpha[i]
		var ea := a0
		if a0 > 0.02 and not alpha_curve.is_empty():
			# Motion curve modulates mobility cleanly (0 = locked, 1 = free)
			var cval := _eval_alpha_curve(depth_t[i], alpha_curve)
			ea = clampf(a0 * (1.0 - cval * 0.85), 0.0, 1.0) if float(alpha_curve.get("free_floor", 0.2)) > 0.5 else clampf(a0 * clampf(1.0 - cval * 0.65, 0.08, 1.0), 0.0, 1.0)
		if disabled_verts.has(i):
			ea = 0.0
		eff_alpha[i] = ea
		if ea <= 0.03:
			pinned[i] = 1
			pos[i] = targets[i]
			prev[i] = targets[i]
		else:
			pinned[i] = 0
			if _fresh:
				pos[i] = targets[i]
				prev[i] = targets[i]
			elif w_damp_loc > 0.001:
				var corr := anchor_shift * w_damp_loc
				pos[i] += corr
				prev[i] += corr

	var substeps := clampi(int(pr.get("substeps", 2)), 1, 4)
	var iterations := clampi(int(pr.get("iterations", 3)), 1, 6)
	var sdt := dt / float(substeps)
	var damping := clampf(float(pr.get("damping", 0.035)), 0.0, 0.45)
	var friction := clampf(float(pr.get("particle_friction", 0.35)), 0.0, 1.0)
	var wind_scale := clampf(float(pr.get("wind_scale", 1.0)), 0.0, 3.0)

	var en_std := bool(pr.get("enable_standard", true))
	var en_str := bool(pr.get("enable_stretch", true))
	var en_bnd := bool(pr.get("enable_bend", true))
	var en_stc := bool(pr.get("enable_stitch", true))
	var en_loc := bool(pr.get("enable_local_range", true))

	var k_std := clampf(float(pr.get("stiffness", 0.85)), 0.0, 1.0)
	var k_lat := clampf(float(pr.get("lateral_stiffness", 0.60)), 0.0, 1.0)
	var k_shr := clampf(float(pr.get("shear_stiffness", 0.50)), 0.0, 1.0)
	var stretch_lim := clampf(float(pr.get("stretch_limit", 1.0)), 0.5, 2.0)
	var comp_lim := clampf(float(pr.get("compression_limit", 1.0)), 0.5, 1.0)

	var k_tether := clampf(float(pr.get("stretch_stiffness", 0.90)), 0.0, 1.0)
	var allowed_str := clampf(float(pr.get("allowed_stretch", 0.05)), 0.0, 0.5)
	var rigid_fac := clampf(float(pr.get("stretch_rigid_factor", 0.0)), 0.0, 1.0)
	k_tether = lerpf(k_tether, 1.0, rigid_fac)

	var k_bnd := clampf(float(pr.get("bend_stiffness", 0.20)), 0.0, 1.0)
	var bnd_curv := clampf(float(pr.get("bend_curvature", 1.0)), 0.0, 2.0)
	var bnd_flat := clampf(float(pr.get("bend_flatness", 0.0)), 0.0, 1.0)
	var k_stc := clampf(float(pr.get("stitch_stiffness", 0.55)), 0.0, 1.0)
	var stc_tol := clampf(float(pr.get("allowed_stitch_distance", 0.02)), 0.0, 0.5)

	var loc_scale := clampf(float(pr.get("local_range_scale", 1.2)), 0.2, 3.0)
	var loc_max_cm := float(pr.get("local_range_max_cm", -1.0))
	var loc_stiff := clampf(float(pr.get("local_range_stiffness", 0.12)), 0.0, 1.0)
	var use_min_n := bool(pr.get("use_min_normal_dist", false))
	var use_max_n := bool(pr.get("use_max_normal_dist", false))
	var min_n := float(pr.get("min_normal_dist", -0.04))
	var max_n := float(pr.get("max_normal_dist", 0.12))
	var k_norm := clampf(float(pr.get("normal_stiffness", 0.60)), 0.0, 1.0)

	var std_v: Array = part["std_vertical"]
	var std_l: Array = part["std_lateral"]
	var std_s: Array = part["std_shear"]
	var bnd_l: Array = part["bend_links"]
	var str_l: Array = part["stretch_links"]
	var stc_l: Array = part["stitch_links"]
	var anchor_center := anchor_g.origin
	var pid_str := str(part["id"])
	var head_r_rest: PackedFloat32Array = part.get("head_r_rest", PackedFloat32Array())
	var y_floor := _ground_y + maxf(0.003, p_rad)

	for _sub in substeps:
		# 1) Verlet integrate with gravity & turbulent wind
		var damp_mul := 1.0 - clampf(damping * (sdt / FIXED_DT) * 1.6, 0.0, 0.85)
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
			var acc := grav_base + wind_vec_base * (wind_scale * spatial * (0.35 + 0.65 * eff_alpha[i]))
			pos[i] += vel + acc * sdt2

		# 2) Constraint relaxation iterations
		for _it in iterations:
			if en_std:
				_solve_dist_links(pos, pinned, std_v, k_std * 0.85, stretch_lim, comp_lim)
				if k_lat > 0.005:
					_solve_dist_links(pos, pinned, std_l, k_lat * 0.65, stretch_lim, comp_lim)
				if k_shr > 0.005:
					_solve_dist_links(pos, pinned, std_s, k_shr * 0.55, stretch_lim, comp_lim)
			if en_bnd and k_bnd > 0.005:
				var eff_curv := lerpf(bnd_curv, 1.15, bnd_flat)
				_solve_dist_links(pos, pinned, bnd_l, k_bnd * 0.55, eff_curv, minf(eff_curv, 1.0))
			if en_stc and k_stc > 0.005 and not stc_l.is_empty():
				_solve_stitch_links(pos, pinned, stc_l, k_stc * 0.75, stc_tol)
			if en_str and k_tether > 0.005:
				_solve_tether_links(pos, pinned, str_l, k_tether * 0.7, allowed_str)

			# Collision against Eve-style tight colliders (3 spheres + 2 OBB boxes + 9 tapered capsules + ground plane)
			for c in colliders:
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
				for i in n_verts:
					if pinned[i] == 1:
						continue
					var tgt := targets[i]
					var diff := pos[i] - tgt
					if loc_stiff > 0.002:
						pos[i] -= diff * (loc_stiff * 0.16)
						diff = pos[i] - tgt
					var max_r := travel_m[i] * loc_scale
					if loc_max_cm >= 0.0:
						max_r = minf(max_r, loc_max_cm * 0.01)
					var dlen := diff.length()
					if max_r > 0.001 and dlen > max_r:
						pos[i] = tgt + diff * (max_r / dlen)
					if (use_min_n or use_max_n) and k_norm > 0.005:
						var out_n := tgt - anchor_center
						out_n.y = 0.0
						if out_n.length_squared() > 1e-6:
							out_n = out_n.normalized()
							var proj := (pos[i] - tgt).dot(out_n)
							if use_min_n and proj < min_n:
								pos[i] += out_n * ((min_n - proj) * k_norm)
							elif use_max_n and proj > max_n:
								pos[i] += out_n * ((max_n - proj) * k_norm)

			# Keep above ground plane
			if _ground_enabled:
				for i in n_verts:
					if pinned[i] == 0 and pos[i].y < y_floor:
						pos[i].y = y_floor
						var v_prev := pos[i] - prev[i]
						prev[i] = pos[i] - v_prev * (1.0 - friction * 0.45)

	part["pos"] = pos
	part["prev"] = prev
	part["targets"] = targets


func _solve_dist_links(pos: PackedVector3Array, pinned: PackedByteArray, links: Array, k: float, stretch_lim: float, comp_lim: float) -> void:
	for lk in links:
		var a := int(lk[0])
		var b := int(lk[1])
		var pa := pinned[a] == 1
		var pb := pinned[b] == 1
		if pa and pb:
			continue
		var rest_len := float(lk[2])
		var d := pos[b] - pos[a]
		var dist := d.length()
		if dist < 1e-5:
			continue
		var target_len := clampf(dist, rest_len * comp_lim, rest_len * stretch_lim)
		var err := dist - target_len
		if absf(err) < 1e-5:
			continue
		var corr := (d / dist) * (err * k)
		if pa:
			pos[b] -= corr
		elif pb:
			pos[a] += corr
		else:
			pos[a] += corr * 0.5
			pos[b] -= corr * 0.5


func _solve_stitch_links(pos: PackedVector3Array, pinned: PackedByteArray, links: Array, k: float, tol: float) -> void:
	for lk in links:
		var a := int(lk[0])
		var b := int(lk[1])
		var pa := pinned[a] == 1
		var pb := pinned[b] == 1
		if pa and pb:
			continue
		var max_len := float(lk[2]) + tol
		var d := pos[b] - pos[a]
		var dist := d.length()
		if dist <= max_len or dist < 1e-5:
			continue
		var corr := (d / dist) * ((dist - max_len) * k)
		if pa:
			pos[b] -= corr
		elif pb:
			pos[a] += corr
		else:
			pos[a] += corr * 0.5
			pos[b] -= corr * 0.5


func _solve_tether_links(pos: PackedVector3Array, pinned: PackedByteArray, links: Array, k: float, allowed_str: float) -> void:
	var scale := 1.0 + allowed_str
	for lk in links:
		var root_vi := int(lk[0])
		var vi := int(lk[1])
		if pinned[vi] == 1:
			continue
		var max_len := float(lk[2]) * scale
		var d := pos[vi] - pos[root_vi]
		var dist := d.length()
		if dist > max_len and dist > 1e-5:
			pos[vi] -= (d / dist) * ((dist - max_len) * k)


func _apply_part_bones(part: Dictionary) -> void:
	var pos: PackedVector3Array = part["pos"]
	var anchor_bi := int(part["anchor_bi"])
	var anchor_g := _skeleton.get_bone_global_pose(anchor_bi)
	var limit_deg := clampf(float((part["params"] as Dictionary).get("limit_angle", 85.0)), 1.0, 180.0)
	var max_rad := deg_to_rad(limit_deg)
	var clamp_ang := limit_deg < 179.0
	var p_center: Vector3 = part["part_center"]

	for ch in part["chains"]:
		var b_list: Array = ch["bones"]
		var parent_global := anchor_g
		var prev_cur_frame := Basis.IDENTITY
		for k in b_list.size():
			var bd: Dictionary = b_list[k]
			var bi := int(bd["bi"])
			var hv := int(bd["head_v"])
			var tv := int(bd["tail_v"])
			var sv := int(bd["side_v"])
			var rest_g: Transform3D = bd["rest_g"]
			var rest_frame: Basis = bd["rest_frame"]
			var p_head := pos[hv]
			var p_tail := pos[tv] if tv >= 0 else (p_head + Vector3.DOWN * 0.05)
			var p_side := pos[sv] if sv >= 0 else Vector3.INF
			var cur_frame := _compute_segment_frame(p_head, p_tail, p_side, p_center)
			if clamp_ang and k > 0:
				var exp_f: Basis = prev_cur_frame * (bd["rest_rel_rot"] as Basis)
				var dq: Quaternion = (exp_f.transposed() * cur_frame).orthonormalized().get_rotation_quaternion()
				if dq.w < 0.0:
					dq = -dq
				var ang := dq.get_angle()
				if ang > max_rad and ang > 0.0001:
					var axis := dq.get_axis()
					if axis.is_finite() and axis.length_squared() > 0.5:
						cur_frame = (exp_f * Basis(Quaternion(axis.normalized(), max_rad))).orthonormalized()
			prev_cur_frame = cur_frame
			var delta_rot := (cur_frame * rest_frame.transposed()).orthonormalized()
			var new_global := Transform3D((delta_rot * rest_g.basis).orthonormalized(), p_head)
			var local_xf := parent_global.affine_inverse() * new_global
			if local_xf.is_finite():
				_skeleton.set_bone_pose_position(bi, local_xf.origin)
				_skeleton.set_bone_pose_rotation(bi, local_xf.basis.get_rotation_quaternion().normalized())
			parent_global = new_global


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
		for pid in ["hair", "skirt"]:
			if not _parts.has(pid):
				continue
			var part: Dictionary = _parts[pid]
			var pos: PackedVector3Array = part["pos"]
			var idx: PackedInt32Array = part["indices"]
			var ea: PackedFloat32Array = part["eff_alpha"]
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

			var wire_col := Color(0.28, 0.88, 1.0, 0.92) if pid == "hair" else Color(1.0, 0.68, 0.24, 0.92)
			_dbg_sim_imm.surface_begin(Mesh.PRIMITIVE_LINES)
			for lk in part["std_vertical"]:
				_dbg_sim_imm.surface_set_color(wire_col)
				_dbg_sim_imm.surface_add_vertex(pos[int(lk[0])])
				_dbg_sim_imm.surface_set_color(wire_col)
				_dbg_sim_imm.surface_add_vertex(pos[int(lk[1])])
			for lk in part["std_lateral"]:
				_dbg_sim_imm.surface_set_color(wire_col)
				_dbg_sim_imm.surface_add_vertex(pos[int(lk[0])])
				_dbg_sim_imm.surface_set_color(wire_col)
				_dbg_sim_imm.surface_add_vertex(pos[int(lk[1])])
			_dbg_sim_imm.surface_end()
		if not drew_any:
			_dbg_sim_mi.visible = false

	# 2) Planted cloth bone chains
	_dbg_bones_mi.visible = _debug_bones
	if _debug_bones:
		_dbg_bones_imm.clear_surfaces()
		_dbg_bones_imm.surface_begin(Mesh.PRIMITIVE_LINES)
		for pid in ["hair", "skirt"]:
			if not _parts.has(pid):
				continue
			var part: Dictionary = _parts[pid]
			var col := Color(0.42, 0.72, 1.0, 0.98) if pid == "hair" else Color(1.0, 0.56, 0.16, 0.98)
			var tip_col := Color(0.95, 1.0, 1.0, 1.0)
			for ch in part["chains"]:
				var b_list: Array = ch["bones"]
				for k in b_list.size():
					var bi := int(b_list[k]["bi"])
					var p0 := _skeleton.get_bone_global_pose(bi).origin
					var p1 := _skeleton.get_bone_global_pose(int(b_list[k + 1]["bi"])).origin if (k + 1 < b_list.size()) else ((part["pos"] as PackedVector3Array)[int(b_list[k]["tail_v"])])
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
