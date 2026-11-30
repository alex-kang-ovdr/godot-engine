extends SceneTree
## Native Control integration regression suite (no editor or display server required).
## Run: godot --headless --path . --script res://tests/test_ui.gd
## Pointer events use the real timeline's _gui_input with positions from its draw
## hit map. Buttons, ItemLists, GraphEdit and dialogs use their connected signals.
## This checks UI/controller behavior, not OS pointer routing or rendered pixels.

const Studio = preload("res://addons/playforge_motion/ui/motion_studio.gd")
const TRACK = "UpperLeg_L.rotation.x"
var studio
var passed := 0
var failed := 0
var moved_signals := 0
var cancelled_signals := 0


func _initialize() -> void:
	# A runtime regression must fail CI instead of leaving the headless tree alive.
	create_timer(90).timeout.connect(func():
		push_error("UI integration test exceeded 90 seconds")
		quit(2))
	call_deferred("_run")


func check(value: bool, label: String) -> void:
	if value:
		passed += 1
		print("PASS: " + label)
	else:
		failed += 1
		push_error("FAIL: " + label)


func settle() -> void:
	await process_frame
	await process_frame


func find_button(parent: Node, text: String) -> Button:
	for child in parent.get_children():
		if child is Button and child.text == text:
			return child
		var found = find_button(child, text)
		if found:
			return found
	return null


func press(text: String, parent: Node = null) -> void:
	var button = find_button(parent if parent else studio, text)
	check(button != null, "Button connected: " + text)
	if button:
		check(not button.disabled, "Button enabled: " + text)
		# Continue after a disabled-state regression to expose independent failures.
		button.pressed.emit()


func pointer(position: Vector2, pressed: bool) -> void:
	var event = InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = position
	studio.timeline._gui_input(event)


func motion(position: Vector2) -> void:
	var event = InputEventMouseMotion.new()
	event.position = position
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.shift_pressed = true # Horizontal drag preserves the numeric key value.
	studio.timeline._gui_input(event)


func keyboard(code: int, alt: bool = false) -> void:
	var event = InputEventKey.new()
	event.keycode = code
	event.pressed = true
	event.alt_pressed = alt
	studio.timeline._gui_input(event)


func hit(key: String, track: String = TRACK) -> Vector2:
	for item in studio.timeline._hit_keys:
		if item.key_id == key and item.track_id == track:
			return item.position
	check(false, "Draw hit map contains " + track + "/" + key)
	return Vector2(-1000, -1000)


func key_data(id: String, clip: String = "clip:walk") -> Dictionary:
	var c = studio.controller.journal.document.animationLibrary.clips.get(clip, {})
	for key in c.get("tracks", {}).get(TRACK, {}).get("keys", []):
		if key.id == id:
			return key
	return {}


func select_asset(id: String) -> void:
	for index in studio.asset_list.item_count:
		if str(studio.asset_list.get_item_metadata(index)) == id:
			studio.asset_list.select(index)
			studio.asset_list.item_selected.emit(index)
			return
	check(false, "Asset list contains " + id)


func select_history(id: String) -> void:
	for index in studio.history_list.item_count:
		if str(studio.history_list.get_item_metadata(index)) == id:
			studio.history_list.select(index)
			studio.history_list.item_selected.emit(index)
			return
	check(false, "History list contains " + id)


func select_branch(id: String) -> void:
	for index in studio.branch_picker.item_count:
		if str(studio.branch_picker.get_item_metadata(index)) == id:
			studio.branch_picker.select(index)
			studio.branch_picker.item_selected.emit(index)
			return
	check(false, "Branch picker contains " + id)


func hide_dialogs() -> void:
	for child in studio.get_children():
		if child is Window:
			child.hide()


func report_layout(node: Node, depth: int = 0) -> void:
	if depth > 6 or not node is Control or not node.is_visible_in_tree(): return
	if node.get_combined_minimum_size().y >= 70:
		print("UI_MIN %s %s min=%s size=%s" % [str(node.get_path()), node.get_class(), node.get_combined_minimum_size(), node.size])
	for child in node.get_children(): report_layout(child, depth + 1)


func _run() -> void:
	root.size = Vector2i(1152, 648)
	var initial_children = root.get_child_count()
	studio = Studio.new()
	root.add_child(studio)
	studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await settle()
	print("UI_LAYOUT viewport=%s minimum=%s actual=%s timeline=%s" % [root.size, studio.get_combined_minimum_size(), studio.size, studio.timeline.get_global_rect()])
	if OS.get_cmdline_user_args().has("--layout"): report_layout(studio)
	check(studio.built and studio.controller.journal != null, "Full Studio constructs its actual controller and journal")
	check(studio.asset_list.item_count == 5 and studio.clip_id == "clip:walk", "Default library populates five selectable animation assets")
	check(studio.preview._joints.size() == 17 and studio.preview._limbs.size() == 16, "Pose viewer creates the actual articulated 17-bone mannequin")
	check(studio.tabs.get_tab_count() == 5, "All five native authoring/review tabs construct")
	check(not is_instance_valid(studio.controller.bridge), "MCP remains off until the user toggles it")
	# Enlarge only the test viewport so all controls can be laid out for input tests.
	root.size = Vector2i(2200, 1500)
	studio.size = Vector2(2200, 1500)
	await settle()
	studio.timeline.key_moved.connect(func(_track, _key, _frame, _value): moved_signals += 1)
	studio.timeline.gesture_ended.connect(func(cancelled):
		if cancelled: cancelled_signals += 1)
	check(studio.timeline._hit_keys.size() == 5, "Real timeline draw exposes five default curve-key hit targets")

	# Regression: a selected key must not immediately be cleared by frame_selected.
	var start = hit("key_15")
	pointer(start, true)
	check(studio.key_id == "key_15" and studio.frame == 15 and studio.fields.frame.value == 15, "Native key pointer press retains key identity and fills the inspector")
	check(studio.controller.busy and studio.controller.journal.gesture_owner == "timeline", "Pointer press acquires and exposes the shared timeline gesture lock")
	pointer(start, false)
	check(not studio.controller.busy and studio.controller.journal.gesture_owner == "" and studio.controller.journal.entries.size() == 1, "Click without movement releases lock without adding a commit")

	# Many transient motion events must create exactly one semantic/native undo action.
	var entries = studio.controller.journal.entries.size()
	var revision = studio.controller.journal.revision
	var undo_count = studio.controller.history_undo().get_history_count()
	pointer(start, true)
	motion(Vector2(studio.timeline._to_x(18), start.y))
	motion(Vector2(studio.timeline._to_x(20), start.y))
	check(key_data("key_15").frame == 15 and studio.controller.journal.revision == revision, "Drag preview does not mutate the authoring document or revision")
	var blocked = studio.controller.apply([{"op":"set_parameters", "values":{"speed":9}}], "Blocked agent", "agent")
	check(not blocked.ok and blocked.error.code == "GESTURE_BUSY", "Agent write is rejected while the native timeline is dragging")
	pointer(Vector2(studio.timeline._to_x(20), start.y), false)
	check(key_data("key_15").frame == 20 and is_zero_approx(float(key_data("key_15").value)), "Release applies the dragged key through the real controller")
	check(studio.controller.journal.entries.size() == entries + 1 and moved_signals == 1, "Drag release emits one move and creates one journal commit")
	check(studio.controller.history_undo().get_history_count() == undo_count + 1, "Drag records exactly one native UndoRedo action")
	await settle()
	press("Undo")
	check(key_data("key_15").frame == 15, "Native Undo button restores original key frame")
	press("Redo")
	check(key_data("key_15").frame == 20, "Native Redo button restores moved key frame")
	await settle()

	# Timeline delete binds to the selected channel and native history restores it.
	keyboard(KEY_DELETE)
	check(key_data("key_15").is_empty() and studio.key_id == "", "Delete key input removes the selected asset key and clears selection")
	studio.controller.undo()
	check(key_data("key_15").frame == 20, "Undo restores the exact deleted key identity and frame")
	await settle()
	start = hit("key_15")
	entries = studio.controller.journal.entries.size()
	pointer(start, true)
	motion(Vector2(studio.timeline._to_x(23), start.y))
	keyboard(KEY_ESCAPE)
	pointer(Vector2(studio.timeline._to_x(23), start.y), false)
	check(not studio.controller.busy and studio.controller.journal.gesture_owner == "" and studio.timeline._drag.is_empty() and cancelled_signals == 1, "Escape cancels transient native drag and unlocks authoring")
	check(key_data("key_15").frame == 20 and studio.controller.journal.entries.size() == entries, "Escape followed by pointer release does not create a phantom edit")
	await settle()
	# Native editor history can execute independently of this addon's Undo button.
	start = hit("key_15")
	pointer(start, true)
	motion(Vector2(studio.timeline._to_x(24), start.y))
	studio.controller.history_undo().undo()
	check(not studio.controller.busy and studio.controller.journal.gesture_owner == "" and studio.timeline._drag.is_empty(), "Direct native Undo cancels the actual UI gesture before navigation")
	pointer(Vector2(studio.timeline._to_x(24), start.y), false)
	check(key_data("key_15").frame == 15 and studio.controller.journal.entries.size() == entries, "Releasing after external Undo cannot commit stale drag data")
	studio.controller.history_undo().redo()
	await settle()

	# Actual inspector controls batch move + value/interpolation in one transaction.
	start = hit("key_15")
	pointer(start, true)
	pointer(start, false)
	studio.fields.frame.value = 22
	studio.fields.value.value = 17.5
	studio.fields.interpolation.select(0)
	studio.fields.in_tangent.value = 0.3
	studio.fields.out_tangent.value = -0.4
	entries = studio.controller.journal.entries.size()
	var undo_index = studio.controller.history_undo().get_current_action()
	press("키 적용", studio.inspector)
	var edited = key_data("key_15")
	check(edited.frame == 22 and is_equal_approx(float(edited.value), 17.5) and edited.interpolation == "linear", "Inspector applies frame, value and interpolation to the selected key")
	check(is_equal_approx(float(edited.inTangent), 0.3) and is_equal_approx(float(edited.outTangent), -0.4), "Inspector serializes both editable tangents")
	check(studio._track().keys.size() == 5 and studio.controller.journal.entries.size() == entries + 1, "Inspector move+set preserves identity with no duplicate key or extra commit")
	check(studio.controller.history_undo().get_current_action() == undo_index + 1, "Inspector compound edit occupies exactly one native undo action")
	studio.controller.undo()
	check(key_data("key_15").frame == 20 and is_zero_approx(float(key_data("key_15").value)), "One Undo restores both inspector frame and value")
	studio.controller.redo()
	await settle()
	keyboard(KEY_RIGHT, true)
	check(key_data("key_15").frame == 23, "Keyboard Alt+Right uses the same controller key-move binding")
	studio.controller.undo()

	# New clip dialog and ItemList selection exercise the asset authoring UI.
	var clip_count = studio._doc().animationLibrary.clips.size()
	press("새 클립")
	studio.new_name.text = "UI Integration Clip"
	studio.new_dialog.confirmed.emit()
	studio.new_dialog.hide()
	var created_id = studio.clip_id
	check(studio._doc().animationLibrary.clips.size() == clip_count + 1 and created_id.begins_with("clip:native_"), "New clip dialog commits and selects a real animation asset")
	check(studio._clip().name == "UI Integration Clip" and studio._clip().tracks.is_empty(), "New asset uses the requested name and starts with no animation keys")
	select_asset("clip:walk")
	check(studio.clip_id == "clip:walk" and studio.frame == 0 and studio.key_id == "", "Asset ItemList signal changes editor context and resets transient selection")
	select_asset(created_id)
	studio.fields.frame.value = 10
	studio.fields.value.value = 12.5
	press("키 적용", studio.inspector)
	check(studio._track().keys.size() == 1 and studio._track().keys[0].frame == 10, "Inspector authors the first channel/key on a newly created asset")
	select_asset("clip:walk")
	await settle()

	# GraphEdit signals update the same document, validate ports and record history.
	studio.tabs.current_tab = 1
	var edge_count = studio._doc().edges.size()
	studio.graph.disconnection_request.emit(&"walk", 0, &"locomotion", 1)
	check(studio._doc().edges.size() == edge_count - 1, "GraphEdit disconnect signal removes the selected edge")
	studio.graph.connection_request.emit(&"walk", 0, &"locomotion", 1)
	check(studio._doc().edges.size() == edge_count and studio.graph.is_node_connected(&"walk", 0, &"locomotion", 1), "GraphEdit reconnect persists and redraws the semantic pose edge")
	entries = studio.controller.journal.entries.size()
	studio.graph.connection_request.emit(&"walk", 0, &"locomotion", 3)
	check(studio.controller.journal.entries.size() == entries and studio._doc().edges.size() == edge_count, "Graph validation rejects Pose-to-Float connection without changing history")
	var walk_node = studio.graph.get_node("walk")
	var before_offset = walk_node.position_offset
	studio.graph.begin_node_move.emit()
	check(studio.controller.busy and studio.controller.journal.gesture_owner == "network", "GraphEdit movement exposes its shared gesture owner to agents")
	walk_node.position_offset += Vector2(45, 22)
	studio.graph.end_node_move.emit()
	var moved_node = studio._doc().nodes.filter(func(node): return node.id == "walk")[0]
	check(not studio.controller.busy and studio.controller.journal.gesture_owner == "" and moved_node.x == before_offset.x + 45 and moved_node.y == before_offset.y + 22, "GraphEdit end movement commits actual node coordinates and releases lock")
	studio.controller.undo()
	check(studio.graph.get_node("walk").position_offset == before_offset, "Undo redraws graph node at original coordinates")
	var node_count = studio._doc().nodes.size()
	press("+ Blend")
	check(studio._doc().nodes.size() == node_count + 1, "Network add button creates a journaled native GraphNode")

	# Load original v4 review session through the actual FileDialog callback.
	studio.file_task = "load"
	studio.file_dialog.file_selected.emit("res://samples/Web_v4_Review_Session.json")
	hide_dialogs()
	await settle()
	var loaded = studio.controller.journal
	check(loaded.review_id == "c002" and loaded.cursor_id == "c008", "Session UI loads the archived review point separately from its live head")
	check(studio.context.text.begins_with("REVIEW") and studio.timeline._read_only, "Loaded review propagates read-only state to context and native timeline")
	check(find_button(studio.inspector, "키 적용").disabled and studio.undo_button.disabled and studio.redo_button.disabled, "Review disables inspector authoring and native history buttons")
	check(studio._doc() == loaded.entry("c002").snapshot, "UI displays the selected historic snapshot, not the live head")
	var original_live = loaded.document.duplicate(true)
	entries = loaded.entries.size()
	select_branch("b000")
	check(studio.replay_ids.has("c003") and not studio.replay_ids.has("c004"), "Branch picker displays its own ancestry without mixing sibling histories")
	select_history("c003")
	check(loaded.review_id == "c003" and studio.history_branch_id == "b000" and studio.replay_ids.has("c003") and not studio.replay_ids.has("c004"), "Review selection preserves the browsed branch instead of jumping to the live branch")
	select_branch("b001")
	select_history("c004")
	check(loaded.review_id == "c004" and studio.selected_history_id == "c004", "History ItemList selects a precise review snapshot")
	keyboard(KEY_DELETE)
	check(loaded.document == original_live and loaded.entries.size() == entries, "Read-only timeline input cannot mutate the loaded live document")
	studio.tabs.current_tab = 3
	press("Replay")
	var replay_start = loaded.review_id
	studio._process(1.2)
	check(loaded.review_id != replay_start and loaded.entries.size() == entries and loaded.document == original_live, "Replay advances review cursor while preserving authoring state and history")
	press("Live")
	check(loaded.review_id == "" and not studio.replaying and not studio.timeline._read_only, "Live button exits replay and restores authoring state")
	select_history("c002")
	var old_branch = loaded.branch_id
	var reviewed_document = studio._doc().duplicate(true)
	var branch_count = loaded.branches.size()
	undo_count = studio.controller.history_undo().get_history_count()
	press("Fork")
	check(loaded.branch_id != old_branch and loaded.review_id == "" and loaded.document == reviewed_document, "Fork button creates an editable branch from the selected intermediate snapshot")
	check(loaded.entries.size() == entries and loaded.branches.size() == branch_count + 1 and studio.controller.history_undo().get_history_count() == undo_count + 1, "Fork adds one branch and one native undo action without fabricating a document edit")
	check(not find_button(studio.inspector, "키 적용").disabled, "Fork re-enables native authoring controls")

	# Change a reviewed operation through its JSON editor, preserving the old path.
	select_history("c002")
	studio.edit_commands.text = JSON.stringify([{"op":"set_parameters", "values":{"speed":1.25}}])
	entries = loaded.entries.size()
	press("수정안 검사")
	check(loaded.entries.size() == entries and JSON.parse_string(studio.diff_text.text).ok, "Review edit preview validates without changing the journal")
	old_branch = loaded.branch_id
	press("이 단계 교체 · 새 분기")
	var replacement = studio.controller.journal
	check(replacement != loaded and replacement.branch_id != old_branch and replacement.review_id == "" and is_equal_approx(float(replacement.document.defaultParameters.speed), 1.25), "Replacing a reviewed step atomically activates a new branch with the edited operation")
	check(loaded.entry("c002").snapshot == reviewed_document, "Edited review branch preserves the original historical snapshot")
	press("Undo")
	check(studio.controller.journal == loaded and loaded.review_id == "c002" and studio.timeline._read_only, "One native Undo restores the reviewed journal and read-only UI after step replacement")

	# All viewport meshes, dialogs, controller and undo callables must die with UI.
	var studio_ref = weakref(studio)
	var controller_ref = weakref(studio.controller)
	var preview_ref = weakref(studio.preview)
	studio.queue_free()
	studio = null
	await settle()
	check(studio_ref.get_ref() == null and controller_ref.get_ref() == null and preview_ref.get_ref() == null, "Closing the complete UI frees Studio, controller and SubViewport owner")
	check(root.get_child_count() == initial_children, "UI teardown leaves no detached root windows or nodes")
	print("UI RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
