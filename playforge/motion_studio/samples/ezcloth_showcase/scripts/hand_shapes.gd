extends RefCounted
## Builds one oriented palm box and three native capsules along each finger.
const ChestProfile = preload("res://scripts/ezcloth_profiles/chest.gd")

var shapes: Array[Dictionary] = []
var bones := PackedInt32Array()
var children := PackedInt32Array()
var local_offsets := PackedVector3Array()
var local_bases: Array[Basis] = []

# Skinned hand envelopes in the knuckle frame. Shared radii at each joint
# keep the thumb continuous as it curls across the palm.
const THUMB_EVE = ChestProfile.HAND.thumbRadii.eve
const THUMB_TACHY = ChestProfile.HAND.thumbRadii.tachy

func build(rig: Skeleton3D, side: String, source_offset: int, role: String) -> bool:
	shapes.clear()
	bones.clear()
	children.clear()
	local_offsets.clear()
	local_bases.clear()
	var hand_id := rig.find_bone("Bip001-" + side + "-Hand")
	if hand_id < 0: return false
	var hand := rig.get_bone_global_rest(hand_id)
	var knuckle_ids := PackedInt32Array()
	for finger in range(5):
		var id := rig.find_bone("Bip001-%s-Finger%d" % [side, finger])
		if id < 0: return false
		knuckle_ids.append(id)
	var knuckles: Array[Vector3] = []
	for id in knuckle_ids: knuckles.append(hand.affine_inverse() * rig.get_bone_global_rest(id).origin)
	var frame: Dictionary = ChestProfile.HAND.frame
	var palm_axis := knuckles[frame.palmAxisKnuckle].normalized()
	var width_axis := knuckles[frame.widthAxisHigh] - knuckles[frame.widthAxisLow]
	width_axis = (width_axis - palm_axis * width_axis.dot(palm_axis)).normalized()
	if palm_axis.length_squared() < frame.axisMinLengthSq or width_axis.length_squared() < frame.axisMinLengthSq: return false
	var depth_axis := width_axis.cross(palm_axis).normalized()
	var palm_basis := Basis(width_axis, palm_axis, depth_axis)
	var thumb_sign := signf(knuckles[frame.thumbFinger].dot(depth_axis))
	# In the knuckle frame, +X points to the little finger. The angled
	# wrist edge leaves room for the incident forearm capsule.
	var palm: Dictionary = ChestProfile.HAND.palm
	var half: Vector3 = palm.eveHalf
	var offset: Vector3 = palm.eveOffset * Vector3(1,1,thumb_sign)
	if role == "tachy":
		half = palm.tachyHalf
		offset = palm.tachyOffset * Vector3(1,1,thumb_sign)
	offset.y += knuckles[frame.palmAxisKnuckle].length() * frame.palmOffsetKnuckleScale
	var center := palm_basis * offset
	if role == "tachy":
		palm_basis *= Basis(Vector3.BACK, palm.tachyAngle)
	var radii := THUMB_TACHY if role == "tachy" else THUMB_EVE
	# The angled Tachy box overlaps the wrist. Keep vertex contacts there
	# without projecting triangle centroids back into the forearm.
	_add(hand_id, -1, source_offset, {
		"type": "box", "halfExtents": half,
		"virtualCollisionPointCollisionEnabled": role != "tachy" or not palm.tachyVertexContacts,
	}, center)
	local_bases.append(palm_basis)
	for finger in range(5):
		var prefix := "Bip001-%s-Finger%d" % [side, finger]
		var ids := [rig.find_bone(prefix), rig.find_bone(prefix + "1"), rig.find_bone(prefix + "2")]
		if -1 in ids: return false
		for segment in 3:
			var id: int = ids[segment]
			var next: int = ids[segment + 1] if segment < 2 else -1
			var a := rig.get_bone_global_rest(id).origin
			var b := rig.get_bone_global_rest(next).origin if next >= 0 else a + (a - rig.get_bone_global_rest(ids[1]).origin) * ChestProfile.HAND.finger.terminalLengthScale
			var length := a.distance_to(b)
			var finger_shape: Dictionary = ChestProfile.HAND.finger
			if length < finger_shape.minLength: return false
			var radius := clampf(length * finger_shape.radiusScale, finger_shape.minRadius, finger_shape.maxRadius)
			var end_local := rig.get_bone_global_rest(id).basis.inverse() * (b - a)
			var shape := {"type":"capsule", "height":length, "radius":radius, "tipVector":end_local}
			if finger == 0:
				shape.type = "taperedCapsule"
				shape.radius = radii[segment]
				shape.endRadius = radii[segment + 1]
			_add(id, next, source_offset, shape, Vector3.ZERO)
			local_bases.append(Basis.IDENTITY)
	return true

func _add(bone: int, child: int, source_offset: int, shape: Dictionary, local_offset: Vector3) -> void:
	shape.isHand = true
	shape.source = source_offset + shapes.size()
	shapes.append(shape)
	bones.append(bone)
	children.append(child)
	local_offsets.append(local_offset)

func update(rig: Skeleton3D, world: Transform3D, poses: Array[Transform3D], driver_poses: Array[Transform3D], offset: int) -> void:
	for i in shapes.size():
		var joint := world * rig.get_bone_global_pose(bones[i])
		var pose: Transform3D
		if shapes[i].type == "box":
			pose = Transform3D(joint.basis.orthonormalized() * local_bases[i], joint * local_offsets[i])
		else:
			var end: Vector3 = world * rig.get_bone_global_pose(children[i]).origin if children[i] >= 0 else joint * shapes[i].tipVector
			var axis: Vector3 = end - joint.origin
			pose = Transform3D(Basis(Quaternion(Vector3.UP, axis.normalized())), (joint.origin + end) * 0.5)
		poses[offset + i] = pose
		driver_poses[offset + i] = pose
