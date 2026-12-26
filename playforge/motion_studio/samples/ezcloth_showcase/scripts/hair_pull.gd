extends RefCounted
## Drag a live strand through temporary EzCloth dynamic attachments.
## This tool never edits links, inverse masses, meshes, or HairCut state.

const PICK_RADIUS_PX := 22.0
const MAX_PULL := 0.19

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
var _origin := Vector2.ZERO
var _held_time := 0.0
var _release_time := 0.0
var _pick_distance := INF
var active := false
var _shogun_particle := -1
var _shogun_base := Vector3.ZERO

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
	var panel: Dictionary = _actor.get_hair_lane_panel(best_lane)
	if panel.is_empty() or not panel.has("cloth") or panel.points.size() < 2:
		return false
	_is_shogun = true
	_camera = camera
	_strand_id = best_lane
	_shogun_particle = mini(4, panel.points.size() - 1)
	_shogun_base = panel.cloth.points[_shogun_particle]
	_press_world = best_world
	_plane_normal = camera.global_transform.basis.z.normalized()
	_origin = screen
	_target_local = Vector3.ZERO
	_pick_distance = best_depth
	held = true
	active = true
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
	return (_hair.p_pos[st.left_ids[r]]+_hair.p_pos[st.right_ids[r]])*0.5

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
		if _hair.p_inv_mass[st.left_ids[selected]] <= 0.0 and _hair.p_inv_mass[st.right_ids[selected]] <= 0.0:
			continue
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
		var ribbon: Dictionary = {}
		if _hair.ten == null:
			continue
		for candidate in _hair.ten.ribbons:
			if int(candidate.get("sid", -1)) == id:
				ribbon = candidate
				break
		if ribbon.is_empty():
			continue
		var local_particles := PackedInt32Array()
		var base_targets := PackedVector3Array()
		var factors := PackedFloat32Array()
		for row_id in rows:
			var pull_factor := smoothstep(0.0, float(selected), float(row_id))
			for global_id in [st.left_ids[row_id], st.right_ids[row_id]]:
				var local_id: int = ribbon.ids.find(global_id)
				if local_id >= 0 and _hair.p_inv_mass[global_id] > 0.0:
					local_particles.append(local_id)
					base_targets.append(ribbon.cloth.points[local_id])
					factors.append(pull_factor)
		if local_particles.is_empty():
			continue
		_neighbors.append({"id":id,"ribbon":ribbon,"particles":local_particles,"base_targets":base_targets,"factors":factors,"row":selected,
			"gain":gain,"offset":Vector3.ZERO,"lag":1.0-gain})

func advance(dt: float) -> void:
	if _strand_id < 0 or dt <= 0.0: return
	if _is_shogun:
		if held: _held_time += dt
		else: _release_time += dt
		var strength := smoothstep(0.0, 0.07, _held_time)
		strength *= 1.0 - smoothstep(0.0, 0.22, _release_time)
		var panel: Dictionary = _actor.get_hair_lane_panel(_strand_id)
		if panel.is_empty() or _actor.cut_hair_lanes.has(_strand_id):
			_clear_drag()
		elif strength > 0.0001:
			var delta: Vector3 = _actor.model.stage_xf.basis * _target_local
			_actor.set_hair_pull_attachment(_strand_id, _shogun_particle, _shogun_base + delta, strength)
		else:
			_actor.clear_hair_pull_attachment(_strand_id, _shogun_particle)
			_clear_drag()
		return
	if held: _held_time+=dt
	else: _release_time+=dt
	var live:=false
	for lock in _neighbors:
		var lag:float=lock.lag
		var strength:=smoothstep(0.0,0.065+0.06*lag,_held_time)
		strength*=1.0-smoothstep(0.0,0.20+0.10*lag,_release_time)
		if strength<=0.0:
			_remove_lock_attachments(lock)
			continue
		var st:Dictionary=_hair.strands[lock.id]
		if _hair_cut._limits.get(lock.id,st.rows)<=lock.row:
			_remove_lock_attachments(lock)
			continue
		live=true
		lock.offset=lock.offset.lerp(_target_local,1.0-exp(-dt/(0.035+0.09*lag)))
		var ribbon = lock.ribbon
		for i in lock.particles.size():
			var particle: int = lock.particles[i]
			var target: Vector3 = lock.base_targets[i] + lock.offset * lock.factors[i]
			if not ribbon.cloth.solver.set_dynamic_attachment(particle, target, strength * lock.gain):
				return
	if not live:
		_clear_drag()
	else:
		active = true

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
	for lock in _neighbors:
		_remove_lock_attachments(lock)
	if _is_shogun and _actor != null and _shogun_particle >= 0:
		_actor.clear_hair_pull_attachment(_strand_id, _shogun_particle)
	held = false
	active = false
	_is_shogun = false
	_camera = null
	_strand_id = -1
	_row = 0.0
	_press_world = Vector3.ZERO
	_plane_normal = Vector3.ZERO
	_target_local = Vector3.ZERO
	_neighbors.clear()
	_held_time = 0.0
	_release_time = 0.0
	_shogun_particle = -1
	_shogun_base = Vector3.ZERO
	_pick_distance = INF

func _remove_lock_attachments(lock: Dictionary) -> void:
	var ribbon = lock.get("ribbon")
	if ribbon == null or not is_instance_valid(ribbon.cloth.solver):
		return
	for particle in lock.get("particles", PackedInt32Array()):
		ribbon.cloth.solver.remove_dynamic_attachment(int(particle))
