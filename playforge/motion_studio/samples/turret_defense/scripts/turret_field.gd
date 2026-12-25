extends Node3D
## Renders N Kepler turrets, one MultiMesh per kind (the original single module mesh:
## mount R=0 + rotating head R=1, all glTF material surfaces).
##
## Godot counterpart of the UE ISM path:
##   * one batch per (kind x material surface) instead of one node tree per turret
##   * per-instance state lives in MultiMesh custom data (kepler_module_mask_instanced.gdshader)
##   * the CPU writes custom data only on events (aim target change, fire) and uploads each
##     dirty kind's buffer once per frame with RenderingServer.multimesh_set_buffer
##   * yaw slew and recoil between events are rebuilt on the GPU from kepler_sim_time
##
## Gameplay addresses turrets by a global id (0..count-1) and never touches buffers.
## destroy(id) swap-removes the instance to the dead tail of its kind's buffer and shrinks
## visible_instance_count, so destroyed turrets cost no vertex work; respawn(id) swaps it back.

const STRIDE := 16 # 12 floats Transform3D (3x4 row-major) + 4 floats custom data
const XF := 12
const NO_FIRE := -1.0e6
const TIME_PARAM := &"kepler_sim_time"


class Group:
	extends RefCounted
	var model: Resource
	var kind := 0
	var count := 0
	var mm := MultiMesh.new()
	var buf := PackedFloat32Array()
	var dirty := false
	var ids := PackedInt32Array() # slot -> global id
	var live := 0 # slots [0, live) are drawn

	func setup(p_model: Resource, p_count: int) -> void:
		model = p_model
		count = p_count
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.instance_count = count
		mm.mesh = model.mesh
		buf.resize(count * STRIDE)
		ids.resize(count)
		live = count

	func write_transform(i: int, t: Transform3D) -> void:
		var o := i * STRIDE
		var b := t.basis
		buf[o + 0] = b.x.x; buf[o + 1] = b.y.x; buf[o + 2] = b.z.x; buf[o + 3] = t.origin.x
		buf[o + 4] = b.x.y; buf[o + 5] = b.y.y; buf[o + 6] = b.z.y; buf[o + 7] = t.origin.y
		buf[o + 8] = b.x.z; buf[o + 9] = b.y.z; buf[o + 10] = b.z.z; buf[o + 11] = t.origin.z

	func custom(i: int) -> Vector4:
		var o := i * STRIDE + XF
		return Vector4(buf[o], buf[o + 1], buf[o + 2], buf[o + 3])

	func set_aim(i: int, yaw_from: float, yaw_to: float, t: float) -> void:
		var o := i * STRIDE + XF
		buf[o] = yaw_from
		buf[o + 1] = yaw_to
		buf[o + 2] = t
		dirty = true

	func set_fire(i: int, t: float) -> void:
		buf[i * STRIDE + XF + 3] = t
		dirty = true

	func init_custom(i: int, yaw: float) -> void:
		var o := i * STRIDE + XF
		buf[o] = yaw
		buf[o + 1] = yaw
		buf[o + 2] = 0.0
		buf[o + 3] = NO_FIRE

	## Exchanges two slots (transform + custom data); returns nothing, caller fixes id maps.
	func swap_slots(a: int, b: int) -> void:
		if a == b:
			return
		var oa := a * STRIDE
		var ob := b * STRIDE
		for k in STRIDE:
			var tmp := buf[oa + k]
			buf[oa + k] = buf[ob + k]
			buf[ob + k] = tmp
		var ia := ids[a]
		ids[a] = ids[b]
		ids[b] = ia
		dirty = true

	func set_live(n: int) -> void:
		live = n
		mm.visible_instance_count = n if n < count else -1
		dirty = true

	func upload_all() -> void:
		mm.buffer = buf
		dirty = false

	func flush() -> bool:
		if not dirty:
			return false
		RenderingServer.multimesh_set_buffer(mm.get_rid(), buf)
		dirty = false
		return true


## Advance kepler_sim_time and upload in _process. Tests turn this off and call advance().
@export var auto_process := true
@export var cast_shadows := true
## > 0: split each kind into square chunks of this many units, one MultiMesh per (kind, chunk),
## so the renderer can frustum/shadow-cull and pick mesh LODs per chunk. 0 = one per kind.
@export var chunk_size := 0.0

var models: Array = []
var stats_flush_usec := 0
var stats_uploads := 0

var _groups: Array[Group] = []
var _group_of := PackedInt32Array() # turret -> buffer group (kind x chunk)
var _kind_of := PackedInt32Array()
var _local_of := PackedInt32Array()
var _pivots := PackedVector3Array() # world-space yaw pivot (mount origin) per turret
var _inv_bases: Array[Basis] = [] # world -> turret local (for aim_at_point)
var _slew := PackedFloat32Array() # per group, rad/s
var _sim_time := 0.0
var _nodes: Array[Node] = []
var _alive := PackedByteArray()


## kinds[i] is the index into p_models for turret i, transforms[i] its mount placement.
func build(p_models: Array, kinds: PackedInt32Array, transforms: Array) -> void:
	clear()
	models = p_models
	var n := kinds.size()
	assert(transforms.size() == n)
	var counts := PackedInt32Array()
	var group_kind := PackedInt32Array()
	var key_to_group := {}
	_group_of.resize(n)
	_kind_of.resize(n)
	_local_of.resize(n)
	_pivots.resize(n)
	_inv_bases.resize(n)
	for i in n:
		var k := kinds[i]
		var key := Vector3i(k, 0, 0)
		if chunk_size > 0.0:
			var o: Vector3 = (transforms[i] as Transform3D).origin
			key = Vector3i(k, floori(o.x / chunk_size), floori(o.z / chunk_size))
		if not key_to_group.has(key):
			key_to_group[key] = counts.size()
			counts.append(0)
			group_kind.append(k)
		var gi: int = key_to_group[key]
		_group_of[i] = gi
		_kind_of[i] = k
		_local_of[i] = counts[gi]
		counts[gi] += 1
	_alive.resize(n)
	_alive.fill(1)

	for m in models:
		_ensure_cull_aabb(m)
	_slew.resize(counts.size())
	for gi in counts.size():
		var g := Group.new()
		g.kind = group_kind[gi]
		g.setup(models[g.kind], counts[gi])
		_groups.append(g)
		_slew[gi] = models[g.kind].turret_slew

	for i in n:
		var g := _groups[_group_of[i]]
		var li := _local_of[i]
		var t: Transform3D = transforms[i]
		g.ids[li] = i
		g.write_transform(li, t)
		g.init_custom(li, 0.0)
		_pivots[i] = t.origin
		_inv_bases[i] = t.basis.inverse()

	for gi in _groups.size():
		var g := _groups[gi]
		g.upload_all()
		_add_mmi(g.mm, "Turrets_%s_%d" % [g.model.id, gi])
	advance(0.0)


func clear() -> void:
	for node in _nodes:
		node.queue_free()
	_nodes.clear()
	_groups.clear()
	models = []


func count() -> int:
	return _group_of.size()


func sim_time() -> float:
	return _sim_time


func kind_of(id: int) -> int:
	return _kind_of[id]


func model_of(id: int) -> Resource:
	return models[_kind_of[id]]


## Number of MultiMeshes (kinds x chunks).
func batch_count() -> int:
	return _groups.size()


func pivot_of(id: int) -> Vector3:
	return _pivots[id]


func is_alive(id: int) -> bool:
	return _alive[id] == 1


## Live turrets of one kind (= that MultiMesh's visible_instance_count), or of all kinds.
func alive_count(kind := -1) -> int:
	var n := 0
	for g in _groups:
		if kind < 0 or g.kind == kind:
			n += g.live
	return n


## Stops drawing a turret: swap it with the last live slot of its kind and shrink the
## visible range. O(1); the id stays valid (queries still work) until respawn().
func destroy(id: int) -> bool:
	if _alive[id] == 0:
		return false
	var g := _groups[_group_of[id]]
	var last := g.live - 1
	var moved := g.ids[last]
	g.swap_slots(_local_of[id], last)
	_local_of[moved] = _local_of[id]
	_local_of[id] = last
	g.set_live(last)
	_alive[id] = 0
	return true


## Brings a destroyed turret back at its mount, facing yaw, with no salvo pending.
func respawn(id: int, yaw := 0.0) -> bool:
	if _alive[id] == 1:
		return false
	var g := _groups[_group_of[id]]
	var slot := g.live
	var moved := g.ids[slot]
	g.swap_slots(_local_of[id], slot)
	_local_of[moved] = _local_of[id]
	_local_of[id] = slot
	g.init_custom(slot, wrapf(yaw, -PI, PI))
	g.set_live(slot + 1)
	_alive[id] = 1
	return true


## Same closed form as the shader (Flight.rotate_toward integrated at turret_slew).
static func yaw_at(c: Vector4, t: float, slew: float) -> float:
	var d := wrapf(c.y - c.x, -PI, PI)
	var prog := clampf((t - c.z) * slew, 0.0, absf(d))
	return c.x + signf(d) * prog


func current_yaw(id: int) -> float:
	return yaw_at(_groups[_group_of[id]].custom(_local_of[id]), _sim_time, _slew[_group_of[id]])


## Radians still to rotate before the muzzle reaches its target (0 = aimed).
func aim_remaining(id: int) -> float:
	var c := _groups[_group_of[id]].custom(_local_of[id])
	var d := absf(wrapf(c.y - c.x, -PI, PI))
	return maxf(d - maxf(_sim_time - c.z, 0.0) * _slew[_group_of[id]], 0.0)


## Start rotating towards yaw (local turret space, 0 = -Z). No-op if that is already the
## target, so calling it every frame with an unchanged target costs no upload.
func aim_yaw(id: int, yaw: float) -> void:
	var g := _groups[_group_of[id]]
	var li := _local_of[id]
	var c := g.custom(li)
	if absf(wrapf(yaw - c.y, -PI, PI)) < 1.0e-4:
		return
	var now_yaw := wrapf(yaw_at(c, _sim_time, _slew[_group_of[id]]), -PI, PI)
	g.set_aim(li, now_yaw, wrapf(yaw, -PI, PI), _sim_time)


## Pose directly (no slew), e.g. for captures and parity tests.
func set_yaw_immediate(id: int, yaw: float) -> void:
	var w := wrapf(yaw, -PI, PI)
	_groups[_group_of[id]].set_aim(_local_of[id], w, w, _sim_time)


static func yaw_towards(local_dir: Vector3) -> float:
	return atan2(-local_dir.x, -local_dir.z)


func aim_at_point(id: int, world_pos: Vector3) -> void:
	var local_dir := _inv_bases[id] * (world_pos - _pivots[id])
	aim_yaw(id, yaw_towards(local_dir))


## Starts a salvo: barrel k recoils at now + barrel_fire_delay[k] (burst) on the GPU.
func fire(id: int, at_time := NAN) -> void:
	_groups[_group_of[id]].set_fire(_local_of[id], _sim_time if is_nan(at_time) else at_time)


func last_fire_time(id: int) -> float:
	return _groups[_group_of[id]].custom(_local_of[id]).w


func advance(delta: float) -> void:
	_sim_time += delta
	RenderingServer.global_shader_parameter_set(TIME_PARAM, _sim_time)


func flush() -> int:
	var t0 := Time.get_ticks_usec()
	var uploads := 0
	for g in _groups:
		if g.flush():
			uploads += 1
	stats_flush_usec = Time.get_ticks_usec() - t0
	stats_uploads = uploads
	return uploads


func _process(delta: float) -> void:
	if auto_process:
		advance(delta)
		flush()


func _add_mmi(mm: MultiMesh, node_name: String) -> void:
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	_nodes.append(mmi)


## The vertex shader spins the head and pushes barrels back, so the culling bounds must
## cover the full yaw circle plus recoil or turrets pop out at screen edges.
## (Kepler itself uses extra_cull_margin = 2.0 on masked meshes for the same reason.)
func _ensure_cull_aabb(model: Resource) -> void:
	var mesh: ArrayMesh = model.mesh
	if mesh == null:
		return
	mesh.custom_aabb = AABB()
	var a: AABB = mesh.get_aabb()
	var r := 0.0
	for x in [a.position.x, a.end.x]:
		for z in [a.position.z, a.end.z]:
			r = maxf(r, Vector2(x, z).length())
	r += model.recoil_distance
	mesh.custom_aabb = AABB(Vector3(-r, a.position.y, -r), Vector3(2.0 * r, a.size.y, 2.0 * r))
