extends RefCounted

# Small GDScript fallback for the web build's chest patches. Positions are metres,
# matching runtime/cloth.gd. It intentionally implements the light Phase-P path
# used by chest_dynamics.gd rather than the native solver's full feature set.

var acceleration := Vector3.ZERO
var points := PackedVector3Array()
var triangles := PackedInt32Array()
var settings: Dictionary = {}
var _weights := PackedFloat32Array()
var _travel := PackedFloat32Array()
var _previous := PackedVector3Array()
var _edges: Array[Vector3i] = []
var _edge_lengths := PackedFloat32Array()
var _elapsed := 0.0
var _pending_reset := true
var _last_origin := Vector3.ZERO
var _last_basis := Basis.IDENTITY

static func grid_indices(columns: int, rows: int) -> PackedInt32Array:
	var result := PackedInt32Array()
	if columns < 2 or rows < 2:
		return result
	for y in rows - 1:
		for x in columns - 1:
			var k := y * columns + x
			result.append_array([k, k + 1, k + columns, k + 1, k + columns + 1, k + columns])
	return result

func configure(vertices: PackedVector3Array, indices: PackedInt32Array,
		weights: PackedFloat32Array, cloth: Dictionary) -> bool:
	if vertices.size() < 3 or weights.size() != vertices.size() or indices.is_empty() or indices.size() % 3 != 0:
		return false
	var max_travel := maxf(0.0, float(cloth.get("maxTravelCm", 45.0))) * 0.01
	var fixed_alpha := float(cloth.get("fixedVertexAlpha", 10.0)) / 255.0
	for i in vertices.size():
		if not vertices[i].is_finite() or not is_finite(weights[i]) or weights[i] < 0.0 or weights[i] > 1.0:
			return false
	for index in indices:
		if index < 0 or index >= vertices.size():
			return false
	settings = cloth.duplicate(true)
	# Both patches share the same rest array. Keep simulation state private.
	points = vertices.duplicate()
	_previous = vertices.duplicate()
	triangles = indices
	_weights = weights.duplicate()
	_travel.resize(vertices.size())
	_edges.clear()
	_edge_lengths.clear()
	var seen := {}
	for i in range(0, indices.size(), 3):
		var tri := [indices[i], indices[i + 1], indices[i + 2]]
		for j in 3:
			var a: int = tri[j]
			var b: int = tri[(j + 1) % 3]
			var lo := mini(a, b)
			var hi := maxi(a, b)
			var key := lo * vertices.size() + hi
			if not seen.has(key):
				seen[key] = true
				_edges.append(Vector3i(lo, hi, 0))
				_edge_lengths.append(vertices[lo].distance_to(vertices[hi]))
	for i in vertices.size():
		var range_m := weights[i] * max_travel
		if weights[i] <= fixed_alpha or range_m <= 0.0:
			_weights[i] = 0.0
			_travel[i] = 0.0
		else:
			_travel[i] = range_m
	acceleration = _read_acceleration(settings)
	_elapsed = 0.0
	_pending_reset = true
	return not _edges.is_empty()

func _read_acceleration(cloth: Dictionary) -> Vector3:
	var gravity: Dictionary = cloth.get("gravity", {"z": -350.0})
	var external: Dictionary = cloth.get("simpleExternalForce", {})
	var fps := float(cloth.get("targetFramerate", 60.0))
	# Runtime cloth maps solver X/Z/Y centimetre keys to Godot X/Y/Z metres.
	return Vector3(float(gravity.get("x", 0.0)) + float(external.get("x", 0.0)) * fps,
		float(gravity.get("z", 0.0)) + float(external.get("z", 0.0)) * fps,
		float(gravity.get("y", 0.0)) + float(external.get("y", 0.0)) * fps) * 0.01

func update_settings(cloth: Dictionary) -> bool:
	if points.is_empty():
		return false
	settings = cloth.duplicate(true)
	acceleration = _read_acceleration(settings)
	return true

func step(targets: PackedVector3Array, frame: Transform3D, shapes: Array, dt: float, reset: bool) -> bool:
	if points.is_empty() or targets.size() != points.size() or not is_finite(dt) or dt < 0.0:
		return false
	for p in targets:
		if not p.is_finite():
			return false
	var rate := clampf(float(settings.get("targetFramerate", 60.0)), 1.0, 240.0)
	var tick := 1.0 / rate
	var fixed := bool(settings.get("useFixedTimeStep", true))
	reset = reset or _pending_reset or dt == 0.0
	if reset:
		_elapsed = 0.0
	else:
		_elapsed = minf(_elapsed + dt, tick * clampi(int(settings.get("subSteps", 3)), 1, 16))
	if not reset and fixed and _elapsed + 1e-8 < tick:
		return true
	while true:
		var delta := tick if fixed or reset else maxf(_elapsed, 1e-6)
		_simulate(targets, frame, shapes, delta, reset)
		_pending_reset = false
		_elapsed = maxf(0.0, _elapsed - delta)
		if not fixed or _elapsed + 1e-8 < tick:
			break
		reset = false
	return true

func _simulate(targets: PackedVector3Array, frame: Transform3D, shapes: Array, dt: float, reset: bool) -> void:
	var count := points.size()
	var origin_shift := frame.origin - _last_origin
	var rotation_delta := frame.basis * _last_basis.transposed()
	var damping := clampf(float(settings.get("damping", 0.0)), 0.0, 1.0)
	var retain := pow(1.0 - damping, dt * float(settings.get("targetFramerate", 60.0)))
	var pull := clampf(float(settings.get("stiffness", 0.016)), 0.0, 1.0)
	var attraction := 1.0 - pow(1.0 - pull, dt * float(settings.get("targetFramerate", 60.0)))
	var location_follow := clampf(float(settings.get("worldDampingLocation", 0.3)), 0.0, 1.0)
	var rotation_follow := clampf(float(settings.get("worldDampingRotation", 0.2)), 0.0, 1.0)
	for i in count:
		var target := targets[i]
		if reset or _weights[i] <= 0.0:
			points[i] = target
			_previous[i] = target
			continue
		var velocity := (points[i] - _previous[i]) * retain
		var relative := points[i] - _last_origin
		points[i] += origin_shift * location_follow + (rotation_delta * relative - relative) * rotation_follow
		var inverse := 1.0 - _weights[i]
		var target_gain := attraction + (1.0 - attraction) * inverse * inverse
		points[i] += (target - points[i]) * target_gain
		_previous[i] = points[i] - velocity - (target - points[i]) * target_gain
	if not reset:
		var step_count := clampi(int(settings.get("subSteps", 1)), 1, 16)
		var sub_dt := dt / float(step_count)
		for _substep in step_count:
			for i in count:
				if _weights[i] > 0.0:
					var velocity := points[i] - _previous[i]
					_previous[i] = points[i]
					points[i] += velocity + acceleration * sub_dt * sub_dt
			for edge_index in _edges.size():
				var edge := _edges[edge_index]
				var a := edge.x
				var b := edge.y
				var wa := _weights[a]
				var wb := _weights[b]
				if wa + wb <= 0.0:
					continue
				var delta := points[b] - points[a]
				var length := delta.length()
				if length <= 1e-8:
					continue
				var stiffness := clampf(float(settings.get("standardStiffness", 0.98)), 0.005, 1.0)
				var alpha := ((1.0 - stiffness) / stiffness) * 0.025 / (sub_dt * sub_dt)
				var correction := (length - _edge_lengths[edge_index]) / (length * (wa + wb + alpha))
				if wa > 0.0:
					points[a] += delta * correction * wa
				if wb > 0.0:
					points[b] -= delta * correction * wb
			_enforce_travel(targets)
		_enforce_capsules(targets, shapes)
	_last_origin = frame.origin
	_last_basis = frame.basis

func _enforce_travel(targets: PackedVector3Array) -> void:
	for i in points.size():
		var limit := _travel[i]
		if limit <= 0.0:
			points[i] = targets[i]
			_previous[i] = targets[i]
			continue
		var offset := points[i] - targets[i]
		if offset.length_squared() > limit * limit:
			var bounded := targets[i] + offset.normalized() * limit
			var velocity := points[i] - _previous[i]
			var diff := points[i] - bounded
			var sq := diff.length_squared()
			if sq > 1e-8 and velocity.dot(diff) > 0.0:
				velocity -= diff * (velocity.dot(diff) / sq)
			points[i] = bounded
			_previous[i] = bounded - velocity

func _enforce_capsules(targets: PackedVector3Array, shapes: Array) -> void:
	for shape in shapes:
		if shape.size() < 4:
			continue
		var a: Vector3 = shape[0]
		var b: Vector3 = shape[1]
		var ra := maxf(0.0, float(shape[2]))
		var rb := maxf(0.0, float(shape[3]))
		var axis := b - a
		var axis_sq := axis.length_squared()
		for i in points.size():
			if _weights[i] <= 0.0:
				continue
			var t := clampf((targets[i] - a).dot(axis) / axis_sq, 0.0, 1.0) if axis_sq > 1e-8 else 0.0
			var center := a.lerp(b, t)
			var radius := lerpf(ra, rb, t)
			var separation := points[i] - center
			var distance := separation.length()
			if distance < radius and distance > 1e-8:
				points[i] += separation * ((radius - distance) / distance)
				_enforce_travel(targets)
