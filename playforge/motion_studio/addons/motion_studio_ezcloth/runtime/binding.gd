extends RefCounted

# Graphs retain all original fields. The caller chooses the section and supplies
# world-space bone transforms in the same Y-up metres as the ODA player.
static func modifiers(graph: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not graph.get("modifiers") is Dictionary:
		return result
	for entry in graph.modifiers.values():
		if not entry is Dictionary or entry.get("type") != "EzCloth.StaticMesh":
			continue
		if entry.get("version") != 1 or not entry.get("cloth") is Dictionary:
			continue
		if entry.get("enabled", true) == true:
			result.append(entry)
	return result

static func _number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(value)

# The TEN exporter already mirrors Vision Y in UE. UE XYZ maps to Godot XZY.
# Only the local +Z axis of the UE rotator affects a capsule.
static func _axis(rot: Dictionary) -> Vector3:
	var p := deg_to_rad(rot.get("pitch", 0.0))
	var y := deg_to_rad(rot.get("yaw", 0.0))
	var r := deg_to_rad(rot.get("roll", 0.0))
	return Vector3(-cos(r) * sin(p) * cos(y) - sin(r) * sin(y),
			cos(r) * cos(p), -cos(r) * sin(p) * sin(y) + sin(r) * cos(y))

static func colliders(cloth: Dictionary, bones: Dictionary) -> Array:
	var result := []
	if not cloth.get("limits") is Array:
		return result
	for shape in cloth.limits:
		if not shape is Dictionary or shape.get("type") not in ["Sphere", "Capsule", "TaperedCapsule"]:
			continue
		var name: Variant = shape.get("drivingBone", "")
		if not name is String or (name != "" and not bones.has(name)):
			continue
		var bone: Variant = bones.get(name, Transform3D.IDENTITY)
		if not bone is Transform3D or not bone.is_finite():
			continue
		var pos: Variant = shape.get("offsetLocation", {})
		var rot: Variant = shape.get("offsetRotation", {})
		if not pos is Dictionary or not rot is Dictionary:
			continue
		var xyz := [pos.get("x", 0), pos.get("y", 0), pos.get("z", 0)]
		var angles := [rot.get("pitch", 0), rot.get("yaw", 0), rot.get("roll", 0)]
		if not xyz.all(_number) or not angles.all(_number):
			continue
		var length: Variant = 0.0 if shape.type == "Sphere" else shape.get("length")
		# Start is at -Z in UE. Radius0 belongs to the +Z endpoint.
		var ra: Variant = shape.get("radius1" if shape.type == "TaperedCapsule" else "radius")
		var rb: Variant = shape.get("radius0") if shape.type == "TaperedCapsule" else ra
		if not [length, ra, rb].all(_number) or length < 0 or ra < 0 or rb < 0 or maxf(ra, rb) == 0:
			continue
		var center: Vector3 = bone * (Vector3(xyz[0], xyz[2], xyz[1]) * 0.01)
		var half: Vector3 = bone.basis * _axis(rot) * (0.005 * length)
		if center.is_finite() and half.is_finite():
			result.append([center - half, center + half, ra * 0.01, rb * 0.01])
	return result

# Weights and joint indices are flattened, with a uniform stride per vertex.
# Each transform is animated world pose * inverse bind. Skip unweighted padding.
static func skin(vertices: PackedVector3Array, joints: PackedInt32Array,
		weights: PackedFloat32Array, transforms: Array[Transform3D]) -> PackedVector3Array:
	var result := PackedVector3Array()
	if vertices.is_empty() or joints.size() != weights.size() or joints.size() % vertices.size() != 0:
		return result
	@warning_ignore("integer_division")
	var stride := joints.size() / vertices.size()
	result.resize(vertices.size())
	for i in vertices.size():
		var point := Vector3.ZERO
		var total := 0.0
		for k in range(i * stride, (i + 1) * stride):
			var w := weights[k]
			if w == 0.0:
				continue
			var j := joints[k]
			if j < 0 or j >= transforms.size() or w < 0 or not is_finite(w):
				return PackedVector3Array()
			point += (transforms[j] * vertices[i]) * w
			total += w
		if total <= 0 or not point.is_finite():
			return PackedVector3Array()
		result[i] = point / total
	return result

static func _mid(points: PackedVector3Array, row: int, columns: int) -> Vector3:
	@warning_ignore("integer_division")
	var i := row * columns + columns / 2
	return points[i] if columns % 2 else (points[i - 1] + points[i]) * 0.5

# Pass one ribbon per call. Smoothing over adjacent rows ignores ribbon roll
# and preserves the animated twist even if left and right vertices cross.
static func chain_rotations(rest: PackedVector3Array, points: PackedVector3Array,
		columns: int, limit_degrees: float) -> Array[Quaternion]:
	var result: Array[Quaternion] = []
	if columns < 1 or rest.size() != points.size() or rest.size() % columns or not is_finite(limit_degrees):
		return result
	@warning_ignore("integer_division")
	var rows := rest.size() / columns
	var limit := deg_to_rad(limit_degrees)
	for row in range(rows - 1):
		var lo := maxi(0, row - 1)
		var hi := mini(rows - 1, row + 2)
		var a := (_mid(rest, hi, columns) - _mid(rest, lo, columns)).normalized()
		var b := (_mid(points, hi, columns) - _mid(points, lo, columns)).normalized()
		if not a.is_finite() or not b.is_finite() or a.is_zero_approx() or b.is_zero_approx():
			result.append(Quaternion.IDENTITY)
			continue
		var axis := a.cross(b)
		var angle := atan2(axis.length(), a.dot(b))
		if axis.is_zero_approx():
			axis = a.cross(Vector3.UP if absf(a.y) < 0.9 else Vector3.RIGHT)
		result.append(Quaternion(axis.normalized(), minf(angle, limit) if limit > 0 else angle))
	return result

static func chain_poses(animated: Array[Transform3D], rest: PackedVector3Array,
		points: PackedVector3Array, columns: int, limit_degrees: float, alpha := 1.0) -> Array[Transform3D]:
	var result: Array[Transform3D] = []
	var rotations := chain_rotations(rest, points, columns, limit_degrees)
	if animated.size() != rotations.size() or not is_finite(alpha):
		return result
	var blend := clampf(alpha, 0.0, 1.0)
	for i in animated.size():
		var pose := animated[i]
		if i > 0:
			var before := (_mid(rest, i, columns) + _mid(rest, i + 1, columns)) * 0.5
			var after := (_mid(points, i, columns) + _mid(points, i + 1, columns)) * 0.5
			pose.origin = pose.origin.lerp(after + rotations[i] * (pose.origin - before), blend)
		pose.basis = Basis(Quaternion.IDENTITY.slerp(rotations[i], blend)) * pose.basis
		result.append(pose if pose.is_finite() else animated[i])
	return result


## Two bones per band, ordered from the pinned end. Resolve the actual skin
## envelope with the solver's collision set before writing the palette once.
class StripPalette:
	var poses: Array[Transform3D] = []
	var _local: Array[Transform3D] = []
	var _mesh: Mesh
	var _contacts: RefCounted

	func apply(rig: Skeleton3D, first: int, contacts: RefCounted = null, mesh: Mesh = null,
			to_solver := Transform3D.IDENTITY, normal := Vector3.BACK, margin := 0.0, max_step := 0.0) -> void:
		if contacts and mesh and not poses.is_empty():
			if mesh != _mesh or contacts != _contacts:
				var arrays := mesh.surface_get_arrays(0)
				contacts.bind_strip(arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_BONES],
					arrays[Mesh.ARRAY_WEIGHTS], rig.get_bone_count())
				_mesh = mesh
				_contacts = contacts
			_local.resize(poses.size())
			for i in poses.size():
				_local[i] = to_solver * poses[i]
			var shifts: PackedFloat32Array = contacts.project_strip(_local, normal, margin, max_step)
			var axis := to_solver.basis.inverse() * normal.normalized()
			if shifts.size() == (poses.size() >> 1) + 1:
				for i in range(1, poses.size()):
					poses[i].origin += axis * shifts[(i + 1) >> 1]
		for i in poses.size():
			rig.set_bone_pose(first + i, poses[i])
