@tool
extends RefCounted
## Deterministic position-only two-bone IK in skeleton space.
## Rotates the chain root and mid; never stretches bones or modifies translations.

const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const EPSILON = 0.000001
const SCALE_TOLERANCE = 0.00001

static func _fail(code: String, message: String) -> Dictionary:
	return {"ok":false, "error":{"code":code,"message":message}, "diagnostics":[]}

static func _vector(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))

static func _array(value: Vector3) -> Array:
	return [value.x, value.y, value.z]

static func _chain_world(bones_by_id: Dictionary, locals: Dictionary, tip_id: String) -> Dictionary:
	var chain: Array = []
	var cur_id = tip_id
	while cur_id != null and bones_by_id.has(cur_id):
		var b: Dictionary = bones_by_id[cur_id]
		chain.append(b)
		cur_id = b.parentId
	var world: Dictionary = {}
	for i in range(chain.size() - 1, -1, -1):
		var b: Dictionary = chain[i]
		var bid = b.id
		var pid = b.parentId
		if pid == null:
			world[bid] = Model.local_transform(locals[bid])
		else:
			world[bid] = world[pid] * Model.local_transform(locals[bid])
	return world

static func _set_world_rotation(locals: Dictionary, bone: Dictionary, world: Dictionary, rotation: Basis) -> void:
	var parent = Basis.IDENTITY if bone.parentId == null else world[bone.parentId].basis.orthonormalized()
	var angles = (parent.inverse() * rotation).orthonormalized().get_euler(EULER_ORDER_ZYX)
	locals[bone.id].rotation = [rad_to_deg(angles.x), rad_to_deg(angles.y), rad_to_deg(angles.z)]

static func _warn(diagnostics: Array, code: String, message: String) -> void:
	diagnostics.append({"level":"warning", "code":code, "message":message})

static func solve(skeleton: Dictionary, original: Dictionary, node: Dictionary) -> Dictionary:
	for field in ["ikRootBone", "ikMidBone", "ikTipBone", "ikTarget", "ikPole"]:
		if not node.has(field): return _fail("IK_INCOMPLETE", "IK Root/Mid/Tip과 Target/Pole을 함께 지정하세요.")
	if not Model._vec(node.ikTarget) or not Model._vec(node.ikPole) or not Model._num(node.get("weight", 1.0), 0, 1):
		return _fail("IK_INVALID_INPUT", "유한한 Target/Pole과 0–1 Weight가 필요합니다.")
	var bones_by_id: Dictionary = {}
	for b in skeleton.bones:
		bones_by_id[str(b.id)] = b
	var root_id := str(node.ikRootBone)
	var mid_id := str(node.ikMidBone)
	var tip_id := str(node.ikTipBone)
	if not bones_by_id.has(root_id) or not bones_by_id.has(mid_id) or not bones_by_id.has(tip_id):
		return _fail("IK_INVALID_CHAIN", "평가 포즈에서 직접 연결된 Root → Mid → Tip 체인을 찾을 수 없습니다.")
	var root_bone: Dictionary = bones_by_id[root_id]
	var mid_bone: Dictionary = bones_by_id[mid_id]
	var tip_bone: Dictionary = bones_by_id[tip_id]
	if mid_bone.parentId != root_bone.id or tip_bone.parentId != mid_bone.id:
		return _fail("IK_INVALID_CHAIN", "평가 포즈에서 직접 연결된 Root → Mid → Tip 체인을 찾을 수 없습니다.")
	# Non-unit scaling changes the geometry after local rotation. Reject it instead
	# of silently changing lengths or claiming a correct solution for scaled rigs.
	var ancestor: Dictionary = tip_bone
	while not ancestor.is_empty():
		if not original.has(ancestor.id) or _vector(original[ancestor.id].scale).distance_to(Vector3.ONE) > SCALE_TOLERANCE:
			return _fail("IK_UNSUPPORTED_SCALE", "IK 체인과 모든 상위 본의 샘플 Scale은 (1,1,1)이어야 합니다: " + str(ancestor.id))
		ancestor = {} if ancestor.parentId == null else bones_by_id.get(str(ancestor.parentId), {})
	var world := _chain_world(bones_by_id, original, tip_id)
	var root_position: Vector3 = world[root_bone.id].origin
	var mid_position: Vector3 = world[mid_bone.id].origin
	var tip_position: Vector3 = world[tip_bone.id].origin
	var first_length = root_position.distance_to(mid_position)
	var second_length = mid_position.distance_to(tip_position)
	if first_length < EPSILON or second_length < EPSILON:
		return _fail("IK_ZERO_LENGTH", "IK의 두 구간은 0보다 큰 길이를 가져야 합니다.")
	var target = _vector(node.ikTarget)
	var pole = _vector(node.ikPole)
	var direction = target - root_position
	var requested_distance = direction.length()
	var diagnostics = []
	if requested_distance < EPSILON:
		direction = tip_position - root_position
		if direction.length() < EPSILON: direction = mid_position - root_position
		_warn(diagnostics, "IK_TARGET_AT_ROOT", "Target이 Root와 겹쳐 기존 체인 방향으로 최소 도달 거리를 사용합니다.")
	direction = direction.normalized()
	var minimum = maxf(absf(first_length - second_length), EPSILON)
	var maximum = first_length + second_length
	var distance = clampf(requested_distance, minimum, maximum)
	var clamped = absf(distance - requested_distance) > EPSILON * 0.5
	if clamped:
		_warn(diagnostics, "IK_TARGET_CLAMPED", "Target이 도달 범위를 벗어나 본 길이를 유지한 가장 가까운 위치로 제한했습니다.")
	var bend = pole - root_position
	bend -= direction * bend.dot(direction)
	if bend.length() < EPSILON:
		bend = mid_position - root_position
		bend -= direction * bend.dot(direction)
		if bend.length() < EPSILON:
			var reference = Vector3.RIGHT if absf(direction.y) > 0.8 else Vector3.UP
			bend = reference - direction * reference.dot(direction)
		_warn(diagnostics, "IK_POLE_FALLBACK", "Pole이 체인 축과 겹쳐 기존 굽힘 또는 결정적인 직교 방향을 사용합니다.")
	bend = bend.normalized()
	var along = (first_length * first_length + distance * distance - second_length * second_length) / (2.0 * distance)
	var height = sqrt(maxf(0.0, first_length * first_length - along * along))
	var solved_mid = root_position + direction * along + bend * height
	var solved_tip = root_position + direction * distance
	# Copy-on-write: only root_bone and mid_bone local entries are mutated by two-bone IK.
	var solved: Dictionary = original.duplicate(false)
	solved[root_bone.id] = original[root_bone.id].duplicate(true)
	solved[mid_bone.id] = original[mid_bone.id].duplicate(true)
	var root_delta = Quaternion((mid_position - root_position).normalized(), (solved_mid - root_position).normalized()).normalized()
	_set_world_rotation(solved, root_bone, world, Basis(root_delta) * world[root_bone.id].basis.orthonormalized())
	var root_parent_xf: Transform3D = Transform3D.IDENTITY if root_bone.parentId == null else world[root_bone.parentId]
	world[root_bone.id] = root_parent_xf * Model.local_transform(solved[root_bone.id])
	world[mid_bone.id] = world[root_bone.id] * Model.local_transform(solved[mid_bone.id])
	world[tip_bone.id] = world[mid_bone.id] * Model.local_transform(solved[tip_bone.id])
	var current_mid: Vector3 = world[mid_bone.id].origin
	var current_tip: Vector3 = world[tip_bone.id].origin
	var mid_delta = Quaternion((current_tip - current_mid).normalized(), (solved_tip - current_mid).normalized()).normalized()
	_set_world_rotation(solved, mid_bone, world, Basis(mid_delta) * world[mid_bone.id].basis.orthonormalized())
	var influence = float(node.get("weight", 1.0))
	if influence < 1.0:
		for bone in [root_bone, mid_bone]:
			var before = Model.local_transform(original[bone.id]).basis.get_rotation_quaternion().normalized()
			var after = Model.local_transform(solved[bone.id]).basis.get_rotation_quaternion().normalized()
			var angles = Basis(before.slerp(after, influence).normalized()).get_euler(EULER_ORDER_ZYX)
			solved[bone.id].rotation = [rad_to_deg(angles.x), rad_to_deg(angles.y), rad_to_deg(angles.z)]
	world[root_bone.id] = root_parent_xf * Model.local_transform(solved[root_bone.id])
	world[mid_bone.id] = world[root_bone.id] * Model.local_transform(solved[mid_bone.id])
	world[tip_bone.id] = world[mid_bone.id] * Model.local_transform(solved[tip_bone.id])
	var actual_tip: Vector3 = world[tip_bone.id].origin
	if not actual_tip.is_finite(): return _fail("IK_NON_FINITE", "IK 결과가 유한한 포즈가 아닙니다.")
	return {"ok":true, "locals":solved, "diagnostics":diagnostics, "info":{
		"root_bone":root_bone.id, "mid_bone":mid_bone.id, "tip_bone":tip_bone.id,
		"target":_array(target), "pole":_array(pole), "tip":_array(actual_tip),
		"tip_distance":actual_tip.distance_to(target), "clamped":clamped, "weight":influence}}
