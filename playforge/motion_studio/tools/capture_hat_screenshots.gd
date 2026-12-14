extends SceneTree

# Captures 4 real GPU rendered screenshots (--rendering-driver opengl3) of the
# Havok Animation Studio / Tool (HAS/HAT 2015.1) parity workspace in MotionStudio:
# 1. hat-default-layout.png       - Default layout with 3D Viewer Skeleton/Tripod/BBox overlays + Graph View + Timeline
# 2. hat-flow-view-editing.png    - Graph Editing layout with Flow View (F) + Reviews (#todo/#blend) + Events dock
# 3. hat-movie-timeline-record.png- Movie layout with recorded live-event clip flow bars, yellow cursor, Active Nodes & Internal State
# 4. hat-shortcuts-connect.png    - F1 HAT 2015.1 Keyboard Shortcuts dialog over Debug layout

const HatCamera = preload("res://addons/motion_studio/hat_viewport_camera.gd")
const HatShortcuts = preload("res://addons/motion_studio/hat_shortcuts.gd")

func _initialize():
	run.call_deferred()

func wait_frames(n: int):
	for i in n:
		await process_frame

func save_shot(out_dir: String, filename: String):
	await wait_frames(4)
	var img := root.get_texture().get_image()
	var full_path := out_dir.path_join(filename)
	var err := img.save_png(full_path)
	print("SHOT ", filename, " ", img.get_width(), "x", img.get_height(), " err=", err)

func run():
	var args := OS.get_cmdline_user_args()
	var out_dir := ProjectSettings.globalize_path("res://test-results/RallyOn-Web/evidence")
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)

	root.size = Vector2i(1600, 960)
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await wait_frames(4)

	studio.load_history("RallyPlayer.json")
	if studio.allowed("floor"): studio.perform("floor", {}, "UI")
	if studio.allowed("lighting"): studio.perform("lighting", {}, "UI")
	if studio.allowed("camera"): studio.perform("camera", {}, "UI")
	await wait_frames(4)

	# Add sample #hashtag review notes so Reviews dock is populated
	studio.select_state("Serve", true)
	studio.graph_panel.state_note.text = "#todo 토스 정점 타이밍 보정 #blend"
	studio.graph_panel.save_state_note()
	studio.select_state("Forehand", true)
	studio.graph_panel.state_note.text = "#polish 포핸드 팔로우스루 전환 0.12s"
	studio.graph_panel.save_state_note()

	# Record a real multi-state live clip flow sequence so Timeline has rich color-coded bars & User Raised Events!
	studio.hat_camera.set_overlay("extracted_motion", true)
	studio.hat_timeline.start_recording()
	for i in 14:
		await physics_frame
	studio.graph_panel.raise_event_for_state("Serve")
	for i in 22:
		await physics_frame
	studio.graph_panel.raise_event_for_state("Forehand")
	for i in 20:
		await physics_frame
	studio.graph_panel.raise_event_for_state("Smash")
	for i in 20:
		await physics_frame
	# Stop recording -> automatically enters Movie Paused with recorded bars & poses!
	studio.hat_timeline.toggle_movie_state()
	studio.hat_timeline.scrub_to_frame(38)
	studio.hat_timeline.canvas.zoom_extents(studio.hat_timeline.get_total_frames())
	await wait_frames(4)

	# --- Shot 1: Default HAT Layout + 3D Viewer Overlays (Skeleton + Tripod + BBox + Root Trail) + Graph View + Timeline ---
	studio.apply_hat_layout("Default")
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH)
	studio.graph_panel.zoom_extents_all()
	studio.hat_camera.set_mode(HatCamera.CameraMode.ORBIT)
	studio.hat_camera.yaw = 0.62
	studio.hat_camera.pitch = 0.24
	studio.zoom_extents_character()
	studio.hat_camera.set_overlay("render_skeleton", true)
	studio.hat_camera.set_overlay("world_from_model", true)
	studio.hat_camera.set_overlay("bounding_box", true)
	studio.hat_camera.set_overlay("extracted_motion", true)
	studio.hat_camera.set_overlay("bone_names", false)
	await wait_frames(6)
	await save_shot(out_dir, "hat-default-layout.png")

	# --- Shot 2: Graph Editing Layout + Flow View (F) + Reviews Dock (#hashtag) + Events Dock ---
	studio.apply_hat_layout("Graph Editing")
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.FLOW, "")
	studio.graph_panel.flow_canvas.zoom_extents(false)
	studio.hat_camera.set_overlay("bone_names", true)
	studio.hat_camera.set_overlay("local_frames", true)
	await wait_frames(6)
	await save_shot(out_dir, "hat-flow-view-editing.png")

	# --- Shot 3: Movie Layout + Expanded Clip-Flow Timeline + Yellow Cursor + Active Nodes + Internal State ---
	studio.apply_hat_layout("Movie")
	studio.hat_timeline.scrub_to_frame(58)
	studio.hat_timeline.canvas.zoom_extents(studio.hat_timeline.get_total_frames())
	studio.hat_timeline.canvas.track_vertical_extents(studio.hat_timeline.get_filtered_rows().size())
	studio.hat_camera.set_overlay("bone_names", false)
	studio.hat_camera.set_overlay("local_frames", false)
	studio.hat_camera.yaw = -0.55
	studio.hat_camera.pitch = 0.22
	await wait_frames(6)
	await save_shot(out_dir, "hat-movie-timeline-record.png")

	# --- Shot 4: Debug Layout (Node Internal State + Active Nodes) + F1 Keyboard Shortcuts Reference Dialog ---
	studio.apply_hat_layout("Debug")
	studio.bottom_tabs.current_tab = 1 # Node Internal State
	studio.trigger_rebuild_all()
	studio.bottom_tabs.current_tab = 1
	await wait_frames(4)
	HatShortcuts.show_dialog(studio)
	await wait_frames(6)
	await save_shot(out_dir, "hat-shortcuts-debug.png")

	print("HAT_SHOTS_EXIT=0")
	quit(0)
