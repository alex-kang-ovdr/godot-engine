extends RefCounted

const ISLANDS := 4
const BONES_PER_ISLAND := 5
const PATCH_SIZE := 12

var rest := PackedVector3Array()
var parents := PackedInt32Array()
var indices := PackedInt32Array()
var weights := PackedFloat32Array()
var _base := 0
var _component := PackedInt32Array()
var _levels: Array[PackedFloat32Array] = []
var _patches: Array[Dictionary] = []

func build(actor: RefCounted, base: int) -> bool:
	var points: PackedVector3Array = actor.sim_rest
	var triangles: PackedInt32Array = actor.sim_indices
	var sources: PackedInt32Array = actor.map_src_idx
	var bary: PackedFloat32Array = actor.map_bary_dist
	var vertices: PackedVector3Array = actor.cloak_section.vertices
	if points.size() != ISLANDS * 36 or triangles.is_empty() or vertices.is_empty():
		return false
	if sources.size() != vertices.size() * 3 or bary.size() != vertices.size() * 4:
		return false
	_base = base
	var adjacency: Array[Array] = []
	for i in points.size():
		adjacency.append([])
	for k in range(0, triangles.size(), 3):
		var a: int = triangles[k]
		var b: int = triangles[k + 1]
		var c: int = triangles[k + 2]
		if mini(a, mini(b, c)) < 0 or maxi(a, maxi(b, c)) >= points.size():
			return false
		for pair in [Vector2i(a, b), Vector2i(b, c), Vector2i(c, a)]:
			if pair.y not in adjacency[pair.x]: adjacency[pair.x].append(pair.y)
			if pair.x not in adjacency[pair.y]: adjacency[pair.y].append(pair.x)
	_component.resize(points.size())
	_component.fill(-1)
	var islands: Array[PackedInt32Array] = []
	for start in points.size():
		if _component[start] >= 0:
			continue
		var id := islands.size()
		var queue := [start]
		var members := PackedInt32Array()
		_component[start] = id
		var cursor := 0
		while cursor < queue.size():
			var current: int = queue[cursor]
			cursor += 1
			members.append(current)
			for other in adjacency[current]:
				if _component[other] < 0:
					_component[other] = id
					queue.append(other)
		islands.append(members)
	if islands.size() != ISLANDS:
		return false
	for id in ISLANDS:
		if islands[id].size() != 36:
			return false
		var min_y := INF
		var max_y := -INF
		var center_x := 0.0
		var center_z := 0.0
		for vertex in islands[id]:
			var p := points[vertex]
			min_y = minf(min_y, p.y)
			max_y = maxf(max_y, p.y)
			center_x += p.x
			center_z += p.z
		center_x /= islands[id].size()
		center_z /= islands[id].size()
		if max_y - min_y < 0.05:
			return false
		var levels := PackedFloat32Array()
		var first_bone := rest.size()
		for j in BONES_PER_ISLAND:
			var y := lerpf(max_y, min_y, float(j) / float(BONES_PER_ISLAND - 1))
			levels.append(y)
			var target := Vector3(center_x, y, center_z)
			var ranked: Array[Dictionary] = []
			for vertex in islands[id]:
				ranked.append({"id":vertex, "d":points[vertex].distance_squared_to(target)})
			ranked.sort_custom(func(a, b): return a.d < b.d)
			var patch_ids := PackedInt32Array()
			for n in mini(PATCH_SIZE, ranked.size()):
				patch_ids.append(ranked[n].id)
			var patch_triangles := PackedInt32Array()
			var near := {}
			for vertex in patch_ids: near[vertex] = true
			for k in range(0, triangles.size(), 3):
				var a: int = triangles[k]
				var b: int = triangles[k + 1]
				var c: int = triangles[k + 2]
				if _component[a] == id and (near.has(a) or near.has(b) or near.has(c)):
					patch_triangles.append_array(PackedInt32Array([a, b, c]))
			if patch_triangles.is_empty():
				return false
			var heights := PackedFloat32Array()
			for vertex in patch_ids:
				heights.append(points[vertex].y - y)
			var patch := {"ids":patch_ids, "triangles":patch_triangles, "heights":heights}
			var frame := _frame(patch, points, Vector3.BACK)
			if not frame.is_finite():
				return false
			patch.normal = frame.basis.z
			patch.inverse = frame.affine_inverse()
			_patches.append(patch)
			rest.append(frame.origin)
			parents.append(-1 if j == 0 else first_bone + j - 1)
		_levels.append(levels)
	for i in vertices.size():
		var src := Vector3.ZERO
		var total := 0.0
		var island := -1
		for k in 3:
			var source: int = sources[i * 3 + k]
			var amount: float = bary[i * 4 + k]
			if source < 0 or source >= points.size() or not is_finite(amount):
				return false
			var source_island: int = _component[source]
			if island < 0: island = source_island
			elif island != source_island: return false
			src += points[source] * amount
			total += amount
		if island < 0 or absf(total) < 0.000001:
			return false
		src /= total
		var levels := _levels[island]
		var pos := 0
		while pos < BONES_PER_ISLAND - 2 and src.y < levels[pos + 1]:
			pos += 1
		var t := clampf(inverse_lerp(levels[pos], levels[pos + 1], src.y), 0.0, 1.0)
		var joint := _base + island * BONES_PER_ISLAND + pos
		indices.append_array([joint, joint + 1, 0, 0])
		weights.append_array([1.0 - t, t, 0.0, 0.0])
	return true

func append_pose(palette: Array[Transform3D], points: PackedVector3Array) -> void:
	if points.size() != _component.size():
		return
	for patch in _patches:
		var frame := _frame(patch, points, patch.normal)
		palette.append(frame * patch.inverse)

func _frame(patch: Dictionary, points: PackedVector3Array, fallback_normal: Vector3) -> Transform3D:
	var origin := Vector3.ZERO
	var ids: PackedInt32Array = patch.ids
	for id in ids:
		origin += points[id]
	origin /= ids.size()
	var normal := Vector3.ZERO
	var tris: PackedInt32Array = patch.triangles
	for k in range(0, tris.size(), 3):
		var a: Vector3 = points[tris[k]]
		var b: Vector3 = points[tris[k + 1]]
		var c: Vector3 = points[tris[k + 2]]
		normal += (b - a).cross(c - a)
	if normal.length_squared() < 1e-12:
		normal = fallback_normal
	else:
		normal = normal.normalized()
	# Use material-space height to track the panel's longitudinal direction
	# even when it swings past horizontal during a dash.
	var tangent := Vector3.ZERO
	for k in ids.size():
		tangent += (points[ids[k]] - origin) * patch.heights[k]
	tangent = tangent.slide(normal)
	if tangent.length_squared() < 1e-8:
		tangent = (Vector3.RIGHT if absf(normal.x) < 0.9 else Vector3.UP).slide(normal)
	tangent = tangent.normalized()
	var lateral := tangent.cross(normal).normalized()
	normal = lateral.cross(tangent).normalized()
	return Transform3D(Basis(lateral, tangent, normal), origin)
