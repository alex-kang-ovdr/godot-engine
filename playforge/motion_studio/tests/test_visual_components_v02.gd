extends SceneTree
## Real native component regression suite. No mock timeline or pose renderer.
## godot --headless --path . --script res://tests/test_visual_components_v02.gd
## Optional visual fixture: -- --capture=/absolute/path/components.png (display required).
const Timeline = preload("res://addons/playforge_motion/ui/motion_timeline.gd")
const Preview = preload("res://addons/playforge_motion/ui/motion_preview.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
var passed := 0
var failed := 0
var timeline
var preview
var moves: Array = []
var selections: Array = []
var ended: Array = []
var zoom_events: Array = []

func _initialize() -> void:
	create_timer(45).timeout.connect(func(): push_error("Component test timeout"); quit(2))
	call_deferred("run")

func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)

func settle() -> void:
	await process_frame
	await process_frame

func mouse(control, at: Vector2, button: int, pressed: bool, shift: bool = false) -> void:
	var event = InputEventMouseButton.new()
	event.position = at
	event.button_index = button
	event.pressed = pressed
	event.shift_pressed = shift
	control._gui_input(event)

func motion(control, at: Vector2, relative: Vector2 = Vector2.ZERO) -> void:
	var event = InputEventMouseMotion.new()
	event.position = at
	event.relative = relative
	event.shift_pressed = true
	control._gui_input(event)

func key(code: int) -> void:
	var event = InputEventKey.new()
	event.keycode = code
	event.pressed = true
	timeline._gui_input(event)

func hit(id: String) -> Vector2:
	for target in timeline._hit_keys:
		if target.key_id == id: return target.position
	check(false, "Visible key hit target " + id)
	return Vector2(-100, -100)

func run() -> void:
	root.size = Vector2i(1080, 760)
	var document = JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
	var original = document.duplicate(true)
	var clip = document.animationLibrary.clips["clip:walk"]
	preview = Preview.new()
	root.add_child(preview)
	preview.size = Vector2(1080, 490)
	timeline = Timeline.new()
	root.add_child(timeline)
	timeline.position = Vector2(0, 500)
	timeline.size = Vector2(1080, 250)
	timeline.set_content(clip, "UpperLeg_L.rotation.x", 15)
	timeline.key_moved.connect(func(track, id, frame, value): moves.append([track, id, frame, value]))
	timeline.key_selected.connect(func(track, id): selections.append([track, id]))
	timeline.gesture_ended.connect(func(cancelled): ended.append(cancelled))
	timeline.zoom_changed.connect(func(zoom, start, end): zoom_events.append([zoom, start, end]))
	var pose = Model.sample_pose(document, "clip:walk", 15)
	var reference = Model.sample_pose(document, "clip:walk", 30)
	preview.set_hud_metadata({"clip_name":"Walk_Fwd", "frame":15, "fps":30, "mode":"AUTHOR", "comparison_label":"REFERENCE · FRAME 30"})
	preview.show_pose(pose.skeleton, pose.world, "UpperLeg_L", reference.world)
	await settle()
	check(preview.custom_minimum_size == Vector2(240, 180) and timeline.custom_minimum_size == Vector2(360, 128), "Compact minimum sizes allow editor workspace resizing")
	check(preview._joints.size() == 17 and preview._limbs.size() == 16 and preview._volumes.size() == 8, "Native mannequin keeps 17 selectable joints and adds eight body volumes")
	check(not preview._limbs.Hips.visible and preview._limbs.LowerLeg_L.visible, "Rig root connector is hidden while anatomical limbs remain visible")
	check(preview._ghost.visible and preview._ghost_volumes.size() == preview._volumes.size(), "Reference pose uses matching body volumes and is visible")
	check(preview._joints.LowerLeg_L.position.is_equal_approx(pose.world.LowerLeg_L.origin), "Visible joint positions follow actual canonical FK sample")
	var endpoints_match := true
	var positive_basis := true
	for bone in pose.skeleton.bones:
		if not preview._limbs.has(bone.id) or not preview._limbs[bone.id].visible: continue
		var limb: MeshInstance3D = preview._limbs[bone.id]
		var upper: Vector3 = limb.transform * Vector3(0, 0.5, 0)
		var lower: Vector3 = limb.transform * Vector3(0, -0.5, 0)
		endpoints_match = endpoints_match and upper.distance_to(pose.world[bone.id].origin) < 0.00001 and lower.distance_to(pose.world[bone.parentId].origin) < 0.00001
		positive_basis = positive_basis and limb.basis.determinant() > 0.0
	check(endpoints_match, "Every rotated capsule endpoint exactly matches sampled FK joints")
	check(positive_basis, "All visible limb bases preserve positive nondegenerate scale")
	check(preview._ghost_joints.LowerLeg_L.position.is_equal_approx(reference.world.LowerLeg_L.origin), "Reference joint positions follow independent sampled transforms")
	check(preview._shadows.size() == 3 and preview._overlay.mouse_filter == Control.MOUSE_FILTER_IGNORE, "Contact shadow geometry and nonblocking HUD initialize")
	preview.set_show_skeleton(true)
	preview.set_show_hud(false)
	check(preview._show_skeleton and not preview._show_hud and preview._joints.Root.visible, "Skeleton and HUD visibility are independent controls")
	preview.set_show_hud(true)
	preview.set_show_skeleton(false)
	var selected: Array = []
	preview.bone_selected.connect(func(id): selected.append(id))
	preview.set_front_view(true)
	await settle()
	mouse(preview, preview._project(pose.world.Head.origin), MOUSE_BUTTON_LEFT, true)
	check(selected.size() == 1 and selected[0] == "Head", "Native viewport click selects the projected FK head joint")
	var old_distance: float = preview._distance
	mouse(preview, Vector2(500, 200), MOUSE_BUTTON_WHEEL_UP, true)
	check(preview._distance < old_distance, "Preview wheel changes actual camera distance")
	var old_yaw: float = preview._yaw
	mouse(preview, Vector2(500, 200), MOUSE_BUTTON_RIGHT, true)
	motion(preview, Vector2(540, 220), Vector2(40, 20))
	mouse(preview, Vector2(540, 220), MOUSE_BUTTON_RIGHT, false)
	check(preview._yaw != old_yaw and not preview._front_view and not preview._orbiting, "Right drag orbits and exits fixed front view")
	check(timeline._hit_keys.size() == 5 and timeline.get_visible_range() == Vector2(0, 60), "Initial timeline displays the complete clip")
	timeline.set_zoom(2, 15)
	await settle()
	check(timeline.get_zoom() == 2 and timeline.get_visible_range().is_equal_approx(Vector2(7.5, 37.5)), "Zoom preserves the chosen frame at its original screen fraction")
	check(timeline._to_frame(timeline._to_x(20)) == 20, "Zoomed frame/pixel mapping remains invertible")
	timeline.set_view_start(12)
	await settle()
	check(timeline.get_visible_range() == Vector2(12, 42) and timeline._hit_keys.size() == 2, "Panning clips hit targets to the visible frame interval")
	var start: Vector2 = hit("key_15")
	mouse(timeline, start, MOUSE_BUTTON_LEFT, true)
	motion(timeline, Vector2(timeline._to_x(18), start.y))
	timeline.set_zoom(8)
	timeline.set_view_start(0)
	mouse(timeline, start, MOUSE_BUTTON_WHEEL_UP, true)
	check(timeline.get_zoom() == 2 and timeline.get_visible_range() == Vector2(12, 42), "Viewport zoom/pan freezes throughout a key-edit gesture")
	check(document == original and moves.is_empty(), "Zoomed drag preview does not mutate source clip or emit a commit")
	mouse(timeline, Vector2(timeline._to_x(18), start.y), MOUSE_BUTTON_LEFT, false)
	check(moves.size() == 1 and moves[0][1] == "key_15" and moves[0][2] == 18 and is_zero_approx(moves[0][3]), "Zoomed release emits exactly one correct frame/value edit")
	check(ended == [false] and selections.size() == 1, "Selection and completed gesture signals preserve their existing contract")
	await settle()
	start = hit("key_15")
	mouse(timeline, start, MOUSE_BUTTON_LEFT, true)
	motion(timeline, Vector2(timeline._to_x(30), start.y))
	check(timeline.get_drag_diagnostic() == "FRAME OCCUPIED", "Coincident key destination is diagnosed during transient drag")
	key(KEY_ESCAPE)
	mouse(timeline, start, MOUSE_BUTTON_LEFT, false)
	check(moves.size() == 1 and ended == [false, true] and timeline._drag.is_empty(), "Escape at zoomed scale cancels without a phantom release commit")
	var middle: Vector2 = timeline._graph.get_center()
	mouse(timeline, middle, MOUSE_BUTTON_MIDDLE, true)
	motion(timeline, middle + Vector2(-100, 0))
	check(timeline.get_visible_range().x > 12, "Middle drag pans the visible range without editing keys")
	key(KEY_ESCAPE)
	check(timeline.get_visible_range().x == 12 and timeline._pan.is_empty(), "Escape restores the original pan viewport")
	mouse(timeline, middle, MOUSE_BUTTON_WHEEL_DOWN, true, true)
	check(timeline.get_visible_range().x > 12, "Shift wheel pans horizontally")
	var previous_zoom: float = timeline.get_zoom()
	mouse(timeline, middle, MOUSE_BUTTON_WHEEL_UP, true)
	check(timeline.get_zoom() > previous_zoom, "Plain wheel zooms around the pointer")
	timeline.set_frame(59)
	check(timeline.get_visible_range().y == 60 and timeline.get_visible_range().x < 59, "Playback or scrub auto-pans to keep an offscreen frame visible")
	timeline.zoom_to_fit()
	timeline.set_read_only(true)
	await settle()
	start = hit("key_15")
	mouse(timeline, start, MOUSE_BUTTON_LEFT, true)
	motion(timeline, Vector2(timeline._to_x(19), start.y))
	mouse(timeline, start, MOUSE_BUTTON_LEFT, false)
	key(KEY_DELETE)
	check(moves.size() == 1 and timeline._drag.is_empty(), "Read-only timeline allows inspection and blocks mutation gestures")
	timeline.set_mode("dope")
	timeline.set_zoom(2, 15)
	await settle()
	check(not timeline._hit_keys.is_empty(), "Dope Sheet uses the same zoomed viewport and real visible key targets")
	key(KEY_F)
	check(timeline.get_zoom() == 1 and timeline.get_visible_range() == Vector2(0, 60), "F / zoom-to-fit restores full clip range")
	check(not zoom_events.is_empty() and document == original, "Viewport navigation emits UI updates without mutating source data")
	timeline.set_mode("curves")
	timeline.set_read_only(false)
	timeline.set_frame(15)
	timeline.set_selected_key("key_15")
	preview.show_pose(pose.skeleton, pose.world, "UpperLeg_L", reference.world)
	await settle()
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--capture="):
			await RenderingServer.frame_post_draw
			var captured: Image = root.get_texture().get_image()
			check(captured.save_png(argument.trim_prefix("--capture=")) == OK, "Rendered fixture screenshot saved")
	preview.show_pose(pose.skeleton, pose.world, "Head")
	check(not preview._ghost.visible and preview._reference_world.is_empty(), "Empty reference clears ghost comparison")
	var preview_ref = weakref(preview)
	var timeline_ref = weakref(timeline)
	preview.queue_free()
	timeline.queue_free()
	preview = null
	timeline = null
	await settle()
	check(preview_ref.get_ref() == null and timeline_ref.get_ref() == null and root.get_child_count() == 0, "Closing components frees native scene, overlay and viewport descendants")
	check(pose.world.size() == 17 and reference.world.size() == 17, "Preview teardown preserves caller-owned pose and comparison dictionaries")
	print("VISUAL COMPONENTS V02 RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
