@tool
extends Node
## Opt-in localhost bridge for tools/mcp_server.py. Never binds external interfaces.

const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const CONFIG = "user://playforge_motion_bridge.json"
const MAX_REQUEST = 2 * 1024 * 1024
const MAX_RESPONSE = 16 * 1024 * 1024
const TIMEOUT_MS = 10000
const MAX_CLIENTS = 8
var _server: TCPServer
var _controller
var _token: String = ""
var _clients: Array = []
var config_path: String = ""
var port: int = 0


func _ready() -> void:
	set_process(false)


func start(controller) -> Dictionary:
	if OS.has_feature("web"):
		return _fail("WEB_UNSUPPORTED", "Web Editor(WASM) 환경에서는 로컬 TCP MCP 브리지를 지원하지 않습니다.")
	if is_running():
		return {"ok": true, "port": port, "config_path": config_path}
	if controller == null or controller.journal == null:
		return _fail("NO_CONTROLLER", "Motion Studio controller가 준비되지 않았습니다.")
	_controller = controller
	_server = TCPServer.new()
	var error: int = _server.listen(0, "127.0.0.1")
	if error != OK:
		return _fail("LISTEN_FAILED", "로컬 MCP bridge를 시작할 수 없습니다: " + error_string(error))
	port = _server.get_local_port()
	_token = Crypto.new().generate_random_bytes(32).hex_encode()
	if _token.length() != 64:
		stop()
		return _fail("RANDOM_FAILED", "연결 토큰을 만들 수 없습니다.")
	config_path = ProjectSettings.globalize_path(CONFIG)
	var file = FileAccess.open(CONFIG, FileAccess.WRITE)
	if file == null:
		stop()
		return _fail("CONFIG_WRITE", "MCP 연결 파일을 저장할 수 없습니다.")
	# Limit the file before writing its secret on supported operating systems.
	var permission_status: int = FileAccess.set_unix_permissions(CONFIG, 384)
	file.store_string(JSON.stringify({"schema": "playforge.godot-mcp-bridge/v1", "host": "127.0.0.1", "port": port, "token": _token, "pid": OS.get_process_id(), "project": ProjectSettings.get_setting("application/config/name", "Motion Studio")}))
	file.close()
	set_process(true)
	return {"ok": true, "port": port, "config_path": config_path, "permissions_restricted": permission_status == OK}


func is_running() -> bool:
	return _server != null and _server.is_listening()


func stop() -> void:
	set_process(false)
	for client in _clients:
		client.peer.disconnect_from_host()
	_clients.clear()
	if _server != null:
		_server.stop()
	_server = null
	# Do not remove another editor instance's newer connection file.
	if not _token.is_empty() and FileAccess.file_exists(CONFIG):
		var content = JSON.parse_string(FileAccess.get_file_as_string(CONFIG))
		if content is Dictionary and str(content.get("token", "")) == _token:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(CONFIG))
	_token = ""
	port = 0
	_controller = null


func _exit_tree() -> void:
	stop()


func _process(_delta: float) -> void:
	if not is_running():
		return
	while _server.is_connection_available():
		var peer: StreamPeerTCP = _server.take_connection()
		if _clients.size() >= MAX_CLIENTS:
			peer.disconnect_from_host()
		else:
			_clients.append({"peer": peer, "input": PackedByteArray(), "output": PackedByteArray(), "sent": 0, "started": Time.get_ticks_msec(), "handled": false})
	var finished: Array = []
	for client in _clients:
		var peer: StreamPeerTCP = client.peer
		peer.poll()
		if Time.get_ticks_msec() - int(client.started) > TIMEOUT_MS or peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			finished.append(client)
			continue
		if not client.handled:
			var available: int = peer.get_available_bytes()
			if available > 0:
				if int(client.input.size()) + available > MAX_REQUEST:
					_prepare_reply(client, _fail("REQUEST_TOO_LARGE", "요청은 2 MiB 이하여야 합니다."))
				else:
					var packet: Array = peer.get_partial_data(available)
					if int(packet[0]) != OK:
						finished.append(client)
						continue
					client.input.append_array(packet[1])
					var newline: int = client.input.find(10)
					if newline >= 0:
						var parser = JSON.new()
						if parser.parse(client.input.slice(0, newline).get_string_from_utf8()) != OK:
							_prepare_reply(client, _fail("INVALID_JSON", "JSON 요청이 필요합니다."))
						else:
							_prepare_reply(client, _request(parser.data))
		if client.handled:
			var remaining: PackedByteArray = client.output.slice(int(client.sent))
			var sent: Array = peer.put_partial_data(remaining)
			if int(sent[0]) != OK:
				finished.append(client)
				continue
			client.sent += int(sent[1])
			if int(client.sent) >= int(client.output.size()):
				finished.append(client)
	for client in finished:
		client.peer.disconnect_from_host()
		_clients.erase(client)


func _prepare_reply(client: Dictionary, result: Dictionary) -> void:
	var encoded: PackedByteArray = (JSON.stringify(_json_value(result)) + "\n").to_utf8_buffer()
	if encoded.size() > MAX_RESPONSE:
		encoded = (JSON.stringify(_fail("RESPONSE_TOO_LARGE", "출력이 너무 큽니다. 개별 에셋 또는 작은 history limit을 사용하세요.")) + "\n").to_utf8_buffer()
	client.output = encoded
	client.started = Time.get_ticks_msec()
	client.handled = true
	client.input = PackedByteArray()


func _token_matches(value: String) -> bool:
	var expected: PackedByteArray = _token.to_utf8_buffer()
	var actual: PackedByteArray = value.to_utf8_buffer()
	var difference: int = expected.size() ^ actual.size()
	for index in range(expected.size()):
		difference |= expected[index] ^ (actual[index] if index < actual.size() else 0)
	return difference == 0 and expected.size() == 64


func _request(value) -> Dictionary:
	if not value is Dictionary or not value.get("token") is String or not _token_matches(value.token):
		return _fail("UNAUTHORIZED", "유효한 로컬 연결 토큰이 필요합니다.")
	if value.size() != 3 or not value.has("tool") or not value.has("arguments") or not value.tool is String or not value.arguments is Dictionary:
		return _fail("INVALID_ENVELOPE", "token, tool, arguments 객체를 지정하세요.")
	return dispatch(value.tool, value.arguments)


func _fields(args: Dictionary, allowed: Array, required: Array = []) -> bool:
	for name in args:
		if name not in allowed:
			return false
	for name in required:
		if not args.has(name):
			return false
	return true


func _id(value, allow_empty: bool = false) -> bool:
	if not value is String:
		return false
	if allow_empty and value == "":
		return true
	var pattern = RegEx.new()
	pattern.compile("^[A-Za-z0-9_.:-]{1,96}$")
	return pattern.search(value) != null


func _document(args: Dictionary) -> Dictionary:
	if args.has("commit_id") and str(args.commit_id) != "":
		return _controller.journal.snapshot(args.commit_id)
	return _controller.journal.get_view().document


func _write_access() -> Dictionary:
	if _controller.busy or not str(_controller.journal.gesture_owner).is_empty():
		return _fail("GESTURE_BUSY", "사용자의 편집 동작을 먼저 완료하세요.")
	if not _controller.agent_write_enabled or not _controller.journal.agent_write_allowed:
		return _fail("READ_ONLY", "Agent 쓰기 권한이 꺼져 있습니다.")
	return {"ok": true}


func dispatch(tool: String, args: Dictionary) -> Dictionary:
	if not is_instance_valid(_controller) or _controller.journal == null:
		return _fail("NO_CONTROLLER", "Motion Studio가 닫혔습니다.")
	var journal = _controller.journal
	if args.has("commit_id") and not _id(args.commit_id, true):
		return _fail("INVALID_ARGUMENTS", "올바른 commit_id가 필요합니다.")
	if tool == "motion_read_state":
		if not _fields(args, ["include_document"]) or (args.has("include_document") and not args.include_document is bool):
			return _fail("INVALID_ARGUMENTS", "include_document는 boolean입니다.")
		var view: Dictionary = journal.get_view()
		var state = {"ok": true, "revision": journal.revision, "cursor_id": journal.cursor_id, "branch_id": journal.branch_id, "review_id": journal.review_id, "editable": view.editable and not _controller.busy, "agent_write_allowed": _controller.agent_write_enabled and journal.agent_write_allowed, "active_gesture": journal.gesture_owner}
		if args.get("include_document", true):
			state.document = journal.document.duplicate(true)
		return state
	if tool == "motion_history":
		if not _fields(args, ["limit"]) or not _integer(args.get("limit", 64), 1, 256):
			return _fail("INVALID_ARGUMENTS", "limit는 1–256 정수입니다.")
		var entries: Array = []
		for entry in journal.entries.slice(maxi(0, journal.entries.size() - int(args.get("limit", 64)))):
			var copy: Dictionary = entry.duplicate(true)
			copy.erase("snapshot")
			entries.append(copy)
		return {"ok": true, "entries": entries, "branches": journal.branches, "cursor_id": journal.cursor_id, "review_id": journal.review_id, "revision": journal.revision, "total_entries": journal.entries.size()}
	if tool == "animation_list_assets":
		if not _fields(args, ["commit_id"]):
			return _fail("INVALID_ARGUMENTS", "commit_id만 지원합니다.")
		var doc: Dictionary = _document(args)
		if doc.is_empty(): return _fail("COMMIT_NOT_FOUND", "기록을 찾을 수 없습니다.")
		var library: Dictionary = doc.get("animationLibrary", {})
		var clips: Array = []
		for clip in library.get("clips", {}).values():
			clips.append({"id": clip.id, "name": clip.name, "skeleton_id": clip.skeletonId, "fps": clip.fps, "duration_frames": clip.durationFrames, "tracks": clip.tracks.size(), "root_motion": clip.rootMotion})
		return {"ok": true, "clips": clips, "skeleton_ids": library.get("skeletons", {}).keys(), "revision": journal.revision}
	if tool == "motion_preview_graph_bake" or tool == "motion_bake_graph":
		var preview = tool == "motion_preview_graph_bake"
		var allowed: Array = ["options", "commit_id"] if preview else ["options", "expected_revision", "request_id"]
		var required: Array = [] if preview else ["expected_revision", "request_id"]
		if not _fields(args, allowed, required) or not args.get("options", {}) is Dictionary:
			return _fail("INVALID_ARGUMENTS", "Bake options 객체와 지원하는 인자를 지정하세요.")
		if preview:
			return _controller.preview_graph_bake(args.get("options", {}), args.get("commit_id", ""))
		if not _integer(args.expected_revision, 0, 2147483647) or not args.request_id is String or args.request_id.strip_edges().is_empty() or args.request_id.length() > 120:
			return _fail("INVALID_ARGUMENTS", "현재 expected_revision과 고유 request_id가 필요합니다.")
		var access: Dictionary = _write_access()
		if not access.ok: return access
		return _controller.bake_graph(args.get("options", {}), "mcp", int(args.expected_revision), args.request_id)
	if tool == "motion_validate_graph" or tool == "motion_evaluate_graph":
		var allowed: Array = ["commit_id", "output_id"] if tool == "motion_validate_graph" else ["commit_id", "output_id", "seconds", "parameters"]
		var required: Array = [] if tool == "motion_validate_graph" else ["seconds"]
		if not _fields(args, allowed, required) or (args.has("output_id") and not _id(args.output_id, true)):
			return _fail("INVALID_ARGUMENTS", "지원하는 graph 인자와 유효한 output_id를 지정하세요.")
		var doc: Dictionary = _document(args)
		if doc.is_empty(): return _fail("COMMIT_NOT_FOUND", "기록을 찾을 수 없습니다.")
		if tool == "motion_validate_graph":
			var validation: Dictionary = Graph.validate(doc, args.get("output_id", ""))
			validation.revision = journal.revision
			return _json_value(validation)
		if not (args.seconds is int or args.seconds is float) or not is_finite(float(args.seconds)) or float(args.seconds) < 0.0 or float(args.seconds) > 36000.0 or not args.get("parameters", {}) is Dictionary:
			return _fail("INVALID_ARGUMENTS", "seconds는 0–36000의 유한한 수, parameters는 객체입니다.")
		var evaluated: Dictionary = Graph.evaluate(doc, float(args.seconds), args.get("parameters", {}), args.get("output_id", ""))
		evaluated.revision = journal.revision
		return _json_value(evaluated)
	if tool == "animation_read_clip" or tool == "animation_sample_pose":
		var allowed: Array = ["clip_id", "commit_id"] if tool == "animation_read_clip" else ["clip_id", "commit_id", "frame", "raw"]
		if not _fields(args, allowed, ["clip_id"]) or not _id(args.clip_id):
			return _fail("INVALID_ARGUMENTS", "clip_id와 지원하는 옵션을 지정하세요.")
		var doc: Dictionary = _document(args)
		if doc.is_empty(): return _fail("COMMIT_NOT_FOUND", "기록을 찾을 수 없습니다.")
		var library: Dictionary = doc.get("animationLibrary", {})
		if not library.get("clips", {}).has(args.clip_id): return _fail("CLIP_NOT_FOUND", "클립을 찾을 수 없습니다.")
		var clip: Dictionary = library.clips[args.clip_id]
		if tool == "animation_read_clip":
			return {"ok": true, "clip": clip, "skeleton": library.skeletons[clip.skeletonId], "revision": journal.revision}
		if not args.has("frame") or not (args.frame is float or args.frame is int) or not is_finite(float(args.frame)) or float(args.frame) < 0.0 or float(args.frame) > 36000.0 or (args.has("raw") and not args.raw is bool):
			return _fail("INVALID_ARGUMENTS", "frame은 0–36000의 유한한 수, raw는 boolean입니다.")
		return _json_value(Model.sample_pose(doc, args.clip_id, float(args.frame), args.get("raw", false)))
	if tool == "motion_preview_commands":
		if not _fields(args, ["commands", "commit_id"], ["commands"]) or not args.commands is Array:
			return _fail("INVALID_ARGUMENTS", "commands 배열이 필요합니다.")
		var doc: Dictionary = _document(args)
		if doc.is_empty(): return _fail("COMMIT_NOT_FOUND", "기록을 찾을 수 없습니다.")
		var result: Dictionary = Model.preview_commands(doc, args.commands)
		result.erase("document")
		result.revision = journal.revision
		return result
	if tool == "motion_apply_commands":
		if not _fields(args, ["commands", "label", "base_revision", "request_id"], ["commands", "base_revision", "request_id"]) or not args.commands is Array or not _integer(args.base_revision, 0, 2147483647) or not args.request_id is String or args.request_id.is_empty() or args.request_id.length() > 120 or not args.get("label", "MCP 작업") is String or str(args.get("label", "MCP 작업")).strip_edges().is_empty() or str(args.get("label", "MCP 작업")).length() > 120:
			return _fail("INVALID_ARGUMENTS", "commands, base_revision, 고유 request_id와 작업 이름을 확인하세요.")
		var access: Dictionary = _write_access()
		if not access.ok: return access
		return _controller.apply(args.commands, args.get("label", "MCP 작업"), "mcp", int(args.base_revision), args.request_id)
	if tool == "motion_review_snapshot":
		if not _fields(args, ["commit_id"], ["commit_id"]) or not _id(args.commit_id, true):
			return _fail("INVALID_ARGUMENTS", "commit_id 또는 현재 작업 복귀용 빈 문자열을 지정하세요.")
		return _controller.review(args.commit_id)
	if tool == "motion_fork_snapshot":
		if not _fields(args, ["commit_id", "label"], ["commit_id"]) or not _id(args.commit_id) or not args.get("label", "MCP 수정안") is String or str(args.get("label", "MCP 수정안")).length() > 120:
			return _fail("INVALID_ARGUMENTS", "commit_id와 분기 이름을 확인하세요.")
		var access: Dictionary = _write_access()
		if not access.ok: return access
		return _controller.fork(args.commit_id, args.get("label", "MCP 수정안"))
	if tool == "motion_undo_transaction" or tool == "motion_redo_transaction":
		if not args.is_empty(): return _fail("INVALID_ARGUMENTS", "이 도구는 인자를 받지 않습니다.")
		var access: Dictionary = _write_access()
		if not access.ok: return access
		return _controller.undo() if tool == "motion_undo_transaction" else _controller.redo()
	return _fail("UNKNOWN_TOOL", "지원하지 않는 도구입니다.")


func _integer(value, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floorf(float(value)) and float(value) >= minimum and float(value) <= maximum


func _json_value(value):
	if value is Vector3: return [value.x, value.y, value.z]
	if value is Transform3D:
		return {"origin": _json_value(value.origin), "basis_columns": [_json_value(value.basis.x), _json_value(value.basis.y), _json_value(value.basis.z)]}
	if value is Dictionary:
		var result = {}
		for key in value: result[str(key)] = _json_value(value[key])
		return result
	if value is Array:
		var result: Array = []
		for entry in value: result.append(_json_value(entry))
		return result
	return value


func _fail(code: String, message: String) -> Dictionary:
	return {"ok": false, "error": {"code": code, "message": message}}
