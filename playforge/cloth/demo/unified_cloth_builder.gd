@tool
class_name UnifiedClothBuilder
extends RefCounted

## Procedural mesh & scene builders for Unified StaticMesh + SkeletalMesh Cloth PoC & tests.


static func _make_mat(p_color: Color, p_roughness: float = 0.5, p_cull_disabled: bool = true, p_vertex_color: bool = false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = p_color
	m.roughness = p_roughness
	m.cull_mode = BaseMaterial3D.CULL_DISABLED if p_cull_disabled else BaseMaterial3D.CULL_BACK
	m.vertex_color_use_as_albedo = p_vertex_color
	return m


static func _build_cylinder_arrays(p_from: Vector3, p_to: Vector3, p_radius: float, p_segs: int = 10) -> Array:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var axis := (p_to - p_from).normalized()
	var ref_v := Vector3.RIGHT if absf(axis.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
	var u_ax := axis.cross(ref_v).normalized()
	var v_ax := axis.cross(u_ax).normalized()

	for ring in range(2):
		var c := p_from if ring == 0 else p_to
		for s in range(p_segs):
			var a := TAU * float(s) / float(p_segs)
			var n := (u_ax * cos(a) + v_ax * sin(a)).normalized()
			verts.append(c + n * p_radius)
			normals.append(n)
			uvs.append(Vector2(float(s) / float(p_segs), float(ring)))

	for s in range(p_segs):
		var sn := (s + 1) % p_segs
		var a0 := s
		var b0 := sn
		var a1 := p_segs + s
		var b1 := p_segs + sn
		indices.append_array(PackedInt32Array([a0, b0, b1, a0, b1, a1]))

	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = indices
	return arr


## Station 1: StaticMesh Flag with RIGID Flagpole (Surface 0) + Vertex-Color Pinned Flag (Surface 1).
static func build_static_vertex_color_flag(p_name: String = "StaticFlag", p_cols: int = 16, p_rows: int = 10) -> Dictionary:
	var root := Node3D.new()
	root.name = p_name

	var mesh := ArrayMesh.new()
	# Surface 0: RIGID Flagpole
	var pole_arr := _build_cylinder_arrays(Vector3(0.0, 0.0, 0.0), Vector3(0.0, 2.2, 0.0), 0.035, 10)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, pole_arr)
	var pole_mat := _make_mat(Color(0.55, 0.58, 0.64), 0.35, false)
	pole_mat.resource_name = "Flagpole_Rigid"
	mesh.surface_set_material(0, pole_mat)

	# Surface 1: Flag cloth with Vertex Colors (Alpha = 0.0 along pole edge -> auto FIXED; Alpha = 1.0 -> MOVE).
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var width: float = 1.15
	var height: float = 0.70
	var top_y: float = 2.15

	for r in range(p_rows):
		var v := float(r) / float(p_rows - 1)
		var y := top_y - v * height
		for c in range(p_cols):
			var u := float(c) / float(p_cols - 1)
			var x := 0.04 + u * width
			verts.append(Vector3(x, y, 0.0))
			normals.append(Vector3(0.0, 0.0, 1.0))
			uvs.append(Vector2(u, v))
			var alpha: float = 0.0 if c == 0 else 1.0
			var col := Color(lerpf(0.95, 0.25, u), lerpf(0.28, 0.72, v), lerpf(0.22, 0.95, u), alpha)
			colors.append(col)

	for r in range(p_rows - 1):
		for c in range(p_cols - 1):
			var v00 := r * p_cols + c
			var v10 := r * p_cols + c + 1
			var v01 := (r + 1) * p_cols + c
			var v11 := (r + 1) * p_cols + c + 1
			indices.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))

	var flag_arr := []
	flag_arr.resize(Mesh.ARRAY_MAX)
	flag_arr[Mesh.ARRAY_VERTEX] = verts
	flag_arr[Mesh.ARRAY_NORMAL] = normals
	flag_arr[Mesh.ARRAY_TEX_UV] = uvs
	flag_arr[Mesh.ARRAY_COLOR] = colors
	flag_arr[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, flag_arr)
	var flag_mat := _make_mat(Color.WHITE, 0.55, true, true)
	flag_mat.resource_name = "Flag_Cloth_VC"
	mesh.surface_set_material(1, flag_mat)

	var mi := MeshInstance3D.new()
	mi.name = "FlagMesh"
	mi.mesh = mesh
	root.add_child(mi)

	var asset := ClothAssetData.new()
	asset.solver_profile = ClothSolverProfile.create_preset("Flag")
	asset.solver_profile.use_transfer_motion_ramp = true
	asset.scan_from_mesh(mesh, ClothSectionConfig.SectionRole.RIGID)
	asset.sections[0].role = ClothSectionConfig.SectionRole.RIGID
	asset.sections[1].role = ClothSectionConfig.SectionRole.SIM_AND_RENDER
	asset.sections[1].use_vertex_color_import = true
	asset.sections[1].fixed_alpha_threshold = 0.05

	var cloth := PlayForgeCloth3D.new()
	cloth.name = "PlayForgeCloth3D"
	cloth.cloth_asset = asset
	mi.add_child(cloth)

	return {
		"root": root,
		"mi": mi,
		"cloth": cloth,
		"flag_surface": 1,
		"cols": p_cols,
		"rows": p_rows,
	}


## Station 2: StaticMesh Multi-Section Curtain with Intentional UV-Seam Split + Moving Friction Sphere.
static func build_static_uv_seam_curtain(p_name: String = "StaticCurtain", p_cols_half: int = 8, p_rows: int = 12) -> Dictionary:
	var root := Node3D.new()
	root.name = p_name

	var mesh := ArrayMesh.new()
	# Surface 0: RIGID Curtain Rod
	var rod_arr := _build_cylinder_arrays(Vector3(-0.75, 2.05, 0.0), Vector3(0.75, 2.05, 0.0), 0.03, 10)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, rod_arr)
	var rod_mat := _make_mat(Color(0.72, 0.62, 0.42), 0.3, false)
	rod_mat.resource_name = "CurtainRod_Rigid"
	mesh.surface_set_material(0, rod_mat)

	# Surface 1: Two separate UV-halves meeting along x = 0 with DUPLICATE coincident vertices (UV seam!).
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var seam_pairs: Array = [] # Array of Vector2i(left_idx, right_idx)

	var half_w: float = 0.60
	var height: float = 1.45
	var top_y: float = 2.00

	# Left half: x in [-half_w, 0.0], u in [0.0, 0.5]
	var left_offset: int = 0
	for r in range(p_rows):
		var v := float(r) / float(p_rows - 1)
		var y := top_y - v * height
		for c in range(p_cols_half):
			var t := float(c) / float(p_cols_half - 1)
			var x := lerpf(-half_w, 0.0, t)
			verts.append(Vector3(x, y, 0.0))
			normals.append(Vector3(0.0, 0.0, 1.0))
			uvs.append(Vector2(t * 0.5, v))
			colors.append(Color(0.24, 0.68, 0.86, 0.0 if r == 0 else 1.0))
	for r in range(p_rows - 1):
		for c in range(p_cols_half - 1):
			var v00 := left_offset + r * p_cols_half + c
			var v10 := v00 + 1
			var v01 := v00 + p_cols_half
			var v11 := v01 + 1
			indices.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))

	# Right half: x in [0.0, +half_w], u in [0.55, 1.0] (deliberate UV jump, same XYZ along seam c == 0!)
	var right_offset: int = verts.size()
	for r in range(p_rows):
		var v := float(r) / float(p_rows - 1)
		var y := top_y - v * height
		for c in range(p_cols_half):
			var t := float(c) / float(p_cols_half - 1)
			var x := lerpf(0.0, half_w, t)
			verts.append(Vector3(x, y, 0.0))
			normals.append(Vector3(0.0, 0.0, 1.0))
			uvs.append(Vector2(0.55 + t * 0.45, v))
			colors.append(Color(0.28, 0.76, 0.90, 0.0 if r == 0 else 1.0))
		seam_pairs.append(Vector2i(left_offset + r * p_cols_half + (p_cols_half - 1), right_offset + r * p_cols_half))
	for r in range(p_rows - 1):
		for c in range(p_cols_half - 1):
			var v00 := right_offset + r * p_cols_half + c
			var v10 := v00 + 1
			var v01 := v00 + p_cols_half
			var v11 := v01 + 1
			indices.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))

	var cur_arr := []
	cur_arr.resize(Mesh.ARRAY_MAX)
	cur_arr[Mesh.ARRAY_VERTEX] = verts
	cur_arr[Mesh.ARRAY_NORMAL] = normals
	cur_arr[Mesh.ARRAY_TEX_UV] = uvs
	cur_arr[Mesh.ARRAY_COLOR] = colors
	cur_arr[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, cur_arr)
	var cur_mat := _make_mat(Color(0.22, 0.68, 0.88), 0.52, true, false)
	cur_mat.resource_name = "Curtain_Cloth_UVSeam"
	mesh.surface_set_material(1, cur_mat)

	var mi := MeshInstance3D.new()
	mi.name = "CurtainMesh"
	mi.mesh = mesh
	root.add_child(mi)

	var asset := ClothAssetData.new()
	asset.solver_profile = ClothSolverProfile.create_preset("Curtain")
	asset.solver_profile.contact_friction = 0.85
	asset.scan_from_mesh(mesh, ClothSectionConfig.SectionRole.RIGID)
	asset.sections[0].role = ClothSectionConfig.SectionRole.RIGID
	asset.sections[1].role = ClothSectionConfig.SectionRole.SIM_AND_RENDER
	asset.sections[1].use_vertex_color_import = true
	asset.sections[1].seam_weld_epsilon = 0.002

	var cloth := PlayForgeCloth3D.new()
	cloth.name = "PlayForgeCloth3D"
	cloth.cloth_asset = asset
	mi.add_child(cloth)

	# Moving sphere collider + visual sphere mesh
	var sphere_col := ClothCollider3D.new()
	sphere_col.name = "MovingFrictionSphere"
	sphere_col.shape_type = ClothCollider3D.ShapeType.SPHERE
	sphere_col.radius_0 = 0.24
	sphere_col.friction = 0.85
	sphere_col.position = Vector3(-0.35, 1.18, -0.14)
	cloth.add_child(sphere_col)

	var sphere_vis := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.23
	sm.height = 0.46
	sphere_vis.mesh = sm
	sphere_vis.material_override = _make_mat(Color(0.95, 0.58, 0.20), 0.35, false)
	sphere_col.add_child(sphere_vis)

	return {
		"root": root,
		"mi": mi,
		"cloth": cloth,
		"collider": sphere_col,
		"seam_pairs": seam_pairs,
	}


## Station 3: StaticMesh Sim->Display Thick Banner (SIM_ONLY Surface 0 + Floating Badge -> DEFORMED_BY_SIM Surface 1).
static func build_static_sim_to_display_cloak(p_name: String = "StaticSimToDisplay") -> Dictionary:
	var root := Node3D.new()
	root.name = p_name

	var mesh := ArrayMesh.new()
	var width: float = 0.90
	var height: float = 1.35
	var top_y: float = 2.00

	# Surface 0: Low-poly SIM_ONLY single sheet (7x9) + disconnected Floating Island badge (2x2 quad in front).
	var s_cols := 7
	var s_rows := 9
	var s_verts := PackedVector3Array()
	var s_norms := PackedVector3Array()
	var s_uvs := PackedVector2Array()
	var s_cols_arr := PackedColorArray()
	var s_idx := PackedInt32Array()

	for r in range(s_rows):
		var v := float(r) / float(s_rows - 1)
		var y := top_y - v * height
		for c in range(s_cols):
			var u := float(c) / float(s_cols - 1)
			var x := (u - 0.5) * width
			s_verts.append(Vector3(x, y, 0.0))
			s_norms.append(Vector3(0.0, 0.0, 1.0))
			s_uvs.append(Vector2(u, v))
			s_cols_arr.append(Color(1.0, 1.0, 1.0, 0.0 if r == 0 else 1.0))
	for r in range(s_rows - 1):
		for c in range(s_cols - 1):
			var v00 := r * s_cols + c
			var v10 := v00 + 1
			var v01 := v00 + s_cols
			var v11 := v01 + 1
			s_idx.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))

	# Disconnected Floating Island Badge (NOT sharing any vertices/edges with the sheet, alpha=1.0 -> MOVE!).
	var badge_start: int = s_verts.size()
	var by_center: float = top_y - height * 0.55
	var bw: float = 0.14
	var bh: float = 0.14
	var bz: float = 0.025
	s_verts.append(Vector3(-bw * 0.5, by_center + bh * 0.5, bz))
	s_verts.append(Vector3(bw * 0.5, by_center + bh * 0.5, bz))
	s_verts.append(Vector3(-bw * 0.5, by_center - bh * 0.5, bz))
	s_verts.append(Vector3(bw * 0.5, by_center - bh * 0.5, bz))
	for _k in range(4):
		s_norms.append(Vector3(0.0, 0.0, 1.0))
		s_uvs.append(Vector2(0.5, 0.5))
		s_cols_arr.append(Color(1.0, 0.85, 0.15, 1.0)) # Unpinned floating island!
	s_idx.append_array(PackedInt32Array([
		badge_start, badge_start + 1, badge_start + 3,
		badge_start, badge_start + 3, badge_start + 2,
	]))

	var sim_arr := []
	sim_arr.resize(Mesh.ARRAY_MAX)
	sim_arr[Mesh.ARRAY_VERTEX] = s_verts
	sim_arr[Mesh.ARRAY_NORMAL] = s_norms
	sim_arr[Mesh.ARRAY_TEX_UV] = s_uvs
	sim_arr[Mesh.ARRAY_COLOR] = s_cols_arr
	sim_arr[Mesh.ARRAY_INDEX] = s_idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sim_arr)
	var sim_mat := _make_mat(Color(0.2, 0.9, 0.95), 0.4, true)
	sim_mat.resource_name = "Cloak_SimProxy"
	mesh.surface_set_material(0, sim_mat)

	# Surface 1: High-res THICK double-sided Display mesh (DEFORMED_BY_SIM, thickness = 0.03 m).
	var d_cols := 15
	var d_rows := 19
	var half_thick: float = 0.015
	var d_verts := PackedVector3Array()
	var d_norms := PackedVector3Array()
	var d_uvs := PackedVector2Array()
	var d_idx := PackedInt32Array()

	# Front face (+half_thick, CCW winding for +Z outward normal)
	for r in range(d_rows):
		var v := float(r) / float(d_rows - 1)
		var y := top_y - v * height
		for c in range(d_cols):
			var u := float(c) / float(d_cols - 1)
			var x := (u - 0.5) * width
			d_verts.append(Vector3(x, y, half_thick))
			d_norms.append(Vector3(0.0, 0.0, 1.0))
			d_uvs.append(Vector2(u, v))
	for r in range(d_rows - 1):
		for c in range(d_cols - 1):
			var v00 := r * d_cols + c
			var v10 := v00 + 1
			var v01 := v00 + d_cols
			var v11 := v01 + 1
			d_idx.append_array(PackedInt32Array([v00, v01, v11, v00, v11, v10]))

	# Back face (-half_thick, CCW winding for -Z outward normal)
	var back_off: int = d_verts.size()
	for r in range(d_rows):
		var v := float(r) / float(d_rows - 1)
		var y := top_y - v * height
		for c in range(d_cols):
			var u := float(c) / float(d_cols - 1)
			var x := (u - 0.5) * width
			d_verts.append(Vector3(x, y, -half_thick))
			d_norms.append(Vector3(0.0, 0.0, -1.0))
			d_uvs.append(Vector2(u, v))
	for r in range(d_rows - 1):
		for c in range(d_cols - 1):
			var v00 := back_off + r * d_cols + c
			var v10 := v00 + 1
			var v01 := v00 + d_cols
			var v11 := v01 + 1
			d_idx.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))

	var disp_arr := []
	disp_arr.resize(Mesh.ARRAY_MAX)
	disp_arr[Mesh.ARRAY_VERTEX] = d_verts
	disp_arr[Mesh.ARRAY_NORMAL] = d_norms
	disp_arr[Mesh.ARRAY_TEX_UV] = d_uvs
	disp_arr[Mesh.ARRAY_INDEX] = d_idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, disp_arr)
	var disp_mat := _make_mat(Color(0.54, 0.28, 0.78), 0.52, true)
	disp_mat.resource_name = "Cloak_ThickDisplay"
	mesh.surface_set_material(1, disp_mat)

	# Surface 2: Rigid top bar so the thick cloak hangs cleanly from a mount.
	var bar_arr := _build_cylinder_arrays(Vector3(-0.52, top_y + 0.02, 0.0), Vector3(0.52, top_y + 0.02, 0.0), 0.028, 10)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bar_arr)
	var bar_mat := _make_mat(Color(0.68, 0.66, 0.72), 0.35, false)
	bar_mat.resource_name = "CloakBar_Rigid"
	mesh.surface_set_material(2, bar_mat)

	var mi := MeshInstance3D.new()
	mi.name = "ThickCloakMesh"
	mi.mesh = mesh
	root.add_child(mi)

	var asset := ClothAssetData.new()
	asset.solver_profile = ClothSolverProfile.create_preset("HeavyCape")
	asset.solver_profile.enable_backstop = false
	asset.scan_from_mesh(mesh, ClothSectionConfig.SectionRole.RIGID)
	asset.sections[0].role = ClothSectionConfig.SectionRole.SIM_ONLY
	asset.sections[0].use_vertex_color_import = true
	asset.sections[0].auto_bind_floating_islands = true
	asset.sections[1].role = ClothSectionConfig.SectionRole.DEFORMED_BY_SIM
	asset.sections[1].sim_surface_index = 0
	asset.sections[1].max_triangles_per_vertex = 4
	asset.sections[1].deform_influence_radius = 0.35
	asset.sections[2].role = ClothSectionConfig.SectionRole.RIGID

	var cloth := PlayForgeCloth3D.new()
	cloth.name = "PlayForgeCloth3D"
	cloth.cloth_asset = asset
	mi.add_child(cloth)

	return {
		"root": root,
		"mi": mi,
		"cloth": cloth,
		"badge_start": badge_start,
		"front_count": back_off,
		"thickness": half_thick * 2.0,
	}


static func _append_skinned_box(
		r_verts: PackedVector3Array,
		r_norms: PackedVector3Array,
		r_uvs: PackedVector2Array,
		r_bones: PackedInt32Array,
		r_weights: PackedFloat32Array,
		r_idx: PackedInt32Array,
		p_center: Vector3,
		p_size: Vector3,
		p_bone_idx: int) -> void:
	var bm := BoxMesh.new()
	bm.size = p_size
	var arr: Array = bm.surface_get_arrays(0)
	var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var n: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var base := r_verts.size()
	for i in range(v.size()):
		r_verts.append(v[i] + p_center)
		r_norms.append(n[i])
		r_uvs.append(uv[i])
		r_bones.append_array(PackedInt32Array([p_bone_idx, 0, 0, 0]))
		r_weights.append_array(PackedFloat32Array([1.0, 0.0, 0.0, 0.0]))
	for k in range(ix.size()):
		r_idx.append(base + ix[k])


static func _add_skinned_character_body_surface(
		p_mesh: ArrayMesh,
		p_spine_bone: int,
		p_thigh_l: int,
		p_thigh_r: int,
		p_color: Color,
		p_mat_name: String) -> void:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()
	# Torso + Head + Left/Right Legs all combined into 1 RIGID GPU-skinned surface (0.000 ms CPU!).
	_append_skinned_box(verts, norms, uvs, bones, weights, indices, Vector3(0.0, 1.32, 0.0), Vector3(0.36, 0.52, 0.22), p_spine_bone)
	_append_skinned_box(verts, norms, uvs, bones, weights, indices, Vector3(0.0, 1.72, 0.0), Vector3(0.22, 0.22, 0.22), p_spine_bone)
	if p_thigh_l >= 0:
		_append_skinned_box(verts, norms, uvs, bones, weights, indices, Vector3(-0.11, 0.62, 0.0), Vector3(0.14, 0.68, 0.14), p_thigh_l)
	if p_thigh_r >= 0:
		_append_skinned_box(verts, norms, uvs, bones, weights, indices, Vector3(0.11, 0.62, 0.0), Vector3(0.14, 0.68, 0.14), p_thigh_r)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_BONES] = bones
	arr[Mesh.ARRAY_WEIGHTS] = weights
	arr[Mesh.ARRAY_INDEX] = indices
	var sidx := p_mesh.get_surface_count()
	p_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var mat := _make_mat(p_color, 0.52, false)
	mat.resource_name = p_mat_name
	p_mesh.surface_set_material(sidx, mat)


## Station 4: Unified SkeletalMesh Character (Single MeshInstance3D with RIGID Body Surface 0 + SIM Skirt Surface 1 + Custom Skin).
static func build_skeletal_multi_section_character(p_name: String = "SkeletalSkirtChar") -> Dictionary:
	var root := Node3D.new()
	root.name = p_name

	var sk := Skeleton3D.new()
	sk.name = "Skeleton3D"
	root.add_child(sk)

	var b_root := ClothCharacterBuilder._add_bone(sk, "Root", -1, Vector3.ZERO)
	var b_pelvis := ClothCharacterBuilder._add_bone(sk, "Pelvis", b_root, Vector3(0.0, 1.02, 0.0))
	var b_spine := ClothCharacterBuilder._add_bone(sk, "Spine", b_pelvis, Vector3(0.0, 0.42, 0.0))
	var b_thigh_l := ClothCharacterBuilder._add_bone(sk, "Thigh_L", b_pelvis, Vector3(-0.11, -0.05, 0.0))
	var b_thigh_r := ClothCharacterBuilder._add_bone(sk, "Thigh_R", b_pelvis, Vector3(0.11, -0.05, 0.0))
	sk.reset_bone_poses()

	var mesh := ArrayMesh.new()
	# Surface 0: RIGID Skinned Body Torso + Head + Legs (stays on GPU skinning at 0.000 ms CPU!)
	_add_skinned_character_body_surface(mesh, b_spine, b_thigh_l, b_thigh_r, Color(0.32, 0.38, 0.48), "Body_Rigid_Skinned")

	# Surface 1: Skinned Skirt with Vertex Color Alpha pinning along waistband!
	var cols := 32
	var rows := 16
	var top_r := 0.23
	var bot_r := 0.42
	var height := 0.66
	var pelvis_y: float = sk.get_bone_global_rest(b_pelvis).origin.y - 0.02
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()

	for r in range(rows):
		var v := float(r) / float(rows - 1)
		var rad := lerpf(top_r, bot_r, v)
		var y := pelvis_y - v * height
		for c in range(cols):
			var u := float(c) / float(cols)
			var ang := u * TAU
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			verts.append(Vector3(dir.x * rad, y, dir.z * rad))
			normals.append(dir)
			uvs.append(Vector2(u, v))
			colors.append(Color(0.20, 0.65, 0.96, 0.0 if r <= 1 else 1.0))
			bones.append_array(PackedInt32Array([b_pelvis, 0, 0, 0]))
			weights.append_array(PackedFloat32Array([1.0, 0.0, 0.0, 0.0]))
	for r in range(rows - 1):
		for c in range(cols):
			var cn := (c + 1) % cols
			var v00 := r * cols + c
			var v10 := r * cols + cn
			var v01 := (r + 1) * cols + c
			var v11 := (r + 1) * cols + cn
			indices.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))

	var skirt_arr := []
	skirt_arr.resize(Mesh.ARRAY_MAX)
	skirt_arr[Mesh.ARRAY_VERTEX] = verts
	skirt_arr[Mesh.ARRAY_NORMAL] = normals
	skirt_arr[Mesh.ARRAY_TEX_UV] = uvs
	skirt_arr[Mesh.ARRAY_COLOR] = colors
	skirt_arr[Mesh.ARRAY_BONES] = bones
	skirt_arr[Mesh.ARRAY_WEIGHTS] = weights
	skirt_arr[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, skirt_arr)
	var skirt_mat := _make_mat(Color(0.20, 0.66, 0.96), 0.48, true)
	skirt_mat.resource_name = "Skirt_Cloth_Skinned"
	mesh.surface_set_material(1, skirt_mat)

	# Build explicit Godot Skin resource (matches imported .glb characters).
	var skin := sk.create_skin_from_rest_transforms()

	var mi := MeshInstance3D.new()
	mi.name = "CharacterMesh"
	mi.mesh = mesh
	mi.skin = skin
	sk.add_child(mi)
	mi.skeleton = NodePath("..")

	var asset := ClothAssetData.new()
	asset.solver_profile = ClothSolverProfile.create_preset("Cotton")
	asset.reference_bone_name = "Pelvis"
	asset.scan_from_mesh(mesh, ClothSectionConfig.SectionRole.RIGID)
	asset.sections[0].role = ClothSectionConfig.SectionRole.RIGID
	asset.sections[1].role = ClothSectionConfig.SectionRole.SIM_AND_RENDER
	asset.sections[1].reduction_cell_size = 0.045
	asset.sections[1].use_vertex_color_import = true

	var cloth := PlayForgeCloth3D.new()
	cloth.name = "PlayForgeCloth3D"
	cloth.cloth_asset = asset
	mi.add_child(cloth)

	# Bone-attached Tapered Capsule Colliders on both thighs!
	for side_name in ["Thigh_L", "Thigh_R"]:
		var col := ClothCollider3D.new()
		col.name = side_name + "_Collider"
		col.shape_type = ClothCollider3D.ShapeType.TAPERED_CAPSULE
		col.bone_name = side_name
		col.local_p0 = Vector3(0.0, -0.05, 0.0)
		col.local_p1 = Vector3(0.0, -0.45, 0.0)
		col.radius_0 = 0.095
		col.radius_1 = 0.072
		col.friction = 0.35
		cloth.add_child(col)

	return {
		"root": root,
		"skeleton": sk,
		"mi": mi,
		"cloth": cloth,
		"b_pelvis": b_pelvis,
		"b_spine": b_spine,
		"b_thigh_l": b_thigh_l,
		"b_thigh_r": b_thigh_r,
	}


## Station 5: Unified SkeletalMesh Thick Cape (RIGID Torso S0 + SIM_ONLY Proxy S1 -> DEFORMED_BY_SIM Thick Cape S2).
static func build_skeletal_sim_to_display_cape(p_name: String = "SkeletalThickCapeChar") -> Dictionary:
	var root := Node3D.new()
	root.name = p_name

	var sk := Skeleton3D.new()
	sk.name = "Skeleton3D"
	root.add_child(sk)
	var b_root := ClothCharacterBuilder._add_bone(sk, "Root", -1, Vector3.ZERO)
	var b_pelvis := ClothCharacterBuilder._add_bone(sk, "Pelvis", b_root, Vector3(0.0, 1.00, 0.0))
	var b_spine := ClothCharacterBuilder._add_bone(sk, "Spine", b_pelvis, Vector3(0.0, 0.45, 0.0))
	sk.reset_bone_poses()

	var mesh := ArrayMesh.new()
	# Surface 0: RIGID Skinned Torso + Head + Standing Legs
	_add_skinned_character_body_surface(mesh, b_spine, b_pelvis, b_pelvis, Color(0.38, 0.34, 0.42), "Armor_Rigid_Skinned")

	var spine_y: float = sk.get_bone_global_rest(b_spine).origin.y + 0.08
	var base_z: float = -0.18
	var width: float = 0.62
	var height: float = 0.96

	# Surface 1: Low-poly SIM_ONLY skinned cape proxy (6x8)
	var s_cols := 6
	var s_rows := 8
	var s_verts := PackedVector3Array()
	var s_norms := PackedVector3Array()
	var s_uvs := PackedVector2Array()
	var s_colors := PackedColorArray()
	var s_bones := PackedInt32Array()
	var s_weights := PackedFloat32Array()
	var s_idx := PackedInt32Array()

	for r in range(s_rows):
		var v := float(r) / float(s_rows - 1)
		var y := spine_y - v * height
		var z := base_z - v * 0.05
		for c in range(s_cols):
			var u := float(c) / float(s_cols - 1)
			var x := (u - 0.5) * width * (1.0 + 0.22 * v)
			s_verts.append(Vector3(x, y, z))
			s_norms.append(Vector3(0.0, 0.0, -1.0))
			s_uvs.append(Vector2(u, v))
			s_colors.append(Color(1.0, 1.0, 1.0, 0.0 if r == 0 else 1.0))
			s_bones.append_array(PackedInt32Array([b_spine, 0, 0, 0]))
			s_weights.append_array(PackedFloat32Array([1.0, 0.0, 0.0, 0.0]))
	for r in range(s_rows - 1):
		for c in range(s_cols - 1):
			var v00 := r * s_cols + c
			var v10 := v00 + 1
			var v01 := v00 + s_cols
			var v11 := v01 + 1
			s_idx.append_array(PackedInt32Array([v00, v01, v11, v00, v11, v10]))

	var sim_arr := []
	sim_arr.resize(Mesh.ARRAY_MAX)
	sim_arr[Mesh.ARRAY_VERTEX] = s_verts
	sim_arr[Mesh.ARRAY_NORMAL] = s_norms
	sim_arr[Mesh.ARRAY_TEX_UV] = s_uvs
	sim_arr[Mesh.ARRAY_COLOR] = s_colors
	sim_arr[Mesh.ARRAY_BONES] = s_bones
	sim_arr[Mesh.ARRAY_WEIGHTS] = s_weights
	sim_arr[Mesh.ARRAY_INDEX] = s_idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sim_arr)
	var sim_mat := _make_mat(Color(0.2, 0.9, 0.95), 0.4, true)
	sim_mat.resource_name = "Cape_SimProxy"
	mesh.surface_set_material(1, sim_mat)

	# Surface 2: High-res THICK Display Cape (DEFORMED_BY_SIM from Surface 1, thickness 0.024 m).
	var d_cols := 16
	var d_rows := 20
	var half_thick: float = 0.012
	var d_verts := PackedVector3Array()
	var d_norms := PackedVector3Array()
	var d_uvs := PackedVector2Array()
	var d_bones := PackedInt32Array()
	var d_weights := PackedFloat32Array()
	var d_idx := PackedInt32Array()

	for side in range(2):
		var off_start: int = d_verts.size()
		var z_off: float = -half_thick if side == 0 else half_thick
		var n_vec: Vector3 = Vector3(0.0, 0.0, -1.0) if side == 0 else Vector3(0.0, 0.0, 1.0)
		for r in range(d_rows):
			var v := float(r) / float(d_rows - 1)
			var y := spine_y - v * height
			var z := base_z - v * 0.05 + z_off
			for c in range(d_cols):
				var u := float(c) / float(d_cols - 1)
				var x := (u - 0.5) * width * (1.0 + 0.22 * v)
				d_verts.append(Vector3(x, y, z))
				d_norms.append(n_vec)
				d_uvs.append(Vector2(u, v))
				d_bones.append_array(PackedInt32Array([b_spine, 0, 0, 0]))
				d_weights.append_array(PackedFloat32Array([1.0, 0.0, 0.0, 0.0]))
		for r in range(d_rows - 1):
			for c in range(d_cols - 1):
				var v00 := off_start + r * d_cols + c
				var v10 := v00 + 1
				var v01 := v00 + d_cols
				var v11 := v01 + 1
				if side == 0:
					d_idx.append_array(PackedInt32Array([v00, v01, v11, v00, v11, v10]))
				else:
					d_idx.append_array(PackedInt32Array([v00, v10, v11, v00, v11, v01]))

	var disp_arr := []
	disp_arr.resize(Mesh.ARRAY_MAX)
	disp_arr[Mesh.ARRAY_VERTEX] = d_verts
	disp_arr[Mesh.ARRAY_NORMAL] = d_norms
	disp_arr[Mesh.ARRAY_TEX_UV] = d_uvs
	disp_arr[Mesh.ARRAY_BONES] = d_bones
	disp_arr[Mesh.ARRAY_WEIGHTS] = d_weights
	disp_arr[Mesh.ARRAY_INDEX] = d_idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, disp_arr)
	var disp_mat := _make_mat(Color(0.84, 0.24, 0.30), 0.50, true)
	disp_mat.resource_name = "Cape_ThickDisplay"
	mesh.surface_set_material(2, disp_mat)

	var skin := sk.create_skin_from_rest_transforms()
	var mi := MeshInstance3D.new()
	mi.name = "CapeCharMesh"
	mi.mesh = mesh
	mi.skin = skin
	sk.add_child(mi)
	mi.skeleton = NodePath("..")

	var asset := ClothAssetData.new()
	asset.solver_profile = ClothSolverProfile.create_preset("HeavyCape")
	asset.reference_bone_name = "Spine"
	asset.scan_from_mesh(mesh, ClothSectionConfig.SectionRole.RIGID)
	asset.sections[0].role = ClothSectionConfig.SectionRole.RIGID
	asset.sections[1].role = ClothSectionConfig.SectionRole.SIM_ONLY
	asset.sections[1].use_vertex_color_import = true
	asset.sections[2].role = ClothSectionConfig.SectionRole.DEFORMED_BY_SIM
	asset.sections[2].sim_surface_index = 1
	asset.sections[2].max_triangles_per_vertex = 4
	asset.sections[2].deform_influence_radius = 0.30

	var cloth := PlayForgeCloth3D.new()
	cloth.name = "PlayForgeCloth3D"
	cloth.cloth_asset = asset
	mi.add_child(cloth)

	var torso_col := ClothCollider3D.new()
	torso_col.name = "TorsoCollider"
	torso_col.shape_type = ClothCollider3D.ShapeType.TAPERED_CAPSULE
	torso_col.bone_name = "Spine"
	torso_col.local_p0 = Vector3(0.0, 0.05, 0.0)
	torso_col.local_p1 = Vector3(0.0, -0.45, 0.0)
	torso_col.radius_0 = 0.16
	torso_col.radius_1 = 0.15
	cloth.add_child(torso_col)

	return {
		"root": root,
		"skeleton": sk,
		"mi": mi,
		"cloth": cloth,
		"b_spine": b_spine,
		"disp_surface": 2,
		"half_count": d_cols * d_rows,
	}
