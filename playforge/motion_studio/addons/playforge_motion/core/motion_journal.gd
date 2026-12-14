@tool
extends RefCounted
## Immutable snapshots, branches and a read-only review cursor.
## EditorUndoRedoManager uses navigate_to() without creating additional commits.

signal changed

const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const SCHEMA = "playforge.motion-journal/v1"
const MAX_ENTRIES = 256
const MAX_SESSION_BYTES = 50 * 1024 * 1024

var document: Dictionary = {}
var entries: Array = []
var branches: Array = []
var revision: int = 0
var cursor_id: String = ""
var branch_id: String = "b000"
var review_id: String = ""
var artifact_events: Array = []
var request_receipts: Dictionary = {}
var navigation: Array = []
var session_id: String = ""
var created_at: String = ""
var agent_write_allowed: bool = true
var gesture_owner: String = ""

static func _now() -> String:
	return Time.get_datetime_string_from_system(true) + "Z"

static func _failure(code: String, message: String) -> Dictionary:
	return {"ok": false, "error": {"code": code, "message": message}}

func configure(initial: Dictionary) -> Dictionary:
	var issues = Model.validate_document(initial)
	if not issues.is_empty(): return {"ok": false, "error": issues[0]}
	document = initial.duplicate(true); revision = 0; cursor_id = "c000"; branch_id = "b000"; review_id = ""
	created_at = _now(); session_id = "native-" + str(Time.get_unix_time_from_system()) + "-" + str(randi())
	entries = [{"id": cursor_id, "parentId": null, "branchId": branch_id, "source": "user", "label": "초기 문서", "tool": "baseline", "arguments": {}, "revision": 0, "createdAt": created_at, "changes": [], "snapshot": initial.duplicate(true)}]
	branches = [{"id": branch_id, "label": "Main", "headId": cursor_id, "forkedFromId": null, "parentBranchId": null, "createdAt": created_at}]
	artifact_events = []; request_receipts = {}; navigation = []; gesture_owner = ""
	changed.emit()
	return {"ok": true, "revision": revision, "commit_id": cursor_id, "commitId": cursor_id}

func entry(commit_id: String) -> Dictionary:
	return Model.entity(entries, commit_id)

func selected_id() -> String:
	return cursor_id if review_id.is_empty() else review_id

func active_document_ref() -> Dictionary:
	if review_id.is_empty():
		return document
	return entry(review_id).get("snapshot", document)

func parent_snapshot_ref(commit_id: String = "") -> Dictionary:
	var cid := selected_id() if commit_id.is_empty() else commit_id
	var pid = entry(cid).get("parentId")
	if pid == null:
		return {}
	return entry(str(pid)).get("snapshot", {})

func snapshot(commit_id: String) -> Dictionary:
	return entry(commit_id).get("snapshot", {}).duplicate(true)

func get_ui_view() -> Dictionary:
	var selected := selected_id()
	var head = _branch(branch_id).get("headId", cursor_id)
	var path = _path_to(head)
	var index = path.find(cursor_id)
	var branch_map := {}
	for branch in branches: branch_map[branch.id] = branch
	var sel_entry := entry(selected)
	var sel_doc: Dictionary = sel_entry.get("snapshot", document)
	return {
		"document": sel_doc,
		"selected_snapshot": sel_doc,
		"live_document": document,
		"entries": entries,
		"branches": branch_map,
		"branch_list": branches,
		"revision": revision,
		"cursor_id": cursor_id,
		"branch_id": branch_id,
		"review_id": review_id,
		"selected_id": selected,
		"selected_entry": sel_entry,
		"reviewing": not review_id.is_empty(),
		"can_undo": review_id.is_empty() and index > 0,
		"can_redo": review_id.is_empty() and index >= 0 and index < path.size() - 1,
		"editable": review_id.is_empty() and gesture_owner.is_empty(),
		"active_gesture": gesture_owner,
		"artifacts": artifact_events,
	}

func _branch(id_value: String) -> Dictionary:
	return Model.entity(branches, id_value)

func _path_to(commit_id: String) -> Array:
	var result = []; var seen = {}; var current = entry(commit_id)
	while not current.is_empty() and not seen.has(current.id):
		seen[current.id] = true; result.push_front(current.id)
		if current.get("parentId") == null: break
		current = entry(str(current.parentId))
	return result

func _new_id(prefix: String, items: Array) -> String:
	var number = items.size()
	var candidate = prefix + str(number).pad_zeros(3)
	while not Model.entity(items, candidate).is_empty():
		number += 1; candidate = prefix + str(number).pad_zeros(3)
	return candidate

func get_view() -> Dictionary:
	var selected = cursor_id if review_id.is_empty() else review_id
	var head = _branch(branch_id).get("headId", cursor_id)
	var path = _path_to(head)
	var index = path.find(cursor_id)
	var branch_map = {}
	for branch in branches: branch_map[branch.id] = branch.duplicate(true)
	return {"document": snapshot(selected), "selected_snapshot": snapshot(selected), "live_document": document.duplicate(true), "entries": entries.duplicate(true), "branches": branch_map, "branch_list": branches.duplicate(true), "revision": revision, "cursor_id": cursor_id, "branch_id": branch_id, "review_id": review_id, "selected_id": selected, "selected_entry": entry(selected).duplicate(true), "reviewing": not review_id.is_empty(), "can_undo": review_id.is_empty() and index > 0, "can_redo": review_id.is_empty() and index >= 0 and index < path.size() - 1, "editable": review_id.is_empty() and gesture_owner.is_empty(), "active_gesture": gesture_owner, "artifacts": artifact_events.duplicate(true)}

func apply_commands(commands: Array, label: String, source: String = "user", base_revision: int = -1, request_id: String = "") -> Dictionary:
	if request_id.length() > 120 or label.strip_edges().is_empty() or label.length() > 120: return _failure("INVALID_REQUEST", "요청 ID와 작업 이름을 확인하세요.")
	if source not in ["user", "agent", "mcp"]: return _failure("INVALID_SOURCE", "작업 출처를 확인하세요.")
	var fingerprint = JSON.stringify(commands, "", true, true).sha256_text()
	if not request_id.is_empty() and request_receipts.has(request_id):
		var prior = request_receipts[request_id]
		if prior.fingerprint != fingerprint: return _failure("REQUEST_ID_REUSED", "동일 요청 ID에 다른 명령이 사용되었습니다.")
		return {"ok": true, "duplicate": true, "commit_id": prior.commit_id, "commitId": prior.commit_id, "revision": revision, "branch_id": entry(prior.commit_id).get("branchId", branch_id)}
	if not gesture_owner.is_empty(): return _failure("EDITOR_BUSY", "키 드래그가 끝난 뒤 다시 시도하세요.")
	if not review_id.is_empty(): return _failure("READ_ONLY", "과거 검토 중입니다. 현재 작업으로 복귀하거나 새 분기를 만드세요.")
	if source != "user" and not agent_write_allowed: return _failure("CAPABILITY_DENIED", "Agent 쓰기 접근이 꺼져 있습니다.")
	if base_revision >= 0 and base_revision != revision: return _failure("STALE_REVISION", "현재 리비전을 다시 읽고 요청하세요.")
	if not request_id.is_empty() and request_receipts.size() >= 1024: return _failure("REQUEST_LIMIT", "1024개 요청 기록 제한입니다. 새 세션에서 계속하세요.")
	if entries.size() >= MAX_ENTRIES: return _failure("HISTORY_LIMIT", "256개 작업 기록 제한입니다. 문서를 새 세션으로 저장하세요.")
	var preview = Model.preview_commands(document, commands, true)
	if not preview.ok: return preview
	if preview.changes.is_empty():
		if not request_id.is_empty(): request_receipts[request_id] = {"fingerprint": fingerprint, "commit_id": cursor_id}
		return {"ok": true, "unchanged": true, "commit_id": cursor_id, "commitId": cursor_id, "revision": revision, "branch_id": branch_id, "changes": []}
	# A write after Undo keeps the abandoned future in its original branch.
	if _branch(branch_id).headId != cursor_id:
		if branches.size() >= 64: return _failure("BRANCH_LIMIT", "분기 수 제한을 초과했습니다.")
		_new_branch(cursor_id, "편집 분기")
	var id_value = _new_id("c", entries)
	var parent = cursor_id
	revision += 1
	var commit = {"id": id_value, "parentId": parent, "branchId": branch_id, "source": source, "label": label, "tool": "motion_apply_commands", "arguments": {"commands": commands.duplicate(true)}, "transactionId": request_id, "requestId": request_id, "revision": revision, "createdAt": _now(), "changes": preview.changes, "snapshot": preview.document}
	entries.append(commit); cursor_id = id_value; _branch(branch_id).headId = id_value; document = preview.document
	if not request_id.is_empty(): request_receipts[request_id] = {"fingerprint": fingerprint, "commit_id": id_value}
	changed.emit()
	return {"ok": true, "commit_id": id_value, "commitId": id_value, "revision": revision, "branch_id": branch_id, "changes": preview.changes, "parent_id": parent}

func navigate_to(commit_id: String, branch: String = "") -> Dictionary:
	if not gesture_owner.is_empty(): return _failure("EDITOR_BUSY", "편집 동작이 진행 중입니다.")
	var target = entry(commit_id)
	if target.is_empty(): return _failure("UNKNOWN_COMMIT", "기록을 찾을 수 없습니다.")
	var target_branch = branch_id if branch.is_empty() else branch
	var selected_branch = _branch(target_branch)
	if selected_branch.is_empty() or commit_id not in _path_to(selected_branch.headId): return _failure("BRANCH_MISMATCH", "해당 분기에 속한 기록을 선택하세요.")
	var previous = cursor_id
	cursor_id = commit_id; branch_id = target_branch; review_id = ""; document = target.snapshot; revision += 1
	navigation.append({"kind": "navigate", "from": previous, "to": cursor_id, "branchId": branch_id, "revision": revision, "createdAt": _now()})
	if navigation.size() > 2048: navigation.pop_front()
	changed.emit()
	return {"ok": true, "revision": revision, "commit_id": cursor_id, "commitId": cursor_id, "branch_id": branch_id}

func undo() -> Dictionary:
	if not review_id.is_empty(): return _failure("READ_ONLY", "현재 작업으로 복귀한 뒤 Undo 하세요.")
	var parent = entry(cursor_id).get("parentId")
	if parent == null: return _failure("NO_UNDO", "되돌릴 작업이 없습니다.")
	return navigate_to(parent, branch_id)

func redo() -> Dictionary:
	if not review_id.is_empty(): return _failure("READ_ONLY", "현재 작업으로 복귀한 뒤 Redo 하세요.")
	var path = _path_to(_branch(branch_id).get("headId", cursor_id)); var index = path.find(cursor_id)
	if index < 0 or index >= path.size() - 1: return _failure("NO_REDO", "다시 적용할 작업이 없습니다.")
	return navigate_to(path[index + 1], branch_id)

func review(commit_id: String = "") -> Dictionary:
	if not gesture_owner.is_empty(): return _failure("EDITOR_BUSY", "편집 동작이 진행 중입니다.")
	if not commit_id.is_empty() and entry(commit_id).is_empty(): return _failure("UNKNOWN_COMMIT", "검토할 기록을 찾을 수 없습니다.")
	review_id = commit_id; changed.emit()
	return {"ok": true, "revision": revision, "review_id": review_id, "cursor_id": cursor_id}

func _new_branch(commit_id: String, label: String) -> String:
	var previous_branch = branch_id
	branch_id = _new_id("b", branches)
	branches.append({"id": branch_id, "label": label, "headId": commit_id, "forkedFromId": commit_id, "parentBranchId": previous_branch, "createdAt": _now()})
	return branch_id

func fork(commit_id: String, label: String = "수정안") -> Dictionary:
	if not gesture_owner.is_empty(): return _failure("EDITOR_BUSY", "편집 동작이 진행 중입니다.")
	if entry(commit_id).is_empty(): return _failure("UNKNOWN_COMMIT", "분기할 기록을 찾을 수 없습니다.")
	if label.strip_edges().is_empty() or label.length() > 120: return _failure("INVALID_LABEL", "분기 이름은 1–120자입니다.")
	if branches.size() >= 64: return _failure("BRANCH_LIMIT", "분기 수 제한을 초과했습니다.")
	_new_branch(commit_id, label)
	return navigate_to(commit_id, branch_id)

func begin_gesture(owner: String) -> Dictionary:
	if not gesture_owner.is_empty() or not review_id.is_empty(): return _failure("EDITOR_BUSY", "지금은 드래그를 시작할 수 없습니다.")
	if owner.is_empty(): return _failure("INVALID_OWNER", "제스처 owner가 필요합니다.")
	gesture_owner = owner
	return {"ok": true, "base_revision": revision}

func end_gesture(owner: String) -> Dictionary:
	if owner != gesture_owner: return _failure("GESTURE_OWNER", "제스처 owner가 일치하지 않습니다.")
	gesture_owner = ""
	return {"ok": true, "base_revision": revision}

func record_artifact(receipt: Dictionary) -> Dictionary:
	if not Model._json_safe(receipt, 0, [0]) or JSON.stringify(receipt).length() > 65536: return _failure("INVALID_ARTIFACT", "출력 기록이 올바르지 않습니다.")
	for field in ["id", "sourceCommitId", "filename"]:
		if not receipt.get(field) is String or receipt[field].is_empty() or receipt[field].length() > 512: return _failure("INVALID_ARTIFACT", "출력 기록의 필수 필드가 없습니다.")
	var source = entry(receipt.sourceCommitId)
	if source.is_empty(): return _failure("INVALID_ARTIFACT_SOURCE", "출력의 원본 기록을 찾을 수 없습니다.")
	var source_error = _artifact_source_error(receipt, source.snapshot)
	if not source_error.is_empty(): return _failure("INVALID_ARTIFACT_SOURCE", source_error)
	if not Model._num(receipt.get("bytes"), 0, 256 * 1024 * 1024, true): return _failure("INVALID_ARTIFACT", "파일 크기를 확인하세요.")
	for existing in artifact_events:
		if existing.id == receipt.id:
			return {"ok": true, "duplicate": true} if existing == receipt else _failure("ARTIFACT_ID_REUSED", "출력 기록 ID가 중복되었습니다.")
	if artifact_events.size() >= 256: return _failure("ARTIFACT_LIMIT", "출력 기록 제한을 초과했습니다.")
	artifact_events.append(receipt.duplicate(true)); changed.emit()
	return {"ok": true, "artifact": receipt.duplicate(true)}

static func _artifact_source_error(receipt: Dictionary, snapshot_doc: Dictionary) -> String:
	if receipt.get("kind") in ["graph-scene", "runtime-scene"]:
		if not Model._id(receipt.get("outputNodeId")): return "그래프 출력 노드 ID를 확인하세요."
		var node = Model.entity(snapshot_doc.nodes, receipt.outputNodeId)
		if node.is_empty() or node.type == "param": return "출력의 원본 Pose 노드를 찾을 수 없습니다."
		if receipt.has("derivedClipId") and not Model._id(receipt.derivedClipId): return "파생 클립 ID를 확인하세요."
	else:
		if not Model._id(receipt.get("clipId")) or not snapshot_doc.animationLibrary.clips.has(receipt.clipId): return "출력의 원본 클립을 찾을 수 없습니다."
	return ""

func export_session() -> Dictionary:
	return {"schema": SCHEMA, "scope": "native-godot-editor", "sourceIdentity": "local source tag; not authenticated identity", "sessionId": session_id, "createdAt": created_at, "revision": revision, "branchId": branch_id, "cursorId": cursor_id, "headId": _branch(branch_id).get("headId", cursor_id), "reviewId": null if review_id.is_empty() else review_id, "branches": branches.duplicate(true), "commits": entries.duplicate(true), "navigation": navigation.duplicate(true), "nativeRequestReceipts": request_receipts.duplicate(true), "artifactEvents": artifact_events.duplicate(true)}

func load_trusted_session(data: Dictionary) -> Dictionary:
	if not gesture_owner.is_empty(): return _failure("EDITOR_BUSY", "편집 동작이 진행 중입니다.")
	if data.get("schema") != SCHEMA or not data.get("commits") is Array or not data.get("branches") is Array or data.commits.is_empty() or data.branches.is_empty():
		return _failure("INVALID_SCHEMA", "지원하는 작업 기록 세션이 아닙니다.")
	var ids := {}
	for c in data.commits:
		ids[c.id] = c
	var cid := str(data.get("cursorId", ""))
	if not ids.has(cid):
		return _failure("INVALID_CURSOR", "현재 작업 커서가 올바르지 않습니다.")
	var new_review = data.get("reviewId", null)
	entries = data.commits.duplicate(false)
	branches = data.branches.duplicate(true)
	revision = int(data.get("revision", 0))
	branch_id = str(data.get("branchId", "b000"))
	cursor_id = cid
	review_id = "" if new_review == null else str(new_review)
	document = ids[cursor_id].snapshot
	artifact_events = data.get("artifactEvents", []).duplicate(true)
	request_receipts = data.get("nativeRequestReceipts", {}).duplicate(true)
	navigation = data.get("navigation", []).duplicate(true)
	session_id = str(data.get("sessionId", "native-import"))
	created_at = str(data.get("createdAt", _now()))
	changed.emit()
	return {"ok": true, "revision": revision, "commit_id": cursor_id, "commitId": cursor_id, "branch_id": branch_id}

func load_session(data) -> Dictionary:
	if not gesture_owner.is_empty(): return _failure("EDITOR_BUSY", "편집 동작이 진행 중입니다.")
	var budget := [0, 0]
	if not data is Dictionary or not Model._json_safe(data, 0, budget) or (budget[1] > 36 * 1024 * 1024 and JSON.stringify(data).length() > MAX_SESSION_BYTES): return _failure("INVALID_SESSION", "유효한 50 MiB 이하 JSON 세션이 필요합니다.")
	if data.get("schema") != SCHEMA or not data.get("commits") is Array or not data.get("branches") is Array: return _failure("INVALID_SCHEMA", "지원하는 작업 기록 세션이 아닙니다.")
	if data.commits.is_empty() or data.commits.size() > MAX_ENTRIES or data.branches.is_empty() or data.branches.size() > 64: return _failure("HISTORY_LIMIT", "작업 또는 분기 개수 제한을 확인하세요.")
	if not Model._num(data.get("revision"), 0, 9007199254740991.0, true): return _failure("INVALID_REVISION", "세션 리비전을 확인하세요.")
	var ids = {}; var roots = 0
	for commit in data.commits:
		if not commit is Dictionary or not Model._id(commit.get("id")) or ids.has(commit.id) or not commit.get("snapshot") is Dictionary or not commit.get("arguments", {}) is Dictionary or not commit.get("changes", []) is Array: return _failure("INVALID_COMMIT", "작업 기록 구조 또는 ID가 올바르지 않습니다.")
		if not Model._name(commit.get("label")) or commit.get("source") not in ["user", "agent", "mcp"]: return _failure("INVALID_COMMIT", "작업 기록의 이름 또는 출처를 확인하세요.")
		if commit.get("arguments", {}).has("commands"):
			var metadata_commands = commit.arguments.commands
			if not metadata_commands is Array or metadata_commands.size() > 32: return _failure("INVALID_COMMAND_METADATA", "작업 명령 metadata는 최대 32개의 명령 배열이어야 합니다.")
			for command in metadata_commands:
				if not command is Dictionary or not command.get("op") is String or command.op.is_empty(): return _failure("INVALID_COMMAND_METADATA", "작업 명령 metadata의 구조를 확인하세요.")
		for change in commit.get("changes", []):
			if not change is Dictionary or not change.get("target") is String or not change.get("path") is String or change.get("op") not in ["add", "remove", "set"]: return _failure("INVALID_DIFF", "변경 비교 metadata의 구조를 확인하세요.")
		var issues = Model.validate_document(commit.snapshot)
		if not issues.is_empty(): return {"ok": false, "error": issues[0]}
		if not Model._num(commit.get("revision"), 0, data.revision, true): return _failure("INVALID_REVISION", "커밋 리비전이 세션 범위를 벗어났습니다.")
		if commit.get("parentId") == null: roots += 1
		ids[commit.id] = commit
	if roots != 1: return _failure("ROOT_COUNT", "초기 기록은 하나여야 합니다.")
	for id_value in ids:
		var current = ids[id_value]; var seen = {}
		while current.get("parentId") != null:
			if seen.has(current.id) or not ids.has(current.parentId): return _failure("INVALID_PARENT", "기록 부모 참조 또는 순환을 확인하세요.")
			seen[current.id] = true
			var parent = ids[current.parentId]
			if parent.revision >= current.revision: return _failure("INVALID_REVISION", "부모 기록이 자식보다 먼저여야 합니다.")
			current = parent
	var branch_ids = {}
	for branch in data.branches:
		if not branch is Dictionary or not Model._id(branch.get("id")) or branch_ids.has(branch.id) or not Model._name(branch.get("label")) or not ids.has(branch.get("headId")): return _failure("INVALID_BRANCH", "분기 ID·이름·head를 확인하세요.")
		branch_ids[branch.id] = branch
	for branch in data.branches:
		if branch.get("forkedFromId") != null and not ids.has(branch.forkedFromId): return _failure("INVALID_BRANCH", "분기의 기준 커밋을 찾을 수 없습니다.")
		var current_branch = branch; var branch_seen = {}
		while current_branch.get("parentBranchId") != null:
			if branch_seen.has(current_branch.id) or not branch_ids.has(current_branch.parentBranchId): return _failure("INVALID_BRANCH", "분기 부모 참조 또는 순환을 확인하세요.")
			branch_seen[current_branch.id] = true; current_branch = branch_ids[current_branch.parentBranchId]
	for commit in data.commits:
		if not branch_ids.has(commit.get("branchId")): return _failure("INVALID_BRANCH", "커밋의 분기를 찾을 수 없습니다.")
	if not branch_ids.has(data.get("branchId")) or not ids.has(data.get("cursorId")): return _failure("INVALID_CURSOR", "현재 작업 커서가 올바르지 않습니다.")
	var new_review = data.get("reviewId", null)
	if new_review != null and (not new_review is String or not ids.has(new_review)): return _failure("INVALID_REVIEW", "검토 커서가 올바르지 않습니다.")
	var cursor_path = {}; var current = ids[branch_ids[data.branchId].headId]
	while true:
		cursor_path[current.id] = true
		if current.get("parentId") == null: break
		current = ids[current.parentId]
	if not cursor_path.has(data.cursorId): return _failure("BRANCH_MISMATCH", "작업 커서는 활성 분기 안에 있어야 합니다.")
	var artifacts = data.get("artifactEvents", [])
	if not artifacts is Array or artifacts.size() > 256: return _failure("INVALID_ARTIFACT", "출력 기록 제한을 확인하세요.")
	var artifact_ids = {}
	for artifact in artifacts:
		if not artifact is Dictionary or not Model._id(artifact.get("id")) or artifact_ids.has(artifact.id) or not ids.has(artifact.get("sourceCommitId")): return _failure("INVALID_ARTIFACT", "출력 기록의 원본 커밋을 확인하세요.")
		var source_error = _artifact_source_error(artifact, ids[artifact.sourceCommitId].snapshot)
		if not source_error.is_empty(): return _failure("INVALID_ARTIFACT", source_error)
		artifact_ids[artifact.id] = true
	var receipts = data.get("nativeRequestReceipts", {})
	if not receipts is Dictionary or receipts.size() > 1024: return _failure("INVALID_RECEIPTS", "재시도 기록 구조를 확인하세요.")
	for id_value in receipts:
		var receipt = receipts[id_value]
		if not receipt is Dictionary or not receipt.get("fingerprint") is String or not ids.has(receipt.get("commit_id")): return _failure("INVALID_RECEIPT", "재시도 기록 참조를 확인하세요.")
	var restored_navigation = data.get("navigation", [])
	if not restored_navigation is Array or restored_navigation.size() > 2048: return _failure("INVALID_NAVIGATION", "탐색 기록 배열 또는 개수 제한을 확인하세요.")
	for item in restored_navigation:
		if not item is Dictionary: return _failure("INVALID_NAVIGATION", "탐색 기록은 JSON 객체 배열이어야 합니다.")
	# Commit once, after every structure and reference has been checked.
	entries = data.commits.duplicate(true); branches = data.branches.duplicate(true); revision = int(data.revision)
	branch_id = data.branchId; cursor_id = data.cursorId; review_id = "" if new_review == null else new_review
	document = ids[cursor_id].snapshot.duplicate(true); artifact_events = artifacts.duplicate(true); request_receipts = receipts.duplicate(true)
	navigation = restored_navigation.duplicate(true); session_id = str(data.get("sessionId", "native-import")); created_at = str(data.get("createdAt", _now()))
	changed.emit()
	return {"ok": true, "revision": revision, "commit_id": cursor_id, "commitId": cursor_id, "branch_id": branch_id}
