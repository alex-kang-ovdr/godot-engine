@tool
extends EditorPlugin
## PlayForge Motion Studio — Standard Godot 4.7.2 Editor Integration:
##   - Preview uses Godot's built-in 3D Viewport (_has_main_screen() == false).
##   - Scripting freely uses the center main viewport area ("Script" main screen).
##   - All 6 Motion Studio panels are separated into independent, floatable/dockable
##     EditorDock windows (available_layouts = DOCK_LAYOUT_ALL):
##       1) Motion · 에셋 & 본       (Left Upper-Right)
##       2) Motion · 인스펙터         (Right Upper-Left)
##       3) Motion · 리뷰 & Agent    (Right Bottom-Left)
##       4) Motion · 타임라인         (Bottom)
##       5) Motion · 네트워크         (Bottom)
##       6) Motion · 이벤트 & 물리    (Bottom)

const Studio = preload("res://addons/playforge_motion/ui/motion_studio.gd")
const Controller = preload("res://addons/playforge_motion/controller.gd")
const ViewportStage = preload("res://addons/playforge_motion/ui/motion_viewport_stage.gd")
const MotionFont = preload("res://addons/playforge_motion/ui/motion_font.gd")

const WORKSPACE_3D_SCENE := "res://motion_workspace_3d.tscn"
const WORKSPACE_SCRIPT := "res://motion_workspace_3d.gd"
const STAGE_NODE_NAME := "PlayForgeMotionPreview3D"

const MENU_OPEN_3D := "PlayForge Motion · 기본 3D 뷰포트 워크스페이스 열기"
const MENU_OPEN_DOCKS := "PlayForge Motion · 모든 도킹 창 복원/열기"
const MENU_OPEN_SCRIPT := "PlayForge Motion · 메인 뷰포트에서 Script 편집 열기"

const DOCK_SPECS := [
	{"key": "assets", "title": "Motion · 에셋 & 본", "layout_key": "pf_motion_assets", "slot": EditorDock.DOCK_SLOT_LEFT_UL, "icon": &"AnimationPlayer", "min_size": Vector2(250, 220)},
	{"key": "inspector", "title": "Motion · 인스펙터", "layout_key": "pf_motion_inspector", "slot": EditorDock.DOCK_SLOT_RIGHT_UL, "icon": &"Edit", "min_size": Vector2(260, 220)},
	{"key": "review_agent", "title": "Motion · 리뷰 & Agent", "layout_key": "pf_motion_review_agent", "slot": EditorDock.DOCK_SLOT_RIGHT_BL, "icon": &"History", "min_size": Vector2(260, 200)},
	{"key": "timeline", "title": "Motion · 타임라인", "layout_key": "pf_motion_timeline", "slot": EditorDock.DOCK_SLOT_BOTTOM, "icon": &"AnimationTrackGroup", "min_size": Vector2(360, 235)},
	{"key": "network", "title": "Motion · 네트워크", "layout_key": "pf_motion_network", "slot": EditorDock.DOCK_SLOT_BOTTOM, "icon": &"GraphEdit", "min_size": Vector2(360, 250)},
	{"key": "events", "title": "Motion · 이벤트 & 물리", "layout_key": "pf_motion_events", "slot": EditorDock.DOCK_SLOT_BOTTOM, "icon": &"Signal", "min_size": Vector2(360, 235)},
]

var controller: Node = null
var studio: Control = null
var docks: Dictionary = {} # key -> EditorDock
var floating_windows: Dictionary = {} # key -> Window
var active_stage: Node3D = null
var transient_stage: Node3D = null
var spatial_bar: HBoxContainer = null
var source_buttons: Dictionary = {}


static func uses_custom_main_screen() -> bool:
	return false


func _has_main_screen() -> bool:
	# Never hijack the center main screen: 3D preview uses Godot's built-in "3D" viewport,
	# and GDScript authoring uses Godot's built-in "Script" editor in the main viewport area.
	return uses_custom_main_screen()


func _get_plugin_name() -> String:
	return "Motion Studio"


func _get_plugin_icon() -> Texture2D:
	return EditorInterface.get_editor_theme().get_icon("AnimationPlayer", "EditorIcons")


func _enter_tree() -> void:
	MotionFont.install_editor_korean_fallbacks(EditorInterface.get_editor_theme())

	controller = Controller.new()
	controller.name = "PlayForgeController"
	add_child(controller)
	controller.configure(get_undo_redo())

	studio = Studio.new()
	studio.name = "MotionStudioCoordinator"
	studio.visible = false
	studio.configure_docked(controller, null)
	add_child(studio)
	studio.ensure_built()

	studio.preview_source_changed.connect(_on_preview_source_changed)
	studio.viewport_mode_requested.connect(_on_viewport_mode_requested)
	studio.dock_focus_requested.connect(_focus_dock)
	controller.changed.connect(func(): update_overlays())

	var panels: Dictionary = studio.get_dock_panels()
	for spec_raw in DOCK_SPECS:
		var spec: Dictionary = spec_raw
		var key: String = str(spec["key"])
		if not panels.has(key):
			continue
		var dock := EditorDock.new()
		dock.name = str(spec["layout_key"])
		dock.title = str(spec["title"])
		dock.layout_key = str(spec["layout_key"])
		dock.available_layouts = EditorDock.DOCK_LAYOUT_ALL
		dock.default_slot = int(spec["slot"]) as EditorDock.DockSlot
		dock.closable = true
		dock.global = true
		dock.icon_name = spec["icon"] as StringName
		var content: Control = panels[key]
		content.custom_minimum_size = spec["min_size"] as Vector2
		content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		content.size_flags_vertical = Control.SIZE_EXPAND_FILL
		dock.custom_minimum_size = spec["min_size"] as Vector2
		dock.add_child(content)
		add_dock(dock)
		docks[key] = dock

	set_input_event_forwarding_always_enabled()
	_build_spatial_toolbar()
	add_control_to_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, spatial_bar)

	add_tool_menu_item(MENU_OPEN_3D, _open_3d_workspace_scene)
	add_tool_menu_item(MENU_OPEN_DOCKS, open_all_docks)
	add_tool_menu_item(MENU_OPEN_SCRIPT, open_script_in_main_viewport)

	if not scene_changed.is_connected(_on_scene_changed):
		scene_changed.connect(_on_scene_changed)

	var is_capture: bool = OS.get_cmdline_user_args().has("--capture-editor-docks") or OS.get_cmdline_args().has("--capture-editor-docks")
	if is_capture:
		OS.low_processor_usage_mode = false
		var ed_settings := EditorInterface.get_editor_settings()
		if ed_settings != null and ed_settings.has_setting("interface/editor/update_continuously"):
			ed_settings.set_setting("interface/editor/update_continuously", true)
		var safety := Timer.new()
		safety.one_shot = true
		safety.wait_time = 35.0
		safety.autostart = true
		safety.timeout.connect(func():
			print("EDITOR_CAPTURE_SAFETY_TIMEOUT")
			get_tree().quit(0))
		add_child(safety)

	var boot_timer := Timer.new()
	boot_timer.one_shot = true
	boot_timer.wait_time = 0.65
	boot_timer.autostart = true
	boot_timer.timeout.connect(func():
		boot_timer.queue_free()
		_finish_editor_bootstrap(is_capture))
	add_child(boot_timer)


func _exit_tree() -> void:
	remove_tool_menu_item(MENU_OPEN_3D)
	remove_tool_menu_item(MENU_OPEN_DOCKS)
	remove_tool_menu_item(MENU_OPEN_SCRIPT)

	if scene_changed.is_connected(_on_scene_changed):
		scene_changed.disconnect(_on_scene_changed)

	if is_instance_valid(spatial_bar):
		remove_control_from_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, spatial_bar)
		spatial_bar.queue_free()
	spatial_bar = null
	source_buttons.clear()

	for key in floating_windows.keys():
		var fw: Window = floating_windows[key]
		if is_instance_valid(fw):
			fw.queue_free()
	floating_windows.clear()

	for key in docks.keys():
		var dock: EditorDock = docks[key]
		if is_instance_valid(dock):
			remove_dock(dock)
			dock.queue_free()
	docks.clear()

	if is_instance_valid(transient_stage):
		transient_stage.queue_free()
	transient_stage = null
	active_stage = null

	if is_instance_valid(studio):
		studio.set_external_preview_sink(null)
		studio.queue_free()
	studio = null

	if is_instance_valid(controller):
		controller.queue_free()
	controller = null


func _build_spatial_toolbar() -> void:
	spatial_bar = HBoxContainer.new()
	spatial_bar.name = "PlayForgeMotion3DBar"
	spatial_bar.add_theme_constant_override("separation", 4)
	source_buttons.clear()

	for pair in [["clip", "Clip 포즈"], ["network", "Network·RT"], ["review", "Review 비교"]]:
		var src_key: String = str(pair[0])
		var b := Button.new()
		b.text = str(pair[1])
		b.toggle_mode = true
		b.button_pressed = (src_key == "clip")
		b.tooltip_text = "Godot 기본 3D 뷰포트 미리보기 소스 전환: " + str(pair[1])
		b.pressed.connect(func():
			if is_instance_valid(studio):
				studio.set_preview_source(src_key)
			_on_preview_source_changed(src_key)
			update_overlays())
		spatial_bar.add_child(b)
		source_buttons[src_key] = b

	var focus_btn := Button.new()
	focus_btn.text = "3D 포커스"
	focus_btn.tooltip_text = "Godot 3D 뷰포트 카메라를 캐릭터 미리보기로 정렬합니다."
	focus_btn.pressed.connect(frame_3d_viewport_camera)
	spatial_bar.add_child(focus_btn)

	var hero_btn := Button.new()
	hero_btn.text = "Hero 데모"
	hero_btn.tooltip_text = "85본 스킨 Hero 데모와 9단계 제작과정(c000~c008)을 기본 3D 뷰포트에 로드합니다."
	hero_btn.pressed.connect(func():
		if is_instance_valid(studio):
			studio.load_hero_demo_replay(true)
			frame_3d_viewport_camera())
	spatial_bar.add_child(hero_btn)

	var float_menu := MenuButton.new()
	float_menu.text = "창 분리 ▾"
	float_menu.flat = false
	float_menu.tooltip_text = "원하는 Motion Studio 패널을 별도 플로팅 창으로 분리합니다."
	var popup: PopupMenu = float_menu.get_popup()
	for i in DOCK_SPECS.size():
		var sp: Dictionary = DOCK_SPECS[i]
		popup.add_item("⧉ " + str(sp["title"]), i)
	popup.id_pressed.connect(func(idx: int):
		if idx >= 0 and idx < DOCK_SPECS.size():
			var dkey: String = str((DOCK_SPECS[idx] as Dictionary)["key"])
			float_dock_to_window(dkey, Rect2i(920 - idx * 24, 96 + idx * 20, 460, 560)))
	spatial_bar.add_child(float_menu)

	var docks_btn := Button.new()
	docks_btn.text = "도킹 복원"
	docks_btn.tooltip_text = "분리·닫힌 Motion Studio 6개 도킹 창을 모두 에디터 도킹 슬롯으로 복원합니다."
	docks_btn.pressed.connect(open_all_docks)
	spatial_bar.add_child(docks_btn)

	var script_btn := Button.new()
	script_btn.text = "Script 편집 ↗"
	script_btn.tooltip_text = "중앙 메인 뷰포트 영역을 Godot 기본 Script 편집기로 전환해 스크립트를 편집합니다."
	script_btn.pressed.connect(open_script_in_main_viewport)
	spatial_bar.add_child(script_btn)


func _on_preview_source_changed(src: String) -> void:
	for k in source_buttons.keys():
		var b: Button = source_buttons[k]
		if is_instance_valid(b):
			b.set_pressed_no_signal(k == src)
	update_overlays()


func _on_viewport_mode_requested(mode: String) -> void:
	if mode == "script":
		open_script_in_main_viewport()
	else:
		switch_to_3d_viewport()


func _focus_dock(dock_key: String) -> void:
	if floating_windows.has(dock_key) and is_instance_valid(floating_windows[dock_key]):
		(floating_windows[dock_key] as Window).grab_focus()
		return
	if docks.has(dock_key):
		var d: EditorDock = docks[dock_key]
		if is_instance_valid(d):
			d.make_visible()
			if d.get_parent() is TabContainer:
				(d.get_parent() as TabContainer).current_tab = d.get_index()


func float_dock_to_window(dock_key: String, rect: Rect2i = Rect2i(980, 110, 520, 620)) -> Window:
	if not docks.has(dock_key) or not is_instance_valid(studio):
		return null
	if floating_windows.has(dock_key) and is_instance_valid(floating_windows[dock_key]):
		var existing: Window = floating_windows[dock_key]
		existing.position = rect.position
		existing.size = rect.size
		existing.show()
		return existing
	var panels: Dictionary = studio.get_dock_panels()
	if not panels.has(dock_key):
		return null
	var content: Control = panels[dock_key]
	var dock: EditorDock = docks[dock_key]
	if content.get_parent() != null:
		content.get_parent().remove_child(content)
	dock.close()

	var w := Window.new()
	w.title = dock.title + " (분리된 창)"
	w.position = rect.position
	w.size = rect.size
	w.unresizable = false
	w.wrap_controls = false
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	w.add_child(margin)
	margin.add_child(content)
	w.close_requested.connect(func(): redock_floating_window(dock_key))
	EditorInterface.get_base_control().add_child(w)
	w.show()
	floating_windows[dock_key] = w
	return w


func redock_floating_window(dock_key: String) -> void:
	if not floating_windows.has(dock_key):
		return
	var w: Window = floating_windows[dock_key]
	floating_windows.erase(dock_key)
	var panels: Dictionary = studio.get_dock_panels() if is_instance_valid(studio) else {}
	if panels.has(dock_key) and docks.has(dock_key):
		var content: Control = panels[dock_key]
		if content.get_parent() != null:
			content.get_parent().remove_child(content)
		var dock: EditorDock = docks[dock_key]
		dock.add_child(content)
		dock.make_visible()
	if is_instance_valid(w):
		w.queue_free()


func open_all_docks() -> void:
	for k in floating_windows.keys().duplicate():
		redock_floating_window(str(k))
	for key in ["network", "events", "timeline", "review_agent", "inspector", "assets"]:
		if docks.has(key):
			var d: EditorDock = docks[key]
			if is_instance_valid(d):
				d.open()
	if docks.has("assets"):
		_focus_dock("assets")
	if docks.has("inspector"):
		_focus_dock("inspector")
	if docks.has("review_agent"):
		_focus_dock("review_agent")
	if docks.has("timeline"):
		_focus_dock("timeline")


func switch_to_3d_viewport() -> void:
	var root := EditorInterface.get_edited_scene_root()
	if root == null or not (root is Node3D):
		_open_3d_workspace_scene()
		return
	EditorInterface.set_main_screen_editor("3D")
	_bind_stage_in_scene(root)
	frame_3d_viewport_camera()


func open_script_in_main_viewport(custom_script_path: String = "") -> void:
	var target_path: String = custom_script_path
	if target_path.is_empty():
		var root := EditorInterface.get_edited_scene_root()
		if root != null and root.get_script() is Script:
			var sc: Script = root.get_script()
			if not sc.resource_path.is_empty():
				target_path = sc.resource_path
	if target_path.is_empty() or not ResourceLoader.exists(target_path):
		target_path = WORKSPACE_SCRIPT
	if ResourceLoader.exists(target_path):
		var sc_res: Script = load(target_path) as Script
		if sc_res != null:
			EditorInterface.edit_script(sc_res, 1, 0, true)
	EditorInterface.set_main_screen_editor("Script")


func _open_3d_workspace_scene() -> void:
	if ResourceLoader.exists(WORKSPACE_3D_SCENE):
		EditorInterface.open_scene_from_path(WORKSPACE_3D_SCENE)
	EditorInterface.set_main_screen_editor("3D")
	call_deferred("_after_scene_opened")


func _after_scene_opened() -> void:
	var root := EditorInterface.get_edited_scene_root()
	_bind_stage_in_scene(root)
	frame_3d_viewport_camera()


func _finish_editor_bootstrap(is_capture: bool) -> void:
	var root := EditorInterface.get_edited_scene_root()
	if root == null or not (root is Node3D):
		if ResourceLoader.exists(WORKSPACE_3D_SCENE):
			EditorInterface.open_scene_from_path(WORKSPACE_3D_SCENE)
	EditorInterface.set_main_screen_editor("3D")
	open_all_docks()
	call_deferred("_after_scene_opened")
	if is_capture:
		_start_capture_sequence()


func _on_scene_changed(scene_root: Node) -> void:
	_bind_stage_in_scene(scene_root)
	if scene_root is Node3D:
		call_deferred("frame_3d_viewport_camera")


func _bind_stage_in_scene(scene_root: Node) -> void:
	if is_instance_valid(transient_stage) and transient_stage.get_parent() != scene_root:
		transient_stage.queue_free()
		transient_stage = null

	active_stage = null
	if scene_root is Node3D:
		var found: Node = scene_root.find_child(STAGE_NODE_NAME, true, false)
		if found is Node3D and found.has_method("show_pose"):
			active_stage = found as Node3D
		elif scene_root.scene_file_path == WORKSPACE_3D_SCENE or scene_root.scene_file_path.is_empty():
			transient_stage = ViewportStage.new()
			transient_stage.name = STAGE_NODE_NAME
			scene_root.add_child(transient_stage)
			active_stage = transient_stage

	if is_instance_valid(studio):
		studio.set_external_preview_sink(active_stage)
	update_overlays()


func frame_3d_viewport_camera() -> void:
	var vp: SubViewport = EditorInterface.get_editor_viewport_3d(0)
	if vp == null or vp.size.x < 64 or vp.size.y < 64:
		return
	var cam: Camera3D = vp.get_camera_3d()
	if cam == null:
		return
	var focus := Vector3(0.0, 0.96, 0.0)
	if is_instance_valid(active_stage):
		focus = active_stage.global_position + Vector3(0.0, 0.96, 0.0)
	var cam_pos := focus + Vector3(1.12, 0.48, 2.45)
	cam.look_at_from_position(cam_pos, focus, Vector3.UP)
	update_overlays()


func _handles(object: Object) -> bool:
	if object == null:
		return false
	if object == active_stage:
		return true
	var root := EditorInterface.get_edited_scene_root()
	return object == root and is_instance_valid(active_stage)


func _forward_3d_gui_input(viewport_camera: Camera3D, event: InputEvent) -> int:
	if not is_instance_valid(active_stage) or viewport_camera == null:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and not mb.alt_pressed:
			var origin: Vector3 = viewport_camera.project_ray_origin(mb.position)
			var dir: Vector3 = viewport_camera.project_ray_normal(mb.position)
			var picked: String = str(active_stage.call("pick_bone_ray", origin, dir, 0.09))
			if not picked.is_empty():
				active_stage.emit_signal("bone_selected", picked)
				update_overlays()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _forward_3d_draw_over_viewport(overlay: Control) -> void:
	if not is_instance_valid(active_stage) or overlay == null:
		return
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return
	var hud: Dictionary = active_stage.call("get_hud_metadata") if active_stage.has_method("get_hud_metadata") else {}
	var mode_str: String = str(hud.get("mode", "AUTHOR"))
	var clip_str: String = str(hud.get("clip_name", ""))
	var frame_val: int = int(hud.get("frame", 0))
	var sel_bone: String = str(active_stage.call("get_selected_bone")) if active_stage.has_method("get_selected_bone") else ""
	var bones_cnt: int = int(active_stage.call("get_bone_count")) if active_stage.has_method("get_bone_count") else 0

	var box_w: float = 310.0
	var box_h: float = 54.0
	var x0: float = maxf(12.0, overlay.size.x - box_w - 14.0)
	var y0: float = 12.0
	overlay.draw_rect(Rect2(x0, y0, box_w, box_h), Color(0.07, 0.13, 0.16, 0.82), true)
	overlay.draw_rect(Rect2(x0, y0, box_w, box_h), Color(0.35, 0.58, 0.54, 0.85), false, 1.0)
	overlay.draw_string(font, Vector2(x0 + 10.0, y0 + 19.0), "MOTION 3D  ·  %s  ·  %s (%03df)" % [mode_str, clip_str, frame_val], HORIZONTAL_ALIGNMENT_LEFT, box_w - 20.0, 12, Color("a6e3c9"))
	var sub_txt: String = "선택 본: %s  ·  %d본 (클릭으로 본 선택)" % [sel_bone if not sel_bone.is_empty() else "없음", bones_cnt]
	overlay.draw_string(font, Vector2(x0 + 10.0, y0 + 39.0), sub_txt, HORIZONTAL_ALIGNMENT_LEFT, box_w - 20.0, 11, Color("e7bf78"))


func _save_external_data() -> void:
	if is_instance_valid(controller) and controller.saved_path != "":
		controller.save_session(controller.saved_path)


func _save_editor_shot_sync(filename: String) -> void:
	RenderingServer.force_draw(false)
	var abs_dir: String = ProjectSettings.globalize_path("res://docs/screenshots_editor_docks")
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var img: Image = get_window().get_texture().get_image()
	if img != null and not img.is_empty():
		var err: int = img.save_png(abs_dir.path_join(filename))
		print("EDITOR_DOCK_SHOT: %s (%dx%d) err=%d" % [filename, img.get_width(), img.get_height(), err])


var _cap_phase: int = 0

func _start_capture_sequence() -> void:
	get_window().size = Vector2i(1600, 960)
	_cap_phase = 0
	var step_timer := Timer.new()
	step_timer.wait_time = 0.85
	step_timer.autostart = true
	step_timer.timeout.connect(func(): _advance_capture_phase(step_timer))
	add_child(step_timer)


func _advance_capture_phase(step_timer: Timer) -> void:
	var fs := EditorInterface.get_resource_filesystem()
	if fs != null and fs.is_scanning():
		return
	var sel := EditorInterface.get_selection()
	if sel != null:
		sel.clear()

	match _cap_phase:
		0:
			if is_instance_valid(studio):
				studio.load_hero_demo_replay(false)
				studio.controller.review("")
				studio.set_preview_source("clip")
				studio.frame = 9.0
				studio._refresh()
			EditorInterface.set_main_screen_editor("3D")
			open_all_docks()
			frame_3d_viewport_camera()
			_cap_phase = 1
		1:
			frame_3d_viewport_camera()
			_save_editor_shot_sync("01_godot_3d_viewport_and_split_docks.png")
			if is_instance_valid(studio):
				studio.set_preview_source("network")
				studio._toggle_runtime_mode()
				studio._trigger_runtime_state("run")
				for _i in 10:
					studio._step_runtime_preview(1.0 / 60.0)
				if is_instance_valid(studio.inspector_tabs):
					studio.inspector_tabs.current_tab = 1
			_focus_dock("network")
			_focus_dock("inspector")
			frame_3d_viewport_camera()
			_cap_phase = 2
		2:
			frame_3d_viewport_camera()
			_save_editor_shot_sync("02_godot_3d_viewport_network_runtime_dock.png")
			if is_instance_valid(studio):
				if studio.runtime_mode:
					studio._toggle_runtime_mode()
				studio.controller.review("c007")
				studio.set_preview_source("review")
				studio._refresh()
			_focus_dock("review_agent")
			_focus_dock("timeline")
			float_dock_to_window("inspector", Rect2i(960, 92, 360, 560))
			frame_3d_viewport_camera()
			_cap_phase = 3
		3:
			frame_3d_viewport_camera()
			_save_editor_shot_sync("03_godot_3d_viewport_review_and_floating_dock.png")
			redock_floating_window("inspector")
			open_script_in_main_viewport(WORKSPACE_SCRIPT)
			_focus_dock("assets")
			_focus_dock("inspector")
			_focus_dock("timeline")
			_cap_phase = 4
		_:
			_save_editor_shot_sync("04_godot_script_editor_in_main_viewport.png")
			step_timer.stop()
			step_timer.queue_free()
			var builder = load("res://samples/hero/hero_demo_builder.gd")
			if builder != null and builder.has_method("clear_caches"):
				builder.clear_caches()
			get_tree().quit(0)
