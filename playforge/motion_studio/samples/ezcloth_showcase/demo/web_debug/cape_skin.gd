extends RefCounted

# 3-column upper shoulder rows (2x3=6), then six increasingly close stations
# across 5 lower rails (6x5=30) = 36 total bones. Greatly reduces fork strain
# and covers the flared outer hem without pulling edges toward 3 narrow rails.
const LEVELS := [0.065, 0.14, 0.35, 0.525, 0.665, 0.785, 0.88, 0.957]
const UPPER_LANES := [-0.75, 0.0, 0.75]
const LOWER_LANES := [-1.0, -0.5, 0.0, 0.5, 1.0]
const COUNT := 36
const NEIGHBORS := 10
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
			if absf(p.y - y) < height * 0.05:
				width = maxf(width, absf(p.x - center))
		# Cover flared hem edges tightly to eliminate outer-edge overshoot.
		width = maxf(width * 0.80, bounds.size.x * 0.12)
		_widths.append(width)
		if row < 2:
			for li in UPPER_LANES.size():
				var lane: float = UPPER_LANES[li]
				parents.append(-1 if row == 0 else li)
				if not _add_patch(points, Vector2(center + lane * width, y), row):
					return false
		else:
			for li in LOWER_LANES.size():
				var lane: float = LOWER_LANES[li]
				if row == 2:
					var par_col := 0 if li <= 1 else (2 if li >= 3 else 1)
					parents.append(3 + par_col)
				else:
					parents.append(rest.size() - LOWER_LANES.size())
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
			t = lerpf(t, smoothstep(0.0, 1.0, t), 0.25)
		var free := 0.0
		for k in 3:
			var particle: int = actor.map_src_idx[i * 3 + k]
			if actor.sim_travel_cm[particle] > 0.0:
				free += actor.map_bary_dist[i * 4 + k]
		free = clampf(free, 0.0, 1.0)
		var mix_weights := {}
		for k in 4:
			var id: int = section.bones[4 * i + k]
			var w: float = section.weights[4 * i + k] * (1.0 - free)
			if w > 0:
				mix_weights[id] = mix_weights.get(id, 0.0) + w
		_add_row(mix_weights, actor.bone_names.size(), row, p.x - center, free * (1.0 - t))
		_add_row(mix_weights, actor.bone_names.size(), row + 1, p.x - center, free * t)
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
	if amount <= 0.0:
		return
	var u := clampf(x / _widths[row], -1.0, 1.0)
	if row < 2:
		var row_base := base + row * 3
		if u <= 0.0:
			var f := clampf((u + 0.75) / 0.75, 0.0, 1.0)
			mix_weights[row_base] = mix_weights.get(row_base, 0.0) + amount * (1.0 - f)
			mix_weights[row_base + 1] = mix_weights.get(row_base + 1, 0.0) + amount * f
		else:
			var f := clampf(u / 0.75, 0.0, 1.0)
			mix_weights[row_base + 1] = mix_weights.get(row_base + 1, 0.0) + amount * (1.0 - f)
			mix_weights[row_base + 2] = mix_weights.get(row_base + 2, 0.0) + amount * f
		return
	var row_base := base + 6 + (row - 2) * 5
	var pos := clampf((u + 1.0) * 2.0, 0.0, 4.0)
	var i0 := mini(int(floor(pos)), 3)
	var f := pos - float(i0)
	mix_weights[row_base + i0] = mix_weights.get(row_base + i0, 0.0) + amount * (1.0 - f)
	mix_weights[row_base + i0 + 1] = mix_weights.get(row_base + i0 + 1, 0.0) + amount * f

func _add_patch(points: PackedVector3Array, target: Vector2, row: int) -> bool:
	var count := mini(FORK_NEIGHBORS, points.size()) if row <= 2 else NEIGHBORS
	var x_scale := 0.55 if row < 2 else 1.0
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
	var patch := {"ids": PackedInt32Array(ids), "gradients": gradients}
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
	# Smooth fork-band twist around each row center so outer rails never
	# counter-rotate across the 3->5 rail transition (rows 1 and 2).
	var row1_center := palette[base + 4]
	for i in [3, 5]:
		var joint := palette[base + i]
		var pivot := joint * rest[i]
		joint.basis = joint.basis.slerp(row1_center.basis, 0.50)
		joint.origin = pivot - joint.basis * rest[i]
		palette[base + i] = joint
	var row2_center := palette[base + 8]
	for pair in [[6, 0.65], [7, 0.40], [9, 0.40], [10, 0.65]]:
		var i: int = pair[0]
		var w: float = pair[1]
		var joint := palette[base + i]
		var pivot := joint * rest[i]
		joint.basis = joint.basis.slerp(row2_center.basis, w)
		joint.origin = pivot - joint.basis * rest[i]
		palette[base + i] = joint
	# Align lower-rail bone axes with actual parent->child chain vectors so
	# bone orientations stream along strong wind while preserving surface twist.
	for i in range(6, 31):
		var child := i + 5
		var p_pos := palette[base + i] * rest[i]
		var c_pos := palette[base + child] * rest[child]
		var r_seg := rest[child] - rest[i]
		var cur_seg := c_pos - p_pos
		if r_seg.length_squared() < 1e-8 or cur_seg.length_squared() < 1e-8:
			continue
		var cur_dir: Vector3 = (palette[base + i].basis * r_seg).normalized()
		var tgt_dir := cur_seg.normalized()
		var d := clampf(cur_dir.dot(tgt_dir), -1.0, 1.0)
		if d < 0.9999 and d > -0.999:
			var swing := Quaternion(cur_dir, tgt_dir)
			var w := 0.55 if i < 11 else 0.92
			var q_delta := Quaternion.IDENTITY.slerp(swing, w)
			var joint := palette[base + i]
			joint.basis = (Basis(q_delta) * joint.basis).orthonormalized()
			joint.origin = p_pos - joint.basis * rest[i]
			palette[base + i] = joint
