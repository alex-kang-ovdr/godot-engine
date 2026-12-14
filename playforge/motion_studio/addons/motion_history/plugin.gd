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
	if not tab or "--replay-history" not in OS.get_cmdline_user_args(): return
	await get_tree().create_timer(.6).timeout
	if is_instance_valid(tab):
		tab.play_after = "--play-after-replay" in OS.get_cmdline_user_args()
		tab.replay()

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
