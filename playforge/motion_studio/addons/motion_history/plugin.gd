@tool
extends EditorPlugin

const MotionTab = preload("motion_tab.gd")
const History = preload("res://addons/motion_studio/map_history.gd")
const MotionExportPluginClass = preload("res://addons/motion_studio/cook/motion_export_plugin.gd")
const MENU_OPEN_WINDOW := "MotionStudio · 새 창 열기 (New Window)"
const MENU_OPEN_FILE := "MotionStudio · 비헤이비어 파일로 새 창 열기..."

var tabs: Array[EditorDock] = []
var untitled := 0
var _export_plugin: EditorExportPlugin

func _enter_tree():
	_export_plugin = MotionExportPluginClass.new()
	add_export_plugin(_export_plugin)
	add_tool_menu_item(MENU_OPEN_WINDOW, open_new_window)
	add_tool_menu_item(MENU_OPEN_FILE, choose_file)
	open_startup.call_deferred()

func choose_file():
	var picker := EditorFileDialog.new()
	picker.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	picker.access = EditorFileDialog.ACCESS_RESOURCES
	picker.filters = PackedStringArray(["*.json ; MotionStudio"])
	EditorInterface.get_base_control().add_child(picker)
	picker.current_dir = History.DIR
	picker.file_selected.connect(func(path):
		if path.get_base_dir().trim_suffix("/")==History.DIR.trim_suffix("/"):
			open_document(path.get_file())
		else: push_warning("Maps/History 폴더에서 비헤이비어 이력을 선택하세요.")
		picker.queue_free())
	picker.canceled.connect(picker.queue_free)
	picker.popup_centered_clamped(Vector2i(780,520))

func open_startup():
	while EditorInterface.get_resource_filesystem().is_scanning():
		await get_tree().process_frame
		if not is_inside_tree(): return
	if "--verify-editor-addon" in OS.get_cmdline_user_args():
		_run_editor_addon_verification.call_deferred()
		return
	var tab = null
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--motion="):
			tab = open_document(arg.trim_prefix("--motion="))
	if not tab or "--replay-history" not in OS.get_cmdline_user_args(): return
	await get_tree().create_timer(.6).timeout
	if is_instance_valid(tab):
		tab.play_after = "--play-after-replay" in OS.get_cmdline_user_args()
		tab.replay()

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

func _capture_dock_shot(tab: EditorDock, out_dir: String, fname: String):
	for _i in 8:
		await get_tree().process_frame
	var win := tab.get_window() if is_instance_valid(tab) else null
	var img: Image = win.get_texture().get_image() if (is_instance_valid(win) and win.get_texture()) else null
	if not img:
		await _capture_editor_shot(out_dir, fname)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	var path := out_dir.path_join(fname)
	var err := img.save_png(path)
	print("DOCK_SHOT ", fname, " ", img.get_width(), "x", img.get_height(), " floating=", tab.is_floating(), " err=", err)

func _has_motion_main_screen_button(node: Node) -> bool:
	if node is Button and str(node.text).begins_with("Motion -") and node.is_visible_in_tree():
		return true
	for child in node.get_children():
		if _has_motion_main_screen_button(child):
			return true
	return false

func _run_editor_addon_verification():
	var ev_dir := ProjectSettings.globalize_path("res://test-results/MotionStudio-Web/evidence")
	var pre_locks_abs := ProjectSettings.globalize_path("res://Maps/History/.locks")
	if DirAccess.dir_exists_absolute(pre_locks_abs):
		for lf in DirAccess.get_files_at(pre_locks_abs):
			DirAccess.remove_absolute(pre_locks_abs.path_join(lf))
	for _i in 10:
		await get_tree().process_frame
	# 1. Verify clean Editor startup: NO default Motion tab in Main Screen
	if not tabs.is_empty():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: expected 0 tabs on clean startup, got ", tabs.size())
		get_tree().quit(1)
		return
	if _has_motion_main_screen_button(EditorInterface.get_base_control()):
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: found unexpected 'Motion -' button in Editor main bar on startup")
		get_tree().quit(1)
		return
	await _capture_editor_shot(ev_dir, "pc-godot-editor-clean-startup.png")

	# 2. Spawn floating MotionStudio window from menu action
	var tab1 = open_new_window()
	for _i in 10:
		await get_tree().process_frame
	if not is_instance_valid(tab1):
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: open_new_window returned null")
		get_tree().quit(1)
		return
	var s1 = tab1.studio
	if s1.lease_role != "WRITER" or s1.lease_fencing_token < 1:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 expected WRITER lock, got ", s1.lease_role)
		get_tree().quit(1)
		return
	if not tab1.is_floating():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 expected separate floating window on open, got docked")
		get_tree().quit(1)
		return
	await _capture_dock_shot(tab1, ev_dir, "pc-godot-editor-floating-window.png")

	# 3. Toggle docking into Godot Editor Main Viewport and back/verify docked screenshot
	toggle_dock_to_main_viewport(tab1)
	for _i in 10:
		await get_tree().process_frame
	if tab1.is_floating():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: toggle_dock_to_main_viewport did not dock tab1 into Main Screen")
		get_tree().quit(1)
		return
	await _capture_editor_shot(ev_dir, "pc-godot-editor-addon-dock.png")

	# 4. Spawn 2nd MotionTab inside Godot Editor -> enters LOCKED_RO with Lock menu actions enabled
	open_multi_instance_tab()
	for _i in 10:
		await get_tree().process_frame
	if tabs.size() < 2:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab2 failed to open")
		get_tree().quit(1)
		return
	var tab2 := tabs[1]
	var s2 = tab2.studio
	var req_idx: int = s2._lock_menu_popup.get_item_index(11) if is_instance_valid(s2._lock_menu_popup) else -1
	var steal_idx: int = s2._lock_menu_popup.get_item_index(12) if is_instance_valid(s2._lock_menu_popup) else -1
	if s2.lease_role != "LOCKED_RO" or req_idx < 0 or steal_idx < 0 or s2._lock_menu_popup.is_item_disabled(req_idx) or s2._lock_menu_popup.is_item_disabled(steal_idx):
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab2 expected LOCKED_RO with enabled lock_menu_popup items 11 & 12")
		get_tree().quit(1)
		return

	# 5. Tab2 sends Unlock Request -> Tab1 sees banner ([저장 후 양보]/[거절])
	s2.request_file_unlock("Editor Tab #2 Request")
	s1._poll_collab_locks()
	tab1.make_visible()
	await _capture_editor_shot(ev_dir, "pc-godot-editor-collab-lock-banner.png")
	if not s1.collab_banner.visible:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 collab banner did not appear")
		get_tree().quit(1)
		return

	# 6. Tab1 yields -> Tab2 acquires tok2 (> tok1) -> Tab1 force-steals tok3 (> tok2) -> Tab2 save blocked (LEASE_STOLEN)
	var tok1: int = s1.lease_fencing_token
	s1.respond_to_unlock_request(true)
	if s1.lease_role != "LOCKED_RO":
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 should drop to LOCKED_RO after yield")
		get_tree().quit(1)
		return
	if not s2.acquire_file_lock(false) or s2.lease_fencing_token <= tok1:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab2 should acquire higher fencing token after yield, got ", s2.lease_fencing_token, " vs tok1=", tok1)
		get_tree().quit(1)
		return
	var stale_tok: int = s2.lease_fencing_token
	s1.force_steal_file_lock()
	if s1.lease_role != "WRITER" or s1.lease_fencing_token <= stale_tok:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 force steal expected higher token than ", stale_tok, ", got ", s1.lease_fencing_token)
		get_tree().quit(1)
		return
	var stale_save: Dictionary = s2.history.save_atomic(s2.doc_sync, "RallyPlayer.json", s2.studio_id, stale_tok)
	if bool(stale_save.get("ok", true)) or str(stale_save.get("error_code", "")) != "LEASE_STOLEN":
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: stale token save should be rejected with LEASE_STOLEN")
		get_tree().quit(1)
		return

	# 5. Idle auto-release test inside Godot Editor
	s1.set_idle_unlock_policy(true, 0.2, 200)
	await get_tree().create_timer(1.15).timeout
	s1._poll_collab_locks()
	if s1.lease_role != "LOCKED_RO":
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: idle timeout did not release lock in editor status=", s1.doc_sync.get_lock_status("RallyPlayer.json"))
		get_tree().quit(1)
		return

	# 7. Cleanly close tab2 and verify dock & lock cleanup
	var prev_count := tabs.size()
	_on_tab_closed(tab2)
	for _i in 4:
		await get_tree().process_frame
	if tabs.size() != prev_count - 1 or is_instance_valid(tab2):
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: closed tab remained in tabs array or alive")
		get_tree().quit(1)
		return

	s1.doc_sync.release_lease("RallyPlayer.json", "")
	var locks_abs := ProjectSettings.globalize_path("res://Maps/History/.locks")
	if DirAccess.dir_exists_absolute(locks_abs):
		for lf in DirAccess.get_files_at(locks_abs):
			DirAccess.remove_absolute(locks_abs.path_join(lf))
		DirAccess.remove_absolute(locks_abs)
	print("PC_GODOT_EDITOR_ADDON_PASS")
	get_tree().quit(0)

func open_new_window():
	var default_file: String = ProjectSettings.get_setting("motion_studio/history", "")
	return open_document(default_file, false, false)

func open_multi_instance_tab():
	var default_file: String = ProjectSettings.get_setting("motion_studio/history", "")
	return open_document(default_file, false, true)

func _on_tab_closed(tab: EditorDock):
	if not is_instance_valid(tab):
		return
	if is_instance_valid(tab.studio):
		if tab.studio.lease_role == "WRITER" and tab.studio.history.file_name != "":
			tab.studio.release_file_lock("window_closed")
	if tab in tabs:
		tabs.erase(tab)
	remove_dock(tab)
	tab.queue_free()

func toggle_dock_to_main_viewport(tab: EditorDock):
	if not is_instance_valid(tab):
		return
	var was_floating: bool = tab.is_floating()
	var main_slot: int = ClassDB.class_get_integer_constant("EditorDock", "DOCK_SLOT_MAIN_SCREEN") if ClassDB.class_has_integer_constant("EditorDock", "DOCK_SLOT_MAIN_SCREEN") else EditorDock.DOCK_SLOT_BOTTOM
	if is_instance_valid(tab.studio):
		tab.studio.suppress_exit_cleanup = true
	remove_dock(tab)
	if was_floating:
		tab.default_slot = main_slot
		add_dock(tab)
		tab.make_visible()
	else:
		tab.default_slot = EditorDock.DOCK_SLOT_NONE
		add_dock(tab)
		tab.open()
		tab.configure_floating_window.call_deferred(Vector2i(1440, 860))
	if is_instance_valid(tab.studio):
		tab.studio.suppress_exit_cleanup = false
		tab.studio.hat_docks.log_output("MotionStudio 창 모드 전환: " + ("에디터 메인 뷰포트 도킹" if was_floating else "별도 창 분리"))

func open_document(file: String, locked := false, allow_duplicate := false):
	if not file.is_empty() and not allow_duplicate:
		for tab in tabs:
			if tab.studio.history.file_name.nocasecmp_to(file) == 0:
				tab.open()
				tab.make_visible()
				print("MotionStudio focus ", tab.title)
				return tab
	untitled += 1
	var tab := MotionTab.new()
	var slot_num := tabs.size() + 1
	var base_label := file if file else "새 비헤이비어 %d" % untitled
	var unique_label := "%s #%d" % [base_label, slot_num] if (allow_duplicate or slot_num > 1) else base_label
	tab.setup(unique_label, slot_num)
	tab.studio.document_requested.connect(open_document)
	if tab.studio.has_signal("duplicate_studio_requested"):
		tab.studio.duplicate_studio_requested.connect(func(cur_file): open_document(cur_file, false, true))
	if tab.has_signal("dock_toggle_requested"):
		tab.dock_toggle_requested.connect(toggle_dock_to_main_viewport)
	if tab.has_signal("play_main_requested"):
		tab.play_main_requested.connect(func():
			if not EditorInterface.is_playing_scene():
				EditorInterface.play_main_scene())
	if tab.has_signal("closed"):
		tab.closed.connect(_on_tab_closed.bind(tab))
	tabs.append(tab)
	add_dock(tab)
	tab.open()
	if file:
		tab.studio.load_history(file, locked)
		if tab.studio.failure:
			push_error(tab.studio.failure)
			tabs.erase(tab)
			remove_dock(tab)
			tab.queue_free()
			return null
	tab.update_title()
	tab.configure_floating_window.call_deferred(Vector2i(1440, 860))
	print("MotionStudio opened ", tab.title)
	return tab

func _exit_tree():
	if _export_plugin:
		remove_export_plugin(_export_plugin)
		_export_plugin = null
	remove_tool_menu_item(MENU_OPEN_WINDOW)
	remove_tool_menu_item(MENU_OPEN_FILE)
	for tab in tabs:
		if is_instance_valid(tab):
			remove_dock(tab)
			tab.queue_free()
	tabs.clear()
