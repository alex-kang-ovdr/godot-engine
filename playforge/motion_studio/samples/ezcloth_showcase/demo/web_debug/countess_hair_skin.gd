extends RefCounted

# Azimuthal 6-sector x 4-level hair rig for Countess (Default) M09_Hair +
# coherent card-component skinning (zero through-skull jumps, zero pin drift)
# and slot-preserving binding for M14_Hair_under_back / M15_Hair_under_sides.
const SECTORS := 6
const LEVELS := 4
const COUNT := SECTORS * LEVELS
const PATCH_SIZE := 10
# M09's scalp rows have 0–6.4 cm of travel. Keep their head weights
# through the transition to the first loose row when building the palette.
const FULL_HAIR_TRAVEL_CM := 12.0

var rest := PackedVector3Array()
var parents := PackedInt32Array()
var indices := PackedInt32Array()
var weights := PackedFloat32Array()
var _base := 0
var _center := Vector3.ZERO
var _patches: Array[Dictionary] = []
var _sector_levels: Array[PackedFloat32Array] = []
var _sim_count := 0
var _min_y_all := 1.52
var _max_y_all := 1.79

func build(actor: RefCounted, base: int) -> bool:
	var points: PackedVector3Array = actor.sim_rest
	var triangles: PackedInt32Array = actor.sim_indices
	var sources: PackedInt32Array = actor.map_src_idx
	var bary: PackedFloat32Array = actor.map_bary_dist
	var section: Dictionary = actor.cloak_section
	var vertices: PackedVector3Array = section.vertices
	var travel: PackedFloat32Array = actor.sim_travel_cm
	if points.size() < 24 or triangles.is_empty() or vertices.is_empty():
		return false
	if sources.size() != vertices.size() * 3 or bary.size() != vertices.size() * 4:
		return false

	_base = base
	_sim_count = points.size()
	rest.clear()
	parents.clear()
	indices.clear()
	weights.clear()
	_patches.clear()
	_sector_levels.clear()

	# Center on skull interior XZ so azimuthal sectors wrap outside the skull.
	var sum := Vector3.ZERO
	_min_y_all = INF
	_max_y_all = -INF
	for p in points:
		sum += p
		_min_y_all = minf(_min_y_all, p.y)
		_max_y_all = maxf(_max_y_all, p.y)
	_center = sum / points.size()

	# Assign every SimMesh vertex to its nearest azimuthal sector around the skull.
	# Sector 0..5 centers are at 30, 90, 150, -150, -90, -30 deg so front/back midlines stay clean.
	var sector_angles := PackedFloat32Array()
	for s in SECTORS:
		sector_angles.append(wrapf(deg_to_rad(30.0 + float(s) * 60.0), -PI, PI))

	for s in SECTORS:
		var ang_c := sector_angles[s]
		var dir_c := Vector2(sin(ang_c), cos(ang_c))
		var sector_pts: Array[int] = []
		var ranked_all: Array[Dictionary] = []
		for i in points.size():
			var v := points[i]
			var d := Vector2(v.x - _center.x, v.z - _center.z)
			var ang := atan2(d.x, d.y)
			var da := absf(wrapf(ang - ang_c, -PI, PI))
			ranked_all.append({"id": i, "da": da, "ang": ang})
			if da <= deg_to_rad(42.0):
				sector_pts.append(i)
		if sector_pts.size() < 12:
			ranked_all.sort_custom(func(a, b): return a.da < b.da)
			sector_pts.clear()
			for k in mini(16, ranked_all.size()):
				sector_pts.append(ranked_all[k].id)

		var s_min_y := INF
		var s_max_y := -INF
		var avg_r := 0.0
		for vi in sector_pts:
			var v := points[vi]
			s_min_y = minf(s_min_y, v.y)
			s_max_y = maxf(s_max_y, v.y)
			avg_r += Vector2(v.x - _center.x, v.z - _center.z).length()
		avg_r /= sector_pts.size()
		var levels := PackedFloat32Array()
		var first_bone := rest.size()
		for j in LEVELS:
			var ty := float(j) / float(LEVELS - 1)
			var y := lerpf(s_max_y, s_min_y, ty)
			levels.append(y)
			var target := Vector3(_center.x + dir_c.x * avg_r, y, _center.z + dir_c.y * avg_r)
			var ranked: Array[Dictionary] = []
			for vi in sector_pts:
				ranked.append({"id": vi, "d": points[vi].distance_squared_to(target)})
			ranked.sort_custom(func(a, b): return a.d < b.d)
			var patch_ids := PackedInt32Array()
			for k in mini(PATCH_SIZE, ranked.size()):
				patch_ids.append(ranked[k].id)
			var near := {}
			for vi in patch_ids:
				near[vi] = true
			var patch_tris := PackedInt32Array()
			for k in range(0, triangles.size(), 3):
				var a: int = triangles[k]
				var b: int = triangles[k + 1]
				var c: int = triangles[k + 2]
				if near.has(a) or near.has(b) or near.has(c):
					patch_tris.append_array(PackedInt32Array([a, b, c]))
			if patch_tris.is_empty():
				return false
			var heights := PackedFloat32Array()
			for vi in patch_ids:
				heights.append(points[vi].y - y)
			var out_n := Vector3(dir_c.x, 0.0, dir_c.y).normalized()
			var patch := {"ids": patch_ids, "triangles": patch_tris, "heights": heights}
			var frame := _frame(patch, points, out_n)
			if not frame.is_finite():
				return false
			patch.normal = frame.basis.z
			patch.inverse = frame.affine_inverse()
			_patches.append(patch)
			rest.append(frame.origin)
			parents.append(-1 if j == 0 else first_bone + j - 1)
		_sector_levels.append(levels)

	# Group M09_Hair render mesh into intact card islands so bangs never tear mid-card.
	var card_ang := _card_angles(vertices, section.indices)

	for i in vertices.size():
		var free := 0.0
		var src := Vector3.ZERO
		var total_b := 0.0
		for k in 3:
			var si: int = sources[i * 3 + k]
			var bw: float = bary[i * 4 + k]
			if si < 0 or si >= points.size() or not is_finite(bw):
				return false
			src += points[si] * bw
			total_b += bw
			if travel[si] > 0.0:
				free += maxf(bw, 0.0) * smoothstep(0.0, FULL_HAIR_TRAVEL_CM, travel[si])
		if absf(total_b) < 1e-6:
			return false
		src /= total_b
		free = clampf(free, 0.0, 1.0)

		var mix := {}
		if free < 0.9999:
			for k in 4:
				var bid: int = section.bones[i * 4 + k]
				var w: float = section.weights[i * 4 + k] * (1.0 - free)
				if w > 0.0:
					mix[bid] = mix.get(bid, 0.0) + w
		if free > 0.0001:
			# Use the coherent card centroid azimuth for sector blending.
			var ang := card_ang[i]
			var f_pos := fposmod((rad_to_deg(ang) - 30.0) / 60.0, float(SECTORS))
			var s0 := int(floor(f_pos)) % SECTORS
			var s1 := (s0 + 1) % SECTORS
			var su := clampf(f_pos - floor(f_pos), 0.0, 1.0)
			# Keep cards strongly locked to dominant sector near centers for crisp parting.
			su = smoothstep(0.15, 0.85, su)
			for sp in [[s0, 1.0 - su], [s1, su]]:
				var sec_i: int = sp[0]
				var ws: float = sp[1]
				if ws <= 0.001:
					continue
				var levels: PackedFloat32Array = _sector_levels[sec_i]
				var row := 0
				while row < LEVELS - 2 and src.y < levels[row + 1]:
					row += 1
				var ty := clampf(inverse_lerp(levels[row], levels[row + 1], src.y), 0.0, 1.0)
				var b0 := _base + sec_i * LEVELS + row
				var w0 := free * ws * (1.0 - ty)
				var w1 := free * ws * ty
				if w0 > 0.0:
					mix[b0] = mix.get(b0, 0.0) + w0
				if w1 > 0.0:
					mix[b0 + 1] = mix.get(b0 + 1, 0.0) + w1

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

func bind_under_hair(data: Dictionary) -> void:
	# Bind M14_Hair_under_back & M15_Hair_under_sides coherently while preserving all 4 original slots.
	for section in data.sections:
		var sname := str(section.name)
		if sname != "M14_Hair_under_back" and sname != "M15_Hair_under_sides":
			continue
		var verts: PackedVector3Array = section.vertices
		var idxs: PackedInt32Array = section.indices
		var orig_b: PackedInt32Array = section.bones
		var orig_w: PackedFloat32Array = section.weights
		var card_ang := _card_angles(verts, idxs)
		var out_b := orig_b.duplicate()
		var out_w := orig_w.duplicate()
		for i in verts.size():
			var pt := verts[i]
			var depth := clampf((_max_y_all - pt.y) / maxf(_max_y_all - _min_y_all, 0.05), 0.0, 1.0)
			var blend := smoothstep(0.18, 0.85, depth) * 0.65
			if blend <= 0.001:
				continue
			var ang := card_ang[i]
			var f_pos := fposmod((rad_to_deg(ang) - 30.0) / 60.0, float(SECTORS))
			var s0 := int(round(f_pos)) % SECTORS
			var levels: PackedFloat32Array = _sector_levels[s0]
			var row := 0
			while row < LEVELS - 2 and pt.y < levels[row + 1]:
				row += 1
			var ty := clampf(inverse_lerp(levels[row], levels[row + 1], pt.y), 0.0, 1.0)
			var mix := {}
			for k in 4:
				var w := orig_w[i * 4 + k] * (1.0 - blend)
				if w > 0.00001:
					var bi := orig_b[i * 4 + k]
					mix[bi] = mix.get(bi, 0.0) + w
			var b0 := _base + s0 * LEVELS + row
			mix[b0] = mix.get(b0, 0.0) + blend * (1.0 - ty)
			mix[b0 + 1] = mix.get(b0 + 1, 0.0) + blend * ty
			var ids := mix.keys()
			ids.sort_custom(func(a, b): return mix[a] > mix[b])
			var wsum := 0.0
			var keep := mini(4, ids.size())
			for k in keep:
				wsum += float(mix[ids[k]])
			if wsum <= 1e-6:
				continue
			for k in 4:
				out_b[i * 4 + k] = int(ids[k]) if k < keep else 0
				out_w[i * 4 + k] = float(mix[ids[k]]) / wsum if k < keep else 0.0
		section.bones = out_b
		section.weights = out_w

func append_pose(palette: Array[Transform3D], points: PackedVector3Array) -> void:
	if points.size() != _sim_count:
		return
	for patch in _patches:
		var frame := _frame(patch, points, patch.normal)
		palette.append(frame * patch.inverse)

func _card_angles(verts: PackedVector3Array, idxs: PackedInt32Array) -> PackedFloat32Array:
	var n := verts.size()
	var p := PackedInt32Array()
	p.resize(n)
	for i in n:
		p[i] = i
	for k in range(0, idxs.size() - 2, 3):
		var a := idxs[k]
		var b := idxs[k + 1]
		var c := idxs[k + 2]
		if a >= 0 and b >= 0 and c >= 0 and a < n and b < n and c < n:
			var ra := _uf_find(p, a)
			var rb := _uf_find(p, b)
			var rc := _uf_find(p, c)
			if ra != rb: p[rb] = ra
			if ra != rc: p[rc] = ra
	var sums := {}
	var cnts := {}
	for i in n:
		var r := _uf_find(p, i)
		sums[r] = (sums.get(r, Vector3.ZERO) as Vector3) + verts[i]
		cnts[r] = int(cnts.get(r, 0)) + 1
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var r := _uf_find(p, i)
		var cen: Vector3 = (sums[r] as Vector3) / float(cnts[r])
		out[i] = atan2(cen.x - _center.x, cen.z - _center.z)
	return out

static func _uf_find(p: PackedInt32Array, x: int) -> int:
	while p[x] != x:
		p[x] = p[p[x]]
		x = p[x]
	return x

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
