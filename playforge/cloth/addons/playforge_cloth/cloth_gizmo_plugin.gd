@tool
class_name PlayForgeClothGizmoPlugin
extends EditorNode3DGizmoPlugin

## 3D Viewport Gizmos for ClothCollider3D (Sphere / Tapered Capsule / Plane)
## and ClothWindZone3D (Directional Arrow + Turbulence Ring), shared by Static & Skeletal Cloth.


func _init() -> void:
	create_material("collider", Color(0.18, 0.88, 0.96, 0.90))
	create_material("collider_inside", Color(0.98, 0.56, 0.16, 0.90))
	create_material("collider_bone", Color(0.98, 0.86, 0.20, 0.92))
	create_material("wind", Color(0.32, 0.96, 0.48, 0.92))


func _get_gizmo_name() -> String:
	return "PlayForgeClothGizmo"


func _has_gizmo(p_node: Node3D) -> bool:
	return (p_node is ClothCollider3D) or (p_node is ClothWindZone3D)


func _redraw(p_gizmo: EditorNode3DGizmo) -> void:
	p_gizmo.clear()
	var node: Node3D = p_gizmo.get_node_3d()
	if node is ClothCollider3D:
		_draw_collider(p_gizmo, node as ClothCollider3D)
	elif node is ClothWindZone3D:
		_draw_wind(p_gizmo, node as ClothWindZone3D)


func _append_circle(r_lines: PackedVector3Array, p_center: Vector3, p_axis_u: Vector3, p_axis_v: Vector3, p_radius: float, p_segs: int = 24) -> void:
	for i in range(p_segs):
		var a0: float = TAU * float(i) / float(p_segs)
		var a1: float = TAU * float(i + 1) / float(p_segs)
		r_lines.append(p_center + (p_axis_u * cos(a0) + p_axis_v * sin(a0)) * p_radius)
		r_lines.append(p_center + (p_axis_u * cos(a1) + p_axis_v * sin(a1)) * p_radius)


func _draw_collider(p_gizmo: EditorNode3DGizmo, p_col: ClothCollider3D) -> void:
	var lines := PackedVector3Array()
	var mat_name := "collider_inside" if p_col.inside else ("collider_bone" if not p_col.bone_name.is_empty() else "collider")
	match p_col.shape_type:
		ClothCollider3D.ShapeType.SPHERE:
			var r: float = maxf(0.005, p_col.radius_0)
			_append_circle(lines, p_col.local_p0, Vector3.RIGHT, Vector3.FORWARD, r)
			_append_circle(lines, p_col.local_p0, Vector3.RIGHT, Vector3.UP, r)
			_append_circle(lines, p_col.local_p0, Vector3.FORWARD, Vector3.UP, r)
		ClothCollider3D.ShapeType.TAPERED_CAPSULE:
			var p0: Vector3 = p_col.local_p0
			var p1: Vector3 = p_col.local_p1
			var r0: float = maxf(0.005, p_col.radius_0)
			var r1: float = maxf(0.005, p_col.radius_1)
			var axis: Vector3 = (p1 - p0).normalized()
			if axis.length_squared() < 0.25:
				axis = Vector3.DOWN
			var ref_v: Vector3 = Vector3.RIGHT if absf(axis.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
			var u: Vector3 = axis.cross(ref_v).normalized()
			var v: Vector3 = axis.cross(u).normalized()
			_append_circle(lines, p0, u, v, r0)
			_append_circle(lines, p1, u, v, r1)
			for side in [u, -u, v, -v]:
				lines.append(p0 + side * r0)
				lines.append(p1 + side * r1)
		ClothCollider3D.ShapeType.PLANE:
			var n: Vector3 = p_col.local_p1.normalized()
			if n.length_squared() < 0.25:
				n = Vector3.UP
			var ref_v: Vector3 = Vector3.RIGHT if absf(n.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
			var u: Vector3 = n.cross(ref_v).normalized() * 0.4
			var v: Vector3 = n.cross(u).normalized() * 0.4
			var c: Vector3 = p_col.local_p0
			var corners := [c - u - v, c + u - v, c + u + v, c - u + v]
			for i in range(4):
				lines.append(corners[i])
				lines.append(corners[(i + 1) % 4])
			lines.append(c)
			lines.append(c + n * 0.35)
	if not lines.is_empty():
		p_gizmo.add_lines(lines, get_material(mat_name, p_gizmo))


func _draw_wind(p_gizmo: EditorNode3DGizmo, p_wind: ClothWindZone3D) -> void:
	var dir: Vector3 = p_wind.wind_direction.normalized()
	if dir.length_squared() < 0.25:
		dir = Vector3.RIGHT
	var length: float = clampf(p_wind.wind_speed * 0.12, 0.3, 2.0)
	var tip: Vector3 = dir * length
	var ref_v: Vector3 = Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.9 else Vector3.FORWARD
	var u: Vector3 = dir.cross(ref_v).normalized()
	var v: Vector3 = dir.cross(u).normalized()
	var lines := PackedVector3Array([
		Vector3.ZERO, tip,
		tip, tip - dir * 0.22 + u * 0.10,
		tip, tip - dir * 0.22 - u * 0.10,
		tip, tip - dir * 0.22 + v * 0.10,
		tip, tip - dir * 0.22 - v * 0.10,
	])
	_append_circle(lines, dir * (length * 0.45), u, v, clampf(p_wind.turbulence * 0.35, 0.06, 0.45), 16)
	p_gizmo.add_lines(lines, get_material("wind", p_gizmo))
