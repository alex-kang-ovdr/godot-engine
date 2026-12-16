extends SceneTree

# Captures 11 real GPU rendered screenshots (--rendering-driver opengl3, 1600x900)
# showcasing all 10 reconstructed Havok ToolAssets 2015.1 projects & Studio UI:
#   01_animated_attachments.png
#   02_animation_bundles.png
#   03_animation_sets.png
#   04_hero_all_viewers.png
#   05_layering_singer.png
#   06_ninja_hand_ik_attachments.png
#   07_orcs_captain.png
#   08_orcs_troll.png
#   09_retargeting_ponytail_cape.png
#   10_siege_fiend_quadruped.png
#   11_studio_ui_54_behaviors.png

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
	print("SHOT ", filename, " ", img.get_width(), "x", img.get_height(), " err=", err)

func _frame_front(studio, yaw_angle := 0.52, pitch := 0.22, dist_override := -1.0, target_y := -1.0):
	studio.hat_camera.set_mode(HatCamera.CameraMode.ORBIT)
	studio.hat_camera.user_overriding_play_camera = true
	studio.zoom_extents_character()
	studio.hat_camera.yaw = yaw_angle
	studio.hat_camera.pitch = pitch
	if dist_override > 0.0:
		studio.hat_camera.distance = dist_override
	if target_y >= 0.0:
		studio.hat_camera.pivot.y = target_y
	studio.hat_camera.visual_dirty = true

func _capture_preset(studio, out_dir: String, preset: String, png_name: String, yaw := 0.52, pitch := 0.22, dist := -1.0, extra_steps := 14, event_name := "", overlays_on := false, target_y := -1.0):
	studio.open_preset(preset)
	await wait_frames(4)
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH)
	studio.graph_panel.zoom_extents_all()
	studio.action("play")
	if event_name != "":
		await step_phys(4)
		studio.raise_event_live(event_name)
	await step_phys(extra_steps)
	studio.hat_docks.update_live_telemetry()
	studio.hat_docks.refresh_static(true)
	if is_instance_valid(studio.builder.actor):
		studio.builder.actor.paused = true
	_frame_front(studio, yaw, pitch, dist, target_y)
	if not overlays_on:
		studio.hat_camera.set_overlay("render_skeleton", false)
		studio.hat_camera.set_overlay("local_frames", false)
		studio.hat_camera.set_overlay("bone_names", false)
		studio.hat_camera.set_overlay("world_from_model", false)
		studio.hat_camera.set_overlay("bounding_box", false)
	await save_shot(out_dir, png_name)
	if is_instance_valid(studio.builder.actor):
		studio.builder.actor.paused = false
	if studio.running:
		studio.action("stop")
		await wait_frames(2)

func run():
	var out_dir := ProjectSettings.globalize_path("res://test-results/MotionStudio-Web/evidence_toolassets")
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1600, 900)
	var studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	root.add_child(studio)
	await wait_frames(2)
	studio.set_auto_attach(false, false)
	if studio.is_pie_attached():
		studio.detach_pie_instance()
	studio.apply_hat_layout("Default")
	await wait_frames(3)

	# 1. AnimatedAttachments: FlyingImp + HivequeenDischarger (front-3/4)
	await _capture_preset(studio, out_dir, "AA_SimpleGunAttachment.json", "01_animated_attachments.png", 3.79, 0.24, 3.6, 14, "FireGun", false, 0.85)
	# 2. AnimationBundles: Hero CombatSword Bundle (front-3/4)
	await _capture_preset(studio, out_dir, "AB_3rdPersonActionAdventure.json", "02_animation_bundles.png", 3.59, 0.20, 3.4, 12, "WeaponToggle", false, 0.95)
	# 3. AnimationSets: FlyingImp SwordSet -> Strike (front-3/4)
	await _capture_preset(studio, out_dir, "AS_Attack.json", "03_animation_sets.png", 2.59, 0.24, 3.7, 10, "Strike", false, 0.85)
	# 4. Hero_AllViewers: All 7 Viewers Overlays auto-enabled (front-3/4)
	await _capture_preset(studio, out_dir, "Hero_AllViewers.json", "04_hero_all_viewers.png", 3.64, 0.22, 3.4, 10, "Scan", true, 0.95)
	# 5. Layering: Singer Walk + Sing + SingArms partitions (front-3/4)
	await _capture_preset(studio, out_dir, "Layering_Behavior.json", "05_layering_singer.png", 3.52, 0.20, 3.5, 16, "", false, 0.90)
	# 6. Ninja: Attachments + Staff in Right Hand (front-3/4)
	await _capture_preset(studio, out_dir, "Ninja_04_Attachments.json", "06_ninja_hand_ik_attachments.png", 3.69, 0.20, 3.0, 14, "Strike", false, 0.80)
	# 7. Orcs Captain (Twist + Sword + Slash, front-3/4)
	await _capture_preset(studio, out_dir, "Orcs_Captain.json", "07_orcs_captain.png", 3.64, 0.24, 3.8, 12, "SlashGo", false, 0.95)
	# 8. Orcs Troll (CameraShake + Particle Ring + RoarGo, front-3/4)
	await _capture_preset(studio, out_dir, "Orcs_Troll.json", "08_orcs_troll.png", 3.62, 0.24, 5.6, 8, "RoarGo", false, 1.15)
	# 9. Retargeting: Female Ponytail + Jiggler (3/4 back-side angle to show ponytail & stride)
	await _capture_preset(studio, out_dir, "Retargeting_SameTrunkDifferentLeaf.json", "09_retargeting_ponytail_cape.png", 2.35, 0.20, 3.1, 18, "", false, 0.88)
	# 10. SiegeFiend Quadruped 4-Leg Foot IK
	await _capture_preset(studio, out_dir, "SiegeFiend_Quadruped.json", "10_siege_fiend_quadruped.png", 0.70, 0.28, 6.0, 14, "", false, 0.95)

	# 11. Studio UI Overview (10-project explorer + 4-tab Scratchpad + Active Scene)
	studio.open_preset("Soldier_FireTeamLeader_Layers.json")
	await wait_frames(4)
	if is_instance_valid(studio.graph_panel.btn_pad_toggle) and not studio.graph_panel.btn_pad_toggle.button_pressed:
		studio.graph_panel.btn_pad_toggle.button_pressed = true
		studio.graph_panel.btn_pad_toggle.toggled.emit(true)
	studio.graph_panel.scratchpad_tabs.current_tab = 2 # Layers & Mods tab
	studio.graph_panel._sync_scratchpad_tabs()
	studio.action("play")
	await step_phys(10)
	studio.hat_docks.update_live_telemetry()
	studio.hat_docks.refresh_static(true)
	if is_instance_valid(studio.builder.actor):
		studio.builder.actor.paused = true
	_frame_front(studio, 0.45, 0.20, 3.4, 0.92)
	await save_shot(out_dir, "11_studio_ui_54_behaviors.png")
	if is_instance_valid(studio.builder.actor):
		studio.builder.actor.paused = false
	if studio.running:
		studio.action("stop")
	if studio.lease_role == "WRITER":
		studio.release_file_lock("capture_cleanup")
	studio.queue_free()
	print("CAPTURE_TOOLASSETS_GALLERY_DONE count=11")
	quit(0)
