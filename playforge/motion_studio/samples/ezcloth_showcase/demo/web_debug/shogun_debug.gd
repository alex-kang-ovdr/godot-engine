extends RefCounted

const RING_SEGMENTS := 12
const COLOR_ORANGE := Color(1.0, 0.43, 0.12, 1.0)
const COLOR_PINK := Color(1.0, 0.28, 0.58, 1.0)
const COLOR_WIRE := Color(0.28, 0.82, 1.0, 1.0)
const COLOR_LOCKED := Color("ff5f6d")
const COLOR_MID := Color("ffda47")
const COLOR_FREE := Color("56efda")

var node := MeshInstance3D.new()
var _mesh := ImmediateMesh.new()
var _line_material := StandardMaterial3D.new()
var _point_material := StandardMaterial3D.new()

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

func bind(rig: Skeleton3D) -> void:
	if node.get_parent() != rig:
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		rig.add_child(node)
	if node.mesh != _mesh:
		node.mesh = _mesh

func draw(shapes: Array, panels: Array, show_colliders: bool, show_bones: bool, wire: bool,
		sim_points := PackedVector3Array(), sim_alpha := PackedFloat32Array(), show_stiff_map := false) -> void:
	_mesh.clear_surfaces()
	if not node.is_inside_tree():
		return

	var line_vertices := PackedVector3Array()
	var line_colors := PackedColorArray()
	var point_vertices := PackedVector3Array()
	var point_colors := PackedColorArray()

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
			var color := COLOR_ORANGE if i % 2 == 0 else COLOR_PINK
			_add_sphere_outline(line_vertices, line_colors, a, ra, color)
			_add_sphere_outline(line_vertices, line_colors, b, rb, COLOR_PINK if color == COLOR_ORANGE else COLOR_ORANGE)
			_add_line(line_vertices, line_colors, a, b, color)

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
		if show_stiff_map:
			var mask_v: Variant = panel.get("mask", PackedFloat32Array())
			if mask_v is PackedFloat32Array and (mask_v as PackedFloat32Array).size() == points.size():
				var mask: PackedFloat32Array = mask_v
				for i in points.size():
					point_vertices.append(points[i])
					point_colors.append(_stiff_color(1.0 - clampf(mask[i], 0.0, 1.0)))

	if show_stiff_map and sim_alpha.size() == sim_points.size():
		for i in sim_points.size():
			point_vertices.append(sim_points[i])
			point_colors.append(_stiff_color(1.0 - clampf(sim_alpha[i], 0.0, 1.0)))

	_emit_lines(line_vertices, line_colors)
	_emit_points(point_vertices, point_colors)

static func _stiff_color(s: float) -> Color:
	if s >= 0.96:
		return COLOR_LOCKED
	if s >= 0.5:
		return COLOR_MID.lerp(COLOR_LOCKED, (s - 0.5) / 0.46)
	return COLOR_FREE.lerp(COLOR_MID, s / 0.5)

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
