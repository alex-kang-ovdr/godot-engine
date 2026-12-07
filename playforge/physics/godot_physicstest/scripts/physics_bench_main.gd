extends Node3D
## Godot-PhysicsTest — Multi-Platform 3-Engine Physics Benchmark & Interactive Sandbox (Windows & Android)
## UI/UX matches PhysicsTests Android/Desktop:
## - Top scrollable toolbar (Demo ◀/▾/▶, Engine badge, Threads 1T/2T/4T/..., Sleep ON/OFF, Play/Pause, +1F, Reset, Camera, Graph ON/OFF, Bench)
## - Engine Summary Card (STEP / MEAN / P50 / P95 / Bodies / Sleep / Build / FPS)
## - Full-viewport TouchOverlay (Virtual FLY stick + ▲E/▼Q + Virtual LOOK stick + Drag Look + Pinch/Wheel Zoom + 10%-100% Charge Blast Ring)
## - Bottom real-time Performance Graph (rolling Step / Total / Sync ms curves)

const PhysicsDemoBuilder = preload("res://scripts/demo_builder.gd")
const PerfGraphScript = preload("res://scripts/perf_graph.gd")
const TouchOverlayScript = preload("res://scripts/touch_overlay.gd")

const COL_HAVOK := Color(0.133, 0.827, 0.376)   # #22d360 Green
const COL_FORGE := Color(0.024, 0.808, 0.961)   # #06cef5 Cyan
const COL_STOCK := Color(0.231, 0.510, 0.965)   # #3b82f6 Blue

const JOLT_SOLVER_PRESETS := [
	{"label": "Iter:2/1 Min",  "vel": 2,  "pos": 1},
	{"label": "Iter:4/1 Low",  "vel": 4,  "pos": 1},
	{"label": "Iter:6/1 Fast", "vel": 6,  "pos": 1},
	{"label": "Iter:8/2 Med",  "vel": 8,  "pos": 2},
	{"label": "Iter:10/2 Def", "vel": 10, "pos": 2},
	{"label": "Iter:12/3 High","vel": 12, "pos": 3},
	{"label": "Iter:16/4 Max", "vel": 16, "pos": 4},
]

const HAVOK_SOLVER_PRESETS := [
	{"label": "Iter:1 Min",   "iters": 1},
	{"label": "Iter:2 Fast",  "iters": 2},
	{"label": "Iter:4 Def",   "iters": 4},
	{"label": "Iter:6 Med",   "iters": 6},
	{"label": "Iter:8 High",  "iters": 8},
	{"label": "Iter:12 Ultra","iters": 12},
	{"label": "Iter:16 Max",  "iters": 16},
]

var builder: RefCounted
var world_root: Node3D
var cam: Camera3D

# Free-fly 3D camera state (position + yaw/pitch, resettable per demo)
var cam_pos := Vector3(0, 14, 30)
var cam_yaw := 0.0
var cam_pitch := -0.35
var default_cam_pos := Vector3(0, 14, 30)
var default_cam_tgt := Vector3(0, 6, 0)
const FLY_SPEED := 22.0

# Engine identity & runtime controls
var engine_kind := "stock" # "havok" | "forge" | "stock"
var engine_label := "Godot-Stock 4.7.2"
var engine_color := COL_STOCK
var has_forge_step_ns := false
var has_havok_step_ns := false
var has_havok_step_us := false
var cur_threads := 4
var thread_choices: Array[int] = [1, 2, 4]
var allow_sleep := false
var cur_vel_steps := 10
var cur_pos_steps := 2
var cur_havok_iters := 4
var show_graph := true
var ui_scale := 1.0

# Runtime options (CLI or res://autobench.cfg)
var opt_bench := false
var opt_quit := false
var opt_shots := false
var opt_tag := ""
var opt_out := ""
var opt_ticks_override := 0
var opt_threads_override := 0
var opt_sleep_override := -1
var opt_vel_steps_override := 0
var opt_pos_steps_override := 0
var opt_solver_iters_override := 0
var opt_physics_fps_override := 0
var opt_max_physics_steps_override := 0
var opt_initial_demo := -1
var opt_stability := false
var opt_demos: Array[int] = []

# Simulation & timing state
var cur_demo_index := 0
var paused := false
var single_step_pending := false
var tick_count := 0
var is_headless := false
var build_ms := 0.0
var last_frame_us := 0
var last_phys_end_us := 0
var awaiting_step_sample := false
var pending_logic_ms := 0.0
var pending_query_ms := 0.0
var pending_bench_finish := false
var last_logic_ms := 0.0
var last_sync_ms := 0.0
var last_phys_ms := 0.0
var last_engine_ms := 0.0
var last_frame_ms := 0.0
var cached_sleep_count := 0
var last_sleep_poll_ms := 0
var blast_banner_until_ms := 0
var blast_banner_text := ""

# Auto-bench state
var bench_active := false
var bench_queue: Array[int] = []
var bench_q_idx := 0
var bench_target_ticks := 180
var bench_shot_taken := false
var bench_results: Array[Dictionary] = []

var s_phys := PackedFloat64Array()
var s_engine := PackedFloat64Array()
var s_sync := PackedFloat64Array()
var s_frame := PackedFloat64Array()

# UI nodes
var ui_layer: CanvasLayer
var touch_overlay: Control
var perf_graph: Control
var btn_demo_picker: Button
var demo_modal_backdrop: Control
var demo_modal_panel: PanelContainer
var demo_modal_title: Label
var demo_modal_scroll: ScrollContainer
var demo_modal_list: VBoxContainer
var demo_modal_item_btns: Array[Button] = []
var demo_modal_style_normal: StyleBoxFlat
var demo_modal_style_hover: StyleBoxFlat
var demo_modal_style_active: StyleBoxFlat
var _demo_drag_active := false
var _demo_drag_moved := false
var _demo_drag_start_y := 0.0
var _demo_drag_start_scroll := 0
var btn_engine_chip: Button
var btn_threads: Button
var btn_sleep: Button
var opt_solver: OptionButton
var solver_choices: Array[Dictionary] = []
var btn_pause: Button
var btn_graph: Button
var btn_bench: Button
var lbl_card_title: Label
var lbl_card_badge: Label
var lbl_card_metrics: Label
var lbl_card_bodies: Label
var lbl_blast: Label
var lbl_status: Label
var summary_panel: PanelContainer
var summary_text: RichTextLabel


func _ready() -> void:
	is_headless = (DisplayServer.get_name() == "headless")
	_detect_engine_and_threads()
	_parse_args()

	if opt_tag != "":
		engine_label = opt_tag

	if not is_headless:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
		var vp_sz := get_viewport().get_visible_rect().size
		if OS.get_name() == "Android" or OS.get_name() == "iOS":
			ui_scale = clampf(minf(vp_sz.x, vp_sz.y) / 420.0, 1.0, 2.2)
		else:
			ui_scale = 1.0

	# Apply thread, solver iteration & sleep overrides before building scene
	if engine_kind == "havok":
		if ClassDB.class_exists(&"HavokPhysicsStats") and ClassDB.class_has_method(&"HavokPhysicsStats", &"get_solver_iterations"):
			cur_havok_iters = int(ClassDB.class_call_static(&"HavokPhysicsStats", &"get_solver_iterations"))
		var req_hi := opt_solver_iters_override if opt_solver_iters_override > 0 else opt_vel_steps_override
		if req_hi > 0:
			_apply_havok_solver_iters(req_hi, false)
	else:
		if ClassDB.class_exists(&"PlayForgePhysicsBatch") and ClassDB.class_has_method(&"PlayForgePhysicsBatch", &"get_jolt_velocity_steps"):
			cur_vel_steps = int(ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"get_jolt_velocity_steps"))
			cur_pos_steps = int(ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"get_jolt_position_steps"))
		else:
			cur_vel_steps = int(ProjectSettings.get_setting("physics/jolt_physics_3d/simulation/velocity_steps", 10))
			cur_pos_steps = int(ProjectSettings.get_setting("physics/jolt_physics_3d/simulation/position_steps", 2))
		var req_vel := opt_vel_steps_override if opt_vel_steps_override > 0 else (opt_solver_iters_override if opt_solver_iters_override > 0 else 0)
		var req_pos := opt_pos_steps_override
		if req_vel > 0 or req_pos > 0:
			_apply_jolt_solver_steps(req_vel if req_vel > 0 else cur_vel_steps, req_pos if req_pos > 0 else cur_pos_steps, false)
	if opt_physics_fps_override > 0:
		Engine.physics_ticks_per_second = opt_physics_fps_override
	if opt_max_physics_steps_override > 0:
		Engine.max_physics_steps_per_frame = opt_max_physics_steps_override
	if opt_threads_override > 0:
		_apply_thread_count(opt_threads_override)
	if opt_sleep_override == 1:
		allow_sleep = true
	elif opt_sleep_override == 0:
		allow_sleep = false

	world_root = Node3D.new()
	world_root.name = "DemoWorld"
	add_child(world_root)

	builder = PhysicsDemoBuilder.new()
	builder.allow_sleep = allow_sleep

	_setup_camera_and_lights()
	if not is_headless:
		_setup_ui()

	last_frame_us = Time.get_ticks_usec()

	if opt_bench:
		_start_auto_bench()
	else:
		# Default interactive demo: #85 Breakable Arch Bridge & Voronoi Pillars (or --demo=N override)
		var target_demo := opt_initial_demo if opt_initial_demo >= 0 else 85
		cur_demo_index = 0
		for di in range(PhysicsDemoBuilder.DEMO_LIST.size()):
			if int(PhysicsDemoBuilder.DEMO_LIST[di].id) == target_demo:
				cur_demo_index = di
				break
		_load_demo_by_index(cur_demo_index)


func _detect_engine_and_threads() -> void:
	var phys_eng := str(ProjectSettings.get_setting("physics/3d/physics_engine", "Jolt Physics"))
	var cpus := maxi(1, OS.get_processor_count())
	var is_mobile := (OS.get_name() == "Android" or OS.get_name() == "iOS")

	if phys_eng == "HavokPhysics" and ClassDB.class_exists(&"HavokPhysicsStats"):
		engine_kind = "havok"
		engine_label = "Havok 2025"
		engine_color = COL_HAVOK
		has_havok_step_ns = ClassDB.class_has_method(&"HavokPhysicsStats", &"get_last_step_ns")
		has_havok_step_us = ClassDB.class_has_method(&"HavokPhysicsStats", &"get_last_step_us")
		cur_threads = int(ClassDB.class_call_static(&"HavokPhysicsStats", &"get_worker_thread_count"))
	elif ClassDB.class_exists(&"PlayForgePhysicsBatch"):
		engine_kind = "forge"
		engine_label = "Forge"
		engine_color = COL_FORGE
		has_forge_step_ns = ClassDB.class_has_method(&"PlayForgePhysicsBatch", &"get_last_step_ns")
		if ClassDB.class_has_method(&"PlayForgePhysicsBatch", &"get_jolt_thread_count"):
			cur_threads = int(ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"get_jolt_thread_count"))
		else:
			cur_threads = mini(cpus, 4) if is_mobile else cpus
	else:
		engine_kind = "stock"
		engine_label = "Godot-Stock 4.7.2"
		engine_color = COL_STOCK
		var wp_max := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
		cur_threads = wp_max if wp_max > 0 else cpus

	thread_choices.clear()
	if is_mobile:
		for t in [1, 2, 4]:
			if t <= cpus:
				thread_choices.append(t)
	else:
		for t in [1, 2, 4, 8, 16]:
			if t < cpus:
				thread_choices.append(t)
		thread_choices.append(cpus)
	if thread_choices.is_empty():
		thread_choices.append(1)


func _apply_thread_count(req: int) -> void:
	var cpus := maxi(1, OS.get_processor_count())
	var clamped := clampi(req, 1, cpus)
	if engine_kind == "havok" and ClassDB.class_exists(&"HavokPhysicsStats"):
		if ClassDB.class_has_method(&"HavokPhysicsStats", &"set_thread_count"):
			cur_threads = int(ClassDB.class_call_static(&"HavokPhysicsStats", &"set_thread_count", clamped))
	elif engine_kind == "forge" and ClassDB.class_exists(&"PlayForgePhysicsBatch"):
		if ClassDB.class_has_method(&"PlayForgePhysicsBatch", &"set_jolt_thread_count"):
			ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"set_jolt_thread_count", clamped)
			cur_threads = int(ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"get_jolt_thread_count"))
	_update_toolbar_labels()


func _apply_sleep_toggle(enabled: bool) -> void:
	allow_sleep = enabled
	if builder != null:
		builder.set_allow_sleep(allow_sleep)
	if not allow_sleep:
		cached_sleep_count = 0
	_update_toolbar_labels()


func _parse_args() -> void:
	if FileAccess.file_exists("res://autobench.cfg"):
		var f := FileAccess.open("res://autobench.cfg", FileAccess.READ)
		if f != null:
			while not f.eof_reached():
				var line := f.get_line().strip_edges()
				if line.is_empty() or line.begins_with("#"):
					continue
				var kv := line.split("=", false, 1)
				if kv.size() == 2:
					var k := kv[0].strip_edges()
					var v := kv[1].strip_edges()
					match k:
						"bench": opt_bench = (v == "1" or v == "true")
						"quit": opt_quit = (v == "1" or v == "true")
						"shots": opt_shots = (v == "1" or v == "true")
						"tag": opt_tag = v
						"out": opt_out = v
						"ticks": opt_ticks_override = int(v)
						"threads": opt_threads_override = int(v)
						"sleep": opt_sleep_override = 1 if (v == "1" or v == "true") else 0
						"vel_steps": opt_vel_steps_override = int(v)
						"pos_steps": opt_pos_steps_override = int(v)
						"solver_iters": opt_solver_iters_override = int(v)
						"physics_fps": opt_physics_fps_override = int(v)
						"max_physics_steps": opt_max_physics_steps_override = int(v)
						"demo": opt_initial_demo = int(v)
						"stability": opt_stability = (v == "1" or v == "true")
						"demos": _parse_demo_list(v)
			f.close()

	var all_args := OS.get_cmdline_user_args()
	for a in all_args:
		if a == "--bench":
			opt_bench = true
		elif a == "--quit":
			opt_quit = true
		elif a == "--shots":
			opt_shots = true
		elif a == "--stability":
			opt_stability = true
		elif a.begins_with("--tag="):
			opt_tag = a.substr(6)
		elif a.begins_with("--out="):
			opt_out = a.substr(6)
		elif a.begins_with("--ticks="):
			opt_ticks_override = int(a.substr(8))
		elif a.begins_with("--threads="):
			opt_threads_override = int(a.substr(10))
		elif a.begins_with("--sleep="):
			var sv := a.substr(8)
			opt_sleep_override = 1 if (sv == "1" or sv == "true") else 0
		elif a.begins_with("--vel-steps="):
			opt_vel_steps_override = int(a.substr(12))
		elif a.begins_with("--pos-steps="):
			opt_pos_steps_override = int(a.substr(12))
		elif a.begins_with("--solver-iters="):
			opt_solver_iters_override = int(a.substr(15))
		elif a.begins_with("--physics-fps="):
			opt_physics_fps_override = int(a.substr(14))
		elif a.begins_with("--max-physics-steps="):
			opt_max_physics_steps_override = int(a.substr(20))
		elif a.begins_with("--demo="):
			opt_initial_demo = int(a.substr(7))
		elif a.begins_with("--demos="):
			_parse_demo_list(a.substr(8))

	if opt_demos.is_empty():
		for did in PhysicsDemoBuilder.BENCH10_IDS:
			opt_demos.append(did)

	if opt_out == "":
		if OS.get_name() == "Android":
			opt_out = OS.get_user_data_dir().path_join("bench_results")
		else:
			opt_out = ProjectSettings.globalize_path("res://results")


func _parse_demo_list(csv: String) -> void:
	opt_demos.clear()
	if csv.strip_edges().to_lower() == "all":
		for d in PhysicsDemoBuilder.DEMO_LIST:
			opt_demos.append(int(d.id))
		return
	for tok in csv.split(","):
		var t := tok.strip_edges()
		if t.is_valid_int():
			opt_demos.append(int(t))


func _setup_camera_and_lights() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.055, 0.075, 0.115)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.42, 0.48, 0.58)
	env.ambient_light_energy = 0.85
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, 32, 0)
	sun.light_energy = 1.25
	sun.shadow_enabled = (OS.get_name() != "Android")
	add_child(sun)

	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-25, -140, 0)
	fill.light_energy = 0.4
	fill.shadow_enabled = false
	add_child(fill)

	cam = Camera3D.new()
	cam.fov = 52.0
	cam.near = 0.2
	cam.far = 450.0
	add_child(cam)
	cam.current = true


func _make_rounded_style(bg: Color, border: Color, radius := 6, pad_x := 8, pad_y := 4) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(int(round(radius * ui_scale)))
	sb.content_margin_left = pad_x * ui_scale
	sb.content_margin_right = pad_x * ui_scale
	sb.content_margin_top = pad_y * ui_scale
	sb.content_margin_bottom = pad_y * ui_scale
	return sb


func _make_mini_btn(text: String, bg: Color, border := Color(0.39, 0.45, 0.55, 0.65)) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", maxi(11, int(round(12.0 * ui_scale))))
	b.add_theme_color_override("font_color", Color.WHITE)
	var st_norm := _make_rounded_style(bg, border, 6, 8, 4)
	var st_hov := _make_rounded_style(bg.lightened(0.14), border.lightened(0.15), 6, 8, 4)
	var st_prs := _make_rounded_style(bg.darkened(0.15), border, 6, 8, 4)
	b.add_theme_stylebox_override("normal", st_norm)
	b.add_theme_stylebox_override("hover", st_hov)
	b.add_theme_stylebox_override("pressed", st_prs)
	return b


func _setup_ui() -> void:
	ui_layer = CanvasLayer.new()
	add_child(ui_layer)

	# 1. Full-viewport Touch & Desktop Overlay (behind top toolbar so buttons remain clickable)
	touch_overlay = TouchOverlayScript.new()
	touch_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	touch_overlay.camera_look.connect(_on_camera_look)
	touch_overlay.camera_fly.connect(_on_camera_fly)
	touch_overlay.camera_zoom.connect(_on_camera_zoom)
	touch_overlay.blast_detonate.connect(_on_charge_blast)
	ui_layer.add_child(touch_overlay)

	# 2. Top Stack: Scrollable Control Bar + Engine Summary Card + Blast Status
	var top_vbox := VBoxContainer.new()
	top_vbox.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_vbox.offset_left = 6.0 * ui_scale
	top_vbox.offset_top = 6.0 * ui_scale
	top_vbox.offset_right = -6.0 * ui_scale
	top_vbox.add_theme_constant_override("separation", int(round(4.0 * ui_scale)))
	top_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_layer.add_child(top_vbox)

	# 2a. Scrollable Toolbar Panel
	var tb_panel := PanelContainer.new()
	tb_panel.add_theme_stylebox_override("panel", _make_rounded_style(Color(0.047, 0.071, 0.125, 0.86), Color(0.28, 0.33, 0.41, 0.65), 8, 5, 4))
	top_vbox.add_child(tb_panel)

	var scroll := ScrollContainer.new()
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.custom_minimum_size = Vector2(0, 34.0 * ui_scale)
	tb_panel.add_child(scroll)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", int(round(4.0 * ui_scale)))
	scroll.add_child(hbox)

	var btn_prev := _make_mini_btn("◀", Color(0.118, 0.161, 0.231))
	btn_prev.pressed.connect(func(): _step_demo(-1))
	hbox.add_child(btn_prev)

	btn_demo_picker = Button.new()
	btn_demo_picker.focus_mode = Control.FOCUS_NONE
	btn_demo_picker.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn_demo_picker.clip_text = true
	btn_demo_picker.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var demo_font_sz := maxi(11, int(round(12.0 * ui_scale)))
	btn_demo_picker.add_theme_font_size_override("font_size", demo_font_sz)
	btn_demo_picker.add_theme_color_override("font_color", Color.WHITE)
	var demo_bg := Color(0.118, 0.227, 0.541)
	var demo_bd := Color(0.38, 0.58, 0.95, 0.8)
	btn_demo_picker.add_theme_stylebox_override("normal", _make_rounded_style(demo_bg, demo_bd, 6, 8, 4))
	btn_demo_picker.add_theme_stylebox_override("hover", _make_rounded_style(demo_bg.lightened(0.12), demo_bd.lightened(0.12), 6, 8, 4))
	btn_demo_picker.add_theme_stylebox_override("pressed", _make_rounded_style(demo_bg.darkened(0.12), demo_bd, 6, 8, 4))
	btn_demo_picker.add_theme_stylebox_override("focus", _make_rounded_style(demo_bg, demo_bd, 6, 8, 4))
	btn_demo_picker.pressed.connect(_open_demo_modal)
	hbox.add_child(btn_demo_picker)
	# Measure longest TC name at button font size and shrink width by exact 10%
	var demo_font := btn_demo_picker.get_theme_font("font")
	var max_tc_text_w := 220.0 * ui_scale
	for d in PhysicsDemoBuilder.DEMO_LIST:
		var tw := demo_font.get_string_size("%s ▾" % d.name, HORIZONTAL_ALIGNMENT_LEFT, -1, demo_font_sz).x
		if tw > max_tc_text_w:
			max_tc_text_w = tw
	var orig_demo_w := max_tc_text_w + 18.0 * ui_scale
	# Additional 10% width reduction from previous 0.90x (0.90 * 0.90 = 0.81x)
	btn_demo_picker.custom_minimum_size = Vector2(round(orig_demo_w * 0.81), 0)
	_update_demo_picker_title()

	var btn_next := _make_mini_btn("▶", Color(0.118, 0.161, 0.231))
	btn_next.pressed.connect(func(): _step_demo(1))
	hbox.add_child(btn_next)

	var chip_bg := Color(engine_color.r * 0.45, engine_color.g * 0.45, engine_color.b * 0.45, 0.85)
	btn_engine_chip = _make_mini_btn(engine_label, chip_bg, engine_color)
	hbox.add_child(btn_engine_chip)

	btn_threads = _make_mini_btn("%dT" % cur_threads, Color(0.118, 0.161, 0.231))
	btn_threads.pressed.connect(_cycle_threads)
	hbox.add_child(btn_threads)

	btn_sleep = _make_mini_btn("Sleep:OFF", Color(0.118, 0.161, 0.231))
	btn_sleep.pressed.connect(func(): _apply_sleep_toggle(not allow_sleep))
	hbox.add_child(btn_sleep)

	opt_solver = OptionButton.new()
	opt_solver.focus_mode = Control.FOCUS_NONE
	opt_solver.add_theme_font_size_override("font_size", maxi(11, int(round(12.0 * ui_scale))))
	opt_solver.add_theme_color_override("font_color", Color.WHITE)
	solver_choices.clear()
	if engine_kind == "havok":
		for p in HAVOK_SOLVER_PRESETS:
			solver_choices.append(p)
			opt_solver.add_item(p.label)
	else:
		for p in JOLT_SOLVER_PRESETS:
			solver_choices.append(p)
			opt_solver.add_item(p.label)
	opt_solver.item_selected.connect(_on_solver_option_selected)
	hbox.add_child(opt_solver)

	btn_pause = _make_mini_btn("⏸", Color(0.118, 0.161, 0.231))
	btn_pause.pressed.connect(_toggle_pause)
	hbox.add_child(btn_pause)

	var btn_step1 := _make_mini_btn("+1F", Color(0.118, 0.161, 0.231))
	btn_step1.pressed.connect(_step_once)
	hbox.add_child(btn_step1)

	var btn_reset := _make_mini_btn("↺", Color(0.118, 0.161, 0.231))
	btn_reset.pressed.connect(func(): _load_demo_by_index(cur_demo_index))
	hbox.add_child(btn_reset)

	var btn_cam := _make_mini_btn("CAM", Color(0.118, 0.161, 0.231))
	btn_cam.pressed.connect(_reset_camera)
	hbox.add_child(btn_cam)

	btn_graph = _make_mini_btn("Graph:ON", Color(0.059, 0.298, 0.361), Color(0.024, 0.808, 0.961, 0.8))
	btn_graph.pressed.connect(_toggle_graph)
	hbox.add_child(btn_graph)

	btn_bench = _make_mini_btn("Bench", Color(0.118, 0.28, 0.22), Color(0.20, 0.82, 0.55, 0.8))
	btn_bench.pressed.connect(_start_auto_bench)
	hbox.add_child(btn_bench)

	# 2b. Engine Summary Card (exact PhysicsTests Android card style)
	var card_row := HBoxContainer.new()
	card_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_vbox.add_child(card_row)

	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_theme_stylebox_override("panel", _make_rounded_style(Color(0.039, 0.059, 0.110, 0.86), engine_color, 7, 10, 6))
	card.custom_minimum_size = Vector2(290.0 * ui_scale, 0)
	card_row.add_child(card)

	var cvbox := VBoxContainer.new()
	cvbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cvbox.add_theme_constant_override("separation", int(round(2.0 * ui_scale)))
	card.add_child(cvbox)

	var hdr := HBoxContainer.new()
	hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cvbox.add_child(hdr)

	lbl_card_title = Label.new()
	lbl_card_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl_card_title.add_theme_font_size_override("font_size", maxi(11, int(round(12.0 * ui_scale))))
	lbl_card_title.add_theme_color_override("font_color", engine_color)
	hdr.add_child(lbl_card_title)

	lbl_card_badge = Label.new()
	lbl_card_badge.add_theme_font_size_override("font_size", maxi(10, int(round(10.5 * ui_scale))))
	lbl_card_badge.add_theme_color_override("font_color", Color(0.20, 0.96, 0.69))
	hdr.add_child(lbl_card_badge)

	var lbl_cols := Label.new()
	lbl_cols.text = "STEP     MEAN     P50      P95"
	lbl_cols.add_theme_font_size_override("font_size", maxi(9, int(round(9.5 * ui_scale))))
	lbl_cols.add_theme_color_override("font_color", Color(0.58, 0.64, 0.72))
	cvbox.add_child(lbl_cols)

	lbl_card_metrics = Label.new()
	lbl_card_metrics.add_theme_font_size_override("font_size", maxi(11, int(round(11.5 * ui_scale))))
	lbl_card_metrics.add_theme_color_override("font_color", Color.WHITE)
	cvbox.add_child(lbl_card_metrics)

	lbl_card_bodies = Label.new()
	lbl_card_bodies.add_theme_font_size_override("font_size", maxi(10, int(round(10.0 * ui_scale))))
	lbl_card_bodies.add_theme_color_override("font_color", Color(0.75, 0.81, 0.88))
	cvbox.add_child(lbl_card_bodies)

	lbl_status = Label.new()
	lbl_status.add_theme_font_size_override("font_size", maxi(9, int(round(9.5 * ui_scale))))
	lbl_status.add_theme_color_override("font_color", Color(0.45, 0.95, 0.72))
	cvbox.add_child(lbl_status)

	# 2c. Blast status banner
	lbl_blast = Label.new()
	lbl_blast.visible = false
	lbl_blast.add_theme_font_size_override("font_size", maxi(11, int(round(11.5 * ui_scale))))
	lbl_blast.add_theme_color_override("font_color", Color(1.0, 0.68, 0.25))
	top_vbox.add_child(lbl_blast)

	# 3. Bottom Real-Time Performance Graph (ON by default)
	var graph_h := 108.0 * ui_scale
	perf_graph = PerfGraphScript.new()
	perf_graph.anchor_left = 0.0
	perf_graph.anchor_right = 1.0
	perf_graph.anchor_top = 1.0
	perf_graph.anchor_bottom = 1.0
	perf_graph.offset_left = 8.0 * ui_scale
	perf_graph.offset_right = -8.0 * ui_scale
	perf_graph.offset_top = -(graph_h + 6.0 * ui_scale)
	perf_graph.offset_bottom = -6.0 * ui_scale
	perf_graph.configure(engine_label, engine_color, ui_scale)
	ui_layer.add_child(perf_graph)

	touch_overlay.set_layout_params(ui_scale, graph_h + 6.0 * ui_scale, true)

	# 4. Auto-Bench Summary Overlay
	summary_panel = PanelContainer.new()
	summary_panel.visible = false
	summary_panel.set_anchors_preset(Control.PRESET_CENTER)
	summary_panel.custom_minimum_size = Vector2(560.0 * ui_scale, 340.0 * ui_scale)
	summary_panel.add_theme_stylebox_override("panel", _make_rounded_style(Color(0.039, 0.059, 0.110, 0.95), engine_color, 10, 14, 12))
	ui_layer.add_child(summary_panel)

	var sv := VBoxContainer.new()
	summary_panel.add_child(sv)
	summary_text = RichTextLabel.new()
	summary_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	summary_text.add_theme_font_size_override("normal_font_size", maxi(12, int(round(12.5 * ui_scale))))
	sv.add_child(summary_text)
	var btn_close := _make_mini_btn("Close Summary", Color(0.118, 0.227, 0.541))
	btn_close.pressed.connect(func(): summary_panel.visible = false)
	sv.add_child(btn_close)

	# 5. Touch-Scrollable 92-TC Modal Demo Picker (replaces non-touch-scrollable PopupMenu on Android)
	_setup_demo_modal()

	_update_toolbar_labels()


func _setup_demo_modal() -> void:
	demo_modal_backdrop = Control.new()
	demo_modal_backdrop.visible = false
	demo_modal_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	demo_modal_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	demo_modal_backdrop.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			_close_demo_modal()
	)
	ui_layer.add_child(demo_modal_backdrop)

	var scrim := ColorRect.new()
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.color = Color(0.02, 0.04, 0.08, 0.74)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	demo_modal_backdrop.add_child(scrim)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	demo_modal_backdrop.add_child(center)

	demo_modal_panel = PanelContainer.new()
	demo_modal_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	demo_modal_panel.add_theme_stylebox_override("panel", _make_rounded_style(Color(0.055, 0.082, 0.145, 0.98), Color(0.32, 0.56, 0.96, 0.92), 10, 12, 10))
	center.add_child(demo_modal_panel)

	var mv := VBoxContainer.new()
	mv.add_theme_constant_override("separation", int(round(6.0 * ui_scale)))
	demo_modal_panel.add_child(mv)

	# Header Row: Title + Count + Close Button
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", int(round(8.0 * ui_scale)))
	mv.add_child(hdr)

	demo_modal_title = Label.new()
	demo_modal_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	demo_modal_title.add_theme_font_size_override("font_size", maxi(13, int(round(14.0 * ui_scale))))
	demo_modal_title.add_theme_color_override("font_color", Color(0.88, 0.94, 1.0))
	demo_modal_title.text = "Select Demo (%d TCs · #00 ~ #%02d)" % [PhysicsDemoBuilder.DEMO_LIST.size(), PhysicsDemoBuilder.DEMO_LIST.size() - 1]
	hdr.add_child(demo_modal_title)

	var btn_x := _make_mini_btn("✕ Close", Color(0.35, 0.14, 0.18), Color(0.90, 0.35, 0.42, 0.85))
	btn_x.pressed.connect(_close_demo_modal)
	hdr.add_child(btn_x)

	# Category Quick-Jump Row (all 9 sections visible at once, wraps cleanly on narrow portrait screens)
	var cat_row := HFlowContainer.new()
	cat_row.add_theme_constant_override("h_separation", int(round(4.0 * ui_scale)))
	cat_row.add_theme_constant_override("v_separation", int(round(4.0 * ui_scale)))
	mv.add_child(cat_row)

	var cats := [
		{"label": "00 Basic",  "idx": 0,  "bg": Color(0.118, 0.161, 0.231), "bd": Color(0.45, 0.55, 0.70, 0.8)},
		{"label": "15 Joint",  "idx": 15, "bg": Color(0.118, 0.161, 0.231), "bd": Color(0.45, 0.55, 0.70, 0.8)},
		{"label": "20 Pyr",    "idx": 20, "bg": Color(0.118, 0.161, 0.231), "bd": Color(0.45, 0.55, 0.70, 0.8)},
		{"label": "40 Perf",   "idx": 40, "bg": Color(0.118, 0.161, 0.231), "bd": Color(0.45, 0.55, 0.70, 0.8)},
		{"label": "65 Comp",   "idx": 65, "bg": Color(0.118, 0.161, 0.231), "bd": Color(0.45, 0.55, 0.70, 0.8)},
		{"label": "69 Ray",    "idx": 69, "bg": Color(0.118, 0.161, 0.231), "bd": Color(0.45, 0.55, 0.70, 0.8)},
		{"label": "75 Prof",   "idx": 75, "bg": Color(0.118, 0.161, 0.231), "bd": Color(0.45, 0.55, 0.70, 0.8)},
		{"label": "77 Havok",  "idx": 77, "bg": Color(0.08, 0.28, 0.20),     "bd": Color(0.20, 0.85, 0.52, 0.9)},
		{"label": "86 ISM",    "idx": 86, "bg": Color(0.06, 0.26, 0.38),     "bd": Color(0.05, 0.82, 0.98, 0.95)},
	]
	for c in cats:
		var cidx: int = int(c.idx)
		var cb := _make_mini_btn(str(c.label), c.bg, c.bd)
		cb.add_theme_font_size_override("font_size", maxi(10, int(round(11.0 * ui_scale))))
		cb.pressed.connect(func(): _scroll_demo_modal_to(cidx, true))
		cat_row.add_child(cb)

	# Touch-Scrollable 92-Item List
	demo_modal_scroll = ScrollContainer.new()
	demo_modal_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	demo_modal_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	demo_modal_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	demo_modal_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	demo_modal_scroll.scroll_deadzone = int(round(10.0 * ui_scale))
	demo_modal_scroll.gui_input.connect(_on_demo_list_gui_input)

	var sb_track := StyleBoxFlat.new()
	sb_track.bg_color = Color(0.08, 0.11, 0.18, 0.92)
	sb_track.set_corner_radius_all(int(round(8.0 * ui_scale)))
	sb_track.content_margin_left = 10.0 * ui_scale
	sb_track.content_margin_right = 10.0 * ui_scale
	var sb_grab := StyleBoxFlat.new()
	sb_grab.bg_color = Color(0.35, 0.65, 0.98, 0.90)
	sb_grab.set_corner_radius_all(int(round(8.0 * ui_scale)))
	sb_grab.content_margin_left = 10.0 * ui_scale
	sb_grab.content_margin_right = 10.0 * ui_scale
	sb_grab.content_margin_top = 12.0 * ui_scale
	sb_grab.content_margin_bottom = 12.0 * ui_scale
	var vsb := demo_modal_scroll.get_v_scroll_bar()
	if vsb != null:
		vsb.add_theme_stylebox_override("scroll", sb_track)
		vsb.add_theme_stylebox_override("grabber", sb_grab)
		var sb_grab_hl: StyleBoxFlat = sb_grab.duplicate()
		sb_grab_hl.bg_color = Color(0.52, 0.80, 1.0, 0.98)
		vsb.add_theme_stylebox_override("grabber_highlight", sb_grab_hl)
		vsb.add_theme_stylebox_override("grabber_pressed", sb_grab_hl)
	mv.add_child(demo_modal_scroll)

	demo_modal_list = VBoxContainer.new()
	demo_modal_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	demo_modal_list.add_theme_constant_override("separation", int(round(3.0 * ui_scale)))
	demo_modal_scroll.add_child(demo_modal_list)

	demo_modal_style_normal = _make_rounded_style(Color(0.09, 0.13, 0.22, 0.92), Color(0.22, 0.29, 0.42, 0.55), 6, 10, 7)
	demo_modal_style_hover  = _make_rounded_style(Color(0.14, 0.22, 0.36, 0.96), Color(0.42, 0.62, 0.92, 0.85), 6, 10, 7)
	demo_modal_style_active = _make_rounded_style(Color(0.12, 0.30, 0.62, 0.98), Color(0.25, 0.82, 1.0, 0.95), 6, 10, 7)

	demo_modal_item_btns.clear()
	var item_font_sz := maxi(12, int(round(12.5 * ui_scale)))
	for i in range(PhysicsDemoBuilder.DEMO_LIST.size()):
		var d: Dictionary = PhysicsDemoBuilder.DEMO_LIST[i]
		var ib := Button.new()
		ib.text = str(d.name)
		ib.alignment = HORIZONTAL_ALIGNMENT_LEFT
		ib.focus_mode = Control.FOCUS_NONE
		ib.mouse_filter = Control.MOUSE_FILTER_PASS
		ib.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ib.clip_text = true
		ib.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		ib.add_theme_font_size_override("font_size", item_font_sz)
		ib.add_theme_color_override("font_color", Color(0.93, 0.96, 1.0))
		ib.add_theme_stylebox_override("normal", demo_modal_style_normal)
		ib.add_theme_stylebox_override("hover", demo_modal_style_hover)
		ib.add_theme_stylebox_override("pressed", demo_modal_style_active)
		var idx_capture := i
		ib.gui_input.connect(_on_demo_list_gui_input)
		ib.pressed.connect(func(): _on_demo_modal_item_pressed(idx_capture))
		demo_modal_list.add_child(ib)
		demo_modal_item_btns.append(ib)


func _update_demo_picker_title() -> void:
	if btn_demo_picker != null and cur_demo_index >= 0 and cur_demo_index < PhysicsDemoBuilder.DEMO_LIST.size():
		btn_demo_picker.text = "%s ▾" % str(PhysicsDemoBuilder.DEMO_LIST[cur_demo_index].name)
	if demo_modal_title != null:
		demo_modal_title.text = "Select Demo (%d TCs · #00~#%02d · Active #%02d)" % [
			PhysicsDemoBuilder.DEMO_LIST.size(),
			PhysicsDemoBuilder.DEMO_LIST.size() - 1,
			cur_demo_index,
		]
	for i in range(demo_modal_item_btns.size()):
		var ib := demo_modal_item_btns[i]
		var base_name := str(PhysicsDemoBuilder.DEMO_LIST[i].name)
		if i == cur_demo_index:
			ib.text = "● %s" % base_name
			ib.add_theme_stylebox_override("normal", demo_modal_style_active)
		else:
			ib.text = base_name
			ib.add_theme_stylebox_override("normal", demo_modal_style_normal)


func _open_demo_modal() -> void:
	if demo_modal_backdrop == null:
		return
	var vp := get_viewport().get_visible_rect().size
	var mw := clampf(vp.x * 0.90, 320.0, minf(vp.x * 0.92, 620.0 * ui_scale))
	var mh := clampf(vp.y * 0.84, 280.0, vp.y * 0.88)
	demo_modal_panel.custom_minimum_size = Vector2(round(mw), round(mh))
	_update_demo_picker_title()
	_demo_drag_active = false
	_demo_drag_moved = false
	demo_modal_backdrop.visible = true
	call_deferred("_scroll_demo_modal_to", cur_demo_index, false)


func _close_demo_modal() -> void:
	if demo_modal_backdrop != null:
		demo_modal_backdrop.visible = false
	_demo_drag_active = false
	_demo_drag_moved = false


func _scroll_demo_modal_to(idx: int, align_top := false) -> void:
	if demo_modal_scroll == null or idx < 0 or idx >= demo_modal_item_btns.size():
		return
	await get_tree().process_frame
	if demo_modal_scroll == null or not demo_modal_backdrop.visible:
		return
	var target_btn := demo_modal_item_btns[idx]
	var y_top := target_btn.position.y
	var view_h := demo_modal_scroll.size.y
	var desired := y_top if align_top else maxf(0.0, y_top - view_h * 0.40)
	var vsb := demo_modal_scroll.get_v_scroll_bar()
	var max_v := int(round(maxf(0.0, vsb.max_value - vsb.page))) if vsb != null else 999999
	demo_modal_scroll.scroll_vertical = clampi(int(round(desired)), 0, max_v)


func _on_demo_list_gui_input(ev: InputEvent) -> void:
	if demo_modal_scroll == null or not demo_modal_backdrop.visible:
		return
	if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
		if ev.pressed:
			_demo_drag_active = true
			_demo_drag_moved = false
			_demo_drag_start_y = ev.global_position.y
			_demo_drag_start_scroll = demo_modal_scroll.scroll_vertical
		else:
			_demo_drag_active = false
	elif ev is InputEventMouseMotion and _demo_drag_active and (ev.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
		var mm := ev as InputEventMouseMotion
		var dy: float = mm.global_position.y - _demo_drag_start_y
		if absf(dy) >= 10.0 * ui_scale:
			_demo_drag_moved = true
		if _demo_drag_moved:
			var vsb := demo_modal_scroll.get_v_scroll_bar()
			var max_v := int(round(maxf(0.0, vsb.max_value - vsb.page))) if vsb != null else 999999
			demo_modal_scroll.scroll_vertical = clampi(_demo_drag_start_scroll - int(round(dy)), 0, max_v)


func _on_demo_modal_item_pressed(idx: int) -> void:
	if _demo_drag_moved:
		_demo_drag_moved = false
		return
	_close_demo_modal()
	_load_demo_by_index(idx)


func _update_toolbar_labels() -> void:
	if btn_threads != null:
		if engine_kind == "stock":
			btn_threads.text = "Auto(%dT)" % cur_threads
		else:
			btn_threads.text = "%dT" % cur_threads
	if btn_sleep != null:
		btn_sleep.text = "Sleep:ON" if allow_sleep else "Sleep:OFF"
		var bg := Color(0.059, 0.298, 0.361) if allow_sleep else Color(0.118, 0.161, 0.231)
		var bd := Color(0.20, 0.96, 0.69, 0.85) if allow_sleep else Color(0.39, 0.45, 0.55, 0.65)
		btn_sleep.add_theme_stylebox_override("normal", _make_rounded_style(bg, bd, 6, 8, 4))
	if opt_solver != null:
		var sel_idx := -1
		var is_non_default := false
		if engine_kind == "havok":
			is_non_default = (cur_havok_iters != 4)
			for i in range(solver_choices.size()):
				if int(solver_choices[i].get("iters", 0)) == cur_havok_iters:
					sel_idx = i
					break
			if sel_idx < 0:
				var custom := {"label": "Iter:%d Custom" % cur_havok_iters, "iters": cur_havok_iters}
				solver_choices.append(custom)
				opt_solver.add_item(custom.label)
				sel_idx = solver_choices.size() - 1
		else:
			is_non_default = (cur_vel_steps != 10 or cur_pos_steps != 2)
			for i in range(solver_choices.size()):
				if int(solver_choices[i].get("vel", 0)) == cur_vel_steps and int(solver_choices[i].get("pos", 0)) == cur_pos_steps:
					sel_idx = i
					break
			if sel_idx < 0:
				var custom := {"label": "Iter:%d/%d" % [cur_vel_steps, cur_pos_steps], "vel": cur_vel_steps, "pos": cur_pos_steps}
				solver_choices.append(custom)
				opt_solver.add_item(custom.label)
				sel_idx = solver_choices.size() - 1
		if sel_idx >= 0 and opt_solver.selected != sel_idx:
			opt_solver.select(sel_idx)
		var sbg := Color(0.28, 0.19, 0.06) if is_non_default else Color(0.118, 0.161, 0.231)
		var sbd := Color(0.96, 0.72, 0.20, 0.85) if is_non_default else Color(0.39, 0.45, 0.55, 0.65)
		opt_solver.add_theme_stylebox_override("normal", _make_rounded_style(sbg, sbd, 6, 8, 4))
		opt_solver.add_theme_stylebox_override("hover", _make_rounded_style(sbg.lightened(0.14), sbd.lightened(0.15), 6, 8, 4))
		opt_solver.add_theme_stylebox_override("pressed", _make_rounded_style(sbg.darkened(0.15), sbd, 6, 8, 4))
	if btn_pause != null:
		btn_pause.text = "▶" if paused else "⏸"
	if btn_graph != null:
		btn_graph.text = "Graph:ON" if show_graph else "Graph:OFF"


func _apply_jolt_solver_steps(vel: int, pos: int, reset_stats := true) -> void:
	cur_vel_steps = clampi(vel, 1, 32)
	cur_pos_steps = clampi(pos, 1, 16)
	if ClassDB.class_exists(&"PlayForgePhysicsBatch") and ClassDB.class_has_method(&"PlayForgePhysicsBatch", &"set_jolt_solver_steps"):
		ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"set_jolt_solver_steps", cur_vel_steps, cur_pos_steps)
	else:
		ProjectSettings.set_setting("physics/jolt_physics_3d/simulation/velocity_steps", cur_vel_steps)
		ProjectSettings.set_setting("physics/jolt_physics_3d/simulation/position_steps", cur_pos_steps)
	if reset_stats:
		s_phys.clear(); s_engine.clear()
		if perf_graph != null:
			perf_graph.clear_history()
	_update_toolbar_labels()


func _apply_havok_solver_iters(iters: int, reset_stats := true) -> void:
	cur_havok_iters = clampi(iters, 1, 16)
	if ClassDB.class_exists(&"HavokPhysicsStats") and ClassDB.class_has_method(&"HavokPhysicsStats", &"set_solver_iterations"):
		cur_havok_iters = int(ClassDB.class_call_static(&"HavokPhysicsStats", &"set_solver_iterations", cur_havok_iters))
	if reset_stats:
		s_phys.clear(); s_engine.clear()
		if perf_graph != null:
			perf_graph.clear_history()
	_update_toolbar_labels()


func _on_solver_option_selected(idx: int) -> void:
	if idx < 0 or idx >= solver_choices.size():
		return
	var entry: Dictionary = solver_choices[idx]
	if engine_kind == "havok":
		_apply_havok_solver_iters(int(entry.get("iters", 4)), true)
	else:
		_apply_jolt_solver_steps(int(entry.get("vel", 10)), int(entry.get("pos", 2)), true)


func _cycle_threads() -> void:
	if engine_kind == "stock":
		return
	var next := thread_choices[0]
	for i in range(thread_choices.size()):
		if thread_choices[i] == cur_threads:
			next = thread_choices[(i + 1) % thread_choices.size()]
			break
	_apply_thread_count(next)


func _toggle_pause() -> void:
	paused = not paused
	_update_toolbar_labels()


func _step_once() -> void:
	paused = true
	single_step_pending = true
	_update_toolbar_labels()


func _toggle_graph() -> void:
	show_graph = not show_graph
	if perf_graph != null:
		perf_graph.visible = show_graph
	if touch_overlay != null:
		var gh := (114.0 * ui_scale) if show_graph else 0.0
		touch_overlay.set_layout_params(ui_scale, gh, true)
	_update_toolbar_labels()


func _step_demo(delta_idx: int) -> void:
	bench_active = false
	var n := PhysicsDemoBuilder.DEMO_LIST.size()
	cur_demo_index = (cur_demo_index + delta_idx + n) % n
	_load_demo_by_index(cur_demo_index)


func _load_demo_by_index(idx: int) -> void:
	cur_demo_index = clampi(idx, 0, PhysicsDemoBuilder.DEMO_LIST.size() - 1)
	_update_demo_picker_title()
	var meta: Dictionary = PhysicsDemoBuilder.DEMO_LIST[cur_demo_index]
	_load_demo_id(int(meta.id))


func _load_demo_id(demo_id: int) -> void:
	builder.allow_sleep = allow_sleep
	var t0 := Time.get_ticks_usec()
	var meta: Dictionary = builder.build_demo(demo_id, world_root, get_world_3d().space)
	build_ms = float(Time.get_ticks_usec() - t0) * 0.001
	tick_count = 0
	awaiting_step_sample = false
	pending_bench_finish = false
	pending_logic_ms = 0.0
	last_logic_ms = 0.0
	last_sync_ms = 0.0
	last_phys_ms = 0.0
	last_engine_ms = 0.0
	cached_sleep_count = 0
	s_phys.clear(); s_engine.clear(); s_sync.clear(); s_frame.clear()
	bench_shot_taken = false
	if perf_graph != null:
		perf_graph.clear_history()

	default_cam_pos = meta.cam_pos
	default_cam_tgt = meta.cam_tgt
	_reset_camera()


func _reset_camera() -> void:
	cam_pos = default_cam_pos
	var dir := (default_cam_tgt - cam_pos).normalized()
	cam_yaw = atan2(-dir.x, -dir.z)
	cam_pitch = asin(clampf(dir.y, -0.98, 0.98))
	_update_camera()


func _update_camera() -> void:
	if cam == null:
		return
	var basis := Basis.from_euler(Vector3(cam_pitch, cam_yaw, 0.0), EULER_ORDER_YXZ)
	cam.global_transform = Transform3D(basis, cam_pos)


func _on_camera_look(dx: float, dy: float) -> void:
	var deg_per_px := 0.22 / maxf(0.85, ui_scale)
	cam_yaw -= deg_to_rad(dx * deg_per_px)
	cam_pitch = clampf(cam_pitch - deg_to_rad(dy * deg_per_px), -1.48, 1.48)
	_update_camera()


func _on_camera_fly(fwd: float, right: float, up: float, dt: float) -> void:
	if cam == null:
		return
	var b := cam.global_transform.basis
	var move := (-b.z * fwd + b.x * right + Vector3.UP * up) * (FLY_SPEED * dt)
	cam_pos += move
	_update_camera()


func _on_camera_zoom(delta: float) -> void:
	if cam == null:
		return
	var fwd_dir := -cam.global_transform.basis.z
	cam_pos += fwd_dir * (delta * 2.2)
	_update_camera()


func _on_charge_blast(screen_pos: Vector2, charge: float) -> void:
	if cam == null:
		return
	var ro := cam.project_ray_origin(screen_pos)
	var rd := cam.project_ray_normal(screen_pos)
	var dss := PhysicsServer3D.space_get_direct_state(get_world_3d().space)
	var hit_pt := cam_pos + rd * 28.0
	if dss != null:
		var q := PhysicsRayQueryParameters3D.create(ro, ro + rd * 250.0)
		var res := dss.intersect_ray(q)
		if not res.is_empty():
			hit_pt = res.position
	var radius := 6.0 + 14.0 * charge
	var impulse := 4.0 + 28.0 * charge
	var n: int = builder.apply_user_blast(hit_pt, radius, impulse, world_root)
	blast_banner_text = "BLAST %d%% · %d bodies affected" % [int(round(charge * 100.0)), n]
	blast_banner_until_ms = Time.get_ticks_msec() + 2500
	if lbl_blast != null:
		lbl_blast.text = blast_banner_text
		lbl_blast.visible = true


var bench_baseline_mem_mb: float = 0.0


static func _read_process_rss_mb() -> float:
	# 1. Android / Linux: read virtual procfs line-by-line (get_as_text() returns "" because procfs st_size == 0!)
	var f := FileAccess.open("/proc/self/status", FileAccess.READ)
	if f != null:
		while not f.eof_reached():
			var line := f.get_line()
			if line.begins_with("VmRSS:"):
				f.close()
				var digits := ""
				for ch in line:
					if ch >= "0" and ch <= "9":
						digits += ch
				if digits != "":
					return float(digits.to_int()) / 1024.0
		f.close()
	# 2. Android / Linux fallback: /proc/self/statm line-by-line (2nd field = resident pages * 4 KiB)
	var f2 := FileAccess.open("/proc/self/statm", FileAccess.READ)
	if f2 != null:
		var line2 := f2.get_line().strip_edges()
		f2.close()
		var parts := line2.split(" ")
		if parts.size() >= 2 and parts[1].is_valid_int():
			return float(parts[1].to_int()) * 4096.0 / 1048576.0
	# 3. Android / Linux shell fallback using parent Godot PID (NOT /proc/self, which would be the child grep process!)
	if OS.get_name() == "Android" or OS.get_name() == "Linux":
		var out_p := []
		var pid_p := OS.get_process_id()
		var sh_bin := "/system/bin/sh" if FileAccess.file_exists("/system/bin/sh") else "sh"
		var rc_p := OS.execute(sh_bin, ["-c", "grep '^VmRSS:' /proc/%d/status" % pid_p], out_p, false)
		if rc_p == 0 and out_p.size() > 0:
			var digits_p := ""
			for ch in str(out_p[0]):
				if ch >= "0" and ch <= "9":
					digits_p += ch
			if digits_p != "":
				return float(digits_p.to_int()) / 1024.0
	# 4. Windows: exact OS Process Working Set via tasklist (invoked once per demo AFTER physics timing ends)
	if OS.get_name() == "Windows":
		var out := []
		var pid := OS.get_process_id()
		var rc := OS.execute("tasklist", ["/FI", "PID eq %d" % pid, "/FO", "CSV", "/NH"], out, false)
		if rc == 0 and out.size() > 0:
			var raw := str(out[0]).strip_edges()
			for ln in raw.split("\n"):
				var s := ln.strip_edges()
				if s.find("\"%d\"" % pid) != -1:
					var cols := s.split("\",\"")
					if cols.size() >= 5:
						var mem_str := cols[cols.size() - 1]
						var digits := ""
						for ch in mem_str:
							if ch >= "0" and ch <= "9":
								digits += ch
						if digits != "":
							return float(digits.to_int()) / 1024.0
	# 4. Fallback (debug templates / other OS)
	return float(OS.get_static_memory_usage()) / (1024.0 * 1024.0)


func _start_auto_bench() -> void:
	bench_active = true
	paused = false
	_update_toolbar_labels()
	if summary_panel != null:
		summary_panel.visible = false
	bench_results.clear()
	bench_queue = opt_demos.duplicate()
	bench_q_idx = 0
	bench_baseline_mem_mb = _read_process_rss_mb()
	if opt_out != "":
		DirAccess.make_dir_recursive_absolute(opt_out)
	print("[GODOT_BENCH_START] engine=%s platform=%s cpu=%d threads=%d sleep=%d demos=%s" % [
		engine_label, OS.get_name(), OS.get_processor_count(), cur_threads,
		1 if allow_sleep else 0, str(bench_queue)
	])
	_start_next_bench_demo()


func _start_next_bench_demo() -> void:
	if bench_q_idx >= bench_queue.size():
		_finish_auto_bench()
		return
	var did := bench_queue[bench_q_idx]
	for i in range(PhysicsDemoBuilder.DEMO_LIST.size()):
		if int(PhysicsDemoBuilder.DEMO_LIST[i].id) == did:
			cur_demo_index = i
			_update_demo_picker_title()
			break
	var meta: Dictionary = PhysicsDemoBuilder.get_demo_meta(did)
	bench_target_ticks = opt_ticks_override if opt_ticks_override > 0 else int(meta.ticks)
	_load_demo_id(did)


func _finish_current_bench_demo() -> void:
	var meta: Dictionary = PhysicsDemoBuilder.get_demo_meta(builder.active_demo_id)
	var phys_mean := _mean(s_phys)
	var phys_p50 := _pct(s_phys, 50.0)
	var phys_p95 := _pct(s_phys, 95.0)
	var phys_peak := _max_val(s_phys)
	var eng_mean := _mean(s_engine)
	var eng_p50 := _pct(s_engine, 50.0)
	var eng_peak := _max_val(s_engine)
	var sync_mean := _mean(s_sync)
	var frm_mean := _mean(s_frame)
	var mem_mb := _read_process_rss_mb()
	var mem_delta_mb := mem_mb - bench_baseline_mem_mb

	var row := {
		"id": builder.active_demo_id,
		"name": meta.name,
		"ticks": tick_count,
		"bodies": builder.body_rids.size(),
		"dyn": builder.dynamic_body_count,
		"build_ms": build_ms,
		"phys_mean": phys_mean,
		"phys_p50": phys_p50,
		"phys_p95": phys_p95,
		"phys_peak": phys_peak,
		"eng_mean": eng_mean,
		"eng_p50": eng_p50,
		"eng_peak": eng_peak,
		"sync_mean": sync_mean,
		"frame_mean": frm_mean,
		"mem_mb": mem_mb,
		"mem_delta_mb": mem_delta_mb,
	}
	bench_results.append(row)

	var stab_str := ""
	if opt_stability and builder != null:
		var dyn_n := 0
		var sum_y := 0.0
		var min_y := 1e9
		var max_y := -1e9
		var below_floor := 0
		var sum_spd := 0.0
		var max_spd := 0.0
		var bad_nan := 0
		var sleep_n := 0
		for rid in builder.body_rids:
			var mode := PhysicsServer3D.body_get_mode(rid)
			if mode != PhysicsServer3D.BODY_MODE_RIGID:
				continue
			var xf: Transform3D = PhysicsServer3D.body_get_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM)
			var lv: Vector3 = PhysicsServer3D.body_get_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			var slp: bool = PhysicsServer3D.body_get_state(rid, PhysicsServer3D.BODY_STATE_SLEEPING)
			if not xf.origin.is_finite() or not lv.is_finite():
				bad_nan += 1
				continue
			dyn_n += 1
			var py := xf.origin.y
			sum_y += py
			if py < min_y: min_y = py
			if py > max_y: max_y = py
			if py < -0.5: below_floor += 1
			var spd := lv.length()
			sum_spd += spd
			if spd > max_spd: max_spd = spd
			if slp: sleep_n += 1
		var mean_y := (sum_y / float(dyn_n)) if dyn_n > 0 else 0.0
		var mean_spd := (sum_spd / float(dyn_n)) if dyn_n > 0 else 0.0
		stab_str = " | stab(dyn=%d meanY=%.3f minY=%.3f maxY=%.3f below=%d meanSpd=%.3f maxSpd=%.3f nan=%d slp=%d)" % [
			dyn_n, mean_y, min_y if dyn_n > 0 else 0.0, max_y if dyn_n > 0 else 0.0,
			below_floor, mean_spd, max_spd, bad_nan, sleep_n
		]

	print("[GODOT_BENCH] demo=%d engine=%s platform=%s threads=%d sleep=%d ticks=%d bodies=%d dyn=%d | phys_mean=%.3f p50=%.3f p95=%.3f peak=%.3f ms | step_mean=%.3f p50=%.3f peak=%.3f ms | sync=%.3f ms | frame=%.3f ms | build=%.2f ms | mem=%.2f MB mem_delta=%.2f MB%s" % [
		row.id, engine_label, OS.get_name(), cur_threads, 1 if allow_sleep else 0,
		row.ticks, row.bodies, row.dyn,
		row.phys_mean, row.phys_p50, row.phys_p95, row.phys_peak,
		row.eng_mean, row.eng_p50, row.eng_peak,
		row.sync_mean, row.frame_mean, row.build_ms, row.mem_mb, row.mem_delta_mb, stab_str
	])

	bench_q_idx += 1
	_start_next_bench_demo()


func _finish_auto_bench() -> void:
	bench_active = false
	var csv := "demo_id,name,engine,platform,cpu_count,threads,sleep,ticks,bodies,dynamic,build_ms,phys_mean_ms,phys_p50_ms,phys_p95_ms,phys_peak_ms,step_mean_ms,step_p50_ms,step_peak_ms,sync_mean_ms,frame_mean_ms,mem_mb,mem_delta_mb\n"
	var txt := "=== Godot-PhysicsTest Auto-Bench Summary ===\nEngine: %s (%dT, Sleep:%s) | Platform: %s\n\n" % [
		engine_label, cur_threads, "ON" if allow_sleep else "OFF", OS.get_name()
	]
	for r in bench_results:
		csv += "%d,\"%s\",\"%s\",\"%s\",%d,%d,%d,%d,%d,%d,%.3f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.2f,%.2f\n" % [
			r.id, r.name, engine_label, OS.get_name(), OS.get_processor_count(), cur_threads, 1 if allow_sleep else 0,
			r.ticks, r.bodies, r.dyn, r.build_ms,
			r.phys_mean, r.phys_p50, r.phys_p95, r.phys_peak,
			r.eng_mean, r.eng_p50, r.eng_peak, r.sync_mean, r.frame_mean, r.mem_mb, r.mem_delta_mb
		]
		txt += "[#%02d] step=%.2fms (phys=%.2fms sync=%.2fms peak=%.2fms) | frame=%.2fms\n" % [
			r.id, r.eng_mean, r.phys_mean, r.sync_mean, r.phys_peak, r.frame_mean
		]

	if opt_out != "":
		DirAccess.make_dir_recursive_absolute(opt_out)
		var csv_path := opt_out.path_join("summary.csv")
		var f := FileAccess.open(csv_path, FileAccess.WRITE)
		if f != null:
			f.store_string(csv)
			f.close()
			print("[GODOT_BENCH_CSV] %s" % csv_path)

	print("[GODOT_BENCH_DONE] count=%d engine=%s platform=%s threads=%d" % [bench_results.size(), engine_label, OS.get_name(), cur_threads])

	if summary_panel != null and summary_text != null:
		summary_text.text = txt
		summary_panel.visible = true

	if opt_quit:
		if builder != null and world_root != null:
			builder.clear(world_root)
		get_tree().quit(0)


func _exit_tree() -> void:
	if builder != null and world_root != null:
		builder.clear(world_root)


func _record_completed_step(step_end_us: int) -> void:
	if not awaiting_step_sample:
		return
	awaiting_step_sample = false
	var pure_step_ms := 0.0
	if has_forge_step_ns:
		pure_step_ms = maxf(0.0, float(ClassDB.class_call_static(&"PlayForgePhysicsBatch", &"get_last_step_ns")) * 0.000001)
	elif has_havok_step_ns:
		pure_step_ms = maxf(0.0, float(ClassDB.class_call_static(&"HavokPhysicsStats", &"get_last_step_ns")) * 0.000001)
	elif has_havok_step_us:
		pure_step_ms = maxf(0.0, float(ClassDB.class_call_static(&"HavokPhysicsStats", &"get_last_step_us")) * 0.001)
	else:
		pure_step_ms = maxf(0.0, float(step_end_us - last_phys_end_us) * 0.001)
	var step_ms := pure_step_ms + pending_query_ms
	var total_phys_ms := pure_step_ms + pending_logic_ms
	last_engine_ms = step_ms
	last_logic_ms = pending_logic_ms
	last_phys_ms = total_phys_ms
	if tick_count >= 2:
		s_engine.append(step_ms)
		s_phys.append(total_phys_ms)
		if s_phys.size() > 600:
			s_phys.remove_at(0); s_engine.remove_at(0)
		if perf_graph != null and show_graph:
			perf_graph.push_sample(step_ms, total_phys_ms, last_sync_ms)


func _physics_process(_delta: float) -> void:
	var t_enter_us := Time.get_ticks_usec()
	_record_completed_step(t_enter_us)

	if pending_bench_finish:
		PhysicsServer3D.set_active(false)
		return
	if paused and not single_step_pending:
		PhysicsServer3D.set_active(false)
		return
	PhysicsServer3D.set_active(true)
	single_step_pending = false

	var t0 := Time.get_ticks_usec()
	builder.step_demo_logic(tick_count, world_root)
	pending_logic_ms = float(Time.get_ticks_usec() - t0) * 0.001
	pending_query_ms = builder.last_query_ms

	tick_count += 1
	if bench_active and tick_count >= bench_target_ticks:
		pending_bench_finish = true

	last_phys_end_us = Time.get_ticks_usec()
	awaiting_step_sample = true


func _process(_delta: float) -> void:
	var now_us := Time.get_ticks_usec()
	_record_completed_step(now_us)

	if not is_headless and builder != null and (not paused or tick_count <= 2):
		var ts0 := Time.get_ticks_usec()
		builder.sync_transforms()
		last_sync_ms = float(Time.get_ticks_usec() - ts0) * 0.001
		if tick_count >= 2:
			s_sync.append(last_sync_ms)
			if s_sync.size() > 600:
				s_sync.remove_at(0)

	last_frame_ms = float(now_us - last_frame_us) * 0.001
	last_frame_us = now_us
	if not paused and tick_count >= 2:
		s_frame.append(last_frame_ms)
		if s_frame.size() > 600:
			s_frame.remove_at(0)

	var now_ms := Time.get_ticks_msec()
	if allow_sleep and (now_ms - last_sleep_poll_ms) >= 120:
		last_sleep_poll_ms = now_ms
		cached_sleep_count = builder.count_sleeping_bodies()
	if lbl_blast != null and lbl_blast.visible and now_ms > blast_banner_until_ms:
		lbl_blast.visible = false

	if bench_active:
		if opt_shots and not is_headless and not bench_shot_taken and tick_count >= int(bench_target_ticks * 0.65):
			bench_shot_taken = true
			_capture_screenshot(builder.active_demo_id)
		if pending_bench_finish:
			pending_bench_finish = false
			_finish_current_bench_demo()
			return

	if lbl_card_title != null:
		var fps := int(Engine.get_frames_per_second())
		var e_mean := _mean(s_engine)
		var e_p50 := _pct(s_engine, 50.0)
		var e_p95 := _pct(s_engine, 95.0)
		var iter_tag := ("%dit" % cur_havok_iters) if engine_kind == "havok" else ("%d/%d" % [cur_vel_steps, cur_pos_steps])
		lbl_card_title.text = "● %s (%dT · %s)" % [engine_label, cur_threads, iter_tag]
		lbl_card_badge.text = "%d FPS" % fps
		lbl_card_metrics.text = "%-7.2f  %-7.2f  %-7.2f  %-7.2f" % [last_engine_ms, e_mean, e_p50, e_p95]
		var extra := ("  RayHits:%d" % builder.last_ray_hits) if (builder.active_demo_id >= 69 and builder.active_demo_id <= 74) or builder.active_demo_id == 65 or builder.active_demo_id == 79 else ""
		lbl_card_bodies.text = "Bodies:%d  Sleep:%d  Build:%.1fms%s" % [builder.body_rids.size(), cached_sleep_count, build_ms, extra]
		if bench_active:
			lbl_status.text = "AUTO-BENCH [%d/%d] tick %d/%d  |  Sync:%.2fms" % [bench_q_idx + 1, bench_queue.size(), tick_count, bench_target_ticks, last_sync_ms]
		else:
			lbl_status.text = "FLY/LOOK Sticks · Hold/RMB: Charge Blast · Space: Pause · G: Graph"


func _capture_screenshot(demo_id: int) -> void:
	if opt_out == "":
		return
	var img := get_viewport().get_texture().get_image()
	if img != null:
		var path := opt_out.path_join("godot_demo_%02d.png" % demo_id)
		img.save_png(path)
		print("[GODOT_BENCH_SHOT] %s" % path)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and demo_modal_backdrop != null and demo_modal_backdrop.visible:
		_close_demo_modal()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE and demo_modal_backdrop != null and demo_modal_backdrop.visible:
			_close_demo_modal()
			return
		if event.keycode == KEY_SPACE:
			_toggle_pause()
		elif event.keycode == KEY_R:
			_load_demo_by_index(cur_demo_index)
		elif event.keycode == KEY_C:
			_reset_camera()
		elif event.keycode == KEY_G:
			_toggle_graph()
		elif event.keycode == KEY_RIGHT:
			_step_demo(1)
		elif event.keycode == KEY_LEFT:
			_step_demo(-1)


func _mean(arr: PackedFloat64Array) -> float:
	if arr.is_empty(): return 0.0
	var s := 0.0
	for v in arr: s += v
	return s / float(arr.size())


func _max_val(arr: PackedFloat64Array) -> float:
	var m := 0.0
	for v in arr:
		if v > m: m = v
	return m


func _pct(arr: PackedFloat64Array, p: float) -> float:
	if arr.is_empty(): return 0.0
	var tmp: Array[float] = []
	tmp.resize(arr.size())
	for i in range(arr.size()): tmp[i] = arr[i]
	tmp.sort()
	var idx := clampi(int(round((p / 100.0) * float(tmp.size() - 1))), 0, tmp.size() - 1)
	return tmp[idx]
