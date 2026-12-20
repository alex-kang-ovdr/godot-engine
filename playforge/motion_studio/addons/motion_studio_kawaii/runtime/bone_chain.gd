extends RefCounted

func preview(pose: Dictionary, _height: float, dt: float, restart: bool, bone: Callable, _mesh: ImmediateMesh) -> String:
	var anchor: Vector3 = pose.Head + Vector3(0.08, 0.14, -0.08)
	if restart: reset(anchor)
	step(anchor, dt)
	for i in range(1, points.size()):
		bone.call(points[i-1], points[i], 0.019, Color("ffbd67"))
	return ""

# A single preview strand. Godot units are metres. Values match the chain
# metadata produced by cloth_kawaii.py for long hair.
var points := PackedVector3Array()
var previous := PackedVector3Array()
var damping := 0.14
var stiffness := 0.10
var angle_limit := deg_to_rad(45.0)
const SEGMENT := 0.085

func reset(anchor: Vector3) -> void:
	points.clear()
	for i in 6:
		points.append(anchor + Vector3.DOWN * SEGMENT * i)
	previous = points.duplicate()

func step(anchor: Vector3, dt: float) -> void:
	if points.is_empty() or points[0].distance_to(anchor) > 0.4:
		reset(anchor)
	points[0] = anchor
	for i in range(1, points.size()):
		var p := points[i]
		var target := p + (p - previous[i]) * (1.0 - damping) + Vector3.DOWN * 9.81 * dt * dt
		previous[i] = p
		var dir := (target - points[i - 1]).lerp(Vector3.DOWN * SEGMENT, stiffness).normalized()
		if dir.is_zero_approx() or dir.y > 0.9999:
			dir = Vector3.DOWN
		var angle := Vector3.DOWN.angle_to(dir)
		if angle > angle_limit:
			dir = Vector3.DOWN.slerp(dir, angle_limit / angle)
		points[i] = points[i - 1] + dir * SEGMENT
