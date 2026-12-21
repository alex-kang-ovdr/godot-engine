extends "res://core/oda_motion.gd"

# Share the clip list interface with the studio. Samples are native Paragon
# component transforms, with no ODA skeleton or retarget map involved.
const STRIDE := 7
var samples := PackedFloat32Array()
var tracks := PackedInt32Array()
var track_count := 0

func setup(id: String, path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or data.get("version") != 1 or data.get("hero") != id.get_slice("_", 0):
		return false
	if not data.get("bones") is Array or not data.get("clips") is Array or data.clips.size() != 3:
		return false
	for bone in data.bones:
		if not bone is String or bone.is_empty() or bone.to_lower() in order:
			return false
		order.append(bone.to_lower())
	track_count = order.size()
	if not "pelvis" in order or not "head" in order:
		return false
	var offset := 0
	for clip in data.clips:
		if not clip is Dictionary or not clip.get("key") is String or clip.key.is_empty() or clips.has(clip.key):
			return false
		var count := int(clip.get("frames", 0))
		if count < 2 or count > 3600:
			return false
		clip.label = str(clip.get("label", clip.key))
		clip.offset = offset
		clip.duration = count / 60.0
		clips[clip.key] = clip
		names.append(clip.key)
		offset += count * track_count * STRIDE
	var stream := FileAccess.open(path.get_basename() + ".bin", FileAccess.READ)
	if not stream or stream.get_length() != offset * 4:
		return false
	samples = stream.get_buffer(stream.get_length()).to_float32_array()
	for i in range(0, samples.size(), STRIDE):
		if not _position(i).is_finite() or not _rotation(i).is_normalized():
			return false
	return true

func bind_rig(bones: PackedStringArray) -> bool:
	tracks.clear()
	for bone in bones:
		var index := order.find(bone.to_lower())
		if index == -1 and bone in ["pelvis", "spine_03", "head", "hand_l", "hand_r", "foot_l", "foot_r"]:
			return false
		tracks.append(index)
	return true

func _position(i: int) -> Vector3:
	return Vector3(samples[i], samples[i+1], samples[i+2])

func _rotation(i: int) -> Quaternion:
	return Quaternion(samples[i+3], samples[i+4], samples[i+5], samples[i+6])

func pose(actor: RefCounted, key: String, time: float) -> void:
	var clip: Dictionary = clips[key]
	var frame := fposmod(time * 60.0, float(clip.frames))
	var start := int(clip.offset) + floori(frame) * track_count * STRIDE
	var blend := frame - floorf(frame)
	var interpolate := blend > 0.00001 and floori(frame) + 1 < int(clip.frames)
	for i in tracks.size():
		var p: Vector3
		var q: Quaternion
		if tracks[i] >= 0:
			var a := start + tracks[i] * STRIDE
			p = _position(a)
			q = _rotation(a).normalized()
			if interpolate:
				var b := a + track_count * STRIDE
				p = p.lerp(_position(b), blend)
				q = q.slerp(_rotation(b).normalized(), blend)
		else:
			# Skin-specific accessories and the generated cloth bones follow
			# their nearest animated ancestor until the cloth pass updates them.
			var parent: int = actor.bone_parents[i]
			q = actor.world_rot[parent] if parent >= 0 else Quaternion.IDENTITY
			p = actor.skin_xforms[parent] * actor.bone_rest[i] if parent >= 0 else actor.bone_rest[i]
		actor.world_pos[i] = p
		actor.world_rot[i] = q
		var basis := Basis(q)
		actor.skin_xforms[i] = Transform3D(basis, p - basis * actor.bone_rest[i])
