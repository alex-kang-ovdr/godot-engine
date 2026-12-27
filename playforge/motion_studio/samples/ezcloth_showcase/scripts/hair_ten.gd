extends RefCounted

const WetLoad = preload("res://scripts/wet_load.gd")
## One native TEN ribbon per strand so that wet mass and wind are local.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const Profile = preload("res://scripts/paragon_ten.gd")
const SimGraphs = preload("res://scripts/sim_graphs.gd")
const HairData = preload("res://scripts/ezcloth_profiles/hair.gd")
const WAIST := HairData.WAIST
const CHEST := HairData.CHEST
const HIP_CENTER := HairData.HIP_CENTER
const HIP_RADIUS := HairData.HIP_RADIUS
var _pelvis := -1
const STEP := HairData.STEP

# Select before configuring ribbons. The two-pass baseline remains available for A/B runs.
var contact_mode := HairData.CONTACT_MODE_DEFAULT
var graph_curves_by_part: Dictionary = {}
var _effective_mass := PackedFloat32Array()
var ribbons: Array[Dictionary] = []
var quad_count := -1
var elapsed := 0.0
var ticks := 0
var slow_motion_factor := 1.0
var _limit_settings := Vector2.INF
var _arm_set: RefCounted
var tail_set: RefCounted
var tail_shapes: Array[Dictionary] = []
var tail_poses: Array[Transform3D] = []
var _tail_bones: Array[Vector2i] = []
var _torso_rest: Array[Basis] = []
var _arm_sources := PackedInt32Array()
var _local_poses: Array[Transform3D] = []
var _empty := PackedVector4Array()

# The solver receives the world-to-head frame and transfers both motion channels.
func _motion_frame(h) -> Transform3D:
	return h.previous.orthonormalized().inverse()

func _curves_for_zone(h, zone: int) -> Dictionary:
	var part_id := "fringe" if zone == h.Zone.FRONT_BANG else "hair"
	return graph_curves_by_part.get(part_id, {})

# Keep the common driver indices, including the gaps left by palm spheres.
func bind_body(h, shapes: Array[Dictionary]) -> bool:
	var capsules: Array[Dictionary] = []
	_arm_sources.clear()
	_local_poses.resize(shapes.size()+1)
	for shape in shapes:
		if shape.type == "taperedCapsule" and not shape.get("isHand", false):
			capsules.append(shape)
			_arm_sources.append(shape.source)
	# The head-local capsule is stationary in solver space, including during turns.
	var face: Dictionary = h.face_shape.duplicate()
	face.source = shapes.size()
	_local_poses[face.source] = h.face_pose
	capsules.append(face)
	_arm_set = ClassDB.instantiate("EzClothCollisionSet")
	if not _arm_set.configure(capsules): return false
	tail_shapes.clear()
	_tail_bones.clear()
	tail_set = null
	var ponytail: bool = h.Zone.PONYTAIL in h.p_zone
	if ponytail or h.Zone.TACHY_HAIR in h.p_zone:
		if not _bind_tail(h.rig, shapes.size()+1, capsules, ponytail): return false
	for ribbon in ribbons:
		ribbon.cloth.solver.set_collision_set(_collision_set(h, ribbon.zone))
	return true

func _collision_set(h, zone: int) -> RefCounted:
	if tail_set and zone in [h.Zone.PONYTAIL, h.Zone.TACHY_HAIR]: return tail_set
	return _arm_set

func _torso_cloud(sections: Array, joint: Vector3) -> PackedVector3Array:
	var points := PackedVector3Array()
	for section: Vector4 in sections:
		var center := (section.z + section.w) * 0.5
		var depth := (section.w - section.z) * 0.5
		for j in 16:
			var angle := TAU * j / 16.0
			points.append(Vector3(section.y * cos(angle), section.x, center + depth * sin(angle)) * 0.001 - joint)
	return points

func _bind_tail(rig: Skeleton3D, first: int, capsules: Array[Dictionary], include_legs: bool) -> bool:
	_torso_rest.clear()
	_pelvis = rig.find_bone("Bip001-Pelvis") if include_legs else -1
	if include_legs and _pelvis < 0: return false
	var pairs: Array = HairData.BODY_COLLIDERS.torso_joint_pairs.duplicate(true)
	if include_legs:
		pairs.append_array(HairData.BODY_COLLIDERS.leg_joint_pairs.duplicate(true))
	for pair in pairs:
		var a := rig.find_bone("Bip001-" + pair[0])
		var b := rig.find_bone("Bip001-" + pair[1])
		if a < 0 or b < 0: return false
		var height := rig.get_bone_global_rest(a).origin.distance_to(rig.get_bone_global_rest(b).origin)
		var i := _tail_bones.size()
		_tail_bones.append(Vector2i(a,b))
		if i < 2:
			_torso_rest.append(rig.get_bone_global_rest(a).basis.inverse())
			var points := _torso_cloud(WAIST if i == 0 else CHEST, rig.get_bone_global_rest(b).origin)
			tail_shapes.append({"type":"hull","points":points,"planes":HairData.BODY_COLLIDERS.hull_planes,"source":first+i,"pinchPriority":HairData.BODY_COLLIDERS.hull_pinch_priority})
		else:
			var radii: Vector2 = HairData.BODY_COLLIDERS.neck_radii if i == 2 else HairData.BODY_COLLIDERS.leg_radii
			if i == 3 or i == 5:
				var center := rig.get_bone_global_rest(_pelvis) * _hip_center(i)
				height = center.distance_to(rig.get_bone_global_rest(b).origin)
				radii = Vector2(HIP_RADIUS,HairData.BODY_COLLIDERS.hip_end_radius)
			# The upper thigh caps overlap at the pelvis by design. Keep their contacts without treating this seam as a pinch.
			tail_shapes.append({"type":"taperedCapsule","source":first+i,"pinchPriority":HairData.BODY_COLLIDERS.tail_pinch_priority,"pinchEnabled":i != 3 and i != 5,"height":height,"radius":radii.x,"endRadius":radii.y})
	tail_poses.resize(tail_shapes.size())
	_local_poses.resize(first + tail_shapes.size())
	tail_set = ClassDB.instantiate("EzClothCollisionSet")
	if not tail_set.configure(capsules + tail_shapes): return false
	for i in _torso_rest.size():
		tail_shapes[i].triangles = tail_set.get_hull_triangles(capsules.size()+i)
	return true

func _hip_center(i: int) -> Vector3:
	return HIP_CENTER if i == 3 else Vector3(-HIP_CENTER.x, HIP_CENTER.y, HIP_CENTER.z)

func update_body(rig: Skeleton3D, head_world: Transform3D, poses: Array[Transform3D]) -> bool:
	var inv := head_world.affine_inverse()
	for i in _arm_sources:
		_local_poses[i] = inv * poses[i]
	if _arm_set and not _arm_set.set_driver_poses(_local_poses): return false
	if not tail_set: return true
	var world := rig.global_transform
	for i in _tail_bones.size():
		var pair := _tail_bones[i]
		var thigh := i == 3 or i == 5
		var driver := world * rig.get_bone_global_pose(_pelvis if thigh else pair.x)
		var b := world * rig.get_bone_global_pose(pair.y).origin
		if i < _torso_rest.size():
			# Rotate independently around the shared seam, preserving the rest-pose hollow.
			tail_poses[i] = Transform3D((driver.basis * _torso_rest[i]).orthonormalized(), b)
		else:
			var start := driver * _hip_center(i) if thigh else driver.origin
			var axis := start.direction_to(b)
			var center := start + axis * (0.5 * float(tail_shapes[i].height)) if thigh else (start+b)*0.5
			tail_poses[i] = Transform3D(Basis(Quaternion(Vector3.UP,axis)),center)
		_local_poses[tail_shapes[i].source] = inv * tail_poses[i]
	return tail_set.set_driver_poses(_local_poses)

func configure(h, target_part := "") -> bool:
	# Standalone viewers have no arm or torso drivers.
	if not _arm_set:
		_arm_set = ClassDB.instantiate("EzClothCollisionSet")
		var face: Dictionary = h.face_shape.duplicate()
		face.source = 0
		var poses: Array[Transform3D] = [h.face_pose]
		if not _arm_set.configure([face]) or not _arm_set.set_driver_poses(poses): return false
	if quad_count != h.sim_quads.size() or _effective_mass.size() != h.p_inv_mass.size():
		target_part = ""
	if target_part.is_empty():
		_effective_mass = h.p_inv_mass.duplicate()
	var frame := _motion_frame(h)
	var rows := PackedInt32Array()
	rows.resize(h.strands.size())
	rows.fill(1)
	for q in h.sim_quads:
		rows[h.p_strand_id[q.a]] += 1
	var next: Array[Dictionary] = []
	if not target_part.is_empty():
		for old_ribbon in ribbons:
			if not SimGraphs.hair_part(old_ribbon.zone, h.Zone.FRONT_BANG, target_part): next.append(old_ribbon)
	for sid in rows.size():
		if rows[sid] < 2: continue
		var strand: Dictionary = h.strands[sid]
		var part_id := "fringe" if strand.zone == h.Zone.FRONT_BANG else "hair"
		if not target_part.is_empty() and part_id != target_part: continue
		var curves: Dictionary = _curves_for_zone(h, strand.zone)
		var ids := PackedInt32Array()
		var pose := PackedVector3Array()
		var m := Profile.new()
		m.cloak_section = {"name":"hair"}
		m.default_settings = Profile.TenData.ENABLED.duplicate(true)
		m._ten_defaults()
		var length_cm := 0.0
		var last_center := Vector3.ZERO
		for r in rows[sid]:
			var center: Vector3 = (h.p_rest[strand.left_ids[r]] + h.p_rest[strand.right_ids[r]]) * 0.5
			if r > 0: length_cm += center.distance_to(last_center) * 100.0
			last_center = center
			for id in [strand.left_ids[r],strand.right_ids[r]]:
				ids.append(id)
				pose.append(h.p_pos[id])
				m.sim_rest.append(h.p_rest[id])
				m.sim_depth_t.append(float(r)/(rows[sid]-1))
				var depth := float(r) / (rows[sid] - 1)
				if not target_part.is_empty(): _effective_mass[id] = h.p_inv_mass[id]
				if SimGraphs.fixed(curves,depth,length_cm): _effective_mass[id] = 0.0
				var mobile := _effective_mass[id] > 0.0
				m.sim_alpha.append(1.0 if mobile else 0.0)
				m.sim_travel_cm.append(SimGraphs.travel_cm(curves,depth,h.p_max_dist[id]*100.0) if mobile else 0.0)
		m.sim_indices = Cloth.grid_indices(2,rows[sid])
		var cfg := m.sim_settings
		cfg.slowMotionFactor = slow_motion_factor
		cfg.standardStiffness = curves.get("standard",h.params.stiffness)
		cfg.stretchStiffness = curves.get("stretch",h.params.stretch_stiffness)
		cfg.bendStiffness = h.params.bend_stiffness
		SimGraphs.bind_options(cfg, curves)
		cfg.windScale = curves.get("wind_scale",HairData.HAIR_TEN.wind_default_scale)
		cfg.allowedStretch = HairData.HAIR_TEN.allowed_stretch
		var damping: float = h.params.damping
		if strand.zone == h.Zone.PONYTAIL:
			cfg.slidingContacts = HairData.FLAGS.slidingContacts
			# VCP modes replace the second pass's Standard midpoint probes.
			if contact_mode != "legacy":
				cfg.collisionFrictionMode = "history"
			if contact_mode in ["edge1", "edge", "triangle"]:
				cfg.pinchDetection = HairData.FLAGS.pinchDetection
				cfg.pinchRadius = HairData.HAIR_TEN.pinch_radius
			if contact_mode in ["edge", "triangle"]:
				cfg.collisionOrder = "pre_post"
				cfg.antiPinchStiffness = HairData.HAIR_TEN.edge_anti_pinch_stiffness
			cfg.contactIterations = HairData.CONTACT_ITERATIONS_BY_MODE.get(contact_mode, HairData.CONTACT_ITERATIONS_BY_MODE.legacy)
			if contact_mode == "edge":
				# Both passes correct shared edges. Bound their correction and
				# damp residual motion without changing the solver time scale.
				cfg.particleFriction = HairData.HAIR_TEN.edge_particle_friction
				cfg.projectionSpeedMps = HairData.HAIR_TEN.edge_projection_speed_mps
			else:
				cfg.particleFriction = HairData.HAIR_TEN.triangle_particle_friction if contact_mode == "triangle" else HairData.HAIR_TEN.other_particle_friction
				cfg.projectionSpeedMps = HairData.HAIR_TEN.projection_speed_mps
		cfg.damping = 1.0-pow(1.0-clampf(damping,HairData.HAIR_TEN.damping_min,HairData.HAIR_TEN.damping_max),HairData.HAIR_TEN.damping_rate)
		# The shared hair pass handles face clearance, local range and moving limbs.
		cfg.enableLocalRange = HairData.FLAGS.enableLocalRange
		cfg.sourceMotion = HairData.FLAGS.sourceMotion
		cfg.independentPins = HairData.FLAGS.independentPins
		cfg.travelCm = m.sim_travel_cm
		m.graph_curves = curves
		cfg.constraintProfile = m._profile()
		SimGraphs.bind_radial_mask(cfg.constraintProfile, curves, m.sim_depth_t)
		cfg.constraintProfile.transferMotion = true
		cfg.constraintProfile.motion = PackedFloat32Array(Profile.LOCAL_FRAME)
		cfg.constraintProfile.erase("normalCm")
		cfg.constraintProfile.erase("distanceMask")
		SimGraphs.bind_contact(cfg, curves.get("contact", {}), m.sim_depth_t)
		var cloth := Cloth.new()
		if not cloth.configure(m.sim_rest,m.sim_indices,m.sim_alpha,cfg): return false
		var seed: PackedVector3Array = cloth.solver.advance(pose,_empty,frame,Vector3.ZERO,STEP,true)
		if seed.size() != ids.size(): return false
		cloth.solver.set_collision_set(_collision_set(h, strand.zone))
		var region: Vector2 = [WetLoad.BANG,WetLoad.TAIL,WetLoad.LONG][strand.zone]
		next.append({"span_cm":length_cm,"wind_enabled":cfg.windScale > 0,"region":region,"wet":0.0,"scale":Vector2.ONE,"sid":sid,"ids":ids,"cloth":cloth,"rest":m.sim_rest,"zone":strand.zone})
	if not target_part.is_empty(): next.sort_custom(func(a,b): return a.sid < b.sid)
	ribbons = next
	_limit_settings = Vector2.INF
	quad_count = h.sim_quads.size()
	if target_part.is_empty(): elapsed = 0.0
	return true

func configure_part(h, part: String) -> bool:
	if part not in ["hair", "fringe"]: return false
	return configure(h, part)

# The native projection stage handles Ref Pos, Min Normal and shared contacts.
func _bind_limits(h, tuning: Vector2) -> bool:
	for ribbon in ribbons:
		var curves: Dictionary = _curves_for_zone(h, ribbon.zone)
		var indices := PackedInt32Array()
		var radii := PackedFloat32Array()
		var planes := PackedVector4Array()
		for i in ribbon.ids.size():
			var id: int = ribbon.ids[i]
			if _effective_mass[id] <= 0: continue
			if ribbon.zone == h.Zone.PONYTAIL and h.p_row[id] >= h.TAIL_ROOT_RANGE.size(): continue
			var n: Vector3 = h.p_norm[id]
			var minimum: float = h.p_support[id] + tuning.y - n.dot(h.p_rest[id])
			var radius: float = h.p_max_dist[id] * tuning.x
			var depth := float(i / 2) / maxi(1, ribbon.ids.size() / 2 - 1)
			if curves.has("reference_pose"):
				radius = SimGraphs.travel_cm(curves,depth,radius * 100.0) * 0.01
			if ribbon.zone == h.Zone.TACHY_HAIR and h.p_row[id] < 2:
				minimum = maxf(0.0, minimum)
			indices.append(i)
			radii.append(radius)
			planes.append(Vector4(n.x, n.y, n.z, minimum))
		if not ribbon.cloth.solver.set_projection_limits(indices, radii, planes): return false
	_limit_settings = tuning
	return true

func finish_projection(h, tuning: Vector2) -> bool:
	if tuning != _limit_settings and not _bind_limits(h, tuning): return false
	for ribbon in ribbons:
		var ids: PackedInt32Array = ribbon.ids
		var pts: PackedVector3Array = ribbon.cloth.solver.finish_projection(h.p_pos, ids)
		if pts.size() != ids.size(): return false
		ribbon.cloth.points = pts
		for j in ids.size(): h.p_pos[ids[j]] = pts[j]
	return true

func advance(h,dt:float,acceleration:Vector3,wind:Vector3) -> bool:
	if quad_count != h.sim_quads.size() and not configure(h): return false
	var frame := _motion_frame(h)
	elapsed += minf(dt,0.1)
	while elapsed + 1e-8 >= STEP:
		elapsed -= STEP
		ticks += 1
		for ribbon in ribbons:
			var ids: PackedInt32Array = ribbon.ids
			var cloth: RefCounted = ribbon.cloth
			var wet: float = 0.0 if h.strand_wetness.is_empty() else h.strand_wetness[ribbon.sid]
			if wet != ribbon.wet:
				var next := WetLoad.scales(ribbon.region,wet)
				var shrink := WetLoad.PONYTAIL_SHRINK if ribbon.zone == h.Zone.PONYTAIL else WetLoad.SHRINK
				if not WetLoad.apply_scales(cloth.solver,next.x,wet*shrink): return false
				cloth.solver.wind_scale = next.y * _curves_for_zone(h,ribbon.zone).get("wind_scale",HairData.HAIR_TEN.wind_default_scale)
				ribbon.scale = next
				ribbon.wet = wet
			if ribbon.wind_enabled and not cloth.solver.set_wind(wind): return false
			var pts: PackedVector3Array = cloth.solver.advance(ribbon.rest,_empty,frame,acceleration,STEP,false)
			if pts.size() != ids.size(): return false
			cloth.points = pts
			for j in ids.size():
				var id := ids[j]
				h.p_pos[id] = pts[j]
	return true
