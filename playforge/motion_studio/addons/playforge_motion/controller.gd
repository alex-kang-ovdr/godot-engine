@tool
extends Node

signal changed
signal notice(text: String)
## Native editor menu Undo/Redo is authoritative: cancel an unfinished UI gesture first.
signal gesture_cancel_requested

const Journal = preload("res://addons/playforge_motion/core/motion_journal.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const IO = preload("res://addons/playforge_motion/io/motion_io.gd")
const SessionPrecision = preload("res://addons/playforge_motion/io/session_precision.gd")
var journal
var editor_undo
var native_history
var local_undo := UndoRedo.new()
var journals: Array = []
var artifacts: Array:
	get:
		return journal.artifact_events.duplicate(true) if journal else []
var busy := false
var session_files: Dictionary = {}
var saved_stamps: Dictionary = {}
var saved_path: String:
	get:
		return str(session_files.get(journal.get_instance_id(), "")) if journal else ""
	set(value):
		if journal: session_files[journal.get_instance_id()] = value
var bridge
var agent_write_enabled := true

func configure(manager = null) -> void:
	editor_undo = manager
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
	var j = Journal.new()
	j.configure(data)
	_activate(j)
	if manager:
		manager.version_changed.connect(_on_native_history)
		manager.history_changed.connect(_on_native_history)
		native_history = manager.get_history_undo_redo(EditorUndoRedoManager.GLOBAL_HISTORY)
		native_history.version_changed.connect(_on_native_history)
	else:
		local_undo.version_changed.connect(_on_native_history)

func _on_native_history() -> void:
	changed.emit()

func _activate(j, emit_changed: bool = true) -> void:
	if journal and journal.changed.is_connected(_journal_changed):
		journal.changed.disconnect(_journal_changed)
	journal = j
	if not journals.has(j):
		journals.append(j)
	journal.changed.connect(_journal_changed)
	if emit_changed:
		changed.emit()

func _journal_changed() -> void:
	changed.emit()

func _navigate(j, commit_id: String, branch: String) -> void:
	_cancel_gesture_for_history()
	if journal != j:
		_activate(j)
	j.navigate_to(commit_id, branch)

func _record(label: String, do_call: Callable, undo_call: Callable) -> void:
	if editor_undo:
		editor_undo.create_action("[Motion] " + label, UndoRedo.MERGE_DISABLE, journal)
		editor_undo.add_do_method(self, "_invoke", do_call)
		editor_undo.add_undo_method(self, "_invoke", undo_call)
		editor_undo.commit_action(false)
	else:
		local_undo.create_action("[Motion] " + label)
		local_undo.add_do_method(_invoke.bind(do_call))
		local_undo.add_undo_method(_invoke.bind(undo_call))
		local_undo.commit_action(false)
	# Journal.changed fires before the native action is registered. Refresh again
	# once the history cursor exists, including commit_action(false) in the demo.
	changed.emit()

func _invoke(call: Callable) -> void:
	_cancel_gesture_for_history()
	if call.is_valid():
		call.call()

func _cancel_gesture_for_history() -> void:
	var locked = journal and not journal.gesture_owner.is_empty()
	if not busy and not locked:
		return
	busy = false
	if locked:
		journal.end_gesture(journal.gesture_owner)
	# Synchronous signal: timeline/graph discard their preview before snapshot navigation.
	gesture_cancel_requested.emit()

func apply(commands: Array, label: String, source: String = "user", base_revision: int = -1, request_id: String = "") -> Dictionary:
	if busy or (journal and not journal.gesture_owner.is_empty()):
		return failure("GESTURE_BUSY", "키 드래그를 먼저 완료하세요.")
	if source != "user" and not agent_write_enabled:
		return failure("READ_ONLY", "Agent 쓰기 권한이 꺼져 있습니다.")
	var before = journal.cursor_id
	var before_branch = journal.branch_id
	var result = journal.apply_commands(commands, label, source, base_revision, request_id)
	if result.get("ok", false) and journal.cursor_id != before:
		_record(label, _navigate.bind(journal, journal.cursor_id, journal.branch_id), _navigate.bind(journal, before, before_branch))
		notice.emit("%s · %s · r%d" % [label, journal.cursor_id, journal.revision])
	elif not result.get("ok", false):
		notice.emit(str(result.get("error", "변경 실패")))
	return result

func history_undo() -> UndoRedo:
	if editor_undo:
		return editor_undo.get_history_undo_redo(EditorUndoRedoManager.GLOBAL_HISTORY)
	return local_undo

func can_undo() -> bool:
	var u = history_undo()
	return not busy and journal.review_id == "" and u.has_undo() and u.get_current_action_name().begins_with("[Motion]")

func can_redo() -> bool:
	var u = history_undo()
	var next = u.get_current_action() + 1
	return not busy and journal.review_id == "" and u.has_redo() and next < u.get_history_count() and u.get_action_name(next).begins_with("[Motion]")

func undo() -> Dictionary:
	if not can_undo():
		return failure("NO_MOTION_UNDO", "현재 되돌릴 Motion 작업이 없습니다. 과거 세션은 기록에서 검토·분기하세요.")
	history_undo().undo()
	notice.emit("Undo · 현재 편집 상태를 복원했습니다.")
	return {"ok": true, "revision": journal.revision}

func redo() -> Dictionary:
	if not can_redo():
		return failure("NO_MOTION_REDO", "현재 다시 실행할 Motion 작업이 없습니다.")
	history_undo().redo()
	notice.emit("Redo · 편집 상태를 다시 적용했습니다.")
	return {"ok": true, "revision": journal.revision}

func review(id: String = "") -> Dictionary:
	if busy or (journal and not journal.gesture_owner.is_empty()):
		return failure("GESTURE_BUSY", "드래그 중에는 검토 시점을 바꿀 수 없습니다.")
	return journal.review(id)

func fork(id: String, label: String = "수정안") -> Dictionary:
	if busy or (journal and not journal.gesture_owner.is_empty()):
		return failure("GESTURE_BUSY", "드래그를 먼저 완료하세요.")
	var old_cursor = journal.cursor_id
	var old_branch = journal.branch_id
	var r = journal.fork(id, label)
	if r.get("ok", false):
		_record("새 분기 · " + label, _navigate.bind(journal, journal.cursor_id, journal.branch_id), _navigate.bind(journal, old_cursor, old_branch))
	return r

func _session_stamp() -> String:
	if not journal: return ""
	return JSON.stringify([journal.session_id, journal.revision, journal.cursor_id, journal.branch_id, journal.review_id, journal.entries.size(), journal.artifact_events.size(), journal.request_receipts.size(), journal.navigation.back() if not journal.navigation.is_empty() else null])

func is_dirty() -> bool:
	return journal != null and str(saved_stamps.get(journal.get_instance_id(), "")) != _session_stamp()

func save_session(path: String) -> Dictionary:
	var session = journal.export_session()
	var encoded = SessionPrecision.encode(session)
	if not encoded.get("ok", false): return encoded
	var temp = path + ".motion-tmp-" + str(Time.get_ticks_usec())
	var file = FileAccess.open(temp, FileAccess.WRITE)
	if not file: return failure("FILE_WRITE", "세션 파일을 저장할 수 없습니다.")
	# Full-precision JSON plus sparse parser-rounding corrections preserves Bake values.
	file.store_string(encoded.text)
	file.flush()
	var write_error = file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(temp)
		return failure("FILE_WRITE", "세션 저장 중 오류가 발생했습니다. 기존 파일은 보존됩니다.")
	var replace_error = DirAccess.rename_absolute(temp, path)
	if replace_error != OK:
		DirAccess.remove_absolute(temp)
		return failure("FILE_REPLACE", "세션 파일을 교체할 수 없습니다. 다른 위치를 선택하세요.")
	saved_path = path
	saved_stamps[journal.get_instance_id()] = _session_stamp()
	notice.emit("작업 기록 저장 · " + path.get_file())
	changed.emit()
	return {"ok": true, "path": path}

func load_session(path: String) -> Dictionary:
	if busy or (journal and not journal.gesture_owner.is_empty()):
		return failure("GESTURE_BUSY", "드래그를 먼저 완료하세요.")
	var file = FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 32 * 1024 * 1024:
		return failure("FILE_READ", "읽을 수 있는 32 MiB 이하의 JSON 파일을 선택하세요.")
	var decoded = SessionPrecision.decode(file.get_as_text())
	file.close()
	if not decoded.get("ok", false): return decoded
	var data = decoded.session
	var j = Journal.new()
	var r = j.load_session(data)
	if not r.get("ok", false):
		return r
	var previous = journal
	_activate(j)
	_record("작업 세션 불러오기", _activate.bind(j), _activate.bind(previous))
	saved_path = path
	saved_stamps[journal.get_instance_id()] = _session_stamp()
	changed.emit()
	notice.emit("작업 기록 복원 · " + path.get_file())
	return r

func load_session_data(data: Dictionary, label: String = "작업 세션 불러오기", trusted: bool = false, emit_changed: bool = true) -> Dictionary:
	if busy or (journal and not journal.gesture_owner.is_empty()):
		return failure("GESTURE_BUSY", "드래그를 먼저 완료하세요.")
	var j = Journal.new()
	var r = j.load_trusted_session(data) if trusted else j.load_session(data)
	if not r.get("ok", false):
		return r
	var previous = journal
	_activate(j, false)
	if editor_undo:
		editor_undo.create_action("[Motion] " + label, UndoRedo.MERGE_DISABLE, journal)
		editor_undo.add_do_method(self, "_invoke", _activate.bind(j))
		editor_undo.add_undo_method(self, "_invoke", _activate.bind(previous))
		editor_undo.commit_action(false)
	else:
		local_undo.create_action("[Motion] " + label)
		local_undo.add_do_method(_invoke.bind(_activate.bind(j)))
		local_undo.add_undo_method(_invoke.bind(_activate.bind(previous)))
		local_undo.commit_action(false)
	saved_path = ""
	saved_stamps[journal.get_instance_id()] = _session_stamp()
	if emit_changed:
		changed.emit()
	notice.emit(label + " · %d단계 기록 로드됨" % j.entries.size())
	return r

func import_prepared(prepared: Dictionary, replace_id: String = "") -> Dictionary:
	if not prepared.get("ok", false):
		return prepared
	var command = {"op": "asset_import_clip", "clip": prepared.clip, "skeleton": prepared.skeleton}
	if replace_id != "":
		command["replace_clip_id"] = replace_id
	return apply([command], "FBX 가져오기 · " + str(prepared.clip.name))

func export_fbx(clip_id: String, path: String, options: Dictionary = {}) -> Dictionary:
	var doc = journal.get_view().document
	if not doc.animationLibrary.clips.has(clip_id):
		return failure("CLIP_NOT_FOUND", "클립을 찾을 수 없습니다.")
	var c = doc.animationLibrary.clips[clip_id]
	var result = IO.export_fbx(c, doc.animationLibrary.skeletons[c.skeletonId], path, options)
	if result.get("ok", false):
		var receipt = result.get("receipt", {}).duplicate(true)
		var source_id = str(journal.get_view().selected_id)
		receipt["id"] = "artifact_" + str(Time.get_ticks_usec()) + "_" + str(randi())
		receipt["sourceCommitId"] = source_id
		receipt["sourceRevision"] = journal.entry(source_id).get("revision", journal.revision)
		receipt["clipId"] = clip_id
		receipt["kind"] = "fbx-export"
		var recorded = journal.record_artifact(receipt)
		result["receipt"] = receipt
		result["receipt_recorded"] = recorded.get("ok", false)
		if not recorded.get("ok", false):
			result["receipt_warning"] = recorded.get("error", {})
		notice.emit("FBX 저장 완료 · " + path.get_file())
		changed.emit()
	return result

func replace_review_step(commands: Array, label: String = "사용자 단계 교체") -> Dictionary:
	if busy or not journal.gesture_owner.is_empty(): return failure("GESTURE_BUSY", "드래그를 먼저 완료하세요.")
	var selected = journal.entry(journal.get_view().selected_id)
	var parent_id = str(selected.get("parentId", ""))
	if journal.entry(parent_id).is_empty(): return failure("BASELINE_STEP", "초기 상태는 교체할 수 없습니다. 여기서 분기를 사용하세요.")
	# Stage the complete replacement before mutating the active session. A failed
	# edit creates no empty branch; success is one native Undo transaction.
	var staged = Journal.new()
	var loaded = staged.load_session(journal.export_session())
	if not loaded.get("ok", false): return loaded
	var forked = staged.fork(parent_id, "단계 수정안")
	if not forked.get("ok", false): return forked
	var result = staged.apply_commands(commands, label, "user")
	if not result.get("ok", false): return result
	var previous = journal
	var path = saved_path
	_activate(staged)
	if not path.is_empty(): session_files[staged.get_instance_id()] = path
	_record(label, _activate.bind(staged), _activate.bind(previous))
	notice.emit("단계를 교체한 새 분기를 만들었습니다. Undo 한 번으로 검토 시점으로 돌아갑니다.")
	return result

func preview_graph_bake(options: Dictionary = {}, commit_id: String = "") -> Dictionary:
	var source_id = commit_id
	if source_id.is_empty(): source_id = journal.review_id if not journal.review_id.is_empty() else journal.cursor_id
	var entry = journal.entry(source_id)
	if entry.is_empty(): return failure("COMMIT_NOT_FOUND", "검토할 원본 기록을 찾을 수 없습니다.")
	var source = journal.snapshot(source_id)
	var exporter = load("res://addons/playforge_motion/io/graph_export.gd")
	var baked = exporter.bake(source, options)
	if not baked.get("ok", false): return baked
	# Check the same append operation used by Apply, including total library limits.
	var checked = Model.preview_commands(source, [{"op":"asset_import_clip", "clip":baked.clip, "skeleton":baked.skeleton}])
	if not checked.get("ok", false):
		checked.erase("document")
		return checked
	return {"ok":true, "preview_only":true, "source_commit_id":source_id, "source_revision":entry.get("revision", 0), "revision":journal.revision,
		"clip":{"id":baked.clip.id, "name":baked.clip.name, "skeleton_id":baked.clip.skeletonId, "fps":baked.clip.fps, "duration_frames":baked.clip.durationFrames, "scalar_tracks":baked.report.scalar_tracks, "scalar_keys":baked.report.scalar_keys}, "report":baked.report}

func bake_graph(options: Dictionary = {}, source: String = "user", base_revision: int = -1, request_id: String = "") -> Dictionary:
	if source not in ["user", "agent", "mcp"]: return failure("INVALID_SOURCE", "작업 출처를 확인하세요.")
	if busy or not journal.gesture_owner.is_empty(): return failure("GESTURE_BUSY", "현재 편집 동작을 먼저 완료하세요.")
	if not journal.review_id.is_empty(): return failure("READ_ONLY", "현재 작업으로 돌아온 뒤 그래프를 Bake하세요.")
	if source != "user" and (not agent_write_enabled or not journal.agent_write_allowed): return failure("READ_ONLY", "Agent 쓰기 권한이 꺼져 있습니다.")
	if request_id.length() > 120 or (source != "user" and (request_id.strip_edges().is_empty() or base_revision < 0)):
		return failure("INVALID_REQUEST", "Agent Bake에는 현재 revision과 고유 request_id가 필요합니다.")
	var options_hash = JSON.stringify(options, "", true, true).sha256_text()
	if not request_id.is_empty() and journal.request_receipts.has(request_id):
		var prior = journal.request_receipts[request_id]
		var prior_entry = journal.entry(str(prior.get("commit_id", "")))
		var prior_commands = prior_entry.get("arguments", {}).get("commands", [])
		var prior_clip = prior_commands[0].get("clip", {}) if prior_commands.size() == 1 and prior_commands[0].get("op", "") == "asset_import_clip" else {}
		var prior_request = prior_clip.get("source", {}).get("graphBakeRequest", {})
		if prior_request.get("options_hash", "") != options_hash or not prior_request.get("report") is Dictionary or not Model._id(prior_clip.get("id")):
			return failure("REQUEST_ID_REUSED", "동일 요청 ID에 다른 작업이나 Bake 설정이 사용되었습니다.")
		# A retry acknowledges the original operation, even after Undo. It never
		# silently recreates a removed clip or recalculates from a newer graph.
		return {"ok":true, "duplicate":true, "clip_id":prior_clip.id, "commit_id":prior.commit_id, "revision":journal.revision,
			"applied_revision":prior_entry.get("revision", 0), "clip_in_live":journal.document.animationLibrary.clips.has(prior_clip.id), "report":prior_request.report.duplicate(true)}
	if base_revision >= 0 and base_revision != journal.revision: return failure("STALE_REVISION", "현재 revision을 읽고 Bake 변경안을 다시 확인하세요.")
	var exporter = load("res://addons/playforge_motion/io/graph_export.gd")
	var source_id = journal.cursor_id
	var source_revision = journal.revision
	var result = exporter.bake(journal.document, options)
	if not result.get("ok", false): return result
	var provenance = result.clip.get("source", {}).duplicate(true)
	provenance.merge({"kind":"graph-bake", "commitId":source_id, "revision":source_revision, "parameters":result.report.get("parameters", {})}, true)
	if not request_id.is_empty(): provenance["graphBakeRequest"] = {"options_hash":options_hash, "report":result.report.duplicate(true)}
	result.clip["source"] = provenance
	var applied = apply([{"op":"asset_import_clip", "clip":result.clip, "skeleton":result.skeleton}], "그래프 Bake · " + str(result.clip.name), source, source_revision, request_id)
	if not applied.get("ok", false): return applied
	return {"ok":true, "clip_id":result.clip.id, "report":result.report, "commit_id":journal.cursor_id, "revision":journal.revision, "source_commit_id":source_id, "source_revision":source_revision, "clip_in_live":true}

func export_graph_scene(path: String, options: Dictionary = {}) -> Dictionary:
	var exporter = load("res://addons/playforge_motion/io/graph_export.gd")
	var result = exporter.save_scene(journal.get_view().document, path, options)
	if result.get("ok", false):
		var receipt = result.get("receipt", {}).duplicate(true)
		var selected = journal.get_view().selected_id
		receipt["id"] = "artifact_" + str(Time.get_ticks_usec()) + "_" + str(randi())
		receipt["sourceCommitId"] = selected
		receipt["sourceRevision"] = journal.entry(selected).get("revision", journal.revision)
		receipt["kind"] = "graph-scene"
		receipt["outputNodeId"] = receipt.get("outputNodeId", result.get("report", {}).get("output_id", options.get("output_id", "output")))
		receipt["sourceDocumentHashScheme"] = result.report.get("source_document_hash_scheme", receipt.get("sourceDocumentHashScheme", ""))
		result["receipt"] = receipt
		result["receipt_recorded"] = journal.record_artifact(receipt).get("ok", false)
		notice.emit("그래프 결과 장면 저장 · " + path.get_file())
	return result

func compile_runtime(options: Dictionary = {}) -> Dictionary:
	var runtime_script = load("res://addons/playforge_motion/runtime/motion_runtime.gd")
	var rt = runtime_script.new()
	var compiled = rt.compile_document(journal.get_view().document, options)
	if not compiled.get("ok", false):
		rt.dispose()
		return compiled
	compiled["runtime"] = rt
	return compiled

func export_runtime_scene(path: String, options: Dictionary = {}) -> Dictionary:
	var runtime_script = load("res://addons/playforge_motion/runtime/motion_runtime.gd")
	var result = runtime_script.save_runtime_scene(journal.get_view().document, path, options)
	if result.get("ok", false):
		var receipt = result.get("receipt", {}).duplicate(true)
		var selected = journal.get_view().selected_id
		receipt["id"] = "artifact_" + str(Time.get_ticks_usec()) + "_" + str(randi())
		receipt["sourceCommitId"] = selected
		receipt["sourceRevision"] = journal.entry(selected).get("revision", journal.revision)
		receipt["kind"] = "runtime-scene"
		receipt["outputNodeId"] = str(options.get("output_id", "output"))
		result["receipt"] = receipt
		result["receipt_recorded"] = journal.record_artifact(receipt).get("ok", false)
		notice.emit("Animation Runtime 씬 저장 · " + path.get_file())
		changed.emit()
	return result

func failure(code: String, text: String) -> Dictionary:
	notice.emit(text)
	return {"ok": false, "error": {"code": code, "message": text}}

func _notification(what: int) -> void:
	# A Controller used by import/validation scripts may never enter a SceneTree.
	# Its standalone UndoRedo is owned here; editor histories are not.
	if what == NOTIFICATION_PREDELETE and is_instance_valid(local_undo):
		local_undo.clear_history()
		local_undo.free()
		local_undo = null

func _exit_tree() -> void:
	if is_instance_valid(editor_undo) and editor_undo.version_changed.is_connected(_on_native_history):
		editor_undo.version_changed.disconnect(_on_native_history)
	if is_instance_valid(editor_undo) and editor_undo.history_changed.is_connected(_on_native_history):
		editor_undo.history_changed.disconnect(_on_native_history)
	if is_instance_valid(native_history) and native_history.version_changed.is_connected(_on_native_history):
		native_history.version_changed.disconnect(_on_native_history)

	if is_instance_valid(local_undo):
		if local_undo.version_changed.is_connected(_on_native_history):
			local_undo.version_changed.disconnect(_on_native_history)
		local_undo.clear_history()
		local_undo.free()
		local_undo = null
