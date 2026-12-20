extends Node3D

# ODA links are measured once in metres. Pin joints retain their local anchors.
# The animation owns world translation. Physics only feeds the skin.
const LINKS := [
	["LowerTorso", "UpperTorso01", "", 10.0, 0.087],
	["UpperTorso01", "UpperTorso02", "LowerTorso", 6.0, 0.075],
	["UpperTorso02", "Head", "UpperTorso01", 13.0, 0.110],
	["Head", "Crown", "UpperTorso02", 4.5, 0.078],
	["LeftUpperArm", "LeftLowerArm", "UpperTorso02", 2.1, 0.049],
	["LeftLowerArm", "LeftHand", "LeftUpperArm", 1.4, 0.042],
	["LeftHand", "LeftFingers", "LeftLowerArm", 0.55, 0.035],
	["RightUpperArm", "RightLowerArm", "UpperTorso02", 2.1, 0.049],
	["RightLowerArm", "RightHand", "RightUpperArm", 1.4, 0.042],
	["RightHand", "RightFingers", "RightLowerArm", 0.55, 0.035],
	["LeftUpperLeg", "LeftLowerLeg", "LowerTorso", 6.7, 0.068],
	["LeftLowerLeg", "LeftFoot", "LeftUpperLeg", 3.5, 0.051],
	["LeftFoot", "LeftToe", "LeftLowerLeg", 1.1, 0.033],
	["RightUpperLeg", "RightLowerLeg", "LowerTorso", 6.7, 0.068],
	["RightLowerLeg", "RightFoot", "RightUpperLeg", 3.5, 0.051],
	["RightFoot", "RightToe", "RightLowerLeg", 1.1, 0.033],
]

var parts: Dictionary = {}
var joints: Array[PinJoint3D] = []
var peak_error := 0.0
var _target: Dictionary
var _age := 100.0
var _lateral := Vector3.BACK

func _frame(points: Dictionary, link: Array) -> Transform3D:
	var start: Vector3 = points[link[0]]
	var end: Vector3 = points[link[1]]
	var y := start.direction_to(end)
	if y.is_zero_approx():
		y = Vector3.UP
	var z := _lateral.cross(y)
	if z.length_squared() < 0.0001:
		z = (Vector3.UP if absf(y.y) < 0.9 else Vector3.RIGHT).cross(y)
	z = z.normalized()
	return Transform3D(Basis(y.cross(z), y, z), (start + end) * 0.5)

func setup(points: Dictionary) -> void:
	if not parts.is_empty():
		reset_pose(points)
		return
	_lateral = (points.LeftUpperLeg - points.RightUpperLeg).normalized()
	for link in LINKS:
		var body := RigidBody3D.new()
		body.name = link[0]
		body.mass = link[3]
		body.can_sleep = false
		body.collision_layer = 2
		body.collision_mask = 1
		body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		body.linear_damp = 0
		body.angular_damp = 0
		# Active animation provides support against weight. Keep gravity for ground contact.
		body.gravity_scale = 1.0
		var length: float = points[link[0]].distance_to(points[link[1]])
		var capsule := CapsuleShape3D.new()
		capsule.radius = minf(link[4], maxf(length * 0.45, 0.014))
		capsule.height = maxf(length, capsule.radius * 2.0)
		var collider := CollisionShape3D.new()
		collider.shape = capsule
		body.add_child(collider)
		body.inertia = Vector3.ONE * body.mass * maxf(length * length / 10.0, 0.0025)
		add_child(body)
		body.global_transform = _frame(points, link)
		parts[link[0]] = body
		if link[2] != "":
			var joint := PinJoint3D.new()
			add_child(joint)
			joint.global_position = points[link[0]]
			joint.node_a = joint.get_path_to(parts[link[2]])
			joint.node_b = joint.get_path_to(body)
			joints.append(joint)
	reset_pose(points)

func reset_pose(points: Dictionary) -> void:
	_age = 100.0
	peak_error = 0.0
	_target = points.duplicate()
	_lateral = (points.LeftUpperLeg - points.RightUpperLeg).normalized()
	for link in LINKS:
		var body: RigidBody3D = parts[link[0]]
		body.global_transform = _frame(points, link)
		body.linear_velocity = Vector3.ZERO
		body.angular_velocity = Vector3.ZERO
		body.reset_physics_interpolation()

func hit(dir: Vector3, strength: float) -> void:
	var axis := dir.normalized()
	var scale_factor := clampf(strength, 0, 1.6)
	_age = 0.0
	peak_error = 0.0
	for key in ["LowerTorso", "UpperTorso02", "LeftLowerArm", "RightLowerArm"]:
		var body: RigidBody3D = parts[key]
		var impulse := axis * 1.18 + Vector3.UP * 0.32
		if key == "LowerTorso":
			impulse = axis * 1.45 + Vector3.DOWN * 1.75
		elif key == "UpperTorso02":
			impulse = axis * 2.2
		elif key == "RightLowerArm":
			impulse = axis * 0.8 + Vector3.UP * 0.32
		body.apply_central_impulse(impulse * body.mass * scale_factor)

func drive(points: Dictionary, dt: float) -> void:
	if dt <= 0:
		return
	_age += dt
	_lateral = (points.LeftUpperLeg - points.RightUpperLeg).normalized()
	for link in LINKS:
		var body: RigidBody3D = parts[link[0]]
		var goal := _frame(points, link)
		var previous: Vector3 = (_target[link[0]] + _target[link[1]]) * 0.5
		var velocity := ((goal.origin - previous) / dt).limit_length(5.0)
		# MotionRuntime TickBodyReaction gains. Metres, seconds, radians.
		var accel := (goal.origin - body.global_position) * 540.0 + (velocity - body.linear_velocity) * 36.0
		body.apply_central_force((accel.limit_length(150.0) + Vector3.UP * 9.8) * body.mass)
		var rot := goal.basis.get_rotation_quaternion() * body.global_basis.get_rotation_quaternion().inverse()
		if rot.w < 0:
			rot = -rot
		var angle := rot.get_angle()
		peak_error = maxf(peak_error, angle)
		var error := rot.get_axis() * angle if angle > 0.0001 else Vector3.ZERO
		var torque := (error * 360.0 - body.angular_velocity * 28.0).limit_length(700.0)
		body.apply_torque(torque * body.inertia.x)
	_target = points.duplicate()

func output() -> Dictionary:
	var pose := _target.duplicate()
	var weight := 0.76 * (1.0 - smoothstep(0.24, 0.58, _age))
	if weight <= 0:
		return pose
	# Reconstruct a connected chain; never expose constraint separation to skinning.
	for link in LINKS:
		var body: RigidBody3D = parts[link[0]]
		var start: Vector3 = _target[link[0]]
		var end: Vector3 = _target[link[1]]
		var axis := start.direction_to(end)
		var blend := weight
		if link[0].ends_with("Arm") or link[0].ends_with("Hand"):
			blend = minf(0.58 * (1.0 - smoothstep(0.075, 0.28, _age)), 0.209 / maxf(0.001, axis.angle_to(body.global_basis.y)))
		if link[2] == "":
			pose[link[0]] = start + (body.global_position - (start + end) * 0.5).limit_length(0.14) * weight
		elif link[0].ends_with("UpperLeg") or link[0].ends_with("UpperArm"):
			pose[link[0]] = pose[link[2]] + (start - _target[link[2]])
		var heading := axis.slerp(body.global_basis.y, blend)
		pose[link[1]] = pose[link[0]] + heading * start.distance_to(end)
	return pose
