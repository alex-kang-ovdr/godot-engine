extends "res://addons/motion_studio_ezcloth/runtime/cloth.gd"
## Three-column tie proxy in chest-local metres. No capsule or layered contacts.
const Profile = preload("res://scripts/paragon_ten.gd")
const Tie = preload("res://scripts/tie_cut.gd")
var reference := PackedVector3Array()
var outward := PackedVector3Array()
var dt := 0.0
var _empty := PackedVector4Array()

func setup(rest:PackedVector3Array, indices:PackedInt32Array, rate:int, pose := PackedVector3Array(), grabbed := -1) -> bool:
	var model := Profile.new()
	model.cloak_section = {"name":"tie"}
	model.default_settings = {"enableStandard":true,"enableStretch":true,"enableBend":true}
	model._ten_defaults()
	model.sim_rest = rest
	model.sim_indices = indices
	reference = rest.duplicate()
	outward.resize(rest.size())
	outward.fill(Vector3.BACK)
	for i in rest.size():
		var depth := clampf((Tie.TOP-rest[i].y)/(Tie.PITCH*Tie.BANDS),0,1)
		model.sim_depth_t.append(depth)
		var pinned := i < 3 or i == grabbed
		model.sim_alpha.append(0.0 if pinned else 1.0)
		# TEN pairs Min Normal with two upper bounds. Keep both outside the tie's reach.
		model.sim_travel_cm.append(0.0 if pinned else 100.0)
	var cfg := model.sim_settings
	# Convert velocity retention to TEN’s per-second damping.
	cfg.damping = 1.0 - pow(0.962, 120.0)
	cfg.allowedStretch = 0.01
	cfg.standardStiffness = 1.0
	cfg.targetFramerate = rate
	cfg.distanceRootBand = 1.0
	cfg.travelCm = model.sim_travel_cm
	cfg.sourceMotion = true
	cfg.constraintProfile = model._profile()
	cfg.constraintProfile.transferMotion = false
	cfg.distanceMask = cfg.constraintProfile.distanceMask
	dt = 1.0/rate
	if not configure(rest,indices,model.sim_alpha,cfg): return false
	points = solver.advance(rest if pose.is_empty() else pose,_empty,Transform3D.IDENTITY,acceleration,dt,true)
	return points.size() == rest.size()

func tick(tie:Tie, force:Vector3) -> bool:
	# Slide each +Z reference plane with the sampled body profile, including lateral curvature.
	for i in range(3,points.size()):
		var p := points[i]
		var u := clampf((Tie.TOP-p.y)/Tie.PITCH,0,Tie.BANDS)
		var j := mini(floori(u),Tie.BANDS-1)
		var z := lerpf(Tie.DEPTH[j],Tie.DEPTH[j+1],u-j) + tie._lift(p.y)
		z += minf(0.018,absf(p.x)*0.38)*smoothstep(1.16,1.26,p.y)
		reference[i].z = z + (0.008 if dt > 0.01 else 0.004)
	if tie.grab_row >= 0:
		reference[3*tie.grab_row+1] = tie._frame().affine_inverse() * tie._grab_point
	if not solver.set_reference_normals(outward): return false
	points = solver.advance(reference,_empty,Transform3D.IDENTITY,force,dt,false)
	return points.size() == reference.size()
