extends SceneTree
## Atomic key batches, portable clipboard, real timeline hit-map and gestures.
const Keys = preload("res://addons/playforge_motion/core/key_batch.gd")
const Timeline = preload("res://addons/playforge_motion/ui/motion_timeline.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Controller = preload("res://addons/playforge_motion/controller.gd")

var passed = 0
var failed = 0
var timeline
var moves: Array = []
var batches: Array = []
var deletes: Array = []
var ended: Array = []
var clipboard_signals: Array = []


func _initialize() -> void:
	create_timer(45).timeout.connect(func(): push_error("Key batch test timeout"); quit(2))
	call_deferred("run")


func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)


func key_value(id: String, frame: int, value: float, interpolation: String = "linear") -> Dictionary:
	return {"id": id, "frame": frame, "value": value, "interpolation": interpolation, "inTangent": 1.25, "outTangent": -2.5}


func select_keys(ids: Array, track: String = "left") -> Array:
	var result: Array = []
	for id in ids: result.append({"track_id": track, "key_id": str(id)})
	return result


func key_at(clip: Dictionary, track: String, id: String) -> Dictionary:
	for key in clip.tracks[track]["keys"]:
		if key.id == id: return key
	return {}


func mouse(at: Vector2, pressed: bool, ctrl: bool = false, shift: bool = false) -> void:
	var event = InputEventMouseButton.new()
	event.position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	timeline._gui_input(event)


func motion(at: Vector2, shift: bool = true) -> void:
	var event = InputEventMouseMotion.new()
	event.position = at
	event.shift_pressed = shift
	timeline._gui_input(event)


func press(code: int, ctrl: bool = false, alt: bool = false) -> void:
	var event = InputEventKey.new()
	event.keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.alt_pressed = alt
	timeline._gui_input(event)


func hit(track: String, id: String) -> Vector2:
	for target in timeline._hit_keys:
		if target.track_id == track and target.key_id == id: return target.position
	check(false, "Actual hit-map contains " + track + "/" + id)
	return Vector2(-100, -100)


func settle() -> void:
	await process_frame
	await process_frame


func run() -> void:
	var document = JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
	var clip: Dictionary = document.animationLibrary.clips["clip:walk"]
	clip.tracks = {
		"left": {"id": "left", "boneId": "UpperLeg_L", "property": "rotation", "axis": "x", "keys": [key_value("a", 5, 10, "cubic"), key_value("b", 10, 20), key_value("c", 15, 30, "step"), key_value("d", 30, -10)]},
		"right": {"id": "right", "boneId": "UpperLeg_R", "property": "rotation", "axis": "x", "keys": [key_value("a", 5, -10), key_value("b", 10, -20), key_value("c", 15, -30), key_value("d", 30, 10)]}
	}
	var original = clip.duplicate(true)
	var selected = select_keys(["a", "b", "c"])
	var moved = Keys.transform(clip, {"selection": selected, "mode": "move", "frame_offset": 5, "value_offset": 2.0})
	check(moved.ok and key_at(moved.clip, "left", "a").frame == 10 and key_at(moved.clip, "left", "c").frame == 20, "Group move can occupy the former frame of another selected key")
	check(moved.ok and key_at(moved.clip, "left", "a").value == 12 and key_at(moved.clip, "left", "a").inTangent == 1.25 and key_at(moved.clip, "left", "a").interpolation == "cubic", "Move preserves existing IDs, interpolation and tangents")
	check(moved.ok and moved.clip.tracks.right == original.tracks.right and clip == original, "Move result is independent and leaves unselected channels and input unchanged")
	var collision = Keys.transform(clip, {"selection": select_keys(["a", "b"]), "mode": "move", "frame_offset": 5})
	check(not collision.ok and collision.error.code == "KEY_COLLISION" and clip == original, "Unselected destination collision rejects the entire group")
	check(not Keys.transform(clip, {"selection": selected, "mode": "move", "frame_offset": -6}).ok, "A group crossing frame zero is rejected without clamping stored data")
	check(not Keys.transform(clip, {"selection": select_keys(["d"]), "mode": "move", "frame_offset": 31}).ok, "A group crossing the clip end is rejected")
	check(not Keys.transform(clip, {"selection": selected, "mode": "move", "frame_offset": 0.5}).ok and not Keys.transform(clip, {"selection": selected, "mode": "move", "value_offset": INF}).ok, "Fractional frame offsets and nonfinite value offsets are rejected")
	check(not Keys.transform(clip, {"selection": select_keys(["a"]) + select_keys(["a"]), "mode": "move"}).ok and not Keys.transform(clip, {"selection": select_keys(["missing"]), "mode": "delete"}).ok, "Duplicate and missing selected key identities are rejected")
	check(not Keys.transform(clip, {"selection": select_keys(["a"]) + select_keys(["a"], "right"), "mode": "move", "value_offset": 1}).ok, "Numeric value offsets cannot mix channels")
	var duplicate = Keys.transform(clip, {"selection": select_keys(["a", "b"]), "mode": "duplicate", "frame_offset": 1})
	check(duplicate.ok and duplicate.clip.tracks.left["keys"].size() == 6 and duplicate.selection.size() == 2, "Duplicate creates two keys as one atomic operation")
	check(duplicate.ok and key_at(duplicate.clip, "left", "a") == original.tracks.left["keys"][0] and duplicate.selection[0].key_id != "a", "Duplicate leaves original keys intact and assigns new stable IDs")
	check(duplicate.ok and key_at(duplicate.clip, "left", duplicate.selection[0].key_id).inTangent == 1.25, "Duplicated keys preserve tangent values")
	check(not Keys.transform(clip, {"selection": selected, "mode": "duplicate", "frame_offset": 0}).ok, "Duplicate never silently overwrites its source keys")
	var erased = Keys.transform(clip, {"selection": select_keys(["a", "b"]), "mode": "delete"})
	check(erased.ok and erased.clip.tracks.left["keys"].size() == 2 and key_at(erased.clip, "left", "c").frame == 15, "Bulk deletion preserves remaining keys and channel identity")
	var interpolated = Keys.transform(clip, {"selection": select_keys(["a", "b"]), "mode": "interpolation", "interpolation": "step"})
	check(interpolated.ok and key_at(interpolated.clip, "left", "a").interpolation == "step" and key_at(interpolated.clip, "left", "b").outTangent == -2.5, "Interpolation edit changes selected modes and preserves tangents")
	check(not Keys.transform(clip, {"selection": selected, "mode": "interpolation", "interpolation": "unknown"}).ok, "Unknown interpolation is rejected")
	var oversized: Array = []; oversized.resize(1025)
	check(not Keys.transform(clip, {"selection": oversized, "mode": "delete"}).ok, "Batch selection has an explicit 1024-key bound")
	var invalid_source = clip.duplicate(true)
	invalid_source.tracks.left["keys"][0].frame = -1
	check(not Keys.capture(invalid_source, select_keys(["a"])).ok, "Capture rejects keys before the source clip start")
	invalid_source.tracks.left["keys"][0].frame = clip.durationFrames + 1
	check(not Keys.capture(invalid_source, select_keys(["a"])).ok, "Capture rejects keys beyond the source clip end")
	var copied = Keys.capture(clip, select_keys(["a", "c"]))
	check(copied.ok and copied.clipboard.span_frames == 10 and copied.clipboard["keys"][0].offset == 0 and copied.clipboard["keys"][1].offset == 10, "Clipboard captures relative frame spacing and selected channel semantics")
	var target = clip.duplicate(true)
	target.fps = 60
	target.tracks = {"left": target.tracks.right.duplicate(true), "target_channel": target.tracks.left.duplicate(true)}
	target.tracks.left.id = "left"
	target.tracks.target_channel.id = "target_channel"
	target.tracks.target_channel["keys"] = [key_value("existing", 30, 0)]
	var pasted = Keys.paste(target, copied.clipboard, 40)
	check(pasted.ok and pasted.selection[0].track_id == "target_channel" and pasted.clip.tracks.left["keys"].size() == 4, "Paste matches bone/property/axis even when a source track ID names a different target channel")
	check(pasted.ok and pasted.clip.tracks.target_channel["keys"][1].frame == 40 and pasted.clip.tracks.target_channel["keys"][2].frame == 50, "Paste preserves frame offsets across different FPS without implicit retiming")
	check(pasted.ok and pasted.clip.tracks.target_channel["keys"][1].interpolation == "cubic" and pasted.clip.tracks.target_channel["keys"][1].outTangent == -2.5, "Clipboard paste preserves interpolation and tangents")
	var empty_target = target.duplicate(true); empty_target.tracks.erase("target_channel")
	var new_channel = Keys.paste(empty_target, copied.clipboard, 40)
	check(new_channel.ok and new_channel.clip.tracks.size() == 2 and new_channel.selection[0].track_id != "left", "Paste creates a distinct semantic channel without overwriting a colliding source ID")
	check(not Keys.paste(clip, copied.clipboard, 5).ok and not Keys.paste(clip, copied.clipboard, 55).ok, "Paste rejects occupied destinations and out-of-range spans atomically")
	check(not Keys.paste(target, copied.clipboard, 20).ok and target.tracks.target_channel["keys"].size() == 1, "A later paste collision discards earlier prepared keys atomically")
	var bad = copied.clipboard.duplicate(true); bad["keys"][0].in_tangent = NAN
	check(not Keys.paste(clip, bad, 40).ok, "Clipboard rejects nonfinite tangent values")
	bad = copied.clipboard.duplicate(true); bad["keys"][0].offset = -1
	check(not Keys.paste(clip, bad, 40).ok, "Clipboard rejects negative source-relative frames")
	bad = copied.clipboard.duplicate(true); bad["keys"][0].offset = 0.5
	check(not Keys.paste(clip, bad, 40).ok, "Clipboard rejects fractional source-relative frames")
	bad = copied.clipboard.duplicate(true); bad["keys"][1].offset = 0
	check(not Keys.paste(clip, bad, 40).ok, "Clipboard rejects overlapping source channel/frame identities")
	bad = copied.clipboard.duplicate(true); bad["keys"][0].extra = true
	check(not Keys.paste(clip, bad, 40).ok, "Clipboard rejects unknown per-key fields")
	check(clip == original and target.tracks.target_channel["keys"].size() == 1, "All clipboard operations preserve input clips and captured data")

	root.size = Vector2i(1080, 400)
	timeline = Timeline.new()
	root.add_child(timeline)
	timeline.size = Vector2(1080, 300)
	timeline.set_content(clip, "left", 5)
	timeline.key_moved.connect(func(track, id, at, value): moves.append([track, id, at, value]))
	timeline.keys_transform_requested.connect(func(items, frames, values, duplicate_keys): batches.append([items, frames, values, duplicate_keys]))
	timeline.keys_delete_requested.connect(func(items): deletes.append(items))
	timeline.gesture_ended.connect(func(cancelled): ended.append(cancelled))
	timeline.copy_requested.connect(func(): clipboard_signals.append("copy"))
	timeline.paste_requested.connect(func(): clipboard_signals.append("paste"))
	await settle()
	var a = hit("left", "a")
	var b = hit("left", "b")
	mouse(a, true); mouse(a, false)
	mouse(b, true, true); mouse(b, false, true)
	check(timeline.get_selected_keys() == select_keys(["a", "b"]) and moves.is_empty() and batches.is_empty(), "Ctrl-click adds a key without committing an edit")
	mouse(b, true, true); mouse(b, false, true)
	check(timeline.get_selected_keys() == select_keys(["a"]), "Ctrl-click toggles a selected key off")
	mouse(a, true); mouse(a, false)
	mouse(hit("left", "c"), true, false, true); mouse(hit("left", "c"), false, false, true)
	check(timeline.get_selected_keys() == select_keys(["a", "b", "c"]), "Shift-click selects the complete key interval from its anchor")
	timeline.set_content(clip, "left", 15)
	timeline.set_selected_key("c")
	check(timeline.get_selected_keys().size() == 3, "Same-channel refresh and active-key setter preserve valid multi-selection")
	await settle()
	a = hit("left", "a")
	var previous_ended = ended.size()
	mouse(a, true)
	motion(Vector2(timeline._to_x(10), a.y))
	check(timeline.get_drag_diagnostic() == "RELEASE TO APPLY" and batches.is_empty() and clip == original, "Group drag previews selected-source destinations without mutating the clip")
	mouse(Vector2(timeline._to_x(10), a.y), false)
	check(batches.size() == 1 and batches[0][0].size() == 3 and batches[0][1] == 5 and is_zero_approx(batches[0][2]) and moves.is_empty(), "Group release emits exactly one batch transform and no legacy single-key edit")
	check(ended.size() == previous_ended + 1 and ended[-1] == false, "Group release closes one gesture before the semantic batch")
	timeline.set_selected_keys(select_keys(["a", "b"]))
	await settle(); a = hit("left", "a")
	mouse(a, true); motion(Vector2(timeline._to_x(10), a.y))
	check(timeline.get_drag_diagnostic() == "FRAME OCCUPIED", "Group drag diagnoses collisions with unselected keys")
	mouse(Vector2(timeline._to_x(10), a.y), false)
	check(batches.size() == 1 and ended[-1] == true and clip == original, "Invalid group release cancels without an authoring command")
	timeline.set_selected_keys(select_keys(["a", "b", "c"]))
	await settle(); a = hit("left", "a")
	mouse(a, true); motion(Vector2(timeline._to_x(7), a.y)); press(KEY_ESCAPE); mouse(a, false)
	check(batches.size() == 1 and timeline._drag.is_empty() and timeline.get_selected_keys().size() == 3, "Escape cancels group preview and preserves selection without a phantom release")
	mouse(a, true); motion(Vector2(timeline._to_x(7), a.y - 10), false)
	check(not is_zero_approx(timeline._drag.value_offset), "Same-channel group preview supports relative value translation")
	motion(Vector2(timeline._to_x(7), a.y - 10), true)
	check(is_zero_approx(timeline._drag.value_offset), "Pressing Shift during a drag restores the original group values")
	timeline.cancel_gesture(); mouse(a, false)
	mouse(a, true); motion(Vector2(timeline._to_x(7), a.y)); timeline.cancel_gesture(); mouse(a, false)
	check(batches.size() == 1 and ended[-1] == true, "Native controller cancellation blocks a late group pointer release")
	press(KEY_C, true); press(KEY_V, true); press(KEY_D, true)
	check(clipboard_signals == ["copy", "paste"] and batches.size() == 2 and batches[-1][1] == 11 and batches[-1][3], "Timeline keyboard copy/paste and duplicate request semantic operations")
	press(KEY_DELETE)
	check(deletes.size() == 1 and deletes[0].size() == 3, "Delete emits one selection-wide deletion request")
	timeline.set_read_only(true)
	press(KEY_DELETE); press(KEY_V, true); press(KEY_D, true)
	check(deletes.size() == 1 and clipboard_signals.size() == 2 and batches.size() == 2, "Read-only review blocks bulk delete/paste/duplicate")
	timeline.set_read_only(false)
	timeline.set_mode("dope")
	await settle()
	timeline.set_selected_keys(select_keys(["a"], "left") + select_keys(["a"], "right"))
	timeline.set_content(clip, "left", 5)
	check(timeline.get_selected_keys().size() == 2 and timeline._track_id == "left", "Programmatic cross-channel selection retains the active channel across refresh")
	await settle(); a = hit("left", "a")
	mouse(a, true); motion(Vector2(timeline._to_x(7), a.y + 22), false); mouse(Vector2(timeline._to_x(7), a.y + 22), false)
	check(batches.size() == 3 and batches[-1][0].size() == 2 and batches[-1][1] == 2 and is_zero_approx(batches[-1][2]), "Dope Sheet moves keys across channels in time only")
	timeline.select_all_keys()
	check(timeline.get_selected_keys().size() == 8 and timeline._track_id == "left" and timeline._selected_key == "a", "Dope Sheet Select All covers visible channel rows and retains the active key")
	timeline.set_content(clip, "left", 5)
	timeline.set_mode("curves")
	timeline.set_selected_keys(select_keys(["a"]))
	await settle(); a = hit("left", "a")
	mouse(a, true); motion(Vector2(timeline._to_x(6), a.y)); mouse(Vector2(timeline._to_x(6), a.y), false)
	check(moves.size() == 1 and moves[0][1] == "a" and moves[0][2] == 6, "Single-key dragging preserves the legacy signal contract")
	timeline.queue_free()
	await settle()
	check(clip == original and root.get_child_count() == 0, "Timeline teardown preserves caller-owned key data")

	# Exercise the same command/Undo boundary used by UI and MCP after integration.
	var controller = Controller.new()
	root.add_child(controller)
	controller.configure()
	check(controller.journal.configure(document).ok, "Controller accepts the validated multi-channel editing fixture")
	var command = {"op": "asset_transform_keys", "clip_id": "clip:walk", "mode": "move", "selection": selected, "frame_offset": 5}
	var applied = controller.apply([command], "Batch keys test")
	check(applied.ok and controller.journal.revision == 1 and key_at(controller.journal.document.animationLibrary.clips["clip:walk"], "left", "a").frame == 10, "Batch helper integrates as one real Controller authoring transaction")
	controller.undo()
	check(controller.journal.document.animationLibrary.clips["clip:walk"] == original, "One native Undo restores all group keys together")
	controller.redo()
	check(key_at(controller.journal.document.animationLibrary.clips["clip:walk"], "left", "c").frame == 20, "Native Redo restores the entire group move")
	var before = controller.journal.document.duplicate(true)
	var rejected = controller.apply([{"op": "asset_paste_keys", "clip_id": "clip:walk", "clipboard": copied.clipboard, "frame": 10}], "Collision paste")
	check(not rejected.ok and controller.journal.document == before, "Semantic paste collision rolls back without partial keys")
	controller.queue_free()
	await settle()
	print("KEY BATCH V03 RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
