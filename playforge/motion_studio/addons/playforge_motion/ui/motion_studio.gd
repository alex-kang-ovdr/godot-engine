@tool
extends VBoxContainer

const Controller = preload("res://addons/playforge_motion/controller.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const IO = preload("res://addons/playforge_motion/io/motion_io.gd")
const Preview = preload("res://addons/playforge_motion/ui/motion_preview.gd")
const EventTimeline = preload("res://addons/playforge_motion/ui/motion_event_timeline.gd")
const KeyBatch = preload("res://addons/playforge_motion/core/key_batch.gd")
const AgentPanel = preload("res://addons/playforge_motion/ui/motion_agent_panel.gd")
const Timeline = preload("res://addons/playforge_motion/ui/motion_timeline.gd")
const MotionRuntime = preload("res://addons/playforge_motion/runtime/motion_runtime.gd")
const MotionFont = preload("res://addons/playforge_motion/ui/motion_font.gd")

signal preview_source_changed(source: String)
signal viewport_mode_requested(mode: String)
signal dock_focus_requested(dock_key: String)

var docked_mode: bool = false
var external_preview_sink = null
var preview_source: String = "clip" # "clip" | "network" | "review"
var dock_panels: Dictionary = {}
var inspector_tabs: TabContainer = null
var review_agent_tabs: TabContainer = null
var controller
var motion_runtime
var runtime_mode := false
var runtime_last_step: Dictionary = {}
var runtime_scene_button: Button
var runtime_mode_button: Button
var runtime_layer_button: Button
var runtime_status_label: Label
var runtime_rewind_slider: HSlider
var runtime_rewind_label: Label
var events_runtime_label: Label
var hero_demo_button: Button
var agent_panel
var key_clipboard: Dictionary = {}
var batch_selection: Array = []
var key_selection_label: Label
var key_shift: SpinBox
var batch_buttons: Dictionary = {}
var graph_program
var graph_program_key := ""
var graph_prepare_error: Dictionary = {}
var _graph_program_cache: Dictionary = {}
var _bone_tree_signature := ""
var _bone_tree_items: Dictionary = {}
var _suppress_refresh := false
var node_draft_program
var node_draft_active := false
var network_bake_button: Button
var network_scene_button: Button
var network_weights: HBoxContainer
var network_weight_widgets: Dictionary = {}
var filling_ik_fields := false
var clip_id := "clip:walk"
var bone_id := "UpperLeg_L"
var property_name := "rotation"
var axis := "x"
var key_id := ""
var frame := 15.0
var playing := false
var replaying := false
var replay_clock := 0.0
var refreshing := false
var built := false
var fields: Dictionary = {}
var asset_list: ItemList
var bone_tree: Tree
var preview
var timeline
var tabs: TabContainer
var inspector: VBoxContainer
var context: Label
var status: Label
var transport: Label
var scrub: HSlider
var undo_button: Button
var redo_button: Button
var play_button: Button
var history_list: ItemList
var branch_picker: OptionButton
var diff_text: TextEdit
var edit_commands: TextEdit
var agent_commands: TextEdit
var agent_result: TextEdit
var graph: GraphEdit
var graph_info: Label
var events_box: VBoxContainer
var bridge_label: Label
var file_dialog: FileDialog
var file_task := ""
var new_dialog: ConfirmationDialog
var new_name: LineEdit
var duplicate_mode := false
var import_dialog: ConfirmationDialog
var import_info: TextEdit
var import_take: OptionButton
var import_name: LineEdit
var import_fps: SpinBox
var import_path := ""
var import_replace := false
var import_revision := -1
var import_prepared: Dictionary = {}
var export_range: OptionButton
var export_root: OptionButton
var replay_ids: Array = []
var selected_history_id := ""
var history_branch_id := ""
var displayed_session_id := ""
var bridge_config_path := ""
var active_document: Dictionary = {}
var asset_search: LineEdit
var asset_count: Label
var asset_metadata: Label
var save_state: Label
var compare_pose := false
var inspector_page := 0
var node_fields: Dictionary = {}
var node_inspector: VBoxContainer
var selected_node_id := "locomotion"
var network_preview
var network_empty: Label
var network_speed: SpinBox
var network_play_button: Button
var network_playing := false
var network_seconds := 0.5
var network_time: HSlider
var network_bake_frames: SpinBox
var graph_last_result: Dictionary = {}
var graph_playback_text: Label
var review_preview
var review_summary: Label
var change_tree: Tree
var review_editor_commit := ""
var replay_button: Button
var replay_speed := 1.1
var timeline_zoom: Label
var graph_node_index: Dictionary = {}
var event_timeline
var import_summary: RichTextLabel
var review_edit_buttons: Array = []
var full_review_commands: Array = []
const INLINE_COMMAND_LIMIT = 65536
var export_range_value := "work"
var export_root_value := "in_place"

func configure(c) -> void:
	controller = c

func configure_docked(c, stage_sink = null) -> void:
	controller = c
	docked_mode = true
	set_external_preview_sink(stage_sink)

func set_external_preview_sink(stage_sink) -> void:
	if is_instance_valid(external_preview_sink) and external_preview_sink.has_signal("bone_selected"):
		if external_preview_sink.bone_selected.is_connected(_on_external_bone_selected):
			external_preview_sink.bone_selected.disconnect(_on_external_bone_selected)
	external_preview_sink = stage_sink
	if is_instance_valid(external_preview_sink) and external_preview_sink.has_signal("bone_selected"):
		if not external_preview_sink.bone_selected.is_connected(_on_external_bone_selected):
			external_preview_sink.bone_selected.connect(_on_external_bone_selected)
	if built and docked_mode:
		_sync_active_preview_sink()

func _on_external_bone_selected(id: String) -> void:
	bone_id = id
	key_id = ""
	if is_instance_valid(inspector_tabs):
		inspector_tabs.current_tab = 0
	_refresh_inspector()
	_refresh_pose()
	_refresh_timeline()

func set_preview_source(src: String) -> void:
	if not (src in ["clip", "network", "review"]):
		return
	var changed_src: bool = (preview_source != src)
	preview_source = src
	if built and docked_mode:
		_sync_active_preview_sink()
	if changed_src:
		preview_source_changed.emit(preview_source)

func _sync_active_preview_sink() -> void:
	if not built or not docked_mode:
		return
	match preview_source:
		"network":
			if runtime_mode and not runtime_last_step.is_empty():
				_display_runtime_step(runtime_last_step)
			else:
				_refresh_network_pose()
		"review":
			_refresh_review_pose()
		_:
			_refresh_pose()

func get_dock_panels() -> Dictionary:
	return dock_panels

func ensure_built() -> void:
	if built:
		return
	if not controller:
		controller = Controller.new()
		add_child(controller)
		controller.configure()
	_create_theme()
	if docked_mode:
		_build_docked()
	else:
		_build()
	built = true

func _ready() -> void:
	ensure_built()
	if not controller.changed.is_connected(_refresh):
		controller.changed.connect(_refresh)
	if not controller.notice.is_connected(_notice):
		controller.notice.connect(_notice)
	if controller.has_signal("gesture_cancel_requested") and not controller.gesture_cancel_requested.is_connected(_cancel_gesture):
		controller.gesture_cancel_requested.connect(_cancel_gesture)
	_refresh()
	set_process(true)

func _style(background: String, border: String = "2d414b", margin: int = 8, radius: int = 6) -> StyleBoxFlat:
	var box = StyleBoxFlat.new()
	box.bg_color = Color(background)
	box.border_color = Color(border)
	box.set_border_width_all(1)
	box.set_corner_radius_all(radius)
	box.set_content_margin_all(margin)
	return box

func _create_theme() -> void:
	var t = Theme.new()
	t.default_font = MotionFont.get_ui_font()
	t.default_font_size = 13
	for n in ["Button", "OptionButton", "MenuButton"]:
		t.set_stylebox("normal", n, _style("293e47", "3c555e", 7))
		t.set_stylebox("hover", n, _style("35505a", "7b9f94", 7))
		t.set_stylebox("pressed", n, _style("466b5b", "a9ccae", 7))
		t.set_stylebox("disabled", n, _style("1b2b33", "263b44", 7))
		t.set_stylebox("focus", n, _style("314b4d", "e4c58b", 7))
		t.set_color("font_color", n, Color("e2eae0"))
		t.set_color("font_disabled_color", n, Color("70838a"))
	for n in ["LineEdit", "TextEdit", "Tree", "ItemList"]:
		t.set_stylebox("normal" if n in ["LineEdit", "TextEdit"] else "panel", n, _style("14232c", "32464f", 7))
		t.set_stylebox("focus", n, _style("16282f", "82b09e", 7))
		t.set_color("font_color", n, Color("dbe5dd"))
		t.set_color("font_selected_color", n, Color("f0f5ed"))
		t.set_color("selection_color", n, Color("446b59"))
	t.set_stylebox("selected", "ItemList", _style("355847", "658d75", 6))
	t.set_stylebox("selected_focus", "ItemList", _style("355847", "a4c9aa", 6))
	t.set_color("font_color", "Label", Color("d5e0d8"))
	t.set_stylebox("panel", "TabContainer", _style("192b35", "30434c", 10))
	t.set_stylebox("tab_selected", "TabContainer", _style("355746", "789b80", 8))
	t.set_stylebox("tab_unselected", "TabContainer", _style("1e313b", "2d434c", 8))
	t.set_constant("separation", "VBoxContainer", 6)
	t.set_constant("separation", "HBoxContainer", 6)
	t.set_constant("v_separation", "ItemList", 10)
	t.set_constant("h_separation", "ItemList", 8)
	theme = t
	add_theme_constant_override("separation", 7)

func _label(text: String, parent: Node, size: int = 13) -> Label:
	var l = Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l

func _button(text: String, parent: Node, callback: Callable) -> Button:
	var b = Button.new()
	b.text = text
	b.accessibility_name = text
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.pressed.connect(callback)
	parent.add_child(b)
	return b

func _row(parent: Node) -> HBoxContainer:
	var row = HBoxContainer.new()
	parent.add_child(row)
	return row

func _column(parent: Node, min_width: float = 0) -> VBoxContainer:
	var c = VBoxContainer.new()
	c.custom_minimum_size.x = min_width
	parent.add_child(c)
	return c

func _spin(parent: Node, title: String, value: float, minimum: float, maximum: float, step: float = 1) -> SpinBox:
	_label(title, parent, 11)
	var s = SpinBox.new()
	s.min_value = minimum
	s.max_value = maximum
	s.step = step
	s.value = value
	s.accessibility_name = title
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(s)
	return s

func _option(parent: Node, title: String, values: Array, selected: String) -> OptionButton:
	if title != "": _label(title, parent, 11)
	var o = OptionButton.new()
	for v in values:
		o.add_item(str(v))
		o.set_item_metadata(o.item_count - 1, str(v))
		if str(v) == selected: o.select(o.item_count - 1)
	parent.add_child(o)
	return o

func _build() -> void:
	var title_row = _row(self)
	_label("P /", title_row, 26).modulate = Color("abd0af")
	_label("PLAYFORGE", title_row, 20)
	_label("  Motion Studio", title_row, 16).size_flags_horizontal = SIZE_EXPAND_FILL
	_label("NATIVE  /  0.3", title_row, 11).modulate = Color("9fb7ad")
	if Engine.is_editor_hint():
		_button("작업 영역 확장", title_row, func(): EditorInterface.distraction_free_mode = not EditorInterface.distraction_free_mode)
	var tools = HFlowContainer.new()
	tools.add_theme_constant_override("h_separation", 5)
	add_child(tools)
	_button("새 클립", tools, func(): _new_clip(false))
	_button("복제", tools, func(): _new_clip(true))
	_button("FBX Import", tools, func(): _choose_file("import"))
	_button("Reimport", tools, func(): _choose_file("reimport"))
	_button("FBX Export", tools, func(): _choose_file("export"))
	_button("Library .tres", tools, func(): _choose_file("library"))
	_button("Scene .tscn", tools, func(): _choose_file("scene"))
	_button("기록 저장", tools, _save_current)
	_button("기록 열기", tools, func(): _choose_file("load"))
	hero_demo_button = _button("Hero 데모 · 제작과정", tools, func(): load_hero_demo_replay(true))
	hero_demo_button.tooltip_text = "85본 스킨 Hero 데모와 9단계 제작과정(c000~c008)을 불러와 Agent Review 리플레이로 재생합니다."
	var context_row = _row(self)
	context = _label("", context_row, 12)
	context.size_flags_horizontal = SIZE_EXPAND_FILL
	context.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	save_state = _label("", context_row, 11)
	undo_button = _button("Undo", context_row, func(): controller.undo())
	redo_button = _button("Redo", context_row, func(): controller.redo())
	_button("현재 작업", context_row, func(): controller.review(""))
	_button("여기서 분기", context_row, _fork_current)
	tabs = TabContainer.new()
	tabs.use_hidden_tabs_for_min_size = false
	tabs.size_flags_vertical = SIZE_EXPAND_FILL
	add_child(tabs)
	_build_assets()
	_build_network()
	_build_events()
	_build_review()
	_build_agent()
	tabs.tab_changed.connect(func(_index): _refresh_pose(); _refresh_network_pose(); _refresh_review_pose())
	status = _label("준비됨 · 키 편집 → 그래프 조합 → Bake → 파일 출력", self, 11)
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.modulate = Color("9fb7ad")
	_build_dialogs()

func _make_dock_root(dock_name: String) -> VBoxContainer:
	var root_box := VBoxContainer.new()
	root_box.name = dock_name
	root_box.theme = theme
	root_box.size_flags_horizontal = SIZE_EXPAND_FILL
	root_box.size_flags_vertical = SIZE_EXPAND_FILL
	root_box.add_theme_constant_override("separation", 6)
	return root_box

func _build_docked() -> void:
	dock_panels.clear()

	# 1) Motion · 에셋 & 본 (Assets, Skeleton Bone Tree, Session/Undo-Redo, 3D/Script Viewport Switcher)
	var assets_root := _make_dock_root("Motion · 에셋 & 본")
	var hdr := _row(assets_root)
	_label("PLAYFORGE · Motion", hdr, 14).size_flags_horizontal = SIZE_EXPAND_FILL
	save_state = _label("", hdr, 11)
	var vp_row := HFlowContainer.new()
	vp_row.add_theme_constant_override("h_separation", 4)
	assets_root.add_child(vp_row)
	var btn_3d := _button("3D 뷰포트", vp_row, func(): viewport_mode_requested.emit("3d"))
	btn_3d.tooltip_text = "Godot 기본 3D 뷰포트로 전환하여 캐릭터 포즈·IK·고스트를 미리봅니다."
	var btn_script := _button("Script 편집", vp_row, func(): viewport_mode_requested.emit("script"))
	btn_script.tooltip_text = "중앙 메인 뷰포트 영역을 Godot 기본 Script 편집기로 전환합니다."
	hero_demo_button = _button("Hero 데모 · 제작과정", vp_row, func(): load_hero_demo_replay(true))
	hero_demo_button.tooltip_text = "85본 스킨 Hero 데모와 9단계 제작과정(c000~c008)을 불러와 Godot 기본 3D 뷰포트에서 리플레이합니다."

	var tools := HFlowContainer.new()
	tools.add_theme_constant_override("h_separation", 4)
	assets_root.add_child(tools)
	_button("새 클립", tools, func(): _new_clip(false))
	_button("복제", tools, func(): _new_clip(true))
	_button("FBX Import", tools, func(): _choose_file("import"))
	_button("Reimport", tools, func(): _choose_file("reimport"))
	_button("FBX Export", tools, func(): _choose_file("export"))
	_button("Library", tools, func(): _choose_file("library"))
	_button("Scene", tools, func(): _choose_file("scene"))
	_button("기록 저장", tools, _save_current)
	_button("기록 열기", tools, func(): _choose_file("load"))

	var hist_row := HFlowContainer.new()
	hist_row.add_theme_constant_override("h_separation", 4)
	assets_root.add_child(hist_row)
	undo_button = _button("Undo", hist_row, func(): controller.undo())
	redo_button = _button("Redo", hist_row, func(): controller.redo())
	_button("현재 작업", hist_row, func(): replaying = false; controller.review(""); set_preview_source("clip"))
	_button("분기", hist_row, _fork_current)

	context = _label("", assets_root, 11)
	context.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS

	var lib_split := VSplitContainer.new()
	lib_split.size_flags_vertical = SIZE_EXPAND_FILL
	lib_split.split_offset = 170
	assets_root.add_child(lib_split)

	var lib_col := _column(lib_split)
	var lib_title := _row(lib_col)
	_label("ANIMATION LIBRARY", lib_title, 11).size_flags_horizontal = SIZE_EXPAND_FILL
	asset_count = _label("", lib_title, 11)
	asset_search = LineEdit.new()
	asset_search.placeholder_text = "에셋 검색…"
	asset_search.clear_button_enabled = true
	asset_search.text_changed.connect(func(_t): _refresh_asset_list())
	lib_col.add_child(asset_search)
	asset_list = ItemList.new()
	asset_list.custom_minimum_size.y = 90
	asset_list.size_flags_vertical = SIZE_EXPAND_FILL
	asset_list.item_selected.connect(func(idx: int): set_preview_source("clip"); _select_asset(idx))
	lib_col.add_child(asset_list)
	asset_metadata = _label("", lib_col, 11)
	asset_metadata.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	asset_metadata.modulate = Color("98b4a8")

	var skel_col := _column(lib_split)
	_label("SKELETON HIERARCHY", skel_col, 11)
	bone_tree = Tree.new()
	bone_tree.hide_root = true
	bone_tree.custom_minimum_size.y = 110
	bone_tree.size_flags_vertical = SIZE_EXPAND_FILL
	bone_tree.item_selected.connect(func():
		if not refreshing and bone_tree.get_selected():
			bone_id = bone_tree.get_selected().get_metadata(0)
			key_id = ""
			if is_instance_valid(inspector_tabs):
				inspector_tabs.current_tab = 0
			set_preview_source("clip")
			_refresh_inspector()
			_refresh_pose()
			_refresh_timeline())
	skel_col.add_child(bone_tree)

	status = _label("준비됨 · Godot 기본 3D 뷰포트 미리보기 + 도킹 창 분리 모드", assets_root, 11)
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.modulate = Color("9fb7ad")
	dock_panels["assets"] = assets_root

	# 2) Motion · 인스펙터 (Key / Clip / Output Inspector + Network Node / IK Inspector)
	var insp_root := _make_dock_root("Motion · 인스펙터")
	inspector_tabs = TabContainer.new()
	inspector_tabs.use_hidden_tabs_for_min_size = false
	inspector_tabs.size_flags_vertical = SIZE_EXPAND_FILL
	insp_root.add_child(inspector_tabs)

	var key_clip_scroll := ScrollContainer.new()
	key_clip_scroll.name = "클립 · 키"
	key_clip_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	key_clip_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	inspector_tabs.add_child(key_clip_scroll)
	inspector = _column(key_clip_scroll, 220)
	inspector.size_flags_horizontal = SIZE_EXPAND_FILL

	var node_insp_scroll := ScrollContainer.new()
	node_insp_scroll.name = "노드 · IK"
	node_insp_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	node_insp_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	inspector_tabs.add_child(node_insp_scroll)
	node_inspector = _column(node_insp_scroll, 220)
	node_inspector.size_flags_horizontal = SIZE_EXPAND_FILL
	dock_panels["inspector"] = insp_root

	# 3) Motion · 타임라인 (Transport + Curves / Dope Sheet + Batch Keys + Scrub)
	var tl_root := _make_dock_root("Motion · 타임라인")
	var timeline_bar := _row(tl_root)
	_button("|<", timeline_bar, func(): set_preview_source("clip"); frame = _clip().get("rangeStart", 0); _refresh_pose(); _refresh_timeline())
	play_button = _button("Play", timeline_bar, func():
		set_preview_source("clip")
		playing = not playing
		play_button.text = "Pause" if playing else "Play")
	_button("+1f", timeline_bar, func(): set_preview_source("clip"); frame = minf(frame + 1, _clip().get("durationFrames", 60)); _refresh_pose(); _refresh_timeline())
	transport = _label("", timeline_bar, 11)
	var ghost_chk := CheckButton.new()
	ghost_chk.text = "이전 포즈"
	ghost_chk.toggled.connect(func(on: bool): compare_pose = on; _refresh_pose())
	timeline_bar.add_child(ghost_chk)
	var bones_chk := CheckButton.new()
	bones_chk.text = "Bones"
	bones_chk.toggled.connect(func(on: bool):
		if is_instance_valid(external_preview_sink) and external_preview_sink.has_method("set_show_skeleton"):
			external_preview_sink.set_show_skeleton(on))
	timeline_bar.add_child(bones_chk)
	key_selection_label = _label("TIMELINE · 키를 선택하세요", timeline_bar, 11)
	key_selection_label.size_flags_horizontal = SIZE_EXPAND_FILL
	_button("Curves", timeline_bar, func(): timeline.set_mode("curves"))
	_button("Dope Sheet", timeline_bar, func(): timeline.set_mode("dope"))
	_button("−", timeline_bar, func(): timeline.set_zoom(timeline.get_zoom() / 1.4, frame))
	_button("Fit", timeline_bar, func(): timeline.zoom_to_fit())
	_button("+", timeline_bar, func(): timeline.set_zoom(timeline.get_zoom() * 1.4, frame))
	timeline_zoom = _label("100%", timeline_bar, 11)
	timeline_zoom.custom_minimum_size.x = 44

	var edit_bar := HFlowContainer.new()
	edit_bar.add_theme_constant_override("h_separation", 5)
	tl_root.add_child(edit_bar)
	_button("전체 선택", edit_bar, func(): timeline.select_all_keys())
	batch_buttons.copy = _button("복사", edit_bar, _copy_keys)
	batch_buttons.paste = _button("붙여넣기", edit_bar, _paste_keys)
	key_shift = SpinBox.new()
	key_shift.min_value = -36000
	key_shift.max_value = 36000
	key_shift.value = 5
	key_shift.suffix = "f"
	key_shift.custom_minimum_size.x = 96
	edit_bar.add_child(key_shift)
	batch_buttons.move = _button("이동", edit_bar, func(): _transform_keys("move", int(key_shift.value)))
	batch_buttons.duplicate = _button("복제", edit_bar, func(): _transform_keys("duplicate", int(key_shift.value)))
	batch_buttons.delete = _button("삭제", edit_bar, func(): _transform_keys("delete"))
	var interpolation := _option(edit_bar, "", ["보간 변경…", "linear", "step", "cubic"], "보간 변경…")
	interpolation.item_selected.connect(func(index: int):
		if index > 0:
			_transform_keys("interpolation", 0, 0.0, interpolation.get_item_text(index))
			interpolation.select(0))
	batch_buttons.interpolation = interpolation

	timeline = Timeline.new()
	timeline.custom_minimum_size.y = 140
	timeline.size_flags_vertical = SIZE_EXPAND_FILL
	tl_root.add_child(timeline)
	timeline.frame_selected.connect(func(f: float): set_preview_source("clip"); frame = f; key_id = ""; _refresh_pose(); _refresh_inspector())
	timeline.key_selected.connect(func(tr_id: String, sel_k: String): set_preview_source("clip"); _select_key(tr_id, sel_k))
	timeline.key_moved.connect(_move_key)
	timeline.selection_changed.connect(_selection_changed)
	timeline.keys_transform_requested.connect(func(selection: Array, offset: int, value_offset: float, dup: bool):
		_end_gesture()
		batch_selection = selection.duplicate(true)
		_transform_keys("duplicate" if dup else "move", offset, value_offset))
	timeline.keys_delete_requested.connect(func(selection: Array):
		batch_selection = selection.duplicate(true)
		_transform_keys("delete"))
	timeline.copy_requested.connect(_copy_keys)
	timeline.paste_requested.connect(_paste_keys)
	timeline.key_delete_requested.connect(func(track: String, selected: String): _select_key(track, selected); _delete_key())
	timeline.gesture_started.connect(func(): _begin_gesture("timeline"))
	timeline.gesture_ended.connect(func(_cancelled): _end_gesture())
	if timeline.has_signal("zoom_changed"):
		timeline.zoom_changed.connect(func(z: float, _s, _e): timeline_zoom.text = "%d%%" % roundi(z * 100))
	scrub = HSlider.new()
	scrub.step = 1
	scrub.value_changed.connect(func(f: float):
		if not refreshing:
			set_preview_source("clip")
			frame = f
			key_id = ""
			_refresh_pose()
			_refresh_timeline()
			_refresh_inspector())
	tl_root.add_child(scrub)
	dock_panels["timeline"] = tl_root

	# 4) Motion · 네트워크 (GraphEdit + Bake + Live Animation Runtime -> drives Godot 3D Viewport!)
	var net_root := _make_dock_root("Motion · 네트워크")
	var net_bar := HFlowContainer.new()
	net_bar.add_theme_constant_override("h_separation", 4)
	net_root.add_child(net_bar)
	for type in ["clip", "blend", "blend2", "layer", "param", "ik", "output"]:
		_button("+ " + type.capitalize(), net_bar, func(): set_preview_source("network"); _add_graph_node(type))
	network_bake_button = _button("그래프 Bake", net_bar, _bake_network)
	network_scene_button = _button("Graph Scene", net_bar, func(): _choose_file("graph_scene"))
	runtime_scene_button = _button("Runtime Scene", net_bar, func(): _choose_file("runtime_scene"))

	var net_ctrl := HFlowContainer.new()
	net_ctrl.add_theme_constant_override("h_separation", 5)
	net_root.add_child(net_ctrl)
	_label("Speed", net_ctrl, 11)
	network_speed = SpinBox.new()
	network_speed.min_value = 0
	network_speed.max_value = 6
	network_speed.step = 0.1
	network_speed.custom_minimum_size.x = 84
	network_speed.value_changed.connect(func(_v: float):
		if not refreshing:
			set_preview_source("network")
			_refresh_network_pose())
	net_ctrl.add_child(network_speed)
	_button("제어 값 기록", net_ctrl, func(): _apply([{"op": "set_parameters", "values": {"speed": network_speed.value}}], "Network Speed"))
	_label("Bake", net_ctrl, 11)
	network_bake_frames = SpinBox.new()
	network_bake_frames.min_value = 1
	network_bake_frames.max_value = 900
	network_bake_frames.value = 60
	network_bake_frames.suffix = "f"
	network_bake_frames.custom_minimum_size.x = 88
	net_ctrl.add_child(network_bake_frames)
	network_play_button = _button("Play Graph", net_ctrl, func():
		set_preview_source("network")
		network_playing = not network_playing
		network_play_button.text = "Pause" if network_playing else "Play Graph")
	graph_playback_text = _label("0.50s", net_ctrl, 11)
	network_time = HSlider.new()
	network_time.custom_minimum_size.x = 120
	network_time.max_value = 4
	network_time.step = 1.0 / 30.0
	network_time.value = network_seconds
	network_time.value_changed.connect(func(value: float):
		set_preview_source("network")
		network_seconds = value
		_refresh_network_pose())
	net_ctrl.add_child(network_time)
	runtime_mode_button = _button("Runtime: OFF", net_ctrl, func(): set_preview_source("network"); _toggle_runtime_mode())
	_button("Idle", net_ctrl, func(): set_preview_source("network"); _trigger_runtime_state("idle"))
	_button("Walk", net_ctrl, func(): set_preview_source("network"); _trigger_runtime_state("walk"))
	_button("Run", net_ctrl, func(): set_preview_source("network"); _trigger_runtime_state("run"))
	runtime_layer_button = _button("Layer Slot", net_ctrl, func(): set_preview_source("network"); _toggle_runtime_layer())
	_button("200체 벤치", net_ctrl, _run_runtime_crowd_benchmark)

	var rw_row := _row(net_root)
	runtime_rewind_label = _label("Rewind 0f", rw_row, 11)
	runtime_rewind_slider = HSlider.new()
	runtime_rewind_slider.size_flags_horizontal = SIZE_EXPAND_FILL
	runtime_rewind_slider.min_value = 0
	runtime_rewind_slider.max_value = 0
	runtime_rewind_slider.step = 1
	runtime_rewind_slider.editable = false
	runtime_rewind_slider.value_changed.connect(func(v: float): set_preview_source("network"); _on_runtime_rewind_scrub(v))
	rw_row.add_child(runtime_rewind_slider)
	network_weights = _row(rw_row)

	graph = GraphEdit.new()
	graph.size_flags_vertical = SIZE_EXPAND_FILL
	graph.custom_minimum_size.y = 180
	graph.minimap_enabled = true
	graph.minimap_size = Vector2(140, 86)
	graph.zoom = 0.88
	graph.set_deferred("scroll_offset", Vector2(-24, -55))
	graph.connection_request.connect(_connect_graph)
	graph.disconnection_request.connect(_disconnect_graph)
	graph.node_selected.connect(func(node: Node):
		if not refreshing and str(node.name) != selected_node_id:
			selected_node_id = str(node.name)
			if is_instance_valid(inspector_tabs):
				inspector_tabs.current_tab = 1
			dock_focus_requested.emit("inspector")
			set_preview_source("network")
			_refresh_node_inspector()
			_refresh_network_pose())
	graph.right_disconnects = true
	graph.begin_node_move.connect(func(): _begin_gesture("network"))
	graph.end_node_move.connect(_finish_graph_move)
	net_root.add_child(graph)

	var net_foot := _row(net_root)
	graph_info = _label("", net_foot, 11)
	graph_info.size_flags_horizontal = SIZE_EXPAND_FILL
	runtime_status_label = _label("Runtime 대기 · 3D 뷰포트 연동", net_foot, 11)
	network_empty = _label("", net_foot, 11)
	network_empty.visible = false
	dock_panels["network"] = net_root

	# 5) Motion · 이벤트 & 물리 (Behaviour Schedule + ActiveRagdoll PD + Transitions)
	var ev_root := _make_dock_root("Motion · 이벤트 & 물리")
	var ev_scroll := ScrollContainer.new()
	ev_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	ev_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	ev_root.add_child(ev_scroll)
	events_box = _column(ev_scroll)
	events_box.size_flags_horizontal = SIZE_EXPAND_FILL
	dock_panels["events"] = ev_root

	# 6) Motion · 리뷰 & Agent (Operation Journal Replay + Semantic Diff + Agent & Local MCP Bridge)
	var rev_root := _make_dock_root("Motion · 리뷰 & Agent")
	review_agent_tabs = TabContainer.new()
	review_agent_tabs.use_hidden_tabs_for_min_size = false
	review_agent_tabs.size_flags_vertical = SIZE_EXPAND_FILL
	rev_root.add_child(review_agent_tabs)

	var rev_split := VSplitContainer.new()
	rev_split.name = "작업 기록 · Review"
	rev_split.size_flags_vertical = SIZE_EXPAND_FILL
	rev_split.split_offset = 210
	review_agent_tabs.add_child(rev_split)

	var rev_top := _column(rev_split)
	branch_picker = OptionButton.new()
	branch_picker.clip_text = true
	branch_picker.item_selected.connect(func(i: int): history_branch_id = str(branch_picker.get_item_metadata(i)); _fill_history(history_branch_id))
	rev_top.add_child(branch_picker)
	history_list = ItemList.new()
	history_list.custom_minimum_size.y = 110
	history_list.size_flags_vertical = SIZE_EXPAND_FILL
	history_list.item_selected.connect(func(i: int):
		selected_history_id = str(history_list.get_item_metadata(i))
		set_preview_source("review")
		controller.review(selected_history_id))
	rev_top.add_child(history_list)
	var rev_bar := _row(rev_top)
	_button("‹", rev_bar, func(): set_preview_source("review"); _review_step(-1))
	replay_button = _button("Replay", rev_bar, func():
		set_preview_source("review")
		replaying = not replaying
		replay_clock = 0
		if replay_ids.size() > 0:
			controller.review(str(replay_ids[0])))
	_button("›", rev_bar, func(): set_preview_source("review"); _review_step(1))
	_button("Live", rev_bar, func(): replaying = false; controller.review(""); set_preview_source("clip"))
	_button("Fork", rev_bar, _fork_current)

	var rev_bot := _column(rev_split)
	review_summary = _label("", rev_bot, 13)
	review_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var rev_detail_tabs := TabContainer.new()
	rev_detail_tabs.use_hidden_tabs_for_min_size = false
	rev_detail_tabs.size_flags_vertical = SIZE_EXPAND_FILL
	rev_bot.add_child(rev_detail_tabs)

	change_tree = Tree.new()
	change_tree.name = "변경 내역"
	change_tree.columns = 3
	change_tree.column_titles_visible = true
	change_tree.set_column_title(0, "변경 항목")
	change_tree.set_column_title(1, "이전")
	change_tree.set_column_title(2, "이후")
	change_tree.set_column_expand_ratio(0, 2)
	change_tree.hide_root = true
	change_tree.custom_minimum_size.y = 110
	change_tree.size_flags_vertical = SIZE_EXPAND_FILL
	rev_detail_tabs.add_child(change_tree)

	var commands_box := _column(rev_detail_tabs)
	commands_box.name = "단계 편집"
	edit_commands = TextEdit.new()
	edit_commands.custom_minimum_size.y = 95
	edit_commands.size_flags_vertical = SIZE_EXPAND_FILL
	commands_box.add_child(edit_commands)
	var cmd_actions := HFlowContainer.new()
	commands_box.add_child(cmd_actions)
	review_edit_buttons.append(_button("수정안 검사", cmd_actions, func(): _review_edit(false)))
	review_edit_buttons.append(_button("단계 교체 · 분기", cmd_actions, func(): _review_edit(true)))
	_button("JSON 저장", cmd_actions, func(): _choose_file("commands"))

	diff_text = TextEdit.new()
	diff_text.name = "Raw diff"
	diff_text.editable = false
	diff_text.custom_minimum_size.y = 100
	rev_detail_tabs.add_child(diff_text)

	var ag_scroll := ScrollContainer.new()
	ag_scroll.name = "Agent & MCP"
	ag_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	ag_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	review_agent_tabs.add_child(ag_scroll)
	var ag_box := _column(ag_scroll, 220)
	ag_box.size_flags_horizontal = SIZE_EXPAND_FILL
	ag_box.size_flags_vertical = SIZE_EXPAND_FILL
	var ag_controls := HFlowContainer.new()
	ag_box.add_child(ag_controls)
	var allow := CheckButton.new()
	allow.text = "Agent 쓰기 허용"
	allow.button_pressed = true
	allow.toggled.connect(func(v: bool): controller.agent_write_enabled = v; _refresh_agent_context())
	ag_controls.add_child(allow)
	_button("예제 명령", ag_controls, _agent_example)
	var bridge_toggle := CheckButton.new()
	bridge_toggle.text = "로컬 MCP 브리지"
	bridge_toggle.toggled.connect(_toggle_bridge)
	ag_controls.add_child(bridge_toggle)
	_button("경로 복사", ag_controls, func():
		if bridge_config_path != "":
			DisplayServer.clipboard_set(bridge_config_path)
			_notice("MCP 연결 설정 파일 경로를 복사했습니다."))
	bridge_label = _label("OFF · 현재 실행의 localhost 연결을 명시적으로 켭니다.", ag_box, 11)
	bridge_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	agent_panel = AgentPanel.new()
	agent_panel.size_flags_vertical = SIZE_EXPAND_FILL
	ag_box.add_child(agent_panel)
	agent_commands = agent_panel.commands
	agent_result = agent_panel.result_text
	agent_panel.preview_requested.connect(func(_commands): _agent_apply(false))
	agent_panel.apply_requested.connect(func(_commands): _agent_apply(true))
	agent_panel.invalid_commands.connect(_notice)
	_agent_example()

	dock_panels["review_agent"] = rev_root
	_build_dialogs()

func _build_assets() -> void:
	var workspace = VSplitContainer.new()
	workspace.name = "Animation Assets"
	workspace.split_offset = 300
	tabs.add_child(workspace)
	var main = HSplitContainer.new()
	main.size_flags_vertical = SIZE_EXPAND_FILL
	workspace.add_child(main)
	var left = _column(main, 176)
	left.custom_minimum_size.x = 176
	var library_title = _row(left)
	_label("ANIMATION LIBRARY", library_title, 11).size_flags_horizontal = SIZE_EXPAND_FILL
	asset_count = _label("", library_title, 11)
	asset_search = LineEdit.new()
	asset_search.placeholder_text = "에셋 검색…"
	asset_search.clear_button_enabled = true
	asset_search.accessibility_name = "Animation asset search"
	asset_search.text_changed.connect(func(_text): _refresh_asset_list())
	left.add_child(asset_search)
	asset_list = ItemList.new()
	asset_list.custom_minimum_size.y = 84
	asset_list.size_flags_vertical = SIZE_EXPAND_FILL
	asset_list.accessibility_name = "Animation assets"
	asset_list.item_selected.connect(_select_asset)
	left.add_child(asset_list)
	asset_metadata = _label("", left, 11)
	asset_metadata.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	asset_metadata.size_flags_horizontal = SIZE_EXPAND_FILL
	asset_metadata.modulate = Color("98b4a8")
	_label("SKELETON", left, 11)
	bone_tree = Tree.new()
	bone_tree.hide_root = true
	bone_tree.custom_minimum_size.y = 82
	bone_tree.size_flags_vertical = SIZE_EXPAND_FILL
	bone_tree.accessibility_name = "Skeleton bones"
	bone_tree.item_selected.connect(func():
		if not refreshing and bone_tree.get_selected():
			bone_id = bone_tree.get_selected().get_metadata(0)
			key_id = ""
			_refresh_inspector()
			_refresh_pose()
			_refresh_timeline())
	left.add_child(bone_tree)
	var center_split = HSplitContainer.new()
	main.add_child(center_split)
	var center = _column(center_split)
	center.size_flags_horizontal = SIZE_EXPAND_FILL
	var view_tools = _row(center)
	_label("POSE VIEW", view_tools, 11).size_flags_horizontal = SIZE_EXPAND_FILL
	_button("Front", view_tools, func(): preview.set_front_view(true))
	_button("3/4", view_tools, func(): preview.set_front_view(false))
	var compare = CheckButton.new()
	compare.text = "이전 포즈"
	compare.tooltip_text = "선택 작업의 부모 snapshot 포즈를 겹쳐 봅니다."
	compare.toggled.connect(func(on): compare_pose = on; _refresh_pose())
	view_tools.add_child(compare)
	preview = Preview.new()
	preview.custom_minimum_size = Vector2(260, 220)
	preview.size_flags_vertical = SIZE_EXPAND_FILL
	preview.size_flags_horizontal = SIZE_EXPAND_FILL
	center.add_child(preview)
	preview.bone_selected.connect(func(id): bone_id = id; key_id = ""; _refresh_inspector(); _refresh_pose(); _refresh_timeline())
	var playback = _row(center)
	_button("|<", playback, func(): frame = _clip().get("rangeStart", 0); _refresh_pose(); _refresh_timeline())
	play_button = _button("Play", playback, func(): playing = not playing; play_button.text = "Pause" if playing else "Play")
	_button("+1f", playback, func(): frame = minf(frame + 1, _clip().get("durationFrames", 60)); _refresh_pose(); _refresh_timeline())
	transport = _label("", playback, 11)
	transport.size_flags_horizontal = SIZE_EXPAND_FILL
	var bones = CheckButton.new()
	bones.text = "Bones"
	bones.button_pressed = false
	bones.toggled.connect(func(on): preview.set_show_skeleton(on))
	playback.add_child(bones)
	var scroll = ScrollContainer.new()
	scroll.custom_minimum_size.x = 248
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	center_split.add_child(scroll)
	inspector = _column(scroll, 232)
	inspector.size_flags_horizontal = SIZE_EXPAND_FILL
	var timeline_box = _column(workspace)
	timeline_box.custom_minimum_size.y = 210
	var timeline_bar = _row(timeline_box)
	key_selection_label = _label("TIMELINE  ·  키를 선택하세요", timeline_bar, 11)
	key_selection_label.size_flags_horizontal = SIZE_EXPAND_FILL
	_button("Curves", timeline_bar, func(): timeline.set_mode("curves"))
	_button("Dope Sheet", timeline_bar, func(): timeline.set_mode("dope"))
	_button("−", timeline_bar, func(): timeline.set_zoom(timeline.get_zoom() / 1.4, frame))
	_button("Fit", timeline_bar, func(): timeline.zoom_to_fit())
	_button("+", timeline_bar, func(): timeline.set_zoom(timeline.get_zoom() * 1.4, frame))
	timeline_zoom = _label("100%", timeline_bar, 11)
	timeline_zoom.custom_minimum_size.x = 45
	var edit_bar = HFlowContainer.new()
	edit_bar.add_theme_constant_override("h_separation", 5)
	timeline_box.add_child(edit_bar)
	_button("전체 선택", edit_bar, func(): timeline.select_all_keys())
	batch_buttons.copy = _button("복사", edit_bar, _copy_keys)
	batch_buttons.paste = _button("붙여넣기", edit_bar, _paste_keys)
	key_shift = SpinBox.new()
	key_shift.min_value = -36000
	key_shift.max_value = 36000
	key_shift.value = 5
	key_shift.suffix = "f"
	key_shift.custom_minimum_size.x = 100
	key_shift.tooltip_text = "선택 키를 이동하거나 복제할 프레임 간격"
	key_shift.accessibility_name = "선택 키 프레임 간격"
	edit_bar.add_child(key_shift)
	batch_buttons.move = _button("이동", edit_bar, func(): _transform_keys("move", int(key_shift.value)))
	batch_buttons.duplicate = _button("복제", edit_bar, func(): _transform_keys("duplicate", int(key_shift.value)))
	batch_buttons.delete = _button("삭제", edit_bar, func(): _transform_keys("delete"))
	var interpolation = _option(edit_bar, "", ["보간 변경…", "linear", "step", "cubic"], "보간 변경…")
	interpolation.item_selected.connect(func(index):
		if index > 0:
			_transform_keys("interpolation", 0, 0.0, interpolation.get_item_text(index))
			interpolation.select(0))
	batch_buttons.interpolation = interpolation
	timeline = Timeline.new()
	timeline.custom_minimum_size.y = 128
	timeline.size_flags_vertical = SIZE_EXPAND_FILL
	timeline_box.add_child(timeline)
	timeline.frame_selected.connect(func(f): frame = f; key_id = ""; _refresh_pose(); _refresh_inspector())
	timeline.key_selected.connect(_select_key)
	timeline.key_moved.connect(_move_key)
	timeline.selection_changed.connect(_selection_changed)
	timeline.keys_transform_requested.connect(func(selection, offset, value_offset, duplicate):
		_end_gesture()
		batch_selection = selection.duplicate(true)
		_transform_keys("duplicate" if duplicate else "move", offset, value_offset))
	timeline.keys_delete_requested.connect(func(selection):
		batch_selection = selection.duplicate(true)
		_transform_keys("delete"))
	timeline.copy_requested.connect(_copy_keys)
	timeline.paste_requested.connect(_paste_keys)
	timeline.key_delete_requested.connect(func(track, selected): _select_key(track, selected); _delete_key())
	timeline.gesture_started.connect(func(): _begin_gesture("timeline"))
	timeline.gesture_ended.connect(func(_cancelled): _end_gesture())
	if timeline.has_signal("zoom_changed"):
		timeline.zoom_changed.connect(func(z, _start, _end): timeline_zoom.text = "%d%%" % roundi(z * 100))
	scrub = HSlider.new()
	scrub.step = 1
	scrub.accessibility_name = "Clip frame"
	scrub.value_changed.connect(func(f):
		if not refreshing:
			frame = f
			key_id = ""
			_refresh_pose()
			_refresh_timeline()
			_refresh_inspector())
	timeline_box.add_child(scrub)

func _build_network() -> void:
	var box = _column(tabs)
	box.name = "Motion Network"
	var bar = HFlowContainer.new()
	box.add_child(bar)
	for type in ["clip", "blend", "blend2", "layer", "param", "ik", "output"]:
		_button("+ " + type.capitalize(), bar, func(): _add_graph_node(type))
	network_bake_button = _button("그래프 Bake", bar, _bake_network)
	network_scene_button = _button("Graph Scene", bar, func(): _choose_file("graph_scene"))
	runtime_scene_button = _button("Runtime Scene", bar, func(): _choose_file("runtime_scene"))
	runtime_scene_button.tooltip_text = "PoseGraph + InertialBlender + Events가 내장된 독립 실행 Animation Runtime 씬(.tscn)을 저장합니다."
	var split = HSplitContainer.new()
	split.size_flags_vertical = SIZE_EXPAND_FILL
	box.add_child(split)
	var left = _column(split, 420)
	left.size_flags_horizontal = SIZE_EXPAND_FILL
	var parameters = _row(left)
	_label("LIVE CONTROL", parameters, 11)
	_label("Speed", parameters, 12)
	network_speed = SpinBox.new()
	network_speed.min_value = 0
	network_speed.max_value = 6
	network_speed.step = 0.1
	network_speed.custom_minimum_size.x = 100
	network_speed.value_changed.connect(func(_value): if not refreshing: _refresh_network_pose())
	parameters.add_child(network_speed)
	_button("제어 값 기록", parameters, func(): _apply([{ "op":"set_parameters", "values":{"speed":network_speed.value}}], "Network Speed"))
	_label("Bake · 30 FPS", parameters, 11)
	network_bake_frames = SpinBox.new()
	network_bake_frames.min_value = 1
	network_bake_frames.max_value = 900
	network_bake_frames.value = 60
	network_bake_frames.suffix = "f"
	network_bake_frames.custom_minimum_size.x = 110
	network_bake_frames.tooltip_text = "30 FPS · 현재 그래프 스켈레톤의 100,000-key 예산 안에서 설정합니다."
	parameters.add_child(network_bake_frames)
	graph = GraphEdit.new()
	graph.size_flags_vertical = SIZE_EXPAND_FILL
	graph.custom_minimum_size.y = 300
	graph.minimap_enabled = true
	graph.minimap_size = Vector2(160, 100)
	graph.zoom = 0.9
	graph.set_deferred("scroll_offset", Vector2(-24, -55))
	graph.connection_request.connect(_connect_graph)
	graph.disconnection_request.connect(_disconnect_graph)
	graph.node_selected.connect(func(node):
		if not refreshing:
			selected_node_id = str(node.name)
			_refresh_node_inspector()
			_refresh_network_pose())
	graph.right_disconnects = true
	graph.begin_node_move.connect(func(): _begin_gesture("network"))
	graph.end_node_move.connect(_finish_graph_move)
	left.add_child(graph)
	graph_info = _label("", left, 11)
	graph_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var side = _column(split, 280)
	_label("EVALUATED OUTPUT", side, 11)
	network_preview = Preview.new()
	network_preview.custom_minimum_size = Vector2(260, 190)
	side.add_child(network_preview)
	network_empty = _label("", side, 11)
	network_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var playback = _row(side)
	network_play_button = _button("Play Graph", playback, func(): network_playing = not network_playing; network_play_button.text = "Pause" if network_playing else "Play Graph")
	graph_playback_text = _label("0.50s", playback, 11)
	network_time = HSlider.new()
	network_time.max_value = 4
	network_time.step = 1.0 / 30.0
	network_time.value = network_seconds
	network_time.value_changed.connect(func(value): network_seconds = value; _refresh_network_pose())
	side.add_child(network_time)
	network_weights = _row(side)
	network_weights.custom_minimum_size.y = 48
	var rt_bar = HFlowContainer.new()
	side.add_child(rt_bar)
	runtime_mode_button = _button("Runtime: OFF", rt_bar, _toggle_runtime_mode)
	runtime_mode_button.tooltip_text = "ON: 독립 Animation Runtime(PoseGraph 관성 블렌딩·마스크 슬롯·Rewind·Events)으로 실시간 평가합니다."
	_button("Idle", rt_bar, func(): _trigger_runtime_state("idle"))
	_button("Walk", rt_bar, func(): _trigger_runtime_state("walk"))
	_button("Run", rt_bar, func(): _trigger_runtime_state("run"))
	runtime_layer_button = _button("Layer Slot", rt_bar, _toggle_runtime_layer)
	_button("200체 벤치", rt_bar, _run_runtime_crowd_benchmark)
	var rw_row = _row(side)
	runtime_rewind_label = _label("Rewind 0f", rw_row, 11)
	runtime_rewind_slider = HSlider.new()
	runtime_rewind_slider.size_flags_horizontal = SIZE_EXPAND_FILL
	runtime_rewind_slider.min_value = 0
	runtime_rewind_slider.max_value = 0
	runtime_rewind_slider.step = 1
	runtime_rewind_slider.editable = false
	runtime_rewind_slider.value_changed.connect(_on_runtime_rewind_scrub)
	rw_row.add_child(runtime_rewind_slider)
	runtime_status_label = _label("Runtime 대기 · Graph 평가 모드", side, 11)
	runtime_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var scroll = ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 130
	side.add_child(scroll)
	node_inspector = _column(scroll, 260)
	node_inspector.size_flags_horizontal = SIZE_EXPAND_FILL

func _build_events() -> void:
	var scroll = ScrollContainer.new()
	scroll.name = "Events & Physics"
	tabs.add_child(scroll)
	events_box = _column(scroll)
	events_box.size_flags_horizontal = SIZE_EXPAND_FILL

func _build_review() -> void:
	var box = HSplitContainer.new()
	box.name = "Agent Review"
	tabs.add_child(box)
	var left = _column(box, 245)
	_label("OPERATION JOURNAL", left, 11)
	branch_picker = OptionButton.new()
	branch_picker.clip_text = true
	branch_picker.item_selected.connect(func(i): history_branch_id = str(branch_picker.get_item_metadata(i)); _fill_history(history_branch_id))
	left.add_child(branch_picker)
	history_list = ItemList.new()
	history_list.custom_minimum_size.y = 170
	history_list.size_flags_vertical = SIZE_EXPAND_FILL
	history_list.item_selected.connect(func(i):
		selected_history_id = str(history_list.get_item_metadata(i))
		controller.review(selected_history_id))
	left.add_child(history_list)
	var bar = _row(left)
	_button("‹", bar, func(): _review_step(-1))
	replay_button = _button("Replay", bar, func(): replaying = not replaying; replay_clock = 0; if replay_ids.size() > 0: controller.review(str(replay_ids[0])))
	_button("›", bar, func(): _review_step(1))
	_button("Live", bar, func(): replaying = false; controller.review(""))
	_button("Fork", bar, _fork_current)
	var right = _column(box)
	right.size_flags_horizontal = SIZE_EXPAND_FILL
	review_summary = _label("", right, 16)
	review_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var compare = HSplitContainer.new()
	compare.size_flags_vertical = SIZE_EXPAND_FILL
	right.add_child(compare)
	var preview_box = _column(compare, 270)
	review_preview = Preview.new()
	review_preview.custom_minimum_size = Vector2(260, 200)
	preview_box.add_child(review_preview)
	_label("SAGE  선택 단계     AMBER  부모 단계", preview_box, 11)
	change_tree = Tree.new()
	change_tree.columns = 3
	change_tree.column_titles_visible = true
	change_tree.set_column_title(0, "변경 항목")
	change_tree.set_column_title(1, "이전")
	change_tree.set_column_title(2, "이후")
	change_tree.set_column_expand_ratio(0, 2)
	change_tree.hide_root = true
	change_tree.custom_minimum_size = Vector2(300, 190)
	change_tree.size_flags_horizontal = SIZE_EXPAND_FILL
	compare.add_child(change_tree)
	var detail_tabs = TabContainer.new()
	detail_tabs.use_hidden_tabs_for_min_size = false
	detail_tabs.size_flags_vertical = SIZE_EXPAND_FILL
	right.add_child(detail_tabs)
	var commands_box = _column(detail_tabs)
	commands_box.name = "이 단계 편집"
	edit_commands = TextEdit.new()
	edit_commands.custom_minimum_size.y = 125
	edit_commands.size_flags_vertical = SIZE_EXPAND_FILL
	commands_box.add_child(edit_commands)
	var actions = _row(commands_box)
	review_edit_buttons.append(_button("수정안 검사", actions, func(): _review_edit(false)))
	review_edit_buttons.append(_button("이 단계 교체 · 새 분기", actions, func(): _review_edit(true)))
	_button("명령 JSON 저장", actions, func(): _choose_file("commands"))
	_label("부모 단계에서 새 분기를 만듭니다 · 원래 이력 유지 · Undo 1회", commands_box, 11)
	diff_text = TextEdit.new()
	diff_text.name = "Raw diff"
	diff_text.editable = false
	diff_text.custom_minimum_size.y = 160
	detail_tabs.add_child(diff_text)

func _build_agent() -> void:
	var box = _column(tabs)
	box.name = "Agent & MCP"
	_label("작업을 제안하고, 변경을 확인하고, 적용합니다.", box, 19)
	var help = _label("UI와 MCP가 같은 명령·작업 기록·Undo를 사용합니다. 외부 AI는 로컬 MCP로 연결하세요.", box, 12)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.modulate = Color("9fb7ad")
	var controls = HFlowContainer.new()
	box.add_child(controls)
	var allow = CheckButton.new()
	allow.text = "Agent 쓰기 허용"
	allow.button_pressed = true
	allow.toggled.connect(func(v):
		controller.agent_write_enabled = v
		_refresh_agent_context())
	controls.add_child(allow)
	_button("예제 명령", controls, _agent_example)
	var bridge_toggle = CheckButton.new()
	bridge_toggle.text = "로컬 MCP 브리지"
	bridge_toggle.toggled.connect(_toggle_bridge)
	controls.add_child(bridge_toggle)
	_button("연결 경로 복사", controls, func():
		if bridge_config_path != "":
			DisplayServer.clipboard_set(bridge_config_path)
			_notice("MCP 연결 설정 파일 경로를 복사했습니다."))
	bridge_label = _label("OFF · 현재 실행의 localhost 연결을 명시적으로 켭니다.", box, 11)
	bridge_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	agent_panel = AgentPanel.new()
	agent_panel.size_flags_vertical = SIZE_EXPAND_FILL
	box.add_child(agent_panel)
	agent_commands = agent_panel.commands
	agent_result = agent_panel.result_text
	agent_panel.preview_requested.connect(func(_commands): _agent_apply(false))
	agent_panel.apply_requested.connect(func(_commands): _agent_apply(true))
	agent_panel.invalid_commands.connect(_notice)
	_agent_example()

func _refresh_agent_context() -> void:
	if not is_instance_valid(agent_panel): return
	agent_panel.set_context(controller.journal.revision, controller.agent_write_enabled, controller.journal.review_id != "")
	agent_panel.set_locked(controller.busy or controller.journal.gesture_owner != "")

func _build_dialogs() -> void:
	file_dialog = FileDialog.new()
	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.use_native_dialog = false
	file_dialog.size = Vector2i(950, 620)
	file_dialog.file_selected.connect(_file_selected)
	add_child(file_dialog)
	new_dialog = ConfirmationDialog.new()
	new_dialog.title = "애니메이션 클립"
	var box = _column(new_dialog, 360)
	_label("에셋 이름", box)
	new_name = LineEdit.new()
	new_name.max_length = 120
	box.add_child(new_name)
	new_dialog.confirmed.connect(_confirm_new)
	add_child(new_dialog)
	import_dialog = ConfirmationDialog.new()
	import_dialog.title = "FBX Preflight / Import Recipe"
	import_dialog.size = Vector2i(700, 640)
	var import_box = _column(import_dialog)
	import_summary = RichTextLabel.new()
	import_summary.custom_minimum_size = Vector2(650, 72)
	import_summary.fit_content = false
	import_summary.text = "01 파일 분석 → 02 가져오기 설정 → 03 검증 후 적용"
	import_summary.add_theme_font_size_override("normal_font_size", 15)
	import_box.add_child(import_summary)
	import_take = _option(import_box, "Animation Take", [], "")
	_label("클립 이름", import_box)
	import_name = LineEdit.new()
	import_box.add_child(import_name)
	import_fps = _spin(import_box, "Sampling FPS", 30, 1, 120)
	_button("선택 설정으로 준비", import_box, _prepare_import)
	import_info = TextEdit.new()
	import_info.editable = false
	import_info.custom_minimum_size = Vector2(650, 300)
	import_info.size_flags_vertical = SIZE_EXPAND_FILL
	import_box.add_child(import_info)
	import_dialog.confirmed.connect(_commit_import)
	import_take.item_selected.connect(func(_i): import_prepared = {}; import_dialog.get_ok_button().disabled = true)
	import_fps.value_changed.connect(func(_v): import_prepared = {}; import_dialog.get_ok_button().disabled = true)
	import_name.text_changed.connect(func(_v): import_prepared = {}; import_dialog.get_ok_button().disabled = true)
	add_child(import_dialog)

func _doc() -> Dictionary:
	return active_document if not active_document.is_empty() else controller.journal.active_document_ref()

func _clip() -> Dictionary:
	return _doc().get("animationLibrary", {}).get("clips", {}).get(clip_id, {})

func _track() -> Dictionary:
	for track in _clip().get("tracks", {}).values():
		if track.boneId == bone_id and track.property == property_name and track.axis == axis:
			return track
	return {}

func _key() -> Dictionary:
	for key in _track().get("keys", []):
		if key.id == key_id: return key
	return {}

func _refresh() -> void:
	if not built or refreshing or _suppress_refresh: return
	refreshing = true
	var view = controller.journal.get_ui_view()
	active_document = view.document
	node_draft_active = false
	node_draft_program = null
	if motion_runtime != null:
		motion_runtime.dispose()
		motion_runtime = null
	_prepare_current_graph(view)
	if displayed_session_id != controller.journal.session_id:
		displayed_session_id = controller.journal.session_id
		history_branch_id = controller.journal.branch_id
		_graph_program_cache.clear()
		_bone_tree_signature = ""
	var library = view.document.get("animationLibrary", {})
	if library.get("clips", {}).is_empty():
		refreshing = false
		return
	if view.reviewing:
		for command in view.get("selected_entry", {}).get("arguments", {}).get("commands", []):
			var affected = command.get("replace_clip_id", command.get("clip_id", command.get("clip", {}).get("id", "")))
			if library.clips.has(affected):
				clip_id = affected
				bone_id = command.get("bone_id", bone_id)
				property_name = command.get("property", property_name)
				axis = command.get("axis", axis)
				frame = command.get("frame", frame)
				break
	if not library.clips.has(clip_id): clip_id = library.clips.keys()[0]
	var c = library.clips[clip_id]
	frame = clampf(frame, 0, c.durationFrames)
	context.text = "%s  /  %s  ·  %s  ·  %s  ·  r%d" % ["REVIEW" if view.reviewing else "AUTHOR", c.name, controller.journal.branch_id, view.selected_id, controller.journal.revision]
	context.modulate = Color("e1c786") if view.reviewing else Color.WHITE
	context.tooltip_text = context.text
	save_state.text = "● 저장 필요" if controller.is_dirty() else "✓ 저장됨"
	save_state.modulate = Color("d4b981") if controller.is_dirty() else Color("9bc7a7")
	undo_button.disabled = not controller.can_undo()
	redo_button.disabled = not controller.can_redo()
	play_button.text = "Pause" if playing else "Play"
	_refresh_asset_list()
	asset_metadata.text = "%s · %d FPS" % [c.name, c.fps]
	asset_metadata.tooltip_text = "%d channels · %.2f seconds" % [c.tracks.size(), float(c.durationFrames) / c.fps]
	var skeleton = library.skeletons[c.skeletonId]
	var skel_bones: Array = skeleton.bones
	var skel_sig := "%s:%d:%s:%s" % [str(skeleton.get("id", "")), skel_bones.size(), str(skel_bones[0].id) if not skel_bones.is_empty() else "", str(skel_bones[skel_bones.size() - 1].id) if not skel_bones.is_empty() else ""]
	if skel_sig != _bone_tree_signature:
		_bone_tree_signature = skel_sig
		bone_tree.clear()
		_bone_tree_items.clear()
		var root = bone_tree.create_item()
		for bone in skel_bones:
			var item = bone_tree.create_item(_bone_tree_items.get(bone.parentId, root))
			item.set_text(0, bone.name)
			item.set_metadata(0, bone.id)
			_bone_tree_items[bone.id] = item
	if not _bone_tree_items.has(bone_id) and not skel_bones.is_empty():
		bone_id = str(skel_bones[0].id)
	if _bone_tree_items.has(bone_id):
		(_bone_tree_items[bone_id] as TreeItem).select(0)
	network_speed.set_value_no_signal(float(_doc().defaultParameters.get("speed", 0)))
	var shared_pose := Model.sample_pose(_doc(), clip_id, frame)
	_refresh_inspector(shared_pose)
	_refresh_pose(shared_pose)
	_refresh_timeline()
	_refresh_graph()
	_refresh_events()
	_refresh_review(view)
	_refresh_agent_context()
	refreshing = false

func _clear(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()

func _refresh_inspector(precomputed_sample: Dictionary = {}) -> void:
	if not inspector or _clip().is_empty(): return
	if is_instance_valid(export_range): export_range_value = export_range.get_item_text(export_range.selected)
	if is_instance_valid(export_root): export_root_value = export_root.get_item_text(export_root.selected)
	_clear(inspector)
	fields.clear()
	var c = _clip()
	var k = _key()
	var read_only = controller.journal.review_id != ""
	_label("INSPECTOR", inspector, 11)
	var pages = TabContainer.new()
	pages.use_hidden_tabs_for_min_size = false
	inspector.add_child(pages)
	var key_box = _column(pages)
	key_box.name = "Key"
	_label(bone_id, key_box, 17)
	var channel_row = _row(key_box)
	var property_option = _option(channel_row, "", ["rotation", "translation", "scale"], property_name)
	property_option.size_flags_horizontal = SIZE_EXPAND_FILL
	property_option.item_selected.connect(func(i): property_name = property_option.get_item_text(i); key_id = ""; _refresh_inspector(); _refresh_timeline())
	var axis_option = _option(channel_row, "", ["x", "y", "z"], axis)
	axis_option.item_selected.connect(func(i): axis = axis_option.get_item_text(i); key_id = ""; _refresh_inspector(); _refresh_timeline())
	fields.frame = _spin(key_box, "Frame", k.get("frame", frame), 0, c.durationFrames)
	var sample = precomputed_sample if not precomputed_sample.is_empty() else Model.sample_pose(_doc(), clip_id, frame, false, false)
	var value = 0.0
	if sample.get("ok", false) and sample.locals.has(bone_id): value = sample.locals[bone_id][property_name]["xyz".find(axis)]
	fields.value = _spin(key_box, "Local %s.%s %s" % [property_name, axis, "(°)" if property_name == "rotation" else "(m)" if property_name == "translation" else ""], k.get("value", value), 0.000001 if property_name == "scale" else -100000, 100000, 0.1)
	fields.interpolation = _option(key_box, "Interpolation", ["linear", "step", "cubic"], k.get("interpolation", "cubic"))
	var tangents = _row(key_box)
	fields.in_tangent = _spin(_column(tangents), "In tangent", k.get("inTangent", 0), -100000, 100000, 0.1)
	fields.out_tangent = _spin(_column(tangents), "Out tangent", k.get("outTangent", 0), -100000, 100000, 0.1)
	var buttons = _row(key_box)
	_button("키 적용", buttons, _apply_key).disabled = read_only
	_button("키 삭제", buttons, _delete_key).disabled = read_only or k.is_empty()
	var hint = _label("키 선택 → 값 수정 → 적용\n휠 확대 · Shift+휠 이동 · Esc 취소", key_box, 11)
	hint.modulate = Color("91aa9f")
	var clip_box = _column(pages)
	clip_box.name = "Clip"
	fields.name = LineEdit.new()
	fields.name.text = c.name
	fields.name.accessibility_name = "Clip name"
	clip_box.add_child(fields.name)
	var timing = _row(clip_box)
	fields.fps = _spin(_column(timing), "FPS", c.fps, 1, 120)
	fields.duration = _spin(_column(timing), "Length (f)", c.durationFrames, 1, 36000)
	var ranges = _row(clip_box)
	fields.start = _spin(_column(ranges), "Start", c.rangeStart, 0, 36000)
	fields.end = _spin(_column(ranges), "End", c.rangeEnd, 1, 36000)
	fields.root = _option(clip_box, "Root Motion", ["preserve", "in_place", "extract"], c.rootMotion)
	fields.loop = CheckBox.new()
	fields.loop.text = "Loop"
	fields.loop.button_pressed = c.loop
	clip_box.add_child(fields.loop)
	_button("클립 설정 적용", clip_box, _apply_settings).disabled = read_only
	var process_row = _row(clip_box)
	_button("Trim", process_row, func(): _apply([{ "op":"asset_trim_clip", "clip_id":clip_id, "start":int(fields.start.value), "end":int(fields.end.value)}], "클립 Trim")).disabled = read_only
	_button("Bake", process_row, func(): _apply([{ "op":"asset_bake_clip", "clip_id":clip_id, "step":1}], "곡선 Bake")).disabled = read_only
	_label("Network binding", clip_box, 11)
	fields.bind_node = OptionButton.new()
	fields.bind_node.clip_text = true
	for node in _doc().nodes:
		if node.type in ["clip", "layer"]:
			fields.bind_node.add_item(str(node.label))
			fields.bind_node.set_item_metadata(fields.bind_node.item_count - 1, node.id)
			if node.id == selected_node_id: fields.bind_node.select(fields.bind_node.item_count - 1)
	clip_box.add_child(fields.bind_node)
	_button("선택 에셋 바인딩", clip_box, _bind_selected_asset).disabled = read_only or fields.bind_node.item_count == 0
	var output_box = _column(pages)
	output_box.name = "Output"
	_label("FBX EXPORT RECIPE", output_box, 11)
	export_range = _option(output_box, "범위", ["work", "full"], export_range_value)
	export_root = _option(output_box, "Root Motion", ["preserve", "in_place", "extract"], export_root_value)
	_button("FBX Export", output_box, func(): _choose_file("export"))
	_label("ASCII FBX 7.4\n스켈레톤 + 애니메이션\n프레임별 TRS Bake", output_box, 12)
	_label("Godot resources", output_box, 11)
	_button("AnimationLibrary 저장", output_box, func(): _choose_file("library"))
	_button("재생 Scene 저장", output_box, func(): _choose_file("scene"))
	pages.current_tab = mini(inspector_page, 2)
	pages.tab_changed.connect(func(index): inspector_page = index)

func _refresh_pose(precomputed_pose: Dictionary = {}) -> void:
	if not built or _clip().is_empty(): return
	var pose = precomputed_pose if (not precomputed_pose.is_empty() and not precomputed_pose.get("world", {}).is_empty()) else Model.sample_pose(_doc(), clip_id, frame)
	if not pose.get("ok", false): return
	var ghost = {}
	if compare_pose:
		var before = _parent_document()
		if before.get("animationLibrary", {}).get("clips", {}).has(clip_id):
			var old_pose = Model.sample_pose(before, clip_id, frame)
			if old_pose.get("ok", false) and Model.same_skeleton(old_pose.skeleton, pose.skeleton): ghost = old_pose.world
	var hud_meta := {"clip_name":_clip().name, "frame":frame, "fps":_clip().fps, "mode":"REVIEW" if controller.journal.review_id != "" else "AUTHOR", "comparison_label":"Parent snapshot" if not ghost.is_empty() else ""}
	if is_instance_valid(preview):
		preview.show_pose(pose.skeleton, pose.world, bone_id, ghost)
		if preview.has_method("set_hud_metadata"):
			preview.set_hud_metadata(hud_meta)
	if docked_mode and preview_source == "clip" and is_instance_valid(external_preview_sink):
		external_preview_sink.show_pose(pose.skeleton, pose.world, bone_id, ghost)
		if external_preview_sink.has_method("set_ik_markers"):
			external_preview_sink.set_ik_markers({})
		if external_preview_sink.has_method("set_hud_metadata"):
			external_preview_sink.set_hud_metadata(hud_meta)
	transport.text = "%03df / %df  ·  %.2fs" % [frame, _clip().durationFrames, frame / _clip().fps]

func _refresh_timeline() -> void:
	if not timeline or _clip().is_empty(): return
	timeline.set_content(_clip(), _track().get("id", ""), frame)
	timeline.set_selected_key(key_id)
	timeline.set_read_only(controller.journal.review_id != "")
	scrub.max_value = _clip().durationFrames
	scrub.set_value_no_signal(frame)
	_update_batch_tools()

func _select_asset(index: int) -> void:
	if refreshing: return
	clip_id = str(asset_list.get_item_metadata(index))
	key_id = ""
	frame = 0
	_refresh()

func _select_key(track_id: String, selected_key: String) -> void:
	var track = _clip().tracks.get(track_id, {})
	if track.is_empty(): return
	bone_id = track.boneId
	property_name = track.property
	axis = track.axis
	key_id = selected_key
	frame = _key().get("frame", frame)
	_refresh_inspector()
	_refresh_pose()
	_refresh_timeline()

func _move_key(track_id: String, selected_key: String, f: float, value: float) -> void:
	_end_gesture()
	key_id = selected_key
	frame = f
	_apply([{ "op":"asset_move_key", "clip_id":clip_id, "track_id":track_id, "key_id":selected_key, "frame":int(f), "value":value}], "키 드래그")

func _apply_key() -> void:
	var batch: Array = []
	var f = int(fields.frame.value)
	if not _key().is_empty() and int(_key().frame) != f:
		batch.append({"op":"asset_move_key", "clip_id":clip_id, "track_id":_track().id, "key_id":key_id, "frame":f, "value":fields.value.value})
	batch.append({"op":"asset_set_key", "clip_id":clip_id, "bone_id":bone_id, "property":property_name, "axis":axis, "frame":f, "value":fields.value.value, "interpolation":fields.interpolation.get_item_text(fields.interpolation.selected), "in_tangent":fields.in_tangent.value, "out_tangent":fields.out_tangent.value})
	frame = f
	_apply(batch, "키 편집 · " + bone_id)

func _delete_key() -> void:
	if _key().is_empty(): return
	_apply([{ "op":"asset_delete_key", "clip_id":clip_id, "track_id":_track().id, "key_id":key_id}], "키 삭제")
	key_id = ""

func _apply_settings() -> void:
	var values = {"fps":int(fields.fps.value), "duration_frames":int(fields.duration.value), "range_start":int(fields.start.value), "range_end":int(fields.end.value), "loop":fields.loop.button_pressed, "root_motion":fields.root.get_item_text(fields.root.selected)}
	_apply([{ "op":"asset_rename_clip", "clip_id":clip_id, "name":fields.name.text}, {"op":"asset_set_settings", "clip_id":clip_id, "values":values}], "클립 설정")

func _apply(batch: Array, label: String) -> Dictionary:
	playing = false
	return controller.apply(batch, label)

func _notice(text: String) -> void:
	if status: status.text = text

func _cancel_gesture() -> void:
	timeline.cancel_gesture()
	if is_instance_valid(event_timeline): event_timeline.cancel_gesture()
	playing = false
	_refresh()

func _begin_gesture(owner: String) -> void:
	playing = false
	network_playing = false
	controller.busy = true
	controller.journal.gesture_owner = owner
	_refresh_agent_context()
	_update_batch_tools()

func _end_gesture() -> void:
	controller.busy = false
	controller.journal.gesture_owner = ""
	_refresh_agent_context()
	_update_batch_tools()

func _new_clip(duplicate: bool) -> void:
	duplicate_mode = duplicate
	new_name.text = _clip().get("name", "Animation") + "_Copy" if duplicate else "New_Animation"
	new_dialog.popup_centered(Vector2i(420, 160))

func _confirm_new() -> void:
	var id = "clip:native_" + str(Time.get_ticks_usec())
	var command = {"op":"asset_duplicate_clip", "source_clip_id":clip_id, "clip_id":id, "name":new_name.text} if duplicate_mode else {"op":"asset_create_clip", "clip_id":id, "name":new_name.text, "skeleton_id":_clip().skeletonId, "fps":30, "duration_frames":60}
	var result = _apply([command], "클립 생성 · " + new_name.text)
	if result.get("ok", false):
		clip_id = id
		key_id = ""
		_refresh()

func _ports(type: String) -> Array:
	match type:
		"blend": return ["a", "b", "c", "speed"]
		"blend2": return ["a", "b", "weight"]
		"layer": return ["base"]
		"ik", "output": return ["pose"]
	return []

func _refresh_graph() -> void:
	if not graph: return
	graph.clear_connections()
	for child in graph.get_children():
		if child is GraphNode:
			graph.remove_child(child)
			child.queue_free()
	graph_node_index.clear()
	for data in _doc().nodes:
		var node = GraphNode.new()
		node.name = data.id
		node.title = data.label
		node.position_offset = Vector2(data.x, data.y)
		node.custom_minimum_size.x = 178
		node.draggable = controller.journal.review_id == ""
		node.selected = data.id == selected_node_id
		node.slots_focus_mode = Control.FOCUS_ALL
		node.accessibility_name = "%s %s" % [data.type, data.label]
		var accent = "bda4d7" if data.type == "layer" else "d8b375" if data.type == "param" else "87bda5" if data.type == "clip" else "8caec9"
		node.add_theme_stylebox_override("panel", _style("20333f", "3c5663", 10))
		node.add_theme_stylebox_override("panel_selected", _style("2c4547", accent, 10))
		node.add_theme_stylebox_override("titlebar", _style("2d4551", accent, 8))
		node.add_theme_stylebox_override("titlebar_selected", _style("466455", accent, 8))
		var ports = _ports(data.type)
		var count = maxi(1, ports.size())
		for i in count:
			var port = ports[i] if i < ports.size() else ""
			var label = Label.new()
			label.add_theme_font_size_override("font_size", 12)
			var bound = _doc().animationLibrary.clips.get(data.get("clipAssetId", ""), {})
			label.text = port.capitalize() if port != "" else (bound.get("name", "Unbound asset") if data.type == "clip" else str(data.get("parameterName", "speed")).to_upper())
			if data.type == "ik": label.text += "  ·  TWO-BONE" if data.get("enabled", true) and data.has("ikRootBone") else "  ·  OFF" if not data.get("enabled", true) else "  ·  SETUP"
			node.add_child(label)
			var is_float = port in ["speed", "weight"]
			node.set_slot(i, port != "", 1 if is_float else 0, Color("d5b673") if is_float else Color("95c3a0"), i == 0 and data.type != "output", 1 if data.type == "param" else 0, Color("d5b673") if data.type == "param" else Color("95c3a0"))
		graph.add_child(node)
		graph_node_index[data.id] = data
	for edge in _doc().edges:
		if graph_node_index.has(edge.from) and graph_node_index.has(edge.to):
			var port_index = _ports(graph_node_index[edge.to].type).find(edge.port)
			if port_index >= 0: graph.connect_node(edge.from, 0, edge.to, port_index)
	_refresh_node_inspector()
	_refresh_network_pose()

func _connect_graph(from: StringName, _from_port: int, to: StringName, to_port: int) -> void:
	var target = _doc().nodes.filter(func(n): return n.id == str(to))
	if target.is_empty(): return
	_apply([{ "op":"connect_nodes", "from":str(from), "to":str(to), "port":_ports(target[0].type)[to_port]}], "노드 연결")

func _disconnect_graph(from: StringName, _from_port: int, to: StringName, to_port: int) -> void:
	for edge in _doc().edges:
		if edge.from == str(from) and edge.to == str(to):
			var target = _doc().nodes.filter(func(n): return n.id == str(to))[0]
			if _ports(target.type)[to_port] == edge.port:
				_apply([{ "op":"disconnect_nodes", "edge_id":edge.id}], "연결 해제")
				return

func _finish_graph_move() -> void:
	_end_gesture()
	var batch: Array = []
	for data in _doc().nodes:
		var node = graph.get_node_or_null(NodePath(data.id))
		if node and node.position_offset.distance_to(Vector2(data.x, data.y)) > 0.1:
			batch.append({"op":"move_node", "node_id":data.id, "x":node.position_offset.x, "y":node.position_offset.y})
	if not batch.is_empty(): _apply(batch, "네트워크 노드 이동")

func _add_graph_node(type: String) -> void:
	var node = {"id":"node_" + str(Time.get_ticks_usec()), "type":type, "label":_clip().name if type == "clip" else type.capitalize(), "x":100, "y":100}
	if type in ["clip", "layer"]:
		node["clipAssetId"] = clip_id
		node["clip"] = _clip().name
	selected_node_id = node.id
	_apply([{ "op":"add_node", "node":node}], "노드 추가")

func _refresh_events() -> void:
	if not events_box: return
	_clear(events_box)
	_label("BEHAVIOUR SCHEDULE", events_box, 19)
	var caption = _label("행동 구간을 드래그해 조정합니다. 아래 물리 값과 상태 전이는 저작 데이터이며 시뮬레이터를 실행하지 않습니다.", events_box, 12)
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	event_timeline = EventTimeline.new()
	event_timeline.size_flags_horizontal = SIZE_EXPAND_FILL
	events_box.add_child(event_timeline)
	event_timeline.set_content(_doc().events, controller.journal.review_id != "")
	event_timeline.gesture_started.connect(func(): _begin_gesture("events"))
	event_timeline.gesture_ended.connect(func(_cancelled): _end_gesture())
	event_timeline.range_changed.connect(func(id, start, end): _apply([{ "op":"set_event_range", "event_id":id, "start":start, "end":end}], "이벤트 구간 드래그"))
	for event in _doc().events:
		var row = _row(events_box)
		_label(event.label, row, 15).custom_minimum_size.x = 120
		var start = _spin(_column(row), "Start", event.start, 0, 179)
		var end = _spin(_column(row), "End", event.end, 1, 180)
		var strength = _spin(_column(row), "Strength", event.strength, 0, 1, 0.01)
		var enabled = CheckBox.new()
		enabled.text = "Enabled"
		enabled.button_pressed = event.enabled
		row.add_child(enabled)
		_button("적용", row, func(): _apply([{ "op":"set_event_range", "event_id":event.id, "start":int(start.value), "end":int(end.value)}, {"op":"set_event_strength", "event_id":event.id, "value":strength.value}, {"op":"set_event_enabled", "event_id":event.id, "enabled":enabled.button_pressed}], event.label + " 이벤트 편집"))
	_label("PHYSICS CONFIGURATION / AUTHORING DATA", events_box, 19)
	var params = _row(events_box)
	var drive = _spin(_column(params), "Drive", _doc().physics.strength, 0, 1, 0.01)
	var limit = _spin(_column(params), "관절 Limit (°)", _doc().physics.limit, 1, 180)
	var speed = _spin(_column(params), "Speed", _doc().defaultParameters.speed, 0, 6, 0.1)
	var blend = _spin(_column(params), "Blend", _doc().defaultParameters.blend, 0, 1, 0.01)
	_button("파라미터 적용", params, func(): _apply([{ "op":"set_physics", "values":{"strength":drive.value, "limit":limit.value}}, {"op":"set_parameters", "values":{"speed":speed.value, "blend":blend.value}}], "물리·제어 파라미터"))
	_label("STATE TRANSITION SETTINGS", events_box, 19)
	for transition in _doc().transitions:
		var row = _row(events_box)
		_label(transition.from + " → " + transition.to, row).custom_minimum_size.x = 220
		var duration = _spin(row, "Blend seconds", transition.duration, 0.01, 5, 0.01)
		_button("적용", row, func(): _apply([{ "op":"set_transition", "transition_id":transition.id, "values":{"duration":duration.value}}], "전이 시간 편집"))
	_label("LIVE RUNTIME PHYSICS & EVENTS PROBE", events_box, 19)
	var probe_row = _row(events_box)
	_button("물리 충격 테스트 (PD 응답)", probe_row, _run_runtime_physics_probe)
	var ph: Dictionary = _doc().get("physics", {})
	var st_val := float(ph.get("strength", 0.65))
	var lim_val := float(ph.get("limit", 45.0))
	events_runtime_label = _label("Drive=%.2f · Limit=%.0f° · Balance=%s (Animation Runtime ActiveRagdoll PD 연결됨)" % [st_val, lim_val, str(bool(ph.get("balance", true)))], events_box, 12)
	events_runtime_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

func _refresh_review(view: Dictionary = {}) -> void:
	if not history_list: return
	if view.is_empty(): view = controller.journal.get_ui_view()
	branch_picker.clear()
	var branches = view.get("branches", {})
	if not view.reviewing or not branches.has(history_branch_id): history_branch_id = controller.journal.branch_id
	for id in branches:
		var branch = branches[id]
		branch_picker.add_item(str(branch.get("label", branch.get("name", id))) + " / " + str(id))
		branch_picker.set_item_metadata(branch_picker.item_count - 1, id)
		if id == history_branch_id: branch_picker.select(branch_picker.item_count - 1)
	_fill_history(history_branch_id)
	var entry = view.get("selected_entry", {})
	selected_history_id = view.selected_id
	var changes = entry.get("changes", [])
	review_summary.text = "%s  /  %s\n%s · %d개 변경 · %s" % [view.selected_id, entry.get("label", ""), str(entry.get("source", "user")).to_upper(), changes.size(), "읽기 전용 검토" if view.reviewing else "현재 작업"]
	change_tree.clear()
	var root = change_tree.create_item()
	for change in changes.slice(0, 200):
		var item = change_tree.create_item(root)
		var path = str(change.get("path", ""))
		item.set_text(0, path.replace("animationLibrary.clips.", "").replace("defaultParameters.", "Control / "))
		item.set_tooltip_text(0, path)
		item.set_text(1, _compact_value(change.get("before")))
		item.set_text(2, _compact_value(change.get("after")))
		item.set_custom_color(1, Color("d6b885"))
		item.set_custom_color(2, Color("a1cbb0"))
	if changes.is_empty():
		change_tree.create_item(root).set_text(0, "초기 상태 · 변경 없음")
	elif changes.size() > 200:
		change_tree.create_item(root).set_text(0, "+ %d개 · Raw diff 참조" % (changes.size() - 200))
	var editor_key = str(entry.get("id", "")) + "/" + str(controller.journal.get_instance_id())
	if review_editor_commit != editor_key:
		review_editor_commit = editor_key
		var raw_diff = JSON.stringify(changes, "  ")
		diff_text.text = "%s · %s\n%s\n\n%s" % [view.selected_id, entry.get("source", "user"), entry.get("label", ""), raw_diff.left(49152)]
		if raw_diff.length() > 49152: diff_text.text += "\n\n… 대용량 diff 미리보기는 49,152자로 제한됩니다. 전체 데이터는 작업 기록 JSON에 보존됩니다."
		full_review_commands = entry.get("arguments", {}).get("commands", []).duplicate(true)
		var command_text = JSON.stringify(full_review_commands, "  ")
		var inline_editable = command_text.length() <= INLINE_COMMAND_LIMIT
		edit_commands.editable = inline_editable
		edit_commands.text = command_text if inline_editable else "대용량 에셋 데이터가 포함된 단계입니다.\n\n이 단계에서 Fork한 뒤 Animation Assets에서 개별 키를 수정하세요.\n'명령 JSON 저장'으로 전체 명령을 내보낼 수 있습니다.\n작업 기록·MCP에는 원본 명령과 snapshot이 모두 유지됩니다.\n\nInline JSON 편집: 65,536자 이하 · 현재 %d자" % command_text.length()
		for button in review_edit_buttons: button.disabled = not inline_editable
		edit_commands.scroll_vertical = 0
		diff_text.scroll_vertical = 0
	_refresh_review_pose()

func _fill_history(branch: String) -> void:
	history_list.clear()
	replay_ids.clear()
	# Follow parent ancestry so a fork includes the shared prefix.
	var by_id = {}
	for entry in controller.journal.entries: by_id[entry.id] = entry
	var selected_id = controller.journal.review_id if controller.journal.review_id != "" else controller.journal.cursor_id
	var selected_branch = Model.entity(controller.journal.branches, branch)
	var head = ""
	if not selected_branch.is_empty(): head = str(selected_branch.get("headId", selected_branch.get("head_id", "")))
	if head == "":
		for entry in controller.journal.entries:
			if entry.get("branchId", "") == branch: head = entry.id
	while by_id.has(head):
		replay_ids.push_front(head)
		head = str(by_id[head].get("parentId", ""))
	for id in replay_ids:
		var e = by_id[id]
		history_list.add_item("%s · %s · %s" % [e.id, str(e.get("source", "user")).to_upper(), e.label])
		history_list.set_item_tooltip(history_list.item_count - 1, "%s\n%s · %s" % [e.label, e.id, e.get("source", "user")])
		history_list.set_item_metadata(history_list.item_count - 1, e.id)
		if e.id == selected_id: history_list.select(history_list.item_count - 1)

func _fork_current() -> void:
	var result = controller.fork(controller.journal.selected_id(), "수정안")
	if result.get("ok", false): _notice("원본 경로를 보존하고 새 분기에서 편집합니다.")

func _review_edit(apply_edit: bool) -> void:
	if not edit_commands.editable:
		_notice("대용량 에셋은 여기서 분기 후 개별 키를 편집하거나 전체 명령 JSON을 저장하세요.")
		return
	var commands = _parse_command_array(edit_commands.text)
	if not commands is Array:
		_notice("명령 JSON 배열이 필요합니다.")
		return
	var entry = controller.journal.entry(controller.journal.selected_id())
	var parent_id = str(entry.get("parentId", ""))
	var parent = controller.journal.entries.filter(func(e): return e.id == parent_id)
	if parent.is_empty():
		_notice("초기 상태는 교체할 수 없습니다. 여기서 분기를 사용하세요.")
		return
	var result = Model.preview_commands(parent[0].snapshot, commands)
	if not apply_edit:
		diff_text.text = JSON.stringify({"ok":result.get("ok"), "changes":result.get("changes", []), "error":result.get("error")}, "  ")
	elif result.get("ok", false):
		var applied = controller.replace_review_step(commands)
		if not applied.get("ok", false): _notice(str(applied.get("error")))
	else: _notice(str(result.get("error")))

func _agent_example() -> void:
	if agent_commands:
		var commands = [{"op":"set_parameters", "values":{"speed":3.4, "blend":0.72}}]
		if not _doc().is_empty() and not _doc().get("events", []).is_empty():
			var event = _doc().events[0]
			commands.append({"op":"set_event_strength", "event_id":event.id, "value":0.72})
		agent_panel.set_commands(commands)

func _agent_apply(commit: bool) -> void:
	var commands = _parse_command_array(agent_commands.text)
	if not commands is Array:
		agent_result.text = "명령 JSON 배열이 필요합니다."
		return
	var result = controller.apply(commands, "Agent 명령 묶음", "agent", agent_panel.expected_revision(), "agent_" + str(Time.get_ticks_usec())) if commit else Model.preview_commands(_doc(), commands)
	agent_panel.present_result(result, commit)
	_refresh_agent_context()

func _toggle_bridge(enabled: bool) -> void:
	if enabled:
		var script = load("res://addons/playforge_motion/io/mcp_bridge.gd")
		if not script:
			bridge_label.text = "브리지 스크립트를 찾을 수 없습니다."
			return
		controller.bridge = script.new()
		controller.add_child(controller.bridge)
		var result = controller.bridge.start(controller)
		bridge_config_path = str(result.get("config_path", ""))
		bridge_label.text = "ON · 127.0.0.1:%s\n연결 설정: %s" % [result.get("port", ""), bridge_config_path] if result.get("ok", false) else str(result)
	elif is_instance_valid(controller.bridge):
		controller.bridge.stop()
		controller.bridge.queue_free()
		controller.bridge = null
		bridge_config_path = ""
		bridge_label.text = "OFF · 로컬 연결 종료"

func _choose_file(task: String) -> void:
	playing = false
	file_task = task
	file_dialog.clear_filters()
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE if task in ["import", "reimport", "load"] else FileDialog.FILE_MODE_SAVE_FILE
	var extension = "json" if task in ["save", "load", "commands"] else "tres" if task == "library" else "tscn" if task in ["scene", "graph_scene", "runtime_scene"] else "fbx"
	file_dialog.add_filter("*." + extension, extension.to_upper())
	file_dialog.current_file = "" if file_dialog.file_mode == FileDialog.FILE_MODE_OPEN_FILE else ("Step_Commands" if task == "commands" else "MotionSession" if task == "save" else "MotionRuntimeScene" if task == "runtime_scene" else _clip().get("name", "Animation")) + "." + extension
	file_dialog.title = {"import":"FBX 가져오기", "reimport":"선택 클립 재임포트", "export":"ASCII FBX 저장", "library":"AnimationLibrary 저장", "scene":"Skeleton + AnimationPlayer 씬 저장", "graph_scene":"그래프 Bake · AnimationPlayer Scene 저장", "runtime_scene":"독립 Animation Runtime 씬 저장 (PoseGraph + Inertial)", "commands":"전체 단계 명령 JSON 저장", "save":"작업 기록 저장", "load":"작업 기록 불러오기"}[task]
	file_dialog.popup_centered(Vector2i(950, 620))

func _file_selected(path: String) -> void:
	match file_task:
		"import", "reimport":
			import_path = path
			import_replace = file_task == "reimport"
			import_revision = controller.journal.revision
			import_prepared = {}
			var inspection = IO.inspect_fbx(path)
			import_take.clear()
			for take in inspection.get("takes", []):
				import_take.add_item(str(take.get("name", "Take")))
			import_name.text = _clip().name if import_replace else path.get_file().get_basename()
			import_info.text = JSON.stringify(inspection, "  ")
			import_summary.text = "%s  /  %s\n%d bones · %d takes · %.1f KB\nTake와 FPS를 선택하고 준비를 누르세요." % [path.get_file(), inspection.get("format", "FBX"), inspection.get("bone_count", 0), inspection.get("takes", []).size(), float(inspection.get("bytes", 0)) / 1024.0] if inspection.get("ok", false) else "파일 분석 실패 · 아래 오류를 확인하세요."
			import_dialog.get_ok_button().text = "검증한 클립 적용"
			import_dialog.get_ok_button().disabled = true
			import_dialog.popup_centered(Vector2i(720, 660))
		"export":
			var result = controller.export_fbx(clip_id, path, {"range":export_range.get_item_text(export_range.selected), "root_motion":export_root.get_item_text(export_root.selected)})
			_show_result("FBX 출력 결과", result)
		"library": _show_result("AnimationLibrary 저장", IO.save_animation_library(_doc().animationLibrary, path, _clip().skeletonId)); _scan_files()
		"scene": _show_result("Animation Scene 저장", IO.save_preview_scene(_doc().animationLibrary, clip_id, path)); _scan_files()
		"graph_scene": _show_result("Graph Scene 저장", controller.export_graph_scene(path, _graph_bake_options())); _scan_files()
		"runtime_scene": _show_result("Animation Runtime Scene 저장", controller.export_runtime_scene(path, {"speed": network_speed.value})); _scan_files()
		"commands": _show_result("명령 JSON 저장", _save_review_commands(path))
		"save": controller.save_session(path)
		"load": _show_result("작업 세션 불러오기", controller.load_session(path))

func _prepare_import() -> void:
	var options = {"fps":int(import_fps.value), "take_index":import_take.selected, "clip_id":"clip:fbx_" + str(Time.get_ticks_usec()), "skeleton_id":"rig:fbx_" + str(Time.get_ticks_usec())}
	var result = IO.import_fbx(import_path, options)
	if result.get("ok", false):
		result.clip.name = import_name.text
		for rig in _doc().animationLibrary.skeletons.values():
			if _same_rig(rig, result.skeleton):
				result.skeleton = rig.duplicate(true)
				result.clip.skeletonId = rig.id
				break
		var command = {"op":"asset_import_clip", "clip":result.clip, "skeleton":result.skeleton}
		if import_replace: command["replace_clip_id"] = clip_id
		var check = Model.preview_commands(controller.journal.document, [command])
		if not check.get("ok", false): result = check
		else: result["command"] = command
	import_prepared = result
	import_summary.text = "검증 완료  /  %s\n%d frames · %d FPS · %d channels\n적용하면 하나의 작업으로 기록됩니다." % [result.clip.name, result.clip.durationFrames, result.clip.fps, result.clip.tracks.size()] if result.get("ok", false) else "가져오기 준비 실패 · 아래 오류를 확인하세요."
	import_info.text = JSON.stringify({"ok":result.get("ok"), "clip":result.get("clip", {}).get("name"), "report":result.get("report"), "error":result.get("error")}, "  ")
	import_dialog.get_ok_button().disabled = not result.get("ok", false)

func _same_rig(a: Dictionary, b: Dictionary) -> bool:
	return Model.same_skeleton(a, b)

func _commit_import() -> void:
	if not import_prepared.get("ok", false): return
	var result = controller.apply([import_prepared.command], "FBX Import · " + import_name.text, "user", import_revision)
	if result.get("ok", false):
		if not import_replace: clip_id = import_prepared.clip.id
		key_id = ""
		_refresh()

func _show_result(title: String, result: Dictionary) -> void:
	var dialog = AcceptDialog.new()
	dialog.title = title
	var box = _column(dialog, 620)
	var ok = result.get("ok", false)
	var heading = _label("완료  /  " + title if ok else "확인 필요  /  " + title, box, 21)
	heading.modulate = Color("a8cfb1") if ok else Color("e5ad8f")
	var receipt = result.get("receipt", {})
	var path = str(result.get("path", receipt.get("filename", "")))
	if not path.is_empty():
		var path_label = RichTextLabel.new()
		path_label.custom_minimum_size = Vector2(620, 46)
		path_label.fit_content = false
		path_label.text = path
		path_label.tooltip_text = path
		box.add_child(path_label)
	if receipt.has("bytes"):
		_label("%.1f KB  ·  %s" % [float(receipt.bytes) / 1024.0, receipt.get("kind", receipt.get("profile", "artifact"))], box)
	if receipt.has("sha256"):
		_label("SHA-256  " + str(receipt.sha256).left(24) + "…", box, 11)
	if not ok:
		var message = str(result.get("error", {}).get("message", result.get("error", "요청을 완료할 수 없습니다."))) if result.get("error") is Dictionary else str(result.get("error", "요청을 완료할 수 없습니다."))
		var label = RichTextLabel.new()
		label.custom_minimum_size = Vector2(620, 48)
		label.fit_content = false
		label.text = message
		box.add_child(label)
	_label("DETAILS / 검증·출력 기록", box, 11)
	var details = TextEdit.new()
	details.editable = false
	details.custom_minimum_size = Vector2(620, 260)
	var result_text = JSON.stringify(result, "  ")
	details.text = result_text.left(49152)
	if result_text.length() > 49152: details.text += "\n… 표시 길이를 줄였습니다. 실제 출력 파일과 기록은 전체 데이터를 유지합니다."
	box.add_child(details)
	add_child(dialog)
	dialog.popup_centered(Vector2i(680, 520))
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)

func _scan_files() -> void:
	if Engine.is_editor_hint(): EditorInterface.get_resource_filesystem().scan()

func _process(delta: float) -> void:
	if not built or (not docked_mode and not is_visible_in_tree()): return
	if network_playing and (docked_mode or (is_instance_valid(tabs) and tabs.current_tab == 1)):
		if runtime_mode:
			_step_runtime_preview(delta)
		else:
			network_seconds = fmod(network_seconds + delta, network_time.max_value)
			network_time.set_value_no_signal(network_seconds)
			_refresh_network_pose()
	if replay_button: replay_button.text = "Pause" if replaying else "Replay"
	if playing and not _clip().is_empty():
		var c = _clip()
		frame += delta * c.fps
		if frame > c.rangeEnd:
			frame = c.rangeStart if c.loop else c.rangeEnd
			if not c.loop: playing = false
		_refresh_pose()
		timeline.set_frame(frame)
		scrub.set_value_no_signal(frame)
		play_button.text = "Pause" if playing else "Play"
	if replaying:
		replay_clock += delta
		if replay_clock > replay_speed:
			replay_clock = 0
			var index = replay_ids.find(controller.journal.selected_id())
			if index + 1 < replay_ids.size(): controller.review(str(replay_ids[index + 1]))
			else: replaying = false

func _shortcut_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not event is InputEventKey or not event.pressed: return
	if event.ctrl_pressed and event.keycode == KEY_Z:
		if event.shift_pressed: controller.redo()
		else: controller.undo()
		get_viewport().set_input_as_handled()

func _save_current() -> void:
	if controller.saved_path.is_empty(): _choose_file("save")
	else: controller.save_session(controller.saved_path)

func _refresh_asset_list() -> void:
	if not asset_list: return
	asset_list.clear()
	var clips = _doc().get("animationLibrary", {}).get("clips", {})
	var query = asset_search.text.strip_edges().to_lower() if asset_search else ""
	for id in clips:
		var clip = clips[id]
		if not query.is_empty() and not str(clip.name).to_lower().contains(query) and not str(id).to_lower().contains(query): continue
		asset_list.add_item("%s  ·  %df" % [clip.name, clip.durationFrames])
		var index = asset_list.item_count - 1
		asset_list.set_item_tooltip(index, "%s\n%d FPS · %d channels\n%s" % [clip.name, clip.fps, clip.tracks.size(), id])
		asset_list.set_item_metadata(index, id)
		if id == clip_id: asset_list.select(index)
	asset_count.text = "%d/%d" % [asset_list.item_count, clips.size()]

func _bind_selected_asset() -> void:
	if fields.bind_node.selected < 0: return
	var target = str(fields.bind_node.get_item_metadata(fields.bind_node.selected))
	_apply([{ "op":"set_node", "node_id":target, "values":{"clip_asset_id":clip_id}}], "클립 Network 연결")

func _parent_document() -> Dictionary:
	return controller.journal.parent_snapshot_ref()

func _compact_value(value) -> String:
	if value == null: return "—"
	if value is float: return "%.4f" % value
	if value is Dictionary: return str(value.get("name", value.get("id", "{%d fields}" % value.size())))
	if value is Array:
		if value.size() >= 5: return "[%d items]" % value.size()
		var components: Array[String] = []
		for component in value:
			components.append("%.3f" % component if component is float else str(component))
		return ("[" + ", ".join(components) + "]").left(80)
	return str(value).left(80)

func _review_step(direction: int) -> void:
	replaying = false
	var index = replay_ids.find(controller.journal.selected_id())
	var next = clampi(index + direction, 0, maxi(0, replay_ids.size() - 1))
	if not replay_ids.is_empty(): controller.review(str(replay_ids[next]))

func _get_cached_prepared_graph(doc: Dictionary, cache_key: String):
	if _graph_program_cache.has(cache_key):
		return _graph_program_cache[cache_key]
	if _graph_program_cache.size() >= 32:
		_graph_program_cache.clear()
	var prepared = Graph.prepare(doc, "", false, true)
	_graph_program_cache[cache_key] = prepared
	return prepared

func _refresh_review_pose() -> void:
	if not built or _clip().is_empty(): return
	if not docked_mode and not is_instance_valid(review_preview): return
	var sel_id: String = str(controller.journal.selected_id())
	var entry = controller.journal.entry(sel_id)
	var graph_change = false
	for command in entry.get("arguments", {}).get("commands", []):
		if command.get("op", "") in ["set_parameters", "set_node", "connect_nodes", "disconnect_nodes", "asset_bind_network"]: graph_change = true
	var t_sec := frame / float(_clip().fps)
	var current: Dictionary
	if graph_change:
		if graph_program != null:
			current = graph_program.evaluate(t_sec, {}, true)
		else:
			var p_cur = _get_cached_prepared_graph(_doc(), "%d/%s" % [controller.journal.get_instance_id(), sel_id])
			current = p_cur.program.evaluate(t_sec, {}, true) if p_cur.get("ok", false) and p_cur.get("program") != null else {}
	else:
		current = Model.sample_pose(_doc(), clip_id, frame)
	if not current.get("ok", false): current = Model.sample_pose(_doc(), clip_id, frame)
	if not current.get("ok", false): return
	var before = _parent_document()
	var ghost = {}
	if before.get("animationLibrary", {}).get("clips", {}).has(clip_id):
		var old: Dictionary
		if graph_change:
			var parent_id := str(entry.get("parentId", ""))
			var p_old = _get_cached_prepared_graph(before, "%d/%s" % [controller.journal.get_instance_id(), parent_id])
			old = p_old.program.evaluate(t_sec, {}, true) if p_old.get("ok", false) and p_old.get("program") != null else {}
		else:
			old = Model.sample_pose(before, clip_id, frame)
		if old.get("ok", false) and Model.same_skeleton(old.skeleton, current.skeleton): ghost = old.world
	var hud_meta := {"clip_name":"Graph Output" if graph_change else _clip().name,"frame":frame,"fps":_clip().fps,"mode":"COMPARE","comparison_label":"Parent snapshot" if not ghost.is_empty() else "Baseline"}
	if is_instance_valid(review_preview):
		review_preview.show_pose(current.skeleton, current.world, bone_id, ghost)
		if review_preview.has_method("set_hud_metadata"):
			review_preview.set_hud_metadata(hud_meta)
	if docked_mode and preview_source == "review" and is_instance_valid(external_preview_sink):
		external_preview_sink.show_pose(current.skeleton, current.world, bone_id, ghost)
		if external_preview_sink.has_method("set_ik_markers"):
			external_preview_sink.set_ik_markers(current.get("ik", {}))
		if external_preview_sink.has_method("set_hud_metadata"):
			external_preview_sink.set_hud_metadata(hud_meta)

func _refresh_node_inspector() -> void:
	if not node_inspector: return
	node_draft_active = false
	node_draft_program = null
	_clear(node_inspector)
	node_fields.clear()
	var node = Model.entity(_doc().nodes, selected_node_id)
	if node.is_empty():
		_label("노드를 선택해 설정을 편집하세요.", node_inspector, 12)
		return
	_label(str(node.type).to_upper() + "  /  " + str(node.id), node_inspector, 11)
	node_fields.label = LineEdit.new()
	node_fields.label.text = node.label
	node_inspector.add_child(node_fields.label)
	node_fields.enabled = CheckBox.new()
	node_fields.enabled.text = "Enabled"
	node_fields.enabled.button_pressed = node.get("enabled", true)
	node_inspector.add_child(node_fields.enabled)
	if node.type in ["clip", "layer"]:
		_label("Animation Asset", node_inspector, 11)
		node_fields.asset = OptionButton.new()
		node_fields.asset.clip_text = true
		node_fields.asset.add_item("— 선택 —")
		node_fields.asset.set_item_metadata(0, "")
		for id in _doc().animationLibrary.clips:
			node_fields.asset.add_item(_doc().animationLibrary.clips[id].name)
			node_fields.asset.set_item_metadata(node_fields.asset.item_count - 1, id)
			if id == node.get("clipAssetId", ""): node_fields.asset.select(node_fields.asset.item_count - 1)
		node_inspector.add_child(node_fields.asset)
		var timing = _row(node_inspector)
		node_fields.speed = _spin(_column(timing), "Speed ×", node.get("playbackSpeed", 1), 0, 4, 0.1)
		node_fields.phase = _spin(_column(timing), "Phase", node.get("phaseOffset", 0), 0, 1, 0.01)
		node_fields.loop = CheckBox.new()
		node_fields.loop.text = "Loop"
		node_fields.loop.button_pressed = node.get("loop", true)
		node_inspector.add_child(node_fields.loop)
	if node.type == "param":
		node_fields.parameter = _option(node_inspector, "Parameter", ["speed", "turn", "blend"], node.get("parameterName", "speed"))
	if node.type == "blend":
		var positions = node.get("blendPositions", [0.0, 2.2, 6.0])
		var row = _row(node_inspector)
		for i in 3: node_fields["position_" + str(i)] = _spin(_column(row), ["Input A", "Input B", "Input C"][i], positions[i], 0, 6, 0.1)
	if node.type in ["layer", "blend2", "ik"]:
		node_fields.weight = _spin(node_inspector, "Weight", node.get("weight", 0.5), 0, 1, 0.01)
	if node.type == "layer":
		_label("본 마스크 · 하위 본 포함", node_inspector, 11)
		node_fields.mask = LineEdit.new()
		node_fields.mask.placeholder_text = "본 ID, 본 ID, …"
		node_fields.mask.text = ", ".join(node.get("maskBones", []))
		node_fields.mask.tooltip_text = "쉼표로 구분한 본 ID. 비워 두면 전체 본을 혼합합니다."
		node_inspector.add_child(node_fields.mask)
	if node.type == "ik":
		_build_ik_fields(node)
	var actions = HFlowContainer.new()
	node_inspector.add_child(actions)
	_button("미리보기", actions, _preview_node_settings).disabled = controller.journal.review_id != ""
	_button("노드 설정 적용", actions, _apply_node_settings).disabled = controller.journal.review_id != ""
	_button("삭제", actions, func(): _apply([{ "op":"remove_node", "node_id":selected_node_id}], "노드 삭제")).disabled = controller.journal.review_id != ""
	for control in node_fields.values():
		if control is SpinBox:
			control.value_changed.connect(func(_v): _invalidate_node_draft())
		elif control is LineEdit:
			control.text_changed.connect(func(_v): _invalidate_node_draft())
		elif control is OptionButton:
			control.item_selected.connect(func(_v): _invalidate_node_draft())
		elif control is CheckBox:
			control.toggled.connect(func(_v): _invalidate_node_draft())

func _node_setting_values() -> Dictionary:
	var node = Model.entity(_doc().nodes, selected_node_id)
	if node.is_empty(): return {}
	var values = {"label":node_fields.label.text, "enabled":node_fields.enabled.button_pressed}
	if node_fields.has("asset"):
		var asset = str(node_fields.asset.get_item_metadata(node_fields.asset.selected))
		if asset != "": values["clip_asset_id"] = asset
		values["playback_speed"] = node_fields.speed.value
		values["phase_offset"] = node_fields.phase.value
		values["loop"] = node_fields.loop.button_pressed
	if node_fields.has("parameter"): values["parameter_name"] = node_fields.parameter.get_item_text(node_fields.parameter.selected)
	if node_fields.has("position_0"):
		values["blend_positions"] = [node_fields.position_0.value, node_fields.position_1.value, node_fields.position_2.value]
	if node_fields.has("weight"): values["weight"] = node_fields.weight.value
	if node_fields.has("mask"):
		values["mask_bones"] = []
		for text in node_fields.mask.text.split(","):
			if not text.strip_edges().is_empty(): values.mask_bones.append(text.strip_edges())
	if node_fields.has("ik_root_bone"):
		var chain = {}
		var configured = false
		for field in ["ik_root_bone", "ik_mid_bone", "ik_tip_bone"]:
			chain[field] = str(node_fields[field].get_item_metadata(node_fields[field].selected))
			configured = configured or chain[field] != ""
		if configured:
			values.merge(chain)
			for field in ["ik_target", "ik_pole"]:
				values[field] = []
				for component in ["x", "y", "z"]:
					values[field].append(node_fields[field + "_" + component].value)
	return values

func _apply_node_settings() -> void:
	var node = Model.entity(_doc().nodes, selected_node_id)
	if node.is_empty(): return
	_apply([{ "op":"set_node", "node_id":selected_node_id, "values":_node_setting_values()}], "노드 설정 · " + str(node.label))

func _preview_node_settings() -> void:
	var result = Model.preview_commands(_doc(), [{"op":"set_node", "node_id":selected_node_id, "values":_node_setting_values()}])
	if not result.get("ok", false):
		_notice(str(result.get("error", {}).get("message", "노드 설정을 확인하세요.")))
		return
	var prepared = Graph.prepare(result.document)
	if not prepared.get("ok", false):
		_show_result("노드 설정 미리보기", prepared)
		return
	node_draft_program = prepared.program
	node_draft_active = true
	if docked_mode:
		set_preview_source("network")
	_refresh_network_pose()
	_notice("설정 미리보기 · 적용하면 작업 기록과 Undo에 반영됩니다.")

func _invalidate_node_draft() -> void:
	if filling_ik_fields or not node_draft_active: return
	node_draft_active = false
	node_draft_program = null
	_refresh_network_pose()

func _refresh_network_pose() -> void:
	if not built: return
	if not docked_mode and not is_instance_valid(network_preview): return
	var program = node_draft_program if node_draft_active else graph_program
	graph_last_result = program.evaluate(network_seconds, {"speed":network_speed.value}, true) if program != null else graph_prepare_error.duplicate(true)
	var ok = graph_last_result.get("ok", false)
	if is_instance_valid(network_preview):
		network_preview.visible = ok
	if is_instance_valid(network_empty):
		network_empty.visible = not ok
	var messages: Array[String] = []
	for diagnostic in graph_last_result.get("diagnostics", []):
		messages.append("%s · %s" % [diagnostic.get("node_id", ""), diagnostic.get("message", "")])
	if ok:
		network_bake_frames.max_value = mini(900, int(floor(100000.0 / (graph_last_result.skeleton.bones.size() * 9))) - 1)
		var hud_meta := {"clip_name":"Final Pose", "frame":network_seconds * 30, "fps":30,"mode":"GRAPH"}
		if is_instance_valid(network_preview):
			network_preview.show_pose(graph_last_result.skeleton, graph_last_result.world)
			network_preview.set_ik_markers(graph_last_result.get("ik", {}))
			if network_preview.has_method("set_hud_metadata"):
				network_preview.set_hud_metadata(hud_meta)
		if docked_mode and preview_source == "network" and is_instance_valid(external_preview_sink):
			external_preview_sink.show_pose(graph_last_result.skeleton, graph_last_result.world)
			if external_preview_sink.has_method("set_ik_markers"):
				external_preview_sink.set_ik_markers(graph_last_result.get("ik", {}))
			if external_preview_sink.has_method("set_hud_metadata"):
				external_preview_sink.set_hud_metadata(hud_meta)
		_refresh_weights(graph_last_result.get("weights", {}))
		graph_info.text = ("READY  ·  %d bones  ·  30 FPS preview" % graph_last_result.skeleton.bones.size()) if messages.is_empty() else "WARNING  ·  " + " / ".join(messages)
		graph_info.modulate = Color("a4cbb0") if messages.is_empty() else Color("dfbe80")
	else:
		if is_instance_valid(network_preview):
			network_preview.set_ik_markers({})
		if docked_mode and preview_source == "network" and is_instance_valid(external_preview_sink) and external_preview_sink.has_method("set_ik_markers"):
			external_preview_sink.set_ik_markers({})
		_refresh_weights({})
		graph_info.text = "ERROR  ·  " + " / ".join(messages)
		graph_info.modulate = Color("e8a491")
		if is_instance_valid(network_empty):
			network_empty.text = "출력 포즈를 계산할 수 없습니다.\n연결과 에셋 바인딩을 확인하세요."
	if node_draft_active:
		graph_info.text = "미적용 설정  ·  " + graph_info.text
		graph_info.modulate = Color("e0be80")
	network_bake_button.disabled = node_draft_active or not ok or controller.journal.review_id != ""
	network_scene_button.disabled = node_draft_active or not ok
	graph_playback_text.text = "%.2fs · %s" % [network_seconds, "Draft" if node_draft_active else "Preview"]
	graph_info.tooltip_text = "\n".join(messages)

func _graph_bake_options() -> Dictionary:
	var used_names: Array = []
	for clip in _doc().animationLibrary.clips.values(): used_names.append(str(clip.name))
	var bake_name := "Network_Bake"
	var suffix := 2
	while bake_name in used_names:
		bake_name = "Network_Bake_%02d" % suffix
		suffix += 1
	return {"fps":30, "duration_frames":int(network_bake_frames.value), "clip_id":"clip:graph_" + str(Time.get_ticks_usec()), "name":bake_name, "parameters":{"speed":network_speed.value}, "output_id":graph_last_result.get("output_id", ""), "loop":false}

func _bake_network() -> void:
	network_playing = false
	var result = controller.bake_graph(_graph_bake_options())
	if result.get("ok", false):
		clip_id = result.clip_id
		frame = 0
		key_id = ""
		asset_search.clear()
		if is_instance_valid(tabs):
			tabs.current_tab = 0
		if docked_mode:
			set_preview_source("clip")
			dock_focus_requested.emit("timeline")
		_refresh()
		_notice("그래프를 새 클립으로 Bake했습니다. 키 수정과 FBX 출력이 가능합니다.")
	else: _show_result("Graph Bake", result)

func _parse_command_array(text: String):
	var parser = JSON.new()
	return parser.data if parser.parse(text) == OK else null

func _save_review_commands(path: String) -> Dictionary:
	var file = FileAccess.open(path, FileAccess.WRITE)
	if not file: return {"ok":false,"error":{"code":"FILE_WRITE","message":"명령 JSON 파일을 저장할 수 없습니다."}}
	file.store_string(JSON.stringify(full_review_commands, "\t", true, true))
	file.flush()
	var error = file.get_error()
	file.close()
	if error != OK: return {"ok":false,"error":{"code":"FILE_WRITE","message":"명령 JSON 저장 중 오류가 발생했습니다."}}
	return {"ok":true,"path":path,"commands":full_review_commands.size(),"sourceCommitId":controller.journal.selected_id()}

func _selection_changed(selection: Array) -> void:
	batch_selection = selection.duplicate(true)
	_update_batch_tools()

func _update_batch_tools() -> void:
	if not is_instance_valid(key_selection_label): return
	var count = batch_selection.size()
	key_selection_label.text = "TIMELINE  ·  %d개 키 선택" % count if count > 0 else "TIMELINE  ·  Ctrl / Shift로 여러 키 선택"
	var writable = controller.journal.review_id == "" and not controller.busy
	for name in batch_buttons:
		batch_buttons[name].disabled = (key_clipboard.is_empty() if name == "paste" else count == 0) or (not writable and name != "copy")
	batch_buttons.paste.tooltip_text = "현재 %df에 상대 프레임 간격을 유지해 붙여넣습니다. 기존 키와 충돌하면 적용하지 않습니다." % roundi(frame)

func _copy_keys() -> Dictionary:
	var result = KeyBatch.capture(_clip(), timeline.get_selected_keys())
	if result.get("ok", false):
		key_clipboard = result.clipboard.duplicate(true)
		_update_batch_tools()
		_notice("%d개 키를 복사했습니다. 다른 클립에서도 같은 본·채널에 붙여넣을 수 있습니다." % key_clipboard["keys"].size())
	else:
		_notice(str(result.get("error", {}).get("message", "복사할 키를 선택하세요.")))
	return result

func _paste_keys() -> Dictionary:
	var prepared = KeyBatch.paste(_clip(), key_clipboard, roundi(frame))
	if not prepared.get("ok", false):
		_notice(str(prepared.get("error", {}).get("message", "키 붙여넣기에 실패했습니다.")))
		return prepared
	var result = _apply([{"op":"asset_paste_keys", "clip_id":clip_id, "clipboard":key_clipboard, "frame":roundi(frame)}], "키 묶음 붙여넣기")
	if result.get("ok", false): _restore_batch_selection(prepared.selection)
	return result

func _transform_keys(mode: String, offset: int = 0, value_offset: float = 0.0, interpolation: String = "linear") -> Dictionary:
	var selected = batch_selection.duplicate(true)
	var command = {"op":"asset_transform_keys", "clip_id":clip_id, "selection":selected, "mode":mode, "frame_offset":offset, "value_offset":value_offset}
	if mode == "interpolation": command["interpolation"] = interpolation
	var prepared = KeyBatch.transform(_clip(), command)
	if not prepared.get("ok", false):
		_notice(str(prepared.get("error", {}).get("message", "선택 키를 편집할 수 없습니다.")))
		return prepared
	var labels = {"move":"키 묶음 이동", "duplicate":"키 묶음 복제", "delete":"키 묶음 삭제", "interpolation":"선택 키 보간 변경"}
	var result = _apply([command], "%s · %d keys" % [labels.get(mode, mode), selected.size()])
	if result.get("ok", false): _restore_batch_selection(prepared.selection)
	return result

func _restore_batch_selection(selection: Array) -> void:
	if not selection.is_empty():
		var item = selection[0]
		var track = _clip().tracks.get(item.track_id, {})
		if not track.is_empty():
			bone_id = track.boneId
			property_name = track.property
			axis = track.axis
			key_id = item.key_id
			var key = Model.entity(track["keys"], key_id)
			frame = key.get("frame", frame)
	else:
		key_id = ""
	_refresh_timeline()
	timeline.set_selected_keys(selection)
	_selection_changed(timeline.get_selected_keys())
	_refresh_inspector()
	_refresh_pose()

func _prepare_current_graph(view: Dictionary) -> void:
	var identity = "%d/%s/%d" % [controller.journal.get_instance_id(), view.selected_id, controller.journal.revision]
	if identity == graph_program_key: return
	graph_program_key = identity
	var commit_key := "%d/%s" % [controller.journal.get_instance_id(), view.selected_id]
	var prepared = _get_cached_prepared_graph(view.document, commit_key)
	graph_program = prepared.get("program")
	graph_prepare_error = {"ok":false, "diagnostics":prepared.get("diagnostics", []), "error":prepared.get("error", {})}

func _refresh_weights(weights: Dictionary) -> void:
	if not is_instance_valid(network_weights): return
	var selected = weights.get(selected_node_id, {})
	if selected.is_empty() and not weights.is_empty(): selected = weights[weights.keys()[0]]
	if selected.keys() != network_weight_widgets.keys():
		_clear(network_weights)
		network_weight_widgets.clear()
		for name in selected:
			var column = _column(network_weights)
			column.size_flags_horizontal = SIZE_EXPAND_FILL
			var label = _label("", column, 11)
			var bar = ProgressBar.new()
			bar.max_value = 1.0
			bar.show_percentage = false
			bar.custom_minimum_size.y = 7
			bar.add_theme_stylebox_override("background", _style("10222b", "29424a", 0, 3))
			bar.add_theme_stylebox_override("fill", _style("91bca1", "91bca1", 0, 3))
			column.add_child(bar)
			network_weight_widgets[name] = {"label":label, "bar":bar}
	for name in selected:
		network_weight_widgets[name].label.text = "%s  %.0f%%" % [str(name).to_upper(), float(selected[name]) * 100.0]
		network_weight_widgets[name].bar.value = float(selected[name])
	network_weights.visible = not selected.is_empty()

func _ik_skeleton() -> Dictionary:
	if graph_last_result.get("ok", false): return graph_last_result.skeleton
	return _doc().animationLibrary.skeletons.get(_clip().get("skeletonId", ""), {})

func _build_ik_fields(node: Dictionary) -> void:
	var skeleton = _ik_skeleton()
	var help = _label("TWO-BONE IK · skeleton space / m\nTip을 선택한 뒤 체인을 채웁니다. Target은 도착점, Pole은 굽힘 방향입니다.", node_inspector, 11)
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.modulate = Color("9bbab1")
	for pair in [["ik_root_bone", "ikRootBone", "Root"], ["ik_mid_bone", "ikMidBone", "Mid"], ["ik_tip_bone", "ikTipBone", "Tip"]]:
		_label(pair[2] + " bone", node_inspector, 11)
		var picker = OptionButton.new()
		picker.clip_text = true
		picker.add_item("— 본 선택 —")
		picker.set_item_metadata(0, "")
		for bone in skeleton.get("bones", []):
			picker.add_item(str(bone.name))
			picker.set_item_metadata(picker.item_count - 1, bone.id)
			if bone.id == node.get(pair[1], ""): picker.select(picker.item_count - 1)
		node_inspector.add_child(picker)
		node_fields[pair[0]] = picker
	_button("Tip에서 체인·목표 채우기", node_inspector, _fill_ik_from_tip)
	for pair in [["ik_target", "ikTarget", "TARGET / 도착점"], ["ik_pole", "ikPole", "POLE / 굽힘 방향"]]:
		_label(pair[2], node_inspector, 11)
		var values = node.get(pair[1], [0.0, 0.0, 0.0])
		var row = _row(node_inspector)
		for index in 3:
			var component = "xyz"[index]
			var spin = _spin(_column(row), component.to_upper(), values[index], -100, 100, 0.01)
			spin.custom_minimum_size.x = 68
			node_fields[pair[0] + "_" + component] = spin

func _fill_ik_from_tip() -> void:
	var picker: OptionButton = node_fields.ik_tip_bone
	var tip_id = str(picker.get_item_metadata(picker.selected))
	var skeleton = _ik_skeleton()
	var tip = Model.entity(skeleton.get("bones", []), tip_id)
	var mid = Model.entity(skeleton.get("bones", []), str(tip.get("parentId", "")))
	var root_bone = Model.entity(skeleton.get("bones", []), str(mid.get("parentId", "")))
	if tip.is_empty() or mid.is_empty() or root_bone.is_empty():
		_notice("두 개의 부모 본이 있는 Tip을 선택하세요.")
		return
	var world = graph_last_result.get("world", {})
	if not world.has(tip_id) or not world.has(root_bone.id):
		_notice("현재 그래프의 스켈레톤에서 Tip 포즈를 찾을 수 없습니다.")
		return
	filling_ik_fields = true
	for pair in [["ik_root_bone", root_bone.id], ["ik_mid_bone", mid.id]]:
		var target_picker: OptionButton = node_fields[pair[0]]
		for index in target_picker.item_count:
			if target_picker.get_item_metadata(index) == pair[1]: target_picker.select(index)
	var root_point: Vector3 = world[root_bone.id].origin
	var tip_point: Vector3 = world[tip_id].origin
	var mid_point: Vector3 = world[mid.id].origin
	var direction = (tip_point - root_point).normalized()
	var bend = mid_point - root_point - direction * (mid_point - root_point).dot(direction)
	if bend.length_squared() < 0.000001:
		bend = Vector3.FORWARD - direction * Vector3.FORWARD.dot(direction)
		if bend.length_squared() < 0.000001: bend = Vector3.RIGHT - direction * direction.x
	var pole = root_point + direction * root_point.distance_to(tip_point) * 0.5 + bend.normalized() * 0.65
	for index in 3:
		node_fields["ik_target_" + "xyz"[index]].set_value_no_signal(tip_point[index])
		node_fields["ik_pole_" + "xyz"[index]].set_value_no_signal(pole[index])
	node_fields.enabled.set_pressed_no_signal(true)
	node_fields.weight.set_value_no_signal(1.0)
	filling_ik_fields = false
	_invalidate_node_draft()
	_notice("체인과 현재 목표를 채웠습니다. Target을 조절하고 미리보기 → 적용하세요.")


func _ensure_motion_runtime(force_recompile: bool = false) -> bool:
	if motion_runtime == null:
		motion_runtime = MotionRuntime.new()
		force_recompile = true
	if force_recompile or not motion_runtime.is_compiled():
		var compiled = motion_runtime.compile_document(_doc(), {"skip_validation": true})
		if not compiled.get("ok", false):
			if runtime_status_label:
				runtime_status_label.text = "Runtime 컴파일 실패 · " + str(compiled.get("error", {}).get("message", ""))
			return false
		runtime_last_step = compiled.get("first_step", {})
	return true


func _toggle_runtime_mode() -> void:
	runtime_mode = not runtime_mode
	if runtime_mode_button:
		runtime_mode_button.text = "Runtime: ON (PoseGraph)" if runtime_mode else "Runtime: OFF"
	if runtime_mode:
		if _ensure_motion_runtime(true):
			_display_runtime_step(runtime_last_step)
			_notice("Animation Runtime 활성화 · PoseGraph 관성 전환·마스크 슬롯·Rewind 구동 중")
		else:
			runtime_mode = false
			if runtime_mode_button:
				runtime_mode_button.text = "Runtime: OFF"
	else:
		if runtime_status_label:
			runtime_status_label.text = "Runtime 대기 · Graph 평가 모드"
		_refresh_network_pose()


func _trigger_runtime_state(state_id: String) -> void:
	if not runtime_mode:
		_toggle_runtime_mode()
	if not runtime_mode or not _ensure_motion_runtime(false):
		return
	var tr = motion_runtime.transition_to(state_id)
	if tr.get("ok", false):
		_step_runtime_preview(1.0 / 60.0)
		_notice("관성 전환 · %s → %s (%.2fs)" % [str(tr.get("from", "")), str(tr.get("to", state_id)), float(tr.get("duration", 0.2))])
	else:
		_notice(str(tr.get("error", {}).get("message", "상태 전환 실패")))


func _toggle_runtime_layer() -> void:
	if not runtime_mode:
		_toggle_runtime_mode()
	if not runtime_mode or not _ensure_motion_runtime(false):
		return
	if motion_runtime.pose_graph != null and motion_runtime.pose_graph.is_slot_active():
		motion_runtime.cancel_layer(0.1)
		if runtime_layer_button:
			runtime_layer_button.text = "Layer Slot"
	else:
		var r = motion_runtime.play_layer()
		if r.get("ok", false) and runtime_layer_button:
			runtime_layer_button.text = "Layer: ON"
	_step_runtime_preview(1.0 / 60.0)


func _step_runtime_preview(delta: float) -> void:
	if not _ensure_motion_runtime(false):
		return
	runtime_last_step = motion_runtime.step(delta, {"speed": network_speed.value}, true)
	_display_runtime_step(runtime_last_step)


func _display_runtime_step(step_res: Dictionary) -> void:
	if not built or not step_res.get("ok", false):
		return
	if not docked_mode and not is_instance_valid(network_preview):
		return
	var hud_meta := {"clip_name": "RT:" + str(step_res.get("state", "")), "frame": float(step_res.get("event_frame", 0)), "fps": 30, "mode": "RUNTIME"}
	if is_instance_valid(network_preview):
		network_preview.visible = true
		if is_instance_valid(network_empty):
			network_empty.visible = false
		network_preview.show_pose(step_res.skeleton, step_res.world)
		network_preview.set_ik_markers(step_res.get("ik", {}))
		if network_preview.has_method("set_hud_metadata"):
			network_preview.set_hud_metadata(hud_meta)
	if docked_mode and preview_source == "network" and is_instance_valid(external_preview_sink):
		external_preview_sink.show_pose(step_res.skeleton, step_res.world)
		if external_preview_sink.has_method("set_ik_markers"):
			external_preview_sink.set_ik_markers(step_res.get("ik", {}))
		if external_preview_sink.has_method("set_hud_metadata"):
			external_preview_sink.set_hud_metadata(hud_meta)
	var rw_count: int = int(step_res.get("rewind_frames", 0))
	if runtime_rewind_slider:
		runtime_rewind_slider.editable = rw_count > 1
		runtime_rewind_slider.max_value = maxi(0, rw_count - 1)
		runtime_rewind_slider.set_value_no_signal(maxi(0, rw_count - 1))
	if runtime_rewind_label:
		runtime_rewind_label.text = "Rewind %df" % rw_count
	if runtime_status_label:
		var ev_ids: Array = step_res.get("events", {}).get("active_ids", [])
		var pd: Dictionary = step_res.get("physics_drive", {})
		runtime_status_label.text = "RT %s%s · clips=%d · slot=%s(%.2f) · ev[%df]=%s · PD=%.1f°/%.1fNm" % [
			str(step_res.get("state", "")),
			" (Inertial %.0f%%)" % (float(step_res.get("inertial_progress", 1.0)) * 100.0) if bool(step_res.get("inertial_active", false)) else "",
			int(step_res.get("total_clips_evaluated", 1)),
			str(step_res.get("slot_name", "-")),
			float(step_res.get("slot_weight", 0.0)),
			int(step_res.get("event_frame", 0)),
			",".join(ev_ids) if not ev_ids.is_empty() else "-",
			float(pd.get("angle_deg", 0.0)),
			float(pd.get("torque", 0.0)),
		]
	graph_playback_text.text = "%.2fs · Runtime" % float(step_res.get("runtime_time", 0.0))


func _on_runtime_rewind_scrub(value: float) -> void:
	if motion_runtime == null or not motion_runtime.is_compiled():
		return
	network_playing = false
	if network_play_button:
		network_play_button.text = "Play Graph"
	var rw = motion_runtime.rewind_to_frame(int(value))
	if rw.get("ok", false):
		if is_instance_valid(network_preview):
			network_preview.show_pose(rw.skeleton, rw.world)
		if docked_mode and is_instance_valid(external_preview_sink):
			external_preview_sink.show_pose(rw.skeleton, rw.world)
		var meta: Dictionary = rw.get("meta", {})
		if runtime_status_label:
			runtime_status_label.text = "REWIND #%d · state=%s · ev=%df · PD=%.1f°" % [int(value), str(meta.get("state", "")), int(meta.get("event_frame", 0)), float(meta.get("physics_angle_deg", 0.0))]


func _run_runtime_crowd_benchmark() -> void:
	if not _ensure_motion_runtime(true):
		return
	var res = motion_runtime.run_crowd_benchmark("", 200, 10, true)
	_show_result("16-bit Quantized Crowd Benchmark (200 agents)", res)


func _run_runtime_physics_probe() -> void:
	if not _ensure_motion_runtime(false):
		return
	motion_runtime.update_physics_settings(_doc().get("physics", {}))
	motion_runtime.apply_physics_impulse(3.5)
	var peak_deg := 0.0
	var final_step := {}
	for _i in 60:
		final_step = motion_runtime.step(1.0 / 60.0, {}, false)
		peak_deg = maxf(peak_deg, absf(float(final_step.get("physics_drive", {}).get("angle_deg", 0.0))))
	runtime_last_step = final_step
	var pd: Dictionary = final_step.get("physics_drive", {})
	if events_runtime_label:
		events_runtime_label.text = "충격 응답 완료 · Peak=%.2f° (Limit=%.0f°) → 1.0s 후 %.2f° · Torque=%.2f N·m (kp=%.1f, kd=%.1f)" % [
			peak_deg, float(pd.get("limit_deg", 45.0)), float(pd.get("angle_deg", 0.0)),
			float(pd.get("torque", 0.0)), float(pd.get("kp", 0.0)), float(pd.get("kd", 0.0))
		]


func _exit_tree() -> void:
	if motion_runtime != null:
		motion_runtime.dispose()
		motion_runtime = null


func load_hero_demo_replay(auto_play: bool = true) -> Dictionary:
	var builder = load("res://samples/hero/hero_demo_builder.gd")
	if builder == null:
		_notice("Hero 데모 빌더를 찾을 수 없습니다.")
		return {"ok": false, "error": {"code": "HERO_BUILDER_MISSING", "message": "hero_demo_builder.gd를 찾을 수 없습니다."}}
	var built_res: Dictionary = builder.build_hero_authoring_session(false, true)
	if not built_res.get("ok", false):
		_show_result("Hero 데모 로드 실패", built_res)
		return built_res
	_suppress_refresh = true
	var loaded: Dictionary = controller.load_session_data(built_res.session, "Hero 85본 데모 · 제작과정", true, false)
	if not loaded.get("ok", false):
		_suppress_refresh = false
		_show_result("Hero 세션 로드 실패", loaded)
		return loaded
	playing = false
	network_playing = false
	var loaded_doc: Dictionary = controller.journal.active_document_ref()
	clip_id = "clip:hero_walk" if loaded_doc.get("animationLibrary", {}).get("clips", {}).has("clip:hero_walk") else "clip:hero_idle"
	bone_id = "LeftLegFoot"
	frame = 0.0
	if is_instance_valid(tabs):
		tabs.current_tab = 3
	if docked_mode:
		preview_source = "review"
		preview_source_changed.emit("review")
		if is_instance_valid(review_agent_tabs):
			review_agent_tabs.current_tab = 0
		dock_focus_requested.emit("review_agent")
	controller.review("c000")
	replaying = auto_play
	replay_clock = 0.0
	_suppress_refresh = false
	_refresh()
	_notice("Hero 85본 데모 · 9단계 제작과정 다시 보기 시작 (c000→c008 · Live로 최종본 편집/Runtime 구동)")
	return {
		"ok": true,
		"commits": built_res.commit_count,
		"bones": built_res.bone_count,
		"clips": built_res.clip_count,
		"total_keys": built_res.total_keys,
	}


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and motion_runtime != null:
		motion_runtime.dispose()
		motion_runtime = null
