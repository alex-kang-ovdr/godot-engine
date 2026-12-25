extends "res://addons/motion_studio_ezcloth/runtime/cloth.gd"
## Three-column tie proxy in chest-local metres.
const Profile = preload("res://scripts/paragon_ten.gd")
const Tie = preload("res://scripts/tie_cut.gd")
var reference := PackedVector3Array()
var dt := 0.0
var _empty := PackedVector4Array()
var _limits: RefCounted
var _local_poses: Array[Transform3D] = []

func setup(rest:PackedVector3Array, indices:PackedInt32Array, rate:int, pose := PackedVector3Array(), grabbed := -1) -> bool:
	var model := Profile.new()
	model.cloak_section = {"name":"tie"}
	model.default_settings = {"enableStandard":true,"enableStretch":true,"enableBend":true}
	model._ten_defaults()
	model.sim_rest = rest
	model.sim_indices = indices
	reference = rest.duplicate()
	for i in rest.size():
		var depth := clampf((Tie.TOP-rest[i].y)/(Tie.PITCH*Tie.BANDS),0,1)
		model.sim_depth_t.append(depth)
		var pinned := i < 3 or i == grabbed
		model.sim_alpha.append(0.0 if pinned else 1.0)
		model.sim_travel_cm.append(0.0 if pinned else 100.0)
	var cfg := model.sim_settings
	# Convert velocity retention to TEN’s per-second damping.
	cfg.damping = 1.0 - pow(0.962, 120.0)
	cfg.allowedStretch = 0.01
	# Allow for the thickness of both folded panels behind the proxy centre.
	cfg.particleRadius = 2.8
	cfg.standardStiffness = 1.0
	cfg.targetFramerate = rate
	cfg.enableDistance = false
	cfg.enableLocalRange = false
	cfg.travelCm = model.sim_travel_cm
	cfg.sourceMotion = true
	cfg.constraintProfile = model._profile()
	cfg.constraintProfile.transferMotion = false
	# A source profile can activate the normal leash independently of enableDistance.
	cfg.constraintProfile.erase("normalCm")
	cfg.constraintProfile.erase("distanceMask")
	dt = 1.0/rate
	if not configure(rest,indices,model.sim_alpha,cfg): return false
	_limits = null
	points = solver.advance(rest if pose.is_empty() else pose,_empty,Transform3D.IDENTITY,acceleration,dt,true)
	return points.size() == rest.size()

func tick(tie:Tie, force:Vector3, inv := Transform3D.IDENTITY) -> bool:
	# Same arm descriptors and animated transforms as the chest. Keep a local
	# instance so the world-space set used by the bone and surface stays intact.
	var driver = tie.arm_driver
	if driver != null and not driver.arm_shapes.is_empty():
		if not _limits:
			_limits = ClassDB.instantiate("EzClothCollisionSet")
			if not _limits.configure(driver.arm_shapes): return false
			_local_poses.resize(driver.arm_shapes.size())
			solver.set_collision_set(_limits)
		for i in _local_poses.size():
			_local_poses[i] = inv * driver.arm_poses[i]
		if not _limits.set_driver_poses(_local_poses): return false
	elif _limits:
		solver.set_collision_set(null)
		_limits = null
	if tie.grab_row >= 0:
		reference[3*tie.grab_row+1] = inv * tie._grab_point
	points = solver.advance(reference,_empty,Transform3D.IDENTITY,force,dt,false)
	return points.size() == reference.size()
