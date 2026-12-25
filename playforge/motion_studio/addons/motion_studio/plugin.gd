@tool
extends EditorPlugin

const MotionTab = preload("motion_tab.gd")
const History = preload("res://addons/motion_studio/map_history.gd")
const MotionExportPluginClass = preload("res://addons/motion_studio/cook/motion_export_plugin.gd")

const MENU_OPEN_TAB := "MotionStudio · 메인 뷰포트 탭으로 열기 (Scene Tab 옆)"
const MENU_OPEN_WINDOW := "MotionStudio · UnDock 별도 OS 창 (동일 에디터 프로세스)"
const MENU_OPEN_STANDALONE_PROC := "MotionStudio · Dev 독립 프로세스 실행 (Read-Only Runtime Link)"
const MENU_UNDOCK_ACTIVE := "MotionStudio · 활성 탭 UnDock / Dock 전환 (Ctrl+Shift+U)"
const MENU_OPEN_FILE := "MotionStudio · 비헤이비어 파일 열기..."

var sessions: Array = []
var active_docked_session = null
var untitled := 0
var _export_plugin: EditorExportPlugin

# References to Godot Editor's Scene Tabs + Main Viewport container (read-only hooks, restored on exit)
var _main_screen: Control
var _srt_vbox: VBoxContainer
var _scene_tabs_node: Control
var _scene_tab_bar: TabBar
var _scene_add_btn: Button
var _motion_tab_strip: HBoxContainer
var _motion_viewport_host: PanelContainer
var _last_strip_x: float = -1.0

func _enter_tree():
	_export_plugin = MotionExportPluginClass.new()
	add_export_plugin(_export_plugin)
	add_tool_menu_item(MENU_OPEN_TAB, open_main_viewport_tab)
	add_tool_menu_item(MENU_OPEN_WINDOW, open_new_window)
	add_tool_menu_item(MENU_OPEN_STANDALONE_PROC, launch_dev_standalone_process)
	add_tool_menu_item(MENU_UNDOCK_ACTIVE, toggle_undock_active_tab)
	add_tool_menu_item(MENU_OPEN_FILE, choose_file)
	main_screen_changed.connect(_on_editor_main_screen_changed)
	_ensure_editor_viewport_hooks.call_deferred()
	open_startup.call_deferred()

func _process(_delta: float) -> void:
	if is_instance_valid(_motion_tab_strip) and _motion_tab_strip.visible:
		_sync_tab_strip_position()

func _ensure_editor_viewport_hooks() -> bool:
	if is_instance_valid(_motion_viewport_host) and is_instance_valid(_motion_tab_strip):
		return true
	var base := EditorInterface.get_base_control()
	if not is_instance_valid(base):
		return false
	_scene_tabs_node = _find_first_class(base, "EditorSceneTabs") as Control
	if not is_instance_valid(_scene_tabs_node):
		print("HOOK_DEBUG: EditorSceneTabs not found under base_control")
		return false
	var parent := _scene_tabs_node.get_parent()
	if not (parent is VBoxContainer):
		print("HOOK_DEBUG: EditorSceneTabs parent is ", parent.get_class() if parent else "null")
		return false
	_srt_vbox = parent as VBoxContainer
	# Pick the main viewport Control sibling right after EditorSceneTabs inside `_srt_vbox`
	_main_screen = null
	var seen_tabs := false
	for sib in _srt_vbox.get_children():
		if sib == _scene_tabs_node:
			seen_tabs = true
			continue
		if seen_tabs and sib is Control and sib != _motion_viewport_host:
			_main_screen = sib as Control
			break
	if not is_instance_valid(_main_screen):
		print("HOOK_DEBUG: no viewport Control sibling after EditorSceneTabs")
		return false

	_scene_tab_bar = _find_first_class(_scene_tabs_node, "TabBar") as TabBar
	if not is_instance_valid(_scene_tab_bar):
		return false
	for c in _scene_tab_bar.get_children():
		if c is Button:
			_scene_add_btn = c as Button
			break

	if not _scene_tab_bar.tab_changed.is_connected(_on_scene_tab_selected):
		_scene_tab_bar.tab_changed.connect(_on_scene_tab_selected)
	if not _scene_tab_bar.gui_input.is_connected(_on_scene_tab_bar_gui_input):
		_scene_tab_bar.gui_input.connect(_on_scene_tab_bar_gui_input)
	if not _scene_tab_bar.resized.is_connected(_sync_tab_strip_position):
		_scene_tab_bar.resized.connect(_sync_tab_strip_position)
	if is_instance_valid(_scene_add_btn) and not _scene_add_btn.pressed.is_connected(_on_scene_add_pressed):
		_scene_add_btn.pressed.connect(_on_scene_add_pressed)

	# Create our tab strip right inside EditorSceneTabs's TabBar, positioned immediately after `[비었음] x | +`
	_motion_tab_strip = HBoxContainer.new()
	_motion_tab_strip.name = "MotionStudioSceneTabStrip"
	_motion_tab_strip.add_theme_constant_override("separation", 4)
	_motion_tab_strip.visible = false
	_scene_tab_bar.add_child(_motion_tab_strip)

	# Create our dedicated Main Viewport host sibling inside `srt` VBoxContainer
	_motion_viewport_host = PanelContainer.new()
	_motion_viewport_host.name = "MotionStudioViewportHost"
	_motion_viewport_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_motion_viewport_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_motion_viewport_host.custom_minimum_size = Vector2(0, 80)
	var host_sb := StyleBoxFlat.new()
	host_sb.bg_color = Color("#12161e")
	host_sb.content_margin_left = 0
	host_sb.content_margin_right = 0
	host_sb.content_margin_top = 0
	host_sb.content_margin_bottom = 0
	_motion_viewport_host.add_theme_stylebox_override("panel", host_sb)
	_motion_viewport_host.visible = false
	_srt_vbox.add_child(_motion_viewport_host)
	return true

func _find_first_class(node: Node, cls_name: String) -> Node:
	if node.get_class() == cls_name:
		return node
	for c in node.get_children():
		var found := _find_first_class(c, cls_name)
		if found != null:
			return found
	return null

func _sync_tab_strip_position() -> void:
	if not is_instance_valid(_motion_tab_strip) or not is_instance_valid(_scene_tab_bar):
		return
	var target_x: float = 8.0
	if is_instance_valid(_scene_add_btn) and _scene_add_btn.get_parent() == _scene_tab_bar:
		target_x = _scene_add_btn.position.x + _scene_add_btn.size.x + 6.0
	elif _scene_tab_bar.tab_count > 0:
		var last_rect: Rect2 = _scene_tab_bar.get_tab_rect(_scene_tab_bar.tab_count - 1)
		target_x = last_rect.position.x + last_rect.size.x + 36.0
	var h: float = maxf(24.0, _scene_tab_bar.size.y)
	if absf(target_x - _last_strip_x) > 0.5 or absf(_motion_tab_strip.size.y - h) > 0.5:
		_last_strip_x = target_x
		_motion_tab_strip.position = Vector2(target_x, 0.0)
		_motion_tab_strip.size = Vector2(_motion_tab_strip.get_combined_minimum_size().x, h)

func _on_scene_tab_selected(_idx: int) -> void:
	if active_docked_session != null:
		_show_scene_viewport()

func _on_scene_add_pressed() -> void:
	if active_docked_session != null:
		_show_scene_viewport()

func _on_editor_main_screen_changed(_screen_name: String) -> void:
	# Switching top 2D/3D/Script/Game/AssetLib returns to Godot's scene main screen cleanly
	if active_docked_session != null:
		_show_scene_viewport()

func _on_scene_tab_bar_gui_input(event: InputEvent) -> void:
	if active_docked_session == null:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var hovered: int = _scene_tab_bar.get_tab_idx_at_point(event.position)
		if hovered >= 0:
			_show_scene_viewport()

func _show_scene_viewport() -> void:
	if active_docked_session != null and is_instance_valid(active_docked_session.tab_button_box):
		active_docked_session.update_tab_visual(false)
	active_docked_session = null
	if is_instance_valid(_motion_viewport_host):
		_motion_viewport_host.visible = false
	if is_instance_valid(_main_screen):
		_main_screen.visible = true
	for s in sessions:
		if s.is_docked:
			s.update_tab_visual(false)
			if is_instance_valid(s.host):
				s.host.visible = false

func _activate_docked_session(session) -> void:
	if session == null or not session.is_docked:
		return
	if not _ensure_editor_viewport_hooks():
		return
	active_docked_session = session
	for s in sessions:
		if s.is_docked:
			var is_me: bool = (s == session)
			s.update_tab_visual(is_me)
			if is_instance_valid(s.host):
				s.host.visible = is_me
	if is_instance_valid(_main_screen):
		_main_screen.visible = false
	if is_instance_valid(_motion_viewport_host):
		_motion_viewport_host.visible = true
	if is_instance_valid(_motion_tab_strip):
		_motion_tab_strip.visible = _has_any_docked_session()
		_last_strip_x = -1.0
		_sync_tab_strip_position()
	session.sync_host_state()
	if is_instance_valid(session.studio) and session.studio.has_method("mark_viewport_dirty"):
		session.studio.mark_viewport_dirty.call_deferred()

func _has_any_docked_session() -> bool:
	for s in sessions:
		if s.is_docked:
			return true
	return false

func _refresh_tab_strip_visibility() -> void:
	if not is_instance_valid(_motion_tab_strip):
		return
	var any_docked := _has_any_docked_session()
	_motion_tab_strip.visible = any_docked
	if any_docked:
		_last_strip_x = -1.0
		_sync_tab_strip_position()

func choose_file():
	var picker := EditorFileDialog.new()
	picker.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	picker.access = EditorFileDialog.ACCESS_RESOURCES
	picker.filters = PackedStringArray(["*.json ; MotionStudio"])
	EditorInterface.get_base_control().add_child(picker)
	picker.current_dir = History.DIR
	picker.file_selected.connect(func(path):
		if path.get_base_dir().trim_suffix("/") == History.DIR.trim_suffix("/"):
			open_document(path.get_file(), false, false, true)
		else:
			push_warning("Maps/History 폴더에서 비헤이비어 이력을 선택하세요.")
		picker.queue_free())
	picker.canceled.connect(picker.queue_free)
	picker.popup_centered_clamped(Vector2i(780, 520))

func open_startup():
	while EditorInterface.get_resource_filesystem().is_scanning():
		await get_tree().process_frame
		if not is_inside_tree():
			return
	_ensure_editor_viewport_hooks()
	var user_args := OS.get_cmdline_user_args()
	if "--verify-editor-addon" in user_args:
		_run_editor_addon_verification.call_deferred()
		return
	var start_floating := "--motion-floating" in user_args
	var start_maximize := "--motion-maximize" in user_args
	var session = null
	for arg in user_args:
		if arg.begins_with("--motion="):
			session = open_document(arg.trim_prefix("--motion="), false, false, not start_floating)
	if session != null and start_maximize:
		await get_tree().process_frame
		toggle_maximize_view(session, true)
	if session == null or "--replay-history" not in user_args:
		return
	await get_tree().create_timer(0.6).timeout
	if session in sessions:
		session.play_after = "--play-after-replay" in user_args
		session.replay()

func _capture_editor_shot(out_dir: String, fname: String):
	for _i in 8:
		await get_tree().process_frame
	var base := EditorInterface.get_base_control()
	if not is_instance_valid(base) or not base.get_viewport():
		return
	var img := base.get_viewport().get_texture().get_image()
	if img:
		DirAccess.make_dir_recursive_absolute(out_dir)
		var path := out_dir.path_join(fname)
		var err := img.save_png(path)
		print("EDITOR_SHOT ", fname, " ", img.get_width(), "x", img.get_height(), " err=", err)

func _capture_session_window_shot(session, out_dir: String, fname: String):
	for _i in 10:
		await get_tree().process_frame
	var win: Window = session.floating_window if session != null else null
	var img: Image = win.get_texture().get_image() if (is_instance_valid(win) and win.get_texture()) else null
	if not img:
		await _capture_editor_shot(out_dir, fname)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	var path := out_dir.path_join(fname)
	var err := img.save_png(path)
	print("UNDOCK_WINDOW_SHOT ", fname, " ", img.get_width(), "x", img.get_height(), " floating=", session.is_floating(), " err=", err)

func _resolve_first_history_file() -> String:
	var configured: String = str(ProjectSettings.get_setting("motion_studio/history", ""))
	if configured != "" and FileAccess.file_exists(History.DIR.path_join(configured)):
		return configured
	var dir_abs := ProjectSettings.globalize_path(History.DIR)
	if DirAccess.dir_exists_absolute(dir_abs):
		var files := Array(DirAccess.get_files_at(dir_abs))
		files.sort()
		for fn in files:
			if str(fn).ends_with(".json"):
				return str(fn)
	return ""

func _run_editor_addon_verification():
	var ev_dir := ProjectSettings.globalize_path("res://../../test-results/separated_gallery")
	if not DirAccess.dir_exists_absolute(ev_dir.get_base_dir()):
		ev_dir = ProjectSettings.globalize_path("res://test-results/editor_verify")
	var pre_locks_abs := ProjectSettings.globalize_path("res://Maps/History/.locks")
	if DirAccess.dir_exists_absolute(pre_locks_abs):
		for lf in DirAccess.get_files_at(pre_locks_abs):
			DirAccess.remove_absolute(pre_locks_abs.path_join(lf))
	for _i in 10:
		await get_tree().process_frame

	# 1. Clean Editor startup: NO stray tabs until opened
	if not sessions.is_empty():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: expected 0 sessions on clean startup")
		get_tree().quit(1)
		return

	# 2. Open docked as its OWN tab next to `[비었음] x | +` in EditorSceneTabs
	var tab1 = open_main_viewport_tab()
	for _i in 12:
		await get_tree().process_frame
	if tab1 == null or not tab1.is_docked or tab1.is_floating():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 expected docked next to Scene Tabs")
		get_tree().quit(1)
		return
	if not is_instance_valid(tab1.tab_button_box) or not tab1.tab_button_box.is_visible_in_tree():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: Motion Studio tab widget not visible next to Scene Tabs")
		get_tree().quit(1)
		return
	if not is_instance_valid(_motion_viewport_host) or not _motion_viewport_host.visible or _main_screen.visible:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: MotionStudio viewport host not active in Main Viewport")
		get_tree().quit(1)
		return
	var s1 = tab1.studio
	if s1.history.file_name != "" and (s1.lease_role != "WRITER" or s1.lease_fencing_token < 1):
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 expected WRITER lock, got ", s1.lease_role)
		get_tree().quit(1)
		return
	await _capture_editor_shot(ev_dir, "editor_01_main_viewport_tab.png")

	# 2b. Verify clicking `[비었음]` scene tab switches cleanly back to normal Godot viewport, and clicking Motion Studio tab returns
	_show_scene_viewport()
	for _i in 4:
		await get_tree().process_frame
	if not _main_screen.visible or _motion_viewport_host.visible:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: switching back to Scene Tab failed")
		get_tree().quit(1)
		return
	_activate_docked_session(tab1)
	for _i in 4:
		await get_tree().process_frame
	if _main_screen.visible or not _motion_viewport_host.visible:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: switching back to Motion Studio tab failed")
		get_tree().quit(1)
		return

	# 3. Toggle Maximize ("크게 보기" - Distraction-Free Full Editor Expand) & 3D Viewport 100% Expand
	toggle_maximize_view(tab1, true)
	for _i in 8:
		await get_tree().process_frame
	if not EditorInterface.is_distraction_free_mode_enabled():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: toggle_maximize_view(true) did not enable distraction-free mode")
		get_tree().quit(1)
		return
	await _capture_editor_shot(ev_dir, "editor_02_maximized_view.png")
	s1.toggle_viewport_expand(true)
	for _i in 6:
		await get_tree().process_frame
	if not s1.is_viewport_expanded():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: toggle_viewport_expand(true) failed")
		get_tree().quit(1)
		return
	await _capture_editor_shot(ev_dir, "editor_03_3d_viewport_expanded.png")
	s1.toggle_viewport_expand(false)
	toggle_maximize_view(tab1, false)
	for _i in 6:
		await get_tree().process_frame

	# 4. Real UnDock via button signal (simulating exact user click on `↗ UnDock`) -> Separate Native OS Window!
	tab1.tab_undock_btn.pressed.emit()
	for _i in 12:
		await get_tree().process_frame
	if not tab1.is_floating() or not is_instance_valid(tab1.floating_window) or not tab1.floating_window.visible:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: UnDock button click did not spawn visible floating Window")
		get_tree().quit(1)
		return
	var base_wid: int = EditorInterface.get_base_control().get_window().get_window_id()
	var float_wid: int = tab1.floating_window.get_window_id()
	if float_wid == base_wid:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: UnDocked window shares Editor window id (not a separate OS window)")
		get_tree().quit(1)
		return
	if not _main_screen.visible or _motion_viewport_host.visible:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: Editor scene viewport did not restore after UnDock")
		get_tree().quit(1)
		return
	await _capture_session_window_shot(tab1, ev_dir, "editor_04_floating_window.png")

	# 4b. Re-Dock back into Scene Tab bar via `⊞ Dock (메인 탭)` button signal
	s1.btn_dock_toggle.pressed.emit()
	for _i in 10:
		await get_tree().process_frame
	if tab1.is_floating() or not tab1.is_docked or not _motion_viewport_host.visible or not tab1.tab_button_box.is_visible_in_tree():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: Re-Dock back to Scene Tab bar failed")
		get_tree().quit(1)
		return

	# 5. Multi-instance LOCKED_RO / Unlock / Steal verification
	var doc_file: String = str(s1.history.file_name)
	if doc_file != "":
		var tab2 = open_multi_instance_tab()
		for _i in 10:
			await get_tree().process_frame
		if tab2 == null or sessions.size() < 2:
			printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab2 failed to open")
			get_tree().quit(1)
			return
		var s2 = tab2.studio
		if s2.lease_role != "LOCKED_RO":
			printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab2 expected LOCKED_RO, got ", s2.lease_role)
			get_tree().quit(1)
			return
		s2.request_file_unlock("Editor Tab #2 Request")
		s1._poll_collab_locks()
		_activate_docked_session(tab1)
		if not s1.collab_banner.visible:
			printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 collab banner did not appear")
			get_tree().quit(1)
			return
		var tok1: int = s1.lease_fencing_token
		s1.respond_to_unlock_request(true)
		if s1.lease_role != "LOCKED_RO" or not s2.acquire_file_lock(false) or s2.lease_fencing_token <= tok1:
			printerr("PC_GODOT_EDITOR_ADDON_FAIL: lock handoff failed")
			get_tree().quit(1)
			return
		var stale_tok: int = s2.lease_fencing_token
		s1.force_steal_file_lock()
		var stale_save: Dictionary = s2.history.save_atomic(s2.doc_sync, doc_file, s2.studio_id, stale_tok)
		if bool(stale_save.get("ok", true)) or str(stale_save.get("error_code", "")) != "LEASE_STOLEN":
			printerr("PC_GODOT_EDITOR_ADDON_FAIL: stale token save should be rejected with LEASE_STOLEN")
			get_tree().quit(1)
			return
		_on_session_closed(tab2)
		for _i in 4:
			await get_tree().process_frame
		s1.doc_sync.release_lease(doc_file, "")
		var locks_abs := ProjectSettings.globalize_path("res://Maps/History/.locks")
		if DirAccess.dir_exists_absolute(locks_abs):
			for lf in DirAccess.get_files_at(locks_abs):
				DirAccess.remove_absolute(locks_abs.path_join(lf))
			DirAccess.remove_absolute(locks_abs)

	print("PC_GODOT_EDITOR_ADDON_PASS scene_tab_sibling=true real_os_undock=true redock=true maximize=true")
	get_tree().quit(0)

func open_main_viewport_tab():
	return open_document(_resolve_first_history_file(), false, false, true)

func open_new_window():
	return open_document(_resolve_first_history_file(), false, false, false)

func launch_dev_standalone_process() -> int:
	# Spawns a truly separate OS process (Dev-only Read-Only Runtime Link), distinct from in-editor UnDock Window.
	var proj_dir := ProjectSettings.globalize_path("res://")
	var exe := OS.get_executable_path()
	var args := PackedStringArray([
		"--path", proj_dir,
		"--script", "res://addons/motion_studio/tools/open_history.gd",
		"--",
		"--dev-standalone",
		"--read-only-link",
		"--auto-reconnect",
	])
	var first_hist := _resolve_first_history_file()
	if first_hist != "":
		args.append(first_hist)
	var child_pid := OS.create_process(exe, args)
	print("MotionStudio Dev Standalone Process launched pid=%d (separate from editor pid=%d)" % [child_pid, OS.get_process_id()])
	return child_pid

func open_multi_instance_tab():
	return open_document(_resolve_first_history_file(), false, true, true)

func toggle_undock_active_tab():
	if active_docked_session != null:
		toggle_dock_to_main_viewport(active_docked_session)
		return
	for s in sessions:
		if s.is_floating():
			toggle_dock_to_main_viewport(s)
			return
	if not sessions.is_empty():
		toggle_dock_to_main_viewport(sessions[0])
	else:
		open_new_window()

func _on_session_closed(session) -> void:
	if session == null or session not in sessions:
		return
	var was_active: bool = (active_docked_session == session)
	sessions.erase(session)
	session.dispose()
	if was_active:
		active_docked_session = null
		var next_docked = null
		for s in sessions:
			if s.is_docked:
				next_docked = s
				break
		if next_docked != null:
			_activate_docked_session(next_docked)
		else:
			_show_scene_viewport()
	_refresh_tab_strip_visibility()

func undock_session(session) -> void:
	if session == null or session.is_floating():
		return
	if not is_instance_valid(session.host):
		return
	if EditorInterface.is_distraction_free_mode_enabled():
		EditorInterface.set_distraction_free_mode(false)
	if is_instance_valid(session.studio):
		session.studio.suppress_exit_cleanup = true

	# Remove from docked tab strip & Main Viewport host
	session.is_docked = false
	if is_instance_valid(session.tab_button_box):
		if session.tab_button_box.get_parent():
			session.tab_button_box.get_parent().remove_child(session.tab_button_box)
		session.tab_button_box.queue_free()
		session.tab_button_box = null

	if active_docked_session == session:
		active_docked_session = null
		var fallback = null
		for s in sessions:
			if s.is_docked:
				fallback = s
				break
		if fallback != null:
			_activate_docked_session(fallback)
		else:
			_show_scene_viewport()
	_refresh_tab_strip_visibility()

	# Create a real independent native OS Window and reparent live studio host into it
	var win := Window.new()
	win.name = "MotionStudioFloatingWindow_%d" % session.slot_index
	win.title = session.title
	win.transient = false
	win.exclusive = false
	win.unresizable = false
	win.borderless = false
	win.min_size = Vector2i(820, 520)
	win.close_requested.connect(_on_session_closed.bind(session))
	EditorInterface.get_base_control().add_child(win)
	session.floating_window = win

	if session.host.get_parent():
		session.host.get_parent().remove_child(session.host)
	win.add_child(session.host)
	session.host.visible = true
	session.host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	session.configure_floating_window(Vector2i(1440, 860))
	win.show()
	win.grab_focus()

	if is_instance_valid(session.studio):
		session.studio.suppress_exit_cleanup = false
		session.studio.hat_docks.log_output("MotionStudio UnDock: 별도 OS 창으로 분리됨")
		if session.studio.has_method("mark_viewport_dirty"):
			session.studio.mark_viewport_dirty.call_deferred()
	session.sync_host_state.call_deferred()

func dock_session_to_main_viewport(session) -> void:
	if session == null:
		return
	if session.is_docked:
		_activate_docked_session(session)
		return
	if not _ensure_editor_viewport_hooks():
		return
	if is_instance_valid(session.studio):
		session.studio.suppress_exit_cleanup = true

	var old_win: Window = session.floating_window
	session.floating_window = null
	if session.host.get_parent():
		session.host.get_parent().remove_child(session.host)
	if is_instance_valid(old_win):
		if old_win.get_parent():
			old_win.get_parent().remove_child(old_win)
		old_win.queue_free()

	session.is_docked = true
	_motion_viewport_host.add_child(session.host)
	session.host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var tab_widget: PanelContainer = session.build_tab_widget(EditorInterface.get_base_control())
	_motion_tab_strip.add_child(tab_widget)
	_activate_docked_session(session)

	if is_instance_valid(session.studio):
		session.studio.suppress_exit_cleanup = false
		session.studio.hat_docks.log_output("MotionStudio Dock: 메인 뷰포트 탭([비었음] 옆)으로 도킹됨")
		if session.studio.has_method("mark_viewport_dirty"):
			session.studio.mark_viewport_dirty.call_deferred()
	session.sync_host_state.call_deferred()

func toggle_dock_to_main_viewport(session) -> void:
	if session == null:
		return
	# Defer reparenting by 1 frame so clicking a button inside `session.host` never removes its own viewport mid-event!
	if session.is_docked:
		undock_session.call_deferred(session)
	else:
		dock_session_to_main_viewport.call_deferred(session)

func toggle_maximize_view(session, force_state = null) -> void:
	if session == null:
		return
	var target_max: bool = (not session.is_view_maximized()) if force_state == null else bool(force_state)
	if session.is_floating():
		DisplayServer.window_set_mode(
			DisplayServer.WINDOW_MODE_MAXIMIZED if target_max else DisplayServer.WINDOW_MODE_WINDOWED,
			session.floating_window.get_window_id()
		)
	else:
		_activate_docked_session(session)
		EditorInterface.set_distraction_free_mode(target_max)
	if is_instance_valid(session.studio):
		session.studio.hat_docks.log_output("MotionStudio 크게 보기: " + ("확대 (Distraction-Free / Maximize)" if target_max else "기본 크기 복원"))
		if session.studio.has_method("mark_viewport_dirty"):
			session.studio.mark_viewport_dirty.call_deferred()
	session.sync_host_state.call_deferred()

func open_document(file: String, locked := false, allow_duplicate := false, dock_in_main := true):
	if not file.is_empty() and not allow_duplicate:
		for s in sessions:
			if is_instance_valid(s.studio) and s.studio.history.file_name.nocasecmp_to(file) == 0:
				if s.is_floating():
					s.floating_window.show()
					s.floating_window.grab_focus()
				else:
					_activate_docked_session(s)
				s.sync_host_state.call_deferred()
				print("MotionStudio focus ", s.title)
				return s

	var hooked := _ensure_editor_viewport_hooks()
	var want_dock := dock_in_main and hooked

	untitled += 1
	var session := MotionTab.new()
	var slot_num := sessions.size() + 1
	var base_label := file if file != "" else "새 비헤이비어 %d" % untitled
	var unique_label := "%s #%d" % [base_label, slot_num] if (allow_duplicate or slot_num > 1) else base_label
	session.setup(unique_label, slot_num, want_dock)
	session.studio.document_requested.connect(open_document)
	if session.studio.has_signal("duplicate_studio_requested"):
		session.studio.duplicate_studio_requested.connect(func(cur_file): open_document(cur_file, false, true, session.is_docked))
	session.select_requested.connect(_activate_docked_session)
	session.undock_toggle_requested.connect(toggle_dock_to_main_viewport)
	session.maximize_toggle_requested.connect(func(s): toggle_maximize_view(s))
	session.close_requested.connect(_on_session_closed)
	session.play_main_requested.connect(func():
		if not EditorInterface.is_playing_scene():
			EditorInterface.play_main_scene())

	sessions.append(session)

	if want_dock:
		_motion_viewport_host.add_child(session.host)
		var tab_widget: PanelContainer = session.build_tab_widget(EditorInterface.get_base_control())
		_motion_tab_strip.add_child(tab_widget)
		_activate_docked_session(session)
	else:
		session.is_docked = true # temporarily true so undock_session spawns the OS Window cleanly
		undock_session(session)

	if file != "":
		session.studio.load_history(file, locked)
		if session.studio.failure:
			push_error(session.studio.failure)
			_on_session_closed(session)
			return null
	session.update_title()
	_refresh_tab_strip_visibility()
	print("MotionStudio opened ", session.title, " docked_next_to_scene_tabs=", session.is_docked)
	return session

func _exit_tree():
	if _export_plugin:
		remove_export_plugin(_export_plugin)
		_export_plugin = null
	remove_tool_menu_item(MENU_OPEN_TAB)
	remove_tool_menu_item(MENU_OPEN_WINDOW)
	remove_tool_menu_item(MENU_OPEN_STANDALONE_PROC)
	remove_tool_menu_item(MENU_UNDOCK_ACTIVE)
	remove_tool_menu_item(MENU_OPEN_FILE)
	if main_screen_changed.is_connected(_on_editor_main_screen_changed):
		main_screen_changed.disconnect(_on_editor_main_screen_changed)
	for s in sessions.duplicate():
		s.dispose()
	sessions.clear()
	active_docked_session = null
	if is_instance_valid(_scene_tab_bar):
		if _scene_tab_bar.tab_changed.is_connected(_on_scene_tab_selected):
			_scene_tab_bar.tab_changed.disconnect(_on_scene_tab_selected)
		if _scene_tab_bar.gui_input.is_connected(_on_scene_tab_bar_gui_input):
			_scene_tab_bar.gui_input.disconnect(_on_scene_tab_bar_gui_input)
		if _scene_tab_bar.resized.is_connected(_sync_tab_strip_position):
			_scene_tab_bar.resized.disconnect(_sync_tab_strip_position)
	if is_instance_valid(_scene_add_btn) and _scene_add_btn.pressed.is_connected(_on_scene_add_pressed):
		_scene_add_btn.pressed.disconnect(_on_scene_add_pressed)
	if is_instance_valid(_motion_tab_strip):
		if _motion_tab_strip.get_parent():
			_motion_tab_strip.get_parent().remove_child(_motion_tab_strip)
		_motion_tab_strip.queue_free()
		_motion_tab_strip = null
	if is_instance_valid(_motion_viewport_host):
		if _motion_viewport_host.get_parent():
			_motion_viewport_host.get_parent().remove_child(_motion_viewport_host)
		_motion_viewport_host.queue_free()
		_motion_viewport_host = null
	if is_instance_valid(_main_screen):
		_main_screen.visible = true
