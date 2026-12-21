extends RefCounted

# API 1 adapter for the joint-only ODA preview. The generated auxiliary bones
# follow the sampled head and pelvis. Skinned models use the same modifier directly.
const Solver := preload("kawaii_physics_modifier.gd")
const Profile := preload("kawaii_profile.gd")
const SEGMENT := 0.085
const HAIR := Color("ffbd67")
const SKIRT := Color("bb91ff")
var points := PackedVector3Array()
var skeleton: Skeleton3D
var modifier: Solver
var profile: Profile
var _strands: Array[PackedInt32Array] = []

func _joint(id: String, parent: int, offset: Vector3) -> int:
	var index := skeleton.add_bone(id)
	if parent >= 0:
		skeleton.set_bone_parent(index, parent)
	skeleton.set_bone_rest(index, Transform3D(Basis.IDENTITY, offset))
	return index

func _strand(id: String, parent: int, start: Vector3, step: Vector3, count: int) -> void:
	var indices := PackedInt32Array([_joint(id, parent, start)])
	for i in range(1, count):
		indices.append(_joint("%s_%d" % [id, i], indices[-1], step))
	_strands.append(indices)

func build(host: Node) -> void:
	skeleton = Skeleton3D.new()
	host.add_child(skeleton)
	_strands.clear()
	var head := _joint("Head", -1, Vector3(0, 1.5, 0))
	var hips := _joint("LowerTorso", -1, Vector3(0, 0.9, 0))
	for sign_x in [-1, 1]:
		_strand("TailL" if sign_x < 0 else "TailR", head,
			Vector3(0.115 * sign_x, 0.14, -0.08), Vector3.DOWN * SEGMENT, 6)
	var roots: Array[String] = []
	for i in 8:
		var radial := Vector3.RIGHT.rotated(Vector3.UP, TAU * i / 8)
		roots.append("Skirt%d" % i)
		_strand(roots[-1], hips, radial * 0.155, radial * 0.035 + Vector3.DOWN * 0.095, 4)
	skeleton.reset_bone_poses()
	modifier = Solver.new()
	modifier.active = false # the host owns the fixed step, including seeks
	skeleton.add_child(modifier)
	profile = Profile.new()
	profile.decode({"schemaVersion": 6, "modifiers": [
		{"id": "hair", "name": "Twin tails", "rootBone": "TailL", "additionalRootBones": ["TailR"],
			"damping": 0.14, "stiffness": 0.10, "limitAngle": 45, "radius": 1.0, "dummyBoneLength": 0,
			"limits": [{"type": "Sphere", "drivingBone": "Head", "radius": 9, "offsetLocation": {"z": 9}}]},
		{"id": "skirt", "name": "Skirt", "rootBone": roots[0], "additionalRootBones": roots.slice(1),
			"autoSiblingNet": true, "autoSiblingNetClosedLoop": true, "boneConstraintSubdivisionCount": 2,
			"stiffness": 0.16, "limitAngle": 35, "radius": 1.2, "dummyBoneLength": 0,
			"limits": [{"type": "TaperedCapsule", "drivingBone": "LowerTorso", "radius0": 14, "radius1": 10,
				"length": 24, "offsetLocation": {"z": -12}}]}
	]})
	modifier.profile = profile

func advance(pose: Dictionary, dt: float, restart: bool) -> void:
	skeleton.reset_bone_poses()
	skeleton.set_bone_pose_position(0, pose.Head)
	skeleton.set_bone_pose_position(1, pose.LowerTorso)
	if restart:
		modifier.reset_dynamics()
	modifier.step_simulation(dt)
	points.clear()
	for index in _strands.front():
		points.append(skeleton.get_bone_global_pose(index).origin)

func preview(pose: Dictionary, _height: float, dt: float, restart: bool, bone: Callable, _mesh: ImmediateMesh) -> String:
	if not is_instance_valid(skeleton):
		build(bone.get_object())
	advance(pose, dt, restart)
	for i in _strands.size():
		var strand := _strands[i]
		var previous := skeleton.get_bone_global_pose(strand[0]).origin
		for j in range(1, strand.size()):
			var point := skeleton.get_bone_global_pose(strand[j]).origin
			bone.call(previous, point, 0.019 if i < 2 else 0.012, HAIR if i < 2 else SKIRT)
			previous = point
	return ""
