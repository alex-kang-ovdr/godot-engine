extends RefCounted

const Binding = preload("binding.gd")
const LIBRARY := "res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension"
var solver: RefCounted
var settings: Dictionary
var acceleration := Vector3.ZERO
var points := PackedVector3Array()
var triangles := PackedInt32Array()
var _elapsed := 0.0
var _pending_reset := true

static func available() -> bool:
	if not ClassDB.class_exists("EzClothPhaseP") and FileAccess.file_exists(LIBRARY):
		GDExtensionManager.load_extension(LIBRARY)
	return ClassDB.class_exists("EzClothPhaseP")

static func grid_indices(columns: int, rows: int) -> PackedInt32Array:
	var result := PackedInt32Array()
	for y in rows - 1:
		for x in columns - 1:
			var k := y * columns + x
			result.append_array([k, k+1, k+columns, k+1, k+columns+1, k+columns])
	return result

static func _vector(value: Dictionary) -> Vector3:
	return Vector3(value.get("x", 0), value.get("z", 0), value.get("y", 0)) * 0.01

func configure(vertices: PackedVector3Array, indices: PackedInt32Array,
		weights: PackedFloat32Array, cloth: Dictionary) -> bool:
	if not available():
		return false
	var next: RefCounted = ClassDB.instantiate("EzClothPhaseP")
	if not next.configure(vertices, indices, weights, cloth):
		return false
	solver = next
	settings = cloth.duplicate(true)
	points = vertices
	triangles = indices
	acceleration = _vector(settings.get("gravity", {"z": -350.0}))
	acceleration += _vector(settings.get("simpleExternalForce", {})) * settings.get("targetFramerate", 60)
	_elapsed = 0.0
	_pending_reset = true
	return true

func update_settings(cloth: Dictionary) -> bool:
	if not solver or not solver.has_method("update_settings"):
		return false
	if not solver.update_settings(cloth):
		return false
	settings = cloth.duplicate(true)
	acceleration = _vector(settings.get("gravity", {"z": -350.0}))
	acceleration += _vector(settings.get("simpleExternalForce", {})) * settings.get("targetFramerate", 60)
	return true

# Inputs are world-space metres. Each capsule has two centres and two radii.
func step(targets: PackedVector3Array, frame: Transform3D, shapes: Array, dt: float, reset: bool) -> bool:
	if not solver or targets.size() != points.size() or not is_finite(dt) or dt < 0:
		return false
	var caps := PackedVector4Array()
	for shape in shapes:
		var a: Vector3 = shape[0]
		var b: Vector3 = shape[1]
		caps.append(Vector4(a.x, a.y, a.z, shape[2]))
		caps.append(Vector4(b.x, b.y, b.z, shape[3]))
	var tick := 1.0 / clampf(settings.get("targetFramerate", 60), 1.0, 240.0)
	var fixed: bool = settings.get("useFixedTimeStep", true)
	reset = reset or _pending_reset or dt == 0.0
	if reset:
		_elapsed = 0.0
	else:
		_elapsed = minf(_elapsed + dt, tick * clampi(settings.get("subSteps", 3), 1, 16))
	if not reset and fixed and _elapsed + 1e-8 < tick:
		return true
	while true:
		var delta := tick if fixed or reset else _elapsed
		var next: PackedVector3Array = solver.advance(targets, caps, frame, acceleration, delta, reset)
		if next.is_empty():
			_pending_reset = true
			return false
		points = next
		_pending_reset = false
		_elapsed = maxf(0.0, _elapsed - delta)
		if not fixed or _elapsed + 1e-8 < tick:
			break
	return true
