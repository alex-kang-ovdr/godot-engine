extends SceneTree

const Controller = preload("res://addons/playforge_motion/controller.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
var passed = 0
var failed = 0
var cancelled_gestures = 0

func check(value: bool, label: String) -> void:
	if value:
		passed += 1
		print("PASS: " + label)
	else:
		failed += 1
		push_error("FAIL: " + label)

func _initialize() -> void:
	call_deferred("_run")

func _noop() -> void:
	pass

func _run() -> void:
	var controller = Controller.new()
	root.add_child(controller)
	controller.configure()
	controller.gesture_cancel_requested.connect(func(): cancelled_gestures += 1)
	var observed_history = []
	controller.changed.connect(func(): observed_history.append([controller.can_undo(), controller.can_redo()]))
	var edit = {"op": "asset_set_key", "clip_id": "clip:walk", "bone_id": "UpperLeg_L", "property": "rotation", "axis": "x", "frame": 15, "value": 18}
	var initial = controller.journal.document.duplicate(true)
	check(controller.apply([edit], "Native key edit").ok and controller.can_undo(), "Controller records one UndoRedo action")
	check(observed_history.back() == [true, false], "UI change signal exposes Undo immediately after commit")
	check(controller.undo().ok and controller.journal.document == initial, "Local native Undo restores snapshot")
	check(observed_history.back() == [false, true], "UI change signal exposes Redo immediately after Undo")
	check(controller.can_redo() and controller.redo().ok and controller.journal.document != initial, "Local native Redo restores snapshot")
	check(observed_history.back() == [true, false], "UI change signal exposes Undo immediately after Redo")
	controller.review("c000")
	check(not controller.can_undo() and not controller.apply([edit], "Read only").ok, "Review protects controller authoring and Undo")
	controller.review("")
	controller.busy = true
	check(not controller.apply([edit], "Busy").ok and not controller.review("c000").ok and not controller.can_undo(), "UI gesture busy protects controller operations")
	controller.busy = false
	controller.busy = true
	controller.journal.begin_gesture("native-menu-test")
	controller.history_undo().undo()
	check(not controller.busy and controller.journal.gesture_owner == "" and cancelled_gestures == 1 and controller.journal.document == initial, "Direct native history Undo cancels unfinished gesture before navigation")
	controller.history_undo().redo()
	check(controller.journal.document != initial, "Direct native history Redo remains synchronized after cancellation")
	var revision = controller.journal.revision
	var exported = controller.export_fbx("clip:walk", "user://native_controller_test.fbx", {"range": "work", "root_motion": "in_place"})
	check(exported.ok and exported.get("receipt_recorded", false) and controller.artifacts.size() == 1 and controller.journal.revision == revision, "FBX receipt persists in journal without authoring revision")
	var artifact_id = controller.artifacts[0].id
	check(controller.artifacts[0].sourceRevision == controller.journal.entry("c001").revision, "Receipt records source commit revision")
	check(controller.save_session("user://native_controller_test.json").ok, "Session with ledger saves")
	var saved = JSON.parse_string(FileAccess.get_file_as_string("user://native_controller_test.json"))
	check(saved.artifactEvents[0].id == artifact_id, "Exported session contains active journal ledger")
	var previous_journal = controller.journal
	check(controller.load_session("res://samples/Web_v4_Review_Session.json").ok and controller.journal != previous_journal, "Session load creates new journal instance")
	check(controller.artifacts.size() == 1 and controller.artifacts[0].id != artifact_id, "Loaded session exposes its own ledger")
	controller.review("")
	check(controller.undo().ok and controller.journal == previous_journal and controller.artifacts[0].id == artifact_id, "Undo session swap restores correct artifact ledger")
	check(controller.redo().ok and controller.journal != previous_journal and controller.artifacts[0].id != artifact_id, "Redo session swap restores loaded ledger")
	controller.review("")
	controller.local_undo.create_action("Unrelated application action")
	controller.local_undo.add_do_method(_noop)
	controller.local_undo.add_undo_method(_noop)
	controller.local_undo.commit_action()
	check(not controller.can_undo() and not controller.undo().ok, "Motion Undo button does not consume unrelated action")
	var rig = initial.animationLibrary.skeletons["rig:forge_biped"]
	var float_rig = rig.duplicate(true)
	float_rig.bones[2].translation[1] -= 0.000000002
	check(Model.same_skeleton(rig, float_rig), "Native FBX float rest roundoff accepted")
	float_rig.bones[2].translation[1] += 0.01
	check(not Model.same_skeleton(rig, float_rig), "Materially different rest pose rejected")
	controller.free()
	print("CONTROLLER RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
