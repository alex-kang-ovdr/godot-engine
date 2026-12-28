@tool
extends RefCounted

# Havok Animation Tool (HAT) 2015.1 Inspection, Control, Review & PIE Live Link Docks
# Direct parity with:
# - hkActiveNodeList.xaml.cs (Active Nodes)
# - hkInternalStatePanel.cs (Node Internal State + HAS Snapshot/Restore)
# - Events dock (Shift+E) — local simulation + PIE Live Link bidirectional event dispatch
# - Variables dock (Shift+V) — HAS typed variables (bool/int/float), local + PIE Live Link editing
# - hkReviewList.xaml.cs (#hashtag Reviews)
# - Output / Rebuild Errors (Ctrl+E) / Find Results (Ctrl+F)
# - ConnectDialog.cs (Network > Connect..., Shift+N) — Multi-PIE Session & Multi-Instance Discovery

const HatShortcuts = preload("hat_shortcuts.gd")
const HatLiveLinkClient = preload("hat_live_link_client.gd")
const Graph = preload("res://addons/motion_studio/runtime/motion_graph.gd")
const ExtRegistry = preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")

var studio
var active_nodes_panel: VBoxContainer
var internal_state_panel: VBoxContainer
var events_panel: VBoxContainer
var variables_panel: VBoxContainer
var reviews_panel: VBoxContainer
var output_panel: VBoxContainer
var rebuild_panel: VBoxContainer
var find_panel: VBoxContainer
var script_panel: VBoxContainer
var extension_panels: Dictionary = {}   # ext_id -> Control
var _extension_refresh_cbs: Dictionary = {} # ext_id -> Callable

var _active_tree: Tree
var _internal_tree: Tree
var _events_list: VBoxContainer
var _event_filter_edit: LineEdit
var _custom_event_edit: LineEdit
var _vars_list: VBoxContainer
var _var_filter_edit: LineEdit
var _var_name_edit: LineEdit
var _var_type_picker: OptionButton
var _var_row_controls := {}   # var_id -> {type, spin, slider, check}
var _reviews_tag_bar: HFlowContainer
var _reviews_tree: Tree
var _review_filter_tag: String = ""
var _output_log: RichTextLabel
var _rebuild_tree: Tree
var _find_input: LineEdit
var _find_tree: Tree
var _btn_snapshot: Button
var _btn_restore: Button
var _script_path_lbl: Label
var _script_enabled_chk: CheckBox
var _script_stats_lbl: Label
var _script_hooks_tree: Tree
var _script_code_view: TextEdit
var _script_log_view: RichTextLabel
var _last_script_path_loaded: String = ""
var _last_script_hooks_sig: String = ""

var _last_events_sig: String = ""
var _last_vars_sig: String = ""
var _last_reviews_sig: String = ""
var _last_active_sig: String = ""
var _last_internal_ms: int = 0
var _last_internal_state_id: String = ""
var _last_script_ms: int = 0
var remote_host: String = "127.0.0.1"
var remote_port: int = 17650
var remote_connected: bool = false
var remote_debug_enabled: bool = true

signal node_selected(state_id: String, open_scratchpad: bool)
signal event_raised(edge_id: String)
signal connection_changed(mode: String, connected: bool)

func build_all(owner_studio):
	studio = owner_studio
	_build_active_nodes()
	_build_internal_state()
	_build_script_panel()
	_build_events()
	_build_variables()
	_build_reviews()
	_build_output()
	_build_rebuild_errors()
	_build_find_results()
	log_output("MotionStudio HAS/HAT 2015.1 워크스페이스 초기화 완료 (F1: 단축키, Shift+N: PIE Live Link 연동)")

func mount_extension_panels(tab_container: TabContainer, owner_studio) -> void:
	studio = owner_studio
	for spec in ExtRegistry.get_inspector_panels():
		var pid := str(spec.get("id", ""))
		if pid == "" or extension_panels.has(pid):
			continue
		var factory: Callable = spec.get("factory", Callable())
		if not factory.is_valid():
			continue
		var panel = factory.call(studio)
		if is_instance_valid(panel) and panel is Control:
			if panel.name == "":
				panel.name = str(spec.get("label", pid))
			tab_container.add_child(panel)
			extension_panels[pid] = panel
			var ref_cb: Callable = spec.get("refresh", Callable())
			if ref_cb.is_valid():
				_extension_refresh_cbs[pid] = ref_cb

func refresh_extension_panels() -> void:
	for pid in extension_panels.keys():
		var ref_cb: Callable = _extension_refresh_cbs.get(pid, Callable())
		if ref_cb.is_valid():
			ref_cb.call(extension_panels[pid], studio)

func _header(parent: Control, text: String, color := "78dec7") -> Label:
	var l := Label.new()
	l.text = text
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.add_theme_color_override("font_color", Color(color))
	l.add_theme_font_size_override("font_size", 13)
	parent.add_child(l)
	return l

func _build_active_nodes():
	active_nodes_panel = VBoxContainer.new()
	active_nodes_panel.name = "Active Nodes"
	active_nodes_panel.add_theme_constant_override("separation", 4)
	_header(active_nodes_panel, "Active Nodes  ·  활성 포즈 생성 계층")
	_active_tree = Tree.new()
	_active_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_active_tree.columns = 3
	_active_tree.column_titles_visible = true
	_active_tree.hide_root = true
	_active_tree.set_column_title(0, "Node")
	_active_tree.set_column_title(1, "Type")
	_active_tree.set_column_title(2, "W")
	_active_tree.set_column_expand(0, true)
	_active_tree.set_column_expand(1, false)
	_active_tree.set_column_custom_minimum_width(1, 74)
	_active_tree.set_column_expand(2, false)
	_active_tree.set_column_custom_minimum_width(2, 42)
	_active_tree.item_selected.connect(func():
		var item := _active_tree.get_selected()
		if item and item.get_metadata(0) is String and item.get_metadata(0) != "":
			node_selected.emit(item.get_metadata(0), false))
	_active_tree.item_activated.connect(func():
		var item := _active_tree.get_selected()
		if item and item.get_metadata(0) is String and item.get_metadata(0) != "":
			node_selected.emit(item.get_metadata(0), true))
	active_nodes_panel.add_child(_active_tree)

func _build_internal_state():
	internal_state_panel = VBoxContainer.new()
	internal_state_panel.name = "Node Internal State"
	internal_state_panel.add_theme_constant_override("separation", 4)
	var hrow := HBoxContainer.new()
	hrow.add_theme_constant_override("separation", 8)
	internal_state_panel.add_child(hrow)
	var ih := _header(hrow, "Node Internal State · HAS/PIE")
	ih.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn_snapshot = Button.new()
	_btn_snapshot.text = "Snapshot"
	_btn_snapshot.tooltip_text = "HAS getInternalStateOfGraph: 현재 행동 그래프 내부 상태 저장"
	_btn_snapshot.pressed.connect(func():
		if is_instance_valid(studio) and studio.has_method("snapshot_state_live"):
			studio.snapshot_state_live())
	hrow.add_child(_btn_snapshot)
	_btn_restore = Button.new()
	_btn_restore.text = "Restore"
	_btn_restore.tooltip_text = "HAS activateWithInternalState: 저장된 내부 상태 복원"
	_btn_restore.pressed.connect(func():
		if is_instance_valid(studio) and studio.has_method("restore_state_live"):
			studio.restore_state_live())
	hrow.add_child(_btn_restore)
	_internal_tree = Tree.new()
	_internal_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_internal_tree.columns = 2
	_internal_tree.column_titles_visible = true
	_internal_tree.hide_root = true
	_internal_tree.set_column_title(0, "Property")
	_internal_tree.set_column_title(1, "Value")
	_internal_tree.set_column_expand(0, false)
	_internal_tree.set_column_custom_minimum_width(0, 175)
	_internal_tree.set_column_expand(1, true)
	internal_state_panel.add_child(_internal_tree)

func _build_events():
	events_panel = VBoxContainer.new()
	events_panel.name = "Events"
	events_panel.add_theme_constant_override("separation", 4)
	var eh_row := HBoxContainer.new()
	events_panel.add_child(eh_row)
	var eh := _header(eh_row, "Events (Shift+E)")
	eh.clip_text = true
	eh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var custom_row := HBoxContainer.new()
	custom_row.add_theme_constant_override("separation", 4)
	custom_row.visible = false
	var btn_toggle_custom := Button.new()
	btn_toggle_custom.text = "+ Custom"
	btn_toggle_custom.toggle_mode = true
	btn_toggle_custom.add_theme_font_size_override("font_size", 11)
	btn_toggle_custom.tooltip_text = "사용자 지정 이벤트 발송 입력창 열기/닫기"
	btn_toggle_custom.toggled.connect(func(on: bool): custom_row.visible = on)
	eh_row.add_child(btn_toggle_custom)
	events_panel.add_child(custom_row)
	_custom_event_edit = LineEdit.new()
	_custom_event_edit.placeholder_text = "이벤트명 (예: PlaySmash)"
	_custom_event_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_row.add_child(_custom_event_edit)
	var btn_fire := Button.new()
	btn_fire.text = "Send"
	btn_fire.pressed.connect(func():
		var ev_name := _custom_event_edit.text.strip_edges()
		if ev_name != "" and is_instance_valid(studio):
			studio.raise_event_live(ev_name)
			_custom_event_edit.clear())
	custom_row.add_child(btn_fire)
	_event_filter_edit = LineEdit.new()
	_event_filter_edit.placeholder_text = "이벤트 검색 필터..."
	_event_filter_edit.clear_button_enabled = true
	_event_filter_edit.text_changed.connect(func(_t):
		_last_events_sig = ""
		_refresh_events_panel())
	events_panel.add_child(_event_filter_edit)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	events_panel.add_child(scroll)
	_events_list = VBoxContainer.new()
	_events_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_events_list.add_theme_constant_override("separation", 4)
	scroll.add_child(_events_list)

func _build_variables():
	variables_panel = VBoxContainer.new()
	variables_panel.name = "Variables"
	variables_panel.add_theme_constant_override("separation", 4)
	var vh_row := HBoxContainer.new()
	variables_panel.add_child(vh_row)
	var vh := _header(vh_row, "Variables (Shift+V)")
	vh.clip_text = true
	vh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var add_row := HBoxContainer.new()
	add_row.add_theme_constant_override("separation", 4)
	add_row.visible = false
	var btn_toggle_add := Button.new()
	btn_toggle_add.text = "+ New"
	btn_toggle_add.toggle_mode = true
	btn_toggle_add.add_theme_font_size_override("font_size", 11)
	btn_toggle_add.tooltip_text = "새 HAS 변수 추가 입력창 열기/닫기"
	btn_toggle_add.toggled.connect(func(on: bool): add_row.visible = on)
	vh_row.add_child(btn_toggle_add)
	variables_panel.add_child(add_row)
	_var_name_edit = LineEdit.new()
	_var_name_edit.placeholder_text = "변수명"
	_var_name_edit.custom_minimum_size.x = 40
	_var_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_row.add_child(_var_name_edit)
	_var_type_picker = OptionButton.new()
	_var_type_picker.custom_minimum_size.x = 58
	for vt in Graph.VAR_TYPES:
		_var_type_picker.add_item(vt)
	add_row.add_child(_var_type_picker)
	var btn_add := Button.new()
	btn_add.text = "+"
	btn_add.tooltip_text = "변수 추가"
	btn_add.pressed.connect(func():
		var actor = studio.builder.actor
		var pie_on: bool = studio.has_method("is_pie_attached") and studio.is_pie_attached()
		var nm := _var_name_edit.text.strip_edges()
		var vtype: String = Graph.VAR_TYPES[_var_type_picker.selected]
		var init_val = false if vtype == "bool" else (0 if vtype == "int" else 0.0)
		if pie_on:
			if nm == "":
				nm = "LiveVar_%d" % (studio.live_client.last_frame.get("variables", {}).size() + 1)
			studio.set_variable_live(nm, init_val)
			_var_name_edit.clear()
			return
		if not is_instance_valid(actor) or studio.running:
			log_output("변수는 편집 모드(또는 PIE Live 연결 중)에서 추가할 수 있습니다.")
			return
		if nm.is_empty():
			nm = "Var_%d" % (actor.graph.get("variables", {}).size() + 1)
		var id := "V" + str(actor.graph.revision + 1)
		while actor.graph.get("variables", {}).has(id):
			id += "_"
		studio.perform("graph", {"op": "variable", "id": id, "name": nm, "type": vtype, "value": init_val}, "UI")
		_var_name_edit.clear()
		refresh_static())
	add_row.add_child(btn_add)

	_var_filter_edit = LineEdit.new()
	_var_filter_edit.placeholder_text = "변수 검색 필터..."
	_var_filter_edit.clear_button_enabled = true
	_var_filter_edit.text_changed.connect(func(_t):
		_last_vars_sig = ""
		_refresh_variables_panel())
	variables_panel.add_child(_var_filter_edit)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	variables_panel.add_child(scroll)
	_vars_list = VBoxContainer.new()
	_vars_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vars_list.add_theme_constant_override("separation", 4)
	scroll.add_child(_vars_list)

func _build_reviews():
	reviews_panel = VBoxContainer.new()
	reviews_panel.name = "Reviews"
	reviews_panel.add_theme_constant_override("separation", 4)
	_header(reviews_panel, "Reviews  ·  #해시태그 노트 집계 (hkReviewList)")
	_reviews_tag_bar = HFlowContainer.new()
	_reviews_tag_bar.add_theme_constant_override("h_separation", 4)
	reviews_panel.add_child(_reviews_tag_bar)
	_reviews_tree = Tree.new()
	_reviews_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_reviews_tree.columns = 3
	_reviews_tree.column_titles_visible = true
	_reviews_tree.hide_root = true
	_reviews_tree.set_column_title(0, "Tag")
	_reviews_tree.set_column_title(1, "Source")
	_reviews_tree.set_column_title(2, "Review Note")
	_reviews_tree.set_column_expand(0, false)
	_reviews_tree.set_column_custom_minimum_width(0, 96)
	_reviews_tree.set_column_expand(1, false)
	_reviews_tree.set_column_custom_minimum_width(1, 120)
	_reviews_tree.set_column_expand(2, true)
	_reviews_tree.item_activated.connect(func():
		var item := _reviews_tree.get_selected()
		if item and item.get_metadata(0) is String and item.get_metadata(0) != "":
			node_selected.emit(item.get_metadata(0), true))
	reviews_panel.add_child(_reviews_tree)

func _build_output():
	output_panel = VBoxContainer.new()
	output_panel.name = "Output"
	output_panel.add_theme_constant_override("separation", 4)
	var row := HBoxContainer.new()
	output_panel.add_child(row)
	var h := _header(row, "Output  ·  HAT / PIE Live Link 로그")
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var clr := Button.new()
	clr.text = "Clear"
	clr.pressed.connect(func(): _output_log.clear())
	row.add_child(clr)
	_output_log = RichTextLabel.new()
	_output_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_output_log.scroll_following = true
	_output_log.add_theme_font_size_override("normal_font_size", 12)
	output_panel.add_child(_output_log)

func _build_rebuild_errors():
	rebuild_panel = VBoxContainer.new()
	rebuild_panel.name = "Rebuild Errors"
	rebuild_panel.add_theme_constant_override("separation", 4)
	var row := HBoxContainer.new()
	rebuild_panel.add_child(row)
	var h := _header(row, "Rebuild Errors (Ctrl+E)  ·  그래프 유효성 검증")
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var btn := Button.new()
	btn.text = "Rebuild All (Ctrl+E)"
	btn.pressed.connect(func(): run_rebuild_validation())
	row.add_child(btn)
	_rebuild_tree = Tree.new()
	_rebuild_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_rebuild_tree.columns = 3
	_rebuild_tree.column_titles_visible = true
	_rebuild_tree.hide_root = true
	_rebuild_tree.set_column_title(0, "Severity")
	_rebuild_tree.set_column_title(1, "Target")
	_rebuild_tree.set_column_title(2, "Message")
	_rebuild_tree.set_column_expand(0, false)
	_rebuild_tree.set_column_custom_minimum_width(0, 76)
	_rebuild_tree.set_column_expand(1, false)
	_rebuild_tree.set_column_custom_minimum_width(1, 130)
	_rebuild_tree.set_column_expand(2, true)
	_rebuild_tree.item_activated.connect(func():
		var item := _rebuild_tree.get_selected()
		if item and item.get_metadata(0) is String and item.get_metadata(0) != "":
			node_selected.emit(item.get_metadata(0), true))
	rebuild_panel.add_child(_rebuild_tree)

func _build_find_results():
	find_panel = VBoxContainer.new()
	find_panel.name = "Find Results"
	find_panel.add_theme_constant_override("separation", 4)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	find_panel.add_child(row)
	_find_input = LineEdit.new()
	_find_input.placeholder_text = "Find / Select (Ctrl+F): 상태, 전이, 클립, 이벤트, 변수 검색..."
	_find_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_find_input.text_changed.connect(func(q): run_find(q))
	row.add_child(_find_input)
	var btn := Button.new()
	btn.text = "Find"
	btn.pressed.connect(func(): run_find(_find_input.text))
	row.add_child(btn)
	_find_tree = Tree.new()
	_find_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_find_tree.columns = 3
	_find_tree.column_titles_visible = true
	_find_tree.hide_root = true
	_find_tree.set_column_title(0, "Type")
	_find_tree.set_column_title(1, "ID / Name")
	_find_tree.set_column_title(2, "Details")
	_find_tree.set_column_expand(0, false)
	_find_tree.set_column_custom_minimum_width(0, 96)
	_find_tree.set_column_expand(1, false)
	_find_tree.set_column_custom_minimum_width(1, 170)
	_find_tree.set_column_expand(2, true)
	_find_tree.item_activated.connect(func():
		var item := _find_tree.get_selected()
		if item and item.get_metadata(0) is String and item.get_metadata(0) != "":
			node_selected.emit(item.get_metadata(0), true))
	find_panel.add_child(_find_tree)

func _build_script_panel():
	script_panel = VBoxContainer.new()
	script_panel.name = "GDScript"
	script_panel.add_theme_constant_override("separation", 4)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	script_panel.add_child(top)
	_header(top, "GDScript Hooks", "f0f078")
	_script_path_lbl = Label.new()
	_script_path_lbl.text = "(연결된 스크립트 없음)"
	_script_path_lbl.add_theme_color_override("font_color", Color("b8d0e8"))
	_script_path_lbl.add_theme_font_size_override("font_size", 12)
	_script_path_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_script_path_lbl.clip_text = true
	top.add_child(_script_path_lbl)

	_script_stats_lbl = Label.new()
	_script_stats_lbl.text = "calls: 0"
	_script_stats_lbl.clip_text = true
	_script_stats_lbl.add_theme_color_override("font_color", Color("74f3d0"))
	_script_stats_lbl.add_theme_font_size_override("font_size", 12)
	top.add_child(_script_stats_lbl)

	_script_enabled_chk = CheckBox.new()
	_script_enabled_chk.text = "Enabled"
	_script_enabled_chk.button_pressed = true
	_script_enabled_chk.toggled.connect(func(on: bool):
		var actor = studio.builder.actor if is_instance_valid(studio) else null
		if is_instance_valid(actor):
			actor.behavior_script_enabled = on
			if actor.graph.get("script") is Dictionary:
				actor.graph.script.enabled = on
			_refresh_script_panel())
	top.add_child(_script_enabled_chk)

	var btn_reload := Button.new()
	btn_reload.text = "Reload"
	btn_reload.pressed.connect(func():
		var actor = studio.builder.actor if is_instance_valid(studio) else null
		if is_instance_valid(actor) and actor.has_method("reload_behavior_script_live"):
			actor.reload_behavior_script_live()
			_last_script_path_loaded = ""
			_last_script_hooks_sig = ""
			_refresh_script_panel()
			log_output("GDScript 리로드 완료: " + str(actor.behavior_script_path)))
	top.add_child(btn_reload)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	script_panel.add_child(split)

	_script_hooks_tree = Tree.new()
	_script_hooks_tree.custom_minimum_size.x = 340
	_script_hooks_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_script_hooks_tree.columns = 3
	_script_hooks_tree.column_titles_visible = true
	_script_hooks_tree.hide_root = true
	_script_hooks_tree.set_column_title(0, "State")
	_script_hooks_tree.set_column_title(1, "Hook Lifecycle")
	_script_hooks_tree.set_column_title(2, "GDScript Method")
	_script_hooks_tree.set_column_expand(0, false)
	_script_hooks_tree.set_column_custom_minimum_width(0, 110)
	_script_hooks_tree.set_column_expand(1, false)
	_script_hooks_tree.set_column_custom_minimum_width(1, 110)
	_script_hooks_tree.set_column_expand(2, true)
	_script_hooks_tree.item_selected.connect(func():
		var item := _script_hooks_tree.get_selected()
		if item and item.get_metadata(0) is String and item.get_metadata(0) != "":
			node_selected.emit(item.get_metadata(0), false))
	split.add_child(_script_hooks_tree)

	var right_vsplit := VSplitContainer.new()
	right_vsplit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_vsplit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(right_vsplit)

	_script_code_view = TextEdit.new()
	_script_code_view.editable = false
	_script_code_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_script_code_view.add_theme_font_size_override("font_size", 11)
	_script_code_view.placeholder_text = "연결된 Behavior GDScript 소스 코드가 여기에 표시됩니다."
	right_vsplit.add_child(_script_code_view)

	_script_log_view = RichTextLabel.new()
	_script_log_view.custom_minimum_size.y = 58
	_script_log_view.scroll_following = true
	_script_log_view.add_theme_font_size_override("normal_font_size", 11)
	right_vsplit.add_child(_script_log_view)

func _refresh_script_panel():
	if not is_instance_valid(_script_hooks_tree):
		return
	var actor = studio.builder.actor if is_instance_valid(studio) else null
	if not is_instance_valid(actor):
		_script_path_lbl.text = "(캐릭터 없음)"
		_script_stats_lbl.text = ""
		_script_hooks_tree.clear()
		_script_code_view.text = ""
		_script_log_view.clear()
		_last_script_path_loaded = ""
		_last_script_hooks_sig = ""
		return
	var doc: Dictionary = actor.graph
	var spath: String = str(doc.get("script", {}).get("path", actor.get("behavior_script_path")))
	var enabled: bool = bool(actor.get("behavior_script_enabled"))
	_script_enabled_chk.set_pressed_no_signal(enabled)
	_script_path_lbl.text = spath if spath != "" else "(연결된 GDScript 없음)"
	var stats: Dictionary = actor.get("script_stats") if "script_stats" in actor else {}
	_script_stats_lbl.text = "act:%d  pre:%d  gen:%d  ev:%d" % [
		int(stats.get("activate", 0)),
		int(stats.get("pre_update", 0)),
		int(stats.get("generate", 0)),
		int(stats.get("handle_event", 0)),
	]
	if spath != _last_script_path_loaded:
		_last_script_path_loaded = spath
		if spath != "" and FileAccess.file_exists(spath):
			_script_code_view.text = FileAccess.get_file_as_string(spath)
		else:
			_script_code_view.text = ""

	var active_state: String = str(actor.state) if studio.running else str(doc.get("start", ""))
	var hook_sig := "%s:%d:%s:%s" % [spath, int(doc.get("revision", 0)), active_state, str(enabled)]
	if hook_sig != _last_script_hooks_sig:
		_last_script_hooks_sig = hook_sig
		_script_hooks_tree.clear()
		var hroot := _script_hooks_tree.create_item()
		for sid in doc.get("nodes", {}):
			var sdict: Dictionary = doc.nodes[sid].get("script", {})
			if sdict.is_empty():
				continue
			for hk in sdict:
				var row := _script_hooks_tree.create_item(hroot)
				row.set_text(0, ("▶ " if sid == active_state else "") + sid)
				row.set_text(1, str(hk))
				row.set_text(2, str(sdict[hk]) + "()")
				row.set_metadata(0, sid)
				if sid == active_state:
					row.set_custom_color(0, Color("f0f078"))
					row.set_custom_color(1, Color("74f3d0"))
					row.set_custom_color(2, Color("f0f078"))
				else:
					row.set_custom_color(1, Color("9eb7d1"))

	if "script_logs" in actor:
		_script_log_view.clear()
		var logs: Array = actor.script_logs
		var start_i := maxi(0, logs.size() - 12)
		for idx in range(start_i, logs.size()):
			_script_log_view.append_text(str(logs[idx]) + "\n")

func log_output(msg: String):
	if not is_instance_valid(_output_log):
		return
	var ts := Time.get_time_string_from_system()
	_output_log.append_text("[%s] %s\n" % [ts, msg])

func focus_find(initial_query: String = ""):
	if is_instance_valid(_find_input):
		if initial_query != "":
			_find_input.text = initial_query
		_find_input.grab_focus()
		_find_input.select_all()
		run_find(_find_input.text)

func run_find(query: String) -> Array:
	var results: Array = []
	if not is_instance_valid(_find_tree):
		return results
	_find_tree.clear()
	var root := _find_tree.create_item()
	var actor = studio.builder.actor if is_instance_valid(studio) else null
	if not is_instance_valid(actor):
		return results
	var q := query.strip_edges().to_lower()
	var doc: Dictionary = actor.graph
	for id in doc.nodes:
		var n: Dictionary = doc.nodes[id]
		var clip := str(studio.builder.bindings.get(id, "미연결"))
		if q == "" or (id + " " + n.name + " " + clip).to_lower().contains(q):
			var row := _find_tree.create_item(root)
			row.set_text(0, "State")
			row.set_custom_color(0, HatShortcuts.NODE_COLORS.state_machine)
			row.set_text(1, "%s (%s)" % [n.name, id])
			row.set_text(2, "Clip: %s" % clip)
			row.set_metadata(0, id)
			results.append({"type": "State", "id": id, "name": n.name})
	for eid in doc.edges:
		var e: Dictionary = doc.edges[eid]
		var blob := "%s %s %s %s %s" % [eid, e.from, e.to, e.when, e.get("key", "")]
		if q == "" or blob.to_lower().contains(q):
			var row := _find_tree.create_item(root)
			row.set_text(0, "Event" if e.when == "event" else "Transition")
			row.set_custom_color(0, Color("ff9f43") if e.when == "event" else HatShortcuts.NODE_COLORS.transition)
			row.set_text(1, eid)
			row.set_text(2, "%s -> %s  (%s)" % [e.from, e.to, e.when])
			row.set_metadata(0, e.to)
			results.append({"type": "Transition", "id": eid, "to": e.to})
	for vid in doc.get("variables", {}):
		var v: Dictionary = doc.variables[vid]
		if q == "" or (vid + " " + v.name).to_lower().contains(q):
			var row := _find_tree.create_item(root)
			row.set_text(0, "Variable")
			row.set_custom_color(0, Color("8cc8f0"))
			row.set_text(1, "%s (%s)" % [v.name, vid])
			row.set_text(2, "%s = %s" % [v.get("type", Graph.infer_var_type(v.value)), str(v.value)])
			results.append({"type": "Variable", "id": vid, "name": v.name})
	return results

func run_rebuild_validation() -> Array:
	var issues: Array = []
	if not is_instance_valid(_rebuild_tree):
		return issues
	_rebuild_tree.clear()
	var root := _rebuild_tree.create_item()
	var actor = studio.builder.actor if is_instance_valid(studio) else null
	if not is_instance_valid(actor):
		var r := _rebuild_tree.create_item(root)
		r.set_text(0, "WARN")
		r.set_custom_color(0, Color("fde578"))
		r.set_text(1, "Scene")
		r.set_text(2, "캐릭터가 배치되지 않아 그래프를 리빌드할 수 없습니다.")
		issues.append({"severity": "WARN", "target": "Scene", "message": r.get_text(2)})
		return issues

	var doc: Dictionary = actor.graph
	if not doc.nodes.has(doc.start):
		issues.append({"severity": "ERROR", "target": "Start", "message": "시작 상태가 지정되지 않았습니다."})
	for id in doc.nodes:
		if not studio.builder.bindings.has(id):
			issues.append({"severity": "ERROR", "target": id, "message": "상태 '%s'에 연결된 애니메이션 클립이 없습니다." % doc.nodes[id].name})
	for miss in Graph.unreachable(doc):
		issues.append({"severity": "WARN", "target": miss, "message": "도달 불가 상태(Unreachable): %s" % miss})
	if actor.physics_asset:
		var bone_err: String = studio.builder.bone_error(doc.get("bones", {}))
		if bone_err != "":
			issues.append({"severity": "ERROR", "target": "PhysicsRig", "message": bone_err})
	const Codec = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
	var st_id := str(doc.get("st_id", studio._v6_active_docs.get("st_doc", {}).get("id", "st_active")))
	var st_name := str(doc.get("name", studio._v6_active_docs.get("st_doc", {}).get("name", "ActiveST")))
	var conv: Dictionary = Codec.graph_to_v6_st_and_layout(doc, st_id, st_name)
	var v_st: Dictionary = Codec.validate_st(conv.st)
	for serr in v_st.get("syntax_errors", []):
		issues.append({"severity": "ERROR", "target": "MotionFlowV6", "message": str(serr)})
	for sem_err in v_st.get("semantic_errors", []):
		issues.append({"severity": "ERROR", "target": "MotionFlowV6", "message": str(sem_err)})
	var script_meta: Dictionary = doc.get("script", {}) if doc.get("script") is Dictionary else {}
	var script_path := str(script_meta.get("path", studio._v6_active_docs.get("char_doc", {}).get("script", "")))
	var script_on := bool(script_meta.get("enabled", true)) if not script_meta.is_empty() else (script_path != "")
	if script_on and script_path != "":
		for cerr in Codec.validate_script_contract(conv.st, script_path):
			issues.append({"severity": "ERROR", "target": "ScriptContract", "message": str(cerr)})

	var has_errors := false
	for issue in issues:
		var row := _rebuild_tree.create_item(root)
		row.set_text(0, issue.severity)
		row.set_custom_color(0, Color("ff6b7a") if issue.severity == "ERROR" else Color("fde578"))
		row.set_text(1, issue.target)
		row.set_text(2, issue.message)
		if doc.nodes.has(issue.target):
			row.set_metadata(0, issue.target)
		if issue.severity == "ERROR":
			has_errors = true

	if not has_errors and actor.ready_to_play():
		actor.rebuild()
		var ok_row := _rebuild_tree.create_item(root)
		ok_row.set_text(0, "OK")
		ok_row.set_custom_color(0, Color("4bd7af"))
		ok_row.set_text(1, "Graph rev.%d" % doc.revision)
		ok_row.set_text(2, "리빌드 성공 · 상태 %d개, 전이 %d개, 경고 %d건" % [doc.nodes.size(), doc.edges.size(), issues.size()])
		log_output("Rebuild All (Ctrl+E): 성공 (상태 %d, 전이 %d, 경고 %d)" % [doc.nodes.size(), doc.edges.size(), issues.size()])
	else:
		log_output("Rebuild All (Ctrl+E): %d건의 오류/경고 발견" % issues.size())
	return issues

func refresh_static(force := false):
	if force:
		_last_events_sig = ""
		_last_vars_sig = ""
		_last_reviews_sig = ""
		_last_script_hooks_sig = ""
		_last_active_sig = ""
		_last_internal_ms = 0
		_last_internal_state_id = ""
		_last_script_ms = 0
	_refresh_events_panel()
	_refresh_variables_panel()
	_refresh_reviews_panel()
	_refresh_script_panel()

func _refresh_events_panel():
	var pie_on: bool = is_instance_valid(studio) and studio.has_method("is_pie_attached") and studio.is_pie_attached()
	var actor = studio.builder.actor if is_instance_valid(studio) else null
	var pie_events: Array = studio.live_client.instance_detail.get("events", []) if pie_on else []
	var ev_filter: String = _event_filter_edit.text.strip_edges().to_lower() if is_instance_valid(_event_filter_edit) else ""
	var sig: String = "pie:%s:%d:%s" % [studio.live_client.subscribed_id, pie_events.size(), ev_filter] if pie_on else (
		"loc:%d:%s:%d:%s" % [actor.graph.revision, str(studio.running), actor.graph.edges.size(), ev_filter] if is_instance_valid(actor) else "empty"
	)
	if sig == _last_events_sig:
		return
	_last_events_sig = sig
	for c in _events_list.get_children():
		c.queue_free()

	var rows_data: Array = []
	if pie_on and not pie_events.is_empty():
		for ev in pie_events:
			rows_data.append({"id": str(ev.get("event_name", ev.get("id", ""))), "from": str(ev.get("from", "*")), "to": str(ev.get("to", ""))})
	elif is_instance_valid(actor):
		for eid in actor.graph.edges:
			var e: Dictionary = actor.graph.edges[eid]
			if e.when == "event" or str(e.get("event_name", "")) != "":
				rows_data.append({"id": str(e.get("event_name", eid)), "edge_id": eid, "from": e.from, "to": e.to})

	if rows_data.is_empty():
		var none_lbl := Label.new()
		none_lbl.text = "캐릭터를 배치하거나 PIE 인스턴스에 연결하면 이벤트 목록이 표시됩니다."
		none_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		none_lbl.add_theme_color_override("font_color", Color("8da5be"))
		_events_list.add_child(none_lbl)
		return

	var can_raise: bool = pie_on or (is_instance_valid(studio) and studio.running)
	var shown := 0
	for entry in rows_data:
		if ev_filter != "" and not (ev_filter in str(entry.id).to_lower() or ev_filter in str(entry.from).to_lower() or ev_filter in str(entry.to).to_lower()):
			continue
		shown += 1
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		_events_list.add_child(row)
		var lbl := Label.new()
		lbl.text = "%s (%s→%s)" % [entry.id, entry.from, entry.to]
		lbl.tooltip_text = "%s (%s -> %s)" % [entry.id, entry.from, entry.to]
		lbl.clip_text = true
		lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_size_override("font_size", 12)
		row.add_child(lbl)
		var btn := Button.new()
		btn.text = "Raise"
		btn.custom_minimum_size = Vector2(54, 24)
		btn.disabled = not can_raise
		var ev_id: String = str(entry.get("edge_id", entry.id))
		btn.pressed.connect(func():
			if is_instance_valid(studio):
				studio.raise_event_live(ev_id))
		row.add_child(btn)
	if shown == 0 and ev_filter != "":
		var no_match := Label.new()
		no_match.text = "필터 '%s'에 해당하는 이벤트가 없습니다." % ev_filter
		no_match.add_theme_color_override("font_color", Color("8da5be"))
		_events_list.add_child(no_match)

func _refresh_variables_panel():
	var pie_on: bool = is_instance_valid(studio) and studio.has_method("is_pie_attached") and studio.is_pie_attached()
	var actor = studio.builder.actor if is_instance_valid(studio) else null

	var var_defs := {}
	var live_vals := {}
	if pie_on:
		var pgraph: Dictionary = studio.live_client.instance_detail.get("graph", {})
		var_defs = pgraph.get("variables", {}).duplicate(true)
		live_vals = studio.live_client.last_frame.get("variables", studio.live_client.instance_detail.get("variables", {}))
		for k in live_vals:
			if not var_defs.has(k):
				var_defs[k] = {"name": k, "value": live_vals[k], "type": Graph.infer_var_type(live_vals[k])}
	elif is_instance_valid(actor):
		var_defs = actor.graph.get("variables", {})
		live_vals = actor.variables if studio.running else {}

	var v_filter: String = _var_filter_edit.text.strip_edges().to_lower() if is_instance_valid(_var_filter_edit) else ""
	var struct_sig: String = ("pie:" + studio.live_client.subscribed_id + ":" + str(var_defs.keys()) + ":" + v_filter) if pie_on else (
		("loc:" + str(actor.graph.revision) + ":" + str(studio.running) + ":" + str(var_defs.keys()) + ":" + v_filter) if is_instance_valid(actor) else "empty"
	)
	if struct_sig == _last_vars_sig and not _var_row_controls.is_empty():
		for vid in var_defs:
			if not _var_row_controls.has(vid): continue
			var ctrl: Dictionary = _var_row_controls[vid]
			var spec: Dictionary = var_defs[vid]
			var cur_val = live_vals.get(vid, spec.get("value", false))
			if ctrl.type == "bool" and is_instance_valid(ctrl.get("check")):
				ctrl.check.set_pressed_no_signal(bool(cur_val))
			else:
				if is_instance_valid(ctrl.get("slider")): ctrl.slider.set_value_no_signal(float(cur_val))
				if is_instance_valid(ctrl.get("spin")): ctrl.spin.set_value_no_signal(float(cur_val))
		return
	if struct_sig == _last_vars_sig:
		return
	_last_vars_sig = struct_sig
	_var_row_controls.clear()
	for c in _vars_list.get_children():
		c.queue_free()

	if var_defs.is_empty():
		var empty := Label.new()
		empty.text = "등록된 변수가 없습니다. 상단에서 bool/int/float 변수를 추가하세요."
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.add_theme_color_override("font_color", Color("8da5be"))
		_vars_list.add_child(empty)
		return

	for vid in var_defs:
		var spec: Dictionary = var_defs[vid]
		var var_id: String = vid
		var var_name: String = str(spec.get("name", vid))
		if v_filter != "" and not (v_filter in var_name.to_lower() or v_filter in var_id.to_lower()):
			continue
		var cur_val = live_vals.get(vid, spec.get("value", false))
		var vtype: String = str(spec.get("type", Graph.infer_var_type(cur_val)))

		if vtype == "bool":
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 6)
			_vars_list.add_child(row)
			var cb := CheckBox.new()
			cb.text = var_name if (var_name == vid or vid in var_name) else "%s (%s)" % [var_name, vid]
			cb.tooltip_text = "%s (%s · bool)" % [var_name, vid]
			cb.clip_text = true
			cb.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			cb.custom_minimum_size.x = 40
			cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cb.set_pressed_no_signal(bool(cur_val))
			cb.toggled.connect(func(on):
				if pie_on or studio.running:
					studio.set_variable_live(var_id, on)
				else:
					studio.perform("graph", {"op": "variable", "id": var_id, "name": var_name, "type": "bool", "value": on}, "UI"))
			row.add_child(cb)
			_var_row_controls[vid] = {"type": "bool", "check": cb}
		else:
			var box := VBoxContainer.new()
			box.add_theme_constant_override("separation", 2)
			_vars_list.add_child(box)
			var top_row := HBoxContainer.new()
			top_row.add_theme_constant_override("separation", 6)
			box.add_child(top_row)
			var lbl := Label.new()
			lbl.text = "%s [%s]" % [var_name, vtype]
			lbl.tooltip_text = "%s (%s · %s)" % [var_name, vid, vtype]
			lbl.clip_text = true
			lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			lbl.custom_minimum_size.x = 40
			lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			lbl.add_theme_font_size_override("font_size", 12)
			top_row.add_child(lbl)
			var vmin: float = float(spec.get("min", 0.0 if vtype == "int" else -10.0))
			var vmax: float = float(spec.get("max", 10.0))
			if vmax <= vmin: vmax = vmin + 1.0
			var slider := HSlider.new()
			slider.min_value = vmin
			slider.max_value = vmax
			slider.step = 1.0 if vtype == "int" else maxf(0.01, (vmax - vmin) / 100.0)
			slider.custom_minimum_size.x = 56
			slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			slider.set_value_no_signal(clampf(float(cur_val), vmin, vmax))
			var spin := SpinBox.new()
			spin.min_value = float(spec.get("min", -10000.0))
			spin.max_value = float(spec.get("max", 10000.0))
			spin.step = 1.0 if vtype == "int" else 0.05
			spin.custom_minimum_size.x = 64
			spin.set_value_no_signal(float(cur_val))
			var apply_num := func(nv: float):
				var typed_v = int(round(nv)) if vtype == "int" else float(nv)
				slider.set_value_no_signal(clampf(float(typed_v), vmin, vmax))
				spin.set_value_no_signal(float(typed_v))
				if pie_on or studio.running:
					studio.set_variable_live(var_id, typed_v)
				else:
					studio.perform("graph", {"op": "variable", "id": var_id, "name": var_name, "type": vtype, "value": typed_v}, "UI")
			slider.value_changed.connect(apply_num)
			spin.value_changed.connect(apply_num)
			var slider_row := HBoxContainer.new()
			slider_row.add_theme_constant_override("separation", 6)
			box.add_child(slider_row)
			slider_row.add_child(slider)
			slider_row.add_child(spin)
			_var_row_controls[vid] = {"type": vtype, "slider": slider, "spin": spin}

func sync_variable_values(live_vals: Dictionary):
	if live_vals.is_empty():
		return
	if _var_row_controls.is_empty():
		if is_instance_valid(variables_panel) and variables_panel.is_visible_in_tree():
			_refresh_variables_panel()
		return
	for vid in _var_row_controls:
		if not live_vals.has(vid):
			continue
		var ctrl: Dictionary = _var_row_controls[vid]
		var cur_val = live_vals[vid]
		if ctrl.type == "bool" and is_instance_valid(ctrl.get("check")):
			var b := bool(cur_val)
			if ctrl.check.button_pressed != b:
				ctrl.check.set_pressed_no_signal(b)
		else:
			var f := float(cur_val)
			if is_instance_valid(ctrl.get("slider")) and not is_equal_approx(ctrl.slider.value, f):
				ctrl.slider.set_value_no_signal(f)
			if is_instance_valid(ctrl.get("spin")) and not is_equal_approx(ctrl.spin.value, f):
				ctrl.spin.set_value_no_signal(f)

func collect_review_notes() -> Array:
	var items: Array = []
	var re := RegEx.new()
	re.compile("#[A-Za-z0-9_가-힣-]+")
	if is_instance_valid(studio):
		var comments: Dictionary = studio.history.style.get("comments", {})
		for step_key in comments:
			var txt := str(comments[step_key])
			for m in re.search_all(txt):
				items.append({"tag": m.get_string(), "source": "History #" + str(step_key), "note": txt, "state_id": ""})
		var actor = studio.builder.actor
		if is_instance_valid(actor):
			var note_map: Dictionary = studio.get("state_notes") if "state_notes" in studio else {}
			for sid in actor.graph.nodes:
				var note := str(note_map.get(sid, actor.graph.nodes[sid].get("note", "")))
				if note == "":
					continue
				var matches := re.search_all(note)
				if matches.is_empty():
					items.append({"tag": "#note", "source": "State: " + sid, "note": note, "state_id": sid})
				else:
					for m in matches:
						items.append({"tag": m.get_string(), "source": "State: " + sid, "note": note, "state_id": sid})
	return items

func _refresh_reviews_panel():
	var items := collect_review_notes()
	var sig := str(items.size()) + ":" + _review_filter_tag + ":" + str(items)
	if sig == _last_reviews_sig:
		return
	_last_reviews_sig = sig
	for c in _reviews_tag_bar.get_children():
		c.queue_free()
	var tags := {}
	for it in items:
		tags[it.tag] = tags.get(it.tag, 0) + 1
	var all_btn := Button.new()
	all_btn.text = "All (%d)" % items.size()
	all_btn.pressed.connect(func():
		_review_filter_tag = ""
		_last_reviews_sig = ""
		_refresh_reviews_panel())
	_reviews_tag_bar.add_child(all_btn)
	for tag in tags:
		var tb := Button.new()
		tb.text = "%s (%d)" % [tag, tags[tag]]
		var t_str: String = tag
		tb.pressed.connect(func():
			_review_filter_tag = t_str
			_last_reviews_sig = ""
			_refresh_reviews_panel())
		_reviews_tag_bar.add_child(tb)

	_reviews_tree.clear()
	var root := _reviews_tree.create_item()
	for it in items:
		if _review_filter_tag != "" and it.tag != _review_filter_tag:
			continue
		var row := _reviews_tree.create_item(root)
		row.set_text(0, it.tag)
		row.set_custom_color(0, Color("fde578"))
		row.set_text(1, it.source)
		row.set_text(2, it.note)
		row.set_metadata(0, it.state_id)

func update_live_telemetry(movie_or_pie_frame: Dictionary = {}, force := false):
	if not is_instance_valid(studio):
		return
	var pie_on: bool = studio.has_method("is_pie_attached") and studio.is_pie_attached()
	var frame := movie_or_pie_frame
	if frame.is_empty() and pie_on:
		frame = studio.live_client.last_frame
	elif frame.is_empty() and is_instance_valid(studio.hat_timeline) and studio.hat_timeline.is_movie_loaded():
		frame = studio.hat_timeline.current_movie_frame()

	var actor = studio.builder.actor
	var doc: Dictionary = {}
	if pie_on and studio.live_client.instance_detail.has("graph"):
		doc = studio.live_client.instance_detail.graph
	elif is_instance_valid(actor):
		doc = actor.graph
	if doc.is_empty() and frame.is_empty():
		_last_active_sig = "empty"
		_active_tree.clear()
		_internal_tree.clear()
		return

	var state_id: String = str(frame.get("state", actor.state if (is_instance_valid(actor) and studio.running) else doc.get("start", "")))
	var node_def: Dictionary = doc.get("nodes", {}).get(state_id, {})
	var clip_name: String = str(frame.get("clip", studio.builder.bindings.get(state_id, state_id)))
	var weights: Dictionary = frame.get("weights", actor.weights if (is_instance_valid(actor) and studio.running) else {})

	# --- Active Nodes Tree (hkActiveNodeList) ---
	var mod_on: bool = is_instance_valid(actor) and not pie_on and actor.modifier != null and actor.modifier.active
	var rag_on: bool = bool(frame.get("ragdoll", false)) or (is_instance_valid(actor) and actor.get("physical") != null and not actor.physical.bodies.is_empty())
	var active_sig := "%s|%s|%s|%s|%s|%s|%s|%d|%s|%s" % [
		state_id,
		clip_name,
		str(weights),
		str(pie_on),
		studio.live_client.subscribed_id if pie_on else "",
		str(frame.get("blend_mode", "")),
		str(frame.get("layer_clip", "")),
		int(doc.get("revision", 0)),
		str(mod_on),
		str(rag_on),
	]
	if force or active_sig != _last_active_sig:
		_last_active_sig = active_sig
		_active_tree.clear()
		var aroot := _active_tree.create_item()
		var sm_item := _active_tree.create_item(aroot)
		var sm_title := "PIE: %s" % studio.live_client.subscribed_id if pie_on else "Root StateMachine"
		sm_item.set_text(0, sm_title)
		sm_item.set_text(1, "StateMach")
		sm_item.set_text(2, "1.00")
		sm_item.set_custom_color(0, Color("4bd7af") if pie_on else HatShortcuts.NODE_COLORS.state_machine)
		sm_item.set_metadata(0, state_id)

		if state_id != "":
			var st_parent := sm_item
			var grp: String = str(node_def.get("group", ""))
			if grp != "":
				var cur_parent := sm_item
				for part in grp.split("/", false):
					var grp_item := _active_tree.create_item(cur_parent)
					grp_item.set_text(0, "Sub-SM: " + str(part))
					grp_item.set_text(1, "StateMach")
					grp_item.set_text(2, "1.00")
					grp_item.set_custom_color(0, HatShortcuts.NODE_COLORS.state_machine)
					grp_item.set_metadata(0, state_id)
					cur_parent = grp_item
				st_parent = cur_parent
			var st_item := _active_tree.create_item(st_parent)
			st_item.set_text(0, "%s (%s)" % [node_def.get("name", state_id), state_id])
			st_item.set_text(1, "State")
			st_item.set_text(2, "1.00")
			st_item.set_custom_color(0, HatShortcuts.NODE_COLORS.state_machine)
			st_item.set_metadata(0, state_id)

			var parent_for_clip := st_item
			if node_def.has("selector"):
				var sel_def: Dictionary = node_def.selector
				var sl := _active_tree.create_item(st_item)
				sl.set_text(0, "Selector (%s)" % str(sel_def.get("var_id", "")))
				sl.set_text(1, "Selector")
				sl.set_text(2, "1.00")
				sl.set_custom_color(0, HatShortcuts.NODE_COLORS.generator)
				sl.set_metadata(0, state_id)
				parent_for_clip = sl
			elif node_def.has("blend") or str(frame.get("blend_mode", "")) != "":
				var bl := _active_tree.create_item(st_item)
				bl.set_text(0, "Blend (%s)" % node_def.get("blend", {}).get("mode", frame.get("blend_mode", "")))
				bl.set_text(1, "Blend")
				bl.set_text(2, "1.00")
				bl.set_custom_color(0, HatShortcuts.NODE_COLORS.blend)
				bl.set_metadata(0, state_id)
				for wk in weights:
					if str(wk).begins_with("layer:"): continue
					var ch_i := _active_tree.create_item(bl)
					ch_i.set_text(0, str(wk))
					ch_i.set_text(1, "Clip")
					ch_i.set_text(2, "%.2f" % float(weights[wk]))
					ch_i.set_custom_color(0, HatShortcuts.NODE_COLORS.clip)
					ch_i.set_metadata(0, str(wk) if doc.get("nodes", {}).has(str(wk)) else state_id)
				parent_for_clip = bl
			if node_def.has("layer") or str(frame.get("layer_clip", "")) != "":
				var ly := _active_tree.create_item(st_item)
				var lclip: String = str(node_def.get("layer", {}).get("clip", frame.get("layer_clip", "")))
				var lw: float = float(weights.get("layer:" + lclip, node_def.get("layer", {}).get("weight", 1.0)))
				ly.set_text(0, "Layer (%s)" % lclip)
				ly.set_text(1, "Layer")
				ly.set_text(2, "%.2f" % lw)
				ly.set_custom_color(0, HatShortcuts.NODE_COLORS.blend)
				ly.set_metadata(0, state_id)

			if not node_def.has("blend") or weights.is_empty():
				var cl := _active_tree.create_item(parent_for_clip)
				cl.set_text(0, clip_name)
				cl.set_text(1, "Clip")
				cl.set_text(2, "1.00")
				cl.set_custom_color(0, HatShortcuts.NODE_COLORS.clip)
				cl.set_metadata(0, state_id)

			if is_instance_valid(actor) and not pie_on:
				if actor.modifier != null and actor.modifier.active:
					var mparts := []
					if not actor.modifier.feet.is_empty(): mparts.append("FootIK")
					if actor.modifier.get("quadruped_active"): mparts.append("Quadruped(g=%.2f)" % float(actor.modifier.get("world_gain")))
					if actor.modifier.get("hand_ik_active"): mparts.append("HandIK")
					if actor.modifier.get("jiggler_active"): mparts.append("Jiggler")
					if actor.modifier.get("twist_active"): mparts.append("Twist")
					if actor.modifier.torso >= 0: mparts.append("Torso")
					if actor.modifier.look_bone >= 0: mparts.append("LookAtIK")
					if actor.modifier.get("mirror_active"): mparts.append("Mirror")
					var md := _active_tree.create_item(st_item)
					md.set_text(0, "PoseModifier (%s)" % "/".join(mparts))
					md.set_text(1, "Modifier")
					md.set_text(2, "1.00")
					md.set_custom_color(0, HatShortcuts.NODE_COLORS.modifier)
					md.set_metadata(0, state_id)
				if "attachment_nodes" in actor and not actor.attachment_nodes.is_empty():
					var at_item := _active_tree.create_item(st_item)
					at_item.set_text(0, "Attachments (%d)" % actor.attachment_nodes.size())
					at_item.set_text(1, "Attach")
					at_item.set_text(2, "1.00")
					at_item.set_custom_color(0, HatShortcuts.NODE_COLORS.clip)
					at_item.set_metadata(0, state_id)
				if "_extra_layer_mixers" in actor and not actor._extra_layer_mixers.is_empty():
					var xl := _active_tree.create_item(st_item)
					xl.set_text(0, "MultiLayers (%d)" % actor._extra_layer_mixers.size())
					xl.set_text(1, "Layer")
					xl.set_text(2, "1.00")
					xl.set_custom_color(0, HatShortcuts.NODE_COLORS.blend)
					xl.set_metadata(0, state_id)
				var live_rag_cnt: int = actor.physical.bodies.size() if (actor.get("physical") != null and not actor.physical.bodies.is_empty()) else 0
				var movie_rag: bool = bool(frame.get("ragdoll", false))
				if live_rag_cnt > 0 or movie_rag:
					var body_cnt: int = live_rag_cnt if live_rag_cnt > 0 else (actor.physical.slots.size() if actor.get("physical") != null else 0)
					var rd := _active_tree.create_item(st_item)
					rd.set_text(0, "PhysicsRagdoll (%d bodies)" % body_cnt)
					rd.set_text(1, "Ragdoll")
					rd.set_text(2, "1.00")
					rd.set_custom_color(0, HatShortcuts.NODE_COLORS.modifier)
					rd.set_metadata(0, state_id)

	var now_ms := Time.get_ticks_msec()
	var script_visible := is_instance_valid(script_panel) and script_panel.is_visible_in_tree()
	if force or (script_visible and now_ms - _last_script_ms >= 100):
		_last_script_ms = now_ms
		_refresh_script_panel()

	# --- Node Internal State Tree (hkInternalStatePanel) ---
	if not force and is_instance_valid(internal_state_panel) and not internal_state_panel.is_visible_in_tree():
		return
	if not force and state_id == _last_internal_state_id and str(frame.get("winner", "")) == "" and (now_ms - _last_internal_ms) < 100:
		return
	_last_internal_ms = now_ms
	_last_internal_state_id = state_id
	_internal_tree.clear()
	var iroot := _internal_tree.create_item()
	var add_kv := func(parent_item: TreeItem, k: String, v: String, col := Color("dce8f5")):
		var row := _internal_tree.create_item(parent_item)
		row.set_text(0, k)
		row.set_text(1, v)
		row.set_custom_color(1, col)
		return row

	var is_movie: bool = is_instance_valid(studio.hat_timeline) and studio.hat_timeline.is_movie_loaded()
	var mode_tag := "Movie Frame" if is_movie else ("PIE Live · %s (%s:%d)" % [studio.live_client.subscribed_id, studio.live_client.host, studio.live_client.port] if pie_on else ("Live Simulation" if studio.running else "Edit / Ready"))
	var mode_col := Color("fde578") if is_movie else (Color("5df2c8") if pie_on else Color("4bd7af"))
	add_kv.call(iroot, "Source Mode", mode_tag, mode_col)
	add_kv.call(iroot, "Active State", "%s (%s)" % [node_def.get("name", state_id), state_id], HatShortcuts.NODE_COLORS.state_machine)
	var prev_st: String = str(frame.get("previous_state", actor.previous_state if is_instance_valid(actor) else ""))
	if prev_st != "":
		add_kv.call(iroot, "Previous State", prev_st, Color("9eb7d1"))
	add_kv.call(iroot, "Bound Clip", clip_name, HatShortcuts.NODE_COLORS.clip)
	var tick_val: int = int(frame.get("tick", actor.tick if is_instance_valid(actor) else 0))
	var rev_val: int = int(frame.get("revision", doc.get("revision", 0)))
	var st_time: float = float(frame.get("state_time", actor.state_time if is_instance_valid(actor) else 0.0))
	var clip_len: float = float(frame.get("clip_len", 0.0))
	if clip_len <= 0.0 and is_instance_valid(actor):
		var player := actor.get_node_or_null("AnimationPlayer") as AnimationPlayer
		if is_instance_valid(player) and player.has_animation(state_id):
			clip_len = player.get_animation(state_id).length
	add_kv.call(iroot, "Tick / Graph Rev", "%d  /  rev.%d" % [tick_val, rev_val])
	add_kv.call(iroot, "Local Time / Duration", "%.3fs / %.3fs" % [st_time, clip_len])
	var pos_arr = frame.get("position", [actor.position.x, actor.position.y, actor.position.z] if is_instance_valid(actor) else [0.0, 0.0, 0.0])
	add_kv.call(iroot, "World Position", "(%.2f, %.2f, %.2f)" % [pos_arr[0], pos_arr[1], pos_arr[2]])
	var vel_arr = frame.get("velocity", [actor.velocity.x, actor.velocity.y, actor.velocity.z] if is_instance_valid(actor) else [0.0, 0.0, 0.0])
	add_kv.call(iroot, "Velocity", "(%.2f, %.2f, %.2f) m/s" % [vel_arr[0], vel_arr[1], vel_arr[2]])
	add_kv.call(iroot, "Heading Yaw", "%.1f°" % rad_to_deg(float(frame.get("yaw", actor.rotation.y if is_instance_valid(actor) else 0.0))))
	if doc.get("active_anim_set", "") != "" or doc.get("active_anim_bundle", "") != "":
		add_kv.call(iroot, "AnimSet / Bundle", "set=%s | bundle=%s" % [str(doc.get("active_anim_set", "-")), str(doc.get("active_anim_bundle", "-"))], Color("e879f9"))
	if is_instance_valid(actor) and actor.modifier != null:
		var m = actor.modifier
		if m.get("hand_ik_active") or m.get("quadruped_active") or m.get("jiggler_active") or m.get("twist_active"):
			add_kv.call(iroot, "Extended Rig Mods", "HandIK=%s Quad=%s(gain=%.2f) Jig=%s Twist=%s" % [
				str(m.get("hand_ik_active")), str(m.get("quadruped_active")), float(m.get("world_gain")), str(m.get("jiggler_active")), str(m.get("twist_active"))
			], Color("38bdf8"))
	if is_instance_valid(actor) and "last_payload_event" in actor and not actor.last_payload_event.is_empty():
		add_kv.call(iroot, "EventPayload", "%s (shake=%.2f burst=%.2f)" % [
			str(actor.last_payload_event.get("event", "")), float(actor.active_camera_shake), float(actor.active_particle_burst.get("ttl", 0.0))
		], Color("fb923c"))

	if not weights.is_empty():
		var w_branch := add_kv.call(iroot, "Blend Weights", "%d channels" % weights.size(), HatShortcuts.NODE_COLORS.blend)
		for wk in weights:
			add_kv.call(w_branch, str(wk), "%.3f" % float(weights[wk]))

	var winner: String = str(frame.get("winner", ""))
	if not frame.is_empty():
		add_kv.call(iroot, "Transition Winner", winner if winner != "" else "—", Color("4bd7af") if winner != "" else Color("8da5be"))
		var ev_str: String = str(frame.get("event", ""))
		if ev_str != "":
			add_kv.call(iroot, "Last Event", ev_str, Color("ff9f43"))
		var emitted: Array = frame.get("emitted_events", [])
		if not emitted.is_empty():
			add_kv.call(iroot, "Emitted / Triggers", ", ".join(emitted), Color("fde578"))
		var conds: Array = frame.get("conditions", [])
		if not conds.is_empty():
			var c_branch := add_kv.call(iroot, "Condition Trace", "%d evaluated" % conds.size())
			for c in conds:
				add_kv.call(c_branch, "%s (%s)" % [c.id, c.condition], "%s [pri:%d]" % ["PASS" if c.passed else "FAIL", c.priority],
					Color("4bd7af") if c.passed else Color("ff7b88"))
	elif is_instance_valid(actor) and actor.last_result:
		var tr: Dictionary = actor.inspect_frame(actor.last_result)
		add_kv.call(iroot, "Transition Winner", tr.winner if tr.winner != "" else "—", Color("4bd7af") if tr.winner != "" else Color("8da5be"))
		if tr.event != "":
			add_kv.call(iroot, "Last Raised Event", tr.event, Color("ff9f43"))
		var cond_branch := add_kv.call(iroot, "Condition Trace", "%d evaluated" % tr.conditions.size())
		for c in tr.conditions:
			var status_txt := "WINNER" if c.id == tr.winner else ("PASS" if c.passed else "FAIL")
			add_kv.call(cond_branch, "%s (%s)" % [c.id, c.condition], "%s [pri:%d]" % [status_txt, c.priority],
				Color("4bd7af") if c.passed else Color("ff7b88"))

	var vars_dict: Dictionary = frame.get("variables", actor.variables if is_instance_valid(actor) else {})
	if not vars_dict.is_empty():
		var v_branch := add_kv.call(iroot, "Typed Variables", "%d vars" % vars_dict.size(), Color("8cc8f0"))
		for vid in vars_dict:
			add_kv.call(v_branch, str(vid), str(vars_dict[vid]))
	if is_instance_valid(actor) and actor.get("behavior_script_path") != "":
		var st_stats: Dictionary = actor.script_stats
		add_kv.call(iroot, "GDScript", "%s (act:%d pre:%d)" % [actor.behavior_script_path.get_file(), int(st_stats.get("activate", 0)), int(st_stats.get("pre_update", 0))], Color("f0f078"))

func show_connect_dialog() -> AcceptDialog:
	# Exact HAT Network > Connect... (Shift+N) ConnectDialog.cs + Multi-PIE Instance Discovery
	var existing := studio.get_node_or_null("HatConnectDialog") as AcceptDialog
	if is_instance_valid(existing):
		existing.popup_centered_clamped(Vector2i(660, 480), 0.92)
		return existing
	var dialog := AcceptDialog.new()
	dialog.name = "HatConnectDialog"
	dialog.title = "Network > Connect... (Shift+N)  ·  PIE Live Link / Remote VDB"
	dialog.ok_button_text = "닫기"
	studio.add_child(dialog)

	var root := VBoxContainer.new()
	root.custom_minimum_size = Vector2(620, 400)
	root.add_theme_constant_override("separation", 8)
	dialog.add_child(root)

	_header(root, "PIE 멀티 인스턴스 & 멀티 MotionStudio 실시간 연동 (HAS Remote VDB)")

	var mode_tabs := TabContainer.new()
	mode_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(mode_tabs)

	# Tab 1: PIE Live Instances (Multi-Process / Multi-Instance Discovery & Attach)
	var pie_tab := VBoxContainer.new()
	pie_tab.name = "PIE Live Instances"
	pie_tab.add_theme_constant_override("separation", 6)
	mode_tabs.add_child(pie_tab)

	var pie_bar := HBoxContainer.new()
	pie_bar.add_theme_constant_override("separation", 6)
	pie_tab.add_child(pie_bar)
	var pie_host_edit := LineEdit.new()
	pie_host_edit.text = remote_host
	pie_host_edit.custom_minimum_size.x = 120
	pie_bar.add_child(pie_host_edit)
	var pie_port_spin := SpinBox.new()
	pie_port_spin.min_value = 1024
	pie_port_spin.max_value = 65535
	pie_port_spin.value = remote_port
	pie_bar.add_child(pie_port_spin)

	var pie_status := Label.new()
	pie_status.add_theme_font_size_override("font_size", 12)
	pie_tab.add_child(pie_status)

	var inst_tree := Tree.new()
	inst_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	inst_tree.columns = 5
	inst_tree.column_titles_visible = true
	inst_tree.hide_root = true
	inst_tree.set_column_title(0, "PIE Session")
	inst_tree.set_column_title(1, "Port")
	inst_tree.set_column_title(2, "Instance ID")
	inst_tree.set_column_title(3, "Active State")
	inst_tree.set_column_title(4, "Bones")
	inst_tree.set_column_expand(0, true)
	inst_tree.set_column_expand(1, false)
	inst_tree.set_column_custom_minimum_width(1, 62)
	inst_tree.set_column_expand(2, true)
	inst_tree.set_column_expand(3, false)
	inst_tree.set_column_custom_minimum_width(3, 96)
	inst_tree.set_column_expand(4, false)
	inst_tree.set_column_custom_minimum_width(4, 52)
	pie_tab.add_child(inst_tree)

	var populate_pie := func():
		inst_tree.clear()
		var iroot := inst_tree.create_item()
		var sessions := HatLiveLinkClient.discover_pie_sessions()
		var count := 0
		for s in sessions:
			var sport: int = int(s.get("port", 0))
			var sname := "%s (PID %d)" % [str(s.get("scene", "PIE")), int(s.get("pid", 0))]
			for inst in s.get("instances", []):
				count += 1
				var row := inst_tree.create_item(iroot)
				row.set_text(0, sname)
				row.set_text(1, str(sport))
				row.set_text(2, str(inst.get("id", "")))
				row.set_custom_color(2, Color("74f3d0"))
				row.set_text(3, str(inst.get("state", "")))
				row.set_text(4, str(int(inst.get("bone_count", 0))))
				row.set_metadata(0, {"host": "127.0.0.1", "port": sport, "id": str(inst.get("id", ""))})
		if studio.is_pie_attached():
			pie_status.text = "연결됨: %s (%s:%d)  ·  발견된 PIE 인스턴스 %d개" % [studio.live_client.subscribed_id, studio.live_client.host, studio.live_client.port, count]
			pie_status.add_theme_color_override("font_color", Color("4bd7af"))
		else:
			pie_status.text = "발견된 실행 중 PIE 인스턴스 %d개 · 행을 선택하고 Attach (또는 더블클릭)" % count
			pie_status.add_theme_color_override("font_color", Color("fde578"))

	var do_attach := func():
		var sel := inst_tree.get_selected()
		if sel and sel.get_metadata(0) is Dictionary:
			var m: Dictionary = sel.get_metadata(0)
			studio.preferred_pie_target = str(m.id)
			studio.attach_pie_instance(m.host, int(m.port), m.id)
			populate_pie.call()
		else:
			studio.live_client.connect_to(pie_host_edit.text.strip_edges(), int(pie_port_spin.value))
			log_output("PIE TCP 연결 시도: %s:%d" % [pie_host_edit.text.strip_edges(), int(pie_port_spin.value)])

	inst_tree.item_activated.connect(do_attach)

	var btn_refresh := Button.new()
	btn_refresh.text = "⟳ Refresh"
	btn_refresh.pressed.connect(populate_pie)
	pie_bar.add_child(btn_refresh)
	var btn_attach := Button.new()
	btn_attach.text = "Attach"
	btn_attach.pressed.connect(do_attach)
	pie_bar.add_child(btn_attach)
	var btn_detach := Button.new()
	btn_detach.text = "Detach"
	btn_detach.pressed.connect(func():
		studio.set_auto_attach(false)
		studio.detach_pie_instance()
		populate_pie.call())
	pie_bar.add_child(btn_detach)
	var btn_new_studio := Button.new()
	btn_new_studio.text = "+ New Studio"
	btn_new_studio.tooltip_text = "다른 PIE 인스턴스를 동시 모니터링할 별도 MotionStudio 인스턴스를 엽니다."
	btn_new_studio.pressed.connect(func(): studio.spawn_additional_studio())
	pie_bar.add_child(btn_new_studio)

	populate_pie.call()

	# Tab 2: Local Simulation
	var local_tab := VBoxContainer.new()
	local_tab.name = "Local Simulation"
	local_tab.add_theme_constant_override("separation", 6)
	mode_tabs.add_child(local_tab)
	var local_desc := Label.new()
	local_desc.text = "로컬 내장 시뮬레이션(3D Viewport)으로 전환합니다.\nSpace로 시뮬레이션 시작/일시정지, Shift+Space로 타임라인 녹화 및 무비 스크럽이 가능합니다."
	local_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	local_tab.add_child(local_desc)
	var btn_local := Button.new()
	btn_local.text = "Switch to Local Simulation"
	btn_local.pressed.connect(func():
		studio.set_auto_attach(false)
		studio.detach_pie_instance()
		if studio.mcp.server.is_listening():
			studio.action("mcp")
		remote_connected = false
		connection_changed.emit("local", true)
		log_output("Switched to Local Simulation mode.")
		dialog.hide())
	local_tab.add_child(btn_local)

	# Tab 3: Remote MCP Server (127.0.0.1:17643)
	var mcp_tab := VBoxContainer.new()
	mcp_tab.name = "MCP Server"
	mcp_tab.add_theme_constant_override("separation", 6)
	mode_tabs.add_child(mcp_tab)
	var mcp_lbl := Label.new()
	mcp_lbl.text = "MotionStudio 에디터 자동화용 로컬 MCP 서버 (127.0.0.1:17643)"
	mcp_tab.add_child(mcp_lbl)
	var btn_mcp := Button.new()
	btn_mcp.text = "Stop MCP Server" if studio.mcp.server.is_listening() else "Start MCP Server"
	btn_mcp.pressed.connect(func():
		studio.action("mcp")
		btn_mcp.text = "Stop MCP Server" if studio.mcp.server.is_listening() else "Start MCP Server")
	mcp_tab.add_child(btn_mcp)

	# Tab 4: File Connection (Movie .mst)
	var file_tab := VBoxContainer.new()
	file_tab.name = "File (Movie .mst)"
	file_tab.add_theme_constant_override("separation", 6)
	mode_tabs.add_child(file_tab)
	var file_desc := Label.new()
	file_desc.text = "녹화된 MotionStudio 무비 파일(.mst)을 열어 오프라인 타임라인 스크럽 및 프레임 단위 내부 상태 검사를 수행합니다."
	file_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	file_tab.add_child(file_desc)
	var btn_open_mst := Button.new()
	btn_open_mst.text = "Load Movie File (.mst)..."
	btn_open_mst.pressed.connect(func():
		dialog.hide()
		if is_instance_valid(studio.hat_timeline):
			studio.hat_timeline.open_load_movie_dialog())
	file_tab.add_child(btn_open_mst)

	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free())
	dialog.popup_centered_clamped(Vector2i(660, 480), 0.92)
	return dialog
