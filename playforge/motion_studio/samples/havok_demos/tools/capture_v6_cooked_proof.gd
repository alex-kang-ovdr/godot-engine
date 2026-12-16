extends SceneTree

# Captures a real GPU OpenGL3 (1600x900) proof screenshot of MotionStudio
# running a Cooked MotionFlow v6 binary character:
#   .character.res + .st.res + .ragdoll.res + model.scn + compressed *.anim.res
# with zero GLTF and zero JSON parsing at runtime.

const HatCamera = preload("res://addons/motion_studio/hat_viewport_camera.gd")

func _initialize() -> void:
	run.call_deferred()

func wait_frames(n: int) -> void:
	for _i in n:
		await process_frame

func step_phys(n: int) -> void:
	for _i in n:
		await physics_frame

func run() -> void:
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

	studio.reset_map()
	studio.builder.add_floor(studio.world)
	studio.builder.add_light(studio.world)
	studio.builder.add_camera(studio.world)
	var ok_load: bool = studio.builder.load_cooked_character(studio.world, "res://.cooked/Characters/char_orcs_captain.character.res")
	if not ok_load:
		printerr("FAIL: load_cooked_character: ", studio.builder.error)
		quit(1)
		return
	# Optional editor-only Layout overlay for Graph panel readability (.st.res itself stores 0 coords per D4=A)
	var lay_txt := FileAccess.get_file_as_string("res://Content/Layouts/Orcs_Captain.layout.json")
	var lay_doc = JSON.parse_string(lay_txt)
	if lay_doc is Dictionary and lay_doc.has("nodes"):
		for nid in lay_doc.nodes:
			if studio.builder.actor.graph.nodes.has(str(nid)):
				var c: Dictionary = lay_doc.nodes[nid]
				studio.builder.actor.graph.nodes[str(nid)]["x"] = float(c.get("x", 0.0))
				studio.builder.actor.graph.nodes[str(nid)]["y"] = float(c.get("y", 0.0))
	studio.refresh()
	studio.graph_panel.set_view_mode(studio.graph_panel.ViewMode.GRAPH)
	studio.graph_panel.zoom_extents_all()
	studio.status.text = "MotionFlow v6 Cooked Binary Runtime (.character.res + .st.res + model.scn + *.anim.res) · Zero GLTF"
	await wait_frames(4)

	studio.action("play")
	await step_phys(4)
	studio.raise_event_live("SlashGo")
	await step_phys(12)
	studio.hat_docks.update_live_telemetry()
	studio.hat_docks.refresh_static(true)
	if is_instance_valid(studio.builder.actor):
		studio.builder.actor.paused = true

	studio.hat_camera.set_mode(HatCamera.CameraMode.ORBIT)
	studio.hat_camera.user_overriding_play_camera = true
	studio.zoom_extents_character()
	studio.hat_camera.yaw = 3.64
	studio.hat_camera.pitch = 0.24
	studio.hat_camera.distance = 3.8
	studio.hat_camera.pivot.y = 0.95
	studio.hat_camera.visual_dirty = true
	for ov in ["render_skeleton", "local_frames", "bone_names", "world_from_model", "bounding_box"]:
		studio.hat_camera.set_overlay(ov, false)

	await wait_frames(6)
	var img := root.get_texture().get_image()
	var full_path := out_dir.path_join("12_cooked_v6_binary_runtime.png")
	var err := img.save_png(full_path)
	print("SHOT 12_cooked_v6_binary_runtime.png ", img.get_width(), "x", img.get_height(), " state=", studio.builder.actor.state, " err=", err)

	if is_instance_valid(studio.builder.actor):
		studio.builder.actor.paused = false
	if studio.running:
		studio.action("stop")
	studio.queue_free()
	await wait_frames(2)
	quit(0 if err == OK else 1)
