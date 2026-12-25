extends RefCounted

# Display-only correction for the two authored patch layouts. Metres, in
# the same actor space as sim_points and active_shapes. Do not move a root.
const HAIR_ROW := [1, 5, 9, 13, 17, 21]
const WAIST_ROWS := [2, 3, 4, 5, 10, 11, 18, 19, 26, 27, 28, 29]
# Only these patch/collider pairs crossed between samples in the motion audit.
const HAIR_SWEEP := [3, 7, 13, 18]
const WAIST_SWEEP := [21, 31]
const MAX_SHIFT := 0.006
const MAX_SWEEP := 0.003

var local_enabled: bool
var sweep_enabled: bool
var _clip := -1
var _frame := -1
var _prior := PackedVector3Array()
var _current := PackedVector3Array()
var _prior_shapes: Array = []
var _shapes: Array = []

func _init(local_contact: bool, swept_contact: bool) -> void:
	local_enabled = local_contact
	sweep_enabled = swept_contact

func begin_frame(clip: int, frame: int, reset: bool) -> void:
	if not sweep_enabled:
		return
	# Rotate history on simulation steps only. Drawing or remapping the same
	# sample a second time must not advance the moving-collider history.
	var continuous := not reset and clip == _clip and frame == _frame + 1
	_prior = _current if continuous else PackedVector3Array()
	_prior_shapes = _shapes if continuous else []
	_current = PackedVector3Array()
	_shapes = []
	_clip = clip
	_frame = frame

# xyz is an outward unit normal, w is signed depth (negative outside).
static func _contact(p: Vector3, a: Vector3, b: Vector3, ra: float, rb: float) -> Vector4:
	var axis := b - a
	var sq := axis.length_squared()
	var t := clampf((p - a).dot(axis) / sq, 0.0, 1.0) if sq > 1e-12 else 0.0
	var d := p - (a + axis * t)
	var dist := d.length()
	var n := d / dist if dist > 1e-7 else Vector3.ZERO
	return Vector4(n.x, n.y, n.z, lerpf(ra, rb, t) - dist)

static func _axis_offset(p: Vector3, shape: Array) -> Vector3:
	if shape[0] == shape[1]:
		return p - shape[0]
	return p - Geometry3D.get_closest_point_to_segment(p, shape[0], shape[1])

static func _sweep(p0: Vector3, p1: Vector3, old: Array, now: Array) -> Vector3:
	# Closest approach in relative space. Approximate for rotating/tapered
	# capsules, so confirm penetration against the interpolated shape.
	var start := _axis_offset(p0, old)
	var delta := _axis_offset(p1, now) - start
	var sq := delta.length_squared()
	if sq < 0.0001: # Less than 1 cm of relative motion.
		return Vector3.ZERO
	var t := -start.dot(delta) / sq
	if t <= 0.0 or t >= 1.0:
		return Vector3.ZERO
	if _contact(p0, old[0], old[1], old[2], old[3]).w >= 0.0 or _contact(p1, now[0], now[1], now[2], now[3]).w >= 0.0:
		return Vector3.ZERO
	var hit := _contact(p0.lerp(p1, t), old[0].lerp(now[0], t), old[1].lerp(now[1], t),
			lerpf(old[2], now[2], t), lerpf(old[3], now[3], t))
	if hit.w <= 0.0:
		return Vector3.ZERO
	# Moving the new endpoint contributes t times the shift at contact.
	return Vector3(hit.x, hit.y, hit.z) * minf((hit.w + 0.00005) / t, MAX_SWEEP)

func apply(palette: Array[Transform3D], rest: PackedVector3Array, actor: RefCounted, hair: bool) -> void:
	var caps: Array = []
	for i in actor.active_shape_groups.size():
		var group: String = actor.active_shape_groups[i]
		if hair and group == "head":
			var shape: Array = actor.active_shapes[i]
			if shape[0] == shape[1]:
				caps.append(shape)
				break
		elif not hair and group == "upper_leg":
			caps.append(actor.active_shapes[i])
	if caps.size() != (1 if hair else 2):
		return
	var base := palette.size() - rest.size()
	if local_enabled:
		var margin := 0.012 if hair else 0.008
		var gain := 0.65 if hair else 0.40
		for j in HAIR_ROW if hair else WAIST_ROWS:
			var p := palette[base + j] * rest[j]
			var best := Vector4(0, 0, 0, -margin)
			for shape in caps:
				var hit := _contact(p, shape[0], shape[1], shape[2], shape[3])
				if hit.w > best.w:
					best = hit
			if best.w > -margin:
				palette[base + j].origin += Vector3(best.x, best.y, best.z) * minf((best.w + margin) * gain, MAX_SHIFT)
	if sweep_enabled:
		var ids := HAIR_SWEEP if hair else WAIST_SWEEP
		_shapes = caps
		_current.resize(ids.size())
		for i in ids.size():
			var j: int = ids[i]
			var p := palette[base + j] * rest[j]
			if _prior.size() == ids.size():
				var k := 0 if hair else i
				var offset := _sweep(_prior[i], p, _prior_shapes[k], caps[k])
				palette[base + j].origin += offset
				p += offset
			_current[i] = p
