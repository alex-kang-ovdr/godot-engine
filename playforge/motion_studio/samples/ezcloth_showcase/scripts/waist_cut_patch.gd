extends RefCounted
## 허리천 아래 조각의 잘리지 않은 단면을 부모 심메시 파티클에 고정한다.
const WetLoad = preload("res://scripts/wet_load.gd")
var _wet_load := WetLoad.new()
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")
const Profile = preload("res://scripts/paragon_ten.gd")
const ShogunProfile = preload("res://scripts/ezcloth_profiles/shogun.gd")
var cloth := Cloth.new()
var source: Dictionary
var vertices := PackedInt32Array()
var seam := {} # 조각 정점 번호 -> 단면상의 위치 (0..1)
var pinned := PackedInt32Array()
var openings: Array[Vector2] = []
var fraction := 0.0
var targets := PackedVector3Array()
var triangles := PackedInt32Array()
var pivot := Vector3.ZERO
var parent_indices := PackedInt32Array()
var _resume := PackedVector3Array()
var _nearest := PackedInt32Array()
var _rest := PackedVector3Array()

func setup(actor, surface: Dictionary, remap: Dictionary, indices: PackedInt32Array, info: Dictionary) -> bool:
	source = surface
	triangles = indices
	vertices.resize(remap.size())
	for v in remap:
		vertices[remap[v]] = v
		if info.seam.has(v):
			seam[remap[v]] = info.seam[v]
	openings.append(info.opening)
	fraction = info.opening.y - info.opening.x
	_follow(actor)
	_rest = targets.duplicate()
	return _configure(actor, info.retained)

func _follow(actor) -> void:
	var skin: Skin = source.node.skin
	var poses := {}
	var bones: PackedInt32Array = source.arr[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = source.arr[Mesh.ARRAY_WEIGHTS]
	var rest: PackedVector3Array = source.arr[Mesh.ARRAY_VERTEX]
	targets.resize(vertices.size())
	for i in vertices.size():
		var v := vertices[i]
		var p := Vector3.ZERO
		for k in range(v * 4, v * 4 + 4):
			if weights[k] <= 0: continue
			var b := bones[k]
			if not poses.has(b):
				poses[b] = actor.rig.get_bone_global_pose(skin.get_bind_bone(b)) * skin.get_bind_pose(b)
			p += (poses[b] * rest[v]) * weights[k]
		targets[i] = p

func _configure(actor, retained := PackedInt32Array()) -> bool:
	var children := PackedInt32Array()
	var sources := PackedInt32Array()
	var alpha := PackedFloat32Array()
	var travel := PackedFloat32Array()
	alpha.resize(vertices.size())
	alpha.fill(1.0)
	travel.resize(vertices.size())
	var model = actor.model
	var profile := Profile.new()
	profile.cloak_section = model.cloak_section
	profile.character_id = model.character_id
	profile.sim_rest = _rest
	profile.sim_indices = triangles
	profile.sim_depth_t.resize(vertices.size())
	var mask: PackedFloat32Array = model.cloak_cloth.settings.get("collisionMask", PackedFloat32Array())
	var collisions := PackedFloat32Array()
	var original: PackedVector3Array = model.sim_rest
	var mesh_rest: PackedVector3Array = source.arr[Mesh.ARRAY_VERTEX]
	# Recutting changes seam membership, not the source-to-cloth mapping.
	if _nearest.is_empty():
		if retained.is_empty(): return false
		_nearest.resize(vertices.size())
		for i in vertices.size():
			var best := INF
			var p := mesh_rest[vertices[i]]
			var on_seam := seam.has(i)
			for j in original.size():
				if on_seam and j not in retained: continue
				var d := original[j].distance_squared_to(p)
				if d < best:
					best = d
					_nearest[i] = j
	for i in vertices.size():
		var nearest := _nearest[i]
		profile.sim_depth_t[i] = model.sim_depth_t[nearest]
		travel[i] = model.cloak_cloth.settings.travelCm[nearest]
		alpha[i] = model.sim_alpha[nearest]
		if mask.size() == original.size(): collisions.append(mask[nearest])
	# Use native pins: soft attachment targets can drift during contact projection.
	var intervals: Array[Vector2] = []
	var cursor := 0.0
	for gap in openings:
		if gap.x > cursor: intervals.append(Vector2(cursor,gap.x))
		cursor = maxf(cursor,gap.y)
	if cursor < 1.0: intervals.append(Vector2(cursor,1.0))
	var epsilon := float(ShogunProfile.WAIST_CUT.edge_epsilon)
	for interval in intervals:
		var closest := {}
		for i in seam:
			if seam[i] >= interval.x-epsilon and seam[i] <= interval.y+epsilon:
				var j := _nearest[i]
				if j in sources: continue
				if not closest.has(j) or mesh_rest[vertices[i]].distance_squared_to(original[j]) < mesh_rest[vertices[closest[j]]].distance_squared_to(original[j]):
					closest[j] = i
		var candidates := closest.values()
		candidates.sort_custom(func(a,b): return seam[a] < seam[b])
		var count := mini(4 if intervals.size() == 1 else 2,candidates.size())
		for k in count:
			var i: int = candidates[roundi(float(k)*(candidates.size()-1)/maxi(1,count-1))]
			children.append(i)
			sources.append(_nearest[i])
			alpha[i] = 0.0
			travel[i] = 0.0
	if children.is_empty(): return false
	var cfg: Dictionary = actor.model.cloak_cloth.settings.duplicate(true)
	cfg.travelCm = travel
	profile.sim_alpha = alpha
	profile.sim_travel_cm = travel
	profile.sim_settings = cfg
	cfg.constraintProfile = profile._profile()
	cfg.distanceMask = cfg.constraintProfile.distanceMask
	if not collisions.is_empty(): cfg.collisionMask = collisions
	cfg.slowMotionFactor = actor.model.cloak_cloth.solver.slow_motion_factor
	var next := Cloth.new()
	if not next.configure(_rest, triangles, alpha, cfg): return false
	if not next.bind_parent_fixed_points(model.cloak_cloth, children, sources): return false
	cloth = next
	pinned = children
	parent_indices = sources
	return true

func advance(actor, flap: Dictionary, dt: float) -> void:
	_follow(actor)
	var model = actor.model
	var stage: Transform3D = model.stage_xf
	cloth.acceleration = _wet_load.load_accel(cloth, model.cloak_cloth.acceleration,
		model.cloak_cloth.solver.get_wind(), WetLoad.WAIST, actor.waist_wetness)
	if not model.collider_frames.is_empty():
		cloth.solver.set_collider_frames(model.collider_frames)
	# Preserve the deformed pose when a second swipe changes the constraint graph.
	var goal := targets
	if not _resume.is_empty():
		goal = _resume
		_resume = PackedVector3Array()
	if not cloth.set_ground_plane(model.collidable_groups.get("floor",true), model.ground_plane_y): return
	if not cloth.step(stage * goal, model.cloth_stage_frame, model.cloth_stage_shapes, dt, false):
		push_error("Waist cut EzCloth step failed")
		return
	var points := stage.affine_inverse() * cloth.points
	pivot = Vector3.ZERO
	for i in pinned:
		pivot += points[i]
	pivot /= pinned.size()
	var avg := Vector3.ZERO
	for i in points.size():
		points[i] -= pivot
		avg += points[i]
	var xf: Transform3D = actor.rig.global_transform
	var world := xf * pivot
	flap.prev_anchor = world
	flap.cur_dir = (xf.basis * avg).normalized()
	flap.node.global_transform = Transform3D(xf.basis, world)
	flap.node.mesh.surface_update_vertex_region(0, 0, points.to_byte_array())

# 후속 칼질을 현재 단면에 투영한다. 기존 절단 구간과 합집합을 취해 중복 베기를 제외한다.
func recut(actor, camera: Camera3D, start: Vector2, end: Vector2) -> bool:
	_follow(actor)
	var left := Vector2.ZERO
	var right := Vector2.ZERO
	for i in seam:
		if seam[i] <= 0.0001: left = camera.unproject_position(actor.rig.global_transform * targets[i])
		if seam[i] >= 0.9999: right = camera.unproject_position(actor.rig.global_transform * targets[i])
	var axis := right - left
	var span := axis.length()
	if span < float(ShogunProfile.WAIST_CUT.min_span_px): return false
	axis /= span
	var a := start - left
	var b := end - left
	var tol := clampf(span * float(ShogunProfile.WAIST_CUT.tolerance_scale), float(ShogunProfile.WAIST_CUT.tolerance_min_px), float(ShogunProfile.WAIST_CUT.tolerance_max_px))
	if absf(axis.cross(a)) > tol or absf(axis.cross(b)) > tol: return false
	var lo := clampf(minf(a.dot(axis), b.dot(axis)) / span, 0.0, 1.0)
	var hi := clampf(maxf(a.dot(axis), b.dot(axis)) / span, 0.0, 1.0)
	if hi <= lo: return false
	var next: Array[Vector2] = []
	for gap in openings:
		var merge_epsilon := float(ShogunProfile.WAIST_CUT.merge_epsilon)
		if gap.y < lo - merge_epsilon or gap.x > hi + merge_epsilon:
			next.append(gap)
		else:
			lo = minf(lo, gap.x)
			hi = maxf(hi, gap.y)
	next.append(Vector2(lo,hi))
	next.sort_custom(func(a,b): return a.x < b.x)
	var total := 0.0
	for gap in next: total += gap.y - gap.x
	if total <= fraction + float(ShogunProfile.WAIST_CUT.fraction_epsilon): return true
	if total < float(ShogunProfile.WAIST_CUT.full_epsilon):
		var old := openings
		var pose: PackedVector3Array = actor.model.stage_xf.affine_inverse() * cloth.points
		openings = next
		if not _configure(actor):
			openings = old
			return true
		_resume = pose
	openings = next
	fraction = minf(1.0, total)
	return true
