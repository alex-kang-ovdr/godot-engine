extends RefCounted

# export_oda_motions.py stores absolute reference positions in Vision cm.
# Delta rotations and normalized pelvis translations already use Y-up axes.
var rest := {}
var parents := {}
var order: Array[String] = []
var clips := {}
var names: Array[String] = []
var height: float
var foot_height: float

static func _numbers(value: Variant, count: int) -> bool:
	if not value is Array or value.size() != count:
		return false
	for n in value:
		if not (n is int or n is float) or not is_finite(n):
			return false
	return true

static func _vec(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])

static func _quat(a: Array) -> Quaternion:
	return Quaternion(a[0], a[1], a[2], a[3]).normalized()

func read_file(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 32 * 1024 * 1024:
		return false
	var json := JSON.new()
	return json.parse(file.get_as_text()) == OK and decode(json.data)

func decode(data: Variant) -> bool:
	if not data is Dictionary or data.get("schemaVersion") != 1 or data.get("skeleton") != "SK_PC_ODA":
		return false
	if not data.get("bones") is Array or not data.get("refPoseCm") is Dictionary:
		return false
	if not data.get("clips") is Dictionary or not data.get("clipOrder") is Array or data.clipOrder.is_empty():
		return false
	if not _numbers([data.get("refLowerTorsoZCm"), data.get("refFootZCm")], 2) or data.refLowerTorsoZCm <= 0:
		return false
	var ids: Array[String] = []
	var links := {}
	var bind := {}
	for b in data.bones:
		if not b is Dictionary or not b.get("name") is String or b.name.is_empty() or b.name in bind:
			return false
		if not _numbers([b.get("parent")], 1) or b.parent != int(b.parent) or b.parent < -1 or b.parent >= ids.size():
			return false
		if not _numbers(data.refPoseCm.get(b.name), 3):
			return false
		var v := _vec(data.refPoseCm[b.name])
		bind[b.name] = Vector3(v.x, v.z, -v.y) * 0.01
		links[b.name] = "" if b.parent == -1 else ids[int(b.parent)]
		ids.append(b.name)
	for key in ["Root", "LowerTorso", "Head", "LeftFoot", "RightFoot", "UpperTorso02"]:
		if not bind.has(key):
			return false
	var keys: Array[String] = []
	for key in data.clipOrder:
		if not key is String or key in keys:
			return false
		var clip: Variant = data.clips.get(key)
		if not clip is Dictionary or not _numbers([clip.get("duration")], 1) or clip.duration <= 0:
			return false
		if not clip.get("frames") is Array or clip.frames.is_empty():
			return false
		for f in clip.frames:
			if not f is Dictionary or not _numbers(f.get("lt"), 3) or not f.get("q") is Array or f.q.size() != ids.size():
				return false
			for q in f.q:
				if not _numbers(q, 4) or Quaternion(q[0], q[1], q[2], q[3]).length_squared() < 0.000001:
					return false
		keys.append(key)
	order = ids
	parents = links
	rest = bind
	clips = data.clips
	names = keys
	height = data.refLowerTorsoZCm * 0.01
	foot_height = data.refFootZCm * 0.01
	return true

func sample(key: String, time: float) -> Dictionary:
	var clip: Dictionary = clips[key]
	var frames: Array = clip.frames
	var pos := fposmod(time, clip.duration) / float(clip.duration) * frames.size()
	var lower := floori(pos) % frames.size()
	var a: Dictionary = frames[lower]
	var b: Dictionary = frames[(lower + 1) % frames.size()]
	var t := pos - floorf(pos)
	var pose := {}
	var rotations := {}
	for i in order.size():
		var id := order[i]
		var parent: String = parents[id]
		rotations[id] = _quat(a.q[i]).slerp(_quat(b.q[i]), t)
		if id == "LowerTorso":
			pose[id] = rest[id] + _vec(a.lt).lerp(_vec(b.lt), t) * height
		elif parent == "":
			pose[id] = rest[id]
		else:
			pose[id] = pose[parent] + rotations[parent] * (rest[id] - rest[parent])
	return pose
