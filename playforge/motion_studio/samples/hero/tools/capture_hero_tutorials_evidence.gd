extends SceneTree

# Captures 4 real GPU rendered screenshots (--rendering-driver opengl3, 1600x900)
# showing reconstructed HAT 2015.1 Hero Tutorial & Feature Behaviors:
#   1) 01_hero_project_tree_and_04_mirroring.png
#   2) 02_hero_05_taking_cover_gdscript.png
#   3) 03_hero_09_lookat_limitcone_10_partial.png
#   4) 04_hero_12_nested_behaviors_flow.png

const HatCamera = preload("res://addons/motion_studio/hat_viewport_camera.gd")

func _initialize():
	run.call_deferred()

func wait_frames(n: int):
	for _i in n:
		await process_frame

func step_phys(n: int):
	for _i in n:
		await physics_frame

func save_shot(out_dir: String, filename: String):
	await wait_frames(6)
	var img := root.get_texture().get_image()
	var full_path := out_dir.path_join(filename)
	var err := img.save_png(full_path)
	print("HERO_TUT_SHOT ", filename, " ", img.get_width(), "x", img.get_height(), " err=", err)

func _frame_front(studio, yaw_offset := 0.45, pitch := 0.18, dist_override := 2.75):
	studio.hat_camera.set_mode(HatCamera.CameraMode.ORBIT)
	studio.hat_camera.user_overriding_play_camera = true
	studio.hat_camera.yaw = PI + yaw_offset
	studio.hat_camera.pitch = pitch
	studio.zoom_extents_character()
	studio.hat_camera.distance = dist_override

func _focus_bottom_tab(studio, ctrl: Control):
	var idx: int = studio.bottom_tabs.get_tab_idx_from_control(ctrl)
	if idx >= 0:
		studio.bottom_tabs.current_tab = idx

func run():
	var out_dir := ProjectSettings.globalize_path("res://test-results/MotionStudio-Web/evidence_hero_tutorials")
	DirAccess.make_dir_recursive_absolute(out_dir)

	root.size = Vector2i(1600, 900)
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await wait_frames(2)
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()
	await wait_frames(4)

	# 1. HeroProject Tree + 04_Mirroring (RunMirrored + Active Nodes Mirror)
	studio.open_preset("Hero_04_Mirroring.json")
	await wait_frames(4)
	studio.apply_hat_layout("Default")
	studio.left_tabs.current_tab = 0 # Scene & Config with Behaviors Tree
	studio.right_tabs.current_tab = 0 # Active Nodes
	_focus_bottom_tab(studio, studio.hat_timeline)
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH)
	studio.graph_panel.zoom_extents_all()
	studio.action("play")
	studio.raise_event_live("Mirror")
	await step_phys(20)
	studio.hat_docks.update_live_telemetry()
	studio.hat_docks.refresh_static(true)
	studio.hat_camera.set_overlay("render_skeleton", false)
	studio.hat_camera.set_overlay("bounding_box", false)
	_frame_front(studio, 0.50, 0.16, 2.7)
	await save_shot(out_dir, "01_hero_project_tree_and_04_mirroring.png")
	studio.action("stop")

	# 2. 05_TakingCover + hero_tutorial_cover.gd GDScript dock
	studio.open_preset("Hero_05_TakingCover.json")
	await wait_frames(4)
	studio.right_tabs.current_tab = 2 # Variables
	_focus_bottom_tab(studio, studio.hat_docks.script_panel) # GDScript dock
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH)
	studio.graph_panel.zoom_extents_all()
	studio.action("play")
	studio.raise_event_live("Dock")
	await step_phys(72)
	studio.raise_event_live("MoveRight")
	await step_phys(18)
	studio.hat_docks.update_live_telemetry()
	studio.hat_docks.refresh_static(true)
	_frame_front(studio, 0.38, 0.14, 2.55)
	await save_shot(out_dir, "02_hero_05_taking_cover_gdscript.png")
	studio.action("stop")

	# 3. 09_LookAt_FootIK (LookYaw=52 + LookAtIsInLimitCone live variable + Skeleton overlay)
	studio.open_preset("Hero_09_LookAt_FootIK.json")
	await wait_frames(4)
	studio.right_tabs.current_tab = 2 # Variables
	_focus_bottom_tab(studio, studio.hat_docks.script_panel)
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH)
	studio.graph_panel.zoom_extents_all()
	studio.action("play")
	studio.set_variable_live("LookAtOn", true)
	studio.set_variable_live("FootIkOn", true)
	studio.set_variable_live("LookYaw", 55.0)
	studio.set_variable_live("LookPitch", -12.0)
	await step_phys(26)
	studio.hat_docks.update_live_telemetry()
	studio.hat_docks.refresh_static(true)
	studio.hat_camera.set_overlay("render_skeleton", true)
	_frame_front(studio, 0.28, 0.12, 2.35)
	await save_shot(out_dir, "03_hero_09_lookat_limitcone_10_partial.png")
	studio.action("stop")

	# 4. 12_NestedBehaviors (Flow View #4BD7AF behavior_ref + Timeline #4BD7AF bar)
	studio.open_preset("Hero_12_NestedBehaviors.json")
	await wait_frames(4)
	studio.right_tabs.current_tab = 2 # Variables (PlaybackSpeed)
	_focus_bottom_tab(studio, studio.hat_timeline)
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.FLOW, "")
	studio.hat_camera.set_overlay("render_skeleton", false)
	studio.action("play")
	studio.raise_event_live("ToReferenceBehavior")
	studio.set_variable_live("PlaybackSpeed", 1.6)
	await step_phys(28)
	studio.hat_docks.update_live_telemetry()
	studio.hat_docks.refresh_static(true)
	_frame_front(studio, 0.45, 0.18, 2.75)
	await save_shot(out_dir, "04_hero_12_nested_behaviors_flow.png")
	studio.action("stop")

	if studio.lease_role == "WRITER":
		studio.release_file_lock("capture_done")
	studio.queue_free()
	await wait_frames(2)
	print("ALL_HERO_TUTORIAL_SHOTS_DONE")
	quit(0)
