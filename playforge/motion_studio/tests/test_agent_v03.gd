extends SceneTree

const Controller = preload("res://addons/playforge_motion/controller.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const AgentPanel = preload("res://addons/playforge_motion/ui/motion_agent_panel.gd")
var passed = 0
var failed = 0
var controllers: Array = []
var proposed: Array = []
var applied: Array = []
var invalid: Array = []

func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)

func create_controller():
	var item = Controller.new()
	root.add_child(item)
	item.configure()
	controllers.append(item)
	return item

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var c = create_controller()
	var options = {"clip_id":"clip:agent_bake_v03", "name":"Agent Bake", "duration_frames":4, "fps":30, "parameters":{"speed":3.4}}
	var initial = c.journal.export_session()
	var preview = c.preview_graph_bake(options)
	check(preview.ok and preview.preview_only and preview.source_commit_id == "c000" and preview.revision == 0, "Bake preview identifies its exact source without authoring")
	check(preview.clip.scalar_tracks == 153 and preview.clip.scalar_keys == 765 and not preview.clip.has("tracks") and not preview.has("skeleton"), "Bake preview returns bounded descriptor, not dense keys or skeleton")
	check(c.journal.export_session() == initial and c.history_undo().get_history_count() == 0, "Bake preview leaves document, history, requests and native Undo unchanged")
	check(not c.preview_graph_bake({"path":"/tmp/forbidden"}).ok and c.journal.export_session() == initial, "Unsupported path option is rejected without any write")
	check(not c.preview_graph_bake(options, "missing").ok, "Historical preview rejects missing source")
	check(c.bake_graph(options, "agent").error.code == "INVALID_REQUEST", "Agent Bake requires explicit revision and request identity")
	c.agent_write_enabled = false
	check(c.bake_graph(options, "mcp", 0, "bake-off").error.code == "READ_ONLY" and c.preview_graph_bake(options).ok, "Controller write gate blocks Bake but allows preview")
	c.agent_write_enabled = true
	c.journal.agent_write_allowed = false
	check(c.bake_graph(options, "mcp", 0, "bake-denied").error.code == "READ_ONLY", "Journal capability also guards Bake")
	c.journal.agent_write_allowed = true
	c.journal.begin_gesture("test-key")
	check(c.bake_graph(options, "mcp", 0, "bake-drag").error.code == "GESTURE_BUSY", "Independent active gesture prevents Bake")
	c.journal.end_gesture("test-key")
	c.busy = true
	check(c.bake_graph(options, "mcp", 0, "bake-busy").error.code == "GESTURE_BUSY", "Controller busy gate prevents Bake")
	c.busy = false
	c.review("c000")
	check(c.bake_graph(options, "mcp", 0, "bake-review").error.code == "READ_ONLY" and c.preview_graph_bake(options).ok, "Review permits preview but cannot create an asset")
	c.review("")
	check(c.bake_graph(options, "mcp", 999, "bake-stale").error.code == "STALE_REVISION", "Stale Bake fails before any authoring operation")
	var baked = c.bake_graph(options, "mcp", 0, "agent-bake-request")
	check(baked.ok and c.journal.entries.size() == 2 and c.history_undo().get_history_count() == 1 and c.journal.revision == 1, "MCP Bake creates one asset, commit and native Undo action")
	check(c.journal.entries[-1].source == "mcp" and c.journal.entries[-1].requestId == "agent-bake-request", "Bake records the actual caller and stable request ID")
	var clip = c.journal.document.animationLibrary.clips[options.clip_id]
	check(clip.source.commitId == "c000" and clip.source.revision == 0 and clip.source.graphBake.parameters.speed == 3.4, "Bake preserves graph recipe and original commit provenance")
	check(baked.revision == 1 and baked.source_revision == 0 and JSON.stringify(baked).length() < 32768 and not baked.has("changes"), "Apply returns bounded source and resulting revision metadata")
	var before_retry = c.journal.export_session()
	var duplicate = c.bake_graph(options, "mcp", 0, "agent-bake-request")
	check(duplicate.ok and duplicate.duplicate and duplicate.clip_in_live and duplicate.commit_id == baked.commit_id and c.journal.export_session() == before_retry, "Exact retry acknowledges existing commit with no mutation")
	var changed_options = options.duplicate(true); changed_options.parameters.speed = 1.2
	check(c.bake_graph(changed_options, "mcp", 1, "agent-bake-request").error.code == "REQUEST_ID_REUSED", "Changed recipe cannot reuse a Bake request ID")
	check(c.apply([{"op":"set_parameters", "values":{"speed":2.8}}], "Different request", "mcp", 1, "agent-bake-request").error.code == "REQUEST_ID_REUSED", "Ordinary commands share the same request identity namespace")
	check(not c.preview_graph_bake(options).ok, "Preview catches duplicate target clip before Apply")
	check(c.undo().ok and not c.journal.document.animationLibrary.clips.has(options.clip_id), "Native Undo removes the baked asset")
	var undo_revision = c.journal.revision
	duplicate = c.bake_graph(options, "mcp", 0, "agent-bake-request")
	check(duplicate.ok and duplicate.duplicate and not duplicate.clip_in_live and c.journal.revision == undo_revision and not c.journal.document.animationLibrary.clips.has(options.clip_id), "Retry after Undo never silently recreates the asset")
	check(c.redo().ok and c.journal.document.animationLibrary.clips.has(options.clip_id), "Native Redo restores the same asset")
	var path = "user://agent_v03_" + str(Time.get_ticks_usec()) + ".json"
	check(c.save_session(path).ok, "Actual session save includes Bake retry identity")
	var loaded = create_controller()
	check(loaded.load_session(path).ok, "Actual session load restores Bake provenance and receipt")
	var loaded_before = loaded.journal.export_session()
	duplicate = loaded.bake_graph(options, "mcp", 0, "agent-bake-request")
	check(duplicate.ok and duplicate.duplicate and loaded.journal.export_session() == loaded_before, "Retry survives save/load without rebaking or adding Undo")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var legacy = c.bake_graph({"clip_id":"clip:user_bake_v03", "duration_frames":2})
	check(legacy.ok and c.journal.entries[-1].source == "user", "Existing UI Bake signature remains compatible")
	var historical = c.preview_graph_bake(options, "c000")
	check(historical.ok and historical.source_commit_id == "c000" and historical.source_revision == 0, "Historical Bake preview selects the requested snapshot")
	var identity = create_controller()
	identity.apply([{"op":"set_parameters", "values":{"speed":1.1}}], "First operation", "mcp", 0, "shared-id")
	check(identity.bake_graph(options, "mcp", 1, "shared-id").error.code == "REQUEST_ID_REUSED", "Bake rejects a request ID already used by ordinary commands")

	var panel = AgentPanel.new()
	panel.size = Vector2(900, 520)
	root.add_child(panel)
	panel.preview_requested.connect(func(commands): proposed.append(commands.duplicate(true)))
	panel.apply_requested.connect(func(commands): applied.append(commands.duplicate(true)))
	panel.invalid_commands.connect(func(message): invalid.append(message))
	await process_frame
	check(panel.commands != null and panel.result_text != null and panel.changes_tree != null and panel.tabs.current_tab == 0, "Proposal panel starts with human-readable changes, retaining JSON controls")
	check(panel.apply_button.disabled, "Apply is disabled until a successful preview")
	var commands = [{"op":"set_parameters", "values":{"speed":1.8}}]
	panel.set_context(0, true)
	panel.set_commands(commands)
	panel.preview_button.pressed.emit()
	check(proposed.size() == 1 and proposed[0] == commands, "Preview button emits parsed semantic command array")
	var result = Model.preview_commands(identity.journal.snapshot("c000"), commands)
	panel.present_result(result)
	check(not panel.apply_button.disabled and panel.expected_revision() == 0 and panel.changes_tree.get_root().get_child_count() == 1, "Successful preview enables Apply and renders before/after row")
	var detail = JSON.parse_string(panel.result_text.text)
	check(detail is Dictionary and not detail.has("document") and panel.result_text.text.length() < 2000, "Preview detail omits the full document")
	panel.apply_button.pressed.emit()
	check(applied.size() == 1 and applied[0] == commands, "Apply emits the exact reviewed semantic commands")
	panel.commands.text = JSON.stringify([{"op":"set_parameters", "values":{"speed":5.1}}])
	panel.apply_button.pressed.emit()
	check(applied.size() == 1 and panel.apply_button.disabled, "Programmatic request replacement also invalidates Apply at submission")
	panel.set_commands(commands)
	panel.present_result(result)
	panel.set_context(1, true)
	check(panel.apply_button.disabled and panel.status_label.text == "STALE PREVIEW" and panel.expected_revision() == 0, "Revision change disables stale proposal and retains its original revision")
	panel.present_result(result)
	check(not panel.apply_button.disabled and panel.expected_revision() == 1, "A new preview captures the current revision")
	panel.set_context(1, false)
	check(panel.apply_button.disabled and not panel.preview_button.disabled and panel.status_label.text == "READ ONLY", "Read-only Agent gate retains preview access")
	panel.set_context(1, true, true)
	check(panel.apply_button.disabled and panel.status_label.text == "READ ONLY", "Historical review visibly blocks Apply")
	panel.set_context(1, true)
	panel.set_locked(true)
	check(panel.preview_button.disabled and panel.apply_button.disabled and not panel.commands.editable and panel.status_label.text == "EDITOR BUSY", "Gesture lock disables mutation and JSON editing")
	panel.set_locked(false)
	panel.set_commands([{"op":"set_parameters", "values":{"speed":2.9}}])
	check(panel.apply_button.disabled and panel.status_label.text == "DRAFT" and panel.changes_tree.get_root().get_child_count() == 1, "Editing request invalidates the previous diff and Apply state")
	panel.commands.text = "{invalid"
	panel.preview_button.pressed.emit()
	check(invalid.size() == 1 and panel.status_label.text == "NEEDS ATTENTION" and panel.apply_button.disabled, "Malformed JSON produces readable error without a preview or mutation")
	panel.commands.text = "[{}]" + " ".repeat(AgentPanel.MAX_COMMAND_CHARACTERS)
	panel.preview_button.pressed.emit()
	check(invalid.size() == 2 and str(invalid[-1]).contains("65,536"), "Oversized command editor input is bounded")
	panel.set_commands(commands)
	var changes: Array = []
	for index in range(205): changes.append({"path":"clip.key_%d" % index, "before":0, "after":"x".repeat(500)})
	var large_result = {"ok":true, "changes":changes, "document":{"private_marker":"not in detail"}}
	panel.present_result(large_result)
	check(panel.changes_tree.get_root().get_child_count() == 201 and panel.result_text.text.length() < AgentPanel.MAX_DETAIL_CHARACTERS + 200 and not panel.result_text.text.contains("private_marker"), "Human rows and raw result display are bounded independently")
	check(large_result.changes.size() == 205 and large_result.document.private_marker == "not in detail", "Display limits never modify the full result")
	panel.present_result({"ok":true, "commit_id":"c010", "revision":2, "changes":[{"path":"Control/speed", "before":1, "after":2}]}, true)
	check(panel.status_label.text == "APPLIED" and panel.apply_button.disabled and panel.summary_label.text.contains("적용 완료"), "Applied proposal confirms recorded commit and prevents accidental reapply")
	panel.queue_free()
	for item in controllers: item.queue_free()
	await process_frame
	print("AGENT V03: %d passed, %d failed" % [passed, failed])
	quit(1 if failed else 0)
