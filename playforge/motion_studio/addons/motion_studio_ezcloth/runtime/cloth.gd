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
	if not ClassDB.class_exists("EzClothSolver") and FileAccess.file_exists(LIBRARY):
		GDExtensionManager.load_extension(LIBRARY)
	return ClassDB.class_exists("EzClothSolver")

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
	var native_settings := cloth.duplicate(true)
	var next: RefCounted = ClassDB.instantiate("EzClothSolver")
	if not next.configure(vertices, indices, weights, native_settings):
		return false
	solver = next
	settings = native_settings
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
	var native_settings := cloth.duplicate(true)
	if not solver.update_settings(native_settings):
		return false
	settings = native_settings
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

# --- LayeredSpring 네이티브 래퍼 API ---

# 외곽 천 입자들을 내곽 참조 삼각형 메시(미터 단위)의 최근접점에 자동 바인딩한다.
func bind_layered_external(inner_rest: PackedVector3Array, inner_triangles: PackedInt32Array, options: Dictionary = {}) -> int:
	if not solver or not solver.has_method("bind_layered_external"):
		return 0
	return int(solver.bind_layered_external(inner_rest, inner_triangles, options))

# 수동 직렬화된 외부 LayeredSpring 링크 배열을 주입한다 (stride = 12).
func set_layered_external_links(links: PackedFloat32Array) -> bool:
	if not solver or not solver.has_method("set_layered_external_links"):
		return false
	return bool(solver.set_layered_external_links(links))

# 수동 직렬화된 내부 LayeredSpring 링크 배열을 주입한다 (stride = 13).
func set_layered_internal_links(links: PackedFloat32Array) -> bool:
	if not solver or not solver.has_method("set_layered_internal_links"):
		return false
	return bool(solver.set_layered_internal_links(links))

# 매 프레임 라이브 내곽 참조 정점 좌표를 갱신한다.
func update_layered_reference(inner_positions: PackedVector3Array) -> bool:
	if not solver or not solver.has_method("update_layered_reference"):
		return false
	return bool(solver.update_layered_reference(inner_positions))

# 등록된 모든 LayeredSpring 링크와 참조 정점을 제거한다.
func clear_layered_links() -> void:
	if solver and solver.has_method("clear_layered_links"):
		solver.clear_layered_links()

# 직전 스텝의 LayeredSpring 통계(링크 수, 역전 수, 최소 간격, solve_ns)를 조회한다.
func read_layered_stats() -> Dictionary:
	if not solver or not solver.has_method("read_layered_stats"):
		return {}
	return solver.read_layered_stats()

# 활성 스프링(standard/stretch/bend/distance/layered) 개수를 조회한다.
func read_spring_counts() -> Dictionary:
	if not solver or not solver.has_method("read_spring_counts"):
		return {}
	return solver.read_spring_counts()

# 직전 네이티브 advance() 호출의 수행 시간(ns)을 조회한다.
func read_last_advance_ns() -> int:
	if not solver or not solver.has_method("read_last_advance_ns"):
		return 0
	return int(solver.read_last_advance_ns())
