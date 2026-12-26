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
var _prior_shapes := PackedVector4Array()
var _shapes := PackedVector4Array()
var _contacts := ClassDB.instantiate("EzClothCollisionSet") as RefCounted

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
	_prior_shapes = _shapes if continuous else PackedVector4Array()
	_current = PackedVector3Array()
	_shapes = PackedVector4Array()
	_clip = clip
	_frame = frame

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
	var packed := PackedVector4Array()
	for shape in caps:
		var a: Vector3 = shape[0]
		var b: Vector3 = shape[1]
		packed.append(Vector4(a.x, a.y, a.z, shape[2]))
		packed.append(Vector4(b.x, b.y, b.z, shape[3]))
	if local_enabled:
		_map_rows(palette, rest, HAIR_ROW if hair else WAIST_ROWS, packed, false, hair)
	if sweep_enabled:
		_shapes = packed
		_current = _map_rows(palette, rest, HAIR_SWEEP if hair else WAIST_SWEEP, packed, true, hair)

func _map_rows(palette: Array[Transform3D], rest: PackedVector3Array, ids: Array,
		caps: PackedVector4Array, swept: bool, hair: bool) -> PackedVector3Array:
	var base := palette.size() - rest.size()
	var points := PackedVector3Array()
	for j in ids:
		points.append(palette[base + j] * rest[j])
	if swept and _prior.size() != ids.size():
		return points
	var mapped: PackedVector3Array
	if swept:
		mapped = _contacts.project_samples(points, caps, _prior, _prior_shapes, 0.00005, 1.0, MAX_SWEEP)
	else:
		mapped = _contacts.project_samples(points, caps, PackedVector3Array(), PackedVector4Array(),
				0.012 if hair else 0.008, 0.65 if hair else 0.40, MAX_SHIFT)
	if mapped.size() != points.size():
		return points
	for i in ids.size():
		palette[base + ids[i]].origin += mapped[i] - points[i]
	return mapped
