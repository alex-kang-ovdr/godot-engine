@tool
extends EditorPlugin

const Controller = preload("res://addons/playforge_motion/controller.gd")
var passed = 0
var failed = 0
var cancelled_gestures = 0
var unrelated_value = 0
var controller

func _enter_tree() -> void:
	call_deferred("_run")

func check(value: bool, label: String) -> void:
	if value:
		passed += 1
		print("PASS: " + label)
	else:
		failed += 1
		push_error("FAIL: " + label)

func _set_unrelated(value: int) -> void:
	unrelated_value = value

func _run() -> void:
	# This script runs as an actual enabled EditorPlugin, not a SceneTree test double.
	await get_tree().process_frame
	while EditorInterface.get_resource_filesystem().is_scanning():
		await get_tree().process_frame
	EditorInterface.open_scene_from_path("res://validation_scene.tscn")
	await get_tree().process_frame
	var manager = get_undo_redo()
	controller = Controller.new()
	add_child(controller)
	controller.configure(manager)
	controller.gesture_cancel_requested.connect(func(): cancelled_gestures += 1)
	var observed_history = []
	controller.changed.connect(func(): observed_history.append([controller.can_undo(), controller.can_redo()]))
	var history = controller.history_undo()
	var scene_root = EditorInterface.get_edited_scene_root()
	check(scene_root != null and manager.get_object_history_id(scene_root) != EditorUndoRedoManager.GLOBAL_HISTORY, "Keeps a real scene open in its own history")
	var scene_history = manager.get_history_undo_redo(manager.get_object_history_id(scene_root))
	var scene_version = scene_history.get_version()
	var scene_action_count = scene_history.get_history_count()
	check(manager is EditorUndoRedoManager and history == manager.get_history_undo_redo(EditorUndoRedoManager.GLOBAL_HISTORY), "Uses the actual editor manager and global history")
	check(manager.get_object_history_id(controller.journal) == EditorUndoRedoManager.GLOBAL_HISTORY, "RefCounted journal context resolves to global history")
	var initial = controller.journal.document.duplicate(true)
	var commands = [
		{"op": "asset_set_key", "clip_id": "clip:walk", "bone_id": "UpperLeg_L", "property": "rotation", "axis": "x", "frame": 15, "value": 18},
		{"op": "rename_node", "node_id": "locomotion", "label": "Native editor blend"}
	]
	var count = history.get_history_count()
	var applied = controller.apply(commands, "Mixed native editor transaction")
	check(applied.get("ok", false) and history.get_history_count() == count + 1, "Mixed authoring batch creates one native history action")
	check(observed_history.back() == [true, false], "UI change signal exposes the committed editor action")
	check(scene_history.get_version() == scene_version and scene_history.get_history_count() == scene_action_count, "Motion edit leaves the open scene history and saved version unchanged")
	var edited = controller.journal.document.duplicate(true)
	var commit_id = controller.journal.cursor_id
	check(controller.can_undo() and controller.undo().get("ok", false) and controller.journal.document == initial, "Motion Undo navigates the actual editor history")
	check(observed_history.back() == [false, true], "Native Undo refresh exposes Redo without another interaction")
	check(controller.can_redo() and controller.redo().get("ok", false) and controller.journal.document == edited, "Motion Redo restores the complete native transaction")
	controller.busy = true
	controller.journal.begin_gesture("editor-pointer-drag")
	history.undo()
	check(not controller.busy and controller.journal.gesture_owner == "" and cancelled_gestures == 1, "Native menu Undo synchronously cancels the active gesture")
	check(controller.journal.document == initial and controller.journal.cursor_id == "c000" and history.has_redo(), "Native cursor and journal snapshot remain synchronized")
	history.redo()
	check(controller.journal.document == edited and controller.journal.cursor_id == commit_id, "Native menu Redo restores the cancelled gesture's prior commit")
	controller.review("c000")
	check(not controller.can_undo(), "Read-only review disables the Motion Undo control")
	history.undo()
	check(controller.journal.review_id == "" and controller.journal.document == initial, "Native menu Undo exits review into the correct live snapshot")
	history.redo()
	manager.create_action("Unrelated editor transaction", UndoRedo.MERGE_DISABLE, controller.journal)
	manager.add_do_method(self, "_set_unrelated", 1)
	manager.add_undo_method(self, "_set_unrelated", 0)
	manager.commit_action()
	var unrelated_index = history.get_current_action()
	check(unrelated_value == 1 and not controller.can_undo() and not controller.undo().get("ok", false) and history.get_current_action() == unrelated_index, "Motion Undo preserves the unrelated editor action")
	history.undo()
	check(unrelated_value == 0 and controller.can_undo(), "Native editor can undo its unrelated action normally")
	check(not controller.can_redo() and not controller.redo().get("ok", false), "Motion Redo does not consume the unrelated editor action")
	history.redo()
	var revision = controller.journal.revision
	var exported = controller.export_fbx("clip:walk", "user://native_editor_undo.fbx", {"range": "work", "root_motion": "in_place"})
	check(exported.get("ok", false) and exported.get("receipt_recorded", false) and controller.journal.revision == revision, "FBX export records provenance without an authoring commit")
	var previous_journal = controller.journal
	var previous_artifacts = controller.artifacts.duplicate(true)
	var loaded = controller.load_session("res://samples/Web_v4_Review_Session.json")
	check(loaded.get("ok", false) and controller.journal != previous_journal and controller.artifacts != previous_artifacts, "Session load swaps journal and artifact ledger")
	var loaded_journal = controller.journal
	var loaded_artifacts = controller.artifacts.duplicate(true)
	controller.review("")
	controller.busy = true
	controller.journal.begin_gesture("session-swap-drag")
	history.undo()
	check(controller.journal == previous_journal and controller.artifacts == previous_artifacts and cancelled_gestures == 2 and loaded_journal.gesture_owner == "", "Native Undo cancels gesture and restores the previous session ledger")
	history.redo()
	check(controller.journal == loaded_journal and controller.artifacts == loaded_artifacts, "Native Redo restores the loaded session ledger")
	controller.review("")
	check(history.get_action_name(history.get_current_action() - 1) == "Unrelated editor transaction", "Session load preserves the unrelated native history action")
	# All history in this disposable editor process belongs to this harness.
	manager.clear_history()
	controller.free()
	controller = null
	print("EDITOR UNDO RESULT: %d/%d passed" % [passed, passed + failed])
	get_tree().quit(0 if failed == 0 else 1)
