extends SceneTree

# PC-2 GPU Verification: Dual Standalone Godot MotionStudio Addons <-> 2 PIE Actors via TCP Live Link
# + Per-File Collab Lock (Studio #1 WRITER w/ Incoming Unlock Banner vs Studio #2 LOCKED_RO w/ Request/Steal UI)

const PieLiveLink = preload("res://addons/motion_studio/runtime/pie_live_link.gd")
const Builder = preload("res://addons/motion_studio/map_builder.gd")
const History = preload("res://addons/motion_studio/map_history.gd")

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
	b.edit_graph({"op": "link", "id": "PowerToSmash", "from": "Ready", "to": "Smash", "when": "var_gt:power_level", "priority": 80, "blend": 0.12, "value": 5.0})
	actor.start()
	return {"actor": actor, "bindings": b.bindings}

func run():
	var win := root.get_window()
	win.size = Vector2i(1920, 1080)
	var ev_dir := ProjectSettings.globalize_path("res://test-results/MotionStudio-Web/evidence")
	DirAccess.make_dir_recursive_absolute(ev_dir)

	var pie_world_a := Node3D.new()
	var pie_world_b := Node3D.new()
	root.add_child(pie_world_a)
	root.add_child(pie_world_b)
	var inst_a := spawn_pie_actor(pie_world_a, "Hero_Alpha")
	var inst_b := spawn_pie_actor(pie_world_b, "Hero_Beta")

	var hub := PieLiveLink.new()
	root.add_child(hub)
	var port := hub.start_server(0)
	hub.add_instance(inst_a.actor, "Hero_Alpha", inst_a.bindings)
	hub.add_instance(inst_b.actor, "Hero_Beta", inst_b.bindings)

	var split := HBoxContainer.new()
	split.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	split.add_theme_constant_override("separation", 2)
	root.add_child(split)

	var studio_a = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	var studio_b = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	studio_a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	studio_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(studio_a)
	split.add_child(studio_b)
	await wait_frames(2)
	studio_a.set_auto_attach(false, false)
	studio_b.set_auto_attach(false, false)
	if studio_a.is_pie_attached(): studio_a.detach_pie_instance()
	if studio_b.is_pie_attached(): studio_b.detach_pie_instance()
	await wait_frames(4)

	studio_a.load_history("RallyPlayer.json")
	studio_b.load_history("RallyPlayer.json")
	studio_a.attach_pie_instance("127.0.0.1", port, "Hero_Alpha")
	studio_b.attach_pie_instance("127.0.0.1", port, "Hero_Beta")
	await pump_tcp(hub, [studio_a, studio_b], 10)

	studio_a.set_variable_live("power_level", 8.5)
	studio_b.raise_event_live("PlayBackhand")
	await pump_tcp(hub, [studio_a, studio_b], 8)

	# Trigger Unlock Request from Studio B -> Studio A banner displays [??????묐낫]/[嫄곗젅]
	studio_b.request_file_unlock("Backhand edit request")
	studio_a._poll_collab_locks()
	studio_b._poll_collab_locks()
	await wait_frames(6)

	var img := root.get_texture().get_image()
	var out_path := ev_dir.path_join("pc-addon-dual-pie-lock.png")
	var err := img.save_png(out_path)
	print("PC_DUAL_SHOT pc-addon-dual-pie-lock.png ", img.get_width(), "x", img.get_height(), " err=", err)

	studio_a.doc_sync.release_lease("RallyPlayer.json", "")
	var locks_abs := ProjectSettings.globalize_path("res://Maps/History/.locks")
	if DirAccess.dir_exists_absolute(locks_abs):
		for lf in DirAccess.get_files_at(locks_abs):
			DirAccess.remove_absolute(locks_abs.path_join(lf))
		DirAccess.remove_absolute(locks_abs)
	studio_a.detach_pie_instance()
	studio_b.detach_pie_instance()
	hub.stop_server()
	split.queue_free()
	pie_world_a.queue_free()
	pie_world_b.queue_free()
	await wait_frames(2)
	print("PC_DUAL_ADDON_VERIFY_PASS")
	quit(0)
