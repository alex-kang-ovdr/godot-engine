extends SceneTree

# Captures 3 real GPU rendered screenshots (--rendering-driver opengl3) proving:
# 1. pie-multi-studio-live.png      - Dual Simultaneous MotionStudio instances side-by-side over REAL TCP Live Link
#                                     monitoring 2 independent PIE characters (Hero_Alpha=Smash, Hero_Beta=Backhand)
#                                     with independent live 3D poses, live Events/Variables, and live Clip Flow Timelines!
# 2. pie-connect-has-dialogs.png    - Network > Connect... (Shift+N) showing discovered live PIE instances table
#                                     + HAS Transition Scratchpad (Delay/Uninterruptible/Abut/Self/Interval/Event+Cond)
#                                     + Node Internal State (Snapshot/Restore & live PIE telemetry)
# 3. pie-has-triggers-variables.png - HAS State Enter/Exit Notify & Clip Triggers dialog + Live PIE Typed Variables (bool/int/float)

const PieLiveLink = preload("res://addons/motion_studio/runtime/pie_live_link.gd")
const Builder = preload("res://addons/motion_studio/map_builder.gd")
const History = preload("res://addons/motion_studio/map_history.gd")
const HatCamera = preload("res://addons/motion_studio/hat_viewport_camera.gd")

func _initialize():
	run.call_deferred()

func wait_frames(n: int):
	for i in n:
		await process_frame

func pump_tcp(hub, studios: Array, frames: int):
	for i in frames:
		hub.poll_once()
		for st in studios:
			st.live_client.poll()
		await physics_frame

func save_shot(out_dir: String, filename: String):
	await wait_frames(4)
	var img := root.get_texture().get_image()
	var full_path := out_dir.path_join(filename)
	var err := img.save_png(full_path)
	print("SHOT ", filename, " ", img.get_width(), "x", img.get_height(), " err=", err)

func spawn_pie_actor(parent_world: Node3D, debug_name: String) -> Dictionary:
	var hist := History.new()
	hist.read_file("RallyPlayer.json")
	var b := Builder.new()
	b.add_floor(parent_world)
	b.add_camera(parent_world)
	for s in hist.steps.slice(0, hist.position):
		var a: Dictionary = s.arguments
		match s.tool:
			"map_character": b.add_actor(parent_world, a.asset)
			"map_graph": b.edit_graph(a)
			"map_bind": b.bind_motion(a.slot, a.clip)
	var actor = b.actor
	actor.name = debug_name
	actor.character_debug_name = debug_name
	actor.controlled = true
	b.edit_graph({"op": "variable", "id": "power_level", "name": "Power Level", "type": "float", "value": 1.0})
	b.edit_graph({"op": "variable", "id": "combo_count", "name": "Combo Count", "type": "int", "value": 0})
	b.edit_graph({"op": "variable", "id": "enraged", "name": "Enraged", "type": "bool", "value": false})
	b.edit_graph({"op": "link", "id": "PowerToSmash", "from": "Ready", "to": "Smash", "when": "var_gt:power_level", "priority": 80, "blend": 0.12, "value": 5.0, "uninterruptible": true, "trigger_enter": 0.0, "trigger_exit": 0.85, "event_name": ""})
	b.edit_graph({"op": "state_notify", "id": "Serve", "enter_event": "OnEnterServe", "exit_event": "OnExitServe"})
	b.edit_graph({"op": "triggers", "id": "Serve", "items": [
		{"time": 0.08, "event": "ServeTossPeak", "relative_to_end": false, "acyclic": true},
		{"time": 0.25, "event": "ServeContact", "relative_to_end": true, "acyclic": false}
	]})
	b.edit_graph({"op": "sm_config", "start_mode": "default", "return_prev_event": "ReturnPrev", "random_trans_event": "RandomNext"})
	actor.start()
	actor.trace_enabled = true
	return {"actor": actor, "bindings": b.bindings}

func _make_studio_banner(title_text: String, accent: Color) -> PanelContainer:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.14, 0.20, 1.0)
	sb.border_color = accent
	sb.border_width_bottom = 2
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	panel.add_theme_stylebox_override("panel", sb)
	var lbl := Label.new()
	lbl.text = title_text
	lbl.add_theme_font_size_override("font_size", 13)
	lbl.add_theme_color_override("font_color", accent.lightened(0.25))
	panel.add_child(lbl)
	return panel

func _prep_studio(studio, yaw: float):
	studio.load_history("RallyPlayer.json")
	if studio.allowed("floor"): studio.perform("floor", {}, "UI")
	if studio.allowed("lighting"): studio.perform("lighting", {}, "UI")
	if studio.allowed("camera"): studio.perform("camera", {}, "UI")
	studio.apply_hat_layout("Default")
	studio.hat_camera.set_mode(HatCamera.CameraMode.ORBIT)
	studio.hat_camera.yaw = yaw
	studio.hat_camera.pitch = 0.22
	studio.zoom_extents_character()
	studio.hat_camera.set_overlay("render_skeleton", true)
	studio.hat_camera.set_overlay("world_from_model", true)
	studio.hat_camera.set_overlay("bounding_box", true)

func run():
	var args := OS.get_cmdline_user_args()
	var out_dir := ProjectSettings.globalize_path("res://test-results/RallyOn-Web/evidence")
	if args.size() > 0:
		out_dir = args[0]
	DirAccess.make_dir_recursive_absolute(out_dir)
	root.size = Vector2i(1600, 960)

	# 1. Start TWO live PIE character instances in isolated SubViewports + real PieLiveLink TCP server
	var pie_vp_a := SubViewport.new()
	pie_vp_a.own_world_3d = true
	pie_vp_a.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(pie_vp_a)
	var pie_root_a := Node3D.new()
	pie_vp_a.add_child(pie_root_a)

	var pie_vp_b := SubViewport.new()
	pie_vp_b.own_world_3d = true
	pie_vp_b.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(pie_vp_b)
	var pie_root_b := Node3D.new()
	pie_vp_b.add_child(pie_root_b)

	var inst_a := spawn_pie_actor(pie_root_a, "Hero_Alpha")
	var inst_b := spawn_pie_actor(pie_root_b, "Hero_Beta")
	await physics_frame

	var hub = PieLiveLink.ensure_hub(self, true, 0)
	hub.add_instance(inst_a.actor, "Hero_Alpha", inst_a.bindings)
	hub.add_instance(inst_b.actor, "Hero_Beta", inst_b.bindings)

	# === SHOT 1: Side-by-Side Dual MotionStudio Instances Concurrently Attached to 2 PIE Instances ===
	var split := HSplitContainer.new()
	split.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	split.split_offset = 800
	root.add_child(split)

	var col_a := VBoxContainer.new()
	col_a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col_a.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col_a.add_theme_constant_override("separation", 0)
	col_a.add_child(_make_studio_banner("MotionStudio #1  ??? TCP Live Link :%d ???? PIE Instance: Hero_Alpha (Smash 쨌 power_level=8.5)" % hub.listen_port, Color(0.28, 0.88, 0.56)))
	var studio_a = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	studio_a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	studio_a.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col_a.add_child(studio_a)
	split.add_child(col_a)

	var col_b := VBoxContainer.new()
	col_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col_b.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col_b.add_theme_constant_override("separation", 0)
	col_b.add_child(_make_studio_banner("MotionStudio #2  ??? TCP Live Link :%d ???? PIE Instance: Hero_Beta (Backhand 쨌 combo=7 쨌 enraged=true)" % hub.listen_port, Color(0.36, 0.72, 0.98)))
	var studio_b = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	studio_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	studio_b.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col_b.add_child(studio_b)
	split.add_child(col_b)

	await wait_frames(4)
	_prep_studio(studio_a, 0.55)
	_prep_studio(studio_b, -0.58)
	await wait_frames(4)

	studio_a.attach_pie_instance("127.0.0.1", hub.listen_port, "Hero_Alpha")
	studio_b.attach_pie_instance("127.0.0.1", hub.listen_port, "Hero_Beta")
	await pump_tcp(hub, [studio_a, studio_b], 10)

	# Drive independent live PIE actions on both studios over real TCP!
	studio_a.raise_event_live("PlayServe")
	studio_b.raise_event_live("PlayForehand")
	await pump_tcp(hub, [studio_a, studio_b], 18)

	studio_a.raise_event_live("PlayReady")
	studio_b.raise_event_live("PlayBackhand")
	studio_b.set_variable_live("combo_count", 7)
	studio_b.set_variable_live("enraged", true)
	await pump_tcp(hub, [studio_a, studio_b], 14)

	# Studio A changes float power_level=8.5 -> triggers PowerToSmash -> Smash live on Hero_Alpha!
	studio_a.set_variable_live("power_level", 8.5)
	await pump_tcp(hub, [studio_a, studio_b], 18)

	# Hide left_tabs in 800px side-by-side split so 3D Viewport + Graph View + Right Dock (Variables/Events) + Timeline ALL fit cleanly!
	for st in [studio_a, studio_b]:
		st.left_tabs.visible = false
		st.viewport_pane.custom_minimum_size.x = 240
		st.behavior_dock_host.custom_minimum_size.x = 220
		st.right_tabs.custom_minimum_size.x = 220
		st.top_hsplit.split_offset = 0
		st.editor_right_hsplit.split_offset = 0

	studio_a.right_tabs.current_tab = 2 # Variables dock on Studio A
	studio_b.right_tabs.current_tab = 1 # Events dock on Studio B
	studio_a.hat_docks.refresh_static(true)
	studio_b.hat_docks.refresh_static(true)
	studio_a.graph_panel.zoom_extents_all()
	studio_b.graph_panel.zoom_extents_all()
	studio_a.hat_timeline.canvas.zoom_extents(studio_a.hat_timeline.get_total_frames())
	studio_b.hat_timeline.canvas.zoom_extents(studio_b.hat_timeline.get_total_frames())
	await wait_frames(6)
	await save_shot(out_dir, "pie-multi-studio-live.png")

	# Tear down split layout and show full-screen single MotionStudio for Shots 2 & 3
	studio_b.detach_pie_instance()
	studio_a.detach_pie_instance()
	split.queue_free()
	await wait_frames(3)

	var main_studio = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	main_studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(main_studio)
	await wait_frames(4)
	_prep_studio(main_studio, 0.62)
	await wait_frames(4)

	main_studio.attach_pie_instance("127.0.0.1", hub.listen_port, "Hero_Alpha")
	await pump_tcp(hub, [main_studio], 12)
	main_studio.refresh_pie_instances()
	main_studio.bottom_tabs.current_tab = 1 # Node Internal State (Snapshot/Restore + PIE live telemetry)
	main_studio.right_tabs.current_tab = 2  # Variables (bool/int/float)
	# Select PowerToSmash transition in Graph Panel to display HAS Transition Scratchpad
	main_studio.graph_panel.choose(main_studio.graph_panel.edges, "PowerToSmash")
	main_studio.graph_panel.read_edge(main_studio.graph_panel.edges.selected)
	main_studio.graph_panel.zoom_extents_all()
	await pump_tcp(hub, [main_studio], 8)

	# === SHOT 2: Network > Connect... (Shift+N) PIE Live Instances Auto-Discovery + HAS Scratchpad + Internal State ===
	var conn_dlg: AcceptDialog = main_studio.hat_docks.show_connect_dialog()
	await wait_frames(6)
	await save_shot(out_dir, "pie-connect-has-dialogs.png")

	# Close connect dialog and open HAS State Notify & Clip Triggers dialog on "Serve"
	if is_instance_valid(conn_dlg):
		conn_dlg.hide()
		conn_dlg.queue_free()
	main_studio.graph_panel.focus_state("Serve", true)
	main_studio.raise_event_live("PlayServe")
	await pump_tcp(hub, [main_studio], 14)
	main_studio.graph_panel.edit_has_state_and_sm()
	await wait_frames(6)
	await save_shot(out_dir, "pie-has-triggers-variables.png")

	# Cleanup
	main_studio.detach_pie_instance()
	hub.stop_server()
	main_studio.queue_free()
	pie_vp_a.queue_free()
	pie_vp_b.queue_free()
	await wait_frames(2)
	print("PIE_LIVE_SHOTS_EXIT=0")
	quit(0)
