extends RefCounted

const SLOT_COUNT := 16
const DRY_DELAY := 2.0
const DRY_DURATION := 3.0
const SHOT_TIME := 0.34
const REPEAT_INTERVAL := 0.14
const PULSE_LENGTH := 0.155
const JET_SEGMENTS := 8
const DROPLET_CAPACITY := 64
const INSTANCE_CAPACITY := SLOT_COUNT * JET_SEGMENTS + DROPLET_CAPACITY
const WET_SHADER_PARAMETER := "wet_spots"

const WetHair = preload("res://scripts/wet_hair.gd")
var hair_wet = WetHair.new()
var _cloth_targets := PackedStringArray()
var _cut
var _lanes: Array[int] = []
var _hair_materials: Array[ShaderMaterial] = []
var _wet_lanes: Array[int] = []

var actor: Node3D
var suit: Object
var tie: Object
var node: MultiMeshInstance3D
var mesh: MultiMesh
var _particle_mesh: SphereMesh
var wet: float = 0.0
var held: bool = false

var _rng := RandomNumberGenerator.new()
var _spots := PackedVector4Array()
var _spot_last_hit := PackedFloat64Array()
var _spot_active := PackedByteArray()
var _shots: Array[Dictionary] = []
var _droplets: Array[Dictionary] = []
var _elapsed: float = 0.0
var _repeat_left: float = 0.0
var _last_camera: Camera3D
var _aim := {}

func setup(p_actor: Node3D, p_suit: Object, p_tie: Object, hair_cut = null) -> void:
	actor = p_actor
	suit = p_suit
	tie = p_tie
	_cut = hair_cut
	if _cut:
		hair_wet.setup(actor, _cut)
		_lanes = hair_wet.lanes
		if _cut._is_shogun:
			for item in actor.hair_meshes:
				var mat: Material = item.mat
				while mat is ShaderMaterial:
					if not _hair_materials.has(mat):
						_hair_materials.append(mat)
					mat = mat.next_pass
		else:
			_hair_materials.assign(actor.hair_materials)
	_rng.seed = 0x57415445524A4554
	_particle_mesh = SphereMesh.new()
	_particle_mesh.radius = 0.5
	_particle_mesh.height = 1.0
	_particle_mesh.radial_segments = 10
	_particle_mesh.rings = 5
	node = MultiMeshInstance3D.new()
	node.name = "WaterJet"
	node.top_level = true
	mesh = MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.mesh = _particle_mesh
	mesh.instance_count = INSTANCE_CAPACITY
	mesh.visible_instance_count = 0
	node.multimesh = mesh
	node.custom_aabb = AABB(Vector3(-4,-4,-4),Vector3(8,8,8))
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.albedo_color = Color.WHITE
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_BACK
	_particle_mesh.material = material
	if actor:
		actor.add_child(node)
	reset()

func reset() -> void:
	if _cut:
		hair_wet.reset()
		_wet_lanes.clear()
		_publish_hair()
	_elapsed = 0.0
	_repeat_left = 0.0
	_last_camera = null
	_aim = {}
	wet = 0.0
	held = false
	_shots.clear()
	_droplets.clear()
	_spots.resize(SLOT_COUNT)
	_spot_last_hit.resize(SLOT_COUNT)
	_spot_active.resize(SLOT_COUNT)
	_cloth_targets.resize(SLOT_COUNT)
	_cloth_targets.fill("")
	if tie != null: tie.wetness = 0.0
	if _cut and _cut._is_shogun:
		actor.set_cloth_wetness({})
	for i in SLOT_COUNT:
		_spots[i] = Vector4.ZERO
		_spot_last_hit[i] = -1000000.0
		_spot_active[i] = 0
	_rng.seed = 0x57415445524A4554
	_publish_wetness()
	if mesh:
		mesh.visible_instance_count = 0

func press(camera: Camera3D, screen: Vector2) -> bool:
	if not camera or not suit or not suit.has_method("impact"):
		return false
	var hit: Dictionary = suit.impact(camera, screen)
	if tie != null and tie.available:
		var neck: Dictionary = tie.water_hit(camera, screen)
		if not neck.is_empty() and (hit.is_empty() or camera.global_position.distance_to(neck.world) <= camera.global_position.distance_to(hit.world) + 0.012):
			hit = neck
	if _cut:
		var lock := _pick_hair(camera, screen)
		if not lock.is_empty() and (hit.is_empty() or camera.global_position.distance_to(lock.world) <= camera.global_position.distance_to(hit.world) + 0.012):
			hit = lock
	if hit.is_empty():
		return false
	held = true
	_last_camera = camera
	_aim = hit
	_launch()
	return true

# 실제 화면에 투영된 가닥 선분 중 가장 앞쪽을 선택한다.
func _pick_hair(camera: Camera3D, screen: Vector2) -> Dictionary:
	var best := {}
	var score := INF
	var radius := clampf(camera.get_viewport().get_visible_rect().size.y * 0.027, 10.0, 32.0)
	for lane in _lanes.size():
		var rows: int = hair_wet.rows(lane)
		if rows < 2:
			continue
		var a: Vector3 = _cut.center(_lanes[lane], 0)
		for r in range(1, rows):
			var b: Vector3 = _cut.center(_lanes[lane], r)
			if not camera.is_position_behind(a) and not camera.is_position_behind(b):
				var sa := camera.unproject_position(a)
				var seg := camera.unproject_position(b) - sa
				var t := clampf((screen - sa).dot(seg) / maxf(seg.length_squared(), 1e-6), 0.0, 1.0)
				var d := screen.distance_to(sa + seg * t)
				var world := a.lerp(b, t)
				var cost := camera.global_position.distance_to(world) + 0.045 * d / radius
				if d <= radius and cost < score:
					best = {"lane":lane, "row":r, "t":t, "world":world}
					score = cost
			a = b
	return best

func _valid(hit: Dictionary) -> bool:
	if hit.has("tie_row"): return hit.tie_row < tie._pieces[0].pos.size()
	return not hit.has("lane") or hair_wet.rows(hit.lane) > hit.row

func _target(hit: Dictionary) -> Vector3:
	if hit.has("tie_row"): return tie.center_world((hit.tie_row - 1 + hit.t) / tie.BANDS)
	if not hit.has("lane"):
		return suit.follow_impact(hit.pins)
	var id := _lanes[hit.lane]
	var a: Vector3 = _cut.center(id, hit.row - 1)
	return a.lerp(_cut.center(id, hit.row), hit.t)

func advance_hair(dt: float) -> void:
	if hair_wet.wet <= 0.0:
		return
	hair_wet.advance(dt)

func pose_hair() -> void:
	if _wet_lanes.is_empty():
		return
	_publish_hair()

func _publish_hair() -> void:
	var spots := PackedVector4Array()
	spots.resize(8)
	var count := 0
	for i in range(_wet_lanes.size() - 1, -1, -1):
		var lane := _wet_lanes[i]
		var rows: int = hair_wet.rows(lane)
		var strength: float = hair_wet.strength(lane)
		if strength <= 0.0 or rows < 2:
			_wet_lanes.remove_at(i)
			continue
		if count < 8:
			for f in [0.28, 0.78]:
				var p: Vector3 = _cut.center(_lanes[lane], roundi((rows - 1) * f))
				spots[count] = Vector4(p.x, p.y, p.z, strength)
				count += 1
	for mat in _hair_materials:
		mat.set_shader_parameter("hair_wet_count", count)
		if count > 0:
			mat.set_shader_parameter("hair_wet_spots", spots)

func _launch() -> void:
	var camera := _last_camera
	var hit := _aim
	if not _valid(hit):
		held = false
		return
	var target := _target(hit)
	var _viewport_size := camera.get_viewport().get_visible_rect().size
	var outside := Vector2(_viewport_size.x + 72.0, _viewport_size.y + 84.0)
	var depth := maxf(camera.global_position.distance_to(target), 0.5)
	var ray_origin := camera.project_ray_origin(outside)
	var ray_direction := camera.project_ray_normal(outside)
	var origin := ray_origin + ray_direction * depth * 0.76
	_shots.append({
		"camera": camera,
		"origin": origin,
		"hit": hit,
		"age": 0.0,
	})
	while _shots.size() > SLOT_COUNT:
		_shots.pop_front()
	_repeat_left = REPEAT_INTERVAL

func advance(dt: float, paused: bool) -> void:
	if paused or dt <= 0.0 or (not held and _shots.is_empty() and _droplets.is_empty() and wet == 0.0):
		return
	_elapsed += dt
	for i in range(_shots.size() - 1, -1, -1):
		var shot := _shots[i]
		if not _valid(shot.hit):
			_shots.remove_at(i)
			continue
		var age: float = shot.age
		shot.age = age + dt
		if age < SHOT_TIME and shot.age >= SHOT_TIME:
			_complete_shot(shot)
		if shot.age >= SHOT_TIME + PULSE_LENGTH:
			_shots.remove_at(i)
	if held:
		_repeat_left -= dt
		if _repeat_left <= 0.0:
			if is_instance_valid(_last_camera):
				_launch()
			_repeat_left = REPEAT_INTERVAL
	else:
		_repeat_left = 0.0
	_update_spots()
	_update_droplets(dt)
	if _shots.is_empty() and _droplets.is_empty() and wet <= 0.0:
		if mesh:
			mesh.visible_instance_count = 0
		return
	_render()

func _complete_shot(shot: Dictionary) -> void:
	var target: Vector3 = _target(shot.hit)
	var hit: Dictionary = shot.hit
	if hit.has("lane"):
		hair_wet.soak(hit.lane, hit.row)
		_wet_lanes.erase(hit.lane)
		_wet_lanes.append(hit.lane)
	else:
		var target_id: String = "tie" if hit.has("tie_row") else ""
		if _cut and _cut._is_shogun: target_id = actor.wet_cloth_target(hit.pins)
		var index := _find_spot(hit.rest, target_id)
		_cloth_targets[index] = target_id
		_spots[index] = Vector4(hit.rest.x, hit.rest.y, hit.rest.z, 1.0)
		_spot_last_hit[index] = _elapsed
		_spot_active[index] = 1
	for j in 8:
		var direction := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(0.1, 1.0), _rng.randf_range(-1.0, 1.0)).normalized()
		_droplets.append({
			"position": target + direction * _rng.randf_range(0.0, 0.018),
			"velocity": direction * _rng.randf_range(0.16, 0.52) + Vector3.UP * _rng.randf_range(0.08, 0.24),
			"age": 0.0,
			"life": _rng.randf_range(0.22, 0.55),
			"size": _rng.randf_range(0.0015, 0.005),
		})
	while _droplets.size() > DROPLET_CAPACITY:
		_droplets.pop_front()

func _find_spot(rest: Vector3, target_id: String) -> int:
	var free_index := -1
	var oldest_index := 0
	var oldest_time := INF
	for i in SLOT_COUNT:
		if _spot_active[i] == 0:
			if free_index < 0: free_index = i
			continue
		var point := Vector3(_spots[i].x, _spots[i].y, _spots[i].z)
		if _cloth_targets[i] == target_id and point.distance_squared_to(rest) < 0.0004:
			return i
		if _spot_last_hit[i] < oldest_time:
			oldest_time = _spot_last_hit[i]
			oldest_index = i
	return free_index if free_index >= 0 else oldest_index

func _update_spots() -> void:
	wet = 0.0
	var cloth := {}
	for i in SLOT_COUNT:
		if _spot_active[i] == 0:
			continue
		var age := _elapsed - _spot_last_hit[i]
		var key := _cloth_targets[i]
		var hold := DRY_DELAY if key.is_empty() else WetHair.HOLD
		var duration := DRY_DURATION if key.is_empty() else WetHair.DRY
		var saturation := clampf(1.0 - (age - hold) / duration, 0.0, 1.0)
		if not key.is_empty():
			cloth[key] = maxf(cloth.get(key, 0.0), saturation)
		_spots[i].w = saturation
		if saturation <= 0.0:
			_spot_active[i] = 0
		wet = maxf(wet, saturation)
	if _cut and _cut._is_shogun:
		actor.set_cloth_wetness(cloth)
	elif tie != null:
		tie.wetness = cloth.get("tie",0.0)
	_publish_wetness()

func _publish_wetness() -> void:
	var count := 0
	for i in SLOT_COUNT:
		if _spot_active.size() > i and _spot_active[i] != 0:
			count = i + 1
	# 쇼군 다중 메시(suit.materials)와 기존 이브/타키/넥타이 머티리얼 모두에 젖음 유니폼을 전파한다.
	var targets: Array = suit.materials.duplicate() if (suit != null and not suit.materials.is_empty()) else [suit._material, suit.lace]
	if suit != null and suit.abdomen != null and suit.abdomen.material != null:
		targets.append(suit.abdomen.material)
	if tie != null and tie.fabric != null:
		targets.append(tie.fabric)
	for material in targets:
		if material is ShaderMaterial:
			material.set_shader_parameter(WET_SHADER_PARAMETER, _spots)
			material.set_shader_parameter("wet_count", count)
			material.set_shader_parameter("wet_time", _elapsed)

func _update_droplets(dt: float) -> void:
	for i in range(_droplets.size() - 1, -1, -1):
		var drop := _droplets[i]
		var age := float(drop["age"]) + dt
		if age >= float(drop["life"]):
			_droplets.remove_at(i)
			continue
		var velocity: Vector3 = drop["velocity"]
		velocity.y -= 1.6 * dt
		drop["velocity"] = velocity
		drop["position"] = (drop["position"] as Vector3) + velocity * dt
		drop["age"] = age
		_droplets[i] = drop

func _render() -> void:
	if not node or not node.multimesh:
		return
	var mm := node.multimesh
	var cursor := 0
	for shot in _shots:
		var progress := clampf(float(shot["age"]) / SHOT_TIME, 0.0, 1.0)
		var origin: Vector3 = shot["origin"]
		var target: Vector3 = _target(shot.hit)
		var camera: Camera3D = shot["camera"]
		var camera_basis := camera.global_basis if is_instance_valid(camera) else Basis.IDENTITY
		var tail := maxf(0.0, (float(shot.age) - PULSE_LENGTH) / SHOT_TIME)
		var previous := _shot_position(origin, target, tail, camera_basis)
		for segment in JET_SEGMENTS:
			var t := lerpf(tail, progress, float(segment+1) / JET_SEGMENTS)
			var point := _shot_position(origin, target, t, camera_basis)
			_set_segment(mm, cursor, previous, point, 0.0033+0.0009*sin(t*36.0-_elapsed*49.0), 0.78)
			cursor += 1
			previous = point
	for drop in _droplets:
		if cursor >= INSTANCE_CAPACITY:
			break
		var life_fraction := 1.0 - float(drop["age"]) / float(drop["life"])
		var size: float = float(drop["size"])
		_set_sphere(mm, cursor, drop["position"], size, clampf(life_fraction, 0.0, 1.0))
		cursor += 1
	mm.visible_instance_count = cursor

func _shot_position(origin: Vector3, target: Vector3, t: float, camera_basis: Basis) -> Vector3:
	var p := origin.lerp(target, t)
	var side := camera_basis.x.normalized()
	var up := camera_basis.y.normalized()
	var bend := sin(t * PI) * 0.13
	return p + side * bend * 0.33 + up * bend

func _set_segment(mm: MultiMesh, index: int, a: Vector3, b: Vector3, radius: float, alpha: float) -> void:
	var delta := b - a
	var length := delta.length()
	if length < 0.0001:
		mm.set_instance_color(index, Color.TRANSPARENT)
		return
	var basis := Basis.looking_at(delta.normalized(), Vector3.UP)
	basis = basis.scaled_local(Vector3(radius * 2.0, radius * 2.0, length * 1.26))
	mm.set_instance_transform(index, Transform3D(basis, (a + b) * 0.5))
	mm.set_instance_color(index, Color(0.44, 0.78, 0.95, alpha))

func _set_sphere(mm: MultiMesh, index: int, position: Vector3, size: float, alpha: float) -> void:
	mm.set_instance_transform(index, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * size * 2.0), position))
	mm.set_instance_color(index, Color(0.67, 0.91, 1.0, alpha))
