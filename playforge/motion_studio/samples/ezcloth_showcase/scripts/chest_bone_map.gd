extends RefCounted
## E mapping. The original four weights and the surface displacement weights
## share one eight-influence skin. Reuse the same bone slots on LOD changes.
var body: MeshInstance3D
var skeleton: Skeleton3D
var original: ArrayMesh
var source_skin: Skin
var skin: Skin
var parents := PackedInt32Array()
var children := PackedInt32Array()
var particles := PackedInt32Array()
var origins := PackedVector3Array()
var groups := {}
var mapped_mesh: ArrayMesh
var bind_ids := {}
var lod := 0
var stride := 0
var mapped := 0
var bind_us := 0
const LIMIT := [45,20,8]
var quad_count := 0
var _weights := {}
var _centers := {}
var _sample_ids := PackedInt32Array()
var _coefficients := PackedFloat32Array()
var _arms := PackedVector3Array()
var _offsets := PackedInt32Array([0])
var _inverse: Array[Basis] = []
var _half := 0

func setup(suit, d, level: int) -> bool:
	var start := Time.get_ticks_usec()
	if not d.direct_surface or level < 0 or level > 2: return false
	lod = level
	stride = d.columns
	body = suit._body
	skeleton = d.rig
	original = body.mesh
	source_skin = body.skin
	skin = source_skin.duplicate()
	for i in source_skin.get_bind_count():
		var parent := source_skin.get_bind_bone(i)
		if parent < 0: parent = skeleton.find_bone(source_skin.get_bind_name(i))
		if parent < 0: return false
		parents.append(parent)
	_half = d.rest.size()
	quad_count = 2 * (d.rows - 1) * (stride - 1)
	var surfaces := {}
	for s in original.get_surface_count():
		var mat := original.surface_get_material(s)
		if mat == suit._material or (suit.lace and mat == suit.lace):
			var arrays := original.surface_get_arrays(s)
			if not _remap(arrays,d): return false
			surfaces[s] = arrays
	_build_clusters(d,mini(LIMIT[level],quad_count-1),surfaces)
	for arrays in surfaces.values():
		var ids: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		for j in ids.size():
			if ids[j] < 0: ids[j] = bind_ids[-ids[j]-1]
		arrays[Mesh.ARRAY_BONES] = ids
	var mesh := ArrayMesh.new()
	for s in original.get_surface_count():
		var mat := original.surface_get_material(s)
		var arrays: Array = surfaces[s] if surfaces.has(s) else original.surface_get_arrays(s)
		var flags := original.surface_get_format(s)
		if surfaces.has(s):
			flags |= Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		mesh.add_surface_from_arrays(original.surface_get_primitive_type(s), arrays, [], {}, flags)
		mesh.surface_set_material(s, mat)
		mesh.surface_set_name(s, original.surface_get_name(s))
	if mapped != suit.mapped_vertices or children.is_empty() or children.size() >= quad_count or children.size() > LIMIT[lod]:
		return false
	mapped_mesh = mesh
	body.skin = skin
	body.mesh = mesh
	suit.set_surface_mode(false,lod)
	_keys.clear()
	_indices.clear()
	_weights.clear()
	_centers.clear()
	bind_ids.clear()
	bind_us = Time.get_ticks_usec() - start
	return true

# Share sample sites within the same source bind and side. Never transfer
# a weight to another animated parent just to meet the bone budget.
var _keys: Array[Vector2i] = []
var _indices := {}

func _collect(source: int, point: int, d, amount: float, vertex: Vector3) -> int:
	if point < 0 or point % _half in d.surface_pins: return source
	var key := Vector2i(source,point)
	if not _indices.has(key):
		_indices[key] = _keys.size()
		_keys.append(key)
		_weights[key] = 0.0
		_centers[key] = Vector3.ZERO
	_weights[key] += amount
	_centers[key] += vertex * amount
	return -1 - int(_indices[key])

func _nearest(key: Vector2i, sites: Array[Vector2i], d) -> Vector2:
	var best := Vector2(-1,INF)
	for i in sites.size():
		var site := sites[i]
		if site.x != key.x or (site.y >= _half) != (key.y >= _half): continue
		var dist: float = d.surface_rest[key.y].distance_squared_to(d.surface_rest[site.y])
		if dist < best.y: best = Vector2(i,dist)
	return best

func _build_clusters(d, budget: int, surfaces: Dictionary) -> void:
	# Greedy weighted farthest sampling. Unrepresented parents retain their
	# authored animation. This assignment is computed only during binding.
	var sites: Array[Vector2i] = []
	for slot in budget:
		var score := 0.0
		var pick := Vector2i(-1,-1)
		for key in _keys:
			var nearest := _nearest(key,sites,d)
			var value: float = _weights[key] * minf(nearest.y,0.0025)
			if value > score:
				pick = key
				score = value
		if pick.x < 0: break
		sites.append(pick)
	var centers := PackedVector3Array()
	var total := PackedFloat32Array()
	centers.resize(sites.size())
	total.resize(sites.size())
	for key in _keys:
		var index := int(_nearest(key,sites,d).x)
		bind_ids[_indices[key]] = key.x if index < 0 else skin.get_bind_count()+index
		if index >= 0:
			centers[index] += _centers[key]
			total[index] += _weights[key]
	for i in sites.size():
		var source := sites[i].x
		var point := sites[i].y
		var parent := parents[source]
		var pivot := source_skin.get_bind_pose(source) * (centers[i]/total[i])
		var rest := Transform3D(Basis.IDENTITY,pivot)
		var name := "EzClothSurface_%02d" % i
		var child := skeleton.find_bone(name)
		if child < 0: child = skeleton.add_bone(name)
		skeleton.set_bone_enabled(child,true)
		skeleton.set_bone_parent(child,parent)
		skeleton.set_bone_rest(child,rest)
		skeleton.reset_bone_pose(child)
		skin.add_bind(child,rest.affine_inverse()*source_skin.get_bind_pose(source))
		parents.append(child)
		if not groups.has(parent): groups[parent] = []
		groups[parent].append(i)
		children.append(child)
		particles.append(point)
		origins.append(pivot)
	# Fit translation and small-angle rotation to each cluster. Integrate
	# r x displacement and the inertia tensor once at bind time, leaving
	# only a sparse sum over the contributing sim points each frame.
	var moments: Array[Basis] = []
	var terms: Array[Dictionary] = []
	for i in sites.size():
		centers[i] /= total[i]
		moments.append(Basis.IDENTITY * (total[i]*0.000025))
		terms.append({})
	for a in surfaces.values():
		var ids: PackedInt32Array = a[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
		var vertices: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		for j in ids.size():
			if ids[j] >= 0: continue
			var k := -ids[j]-1
			var slot: int = bind_ids[k] - source_skin.get_bind_count()
			if slot < 0: continue
			var r := vertices[j/8] - centers[slot]
			var w := weights[j]
			var b := moments[slot]
			b.x += (Vector3.RIGHT*r.length_squared()-r*r.x)*w
			b.y += (Vector3.UP*r.length_squared()-r*r.y)*w
			b.z += (Vector3.BACK*r.length_squared()-r*r.z)*w
			moments[slot] = b
			var point := _keys[k].y
			terms[slot][point] = terms[slot].get(point,Vector4.ZERO) + Vector4(r.x,r.y,r.z,1)*w
	for i in sites.size():
		# A single sample only defines translation. Use the local patch
		# gradient for rotation, with a zero-sum stencil under rigid motion.
		if terms[i].size() == 1:
			var center := sites[i].y
			var neighbors := [center+1,center-stride,center+stride]
			if center % stride != 0: neighbors.append(center-1)
			var support: float = total[i] / neighbors.size()
			for neighbor in neighbors:
				var r: Vector3 = d.surface_rest[neighbor] - d.surface_rest[center]
				var b := moments[i]
				b.x += (Vector3.RIGHT*r.length_squared()-r*r.x)*support
				b.y += (Vector3.UP*r.length_squared()-r*r.y)*support
				b.z += (Vector3.BACK*r.length_squared()-r*r.z)*support
				moments[i] = b
				var term := Vector4(r.x,r.y,r.z,0)*support
				terms[i][neighbor] = term
				terms[i][center] -= term
		_inverse.append(moments[i].inverse())
		for point in terms[i]:
			var m: Vector4 = terms[i][point]
			_sample_ids.append(point)
			_coefficients.append(m.w/total[i])
			_arms.append(Vector3(m.x,m.y,m.z))
		_offsets.append(_sample_ids.size())

func _triangle(code: int, gain: float) -> Array:
	var k := code >> 17
	var step := 1
	if code & 65536:
		k += stride + 1
		step = -1
	var u := float((code >> 8) & 255) / 255.0
	var v := float(code & 255) / 255.0
	return [[k, k+step, k+step*stride, -1], [gain*(1.0-u-v), gain*u, gain*v, 1.0-gain]]

func _remap(a: Array, d) -> bool:
	var links: PackedFloat32Array = a[Mesh.ARRAY_CUSTOM1]
	var src: PackedInt32Array = a[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
	var n: int = a[Mesh.ARRAY_VERTEX].size()
	if links.size() != n*4 or src.size() != n*4: return false
	var ids := PackedInt32Array()
	var w := PackedFloat32Array()
	ids.resize(n*8)
	w.resize(n*8)
	for i in n:
		var gain := links[i*4+3]
		if gain <= 0:
			for j in 4:
				ids[i*8+j] = src[i*4+j]
				w[i*8+j] = weights[i*4+j]
			continue
		mapped += 1
		# Intersect two partitions of [0,1]. Four original skin weights
		# and four displacement weights produce at most seven intervals.
		var tri := _triangle(int(links[i*4+lod]), gain)
		var slot := i*8
		var p := 0
		for j in 4:
			var left := weights[i*4+j]
			while left > 0.0000001:
				while p < 3 and tri[1][p] <= 0.0000001: p += 1
				var amount := left if p == 3 else minf(left, tri[1][p])
				ids[slot] = _collect(src[i*4+j], tri[0][p], d, amount, a[Mesh.ARRAY_VERTEX][i])
				w[slot] = amount
				tri[1][p] -= amount
				left -= amount
				slot += 1
	a[Mesh.ARRAY_BONES] = ids
	a[Mesh.ARRAY_WEIGHTS] = w
	return true

func update(d) -> void:
	d.update_render_surface(self)

# Same delta extraction as D. Replace its shader upload with rig writes.
func upload_surface(deltas: PackedVector3Array) -> void:
	var local := body.global_basis.transposed()
	var local_deltas := Transform3D(local,Vector3.ZERO) * deltas
	for parent in groups:
		var basis := skeleton.get_bone_global_pose(parent).basis.inverse()
		for i in groups[parent]:
			var shift := Vector3.ZERO
			var moment := Vector3.ZERO
			for t in range(_offsets[i],_offsets[i+1]):
				var delta := local_deltas[_sample_ids[t]]
				shift += delta * _coefficients[t]
				moment += _arms[t].cross(delta)
			var axis: Vector3 = basis * (_inverse[i] * moment)
			var q := Quaternion(axis.x*0.5,axis.y*0.5,axis.z*0.5,1.0).normalized()
			skeleton.set_bone_pose(children[i],Transform3D(Basis(q),origins[i]+basis*shift))
	skeleton.force_update_all_bone_transforms()

func detach() -> void:
	if body.mesh == mapped_mesh: body.mesh = original
	body.skin = source_skin
	for child in children:
		skeleton.reset_bone_pose(child)
		skeleton.set_bone_enabled(child,false)
