@tool
extends RefCounted
## Pure, atomic multi-key operations. The caller owns full library validation.
## Every success returns a new clip; failures leave all caller data untouched.

const MAX_SELECTION = 1024
const MAX_TRACK_KEYS = 4096
const CLIPBOARD_SCHEMA = "playforge.key-clipboard/v1"
const PROPERTIES = ["translation", "rotation", "scale"]
const AXES = ["x", "y", "z"]
const INTERPOLATIONS = ["linear", "step", "cubic"]


static func _fail(code: String, message: String) -> Dictionary:
	return {"ok": false, "error": {"code": code, "message": message}}


static func _number(value, low: float, high: float, integer: bool = false) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= low and value <= high and (not integer or floorf(float(value)) == float(value))


static func _id(value) -> bool:
	if not value is String or value.is_empty() or value.length() > 96:
		return false
	for c in value:
		if not ((c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") or c in ["_", ".", ":", "-"]):
			return false
	return true


static func _scalar(value, property: String) -> bool:
	return _number(value, 0.000001 if property == "scale" else (-360000 if property == "rotation" else -100000), 100 if property == "scale" else (360000 if property == "rotation" else 100000))


static func _token(track_id: String, key_id: String) -> String:
	return track_id + "/" + key_id


static func _find_key(track: Dictionary, key_id: String) -> Dictionary:
	for key in track.get("keys", []):
		if key is Dictionary and key.get("id") == key_id:
			return key
	return {}


static func _selection(clip: Dictionary, selection) -> Dictionary:
	if not clip.get("tracks") is Dictionary or not _number(clip.get("durationFrames"), 1, 36000, true):
		return _fail("INVALID_CLIP", "키를 편집할 클립의 트랙과 길이를 확인하세요.")
	if not selection is Array or selection.is_empty() or selection.size() > MAX_SELECTION:
		return _fail("INVALID_SELECTION", "선택 키는 1–1,024개여야 합니다.")
	var selected: Dictionary = {}
	var items: Array = []
	for item in selection:
		if not item is Dictionary or item.size() != 2 or not _id(item.get("track_id")) or not _id(item.get("key_id")):
			return _fail("INVALID_SELECTION", "선택 항목에는 track_id와 key_id가 필요합니다.")
		var token = _token(item.track_id, item.key_id)
		if selected.has(token):
			return _fail("DUPLICATE_SELECTION", "같은 키가 선택 목록에 중복되었습니다.")
		var track = clip.tracks.get(item.track_id, {})
		if not track is Dictionary or not track.get("keys") is Array:
			return _fail("TRACK_NOT_FOUND", "선택한 트랙을 찾을 수 없습니다.")
		var key = _find_key(track, item.key_id)
		if key.is_empty():
			return _fail("KEY_NOT_FOUND", "선택한 키를 찾을 수 없습니다.")
		if track.get("property") not in PROPERTIES or track.get("axis") not in AXES or not _id(track.get("boneId")) or not _number(key.get("frame"), 0, clip.durationFrames, true) or not _scalar(key.get("value"), track.property):
			return _fail("INVALID_KEY", "선택한 키의 채널·프레임·값을 확인하세요.")
		if key.get("interpolation") not in INTERPOLATIONS or not _number(key.get("inTangent"), -1000000, 1000000) or not _number(key.get("outTangent"), -1000000, 1000000):
			return _fail("INVALID_KEY", "선택한 키의 보간·접선을 확인하세요.")
		selected[token] = true
		items.append({"track_id": item.track_id, "key_id": item.key_id, "track": track, "key": key})
	return {"ok": true, "selected": selected, "items": items}


static func _new_key_id(track: Dictionary, frame: int) -> String:
	var used: Dictionary = {}
	for key in track["keys"]:
		used[key.id] = true
	var base = "key_" + str(frame)
	var candidate = base
	var suffix = 1
	while used.has(candidate):
		candidate = base + "_copy" + str(suffix)
		suffix += 1
	return candidate


static func transform(clip: Dictionary, options: Dictionary) -> Dictionary:
	var mode = options.get("mode", "move")
	if mode not in ["move", "duplicate", "delete", "interpolation"]:
		return _fail("INVALID_OPERATION", "키 작업은 move·duplicate·delete·interpolation 중 하나입니다.")
	var checked = _selection(clip, options.get("selection"))
	if not checked.ok:
		return checked
	var frame_offset = options.get("frame_offset", 0)
	var value_offset = options.get("value_offset", 0.0)
	if not _number(frame_offset, -36000, 36000, true) or not _number(value_offset, -720000, 720000):
		return _fail("INVALID_OFFSET", "프레임 이동은 정수이며 값 이동은 유한한 수여야 합니다.")
	if mode == "interpolation" and options.get("interpolation") not in INTERPOLATIONS:
		return _fail("INVALID_INTERPOLATION", "보간은 linear·step·cubic 중 하나입니다.")
	if mode in ["delete", "interpolation"] and (frame_offset != 0 or value_offset != 0):
		return _fail("INVALID_OFFSET", "삭제·보간 변경에 이동 값을 함께 지정할 수 없습니다.")
	# Offsets in a curve editor must have one unit and one channel.
	if value_offset != 0:
		var first_track = checked.items[0].track_id
		for item in checked.items:
			if item.track_id != first_track:
				return _fail("MIXED_CHANNEL_VALUES", "값 이동은 같은 채널의 선택 키에만 적용할 수 있습니다.")
	var destinations: Dictionary = {}
	if mode in ["move", "duplicate"]:
		for item in checked.items:
			var target_frame = int(item.key.frame) + int(frame_offset)
			var target_value = float(item.key.value) + float(value_offset)
			if not _number(target_frame, 0, clip.durationFrames, true):
				return _fail("FRAME_OUT_OF_RANGE", "이동한 키가 클립 프레임 범위를 벗어납니다.")
			if not _scalar(target_value, item.track.property):
				return _fail("VALUE_OUT_OF_RANGE", "이동한 키 값이 채널의 유효 범위를 벗어납니다.")
			var destination = item.track_id + "/" + str(target_frame)
			if destinations.has(destination):
				return _fail("KEY_COLLISION", "여러 선택 키의 목적 프레임이 겹칩니다.")
			destinations[destination] = true
			for existing in item.track["keys"]:
				if int(existing.frame) != target_frame:
					continue
				if mode == "move" and checked.selected.has(_token(item.track_id, existing.id)):
					continue
				return _fail("KEY_COLLISION", "목적 프레임에 선택하지 않은 키 또는 원본 키가 있습니다.")
	var result = clip.duplicate(true)
	var result_selection: Array = []
	var touched: Dictionary = {}
	for item in checked.items:
		var track: Dictionary = result.tracks[item.track_id]
		var key = _find_key(track, item.key_id)
		touched[item.track_id] = true
		if mode == "delete":
			track["keys"].erase(key)
			continue
		if mode == "duplicate":
			if track["keys"].size() >= MAX_TRACK_KEYS:
				return _fail("KEY_LIMIT", "트랙은 최대 4,096개 키를 지원합니다.")
			key = key.duplicate(true)
			key.id = _new_key_id(track, int(key.frame) + int(frame_offset))
			track["keys"].append(key)
		if mode in ["move", "duplicate"]:
			key.frame = int(key.frame) + int(frame_offset)
			key.value = float(key.value) + float(value_offset)
		else:
			key.interpolation = options.interpolation
		result_selection.append({"track_id": item.track_id, "key_id": key.id})
	for track_id in touched:
		result.tracks[track_id]["keys"].sort_custom(func(a, b): return a.frame < b.frame)
	return {"ok": true, "clip": result, "selection": result_selection, "affected": checked.items.size()}


static func capture(clip: Dictionary, selection) -> Dictionary:
	var checked = _selection(clip, selection)
	if not checked.ok:
		return checked
	var first_frame = int(clip.durationFrames)
	var last_frame = 0
	for item in checked.items:
		first_frame = mini(first_frame, int(item.key.frame))
		last_frame = maxi(last_frame, int(item.key.frame))
	var keys: Array = []
	for item in checked.items:
		keys.append({"track_id": item.track_id, "bone_id": item.track.boneId, "property": item.track.property, "axis": item.track.axis, "offset": int(item.key.frame) - first_frame, "value": item.key.value, "interpolation": item.key.interpolation, "in_tangent": item.key.inTangent, "out_tangent": item.key.outTangent})
	keys.sort_custom(func(a, b): return a.track_id < b.track_id if a.track_id != b.track_id else a.offset < b.offset)
	return {"ok": true, "clipboard": {"schema": CLIPBOARD_SCHEMA, "source_clip_id": clip.get("id", ""), "source_fps": clip.get("fps", 30), "span_frames": last_frame - first_frame, "keys": keys}}


static func _clipboard_check(clipboard) -> Dictionary:
	if not clipboard is Dictionary or clipboard.get("schema") != CLIPBOARD_SCHEMA:
		return _fail("INVALID_CLIPBOARD", "지원하는 키 클립보드가 아닙니다.")
	for field in clipboard:
		if field not in ["schema", "source_clip_id", "source_fps", "span_frames", "keys"]:
			return _fail("INVALID_CLIPBOARD", "알 수 없는 클립보드 필드입니다.")
	if not _id(clipboard.get("source_clip_id")) or not _number(clipboard.get("source_fps"), 1, 120, true) or not _number(clipboard.get("span_frames"), 0, 36000, true):
		return _fail("INVALID_CLIPBOARD", "클립보드의 원본·FPS·프레임 구간을 확인하세요.")
	if not clipboard.get("keys") is Array or clipboard["keys"].is_empty() or clipboard["keys"].size() > MAX_SELECTION:
		return _fail("INVALID_CLIPBOARD", "클립보드는 1–1,024개 키를 지원합니다.")
	var channels: Dictionary = {}
	var source_tracks: Dictionary = {}
	var low = 36000
	var high = 0
	for key in clipboard["keys"]:
		if not key is Dictionary or key.size() != 9:
			return _fail("INVALID_CLIPBOARD", "클립보드 키의 필드 구성을 확인하세요.")
		for field in ["track_id", "bone_id", "property", "axis", "offset", "value", "interpolation", "in_tangent", "out_tangent"]:
			if not key.has(field): return _fail("INVALID_CLIPBOARD", "클립보드 키의 필드가 누락되었습니다.")
		if not _id(key.track_id) or not _id(key.bone_id) or key.property not in PROPERTIES or key.axis not in AXES or not _number(key.offset, 0, clipboard.span_frames, true) or not _scalar(key.value, key.property):
			return _fail("INVALID_CLIPBOARD", "클립보드의 채널·상대 프레임·값을 확인하세요.")
		if key.interpolation not in INTERPOLATIONS or not _number(key.in_tangent, -1000000, 1000000) or not _number(key.out_tangent, -1000000, 1000000):
			return _fail("INVALID_CLIPBOARD", "클립보드의 보간·접선이 올바르지 않습니다.")
		var semantic = key.bone_id + "/" + key.property + "/" + key.axis
		if source_tracks.has(key.track_id) and source_tracks[key.track_id] != semantic:
			return _fail("INVALID_CLIPBOARD", "같은 원본 트랙 ID가 서로 다른 채널을 가리킵니다.")
		source_tracks[key.track_id] = semantic
		var location = semantic + "/" + str(int(key.offset))
		if channels.has(location): return _fail("KEY_COLLISION", "클립보드에 같은 채널·상대 프레임의 키가 겹칩니다.")
		channels[location] = true
		low = mini(low, int(key.offset))
		high = maxi(high, int(key.offset))
	if low != 0 or high != int(clipboard.span_frames):
		return _fail("INVALID_CLIPBOARD", "클립보드 구간은 첫 키 0부터 마지막 상대 프레임까지여야 합니다.")
	return {"ok": true}


static func paste(clip: Dictionary, clipboard, frame) -> Dictionary:
	if not clip.get("tracks") is Dictionary or not _number(clip.get("durationFrames"), 1, 36000, true) or not _number(frame, 0, clip.durationFrames, true):
		return _fail("INVALID_CLIP", "붙여넣을 클립과 시작 프레임을 확인하세요.")
	var checked = _clipboard_check(clipboard)
	if not checked.ok: return checked
	if int(frame) + int(clipboard.span_frames) > int(clip.durationFrames):
		return _fail("FRAME_OUT_OF_RANGE", "붙여넣는 키 구간이 클립 길이를 벗어납니다.")
	var result = clip.duplicate(true)
	var selection: Array = []
	var touched: Dictionary = {}
	for item in clipboard["keys"]:
		var track: Dictionary = {}
		# Channel identity wins over source IDs, including same-ID / different-channel clips.
		for candidate in result.tracks.values():
			if candidate.boneId == item.bone_id and candidate.property == item.property and candidate.axis == item.axis:
				track = candidate
				break
		if track.is_empty():
			if result.tracks.size() >= 1152:
				return _fail("TRACK_LIMIT", "클립은 최대 1,152개 트랙을 지원합니다.")
			var suffix = result.tracks.size()
			var track_id = "paste_track_" + str(suffix)
			while result.tracks.has(track_id):
				suffix += 1
				track_id = "paste_track_" + str(suffix)
			track = {"id": track_id, "boneId": item.bone_id, "property": item.property, "axis": item.axis, "keys": []}
			result.tracks[track_id] = track
		var target_frame = int(frame) + int(item.offset)
		for key in track["keys"]:
			if int(key.frame) == target_frame:
				return _fail("KEY_COLLISION", "붙여넣을 채널·프레임에 기존 키가 있습니다.")
		if track["keys"].size() >= MAX_TRACK_KEYS:
			return _fail("KEY_LIMIT", "트랙은 최대 4,096개 키를 지원합니다.")
		var id = _new_key_id(track, target_frame)
		track["keys"].append({"id": id, "frame": target_frame, "value": item.value, "interpolation": item.interpolation, "inTangent": item.in_tangent, "outTangent": item.out_tangent})
		touched[track.id] = true
		selection.append({"track_id": track.id, "key_id": id})
	for track_id in touched:
		result.tracks[track_id]["keys"].sort_custom(func(a, b): return a.frame < b.frame)
	return {"ok": true, "clip": result, "selection": selection, "affected": selection.size(), "source_fps": clipboard.source_fps, "timing": "relative frames preserved; no FPS resampling"}
