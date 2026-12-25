extends RefCounted

# Reduced mass-normalized model of MotionRuntime's duel response, in metres.
# All coordinates are relative to the authoritative translation, never fed back to it.
const REST := Vector3.UP
const STEP := 1.0 / 120.0
const SWING_TIME := 0.285
var hips := REST
var lean := Vector3.ZERO
var feet: Array[Vector3] = [Vector3(-0.18, 0, 0.1), Vector3(0.18, 0, -0.1)]
var landed := 0
var phase := "Idle"
var distance := 0.0
var clearance := 0.0

var _hip_v := Vector3.ZERO
var _lean_v := Vector3.ZERO
var _foot_v := Vector3.ZERO
var _dir := Vector3.ZERO
var _strength := 0.0
var _age := 0.0
var _remainder := 0.0
var _swing := -1
var _start := Vector3.ZERO
var _goal := Vector3.ZERO
var _lifted := false

func reset() -> void:
	hips = REST
	lean = Vector3.ZERO
	feet[0] = Vector3(-0.18, 0, 0.1)
	feet[1] = Vector3(0.18, 0, -0.1)
	_hip_v = Vector3.ZERO
	_lean_v = Vector3.ZERO
	_foot_v = Vector3.ZERO
	_swing = -1
	_age = 0.0
	_remainder = 0.0
	_lifted = false
	phase = "Idle"
	distance = 0.0
	clearance = 0.0
	landed = 0

func hit(direction: Vector3, strength: float) -> void:
	reset()
	_dir = Vector3(direction.x, 0, direction.z).normalized()
	_strength = clampf(strength, 0.0, 1.6)
	if _dir.is_zero_approx() or _strength == 0.0:
		return
	phase = "Brace"
	_hip_v = (_dir * 2.2 + Vector3.DOWN * 1.55) * _strength
	_lean_v = _dir * 4.5 * _strength

func _ground(space: PhysicsDirectSpaceState3D, origin: Vector3, point: Vector3) -> Vector3:
	var p := origin + point
	var ray := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.38, p + Vector3.DOWN * 0.74, 1)
	var result := space.intersect_ray(ray)
	if result.is_empty() or result.normal.y < 0.7:
		return Vector3.INF
	return result.position - origin

func _plan(space: PhysicsDirectSpaceState3D, origin: Vector3) -> void:
	if _strength < 0.55:
		return
	var left := _ground(space, origin, feet[0])
	var right := _ground(space, origin, feet[1])
	if not left.is_finite() or not right.is_finite():
		return
	var side := 1 if (right - left).dot(_dir) > 0 else 0
	_start = right if side == 1 else left
	var lead := (_start - hips).dot(_dir)
	var stride := clampf(0.39 - lead, 0.16, 0.32)
	_goal = _ground(space, origin, _start + _dir * stride)
	if not _goal.is_finite() or absf(_goal.y - _start.y) > 0.22:
		return
	_swing = side
	feet[0] = left
	feet[1] = right
	_foot_v = _dir * 0.9 + Vector3.UP * 1.9
	phase = "Lift"

func tick(dt: float, space: PhysicsDirectSpaceState3D, origin: Vector3) -> void:
	if phase == "Idle":
		return
	_remainder += dt
	while _remainder + 1e-8 >= STEP:
		_remainder -= STEP
		if _age == 0.0:
			_plan(space, origin)
		_age += STEP
		if _swing >= 0:
			_leg(space, origin)
		elif _age > 0.20:
			phase = "Recover"
		var load_factor := smoothstep(0.0, 0.13, _age) * (1.0 - smoothstep(0.2, 0.56, _age))
		var support := (feet[0] + feet[1]) * 0.5
		var target := REST + (_dir * 0.09 + Vector3.DOWN * 0.078) * load_factor * _strength
		target += Vector3(support.x, 0, support.z) * 0.6
		_hip_v += ((target - hips) * 540.0 - _hip_v * 36.0) * STEP
		hips += _hip_v * STEP
		# The torso first gives way, then counters the moving pelvis.
		var brace := _dir * (0.1 * load_factor - 0.075 * smoothstep(0.16, 0.3, _age) * (1.0 - smoothstep(0.3, 0.5, _age)))
		_lean_v += ((brace * _strength - lean) * 175.0 - _lean_v * 18.0) * STEP
		lean += _lean_v * STEP
		if _age >= 0.95:
			phase = "Idle"
			hips = REST
			lean = Vector3.ZERO
			if _swing >= 0:
				feet[_swing] = _start
			break

func _leg(space: PhysicsDirectSpaceState3D, origin: Vector3) -> void:
	var t := minf(_age / SWING_TIME, 1.0)
	var p := feet[_swing]
	var ground := _ground(space, origin, p)
	var target := _start.lerp(_goal, smoothstep(0.0, 0.8, t))
	if _age >= 0.48:
		phase = "Recover"
		var back := smoothstep(0.48, 0.76, _age)
		target = _goal.lerp(_start, back) + Vector3.UP * 0.095 * sin(PI * back)
	elif landed == 1:
		feet[_swing] = _goal
		return
	else:
		target.y += 0.21 * sin(PI * t)
		if _lifted:
			phase = "Swing"
	var drive := (target - p) * 1050.0 - _foot_v * 48.0
	if phase != "Recover":
		drive.y -= 78.0 * smoothstep(0.65, 1.0, t)
	_foot_v += (drive.limit_length(165.0) + Vector3.DOWN * 9.8) * STEP
	p += _foot_v * STEP
	if ground.is_finite():
		var gap := p.y - ground.y
		var travel := (p - _start).dot(_dir)
		clearance = maxf(clearance, gap)
		if gap > 0.05 and _foot_v.y > 0:
			_lifted = true
		if phase != "Recover" and _lifted and gap <= 0.025 and _foot_v.y <= 0 and travel > 0.07 and t > 0.5:
			landed = 1
			distance = travel
			phase = "Plant"
			_goal = Vector3(p.x, ground.y, p.z)
			p = _goal
			_foot_v = Vector3.ZERO
		if p.y < ground.y:
			p.y = ground.y
			_foot_v.y = maxf(0, _foot_v.y)
	feet[_swing] = p
