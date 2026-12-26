extends RefCounted
const Deform = preload("res://addons/playforge_material_deform/runtime/deform_binder.gd")
## Damped contact on the posed suit. Keep one ray picker for the whole stroke.
const STEP := 1.0/120.0
const DEPTH := 0.0384
var held := false
var depth := 0.0
var center := Vector3.ZERO
var contact_pins: Array = []
var displacement: Vector3:
	get: return _axis * depth
var _target := Vector3.ZERO
var _velocity := 0.0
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
		_velocity=1.176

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
		_velocity=0.0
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
	_velocity=0.0
	_upload()

func advance(dt:float) -> void:
	if not _active: return
	_time+=minf(dt,0.1)
	while _time>=STEP:
		_time-=STEP
		center=center.lerp(_target,1.0-exp(-54.0*STEP))
		var goal:=DEPTH if _touching else 0.0
		_velocity+=((goal-depth)*780.0-_velocity*(36.0 if _touching else 16.0))*STEP
		depth=clampf(depth+_velocity*STEP,-DEPTH*0.5,DEPTH*1.25)
	if not _touching and absf(depth)<0.00008 and absf(_velocity)<0.002:
		depth=0.0
		_velocity=0.0
		_active=false
	_upload()

func _upload() -> void:
	# 쇼군 다중 메시(suit.materials)와 복부 레이어에 눌림 변형을 일괄 전파한다.
	var targets: Array = _suit.materials.duplicate() if (_suit != null and not _suit.materials.is_empty()) else [_suit._material, _suit.lace]
	if _suit != null and _suit.abdomen != null and _suit.abdomen.material != null:
		targets.append(_suit.abdomen.material)
	for mat in targets:
		if mat:
			Deform.press(mat, center, _axis * depth)
