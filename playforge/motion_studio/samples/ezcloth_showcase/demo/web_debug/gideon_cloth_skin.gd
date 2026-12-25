extends RefCounted

# Island-isolated 2-column hierarchical bone rig for Gideon's split front/back
# loincloth (M03_LegsCloth_skin03). Zero cross-island parent or skin links.
const PATCH_SIZE := 10

var rest := PackedVector3Array()
var parents := PackedInt32Array()
var indices := PackedInt32Array()
var weights := PackedFloat32Array()
var island_count := 0
var _base := 0
var _component := PackedInt32Array()
var _patches: Array[Dictionary] = []
var _island_meta: Array[Dictionary] = []

func build(actor: RefCounted, base: int) -> bool:
	var points: PackedVector3Array = actor.sim_rest
	var triangles: PackedInt32Array = actor.sim_indices
	var sources: PackedInt32Array = actor.map_src_idx
	var bary: PackedFloat32Array = actor.map_bary_dist
	var vertices: PackedVector3Array = actor.cloak_section.vertices
	var travel: PackedFloat32Array = actor.sim_travel_cm
	var section: Dictionary = actor.cloak_section
	if points.size() < 8 or triangles.is_empty() or vertices.is_empty():
		return false
	if sources.size() != vertices.size() * 3 or bary.size() != vertices.size() * 4:
		return false

	_base = base
	rest.clear()
	parents.clear()
	indices.clear()
	weights.clear()
	_patches.clear()
	_island_meta.clear()

	# Union-Find SimMesh islands.
	var p := PackedInt32Array()
	p.resize(points.size())
	for i in points.size():
		p[i] = i
	for k in range(0, triangles.size(), 3):
		var a: int = triangles[k]
		var b: int = triangles[k + 1]
		var c: int = triangles[k + 2]
		if mini(a, mini(b, c)) < 0 or maxi(a, maxi(b, c)) >= points.size():
			return false
		_uf_union(p, a, b)
		_uf_union(p, a, c)

	var root_to_id := {}
	var islands: Array[PackedInt32Array] = []
	_component.resize(points.size())
	for i in points.size():
		var r := _uf_find(p, i)
		if not root_to_id.has(r):
			root_to_id[r] = islands.size()
			islands.append(PackedInt32Array())
		var iid: int = root_to_id[r]
		_component[i] = iid
		islands[iid].append(i)
	island_count = islands.size()
	if island_count == 0:
		return false

	for id in island_count:
		var members: PackedInt32Array = islands[id]
		if members.size() < 6:
			return false
		var min_y := INF
		var max_y := -INF
		var min_x := INF
		var max_x := -INF
		var avg_z := 0.0
		for vi in members:
			var pt := points[vi]
			min_y = minf(min_y, pt.y)
			max_y = maxf(max_y, pt.y)
			min_x = minf(min_x, pt.x)
			max_x = maxf(max_x, pt.x)
			avg_z += pt.z
		avg_z /= members.size()
		var n_levels := 5 if members.size() >= 75 else 4
		var n_cols := 2
		var first_bone := rest.size()
		var levels := PackedFloat32Array()
		var col_xs := PackedFloat32Array()
		for j in n_levels:
			var ty := float(j) / float(n_levels - 1)
			var y := lerpf(max_y, min_y, ty)
			levels.append(y)
			# Measure horizontal span near this station so outer columns hug tapered hems.
			var row_min_x := INF
			var row_max_x := -INF
			var band := maxf((max_y - min_y) * 0.22, 0.05)
			for vi in members:
				if absf(points[vi].y - y) <= band:
					row_min_x = minf(row_min_x, points[vi].x)
					row_max_x = maxf(row_max_x, points[vi].x)
			if row_min_x > row_max_x:
				row_min_x = min_x
				row_max_x = max_x
			var mid_x := 0.5 * (row_min_x + row_max_x)
			var hw := maxf(0.5 * (row_max_x - row_min_x) * 0.68, 0.025)
			var lx := mid_x - hw
			var rx := mid_x + hw
			col_xs.append_array([lx, rx])
			for col in n_cols:
				var cx := lx if col == 0 else rx
				var target := Vector3(cx, y, avg_z)
				var ranked: Array[Dictionary] = []
				for vi in members:
					ranked.append({"id": vi, "d": points[vi].distance_squared_to(target)})
				ranked.sort_custom(func(a, b): return a.d < b.d)
				var patch_ids := PackedInt32Array()
				var take := mini(PATCH_SIZE, ranked.size())
				for n in take:
					patch_ids.append(ranked[n].id)
				var near := {}
				for vi in patch_ids:
					near[vi] = true
				var patch_tris := PackedInt32Array()
				for k in range(0, triangles.size(), 3):
					var a: int = triangles[k]
					var b: int = triangles[k + 1]
					var c: int = triangles[k + 2]
					if _component[a] == id and (near.has(a) or near.has(b) or near.has(c)):
						patch_tris.append_array(PackedInt32Array([a, b, c]))
				if patch_tris.is_empty():
					return false
				var heights := PackedFloat32Array()
				for vi in patch_ids:
					heights.append(points[vi].y - y)
				var patch := {"ids": patch_ids, "triangles": patch_tris, "heights": heights}
				var frame := _frame(patch, points, Vector3.BACK if avg_z >= 0.0 else Vector3.FORWARD)
				if not frame.is_finite():
					return false
				patch.normal = frame.basis.z
				patch.inverse = frame.affine_inverse()
				_patches.append(patch)
				rest.append(frame.origin)
				parents.append(-1 if j == 0 else first_bone + (j - 1) * n_cols + col)
		_island_meta.append({
			"first": first_bone,
			"levels": levels,
			"n_levels": n_levels,
			"col_xs": col_xs,
		})

	# Skin every render vertex strictly inside its own SimMesh island with body-root seam blend.
	for i in vertices.size():
		var s0: int = sources[i * 3]
		if s0 < 0 or s0 >= points.size():
			return false
		var isl: int = _component[s0]
		var src := Vector3.ZERO
		var total_b := 0.0
		var free := 0.0
		for k in 3:
			var si: int = sources[i * 3 + k]
			var bw: float = bary[i * 4 + k]
			if si < 0 or si >= points.size() or not is_finite(bw):
				return false
			if _component[si] != isl:
				return false
			src += points[si] * bw
			total_b += bw
			if travel[si] > 0.0:
				free += maxf(bw, 0.0)
		if absf(total_b) < 1e-6:
			return false
		src /= total_b
		free = clampf(free, 0.0, 1.0)

		var mix := {}
		# Preserve authored body weights on pinned/transition region so pin_drift_max_mm == 0.
		if free < 0.9999:
			for k in 4:
				var bid: int = section.bones[i * 4 + k]
				var w: float = section.weights[i * 4 + k] * (1.0 - free)
				if w > 0.0:
					mix[bid] = mix.get(bid, 0.0) + w
		if free > 0.0001:
			var meta: Dictionary = _island_meta[isl]
			var first: int = meta.first
			var levels: PackedFloat32Array = meta.levels
			var n_levels: int = meta.n_levels
			var col_xs: PackedFloat32Array = meta.col_xs
			var row := 0
			while row < n_levels - 2 and src.y < levels[row + 1]:
				row += 1
			var ty := clampf(inverse_lerp(levels[row], levels[row + 1], src.y), 0.0, 1.0)
			for r_off in 2:
				var rr := row + r_off
				var wy := (1.0 - ty) if r_off == 0 else ty
				var lx := col_xs[rr * 2]
				var rx := col_xs[rr * 2 + 1]
				var u := clampf(inverse_lerp(lx, rx, src.x), 0.0, 1.0)
				var b_l := _base + first + rr * 2
				var b_r := b_l + 1
				var wl := free * wy * (1.0 - u)
				var wr := free * wy * u
				if wl > 0.0:
					mix[b_l] = mix.get(b_l, 0.0) + wl
				if wr > 0.0:
					mix[b_r] = mix.get(b_r, 0.0) + wr

		var ids := mix.keys()
		ids.sort_custom(func(a, b): return mix[a] > mix[b])
		var wsum := 0.0
		var keep := mini(4, ids.size())
		for k in keep:
			wsum += float(mix[ids[k]])
		if wsum <= 1e-6:
			return false
		for k in 4:
			indices.append(int(ids[k]) if k < keep else 0)
			weights.append(float(mix[ids[k]]) / wsum if k < keep else 0.0)
	return true

func append_pose(palette: Array[Transform3D], points: PackedVector3Array) -> void:
	if points.size() != _component.size():
		return
	for patch in _patches:
		var frame := _frame(patch, points, patch.normal)
		palette.append(frame * patch.inverse)

static func _uf_find(p: PackedInt32Array, x: int) -> int:
	while p[x] != x:
		p[x] = p[p[x]]
		x = p[x]
	return x

static func _uf_union(p: PackedInt32Array, a: int, b: int) -> void:
	var ra := _uf_find(p, a)
	var rb := _uf_find(p, b)
	if ra != rb:
		p[rb] = ra

static func _frame(patch: Dictionary, points: PackedVector3Array, fallback_normal: Vector3) -> Transform3D:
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
