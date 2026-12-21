extends MeshInstance3D

const SEGMENTS := 16
var _lines := ImmediateMesh.new()
var _material := _debug_material()
var _drawing := false
var show_angles := false
var show_forces := false
var show_input := false

func _ready() -> void:
	mesh = _lines
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func draw_debug(modifier: SkeletonModifier3D, show_bones: bool, show_limits: bool, show_constraints: bool) -> void:
	_lines.clear_surfaces()
	_drawing = false
	var mesh := _lines
	if is_instance_valid(modifier):
		if show_bones or show_angles or show_forces or show_input:
			for chain in modifier.get("_chains"):
				var bones: Array = chain.get("bones", [])
				var angle := deg_to_rad(float(chain.spec.limit_angle))
				for bone in bones:
					var parent := int(bone.get("parent_idx", -1))
					if parent < 0:
						if show_forces:
							var inv := modifier.get_skeleton().global_basis.inverse()
							var origin: Vector3 = bone.location
							_line(mesh, origin, origin + inv * chain.spec.gravity * 0.025, Color("fe6884"))
							_line(mesh, origin, origin + inv * chain.spec.simple_external_force * 0.1, Color("a38bff"))
						continue
					var start: Vector3 = bones[parent].location
					if show_input:
						_line(mesh, bones[parent].pose_location, bone.pose_location, Color("b1bdca"))
					if show_bones:
						_line(mesh, start, bone.location, Color("3df0ff"))
					if show_angles and angle > 0.0:
						var axis := Vector3(bone.pose_location) - Vector3(bones[parent].pose_location)
						if axis.is_zero_approx(): continue
						var dir := axis.normalized()
						var u := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
						var center := start + axis * cos(angle)
						var radius := axis.length() * sin(angle)
						_ring(mesh, center, u, dir.cross(u), radius, radius, Color("ffdf7e"))
						_line(mesh, start, center + u * radius, Color("ffdf7e"))
						_line(mesh, start, center - u * radius, Color("ffdf7e"))
		if show_limits or show_constraints:
			var info: Dictionary = modifier.call("get_debug_chain_info")
			if show_limits:
				for limit in info.get("limits", []):
					_draw_limit(mesh, limit)
			if show_constraints:
				for link in info.get("sync_links", []):
					_line(mesh, link.source_pos, link.target_pos, Color(1.0, 0.8, 0.2))
				for link in info.get("constraint_links", []):
					_line(mesh, link.pos1, link.pos2, Color(1.0, 0.25, 0.8) if link.is_dummy else Color(0.35, 1.0, 0.35))
	if _drawing:
		mesh.surface_end()

func _debug_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.render_priority = 100
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat

func _line(mesh: ImmediateMesh, a: Vector3, b: Vector3, color: Color) -> void:
	if not _drawing:
		mesh.surface_begin(Mesh.PRIMITIVE_LINES, _material)
		_drawing = true
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(a)
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(b)

func _ring(mesh: ImmediateMesh, center: Vector3, axis_x: Vector3, axis_y: Vector3, rx: float, ry: float, color: Color) -> void:
	for i in SEGMENTS:
		var a := TAU * float(i) / SEGMENTS
		var b := TAU * float(i + 1) / SEGMENTS
		_line(mesh, center + axis_x * cos(a) * rx + axis_y * sin(a) * ry, center + axis_x * cos(b) * rx + axis_y * sin(b) * ry, color)

func _draw_limit(mesh: ImmediateMesh, lim: Dictionary) -> void:
	var o: Vector3 = lim.get("origin", Vector3.ZERO)
	var basis: Basis = lim.get("basis", Basis.IDENTITY)
	var x := basis.x.normalized()
	var y := basis.y.normalized()
	var z := basis.z.normalized()
	var color := Color(1.0, 0.55, 0.15)
	match str(lim.get("type", "Sphere")):
		"Sphere":
			var r := float(lim.get("radius", 0.05))
			_ring(mesh, o, x, y, r, r, color); _ring(mesh, o, x, z, r, r, color); _ring(mesh, o, y, z, r, r, color)
		"Capsule", "TaperedCapsule":
			var r0: float = lim.radius0
			var r1: float = lim.radius1
			var c0: Vector3 = lim.start
			var c1: Vector3 = c0 + lim.segment
			if r0 > 0.0: _ring(mesh, c0, x, z, r0, r0, color)
			if r1 > 0.0: _ring(mesh, c1, x, z, r1, r1, color)
			for i in 4:
				var a := TAU * float(i) / 4.0
				var radial := x * cos(a) + z * sin(a)
				var prev := radial
				_line(mesh, c0 + radial * r0, c1 + radial * r1, color)
				for j in range(1, SEGMENTS / 4 + 1):
					var t := TAU * j / SEGMENTS
					var next := radial * cos(t) + y * sin(t)
					if r0 > 0.0: _line(mesh, c0 + prev * r0, c0 + next * r0, color)
					if r1 > 0.0: _line(mesh, c1 - prev * r1, c1 - next * r1, color)
					prev = next
		"Box":
			var e: Vector3 = lim.get("extent", Vector3.ONE * 0.05)
			var c: Array[Vector3] = []
			for i in 8: c.append(o + basis * Vector3(e.x if i & 1 else -e.x, e.y if i & 2 else -e.y, e.z if i & 4 else -e.z))
			for i in 8:
				for bit in [1, 2, 4]:
					if (i & bit) == 0: _line(mesh, c[i], c[i | bit], color)
		"Planar":
			_ring(mesh, o, x, z, 0.2, 0.2, color)
			_line(mesh, o, o + Vector3(lim.get("normal", y)) * 0.25, color)
