extends RefCounted
## Local tear interaction solved by the native EzCloth cloth constraints.
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
var points := PackedVector3Array()
var indices := PackedInt32Array()
var source := PackedInt32Array()
var tear_count := 0
var peak_strain := 0.0
var grip := -1
var _original := PackedInt32Array()
var _base := PackedVector3Array()
var _mobile := PackedFloat32Array()
var _fans := []
var _neighbors := []
var _seam := {}
var _lip_side := {}
var _patch := {}
var _edges := PackedInt32Array()
var _cloth = Cloth.new()
var _local_ids := PackedInt32Array()
var _local_grip := -1
var _pull := Vector3.ZERO
var _start := Vector2.ZERO
var _depth := 0.0
var _settle := 0

func bind_surface(x: PackedVector3Array, ids: PackedInt32Array, mobility: PackedFloat32Array) -> void:
	_base = x
	_original = ids
	_mobile = mobility
	reset()

func reset() -> void:
	points = _base.duplicate()
	indices = _original.duplicate()
	source.resize(points.size())
	for i in source.size(): source[i] = i
	_seam.clear()
	_lip_side.clear()
	_patch.clear()
	_edges.clear()
	grip = -1
	_settle = 0
	tear_count = 0
	peak_strain = 0
	_build_graph()
	_local_ids.clear()
	_cloth = Cloth.new()

# Build only the connected neighbourhood when the grip or topology changes.
# Pinned rim vertices follow animation directly, without per-frame attachments.
func _configure_solver() -> bool:
	_local_ids.clear()
	_local_grip = -1
	_cloth = Cloth.new()
	if _patch.is_empty(): return true
	var local := {}
	var faces := PackedInt32Array()
	var vertices := PackedVector3Array()
	var alpha := PackedFloat32Array()
	var seen := {}
	for v in _patch:
		for face in _fans[v]:
			if seen.has(face): continue
			seen[face] = true
			for k in 3:
				var id := indices[face + k]
				if not local.has(id):
					local[id] = _local_ids.size()
					_local_ids.append(id)
					vertices.append(_base[source[id]])
					var fixed := not _patch.has(id) or _seam.has(id)
					alpha.append(0.0 if fixed else clampf(_mobile[source[id]], 0.0, 1.0))
				faces.append(local[id])
	_local_grip = local.get(grip,-1)
	if not _cloth.configure(vertices, faces, alpha, {
		"gravity": {"x": 0.0, "y": 0.0, "z": 0.0},
		"enableStandard": true, "enableStretch": true, "enableBend": true,
		"standardStiffness": 0.62, "stretchStiffness": 0.52, "bendStiffness": 0.12,
		"enableReferencePose": false, "damping": 0.34,
		"particleMass": 1.0, "particleRadius": 0.0, "maxTravelCm": 100.0,
		"targetFramerate": 60.0, "subSteps": 2, "useFixedTimeStep": false,
		"resetAfterTeleport": false
	}): return false
	return _cloth.step(vertices, Transform3D.IDENTITY, [], 0.0, true)

func _build_graph() -> void:
	_fans.resize(points.size())
	_neighbors.resize(points.size())
	for i in points.size():
		_fans[i] = []
		_neighbors[i] = []
	for f in range(0, indices.size(), 3):
		for j in 3:
			var a := indices[f+j]
			var b := indices[f+(j+1)%3]
			_fans[a].append(f)
			if b not in _neighbors[a]: _neighbors[a].append(b)
			if a not in _neighbors[b]: _neighbors[b].append(a)

func _free(v: int) -> bool:
	return _mobile[source[v]] > 10.0/255.0

func _interior(v: int) -> bool:
	return _free(v) and not _seam.has(v) and _fans[v].size() >= 3 and _fans[v].size() == _neighbors[v].size()

func _activate() -> void:
	# Flood along the cloth so nearby folds do not pick up the drag.
	_patch.clear()
	var queue := _seam.keys()
	if grip >= 0: queue.append(grip)
	for i in queue: _patch[i] = 0
	var head := 0
	while head < queue.size():
		var v: int = queue[head]
		head += 1
		var limit := 5 if grip >= 0 else 2
		if _patch[v] >= limit: continue
		for n in _neighbors[v]:
			if not _patch.has(n) and _free(n):
				_patch[n] = _patch[v]+1
				queue.append(n)
	_edges.clear()
	for v in _patch:
		for n in _neighbors[v]:
			if v < n or not _patch.has(n):
				_edges.append(v)
				_edges.append(n)
func grab_vertex(v: int) -> bool:
	if v < 0 or v >= points.size() or not _free(v): return false
	if not _interior(v):
		var best := INF
		for n in _neighbors[v]:
			if not _interior(n): continue
			var d := points[v].distance_squared_to(points[n])
			if d < best:
				best = d
				grip = n
		if best == INF: return false
	else:
		grip = v
	_pull = Vector3.ZERO
	_activate()
	if _configure_solver(): return true
	grip = -1
	return false

func drag(delta: Vector3) -> void:
	if grip >= 0: _pull = delta.limit_length(0.32)

func release() -> void:
	if _local_grip >= 0 and _cloth.solver: _cloth.solver.remove_dynamic_attachment(_local_grip)
	grip = -1
	_settle = 24

func moving() -> bool:
	return grip >= 0 or _settle > 0

func pointer(event: InputEvent, camera: Camera3D, origin: Vector3) -> bool:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if not event.pressed:
			if grip >= 0:
				step(_base)
				release()
			return true
		var o := camera.project_ray_origin(event.position) - origin
		var d := camera.project_ray_normal(event.position)
		var nearest := INF
		var best := -1
		for f in range(0, indices.size(), 3):
			var hit = Geometry3D.ray_intersects_triangle(o, d, points[indices[f]], points[indices[f+1]], points[indices[f+2]])
			if hit == null or o.distance_squared_to(hit) >= nearest: continue
			nearest = o.distance_squared_to(hit)
			best = -1
			var distance := INF
			for j in 3:
				var v := indices[f+j]
				var ds := points[v].distance_squared_to(hit)
				if _free(v) and ds < distance:
					best = v
					distance = ds
		if not grab_vertex(best): return false
		_start = event.position
		_depth = -camera.to_local(points[grip]+origin).z
		return true
	if event is InputEventMouseMotion and grip >= 0:
		if not event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			release()
			return false
		var delta := camera.project_position(event.position, _depth)-camera.project_position(_start, _depth)
		drag(delta + camera.global_basis.z * delta.length() * 0.32)
		return true
	return false

func step(x: PackedVector3Array) -> void:
	if x.size() != _base.size(): return
	_base = x
	points = x.duplicate()
	for i in range(x.size(), source.size()): points.append(x[source[i]])
	if _patch.is_empty() or not _cloth.solver: return
	var targets := PackedVector3Array()
	for id in _local_ids:
		var target := x[source[id]]
		if _lip_side.has(id): target += _lip_side[id]
		targets.append(target)
	if grip >= 0 and not _cloth.solver.set_dynamic_attachment(_local_grip, targets[_local_grip] + _pull, 1.0):
		return
	if not _cloth.step(targets, Transform3D.IDENTITY, [], 1.0 / 60.0, false): return
	for i in _local_ids.size(): points[_local_ids[i]] = _cloth.points[i]
	var strain := 0.0
	for k in range(0, _edges.size(), 2):
		var a := _edges[k]
		var b := _edges[k+1]
		if a != grip and b != grip:
			continue
		var rest := x[source[a]].distance_to(x[source[b]])
		if rest > 0.00001:
			strain = maxf(strain, (points[a].distance_to(points[b]) - rest) / rest)
			# Measure the requested pull too: native spring constraints deliberately
			# cap the solved edge strain while a user can keep pulling against them.
			strain = maxf(strain, _pull.length() / maxf(0.025, rest) - 1.0)
	peak_strain = maxf(peak_strain, strain)
	if grip >= 0 and strain > 0.58 and _pull.length() > 0.068:
		if _fracture():
			release()
			_build_graph()
			_activate()
			if not _configure_solver(): push_error("EzCloth split configuration failed")
	elif grip < 0 and _settle > 0:
		_settle -= 1
		if _settle == 0:
			_activate()
			if not _configure_solver(): push_error("EzCloth seam configuration failed")

# Follow existing edges across the direction of tension. Leave both tips shared.
func _trace(direction: Vector3, used: Dictionary) -> Array:
	var walk := []
	var v := grip
	var travelled := 0.0
	for j in 10:
		var best := -1
		var score := 0.05
		for n in _neighbors[v]:
			if used.has(n) or not _free(n) or _seam.has(n): continue
			var e := _base[source[n]] - _base[source[v]]
			var dot := direction.dot(e.normalized())
			if dot > score:
				best = n
				score = dot
		if best < 0: break
		used[best] = true
		walk.append(best)
		travelled += _base[source[v]].distance_to(_base[source[best]])
		v = best
		if travelled > 0.13 or not _interior(v): break
	return walk

# Walk an oriented triangle fan, stopping at the other cut edge. Compute every
# fan before changing any index, so neighboring vertices select the same lip.
func _lip(v: int, start: int, stop: int) -> Array:
	var faces := []
	var n := start
	while n != stop:
		var found := false
		for f in _fans[v]:
			for j in 3:
				if indices[f+j] == v and indices[f+(j+1)%3] == n:
					if f in faces: return []
					faces.append(f)
					n = indices[f+(j+2)%3]
					found = true
					break
			if found: break
		if not found: return []
	return faces

func _fracture() -> bool:
	var normal := Vector3.ZERO
	for f in _fans[grip]:
		var p := _base[source[indices[f]]]
		normal += (_base[source[indices[f+1]]]-p).cross(_base[source[indices[f+2]]]-p)
	var direction := normal.cross(_pull).normalized()
	var used := {grip:true}
	var path := _trace(-direction,used)
	path.reverse()
	var other := _trace(direction,used)
	if path.is_empty() or other.is_empty(): return false
	path.append(grip)
	path.append_array(other)
	var lips := []
	for i in range(1,path.size()-1):
		var faces := _lip(path[i],path[i+1],path[i-1])
		if faces.is_empty() or faces.size() == _fans[path[i]].size(): return false
		lips.append(faces)
	for i in lips.size():
		var v: int = path[i+1]
		var copy := points.size()
		for f in lips[i]:
			for j in 3:
				if indices[f+j] == v: indices[f+j] = copy
		source.append(source[v])
		points.append(points[v])
		_seam[v] = true
		_seam[copy] = true
		_lip_side[v] = -_pull.normalized() * 0.006
		_lip_side[copy] = _pull.normalized() * 0.006
	tear_count += 1
	return true
