class_name UnrealStageTurntable
extends Node3D

const RADIUS := 0.66
const TOP_Y := 0.045
const DRAG_RADIANS_PER_PIXEL := 0.008

var camera: Camera3D
var dragging_mouse := false
var pointer_claimed := false
var pointer_last_pos := Vector2.ZERO

func _ready() -> void:
	position.y = 0.0
	var disk := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = RADIUS
	cylinder.bottom_radius = RADIUS
	cylinder.height = TOP_Y
	disk.mesh = cylinder
	disk.position.y = TOP_Y * 0.5
	var graphite := StandardMaterial3D.new()
	graphite.albedo_color = Color("202a31")
	graphite.metallic = 0.78
	graphite.roughness = 0.34
	disk.material_override = graphite
	add_child(disk)

	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = RADIUS - 0.025
	torus.outer_radius = RADIUS + 0.006
	ring.mesh = torus
	ring.position.y = TOP_Y + 0.008
	var teal := StandardMaterial3D.new()
	teal.albedo_color = Color("35e3ca")
	teal.emission_enabled = true
	teal.emission = Color("087d73")
	teal.metallic = 0.55
	teal.roughness = 0.3
	ring.material_override = teal
	add_child(ring)

	var marks := MeshInstance3D.new()
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in 48:
		var a := TAU * float(i) / 48.0
		var inner := 0.535 if i % 4 == 0 else 0.565
		var outer := 0.605
		im.surface_add_vertex(Vector3(cos(a) * inner, TOP_Y + 0.009, sin(a) * inner))
		im.surface_add_vertex(Vector3(cos(a) * outer, TOP_Y + 0.009, sin(a) * outer))
	im.surface_end()
	marks.mesh = im
	var mark_mat := StandardMaterial3D.new()
	mark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mark_mat.albedo_color = Color("9aadb4")
	marks.material_override = mark_mat
	add_child(marks)

	# A single long index and paired short notches make the plate orientation readable.
	_add_marker(Vector3(0.0, TOP_Y + 0.017, -0.47), Vector3(0.0, TOP_Y + 0.017, -0.59), Color("e6f4f1"))
	_add_marker(Vector3(-0.11, TOP_Y + 0.017, -0.49), Vector3(-0.11, TOP_Y + 0.017, -0.55), Color("35e3ca"))
	_add_marker(Vector3(0.11, TOP_Y + 0.017, -0.49), Vector3(0.11, TOP_Y + 0.017, -0.55), Color("35e3ca"))

func _add_marker(a: Vector3, b: Vector3, color: Color) -> void:
	var marker := MeshInstance3D.new()
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	im.surface_add_vertex(a)
	im.surface_add_vertex(b)
	im.surface_end()
	marker.mesh = im
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color * 0.45
	marker.material_override = mat
	add_child(marker)

func _hit_disc(screen_pos: Vector2) -> bool:
	if camera == null or not camera.is_inside_tree():
		return false
	var origin := camera.project_ray_origin(screen_pos)
	var direction := camera.project_ray_normal(screen_pos)
	if absf(direction.y) < 0.00001:
		return false
	var distance := (TOP_Y - origin.y) / direction.y
	if distance < 0.0:
		return false
	var point := origin + direction * distance
	return Vector2(point.x - global_position.x, point.z - global_position.z).length() <= RADIUS

func _rotate_pixels(dx: float) -> void:
	rotation.y = wrapf(rotation.y + dx * DRAG_RADIANS_PER_PIXEL, -PI, PI)

func begin_pointer(screen_pos: Vector2) -> bool:
	pointer_claimed = _hit_disc(screen_pos)
	pointer_last_pos = screen_pos
	return pointer_claimed

func drag_pointer(screen_pos: Vector2) -> bool:
	if not pointer_claimed:
		return false
	_rotate_pixels(screen_pos.x - pointer_last_pos.x)
	pointer_last_pos = screen_pos
	return true

func end_pointer() -> void:
	pointer_claimed = false

func handle_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			dragging_mouse = _hit_disc(event.position)
			return dragging_mouse
		var was_dragging := dragging_mouse
		dragging_mouse = false
		return was_dragging
	if event is InputEventMouseMotion and dragging_mouse:
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			dragging_mouse = false
			return false
		_rotate_pixels(event.relative.x)
		return true
	return false
