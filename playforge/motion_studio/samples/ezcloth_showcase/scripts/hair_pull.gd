extends RefCounted
## Drag a live strand by temporarily offsetting its existing dynamic particles.
## This tool never edits links, inverse masses, meshes, or HairCut state.

const PICK_RADIUS_PX := 22.0
const MAX_PULL := 0.19
const RELAX_STEPS := 6

var held := false

var _actor
var _hair_cut
var _hair
var _camera: Camera3D
var _strand_id := -1
var _row := 0.0
var _press_world := Vector3.ZERO
var _plane_normal := Vector3.ZERO
var _target_local := Vector3.ZERO
var _neighbors: Array[Dictionary] = []
var _initial := PackedVector3Array()
var _origin := Vector2.ZERO
var _held_time := 0.0
var _release_time := 0.0
var _pick_distance := INF

## Distance from camera to the selected centerline hit, for competition with
## other screen-space picks. INF means no active selection.
var hit_distance: float:
	get: return _pick_distance

func setup(actor, hair_cut) -> void:
	_actor = actor
	_hair_cut = hair_cut
	_hair = actor.hair if actor != null else null
	_clear_drag()

var _is_shogun := false
var _shogun_offset := Vector3.ZERO
var _shogun_vel := Vector3.ZERO

func press(camera: Camera3D, screen: Vector2) -> bool:
	_clear_drag()
	if camera == null or _actor == null or _hair_cut == null:
		return false
	if _actor.source == "shogun":
		return _press_shogun(camera, screen)
	if _hair == null or not _hair.has_method("_apply_to_skeleton") or not _hair.has_method("tick"):
		return false
	var pick := _pick_strand(camera, screen)
	if pick.is_empty():
		return false
	_camera = camera
	_strand_id = int(pick.strand)
	_row = float(pick.row)
	_press_world = pick.world
	_plane_normal = camera.global_transform.basis.z.normalized()
	if _plane_normal.is_zero_approx():
		_plane_normal = Vector3.FORWARD
	_target_local = Vector3.ZERO
	_initial = _hair.p_pos.duplicate()
	_origin = screen
	_cache_neighbors()
	_pick_distance = float(pick.distance)
	held = true
	return true

# 쇼군 5레인 헤어 팁 피킹 및 본 오프셋 기반 탄성 당김 처리.
func _press_shogun(camera: Camera3D, screen: Vector2) -> bool:
	var best_lane := -1
	var best_screen := PICK_RADIUS_PX * 1.4
	var best_depth := INF
	var best_world := Vector3.ZERO
	for lane in _actor.get_hair_lane_count():
		if _actor.cut_hair_lanes.has(lane):
			continue
		var a: Vector3 = _hair_cut.center(lane, 0)
		var b: Vector3 = _hair_cut.center(lane, 1)
		var sa := camera.unproject_position(a)
		var sb := camera.unproject_position(b)
		var seg := sb - sa
		var t := clampf((screen - sa).dot(seg) / maxf(seg.length_squared(), 1e-6), 0.0, 1.0)
		var sd := screen.distance_to(sa.lerp(sb, t))
		if sd > best_screen:
			continue
		var w := a.lerp(b, t)
		var depth := camera.global_position.distance_to(w)
		if depth < best_depth - 0.012 or (absf(depth - best_depth) <= 0.012 and sd < best_screen):
			best_lane = lane
			best_screen = sd
			best_depth = depth
			best_world = w
	if best_lane < 0:
		return false
	_is_shogun = true
	_camera = camera
	_strand_id = best_lane
	_press_world = best_world
	_plane_normal = camera.global_transform.basis.z.normalized()
	_origin = screen
	_target_local = Vector3.ZERO
	_pick_distance = best_depth
	held = true
	return true

func move(screen: Vector2) -> void:
	if not held or _camera == null:
		return
	var point: Variant = _screen_plane_point(_camera, screen)
	var start: Variant = _screen_plane_point(_camera, _origin)
	if point == null or start == null:
		return
	if _is_shogun:
		var world_d: Vector3 = point - start
		_target_local = (_actor.global_basis.inverse() * world_d).limit_length(0.11)
		return
	var head: Variant = _head_transform()
	if head == null:
		return
	var world_delta: Vector3 = point - start
	_target_local = (head.basis.inverse() * world_delta).limit_length(MAX_PULL)

func release() -> void:
	held = false

func reset() -> void:
	_clear_drag()

func _mid(st:Dictionary, r:int) -> Vector3:
	return (_initial[st.left_ids[r]]+_initial[st.right_ids[r]])*0.5

# Use head-local distance at press time. Crossing the screen later cannot
# catch a second lock or pull hair through the opposite side of the head.
func _cache_neighbors() -> void:
	var grab:Dictionary = _hair.strands[_strand_id]
	var row:=clampi(roundi(_row),1,grab.rows-1)
	var anchor:=_mid(grab,row)
	var radius:float=[0.088,0.245,0.155][grab.zone]
	for id in _hair.strands.size():
		var st:Dictionary=_hair.strands[id]
		if st.zone!=grab.zone: continue
		var rows:=int(_hair_cut._limits.get(id,st.rows))
		if rows<=1: continue
		var selected:=mini(row,rows-1)
		var distance:=anchor.distance_to(_mid(st,selected))
		for r in range(1,rows):
			var d:=anchor.distance_to(_mid(st,r))
			if d<distance:
				distance=d
				selected=r
		var root_gap:=_mid(st,0).distance_to(_mid(grab,0))
		var separation:float=distance*0.78+root_gap*0.22
		var gain:=1.0-smoothstep(0.0,radius,separation)
		if id==_strand_id: gain=1.0
		elif grab.zone==_hair.Zone.PONYTAIL and rows==st.rows:
			# The ponytail shares one tie, even where the tips fan out.
			gain=0.40+0.53*gain
		else: gain*=0.87
		if gain<0.035: continue
		var base:=PackedVector3Array()
		var fixed:=PackedByteArray()
		for r in rows:
			base.append(_mid(st,r))
			fixed.append(int(_hair.p_inv_mass[st.left_ids[r]]<=0 or _hair.p_inv_mass[st.right_ids[r]]<=0))
		_neighbors.append({"id":id,"base":base,"fixed":fixed,"row":selected,
			"gain":gain,"offset":Vector3.ZERO,"lag":1.0-gain})

func advance(dt: float) -> void:
	if _strand_id < 0 or dt <= 0.0: return
	if _is_shogun:
		var goal := _target_local if held else Vector3.ZERO
		_shogun_vel += ((goal - _shogun_offset) * 180.0 - _shogun_vel * 16.0) * minf(dt, 0.05)
		_shogun_offset += _shogun_vel * minf(dt, 0.05)
		_actor.hair_pull_offsets[_strand_id] = _shogun_offset
		_actor.apply_hair_pull_offsets()
		if not held and _shogun_offset.length_squared() < 1e-6 and _shogun_vel.length_squared() < 1e-4:
			_actor.hair_pull_offsets.erase(_strand_id)
			_actor.apply_hair_pull_offsets()
			_clear_drag()
		return
	if held: _held_time+=dt
	else: _release_time+=dt
	var live:=false
	for lock in _neighbors:
		var lag:float=lock.lag
		var strength:=smoothstep(0.0,0.065+0.06*lag,_held_time)
		strength*=1.0-smoothstep(0.0,0.20+0.10*lag,_release_time)
		if strength<=0.0: continue
		var st:Dictionary=_hair.strands[lock.id]
		if _hair_cut._limits.get(lock.id,st.rows)<lock.base.size(): continue
		live=true
		lock.offset=lock.offset.lerp(_target_local*lock.gain,1.0-exp(-dt/(0.035+0.09*lag)))
		_solve(st,lock,strength)
	if live: _hair._apply_to_skeleton()
	else: _clear_drag()

func _solve(st:Dictionary,lock:Dictionary,strength:float) -> void:
	var base:PackedVector3Array=lock.base
	var fixed:PackedByteArray=lock.fixed
	var rows:=base.size()
	var center:=base.duplicate()
	for r in rows:
		if fixed[r]: continue
		center[r]+=lock.offset*smoothstep(0.0,float(lock.row),float(r))
	for iteration in RELAX_STEPS:
		for r in range(1,rows):
			var edge:=center[r]-center[r-1]
			var length:=base[r].distance_to(base[r-1])
			var correction:=edge-edge.normalized()*clampf(edge.length(),length*0.88,length*1.06)
			if not fixed[r-1]: center[r-1]+=correction*0.5
			if not fixed[r]: center[r]-=correction*(1.0 if fixed[r-1] else 0.5)
	for r in rows:
		if fixed[r]: continue
		for id in [st.left_ids[r],st.right_ids[r]]:
			var target:=_initial[id]+center[r]-base[r]
			# Drag is applied after the native solve. Respect the same root graph.
			if st.zone == _hair.Zone.PONYTAIL and r < _hair.TAIL_ROOT_RANGE.size():
				var rest: Vector3 = _hair.p_rest[id]
				var radius: float = _hair.p_max_dist[id] * maxf(0.05, _hair.params.local_range_scale)
				target = rest + (target - rest).limit_length(radius)
			_hair.p_pos[id]=_hair.p_pos[id].lerp(target,strength)

func _pick_strand(camera: Camera3D, screen: Vector2) -> Dictionary:
	var best := {}
	var best_screen := PICK_RADIUS_PX
	var best_depth := INF
	for id in _hair.strands.size():
		var st: Dictionary = _hair.strands[id]
		var limit: int = int(_hair_cut._limits.get(id, st.rows))
		if st.zone == _hair.Zone.PONYTAIL and camera.global_basis.z.dot(_actor.global_basis.z)>0.8: continue
		for r in range(1, mini(int(st.rows), limit)):
			var a: Vector3 = _hair_cut.center(id, r - 1)
			var b: Vector3 = _hair_cut.center(id, r)
			if st.zone==_hair.Zone.PONYTAIL and r==st.rows-1: b+=a.direction_to(b)*0.28
			var sa := camera.unproject_position(a)
			var sb := camera.unproject_position(b)
			var segment := sb - sa
			var t := clampf((screen - sa).dot(segment) / maxf(segment.length_squared(), 0.000001), 0.0, 1.0)
			var nearest := sa.lerp(sb, t)
			var screen_distance := screen.distance_to(nearest)
			if screen_distance > PICK_RADIUS_PX:
				continue
			var world := a.lerp(b, t)
			var depth := camera.global_position.distance_to(world)
			# The closest centerline on screen is the user's intended target.
			# Depth only resolves near-identical screen hits, where cards overlap.
			var closer_on_screen := screen_distance < best_screen - 0.75
			var screen_tie := absf(screen_distance - best_screen) <= 0.75
			if best.is_empty() or closer_on_screen or (screen_tie and depth < best_depth - 0.012) or (screen_tie and absf(depth - best_depth) <= 0.012 and screen_distance < best_screen):
				best = {"strand": id, "row": float(r - 1) + t, "world": world, "distance": depth}
				best_screen = screen_distance
				best_depth = depth
	return best

func _screen_plane_point(camera: Camera3D, screen: Vector2):
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen).normalized()
	var denominator := direction.dot(_plane_normal)
	if absf(denominator) < 0.00001:
		return null
	var distance := (_press_world - origin).dot(_plane_normal) / denominator
	if distance < 0.0:
		return null
	return origin + direction * distance

func _head_transform():
	if _actor == null or _actor.rig == null or _hair == null or int(_hair.head_bone) < 0:
		return null
	return _actor.rig.global_transform * _actor.rig.get_bone_global_pose(_hair.head_bone)

func _clear_drag() -> void:
	held = false
	_is_shogun = false
	_shogun_offset = Vector3.ZERO
	_shogun_vel = Vector3.ZERO
	_camera = null
	_strand_id = -1
	_row = 0.0
	_press_world = Vector3.ZERO
	_plane_normal = Vector3.ZERO
	_target_local = Vector3.ZERO
	_neighbors.clear()
	_held_time = 0.0
	_release_time = 0.0
	_initial.clear()
	_pick_distance = INF
