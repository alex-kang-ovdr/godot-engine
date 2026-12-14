@tool
extends EditorPlugin

const MotionTab = preload("motion_tab.gd")
const History = preload("res://addons/motion_studio/map_history.gd")
var tabs: Array[EditorDock] = []
var untitled := 0

func _enter_tree():
	add_tool_menu_item("MotionStudio · 비헤이비어 열기", choose_file)
	add_tool_menu_item("MotionStudio · 새 멀티 인스턴스 탭 추가", open_multi_instance_tab)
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
	var file: String = ProjectSettings.get_setting("motion_studio/history","")
	var tab = open_document(file) if file else null
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--motion="):
			tab = open_document(arg.trim_prefix("--motion="))
	if "--verify-editor-addon" in OS.get_cmdline_user_args():
		_run_editor_addon_verification.call_deferred()
		return
	if not tab or "--replay-history" not in OS.get_cmdline_user_args(): return
	await get_tree().create_timer(.6).timeout
	if is_instance_valid(tab):
		tab.play_after = "--play-after-replay" in OS.get_cmdline_user_args()
		tab.replay()

func _capture_editor_shot(out_dir: String, fname: String):
	for _i in 6:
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

func _run_editor_addon_verification():
	var ev_dir := ProjectSettings.globalize_path("res://test-results/MotionStudio-Web/evidence")
	for _i in 10:
		await get_tree().process_frame
	if tabs.is_empty():
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: no initial MotionTab")
		get_tree().quit(1)
		return
	var tab1 := tabs[0]
	var s1 = tab1.studio
	if s1.lease_role != "WRITER" or s1.lease_fencing_token < 1:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 expected WRITER lock, got ", s1.lease_role)
		get_tree().quit(1)
		return
	await _capture_editor_shot(ev_dir, "pc-godot-editor-addon-dock.png")

	# 2. Spawn 2nd MotionTab inside Godot Editor -> enters LOCKED_RO automatically
	open_multi_instance_tab()
	for _i in 8:
		await get_tree().process_frame
	if tabs.size() < 2:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab2 failed to open")
		get_tree().quit(1)
		return
	var s2 = tabs[1].studio
	if s2.lease_role != "LOCKED_RO" or not s2.btn_request_unlock.visible or not s2.btn_force_steal.visible:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab2 expected LOCKED_RO with request/steal buttons")
		get_tree().quit(1)
		return

	# 3. Tab2 sends Unlock Request -> Tab1 sees banner ([저장 후 양보]/[거절])
	s2.request_file_unlock("Editor Tab #2 Request")
	s1._poll_collab_locks()
	tab1.make_visible()
	await _capture_editor_shot(ev_dir, "pc-godot-editor-collab-lock-banner.png")
	if not s1.collab_banner.visible:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 collab banner did not appear")
		get_tree().quit(1)
		return

	# 4. Tab1 yields -> Tab2 acquires token=2 -> Tab1 force-steals token=3 -> Tab2 save blocked (LEASE_STOLEN)
	s1.respond_to_unlock_request(true)
	if s1.lease_role != "LOCKED_RO":
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 should drop to LOCKED_RO after yield")
		get_tree().quit(1)
		return
	if not s2.acquire_file_lock(false) or s2.lease_fencing_token != 2:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab2 should acquire token=2 after yield")
		get_tree().quit(1)
		return
	var stale_tok: int = s2.lease_fencing_token
	s1.force_steal_file_lock()
	if s1.lease_role != "WRITER" or s1.lease_fencing_token != 3:
		printerr("PC_GODOT_EDITOR_ADDON_FAIL: tab1 force steal expected token=3")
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

	s1.doc_sync.release_lease("RallyPlayer.json", "")
	var locks_abs := ProjectSettings.globalize_path("res://Maps/History/.locks")
	if DirAccess.dir_exists_absolute(locks_abs):
		for lf in DirAccess.get_files_at(locks_abs):
			DirAccess.remove_absolute(locks_abs.path_join(lf))
		DirAccess.remove_absolute(locks_abs)
	print("PC_GODOT_EDITOR_ADDON_PASS")
	get_tree().quit(0)

func open_multi_instance_tab():
	var default_file: String = ProjectSettings.get_setting("motion_studio/history", "")
	open_document(default_file, false, true)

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
	tabs.append(tab)
	add_dock(tab)
	if file:
		tab.studio.load_history(file, locked)
		if tab.studio.failure:
			push_error(tab.studio.failure)
			tabs.erase(tab)
			remove_dock(tab)
			tab.queue_free()
			return null
	tab.make_visible()
	print("MotionStudio opened ", tab.title)
	return tab

func _exit_tree():
	remove_tool_menu_item("MotionStudio · 비헤이비어 열기")
	remove_tool_menu_item("MotionStudio · 새 멀티 인스턴스 탭 추가")
	for tab in tabs:
		remove_dock(tab)
		tab.queue_free()
	tabs.clear()
