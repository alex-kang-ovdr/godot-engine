extends SceneTree

# Captures 5 real GPU rendered screenshots (--rendering-driver opengl3, 1600x900)
# of the reconstructed HAS/HAT 2015.1 Hero, Ninja, and Soldier Demos in MotionStudio.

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
	await wait_frames(5)
	var img := root.get_texture().get_image()
	var full_path := out_dir.path_join(filename)
	var err := img.save_png(full_path)
	print("SHOT ", filename, " ", img.get_width(), "x", img.get_height(), " err=", err)

func _frame_front(studio, yaw_offset := 0.48, pitch := 0.20):
	studio.hat_camera.set_mode(HatCamera.CameraMode.ORBIT)
	studio.hat_camera.yaw = PI + yaw_offset
	studio.hat_camera.pitch = pitch
	studio.zoom_extents_character()

func run():
	var out_dir := ProjectSettings.globalize_path("res://test-results/MotionStudio-Web/evidence_havok_demos")
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)

	root.size = Vector2i(1600, 900)
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	studio.set_auto_attach(false, false)
	root.add_child(studio)
	await wait_frames(5)

	# 1. Hero Studio (85 bones + Sub-SM Breadcrumbs + Control Palette + Variables Slider)
	studio.open_preset("Hero.json")
	await wait_frames(4)
	studio.apply_hat_layout("Default")
	studio.right_tabs.current_tab = 2 # Variables tab showing sliders
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH)
	studio.graph_panel.set_sub_sm("")
	studio.graph_panel.zoom_extents_all()
	_frame_front(studio, 0.52, 0.20)
	studio.hat_camera.set_overlay("render_skeleton", false)
	studio.hat_camera.set_overlay("bounding_box", true)
	await save_shot(out_dir, "01_hero_behavior_studio.png")

	# 2. Hero Flow View + WeaponDrawn Upper-Body Layer + LookAt Head Turn
	studio.action("play")
	await step_phys(4)
	studio.set_variable_live("WeaponDrawn", true)
	studio.set_variable_live("LookYaw", 38.0)
	studio.set_variable_live("WalkSpeed", 3.6)
	await step_phys(18)
	studio.hat_docks.update_live_telemetry()
	studio.hat_docks.refresh_static(true)
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.FLOW, "")
	studio.hat_camera.set_overlay("bounding_box", false)
	studio.hat_camera.set_overlay("render_skeleton", true)
	_frame_front(studio, 0.42, 0.16)
	await save_shot(out_dir, "02_hero_flow_and_weapon_layer.png")
	studio.action("stop")

	# 3. Ninja 69-bone Getup/Ragdoll + Sub-SM 'RagdollGetup' + Events
	studio.open_preset("Ninja.json")
	await wait_frames(4)
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH)
	studio.graph_panel.set_sub_sm("RagdollGetup")
	studio.right_tabs.current_tab = 1 # Events tab
	studio.hat_camera.set_overlay("render_skeleton", false)
	studio.hat_camera.set_overlay("world_from_model", true)
	studio.action("play")
	await step_phys(4)
	studio.raise_event_live("to_fight")
	await step_phys(6)
	studio.raise_event_live("to_kick_left")
	await step_phys(10)
	_frame_front(studio, 0.55, 0.18)
	studio.hat_docks.update_live_telemetry()
	await save_shot(out_dir, "03_ninja_combat_and_getup.png")
	studio.action("stop")

	# 4. Soldier 114-bone M4 Kneel & 2D Aim + LookAt + Active Nodes
	studio.open_preset("Soldier.json")
	await wait_frames(4)
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH)
	studio.graph_panel.set_sub_sm("")
	studio.graph_panel.zoom_extents_all()
	studio.right_tabs.current_tab = 0 # Active Nodes tab
	studio.hat_camera.set_overlay("world_from_model", false)
	studio.hat_timeline.start_recording()
	await step_phys(4)
	studio.raise_event_live("ToggleKneel")
	await step_phys(8)
	studio.set_variable_live("AimX", 0.75)
	studio.set_variable_live("AimY", 0.45)
	await step_phys(18)
	studio.hat_docks.update_live_telemetry()
	_frame_front(studio, 0.50, 0.18)
	await save_shot(out_dir, "04_soldier_aim_and_kneel.png")

	# 5. Soldier DeadState 15-Body Havok Ragdoll + Recorded Multi-Track Movie Timeline
	studio.raise_event_live("Die")
	var guard := 260
	while studio.builder.actor.state == "Death" and guard > 0:
		await physics_frame
		guard -= 1
	await step_phys(45)
	studio.hat_timeline.toggle_movie_state()
	await wait_frames(4)
	studio.hat_timeline.scrub_to_frame(maxi(0, studio.hat_timeline.get_total_frames() - 1))
	studio.hat_timeline.canvas.zoom_extents(studio.hat_timeline.get_total_frames())
	studio.hat_docks.update_live_telemetry()
	_frame_front(studio, 0.72, 0.42)
	await save_shot(out_dir, "05_soldier_death_ragdoll_timeline.png")

	studio.hat_timeline.unload_movie()
	if studio.lease_role == "WRITER":
		studio.release_file_lock("evidence_done")
	studio.queue_free()
	await wait_frames(2)
	print("ALL_5_HAVOK_DEMO_SHOTS_CAPTURED -> ", out_dir)
	quit(0)
