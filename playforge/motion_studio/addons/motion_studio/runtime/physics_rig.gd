extends RefCounted

const Profile = preload("physics_profile.gd")
var anchor: RigidBody3D
var anchor_idx := -1
var sim_order: Array[int] = []
var intermediate_bones: Array[int] = []
var face_axis: Vector3
var right_axis: Vector3 = Vector3.RIGHT
var origin_height: float
var gravity_resume := {}
var _base_gravity_scales := {}
var slots := []
var source: Dictionary
var skeleton: Skeleton3D
var bone_names := {}
var body_names := {}
var owner: CharacterBody3D
var offsets := {}
var bodies := {}
var group: Node3D
var constraints: Array[RID] = []
var old_layer: int
var old_mask: int
var bone_gains: Dictionary = {}
var keyframe_bones: Dictionary = {}
var drive_enabled := false
var drive_strength := 1.0
var max_drive_torque := 45.0
var last_balance_error := Vector3.ZERO
var last_com_world := Vector3.ZERO
var last_support_center := Vector3.ZERO
var _joint_by_child: Dictionary = {}
var physics_root := ""
var kinematic_anchor_key := ""
var dynamic_keys: Dictionary = {}
var anim_targets: Dictionary = {}
var _active_forces: Array = []
var _owner_layer_saved := false

func is_partial() -> bool:
	return physics_root != "" and not dynamic_keys.is_empty()

func _parent_of(key: String) -> String:
	var j: Dictionary = _joint_by_child.get(key, {})
	return str(j.get("parent", ""))

func _subtree_from(root_key: String) -> Dictionary:
	var out := {}
	var adj := {}
	for j in source.get("joints", []):
		if j is Dictionary and j.has("parent") and j.has("child"):
			var pk := str(j.parent)
			if not adj.has(pk):
				adj[pk] = []
			adj[pk].append(str(j.child))
	var queue := [root_key]
	while not queue.is_empty():
		var cur := str(queue.pop_front())
		if out.has(cur):
			continue
		if source.bodies.has(cur) and bool(source.bodies[cur].get("simulated", false)):
			out[cur] = true
		for ch in adj.get(cur, []):
			queue.append(str(ch))
	return out

func load_profile(path: String) -> String:
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary:
		return "MotionStudio 물리 리그 JSON 파싱 실패"
	return load_profile_dict(data)

func load_profile_dict(raw_data: Dictionary) -> String:
	var data: Dictionary = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd").v6_ragdoll_to_physics_v1(raw_data) if raw_data.get("kind", "") == "Ragdoll" else raw_data
	var error := Profile.validate(data)
	if error: return error
	source = data
	slots = source.bodies.keys().filter(func(id): return source.bodies[id].simulated)
	face_axis = Profile.vector(source.face_axis).normalized()
	var anc_spec: Dictionary = source.bodies.get(source.anchor, {})
	if anc_spec.has("rest"):
		right_axis = (Profile.pose(anc_spec.rest).basis.orthonormalized().inverse() * Vector3.RIGHT).normalized()
	else:
		right_axis = Vector3.RIGHT
	origin_height = Profile.vector(source.bodies[source.origin].rest).y
	_joint_by_child.clear()
	for j in source.get("joints", []):
		if j is Dictionary and j.has("child"):
			_joint_by_child[str(j.child)] = j
	return ""

func prepare(actor: CharacterBody3D, rig: Skeleton3D):
	owner = actor
	skeleton = rig
	bone_names = actor.graph.get("bones",{})
	body_names.clear()
	offsets.clear()
	sim_order.clear()
	intermediate_bones.clear()
	var yaw_flip := PI if ("pelvis_compensation" in owner and not is_zero_approx(float(owner.pelvis_compensation))) else 0.0
	var root := owner.global_transform*Transform3D(Basis(Vector3.UP,yaw_flip),Vector3.ZERO)
	for key in slots:
		var idx := rig.find_bone(bone_names.get(key,key))
		if idx < 0: continue
		body_names[idx] = key
		var measured := Profile.pose(source.bodies[key].rest)
		measured.origin.y -= origin_height
		var start := root.affine_inverse()*rig.global_transform*rig.get_bone_global_pose(idx)
		offsets[key] = measured.affine_inverse()*start
	anchor_idx = rig.find_bone(bone_names.get(source.anchor,source.anchor))
	var depths := {}
	for idx in body_names.keys():
		var d := 0
		var p := rig.get_bone_parent(idx)
		while p >= 0:
			d += 1
			p = rig.get_bone_parent(p)
		depths[idx] = d
		sim_order.append(int(idx))
	sim_order.sort_custom(func(a: int, b: int) -> bool:
		if depths[a] != depths[b]: return depths[a] < depths[b]
		return a < b)
	var inter_set := {}
	for b_idx in sim_order:
		if b_idx == anchor_idx: continue
		var chain := []
		var p := rig.get_bone_parent(b_idx)
		var found_sim := false
		while p >= 0:
			if body_names.has(p):
				found_sim = true
				break
			chain.append(p)
			p = rig.get_bone_parent(p)
		if found_sim:
			for c in chain:
				inter_set[c] = true
	intermediate_bones.assign(inter_set.keys())
	intermediate_bones.sort()

func bone(key: String) -> Transform3D:
	return skeleton.global_transform*skeleton.get_bone_global_pose(skeleton.find_bone(bone_names.get(key,key)))

func start(speed: Vector3, settings: Dictionary):
	var raw_root := str(settings.get("physics_root", "")).strip_edges()
	physics_root = "" if (raw_root == "" or raw_root == "None") else raw_root
	dynamic_keys.clear()
	anim_targets.clear()
	_active_forces.clear()
	kinematic_anchor_key = ""
	var partial := false
	if physics_root != "" and source.bodies.has(physics_root) and (physics_root in slots):
		dynamic_keys = _subtree_from(physics_root)
		if not dynamic_keys.is_empty():
			var pk := _parent_of(physics_root)
			kinematic_anchor_key = pk if (pk != "" and (pk in slots)) else str(source.anchor)
			partial = true
	if not partial:
		physics_root = ""
		old_layer = owner.collision_layer
		old_mask = owner.collision_mask
		owner.collision_layer = 0
		owner.collision_mask = 0
		_owner_layer_saved = true
	else:
		_owner_layer_saved = false
	group = Node3D.new()
	group.name = "Articulation"
	group.top_level = true
	owner.add_child(group)
	var tensors := {}
	var dt := 1.0/Engine.physics_ticks_per_second
	var stiffness: float = minf(speed.length()/source.drive_speed,1.0)*source.drive_stiffness
	var rate: float = settings.get("drive",1.0)*stiffness*dt/(1.0+stiffness*dt*dt)
	if partial:
		var anc_rb := RigidBody3D.new()
		anc_rb.name = kinematic_anchor_key
		anc_rb.freeze = true
		anc_rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		anc_rb.collision_layer = 0
		anc_rb.collision_mask = 0
		anc_rb.disable_mode = CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE
		var anc_xf: Transform3D = bone(kinematic_anchor_key)*offsets[kinematic_anchor_key].affine_inverse()
		anc_rb.transform = Transform3D(anc_xf.basis.orthonormalized(), anc_xf.origin)
		tensors[kinematic_anchor_key] = Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
		group.add_child(anc_rb)
		bodies[kinematic_anchor_key] = anc_rb
	for key in slots:
		if partial and not dynamic_keys.has(key):
			continue
		var spec: Dictionary = source.bodies[key]
		var body := RigidBody3D.new()
		body.name = key
		body.disable_mode = CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE
		body.mass = spec.mass
		body.gravity_scale = settings.gravity/float(ProjectSettings.get_setting("physics/3d/default_gravity")) if spec.gravity else 0.0
		_base_gravity_scales[key] = body.gravity_scale
		if not partial and spec.gravity and speed.y<=source.gravity_cutoff:
			gravity_resume[key] = body.gravity_scale
			body.gravity_scale = 0.0
		body.linear_velocity = Vector3.ZERO if partial else speed
		body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		body.linear_damp = spec.linear_damping
		body.angular_damp = settings.get("damping",spec.angular_damping)
		body.collision_layer = 2
		body.collision_mask = 1 if partial else 3
		body.physics_material_override = PhysicsMaterial.new()
		body.physics_material_override.friction = settings.get("friction",spec.friction)
		body.physics_material_override.bounce = spec.restitution
		body.continuous_cd = settings.get("ccd",spec.ccd)
		if partial and is_instance_valid(owner):
			body.add_collision_exception_with(owner)
		var spawn_xf: Transform3D = bone(key)*offsets[key].affine_inverse()
		body.transform = Transform3D(spawn_xf.basis.orthonormalized(), spawn_xf.origin)
		var principal := Profile.pose(spec.principal)
		var axes := body.basis*principal.basis
		var moment := Profile.vector(spec.inertia)
		tensors[key] = axes*Basis.from_scale(moment.inverse())*axes.transposed()
		body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		body.center_of_mass = principal.origin
		var tensor := principal.basis*Basis.from_scale(moment)*principal.basis.transposed()
		body.inertia = Vector3(tensor.x.x,tensor.y.y,tensor.z.z)
		group.add_child(body)
		bodies[key] = body
		for shape in spec.shapes: body.add_child(Profile.collider(shape))
	anchor = bodies[kinematic_anchor_key] if partial else bodies[source.anchor]
	for pair in source.exclusions:
		if bodies.has(pair[0]) and bodies.has(pair[1]):
			bodies[pair[0]].add_collision_exception_with(bodies[pair[1]])
	for joint in source.joints:
		if bodies.has(joint.child) and bodies.has(joint.parent): connect_joint(joint,tensors,rate)
	if partial:
		capture_animated_targets_from_skeleton()

func connect_joint(spec: Dictionary, tensors: Dictionary, rate: float):
	var parent: RigidBody3D = bodies[spec.parent]
	var child: RigidBody3D = bodies[spec.child]
	var joint := PhysicsServer3D.joint_create()
	var frame_a := Profile.pose(spec.parent_frame)
	var frame_b := Profile.pose(spec.child_frame)
	# 굽힘 범위가 큰 축을 6DOF의 가운데 오일러 축에서 분리한다.
	var axes := Transform3D(Basis(Vector3.FORWARD,PI/2),Vector3.ZERO)
	PhysicsServer3D.joint_make_generic_6dof(joint,parent.get_rid(),frame_a*axes,child.get_rid(),frame_b*axes)
	var excluded: bool = [spec.parent,spec.child] in source.exclusions or [spec.child,spec.parent] in source.exclusions
	PhysicsServer3D.joint_disable_collisions_between_bodies(joint,spec.disable_collision or excluded)
	constraints.append(joint)
	var a := parent.global_basis*frame_a.basis
	var b := child.global_basis*frame_b.basis
	var q := (a*b.inverse()).orthonormalized().get_rotation_quaternion()
	var correction := q.get_axis()*wrapf(q.get_angle(),-PI,PI)*rate
	for axis in 3:
		var angular: Dictionary = spec.angular[axis]
		if not angular.position_drive:
			var direction := (a*axes.basis)[axis]
			correction -= direction*correction.dot(direction)
		var distance: float = spec.distance if spec.linear[axis]=="limited" else 0.0
		var lo_deg: float = float(angular.get("lower_degrees", -float(angular.degrees)))
		var hi_deg: float = float(angular.get("upper_degrees", float(angular.degrees)))
		var lo_lim := deg_to_rad(lo_deg) if angular.motion=="limited" else 0.0
		var hi_lim := deg_to_rad(hi_deg) if angular.motion=="limited" else 0.0
		PhysicsServer3D.generic_6dof_joint_set_flag(joint,axis,PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT,spec.linear[axis]!="free")
		PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_LINEAR_LOWER_LIMIT,-distance)
		PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_LINEAR_UPPER_LIMIT,distance)
		PhysicsServer3D.generic_6dof_joint_set_flag(joint,axis,PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT,angular.motion!="free")
		PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_ANGULAR_LOWER_LIMIT,lo_lim)
		PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_ANGULAR_UPPER_LIMIT,hi_lim)
	var left: Basis = tensors[spec.child]
	var right: Basis = tensors[spec.parent]
	var impulse := Basis(left.x+right.x,left.y+right.y,left.z+right.z).inverse()*correction
	child.angular_velocity += left*impulse
	parent.angular_velocity -= right*impulse

func sync():
	# 진입 후 비시뮬레이션 기준 본의 속도는 0이므로 다음 틱에 중력을 복원한다.
	for key in gravity_resume: bodies[key].gravity_scale = gravity_resume[key]
	gravity_resume.clear()
	# ALS terminal-velocity gravity cutoff prevents high-speed floor tunneling.
	if is_instance_valid(anchor) and gravity_resume.is_empty():
		var falling_too_fast: bool = anchor.linear_velocity.y < -40.0
		for bk in bodies:
			var rb: RigidBody3D = bodies[bk]
			if not is_instance_valid(rb): continue
			if bool(source.bodies[bk].get("gravity", false)):
				rb.gravity_scale = 0.0 if falling_too_fast else float(_base_gravity_scales.get(bk, 1.0))
	var inv := skeleton.global_transform.affine_inverse()
	# 시뮬레이션 본 사이의 중간 보조/트위스트 본을 레스트 포즈로 초기화해 누적 왜곡과 본 분리를 막는다.
	for inter_idx in intermediate_bones:
		var rxf: Transform3D = skeleton.get_bone_rest(inter_idx)
		skeleton.set_bone_pose_position(inter_idx, rxf.origin)
		skeleton.set_bone_pose_rotation(inter_idx, rxf.basis.orthonormalized().get_rotation_quaternion())
		skeleton.set_bone_pose_scale(inter_idx, Vector3.ONE)
	# 토폴로지 순서로 부모(anchor) 위치+회전을 먼저 반영하고, 자식 시뮬레이션 본은 회전만 적용해 길이를 보존한다.
	for i in sim_order:
		var key: String = body_names[i]
		if not bodies.has(key): continue
		var target: Transform3D = inv*bodies[key].global_transform*offsets[key]
		if i == anchor_idx or skeleton.get_bone_parent(i) < 0:
			skeleton.set_bone_global_pose(i, Transform3D(target.basis.orthonormalized(), target.origin))
			skeleton.set_bone_pose_scale(i, Vector3.ONE)
		else:
			var p_idx := skeleton.get_bone_parent(i)
			var p_basis: Basis = skeleton.get_bone_global_pose(p_idx).basis.orthonormalized() if p_idx >= 0 else Basis.IDENTITY
			var local_q: Quaternion = (p_basis.inverse()*target.basis.orthonormalized()).orthonormalized().get_rotation_quaternion()
			skeleton.set_bone_pose_position(i, skeleton.get_bone_rest(i).origin)
			skeleton.set_bone_pose_rotation(i, local_q)
			skeleton.set_bone_pose_scale(i, Vector3.ONE)

func release(reset_pose: bool = true):
	if bodies.is_empty(): return
	for rid in constraints: PhysicsServer3D.free_rid(rid)
	constraints.clear()
	gravity_resume.clear()
	_base_gravity_scales.clear()
	if _owner_layer_saved and is_instance_valid(owner):
		owner.collision_layer = old_layer
		owner.collision_mask = old_mask
	_owner_layer_saved = false
	physics_root = ""
	kinematic_anchor_key = ""
	dynamic_keys.clear()
	anim_targets.clear()
	_active_forces.clear()
	anchor = null
	group.free()
	bodies.clear()
	last_balance_error = Vector3.ZERO
	if reset_pose and is_instance_valid(skeleton):
		skeleton.reset_bone_poses()

func capture_animated_targets_from_skeleton() -> Dictionary:
	if not is_instance_valid(skeleton) or bodies.is_empty():
		return anim_targets
	for key in bodies:
		var bi := skeleton.find_bone(bone_names.get(key, key))
		if bi < 0 or not offsets.has(key):
			continue
		var xf: Transform3D = skeleton.global_transform * skeleton.get_bone_global_pose(bi) * offsets[key].affine_inverse()
		anim_targets[key] = Transform3D(xf.basis.orthonormalized(), xf.origin)
	if is_partial() and kinematic_anchor_key != "" and bodies.has(kinematic_anchor_key) and anim_targets.has(kinematic_anchor_key):
		var anc_rb: RigidBody3D = bodies[kinematic_anchor_key]
		if is_instance_valid(anc_rb):
			var axf: Transform3D = anim_targets[kinematic_anchor_key]
			anc_rb.global_transform = axf
			PhysicsServer3D.body_set_state(anc_rb.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, axf)
	return anim_targets

func sync_partial() -> void:
	if not is_partial() or not is_instance_valid(skeleton):
		return
	for key in gravity_resume:
		if bodies.has(key) and is_instance_valid(bodies[key]):
			bodies[key].gravity_scale = gravity_resume[key]
	gravity_resume.clear()
	var inv := skeleton.global_transform.affine_inverse()
	for inter_idx in intermediate_bones:
		var p_idx := skeleton.get_bone_parent(inter_idx)
		var has_dyn_anc := false
		while p_idx >= 0:
			if body_names.has(p_idx) and dynamic_keys.has(body_names[p_idx]):
				has_dyn_anc = true
				break
			p_idx = skeleton.get_bone_parent(p_idx)
		if has_dyn_anc:
			var rxf: Transform3D = skeleton.get_bone_rest(inter_idx)
			skeleton.set_bone_pose_position(inter_idx, rxf.origin)
			skeleton.set_bone_pose_rotation(inter_idx, rxf.basis.orthonormalized().get_rotation_quaternion())
			skeleton.set_bone_pose_scale(inter_idx, Vector3.ONE)
	for i in sim_order:
		var key: String = body_names[i]
		if not dynamic_keys.has(key) or not bodies.has(key):
			continue
		var rb: RigidBody3D = bodies[key]
		if not is_instance_valid(rb):
			continue
		var target: Transform3D = inv * rb.global_transform * offsets[key]
		var p_idx := skeleton.get_bone_parent(i)
		var p_basis: Basis = skeleton.get_bone_global_pose(p_idx).basis.orthonormalized() if p_idx >= 0 else Basis.IDENTITY
		var local_q: Quaternion = (p_basis.inverse() * target.basis.orthonormalized()).orthonormalized().get_rotation_quaternion()
		skeleton.set_bone_pose_position(i, skeleton.get_bone_rest(i).origin)
		skeleton.set_bone_pose_rotation(i, local_q)
		skeleton.set_bone_pose_scale(i, Vector3.ONE)

func capture_clip_target_poses(anim: Animation, time_sec: float, root_xf: Transform3D) -> Dictionary:
	var targets := {}
	if anim == null or not is_instance_valid(skeleton) or bodies.is_empty():
		return targets
	var dur := maxf(0.0, anim.length)
	var t := fposmod(time_sec, dur) if (anim.loop_mode == Animation.LOOP_LINEAR and dur > 0.001) else clampf(time_sec, 0.0, dur)
	var bc := skeleton.get_bone_count()
	var local_xf: Array[Transform3D] = []
	local_xf.resize(bc)
	for i in bc:
		var rxf := skeleton.get_bone_rest(i)
		local_xf[i] = Transform3D(rxf.basis.orthonormalized(), rxf.origin)
	for ti in anim.get_track_count():
		var tr_type := anim.track_get_type(ti)
		if tr_type != Animation.TYPE_POSITION_3D and tr_type != Animation.TYPE_ROTATION_3D:
			continue
		var tp := str(anim.track_get_path(ti))
		var bname := tp.get_slice(":", 1) if ":" in tp else tp
		var bi := skeleton.find_bone(bname)
		if bi < 0:
			continue
		if tr_type == Animation.TYPE_POSITION_3D:
			local_xf[bi].origin = anim.position_track_interpolate(ti, t)
		elif tr_type == Animation.TYPE_ROTATION_3D:
			local_xf[bi].basis = Basis(anim.rotation_track_interpolate(ti, t).normalized())
	var global_xf: Array[Transform3D] = []
	global_xf.resize(bc)
	var computed := PackedByteArray()
	computed.resize(bc)
	var skel_local := skeleton.transform
	for i in bc:
		if computed[i] == 1:
			continue
		var stack: Array[int] = []
		var cur := i
		while cur >= 0 and computed[cur] == 0:
			stack.append(cur)
			cur = skeleton.get_bone_parent(cur)
		while not stack.is_empty():
			var idx: int = stack.pop_back()
			var p := skeleton.get_bone_parent(idx)
			global_xf[idx] = (global_xf[p] * local_xf[idx]) if p >= 0 else local_xf[idx]
			computed[idx] = 1
	var inv_root := Transform3D(Basis.IDENTITY, Vector3.ZERO)
	var anc_bi := skeleton.find_bone(bone_names.get(source.anchor, source.anchor))
	if anc_bi >= 0 and offsets.has(source.anchor):
		var anc_g: Transform3D = skel_local * global_xf[anc_bi] * offsets[source.anchor].affine_inverse()
		inv_root = Transform3D(anc_g.basis.orthonormalized().inverse(), Vector3.ZERO)
	for bk in bodies:
		var bi := skeleton.find_bone(bone_names.get(bk, bk))
		if bi < 0 or not offsets.has(bk):
			continue
		var body_g: Transform3D = skel_local * global_xf[bi] * offsets[bk].affine_inverse()
		var aligned_b: Basis = (root_xf.basis.orthonormalized() * inv_root.basis * body_g.basis.orthonormalized()).orthonormalized()
		targets[bk] = Transform3D(aligned_b, root_xf.origin + (body_g.origin - (skel_local * global_xf[anc_bi]).origin if anc_bi >= 0 else body_g.origin))
	return targets

func apply_ragdoll_controls(dt: float, target_poses: Dictionary, controls: Array, elapsed: float, blend_in: float = 0.05) -> int:
	if bodies.is_empty() or target_poses.is_empty() or controls.is_empty() or dt <= 0.0:
		return 0
	var ramp := 1.0 if blend_in <= 0.001 else clampf(elapsed / blend_in, 0.0, 1.0)
	ramp = ramp * ramp * (3.0 - 2.0 * ramp)
	var partial := is_partial()
	var driven := 0
	if partial:
		for bk in dynamic_keys:
			var rb: RigidBody3D = bodies.get(bk, null)
			if is_instance_valid(rb):
				rb.apply_central_force(Vector3.UP * (rb.mass * 9.8 * 0.65))
	for raw_grp in controls:
		if not (raw_grp is Dictionary):
			continue
		if str(raw_grp.get("type", "Powered")) != "Powered":
			continue
		var max_force := float(raw_grp.get("maxForce", 30.0))
		var tau_gain := clampf(float(raw_grp.get("tau", 0.30)), 0.0, 1.0)
		var damp_gain := clampf(float(raw_grp.get("damping", 0.50)), 0.0, 2.0)
		var prop_rec := float(raw_grp.get("proportionalRecoveryVelocity", 10.0))
		var const_rec := float(raw_grp.get("constantRecoveryVelocity", 2.0))
		var g_bones: Array = raw_grp.get("bones", [])
		for raw_bn in g_bones:
			var bk := str(raw_bn)
			if partial and not dynamic_keys.has(bk):
				continue
			if not bodies.has(bk) or not target_poses.has(bk):
				continue
			var body: RigidBody3D = bodies[bk]
			if not is_instance_valid(body) or body.freeze:
				continue
			if body.angular_velocity.length() > 24.0:
				body.angular_velocity = body.angular_velocity.limit_length(24.0)
			var jspec: Dictionary = _joint_by_child.get(bk, {})
			var pname := str(jspec.get("parent", "")) if not jspec.is_empty() else ""
			if pname == "" or not bodies.has(pname) or not target_poses.has(pname):
				continue
			var pbody: RigidBody3D = bodies[pname]
			if not is_instance_valid(pbody):
				continue
			var rel_target: Basis = ((target_poses[pname] as Transform3D).basis.orthonormalized().inverse() * (target_poses[bk] as Transform3D).basis.orthonormalized()).orthonormalized()
			var desired_b: Basis = (pbody.global_basis.orthonormalized() * rel_target).orthonormalized()
			var q_err: Quaternion = (desired_b * body.global_basis.orthonormalized().inverse()).orthonormalized().get_rotation_quaternion()
			if q_err.w < 0.0:
				q_err = Quaternion(-q_err.x, -q_err.y, -q_err.z, -q_err.w)
			var angle: float = q_err.get_angle()
			var eff_angle := angle
			if prop_rec > 0.0 or const_rec > 0.0:
				var max_step := (const_rec + prop_rec * angle) * dt
				eff_angle = minf(angle, maxf(0.01, max_step * 6.0))
			var i_eff := maxf(0.015, (body.inertia.x + body.inertia.y + body.inertia.z) / 3.0)
			var ks: float = i_eff * tau_gain / maxf(0.0001, dt * dt) * 0.22 * ramp
			var kd: float = 2.0 * damp_gain * sqrt(maxf(0.0001, ks * i_eff))
			var rel_omega: Vector3 = body.angular_velocity - pbody.angular_velocity
			var tau_v := Vector3.ZERO
			if eff_angle > 0.0005:
				tau_v += q_err.get_axis() * eff_angle * ks
			tau_v -= rel_omega * kd
			var max_tau := max_force * ramp
			if tau_v.length() > max_tau:
				tau_v = tau_v.normalized() * max_tau
			body.apply_torque(tau_v)
			if not pbody.freeze:
				pbody.apply_torque(-tau_v * 0.65)
			driven += 1
	return driven

func _active_dynamic_body_keys() -> Array:
	if is_partial():
		return dynamic_keys.keys()
	return bodies.keys()

func apply_combat_impulse(bone_key: String, delta_v: Vector3, spread: float, replace: bool, point_world_offset: Vector3 = Vector3.ZERO, ang_vel: Vector3 = Vector3.ZERO) -> void:
	if bodies.is_empty():
		return
	var dkeys := _active_dynamic_body_keys()
	if dkeys.is_empty():
		return
	var dv := delta_v.limit_length(35.0)
	var av := ang_vel.limit_length(28.0)
	var total_mass := 0.0
	var com := Vector3.ZERO
	for bk in dkeys:
		var rb: RigidBody3D = bodies.get(bk, null)
		if not is_instance_valid(rb) or rb.freeze:
			continue
		if replace:
			rb.linear_velocity = Vector3.ZERO
		total_mass += rb.mass
		com += rb.global_position * rb.mass
	if total_mass > 0.0001:
		com /= total_mass
	var whole_share := clampf(spread, 0.0, 1.0)
	var local_share := 1.0 - whole_share
	for bk in dkeys:
		var rb: RigidBody3D = bodies.get(bk, null)
		if not is_instance_valid(rb) or rb.freeze:
			continue
		rb.linear_velocity += dv * whole_share
		if av.length_squared() > 0.0001:
			rb.angular_velocity += av
			var tang := av.cross(rb.global_position - com).limit_length(12.0) * 0.78
			rb.linear_velocity += tang
	if local_share > 0.001:
		var hit_rb: RigidBody3D = bodies.get(bone_key, null)
		if not is_instance_valid(hit_rb) or hit_rb.freeze:
			for bk in dkeys:
				var cand: RigidBody3D = bodies.get(bk, null)
				if is_instance_valid(cand) and not cand.freeze:
					hit_rb = cand
					break
		if is_instance_valid(hit_rb):
			if point_world_offset.length_squared() > 0.0001:
				hit_rb.apply_impulse(dv * (local_share * hit_rb.mass), point_world_offset.limit_length(1.2))
			else:
				hit_rb.linear_velocity += dv * local_share

func queue_combat_force(bone_key: String, accel: Vector3, spread: float, duration: float, ang_vel: Vector3 = Vector3.ZERO) -> void:
	if bodies.is_empty():
		return
	var clamped_a := accel.limit_length(250.0)
	var clamped_dur := clampf(duration, 0.02, 1.0)
	if ang_vel.length_squared() > 0.0001:
		apply_combat_impulse(bone_key, Vector3.ZERO, 0.0, false, Vector3.ZERO, ang_vel)
	_active_forces.append({
		"bone": bone_key,
		"accel": clamped_a,
		"spread": clampf(spread, 0.0, 1.0),
		"ttl": clamped_dur,
	})

func step_combat_forces(dt: float) -> void:
	if _active_forces.is_empty() or bodies.is_empty() or dt <= 0.0:
		return
	var dkeys := _active_dynamic_body_keys()
	var kept := []
	for f in _active_forces:
		var ttl: float = float(f.ttl)
		if ttl <= 0.0:
			continue
		var whole_share: float = float(f.spread)
		var local_share: float = 1.0 - whole_share
		var acc: Vector3 = f.accel
		for bk in dkeys:
			var rb: RigidBody3D = bodies.get(bk, null)
			if is_instance_valid(rb) and not rb.freeze:
				rb.apply_central_force(acc * (whole_share * rb.mass))
		var hit_rb: RigidBody3D = bodies.get(str(f.bone), null)
		if local_share > 0.001 and is_instance_valid(hit_rb) and not hit_rb.freeze:
			hit_rb.apply_central_force(acc * (local_share * hit_rb.mass))
		f.ttl = ttl - dt
		if float(f.ttl) > 0.0:
			kept.append(f)
	_active_forces = kept

func set_bone_gain(bone_key: String, gain: float) -> void:
	bone_gains[bone_key] = clampf(gain, 0.0, 1.0)

func set_chain_gain(root_bone: String, gain: float, decay_per_hop: float = 0.0) -> void:
	var adj := {}
	for j in source.get("joints", []):
		if j is Dictionary and j.has("parent") and j.has("child"):
			var pk := str(j.parent)
			if not adj.has(pk):
				adj[pk] = []
			adj[pk].append(str(j.child))
	var queue := [[root_bone, 0]]
	var visited := {}
	while not queue.is_empty():
		var item: Array = queue.pop_front()
		var bk: String = str(item[0])
		var hop: int = int(item[1])
		if visited.has(bk):
			continue
		visited[bk] = true
		bone_gains[bk] = clampf(gain + float(hop) * decay_per_hop, 0.0, 1.0)
		for ch in adj.get(bk, []):
			queue.append([str(ch), hop + 1])

func clear_bone_gains() -> void:
	bone_gains.clear()
	keyframe_bones.clear()

func set_keyframe_mask(bone_keys: Array) -> void:
	keyframe_bones.clear()
	for bk in bone_keys:
		var s := str(bk)
		if s != "":
			keyframe_bones[s] = true

func apply_state_settings(settings: Dictionary) -> void:
	if bodies.is_empty():
		return
	for key in bodies:
		var body: RigidBody3D = bodies[key]
		if not is_instance_valid(body) or not source.get("bodies", {}).has(key):
			continue
		var spec: Dictionary = source.bodies[key]
		body.angular_damp = float(settings.get("damping", spec.angular_damping))
		if body.physics_material_override != null:
			body.physics_material_override.friction = float(settings.get("friction", spec.friction))
		body.continuous_cd = bool(settings.get("ccd", spec.ccd))

func compute_recovery_yaw() -> float:
	if not is_instance_valid(anchor) or bodies.is_empty():
		return NAN
	var torso: RigidBody3D = null
	for cand in ["Head", "Ribcage", "Chest_M", "UpperTorso02", "Spine2", "Bip01 Spine2", "Spine"]:
		if bodies.has(cand) and is_instance_valid(bodies[cand]) and bodies[cand] != anchor:
			torso = bodies[cand]
			break
	if torso == null:
		return NAN
	var chord: Vector3 = torso.global_position - anchor.global_position
	var dy: float = chord.y
	chord.y = 0.0
	if dy > 0.25 and chord.length() < 0.30:
		var fwd: Vector3 = anchor.global_basis * face_axis
		fwd.y = 0.0
		if fwd.length_squared() > 0.001:
			fwd = fwd.normalized()
			return atan2(-fwd.x, -fwd.z)
	if chord.length_squared() < 0.01:
		return NAN
	chord = chord.normalized()
	var face_up_y: float = (anchor.global_basis * face_axis).y
	var dir := -chord if face_up_y > 0.35 else chord
	return atan2(-dir.x, -dir.z)

func _find_foot_body_key(side: String, explicit_key: String) -> String:
	if explicit_key != "" and bodies.has(explicit_key):
		return explicit_key
	if is_instance_valid(owner) and "graph" in owner and owner.graph is Dictionary:
		var rig_key := str(owner.graph.get("rig", {}).get(side, ""))
		if rig_key != "" and bodies.has(rig_key):
			return rig_key
	var side_low := side.to_lower()
	var short_tok := "_l" if side_low == "left" else "_r"
	for bk in bodies:
		var kl := str(bk).to_lower()
		if (side_low in kl or kl.ends_with(short_tok)) and ("foot" in kl or "ankle" in kl):
			return str(bk)
	return ""

func compute_com_and_balance_error(left_foot_key: String = "", right_foot_key: String = "") -> Vector3:
	if bodies.is_empty():
		last_balance_error = Vector3.ZERO
		return Vector3.ZERO
	var total_mass := 0.0
	var weighted_pos := Vector3.ZERO
	for bk in bodies:
		var b = bodies[bk]
		if b is RigidBody3D and is_instance_valid(b):
			total_mass += b.mass
			weighted_pos += b.global_position * b.mass
	if total_mass <= 0.0001:
		last_balance_error = Vector3.ZERO
		return Vector3.ZERO
	last_com_world = weighted_pos / total_mass
	var lk := _find_foot_body_key("left", left_foot_key)
	var rk := _find_foot_body_key("right", right_foot_key)
	var mid := Vector3.ZERO
	if lk != "" and rk != "":
		mid = (bodies[lk].global_position + bodies[rk].global_position) * 0.5
	elif lk != "":
		mid = bodies[lk].global_position
	elif rk != "":
		mid = bodies[rk].global_position
	elif is_instance_valid(anchor):
		mid = anchor.global_position
	last_support_center = mid
	last_balance_error = Vector3(last_com_world.x - mid.x, 0.0, last_com_world.z - mid.z)
	return last_balance_error

func capture_rest_target_poses(actor_xf: Transform3D) -> Dictionary:
	var targets := {}
	if source.is_empty() or not source.has("bodies"):
		return targets
	var yaw_flip := PI if (is_instance_valid(owner) and "pelvis_compensation" in owner and not is_zero_approx(float(owner.pelvis_compensation))) else 0.0
	var root_xf := actor_xf * Transform3D(Basis(Vector3.UP, yaw_flip), Vector3.ZERO)
	for bk in bodies:
		if not source.bodies.has(bk):
			continue
		var measured := Profile.pose(source.bodies[bk].rest)
		measured.origin.y -= origin_height
		targets[bk] = root_xf * measured
	return targets

func apply_powered_drive(dt: float, target_poses: Dictionary, global_gain: float = 1.0, gravity_comp = 1.0) -> int:
	if bodies.is_empty() or target_poses.is_empty() or dt <= 0.0:
		return 0
	var gc_scale: float = (1.0 if bool(gravity_comp) else 0.0) if gravity_comp is bool else clampf(float(gravity_comp), 0.0, 1.0)
	var bal_err := compute_com_and_balance_error()
	var py := anchor.global_position.y if is_instance_valid(anchor) else 0.0
	var stand_alpha := clampf(1.0 - maxf(0.0, bal_err.length() - 0.10) / 0.35, 0.0, 1.0) * clampf((py - 0.62) / 0.32, 0.0, 1.0)
	var driven := 0
	for bk in bodies:
		var body = bodies[bk]
		if not (body is RigidBody3D) or not is_instance_valid(body) or not target_poses.has(bk):
			continue
		if body.angular_velocity.length() > 12.0:
			body.angular_velocity = body.angular_velocity.limit_length(12.0)
		var tgt: Transform3D = target_poses[bk]
		if keyframe_bones.has(bk):
			var p_err: Vector3 = tgt.origin - body.global_position
			body.linear_velocity = (p_err / maxf(dt, 0.008)).limit_length(12.0)
			var q_kf: Quaternion = (tgt.basis.orthonormalized() * body.global_basis.orthonormalized().inverse()).orthonormalized().get_rotation_quaternion()
			if q_kf.w < 0.0:
				q_kf = Quaternion(-q_kf.x, -q_kf.y, -q_kf.z, -q_kf.w)
			var ang_kf: float = q_kf.get_angle()
			if ang_kf > 0.0005:
				body.angular_velocity = (q_kf.get_axis() * ang_kf / maxf(dt, 0.008)).limit_length(15.0)
			driven += 1
			continue
		var a_i: float = clampf(float(bone_gains.get(bk, 1.0)) * global_gain * drive_strength, 0.0, 1.0)
		if a_i <= 0.005:
			continue
		var jspec: Dictionary = _joint_by_child.get(bk, {})
		var ks := 18.0
		var kd := 2.5
		if not jspec.is_empty():
			var ang_arr: Array = jspec.get("angular", [])
			if not ang_arr.is_empty() and ang_arr[0] is Dictionary:
				ks = maxf(1.0, float(ang_arr[0].get("stiffness", ks)))
				kd = maxf(0.1, float(ang_arr[0].get("damping", kd)))
		var pname: String = str(jspec.get("parent", "")) if not jspec.is_empty() else ""
		var has_parent_joint: bool = pname != "" and bodies.has(pname) and target_poses.has(pname) and is_instance_valid(bodies[pname])
		if has_parent_joint:
			# Relative joint-space PD motor with Newton's 3rd Law action-reaction pair.
			var pbody: RigidBody3D = bodies[pname]
			var rel_target: Basis = ((target_poses[pname] as Transform3D).basis.orthonormalized().inverse() * tgt.basis.orthonormalized()).orthonormalized()
			var desired_b: Basis = (pbody.global_basis.orthonormalized() * rel_target).orthonormalized()
			var q_err: Quaternion = (desired_b * body.global_basis.orthonormalized().inverse()).orthonormalized().get_rotation_quaternion()
			if q_err.w < 0.0:
				q_err = Quaternion(-q_err.x, -q_err.y, -q_err.z, -q_err.w)
			var angle: float = q_err.get_angle()
			var eff_gain: float = a_i * lerpf(0.45, 1.0, stand_alpha)
			var rel_omega: Vector3 = body.angular_velocity - pbody.angular_velocity
			var tau := Vector3.ZERO
			if angle > 0.0005:
				tau += q_err.get_axis() * angle * (ks * eff_gain)
			tau -= rel_omega * (kd * sqrt(maxf(0.05, eff_gain)))
			var max_tau := max_drive_torque * eff_gain
			if tau.length() > max_tau:
				tau = tau.normalized() * max_tau
			body.apply_torque(tau)
			pbody.apply_torque(-tau * 0.65)
		else:
			# Root body upright balance stabilization scaled by stand_alpha so character yields once tipped.
			var root_gain: float = a_i * stand_alpha
			if root_gain > 0.01:
				var q_root: Quaternion = (tgt.basis.orthonormalized() * body.global_basis.orthonormalized().inverse()).orthonormalized().get_rotation_quaternion()
				if q_root.w < 0.0:
					q_root = Quaternion(-q_root.x, -q_root.y, -q_root.z, -q_root.w)
				var ang_r: float = q_root.get_angle()
				var tau_r := Vector3.ZERO
				if ang_r > 0.0005:
					tau_r += q_root.get_axis() * ang_r * (ks * root_gain)
				tau_r -= body.angular_velocity * (kd * sqrt(maxf(0.05, root_gain)))
				var max_tau_r := max_drive_torque * root_gain
				if tau_r.length() > max_tau_r:
					tau_r = tau_r.normalized() * max_tau_r
				body.apply_torque(tau_r)
		if gc_scale > 0.01 and stand_alpha > 0.05 and a_i > 0.2:
			var bl := str(bk).to_lower()
			if not ("foot" in bl or "ankle" in bl):
				body.apply_central_force(Vector3.UP * (body.mass * 9.8 * 0.45 * gc_scale * stand_alpha * a_i))
		driven += 1
	return driven

func _notification(what):
	if what==NOTIFICATION_PREDELETE:
		for rid in constraints: PhysicsServer3D.free_rid(rid)
