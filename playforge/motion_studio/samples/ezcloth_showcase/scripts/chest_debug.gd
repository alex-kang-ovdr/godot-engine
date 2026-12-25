extends MeshInstance3D
## Lightweight world-space wire overlay for the live chest solver.

const RING_SEGMENTS := 12
const CAPSULE_RINGS := 3
const Dynamics = preload("res://scripts/chest_dynamics.gd")
const BONE_COLOR := Color(0.25, 0.85, 1.0, 1.0)
const DUMMY_COLOR := Color(1.0, 0.72, 0.18, 1.0)
const SURFACE_COLOR := Color(1.0, 0.28, 0.55, 1.0)

var _immediate := ImmediateMesh.new()
var _material := StandardMaterial3D.new()

func _ready() -> void:
	mesh = _immediate
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.no_depth_test = true
	_material.vertex_color_use_as_albedo = true
	_material.albedo_color = Color.WHITE
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	global_transform = Transform3D.IDENTITY

## Rebuild the overlay from the current live dynamics state.
func refresh(dynamics: Dynamics) -> void:
	_immediate.clear_surfaces()
	if not dynamics or dynamics._inputs.is_empty():
		return
	_immediate.surface_begin(Mesh.PRIMITIVE_LINES, _material)
	for i in dynamics.arm_shapes.size():
		_draw_shape(dynamics.arm_poses[i], dynamics.arm_shapes[i])
	for i in 2:
		var input := dynamics._inputs[i]
		var pivot := input.origin + dynamics.sync_shift[i] + dynamics.touch_shift[i]
		var tip := input * (Vector3.BACK * dynamics.lever_length + dynamics.offsets[i])
		var center := pivot.lerp(tip, 0.22)
		_line(input.origin, pivot, Color.GREEN_YELLOW)
		_point(input.origin, 0.003, Color.GREEN_YELLOW)
		for axis in [input.basis.x, input.basis.y, -input.basis.x, -input.basis.y]:
			var corner: Vector3 = center + axis * 0.009
			_line(pivot, corner, DUMMY_COLOR)
			_line(corner, tip, DUMMY_COLOR)
		_point(tip, 0.005, DUMMY_COLOR)
	if dynamics.mode == Dynamics.Mode.COMBINED:
		for point in dynamics.patches[0].points:
			_point(point, 0.003, SURFACE_COLOR)
	_immediate.surface_end()

func _draw_shape(pose: Transform3D, shape: Dictionary) -> void:
	var kind := str(shape.get("type", ""))
	if kind == "sphere":
		_draw_sphere(pose, float(shape.get("radius", 0.0)))
	elif kind == "taperedCapsule":
		_draw_tapered_capsule(pose, float(shape.get("height", 0.0)),
			float(shape.get("radius", 0.0)), float(shape.get("endRadius", shape.get("radius", 0.0))))

func _draw_tapered_capsule(pose: Transform3D, height: float, lower_radius: float, upper_radius: float) -> void:
	if height <= 0.0 or lower_radius <= 0.0 or upper_radius <= 0.0:
		return
	var half := height * 0.5
	# Height is the complete Y-axis length. Rings and rails make the capsule
	# orientation and taper legible without filling its volume.
	for ring in CAPSULE_RINGS + 1:
		var t := float(ring) / CAPSULE_RINGS
		var y := lerpf(-half, half, t)
		var radius := lerpf(lower_radius, upper_radius, t)
		_draw_ring(pose, y, radius, BONE_COLOR)
	for side in range(0, RING_SEGMENTS, 3):
		var angle := TAU * float(side) / RING_SEGMENTS
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		_line(pose * (radial * lower_radius + Vector3.DOWN * half),
			pose * (radial * upper_radius + Vector3.UP * half), BONE_COLOR)
	# End caps and the center axis communicate the full Y extent.
	for axis in [Vector3.RIGHT, Vector3.BACK]:
		for i in 8:
			var a := PI * i / 8
			var b := PI * (i + 1) / 8
			for sign_y in [-1.0, 1.0]:
				var up := Vector3.UP * float(sign_y)
				var r := lower_radius if sign_y < 0 else upper_radius
				_line(pose * (up * half + (axis * cos(a) + up * sin(a)) * r),
					pose * (up * half + (axis * cos(b) + up * sin(b)) * r), BONE_COLOR)
	_line(pose * (Vector3.DOWN * half), pose * (Vector3.UP * half), BONE_COLOR)

func _draw_sphere(pose: Transform3D, radius: float) -> void:
	if radius <= 0.0:
		return
	_draw_ring(pose, 0.0, radius, BONE_COLOR)
	for plane in 2:
		for segment in RING_SEGMENTS:
			var a := TAU * float(segment) / RING_SEGMENTS
			var b := TAU * float(segment + 1) / RING_SEGMENTS
			var p0 := Vector3(cos(a), sin(a), 0.0) if plane == 0 else Vector3(0.0, sin(a), cos(a))
			var p1 := Vector3(cos(b), sin(b), 0.0) if plane == 0 else Vector3(0.0, sin(b), cos(b))
			_line(pose * (p0 * radius), pose * (p1 * radius), BONE_COLOR)

func _draw_ring(pose: Transform3D, y: float, radius: float, color: Color) -> void:
	for segment in RING_SEGMENTS:
		var a := TAU * float(segment) / RING_SEGMENTS
		var b := TAU * float(segment + 1) / RING_SEGMENTS
		_line(pose * Vector3(cos(a) * radius, y, sin(a) * radius),
			pose * Vector3(cos(b) * radius, y, sin(b) * radius), color)

func _point(position: Vector3, radius: float, color: Color) -> void:
	# A compact three-axis cross is visible from any camera angle.
	_line(position - Vector3.RIGHT * radius, position + Vector3.RIGHT * radius, color)
	_line(position - Vector3.UP * radius, position + Vector3.UP * radius, color)
	_line(position - Vector3.FORWARD * radius, position + Vector3.FORWARD * radius, color)

func _line(a: Vector3, b: Vector3, color: Color) -> void:
	_immediate.surface_set_color(color)
	_immediate.surface_add_vertex(a)
	_immediate.surface_add_vertex(b)
