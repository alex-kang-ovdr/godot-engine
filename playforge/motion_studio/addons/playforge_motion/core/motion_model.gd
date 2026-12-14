@tool
extends RefCounted
## Pure native authoring model. Every command runs on a deep copy before validation.

const KeyBatch = preload("res://addons/playforge_motion/core/key_batch.gd")

const LIBRARY_SCHEMA = "playforge.animation-assets/v1"
const PROPERTIES = ["translation", "rotation", "scale"]
const AXES = ["x", "y", "z"]
const INTERPOLATIONS = ["linear", "step", "cubic"]
const NODE_TYPES = ["clip", "param", "blend", "blend2", "layer", "ik", "output"]
const PORTS = {"clip": {}, "param": {}, "blend": {"a": "pose", "b": "pose", "c": "pose", "speed": "float"}, "blend2": {"a": "pose", "b": "pose", "weight": "float"}, "layer": {"base": "pose"}, "ik": {"pose": "pose"}, "output": {"pose": "pose"}}
const COMMAND_FIELDS = {
	"asset_create_clip": ["clip_id", "name", "skeleton_id", "fps", "duration_frames"],
	"asset_duplicate_clip": ["source_clip_id", "clip_id", "name"],
	"asset_rename_clip": ["clip_id", "name"],
	"asset_set_settings": ["clip_id", "values"],
	"asset_set_key": ["clip_id", "bone_id", "property", "axis", "frame", "value", "interpolation", "in_tangent", "out_tangent"],
	"asset_move_key": ["clip_id", "track_id", "key_id", "frame", "value"],
	"asset_delete_key": ["clip_id", "track_id", "key_id"],
	"asset_transform_keys": ["clip_id", "selection", "mode", "frame_offset", "value_offset", "interpolation"],
	"asset_paste_keys": ["clip_id", "clipboard", "frame"],
	"asset_trim_clip": ["clip_id", "start", "end"],
	"asset_bake_clip": ["clip_id", "step"],
	"asset_import_clip": ["clip", "skeleton", "replace_clip_id"],
	"asset_bind_network": ["clip_id", "node_id"],
	"set_parameters": ["values"], "set_event_range": ["event_id", "start", "end"],
	"set_event_strength": ["event_id", "value"], "set_event_enabled": ["event_id", "enabled"],
	"set_physics": ["values"], "set_transition": ["transition_id", "values"],
	"rename_node": ["node_id", "label"], "move_node": ["node_id", "x", "y"],
	"set_node": ["node_id", "values"],
	"add_node": ["node"], "remove_node": ["node_id"],
	"connect_nodes": ["edge_id", "from", "to", "port"], "disconnect_nodes": ["edge_id"]
}

static func _issue(code: String, message: String, path: String = "") -> Dictionary:
	return {"code": code, "message": message, "path": path, "level": "error"}

static func _fail(code: String, message: String, path: String = "") -> Dictionary:
	return {"ok": false, "error": _issue(code, message, path)}

static var _id_regex: RegEx = null

static func _num(v, low: float, high: float, whole: bool = false) -> bool:
	var t := typeof(v)
	if t != TYPE_INT and t != TYPE_FLOAT:
		return false
	var fv := float(v)
	if not is_finite(fv) or fv < low or fv > high:
		return false
	return not whole or floor(fv) == fv

static func _id(v) -> bool:
	if not (v is String):
		return false
	var s: String = v
	var n := s.length()
	if n == 0 or n > 96:
		return false
	if _id_regex == null:
		_id_regex = RegEx.new()
		_id_regex.compile("^[A-Za-z0-9_.:-]+$")
	return _id_regex.search(s) != null

static func _name(v) -> bool:
	return v is String and not v.strip_edges().is_empty() and v.length() <= 120

static func _vec(v, scale_value: bool = false) -> bool:
	if not v is Array or v.size() != 3:
		return false
	for n in v:
		if not _num(n, 0.000001 if scale_value else -100000.0, 100.0 if scale_value else 100000.0):
			return false
	return true

static func _json_safe(value, depth: int = 0, budget: Array = [0]) -> bool:
	budget[0] += 1
	if depth > 32 or budget[0] > 1800000:
		return false
	match typeof(value):
		TYPE_NIL, TYPE_BOOL:
			if budget.size() > 1: budget[1] += 5
			return true
		TYPE_INT, TYPE_FLOAT:
			if budget.size() > 1: budget[1] += 12
			return is_finite(float(value))
		TYPE_STRING, TYPE_STRING_NAME:
			var slen := (value as String).length() if value is String else String(value).length()
			if budget.size() > 1: budget[1] += slen + 2
			return slen <= 100000
		TYPE_ARRAY:
			if value.size() > 100000:
				return false
			if budget.size() > 1: budget[1] += 2
			for item in value:
				if not _json_safe(item, depth + 1, budget): return false
			return true
		TYPE_DICTIONARY:
			if value.size() > 100000: return false
			if budget.size() > 1: budget[1] += 2
			for k in value:
				if not (k is String or k is StringName): return false
				var ks: String = k if k is String else String(k)
				if ks == "__proto__" or ks == "constructor" or ks == "prototype": return false
				if budget.size() > 1: budget[1] += ks.length() + 4
				if not _json_safe(value[k], depth + 1, budget): return false
			return true
	return false

static func entity(items: Array, id_value: String) -> Dictionary:
	for item in items:
		if item is Dictionary and item.get("id") == id_value: return item
	return {}

static func channel(clip: Dictionary, bone_id: String, property: String, axis: String) -> Dictionary:
	for t in clip.get("tracks", {}).values():
		if t.boneId == bone_id and t.property == property and t.axis == axis: return t
	return {}

static func validate_document(doc, skip_library: bool = false) -> Array:
	if not doc is Dictionary:
		return [_issue("INVALID_JSON", "유효한 JSON 문서가 필요합니다.")]
	if not skip_library:
		var budget := [0, 0]
		if not _json_safe(doc, 0, budget):
			return [_issue("INVALID_JSON", "유효한 JSON 문서가 필요합니다.")]
		if budget[1] > 14 * 1024 * 1024 and JSON.stringify(doc).length() > 20 * 1024 * 1024:
			return [_issue("SIZE_LIMIT", "문서는 20 MiB 이하여야 합니다.")]
	if doc.get("schema", "") not in ["playforge.motion-design/v2", "playforge.motion-document/v1"]:
		return [_issue("INVALID_SCHEMA", "지원하지 않는 모션 문서입니다.")]
	for field in ["animationLibrary", "defaultParameters", "physics"]:
		if not doc.get(field) is Dictionary: return [_issue("MISSING_FIELD", field + " 객체가 필요합니다.")]
	for field in ["nodes", "edges", "events", "transitions"]:
		if not doc.get(field) is Array: return [_issue("MISSING_FIELD", field + " 배열이 필요합니다.")]
	if not skip_library:
		var issues = validate_library(doc.animationLibrary)
		if not issues.is_empty(): return issues
	var p = doc.defaultParameters
	if not _num(p.get("speed"), 0, 6) or not _num(p.get("turn"), -1, 1) or not _num(p.get("blend"), 0, 1):
		return [_issue("INVALID_PARAMETERS", "Speed / Turn / Blend 범위가 올바르지 않습니다.")]
	p = doc.physics
	if not _num(p.get("strength"), 0, 1) or not _num(p.get("limit"), 0, 120, true) or not p.get("balance") is bool:
		return [_issue("INVALID_PHYSICS", "물리 설정 범위가 올바르지 않습니다.")]
	var ids = {}
	if doc.nodes.size() > 128 or doc.edges.size() > 256: return [_issue("NETWORK_LIMIT", "노드 또는 연결 제한을 초과했습니다.")]
	for node in doc.nodes:
		if not node is Dictionary or not _id(node.get("id")) or ids.has(node.id) or node.get("type") not in NODE_TYPES or not _name(node.get("label")):
			return [_issue("INVALID_NODE", "노드 ID, 타입 또는 이름이 올바르지 않습니다.")]
		if not _num(node.get("x"), -10000, 10000) or not _num(node.get("y"), -10000, 10000): return [_issue("INVALID_POSITION", "노드 위치가 올바르지 않습니다.")]
		if node.has("clipAssetId") and not doc.animationLibrary.clips.has(node.clipAssetId): return [_issue("MISSING_CLIP", "바인딩된 클립을 찾을 수 없습니다.")]
		var node_error = validate_node_settings(node, doc.animationLibrary)
		if not node_error.is_empty(): return [_issue("INVALID_NODE_SETTINGS", node_error, "nodes." + node.id)]
		ids[node.id] = node
	var edge_ids = {}; var occupied = {}; var adjacency = {}
	for edge in doc.edges:
		if not edge is Dictionary or not _id(edge.get("id")) or edge_ids.has(edge.id) or not ids.has(edge.get("from")) or not ids.has(edge.get("to")):
			return [_issue("INVALID_EDGE", "연결 ID 또는 노드를 확인하세요.")]
		var source = ids[edge["from"]]; var target = ids[edge["to"]]
		var output_type = "float" if source.type == "param" else "pose"
		var input_type = PORTS[target.type].get(edge.get("port", ""), "")
		if source.type == "output" or input_type != output_type or source.id == target.id: return [_issue("PORT_TYPE", "포트 타입이 맞지 않습니다.")]
		var input_id = target.id + ":" + edge.port
		if occupied.has(input_id): return [_issue("INPUT_OCCUPIED", "하나의 입력에는 하나의 연결만 허용합니다.")]
		edge_ids[edge.id] = true; occupied[input_id] = true
		if not adjacency.has(source.id): adjacency[source.id] = []
		adjacency[source.id].append(target.id)
	for node_id in ids:
		if _cycle(node_id, adjacency, {}, {}): return [_issue("NETWORK_CYCLE", "포즈 그래프의 순환 연결은 허용하지 않습니다.")]
	ids = {}
	if doc.events.size() > 256 or doc.transitions.size() > 128: return [_issue("EVENT_LIMIT", "이벤트 또는 전이 제한을 초과했습니다.")]
	for event in doc.events:
		if not event is Dictionary or not _id(event.get("id")) or ids.has(event.id): return [_issue("INVALID_EVENT", "이벤트 ID가 올바르지 않습니다.")]
		if not _name(event.get("label")) or not _num(event.get("track"), 0, 2, true): return [_issue("INVALID_EVENT", "이벤트 이름과 0–2번 트랙을 확인하세요.")]
		if not _num(event.get("start"), 0, 179, true) or not _num(event.get("end"), 1, 180, true) or event.end <= event.start or not _num(event.get("strength"), 0, 1) or not event.get("enabled") is bool:
			return [_issue("INVALID_EVENT", "이벤트 구간·강도·활성 값이 올바르지 않습니다.")]
		ids[event.id] = true
	ids = {}
	for transition in doc.transitions:
		if not transition is Dictionary or not _id(transition.get("id")) or ids.has(transition.id) or not _num(transition.get("duration"), 0, 5): return [_issue("INVALID_TRANSITION", "전이 ID 또는 시간이 올바르지 않습니다.")]
		if not _name(transition.get("from")) or not _name(transition.get("to")): return [_issue("INVALID_TRANSITION", "전이의 시작·도착 상태 이름을 확인하세요.")]
		if transition.has("threshold") and not _num(transition.threshold, -10, 10): return [_issue("INVALID_THRESHOLD", "전이 임계값 범위를 확인하세요.")]
		ids[transition.id] = true
	return []

static func validate_node_settings(node: Dictionary, lib: Dictionary) -> String:
	var type = node.get("type", "")
	if node.has("enabled") and not node.enabled is bool: return "Enabled는 boolean이어야 합니다."
	for field in ["playbackSpeed", "phaseOffset", "loop"]:
		if node.has(field) and type not in ["clip", "layer"]: return field + "는 Clip 또는 Layer에만 사용할 수 있습니다."
	if node.has("playbackSpeed") and not _num(node.playbackSpeed, 0, 4): return "재생 속도는 0–4입니다."
	if node.has("phaseOffset") and not _num(node.phaseOffset, 0, 1): return "위상 오프셋은 0–1입니다."
	if node.has("loop") and not node.loop is bool: return "Loop는 boolean이어야 합니다."
	if node.has("clipAssetId") and (type not in ["clip", "layer"] or not _id(node.clipAssetId) or not lib.clips.has(node.clipAssetId)): return "Clip/Layer에 유효한 클립 ID를 지정하세요."
	if node.has("parameterName") and (type != "param" or node.parameterName not in ["speed", "turn", "blend"]): return "Parameter는 speed, turn, blend 중 하나입니다."
	if node.has("blendPositions"):
		if type != "blend" or not node.blendPositions is Array or node.blendPositions.size() != 3: return "Blend 임계점은 3개 숫자입니다."
		var previous = -100000.0
		for position in node.blendPositions:
			if not _num(position, -10, 10) or position <= previous: return "Blend 임계점은 -10–10 범위에서 엄격하게 증가해야 합니다."
			previous = position
	if node.has("weight") and (type not in ["layer", "blend2", "ik"] or not _num(node.weight, 0, 1)): return "Layer/Blend2/IK Weight는 0–1입니다."
	if node.has("maskBones"):
		if type != "layer" or not node.maskBones is Array or node.maskBones.size() > 128: return "Layer mask는 최대 128개 본 ID 배열입니다."
		var bone_ids = {}; var seen = {}
		var rigs = lib.skeletons.values()
		if lib.clips.has(node.get("clipAssetId", "")): rigs = [lib.skeletons[lib.clips[node.clipAssetId].skeletonId]]
		for rig in rigs:
			for bone in rig.bones: bone_ids[bone.id] = true
		for bone_id in node.maskBones:
			if not _id(bone_id) or not bone_ids.has(bone_id) or seen.has(bone_id): return "Mask의 본 ID가 없거나 중복되었습니다."
			seen[bone_id] = true
	var ik_fields = ["ikRootBone", "ikMidBone", "ikTipBone", "ikTarget", "ikPole"]
	var ik_count = 0
	for field in ik_fields:
		if node.has(field):
			if type != "ik": return "IK 설정은 IK 노드에만 사용할 수 있습니다."
			ik_count += 1
	if ik_count > 0:
		if ik_count != ik_fields.size(): return "IK Root/Mid/Tip 본과 Target/Pole을 함께 지정하세요."
		for field in ["ikRootBone", "ikMidBone", "ikTipBone"]:
			if not _id(node[field]): return "유효한 IK 본 ID가 필요합니다."
		if node.ikRootBone == node.ikMidBone or node.ikRootBone == node.ikTipBone or node.ikMidBone == node.ikTipBone:
			return "IK 체인은 서로 다른 세 본이어야 합니다."
		if not _vec(node.ikTarget) or not _vec(node.ikPole):
			return "IK Target/Pole은 유한한 skeleton-space XYZ 좌표입니다."
		var chain_found = false
		for rig in lib.skeletons.values():
			var root_bone = entity(rig.bones, node.ikRootBone)
			var mid_bone = entity(rig.bones, node.ikMidBone)
			var tip_bone = entity(rig.bones, node.ikTipBone)
			if not root_bone.is_empty() and not mid_bone.is_empty() and not tip_bone.is_empty() and mid_bone.parentId == root_bone.id and tip_bone.parentId == mid_bone.id:
				chain_found = true
		if not chain_found: return "IK Root → Mid → Tip은 같은 리그의 직접 연결된 세 본이어야 합니다."
	return ""

static func _cycle(id_value, adjacency: Dictionary, visiting: Dictionary, visited: Dictionary) -> bool:
	if visiting.has(id_value): return true
	if visited.has(id_value): return false
	visiting[id_value] = true
	for child in adjacency.get(id_value, []):
		if _cycle(child, adjacency, visiting, visited): return true
	visiting.erase(id_value); visited[id_value] = true
	return false

static func validate_library(lib) -> Array:
	if not lib is Dictionary or lib.get("schema") != LIBRARY_SCHEMA or not lib.get("clips") is Dictionary or not lib.get("skeletons") is Dictionary:
		return [_issue("INVALID_LIBRARY", "애니메이션 라이브러리 구조를 확인하세요.")]
	if lib.skeletons.is_empty() or lib.skeletons.size() > 8 or lib.clips.size() > 32: return [_issue("LIBRARY_LIMIT", "라이브러리는 1–8개 리그와 최대 32개 클립을 지원합니다.")]
	for sid in lib.skeletons:
		var skeleton = lib.skeletons[sid]
		if not skeleton is Dictionary or not _id(sid) or skeleton.get("id") != sid or not _name(skeleton.get("name")) or skeleton.get("unit") != "m" or skeleton.get("upAxis") != "Y" or skeleton.get("rotationOrder", "XYZ") != "XYZ": return [_issue("INVALID_SKELETON", "리그는 meter / Y-up / XYZ 좌표를 사용해야 합니다.")]
		if not skeleton.get("bones") is Array or skeleton.bones.is_empty() or skeleton.bones.size() > 128: return [_issue("BONE_LIMIT", "리그는 1–128개 본을 지원합니다.")]
		var ids = {}; var roots = 0
		for bone in skeleton.bones:
			if not bone is Dictionary or not _id(bone.get("id")) or ids.has(bone.id) or not _name(bone.get("name")): return [_issue("INVALID_BONE", "본 ID 또는 이름이 올바르지 않습니다.")]
			if not _vec(bone.get("translation")) or not _vec(bone.get("rotation")) or not _vec(bone.get("scale"), true): return [_issue("INVALID_BONE_TRS", "본의 기본 TRS를 확인하세요.")]
			if bone.get("parentId") == null: roots += 1
			elif not _id(bone.parentId): return [_issue("INVALID_PARENT", "부모 본 ID를 확인하세요.")]
			ids[bone.id] = bone
		if roots != 1: return [_issue("ROOT_COUNT", "리그에는 하나의 root가 필요합니다.")]
		for bone in skeleton.bones:
			var seen = {}; var cursor = bone
			while not cursor.is_empty():
				if seen.has(cursor.id): return [_issue("BONE_CYCLE", "본 계층에 순환이 있습니다.")]
				seen[cursor.id] = true
				if cursor.parentId == null: break
				if not ids.has(cursor.parentId): return [_issue("MISSING_PARENT", "부모 본을 찾을 수 없습니다.")]
				cursor = ids[cursor.parentId]
	var total_keys = 0
	for cid in lib.clips:
		var clip = lib.clips[cid]
		if not clip is Dictionary or not _id(cid) or clip.get("id") != cid or not _name(clip.get("name")) or not lib.skeletons.has(clip.get("skeletonId")): return [_issue("INVALID_CLIP", "클립 ID, 이름 또는 리그 참조를 확인하세요.")]
		if not _num(clip.get("fps"), 1, 120, true) or not _num(clip.get("durationFrames"), 1, 36000, true): return [_issue("INVALID_DURATION", "FPS는 1–120, 길이는 1–36000 프레임입니다.")]
		if not _num(clip.get("rangeStart"), 0, clip.durationFrames - 1, true) or not _num(clip.get("rangeEnd"), clip.rangeStart + 1, clip.durationFrames, true): return [_issue("INVALID_RANGE", "작업 구간을 확인하세요.")]
		if not clip.get("loop") is bool or clip.get("rootMotion") not in ["preserve", "in_place", "extract"] or not clip.get("source") is Dictionary or not clip.get("tracks") is Dictionary: return [_issue("INVALID_CLIP_SETTINGS", "클립 설정 또는 트랙 구조를 확인하세요.")]
		if clip.tracks.size() > 1152: return [_issue("TRACK_LIMIT", "트랙 제한을 초과했습니다.")]
		var channels = {}; var bones = {}
		for b in lib.skeletons[clip.skeletonId].bones: bones[b.id] = true
		for tid in clip.tracks:
			var track = clip.tracks[tid]
			if not track is Dictionary or not _id(tid) or track.get("id") != tid or not bones.has(track.get("boneId")) or track.get("property") not in PROPERTIES or track.get("axis") not in AXES: return [_issue("INVALID_TRACK", "트랙 ID 또는 채널을 확인하세요.")]
			var semantic = track.boneId + "." + track.property + "." + track.axis
			if channels.has(semantic): return [_issue("DUPLICATE_CHANNEL", "동일 본·채널이 중복되었습니다.")]
			channels[semantic] = true
			if not track.get("keys") is Array or track["keys"].size() > 4096: return [_issue("KEY_LIMIT", "트랙은 최대 4096개 키를 지원합니다.")]
			var key_ids = {}; var last_frame = -1
			for key in track["keys"]:
				if not key is Dictionary or not _id(key.get("id")) or key_ids.has(key.id) or not _num(key.get("frame"), 0, clip.durationFrames, true): return [_issue("INVALID_KEY", "키 ID 또는 프레임을 확인하세요.")]
				if key.frame <= last_frame: return [_issue("DUPLICATE_KEY_FRAME", "키는 프레임 순서로 정렬되고 서로 다른 프레임을 사용해야 합니다.")]
				if not _scalar(key.get("value"), track.property) or key.get("interpolation") not in INTERPOLATIONS or not _num(key.get("inTangent"), -1000000, 1000000) or not _num(key.get("outTangent"), -1000000, 1000000): return [_issue("INVALID_KEY_VALUE", "키 값·보간·접선이 올바르지 않습니다.")]
				key_ids[key.id] = true; last_frame = key.frame
			total_keys += track["keys"].size()
	if total_keys > 100000: return [_issue("TOTAL_KEY_LIMIT", "전체 100000개 키 제한을 초과했습니다.")]
	return []

static func _scalar(value, property: String) -> bool:
	return _num(value, 0.000001 if property == "scale" else (-360000 if property == "rotation" else -100000), 100 if property == "scale" else (360000 if property == "rotation" else 100000))

static func same_skeleton(a: Dictionary, b: Dictionary, tolerance: float = 0.00001) -> bool:
	if is_same(a, b): return true
	if a.get("unit") != b.get("unit") or a.get("upAxis") != b.get("upAxis") or a.get("rotationOrder", "XYZ") != b.get("rotationOrder", "XYZ"): return false
	if not a.get("bones") is Array or not b.get("bones") is Array or a.bones.size() != b.bones.size(): return false
	var by_id = {}
	for bone in a.bones:
		if not bone is Dictionary or not _id(bone.get("id")): return false
		by_id[bone.id] = bone
	for bone in b.bones:
		if not bone is Dictionary or not by_id.has(bone.get("id")): return false
		var old = by_id[bone.id]
		if old.get("parentId") != bone.get("parentId"): return false
		for property in PROPERTIES:
			if not _vec(old.get(property), property == "scale") or not _vec(bone.get(property), property == "scale"): return false
		for property in ["translation", "scale"]:
			for axis in range(3):
				if absf(float(old[property][axis]) - float(bone[property][axis])) > tolerance: return false
		var old_rotation = local_transform({"translation": [0, 0, 0], "rotation": old.rotation, "scale": [1, 1, 1]}).basis
		var new_rotation = local_transform({"translation": [0, 0, 0], "rotation": bone.rotation, "scale": [1, 1, 1]}).basis
		for axis in range(3):
			if old_rotation[axis].distance_to(new_rotation[axis]) > tolerance: return false
	return true

static func sample_track(track: Dictionary, frame: float, fallback: float = 0.0) -> float:
	var keys: Array = track.get("keys", [])
	var n := keys.size()
	if n == 0: return fallback
	var k0: Dictionary = keys[0]
	var f0 := float(k0.frame)
	if frame <= f0: return float(k0.value)
	var kn: Dictionary = keys[n - 1]
	if frame >= float(kn.frame): return float(kn.value)
	var lo := 0
	var hi := n - 1
	while lo + 1 < hi:
		var mid := (lo + hi) >> 1
		if float(keys[mid].frame) < frame:
			lo = mid
		else:
			hi = mid
	var b: Dictionary = keys[hi]
	if frame == float(b.frame): return float(b.value)
	var a: Dictionary = keys[lo]
	var af := float(a.frame)
	var span := float(b.frame) - af
	var t := (frame - af) / span
	var interp: String = str(a.interpolation)
	if interp == "step": return float(a.value)
	if interp == "cubic":
		var av := float(a.value)
		var bv := float(b.value)
		var t2 := t * t
		var t3 := t2 * t
		return (2.0 * t3 - 3.0 * t2 + 1.0) * av + (t3 - 2.0 * t2 + t) * span * float(a.outTangent) + (-2.0 * t3 + 3.0 * t2) * bv + (t3 - t2) * span * float(b.inTangent)
	return lerpf(float(a.value), float(b.value), t)

static func _boundary(track: Dictionary, frame: float, fallback: float) -> Dictionary:
	var result = {"value": sample_track(track, frame, fallback), "interpolation": "linear", "inTangent": 0.0, "outTangent": 0.0}
	var keys = track["keys"]
	if keys.size() < 2 or frame < keys[0].frame or frame > keys[-1].frame: return result
	var hi = 1
	while hi < keys.size() - 1 and keys[hi].frame < frame: hi += 1
	var a = keys[hi - 1]; var b = keys[hi]; var span = float(b.frame - a.frame); var t = (frame - a.frame) / span
	var derivative = 0.0 if a.interpolation == "step" else (b.value - a.value) / span
	if a.interpolation == "cubic": derivative = ((6 * t * t - 6 * t) * a.value + (3 * t * t - 4 * t + 1) * span * a.outTangent + (-6 * t * t + 6 * t) * b.value + (3 * t * t - 2 * t) * span * b.inTangent) / span
	result.interpolation = a.interpolation; result.inTangent = derivative; result.outTangent = derivative
	return result

static func _locals(skeleton: Dictionary, clip: Dictionary, frame: float) -> Dictionary:
	var result: Dictionary = {}
	for bone in skeleton.bones:
		result[bone.id] = {"translation": bone.translation.duplicate(), "rotation": bone.rotation.duplicate(), "scale": bone.scale.duplicate()}
	for track in clip.tracks.values():
		var values: Array = result[track.boneId][track.property]
		var ax: String = track.axis
		var axis := 0 if ax == "x" else (1 if ax == "y" else 2)
		values[axis] = sample_track(track, frame, float(values[axis]))
	return result

static func local_transform(local: Dictionary) -> Transform3D:
	var r: Array = local.rotation
	var s: Array = local.scale
	var t: Array = local.translation
	var basis := Basis.from_euler(Vector3(deg_to_rad(float(r[0])), deg_to_rad(float(r[1])), deg_to_rad(float(r[2]))), EULER_ORDER_ZYX)
	var sx := float(s[0]); var sy := float(s[1]); var sz := float(s[2])
	if sx != 1.0 or sy != 1.0 or sz != 1.0:
		basis = basis.scaled_local(Vector3(sx, sy, sz))
	return Transform3D(basis, Vector3(float(t[0]), float(t[1]), float(t[2])))

static func world_from_locals(skeleton: Dictionary, locals: Dictionary) -> Dictionary:
	var world: Dictionary = {}
	var bones: Array = skeleton.bones
	var deferred: Array = []
	for bone in bones:
		var bid = bone.id
		var pid = bone.parentId
		if pid == null:
			world[bid] = local_transform(locals[bid])
		elif world.has(pid):
			world[bid] = world[pid] * local_transform(locals[bid])
		else:
			deferred.append(bone)
	if not deferred.is_empty():
		for _pass_index in range(deferred.size()):
			var remaining: Array = []
			for bone in deferred:
				var bid = bone.id
				var pid = bone.parentId
				if world.has(pid):
					world[bid] = world[pid] * local_transform(locals[bid])
				else:
					remaining.append(bone)
			deferred = remaining
			if deferred.is_empty():
				break
	return world

static func _sample_root_base_translation(root_bone: Dictionary, clip: Dictionary) -> Array:
	var base_t: Array = root_bone.translation.duplicate()
	var rid: String = str(root_bone.id)
	var start_frame := float(clip.rangeStart)
	for track in clip.tracks.values():
		if track.boneId == rid and track.property == "translation":
			var ai := 0 if track.axis == "x" else (1 if track.axis == "y" else 2)
			base_t[ai] = sample_track(track, start_frame, float(base_t[ai]))
	return base_t

static func sample_pose(doc: Dictionary, clip_id: String, frame: float, raw: bool = false, compute_world: bool = true) -> Dictionary:
	var lib = doc.get("animationLibrary", {})
	var clips = lib.get("clips", {})
	if not clips.has(clip_id): return _fail("CLIP_NOT_FOUND", "클립을 찾을 수 없습니다.")
	if not is_finite(frame): return _fail("INVALID_FRAME", "프레임은 유한한 수여야 합니다.")
	var clip: Dictionary = clips[clip_id]
	var skeleton: Dictionary = lib.skeletons[clip.skeletonId]
	frame = clampf(frame, 0.0, float(clip.durationFrames))
	var locals := _locals(skeleton, clip, frame)
	var root_bone: Dictionary = {}
	var root_id := ""
	for bone in skeleton.bones:
		if bone.parentId == null:
			root_bone = bone
			root_id = str(bone.id)
			break
	var delta := Vector3.ZERO
	var preview_locals := locals
	if not root_id.is_empty():
		var base_t := _sample_root_base_translation(root_bone, clip)
		var cur_t: Array = locals[root_id].translation
		delta = Vector3(float(cur_t[0]) - float(base_t[0]), float(cur_t[1]) - float(base_t[1]), float(cur_t[2]) - float(base_t[2]))
		if clip.rootMotion in ["in_place", "extract"]:
			preview_locals = locals.duplicate(false)
			var root_copy: Dictionary = locals[root_id].duplicate(false)
			root_copy.translation = [base_t[0], cur_t[1], base_t[2]]
			preview_locals[root_id] = root_copy
	var selected_locals := locals if raw else preview_locals
	var world: Dictionary = world_from_locals(skeleton, selected_locals) if compute_world else {}
	return {"ok": true, "clip_id": clip_id, "frame": frame, "fps": clip.fps, "seconds": frame / clip.fps, "locals": locals, "preview_locals": preview_locals, "world": world, "root_delta": delta, "root_id": root_id, "skeleton": skeleton}

static func _require(command: Dictionary, fields: Array) -> String:
	for field in fields:
		if not command.has(field): return "필수 필드가 없습니다: " + field
	return ""

static func _key_id(track: Dictionary, frame: int) -> String:
	var candidate = "key_" + str(frame); var suffix = 1
	while not entity(track["keys"], candidate).is_empty():
		candidate = "key_" + str(frame) + "_" + str(suffix); suffix += 1
	return candidate

static func _apply(doc: Dictionary, c: Dictionary) -> String:
	var op = c.get("op", "")
	if not COMMAND_FIELDS.has(op): return "지원하지 않는 명령: " + str(op)
	for field in c:
		if field != "op" and field not in COMMAND_FIELDS[op]: return "알 수 없는 명령 필드: " + field
	var lib = doc.animationLibrary; var clip = lib.clips.get(c.get("clip_id", ""), {})
	if op in ["asset_rename_clip", "asset_set_settings", "asset_set_key", "asset_move_key", "asset_delete_key", "asset_transform_keys", "asset_paste_keys", "asset_trim_clip", "asset_bake_clip", "asset_bind_network"] and clip.is_empty(): return "클립을 찾을 수 없습니다."
	var required = COMMAND_FIELDS[op].duplicate()
	for optional in ["interpolation", "in_tangent", "out_tangent", "replace_clip_id", "step"]: required.erase(optional)
	if op == "asset_move_key": required.erase("value")
	if op == "asset_transform_keys":
		required.erase("frame_offset")
		required.erase("value_offset")
	if op == "connect_nodes": required.erase("edge_id")
	var missing = _require(c, required)
	if not missing.is_empty(): return missing
	match op:
		"asset_create_clip":
			if not _id(c.clip_id) or lib.clips.has(c.clip_id) or not _name(c.name) or not lib.skeletons.has(c.skeleton_id) or not _num(c.fps, 1, 120, true) or not _num(c.duration_frames, 1, 36000, true): return "새 클립의 ID·이름·리그·FPS·길이를 확인하세요."
			lib.clips[c.clip_id] = {"id": c.clip_id, "name": c.name.strip_edges(), "skeletonId": c.skeleton_id, "fps": c.fps, "durationFrames": c.duration_frames, "rangeStart": 0, "rangeEnd": c.duration_frames, "loop": false, "rootMotion": "preserve", "tracks": {}, "source": {"kind": "authored", "fileName": null}}
		"asset_duplicate_clip":
			if not lib.clips.has(c.source_clip_id) or not _id(c.clip_id) or lib.clips.has(c.clip_id) or not _name(c.name): return "복제할 클립 또는 새 ID를 확인하세요."
			var duplicate = lib.clips[c.source_clip_id].duplicate(true); duplicate.id = c.clip_id; duplicate.name = c.name.strip_edges(); duplicate.source.derivedFrom = c.source_clip_id; lib.clips[c.clip_id] = duplicate
		"asset_rename_clip":
			if not _name(c.name): return "클립 이름은 1–120자입니다."
			clip.name = c.name.strip_edges()
		"asset_set_settings":
			if not c["values"] is Dictionary or c["values"].is_empty(): return "변경할 설정이 필요합니다."
			var mapping = {"fps": "fps", "duration_frames": "durationFrames", "range_start": "rangeStart", "range_end": "rangeEnd", "loop": "loop", "root_motion": "rootMotion"}
			for field in c["values"]:
				if not mapping.has(field): return "지원하지 않는 클립 설정입니다."
				if field == "duration_frames" and clip.rangeEnd == clip.durationFrames and not c["values"].has("range_end"): clip.rangeEnd = c["values"][field]
				clip[mapping[field]] = c["values"][field]
		"asset_set_key":
			if not c.bone_id is String or entity(lib.skeletons[clip.skeletonId].bones, c.bone_id).is_empty() or c.property not in PROPERTIES or c.axis not in AXES or not _num(c.frame, 0, clip.durationFrames, true) or not _scalar(c.value, c.property): return "키의 본·채널·프레임·값을 확인하세요."
			var track = channel(clip, c.bone_id, c.property, c.axis)
			if track.is_empty():
				var tid = c.bone_id + "." + c.property + "." + c.axis
				if clip.tracks.has(tid): return "자동 생성 트랙 ID가 충돌했습니다."
				track = {"id": tid, "boneId": c.bone_id, "property": c.property, "axis": c.axis, "keys": []}; clip.tracks[tid] = track
			var selected_key = {}
			for k in track["keys"]:
				if k.frame == c.frame: selected_key = k; break
			if selected_key.is_empty():
				selected_key = {"id": _key_id(track, int(c.frame)), "frame": c.frame, "value": c.value, "interpolation": "linear", "inTangent": 0.0, "outTangent": 0.0}; track["keys"].append(selected_key)
			selected_key.value = c.value
			for pair in [["interpolation", "interpolation"], ["in_tangent", "inTangent"], ["out_tangent", "outTangent"]]:
				if c.has(pair[0]): selected_key[pair[1]] = c[pair[0]]
			track["keys"].sort_custom(func(a, b): return a.frame < b.frame)
		"asset_move_key", "asset_delete_key":
			if not clip.tracks.has(c.track_id): return "트랙을 찾을 수 없습니다."
			var track = clip.tracks[c.track_id]; var selected_key = entity(track["keys"], str(c.key_id))
			if selected_key.is_empty(): return "키를 찾을 수 없습니다."
			if op == "asset_delete_key": track["keys"].erase(selected_key)
			else:
				if not _num(c.frame, 0, clip.durationFrames, true): return "키 프레임 범위를 확인하세요."
				for k in track["keys"]:
					if k.id != selected_key.id and k.frame == c.frame: return "해당 프레임에 다른 키가 있습니다."
				selected_key.frame = c.frame
				if c.has("value"): selected_key.value = c.value
				track["keys"].sort_custom(func(a, b): return a.frame < b.frame)
		"asset_transform_keys", "asset_paste_keys":
			var result = KeyBatch.transform(clip, c) if op == "asset_transform_keys" else KeyBatch.paste(clip, c.clipboard, c.frame)
			if not result.get("ok", false):
				var failure = result.get("error", {})
				return str(failure.get("message", "키 묶음을 편집할 수 없습니다.")) if failure is Dictionary else str(failure)
			lib.clips[c.clip_id] = result.clip
		"asset_trim_clip":
			if not _num(c.start, 0, clip.durationFrames - 1, true) or not _num(c.end, c.start + 1, clip.durationFrames, true): return "Trim 구간을 확인하세요."
			for track in clip.tracks.values():
				var original = track.duplicate(true); var bone = entity(lib.skeletons[clip.skeletonId].bones, track.boneId); var fallback = bone[track.property][AXES.find(track.axis)]
				track["keys"] = track["keys"].filter(func(k): return k.frame >= c.start and k.frame <= c.end)
				for frame in [c.start, c.end]:
					if track["keys"].filter(func(k): return k.frame == frame).is_empty():
						var boundary = _boundary(original, frame, fallback); boundary.id = _key_id(track, int(frame)); boundary.frame = frame; track["keys"].append(boundary)
				track["keys"].sort_custom(func(a, b): return a.frame < b.frame)
				for key in track["keys"]: key.frame -= c.start
			clip.durationFrames = c.end - c.start; clip.rangeStart = 0; clip.rangeEnd = clip.durationFrames; clip.source.lastTrim = {"start": c.start, "end": c.end}
		"asset_bake_clip":
			var step = c.get("step", 1)
			if not _num(step, 1, 10, true) or ceil(float(clip.durationFrames) / step) + 1 > 4096: return "Bake 간격 또는 키 수 제한을 확인하세요."
			for track in clip.tracks.values():
				var original = track.duplicate(true); var bone = entity(lib.skeletons[clip.skeletonId].bones, track.boneId); var fallback = bone[track.property][AXES.find(track.axis)]
				var frames = range(0, int(clip.durationFrames), int(step)); frames.append(int(clip.durationFrames)); track["keys"] = []
				for frame in frames: track["keys"].append({"id": "key_" + str(frame), "frame": frame, "value": sample_track(original, frame, fallback), "interpolation": "linear", "inTangent": 0.0, "outTangent": 0.0})
			clip.source.lastBake = {"step": step, "interpolation": "linear"}
		"asset_import_clip":
			if not c.clip is Dictionary or not c.skeleton is Dictionary or not _id(c.clip.get("id")) or not _id(c.skeleton.get("id")) or c.clip.get("skeletonId") != c.skeleton.id: return "가져올 클립·리그의 참조가 올바르지 않습니다."
			var imported = c.clip.duplicate(true); var skeleton = c.skeleton.duplicate(true)
			if lib.skeletons.has(skeleton.id):
				var existing = lib.skeletons[skeleton.id]
				if not same_skeleton(existing, skeleton): return "기존 리그와 다른 본·기준 포즈입니다. 새 리그 ID를 사용하세요."
			else: lib.skeletons[skeleton.id] = skeleton
			if c.has("replace_clip_id"):
				if not lib.clips.has(c.replace_clip_id): return "교체할 클립을 찾을 수 없습니다."
				var existing = lib.clips[c.replace_clip_id]
				if existing.skeletonId != skeleton.id: return "Reimport는 기존 리그를 유지해야 합니다."
				imported.id = existing.id; imported.name = existing.name
				if imported.get("source") is Dictionary: imported.source.reimportOf = existing.id
			elif lib.clips.has(imported.id): return "같은 ID의 클립이 이미 존재합니다."
			lib.clips[imported.id] = imported
		"asset_bind_network":
			var node = entity(doc.nodes, str(c.node_id))
			if node.is_empty() or node.type not in ["clip", "layer"]: return "Animation Clip 또는 Layer 노드에 바인딩할 수 있습니다."
			node.clipAssetId = c.clip_id; node.clip = clip.name
		"set_node":
			if not _id(c.node_id) or not c["values"] is Dictionary or c["values"].is_empty(): return "노드 ID와 변경할 속성이 필요합니다."
			var node = entity(doc.nodes, c.node_id)
			if node.is_empty(): return "노드를 찾을 수 없습니다."
			var mapping = {"label": "label", "clip_asset_id": "clipAssetId", "playback_speed": "playbackSpeed", "phase_offset": "phaseOffset", "parameter_name": "parameterName", "blend_positions": "blendPositions", "weight": "weight", "mask_bones": "maskBones", "enabled": "enabled", "loop": "loop", "ik_root_bone": "ikRootBone", "ik_mid_bone": "ikMidBone", "ik_tip_bone": "ikTipBone", "ik_target": "ikTarget", "ik_pole": "ikPole"}
			for field in c["values"]:
				if not mapping.has(field): return "지원하지 않는 노드 속성: " + field
				node[mapping[field]] = c["values"][field]
		"set_parameters", "set_physics", "set_transition":
			if not c["values"] is Dictionary or c["values"].is_empty(): return "변경할 값이 필요합니다."
			var allowed = ["speed", "turn", "blend"] if op == "set_parameters" else ["strength", "limit", "balance"]
			var target = doc.defaultParameters if op == "set_parameters" else doc.physics
			if op == "set_transition":
				target = entity(doc.transitions, str(c.transition_id)); allowed = ["threshold", "duration"]
				if target.is_empty(): return "전이를 찾을 수 없습니다."
				if c["values"].has("threshold") and not target.has("parameter"): return "요청 전이에는 임계값이 없습니다."
			for field in c["values"]:
				if field not in allowed: return "알 수 없는 속성입니다: " + field
				target[field] = c["values"][field]
		"set_event_range", "set_event_strength", "set_event_enabled":
			var event = entity(doc.events, str(c.event_id))
			if event.is_empty(): return "이벤트를 찾을 수 없습니다."
			if op == "set_event_range": event.start = c.start; event.end = c.end
			elif op == "set_event_strength": event.strength = c.value
			else: event.enabled = c.enabled
		"rename_node", "move_node", "remove_node":
			var node = entity(doc.nodes, str(c.node_id))
			if node.is_empty(): return "노드를 찾을 수 없습니다."
			if op == "rename_node": node.label = c.label
			elif op == "move_node": node.x = c.x; node.y = c.y
			else:
				doc.nodes.erase(node); doc.edges = doc.edges.filter(func(e): return e["from"] != c.node_id and e["to"] != c.node_id)
		"add_node":
			if not c.node is Dictionary: return "노드 객체가 필요합니다."
			doc.nodes.append(c.node.duplicate(true))
		"connect_nodes":
			var edge_id = c.get("edge_id", "edge_" + str(doc.edges.size()))
			if not c.has("edge_id"):
				var serial = doc.edges.size()
				while not entity(doc.edges, edge_id).is_empty():
					serial += 1; edge_id = "edge_" + str(serial)
			doc.edges.append({"id": edge_id, "from": c["from"], "to": c["to"], "port": c.port})
		"disconnect_nodes":
			var edge = entity(doc.edges, str(c.edge_id))
			if edge.is_empty(): return "연결을 찾을 수 없습니다."
			doc.edges.erase(edge)
	for node in doc.nodes:
		if lib.clips.has(node.get("clipAssetId", "")): node.clip = lib.clips[node.clipAssetId].name
	return ""

static func _clone_document_for_commands(document: Dictionary, commands: Array) -> Dictionary:
	var mutates_library := false
	var touched_clips := {}
	var full_lib_copy := false
	for cmd in commands:
		if not (cmd is Dictionary): continue
		var op: String = str(cmd.get("op", ""))
		if op.begins_with("asset_") and op != "asset_bind_network":
			mutates_library = true
			if op == "asset_import_clip":
				pass
			elif cmd.has("clip_id"):
				touched_clips[str(cmd.clip_id)] = true
			else:
				full_lib_copy = true
	var draft: Dictionary = {}
	for k in document:
		if k == "animationLibrary":
			if not mutates_library:
				draft[k] = document[k]
			elif full_lib_copy:
				draft[k] = document[k].duplicate(true)
			else:
				var src_lib: Dictionary = document[k]
				var new_clips: Dictionary = src_lib.clips.duplicate(false)
				for cid in touched_clips:
					if new_clips.has(cid):
						new_clips[cid] = new_clips[cid].duplicate(true)
				draft[k] = {
					"schema": src_lib.schema,
					"skeletons": src_lib.skeletons.duplicate(false),
					"clips": new_clips,
				}
		else:
			var v = document[k]
			draft[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
	return draft

static func preview_commands(document: Dictionary, commands, skip_initial_library_check: bool = false) -> Dictionary:
	var issues = validate_document(document, skip_initial_library_check)
	if not issues.is_empty(): return {"ok": false, "error": issues[0]}
	if not commands is Array or commands.is_empty() or commands.size() > 32 or not _json_safe(commands, 0, [0]): return _fail("INVALID_BATCH", "1–32개 JSON 명령을 지정하세요.")
	var draft = _clone_document_for_commands(document, commands)
	for index in range(commands.size()):
		if not commands[index] is Dictionary: return _fail("INVALID_COMMAND", "명령 객체가 필요합니다.", str(index))
		var op_str: String = str(commands[index].get("op", ""))
		var touches_lib: bool = op_str.begins_with("asset_") and op_str != "asset_bind_network"
		var error = _apply(draft, commands[index])
		if not error.is_empty(): return _fail("INVALID_COMMAND", error, str(index))
		# A malformed early command must not reach the next command's property reads.
		issues = validate_document(draft, not touches_lib)
		if not issues.is_empty(): return {"ok": false, "error": issues[0]}
	return {"ok": true, "document": draft, "changes": diff(document, draft), "validation": []}

static func diff(before, after, path: String = "", target: String = "document") -> Array:
	if is_same(before, after) or before == after: return []
	var changes = []
	if before is Dictionary and after is Dictionary:
		var union = before.keys()
		for key in after:
			if key not in union: union.append(key)
		for key in union:
			var next_target = target
			if path == "animationLibrary.clips": next_target = "clip:" + key
			elif path == "animationLibrary.skeletons": next_target = "skeleton:" + key
			changes.append_array(diff(before.get(key), after.get(key), key if path.is_empty() else path + "." + key, next_target))
	elif before is Array and after is Array and _identified(before) and _identified(after):
		var old = {}; var new = {}
		for value in before: old[value.id] = value
		for value in after: new[value.id] = value
		changes = diff(old, new, path, target)
	else:
		changes.append({"target": target, "path": path, "op": "add" if before == null else ("remove" if after == null else "set"), "before": before, "after": after})
	return changes

static func _identified(items: Array) -> bool:
	for value in items:
		if not value is Dictionary or not value.has("id"): return false
	return true
