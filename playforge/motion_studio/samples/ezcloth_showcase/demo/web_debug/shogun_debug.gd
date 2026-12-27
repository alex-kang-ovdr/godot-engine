extends RefCounted

const RING_SEGMENTS := 12
const COLOR_ORANGE := Color(1.0, 0.43, 0.12, 1.0)
const COLOR_PINK := Color(1.0, 0.28, 0.58, 1.0)
const COLOR_WIRE := Color(0.28, 0.82, 1.0, 1.0)
const COLOR_SKELETON := Color("52d8ff")
const COLOR_LOCKED := Color("ff5f6d")
const COLOR_MID := Color("ffda47")
const COLOR_FREE := Color("56efda")
# 솔리드 충돌체 및 3상태 충돌 파티클(비활성/활성/충돌중) 색상 팔레트.
const COLOR_COL_BODY := Color(0.95, 0.54, 0.19, 1.0)
const COLOR_COL_LEG := Color(0.91, 0.43, 0.27, 1.0)
const COLOR_COL_GROUND := Color(0.16, 0.42, 0.46, 1.0)
const COLOR_PT_DISABLED := Color(1.0, 0.14, 0.18, 1.0) # pinned
const COLOR_PT_ACTIVE := Color(0.18, 0.94, 0.30, 1.0) # free
const COLOR_PT_COLLIDING := Color(1.0, 0.84, 0.12, 1.0) # contact
const COLOR_CONTACT_RING := Color(1.0, 0.84, 0.12, 1.0)

var node := MeshInstance3D.new()
var _mesh := ImmediateMesh.new()
var _line_material := StandardMaterial3D.new()
var _point_material := StandardMaterial3D.new()
var solid_node := MeshInstance3D.new()
var _solid_mesh := ImmediateMesh.new()
var _solid_material := ShaderMaterial.new()
# 솔리드 불투명 충돌체 전용 메시 및 프레넬 림 셰이더 머티리얼.
var collider_node := MeshInstance3D.new()
var _collider_mesh := ImmediateMesh.new()
var _collider_material := ShaderMaterial.new()
# 충돌 활성/비활성/충돌중 3상태 파티클 3D 마커 전용 메시 및 투시 셰이더 머티리얼.
var particle_node := MeshInstance3D.new()
var _particle_mesh := ImmediateMesh.new()
var _particle_material := ShaderMaterial.new()

func _init() -> void:
	node.mesh = _mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_line_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_line_material.no_depth_test = true
	_line_material.vertex_color_use_as_albedo = true
	_point_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_point_material.no_depth_test = true
	_point_material.vertex_color_use_as_albedo = true
	_point_material.point_size = 7.0
	var hm_shader := Shader.new()
	hm_shader.code = """shader_type spatial;
render_mode cull_disabled, blend_mix, depth_draw_never;
void fragment() {
	ALBEDO = COLOR.rgb * 0.65;
	EMISSION = COLOR.rgb * 0.42;
	ROUGHNESS = 0.78;
	SPECULAR = 0.15;
	ALPHA = 0.72;
}
"""
	_solid_material.shader = hm_shader
	solid_node.mesh = _solid_mesh
	solid_node.material_override = _solid_material
	solid_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 솔리드 충돌체: 100% 불투명 3D 입체 셰이딩 + 프레넬 외곽 강조.
	var col_shader := Shader.new()
	col_shader.code = """shader_type spatial;
render_mode cull_back, depth_draw_opaque;
void fragment() {
	float rim = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.2);
	ALBEDO = COLOR.rgb * 0.86;
	EMISSION = COLOR.rgb * (0.14 + rim * 0.24);
	ROUGHNESS = 0.42;
	SPECULAR = 0.35;
	ALPHA = 1.0;
}
"""
	_collider_material.shader = col_shader
	collider_node.mesh = _collider_mesh
	collider_node.material_override = _collider_material
	collider_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 파티클 마커: 갑옷/충돌체 내부에 있는 입자도 가려지지 않도록 depth_test_disabled + 간이 램버트 3D 음영 적용.
	var pt_shader := Shader.new()
	pt_shader.code = """shader_type spatial;
render_mode cull_back, depth_test_disabled, unshaded;
void fragment() {
	float ndl = clamp(dot(normalize(NORMAL), normalize(vec3(0.45, 0.82, 0.55))), 0.0, 1.0);
	ALBEDO = COLOR.rgb * (0.58 + 0.42 * ndl);
}
"""
	_particle_material.shader = pt_shader
	_particle_material.render_priority = 12
	particle_node.mesh = _particle_mesh
	particle_node.material_override = _particle_material
	particle_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

var editor_focus := false
var editor_vcp := false
var editor_disabled := {}

func bind(rig: Skeleton3D) -> void:
	if node.get_parent() != rig:
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		rig.add_child(node)
	if node.mesh != _mesh:
		node.mesh = _mesh
	if solid_node.get_parent() != rig:
		if solid_node.get_parent() != null:
			solid_node.get_parent().remove_child(solid_node)
		rig.add_child(solid_node)
	if solid_node.mesh != _solid_mesh:
		solid_node.mesh = _solid_mesh
	if collider_node.get_parent() != rig:
		if collider_node.get_parent() != null:
			collider_node.get_parent().remove_child(collider_node)
		rig.add_child(collider_node)
	if collider_node.mesh != _collider_mesh:
		collider_node.mesh = _collider_mesh
	if particle_node.get_parent() != rig:
		if particle_node.get_parent() != null:
			particle_node.get_parent().remove_child(particle_node)
		rig.add_child(particle_node)
	if particle_node.mesh != _particle_mesh:
		particle_node.mesh = _particle_mesh

func draw(shapes: Array, panels: Array, show_colliders: bool, show_bones: bool, wire: bool,
		sim_points := PackedVector3Array(), sim_alpha := PackedFloat32Array(), show_stiff_map := false,
		sim_heat := PackedFloat32Array(), sim_triangles := PackedInt32Array(),
		_root_bone_positions := PackedVector3Array(), show_skeleton := false,
		skel_lines := PackedVector3Array(), show_ground_plane := false, ground_y := 0.0,
		col_particles: Dictionary = {}) -> void:
	_mesh.clear_surfaces()
	_solid_mesh.clear_surfaces()
	_collider_mesh.clear_surfaces()
	_particle_mesh.clear_surfaces()
	if not node.is_inside_tree():
		return

	var line_vertices := PackedVector3Array()
	var line_colors := PackedColorArray()
	var point_vertices := PackedVector3Array()
	var point_colors := PackedColorArray()
	var solid_vertices := PackedVector3Array()
	var solid_normals := PackedVector3Array()
	var solid_colors := PackedColorArray()
	var col_vertices := PackedVector3Array()
	var col_normals := PackedVector3Array()
	var col_colors := PackedColorArray()
	var pt_vertices := PackedVector3Array()
	var pt_normals := PackedVector3Array()
	var pt_colors := PackedColorArray()

	if show_colliders:
		for i in shapes.size():
			var shape: Array = shapes[i]
			if shape.size() < 4:
				continue
			var a: Vector3 = shape[0]
			var b: Vector3 = shape[1]
			var ra := float(shape[2])
			var rb := float(shape[3])
			if ra <= 0.0 or rb <= 0.0 or ra > 2.0 or rb > 2.0:
				continue
			var color := COLOR_COL_BODY if i % 2 == 0 else COLOR_COL_LEG
			if editor_focus:
				color = Color(1.0,0.62,0.10,0.58) if editor_vcp else Color(0.06,0.96,0.76,0.46)
				if editor_disabled.has(i): color = Color(0.57,0.63,0.72,0.16)
			# 피부 Z-파이팅 방지를 위해 반경에 +1.5mm 여유를 더해 솔리드 테이퍼드 캡슐/구체로 생성한다.
			_add_solid_tapered_capsule(col_vertices, col_normals, col_colors, a, b, ra + 0.0015, rb + 0.0015, color)
		if show_ground_plane:
			_add_solid_ground_plane(col_vertices, col_normals, col_colors, ground_y - 0.002, 0.78, COLOR_COL_GROUND)
			_add_ground_plane(line_vertices, line_colors, ground_y + 0.002, 0.78, 8)
		# 핀(적색) -> 자유(녹색) -> 접촉(황색) 순으로 겹침 우선순위를 보장한다.
		if not col_particles.is_empty():
			var dis_pos: PackedVector3Array = col_particles.get("disabled_pos", PackedVector3Array())
			var act_pos: PackedVector3Array = col_particles.get("active_pos", PackedVector3Array())
			var hit_pos: PackedVector3Array = col_particles.get("colliding_pos", PackedVector3Array())
			var hit_nrm: PackedVector3Array = col_particles.get("colliding_nrm", PackedVector3Array())
			for p in dis_pos:
				_add_solid_octahedron(pt_vertices, pt_normals, pt_colors, p, 0.0042, COLOR_PT_DISABLED)
			for p in act_pos:
				_add_solid_octahedron(pt_vertices, pt_normals, pt_colors, p, 0.0068, COLOR_PT_ACTIVE)
			for hi in hit_pos.size():
				var hp := hit_pos[hi]
				var hn := hit_nrm[hi] if hi < hit_nrm.size() else Vector3.UP
				_add_solid_octahedron(pt_vertices, pt_normals, pt_colors, hp, 0.0105, COLOR_PT_COLLIDING)
				if hi < hit_nrm.size(): _add_contact_ring(line_vertices, line_colors, hp, hn, 0.0145, COLOR_CONTACT_RING)

	for panel_value in panels:
		if not panel_value is Dictionary:
			continue
		var panel: Dictionary = panel_value
		var points_value: Variant = panel.get("points", PackedVector3Array())
		if not points_value is PackedVector3Array:
			continue
		var points: PackedVector3Array = points_value
		var rows := points.size() / 3
		if rows < 2 or points.size() != rows * 3:
			continue
		if wire:
			for row in rows:
				_add_line(line_vertices, line_colors, points[row * 3], points[row * 3 + 1], COLOR_WIRE)
				_add_line(line_vertices, line_colors, points[row * 3 + 1], points[row * 3 + 2], COLOR_WIRE)
				if row > 0:
					for column in 3:
						_add_line(line_vertices, line_colors, points[(row - 1) * 3 + column], points[row * 3 + column], COLOR_WIRE)
		if show_bones:
			for row in rows:
				var center := points[row * 3 + 1]
				point_vertices.append(center)
				point_colors.append(COLOR_ORANGE)
				if row > 0:
					_add_line(line_vertices, line_colors, points[(row - 1) * 3 + 1], center, COLOR_ORANGE)
		if show_stiff_map and not bool(panel.get("skip_solid", false)):
			var ph := PackedFloat32Array()
			var heat_v: Variant = panel.get("heat", PackedFloat32Array())
			var mask_v: Variant = panel.get("mask", PackedFloat32Array())
			if heat_v is PackedFloat32Array and (heat_v as PackedFloat32Array).size() == points.size():
				ph = heat_v
			elif mask_v is PackedFloat32Array and (mask_v as PackedFloat32Array).size() == points.size():
				var mask: PackedFloat32Array = mask_v
				ph.resize(points.size())
				for i in points.size():
					ph[i] = 1.0 - clampf(mask[i], 0.0, 1.0)
			if ph.size() == points.size():
				for r in range(rows - 1):
					for c in 2:
						var i00 := r * 3 + c
						var i01 := i00 + 1
						var i10 := (r + 1) * 3 + c
						var i11 := i10 + 1
						var p00 := points[i00]
						var p01 := points[i01]
						var p10 := points[i10]
						var p11 := points[i11]
						var fn := (p01 - p00).cross(p11 - p00)
						fn = fn.normalized() if fn.length_squared() > 1e-10 else Vector3.UP
						var bias := fn * 0.003
						var c00 := _stiff_color(clampf(ph[i00], 0.0, 1.0))
						var c01 := _stiff_color(clampf(ph[i01], 0.0, 1.0))
						var c10 := _stiff_color(clampf(ph[i10], 0.0, 1.0))
						var c11 := _stiff_color(clampf(ph[i11], 0.0, 1.0))
						solid_vertices.append_array([p00 + bias, p01 + bias, p11 + bias, p00 + bias, p11 + bias, p10 + bias])
						solid_normals.append_array([fn, fn, fn, fn, fn, fn])
						solid_colors.append_array([c00, c01, c11, c00, c11, c10])

	if show_stiff_map and sim_triangles.size() >= 3 and not sim_points.is_empty():
		var p_cnt := sim_points.size()
		var hv := PackedFloat32Array()
		hv.resize(p_cnt)
		if sim_heat.size() == p_cnt:
			for i in p_cnt:
				hv[i] = clampf(sim_heat[i], 0.0, 1.0)
		elif sim_alpha.size() == p_cnt:
			for i in p_cnt:
				hv[i] = 1.0 - clampf(sim_alpha[i], 0.0, 1.0)
		var v_norms := PackedVector3Array()
		v_norms.resize(p_cnt)
		for k in range(0, sim_triangles.size() - 2, 3):
			var ia := sim_triangles[k]
			var ib := sim_triangles[k + 1]
			var ic := sim_triangles[k + 2]
			if ia < 0 or ib < 0 or ic < 0 or ia >= p_cnt or ib >= p_cnt or ic >= p_cnt:
				continue
			var n := (sim_points[ib] - sim_points[ia]).cross(sim_points[ic] - sim_points[ia])
			v_norms[ia] += n
			v_norms[ib] += n
			v_norms[ic] += n
		for i in p_cnt:
			var l2 := v_norms[i].length_squared()
			v_norms[i] = v_norms[i] / sqrt(l2) if l2 > 1e-12 else Vector3.UP
		for k in range(0, sim_triangles.size() - 2, 3):
			var ia := sim_triangles[k]
			var ib := sim_triangles[k + 1]
			var ic := sim_triangles[k + 2]
			if ia < 0 or ib < 0 or ic < 0 or ia >= p_cnt or ib >= p_cnt or ic >= p_cnt:
				continue
			solid_vertices.append_array([sim_points[ia], sim_points[ib], sim_points[ic]])
			solid_normals.append_array([v_norms[ia], v_norms[ib], v_norms[ic]])
			solid_colors.append_array([_stiff_color(hv[ia]), _stiff_color(hv[ib]), _stiff_color(hv[ic])])

	if show_skeleton and skel_lines.size() >= 2:
		for k in range(0, skel_lines.size() - 1, 2):
			_add_line(line_vertices, line_colors, skel_lines[k], skel_lines[k + 1], COLOR_SKELETON)
	_emit_tri_mesh(_collider_mesh, _collider_material, col_vertices, col_normals, col_colors)
	_emit_solid(solid_vertices, solid_normals, solid_colors)
	_emit_tri_mesh(_particle_mesh, _particle_material, pt_vertices, pt_normals, pt_colors)
	_emit_lines(line_vertices, line_colors)
	_emit_points(point_vertices, point_colors)

static func range_color(m: float) -> Color:
	if m < 0.0: return Color("526172")
	if m < 0.025: return Color("4285ff").lerp(Color("35e5cc"),m/0.025)
	if m < 0.05: return Color("35e5cc").lerp(Color("ffda47"),(m-0.025)/0.025)
	return Color("ffda47").lerp(Color("ff7038"),clampf((m-0.05)*20.0,0.0,1.0))

static func _stiff_color(s: float) -> Color:
	if s >= 0.96:
		return COLOR_LOCKED
	if s >= 0.5:
		return COLOR_MID.lerp(COLOR_LOCKED, (s - 0.5) / 0.46)
	return COLOR_FREE.lerp(COLOR_MID, s / 0.5)

func _add_ground_plane(vertices: PackedVector3Array, colors: PackedColorArray, y: float, half: float, divs: int) -> void:
	var step := (half * 2.0) / float(divs)
	var col_grid := Color(0.20, 0.94, 0.78, 0.58)
	var col_border := Color(0.32, 1.0, 0.84, 0.95)
	var col_norm := Color(0.45, 1.0, 0.88, 0.98)
	for gi in range(divs + 1):
		var off := -half + step * float(gi)
		var lc := col_border if (gi == 0 or gi == divs) else col_grid
		_add_local_line(vertices, colors, Vector3(-half, y, off), Vector3(half, y, off), lc)
		_add_local_line(vertices, colors, Vector3(off, y, -half), Vector3(off, y, half), lc)
	_add_local_line(vertices, colors, Vector3(-0.08, y, 0.0), Vector3(0.08, y, 0.0), col_norm)
	_add_local_line(vertices, colors, Vector3(0.0, y, -0.08), Vector3(0.0, y, 0.08), col_norm)
	var tip := Vector3(0.0, y + 0.14, 0.0)
	_add_local_line(vertices, colors, Vector3(0.0, y, 0.0), tip, col_norm)
	for hp in [Vector3(0.025, -0.035, 0.0), Vector3(-0.025, -0.035, 0.0), Vector3(0.0, -0.035, 0.025), Vector3(0.0, -0.035, -0.025)]:
		_add_local_line(vertices, colors, tip, tip + hp, col_norm)

func _add_sphere_outline(vertices: PackedVector3Array, colors: PackedColorArray, center: Vector3, radius: float, color: Color) -> void:
	var local_center := center
	for plane in 3:
		for step in RING_SEGMENTS:
			var angle_a := TAU * float(step) / RING_SEGMENTS
			var angle_b := TAU * float(step + 1) / RING_SEGMENTS
			var a := local_center + _ring_offset(plane, angle_a, radius)
			var b := local_center + _ring_offset(plane, angle_b, radius)
			_add_local_line(vertices, colors, a, b, color)

func _ring_offset(plane: int, angle: float, radius: float) -> Vector3:
	var c := cos(angle) * radius
	var s := sin(angle) * radius
	match plane:
		0: return Vector3(c, s, 0.0)
		1: return Vector3(c, 0.0, s)
		_: return Vector3(0.0, c, s)

func _add_line(vertices: PackedVector3Array, colors: PackedColorArray, a: Vector3, b: Vector3, color: Color) -> void:
	_add_local_line(vertices, colors, a, b, color)

func _add_local_line(vertices: PackedVector3Array, colors: PackedColorArray, a: Vector3, b: Vector3, color: Color) -> void:
	vertices.append(a)
	vertices.append(b)
	colors.append(color)
	colors.append(color)

# Godot 기본 앞면(시계 방향 CW) 기준 외곽 법선 방향이 일치하도록 삼각형을 정렬한다.
static func _push_tri_cw(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		p0: Vector3, p1: Vector3, p2: Vector3, n0: Vector3, n1: Vector3, n2: Vector3, col: Color) -> void:
	if (p1 - p0).cross(p2 - p0).dot(n0 + n1 + n2) > 0.0:
		verts.append_array([p0, p2, p1])
		norms.append_array([n0, n2, n1])
	else:
		verts.append_array([p0, p1, p2])
		norms.append_array([n0, n1, n2])
	cols.append_array([col, col, col])

# 솔리드 구체(14방위 x 8위도)를 생성한다.
static func _add_solid_sphere(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		center: Vector3, radius: float, col: Color, radial_segs := 14, rings := 8) -> void:
	for ri in rings:
		var t0 := -0.5 * PI + PI * float(ri) / float(rings)
		var t1 := -0.5 * PI + PI * float(ri + 1) / float(rings)
		var y0 := sin(t0); var r0 := cos(t0)
		var y1 := sin(t1); var r1 := cos(t1)
		for si in radial_segs:
			var a0 := TAU * float(si) / float(radial_segs)
			var a1 := TAU * float(si + 1) / float(radial_segs)
			var n00 := Vector3(cos(a0) * r0, y0, sin(a0) * r0)
			var n01 := Vector3(cos(a1) * r0, y0, sin(a1) * r0)
			var n10 := Vector3(cos(a0) * r1, y1, sin(a0) * r1)
			var n11 := Vector3(cos(a1) * r1, y1, sin(a1) * r1)
			var p00 := center + n00 * radius
			var p01 := center + n01 * radius
			var p10 := center + n10 * radius
			var p11 := center + n11 * radius
			if ri > 0:
				_push_tri_cw(verts, norms, cols, p00, p10, p11, n00, n10, n11, col)
			if ri < rings - 1:
				_push_tri_cw(verts, norms, cols, p00, p11, p01, n00, n11, n01, col)

# 정확한 원뿔대 접선(sin_a = (ra-rb)/dist)을 반영한 솔리드 테이퍼드 캡슐을 생성한다.
static func _add_solid_tapered_capsule(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		a: Vector3, b: Vector3, ra: float, rb: float, col: Color, radial_segs := 14, cap_rings := 4) -> void:
	var ab := b - a
	var dist := ab.length()
	if dist < 1e-4 or absf(ra - rb) >= dist - 1e-4:
		var c := a if ra >= rb else b
		_add_solid_sphere(verts, norms, cols, c, maxf(ra, rb), col, radial_segs, cap_rings * 2)
		return
	var axis := ab / dist
	var ref_up := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.92 else Vector3.RIGHT
	var u := axis.cross(ref_up).normalized()
	var v := axis.cross(u).normalized()
	var sin_a := clampf((ra - rb) / dist, -0.98, 0.98)
	var cos_a := sqrt(maxf(0.0, 1.0 - sin_a * sin_a))
	var theta_seam := asin(sin_a)

	# 원뿔대 몸통(frustum)
	var ring_a_p := PackedVector3Array(); var ring_a_n := PackedVector3Array()
	var ring_b_p := PackedVector3Array(); var ring_b_n := PackedVector3Array()
	ring_a_p.resize(radial_segs); ring_a_n.resize(radial_segs)
	ring_b_p.resize(radial_segs); ring_b_n.resize(radial_segs)
	for si in radial_segs:
		var ang := TAU * float(si) / float(radial_segs)
		var radial := u * cos(ang) + v * sin(ang)
		var n := (radial * cos_a + axis * sin_a).normalized()
		ring_a_p[si] = a + n * ra
		ring_a_n[si] = n
		ring_b_p[si] = b + n * rb
		ring_b_n[si] = n
	for si in radial_segs:
		var sj := (si + 1) % radial_segs
		_push_tri_cw(verts, norms, cols, ring_a_p[si], ring_b_p[si], ring_b_p[sj], ring_a_n[si], ring_b_n[si], ring_b_n[sj], col)
		_push_tri_cw(verts, norms, cols, ring_a_p[si], ring_b_p[sj], ring_a_p[sj], ring_a_n[si], ring_b_n[sj], ring_a_n[sj], col)

	# A측 반구 캡 (-PI/2 .. theta_seam)
	for ri in cap_rings:
		var t0 := -0.5 * PI + (theta_seam + 0.5 * PI) * float(ri) / float(cap_rings)
		var t1 := -0.5 * PI + (theta_seam + 0.5 * PI) * float(ri + 1) / float(cap_rings)
		for si in radial_segs:
			var ang0 := TAU * float(si) / float(radial_segs)
			var ang1 := TAU * float(si + 1) / float(radial_segs)
			var r0 := u * cos(ang0) + v * sin(ang0)
			var r1 := u * cos(ang1) + v * sin(ang1)
			var n00 := (r0 * cos(t0) + axis * sin(t0)).normalized()
			var n01 := (r1 * cos(t0) + axis * sin(t0)).normalized()
			var n10 := (r0 * cos(t1) + axis * sin(t1)).normalized()
			var n11 := (r1 * cos(t1) + axis * sin(t1)).normalized()
			if ri > 0:
				_push_tri_cw(verts, norms, cols, a + n00 * ra, a + n10 * ra, a + n11 * ra, n00, n10, n11, col)
			_push_tri_cw(verts, norms, cols, a + n00 * ra, a + n11 * ra, a + n01 * ra, n00, n11, n01, col)

	# B측 반구 캡 (theta_seam .. +PI/2)
	for ri in cap_rings:
		var t0 := theta_seam + (0.5 * PI - theta_seam) * float(ri) / float(cap_rings)
		var t1 := theta_seam + (0.5 * PI - theta_seam) * float(ri + 1) / float(cap_rings)
		for si in radial_segs:
			var ang0 := TAU * float(si) / float(radial_segs)
			var ang1 := TAU * float(si + 1) / float(radial_segs)
			var r0 := u * cos(ang0) + v * sin(ang0)
			var r1 := u * cos(ang1) + v * sin(ang1)
			var n00 := (r0 * cos(t0) + axis * sin(t0)).normalized()
			var n01 := (r1 * cos(t0) + axis * sin(t0)).normalized()
			var n10 := (r0 * cos(t1) + axis * sin(t1)).normalized()
			var n11 := (r1 * cos(t1) + axis * sin(t1)).normalized()
			_push_tri_cw(verts, norms, cols, b + n00 * rb, b + n10 * rb, b + n11 * rb, n00, n10, n11, col)
			if ri < cap_rings - 1:
				_push_tri_cw(verts, norms, cols, b + n00 * rb, b + n11 * rb, b + n01 * rb, n00, n11, n01, col)

# 솔리드 바닥 평면 쿼드를 생성한다.
static func _add_solid_ground_plane(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		y: float, half: float, col: Color) -> void:
	var p0 := Vector3(-half, y, -half)
	var p1 := Vector3(half, y, -half)
	var p2 := Vector3(half, y, half)
	var p3 := Vector3(-half, y, half)
	_push_tri_cw(verts, norms, cols, p0, p1, p2, Vector3.UP, Vector3.UP, Vector3.UP, col)
	_push_tri_cw(verts, norms, cols, p0, p2, p3, Vector3.UP, Vector3.UP, Vector3.UP, col)

# 3D 파티클 마커용 솔리드 정팔면체(8면, 면 법선 음영)를 생성한다.
static func _add_solid_octahedron(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		center: Vector3, r: float, col: Color) -> void:
	var top := center + Vector3(0.0, r, 0.0)
	var bot := center + Vector3(0.0, -r, 0.0)
	var ring := [
		center + Vector3(r, 0.0, 0.0),
		center + Vector3(0.0, 0.0, r),
		center + Vector3(-r, 0.0, 0.0),
		center + Vector3(0.0, 0.0, -r),
	]
	for si in 4:
		var a: Vector3 = ring[si]
		var b: Vector3 = ring[(si + 1) % 4]
		var nu := ((a + b + top) / 3.0 - center).normalized()
		var nd := ((a + b + bot) / 3.0 - center).normalized()
		_push_tri_cw(verts, norms, cols, top, a, b, nu, nu, nu, col)
		_push_tri_cw(verts, norms, cols, bot, b, a, nd, nd, nd, col)

# 충돌 중인 파티클 주변에 접촉 법선 기준 10각형 강조 링과 짧은 법선 틱을 그린다.
func _add_contact_ring(vertices: PackedVector3Array, colors: PackedColorArray,
		center: Vector3, normal: Vector3, radius: float, color: Color) -> void:
	var n := normal.normalized() if normal.length_squared() > 1e-8 else Vector3.UP
	var ref_up := Vector3.UP if absf(n.dot(Vector3.UP)) < 0.92 else Vector3.RIGHT
	var u := n.cross(ref_up).normalized() * radius
	var v := n.cross(u).normalized() * radius
	var segs := 10
	for s in segs:
		var a0 := TAU * float(s) / float(segs)
		var a1 := TAU * float(s + 1) / float(segs)
		_add_local_line(vertices, colors, center + u * cos(a0) + v * sin(a0), center + u * cos(a1) + v * sin(a1), color)
	_add_local_line(vertices, colors, center, center + n * (radius * 1.45), color)

func _emit_solid(vertices: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray) -> void:
	_emit_tri_mesh(_solid_mesh, _solid_material, vertices, normals, colors)

static func _emit_tri_mesh(target: ImmediateMesh, mat: Material,
		vertices: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray) -> void:
	if vertices.is_empty():
		return
	target.surface_begin(Mesh.PRIMITIVE_TRIANGLES, mat)
	for i in vertices.size():
		target.surface_set_normal(normals[i])
		target.surface_set_color(colors[i])
		target.surface_add_vertex(vertices[i])
	target.surface_end()

func _emit_lines(vertices: PackedVector3Array, colors: PackedColorArray) -> void:
	if vertices.is_empty():
		return
	_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_material)
	for i in vertices.size():
		_mesh.surface_set_color(colors[i])
		_mesh.surface_add_vertex(vertices[i])
	_mesh.surface_end()

func _emit_points(vertices: PackedVector3Array, colors: PackedColorArray) -> void:
	if vertices.is_empty():
		return
	_mesh.surface_begin(Mesh.PRIMITIVE_POINTS, _point_material)
	for i in vertices.size():
		_mesh.surface_set_color(colors[i])
		_mesh.surface_add_vertex(vertices[i])
	_mesh.surface_end()
