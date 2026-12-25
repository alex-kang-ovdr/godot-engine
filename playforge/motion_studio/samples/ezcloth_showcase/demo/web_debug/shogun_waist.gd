extends RefCounted

# 4 independent waist-cloth islands x 4 vertical levels x 2 lateral columns = 32 bones.
# Blends authored body weights at pinned roots so pin_drift_max_mm stays 0.0mm.
const ISLANDS := 4
const LEVELS_PER_ISLAND := 4
const COLS_PER_ISLAND := 2
const BONES_PER_ISLAND := LEVELS_PER_ISLAND * COLS_PER_ISLAND
const PATCH_SIZE := 10
# M16's free rows allow 85 cm. Blend the intermediate waistband row
# with its original body weights once, before keeping the four strongest slots.
const FULL_WAIST_TRAVEL_CM := 85.0

var rest := PackedVector3Array()
var parents := PackedInt32Array()
var indices := PackedInt32Array()
var weights := PackedFloat32Array()
var _base := 0
var _component := PackedInt32Array()
var _patches: Array[Dictionary] = []
var _island_meta: Array[Dictionary] = []

func build(actor: RefCounted, base: int) -> bool:
	var points: PackedVector3Array = actor.sim_rest
	var triangles: PackedInt32Array = actor.sim_indices
	var sources: PackedInt32Array = actor.map_src_idx
	var bary: PackedFloat32Array = actor.map_bary_dist
	var section: Dictionary = actor.cloak_section
	var vertices: PackedVector3Array = section.vertices
	var travel: PackedFloat32Array = actor.sim_travel_cm
	if points.size() != ISLANDS * 36 or triangles.is_empty() or vertices.is_empty():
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
		var center := Vector3.ZERO
		for vi in islands[id]:
			var p := points[vi]
			min_y = minf(min_y, p.y)
			max_y = maxf(max_y, p.y)
			center += p
		center /= islands[id].size()
		if max_y - min_y < 0.05:
			return false
		# Find island horizontal tangent axis (X or Z depending on front/back vs side flap).
		var dx_sq := 0.0
		var dz_sq := 0.0
		for vi in islands[id]:
			var d := points[vi] - center
			dx_sq += d.x * d.x
			dz_sq += d.z * d.z
		var lat_axis := Vector3.RIGHT if dx_sq >= dz_sq else Vector3.BACK

		var levels := PackedFloat32Array()
		var col_us := PackedFloat32Array()
		var first_bone := rest.size()
		for j in LEVELS_PER_ISLAND:
			var y := lerpf(max_y, min_y, float(j) / float(LEVELS_PER_ISLAND - 1))
			levels.append(y)
			var u_min := INF
			var u_max := -INF
			var band := maxf((max_y - min_y) * 0.25, 0.05)
			for vi in islands[id]:
				if absf(points[vi].y - y) <= band:
					var u_val := (points[vi] - center).dot(lat_axis)
					u_min = minf(u_min, u_val)
					u_max = maxf(u_max, u_val)
			if u_min > u_max:
				u_min = -0.04
				u_max = 0.04
			var u_mid := 0.5 * (u_min + u_max)
			var hw := maxf(0.5 * (u_max - u_min) * 0.65, 0.015)
			var ul := u_mid - hw
			var ur := u_mid + hw
			col_us.append_array([ul, ur])
			for col in COLS_PER_ISLAND:
				var u_tgt := ul if col == 0 else ur
				var target := Vector3(center.x, y, center.z) + lat_axis * u_tgt
				var ranked: Array[Dictionary] = []
				for vi in islands[id]:
					ranked.append({"id": vi, "d": points[vi].distance_squared_to(target)})
				ranked.sort_custom(func(a, b): return a.d < b.d)
				var patch_ids := PackedInt32Array()
				for n in mini(PATCH_SIZE, ranked.size()):
					patch_ids.append(ranked[n].id)
				var near := {}
				for vi in patch_ids:
					near[vi] = true
				var patch_triangles := PackedInt32Array()
				for k in range(0, triangles.size(), 3):
					var a: int = triangles[k]
					var b: int = triangles[k + 1]
					var c: int = triangles[k + 2]
					if _component[a] == id and (near.has(a) or near.has(b) or near.has(c)):
						patch_triangles.append_array(PackedInt32Array([a, b, c]))
				if patch_triangles.is_empty():
					return false
				var heights := PackedFloat32Array()
				for vi in patch_ids:
					heights.append(points[vi].y - y)
				var patch := {"ids": patch_ids, "triangles": patch_triangles, "heights": heights}
				var frame := _frame(patch, points, Vector3.BACK)
				if not frame.is_finite():
					return false
				patch.normal = frame.basis.z
				patch.inverse = frame.affine_inverse()
				_patches.append(patch)
				rest.append(frame.origin)
				parents.append(-1 if j == 0 else first_bone + (j - 1) * COLS_PER_ISLAND + col)
		_island_meta.append({
			"first": first_bone,
			"levels": levels,
			"center": center,
			"lat_axis": lat_axis,
			"col_us": col_us,
		})

	for i in vertices.size():
		var src := Vector3.ZERO
		var total := 0.0
		var island := -1
		var free := 0.0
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
			if travel[source] > 0.0:
				free += maxf(amount, 0.0) * smoothstep(0.0, FULL_WAIST_TRAVEL_CM, travel[source])
		if island < 0 or absf(total) < 0.000001:
			return false
		src /= total
		free = clampf(free, 0.0, 1.0)

		var mix := {}
		# Root body-weight blend eliminates the 119.7mm pin seam drift.
		if free < 0.9999:
			for k in 4:
				var bid: int = section.bones[i * 4 + k]
				var w: float = section.weights[i * 4 + k] * (1.0 - free)
				if w > 0.0:
					mix[bid] = mix.get(bid, 0.0) + w
		if free > 0.0001:
			var meta: Dictionary = _island_meta[island]
			var first: int = meta.first
			var levels: PackedFloat32Array = meta.levels
			var center: Vector3 = meta.center
			var lat_axis: Vector3 = meta.lat_axis
			var col_us: PackedFloat32Array = meta.col_us
			var pos := 0
			while pos < LEVELS_PER_ISLAND - 2 and src.y < levels[pos + 1]:
				pos += 1
			var ty := clampf(inverse_lerp(levels[pos], levels[pos + 1], src.y), 0.0, 1.0)
			var u_val := (src - center).dot(lat_axis)
			for r_off in 2:
				var rr := pos + r_off
				var wy := (1.0 - ty) if r_off == 0 else ty
				var u := clampf(inverse_lerp(col_us[rr * 2], col_us[rr * 2 + 1], u_val), 0.0, 1.0)
				var b_l := _base + first + rr * COLS_PER_ISLAND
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
