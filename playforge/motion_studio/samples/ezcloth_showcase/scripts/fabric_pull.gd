extends RefCounted
const Deform = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")
## A narrow EzCloth strip drives the shader's radial pull samples. The shader
## samples `offsets` by rest-space radius (0..0.031 m); values are world-space
## displacement vectors in metres.

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const NODE_COUNT := Deform.Limits.PULL_NODES
const PATCH_RADIUS := 0.031
const HOLE_RADIUS := 0.0155
const BREAK_DISTANCE := 0.165
const MAX_PULL := 0.072
const SUBSTEP := 1.0 / 120.0
const RAIL_HALF_WIDTH := 0.001
const RELEASE_RATE := 18.0
const SETTLE_DISTANCE := 0.00035

var held := false
var active := false
var offsets := PackedVector3Array()
var contact_pins: Array = []

var _suit
var _material: ShaderMaterial
var _lace: ShaderMaterial
var _camera: Camera3D
var _cloth
var _rest_points := PackedVector3Array()
var _targets := PackedVector3Array()
var _press_world := Vector3.ZERO
var _screen_origin := Vector2.ZERO
var _plane_normal := Vector3.ZERO
var _pull_center := Vector3.ZERO
var _axis := Vector3.RIGHT
var _target_distance := 0.0
var _driver_distance := 0.0
var _pull_distance := 0.0
var _accumulator := 0.0
var _release_timer := 0.0

func setup(suit) -> void:
	_suit = suit
	_material = suit._material if suit != null else null
	_lace = suit.lace if suit != null else null
	_setup_solver()
	_reset_state()
	_upload()

func _setup_solver() -> bool:
	_cloth = Cloth.new()
	_rest_points.clear()
	_targets.clear()
	var weights := PackedFloat32Array()
	for row in NODE_COUNT:
		var radius := PATCH_RADIUS * float(row) / float(NODE_COUNT - 1)
		var anchored := row == 0 or row == NODE_COUNT - 1
		for rail in 2:
			_rest_points.append(Vector3(radius, (rail * 2.0 - 1.0) * RAIL_HALF_WIDTH, 0.0))
			weights.append(0.0 if anchored else 1.0)
	_targets = _rest_points.duplicate()
	var settings := {
		"targetFramerate": 120,
		"subSteps": 1,
		"gravity": {"z": 0.0},
		"damping": 0.18,
		"stiffness": 0.12,
		"standardStiffness": 0.24,
		"bendStiffness": 0.04,
		"enableStretch": true,
		"stretchStiffness": 0.72,
		"maxTravelCm": MAX_PULL * 100.0,
		"particleRadius": 0.0,
	}
	return _cloth.configure(_rest_points, Cloth.grid_indices(2, NODE_COUNT), weights, settings)

func reset() -> void:
	_reset_state()
	_upload()

func _reset_state() -> void:
	contact_pins = []
	held = false
	active = false
	_camera = null
	_target_distance = 0.0
	_driver_distance = 0.0
	_pull_distance = 0.0
	_accumulator = 0.0
	_release_timer = 0.0
	offsets.resize(NODE_COUNT)
	offsets.fill(Vector3.ZERO)
	_targets = _rest_points.duplicate()
	if _cloth:
		_cloth.step(_targets, Transform3D.IDENTITY, [], 0.0, true)

func press(camera: Camera3D, screen: Vector2, hit: Dictionary = {}) -> bool:
	if camera == null or _suit == null or not _suit.has_method("impact") or not _cloth or not _cloth.solver:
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
		if _pull_distance < SETTLE_DISTANCE and _release_timer > 0.10:
			_pull_distance = 0.0
			_driver_distance = 0.0
			_targets = _rest_points.duplicate()
			_cloth.step(_targets, Transform3D.IDENTITY, [], 0.0, true)
			offsets.fill(Vector3.ZERO)
			active = false
	_upload()

func _initialize_patch() -> void:
	_driver_distance = 0.0
	_targets = _rest_points.duplicate()
	_cloth.step(_targets, Transform3D.IDENTITY, [], 0.0, true)
	offsets.fill(Vector3.ZERO)

func _step(dt: float) -> void:
	if held:
		_driver_distance = _target_distance
	else:
		_driver_distance = move_toward(_driver_distance, 0.0, RELEASE_RATE * dt)
	for row in NODE_COUNT:
		var inner := row * 2
		var displacement := _axis * _driver_distance if row == 0 else Vector3.ZERO
		_targets[inner] = _rest_points[inner] + displacement
		_targets[inner + 1] = _rest_points[inner + 1] + displacement
	if not _cloth.step(_targets, Transform3D.IDENTITY, [], dt, false):
		return
	_pull_distance = 0.0
	for row in NODE_COUNT:
		var inner := row * 2
		var delta: Vector3 = ((_cloth.points[inner] - _rest_points[inner]) + (_cloth.points[inner + 1] - _rest_points[inner + 1])) * 0.5
		if not delta.is_finite():
			return
		offsets[row] = delta
		_pull_distance = maxf(_pull_distance, delta.length())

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
		Deform.pull(material, _pull_center, PATCH_RADIUS, MAX_PULL, offsets, active)
