@tool
extends RefCounted

# Session controller for a single MotionStudio instance inside the Godot Editor.
# Can be seamlessly mounted either:
#   1) Docked as its own tab next to Godot's Scene Tabs (`[비었음] x | + | [Motion Studio ↗ x]`)
#      inside the Main Viewport host container, OR
#   2) UnDocked into a real independent native OS `Window` (zero reload, preserves actor/graph/lock).

var host: SubViewportContainer
var viewport: SubViewport
var studio
var floating_window: Window
var tab_button_box: PanelContainer
var tab_select_btn: Button
var tab_undock_btn: Button
var tab_close_btn: Button

var title: String = "Motion Studio"
var file_label: String = ""
var slot_index: int = 1
var is_docked: bool = true
var is_active_docked: bool = false
var play_after := false
var applied := 0

var _drag_armed: bool = false
var _drag_start_pos: Vector2 = Vector2.ZERO

signal select_requested(session)
signal undock_toggle_requested(session)
signal maximize_toggle_requested(session)
signal close_requested(session)
signal play_main_requested

func setup(file: String, p_slot_index := 1, p_dock_in_main := true) -> void:
	slot_index = p_slot_index
	file_label = file
	is_docked = p_dock_in_main
	title = "Motion Studio - " + file if file != "" else "Motion Studio"

	host = SubViewportContainer.new()
	host.name = "MotionStudioHost_%d" % slot_index
	host.stretch = true
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.size_flags_vertical = Control.SIZE_EXPAND_FILL

	viewport = SubViewport.new()
	viewport.gui_embed_subwindows = true
	viewport.own_world_3d = true
	host.add_child(viewport)

	studio = preload("res://addons/motion_studio/map_studio.gd").new()
	viewport.add_child(studio)
	studio.action_applied.connect(count_action)
	studio.document_changed.connect(update_title)
	studio.replay_finished.connect(finished)
	if studio.has_signal("editor_dock_toggle_requested"):
		studio.editor_dock_toggle_requested.connect(func(): undock_toggle_requested.emit(self))
	if studio.has_signal("editor_maximize_toggle_requested"):
		studio.editor_maximize_toggle_requested.connect(func(): maximize_toggle_requested.emit(self))
	if studio.has_signal("editor_play_main_requested"):
		studio.editor_play_main_requested.connect(func(): play_main_requested.emit())

func build_tab_widget(theme_base: Control) -> PanelContainer:
	tab_button_box = PanelContainer.new()
	tab_button_box.name = "MotionStudioTab_%d" % slot_index
	tab_button_box.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 2)
	tab_button_box.add_child(hbox)

	tab_select_btn = Button.new()
	tab_select_btn.flat = true
	tab_select_btn.focus_mode = Control.FOCUS_NONE
	tab_select_btn.text = title
	tab_select_btn.tooltip_text = title + "\n클릭: 활성화 · 밖으로 드래그 또는 ↗ 버튼: UnDock (별도 창 분리)"
	if is_instance_valid(theme_base) and theme_base.has_theme_icon("AnimationPlayer", "EditorIcons"):
		tab_select_btn.icon = theme_base.get_theme_icon("AnimationPlayer", "EditorIcons")
	tab_select_btn.pressed.connect(func(): select_requested.emit(self))
	tab_select_btn.gui_input.connect(_on_tab_btn_gui_input)
	hbox.add_child(tab_select_btn)

	tab_undock_btn = Button.new()
	tab_undock_btn.flat = true
	tab_undock_btn.focus_mode = Control.FOCUS_NONE
	tab_undock_btn.text = "↗"
	tab_undock_btn.custom_minimum_size = Vector2(22, 0)
	tab_undock_btn.tooltip_text = "UnDock · 별도 창으로 떼어내기 (Ctrl+Shift+U)"
	tab_undock_btn.pressed.connect(func(): undock_toggle_requested.emit(self))
	hbox.add_child(tab_undock_btn)

	tab_close_btn = Button.new()
	tab_close_btn.flat = true
	tab_close_btn.focus_mode = Control.FOCUS_NONE
	tab_close_btn.text = "×"
	tab_close_btn.custom_minimum_size = Vector2(22, 0)
	tab_close_btn.tooltip_text = "Motion Studio 탭 닫기"
	tab_close_btn.pressed.connect(func(): close_requested.emit(self))
	hbox.add_child(tab_close_btn)

	update_tab_visual(is_active_docked)
	return tab_button_box

func _on_tab_btn_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_drag_armed = true
			_drag_start_pos = event.global_position
		else:
			_drag_armed = false
	elif event is InputEventMouseMotion and _drag_armed:
		if event.global_position.distance_to(_drag_start_pos) > 36.0:
			_drag_armed = false
			if is_docked:
				undock_toggle_requested.emit(self)

func update_tab_visual(active: bool) -> void:
	is_active_docked = active
	if not is_instance_valid(tab_button_box):
		return
	var sb := StyleBoxFlat.new()
	sb.content_margin_left = 8
	sb.content_margin_right = 4
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	sb.corner_radius_top_left = 4
	sb.corner_radius_top_right = 4
	if active:
		sb.bg_color = Color("#242b38")
		sb.border_width_top = 2
		sb.border_color = Color("#4c9eff")
	else:
		sb.bg_color = Color("#181d26")
		sb.border_width_top = 1
		sb.border_color = Color("#2a3240")
	tab_button_box.add_theme_stylebox_override("panel", sb)
	if is_instance_valid(tab_select_btn):
		tab_select_btn.add_theme_color_override("font_color", Color("#e8f0ff") if active else Color("#95a3b8"))

func update_title() -> void:
	if not is_instance_valid(studio):
		return
	var fname: String = str(studio.history.file_name)
	var suffix := fname if fname != "" else (file_label if file_label != "" else "Untitled")
	title = "Motion Studio - " + suffix
	if is_instance_valid(tab_select_btn):
		tab_select_btn.text = title
	if is_instance_valid(floating_window):
		floating_window.title = title
	sync_host_state()

func is_floating() -> bool:
	return (not is_docked) and is_instance_valid(floating_window)

func is_view_maximized() -> bool:
	if is_floating():
		return DisplayServer.window_get_mode(floating_window.get_window_id()) == DisplayServer.WINDOW_MODE_MAXIMIZED
	return EditorInterface.is_distraction_free_mode_enabled()

func sync_host_state() -> void:
	if is_instance_valid(studio) and studio.has_method("sync_editor_host_state"):
		studio.sync_editor_host_state(is_docked, is_view_maximized())

func configure_floating_window(win_size := Vector2i(1440, 860)) -> void:
	if not is_instance_valid(floating_window):
		return
	floating_window.title = title
	var base := EditorInterface.get_base_control()
	var base_win := base.get_window() if is_instance_valid(base) else null
	var scr := DisplayServer.window_get_current_screen(base_win.get_window_id()) if is_instance_valid(base_win) else 0
	var usable := DisplayServer.screen_get_usable_rect(scr)
	var target_size := win_size
	if usable.size.x > 0 and usable.size.y > 0:
		target_size = Vector2i(mini(win_size.x, usable.size.x - 40), mini(win_size.y, usable.size.y - 60))
		floating_window.size = target_size
		floating_window.position = usable.position + (usable.size - target_size) / 2
	else:
		floating_window.size = target_size
	sync_host_state()

func count_action(_id) -> void:
	applied += 1
	if applied % 10 == 0:
		print("MotionStudio ", applied, " / ", studio.events.size())

func replay() -> void:
	if not is_instance_valid(studio) or studio.replaying:
		return
	applied = 0
	studio.failure = ""
	studio.begin_replay()
	if not studio.replaying:
		play_after = false
		push_error(studio.failure)
		return
	print("MotionStudio replay ", studio.events.size(), " steps")

func finished() -> void:
	var complete: bool = is_instance_valid(studio) and not studio.failure and applied == studio.events.size()
	print("MotionStudio applied ", applied, " / ", studio.events.size(), " ", studio.failure)
	if complete and play_after:
		play.call_deferred()
	play_after = false

func play() -> void:
	play_main_requested.emit()

func dispose() -> void:
	if is_instance_valid(studio):
		if studio.lease_role == "WRITER" and studio.history.file_name != "":
			studio.release_file_lock("window_closed")
	if is_instance_valid(tab_button_box):
		if tab_button_box.get_parent():
			tab_button_box.get_parent().remove_child(tab_button_box)
		tab_button_box.queue_free()
		tab_button_box = null
	if is_instance_valid(host):
		if host.get_parent():
			host.get_parent().remove_child(host)
		host.queue_free()
		host = null
	if is_instance_valid(floating_window):
		if floating_window.get_parent():
			floating_window.get_parent().remove_child(floating_window)
		floating_window.queue_free()
		floating_window = null
	studio = null
	viewport = null
