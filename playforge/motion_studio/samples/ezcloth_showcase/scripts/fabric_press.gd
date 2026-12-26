extends RefCounted
const Deform = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")
## Damped contact on the posed suit. Keep one ray picker for the whole stroke.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const STEP := 1.0/120.0
const DEPTH := 0.0384
var held := false
var depth := 0.0
var center := Vector3.ZERO
var contact_pins: Array = []
var displacement: Vector3:
	get: return _axis * depth
var _target := Vector3.ZERO
# One free depth sample in contact-local space. The two rim vertices are fixed.
const REST := [Vector3.ZERO, Vector3.RIGHT * 0.03, Vector3.UP * 0.03]
var _rest := PackedVector3Array(REST)
var _patch := Cloth.new()
var _impulse := false
var _restart := true
var _suit
var _touching := false
var _active := false
var _time := 0.0
var _axis := Vector3.ZERO

func setup(suit) -> void:
	_suit=suit

func press(camera:Camera3D,p:Vector2) -> void:
	held=true
	_suit.cancel_preview()
	move(camera,p)
	if _touching:
		# A tap may begin and end between two simulation ticks.
		_impulse=true

func move(camera:Camera3D,p:Vector2) -> void:
	if not held: return
	var hit:Dictionary=_suit.impact(camera,p,true)
	_touching=not hit.is_empty()
	if not _touching: return
	contact_pins = hit.get("pins", [])
	_target=hit.rest
	_axis=camera.project_ray_normal(p).normalized()
	if not _active or center.distance_squared_to(_target)>0.0121:
		center=_target
		depth=0.0
		_restart=true
		_impulse=false
	_active=true

func release() -> void:
	if held: _suit.cancel_preview()
	held=false
	_touching=false

func reset() -> void:
	release()
	contact_pins = []
	_active=false
	depth=0.0
	_time=0.0
	_restart=true
	_impulse=false
	_upload()

func _prepare() -> bool:
	if not _patch.solver and not _patch.configure(_rest, PackedInt32Array([0,1,2]),
			PackedFloat32Array([1,0,0]), {
				"enableStandard":false, "enableBend":false, "enableStretch":false,
				"enableReferencePose":false, "simulationMethod":1,
				"targetFramerate":120, "subSteps":1, "particleMass":1.0,
				"stiffness":0.0, "damping":0.084, "gravity":{"z":0}
			}): return false
	_patch.solver.clear_dynamic_attachments()
	_restart = false
	return _patch.step(_rest, Transform3D.IDENTITY, [], 0, true)

func advance(dt:float) -> void:
	if not _active or dt <= 0: return
	if _restart and not _prepare():
		push_error("EzCloth press initialization failed")
		reset()
		return
	_time+=minf(dt,0.1)
	while _time>=STEP:
		_time-=STEP
		center=center.lerp(_target,1.0-exp(-54.0*STEP))
		# The native attachment drives both push-in and elastic return.
		var goal := Vector3.BACK * DEPTH if _touching else Vector3.ZERO
		var strength := 0.40 if _touching else 0.1054
		if not _patch.solver.set_dynamic_attachment(0,goal,strength):
			push_error("EzCloth press attachment rejected")
			reset()
			return
		if _impulse:
			_patch.solver.apply_local_force(0,Vector3.BACK * (1.08 / STEP))
			_impulse=false
		var previous := depth
		if not _patch.step(_rest,Transform3D.IDENTITY,[],STEP,false):
			push_error("EzCloth press step failed")
			reset()
			return
		depth = _patch.points[0].z
		if not _touching and absf(depth)<0.00008 and absf(depth-previous)<0.002*STEP:
			depth=0.0
			_active=false
			_restart=true
			_time=0.0
			break
	_upload()

func _upload() -> void:
	# 쇼군 다중 메시(suit.materials)와 복부 레이어에 눌림 변형을 일괄 전파한다.
	var targets: Array = _suit.materials.duplicate() if (_suit != null and not _suit.materials.is_empty()) else [_suit._material, _suit.lace]
	if _suit != null and _suit.abdomen != null and _suit.abdomen.material != null:
		targets.append(_suit.abdomen.material)
	for mat in targets:
		if mat:
			Deform.press(mat, center, _axis * depth)
