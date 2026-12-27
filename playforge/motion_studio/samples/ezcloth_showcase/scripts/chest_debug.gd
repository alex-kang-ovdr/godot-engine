extends MeshInstance3D
## World-space bone lines and cached solid collider geometry.
const Geometry = preload("res://demo/web_debug/shogun_debug.gd")
const Dynamics = preload("res://scripts/chest_dynamics.gd")
const BODY := Color(0.13, 0.75, 1.0, 0.43)
const HULL := Color(0.17, 0.91, 0.76, 0.27)
var solids := Node3D.new()
var _solid_material := StandardMaterial3D.new()
var _driver_id := 0
var _virtual := StandardMaterial3D.new()
var _vcp_ids := []
var _active := StandardMaterial3D.new()
var _inactive := StandardMaterial3D.new()
var _focus := false
var _selected := []
var _skip := []
var _faces: Array[PackedVector3Array] = []

func focus(enabled: bool, selected: Array, skip: Array = [], vcp_ids: Array = []) -> void:
	_focus = enabled
	_selected = selected
	_vcp_ids = vcp_ids
	_skip = skip
	_tint()

func _tint() -> void:
	for i in solids.get_child_count():
		var item := solids.get_child(i) as MeshInstance3D
		item.visible = not _focus or i not in _skip
		var mat := _solid_material
		if _focus:
			mat = _inactive
			if i in _selected: mat = _virtual if i in _vcp_ids else _active
		item.material_override = mat

func pick(camera: Camera3D, point: Vector2) -> int:
	if not _focus or not solids.is_visible_in_tree(): return -1
	var origin := camera.project_ray_origin(point)
	var direction := camera.project_ray_normal(point)
	var nearest := INF
	var hit := -1
	for id in _faces.size():
		var item := solids.get_child(id) as MeshInstance3D
		if not item.visible: continue
		var inv := item.global_transform.affine_inverse()
		var eye := inv * origin
		var ray := inv.basis * direction
		if item.get_aabb().intersects_ray(eye,ray) == null: continue
		var v := _faces[id]
		for k in range(0,v.size(),3):
			var p = Geometry3D.ray_intersects_triangle(eye,ray,v[k],v[k+1],v[k+2])
			if p == null: continue
			var dist := eye.distance_squared_to(p)
			if dist < nearest:
				nearest = dist
				hit = id
	return hit

const DUMMY_COLOR := Color(1.0, 0.72, 0.18, 1.0)
const SURFACE_COLOR := Color(1.0, 0.28, 0.55, 1.0)

var _immediate := ImmediateMesh.new()
var _material := StandardMaterial3D.new()
## 1 simulation surface, 2 driven bones, 3 active colliders, 4 all layers.
var view_mode := 4

func _ready() -> void:
	add_child(solids)
	for mat in [_active,_inactive,_virtual]:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.no_depth_test = true
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_virtual.albedo_color = Color(1.0,0.62,0.10,0.58)
	_virtual.render_priority = 2
	_active.albedo_color = Color(0.06,0.96,0.76,0.46)
	_active.render_priority = 1
	_inactive.albedo_color = Color(0.57,0.63,0.72,0.16)
	_solid_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_solid_material.vertex_color_use_as_albedo = true
	_solid_material.no_depth_test = true
	_solid_material.render_priority = 1
	_solid_material.roughness = 0.65
	_solid_material.emission_enabled = true
	_solid_material.emission = Color(0.02, 0.13, 0.18)
	mesh = _immediate
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.no_depth_test = true
	_material.vertex_color_use_as_albedo = true
	_material.albedo_color = Color.WHITE
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	global_transform = Transform3D.IDENTITY

## Rebuild the overlay from the current live dynamics state.
func refresh(dynamics: Dynamics, hair = null, mapped_overlay := false) -> void:
	_immediate.clear_surfaces()
	if not dynamics or dynamics._inputs.is_empty():
		return
	var show_mesh := view_mode == 1 or view_mode == 4
	var show_bones := not mapped_overlay and view_mode in [2,4]
	var show_colliders := view_mode == 3 or view_mode == 4
	solids.visible = show_colliders
	if show_colliders:
		_update_solids(dynamics, hair)
	if not show_mesh and not show_bones: return
	_immediate.surface_begin(Mesh.PRIMITIVE_LINES, _material)
	if show_mesh:
		for patch_index in dynamics.patches.size():
			var patch = dynamics.patches[patch_index]
			var points: PackedVector3Array = patch.points
			var width := dynamics.columns
			var size := width * dynamics.rows
			if dynamics.mode != Dynamics.Mode.COMBINED:
				points = dynamics.frames[patch_index] * points
			for first in range(0, points.size(), size):
				if first + size > points.size(): break
				for k in size:
					var idx := first + k
					if k % width < width - 1:
						_line(points[idx], points[idx + 1], SURFACE_COLOR)
					if k + width < size:
						_line(points[idx], points[idx + width], SURFACE_COLOR)
	if show_bones:
		for i in 2:
			var input := dynamics._inputs[i]
			var pivot := input.origin + dynamics.sync_shift[i]
			var tip := input * (Vector3.BACK * dynamics.lever_length + dynamics.offsets[i])
			var center := pivot.lerp(tip, 0.22)
			_line(input.origin, pivot, Color.GREEN_YELLOW)
			_point(input.origin, 0.003, Color.GREEN_YELLOW)
			for axis in [input.basis.x, input.basis.y, -input.basis.x, -input.basis.y]:
				var corner: Vector3 = center + axis * 0.009
				_line(pivot, corner, DUMMY_COLOR)
				_line(corner, tip, DUMMY_COLOR)
			_point(tip, 0.005, DUMMY_COLOR)
	_immediate.surface_end()

func _update_solids(dynamics: Dynamics, hair) -> void:
	dynamics.update_garment_poses()
	var tail = hair.ten if hair else null
	if _driver_id != dynamics.get_instance_id():
		_driver_id = dynamics.get_instance_id()
		_faces.clear()
		for child in solids.get_children(): child.free()
		for shape in dynamics.garment_shapes: _add_solid(shape)
		if tail:
			for shape in tail.tail_shapes: _add_solid(shape)
		if hair: _add_solid(hair.face_shape)
		_tint()
	var index := 0
	for pose in dynamics.garment_poses:
		solids.get_child(index).transform = pose
		index += 1
	if tail:
		for pose in tail.tail_poses:
			solids.get_child(index).transform = pose
			index += 1
	if hair:
		var head: Transform3D = hair.rig.global_transform * hair.rig.get_bone_global_pose(hair.head_bone)
		solids.get_child(index).transform = head * hair.face_pose

func _add_solid(shape: Dictionary) -> void:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	match shape.type:
		"sphere":
			Geometry._add_solid_sphere(vertices, normals, colors, Vector3.ZERO, shape.radius, BODY)
		"taperedCapsule":
			var end := Vector3.UP * (float(shape.height) * 0.5)
			Geometry._add_solid_tapered_capsule(vertices, normals, colors, -end, end, shape.radius, shape.endRadius, BODY)
		"capsule":
			var end := Vector3.UP * (float(shape.height) * 0.5)
			Geometry._add_solid_tapered_capsule(vertices, normals, colors, -end, end, shape.radius, shape.radius, BODY)
		"box":
			_add_box(vertices, normals, colors, shape.halfExtents)
		"hull":
			vertices = shape.triangles
			for i in range(0, vertices.size(), 3):
				var normal := (vertices[i+2] - vertices[i]).cross(vertices[i+1] - vertices[i]).normalized()
				for j in 3:
					normals.append(normal)
					colors.append(HULL)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var geometry := ArrayMesh.new()
	geometry.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var part := MeshInstance3D.new()
	part.mesh = geometry
	part.material_override = _solid_material
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	solids.add_child(part)
	_faces.append(vertices)

func _add_box(vertices: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, half: Vector3) -> void:
	var p := [Vector3(-half.x,-half.y,-half.z), Vector3(half.x,-half.y,-half.z), Vector3(half.x,half.y,-half.z), Vector3(-half.x,half.y,-half.z),
		Vector3(-half.x,-half.y,half.z), Vector3(half.x,-half.y,half.z), Vector3(half.x,half.y,half.z), Vector3(-half.x,half.y,half.z)]
	var faces := [0,2,1,0,3,2, 4,5,6,4,6,7, 0,1,5,0,5,4, 3,7,6,3,6,2, 0,4,7,0,7,3, 1,2,6,1,6,5]
	for i in range(0, faces.size(), 3):
		var a: Vector3 = p[faces[i]]
		var b: Vector3 = p[faces[i+1]]
		var c: Vector3 = p[faces[i+2]]
		var n := (b - a).cross(c - a).normalized()
		for point in [a,b,c]:
			vertices.append(point)
			normals.append(n)
			colors.append(BODY)

func _point(position: Vector3, radius: float, color: Color) -> void:
	# A compact three-axis cross is visible from any camera angle.
	_line(position - Vector3.RIGHT * radius, position + Vector3.RIGHT * radius, color)
	_line(position - Vector3.UP * radius, position + Vector3.UP * radius, color)
	_line(position - Vector3.FORWARD * radius, position + Vector3.FORWARD * radius, color)

func _line(a: Vector3, b: Vector3, color: Color) -> void:
	_immediate.surface_set_color(color)
	_immediate.surface_add_vertex(a)
	_immediate.surface_add_vertex(b)
