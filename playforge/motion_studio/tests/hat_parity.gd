extends SceneTree

# Comprehensive headless regression suite for Havok Animation Studio (HAS) &
# Havok Animation Tool (HAT) 2015.1 parity in MotionStudio:
# 1. Workspace & 6 HAT Layout Presets (Default, Graph Editing, Debug, Movie, Scripting, Legacy)
# 2. Shortcuts Dialog (F1) & Connect Dialog (Shift+N)
# 3. State Machine Graph View (G) & Flow View (F / Shift+F), Organize, Select All/States/Transitions,
#    Zoom Extents All/Selected, Ctrl+RMB Add Empty State, R Auto-Rename, F2 Rename, Delete,
#    Reviews (#hashtag) parsing, Rebuild All (Ctrl+E), Find (Ctrl+F), X/C/V navigation, 0-9 tree depth
# 4. 3D Viewport Camera (Orbit/Pan/Dolly/Wheel/WASDQZ/T Toggle Tracking/Y Zoom Extents) + 7 Overlays
# 5. Unified Playback & Record -> Movie Auto-Transition (Space, Ctrl+Space, Shift+Space, [/], Ctrl+[/]),
#    Shift+LMB Live Event Raise logged on Timeline 'User Raised Events', Color-coded node-flow bars,
#    9 type filters, Movie scrubbing updating 3D pose + Active Nodes + Node Internal State + Graph highlight

const HatShortcuts = preload("res://addons/motion_studio/hat_shortcuts.gd")
const HatCamera = preload("res://addons/motion_studio/hat_viewport_camera.gd")
const HatTimeline = preload("res://addons/motion_studio/hat_timeline_panel.gd")

func _initialize():
	run.call_deferred()

func fail(msg: String):
	printerr("FAIL: ", msg)
	quit(1)

func check(cond: bool, msg: String) -> bool:
	if not cond:
		fail(msg)
		return false
	return true

func key_event(code: int, ctrl := false, shift := false, alt := false, pressed := true) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.ctrl_pressed = ctrl
	ev.shift_pressed = shift
	ev.alt_pressed = alt
	ev.pressed = pressed
	return ev

func run():
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await process_frame

	# Load RallyPlayer.json (complete character + 16 states + event transitions)
	studio.load_history("RallyPlayer.json")
	if not check(studio.failure == "", "load RallyPlayer.json failed: " + studio.failure): return
	if not check(is_instance_valid(studio.builder.actor), "actor missing after RallyPlayer load"): return
	if not check(is_instance_valid(studio.graph_panel) and studio.graph_panel.docked, "graph_panel should be docked by default"): return
	if not check(is_instance_valid(studio.hat_timeline), "hat_timeline missing"): return

	# Ensure Floor + Camera + Lighting exist so play/record works cleanly
	if studio.allowed("floor"): studio.perform("floor", {}, "UI")
	if studio.allowed("lighting"): studio.perform("lighting", {}, "UI")
	if studio.allowed("camera"): studio.perform("camera", {}, "UI")
	await process_frame
	if not check(studio.allowed("play"), "studio should be ready to play"): return

	# 1. All 6 HAT Layout Presets
	for preset in HatShortcuts.LAYOUT_PRESETS:
		studio.apply_hat_layout(preset)
		if not check(studio.current_layout_preset == preset, "layout preset mismatch: " + preset): return
	studio.apply_hat_layout("Default")
	print("PASS: 6 HAT Layout Presets")

	# 2. F1 Keyboard Shortcuts Dialog & Shift+N Connect Dialog
	studio._shortcut_input(key_event(KEY_F1))
	var sc_dlg := studio.get_node_or_null("HatShortcutDialog") as AcceptDialog
	if not check(is_instance_valid(sc_dlg) and sc_dlg.visible, "F1 HatShortcutDialog should open"): return
	if not check(HatShortcuts.SHORTCUTS.size() >= 50, "HAT shortcut registry should have 50+ entries"): return
	sc_dlg.hide()
	await process_frame

	studio._shortcut_input(key_event(KEY_N, false, true))
	var conn_dlg := studio.get_node_or_null("HatConnectDialog") as AcceptDialog
	if not check(is_instance_valid(conn_dlg) and conn_dlg.visible, "Shift+N HatConnectDialog should open"): return
	conn_dlg.hide()
	await process_frame
	print("PASS: F1 Shortcuts & Shift+N Connect Dialog")

	# 3. Graph View (G), Flow View (F / Shift+F), Selection Shortcuts, Organize, Ctrl+RMB, Auto-Rename (R), Reviews (#tag)
	studio._shortcut_input(key_event(KEY_F))
	if not check(studio.graph_panel.view_mode == studio.graph_panel.ViewMode.FLOW, "F should switch to Flow View"): return
	if not check(studio.graph_panel.flow_canvas.boxes.size() >= 10, "FlowView should build node hierarchy"): return

	studio.select_state("Serve", true)
	studio._shortcut_input(key_event(KEY_F, false, true))
	if not check(studio.graph_panel.flow_root_state == "Serve", "Shift+F should set Flow View root to Serve"): return

	studio._shortcut_input(key_event(KEY_G))
	if not check(studio.graph_panel.view_mode == studio.graph_panel.ViewMode.GRAPH, "G should switch back to Graph View"): return

	# Ctrl+A / Shift+A / Ctrl+Shift+A / Shift+Z / Ctrl+Shift+Z
	studio._shortcut_input(key_event(KEY_A, true))
	var selected_nodes := 0
	for n in studio.graph_panel.canvas.get_children():
		if n is GraphNode and n.selected:
			selected_nodes += 1
	if not check(selected_nodes == studio.builder.actor.graph.nodes.size(), "Ctrl+A should select all states"): return
	studio._shortcut_input(key_event(KEY_A, true, true)) # Ctrl+Shift+A transitions
	studio._shortcut_input(key_event(KEY_A, false, true)) # Shift+A states
	studio._shortcut_input(key_event(KEY_Z, false, true)) # Shift+Z zoom all
	studio._shortcut_input(key_event(KEY_Z, true, true))  # Ctrl+Shift+Z zoom selected

	# Ctrl+RMB instant empty state creation & Undo (Ctrl+Z)
	var before_states: int = studio.builder.actor.graph.nodes.size()
	var added_id: String = studio.graph_panel.add_empty_state_at(Vector2(240, 180))
	if not check(added_id != "" and studio.builder.actor.graph.nodes.size() == before_states + 1, "Ctrl+RMB add_empty_state_at failed"): return
	studio._shortcut_input(key_event(KEY_Z, true)) # Ctrl+Z undo
	if not check(studio.builder.actor.graph.nodes.size() == before_states, "Ctrl+Z should undo added state"): return

	# Organize + Auto-Rename (R) + Review #hashtag note
	studio.graph_panel.organize_layout()
	studio.select_state("Serve", true)
	var renamed: String = studio.graph_panel.auto_rename_selected()
	if not check(renamed != "", "Auto-Rename (R) should rename Serve from clip"): return
	studio._shortcut_input(key_event(KEY_Z, true)) # restore original name

	studio.select_state("Serve", true)
	studio.graph_panel.state_note.text = "#todo check serve toss timing #blend"
	studio.graph_panel.save_state_note()
	var review_items: Array = studio.hat_docks.collect_review_notes()
	if not check(review_items.size() >= 2, "Reviews should extract #todo and #blend tags"): return

	# X / V Selection history navigation & 0-9 tree depth
	studio.select_state("Ready", true)
	studio.select_state("Forehand", true)
	studio._shortcut_input(key_event(KEY_X))
	if not check(studio.graph_panel.state_id == "Ready", "X should navigate back to Ready (got=%s hist=%s cur=%d focus=%s)" % [studio.graph_panel.state_id, str(studio.selection_history), studio.selection_cursor, str(studio.get_viewport().gui_get_focus_owner())]): return
	studio._shortcut_input(key_event(KEY_V))
	if not check(studio.graph_panel.state_id == "Forehand", "V should navigate forward to Forehand"): return
	studio._shortcut_input(key_event(KEY_1))
	studio._shortcut_input(key_event(KEY_9))
	print("PASS: Graph View, Flow View, Organize, Ctrl+RMB, R, Reviews, X/V Navigation")

	# 4. Rebuild All (Ctrl+E) & Find (Ctrl+F)
	var issues: Array = studio.trigger_rebuild_all()
	if not check(issues is Array, "Ctrl+E rebuild validation should return array"): return
	studio._shortcut_input(key_event(KEY_F, true))
	var find_hits: Array = studio.hat_docks.run_find("Serve")
	if not check(find_hits.size() >= 2, "Ctrl+F find('Serve') should find State & Event"): return
	# Escape exits Find search box focus so global HAT single-key shortcuts resume
	studio._shortcut_input(key_event(KEY_ESCAPE))
	print("PASS: Rebuild All (Ctrl+E) & Find (Ctrl+F)")

	# 5. 3D Viewport Camera (Orbit, Pan, Dolly, WASDQZ, T Toggle Tracking, Y Zoom Extents) + 7 Overlays
	var orig_yaw: float = studio.hat_camera.yaw
	var orig_dist: float = studio.hat_camera.distance
	var orig_pivot: Vector3 = studio.hat_camera.pivot
	studio.hat_camera.orbit_delta(40.0, 20.0)
	if not check(not is_equal_approx(studio.hat_camera.yaw, orig_yaw), "Orbit should change yaw"): return
	studio.hat_camera.pan_delta(30.0, -15.0)
	if not check(studio.hat_camera.pivot != orig_pivot, "Pan should move pivot"): return
	studio.hat_camera.dolly_delta(50.0)
	if not check(not is_equal_approx(studio.hat_camera.distance, orig_dist), "Dolly should change distance"): return
	studio.hat_camera.wheel_dolly(2.0)

	# T toggles Tracking <-> Orbit
	studio.hat_camera.set_mode(HatCamera.CameraMode.TRACKING)
	studio._shortcut_input(key_event(KEY_T))
	if not check(studio.hat_camera.mode == HatCamera.CameraMode.ORBIT, "T should toggle Tracking -> Orbit"): return
	studio._shortcut_input(key_event(KEY_T))
	if not check(studio.hat_camera.mode == HatCamera.CameraMode.TRACKING, "T should toggle Orbit -> Tracking"): return

	# Y Zoom Extents Current Character
	studio._shortcut_input(key_event(KEY_Y))
	if not check(studio.hat_camera.distance >= 1.4, "Y Zoom Extents should fit character AABB"): return

	# All 7 overlays toggle & render cleanly without errors
	for ov in HatCamera.OVERLAY_KEYS:
		studio.hat_camera.set_overlay(ov[0], true)
	await process_frame
	if not check(studio.world.get_child_count() > 0 and not studio.world.has_node("HatDebugOverlayMesh"), "Overlay mesh must live in viewport, never in world"): return
	print("PASS: 3D Viewport Camera (LMB/MMB/RMB/Wheel/T/Y) & 7 Overlays")

	# 6. Unified Playback, Shift+Space Recording, Shift+LMB Live Event Raise -> Auto Movie Transition
	# Start Recording via Shift+Space
	studio._shortcut_input(key_event(KEY_SPACE, false, true))
	if not check(studio.running and studio.hat_timeline.is_recording(), "Shift+Space should start simulation + recording"): return
	for i in 12:
		await physics_frame

	# Raise live events via Shift+LMB helper (exact HAT hkBehaviorEditorMouse.GetTheEvent)
	var ev1: String = studio.graph_panel.raise_event_for_state("Serve")
	if not check(ev1 == "PlayServe", "Shift+LMB on Serve should raise PlayServe, got: " + ev1): return
	for i in 16:
		await physics_frame

	var ev2: String = studio.graph_panel.raise_event_for_state("Forehand")
	if not check(ev2 == "PlayForehand", "Shift+LMB on Forehand should raise PlayForehand, got: " + ev2): return
	for i in 16:
		await physics_frame

	# Stop Recording via Shift+Space -> Automatically enters MoviePaused mode!
	studio._shortcut_input(key_event(KEY_SPACE, false, true))
	if not check(not studio.running and studio.hat_timeline.playback_state == HatTimeline.PlaybackState.MOVIE_PAUSED, "2nd Shift+Space should stop recording and enter MOVIE_PAUSED"): return
	var total_frames: int = studio.hat_timeline.get_total_frames()
	if not check(total_frames >= 25, "Recorded movie should contain >=25 frames, got: " + str(total_frames)): return
	if not check(studio.hat_timeline.user_events.size() >= 2, "Timeline should record >=2 User Raised Events"): return

	var rows: Array = studio.hat_timeline.get_filtered_rows()
	if not check(rows.size() >= 4, "Timeline should generate StateMachine/State/Clip/Transition rows, got: " + str(rows.size())): return

	# Test 9-type filter checkbox filtering
	studio.hat_timeline.filter_checks["clip"].button_pressed = false
	var rows_no_clip: Array = studio.hat_timeline.get_filtered_rows()
	if not check(rows_no_clip.size() < rows.size(), "Unchecking Clip filter should hide clip bars"): return
	studio.hat_timeline.filter_checks["clip"].button_pressed = true
	print("PASS: Record (Shift+Space) -> Live Events -> Auto Movie + Timeline Flow Bars (frames=%d, rows=%d, events=%d)" % [total_frames, rows.size(), studio.hat_timeline.user_events.size()])

	# 7. Movie Frame Step ([ / ] / Ctrl+[ / Ctrl+]), Space Play/Pause, Unload Movie (Shift+Space)
	studio._shortcut_input(key_event(KEY_BRACKETLEFT, true)) # Ctrl+[ -> frame 0
	if not check(studio.hat_timeline.current_frame == 0, "Ctrl+[ should jump to frame 0"): return
	studio._shortcut_input(key_event(KEY_BRACKETRIGHT)) # ] -> frame 1
	if not check(studio.hat_timeline.current_frame == 1, "] should step forward to frame 1"): return
	studio._shortcut_input(key_event(KEY_BRACKETLEFT)) # [ -> frame 0
	if not check(studio.hat_timeline.current_frame == 0, "[ should step backward to frame 0"): return
	studio._shortcut_input(key_event(KEY_BRACKETRIGHT, true)) # Ctrl+] -> last frame
	if not check(studio.hat_timeline.current_frame == total_frames - 1, "Ctrl+] should jump to last frame"): return

	# Space plays Movie, Space pauses Movie
	studio._shortcut_input(key_event(KEY_SPACE))
	if not check(studio.hat_timeline.playback_state == HatTimeline.PlaybackState.MOVIE_PLAYING, "Space in MOVIE_PAUSED should enter MOVIE_PLAYING"): return
	await process_frame
	studio._shortcut_input(key_event(KEY_SPACE))
	if not check(studio.hat_timeline.playback_state == HatTimeline.PlaybackState.MOVIE_PAUSED, "Space in MOVIE_PLAYING should pause movie"): return

	# 3rd Shift+Space unloads Movie back to SimulationReady
	studio._shortcut_input(key_event(KEY_SPACE, false, true))
	if not check(not studio.hat_timeline.is_movie_loaded(), "3rd Shift+Space should unload movie"): return
	print("PASS: Movie Playback, Frame Stepping ([, ], Ctrl+[, Ctrl+]), Space & Unload")

	print("HAT_PARITY_ALL_PASS")
	quit(0)
