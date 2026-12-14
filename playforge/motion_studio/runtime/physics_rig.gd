extends RefCounted

const Profile = preload("physics_profile.gd")
var anchor: RigidBody3D
var face_axis: Vector3
var origin_height: float
var gravity_resume := {}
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

func load_profile(path: String) -> String:
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	var error := Profile.validate(data)
	if error: return error
	source = data
	slots = source.bodies.keys().filter(func(id): return source.bodies[id].simulated)
	face_axis = Profile.vector(source.face_axis).normalized()
	origin_height = Profile.vector(source.bodies[source.origin].rest).y
	return ""

func prepare(actor: CharacterBody3D, rig: Skeleton3D):
	owner = actor
	skeleton = rig
	bone_names = actor.graph.get("bones",{})
	body_names.clear()
	offsets.clear()
	var root := owner.global_transform*Transform3D(Basis(Vector3.UP,PI),Vector3.ZERO)
	for key in slots:
		var idx := rig.find_bone(bone_names.get(key,key))
		body_names[idx] = key
		var measured := Profile.pose(source.bodies[key].rest)
		measured.origin.y -= origin_height
		var start := root.affine_inverse()*rig.global_transform*rig.get_bone_global_pose(idx)
		offsets[key] = measured.affine_inverse()*start

func bone(key: String) -> Transform3D:
	return skeleton.global_transform*skeleton.get_bone_global_pose(skeleton.find_bone(bone_names.get(key,key)))

func start(speed: Vector3, settings: Dictionary):
	old_layer = owner.collision_layer
	old_mask = owner.collision_mask
	owner.collision_layer = 0
	owner.collision_mask = 0
	group = Node3D.new()
	group.name = "Articulation"
	group.top_level = true
	owner.add_child(group)
	var tensors := {}
	var dt := 1.0/Engine.physics_ticks_per_second
	var stiffness: float = minf(speed.length()/source.drive_speed,1.0)*source.drive_stiffness
	var rate: float = settings.get("drive",1.0)*stiffness*dt/(1.0+stiffness*dt*dt)
	for key in slots:
		var spec: Dictionary = source.bodies[key]
		var body := RigidBody3D.new()
		body.name = key
		body.disable_mode = CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE
		body.mass = spec.mass
		body.gravity_scale = settings.gravity/float(ProjectSettings.get_setting("physics/3d/default_gravity")) if spec.gravity else 0.0
		if spec.gravity and speed.y<=source.gravity_cutoff:
			gravity_resume[key] = body.gravity_scale
			body.gravity_scale = 0.0
		body.linear_velocity = speed
		body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		body.linear_damp = spec.linear_damping
		body.angular_damp = settings.get("damping",spec.angular_damping)
		body.collision_layer = 2
		body.collision_mask = 3
		body.physics_material_override = PhysicsMaterial.new()
		body.physics_material_override.friction = settings.get("friction",spec.friction)
		body.physics_material_override.bounce = spec.restitution
		body.continuous_cd = settings.get("ccd",spec.ccd)
		body.transform = bone(key)*offsets[key].affine_inverse()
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
	anchor = bodies[source.anchor]
	for pair in source.exclusions:
		if bodies.has(pair[0]) and bodies.has(pair[1]):
			bodies[pair[0]].add_collision_exception_with(bodies[pair[1]])
	for joint in source.joints:
		if bodies.has(joint.child) and bodies.has(joint.parent): connect_joint(joint,tensors,rate)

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
		var limit := deg_to_rad(angular.degrees) if angular.motion=="limited" else 0.0
		PhysicsServer3D.generic_6dof_joint_set_flag(joint,axis,PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT,spec.linear[axis]!="free")
		PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_LINEAR_LOWER_LIMIT,-distance)
		PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_LINEAR_UPPER_LIMIT,distance)
		PhysicsServer3D.generic_6dof_joint_set_flag(joint,axis,PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT,angular.motion!="free")
		PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_ANGULAR_LOWER_LIMIT,-limit)
		PhysicsServer3D.generic_6dof_joint_set_param(joint,axis,PhysicsServer3D.G6DOF_JOINT_ANGULAR_UPPER_LIMIT,limit)
	var left: Basis = tensors[spec.child]
	var right: Basis = tensors[spec.parent]
	var impulse := Basis(left.x+right.x,left.y+right.y,left.z+right.z).inverse()*correction
	child.angular_velocity += left*impulse
	parent.angular_velocity -= right*impulse

func sync():
	# 진입 후 비시뮬레이션 기준 본의 속도는 0이므로 다음 틱에 중력을 복원한다.
	for key in gravity_resume: bodies[key].gravity_scale = gravity_resume[key]
	gravity_resume.clear()
	var inv := skeleton.global_transform.affine_inverse()
	# 부모 본을 먼저 반영해 자식의 로컬 포즈를 계산한다.
	for i in skeleton.get_bone_count():
		if body_names.has(i):
			var key: String = body_names[i]
			skeleton.set_bone_global_pose(i,inv*bodies[key].global_transform*offsets[key])

func release():
	if bodies.is_empty(): return
	for rid in constraints: PhysicsServer3D.free_rid(rid)
	constraints.clear()
	gravity_resume.clear()
	owner.collision_layer = old_layer
	owner.collision_mask = old_mask
	anchor = null
	group.free()
	bodies.clear()
	skeleton.reset_bone_poses()

func _notification(what):
	if what==NOTIFICATION_PREDELETE:
		for rid in constraints: PhysicsServer3D.free_rid(rid)
