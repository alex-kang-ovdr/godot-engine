@tool
extends RefCounted
## Standard JSON plus a sparse, validated float64 overlay for exact session reload.
## Godot's decimal parser can move a full-precision JSON number by one ULP.
## No native Variant or Object deserialization is used.

const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const FIELD = "nativeFloatPrecision"
const SCHEMA = "playforge.session-float64-overlay/v1"
const MAX_BYTES = 32 * 1024 * 1024
const MAX_ENTRIES = 100000
const MAX_PATH_DEPTH = 32


static func _fail(message: String) -> Dictionary:
	return {"ok":false, "error":{"code":"INVALID_FLOAT_PRECISION", "message":message}}


static func _bits(value: float) -> String:
	var bytes = PackedByteArray()
	bytes.resize(8)
	bytes.encode_double(0, value)
	return bytes.hex_encode()


static func _number(value) -> bool:
	return (value is int or value is float) and is_finite(float(value))


static func _collect(original, parsed, path: Array, entries: Array) -> bool:
	if original is Dictionary:
		for key in original:
			if not _collect(original[key], parsed[str(key)], path + [str(key)], entries): return false
	elif original is Array:
		for index in range(original.size()):
			if not _collect(original[index], parsed[index], path + [index], entries): return false
	elif original is float and _bits(original) != _bits(float(parsed)):
		if entries.size() >= MAX_ENTRIES: return false
		entries.append({"path":path, "bits":_bits(original)})
	return true


static func encode(value: Dictionary) -> Dictionary:
	if value.has(FIELD) or not Model._json_safe(value, 0, [0]):
		return _fail("세션은 유효한 JSON 데이터여야 하며 내부 정밀도 필드를 직접 포함할 수 없습니다.")
	# Serialize the authoring data once, retaining every available decimal digit.
	var encoded = JSON.stringify(value, "\t", true, true)
	if encoded.to_utf8_buffer().size() > MAX_BYTES:
		return _fail("정밀도 정보를 포함한 세션은 32 MiB 이하여야 합니다.")
	var parser = JSON.new()
	if parser.parse(encoded) != OK or not parser.data is Dictionary:
		return _fail("세션 JSON의 정밀도를 확인할 수 없습니다.")
	var entries: Array = []
	if not _collect(value, parser.data, [], entries):
		return _fail("숫자 정밀도 복원 항목은 100,000개 이하여야 합니다.")
	if not entries.is_empty():
		var overlay = JSON.stringify({"schema":SCHEMA, "entries":entries}, "\t", true, true)
		# Append metadata to the root object without serializing the original again.
		encoded = encoded.left(encoded.length() - 1) + ("," if not value.is_empty() else "") + "\n\t\"" + FIELD + "\": " + overlay + "\n}"
	if encoded.to_utf8_buffer().size() > MAX_BYTES:
		return _fail("정밀도 정보를 포함한 세션은 32 MiB 이하여야 합니다.")
	return {"ok":true, "text":encoded, "overlay_count":entries.size()}


static func _entry_shape(entry) -> bool:
	if not entry is Dictionary or entry.size() != 2 or not entry.has("path") or not entry.has("bits"):
		return false
	if not entry.path is Array or entry.path.is_empty() or entry.path.size() > MAX_PATH_DEPTH:
		return false
	if not entry.bits is String or entry.bits.length() != 16:
		return false
	for character in entry.bits:
		if character not in "0123456789abcdef": return false
	return true


static func decode(text: String) -> Dictionary:
	if text.to_utf8_buffer().size() > MAX_BYTES:
		return _fail("세션 파일은 32 MiB 이하여야 합니다.")
	var parser = JSON.new()
	if parser.parse(text) != OK or not parser.data is Dictionary:
		return {"ok":false, "error":{"code":"INVALID_JSON", "message":"JSON 객체가 필요합니다."}}
	# Parsing creates an independent object; the active Journal is never touched.
	var session: Dictionary = parser.data
	if not session.has(FIELD):
		if not Model._json_safe(session, 0, [0]): return _fail("세션 JSON의 데이터·깊이·크기 제한을 확인하세요.")
		return {"ok":true, "session":session, "overlay_count":0}
	var overlay = session[FIELD]
	if not overlay is Dictionary or overlay.size() != 2 or overlay.get("schema") != SCHEMA or not overlay.get("entries") is Array or overlay.entries.size() > MAX_ENTRIES:
		return _fail("지원하는 숫자 정밀도 복원 구조와 개수 제한을 확인하세요.")
	session.erase(FIELD)
	if not Model._json_safe(session, 0, [0]): return _fail("세션 JSON의 데이터·깊이·크기 제한을 확인하세요.")
	var seen = {}
	var pending: Array = []
	for entry in overlay.entries:
		if not _entry_shape(entry): return _fail("숫자 정밀도 경로·깊이·16자리 float64 값을 확인하세요.")
		var parent = session
		var normalized: Array = []
		var leaf
		for index in range(entry.path.size()):
			var segment = entry.path[index]
			if parent is Dictionary:
				if not segment is String or not parent.has(segment): return _fail("숫자 정밀도 경로가 기존 객체 필드를 가리켜야 합니다.")
				leaf = segment
			elif parent is Array:
				if not _number(segment) or float(segment) != floorf(float(segment)) or float(segment) < 0 or float(segment) >= parent.size():
					return _fail("숫자 정밀도 배열 경로는 범위 안의 정수여야 합니다.")
				leaf = int(segment)
			else:
				return _fail("숫자 정밀도 경로는 기존 객체와 배열만 통과할 수 있습니다.")
			normalized.append(leaf)
			if index < entry.path.size() - 1: parent = parent[leaf]
		var identity = JSON.stringify(normalized, "", true, true)
		if seen.has(identity): return _fail("숫자 정밀도 경로가 중복되었습니다.")
		seen[identity] = true
		var current = parent[leaf]
		if not _number(current): return _fail("숫자 정밀도 대상은 기존의 유한한 숫자여야 합니다.")
		var bytes: PackedByteArray = entry.bits.hex_decode()
		if bytes.size() != 8: return _fail("숫자 정밀도 값은 8바이트 float64여야 합니다.")
		var restored = bytes.decode_double(0)
		if not is_finite(restored): return _fail("숫자 정밀도 값은 유한해야 합니다.")
		var expected = JSON.parse_string(JSON.stringify(restored, "", true, true))
		if not _number(expected) or _bits(float(expected)) != _bits(float(current)):
			return _fail("숫자 정밀도 값이 세션 본문의 숫자와 일치하지 않습니다.")
		pending.append({"parent":parent, "leaf":leaf, "value":restored})
	# Apply only after every correction has passed validation.
	for item in pending: item.parent[item.leaf] = item.value
	return {"ok":true, "session":session, "overlay_count":pending.size()}
