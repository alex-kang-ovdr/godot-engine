extends RefCounted

# A common stem, then six increasingly close stations on each of three rails.
# The Web renderer appends these joints to the existing body palette.
const LEVELS := [0.065, 0.14, 0.35, 0.525, 0.665, 0.785, 0.88, 0.957]
const COUNT := 20
const NEIGHBORS := 12
const FORK_NEIGHBORS := 40

var parents := PackedInt32Array()
var rest := PackedVector3Array()
var indices := PackedInt32Array()
var weights := PackedFloat32Array()
var _patches: Array[Dictionary] = []
var _widths := PackedFloat32Array()

func build(actor: RefCounted) -> bool:
	var points: PackedVector3Array = actor.sim_rest
	if points.size() < NEIGHBORS or actor.cloak_section.vertices.is_empty():
		return false
	var bounds := AABB(points[0], Vector3.ZERO)
	for p in points:
		bounds = bounds.expand(p)
	if bounds.size.y < 0.001 or bounds.size.x < 0.001:
		return false
	var center := bounds.get_center().x
	var top := bounds.end.y
	var height := bounds.size.y
	for row in LEVELS.size():
		var y: float = top - LEVELS[row] * height
		var width := 0.0
		for p in points:
			if absf(p.y - y) < height * 0.045:
				width = maxf(width, absf(p.x - center))
		# Place the outer rails inside the free edges, including the tapered hem.
		width = maxf(width * 0.78, bounds.size.x * 0.1)
		_widths.append(width)
		for lane in ([0] if row < 2 else [-1, 0, 1]):
			parents.append(row - 1 if row < 3 else rest.size() - 3)
			if not _add_patch(points, Vector2(center + lane * width, y), row):
				return false
	var section: Dictionary = actor.cloak_section
	for i in section.vertices.size():
		var p: Vector3 = section.vertices[i]
		var depth := clampf((top - p.y) / height, LEVELS.front(), LEVELS.back())
		var row := 0
		while row < LEVELS.size() - 2 and LEVELS[row + 1] < depth:
			row += 1
		var t := inverse_lerp(LEVELS[row], LEVELS[row + 1], depth)
		if row == 1:
			# Ease the transition but retain a nonzero slope at either end.
			t = lerpf(t, smoothstep(0.0, 1.0, t), 0.25)
		var free := 0.0
		for k in 3:
			var particle: int = actor.map_src_idx[i * 3 + k]
			if actor.sim_travel_cm[particle] > 0.0:
				free += actor.map_bary_dist[i * 4 + k]
		# Retain authored body weights at the collar. Blend only beside the pins.
		free = clampf(free, 0.0, 1.0)
		var mix_weights := {}
		for k in 4:
			var id: int = section.bones[4*i+k]
			var w: float = section.weights[4*i+k] * (1.0 - free)
			if w > 0:
				mix_weights[id] = mix_weights.get(id, 0.0) + w
		_add_row(mix_weights, actor.bone_names.size(), row, p.x - center, free * (1.0 - t))
		_add_row(mix_weights, actor.bone_names.size(), row+1, p.x - center, free * t)
		var ids := mix_weights.keys()
		ids.sort_custom(func(a, b): return mix_weights[a] > mix_weights[b])
		var total := 0.0
		for k in mini(4, ids.size()):
			total += mix_weights[ids[k]]
		if total <= 0.0:
			return false
		for k in 4:
			indices.append(ids[k] if k < ids.size() else 0)
			weights.append(mix_weights[ids[k]] / total if k < ids.size() else 0.0)
	return true

func _add_row(mix_weights: Dictionary, base: int, row: int, x: float, amount: float) -> void:
	if amount <= 0:
		return
	if row < 2:
		mix_weights[base + row] = amount
		return
	var middle := base + 3 + (row - 2) * 3
	var u := clampf(x / _widths[row], -1.0, 1.0)
	mix_weights[middle] = amount * (1.0 - absf(u))
	mix_weights[middle + (1 if u > 0 else -1)] = amount * absf(u)

# Precompute a local least-squares plane. A small patch smooths the rotation
# across triangle boundaries and avoids a flipped pose from one folded face.
func _add_patch(points: PackedVector3Array, target: Vector2, row: int) -> bool:
	# The stem carries both shoulders. Fit across the width instead of
	# extrapolating a narrow central fold all the way to the outer edges.
	var count := mini(FORK_NEIGHBORS, points.size()) if row <= 3 else NEIGHBORS
	var x_scale := 0.2 if row < 2 else 1.0
	var ids: Array[int] = []
	var distances := PackedFloat32Array()
	for i in points.size():
		var d := Vector2((points[i].x - target.x) * x_scale, points[i].y - target.y).length_squared()
		var pos := distances.bsearch(d)
		if pos >= count:
			continue
		ids.insert(pos, i)
		distances.insert(pos, d)
		if ids.size() > count:
			ids.pop_back()
			distances.resize(count)
	var origin := Vector3.ZERO
	for i in ids:
		origin += points[i]
	origin /= count
	var xx := 0.0
	var xy := 0.0
	var yy := 0.0
	for i in ids:
		var offset := points[i] - origin
		xx += offset.x * offset.x
		xy += offset.x * offset.y
		yy += offset.y * offset.y
	var det := xx * yy - xy * xy
	if det < 1e-12:
		return false
	var gradients := PackedVector2Array()
	for i in ids:
		var offset := points[i] - origin
		gradients.append(Vector2(yy * offset.x - xy * offset.y, xx * offset.y - xy * offset.x) / det)
	var patch := {"ids":PackedInt32Array(ids), "gradients":gradients}
	var frame := _frame(patch, points, Basis.IDENTITY)
	patch.inverse = frame.affine_inverse()
	_patches.append(patch)
	rest.append(frame.origin)
	return true

static func _frame(patch: Dictionary, points: PackedVector3Array, fallback: Basis) -> Transform3D:
	var origin := Vector3.ZERO
	var dx := Vector3.ZERO
	var dy := Vector3.ZERO
	var ids: PackedInt32Array = patch.ids
	var gradients: PackedVector2Array = patch.gradients
	for k in ids.size():
		var p := points[ids[k]]
		origin += p
		dx += p * gradients[k].x
		dy += p * gradients[k].y
	var normal := dx.cross(dy)
	var basis := fallback
	if normal.length_squared() > 1e-8 and dx.length_squared() > 1e-8:
		var x := dx.normalized()
		var z := normal.normalized()
		basis = Basis(x, z.cross(x), z)
	return Transform3D(basis, origin / ids.size())

func append_pose(palette: Array[Transform3D], points: PackedVector3Array) -> void:
	var base := palette.size()
	for patch in _patches:
		var inverse: Transform3D = patch.inverse
		palette.append(_frame(patch, points, inverse.basis.transposed()) * inverse)
	# Share twist only at the fork. Rotate about each sampled joint, keeping
	# its position on the sheet and leaving the three lower rails independent.
	var center := palette[base + 3]
	for i in [2, 4]:
		var joint := palette[base + i]
		var pivot := joint * rest[i]
		joint.basis = joint.basis.slerp(center.basis, 0.65)
		joint.origin = pivot - joint.basis * rest[i]
		palette[base + i] = joint
