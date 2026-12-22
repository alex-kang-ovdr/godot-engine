class_name MmdCartoonMeshBaker
extends RefCounted
## Non-mutating runtime geometry baker for Cartoon Guide modeling features:
## - Position-welded smooth normals (crack-free inverted-hull outlines)
## - Per-vertex cavity/curvature AO (COLOR.r)
## - Front-face falloff weight (COLOR.g)
## - Outline width weight mask (COLOR.b)
## - Semantic Part-ID (UV2.x) for 1-sided overlap ink buffer
## - Crease / material-boundary / UV-seam distance field (UV2.y)

const WELD_SCALE := 5000.0

const FACE_REGION_PALETTE_8BIT: Array[Vector3i] = [
	Vector3i(255, 0, 128),    # 01
	Vector3i(0, 0, 128),      # 02
	Vector3i(128, 255, 128),  # 03
	Vector3i(128, 255, 255),  # 04
	Vector3i(128, 128, 0),    # 05
	Vector3i(0, 0, 255),      # 06
	Vector3i(255, 0, 255),    # 07
	Vector3i(128, 128, 255),  # 08
	Vector3i(128, 0, 128),    # 09
	Vector3i(128, 0, 255),    # 10
]


static func _classify_face_region_zone(
	nx: float,
	ny: float,
	nz: float,
	subrole: int,
	eye_ny: float,
	mouth_ny: float,
	nose_ny: float,
	neck_cz: float
) -> int:
	var ax := absf(nx)
	var in_head := ax < 1.8 and ny > -1.5 and ny < 1.6 and absf(nz) < 1.8
	if subrole == 3:
		return 5 if in_head else 0
	if subrole == 4:
		return 3 if in_head else 0
	if subrole == 5:
		if not in_head:
			return 0
		if ax < 0.38 and ny < (eye_ny - 0.26):
			return 8 if ny < mouth_ny else 5
		return 5
	if subrole == 2:
		if ny < -2.9 or ny > 0.25 or ax >= 2.4 or absf(nz) >= 2.2:
			return 0
		var back_z_thresh := neck_cz - 0.08
		var z_out := 3 if ny > -2.05 else 4
		if ny > (-1.38 + 0.32 * ax) and nz >= back_z_thresh:
			z_out = 5
		if ax > 0.52:
			if ny < -1.10:
				z_out = 7 if nx > 0.0 else 6
			else:
				z_out = 1 if nx > 0.0 else 2
		if nz < back_z_thresh and ax < 0.72:
			z_out = 9 if ny > -1.85 else 10
		return z_out
	if subrole == 1:
		var split_y := eye_ny - 0.14 - 0.10 * exp(-pow((ax - 0.36) / 0.24, 2.0))
		var fz_out := 3 if ny > split_y else 4
		if ny < -0.86 and nz < 0.55:
			fz_out = 5
		var nd_t := 1.0 - absf(ny - nose_ny) / 0.16
		if ny > (nose_ny - 0.12) and ny < (nose_ny + 0.16) and nx > (-0.075 * maxf(nd_t, 0.0)) and nx < 0.015:
			fz_out = 2
		var mx_t := ax / 0.21
		var lo_lip := mouth_ny - 0.08 * (1.0 - mx_t * mx_t)
		var hi_lip := mouth_ny + 0.065 * (1.0 - mx_t)
		if ax < 0.21 and nz > 0.20 and ny > lo_lip and ny < hi_lip:
			fz_out = 8 if ny < mouth_ny else 5
		if ax > 0.74 or nz < 0.16:
			var side_col := 1 if nx > 0.0 else 2
			if nx > 0.0 and ny > -0.72 and ny < -0.40 and nz > -0.08 and nz < 0.32:
				side_col = 5
			fz_out = side_col
		if nz < -0.18 and ax < 0.68:
			fz_out = 9 if ny > -0.55 else 10
		return fz_out
	return 0


static func _weld_key(v: Vector3) -> Vector3i:
	return Vector3i(
		int(round(v.x * WELD_SCALE)),
		int(round(v.y * WELD_SCALE)),
		int(round(v.z * WELD_SCALE))
	)


static func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(edge1 - edge0, 0.00001), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _edge_key(a: int, b: int) -> Vector2i:
	return Vector2i(a, b) if a < b else Vector2i(b, a)


static func _copy_blend_shapes_meta(orig_mesh: Mesh, dst: ArrayMesh) -> int:
	dst.blend_shape_mode = orig_mesh.blend_shape_mode if orig_mesh is ArrayMesh else Mesh.BLEND_SHAPE_MODE_RELATIVE
	var bs_count := 0
	if orig_mesh is ArrayMesh:
		var am := orig_mesh as ArrayMesh
		bs_count = am.get_blend_shape_count()
		for bi in bs_count:
			dst.add_blend_shape(am.get_blend_shape_name(bi))
	return bs_count


static func bake_instance_mesh(
	orig_mesh: Mesh,
	surface_infos: Array,
	face_pivot_local: Vector3,
	face_radii_local: Vector3,
	face_forward_local: Vector3,
	face_anchors: Dictionary = {}
) -> Dictionary:
	if orig_mesh == null:
		return {"baked_mesh": null, "outline_proxy_mesh": null}

	var surf_count := orig_mesh.get_surface_count()
	if surf_count == 0:
		return {"baked_mesh": null, "outline_proxy_mesh": null}

	var fwd := face_forward_local.normalized()
	if fwd.length_squared() < 0.0001:
		fwd = Vector3.BACK
	var rad := Vector3(
		maxf(face_radii_local.x, 0.005),
		maxf(face_radii_local.y, 0.005),
		maxf(face_radii_local.z, 0.005)
	)

	# Pass 1: Collect surface arrays & weld positions across all surfaces
	var all_arrays: Array = []
	var all_weld_ids: Array = []
	var all_blend_arrays: Array = []
	var all_mats: Array = []
	var all_names: Array = []
	var all_prims: Array = []
	var orig_am := orig_mesh as ArrayMesh
	var bs_count := orig_am.get_blend_shape_count() if orig_am != null else 0

	var weld_map: Dictionary = {}
	var weld_pos: Array[Vector3] = []
	var weld_normal_acc: Array[Vector3] = []
	var weld_area_acc: Array[float] = []
	var weld_first_surf: Array[int] = []
	var weld_first_uv: Array[Vector2] = []
	var weld_is_seam: Array[bool] = []
	var weld_has_uv: Array[bool] = []

	for si in surf_count:
		var arr := orig_mesh.surface_get_arrays(si)
		all_arrays.append(arr)
		all_mats.append(orig_mesh.surface_get_material(si))
		all_names.append(orig_am.surface_get_name(si) if orig_am != null else "")
		all_prims.append(orig_am.surface_get_primitive_type(si) if orig_am != null else Mesh.PRIMITIVE_TRIANGLES)
		if bs_count > 0 and orig_am != null:
			all_blend_arrays.append(orig_am.surface_get_blend_shape_arrays(si))
		else:
			all_blend_arrays.append([])

		var wids := PackedInt32Array()
		if arr.size() > Mesh.ARRAY_VERTEX and arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var uvs: Variant = arr[Mesh.ARRAY_TEX_UV] if arr.size() > Mesh.ARRAY_TEX_UV else null
			var has_uv := uvs is PackedVector2Array and (uvs as PackedVector2Array).size() == verts.size()
			var uv_arr: PackedVector2Array = uvs if has_uv else PackedVector2Array()
			wids.resize(verts.size())
			for vi in verts.size():
				var p := verts[vi]
				var key := _weld_key(p)
				var wid: int
				if weld_map.has(key):
					wid = int(weld_map[key])
					if weld_first_surf[wid] != si:
						weld_is_seam[wid] = true
					elif has_uv and weld_has_uv[wid]:
						if weld_first_uv[wid].distance_squared_to(uv_arr[vi]) > 0.0004:
							weld_is_seam[wid] = true
				else:
					wid = weld_pos.size()
					weld_map[key] = wid
					weld_pos.append(p)
					weld_normal_acc.append(Vector3.ZERO)
					weld_area_acc.append(0.0)
					weld_first_surf.append(si)
					weld_has_uv.append(has_uv)
					weld_first_uv.append(uv_arr[vi] if has_uv else Vector2.ZERO)
					weld_is_seam.append(false)
				wids[vi] = wid
		all_weld_ids.append(wids)

	var num_welds := weld_pos.size()
	if num_welds == 0:
		return {"baked_mesh": null, "outline_proxy_mesh": null}

	# Pass 2: Accumulate area-weighted smooth normals + dihedral edge tracking
	var edge_fn: Dictionary = {}
	var edge_is_crease: Dictionary = {}
	var unique_edges: Array[Vector2i] = []

	for si in surf_count:
		var arr: Array = all_arrays[si]
		var wids: PackedInt32Array = all_weld_ids[si]
		if wids.is_empty():
			continue
		if int(all_prims[si]) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var indices_v: Variant = arr[Mesh.ARRAY_INDEX] if arr.size() > Mesh.ARRAY_INDEX else null
		var has_idx := indices_v is PackedInt32Array and (indices_v as PackedInt32Array).size() >= 3
		var idx_arr: PackedInt32Array = indices_v if has_idx else PackedInt32Array()
		var tri_count := (idx_arr.size() / 3) if has_idx else (verts.size() / 3)

		for ti in tri_count:
			var base_i := ti * 3
			var i0 := idx_arr[base_i] if has_idx else base_i
			var i1 := idx_arr[base_i + 1] if has_idx else (base_i + 1)
			var i2 := idx_arr[base_i + 2] if has_idx else (base_i + 2)
			var p0 := verts[i0]
			var p1 := verts[i1]
			var p2 := verts[i2]
			var cross_n := (p1 - p0).cross(p2 - p0)
			var len_sq := cross_n.length_squared()
			if len_sq < 1e-16:
				continue
			var fn_len := sqrt(len_sq)
			var fn_unit := cross_n * (1.0 / fn_len)
			var w0 := wids[i0]
			var w1 := wids[i1]
			var w2 := wids[i2]
			weld_normal_acc[w0] += cross_n
			weld_normal_acc[w1] += cross_n
			weld_normal_acc[w2] += cross_n
			weld_area_acc[w0] += fn_len
			weld_area_acc[w1] += fn_len
			weld_area_acc[w2] += fn_len

			var pairs := [
				_edge_key(w0, w1),
				_edge_key(w1, w2),
				_edge_key(w2, w0),
			]
			for ek in pairs:
				if ek.x == ek.y:
					continue
				if edge_fn.has(ek):
					var prev_fn: Vector3 = edge_fn[ek]
					if prev_fn.dot(fn_unit) < 0.50:
						edge_is_crease[ek] = true
				else:
					edge_fn[ek] = fn_unit
					unique_edges.append(ek)

	var smooth_n: Array[Vector3] = []
	var smooth_coh: PackedFloat32Array = PackedFloat32Array()
	smooth_n.resize(num_welds)
	smooth_coh.resize(num_welds)
	for wi in num_welds:
		var acc := weld_normal_acc[wi]
		var lsq := acc.length_squared()
		var alen := sqrt(lsq) if lsq > 1e-14 else 0.0
		smooth_n[wi] = acc * (1.0 / alen) if alen > 1e-7 else Vector3.ZERO
		smooth_coh[wi] = alen / maxf(weld_area_acc[wi], 1e-7)

	# Pass 3: Cavity/Curvature AO + sharp-crease-only DF (excludes smooth UV seams to avoid arm/hair bands)
	var conc_sum := PackedFloat32Array()
	conc_sum.resize(num_welds)
	var conc_cnt := PackedInt32Array()
	conc_cnt.resize(num_welds)

	var df_vals := PackedFloat32Array()
	df_vals.resize(num_welds)
	for wi in num_welds:
		df_vals[wi] = 1.0

	for ek in unique_edges:
		var wa := ek.x
		var wb := ek.y
		var dvec := weld_pos[wb] - weld_pos[wa]
		var dlen_sq := dvec.length_squared()
		if dlen_sq > 1e-14:
			var dunit := dvec * (1.0 / sqrt(dlen_sq))
			conc_sum[wa] += maxf(0.0, dunit.dot(smooth_n[wa]))
			conc_cnt[wa] += 1
			conc_sum[wb] += maxf(0.0, (-dunit).dot(smooth_n[wb]))
			conc_cnt[wb] += 1
		if edge_is_crease.has(ek):
			df_vals[wa] = 0.0
			df_vals[wb] = 0.0

	var cavity_ao := PackedFloat32Array()
	cavity_ao.resize(num_welds)
	for wi in num_welds:
		var cnt := conc_cnt[wi]
		var avg := (conc_sum[wi] / float(cnt)) if cnt > 0 else 0.0
		cavity_ao[wi] = clampf(1.0 - avg * 2.4, 0.08, 1.0)

	# 1 fast edge-relaxation sweep for tight sharp-crease DF [0..1]
	var next_df := df_vals.duplicate()
	for ek in unique_edges:
		var wa := ek.x
		var wb := ek.y
		var cand_a := df_vals[wb] + 0.55
		if cand_a < next_df[wa]:
			next_df[wa] = cand_a
		var cand_b := df_vals[wa] + 0.55
		if cand_b < next_df[wb]:
			next_df[wb] = cand_b
	df_vals = next_df

	# Pass 4: Build baked_mesh & shadow-free smooth-normal outline_proxy_mesh
	var baked_mesh := ArrayMesh.new()
	var proxy_mesh := ArrayMesh.new()
	_copy_blend_shapes_meta(orig_mesh, baked_mesh)
	_copy_blend_shapes_meta(orig_mesh, proxy_mesh)

	var proxy_surface_infos: Array = []

	for si in surf_count:
		var arr: Array = all_arrays[si]
		if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		if verts.is_empty():
			continue
		var wids: PackedInt32Array = all_weld_ids[si]
		var info: Dictionary = surface_infos[si] if si < surface_infos.size() else {}
		var is_face := bool(info.get("is_face", false))
		var is_alpha := bool(info.get("is_alpha", false))
		var is_eye := bool(info.get("is_eye", false))
		var has_outline := bool(info.get("has_outline", false)) and not is_alpha and not is_eye
		var part_id := float(info.get("part_id", 0.50))
		var head_subrole := int(info.get("head_subrole", 0))
		var out_mask := 0.55 if is_face else (0.0 if (is_alpha or is_eye) else 1.0)
		var eye_ny := float(face_anchors.get("eye_ny", 0.06))
		var mouth_ny := float(face_anchors.get("mouth_ny", -0.44))
		var nose_ny := float(face_anchors.get("nose_ny", 0.55 * eye_ny + 0.45 * mouth_ny))
		var neck_cz := float(face_anchors.get("neck_cz", -0.35))

		var vcount := verts.size()
		var cols := PackedColorArray()
		cols.resize(vcount)
		var uv2 := PackedVector2Array()
		uv2.resize(vcount)
		var custom0 := PackedByteArray()
		custom0.resize(vcount * 4)
		var proxy_cols := PackedColorArray()
		proxy_cols.resize(vcount)
		var proxy_n := PackedVector3Array()
		proxy_n.resize(vcount)

		var orig_normals_v: Variant = arr[Mesh.ARRAY_NORMAL] if arr.size() > Mesh.ARRAY_NORMAL else null
		var has_orig_n := orig_normals_v is PackedVector3Array and (orig_normals_v as PackedVector3Array).size() == vcount
		var orig_normals: PackedVector3Array = orig_normals_v if has_orig_n else PackedVector3Array()

		for vi in vcount:
			var wid := wids[vi]
			var v := verts[vi]
			var fw := 0.0
			if is_face:
				var rel := v - face_pivot_local
				var nc := rel / rad
				var rlen := rel.length()
				var fwd_d := (rel / rlen).dot(fwd) if rlen > 0.0001 else 1.0
				var w_fwd := _smoothstep(-0.05, 0.25, fwd_d)
				var w_ear := 1.0 - _smoothstep(0.82, 1.08, absf(nc.x))
				var w_neck := _smoothstep(-1.08, -0.78, nc.y)
				fw = clampf(w_fwd * w_ear * w_neck, 0.0, 1.0)
			var ao_v := cavity_ao[wid]
			cols[vi] = Color(ao_v, fw, out_mask, 1.0)
			uv2[vi] = Vector2(part_id, clampf(df_vals[wid], 0.0, 1.0))
			if head_subrole > 0:
				var r_rel := v - face_pivot_local
				var r_nc := r_rel / rad
				var zid := _classify_face_region_zone(r_nc.x, r_nc.y, r_nc.z, head_subrole, eye_ny, mouth_ny, nose_ny, neck_cz)
				if zid >= 1 and zid <= 10:
					var pal := FACE_REGION_PALETTE_8BIT[zid - 1]
					var bo := vi * 4
					custom0[bo] = pal.x
					custom0[bo + 1] = pal.y
					custom0[bo + 2] = pal.z
					custom0[bo + 3] = 255
			if has_outline:
				proxy_cols[vi] = Color(out_mask, fw, 1.0, 1.0)
				var sn := smooth_n[wid]
				if has_orig_n:
					var on := orig_normals[vi]
					# Guard against thin double-sided hair/cloth cards where welded normals cancel or flip inward.
					if smooth_coh[wid] < 0.35 or sn.length_squared() < 0.5 or sn.dot(on) < 0.20:
						sn = on
				elif sn.length_squared() < 0.5:
					sn = Vector3.UP
				proxy_n[vi] = sn

		var baked_arr := arr.duplicate()
		if baked_arr.size() < Mesh.ARRAY_MAX:
			baked_arr.resize(Mesh.ARRAY_MAX)
		baked_arr[Mesh.ARRAY_COLOR] = cols
		baked_arr[Mesh.ARRAY_TEX_UV2] = uv2
		baked_arr[Mesh.ARRAY_CUSTOM0] = custom0

		var bs_arr: Array = all_blend_arrays[si]
		var prim: int = int(all_prims[si])
		var bone8_flag := (orig_am.surface_get_format(si) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS) if orig_am != null else 0
		var out_idx := baked_mesh.get_surface_count()
		baked_mesh.add_surface_from_arrays(prim, baked_arr, bs_arr, {}, bone8_flag | (Mesh.ARRAY_CUSTOM_RGBA8_UNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT))
		var sname := str(all_names[si])
		if not sname.is_empty():
			baked_mesh.surface_set_name(out_idx, sname)
		var smat: Material = all_mats[si]
		if smat != null:
			baked_mesh.surface_set_material(out_idx, smat)

		if has_outline:
			var p_arr := arr.duplicate()
			if p_arr.size() < Mesh.ARRAY_MAX:
				p_arr.resize(Mesh.ARRAY_MAX)
			p_arr[Mesh.ARRAY_NORMAL] = proxy_n
			p_arr[Mesh.ARRAY_COLOR] = proxy_cols
			p_arr[Mesh.ARRAY_TEX_UV2] = uv2
			p_arr[Mesh.ARRAY_CUSTOM0] = null
			p_arr[Mesh.ARRAY_CUSTOM1] = null
			p_arr[Mesh.ARRAY_CUSTOM2] = null
			p_arr[Mesh.ARRAY_CUSTOM3] = null
			var p_idx := proxy_mesh.get_surface_count()
			proxy_mesh.add_surface_from_arrays(prim, p_arr, bs_arr, {}, bone8_flag)
			if not sname.is_empty():
				proxy_mesh.surface_set_name(p_idx, sname)
			proxy_surface_infos.append(info)

	return {
		"baked_mesh": baked_mesh if baked_mesh.get_surface_count() > 0 else null,
		"outline_proxy_mesh": proxy_mesh if proxy_mesh.get_surface_count() > 0 else null,
		"outline_proxy_surfaces": proxy_surface_infos,
	}
