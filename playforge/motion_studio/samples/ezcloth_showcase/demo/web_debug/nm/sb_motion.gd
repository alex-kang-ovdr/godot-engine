extends RefCounted

# Loader and slerp/lerp sampler for local/nm/stellarblade_motions.json.
# Pre-parses Vector3/Quaternion tracks once on load so frame sampling is fast.

var clips: Dictionary = {}
var clip_order: PackedStringArray = PackedStringArray()
var loaded := false

func load_file(path := "res://local/nm/stellarblade_motions.json") -> bool:
	if not FileAccess.file_exists(path):
		push_error("Missing Stellar Blade motion bundle: " + path)
		return false
	var raw_text: String = FileAccess.get_file_as_string(path)
	var ok: bool = load_from_json_text(raw_text, false)
	if ok:
		print("SB_MOTION loaded clips=", clips.size(), " path=", path)
	return ok

func load_from_json_text(raw_text: String, merge := false) -> bool:
	if not merge:
		clips.clear()
		clip_order = PackedStringArray()
		loaded = false
	var parsed: Variant = JSON.parse_string(raw_text)
	if not (parsed is Dictionary):
		push_error("Invalid motion JSON payload")
		return false
	var data := parsed as Dictionary
	var raw_clips: Dictionary = data.get("clips", {})
	for cname in data.get("clipOrder", raw_clips.keys()):
		var key: String = str(cname)
		if not raw_clips.has(key):
			continue
		var c: Dictionary = raw_clips[key]
		var bone_arr: Array = c.get("bones", [])
		var packed_bones := PackedStringArray()
		for b in bone_arr:
			packed_bones.append(str(b))
		var raw_frames: Array = c.get("frames", [])
		var frames: Array[Dictionary] = []
		for f in raw_frames:
			var fd: Dictionary = f
			var rp_a: Array = fd.get("rp", [0.0, 0.0, 0.0])
			var bp_a: Array = fd.get("bp", [0.0, 0.0, 0.0])
			var q_raw: Array = fd.get("q", [])
			var q_arr: Array[Quaternion] = []
			q_arr.resize(q_raw.size())
			for qi in q_raw.size():
				var qa: Array = q_raw[qi]
				q_arr[qi] = Quaternion(float(qa[0]), float(qa[1]), float(qa[2]), float(qa[3])).normalized()
			frames.append({
				"rp": Vector3(float(rp_a[0]), float(rp_a[1]), float(rp_a[2])),
				"bp": Vector3(float(bp_a[0]), float(bp_a[1]), float(bp_a[2])),
				"q": q_arr,
				"rm": float(fd.get("rm", 0.0)),
			})
		clips[key] = {
			"character": str(c.get("character", "")),
			"loop": bool(c.get("loop", false)),
			"fps": maxf(1.0, float(c.get("fps", 30.0))),
			"duration": maxf(0.033, float(c.get("duration", 1.0))),
			"bones": packed_bones,
			"frames": frames,
			"rest_fk_err_m": float(c.get("rest_fk_err_m", 0.0)),
			"replay_err_m": float(c.get("replay_err_m", 0.0)),
		}
		if not clip_order.has(key):
			clip_order.append(key)
	loaded = not clips.is_empty()
	return loaded

func has_clip(clip_name: String) -> bool:
	return clips.has(clip_name)

func clip_names(role := "") -> PackedStringArray:
	if role == "":
		return clip_order
	var out := PackedStringArray()
	for cname in clip_order:
		if clips[cname].character == role:
			out.append(cname)
	return out

func duration(clip_name: String) -> float:
	if not clips.has(clip_name):
		return 0.0
	return float(clips[clip_name].duration)

func is_loop(clip_name: String) -> bool:
	if not clips.has(clip_name):
		return false
	return bool(clips[clip_name].loop)

func sample(clip_name: String, time: float) -> Dictionary:
	if not clips.has(clip_name):
		return {}
	var c: Dictionary = clips[clip_name]
	var frames: Array = c.frames
	var n: int = frames.size()
	if n == 0:
		return {}
	var dur: float = float(c.duration)
	var t: float = fposmod(time, dur) if bool(c.loop) and dur > 0.0 else clampf(time, 0.0, dur)
	var fidx: float = clampf(t * float(c.fps), 0.0, float(maxi(n - 1, 0)))
	var i0: int = clampi(int(floorf(fidx)), 0, n - 1)
	var i1: int = mini(i0 + 1, n - 1)
	var alpha: float = clampf(fidx - float(i0), 0.0, 1.0)
	var f0: Dictionary = frames[i0]
	var f1: Dictionary = frames[i1]
	var q0_arr: Array = f0.q
	var q1_arr: Array = f1.q
	var q_out: Array[Quaternion] = []
	q_out.resize(q0_arr.size())
	if i0 == i1 or alpha <= 0.0001:
		for k in q0_arr.size():
			q_out[k] = q0_arr[k]
		return {
			"bones": c.bones,
			"rp": f0.rp,
			"bp": f0.bp,
			"q": q_out,
			"rm": float(f0.get("rm", 0.0)),
		}
	for k in q0_arr.size():
		var qa: Quaternion = q0_arr[k]
		var qb: Quaternion = q1_arr[k]
		q_out[k] = qa.slerp(qb, alpha).normalized()
	return {
		"bones": c.bones,
		"rp": (f0.rp as Vector3).lerp(f1.rp as Vector3, alpha),
		"bp": (f0.bp as Vector3).lerp(f1.bp as Vector3, alpha),
		"q": q_out,
		"rm": lerpf(float(f0.get("rm", 0.0)), float(f1.get("rm", 0.0)), alpha),
	}

static func blend_poses(a: Dictionary, b: Dictionary, alpha: float) -> Dictionary:
	if a.is_empty():
		return b
	if b.is_empty():
		return a
	var w: float = clampf(alpha, 0.0, 1.0)
	if w <= 0.001:
		return a
	if w >= 0.999:
		return b
	var bones_a: PackedStringArray = a.bones
	var bones_b: PackedStringArray = b.bones
	var qa_arr: Array = a.q
	var qb_arr: Array = b.q
	var q_out: Array[Quaternion] = []
	q_out.resize(bones_b.size())
	var same_layout: bool = (bones_a.size() == bones_b.size())
	if same_layout:
		for i in bones_b.size():
			var qa: Quaternion = qa_arr[i]
			var qb: Quaternion = qb_arr[i]
			q_out[i] = qa.slerp(qb, w).normalized()
	else:
		var map_a: Dictionary = {}
		for i in bones_a.size():
			map_a[bones_a[i]] = qa_arr[i]
		for i in bones_b.size():
			var qb: Quaternion = qb_arr[i]
			if map_a.has(bones_b[i]):
				var qa: Quaternion = map_a[bones_b[i]]
				q_out[i] = qa.slerp(qb, w).normalized()
			else:
				q_out[i] = qb
	return {
		"bones": bones_b,
		"rp": (a.rp as Vector3).lerp(b.rp as Vector3, w),
		"bp": (a.bp as Vector3).lerp(b.bp as Vector3, w),
		"q": q_out,
		"rm": float(b.get("rm", 0.0)),
	}
