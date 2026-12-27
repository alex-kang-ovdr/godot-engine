extends RefCounted

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const ViewerProfile = preload("res://scripts/ezcloth_profiles/viewers.gd")
const SIZE := ViewerProfile.CHEST38.size
const PINS := ViewerProfile.CHEST38.pins
const CENTERS := ViewerProfile.CHEST38.centers
const STRETCH_MODE := ViewerProfile.CHEST38.stretch_mode
const SLACK := ViewerProfile.CHEST38.slack

var counts: Dictionary = {}
var bone_us := 0
var cloth_us := 0
var _bones: RefCounted
var _cloth: RefCounted
var _roots := PackedVector3Array()
var _rest := PackedVector3Array()
var _blend := PackedFloat32Array()
var drivers := PackedVector3Array()
var _poses: Array[Transform3D] = []
var _capsules := PackedVector4Array()

func setup(roots: PackedVector3Array, tips: PackedVector3Array, triangles: PackedInt32Array, mode: int, stiffness := ViewerProfile.CHEST38.stiffness, slack := SLACK) -> bool:
	if roots.size() != SIZE or tips.size() != SIZE + PINS or mode < 0 or mode > STRETCH_MODE:
		return false
	if not Cloth.available() or not ClassDB.class_exists("EzClothBoneSolver"):
		return false
	var arms := PackedVector3Array()
	for id in CENTERS:
		arms.append(tips[id]-roots[id])
	# All 38 tips move. Only the 40 perimeter samples follow the torso rigidly.
	var weights := PackedFloat32Array()
	weights.resize(tips.size())
	for i in SIZE: weights[i] = 1.0
	var use_stretch := mode == STRETCH_MODE and stiffness>0.0
	var use_volume := mode == 2 or mode == STRETCH_MODE
	var ids := PackedInt32Array()
	var offsets := PackedVector3Array()
	_blend.resize(SIZE)
	for i in SIZE:
		var side := 0 if i<19 else 1
		ids.append(side)
		offsets.append(tips[i]-roots[CENTERS[side]])
		_blend[i] = 1.0 if i%19==0 else (0.65 if i%19<=6 else 0.25)
	var bones: RefCounted = ClassDB.instantiate("EzClothBoneSolver")
	var bone_settings: Dictionary = ViewerProfile.CHEST38.bone_settings.duplicate(true)
	if not bones.configure(PackedInt32Array([-1,-1]), arms, bone_settings) or not bones.bind_surface(ids, offsets):
		return false
	var cloth: RefCounted
	var active := {"stretch": 0, "standard": 0, "reference_pose": 0, "distance": 0, "volume": 0}
	if mode != 0:
		var settings: Dictionary = ViewerProfile.CHEST38.cloth_settings.duplicate(true)
		settings.enableStretch = use_stretch
		settings.stretchStiffness = stiffness
		settings.allowedStretch = slack
		settings.enableReferencePose = mode != 3
		if use_volume:
			settings.merge(ViewerProfile.CHEST38.volume_settings, true)
		var patch := Cloth.new()
		if not patch.configure(tips, triangles, weights, settings):
			return false
		cloth = patch.solver
		active = cloth.read_spring_counts()
		active.volume = cloth.get_soft_body_stats().regions
		if active.standard <= 0 or (active.reference_pose > 0) != (mode != 3) or active.volume != (2 if use_volume else 0) or (active.stretch > 0) != use_stretch:
			return false
	active.reference = active.reference_pose
	active.bones = CENTERS.size()
	active.moving_particles = SIZE
	active.pins = PINS
	_rest = tips
	counts = active
	_bones = bones
	_cloth = cloth
	_roots = roots
	_poses.resize(CENTERS.size())
	bone_us = 0
	cloth_us = 0
	return true

func push(index: int, force: Vector3) -> bool:
	var slot := CENTERS.find(index)
	return _bones != null and slot >= 0 and _bones.apply_local_force(slot, force)

func stats() -> Dictionary:
	return _cloth.get_soft_body_stats() if _cloth else {"regions": 0, "volumeError": 0.0}

func step(frame: Transform3D, dt: float, reset: bool) -> PackedVector3Array:
	var start := Time.get_ticks_usec()
	for i in CENTERS.size():
		_poses[i] = Transform3D(frame.basis, frame * _roots[CENTERS[i]])
	if _bones.advance(_poses, Vector3.ZERO, dt, reset).size() != CENTERS.size():
		return PackedVector3Array()
	# Fade the two centre poses toward the rigid rim. No D1/D2 joint integration.
	drivers = frame * _rest
	var targets: PackedVector3Array = _bones.surface_targets()
	for i in SIZE: drivers[i] = drivers[i].lerp(targets[i],_blend[i])
	bone_us = Time.get_ticks_usec() - start
	if not _cloth:
		return drivers
	start = Time.get_ticks_usec()
	var points: PackedVector3Array = _cloth.advance(drivers, _capsules, frame, Vector3.ZERO, dt, reset)
	cloth_us = Time.get_ticks_usec() - start
	return points
