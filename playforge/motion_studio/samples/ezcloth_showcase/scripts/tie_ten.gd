extends "res://addons/motion_studio_ezcloth/runtime/cloth.gd"
## Three-column tie proxy in chest-local metres.
const Profile = preload("res://scripts/paragon_ten.gd")
const SimGraphs = preload("res://scripts/sim_graphs.gd")
const Tie = preload("res://scripts/tie_cut.gd")
const TieData = preload("res://scripts/ezcloth_profiles/tie.gd")
const ROOT_TRAVEL_CM := TieData.TEN.root_travel_cm
const TIP_TRAVEL_CM := TieData.TEN.tip_travel_cm
const BEND_STIFFNESS := TieData.TEN.bend_stiffness
const ROOT_SLACK_CM := TieData.TEN.root_slack_cm
const MIN_NORMAL_SLACK_CM := TieData.TEN.min_normal_slack_cm
var stiffness_graph := PackedFloat32Array()
var graph_curves: Dictionary = {}
var outward := PackedVector3Array()

var reference := PackedVector3Array()
var dt := 0.0
var _empty := PackedVector4Array()
var _collision_set: RefCounted
var _local_poses: Array[Transform3D] = []

func setup(rest:PackedVector3Array, indices:PackedInt32Array, rate:int, pose := PackedVector3Array(), grabbed := -1, attached := -1, rotation_frame := Transform3D.IDENTITY) -> bool:
	var model := Profile.new()
	model.cloak_section = {"name":"tie"}
	model.default_settings = Profile.TenData.ENABLED.duplicate(true)
	model._ten_defaults()
	model.sim_rest = rest
	model.sim_indices = indices
	reference = rest.duplicate()
	var attached_count := rest.size() if attached < 0 else attached
	stiffness_graph.resize(rest.size())
	outward.resize(rest.size())
	outward.fill(Vector3.BACK)
	var minimum_cm := PackedFloat32Array()
	minimum_cm.resize(rest.size())
	for i in rest.size():
		var depth := clampf((Tie.TOP-rest[i].y)/(Tie.PITCH*Tie.BANDS),0,1)
		# Hold the first two moving rows near the knot, blend to full slack by row five.
		var blend := smoothstep(TieData.TEN.strand_slack_blend_start, TieData.TEN.strand_slack_blend_end, depth * Tie.BANDS)
		minimum_cm[i] = -lerpf(ROOT_SLACK_CM, MIN_NORMAL_SLACK_CM, blend)
		model.sim_depth_t.append(depth)
		var pinned := i < 3 or i == grabbed or (i < attached_count and SimGraphs.fixed(graph_curves,depth,depth*Tie.PITCH*Tie.BANDS*100.0))
		stiffness_graph[i] = 1.0 - depth if not pinned else 1.0
		model.sim_alpha.append(0.0 if pinned else 1.0)
		var travel_cm := 0.0 if pinned else lerpf(ROOT_TRAVEL_CM, TIP_TRAVEL_CM, depth)
		if not pinned: travel_cm = SimGraphs.travel_cm(graph_curves,depth,travel_cm)
		model.sim_travel_cm.append(travel_cm)
	var cfg := model.sim_settings
	if solver: cfg.slowMotionFactor = solver.slow_motion_factor
	# Convert velocity retention to TEN’s per-second damping.
	cfg.damping = 1.0 - pow(TieData.TEN.velocity_retention, TieData.TEN.retention_rate)
	cfg.allowedStretch = TieData.TEN.allowed_stretch
	# Point contacts still use the shared animated body colliders.
	cfg.particleRadius = TieData.TEN.particle_radius
	cfg.bendStiffness = BEND_STIFFNESS
	SimGraphs.bind_options(cfg, graph_curves)
	cfg.contactIterations = TieData.TEN.contact_iterations
	cfg.standardStiffness = graph_curves.get("standard",TieData.TEN.standard_stiffness)
	cfg.stretchStiffness = graph_curves.get("stretch",cfg.stretchStiffness)
	cfg.targetFramerate = rate
	cfg.enableDistanceSpring = graph_curves.get("ref_enabled",TieData.TEN.reference_enabled)
	# The profile shares its attachment mask with independent Min Normal planes.
	cfg.enableLocalRange = TieData.FLAGS.enableLocalRange
	cfg.distanceRootBand = TieData.TEN.distance_root_band
	cfg.independentPins = TieData.FLAGS.independentPins
	cfg.travelCm = model.sim_travel_cm
	cfg.sourceMotion = TieData.FLAGS.sourceMotion
	model.graph_curves = graph_curves
	cfg.constraintProfile = model._profile()
	SimGraphs.bind_radial_mask(cfg.constraintProfile, graph_curves, model.sim_depth_t)
	cfg.constraintProfile.transferMotion = true
	cfg.constraintProfile.motion = PackedFloat32Array(Profile.RIG_ROTATION)
	cfg.constraintProfile.erase("normalCm")
	cfg.constraintProfile.minNormalCm = minimum_cm
	SimGraphs.bind_contact(cfg, graph_curves.get("contact", {}), model.sim_depth_t)
	# A detached piece has no anchor and must keep falling after a full cut.
	var mask: PackedFloat32Array = cfg.constraintProfile.distanceMask
	for i in range(attached_count, rest.size()): mask[i] = 0.0
	cfg.constraintProfile.distanceMask = mask
	dt = 1.0/rate
	if not configure(rest,indices,model.sim_alpha,cfg): return false
	_collision_set = null
	points = solver.advance(rest if pose.is_empty() else pose,_empty,rotation_frame,acceleration,dt,true)
	return points.size() == rest.size()

func tick(tie:Tie, force:Vector3, inv := Transform3D.IDENTITY, rotation_frame := Transform3D.IDENTITY) -> bool:
	# Shared arm and torso descriptors with animated transforms. Keep a local
	# instance so the world-space set used by the bone and surface stays intact.
	var driver = tie.collision_driver
	if driver != null and driver.contacts.sets.has("tie"):
		if not driver.contacts.update_tie(inv,solver): return false
	elif driver != null and not driver.garment_shapes.is_empty():
		if not _collision_set:
			_collision_set = ClassDB.instantiate("EzClothCollisionSet")
			if not _collision_set.configure(driver.garment_shapes): return false
			_local_poses.resize(driver.garment_shapes.size())
			solver.set_collision_set(_collision_set)
		driver.update_garment_poses()
		for i in _local_poses.size():
			_local_poses[i] = inv * driver.garment_poses[i]
		if not _collision_set.set_driver_poses(_local_poses): return false
	elif _collision_set:
		solver.set_collision_set(null)
		_collision_set = null
	# Min Normal uses the bind pose. Animated contact comes only from the collision set.
	if graph_curves.get("min_normal",true) and not solver.set_reference_normals(outward): return false
	if tie.grab_row >= 0:
		reference[3*tie.grab_row+1] = inv * tie._grab_point
	points = solver.advance(reference,_empty,rotation_frame,force,dt,false)
	return points.size() == reference.size()
