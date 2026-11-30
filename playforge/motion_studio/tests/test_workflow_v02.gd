extends SceneTree
## Full Studio workflow regression. Pointer positions come from the actual event
## timeline draw hit-map; _gui_input and connected Control signals are exercised.
## This is semantic native UI coverage, not OS pointer routing or pixel/visual QA.

const Studio = preload("res://addons/playforge_motion/ui/motion_studio.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
var studio
var passed = 0
var failed = 0

func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)

func _initialize() -> void:
	create_timer(90).timeout.connect(func(): push_error("Workflow test timeout"); quit(2))
	call_deferred("_run")

func settle() -> void:
	await process_frame
	await process_frame

func button(parent: Node, text: String) -> Button:
	for child in parent.get_children():
		if child is Button and child.text == text: return child
		var found = button(child, text)
		if found: return found
	return null

func press(text: String, parent: Node = null) -> void:
	var target = button(parent if parent else studio, text)
	check(target != null and not target.disabled, "Connected enabled action: " + text)
	if target and not target.disabled: target.pressed.emit()

func event_data(id: String) -> Dictionary:
	return Model.entity(studio.controller.journal.document.events, id)

func event_point(id: String, mode: String = "body") -> Vector2:
	for hit in studio.event_timeline._hits:
		if hit.id == id:
			var point = hit.rect.get_center()
			if mode == "start": point.x = hit.rect.position.x + 2
			elif mode == "end": point.x = hit.rect.end.x - 2
			return point
	check(false, "Event draw hit-map contains " + id)
	return Vector2(-1000, -1000)

func pointer(control: Control, position: Vector2, down: bool) -> void:
	var input = InputEventMouseButton.new()
	input.button_index = MOUSE_BUTTON_LEFT
	input.position = position
	input.pressed = down
	control._gui_input(input)

func motion(control: Control, position: Vector2) -> void:
	var input = InputEventMouseMotion.new()
	input.position = position
	input.button_mask = MOUSE_BUTTON_MASK_LEFT
	control._gui_input(input)

func select_history(id: String) -> void:
	for index in range(studio.history_list.item_count):
		if str(studio.history_list.get_item_metadata(index)) == id:
			studio.history_list.select(index)
			studio.history_list.item_selected.emit(index)
			return
	check(false, "History ItemList contains " + id)

func same_world(first: Dictionary, second: Dictionary) -> bool:
	if first.size() != second.size(): return false
	for id in first:
		if not second.has(id) or not first[id].is_equal_approx(second[id]): return false
	return true

func _run() -> void:
	root.size = Vector2i(2200, 1500)
	var initial_children = root.get_child_count()
	studio = Studio.new()
	root.add_child(studio)
	studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await settle()
	check(studio.built and studio.asset_list.item_count == 5 and studio.tabs.get_tab_count() == 5, "Complete v0.2 Studio constructs all workflows with five assets")
	var initial_document = studio.controller.journal.document.duplicate(true)
	studio.asset_search.text = "rUn"
	studio.asset_search.text_changed.emit(studio.asset_search.text)
	check(studio.asset_list.item_count == 1 and studio.asset_list.get_item_metadata(0) == "clip:run" and studio.asset_count.text == "1/5", "Asset search filters case-insensitively by name")
	studio.asset_list.select(0)
	studio.asset_list.item_selected.emit(0)
	check(studio.clip_id == "clip:run" and studio.asset_metadata.text.contains("Run_Fwd"), "Filtered asset selection updates metadata and editing context")
	studio.asset_search.text = "clip:aim"
	studio.asset_search.text_changed.emit(studio.asset_search.text)
	check(studio.asset_list.item_count == 1 and studio.asset_list.get_item_metadata(0) == "clip:aim", "Asset search also accepts stable asset IDs")
	studio.asset_search.text = "no_matching_asset"
	studio.asset_search.text_changed.emit(studio.asset_search.text)
	check(studio.asset_list.item_count == 0 and studio.controller.journal.document == initial_document and studio.controller.journal.entries.size() == 1, "Empty search results preserve authored data and history")
	studio.asset_search.clear()
	studio.asset_search.text_changed.emit("")
	studio.tabs.current_tab = 1
	await settle()
	studio.graph.node_selected.emit(studio.graph.get_node("run"))
	check(studio.selected_node_id == "run" and studio.node_fields.has("speed") and studio.node_fields.has("phase"), "Graph node selection populates semantic Clip inspector controls")
	studio.node_fields.label.text = "Run Motion Study"
	studio.node_fields.speed.value = 1.8
	studio.node_fields.phase.value = 0.2
	studio.node_fields.loop.button_pressed = false
	press("노드 설정 적용", studio.node_inspector)
	var run_node = Model.entity(studio.controller.journal.document.nodes, "run")
	var node_commit = studio.controller.journal.entry(studio.controller.journal.cursor_id)
	check(run_node.label == "Run Motion Study" and is_equal_approx(run_node.playbackSpeed, 1.8) and is_equal_approx(run_node.phaseOffset, 0.2) and not run_node.loop and node_commit.arguments.commands.size() == 1 and node_commit.arguments.commands[0].op == "set_node", "Node inspector records one validated set_node command with timing settings")
	await settle()
	var authored = studio.controller.journal.document.duplicate(true)
	var revision = studio.controller.journal.revision
	var entries = studio.controller.journal.entries.size()
	var before_preview = studio.graph_last_result.world.duplicate(true)
	studio.network_speed.value = 6.0
	check(studio.graph_last_result.ok and studio.graph_last_result.weights.locomotion.c == 1.0 and not same_world(before_preview, studio.graph_last_result.world), "Network speed control changes the actual transient output pose")
	check(studio.controller.journal.document == authored and studio.controller.journal.revision == revision and studio.controller.journal.entries.size() == entries, "Transient network controls do not author parameters or create commits")
	press("제어 값 기록")
	var speed_commit = studio.controller.journal.cursor_id
	check(studio.controller.journal.document.defaultParameters.speed == 6.0 and studio.controller.journal.entries.size() == entries + 1, "Record Control Values commits the preview parameter once")
	press("Undo")
	check(studio.controller.journal.document.defaultParameters.speed == 2.2 and is_equal_approx(studio.network_speed.value, 2.2) and studio.graph_last_result.weights.locomotion.b == 1.0, "Native Undo restores authored parameter, control and evaluated graph")
	press("Redo")
	check(studio.controller.journal.document.defaultParameters.speed == 6.0 and studio.graph_last_result.weights.locomotion.c == 1.0, "Native Redo restores the recorded graph parameter and output")
	studio.network_bake_frames.value = 3
	var asset_count = studio.controller.journal.document.animationLibrary.clips.size()
	press("그래프 Bake")
	var baked_id = studio.clip_id
	check(baked_id.begins_with("clip:graph_") and studio.controller.journal.document.animationLibrary.clips.size() == asset_count + 1 and studio.tabs.current_tab == 0, "Graph Bake button creates and selects an editable animation asset")
	var baked = studio.controller.journal.document.animationLibrary.clips[baked_id]
	check(baked.tracks.size() == 153 and baked.durationFrames == 3 and baked.source.graphBake.parameters.speed == 6.0, "Graph Bake UI uses the requested duration and current preview parameters")
	check(studio.asset_search.text == "" and studio.asset_list.item_count == 6 and studio.preview._pose_world.size() == 17, "Baked asset refreshes the real library and pose viewer")

	studio.tabs.current_tab = 2
	await settle()
	check(studio.event_timeline._hits.size() == 4, "Event component draws a semantic hit-map for all four schedules")
	var control = studio.event_timeline
	var start = event_point("push")
	var first_frame = control._frame(start.x)
	entries = studio.controller.journal.entries.size()
	revision = studio.controller.journal.revision
	var undo_count = studio.controller.history_undo().get_history_count()
	pointer(control, start, true)
	motion(control, Vector2(control._x(first_frame + 5), start.y))
	motion(control, Vector2(control._x(first_frame + 10), start.y))
	check(studio.controller.busy and studio.controller.journal.gesture_owner == "events" and event_data("push").start == 48 and studio.controller.journal.revision == revision, "Event body drag acquires the shared lock and keeps its preview transient")
	var blocked = studio.controller.apply([{"op":"set_parameters","values":{"speed":1.0}}], "Blocked event drag", "agent")
	check(not blocked.ok and blocked.error.code == "GESTURE_BUSY", "Agent authoring is blocked while the event schedule is dragged")
	pointer(control, Vector2(control._x(first_frame + 10), start.y), false)
	check(event_data("push").start == 58 and event_data("push").end == 70 and not studio.controller.busy and studio.controller.journal.gesture_owner == "", "Event body release moves the range and releases the shared lock")
	check(studio.controller.journal.entries.size() == entries + 1 and studio.controller.history_undo().get_history_count() == undo_count + 1 and studio.controller.journal.entry(studio.controller.journal.cursor_id).arguments.commands[0].op == "set_event_range", "Many event drag motions become one semantic commit and one native Undo action")
	press("Undo")
	check(event_data("push").start == 48 and event_data("push").end == 60, "Native Undo restores the event's original range")
	press("Redo")
	await settle()
	control = studio.event_timeline
	start = event_point("push", "start")
	pointer(control, start, true)
	motion(control, Vector2(control._x(control._origin_frame - 3), start.y))
	pointer(control, Vector2(control._x(control._origin_frame - 3), start.y), false)
	check(event_data("push").start == 55 and event_data("push").end == 70, "Left event handle edits only the start frame")
	await settle()
	control = studio.event_timeline
	start = event_point("push", "end")
	pointer(control, start, true)
	motion(control, Vector2(control._x(control._origin_frame + 10), start.y))
	pointer(control, Vector2(control._x(control._origin_frame + 10), start.y), false)
	check(event_data("push").start == 55 and event_data("push").end == 80, "Right event handle edits only the end frame")
	await settle()
	control = studio.event_timeline
	start = event_point("push")
	entries = studio.controller.journal.entries.size()
	pointer(control, start, true)
	motion(control, Vector2(control._x(control._origin_frame + 7), start.y))
	var escape = InputEventKey.new()
	escape.keycode = KEY_ESCAPE; escape.pressed = true
	control._gui_input(escape)
	pointer(control, start, false)
	check(control._drag_id == "" and not studio.controller.busy and studio.controller.journal.gesture_owner == "" and studio.controller.journal.entries.size() == entries and event_data("push").start == 55, "Escape cancels event preview and late release creates no phantom commit")
	pointer(control, start, true)
	motion(control, Vector2(control._x(control._origin_frame + 6), start.y))
	studio.controller.history_undo().undo()
	check(not studio.controller.busy and studio.controller.journal.gesture_owner == "" and control._drag_id == "" and event_data("push").end == 70, "Direct native history Undo cancels the event gesture before restoring the snapshot")
	pointer(control, start, false)
	check(studio.controller.journal.entries.size() == entries and event_data("push").end == 70, "Releasing a cancelled old event control cannot reapply stale preview data")
	studio.controller.history_undo().redo()
	await settle()
	check(event_data("push").end == 80 and studio.event_timeline._drag_id == "", "Native Redo restores the committed event range with a fresh control")

	studio.tabs.current_tab = 3
	var live_document = studio.controller.journal.document.duplicate(true)
	select_history(speed_commit)
	await settle()
	var row = studio.change_tree.get_root().get_first_child()
	check(studio.controller.journal.review_id == speed_commit and studio.controller.journal.document == live_document and row != null and row.get_text(0).contains("speed") and is_equal_approx(float(row.get_text(1)), 2.2) and is_equal_approx(float(row.get_text(2)), 6.0), "Review table shows the selected control diff without mutating the live document")
	var expected = Graph.evaluate(studio._doc(), studio.frame / float(studio._clip().fps))
	check(expected.ok and same_world(studio.review_preview._pose_world, expected.world) and studio.review_preview._reference_world.size() == 17 and studio.review_preview._ghost.visible, "Review renders the actual selected graph pose and parent comparison pose")
	check(studio.timeline._read_only and studio.event_timeline.read_only and button(studio.node_inspector, "노드 설정 적용").disabled, "Review locks key, event and node authoring controls together")
	studio.tabs.current_tab = 2
	await settle()
	control = studio.event_timeline
	start = event_point("push")
	pointer(control, start, true)
	motion(control, start + Vector2(30, 0))
	pointer(control, start, false)
	check(not studio.controller.busy and control._drag_id == "" and studio.controller.journal.document == live_document, "Read-only event hit targets cannot start a gesture or change authoring")
	press("Live")
	check(studio.controller.journal.review_id == "" and not studio.event_timeline.read_only and not studio.timeline._read_only, "Live returns every editor to the current writable workspace")
	var weak = weakref(studio)
	studio.queue_free(); studio = null
	await settle()
	check(weak.get_ref() == null and root.get_child_count() == initial_children, "Workflow teardown leaves no detached native UI nodes")
	print("WORKFLOW V02 RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
