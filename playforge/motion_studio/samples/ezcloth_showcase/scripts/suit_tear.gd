extends RefCounted
const Deform = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")
## The suit's unused CUSTOM0 channel stores the position before skinning.
## Cast against the posed fabric once per drag, then keep damage in that space.
const FABRIC = preload("res://scripts/suit_tear.gdshader")
const SHOGUN_FABRIC = preload("res://scripts/shogun_tear.gdshader")
const Abdomen = preload("res://scripts/abdomen.gd")
var abdomen := Abdomen.new()
const MAX_CUTS := Deform.Limits.MAX_CUTS
const HOLD := 2.0
const REPAIR := 1.5
var _ages: Array[float] = []
var _active: Array[int] = []
var _closure := PackedFloat32Array()
const SAMPLES := Deform.Limits.PATH_SAMPLES
const LENGTH_SCALE := 0.70
# Clear patches measured on the bind mesh: EVE's upper arm and Tachy's forehead.
const SKIN := {
	"eve": ["MI_P_EVE_09_Skin", Vector4(0.726,0.760,0.021,0.045)],
	"tachy": ["MI_CH_NA_21_Head", Vector4(0.5,0.189,0.051,0.049)]
}
const SUITS := {
	"eve": ["CH_P_EVE_09", "MI_CH_P_EVE_09_Suit"],
	"tachy": ["CH_NPC_TachyNPC_Body", "MI_CH_P_EVE_10_Suit"],
}

var count := 0
var _body: MeshInstance3D
var _rig: Skeleton3D
var _spine := -1
var _spine_bind := Basis.IDENTITY
var _material: ShaderMaterial
var lace: ShaderMaterial
# 쇼군 다중 메시(상체/하체/허리천/어깨갑옷) 등 모든 찢김/손상 대상 머티리얼 통합 배열.
var materials: Array[ShaderMaterial] = []
# 직전 커밋된 스트로크가 주로 갑옷(금속/투구/방어구) 부위에 맞았는지 기록한다.
var last_hit_armor := false
var _last_trace_armor_hits := 0
var _last_trace_hits := 0
var _pick_rest: PackedVector3Array
var _pick_armor: PackedFloat32Array
var _pick_bones: PackedInt32Array
var _pick_weights: PackedFloat32Array
# 쇼군 다중 메시의 커팅 전후 라이브 ArrayMesh 참조를 추적해 삭제된 갑옷 삼각형이 픽커에 남지 않도록 한다.
var _shogun_meshes: Array[MeshInstance3D] = []
var _shogun_mesh_refs: Array[Mesh] = []
var _rest: PackedVector3Array
var _indices: PackedInt32Array
var _bones: PackedInt32Array
var _weights: PackedFloat32Array
var _picker: Array[AABB] = []
var _posed: PackedVector3Array
var _paths := PackedVector4Array()
var _bounds := PackedVector4Array()
var _start := Vector2.INF
# A frozen pose is partitioned into consecutive face ranges for touch picking.
const BLOCK_FACES := 96
var _block_bounds: Array[Dictionary] = []
var _chunks: Array[TriangleMesh] = []
var _palette: Array[Transform3D] = []
var _skinned := PackedByteArray()
var _trail_slots := 0
var _trail := PackedVector3Array()
var _trail_slot := -1
var _trail_tip := Vector2.INF

# 바인드 정점 좌표(xyz)와 정점별 갑옷 마스크(w: 1=갑옷, 0=천)를 CUSTOM0 RGBA float 배열로 패킹한다.
static func _pack_custom0(verts: PackedVector3Array, armor_flags: PackedFloat32Array) -> PackedFloat32Array:
	var n := verts.size()
	var out := PackedFloat32Array()
	out.resize(n * 4)
	for i in n:
		var v := verts[i]
		var j := i * 4
		out[j] = v.x
		out[j + 1] = v.y
		out[j + 2] = v.z
		out[j + 3] = armor_flags[i] if i < armor_flags.size() else 0.0
	return out

# One rest-space triangle per render vertex and LOD. Each float holds an exact
# 24-bit integer: cell origin + diagonal bit, then two 8-bit barycentric weights.
# The same binding survives index-only render LOD changes and GPU skinning.
const Chest = preload("res://scripts/chest_dynamics.gd")
# Optional CPU skin/normal pass for comparison. Default to GPU surface deformation.
var smooth_surface := false
var _surface_frames: Array[Dictionary] = []
var mapped_vertices := 0
var mapping_bind_us := 0

var _surface_role := "eve"

func _surface_links(vertices: PackedVector3Array, role: String) -> PackedFloat32Array:
	var begin := Time.get_ticks_usec()
	var links := PackedFloat32Array()
	links.resize(vertices.size()*4)
	var joint_y := _rig.get_bone_global_rest(_rig.find_bone("Ab-L-Breast")).origin.y
	_surface_role = role
	var grids: Array[PackedVector3Array] = []
	for lod in 3:
		var points := PackedVector3Array()
		for row in Chest.LOD_ROWS[lod]: points.append_array(Chest.grid_row(role,row,lod))
		grids.append(points)
	for index in vertices.size():
		var p := vertices[index]
		if p.z < 0.025 or absf(p.x) > 0.125 or absf(p.y-joint_y) > 0.075: continue
		var xy := Vector2(absf(p.x),p.y-joint_y)
		for lod in 3:
			var rows: Array = Chest.LOD_ROWS[lod]
			var stride := Chest.grid_columns(role,lod)
			var grid := grids[lod]
			if xy.y > grid[0].y or xy.y < grid[-1].y: break
			var r := 0
			while r+2 < rows.size() and xy.y < grid[(r+1)*stride].y: r += 1
			var top: int = r*stride
			var bottom: int = (r+1)*stride
			var v := inverse_lerp(grid[top].y,grid[bottom].y,xy.y)
			# Intersect this Y slice with each triangle. The side turns back
			# toward the torso, so X alone cannot identify a column.
			var point := Vector3(xy.x,xy.y,p.z)
			var c := 0
			var u := 0.0
			var second := false
			var best := INF
			for col in stride-1:
				var a := grid[top+col]
				var b := grid[top+col+1]
				var d := grid[bottom+col]
				var e := grid[bottom+col+1]
				var dir := b-a
				var diff := point-a.lerp(d,v)
				var t := clampf(diff.dot(dir)/dir.length_squared(),0,1-v)
				var dist := (diff-dir*t).length_squared()
				if dist < best:
					best = dist
					c = col
					u = t
					second = false
				dir = d-e
				diff = point-b.lerp(e,v)
				t = clampf(diff.dot(dir)/dir.length_squared(),0,v)
				dist = (diff-dir*t).length_squared()
				if dist < best:
					best = dist
					c = col
					u = t
					second = true
			if second: v = 1.0-v
			if lod == 0:
				var fade := (1.0-smoothstep(0.025,0.055,sqrt(best))) * smoothstep(0.005,0.022,xy.x)
				if fade <= 0.0: break
				links[4*index+3] = fade
				mapped_vertices += 1
			var k := r*stride+c
			if p.x < 0: k += rows.size()*stride
			var wu := clampi(roundi(u*255.0),0,255)
			var wv := clampi(roundi(v*255.0),0,255-wu)
			# Float32 has two-unit spacing above 2^24. Preserve the
			# triangle and avoid rounding the last weight into the next byte.
			if k >= 128: wv &= ~1
			links[index*4+lod] = float(((k*2+int(second))<<16) | (wu<<8) | wv)
	mapping_bind_us += Time.get_ticks_usec()-begin
	return links

func apply_deform_profile(profile: Deform.Profile) -> void:
	for material in materials:
		Deform.apply_profile(material, profile)
	if abdomen.material:
		Deform.apply_profile(abdomen.material, profile)

# Dense output IDs are stable when a model LOD replaces just the index buffer.
func _frame_ids(links: PackedFloat32Array) -> PackedFloat32Array:
	var ids := PackedFloat32Array()
	ids.resize(links.size() / 4)
	var count := 0
	for i in ids.size():
		if links[4*i+3] > 0:
			count += 1
			ids[i] = count
	return ids

func _bind_frames(lod: int) -> void:
	_surface_frames.clear()
	for mat in [_material,lace]:
		if mat: mat.set_shader_parameter("surface_smooth",false)
	if lod < 0 or not smooth_surface or not ClassDB.class_exists("EzClothSurfaceFrame"): return
	var mesh: ArrayMesh = _body.mesh
	for surface in mesh.get_surface_count():
		var mat := mesh.surface_get_material(surface)
		if not mat or (mat != _material and mat != lace): continue
		var a := mesh.surface_get_arrays(surface)
		var links: PackedFloat32Array = a[Mesh.ARRAY_CUSTOM1]
		var frame = ClassDB.instantiate("EzClothSurfaceFrame")
		if not frame.bind_surface([a[Mesh.ARRAY_VERTEX],a[Mesh.ARRAY_NORMAL],a[Mesh.ARRAY_INDEX],
				a[Mesh.ARRAY_BONES],a[Mesh.ARRAY_WEIGHTS]],links,lod,Chest.grid_columns(_surface_role,lod),Chest.SURFACE_CAPACITY): continue
		var ids: PackedInt32Array = frame.bind_indices()
		var bones := PackedInt32Array()
		var rests: Array[Transform3D] = []
		var palette: Array[Transform3D] = []
		for id in ids:
			var bone := _body.skin.get_bind_bone(id)
			if bone < 0: bone = _rig.find_bone(_body.skin.get_bind_name(id))
			if bone < 0: break
			bones.append(bone)
			rests.append(_body.skin.get_bind_pose(id))
		if bones.size() != ids.size(): continue
		palette.resize(ids.size())
		_surface_frames.append({"frame":frame,"bones":bones,"rests":rests,"palette":palette,
			"material":mat,"texture":null,"image":null})

func set_surface_mode(enabled: bool, lod: int) -> void:
	_bind_frames(lod if enabled else -1)
	for mat in [_material,lace]:
		if mat:
			mat.set_shader_parameter("surface_stride",Chest.grid_columns(_surface_role,lod))
			Deform.surface_lod(mat, lod if enabled else -1)

func upload_surface(deltas: PackedVector3Array) -> void:
	_material.set_shader_parameter("surface_motion",deltas)
	if lace: lace.set_shader_parameter("surface_motion",deltas)
	if _surface_frames.is_empty(): return
	var local := Transform3D(_body.global_basis.transposed(),Vector3.ZERO) * deltas
	for section in _surface_frames:
		var palette: Array = section.palette
		var bones: PackedInt32Array = section.bones
		var rests: Array = section.rests
		for i in bones.size():
			palette[i] = _rig.get_bone_global_pose(bones[i]) * rests[i]
		var bytes: PackedByteArray = section.frame.rotations(palette,local)
		if bytes.is_empty():
			section.material.set_shader_parameter("surface_smooth",false)
			continue
		var height := bytes.size() / 4096
		if section.texture == null:
			section.image = Image.create_from_data(256,height,false,Image.FORMAT_RGBAF,bytes)
			section.texture = ImageTexture.create_from_image(section.image)
			section.material.set_shader_parameter("surface_rotation",section.texture)
			section.material.set_shader_parameter("surface_smooth",true)
		else:
			section.image.set_data(256,height,false,Image.FORMAT_RGBAF,bytes)
			section.texture.update(section.image)

static func _const_armor_flags(count_v: int, value: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(count_v)
	out.fill(value)
	return out

# 쇼군 M02_Upperbody / M01_lowerbody의 8레이어 마스크 텍스처를 1회 샘플링해 정점별 갑옷 여부를 계산한다.
static func _sample_shogun_armor_flags(verts: PackedVector3Array, uvs: PackedVector2Array, orig: ShaderMaterial, is_upper: bool) -> PackedFloat32Array:
	var n := verts.size()
	var out := PackedFloat32Array()
	out.resize(n)
	out.fill(0.0)
	if orig == null or uvs.size() != n:
		return out
	var m1_tex := orig.get_shader_parameter("tex_mask1") as Texture2D
	var m2_tex := orig.get_shader_parameter("tex_mask2") as Texture2D
	var m1_img: Image = m1_tex.get_image() if m1_tex else null
	var m2_img: Image = m2_tex.get_image() if m2_tex else null
	if m1_img and m1_img.is_compressed():
		m1_img.decompress()
	if m2_img and m2_img.is_compressed():
		m2_img.decompress()
	var tile_v: Variant = orig.get_shader_parameter("mask1_tile")
	var tile := float(tile_v) if tile_v != null else 1.0
	var mh_v: Variant = orig.get_shader_parameter("mask_harden")
	var mask_harden := float(mh_v) if mh_v != null else 1.0
	var l0_pbr_v: Variant = orig.get_shader_parameter("l0_bg_pbr")
	var l0_pbr: Vector4 = l0_pbr_v as Vector4 if l0_pbr_v is Vector4 else Vector4(0.0, 0.8, 0.4, 0.0)
	var pbr_names := ["", "l1_m1r_pbr", "l2_m1g_pbr", "l3_m1b_pbr", "l4_m1a_pbr", "l5_m2r_pbr", "l6_m2g_pbr", "l7_extra_pbr", "l8_extra_pbr"]
	var layers: Array[Dictionary] = []
	for k in range(1, 9):
		var en_v: Variant = orig.get_shader_parameter("l%d_enabled" % k)
		if en_v != null and en_v == true:
			var pbr_v: Variant = orig.get_shader_parameter(pbr_names[k])
			if pbr_v is Vector4:
				layers.append({"src": int(orig.get_shader_parameter("l%d_src" % k)), "pbr": pbr_v as Vector4})
	var m1_w := m1_img.get_width() if m1_img else 0
	var m1_h := m1_img.get_height() if m1_img else 0
	var m2_w := m2_img.get_width() if m2_img else 0
	var m2_h := m2_img.get_height() if m2_img else 0
	for i in n:
		# 투구(M02_Upperbody y>=1.56) 및 부츠 밑창/굽(M01_lowerbody y<=0.16)은 마스크와 무관하게 갑옷으로 보호한다.
		if is_upper and verts[i].y >= 1.56:
			out[i] = 1.0
			continue
		if not is_upper and verts[i].y <= 0.16:
			out[i] = 1.0
			continue
		var uv := uvs[i]
		var c1 := m1_img.get_pixel(posmod(int(uv.x * tile * m1_w), m1_w), posmod(int(uv.y * tile * m1_h), m1_h)) if (m1_img and m1_w > 0 and m1_h > 0) else Color(0, 0, 0, 0)
		var c2 := m2_img.get_pixel(posmod(int(uv.x * m2_w), m2_w), posmod(int(uv.y * m2_h), m2_h)) if (m2_img and m2_w > 0 and m2_h > 0) else Color(0, 0, 0, 0)
		var pbr := l0_pbr
		for L in layers:
			var si := int(L.src)
			var w := 0.0
			match si:
				0: w = c1.r
				1: w = c1.g
				2: w = c1.b
				3: w = c1.a
				4: w = c2.r
				5: w = c2.g
				6: w = c2.b
				7: w = c2.a
			# GPU 셰이더의 harden_mask()와 동일하게 마스크 경계를 경화해 CPU 갑옷 판별을 일치시킨다.
			var hw := clampf((w - 0.5) * mask_harden + 0.5, 0.0, 1.0) if mask_harden > 1.001 else clampf(w, 0.0, 1.0)
			pbr = pbr.lerp(L.pbr as Vector4, hw)
		# 금속 갑옷(cls≈4)과 보석(cls≈6)만 갑옷으로 보호하고, 클리어코트 라텍스 타이즈(cls≈5)는 찢김·속살 피부 노출 대상으로 분류한다.
		var is_metal_or_gem := (pbr.w >= 3.5 and pbr.w < 4.5) or pbr.w >= 5.5
		out[i] = 1.0 if is_metal_or_gem else 0.0
	return out

# M01_lowerbody의 연결 섬을 분석해 다리/허벅지/골반 본이 스키닝된 타이즈 본체 섬(y>0.18) 전체를
# 찢김·속살 피부 노출(0.0)로 통일하고, 분리된 외부 갑옷 판(loincloth/hip_flap/캡/부츠 밑창)은 갑옷(1.0)으로 보호한다.
static func _classify_shogun_lowerbody_armor(mi: MeshInstance3D, rig: Skeleton3D, arrays: Array, arm_flags: PackedFloat32Array) -> PackedFloat32Array:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idxs: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	if verts.is_empty() or idxs.is_empty() or mi.skin == null or rig == null:
		return arm_flags
	var n := verts.size()
	var root := PackedInt32Array()
	root.resize(n)
	for i in n:
		root[i] = i
	for k in range(0, idxs.size(), 3):
		var ra := idxs[k]
		while root[ra] != ra:
			ra = root[ra]
		for j in [1, 2]:
			var rb := idxs[k + j]
			while root[rb] != rb:
				rb = root[rb]
			if ra != rb:
				root[rb] = ra
	var comps := {}
	@warning_ignore("integer_division")
	var stride := bones.size() / n
	for v in n:
		var ra := v
		while root[ra] != ra:
			ra = root[ra]
		root[v] = ra
		if not comps.has(ra):
			comps[ra] = {"cnt": 0, "tearable": 0, "has_leg_bone": false}
		var info: Dictionary = comps[ra]
		info.cnt = int(info.cnt) + 1
		if v < arm_flags.size() and arm_flags[v] < 0.5:
			info.tearable = int(info.tearable) + 1
		if not bool(info.has_leg_bone) and stride > 0:
			var best_w := -1.0
			var best_bind := -1
			for s_i in stride:
				var w := weights[v * stride + s_i]
				if w > best_w:
					best_w = w
					best_bind = bones[v * stride + s_i]
			if best_bind >= 0 and best_bind < mi.skin.get_bind_count():
				var b_idx := mi.skin.get_bind_bone(best_bind)
				if b_idx < 0:
					b_idx = rig.find_bone(mi.skin.get_bind_name(best_bind))
				if b_idx >= 0:
					var b_name := rig.get_bone_name(b_idx)
					if b_name.contains("thigh_twist") or b_name.contains("calf"):
						info.has_leg_bone = true
	var tights_comps := {}
	for c in comps:
		var info: Dictionary = comps[c]
		if int(info.cnt) >= 180 and bool(info.has_leg_bone) and int(info.tearable) >= 100:
			tights_comps[c] = true
	var out := arm_flags.duplicate()
	out.resize(n)
	for v in n:
		# 타이즈 본체 섬은 마스크 미칠(l0_bg) 구간까지 포함해 찢기·속살 노출 대상으로 두고,
		# 그 외 독립 섬(loincloth_fr/bk, hip_flap_l/r, 벨트/캡, 부츠 굽)은 100% 갑옷으로 고정한다.
		if tights_comps.has(root[v]):
			out[v] = 0.0 if verts[v].y > 0.18 else 1.0
		else:
			out[v] = 1.0
	return out

func setup(actor) -> void:
	_surface_frames.clear()
	mapped_vertices = 0
	_material = null
	lace = null
	materials.clear()
	_shogun_meshes.clear()
	_shogun_mesh_refs.clear()
	abdomen.node = null
	abdomen.material = null
	reset()
	if actor.source == "shogun":
		_setup_shogun(actor)
		_index_blocks()
		return
	if not SUITS.has(actor.source):
		return
	var target: Array = SUITS[actor.source]
	_body = actor.find_child(target[0], true, false) as MeshInstance3D
	_rig = actor.rig
	if not _body or not _body.skin or not _rig:
		return
	_spine = _rig.find_bone("Bip001-Spine")
	if _spine >= 0:
		_spine_bind = _rig.get_bone_global_rest(_spine).basis.inverse()
	var src := _body.mesh as ArrayMesh
	var original := src.surface_get_material(0) as BaseMaterial3D
	if not original or original.resource_name != target[1]:
		return
	_material = ShaderMaterial.new()
	_material.resource_name = original.resource_name
	_material.shader = FABRIC
	_material.set_shader_parameter("diffuse_map", original.albedo_texture)
	_material.set_shader_parameter("normal_map", original.normal_texture)
	_material.set_shader_parameter("normal_depth", original.normal_scale)
	_material.set_shader_parameter("orm_map", original.roughness_texture)
	_material.set_shader_parameter("use_color", original.vertex_color_use_as_albedo)
	_material.set_shader_parameter("armor_override", 0.0)
	var patch: Array = SKIN[actor.source]
	for node in actor.find_children("*","MeshInstance3D",true,false):
		if not node.mesh: continue
		for index in node.mesh.get_surface_count():
			var skin := node.mesh.surface_get_material(index) as BaseMaterial3D
			if skin and skin.resource_name == patch[0] and skin.albedo_texture and skin.normal_texture:
				_material.set_shader_parameter("skin_diffuse",skin.albedo_texture)
				_material.set_shader_parameter("skin_normal",skin.normal_texture)
				_material.set_shader_parameter("skin_patch",patch[1])
				_material.set_shader_parameter("has_skin",true)
				break
	# 이브 금속 파츠(Metal01/02) 및 타키 아머 파츠(Boost)는 찢기 대신 전용 흠집·찌그러짐으로 바인딩한다.
	var armor_mats := ["MI_P_EVE_09_Metal01_Layered", "MI_P_EVE_09_Metal02_Layered", "MI_CH_P_EVE_10_Boost"]
	materials = [_material]
	_pick_armor = PackedFloat32Array()
	# Retain every other surface, material reference, index and skin binding.
	var copy := ArrayMesh.new()
	for surface in src.get_surface_count():
		var arrays := src.surface_get_arrays(surface)
		var flags := src.surface_get_format(surface)
		var mat := src.surface_get_material(surface)
		var mname := mat.resource_name if mat != null else ""
		var is_lace := mname == "MI_P_EVE_09_lace"
		var is_armor := (mname in armor_mats) and (mat is BaseMaterial3D)
		if surface == 0:
			_rest = arrays[Mesh.ARRAY_VERTEX]
			_indices = (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).duplicate()
			_bones = arrays[Mesh.ARRAY_BONES]
			_weights = arrays[Mesh.ARRAY_WEIGHTS]
			_pick_rest = _rest.duplicate()
			_pick_bones = _bones.duplicate()
			_pick_weights = _weights.duplicate()
			_pick_armor = _const_armor_flags(_rest.size(), 0.0)
			mat = _material
		elif is_lace:
			lace = _material.duplicate()
			lace.resource_name = mname
			lace.set_shader_parameter("diffuse_map",mat.albedo_texture)
			lace.set_shader_parameter("normal_map",mat.normal_texture)
			lace.set_shader_parameter("normal_depth",mat.normal_scale)
			lace.set_shader_parameter("orm_map",mat.roughness_texture)
			lace.set_shader_parameter("use_color",mat.vertex_color_use_as_albedo)
			lace.set_shader_parameter("armor_override", 0.0)
			mat = lace
			materials.append(lace)
			var base := _pick_rest.size()
			for id in arrays[Mesh.ARRAY_INDEX]: _indices.append(id+base)
			var v_arr: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			_pick_rest.append_array(v_arr)
			_pick_bones.append_array(arrays[Mesh.ARRAY_BONES])
			_pick_weights.append_array(arrays[Mesh.ARRAY_WEIGHTS])
			_pick_armor.append_array(_const_armor_flags(v_arr.size(), 0.0))
		elif is_armor:
			var bm := mat as BaseMaterial3D
			var armor_sm := ShaderMaterial.new()
			armor_sm.resource_name = mname
			armor_sm.shader = FABRIC
			armor_sm.set_shader_parameter("diffuse_map", bm.albedo_texture)
			armor_sm.set_shader_parameter("normal_map", bm.normal_texture)
			armor_sm.set_shader_parameter("normal_depth", bm.normal_scale)
			armor_sm.set_shader_parameter("orm_map", bm.roughness_texture)
			armor_sm.set_shader_parameter("use_color", bm.vertex_color_use_as_albedo)
			armor_sm.set_shader_parameter("has_skin", false)
			armor_sm.set_shader_parameter("has_abdomen", false)
			armor_sm.set_shader_parameter("armor_override", 1.0)
			mat = armor_sm
			materials.append(armor_sm)
			var base_a := _pick_rest.size()
			for id in arrays[Mesh.ARRAY_INDEX]: _indices.append(id + base_a)
			var va_arr: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			_pick_rest.append_array(va_arr)
			_pick_bones.append_array(arrays[Mesh.ARRAY_BONES])
			_pick_weights.append_array(arrays[Mesh.ARRAY_WEIGHTS])
			_pick_armor.append_array(_const_armor_flags(va_arr.size(), 1.0))
		if surface == 0 or is_lace or is_armor:
			var v_cur: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var arm_f := _const_armor_flags(v_cur.size(), 1.0 if is_armor else 0.0)
			arrays[Mesh.ARRAY_CUSTOM0] = _pack_custom0(v_cur, arm_f)
			flags &= ~(Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
			flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		if surface == 0 or is_lace:
			arrays[Mesh.ARRAY_CUSTOM1] = _surface_links(arrays[Mesh.ARRAY_VERTEX],actor.source)
			flags &= ~(Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
			flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
			arrays[Mesh.ARRAY_CUSTOM2] = _frame_ids(arrays[Mesh.ARRAY_CUSTOM1])
			flags &= ~(Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT)
			flags |= Mesh.ARRAY_CUSTOM_R_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM2_SHIFT
		copy.add_surface_from_arrays(src.surface_get_primitive_type(surface), arrays, [], {}, flags)
		copy.surface_set_material(surface, mat)
		copy.surface_set_name(surface, src.surface_get_name(surface))
	_body.mesh = copy
	_index_blocks()
	if _material.get_shader_parameter("has_skin"):
		abdomen.setup(_body,_rig,_material,actor.source)
		_material.set_shader_parameter("has_abdomen",abdomen.node!=null)

# 쇼군 상체/하체/허리천/어깨갑옷 4개 메시를 단일 픽커와 shogun_tear.gdshader로 통합 바인딩한다.
func _setup_shogun(actor) -> void:
	_rig = actor.rig
	if _rig == null or actor.tear_meshes.is_empty():
		return
	_spine = _rig.find_bone("spine_02")
	if _spine >= 0:
		_spine_bind = _rig.get_bone_global_rest(_spine).basis.inverse()
	_body = actor.tear_meshes[0]
	var skin_src: ShaderMaterial = actor.skin_texture_mat
	var skin_diff: Texture2D = skin_src.get_shader_parameter("tex_albedo") if skin_src else null
	var skin_nrm: Texture2D = skin_src.get_shader_parameter("tex_normal") if skin_src else null
	var copy_keys := [
		"tex_rgb", "tex_normal", "tex_mask1", "tex_mask2",
		"tex_detail_wool_n", "tex_detail_fabric_n", "tex_detail_leather_n", "tex_detail_metal_n",
		"use_tex_rgb", "use_tex_normal", "use_tex_mask1", "use_tex_mask2",
		"use_tex_detail_wool_n", "use_tex_detail_fabric_n", "use_tex_detail_leather_n", "use_tex_detail_metal_n",
		"ue5_shading_model", "ue_normal_flip_y", "normal_strength", "mask1_tile", "mask_harden", "detail_tile", "detail_strength",
		"rgb_mode", "ao_strength", "cavity_ao_direct", "wear_strength", "grime_strength", "scratch_strength",
		"grime_color", "wear_tint", "albedo_gain",
		"l0_bg_color", "l0_bg_pbr", "l0_sheen",
		"l1_m1r_color", "l1_m1r_pbr", "l1_enabled", "l1_src",
		"l2_m1g_color", "l2_m1g_pbr", "l2_enabled", "l2_src",
		"l3_m1b_color", "l3_m1b_pbr", "l3_enabled", "l3_src",
		"l4_m1a_color", "l4_m1a_pbr", "l4_enabled", "l4_src",
		"l5_m2r_color", "l5_m2r_pbr", "l5_enabled", "l5_src",
		"l6_m2g_color", "l6_m2g_pbr", "l6_enabled", "l6_src",
		"l7_extra_color", "l7_extra_pbr", "l7_enabled", "l7_src",
		"l8_extra_color", "l8_extra_pbr", "l8_enabled", "l8_src",
		"silk_sheen_color", "silk_sheen_strength", "fuzz_core_darkness", "fuzz_power",
		"weave_scale", "weave_bump_strength",
		"clearcoat_strength", "clearcoat_roughness", "cloth_fuzz_strength", "metal_iridescence",
		"gem_emissive_color", "gem_emissive_strength",
		"accent_emissive", "accent_emissive_strength", "rim_color", "rim_strength", "rim_power",
	]
	_pick_rest = PackedVector3Array()
	_pick_armor = PackedFloat32Array()
	_indices = PackedInt32Array()
	_pick_bones = PackedInt32Array()
	_pick_weights = PackedFloat32Array()
	for mi in actor.tear_meshes:
		var src := mi.mesh as ArrayMesh
		if src == null or src.get_surface_count() == 0:
			continue
		var arrays := src.surface_get_arrays(0)
		var flags := src.surface_get_format(0)
		var orig := src.surface_get_material(0) as ShaderMaterial
		var mat := ShaderMaterial.new()
		mat.shader = SHOGUN_FABRIC
		mat.resource_name = orig.resource_name if orig else mi.name
		if orig:
			for key in copy_keys:
				var val: Variant = orig.get_shader_parameter(key)
				if val != null:
					mat.set_shader_parameter(key, val)
		if skin_diff != null and skin_nrm != null:
			mat.set_shader_parameter("skin_diffuse", skin_diff)
			mat.set_shader_parameter("skin_normal", skin_nrm)
			# T_Countess_Head_shoulders_Color_00.png 중앙(0.5, 0.5)은 얼굴/속눈썹 영역이므로
			# 균일한 우하단 어깨 피부 아일랜드(u: 0.67~0.83, v: 0.76~0.88)만 샘플링한다.
			mat.set_shader_parameter("skin_patch", Vector4(0.75, 0.82, 0.08, 0.06))
			# 허리천(M16_WaistCloth)은 몸에서 떨어진 장식이므로 피부 대신 어두운 직물 안감을 노출한다.
			mat.set_shader_parameter("has_skin", mi.name != "M16_WaistCloth")
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var arm_override := -1.0
		var arm_flags: PackedFloat32Array
		if mi.name == "M00_ShogunHeadShoulder":
			# 어깨갑옷 섹션 전체는 전용 금속 흠집·찌그러짐으로 처리한다.
			arm_override = 1.0
			arm_flags = _const_armor_flags(verts.size(), 1.0)
		elif mi.name == "M16_WaistCloth":
			# 허리천은 100% 직물 찢김 대상으로 유지한다.
			arm_override = 0.0
			arm_flags = _const_armor_flags(verts.size(), 0.0)
		else:
			# M02_Upperbody는 8레이어 마스크 기반 혼합 판별, M01_lowerbody는 타이즈 본체/독립 갑옷 섬 판별을 사용한다.
			arm_override = -1.0
			arm_flags = _sample_shogun_armor_flags(verts, uvs, orig, mi.name == "M02_Upperbody")
			if mi.name == "M01_lowerbody":
				arm_flags = _classify_shogun_lowerbody_armor(mi, _rig, arrays, arm_flags)
		mat.set_shader_parameter("armor_override", arm_override)
		mat.set_shader_parameter("use_vertex_armor", mi.name == "M01_lowerbody")
		var base := _pick_rest.size()
		var idxs: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for id in idxs:
			_indices.append(id + base)
		_pick_rest.append_array(verts)
		_pick_armor.append_array(arm_flags)
		_pick_bones.append_array(arrays[Mesh.ARRAY_BONES])
		_pick_weights.append_array(arrays[Mesh.ARRAY_WEIGHTS])
		# CUSTOM0 RGBA에 바인드 좌표(xyz)와 정점 갑옷 플래그(w)를 기록해 포즈가 변해도 손상이 고정되도록 한다.
		arrays[Mesh.ARRAY_CUSTOM0] = _pack_custom0(verts, arm_flags)
		flags &= ~(Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
		flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		var copy := ArrayMesh.new()
		copy.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
		copy.surface_set_material(0, mat)
		copy.surface_set_name(0, src.surface_get_name(0))
		mi.mesh = copy
		_shogun_meshes.append(mi)
		_shogun_mesh_refs.append(copy)
		materials.append(mat)
	if not materials.is_empty():
		_material = materials[0]
		_upload(_paths, _bounds, _limit())

# 커팅(hair_cut.gd) 이후 교체된 쇼군 라이브 메시가 있는지 감지한다.
func _shogun_meshes_changed() -> bool:
	if _shogun_meshes.is_empty():
		return false
	for i in _shogun_meshes.size():
		var mi := _shogun_meshes[i]
		if is_instance_valid(mi) and mi.mesh != _shogun_mesh_refs[i]:
			return true
	return false

# 현재 라이브 쇼군 메시(mi.mesh)로부터 레이캐스트 픽커 배열을 재구성해 잘려나간 갑옷 삼각형을 제거한다.
func rebuild_shogun_picker() -> void:
	_pick_rest = PackedVector3Array()
	_pick_armor = PackedFloat32Array()
	_indices = PackedInt32Array()
	_pick_bones = PackedInt32Array()
	_pick_weights = PackedFloat32Array()
	for i in _shogun_meshes.size():
		var mi := _shogun_meshes[i]
		if not is_instance_valid(mi):
			continue
		var cur_mesh := mi.mesh as ArrayMesh
		_shogun_mesh_refs[i] = cur_mesh
		if cur_mesh == null or cur_mesh.get_surface_count() == 0:
			continue
		var arr := cur_mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idxs: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		if verts.is_empty() or idxs.size() < 3:
			continue
		if idxs.size() == 3 and idxs[0] == idxs[1] and idxs[1] == idxs[2]:
			continue
		var n := verts.size()
		var arm_flags := PackedFloat32Array()
		arm_flags.resize(n)
		arm_flags.fill(0.0)
		var c0: Variant = arr[Mesh.ARRAY_CUSTOM0]
		if c0 is PackedFloat32Array and (c0 as PackedFloat32Array).size() == n * 4:
			var cf: PackedFloat32Array = c0
			for v in n:
				arm_flags[v] = cf[v * 4 + 3]
		var base := _pick_rest.size()
		_pick_rest.append_array(verts)
		_pick_armor.append_array(arm_flags)
		_pick_bones.append_array(arr[Mesh.ARRAY_BONES])
		_pick_weights.append_array(arr[Mesh.ARRAY_WEIGHTS])
		for k in range(0, idxs.size(), 3):
			var a := idxs[k]
			var b := idxs[k + 1]
			var c := idxs[k + 2]
			if a != b and b != c and a != c:
				_indices.append(a + base)
				_indices.append(b + base)
				_indices.append(c + base)
	_picker.clear()
	_index_blocks()

func reset() -> void:
	count = 0
	last_hit_armor = false
	_last_trace_armor_hits = 0
	_last_trace_hits = 0
	_active.clear()
	_ages.resize(MAX_CUTS)
	_ages.fill(0.0)
	_closure.resize(MAX_CUTS)
	_closure.fill(0.0)
	_paths.resize(MAX_CUTS * SAMPLES)
	_bounds.resize(MAX_CUTS)
	_bounds.fill(Vector4.ZERO)
	cancel_preview()

func _limit() -> int:
	return 0 if _active.is_empty() else int(_active.max())+1

func _set_closure(values: PackedFloat32Array) -> void:
	for mat in materials:
		Deform.closure(mat, values)
	if abdomen.material: Deform.closure(abdomen.material, values)

func _skin_frame() -> void:
	if _spine < 0: return
	var basis := (_body.global_basis * _rig.get_bone_global_pose(_spine).basis * _spine_bind).orthonormalized()
	for mat in materials:
		mat.set_shader_parameter("torso_frame", basis)

func advance(dt: float) -> void:
	if _active.is_empty() or dt<=0: return
	_skin_frame()
	var expired := false
	for i in range(_active.size()-1,-1,-1):
		var slot := _active[i]
		_ages[slot] += dt
		_closure[slot] = smoothstep(HOLD,HOLD+REPAIR,_ages[slot])
		if _ages[slot] >= HOLD+REPAIR-0.000001:
			_bounds[slot] = Vector4.ZERO
			_active.remove_at(i)
			expired = true
	count = _active.size()
	if expired: _upload(_paths,_bounds,_limit())
	elif _ages[_active[0]] >= HOLD: _set_closure(_closure)

func cancel_preview() -> void:
	_chunks.clear()
	_palette.clear()
	_trail_slots = 0
	_trail.clear()
	_trail_slot = -1
	_trail_tip = Vector2.INF
	_picker.clear()
	_start = Vector2.INF
	if _material:
		_upload(_paths,_bounds,_limit())

func _upload(paths: PackedVector4Array, bounds: PackedVector4Array, size: int) -> void:
	if size > 0: _skin_frame()
	_set_closure(_closure)
	abdomen.update(paths,bounds,size)
	for mat in materials:
		Deform.cuts(mat, paths, bounds, size)

func preview(camera: Camera3D, start: Vector2, end: Vector2, continuous := false) -> bool:
	return _draw(camera, start, end, false, continuous)

func stroke(camera: Camera3D, start: Vector2, end: Vector2, continuous := false) -> bool:
	var success := _draw(camera, start, end, true, continuous)
	if continuous:
		# Keep the posed picker until release. Updating the material commits
		# the chord without skinning the same suit again for the next one.
		_upload(_paths,_bounds,_limit())
	else:
		cancel_preview()
	return success

func _next_slot() -> int:
	if count==MAX_CUTS: return _active[0]
	var slot:=0
	while slot in _active: slot+=1
	return slot

func _commit(slot:int,paths:PackedVector4Array,bounds:PackedVector4Array) -> void:
	if count==MAX_CUTS: _active.pop_front()
	_active.append(slot)
	_ages[slot]=0.0
	_closure[slot]=0.0
	_paths=paths
	_bounds=bounds
	count=_active.size()

# A negative first arc length denotes a round puncture. It shares the
# stroke pool, hold time, depth layers and closure animation with scissor cuts.
func puncture(center:Vector3,radius:float) -> void:
	var slot:=_next_slot()
	var paths:=_paths.duplicate()
	var bounds:=_bounds.duplicate()
	paths[slot*SAMPLES]=Vector4(center.x,center.y,center.z,-radius)
	bounds[slot]=Vector4(center.x,center.y,center.z,radius+0.055)
	_commit(slot,paths,bounds)
	cancel_preview()

func _draw(camera: Camera3D, start: Vector2, end: Vector2, commit: bool, continuous := false) -> bool:
	if not _material or not is_instance_valid(_body):
		return false
	if start.distance_to(end) < (3.0 if continuous else 4.0):
		if continuous: _upload(_paths,_bounds,_limit())
		else: cancel_preview()
		return false
	if _picker.is_empty() or (not continuous and start != _start) or _shogun_meshes_changed():
		_snapshot()
		_start = start
	var line := _trace(camera, start, end)
	if line.size() < 2:
		_upload(_paths,_bounds,_limit())
		return false
	# A stroke crossing empty space or a different garment starts a new
	# slot. Never join surfaces just because their projections overlap.
	var extend := continuous and _trail_slot >= 0 and start == _trail_tip \
			and _active.has(_trail_slot) and _trail[-1].distance_squared_to(line[0]) < 0.000004
	var arc_start := 0.0
	if continuous:
		# Never redistribute old samples when the tip moves. Carry the exact
		# endpoint and fiber phase into each additional block of eight chords.
		arc_start = 0.00001
		if extend:
			arc_start = _paths[_trail_slot*SAMPLES].w
			if _trail.size() == SAMPLES:
				arc_start = _paths[(_trail_slot+1)*SAMPLES-1].w
				extend = false
		if not extend and _trail_slots >= MAX_CUTS: return false
		var points := _trail.duplicate() if extend else PackedVector3Array([line[0]])
		if points[-1].distance_to(line[-1]) < 0.002: return false
		points.append(line[-1])
		line = points
	var distances := PackedFloat32Array([arc_start])
	var box := AABB(line[0], Vector3.ZERO)
	for i in range(1, line.size()):
		distances.append(distances[i-1] + line[i].distance_to(line[i-1]))
		box = box.expand(line[i])
	var length := distances[-1]
	if length < (0.002 if continuous else 0.018):
		_upload(_paths,_bounds,_limit())
		return false
	var paths := _paths.duplicate()
	var bounds := _bounds.duplicate()
	var slot := _trail_slot if extend else _next_slot()
	var center := box.get_center()
	bounds[slot] = Vector4(center.x, center.y, center.z, box.size.length() * 0.5 + 0.07)
	var segment := 1
	for i in SAMPLES:
		if continuous:
			var j := mini(i,line.size()-1)
			var point := line[j]
			paths[slot*SAMPLES+i] = Vector4(point.x,point.y,point.z,distances[j])
			continue
		var arc := length * LENGTH_SCALE * i / (SAMPLES - 1)
		var d := length * (1.0-LENGTH_SCALE)*0.5 + arc
		while segment < line.size()-1 and distances[segment] < d:
			segment += 1
		var t := inverse_lerp(distances[segment-1], distances[segment], d)
		var p := line[segment-1].lerp(line[segment], clampf(t, 0.0, 1.0))
		paths[slot*SAMPLES+i] = Vector4(p.x, p.y, p.z, arc)
	if commit:
		last_hit_armor = (_last_trace_hits > 0 and _last_trace_armor_hits * 2 >= _last_trace_hits)
		if extend:
			_paths = paths
			_bounds = bounds
			_ages[slot] = 0.0
			_closure[slot] = 0.0
		else:
			_commit(slot,paths,bounds)
		if continuous:
			_trail_tip = end
			_trail_slot = slot
			if not extend: _trail_slots += 1
			_trail = line
	else:
		_upload(paths,bounds,maxi(slot+1,_limit()))
		var live := _closure.duplicate()
		live[slot] = 0.0
		_set_closure(live)
	return true

# A skinned point is a weighted average of its joint-transformed positions.
# The union of the transformed per-joint boxes encloses every face in a block.
func _index_blocks() -> void:
	_block_bounds.clear()
	if _pick_rest.is_empty(): return
	@warning_ignore("integer_division")
	var stride := _pick_bones.size() / _pick_rest.size()
	var seen := PackedInt32Array()
	seen.resize(_pick_rest.size())
	for first in range(0,_indices.size(),BLOCK_FACES*3):
		var boxes := {}
		for i in range(first,mini(first+BLOCK_FACES*3,_indices.size())):
			var v := _indices[i]
			if seen[v] == first+1: continue
			seen[v] = first+1
			var point := _pick_rest[v]
			for k in range(v*stride,(v+1)*stride):
				if _pick_weights[k] <= 0.0: continue
				var joint := _pick_bones[k]
				boxes[joint] = (boxes[joint] as AABB).expand(point) if boxes.has(joint) else AABB(point,Vector3.ZERO)
		_block_bounds.append(boxes)

func begin_pick(start: Vector2, camera: Camera3D = null) -> void:
	_picker.clear()
	_chunks.clear()
	_palette.clear()
	_start = start
	if not _material or not is_instance_valid(_body): return
	if _shogun_meshes_changed(): rebuild_shogun_picker()
	if _block_bounds.is_empty(): return
	var skin := _body.skin
	for i in skin.get_bind_count():
		var bone := skin.get_bind_bone(i)
		if bone < 0: bone = _rig.find_bone(skin.get_bind_name(i))
		_palette.append(_rig.get_bone_global_pose(bone) * skin.get_bind_pose(i))
	_posed.resize(_pick_rest.size())
	_skinned.resize(_pick_rest.size())
	_skinned.fill(0)
	_chunks.resize(_block_bounds.size())
	for boxes in _block_bounds:
		var bounds := AABB()
		var initial := true
		for joint in boxes:
			var box: AABB = _palette[joint] * boxes[joint]
			bounds = box if initial else bounds.merge(box)
			initial = false
		_picker.append(bounds.grow(0.001))
	if camera:
		var inv := _body.global_transform.affine_inverse()
		_ray(inv * camera.project_ray_origin(start),(inv.basis * camera.project_ray_normal(start)).normalized())

func _pick_batch(block: int) -> void:
	var first := block*BLOCK_FACES*3
	var stop := mini(first+BLOCK_FACES*3,_indices.size())
	var triangles := PackedVector3Array()
	triangles.resize(stop-first)
	@warning_ignore("integer_division")
	var stride := _pick_bones.size() / _pick_rest.size()
	for i in range(first,stop):
		var v := _indices[i]
		if not _skinned[v]:
			var p := Vector3.ZERO
			for k in range(v*stride,(v+1)*stride):
				if _pick_weights[k] > 0.0:
					p += (_palette[_pick_bones[k]] * _pick_rest[v]) * _pick_weights[k]
			_posed[v] = p
			_skinned[v] = 1
		triangles[i-first] = _posed[v]
	var chunk := TriangleMesh.new()
	chunk.create_from_faces(triangles)
	_chunks[block] = chunk

func _snapshot() -> void:
	begin_pick(Vector2.INF)

func _ray(origin: Vector3, direction: Vector3) -> Dictionary:
	var best := {}
	var nearest := INF
	for i in _picker.size():
		if _picker[i].intersects_ray(origin,direction) == null: continue
		if not _chunks[i]: _pick_batch(i)
		var hit := _chunks[i].intersect_ray(origin,direction)
		if hit.is_empty(): continue
		var d := origin.distance_squared_to(hit.position)
		if d < nearest:
			best = hit
			best.face_index += i*BLOCK_FACES
			nearest = d
	return best

func _trace(camera: Camera3D, start: Vector2, end: Vector2) -> PackedVector3Array:
	# Keep the longest contiguous section. Don't bridge across empty space
	# or between limbs which happen to overlap in screen space.
	var inv := _body.global_transform.affine_inverse()
	var steps := clampi(ceili(start.distance_to(end) / 4.0), 4, 256)
	var best := PackedVector3Array()
	var section := PackedVector3Array()
	var best_armor := 0
	var sec_armor := 0
	for step in steps+1:
		var screen := start.lerp(end, float(step) / steps)
		var hit := _ray(inv * camera.project_ray_origin(screen),
			(inv.basis * camera.project_ray_normal(screen)).normalized())
		if hit.is_empty():
			if section.size() > best.size():
				best = section
				best_armor = sec_armor
			section = PackedVector3Array()
			sec_armor = 0
			continue
		var face: int = hit.face_index * 3
		var a := _indices[face]
		var b := _indices[face+1]
		var c := _indices[face+2]
		var w := Geometry3D.get_triangle_barycentric_coords(hit.position, _posed[a], _posed[b], _posed[c])
		var p := _pick_rest[a] * w.x + _pick_rest[b] * w.y + _pick_rest[c] * w.z
		var arm := 0.0
		if maxi(a, maxi(b, c)) < _pick_armor.size():
			arm = _pick_armor[a] * w.x + _pick_armor[b] * w.y + _pick_armor[c] * w.z
		if not section.is_empty() and p.distance_to(section[-1]) > 0.075:
			if section.size() > best.size():
				best = section
				best_armor = sec_armor
			section = PackedVector3Array()
			sec_armor = 0
		if section.is_empty() or p.distance_to(section[-1]) > 0.0001:
			section.append(p)
			if arm >= 0.5:
				sec_armor += 1
	if section.size() > best.size():
		_last_trace_hits = section.size()
		_last_trace_armor_hits = sec_armor
		return section
	_last_trace_hits = best.size()
	_last_trace_armor_hits = best_armor
	return best

# Resolve a pointer once. The three weighted vertices then follow the rig
# without rebuilding a triangle picker for every droplet.
func impact(camera:Camera3D,screen:Vector2,keep_pose:=false) -> Dictionary:
	if not _material: return {}
	if not keep_pose or _picker.is_empty() or _shogun_meshes_changed(): _snapshot()
	var inv:=_body.global_transform.affine_inverse()
	var hit:=_ray(inv * camera.project_ray_origin(screen),
		(inv.basis * camera.project_ray_normal(screen)).normalized())
	if not keep_pose:
		_picker.clear()
		_chunks.clear()
	if hit.is_empty(): return {}
	var face:int=hit.face_index*3
	var a:=_indices[face]
	var b:=_indices[face+1]
	var c:=_indices[face+2]
	var w:=Geometry3D.get_triangle_barycentric_coords(hit.position,_posed[a],_posed[b],_posed[c])
	var pins:=[]
	var ids:=[a,b,c]
	@warning_ignore("integer_division")
	var stride:=_pick_bones.size()/_pick_rest.size()
	for i in 3:
		var id:int=ids[i]
		for k in range(id*stride,(id+1)*stride):
			var weight:=w[i]*_pick_weights[k]
			if weight<=0: continue
			var bind:=_pick_bones[k]
			var bone:=_body.skin.get_bind_bone(bind)
			if bone<0: bone=_rig.find_bone(_body.skin.get_bind_name(bind))
			pins.append([bone,_body.skin.get_bind_pose(bind)*_pick_rest[id],weight])
	var arm_val := 0.0
	if maxi(a, maxi(b, c)) < _pick_armor.size():
		arm_val = _pick_armor[a] * w.x + _pick_armor[b] * w.y + _pick_armor[c] * w.z
	return {"rest":_pick_rest[a]*w.x+_pick_rest[b]*w.y+_pick_rest[c]*w.z,
		"world":_body.global_transform*hit.position,"pins":pins,"armor":arm_val>=0.5}

func follow_impact(pins:Array) -> Vector3:
	var position:=Vector3.ZERO
	for pin in pins: position+=(_rig.get_bone_global_pose(pin[0])*pin[1])*pin[2]
	return _body.global_transform*position
