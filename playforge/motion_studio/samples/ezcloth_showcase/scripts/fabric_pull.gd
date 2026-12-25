extends RefCounted
## A small, radial PBD pull patch. The shader samples `offsets` by rest-space
## radius (0..0.031 m); values are world-space displacement vectors in metres.

const NODE_COUNT := 9
const PATCH_RADIUS := 0.031
const HOLE_RADIUS := 0.0155
const BREAK_DISTANCE := 0.165
const MAX_PULL := 0.072
const SUBSTEP := 1.0 / 120.0
const SOLVER_ITERATIONS := 8

var held := false
var active := false
var offsets := PackedVector3Array()
var contact_pins: Array = []

var _suit
var _material: ShaderMaterial
var _lace: ShaderMaterial
var _camera: Camera3D
var _press_world := Vector3.ZERO
var _screen_origin := Vector2.ZERO
var _plane_normal := Vector3.ZERO
var _pull_center := Vector3.ZERO
var _axis := Vector3.RIGHT
var _node_positions := PackedVector3Array()
var _node_velocities := PackedVector3Array()
var _target_distance := 0.0
var _pull_distance := 0.0
var _accumulator := 0.0
var _release_timer := 0.0

func setup(suit) -> void:
	_suit = suit
	_material = suit._material if suit != null else null
	_lace = suit.lace if suit != null else null
	_reset_state()
	_upload()

func reset() -> void:
	_reset_state()
	_upload()

func _reset_state() -> void:
	contact_pins = []
	held = false
	active = false
	_camera = null
	_target_distance = 0.0
	_pull_distance = 0.0
	_accumulator = 0.0
	_release_timer = 0.0
	offsets.resize(NODE_COUNT)
	offsets.fill(Vector3.ZERO)
	_node_positions.resize(NODE_COUNT)
	_node_velocities.resize(NODE_COUNT)
	_node_positions.fill(Vector3.ZERO)
	_node_velocities.fill(Vector3.ZERO)

func press(camera: Camera3D, screen: Vector2, hit: Dictionary = {}) -> bool:
	if camera == null or _suit == null or not _suit.has_method("impact"):
		return false
	if hit.is_empty(): hit = _suit.impact(camera, screen)
	if hit.is_empty() or not hit.has("world") or not hit.has("rest"):
		return false
	# 단단한 갑옷 부위는 고무줄처럼 늘어나지 않도록 당기기를 차단한다.
	if bool(hit.get("armor", false)):
		return false
	_camera = camera
	_press_world = hit.world
	_screen_origin = screen
	_pull_center = hit.rest
	contact_pins = hit.get("pins", [])
	_plane_normal = camera.global_transform.basis.z.normalized()
	if _plane_normal.is_zero_approx():
		_plane_normal = Vector3.FORWARD
	_axis = camera.global_transform.basis.x.normalized()
	if _axis.is_zero_approx():
		_axis = Vector3.RIGHT
	_initialize_patch()
	held = true
	active = true
	_target_distance = 0.0
	_pull_distance = 0.0
	_accumulator = 0.0
	_release_timer = 0.0
	_upload()
	return true

func move(screen: Vector2) -> void:
	if not held or _camera == null:
		return
	var point: Variant = _screen_plane_point(_camera, screen)
	if point == null:
		return
	var origin:Variant=_screen_plane_point(_camera,_screen_origin)
	if origin==null: return
	var lateral:Vector3=point-origin
	var distance:=lateral.length()
	if distance>=BREAK_DISTANCE:
		_suit.puncture(_pull_center,HOLE_RADIUS)
		release()
		return
	# Keep some travel in the last part of the stroke, right up to rupture.
	var fraction:=distance/BREAK_DISTANCE
	_target_distance=MAX_PULL*fraction*lerpf(0.53,1.0,fraction)
	if distance>0.00001:
		_axis=(lateral.normalized()+_plane_normal*0.85).normalized()

func release() -> void:
	if not held:
		return
	held = false
	_release_timer = 0.0

func advance(dt: float) -> void:
	if not active or dt <= 0.0:
		return
	_accumulator = minf(_accumulator + dt, 0.1)
	while _accumulator >= SUBSTEP:
		_step(SUBSTEP)
		_accumulator -= SUBSTEP
	if not held:
		_release_timer += dt
		if _pull_distance < 0.00035 and _release_timer > 0.10:
			_pull_distance = 0.0
			_node_positions.fill(Vector3.ZERO)
			_node_velocities.fill(Vector3.ZERO)
			offsets.fill(Vector3.ZERO)
			active = false
	_upload()

func _initialize_patch() -> void:
	_node_positions.fill(Vector3.ZERO)
	_node_velocities.fill(Vector3.ZERO)
	offsets.fill(Vector3.ZERO)

func _step(dt: float) -> void:
	# Solve the displacement of concentric rings relative to their rest
	# positions. The outside rim stays fixed even when the grab changes direction.
	var old := _node_positions.duplicate()
	for i in NODE_COUNT - 1:
		_node_velocities[i] *= exp(-16.0 * dt)
		_node_positions[i] += _node_velocities[i] * dt
	if held:
		_node_positions[0] = _axis * _target_distance
	for iteration in SOLVER_ITERATIONS:
		for i in NODE_COUNT - 1:
			var delta := (_node_positions[i + 1] - _node_positions[i]) * 0.38
			if i > 0 or not held: _node_positions[i] += delta
			if i < NODE_COUNT - 2: _node_positions[i + 1] -= delta
	_pull_distance = 0.0
	for i in NODE_COUNT - 1:
		_node_velocities[i] = ((_node_positions[i] - old[i]) / dt).limit_length(1.5)
		offsets[i] = _node_positions[i]
		_pull_distance = maxf(_pull_distance, offsets[i].length())

func _screen_plane_point(camera: Camera3D, screen: Vector2):
	var ray_origin := camera.project_ray_origin(screen)
	var ray_direction := camera.project_ray_normal(screen).normalized()
	var denominator := ray_direction.dot(_plane_normal)
	if absf(denominator) < 0.00001:
		return null
	var distance := (_press_world - ray_origin).dot(_plane_normal) / denominator
	if distance < 0.0:
		return null
	return ray_origin + ray_direction * distance

func _upload() -> void:
	# 쇼군 다중 메시(suit.materials)와 기존 이브/타키(_material, lace) 모두에 당김 변형을 전파한다.
	var targets: Array = _suit.materials if (_suit != null and not _suit.materials.is_empty()) else [_material, _lace]
	for material in targets:
		if material == null:
			continue
		material.set_shader_parameter("pull_center", _pull_center)
		material.set_shader_parameter("pull_radius",PATCH_RADIUS)
		material.set_shader_parameter("pull_limit",MAX_PULL)
		material.set_shader_parameter("pull_offsets", offsets)
		material.set_shader_parameter("pull_active", active)
