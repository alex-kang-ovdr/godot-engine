@tool
extends Control

const Builder = preload("map_builder.gd")
const History = preload("map_history.gd")
const RigImport = preload("rig_import.gd")
const HatShortcuts = preload("hat_shortcuts.gd")
const HatViewportCamera = preload("hat_viewport_camera.gd")
const HatTimelinePanel = preload("hat_timeline_panel.gd")
const HatInspectorDocks = preload("hat_inspector_docks.gd")
const HatLiveLinkClient = preload("hat_live_link_client.gd")
const RuntimeLinkMatcher = preload("res://addons/motion_studio/runtime/runtime_link_matcher.gd")
const PieLiveLink = preload("res://addons/motion_studio/runtime/pie_live_link.gd")
const ExtRegistry = preload("res://addons/motion_studio/runtime/motion_extension_registry.gd")
const DocSyncClass = preload("document_sync.gd")

var history := History.new()
var mcp := preload("map_mcp.gd").new()
var buttons := {}
var world: Node3D
var viewport := SubViewport.new()
var screen: SubViewportContainer
var builder := Builder.new()
var tree := Tree.new()
var selection := OptionButton.new()
var sections := OptionButton.new()
var controls: Label
var camera: Camera3D
var status: Label
var phase: Label
var info: Label
var title: Label
var cursor := Control.new()
var tip: Label
var tip_box := StyleBoxFlat.new()
var running := false
var replaying := false
var assets := ItemList.new()
var clips := ItemList.new()
var slots := ItemList.new()
var speed := LineEdit.new()
var simulation := {}
var input_log := []
var replay_client := preload("map_mcp.gd").new()
var elapsed := 0.0
var waiting := false
var pending_drag := Vector2.ZERO
var last_file := ""
var failure := ""
var original := {}
var step := 0
var events: Array = []
var clock := 0.0
var pointer := Vector2.ZERO
var pulse := 0.0
var clicked := false
var accent := Color.WHITE
var graph_panel
var replay_panel
var state_rows := {}
var read_only := false

# HAT 2015.1 Parity Subsystems & Workspace Layout Handles
var hat_camera := HatViewportCamera.new()
var hat_timeline: HatTimelinePanel
var hat_docks := HatInspectorDocks.new()
var live_client := HatLiveLinkClient.new()
var doc_sync := DocSyncClass.new()
var studio_id: String = ""
var studio_label: String = "Studio Desktop"
var lease_fencing_token: int = 0
var lease_role: String = "UNLOCKED"
var allow_remote_save: bool = true
var remote_save_token: String = ""
var _lock_poll_accum: float = 0.0
var _pending_unlock_request: Dictionary = {}
var _pending_unlock_request_id: String = ""
var _banner_mode: String = ""
var lock_badge: Button
var idle_timeout_picker: OptionButton
var btn_extend_lock: Button
var btn_request_unlock: Button
var btn_force_steal: Button
var collab_banner: HBoxContainer
var collab_banner_label: Label
var btn_banner_primary: Button
var btn_banner_secondary: Button
var _local_snapshot := {}
var _pie_discovery_accum: float = 0.0
var _auto_attach_accum: float = 0.0
var _pie_items: Array = []
var pie_picker: OptionButton
var auto_attach_btn: Button
var auto_attach_enabled: bool = true
var preferred_pie_target: String = ""
var state_notes := {}
var current_layout_preset: String = "Default"
var selection_history: Array = []
var selection_cursor: int = -1
var _navigating_history: bool = false
var _telemetry_accum: float = 0.0

var outer_hsplit: HSplitContainer
var main_vsplit: VSplitContainer
var top_hsplit: HSplitContainer
var editor_right_hsplit: HSplitContainer
var left_tabs: TabContainer
var viewport_pane: VBoxContainer
var behavior_dock_host: PanelContainer
var right_tabs: TabContainer
var bottom_tabs: TabContainer
var layout_picker: OptionButton
var cam_mode_picker: OptionButton
var overlay_buttons := {}
var connect_pill: Button
var _view_menu_popup: PopupMenu
var lock_menu_btn: MenuButton
var _lock_menu_popup: PopupMenu
var _idle_sub_popup: PopupMenu
var _network_menu_popup: PopupMenu
var pie_menu_btn: MenuButton
var _pie_menu_popup: PopupMenu
var quick_action_bar: HFlowContainer
var history_row: HBoxContainer
var scene_setup_toggle: Button
var scene_setup_box: VBoxContainer
var display_menu_btn: MenuButton
var _display_menu_popup: PopupMenu
var _prefs_dialog: AcceptDialog
var preset_picker: OptionButton
var preset_search: LineEdit
var preset_tree: Tree
var rig_swap_picker: OptionButton
var btn_compare_rig: Button
var compare_builder: Builder = null
var compare_rig_name: String = ""
var _compare_labels: Array = []
var extra_builders: Array = []
var active_actor_index: int = 0
var scene_actors_row: HBoxContainer
var active_actor_picker: OptionButton
var btn_add_scene_char: Button
var btn_clear_scene_chars: Button
var anim_set_picker: OptionButton
var _last_viewers_sig: String = ""
var control_palette_bar: HFlowContainer
var btn_palette_toggle: Button
var _last_palette_sig: String = ""
var _cached_rig_actor: Node = null
var _cached_rig: Skeleton3D = null
var _last_phase_text: String = ""
var _viewport_always: bool = false
var suppress_exit_cleanup: bool = false
var btn_dock_toggle: Button
var btn_maximize_view: Button
var btn_viewport_expand: Button
var _viewport_expanded: bool = false
var _pre_expand_layout_state := {}
var runtime_doc_match: Dictionary = {}
var runtime_skeleton_map: Dictionary = {}
var runtime_3d_limited: bool = false
var runtime_link_warnings: Array = []
var runtime_last_matched_state: Dictionary = {}
var runtime_last_matched_transition: Dictionary = {}
var runtime_unsaved_edit_protected: bool = false

signal document_requested(file: String, locked: bool)
signal duplicate_studio_requested(file: String)
signal document_changed
signal replay_finished
signal action_applied(id: String)
signal hat_layout_changed(preset_name: String)
signal pie_link_changed(attached: bool, instance_id: String)
signal editor_dock_toggle_requested
signal editor_maximize_toggle_requested
signal editor_play_main_requested

func label(parent: Control, text: String, pixels := 14, color := "cad8e8") -> Label:
	var item := Label.new()
	item.text = text
	item.add_theme_color_override("font_color", Color(color))
	item.add_theme_font_size_override("font_size", pixels)
	parent.add_child(item)
	return item

func button(parent: Control, id: String, caption: String):
	var item := Button.new()
	item.text = caption
	item.name = id
	item.custom_minimum_size.y = 30
	item.add_theme_font_size_override("font_size", 13)
	if id in History.TITLES:
		item.tooltip_text = history.style.tips[id]
	item.pressed.connect(action.bind(id))
	buttons[id] = item
	parent.add_child(item)

func _ready():
	if not PieLiveLink.is_dev_build():
		visible = false
		set_process(false)
		set_physics_process(false)
		return
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	clip_contents = true
	theme = Theme.new()
	theme.default_font_size = 13
	for style in ["normal", "hover", "pressed", "disabled"]:
		var box := StyleBoxFlat.new()
		box.set_corner_radius_all(4)
		box.content_margin_left = 5
		box.content_margin_right = 5
		box.content_margin_top = 4
		box.content_margin_bottom = 4
		box.bg_color = Color({"normal": "24364e", "hover": "33506e", "pressed": "1f6b63", "disabled": "151e2b"}[style])
		theme.set_stylebox(style, "Button", box)

	var bg := ColorRect.new()
	bg.color = Color("0d1521")
	add_child(bg)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)

	var pad := MarginContainer.new()
	add_child(pad)
	pad.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, 4)

	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 4)
	pad.add_child(stack)

	# --- 1. HAT 2015.1 Top Menu Bar & Layout Switcher ---
	_build_hat_menu_bar(stack)

	# --- 2. Optional Quick Action Bar (toggled via View > Show Quick Action Bar; hidden by default to reduce clutter) ---
	quick_action_bar = HFlowContainer.new()
	quick_action_bar.add_theme_constant_override("h_separation", 3)
	quick_action_bar.add_theme_constant_override("v_separation", 4)
	quick_action_bar.visible = false
	stack.add_child(quick_action_bar)
	title = label(quick_action_bar, "MotionStudio · HAT 2015.1", 15, "66e2c4")
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	button(quick_action_bar, "new", "빈 맵")
	button(quick_action_bar, "import", "GLB")
	button(quick_action_bar, "export", "내보내기")
	button(quick_action_bar, "undo", "취소")
	button(quick_action_bar, "redo", "다시")
	button(quick_action_bar, "save_history", "저장")
	button(quick_action_bar, "load_history", "열기")
	button(quick_action_bar, "replay", "리플레이")
	button(quick_action_bar, "mcp", "MCP 꺼짐")
	for bid in ["new", "import", "export", "undo", "redo", "save_history", "load_history", "replay", "mcp"]:
		buttons[bid].add_theme_font_size_override("font_size", 12)
	buttons.undo.tooltip_text = "Ctrl+Z"
	buttons.redo.tooltip_text = "Ctrl+Y"
	buttons.mcp.tooltip_text = "이 컴퓨터의 MCP/VDB 서버 연결을 허용합니다 (Shift+N)."

	# --- 3. HAT Multi-Dock Workspace ---
	outer_hsplit = HSplitContainer.new()
	outer_hsplit.add_theme_constant_override("separation", 8)
	outer_hsplit.size_flags_vertical = SIZE_EXPAND_FILL
	outer_hsplit.size_flags_horizontal = SIZE_EXPAND_FILL
	stack.add_child(outer_hsplit)

	# Left Dock: Characters & Scene / Motion & Clips
	left_tabs = TabContainer.new()
	left_tabs.custom_minimum_size.x = 180
	left_tabs.clip_contents = true
	left_tabs.clip_tabs = true
	outer_hsplit.add_child(left_tabs)

	var left_scene_scroll := ScrollContainer.new()
	left_scene_scroll.name = "Characters & Scene"
	left_scene_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left_tabs.add_child(left_scene_scroll)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = SIZE_EXPAND_FILL
	left.size_flags_vertical = SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 5)
	left_scene_scroll.add_child(left)
	var bh_hdr := HBoxContainer.new()
	bh_hdr.add_theme_constant_override("separation", 4)
	left.add_child(bh_hdr)
	var bh_lbl := label(bh_hdr, "Behaviors", 13, "fde578")
	bh_lbl.size_flags_horizontal = SIZE_EXPAND_FILL
	bh_lbl.clip_text = true
	btn_add_scene_char = Button.new()
	btn_add_scene_char.text = "+"
	btn_add_scene_char.custom_minimum_size = Vector2(24, 22)
	btn_add_scene_char.add_theme_font_size_override("font_size", 11)
	btn_add_scene_char.tooltip_text = "선택 비헤이비어를 보조 캐릭터로 동시 활성화 (HAT Multi-Character)"
	btn_add_scene_char.pressed.connect(func():
		var sel_fn := ""
		var item := preset_tree.get_selected()
		if item and item.get_metadata(0) is String and str(item.get_metadata(0)) != "":
			sel_fn = str(item.get_metadata(0))
		elif is_instance_valid(preset_picker) and preset_picker.selected >= 0:
			sel_fn = str(preset_picker.get_item_metadata(preset_picker.selected))
		if sel_fn != "":
			add_scene_character(sel_fn))
	bh_hdr.add_child(btn_add_scene_char)
	var preset_row := HBoxContainer.new()
	preset_row.visible = false
	left.add_child(preset_row)
	preset_picker = OptionButton.new()
	preset_row.add_child(preset_picker)
	var btn_open_preset := Button.new()
	btn_open_preset.text = "불러오기"
	btn_open_preset.pressed.connect(func():
		if preset_picker.selected >= 0:
			open_preset(str(preset_picker.get_item_metadata(preset_picker.selected))))
	preset_row.add_child(btn_open_preset)
	preset_search = LineEdit.new()
	preset_search.placeholder_text = "비헤이비어 검색..."
	preset_search.clear_button_enabled = true
	preset_search.tooltip_text = "현재 프로젝트의 비헤이비어 검색"
	preset_search.text_changed.connect(func(_t): _refresh_presets_list())
	left.add_child(preset_search)
	preset_tree = Tree.new()
	preset_tree.custom_minimum_size.y = 165
	preset_tree.hide_root = true
	preset_tree.tooltip_text = "현재 프로젝트의 비헤이비어 목록 (더블클릭으로 열기)"
	preset_tree.item_activated.connect(func():
		var item := preset_tree.get_selected()
		if item and item.get_metadata(0) is String and str(item.get_metadata(0)) != "":
			open_preset(str(item.get_metadata(0))))
	preset_tree.item_selected.connect(func():
		var item := preset_tree.get_selected()
		if item and item.get_metadata(0) is String and str(item.get_metadata(0)) != "":
			var fn := str(item.get_metadata(0))
			for idx in preset_picker.item_count:
				if str(preset_picker.get_item_metadata(idx)) == fn:
					preset_picker.select(idx)
					break)
	left.add_child(preset_tree)
	_refresh_presets_list()
	var swap_row := HBoxContainer.new()
	swap_row.add_theme_constant_override("separation", 4)
	left.add_child(swap_row)
	rig_swap_picker = OptionButton.new()
	rig_swap_picker.size_flags_horizontal = SIZE_EXPAND_FILL
	rig_swap_picker.fit_to_longest_item = false
	for cname in Builder.catalog():
		rig_swap_picker.add_item(str(cname))
	swap_row.add_child(rig_swap_picker)
	var btn_swap_rig := Button.new()
	btn_swap_rig.text = "Swap Rig"
	btn_swap_rig.tooltip_text = "현재 Behavior Graph를 유지한 채 캐릭터 리그 교체"
	btn_swap_rig.pressed.connect(func():
		if is_instance_valid(rig_swap_picker) and rig_swap_picker.selected >= 0:
			var target_rig := rig_swap_picker.get_item_text(rig_swap_picker.selected)
			swap_rig(target_rig))
	swap_row.add_child(btn_swap_rig)
	btn_compare_rig = Button.new()
	btn_compare_rig.text = "1v1 비교"
	btn_compare_rig.toggle_mode = true
	btn_compare_rig.tooltip_text = "동일 Behavior Graph를 복사해 선택 리그와 1 vs 1 Side-by-Side 동시 비교"
	btn_compare_rig.pressed.connect(func():
		if is_instance_valid(rig_swap_picker) and rig_swap_picker.selected >= 0:
			var target_rig := rig_swap_picker.get_item_text(rig_swap_picker.selected)
			if compare_rig_name != "" and not btn_compare_rig.button_pressed:
				clear_compare_rig()
			else:
				if not set_compare_rig(target_rig):
					btn_compare_rig.set_pressed_no_signal(false))
	swap_row.add_child(btn_compare_rig)
	scene_actors_row = HBoxContainer.new()
	scene_actors_row.visible = false
	scene_actors_row.add_theme_constant_override("separation", 4)
	left.add_child(scene_actors_row)
	active_actor_picker = OptionButton.new()
	active_actor_picker.size_flags_horizontal = SIZE_EXPAND_FILL
	active_actor_picker.fit_to_longest_item = false
	active_actor_picker.tooltip_text = "입력 및 이벤트 발화 대상 캐릭터 선택"
	active_actor_picker.item_selected.connect(func(sel_i: int):
		if sel_i >= 0:
			var meta = active_actor_picker.get_item_metadata(sel_i)
			active_actor_index = int(meta) if meta != null else 0)
	scene_actors_row.add_child(active_actor_picker)
	btn_clear_scene_chars = Button.new()
	btn_clear_scene_chars.text = "해제"
	btn_clear_scene_chars.tooltip_text = "보조 캐릭터 전체 제거"
	btn_clear_scene_chars.pressed.connect(clear_scene_characters)
	scene_actors_row.add_child(btn_clear_scene_chars)
	anim_set_picker = OptionButton.new()
	anim_set_picker.size_flags_horizontal = SIZE_EXPAND_FILL
	anim_set_picker.fit_to_longest_item = false
	anim_set_picker.tooltip_text = "Animation Set / Bundle 전환"
	anim_set_picker.item_selected.connect(func(idx: int):
		if not is_instance_valid(builder.actor) or idx < 0:
			return
		var meta = anim_set_picker.get_item_metadata(idx)
		if meta is Dictionary:
			if str(meta.get("kind", "")) == "set" and builder.actor.has_method("apply_animation_set"):
				builder.actor.apply_animation_set(str(meta.name))
				refresh()
			elif str(meta.get("kind", "")) == "bundle" and builder.actor.has_method("apply_animation_bundle"):
				builder.actor.apply_animation_bundle(str(meta.name))
				refresh())
	left.add_child(anim_set_picker)
	var ss_lbl := label(left, "Scene & States (0-9 · F3)", 12, "9eb7d1")
	ss_lbl.clip_text = true
	tree.custom_minimum_size.y = 140
	tree.size_flags_vertical = SIZE_EXPAND_FILL
	tree.hide_root = true
	tree.item_selected.connect(func():
		var row := tree.get_selected()
		if row and row.get_metadata(0) is String:
			select_state(row.get_metadata(0), true))
	left.add_child(tree)

	# Collapsible Accordion for one-time Scene / Asset creation tools (hidden by default)
	scene_setup_toggle = Button.new()
	scene_setup_toggle.text = "▸ 장면 · 에셋 구성"
	scene_setup_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	scene_setup_toggle.tooltip_text = "바닥·조명·카메라·캐릭터 배치 및 .scn 저장 도구 펼치기/접기"
	scene_setup_toggle.pressed.connect(func():
		if is_instance_valid(scene_setup_box):
			scene_setup_box.visible = not scene_setup_box.visible
			scene_setup_toggle.text = ("▾ " if scene_setup_box.visible else "▸ ") + "장면 · 에셋 구성")
	left.add_child(scene_setup_toggle)
	scene_setup_box = VBoxContainer.new()
	scene_setup_box.add_theme_constant_override("separation", 4)
	scene_setup_box.visible = false
	left.add_child(scene_setup_box)
	for id in ["floor", "lighting", "camera"]:
		button(scene_setup_box, id, History.TITLES[id])
	for id in Builder.sections():
		sections.add_item(id)
	if sections.item_count:
		scene_setup_box.add_child(sections)
		button(scene_setup_box, "section", History.TITLES.section)
	else:
		sections.free()
	label(scene_setup_box, "캐릭터 에셋", 12, "9eb7d1")
	assets.custom_minimum_size.y = 70
	for asset in Builder.catalog():
		assets.add_item(asset)
	assets.item_selected.connect(func(_i): refresh_buttons())
	scene_setup_box.add_child(assets)
	button(scene_setup_box, "character", History.TITLES.character)
	button(scene_setup_box, "rig", History.TITLES.rig)
	button(scene_setup_box, "save", "맵 저장 · .scn")

	var left_motion_scroll := ScrollContainer.new()
	left_motion_scroll.name = "Motion & Clips"
	left_motion_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left_tabs.add_child(left_motion_scroll)
	var left_motion := VBoxContainer.new()
	left_motion.size_flags_horizontal = SIZE_EXPAND_FILL
	left_motion.size_flags_vertical = SIZE_EXPAND_FILL
	left_motion.add_theme_constant_override("separation", 5)
	left_motion_scroll.add_child(left_motion)
	var lm_lbl := label(left_motion, "동작 상태 & 클립 바인딩", 13, "78dec7")
	lm_lbl.clip_text = true
	slots.custom_minimum_size.y = 130
	left_motion.add_child(slots)
	slots.item_selected.connect(func(i):
		if builder.actor:
			select_state(builder.slots()[i], true)
		refresh_buttons())
	clips.custom_minimum_size.y = 110
	clips.size_flags_vertical = SIZE_EXPAND_FILL
	left_motion.add_child(clips)
	clips.item_selected.connect(func(_i): refresh_buttons())
	button(left_motion, "bind", History.TITLES.bind)
	info = label(left_motion, "", 12)
	info.clip_text = true
	var spd_row := HBoxContainer.new()
	left_motion.add_child(spd_row)
	speed.size_flags_horizontal = SIZE_EXPAND_FILL
	speed.custom_minimum_size.x = 50
	speed.placeholder_text = "m/s"
	spd_row.add_child(speed)
	button(spd_row, "speed", History.TITLES.speed)
	var playback_row := HBoxContainer.new()
	left_motion.add_child(playback_row)
	for id in ["play", "stop"]:
		button(playback_row, id, History.TITLES[id])
	controls = label(left_motion, "", 12, "98acc6")
	controls.clip_text = true

	# Main Area: Top (Viewport + Behavior Editor + Right Inspector) / Bottom (Timeline & Debug Docks)
	main_vsplit = VSplitContainer.new()
	main_vsplit.size_flags_horizontal = SIZE_EXPAND_FILL
	main_vsplit.size_flags_vertical = SIZE_EXPAND_FILL
	main_vsplit.add_theme_constant_override("separation", 8)
	outer_hsplit.add_child(main_vsplit)

	top_hsplit = HSplitContainer.new()
	top_hsplit.size_flags_horizontal = SIZE_EXPAND_FILL
	top_hsplit.size_flags_vertical = SIZE_EXPAND_FILL
	top_hsplit.add_theme_constant_override("separation", 8)
	main_vsplit.add_child(top_hsplit)

	# 3D Viewport Pane
	viewport_pane = VBoxContainer.new()
	viewport_pane.clip_contents = true
	viewport_pane.size_flags_horizontal = SIZE_EXPAND_FILL
	viewport_pane.size_flags_vertical = SIZE_EXPAND_FILL
	viewport_pane.custom_minimum_size = Vector2(220, 200)
	viewport_pane.add_theme_constant_override("separation", 4)
	top_hsplit.add_child(viewport_pane)

	_build_viewport_toolbar(viewport_pane)

	screen = SubViewportContainer.new()
	screen.size_flags_vertical = SIZE_EXPAND_FILL
	screen.size_flags_horizontal = SIZE_EXPAND_FILL
	screen.stretch = true
	screen.focus_mode = FOCUS_CLICK
	screen.gui_input.connect(_on_viewport_gui_input)
	screen.resized.connect(mark_viewport_dirty.call_deferred)
	viewport.own_world_3d = true
	screen.add_child(viewport)
	viewport_pane.add_child(screen)
	hat_camera.attach_viewport(viewport, screen)

	control_palette_bar = HFlowContainer.new()
	control_palette_bar.add_theme_constant_override("h_separation", 4)
	control_palette_bar.add_theme_constant_override("v_separation", 3)
	control_palette_bar.visible = false
	viewport_pane.add_child(control_palette_bar)

	history_row = HBoxContainer.new()
	history_row.add_theme_constant_override("separation", 4)
	history_row.visible = false
	viewport_pane.add_child(history_row)
	label(history_row, "이력", 12, "78dec7")
	selection.size_flags_horizontal = SIZE_EXPAND_FILL
	selection.fit_to_longest_item = false
	selection.clip_text = true
	selection.item_selected.connect(func(index): move_to(index))
	history_row.add_child(selection)
	button(history_row, "theme", "테마")
	button(history_row, "graph", "그래프")
	button(history_row, "diagnostics", "진단")
	buttons.diagnostics.tooltip_text = "저장할 진단 파일의 전체 내용을 먼저 확인합니다."

	# Behavior Editor + Right Inspector Split
	editor_right_hsplit = HSplitContainer.new()
	editor_right_hsplit.size_flags_horizontal = SIZE_EXPAND_FILL
	editor_right_hsplit.size_flags_vertical = SIZE_EXPAND_FILL
	editor_right_hsplit.add_theme_constant_override("separation", 8)
	top_hsplit.add_child(editor_right_hsplit)

	behavior_dock_host = PanelContainer.new()
	behavior_dock_host.clip_contents = true
	behavior_dock_host.size_flags_horizontal = SIZE_EXPAND_FILL
	behavior_dock_host.size_flags_vertical = SIZE_EXPAND_FILL
	behavior_dock_host.custom_minimum_size = Vector2(220, 200)
	var host_style := StyleBoxFlat.new()
	host_style.bg_color = Color("111b29")
	host_style.border_color = Color("283e58")
	host_style.set_border_width_all(1)
	host_style.set_content_margin_all(4)
	behavior_dock_host.add_theme_stylebox_override("panel", host_style)
	editor_right_hsplit.add_child(behavior_dock_host)

	# Build HAT Inspector Docks & Timeline Panel
	hat_docks.build_all(self)
	hat_docks.node_selected.connect(func(sid, open_pad):
		if builder.actor and builder.actor.graph.nodes.has(sid):
			select_state(sid, true)
			if open_pad and is_instance_valid(graph_panel):
				graph_panel.focus_scratchpad())
	hat_docks.event_raised.connect(func(eid):
		if is_instance_valid(hat_timeline):
			hat_timeline.record_user_event(eid))
	hat_docks.connection_changed.connect(func(conn_mode, connected):
		if is_instance_valid(hat_timeline):
			hat_timeline.set_remote_connected(conn_mode == "remote" and connected)
		_update_connect_pill())

	right_tabs = TabContainer.new()
	right_tabs.custom_minimum_size.x = 180
	right_tabs.clip_contents = true
	right_tabs.clip_tabs = true
	right_tabs.add_child(hat_docks.active_nodes_panel)
	right_tabs.add_child(hat_docks.events_panel)
	right_tabs.add_child(hat_docks.variables_panel)
	hat_docks.mount_extension_panels(right_tabs, self)
	right_tabs.tab_changed.connect(func(_idx: int):
		if is_instance_valid(hat_docks):
			hat_docks.refresh_static()
			hat_docks.update_live_telemetry({}, true))
	editor_right_hsplit.add_child(right_tabs)

	# Bottom Dock: Timeline / Internal State / Reviews / Output / Rebuild Errors / Find Results
	bottom_tabs = TabContainer.new()
	bottom_tabs.custom_minimum_size.y = 180
	bottom_tabs.clip_contents = true
	bottom_tabs.clip_tabs = true
	bottom_tabs.size_flags_horizontal = SIZE_EXPAND_FILL
	bottom_tabs.tab_changed.connect(func(_idx: int):
		if is_instance_valid(hat_timeline):
			hat_timeline.redraw_if_needed()
		if is_instance_valid(hat_docks):
			hat_docks.update_live_telemetry({}, true))
	main_vsplit.add_child(bottom_tabs)

	hat_timeline = HatTimelinePanel.new()
	hat_timeline.name = "Timeline"
	hat_timeline.studio = self
	hat_timeline.movie_frame_changed.connect(_on_movie_frame_changed)
	hat_timeline.node_focused_from_timeline.connect(func(sid, open_pad):
		select_state(sid, true)
		if open_pad and is_instance_valid(graph_panel):
			graph_panel.focus_scratchpad())
	bottom_tabs.add_child(hat_timeline)
	bottom_tabs.add_child(hat_docks.internal_state_panel)
	bottom_tabs.add_child(hat_docks.script_panel)
	bottom_tabs.add_child(hat_docks.reviews_panel)
	bottom_tabs.add_child(hat_docks.output_panel)
	bottom_tabs.add_child(hat_docks.rebuild_panel)
	bottom_tabs.add_child(hat_docks.find_panel)

	# Mount Behavior Editor (graph_panel) docked inside the main workspace by default (HAT parity!)
	graph_panel = load("res://addons/motion_studio/graph_panel.gd").new()
	graph_panel.studio = self
	add_child(graph_panel)
	graph_panel.mount_in_dock(behavior_dock_host)

	# Status Bar & Collab Lock Banner
	collab_banner = HBoxContainer.new()
	collab_banner.visible = false
	collab_banner.add_theme_constant_override("separation", 6)
	stack.add_child(collab_banner)
	collab_banner_label = label(collab_banner, "", 12, "ffd479")
	collab_banner_label.size_flags_horizontal = SIZE_EXPAND_FILL
	collab_banner_label.clip_text = true
	btn_banner_primary = Button.new()
	btn_banner_primary.pressed.connect(_on_collab_banner_primary)
	collab_banner.add_child(btn_banner_primary)
	btn_banner_secondary = Button.new()
	btn_banner_secondary.pressed.connect(_on_collab_banner_secondary)
	collab_banner.add_child(btn_banner_secondary)

	status = label(stack, "", 13, "b8c8de")
	status.clip_text = true

	# Replay pointer overlay
	add_child(cursor)
	cursor.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	cursor.mouse_filter = MOUSE_FILTER_IGNORE
	cursor.draw.connect(draw_pointer)
	tip = label(cursor, "", 16, "f0f8ff")
	tip.mouse_filter = MOUSE_FILTER_IGNORE
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tip.custom_minimum_size.x = 334
	var style := tip_box
	style.bg_color = Color("101c2af7")
	style.border_color = Color("5de0bf")
	style.border_width_left = 4
	style.set_corner_radius_all(5)
	style.set_content_margin_all(12)
	tip.add_theme_stylebox_override("normal", style)
	cursor.hide()

	hat_camera.mode_changed.connect(func(m):
		if is_instance_valid(cam_mode_picker):
			cam_mode_picker.select(m)
		if is_instance_valid(builder.actor) and "external_camera_override" in builder.actor:
			builder.actor.external_camera_override = running and (m != HatViewportCamera.CameraMode.INPUT_CONTROL)
		mark_viewport_dirty())
	hat_camera.overlay_changed.connect(func(_k, _v):
		_sync_overlay_ui(_k, _v)
		mark_viewport_dirty())

	live_client.connected_changed.connect(_on_pie_connected_changed)
	live_client.detail_received.connect(_on_pie_detail_received)
	live_client.frame_received.connect(_on_pie_frame_received)
	if live_client.has_signal("lock_event_received"):
		live_client.lock_event_received.connect(_on_pie_lock_event)
	if live_client.has_signal("doc_saved_received"):
		live_client.doc_saved_received.connect(_on_pie_doc_saved)
	if live_client.has_signal("protocol_incompatible"):
		live_client.protocol_incompatible.connect(func(info):
			var msg := str(info.get("message", "프로토콜 호환성 오류"))
			runtime_link_warnings.append(msg)
			status.text = "연동 거부 (프로토콜 불일치): " + msg
			hat_docks.log_output("[PROTOCOL_INCOMPATIBLE] " + msg))
	if live_client.has_signal("session_ended"):
		live_client.session_ended.connect(func(sid, reason):
			hat_docks.log_output("Runtime Link 세션 종료 (%s): %s" % [sid, reason])
			status.text = "Runtime Link 종료 (%s) — 재접속 대기" % reason if live_client.auto_reconnect else ("Runtime Link 종료 (%s)" % reason))
	if live_client.has_signal("read_only_blocked"):
		live_client.read_only_blocked.connect(func(cmd):
			status.text = "읽기 전용 런타임 연동: '%s' (이벤트 주입/라이브 편집 비활성)" % cmd
			hat_docks.log_output("[READ_ONLY] blocked runtime mutation: " + cmd))
	studio_id = "studio_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec() % 100000]
	studio_label = "Studio #%d" % (OS.get_process_id() % 10000)
	live_client.studio_id = studio_id
	live_client.event_acked.connect(func(iid, ev_name, ok):
		hat_docks.log_output("PIE Event [%s] %s -> %s" % [iid, ev_name, "OK" if ok else "FAIL"]))
	live_client.variable_acked.connect(func(iid, vid, val, ok):
		hat_docks.log_output("PIE Var [%s] %s = %s (%s)" % [iid, vid, str(val), "OK" if ok else "FAIL"])
		hat_docks.refresh_static(true))
	live_client.snapshot_received.connect(func(iid, snap):
		_local_snapshot = snap
		hat_docks.log_output("PIE Snapshot captured [%s] (state=%s, tick=%d)" % [iid, str(snap.get("state", "")), int(snap.get("tick", 0))])
		status.text = "PIE 내부 상태 스냅샷 저장 완료 (%s)" % iid)

	reset_map()
	var is_web_runtime := OS.has_feature("web")
	if not is_web_runtime:
		# Auto-Attach is ON by default in Desktop GUI/Editor/Demo sessions (kept opt-in under headless unit tests)
		set_auto_attach(DisplayServer.get_name() != "headless", false)
		refresh_pie_instances()
	else:
		set_auto_attach(false, false)
		_update_connect_pill()
	resized.connect(func():
		_apply_responsive_layout()
		mark_viewport_dirty())
	apply_hat_layout("Default")
	call_deferred("_apply_responsive_layout")
	mark_viewport_dirty()

func _build_hat_menu_bar(parent: VBoxContainer):
	var mrow := HFlowContainer.new()
	mrow.add_theme_constant_override("h_separation", 4)
	mrow.add_theme_constant_override("v_separation", 4)
	parent.add_child(mrow)

	# File Menu
	var m_file := MenuButton.new()
	m_file.text = "File"
	var pf := m_file.get_popup()
	pf.add_item("New Map (Ctrl+N)", 0)
	pf.add_item("Open History... (Ctrl+O)", 1)
	pf.add_item("Save History (Ctrl+S)", 2)
	pf.add_item("Save All (Ctrl+Shift+S)", 3)
	pf.add_separator()
	pf.add_item("Import GLB...", 4)
	pf.add_item("Export Standalone...", 5)
	pf.add_item("Save Map (.scn)", 6)
	pf.add_item("Diagnostics...", 7)
	pf.add_separator()
	pf.add_item("Validate & Cook v6 (.res/.scn)", 10)
	pf.add_item("Save Movie Take v4 (.take.res)", 11)
	pf.add_item("Load Movie Take v4 (.take.res)...", 12)
	pf.add_separator()
	var preset_menu := PopupMenu.new()
	preset_menu.name = "BehaviorPresetsMenu"
	var pnames := _scan_history_presets()
	for idx in pnames.size():
		preset_menu.add_item(pnames[idx].get_basename(), idx)
	preset_menu.id_pressed.connect(func(pid: int):
		var cur := _scan_history_presets()
		if pid >= 0 and pid < cur.size():
			open_preset(cur[pid]))
	pf.add_child(preset_menu)
	pf.add_submenu_item("Open Behavior Preset", "BehaviorPresetsMenu", 8)
	pf.add_separator()
	pf.add_item("New MotionStudio Window", 9)
	pf.id_pressed.connect(_on_file_menu_id)
	mrow.add_child(m_file)

	# Edit Menu
	var m_edit := MenuButton.new()
	m_edit.text = "Edit"
	var pe := m_edit.get_popup()
	pe.add_item("Undo (Ctrl+Z)", 0)
	pe.add_item("Redo (Ctrl+Y)", 1)
	pe.add_separator()
	pe.add_item("Rebuild All Graphs (Ctrl+E)", 2)
	pe.add_item("Find / Select (Ctrl+F)", 3)
	pe.add_separator()
	pe.add_item("Rename Selected (F2)", 4)
	pe.add_item("Auto-Rename (R)", 5)
	pe.add_item("Delete Selected (Del)", 6)
	pe.add_item("Edit Review Note (N)", 7)
	pe.id_pressed.connect(_on_edit_menu_id)
	mrow.add_child(m_edit)

	# View Menu (Layouts + Graph/Flow + Camera + Overlays)
	var m_view := MenuButton.new()
	m_view.text = "View"
	var pv := m_view.get_popup()
	_view_menu_popup = pv
	for i in HatShortcuts.LAYOUT_PRESETS.size():
		pv.add_item("Layout: " + HatShortcuts.LAYOUT_PRESETS[i], 100 + i)
	pv.add_separator()
	pv.add_item("Graph View (G)", 200)
	pv.add_item("Flow View (F)", 201)
	pv.add_item("Flow View from Selected (Shift+F)", 202)
	pv.add_item("Organize Graph Layout", 203)
	pv.add_separator()
	pv.add_item("Toggle Camera Tracking (T)", 300)
	pv.add_item("Zoom Extents Character (Y)", 301)
	pv.add_separator()
	for i in HatViewportCamera.OVERLAY_KEYS.size():
		var def: Array = HatViewportCamera.OVERLAY_KEYS[i]
		pv.add_check_item("Overlay: " + def[1], 400 + i)
		pv.set_item_checked(pv.get_item_index(400 + i), bool(hat_camera.overlays[def[0]]))
	pv.id_pressed.connect(_on_view_menu_id)
	pv.add_separator()
	pv.add_check_item("Show Quick Action Bar", 500)
	pv.add_check_item("Show 3D Event Palette", 501)
	pv.add_check_item("Show History & Theme Bar", 502)
	pv.add_check_item("Show Behavior Inspector", 503)
	pv.add_check_item("Show Timeline Node Filters", 504)
	pv.add_separator()
	pv.add_item("Theme...", 505)
	pv.add_item("Workspace Preferences...", 506)
	pv.add_separator()
	pv.add_item("크게 보기 / 전체 확장 (Shift+F11)", 511)
	pv.add_item("3D 뷰포트 크게 보기 (F11)", 512)
	if Engine.is_editor_hint():
		pv.add_item("UnDock (별도 창 분리) / 메인 탭 도킹 (Ctrl+Shift+U)", 510)
	mrow.add_child(m_view)

	# Playback Menu
	var m_play := MenuButton.new()
	m_play.text = "Playback"
	var pp := m_play.get_popup()
	pp.add_item("Simulate / Pause (Space)", 0)
	pp.add_item("Simulate from Root (Ctrl+Space)", 1)
	pp.add_item("Record / Stop / Unload Movie (Shift+Space)", 2)
	pp.add_item("Stop Simulation", 3)
	pp.add_separator()
	pp.add_item("Previous Frame ([)", 4)
	pp.add_item("Next Frame (])", 5)
	pp.add_item("First Frame (Ctrl+[)", 6)
	pp.add_item("Last Frame (Ctrl+])", 7)
	pp.add_separator()
	pp.add_item("Save Movie (.mst)", 8)
	pp.add_item("Load Movie (.mst)...", 9)
	pp.add_separator()
	pp.add_item("Replay Step History", 10)
	if Engine.is_editor_hint():
		pp.add_separator()
		pp.add_item("Run Main Scene (PIE · F5)", 11)
	pp.id_pressed.connect(_on_playback_menu_id)
	mrow.add_child(m_play)

	# Network Menu (Shift+N) + Collab Lock Actions
	var m_net := MenuButton.new()
	m_net.text = "Network"
	var pn := m_net.get_popup()
	_network_menu_popup = pn
	pn.add_item("Connect... (Shift+N)", 0)
	pn.add_item("Refresh PIE Instances", 2)
	pn.add_check_item("Auto-Attach PIE", 3)
	pn.set_item_checked(pn.get_item_index(3), auto_attach_enabled)
	pn.add_item("+ New Studio Window", 4)
	pn.add_item("Toggle Local MCP Server", 1)
	pn.add_separator()
	pn.add_item("Acquire / Extend File Lock", 10)
	pn.add_item("Request Unlock", 11)
	pn.add_item("Force Steal Lock", 12)
	_idle_sub_popup = PopupMenu.new()
	_idle_sub_popup.name = "IdleAutoReleaseMenu"
	var idle_labels := ["Off (수동 유지)", "1분", "3분", "5분 (기본)", "10분", "30분"]
	for ii in idle_labels.size():
		_idle_sub_popup.add_radio_check_item(idle_labels[ii], ii)
	_idle_sub_popup.set_item_checked(3, true)
	_idle_sub_popup.id_pressed.connect(func(idx: int):
		if is_instance_valid(idle_timeout_picker):
			idle_timeout_picker.select(idx)
		_on_idle_timeout_selected(idx))
	pn.add_child(_idle_sub_popup)
	pn.add_submenu_item("Idle Lock Auto-Release", "IdleAutoReleaseMenu", 13)
	pn.id_pressed.connect(_on_network_menu_id)
	mrow.add_child(m_net)

	# Help Menu (F1)
	var m_help := MenuButton.new()
	m_help.text = "Help"
	var ph := m_help.get_popup()
	ph.add_item("Keyboard Shortcuts (F1)", 0)
	ph.id_pressed.connect(func(_id): HatShortcuts.show_dialog(self))
	mrow.add_child(m_help)

	var spacer := Control.new()
	spacer.size_flags_horizontal = SIZE_EXPAND_FILL
	mrow.add_child(spacer)

	layout_picker = OptionButton.new()
	layout_picker.custom_minimum_size.x = 74
	layout_picker.fit_to_longest_item = false
	layout_picker.clip_text = true
	layout_picker.tooltip_text = "HAT 2015.1 6대 워크스페이스 레이아웃 프리셋"
	for preset in HatShortcuts.LAYOUT_PRESETS:
		layout_picker.add_item(preset)
	layout_picker.item_selected.connect(func(i): apply_hat_layout(HatShortcuts.LAYOUT_PRESETS[i]))
	mrow.add_child(layout_picker)

	pie_picker = OptionButton.new()
	pie_picker.custom_minimum_size.x = 94
	pie_picker.fit_to_longest_item = false
	pie_picker.clip_text = true
	pie_picker.tooltip_text = "실행 중인 PIE 캐릭터 인스턴스를 선택해 실시간 모니터링·이벤트 발송·변수 변경으로 즉시 연동합니다."
	pie_picker.item_selected.connect(_on_pie_picker_selected)
	mrow.add_child(pie_picker)

	auto_attach_btn = Button.new()
	auto_attach_btn.toggle_mode = true
	auto_attach_btn.text = "Auto ✓"
	auto_attach_btn.tooltip_text = "자동 PIE Attach (기본 활성): 실행 중인 PIE 캐릭터를 자동 탐색·연결합니다."
	auto_attach_btn.toggled.connect(func(on: bool): set_auto_attach(on))
	mrow.add_child(auto_attach_btn)

	pie_menu_btn = MenuButton.new()
	pie_menu_btn.text = "Link ▾"
	pie_menu_btn.tooltip_text = "PIE Live Link · 새 스튜디오 · MCP 연결 설정 (Shift+N)"
	_pie_menu_popup = pie_menu_btn.get_popup()
	_pie_menu_popup.add_item("Refresh PIE Instances", 2)
	_pie_menu_popup.add_item("Connect... (Shift+N)", 0)
	_pie_menu_popup.add_item("+ New Studio Window", 4)
	_pie_menu_popup.add_separator()
	_pie_menu_popup.add_item("Toggle Local MCP Server", 1)
	_pie_menu_popup.id_pressed.connect(_on_network_menu_id)
	mrow.add_child(pie_menu_btn)

	lock_menu_btn = MenuButton.new()
	lock_menu_btn.text = "🔓 Lock ▾"
	lock_menu_btn.tooltip_text = "파일당 Collab 편집 잠금 · 해제 요청 · 강제 탈취 · 자동 해제 설정"
	_lock_menu_popup = lock_menu_btn.get_popup()
	_lock_menu_popup.add_item("잠금 획득 / 타이머 연장", 10)
	_lock_menu_popup.add_item("잠금 해제 요청 (양보 요청)", 11)
	_lock_menu_popup.add_item("잠금 강제 탈취 (RO 전환)", 12)
	_lock_menu_popup.add_separator()
	_lock_menu_popup.add_item("Workspace Preferences...", 20)
	_lock_menu_popup.id_pressed.connect(func(lid: int):
		if lid == 20:
			open_preferences_dialog()
		else:
			_on_network_menu_id(lid))
	mrow.add_child(lock_menu_btn)

	if Engine.is_editor_hint():
		btn_dock_toggle = Button.new()
		btn_dock_toggle.text = "↗ UnDock"
		btn_dock_toggle.tooltip_text = "UnDock · 메인 뷰포트 탭에서 별도 창으로 떼어내기 / 다시 도킹 (Ctrl+Shift+U)"
		btn_dock_toggle.pressed.connect(func(): editor_dock_toggle_requested.emit())
		mrow.add_child(btn_dock_toggle)

	btn_maximize_view = Button.new()
	btn_maximize_view.toggle_mode = true
	btn_maximize_view.text = "⛶ 크게 보기"
	btn_maximize_view.tooltip_text = "에디터 전체 확장(Distraction-Free) 또는 창 최대화 토글 (Shift+F11)"
	btn_maximize_view.pressed.connect(toggle_maximize_view)
	mrow.add_child(btn_maximize_view)

	btn_viewport_expand = Button.new()
	btn_viewport_expand.toggle_mode = true
	btn_viewport_expand.text = "⛶ 3D 확대"
	btn_viewport_expand.tooltip_text = "MotionStudio 내부 3D 뷰포트만 크게 보기 / 원래 레이아웃 복원 (F11)"
	btn_viewport_expand.pressed.connect(func(): toggle_viewport_expand())
	mrow.add_child(btn_viewport_expand)

	# Hidden compatibility nodes preserved for automated test contracts & legacy callers
	var compat_hidden := HBoxContainer.new()
	compat_hidden.visible = false
	parent.add_child(compat_hidden)
	connect_pill = Button.new()
	connect_pill.text = "Link: Local (Shift+N)"
	connect_pill.pressed.connect(func(): hat_docks.show_connect_dialog())
	compat_hidden.add_child(connect_pill)
	lock_badge = Button.new()
	lock_badge.text = "🔓 UNLOCKED"
	lock_badge.pressed.connect(func():
		if lease_role == "UNLOCKED" and history.file_name != "":
			acquire_file_lock(false)
		elif lease_role == "WRITER":
			extend_file_lock())
	compat_hidden.add_child(lock_badge)
	idle_timeout_picker = OptionButton.new()
	for opt_lbl in ["자동해제 Off", "자동해제 1분", "자동해제 3분", "자동해제 5분", "자동해제 10분", "자동해제 30분"]:
		idle_timeout_picker.add_item(opt_lbl)
	idle_timeout_picker.select(3)
	idle_timeout_picker.item_selected.connect(_on_idle_timeout_selected)
	compat_hidden.add_child(idle_timeout_picker)
	btn_extend_lock = Button.new()
	btn_extend_lock.pressed.connect(extend_file_lock)
	compat_hidden.add_child(btn_extend_lock)
	btn_request_unlock = Button.new()
	btn_request_unlock.pressed.connect(func(): request_file_unlock("편집 권한 요청"))
	compat_hidden.add_child(btn_request_unlock)
	btn_force_steal = Button.new()
	btn_force_steal.pressed.connect(force_steal_file_lock)
	compat_hidden.add_child(btn_force_steal)

func _on_file_menu_id(id: int):
	match id:
		0: action("new")
		1: action("load_history")
		2: action("save_history")
		3:
			action("save_history")
			if allowed("save"):
				action("save")
		4: action("import")
		5: action("export")
		6: action("save")
		7: action("diagnostics")
		9: spawn_additional_studio()
		10: cook_active_v6_character()
		11:
			if is_instance_valid(hat_timeline):
				hat_timeline.save_current_movie_v4()
		12:
			if is_instance_valid(hat_timeline):
				hat_timeline.open_load_movie_dialog()

func _on_edit_menu_id(id: int):
	match id:
		0: action("undo")
		1: action("redo")
		2: trigger_rebuild_all()
		3: open_find_panel()
		4:
			if is_instance_valid(graph_panel):
				graph_panel.begin_rename_selected()
		5:
			if is_instance_valid(graph_panel):
				graph_panel.auto_rename_selected()
		6:
			if is_instance_valid(graph_panel):
				graph_panel.delete_selected()
		7:
			if is_instance_valid(graph_panel):
				graph_panel.focus_review_note()

func _on_view_menu_id(id: int):
	if id >= 100 and id < 100 + HatShortcuts.LAYOUT_PRESETS.size():
		apply_hat_layout(HatShortcuts.LAYOUT_PRESETS[id - 100])
	elif id == 200 and is_instance_valid(graph_panel):
		graph_panel.set_view_mode(graph_panel.ViewMode.GRAPH)
	elif id == 201 and is_instance_valid(graph_panel):
		graph_panel.set_view_mode(graph_panel.ViewMode.FLOW, "")
	elif id == 202 and is_instance_valid(graph_panel):
		graph_panel.set_view_mode(graph_panel.ViewMode.FLOW, graph_panel.state_id)
	elif id == 203 and is_instance_valid(graph_panel):
		graph_panel.organize_layout()
	elif id == 300:
		hat_camera.toggle_tracking()
	elif id == 301:
		zoom_extents_character()
	elif id >= 400 and id < 400 + HatViewportCamera.OVERLAY_KEYS.size():
		var key: String = HatViewportCamera.OVERLAY_KEYS[id - 400][0]
		hat_camera.toggle_overlay(key)
	elif id >= 600 and id < 600 + HatViewportCamera.VIEW_MODE_NAMES.size():
		set_viewport_view_mode(id - 600)
	elif id == 500 and is_instance_valid(quick_action_bar):
		quick_action_bar.visible = not quick_action_bar.visible
	elif id == 501 and is_instance_valid(control_palette_bar):
		control_palette_bar.visible = not control_palette_bar.visible
		if is_instance_valid(btn_palette_toggle):
			btn_palette_toggle.set_pressed_no_signal(control_palette_bar.visible)
	elif id == 502 and is_instance_valid(history_row):
		history_row.visible = not history_row.visible
	elif id == 503 and is_instance_valid(graph_panel) and is_instance_valid(graph_panel.timeline_split):
		graph_panel.set_inspector_visible(not graph_panel.timeline_split.visible)
	elif id == 504 and is_instance_valid(hat_timeline):
		hat_timeline.set_filters_visible(not hat_timeline.filter_scroll.visible)
	elif id == 505:
		action("theme")
	elif id == 506:
		open_preferences_dialog()
	elif id == 510:
		editor_dock_toggle_requested.emit()
	elif id == 511:
		toggle_maximize_view()
	elif id == 512:
		toggle_viewport_expand()
	_sync_chrome_menu_checks()

func _on_playback_menu_id(id: int):
	if id == 10:
		action("replay")
		return
	if id == 11:
		editor_play_main_requested.emit()
		return
	if not is_instance_valid(hat_timeline):
		return
	match id:
		0: hat_timeline.toggle_simulate_pause()
		1: hat_timeline.toggle_simulate_from_root()
		2: hat_timeline.toggle_movie_state()
		3: hat_timeline.stop_all()
		4: hat_timeline.step_backward()
		5: hat_timeline.step_forward()
		6: hat_timeline.go_to_start()
		7: hat_timeline.go_to_end()
		8: hat_timeline.save_current_movie()
		9: hat_timeline.open_load_movie_dialog()

func _on_network_menu_id(id: int):
	match id:
		0: hat_docks.show_connect_dialog()
		1: action("mcp")
		2: refresh_pie_instances()
		3: set_auto_attach(not auto_attach_enabled)
		4: spawn_additional_studio()
		10:
			if lease_role == "UNLOCKED" and history.file_name != "":
				acquire_file_lock(false)
			elif lease_role == "WRITER":
				extend_file_lock()
		11: request_file_unlock("편집 권한 요청")
		12: force_steal_file_lock()

func _build_viewport_toolbar(parent: VBoxContainer):
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	parent.add_child(row)

	phase = label(row, "", 12, "dae7fa")
	phase.size_flags_horizontal = SIZE_EXPAND_FILL
	phase.clip_text = true

	cam_mode_picker = OptionButton.new()
	cam_mode_picker.custom_minimum_size.x = 76
	cam_mode_picker.fit_to_longest_item = false
	cam_mode_picker.clip_text = true
	cam_mode_picker.tooltip_text = "HAT 3D Viewport Camera Mode (T: Toggle Tracking, Y: Zoom Extents)"
	for m_name in HatViewportCamera.MODE_NAMES:
		cam_mode_picker.add_item("Cam: " + m_name)
	cam_mode_picker.select(hat_camera.mode)
	cam_mode_picker.item_selected.connect(func(i): hat_camera.set_mode(i))
	row.add_child(cam_mode_picker)

	var btn_fit := Button.new()
	btn_fit.text = "Fit"
	btn_fit.tooltip_text = "Y: 현재 캐릭터 AABB 전체 맞춤"
	btn_fit.pressed.connect(zoom_extents_character)
	row.add_child(btn_fit)

	display_menu_btn = MenuButton.new()
	display_menu_btn.text = "Disp ▾"
	display_menu_btn.tooltip_text = "3D 뷰 모드 (Textured/X-Ray/Heatmap/Wireframe), 오버레이 (Skeleton/Kawaii Colliders/Axes/Trail/BBox), Camera Tracking (T)"
	_display_menu_popup = display_menu_btn.get_popup()
	_display_menu_popup.add_check_item("Camera Tracking (T)", 300)
	_display_menu_popup.add_separator("View Mode")
	for vm_i in HatViewportCamera.VIEW_MODE_NAMES.size():
		_display_menu_popup.add_radio_check_item("View: " + str(HatViewportCamera.VIEW_MODE_NAMES[vm_i]), 600 + vm_i)
		_display_menu_popup.set_item_checked(_display_menu_popup.get_item_index(600 + vm_i), hat_camera.view_mode == vm_i)
	_display_menu_popup.add_separator("Overlays")
	for i in HatViewportCamera.OVERLAY_KEYS.size():
		var def: Array = HatViewportCamera.OVERLAY_KEYS[i]
		_display_menu_popup.add_check_item(def[1], 400 + i)
		_display_menu_popup.set_item_checked(_display_menu_popup.get_item_index(400 + i), bool(hat_camera.overlays[def[0]]))
	_display_menu_popup.add_separator()
	_display_menu_popup.add_check_item("Quick Event Palette", 501)
	_display_menu_popup.add_check_item("History & Theme Bar", 502)
	_display_menu_popup.add_item("Zoom Extents (Y)", 301)
	_display_menu_popup.id_pressed.connect(_on_view_menu_id)
	row.add_child(display_menu_btn)

	# Keep hidden compatibility overlay buttons so existing overlay bindings remain valid
	var hidden_ov := Control.new()
	hidden_ov.visible = false
	parent.add_child(hidden_ov)
	for pair in [["render_skeleton", "Skel"], ["bone_names", "Names"], ["local_frames", "Axes"], ["extracted_motion", "Trail"], ["world_from_model", "Tripod"], ["bounding_box", "BBox"]]:
		var b := Button.new()
		b.text = pair[1]
		b.toggle_mode = true
		b.button_pressed = bool(hat_camera.overlays[pair[0]])
		var okey: String = pair[0]
		b.toggled.connect(func(on): hat_camera.set_overlay(okey, on))
		hidden_ov.add_child(b)
		overlay_buttons[okey] = b
	btn_palette_toggle = Button.new()
	btn_palette_toggle.text = "Palette"
	btn_palette_toggle.toggle_mode = true
	btn_palette_toggle.button_pressed = false
	btn_palette_toggle.toggled.connect(func(on: bool):
		if is_instance_valid(control_palette_bar):
			control_palette_bar.visible = on
		_sync_chrome_menu_checks())
	hidden_ov.add_child(btn_palette_toggle)

func _sync_overlay_ui(key: String, enabled: bool):
	if overlay_buttons.has(key):
		overlay_buttons[key].set_pressed_no_signal(enabled)
	for pop in [_view_menu_popup, _display_menu_popup]:
		if is_instance_valid(pop):
			for i in HatViewportCamera.OVERLAY_KEYS.size():
				if HatViewportCamera.OVERLAY_KEYS[i][0] == key:
					var idx: int = pop.get_item_index(400 + i)
					if idx >= 0:
						pop.set_item_checked(idx, enabled)
					break

func _sync_chrome_menu_checks():
	var view_popups := [_view_menu_popup, _display_menu_popup]
	for pop in view_popups:
		if not is_instance_valid(pop):
			continue
		for pair in [
			[500, is_instance_valid(quick_action_bar) and quick_action_bar.visible],
			[501, is_instance_valid(control_palette_bar) and control_palette_bar.visible],
			[502, is_instance_valid(history_row) and history_row.visible],
			[503, is_instance_valid(graph_panel) and is_instance_valid(graph_panel.timeline_split) and graph_panel.timeline_split.visible],
			[504, is_instance_valid(hat_timeline) and is_instance_valid(hat_timeline.filter_scroll) and hat_timeline.filter_scroll.visible],
			[300, hat_camera != null and hat_camera.mode == HatViewportCamera.CameraMode.TRACKING],
		]:
			var idx: int = pop.get_item_index(int(pair[0]))
			if idx >= 0:
				pop.set_item_checked(idx, bool(pair[1]))
		if hat_camera != null:
			for vm_i in HatViewportCamera.VIEW_MODE_NAMES.size():
				var vidx: int = pop.get_item_index(600 + vm_i)
				if vidx >= 0:
					pop.set_item_checked(vidx, hat_camera.view_mode == vm_i)
	if is_instance_valid(_network_menu_popup):
		var aidx: int = _network_menu_popup.get_item_index(3)
		if aidx >= 0:
			_network_menu_popup.set_item_checked(aidx, auto_attach_enabled)

func open_preferences_dialog():
	if not is_instance_valid(_prefs_dialog):
		_prefs_dialog = AcceptDialog.new()
		_prefs_dialog.title = "MotionStudio Workspace Preferences"
		_prefs_dialog.min_size = Vector2i(400, 310)
		add_child(_prefs_dialog)
	for c in _prefs_dialog.get_children():
		if c is VBoxContainer:
			c.queue_free()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_prefs_dialog.add_child(box)
	var add_chk := func(lbl: String, cur: bool, cb: Callable):
		var c := CheckBox.new()
		c.text = lbl
		c.button_pressed = cur
		c.toggled.connect(func(on: bool):
			cb.call(on)
			_sync_chrome_menu_checks())
		box.add_child(c)
	add_chk.call("상단 빠른 작업 바 표시 (Quick Action Bar)", is_instance_valid(quick_action_bar) and quick_action_bar.visible, func(on: bool):
		if is_instance_valid(quick_action_bar): quick_action_bar.visible = on)
	add_chk.call("3D 뷰포트 빠른 이벤트 팔레트 (Control Palette)", is_instance_valid(control_palette_bar) and control_palette_bar.visible, func(on: bool):
		if is_instance_valid(control_palette_bar): control_palette_bar.visible = on)
	add_chk.call("이력 · 테마 · 진단 바 표시 (History Bar)", is_instance_valid(history_row) and history_row.visible, func(on: bool):
		if is_instance_valid(history_row): history_row.visible = on)
	add_chk.call("Behavior Scratchpad 속성 도크 표시", is_instance_valid(graph_panel) and is_instance_valid(graph_panel.timeline_split) and graph_panel.timeline_split.visible, func(on: bool):
		if is_instance_valid(graph_panel): graph_panel.set_inspector_visible(on))
	add_chk.call("Timeline 노드 타입 필터 사이드바 표시", is_instance_valid(hat_timeline) and is_instance_valid(hat_timeline.filter_scroll) and hat_timeline.filter_scroll.visible, func(on: bool):
		if is_instance_valid(hat_timeline): hat_timeline.set_filters_visible(on))
	add_chk.call("PIE 캐릭터 자동 연결 (Auto-Attach PIE)", auto_attach_enabled, func(on: bool): set_auto_attach(on))
	var row := HBoxContainer.new()
	box.add_child(row)
	var l := Label.new()
	l.text = "Collab 잠금 유휴 자동 해제:"
	l.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(l)
	var opt := OptionButton.new()
	for opt_lbl in ["사용 안 함", "1분", "3분", "5분", "10분", "30분"]:
		opt.add_item(opt_lbl)
	if is_instance_valid(idle_timeout_picker):
		opt.select(idle_timeout_picker.selected)
	opt.item_selected.connect(func(idx: int):
		if is_instance_valid(idle_timeout_picker):
			idle_timeout_picker.select(idx)
		_on_idle_timeout_selected(idx))
	row.add_child(opt)
	_prefs_dialog.popup_centered()

func _update_connect_pill():
	var narrow_bar: bool = size.x > 20.0 and size.x < 1050.0
	var short_txt := "Link ▾"
	var pill_col := Color.WHITE
	if is_pie_attached():
		short_txt = "LIVE ▾" if narrow_bar else ("LIVE: %s ▾" % live_client.subscribed_id)
		pill_col = Color("5df2c8")
	elif is_instance_valid(hat_timeline) and hat_timeline.is_movie_loaded():
		short_txt = "Movie ▾"
		pill_col = Color("fde578")
	elif mcp.server.is_listening():
		short_txt = "MCP ▾"
		pill_col = Color("4bd7af")
	elif OS.has_feature("web"):
		short_txt = "WebWS ▾"
		pill_col = Color("74f3d0")
	if is_instance_valid(pie_menu_btn):
		pie_menu_btn.text = short_txt
		pie_menu_btn.modulate = pill_col
	if not is_instance_valid(connect_pill):
		return
	if is_pie_attached():
		connect_pill.text = "PIE LIVE: %s (Shift+N)" % live_client.subscribed_id
		connect_pill.modulate = Color("5df2c8")
	elif is_instance_valid(hat_timeline) and hat_timeline.is_movie_loaded():
		connect_pill.text = "Link: Movie .mst (Shift+N)"
		connect_pill.modulate = Color("fde578")
	elif mcp.server.is_listening():
		connect_pill.text = "Link: Remote MCP (Shift+N)"
		connect_pill.modulate = Color("4bd7af")
	elif OS.has_feature("web"):
		connect_pill.text = "Link: Web Bridge / WS"
		connect_pill.modulate = Color("74f3d0")
	else:
		connect_pill.text = "Link: Local (Shift+N)"
		connect_pill.modulate = Color.WHITE

# --- PIE Multi-Instance Live Link & Multi-MotionStudio Concurrent API ---

func is_pie_attached() -> bool:
	return live_client != null and live_client.connected and live_client.subscribed_id != ""

func set_auto_attach(enabled: bool, immediate := true):
	auto_attach_enabled = enabled
	if is_instance_valid(auto_attach_btn):
		auto_attach_btn.set_block_signals(true)
		auto_attach_btn.button_pressed = enabled
		auto_attach_btn.text = "Auto ✓" if enabled else "Auto"
		auto_attach_btn.set_block_signals(false)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color("165a49") if enabled else Color("1d293a")
		sb.border_color = Color("4bd7af") if enabled else Color("344a66")
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(4)
		sb.content_margin_left = 7
		sb.content_margin_right = 7
		sb.content_margin_top = 3
		sb.content_margin_bottom = 3
		auto_attach_btn.add_theme_stylebox_override("normal", sb)
		auto_attach_btn.add_theme_stylebox_override("pressed", sb)
		auto_attach_btn.add_theme_stylebox_override("hover", sb)
	if is_instance_valid(_network_menu_popup):
		var aidx: int = _network_menu_popup.get_item_index(3)
		if aidx >= 0:
			_network_menu_popup.set_item_checked(aidx, enabled)
	if enabled and immediate and not is_pie_attached() and not running and not replaying:
		try_auto_attach_pie()

func try_auto_attach_pie() -> bool:
	if not auto_attach_enabled or is_pie_attached() or running or replaying:
		return false
	if live_client.peer != null:
		return false
	if is_instance_valid(hat_timeline) and hat_timeline.is_movie_loaded():
		return false
	var items := refresh_pie_instances()
	if items.is_empty():
		return false
	# 1. Exact preferred target match (--pie-target=<id> or last manually selected character)
	if preferred_pie_target != "" and preferred_pie_target != "auto":
		for it in items:
			if str(it.id) == preferred_pie_target:
				return attach_pie_instance(str(it.host), int(it.port), str(it.id))
		return false
	# 2. Smart multi-studio distribution: prefer unclaimed PIE instances (subscribers == 0) first!
	var sorted := items.duplicate()
	sorted.sort_custom(func(a, b): return int(a.get("subscribers", 0)) < int(b.get("subscribers", 0)))
	var chosen: Dictionary = sorted[0]
	return attach_pie_instance(str(chosen.host), int(chosen.port), str(chosen.id))

func refresh_pie_instances() -> Array:
	_pie_items.clear()
	if not is_instance_valid(pie_picker):
		return _pie_items
	pie_picker.set_block_signals(true)
	pie_picker.clear()
	pie_picker.add_item("Local (Disconnected)")
	var sessions := HatLiveLinkClient.discover_pie_sessions()
	var selected_idx := 0
	for s in sessions:
		var sport: int = int(s.get("port", 0))
		var scene_lbl: String = str(s.get("scene", "PIE"))
		for inst in s.get("instances", []):
			var iid: String = str(inst.get("id", ""))
			var subs: int = int(inst.get("subscribers", 0))
			var entry := {"host": "127.0.0.1", "port": sport, "id": iid, "scene": scene_lbl, "subscribers": subs}
			_pie_items.append(entry)
			pie_picker.add_item("%s @:%d" % [iid, sport])
			if is_pie_attached() and live_client.port == sport and live_client.subscribed_id == iid:
				selected_idx = _pie_items.size()
	pie_picker.select(selected_idx)
	pie_picker.set_block_signals(false)
	return _pie_items

func _on_pie_picker_selected(idx: int):
	if idx <= 0:
		set_auto_attach(false)
		detach_pie_instance()
		return
	var item_idx := idx - 1
	if item_idx >= 0 and item_idx < _pie_items.size():
		var item: Dictionary = _pie_items[item_idx]
		preferred_pie_target = str(item.id)
		attach_pie_instance(item.host, int(item.port), item.id)

func attach_pie_instance(target_host: String, target_port: int, instance_id: String) -> bool:
	if running:
		action("stop")
	if is_instance_valid(hat_timeline) and hat_timeline.is_movie_loaded():
		hat_timeline.unload_movie()
	if live_client.connected and live_client.host == target_host and live_client.port == target_port:
		live_client.subscribe(instance_id, true)
	else:
		if not live_client.connect_to(target_host, target_port, instance_id):
			status.text = "PIE 연결 실패 (%s:%d)" % [target_host, target_port]
			return false
	status.text = "PIE Live Link 연결 중: %s (%s:%d)" % [instance_id, target_host, target_port]
	hat_docks.log_output("PIE Attach requested: %s @ %s:%d" % [instance_id, target_host, target_port])
	_update_connect_pill()
	return true

func detach_pie_instance():
	var prev_id := live_client.subscribed_id
	live_client.disconnect_link()
	if is_instance_valid(pie_picker):
		pie_picker.set_block_signals(true)
		pie_picker.select(0)
		pie_picker.set_block_signals(false)
	if is_instance_valid(hat_timeline):
		hat_timeline.sync_from_studio()
	if is_instance_valid(graph_panel):
		graph_panel.sync_graph()
	hat_docks.refresh_static(true)
	hat_docks.update_live_telemetry()
	_update_connect_pill()
	if prev_id != "":
		status.text = "PIE Live Link 해제: " + prev_id
		hat_docks.log_output("PIE Detached: " + prev_id)
		pie_link_changed.emit(false, prev_id)

func _on_pie_connected_changed(is_conn: bool):
	if not is_conn:
		if is_instance_valid(hat_timeline):
			hat_timeline.sync_from_studio()
		hat_docks.refresh_static(true)
		_update_connect_pill()
		pie_link_changed.emit(false, "")
	else:
		_update_connect_pill()

func configure_dev_standalone_readonly(enable := true) -> void:
	live_client.read_only_mode = enable
	live_client.host_kind = "standalone_process" if enable else "editor_window"
	live_client.auto_reconnect = enable
	_update_connect_pill()

func has_unsaved_edits() -> bool:
	return history != null and bool(history.dirty)

func _current_local_behavior_info() -> Dictionary:
	var fname := str(history.file_name) if history != null else ""
	var bpath := ProjectSettings.globalize_path(History.DIR.path_join(fname)) if fname != "" else ""
	var doc_id := ""
	if is_instance_valid(builder.actor) and "graph" in builder.actor and builder.actor.graph is Dictionary:
		doc_id = str(builder.actor.graph.get("id", builder.actor.graph.get("document_id", "")))
	if doc_id == "" and fname != "":
		doc_id = fname.get_basename()
	return {
		"behavior_path": bpath,
		"behavior_file": fname,
		"document_id": doc_id,
	}

func _on_pie_detail_received(detail: Dictionary):
	var iid: String = str(detail.get("instance_id", ""))
	runtime_link_warnings.clear()
	runtime_unsaved_edit_protected = false
	runtime_3d_limited = false
	runtime_skeleton_map = {}
	runtime_last_matched_state = {}
	runtime_last_matched_transition = {}

	# 1. Resolve same-PC Behavior path & document ID (NO strict hash match; mismatch allowed with warning)
	var remote_info := {
		"behavior_path": str(detail.get("behavior_path", "")),
		"behavior_file": str(detail.get("behavior_file", "")),
		"document_id": str(detail.get("document_id", "")),
	}
	var local_info := _current_local_behavior_info()
	runtime_doc_match = RuntimeLinkMatcher.evaluate_document_match(local_info, remote_info)

	# Protect unsaved local edits: NEVER overwrite dirty document on attach!
	if has_unsaved_edits():
		runtime_unsaved_edit_protected = true
		var dirty_warn := "미저장 편집 보호: 저장되지 않은 로컬 그래프를 유지하고 읽기 전용으로 연동합니다"
		runtime_link_warnings.append(dirty_warn)
		hat_docks.log_output("[WARN] " + dirty_warn)
	elif not bool(runtime_doc_match.get("matched", true)) and str(remote_info.behavior_file) != "":
		# If local document is empty/clean and remote behavior exists on same PC, prefer loading it in Read-Only mode
		var candidate_file := str(remote_info.behavior_file).get_file()
		if str(local_info.behavior_file) == "" and candidate_file != "" and FileAccess.file_exists(History.DIR.path_join(candidate_file)):
			load_history(candidate_file, true)
			local_info = _current_local_behavior_info()
			runtime_doc_match = RuntimeLinkMatcher.evaluate_document_match(local_info, remote_info)
	if str(runtime_doc_match.get("warning", "")) != "":
		runtime_link_warnings.append(str(runtime_doc_match.warning))
		hat_docks.log_output("[WARN] " + str(runtime_doc_match.warning))
	if live_client.protocol_warning != "":
		runtime_link_warnings.append(live_client.protocol_warning)

	# 2. Skeleton compatibility check -> mismatch degrades 3D preview ONLY (Graph/Flow/Vars stay active)
	var remote_bones: Array = detail.get("bones", []) if detail.get("bones") is Array else []
	var local_skel: Skeleton3D = null
	if is_instance_valid(builder.actor):
		local_skel = builder.actor.get_node_or_null(builder.skeleton_path) as Skeleton3D
		_cached_rig_actor = builder.actor
		_cached_rig = local_skel
	runtime_skeleton_map = RuntimeLinkMatcher.build_skeleton_bone_map(remote_bones, local_skel)
	runtime_3d_limited = bool(runtime_skeleton_map.get("preview_3d_limited", false))
	if runtime_3d_limited and str(runtime_skeleton_map.get("reason", "")) != "":
		runtime_link_warnings.append(str(runtime_skeleton_map.reason))
		hat_docks.log_output("[WARN] " + str(runtime_skeleton_map.reason))

	if is_instance_valid(hat_timeline):
		hat_timeline.live_frames.clear()
		hat_timeline.user_events.clear()
		hat_timeline.set_remote_connected(true)
	if is_instance_valid(graph_panel):
		graph_panel.sync_graph()
	hat_docks.refresh_static(true)
	_update_connect_pill()
	refresh_pie_instances()
	var mode_lbl := "독립 프로세스 · 읽기 전용" if live_client.read_only_mode else "실시간 모니터링"
	var warn_suffix := ("  [경고 %d건]" % runtime_link_warnings.size()) if not runtime_link_warnings.is_empty() else ""
	status.text = "PIE LIVE 연결됨 · %s (%s:%d · %s)%s" % [iid, live_client.host, live_client.port, mode_lbl, warn_suffix]
	hat_docks.log_output("PIE Subscribed: %s (bones=%d, vars=%d, mode=%s, 3d_limited=%s)" % [
		iid, remote_bones.size(), detail.get("variables", {}).size(), mode_lbl, str(runtime_3d_limited)
	])
	pie_link_changed.emit(true, iid)

func mark_viewport_dirty():
	if not is_instance_valid(viewport):
		return
	if viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE

func _sync_viewport_update_mode():
	if not is_instance_valid(viewport):
		return
	var movie_playing: bool = is_instance_valid(hat_timeline) and hat_timeline.playback_state == hat_timeline.PlaybackState.MOVIE_PLAYING
	var want_always: bool = running or replaying or movie_playing
	if want_always != _viewport_always:
		_viewport_always = want_always
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if want_always else SubViewport.UPDATE_ONCE

func _on_pie_frame_received(frame: Dictionary):
	# 1. Mirror live 3D skeleton pose ONLY if skeleton is compatible (bounds-checked bone-name map; never raw external indices)
	if not runtime_3d_limited and not bool(frame.get("_pose_coalesced", false)) and is_instance_valid(builder.actor):
		if _cached_rig_actor != builder.actor or not is_instance_valid(_cached_rig):
			_cached_rig_actor = builder.actor
			_cached_rig = builder.actor.get_node_or_null(builder.skeleton_path) as Skeleton3D
			var rbones: Array = live_client.instance_detail.get("bones", []) if live_client.instance_detail.get("bones") is Array else []
			runtime_skeleton_map = RuntimeLinkMatcher.build_skeleton_bone_map(rbones, _cached_rig)
			runtime_3d_limited = bool(runtime_skeleton_map.get("preview_3d_limited", false))
		if not runtime_3d_limited and is_instance_valid(_cached_rig) and frame.has("pose") and frame.pose is Array:
			RuntimeLinkMatcher.apply_pose_safely(_cached_rig, frame.pose, runtime_skeleton_map)
		if not runtime_3d_limited and frame.has("yaw"):
			builder.actor.rotation.y = float(frame.yaw)
		var cmp_live := get_compare_actor()
		if is_instance_valid(cmp_live):
			if frame.has("yaw"):
				cmp_live.rotation.y = float(frame.yaw)
			if frame.has("state"):
				var st_nm := str(frame.state)
				var ap_cmp: AnimationPlayer = cmp_live.get_node_or_null("AnimationPlayer")
				if ap_cmp and ap_cmp.has_animation(st_nm):
					if ap_cmp.current_animation != st_nm:
						ap_cmp.play(st_nm)
					var anim_len: float = maxf(0.001, ap_cmp.get_animation(st_nm).length)
					var st_t: float = fposmod(float(frame.get("state_time", 0.0)), anim_len) if ap_cmp.get_animation(st_nm).loop_mode != Animation.LOOP_NONE else clampf(float(frame.get("state_time", 0.0)), 0.0, anim_len)
					ap_cmp.seek(st_t, true)
					ap_cmp.pause()
		mark_viewport_dirty()

	# 2. Match State & Transition by GUID -> Unique Name -> Unambiguous Link; unmatched -> "Unknown" & omit highlight only
	var local_graph: Dictionary = builder.actor.graph if (is_instance_valid(builder.actor) and "graph" in builder.actor and builder.actor.graph is Dictionary) else {}
	if not local_graph.is_empty() and frame.has("state"):
		var st_guid := str(frame.get("state_guid", ""))
		var st_name := str(frame.get("state_name", frame.get("state", "")))
		var st_match := RuntimeLinkMatcher.resolve_state(local_graph, st_guid, st_name)
		var prev_match := RuntimeLinkMatcher.resolve_state(local_graph, "", str(frame.get("previous_state", "")))
		var tr_match := RuntimeLinkMatcher.resolve_transition(
			local_graph,
			str(frame.get("winner_guid", "")),
			str(frame.get("winner_name", frame.get("winner", ""))),
			str(frame.get("winner_from", prev_match.get("local_id", ""))),
			str(frame.get("winner_to", st_match.get("local_id", ""))),
			str(frame.get("winner_event", frame.get("event", "")))
		)
		runtime_last_matched_state = st_match
		runtime_last_matched_transition = tr_match
		frame["_matched_state_id"] = str(st_match.local_id)
		frame["_matched_state_display"] = str(st_match.display)
		frame["_matched_transition_id"] = str(tr_match.local_id)
		frame["_matched_transition_display"] = str(tr_match.display)
		if is_instance_valid(graph_panel):
			# If unmatched, pass "" so highlight is omitted without crashing or highlighting wrong node
			graph_panel.set_active_state_display(
				str(st_match.local_id) if bool(st_match.matched) else "",
				str(tr_match.local_id) if bool(tr_match.matched) else ""
			)
	elif is_instance_valid(graph_panel) and frame.has("state"):
		runtime_last_matched_state = {"matched": false, "local_id": "", "display": RuntimeLinkMatcher.UNKNOWN_LABEL, "matched_by": "unknown"}
		runtime_last_matched_transition = {"matched": false, "local_id": "", "display": RuntimeLinkMatcher.UNKNOWN_LABEL, "matched_by": "unknown"}
		frame["_matched_state_display"] = RuntimeLinkMatcher.UNKNOWN_LABEL
		graph_panel.set_active_state_display("", "")

	# 3. Stream live frame into HAT Clip Flow Timeline (supports live view & Shift+Space PIE recording)
	if is_instance_valid(hat_timeline):
		hat_timeline.ingest_live_frame(frame)
	# 4. Update Active Nodes, Node Internal State & Variables docks (zero-alloc variable value sync)
	hat_docks.update_live_telemetry(frame)
	if frame.has("variables") and frame.variables is Dictionary:
		hat_docks.sync_variable_values(frame.variables)

func raise_event_live(event_id: String, target_idx: int = -2) -> bool:
	if event_id == "":
		return false
	if is_pie_attached():
		if live_client.read_only_mode:
			status.text = "읽기 전용 런타임 연동: 이벤트 주입 비활성 (%s)" % event_id
			hat_docks.log_output("[READ_ONLY] raise_event_live blocked: " + event_id)
			return false
		var ok: bool = live_client.raise_event(event_id)
		if ok and is_instance_valid(hat_timeline):
			hat_timeline.record_user_event(event_id)
		status.text = "PIE 이벤트 발송 [%s]: %s" % [live_client.subscribed_id, event_id]
		return ok
	if running and is_instance_valid(builder.actor):
		var eff_idx: int = active_actor_index if target_idx == -2 else target_idx
		var targets: Array = []
		if eff_idx == -1:
			targets = get_all_scene_actors()
		elif eff_idx > 0 and eff_idx <= extra_builders.size():
			var ex_actor = extra_builders[eff_idx - 1].builder.actor
			if is_instance_valid(ex_actor):
				targets.append(ex_actor)
		else:
			targets.append(builder.actor)
		if targets.is_empty():
			return false
		for t_actor in targets:
			if t_actor == builder.actor and builder.actor.graph.edges.has(event_id) and builder.actor.graph.edges[event_id].when == "event":
				perform("event", {"id": event_id}, "UI")
			else:
				t_actor.raise_live_event(event_id)
		if is_instance_valid(hat_timeline):
			hat_timeline.record_user_event(event_id)
		hat_docks.log_output("Local Event Raised (%s): %s" % [str(eff_idx), event_id])
		return true
	return false

func set_variable_live(var_id: String, value) -> bool:
	if var_id == "":
		return false
	if is_pie_attached():
		if live_client.read_only_mode:
			status.text = "읽기 전용 런타임 연동: 라이브 변수 변경 비활성 (%s)" % var_id
			hat_docks.log_output("[READ_ONLY] set_variable_live blocked: " + var_id)
			return false
		var ok: bool = live_client.set_variable(var_id, value)
		status.text = "PIE 변수 변경 [%s]: %s = %s" % [live_client.subscribed_id, var_id, str(value)]
		return ok
	if running and is_instance_valid(builder.actor):
		perform("graph", {"op": "set_var", "id": var_id, "value": value}, "UI")
		hat_docks.log_output("Local Var Set: %s = %s" % [var_id, str(value)])
		return failure.is_empty()
	return false

func snapshot_state_live() -> Dictionary:
	if is_pie_attached():
		live_client.request_snapshot()
		return _local_snapshot
	if is_instance_valid(builder.actor):
		_local_snapshot = builder.actor.get_internal_state()
		hat_docks.log_output("Local Snapshot captured (state=%s, tick=%d)" % [str(_local_snapshot.get("state", "")), int(_local_snapshot.get("tick", 0))])
		status.text = "HAS 내부 상태 스냅샷 저장 완료 (state=%s)" % str(_local_snapshot.get("state", ""))
		return _local_snapshot
	return {}

func restore_state_live() -> bool:
	if _local_snapshot.is_empty():
		status.text = "복원할 내부 상태 스냅샷이 없습니다. 먼저 Snapshot을 누르세요."
		return false
	if is_pie_attached():
		if live_client.read_only_mode:
			status.text = "읽기 전용 런타임 연동: 상태 복원 비활성"
			hat_docks.log_output("[READ_ONLY] restore_state_live blocked")
			return false
		var ok: bool = live_client.restore_snapshot(_local_snapshot)
		hat_docks.log_output("PIE Snapshot restore requested [%s]" % live_client.subscribed_id)
		return ok
	if is_instance_valid(builder.actor):
		var ok: bool = builder.actor.restore_internal_state(_local_snapshot)
		hat_docks.log_output("Local Snapshot restored: " + ("OK" if ok else "FAIL"))
		hat_docks.update_live_telemetry()
		return ok
	return false

func spawn_additional_studio():
	if duplicate_studio_requested.has_connections():
		duplicate_studio_requested.emit(history.file_name)
		return
	# Standalone mode: spawn an independent concurrent MotionStudio Window!
	var win := Window.new()
	win.title = "MotionStudio · Multi-Instance Window (%s)" % live_client.studio_id
	win.size = Vector2i(1360, 860)
	add_child(win)
	var sibling = load("res://addons/motion_studio/map_studio.tscn").instantiate()
	win.add_child(sibling)
	if history.file_name != "":
		sibling.load_history(history.file_name, read_only)
	win.close_requested.connect(win.queue_free)
	win.popup_centered_clamped(Vector2i(1360, 860), 0.92)
	hat_docks.log_output("Spawned additional concurrent MotionStudio window.")

func sync_editor_host_state(docked_in_main: bool, is_maximized: bool) -> void:
	if is_instance_valid(btn_dock_toggle):
		btn_dock_toggle.text = "↗ UnDock" if docked_in_main else "⊞ Dock (메인 탭)"
		btn_dock_toggle.tooltip_text = (
			"UnDock · 현재 메인 뷰포트 탭에 도킹됨 · 클릭해 별도 창으로 떼어내기 (Ctrl+Shift+U)"
			if docked_in_main else
			"Dock · 현재 별도 창(UnDock) 상태 · 클릭해 에디터 메인 뷰포트 탭으로 도킹 (Ctrl+Shift+U)"
		)
	if is_instance_valid(btn_maximize_view):
		btn_maximize_view.set_pressed_no_signal(is_maximized)
		btn_maximize_view.text = "🗗 기본 크기" if is_maximized else "⛶ 크게 보기"

func toggle_maximize_view() -> void:
	if Engine.is_editor_hint():
		editor_maximize_toggle_requested.emit()
		return
	var win := get_window()
	if not is_instance_valid(win):
		return
	var wid := win.get_window_id()
	var currently_max := DisplayServer.window_get_mode(wid) == DisplayServer.WINDOW_MODE_MAXIMIZED
	var target_max := not currently_max
	DisplayServer.window_set_mode(
		DisplayServer.WINDOW_MODE_MAXIMIZED if target_max else DisplayServer.WINDOW_MODE_WINDOWED,
		wid
	)
	if is_instance_valid(btn_maximize_view):
		btn_maximize_view.set_pressed_no_signal(target_max)
		btn_maximize_view.text = "🗗 기본 크기" if target_max else "⛶ 크게 보기"

func is_viewport_expanded() -> bool:
	return _viewport_expanded

func toggle_viewport_expand(force_state = null) -> void:
	var target: bool = (not _viewport_expanded) if force_state == null else bool(force_state)
	if target == _viewport_expanded:
		if is_instance_valid(btn_viewport_expand):
			btn_viewport_expand.set_pressed_no_signal(_viewport_expanded)
		return
	if target:
		_pre_expand_layout_state = {
			"left": is_instance_valid(left_tabs) and left_tabs.visible,
			"editor_right": is_instance_valid(editor_right_hsplit) and editor_right_hsplit.visible,
			"behavior": is_instance_valid(behavior_dock_host) and behavior_dock_host.visible,
			"right": is_instance_valid(right_tabs) and right_tabs.visible,
			"bottom": is_instance_valid(bottom_tabs) and bottom_tabs.visible,
			"quick": is_instance_valid(quick_action_bar) and quick_action_bar.visible,
			"history": is_instance_valid(history_row) and history_row.visible,
		}
		if is_instance_valid(left_tabs): left_tabs.visible = false
		if is_instance_valid(editor_right_hsplit): editor_right_hsplit.visible = false
		if is_instance_valid(behavior_dock_host): behavior_dock_host.visible = false
		if is_instance_valid(right_tabs): right_tabs.visible = false
		if is_instance_valid(bottom_tabs): bottom_tabs.visible = false
		if is_instance_valid(quick_action_bar): quick_action_bar.visible = false
		if is_instance_valid(history_row): history_row.visible = false
		if is_instance_valid(viewport_pane): viewport_pane.visible = true
		_viewport_expanded = true
	else:
		if is_instance_valid(left_tabs): left_tabs.visible = bool(_pre_expand_layout_state.get("left", true))
		if is_instance_valid(editor_right_hsplit): editor_right_hsplit.visible = bool(_pre_expand_layout_state.get("editor_right", true))
		if is_instance_valid(behavior_dock_host): behavior_dock_host.visible = bool(_pre_expand_layout_state.get("behavior", true))
		if is_instance_valid(right_tabs): right_tabs.visible = bool(_pre_expand_layout_state.get("right", true))
		if is_instance_valid(bottom_tabs): bottom_tabs.visible = bool(_pre_expand_layout_state.get("bottom", true))
		if is_instance_valid(quick_action_bar): quick_action_bar.visible = bool(_pre_expand_layout_state.get("quick", false))
		if is_instance_valid(history_row): history_row.visible = bool(_pre_expand_layout_state.get("history", false))
		_viewport_expanded = false
	if is_instance_valid(btn_viewport_expand):
		btn_viewport_expand.set_pressed_no_signal(_viewport_expanded)
		btn_viewport_expand.text = "🗗 3D 복원" if _viewport_expanded else "⛶ 3D 확대"
	mark_viewport_dirty.call_deferred()

func apply_hat_layout(preset_name: String):
	if preset_name not in HatShortcuts.LAYOUT_PRESETS:
		return
	if _viewport_expanded:
		_viewport_expanded = false
		if is_instance_valid(btn_viewport_expand):
			btn_viewport_expand.set_pressed_no_signal(false)
			btn_viewport_expand.text = "⛶ 3D 확대"
	current_layout_preset = preset_name
	if is_instance_valid(layout_picker):
		var idx := HatShortcuts.LAYOUT_PRESETS.find(preset_name)
		if idx >= 0:
			layout_picker.select(idx)

	# Reset baseline visibility
	left_tabs.visible = true
	viewport_pane.visible = true
	behavior_dock_host.visible = true
	right_tabs.visible = true
	bottom_tabs.visible = true

	match preset_name:
		"Default":
			left_tabs.current_tab = 0
			right_tabs.current_tab = 0 # Active Nodes
			bottom_tabs.current_tab = maxi(0, bottom_tabs.get_tab_idx_from_control(hat_timeline))
			bottom_tabs.custom_minimum_size.y = 215
			viewport_pane.custom_minimum_size.x = 340
			behavior_dock_host.custom_minimum_size.x = 360
			main_vsplit.split_offset = 140
			top_hsplit.split_offset = 0
		"Graph Editing":
			left_tabs.current_tab = 1 # Motion & Clips
			right_tabs.current_tab = 1 # Events
			bottom_tabs.current_tab = maxi(0, bottom_tabs.get_tab_idx_from_control(hat_docks.reviews_panel))
			bottom_tabs.custom_minimum_size.y = 140
			viewport_pane.custom_minimum_size.x = 240
			behavior_dock_host.custom_minimum_size.x = 520
			main_vsplit.split_offset = 240
			top_hsplit.split_offset = -120
		"Debug":
			left_tabs.current_tab = 0
			right_tabs.current_tab = 0 # Active Nodes
			bottom_tabs.current_tab = maxi(0, bottom_tabs.get_tab_idx_from_control(hat_docks.internal_state_panel))
			bottom_tabs.custom_minimum_size.y = 245
			viewport_pane.custom_minimum_size.x = 380
			behavior_dock_host.custom_minimum_size.x = 320
			main_vsplit.split_offset = 90
			top_hsplit.split_offset = 40
		"Movie":
			left_tabs.visible = false
			right_tabs.current_tab = 0 # Active Nodes
			bottom_tabs.current_tab = maxi(0, bottom_tabs.get_tab_idx_from_control(hat_timeline))
			bottom_tabs.custom_minimum_size.y = 320
			viewport_pane.custom_minimum_size.x = 460
			behavior_dock_host.custom_minimum_size.x = 260
			main_vsplit.split_offset = -40
			top_hsplit.split_offset = 120
		"Scripting":
			left_tabs.current_tab = 0
			right_tabs.current_tab = 2 # Variables
			bottom_tabs.current_tab = maxi(0, bottom_tabs.get_tab_idx_from_control(hat_docks.script_panel))
			bottom_tabs.custom_minimum_size.y = 230
			viewport_pane.custom_minimum_size.x = 260
			behavior_dock_host.custom_minimum_size.x = 440
			main_vsplit.split_offset = 120
			top_hsplit.split_offset = -80
		"Legacy":
			left_tabs.current_tab = 0
			right_tabs.current_tab = 1 # Events
			bottom_tabs.current_tab = maxi(0, bottom_tabs.get_tab_idx_from_control(hat_timeline))
			bottom_tabs.custom_minimum_size.y = 190
			viewport_pane.custom_minimum_size.x = 360
			behavior_dock_host.custom_minimum_size.x = 360
			main_vsplit.split_offset = 160
			top_hsplit.split_offset = 0

	_apply_responsive_layout()
	_sync_chrome_menu_checks()
	hat_docks.log_output("Layout switched: " + preset_name)
	hat_layout_changed.emit(preset_name)

func _apply_responsive_layout():
	if not is_instance_valid(outer_hsplit) or not is_instance_valid(bottom_tabs):
		return
	var w: float = size.x
	var h: float = size.y
	if w <= 20.0 or h <= 20.0:
		return
	if w >= 1220.0:
		left_tabs.custom_minimum_size.x = 208
		viewport_pane.custom_minimum_size.x = 320
		behavior_dock_host.custom_minimum_size.x = 340
		right_tabs.custom_minimum_size.x = 236
		bottom_tabs.custom_minimum_size.y = clampf(h * 0.23, 180.0, 230.0)
	elif w >= 860.0:
		left_tabs.custom_minimum_size.x = 156
		viewport_pane.custom_minimum_size.x = 220
		behavior_dock_host.custom_minimum_size.x = 240
		right_tabs.custom_minimum_size.x = 186
		bottom_tabs.custom_minimum_size.y = clampf(h * 0.22, 155.0, 200.0)
		main_vsplit.split_offset = 0
		top_hsplit.split_offset = 0
	else:
		left_tabs.custom_minimum_size.x = 124
		viewport_pane.custom_minimum_size.x = 180
		behavior_dock_host.custom_minimum_size.x = 185
		right_tabs.custom_minimum_size.x = 148
		bottom_tabs.custom_minimum_size.y = clampf(h * 0.22, 148.0, 185.0)
		main_vsplit.split_offset = 0
		top_hsplit.split_offset = 0
	_update_connect_pill()
	_refresh_lock_ui()

func focus_gdscript_dock():
	if is_instance_valid(bottom_tabs) and hat_docks != null and is_instance_valid(hat_docks.script_panel):
		bottom_tabs.current_tab = maxi(0, bottom_tabs.get_tab_idx_from_control(hat_docks.script_panel))

func redock_graph_panel():
	if is_instance_valid(graph_panel) and is_instance_valid(behavior_dock_host):
		graph_panel.mount_in_dock(behavior_dock_host)

func zoom_extents_character():
	var actor = builder.actor if is_instance_valid(builder.actor) else null
	var rig: Skeleton3D = actor.get_node_or_null(builder.skeleton_path) as Skeleton3D if is_instance_valid(actor) else null
	hat_camera.zoom_extents_character(actor, rig)
	mark_viewport_dirty()
	status.text = "HAT Y · 현재 캐릭터 AABB 맞춤 완료"

func trigger_rebuild_all() -> Array:
	var issues := hat_docks.run_rebuild_validation()
	bottom_tabs.current_tab = maxi(0, bottom_tabs.get_tab_idx_from_control(hat_docks.rebuild_panel))
	status.text = "Rebuild All (Ctrl+E) · 오류/경고 %d건" % issues.size()
	return issues

func open_find_panel(query := ""):
	bottom_tabs.current_tab = maxi(0, bottom_tabs.get_tab_idx_from_control(hat_docks.find_panel))
	hat_docks.focus_find(query)

func _on_movie_frame_changed(_frame_idx: int, frame_data: Dictionary):
	if is_instance_valid(graph_panel) and frame_data.has("state"):
		graph_panel.set_active_state_display(str(frame_data.state), str(frame_data.get("winner", "")))
	hat_docks.update_live_telemetry(frame_data)
	_update_connect_pill()
	mark_viewport_dirty()

func _on_viewport_gui_input(event: InputEvent):
	if replaying:
		return
	var consumed := hat_camera.handle_viewport_gui_input(event, running)
	if consumed:
		if event is InputEventMouseButton and event.pressed:
			screen.grab_focus()
		mark_viewport_dirty()
		screen.accept_event()

# --- HAT Asset/Scene Tree Depth Expand (0-9 / `) & Re-Sort (F3) ---

func expand_tree_depth(max_depth: int):
	var root_item := tree.get_root()
	if not root_item:
		return
	_set_tree_depth_recursive(root_item, -1, max_depth)
	status.text = "Scene Tree Depth = %d" % max_depth

func _set_tree_depth_recursive(item: TreeItem, depth: int, max_depth: int):
	if depth >= 0:
		item.collapsed = (depth >= max_depth)
	var child := item.get_first_child()
	while child:
		_set_tree_depth_recursive(child, depth + 1, max_depth)
		child = child.get_next()

func resort_scene_tree():
	refresh()
	status.text = "Scene Tree Re-Sorted (F3)"

# --- HAT Selection History (X: Back, C: Parent, V: Forward) ---

func select_previous_state():
	if selection_cursor <= 0 or selection_history.is_empty():
		return
	selection_cursor -= 1
	_navigating_history = true
	select_state(selection_history[selection_cursor], true)
	_navigating_history = false

func select_next_state():
	if selection_cursor + 1 >= selection_history.size():
		return
	selection_cursor += 1
	_navigating_history = true
	select_state(selection_history[selection_cursor], true)
	_navigating_history = false

func select_parent_node():
	if is_instance_valid(graph_panel):
		graph_panel.flow_root_state = ""
		if graph_panel.view_mode == graph_panel.ViewMode.FLOW:
			graph_panel.flow_canvas.rebuild_layout()
			graph_panel.flow_canvas.zoom_extents(false)
		else:
			graph_panel.zoom_extents_all()
	status.text = "Selected Parent StateMachine (C)"

func _exit_tree():
	if suppress_exit_cleanup:
		return
	if lease_role == "WRITER" and history.file_name != "":
		release_file_lock("studio_closed")
	live_client.disconnect_link()
	mcp.stop()
	replay_client.stop()
	if not original.is_empty():
		original.viewport.free()

func _is_text_focus() -> bool:
	var fo := get_viewport().gui_get_focus_owner()
	if not is_instance_valid(fo) or not fo.is_visible_in_tree():
		return false
	if fo is LineEdit:
		return fo.editable
	return fo is TextEdit or fo is CodeEdit

func _shortcut_input(event):
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.keycode == KEY_ESCAPE:
		if replaying:
			finish_replay()
			get_viewport().set_input_as_handled()
			return
		if _is_text_focus():
			get_viewport().gui_release_focus()
			get_viewport().set_input_as_handled()
			return
		return
	if _is_text_focus():
		return
	if replaying:
		return

	var code: int = event.physical_keycode if event.physical_keycode else event.keycode
	var ctrl: bool = event.ctrl_pressed
	var shift: bool = event.shift_pressed
	var alt: bool = event.alt_pressed

	# Global HAT shortcuts (always active)
	if code == KEY_F1 and not ctrl and not alt:
		HatShortcuts.show_dialog(self)
		get_viewport().set_input_as_handled()
		return
	if code == KEY_F11 and not ctrl and not alt:
		if shift:
			toggle_maximize_view()
		else:
			toggle_viewport_expand()
		get_viewport().set_input_as_handled()
		return
	if code == KEY_U and ctrl and shift and not alt and Engine.is_editor_hint():
		editor_dock_toggle_requested.emit()
		get_viewport().set_input_as_handled()
		return
	if ctrl and not alt:
		match code:
			KEY_Z:
				if shift:
					if is_instance_valid(graph_panel):
						graph_panel.zoom_extents_selected()
				else:
					action("undo")
				get_viewport().set_input_as_handled()
				return
			KEY_Y:
				action("redo")
				get_viewport().set_input_as_handled()
				return
			KEY_E:
				trigger_rebuild_all()
				get_viewport().set_input_as_handled()
				return
			KEY_F:
				open_find_panel()
				get_viewport().set_input_as_handled()
				return
			KEY_N:
				action("new")
				get_viewport().set_input_as_handled()
				return
			KEY_O:
				action("load_history")
				get_viewport().set_input_as_handled()
				return
			KEY_S:
				action("save_history")
				if shift and allowed("save"):
					action("save")
				get_viewport().set_input_as_handled()
				return
			KEY_A:
				if is_instance_valid(graph_panel):
					if shift:
						graph_panel.select_all_transitions()
					else:
						graph_panel.select_all_nodes()
				get_viewport().set_input_as_handled()
				return
			KEY_SPACE:
				if is_instance_valid(hat_timeline):
					hat_timeline.toggle_simulate_from_root()
				get_viewport().set_input_as_handled()
				return
			KEY_BRACKETLEFT:
				if is_instance_valid(hat_timeline):
					hat_timeline.go_to_start()
				get_viewport().set_input_as_handled()
				return
			KEY_BRACKETRIGHT:
				if is_instance_valid(hat_timeline):
					hat_timeline.go_to_end()
				get_viewport().set_input_as_handled()
				return

	if shift and not ctrl and not alt:
		match code:
			KEY_SPACE:
				if is_instance_valid(hat_timeline):
					hat_timeline.toggle_movie_state()
				get_viewport().set_input_as_handled()
				return
			KEY_N:
				hat_docks.show_connect_dialog()
				get_viewport().set_input_as_handled()
				return
			KEY_A:
				if is_instance_valid(graph_panel):
					graph_panel.select_all_states()
				get_viewport().set_input_as_handled()
				return
			KEY_Z:
				if is_instance_valid(graph_panel):
					graph_panel.zoom_extents_all()
				get_viewport().set_input_as_handled()
				return
			KEY_F:
				if is_instance_valid(graph_panel):
					graph_panel.set_view_mode(graph_panel.ViewMode.FLOW, graph_panel.state_id)
				get_viewport().set_input_as_handled()
				return
			KEY_E:
				right_tabs.current_tab = 1 # Events dock
				get_viewport().set_input_as_handled()
				return
			KEY_V:
				right_tabs.current_tab = 2 # Variables dock
				get_viewport().set_input_as_handled()
				return
			KEY_C:
				left_tabs.visible = true
				left_tabs.current_tab = 0 # Characters & Scene
				get_viewport().set_input_as_handled()
				return
			KEY_DELETE:
				if is_instance_valid(graph_panel):
					graph_panel.delete_selected()
				get_viewport().set_input_as_handled()
				return

	if alt and not ctrl and not shift and code == KEY_Z:
		if is_instance_valid(graph_panel):
			graph_panel.zoom_extents_selected()
		get_viewport().set_input_as_handled()
		return

	# Unmodified HAT shortcuts
	if not ctrl and not shift and not alt:
		# Allow character gameplay keys (e.g. WASD/X/C) to pass through when playing in INPUT_CONTROL mode
		var gameplay_owns_key := false
		if running and hat_camera.mode == HatViewportCamera.CameraMode.INPUT_CONTROL and is_instance_valid(builder.actor):
			var kname := OS.get_keycode_string(code)
			if kname != "Space" and builder.actor.accepts_key(kname):
				gameplay_owns_key = true
		match code:
			KEY_SPACE:
				if is_instance_valid(hat_timeline):
					hat_timeline.toggle_simulate_pause()
				get_viewport().set_input_as_handled()
				return
			KEY_BRACKETLEFT:
				if is_instance_valid(hat_timeline):
					hat_timeline.step_backward()
				get_viewport().set_input_as_handled()
				return
			KEY_BRACKETRIGHT:
				if is_instance_valid(hat_timeline):
					hat_timeline.step_forward()
				get_viewport().set_input_as_handled()
				return
			KEY_T:
				if not gameplay_owns_key:
					hat_camera.toggle_tracking()
					status.text = "HAT Camera Mode: " + HatViewportCamera.MODE_NAMES[hat_camera.mode]
					get_viewport().set_input_as_handled()
					return
			KEY_Y:
				if not gameplay_owns_key:
					zoom_extents_character()
					get_viewport().set_input_as_handled()
					return
			KEY_G:
				if not gameplay_owns_key and is_instance_valid(graph_panel):
					graph_panel.set_view_mode(graph_panel.ViewMode.GRAPH)
					get_viewport().set_input_as_handled()
					return
			KEY_F:
				if not gameplay_owns_key and is_instance_valid(graph_panel):
					graph_panel.set_view_mode(graph_panel.ViewMode.FLOW, "")
					get_viewport().set_input_as_handled()
					return
			KEY_F2:
				if is_instance_valid(graph_panel):
					graph_panel.begin_rename_selected()
				get_viewport().set_input_as_handled()
				return
			KEY_F3:
				resort_scene_tree()
				get_viewport().set_input_as_handled()
				return
			KEY_R:
				if not gameplay_owns_key and is_instance_valid(graph_panel):
					graph_panel.auto_rename_selected()
					get_viewport().set_input_as_handled()
					return
			KEY_N:
				if not gameplay_owns_key and is_instance_valid(graph_panel):
					graph_panel.focus_review_note()
					get_viewport().set_input_as_handled()
					return
			KEY_DELETE:
				if is_instance_valid(graph_panel):
					graph_panel.delete_selected()
				get_viewport().set_input_as_handled()
				return
			KEY_X:
				if not gameplay_owns_key:
					select_previous_state()
					get_viewport().set_input_as_handled()
					return
			KEY_C:
				if not gameplay_owns_key:
					select_parent_node()
					get_viewport().set_input_as_handled()
					return
			KEY_V:
				if not gameplay_owns_key:
					select_next_state()
					get_viewport().set_input_as_handled()
					return
			KEY_QUOTELEFT:
				if not gameplay_owns_key:
					expand_tree_depth(0)
					get_viewport().set_input_as_handled()
					return
			_:
				if not gameplay_owns_key and code >= KEY_0 and code <= KEY_9:
					expand_tree_depth(code - KEY_0)
					get_viewport().set_input_as_handled()
					return

func reset_map():
	clear_scene_characters()
	if is_instance_valid(world):
		world.free()
	if is_instance_valid(camera):
		camera.free()
	world = Node3D.new()
	world.name = "Map"
	viewport.add_child(world)
	camera = Camera3D.new()
	viewport.add_child(camera)
	camera.position = Vector3(2.1, 1.75, -3.45)
	camera.look_at(Vector3.UP, Vector3.UP)
	camera.current = true
	hat_camera.attach_viewport(viewport, screen)
	hat_camera.clear_trail()
	simulation = {}
	elapsed = 0
	pending_drag = Vector2.ZERO
	assets.deselect_all()
	clips.clear()
	slots.clear()
	speed.clear()
	running = false
	builder = Builder.new()
	_cached_rig_actor = null
	_cached_rig = null
	last_file = ""
	failure = ""
	state_notes.clear()
	selection_history.clear()
	selection_cursor = -1
	status.text = "빈 맵  ·  장면에 추가할 항목을 선택하세요. (F1: HAT 단축키 목록)"
	refresh()
	mark_viewport_dirty()

func allowed(id: String) -> bool:
	if running:
		return id in ["input", "orbit", "zoom", "stop", "graph", "event"]
	match id:
		"floor": return not world.has_node("Ground")
		"section": return is_instance_valid(sections)
		"lighting": return not world.has_node("KeyLight")
		"camera": return not world.has_node("FollowCamera")
		"character": return not builder.actor
		"bind", "speed", "graph", "rig": return is_instance_valid(builder.actor)
		"save": return world.get_child_count() > 0
		"play": return world.has_node("Ground") and world.has_node("FollowCamera") and builder.actor != null and builder.bindings.size() == builder.slots().size() and builder.actor.ready_to_play()
	return false

func refresh_buttons():
	if is_instance_valid(sections):
		sections.disabled = running or replaying or read_only
	controls.text = builder.actor.controls_hint() if builder.actor and builder.actor.has_method("controls_hint") else "WASD 이동   Shift 걷기\nSpace 시뮬레이션   우클릭 시점"
	for id in buttons:
		if id not in History.TITLES:
			continue
		buttons[id].disabled = replaying or (read_only and id != "graph") or not allowed(id)
		buttons[id].tooltip_text = history.style.tips[id]
	if assets.get_selected_items().is_empty():
		buttons.character.disabled = true
	if clips.get_selected_items().is_empty() or slots.get_selected_items().is_empty():
		buttons.bind.disabled = true
	speed.editable = allowed("speed") and not replaying and not read_only
	for list in [assets, slots, clips]:
		list.mouse_filter = MOUSE_FILTER_IGNORE if replaying else MOUSE_FILTER_STOP

func select_state(id: String, select_graph: bool):
	if not state_rows.has(id):
		return
	if not _navigating_history:
		if selection_cursor < 0 or selection_cursor >= selection_history.size() or selection_history[selection_cursor] != id:
			selection_history.resize(selection_cursor + 1)
			selection_history.append(id)
			selection_cursor = selection_history.size() - 1
	var index: int = builder.slots().find(id)
	if index >= 0 and not slots.is_selected(index):
		slots.select(index)
		slots.ensure_current_is_visible()
	if tree.get_selected() != state_rows[id]:
		tree.set_block_signals(true)
		state_rows[id].select(0)
		tree.set_block_signals(false)
	# Clear stale text focus when selecting a state from Graph/Tree/List so HAT hotkeys stay responsive
	if _is_text_focus():
		get_viewport().gui_release_focus()
	if select_graph and is_instance_valid(graph_panel) and graph_panel.is_active_view():
		graph_panel.focus_state(id, true)
	if not running and is_instance_valid(builder.actor):
		var ap: AnimationPlayer = builder.actor.get_node_or_null("AnimationPlayer")
		if ap and ap.has_animation(id):
			ap.play(id)
			ap.seek(0.0, true)
			ap.pause()
			_sync_compare_preview()
			mark_viewport_dirty()

func refresh():
	refresh_buttons()
	buttons.undo.disabled = replaying or history.position == 0
	buttons.redo.disabled = replaying or history.position == history.steps.size()
	buttons.new.text = "재생 중단" if replaying else "빈 맵"
	buttons.replay.disabled = replaying or history.position == 0
	buttons.import.disabled = replaying or running or read_only
	buttons.export.disabled = replaying or running or read_only or not allowed("play")
	for id in ["save_history", "load_history", "theme", "mcp"]:
		buttons[id].disabled = replaying
	if read_only:
		buttons.save_history.disabled = true
		buttons.theme.disabled = true
	buttons.mcp.text = "MCP 연결" if mcp.server.is_listening() else "MCP 꺼짐"
	_update_connect_pill()
	selection.disabled = replaying
	selection.clear()
	selection.add_item("0    빈 맵")
	for i in history.steps.size():
		var entry: Dictionary = history.steps[i]
		var key: String = entry.tool.trim_prefix("map_")
		selection.add_item("%02d    %s   ·   %s%s" % [i + 1, describe(key, entry.arguments), entry.source, "   (다시 실행)" if i >= history.position else ""])
	selection.select(history.position)
	selection.tooltip_text = history.file_name
	state_rows.clear()
	tree.clear()
	var root := tree.create_item()
	var item := tree.create_item(root)
	item.set_text(0, world.name)
	for node in world.get_children():
		var row := tree.create_item(item)
		row.set_text(0, node.name)
		if node == builder.actor:
			var branch := tree.create_item(row)
			branch.set_text(0, "동작 상태")
			for id in builder.slots():
				var state := tree.create_item(branch)
				state.set_text(0, builder.actor.graph.nodes[id].name + " · " + id)
				state.set_metadata(0, id)
				state_rows[id] = state
			for child in node.get_children():
				tree.create_item(row).set_text(0, child.name)
	var selected := slots.get_selected_items()
	slots.clear()
	for slot in builder.slots():
		var slot_title: String = builder.actor.graph.nodes[slot].name if builder.actor else slot
		slots.add_item(slot_title + "   ·   " + str(builder.bindings.get(slot, "—")))
	if selected.size() and selected[0] < slots.item_count:
		select_state(builder.slots()[selected[0]], false)
	if is_instance_valid(graph_panel) and graph_panel.is_active_view():
		graph_panel.sync_graph()
	if builder.actor:
		if not clips.item_count:
			var names: Array = builder.manifest.clips.keys()
			names.sort()
			for clip in names:
				clips.add_item(clip)
		speed.text = String.num(builder.actor.run_speed, 3)
		info.text = "달리기 속도 (m/s)   ·   본 %d개" % builder.actor.get_node(builder.skeleton_path).get_bone_count()
		# Auto-apply Viewers overlays declared by the behavior document
		var vspec: Array = builder.actor.graph.get("viewers", {}).get("enabled", [])
		var vsig := str(history.file_name) + "|" + str(vspec)
		if not vspec.is_empty() and vsig != _last_viewers_sig:
			_last_viewers_sig = vsig
			for ovk in hat_camera.overlays.keys():
				var want_on := str(ovk) in vspec or str(ovk) == "display_mesh"
				hat_camera.set_overlay(str(ovk), want_on)
				if overlay_buttons.has(ovk) and is_instance_valid(overlay_buttons[ovk]):
					overlay_buttons[ovk].set_pressed_no_signal(want_on)
		elif history.file_name != "" and not _last_viewers_sig.begins_with(history.file_name + "|"):
			_last_viewers_sig = vsig
		# Sync Rig Swap picker to active character asset
		if is_instance_valid(rig_swap_picker):
			var active_asset: String = builder.folder.get_file()
			for r_idx in rig_swap_picker.item_count:
				if rig_swap_picker.get_item_text(r_idx) == active_asset:
					rig_swap_picker.select(r_idx)
					break
		# Sync AnimSet / AnimBundle quick picker
		if is_instance_valid(anim_set_picker):
			anim_set_picker.clear()
			var sets_map: Dictionary = builder.actor.graph.get("animation_sets", {})
			var bundles_map: Dictionary = builder.actor.graph.get("animation_bundles", builder.actor.graph.get("anim_bundles", {}))
			var cur_set := str(builder.actor.graph.get("active_anim_set", ""))
			var cur_bundle := str(builder.actor.graph.get("active_anim_bundle", ""))
			for sname in sets_map:
				anim_set_picker.add_item("Set: " + str(sname))
				anim_set_picker.set_item_metadata(anim_set_picker.item_count - 1, {"kind": "set", "name": str(sname)})
				if str(sname) == cur_set:
					anim_set_picker.select(anim_set_picker.item_count - 1)
			for bname in bundles_map:
				anim_set_picker.add_item("Bundle: " + str(bname))
				anim_set_picker.set_item_metadata(anim_set_picker.item_count - 1, {"kind": "bundle", "name": str(bname)})
				if str(bname) == cur_bundle:
					anim_set_picker.select(anim_set_picker.item_count - 1)
			if anim_set_picker.item_count == 0:
				anim_set_picker.add_item("(Anim Set / Bundle 없음)")
			anim_set_picker.disabled = (sets_map.is_empty() and bundles_map.is_empty())
	else:
		info.text = "캐릭터를 먼저 배치하세요."
	status.tooltip_text = status.text
	if is_instance_valid(hat_timeline):
		hat_timeline.sync_from_studio()
	hat_docks.refresh_static()
	hat_docks.update_live_telemetry()
	_refresh_control_palette()
	mark_viewport_dirty()

func describe(id: String, args: Dictionary) -> String:
	match id:
		"graph":
			if args.op == "controls": return "입력 · 동작 설정"
			if args.op == "bones": return "물리 본 매핑"
			return "그래프 · " + args.op + " " + str(args.get("id", ""))
		"event": return "이벤트 · " + args.id
		"bind": return args.slot + "  ·  " + args.clip
		"character": return args.asset + " 배치"
		"rig": return "물리 리그 연결 · " + (str(args.ragdoll) if args.has("ragdoll") else str(args.sha256).left(10))
		"section": return args.id + " 배치"
		"speed": return "%.2f m/s" % args.value
		"input": return args.key + (" 누르기" if args.down else " 떼기")
	return History.TITLES[id]

func choose_rig(panel = null):
	var dialog := FileDialog.new()
	(panel if panel else self).add_child(dialog)
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.title = "물리 리그 가져오기 · MotionStudio JSON 또는 UE PhysicsProfile.json"
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters = PackedStringArray(["*.json ; MotionStudio / UE Physics Profile"])
	dialog.canceled.connect(dialog.queue_free)
	dialog.file_selected.connect(func(path):
		dialog.queue_free()
		import_rig(path, panel)
		if is_instance_valid(panel) and panel.visible:
			panel.status.text = status.text)
	dialog.popup_centered_clamped(Vector2i(800, 550))

func import_rig(path: String, panel = null):
	if not allowed("rig") or read_only or replaying:
		return
	var result := RigImport.convert(path)
	if result.has("error"):
		status.text = "리그 가져오기 실패 · " + str(result.error)
		status.tooltip_text = status.text
		return
	var stored := RigImport.store_rig(result.json)
	if stored.has("error"):
		status.text = stored.error
		return
	perform("rig", stored, "UI")
	if failure:
		return
	var problem := builder.bone_error(builder.actor.graph.get("bones", {}))
	status.text = "리그 연결 · 시뮬레이션 본 %d개" % builder.rig_slots().size()
	if problem:
		status.text += " · " + problem
	if panel:
		panel.finish()
		graph_panel.mapping = null
	else:
		action("graph")
	graph_panel.open_mapping()
	if is_instance_valid(graph_panel.mapping):
		var tabs = graph_panel.mapping.tabs
		tabs.current_tab = tabs.get_tab_count() - (2 if problem else 1)

func import_glb(path: String):
	var input := FileAccess.open(path, FileAccess.READ)
	if not input or input.get_length() > 268435456:
		status.text = "256 MiB 이하의 GLB 파일을 선택하세요."
		return
	input.close()
	var asset := path.get_file().get_basename().validate_filename().left(70) + "-" + FileAccess.get_sha256(path).left(12)
	var folder := Builder.ROOT.path_join(asset)
	var trial := Builder.new()
	var check := Node3D.new()
	var ok := trial.load_glb(check, path)
	check.free()
	if not ok:
		status.text = trial.error if trial.error else "GLB 파일을 읽지 못했습니다."
		return
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder)) != OK:
		status.text = "에셋 경로를 만들 수 없습니다."
		return
	var dst := folder + "/rig.glb"
	if not FileAccess.file_exists(dst) and DirAccess.copy_absolute(path, ProjectSettings.globalize_path(dst)) != OK:
		status.text = "GLB 저장 실패"
		return
	if FileAccess.get_sha256(dst) != FileAccess.get_sha256(path):
		status.text = "캐시가 원본과 다릅니다. 기존 파일은 유지됩니다."
		return
	assets.clear()
	for key in Builder.catalog():
		assets.add_item(key)
		if key == asset:
			assets.select(assets.item_count - 1)
	status.text = "가져오기 완료 · " + asset + " · 클립 " + str(trial.imported_clips.size()) + "개 · 미터 단위"
	refresh_buttons()

func export_project(parent: String):
	if not allowed("play") or replaying:
		return
	if builder.actor.physics_asset:
		var problem := builder.bone_error(builder.actor.graph.get("bones", {}))
		if problem:
			status.text = problem
			return
	var output := parent.path_join("MotionProject")
	var dest := parent.path_join(".MotionProject-" + str(Time.get_ticks_usec()))
	if DirAccess.dir_exists_absolute(output) or FileAccess.file_exists(output) or DirAccess.dir_exists_absolute(dest):
		status.text = "MotionProject 폴더가 이미 있습니다. 다른 위치를 선택하세요."
		return
	var scene := builder.pack(world)
	if not scene or DirAccess.make_dir_recursive_absolute(dest + "/runtime") != OK:
		status.text = "독립 프로젝트 폴더 생성 실패"
		return
	var scripts := ["runtime/character_controller.gd", "runtime/motion_graph.gd", "runtime/pose_modifier.gd"]
	scripts.append_array(["runtime/locomotion.gd", "runtime/physics_rig.gd", "runtime/physics_profile.gd"])
	if builder.actor.physics_asset:
		scripts.append(builder.actor.physics_asset.trim_prefix("res://"))
	for rel in scripts:
		DirAccess.make_dir_recursive_absolute(dest.path_join(rel).get_base_dir())
		if DirAccess.copy_absolute(ProjectSettings.globalize_path("res://" + rel), dest.path_join(rel)) != OK:
			status.text = "런타임 복사 실패 · " + rel
			return
	if ResourceSaver.save(scene, dest + "/Main.scn", ResourceSaver.FLAG_COMPRESS) != OK:
		status.text = "장면 저장 실패"
		return
	var config := ConfigFile.new()
	config.set_value("application", "config/name", "MotionProject")
	config.set_value("application", "run/main_scene", "res://Main.scn")
	config.set_value("rendering", "renderer/rendering_method", "gl_compatibility")
	if config.save(dest + "/project.godot") != OK:
		status.text = "프로젝트 설정 저장 실패"
		return
	if DirAccess.rename_absolute(dest, output) != OK:
		status.text = "내보내기 마무리 실패 · " + dest
		return
	status.text = "독립 실행 프로젝트 저장 · " + output
	print("EXPORTED=", output)

func save_map():
	var packed := builder.pack(world)
	if packed == null:
		failure = builder.error
		return
	var folder := "res://Maps/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	var index := 1
	while FileAccess.file_exists(folder + "Map_%03d.scn" % index):
		index += 1
	var file := folder + "Map_%03d.scn" % index
	var temp := file.get_basename() + ".tmp.scn"
	if ResourceSaver.save(packed, temp, ResourceSaver.FLAG_COMPRESS) != OK or not ResourceLoader.load(temp, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) or DirAccess.rename_absolute(ProjectSettings.globalize_path(temp), ProjectSettings.globalize_path(file)) != OK:
		failure = "파일 저장 실패 · " + file
		return
	last_file = file
	status.text = "저장 완료   " + ProjectSettings.globalize_path(file)
	print("MAP=", file)

func apply_step(id: String, args: Dictionary, export_file := false) -> bool:
	failure = ""
	if not History.valid(id, args) or not allowed(id):
		failure = "실행 조건이나 인수를 확인하세요 · " + id
		return false
	var actor = builder.actor
	status.text = describe(id, args)
	match id:
		"floor": builder.add_floor(world)
		"section":
			if not builder.add_section(world, args.id): failure = builder.error
		"lighting": builder.add_light(world)
		"character":
			if not args.asset in Builder.catalog(): failure = "등록되지 않은 에셋입니다."
			elif not builder.add_actor(world, args.asset): failure = builder.error
		"rig":
			if not builder.attach_rig(str(args.get("ragdoll", args.get("sha256", "")))): failure = builder.error
		"bind":
			if not builder.manifest.clips.has(args.clip): failure = "선택한 클립이 없습니다."
			elif not builder.bind_motion(args.slot, args.clip): failure = builder.error
		"camera":
			builder.add_camera(world)
			if actor and actor.graph.get("settings", {}).has("yaw"): actor.frame_camera()
		"graph":
			if not builder.edit_graph(args): failure = builder.error
			elif args.op == "controls" and args.settings.has("yaw") and world.has_node("FollowCamera"): actor.frame_camera()
			if failure.is_empty() and is_instance_valid(get_compare_actor()):
				compare_builder.edit_graph(args)
		"event":
			if not actor.graph.edges.has(args.id) or actor.graph.edges[args.id].when != "event": failure = "이벤트 전이가 없습니다."
			else:
				actor.trigger = args.id
				if is_instance_valid(get_compare_actor()):
					get_compare_actor().trigger = args.id
		"speed":
			actor.run_speed = float(args.value)
			if is_instance_valid(get_compare_actor()):
				get_compare_actor().run_speed = float(args.value)
		"save":
			if export_file: save_map()
		"play":
			if actor.physics_asset:
				failure = builder.bone_error(actor.graph.get("bones", {}))
				if failure: return false
			running = true
			input_log = []
			var cam: Camera3D = world.get_node("FollowCamera")
			simulation = {"actor": actor.transform, "camera": cam.transform, "fov": cam.fov, "near": cam.near, "far": cam.far}
			var cmp := get_compare_actor()
			if is_instance_valid(cmp) or not extra_builders.is_empty():
				if is_instance_valid(cmp):
					simulation["compare_actor"] = cmp.transform
				var ex_xfs := []
				for ex in extra_builders:
					ex_xfs.append(ex.builder.actor.transform if is_instance_valid(ex.builder.actor) else Transform3D.IDENTITY)
				simulation["extra_actors"] = ex_xfs
				hat_camera.user_overriding_play_camera = true
				hat_camera.mode = HatViewportCamera.CameraMode.TRACKING
			elif not hat_camera.user_overriding_play_camera:
				hat_camera.mode = HatViewportCamera.CameraMode.INPUT_CONTROL
				if is_instance_valid(cam_mode_picker):
					cam_mode_picker.select(hat_camera.mode)
			hat_camera.clear_trail()
			if "external_camera_override" in actor:
				actor.external_camera_override = (hat_camera.mode != HatViewportCamera.CameraMode.INPUT_CONTROL)
			actor.start()
			actor.trace_enabled = true
			if is_instance_valid(cmp):
				cmp.start()
				cmp.trace_enabled = false
			for ex in extra_builders:
				if is_instance_valid(ex.builder.actor):
					ex.builder.actor.start()
					ex.builder.actor.trace_enabled = false
			get_viewport().gui_release_focus()
		"input":
			if active_actor_index == -1:
				for a in get_all_scene_actors():
					a.set_key(args.key, args.down)
			elif active_actor_index > 0 and active_actor_index <= extra_builders.size():
				var ex_a = extra_builders[active_actor_index - 1].builder.actor
				if is_instance_valid(ex_a):
					ex_a.set_key(args.key, args.down)
			else:
				actor.set_key(args.key, args.down)
				if is_instance_valid(get_compare_actor()):
					get_compare_actor().set_key(args.key, args.down)
		"orbit":
			actor.orbit -= args.x * 0.006
			actor.elevation = clampf(actor.elevation + args.y * 0.005, -0.1, 1.15)
		"zoom": actor.distance = clampf(actor.distance + args.direction * 0.35, 1.7, 9)
		"stop":
			running = false
			if is_instance_valid(actor) and "external_camera_override" in actor:
				actor.external_camera_override = false
			actor.stop()
			actor.transform = simulation.actor
			var cmp_stop := get_compare_actor()
			if is_instance_valid(cmp_stop):
				cmp_stop.stop()
				if simulation.has("compare_actor"):
					cmp_stop.transform = simulation.compare_actor
				cmp_stop.get_node("Model").position = Vector3.ZERO
			var ex_saved: Array = simulation.get("extra_actors", [])
			for ei in extra_builders.size():
				var ex_act = extra_builders[ei].builder.actor
				if is_instance_valid(ex_act):
					ex_act.stop()
					if ei < ex_saved.size():
						ex_act.transform = ex_saved[ei]
					var ex_m: Node = ex_act.get_node_or_null("Model")
					if is_instance_valid(ex_m) and ex_m is Node3D:
						(ex_m as Node3D).position = Vector3.ZERO
			world.get_node("FollowCamera").transform = simulation.camera
			world.get_node("FollowCamera").set_perspective(simulation.fov, simulation.near, simulation.far)
			actor.get_node("Model").position = Vector3.ZERO
			actor.distance = 4.25
			if not hat_camera.user_overriding_play_camera:
				hat_camera.mode = HatViewportCamera.CameraMode.TRACKING
				if is_instance_valid(cam_mode_picker):
					cam_mode_picker.select(hat_camera.mode)
	if running and not failure and id in ["input", "orbit", "zoom", "event", "graph"]:
		input_log.append({"tick": actor.tick + 1, "op": id, "args": args.duplicate(true)})
	if not failure:
		mark_viewport_dirty()
	return failure.is_empty()

func perform(id: String, args: Dictionary, source: String):
	var is_doc_op := History.is_doc_edit_op(id, args)
	if read_only and (is_doc_op or id != "graph"):
		failure = "잠긴 읽기 전용(RO) 문서입니다. [해제 요청] 또는 [강제 탈취]로 편집 권한을 얻으세요." if lease_role == "LOCKED_RO" else "읽기 전용 이력입니다. 편집하려면 일반 모드로 다시 여세요."
	elif history.position >= History.LIMIT:
		failure = "이력 512단계에 도달했습니다."
	elif apply_step(id, args, true):
		if id in ["event", "input"] or (id == "graph" and args.op in ["set_flag", "set_var"]):
			builder.actor.origin = source
		history.append(id, args, source, elapsed)
		if id in ["input", "orbit", "zoom", "stop", "event"]:
			history.steps.back().tick = builder.actor.tick
		if is_doc_op and lease_role == "WRITER" and history.file_name != "":
			doc_sync.touch_activity(history.file_name, studio_id)
		elapsed = 0
		action_applied.emit(id)
	if failure:
		status.text = failure
	refresh()

func _input(event: InputEvent):
	if replaying or _is_text_focus():
		return
	# HAT 3D Viewport WASDQZ camera keys when NOT in live Input Control gameplay
	var kb_cam_active := (hat_camera.mode != HatViewportCamera.CameraMode.INPUT_CONTROL) or (not running)
	if event is InputEventKey and not event.echo and kb_cam_active:
		if screen.get_global_rect().has_point(get_global_mouse_position()) or get_viewport().gui_get_focus_owner() == screen:
			if hat_camera.handle_key_event(event, true):
				get_viewport().set_input_as_handled()
				return
	if not running or read_only:
		return
	if hat_camera.mode != HatViewportCamera.CameraMode.INPUT_CONTROL:
		return
	if event is InputEventKey and not event.echo:
		var key := OS.get_keycode_string(event.physical_keycode if event.physical_keycode else event.keycode)
		if key == "Space":
			return # Reserved for HAT Playback Spacebar
		if not builder.actor.accepts_key(key):
			return
		if event.ctrl_pressed and key in ["Z", "Y"] and event.pressed:
			return
		if event.pressed != builder.actor.inputs.has(key):
			perform("input", {"key": key, "down": event.pressed}, "UI")
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT and screen.get_global_rect().has_point(event.position):
		pending_drag += event.relative
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if not event.pressed:
			flush_drag()
		if builder.actor.accepts_key("RMB") and event.pressed != builder.actor.inputs.has("RMB") and (not event.pressed or screen.get_global_rect().has_point(event.position)):
			perform("input", {"key": "RMB", "down": event.pressed}, "UI")
	elif event is InputEventMouseButton and event.pressed and screen.get_global_rect().has_point(event.position) and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		perform("zoom", {"direction": -1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1}, "UI")

func flush_drag():
	if pending_drag == Vector2.ZERO:
		return
	perform("orbit", {"x": pending_drag.x, "y": pending_drag.y}, "UI")
	pending_drag = Vector2.ZERO

func _notification(what):
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		hat_camera.clear_held_keys()
		if running and not replaying and not read_only and is_instance_valid(builder.actor):
			flush_drag()
			for key in builder.actor.inputs.keys():
				perform("input", {"key": key, "down": false}, "UI")

func suspend_world():
	original = {"viewport": viewport, "world": world, "camera": camera, "builder": builder,
		"running": running, "file": last_file, "simulation": simulation, "elapsed": elapsed, "inputs": input_log,
		"asset": assets.get_selected_items(), "slot": slots.get_selected_items(), "clip": clips.get_selected_items(),
		"section": sections.selected if is_instance_valid(sections) else -1}
	screen.remove_child(viewport)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	screen.add_child(viewport)
	world = null
	camera = null
	reset_map()

func restore_world():
	viewport.free()
	viewport = original.viewport
	world = original.world
	camera = original.camera
	builder = original.builder
	simulation = original.simulation
	input_log = original.inputs
	elapsed = original.elapsed
	running = original.running
	last_file = original.file
	if original.section >= 0:
		sections.select(original.section)
	screen.add_child(viewport)
	hat_camera.attach_viewport(viewport, screen)
	assets.deselect_all()
	clips.clear()
	slots.clear()
	refresh()
	for pair in [[assets, original.asset], [slots, original.slot], [clips, original.clip]]:
		if pair[1].size():
			pair[0].select(pair[1][0])
	original = {}
	refresh_buttons()

func move_to(index: int, other = null):
	failure = ""
	if replaying or index < 0 or index > (other if other != null else history).steps.size():
		failure = "이동할 수 없는 이력 위치입니다."
		return
	if other == null and index == history.position:
		return
	var previous := history
	if other != null:
		history = other
	suspend_world()
	for i in index:
		if not apply_step(history.steps[i].tool.trim_prefix("map_"), history.steps[i].arguments):
			history = previous
			restore_world()
			status.text = failure
			return
	if other == null:
		history.position = index
		history.dirty = not read_only
		last_file = original.file
	original.viewport.free()
	original = {}
	status.text = "작업 이력   %d / %d" % [index, history.steps.size()]
	refresh()

var prefer_v6_content: bool = true

func _preset_stem(fn: String) -> String:
	var base := fn.get_file()
	if base.ends_with(".character.json"):
		return base.trim_suffix(".character.json")
	if base.ends_with(".st.json"):
		return base.trim_suffix(".st.json")
	return base.get_basename()

func _scan_history_presets() -> Array:
	var seen_stems := {}
	var out := []
	if prefer_v6_content:
		var v6_dir := ProjectSettings.globalize_path("res://Content/Characters")
		if DirAccess.dir_exists_absolute(v6_dir):
			for f in DirAccess.get_files_at(v6_dir):
				if f.ends_with(".character.json"):
					var stem := _preset_stem(f)
					if not seen_stems.has(stem):
						seen_stems[stem] = true
						out.append(f)
	for d in [History.DIR, History.WEB_DIR]:
		if not DirAccess.dir_exists_absolute(d):
			continue
		for f in DirAccess.get_files_at(d):
			if f.ends_with(".json"):
				var stem := _preset_stem(f)
				if not seen_stems.has(stem):
					seen_stems[stem] = true
					out.append(f)
	out.sort()
	return out

var _v6_active_docs: Dictionary = {}

func open_v6_character(char_json_path: String) -> bool:
	reset_map()
	builder.add_floor(world)
	builder.add_light(world)
	builder.add_camera(world)
	var res: Dictionary = builder.load_v6_character(world, char_json_path)
	if not bool(res.get("ok", false)):
		failure = str(res.get("error", builder.error))
		status.text = failure
		return false
	const Codec = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
	res["semantic_hash"] = Codec.compute_semantic_hash(res.st_doc)
	if is_instance_valid(builder.actor):
		builder.actor.graph["st_id"] = str(res.st_doc.get("id", "st_doc"))
		builder.actor.graph["semantic_hash"] = str(res["semantic_hash"])
	_v6_active_docs = res
	read_only = false
	refresh()
	return true

func cook_active_v6_character() -> Dictionary:
	var issues := trigger_rebuild_all()
	var err_list := []
	for iss in issues:
		if str(iss.get("severity", "")) == "ERROR":
			err_list.append(str(iss.get("message", "")))
	if not err_list.is_empty():
		status.text = "Cook 차단 (%d건 오류) · Rebuild Errors 탭을 확인하세요." % err_list.size()
		return {"ok": false, "blocked": true, "errors": err_list, "issues": issues}
	const Cooker = preload("res://addons/motion_studio/cook/motion_cooker.gd")
	var cres: Dictionary = Cooker.cook_all()
	if not bool(cres.get("ok", false)):
		status.text = "Cook 실패: " + str(cres.get("errors", []))
		if hat_docks != null:
			hat_docks.log_output("Cook v6 실패: " + str(cres.get("errors", [])))
		return cres
	var st_mb := float(cres.get("stats", {}).get("cooked_models_bytes", 0) + cres.get("stats", {}).get("cooked_anims_bytes", 0) + cres.get("stats", {}).get("cooked_meta_bytes", 0)) / 1048576.0
	status.text = "Cook v6 완료 · 캐릭터 %d종 (%.2f MB)" % [int(cres.get("character_count", 0)), st_mb]
	if hat_docks != null:
		hat_docks.log_output(status.text)
	return cres

func save_v6_documents() -> Dictionary:
	if _v6_active_docs.is_empty() or not is_instance_valid(builder.actor):
		return {"ok": false, "error": "no active v6 character loaded"}
	const Codec = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
	var st_path := str(_v6_active_docs.st_path)
	var lay_path := str(_v6_active_docs.layout_path)
	var old_st: Dictionary = _v6_active_docs.st_doc
	var conv := Codec.graph_to_v6_st_and_layout(builder.actor.graph, str(old_st.get("id", "st_doc")), str(old_st.get("name", "ST")))
	var new_st: Dictionary = conv.st
	var new_lay: Dictionary = conv.layout
	var v_st := Codec.validate_st(new_st)
	if not v_st.syntax_errors.is_empty():
		return {"ok": false, "error": "syntax validation failed: " + str(v_st.syntax_errors)}
	var old_st_sha := Codec.compute_semantic_hash(old_st)
	var new_st_sha := Codec.compute_semantic_hash(new_st)
	var bundle := {
		lay_path: Codec.stringify_canonical(new_lay),
	}
	# Preserve exact bytes of *.st.json when only editor layout coordinates changed
	if new_st_sha != old_st_sha:
		bundle[st_path] = Codec.stringify_canonical(new_st)
	var sr: Dictionary = doc_sync.save_atomic_bundle(bundle, studio_id, lease_fencing_token)
	if sr.get("ok", false):
		_v6_active_docs.st_doc = new_st
		_v6_active_docs.layout_doc = new_lay
		_v6_active_docs.st_sha256 = new_st_sha
		history.dirty = false
	return sr

func _refresh_presets_list():
	if not is_instance_valid(preset_picker):
		return
	var cur := str(preset_picker.get_item_metadata(preset_picker.selected)) if preset_picker.selected >= 0 else ""
	preset_picker.clear()
	var files := _scan_history_presets()
	var active_target := str(history.file_name if history.file_name != "" else cur)
	var active_stem := _preset_stem(active_target)
	for fn in files:
		var fn_s := str(fn)
		preset_picker.add_item(_preset_stem(fn_s))
		preset_picker.set_item_metadata(preset_picker.item_count - 1, fn_s)
		if fn_s == cur or fn_s == history.file_name or (active_stem != "" and _preset_stem(fn_s) == active_stem):
			preset_picker.select(preset_picker.item_count - 1)
	if is_instance_valid(preset_tree):
		preset_tree.clear()
		var troot := preset_tree.create_item()
		var active_fn: String = active_target
		var filter_q: String = preset_search.text.strip_edges().to_lower() if is_instance_valid(preset_search) else ""
		var matched: Array = []
		for fn_raw in files:
			var fn: String = str(fn_raw)
			var stem: String = _preset_stem(fn)
			if filter_q == "" or filter_q in fn.to_lower() or filter_q in stem.to_lower():
				matched.append(fn)
		if not matched.is_empty():
			var folder := preset_tree.create_item(troot)
			folder.set_text(0, "Behaviors (%d)" % matched.size())
			folder.set_custom_color(0, Color("74f3d0"))
			folder.collapsed = false
			for fn in matched:
				var bn: String = _preset_stem(str(fn))
				var row: TreeItem = preset_tree.create_item(folder)
				row.set_text(0, bn)
				row.set_metadata(0, fn)
				if str(fn) == active_fn or (active_stem != "" and bn == active_stem):
					row.set_custom_color(0, Color("66e2c4"))
					row.select(0)

func get_compare_actor() -> Node3D:
	if compare_builder != null and is_instance_valid(compare_builder.actor):
		return compare_builder.actor
	return null

func get_all_scene_actors() -> Array:
	var out: Array = []
	if is_instance_valid(builder.actor):
		out.append(builder.actor)
	for ex in extra_builders:
		if ex is Dictionary and ex.get("builder") != null and is_instance_valid(ex.builder.actor):
			if not (ex.builder.actor in out):
				out.append(ex.builder.actor)
	var cmp := get_compare_actor()
	if is_instance_valid(cmp) and not (cmp in out):
		out.append(cmp)
	return out

func get_active_scene_actor() -> Node3D:
	if active_actor_index > 0 and active_actor_index <= extra_builders.size():
		var ex_a = extra_builders[active_actor_index - 1].builder.actor
		if is_instance_valid(ex_a):
			return ex_a
	return builder.actor if is_instance_valid(builder.actor) else null

func set_active_scene_actor(idx: int) -> void:
	active_actor_index = clampi(idx, -1, extra_builders.size())
	_refresh_scene_actor_ui()

func _refresh_scene_actor_ui() -> void:
	if not is_instance_valid(scene_actors_row) or not is_instance_valid(active_actor_picker):
		return
	var has_extras := not extra_builders.is_empty()
	scene_actors_row.visible = has_extras
	active_actor_picker.clear()
	if not has_extras:
		active_actor_index = 0
		return
	active_actor_picker.add_item("All (%d)" % (1 + extra_builders.size()))
	active_actor_picker.set_item_metadata(0, -1)
	var primary_lbl := _preset_stem(history.file_name) if history.file_name != "" else "Primary"
	active_actor_picker.add_item("[1] " + primary_lbl)
	active_actor_picker.set_item_metadata(1, 0)
	for i in extra_builders.size():
		active_actor_picker.add_item("[%d] %s" % [i + 2, str(extra_builders[i].get("label", "Partner"))])
		active_actor_picker.set_item_metadata(i + 2, i + 1)
	var sel_pos := 1
	if active_actor_index == -1:
		sel_pos = 0
	elif active_actor_index > 0 and active_actor_index <= extra_builders.size():
		sel_pos = active_actor_index + 1
	active_actor_picker.select(sel_pos)

func add_scene_character(preset_file: String, offset := Vector3.ZERO, yaw_deg := 180.0) -> Dictionary:
	if preset_file == "" or not is_instance_valid(world) or not is_instance_valid(builder.actor):
		return {"ok": false, "error": "no primary scene loaded"}
	var was_running := running
	if was_running:
		action("stop")
	var cb := Builder.new()
	var clean_fn := preset_file.get_file()
	if clean_fn.ends_with(".character.json"):
		var full_path := preset_file if preset_file.begins_with("res://") else ("res://Content/Characters/" + clean_fn)
		var v6_res: Dictionary = cb.load_v6_character(world, full_path)
		if not bool(v6_res.get("ok", false)):
			status.text = "보조 캐릭터 로드 실패 · " + str(v6_res.get("error", cb.error))
			return {"ok": false, "error": str(v6_res.get("error", cb.error))}
	else:
		var h_extra := History.new()
		var herr := h_extra.read_file(clean_fn)
		if herr != "":
			status.text = "보조 캐릭터 이력 오류 · " + herr
			return {"ok": false, "error": herr}
		for i in h_extra.position:
			var step_d: Dictionary = h_extra.steps[i]
			var tid := str(step_d.tool).trim_prefix("map_")
			var sargs: Dictionary = step_d.arguments
			var step_ok := true
			match tid:
				"character": step_ok = cb.add_actor(world, str(sargs.asset))
				"graph": step_ok = cb.edit_graph(sargs)
				"bind": step_ok = cb.bind_motion(str(sargs.slot), str(sargs.clip))
				"speed":
					if is_instance_valid(cb.actor):
						cb.actor.run_speed = float(sargs.value)
				"rig":
					step_ok = cb.attach_rig(str(sargs.get("ragdoll", sargs.get("sha256", ""))))
			if not step_ok:
				if is_instance_valid(cb.actor):
					cb.actor.free()
				return {"ok": false, "error": cb.error}
		if not is_instance_valid(cb.actor):
			return {"ok": false, "error": "preset has no character"}
	var slot_num := extra_builders.size() + 2
	var act = cb.actor
	act.name = "Character_%d" % slot_num
	act.suppress_camera = true
	var eff_offset := offset if offset != Vector3.ZERO else Vector3(-1.8 * float(extra_builders.size() + 1), 0.0, 0.0)
	act.position = eff_offset
	act.rotation_degrees.y = yaw_deg
	var stem := _preset_stem(clean_fn)
	var tag := Label3D.new()
	tag.name = "SceneActorTag"
	tag.text = "[%d] %s" % [slot_num, stem]
	tag.font_size = 32
	tag.pixel_size = 0.0028
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.no_depth_test = true
	tag.modulate = Color("fde047")
	tag.outline_modulate = Color(0.05, 0.08, 0.12, 0.95)
	tag.outline_size = 8
	tag.position = Vector3(0.0, 2.08, 0.0)
	act.add_child(tag)
	extra_builders.append({"file": clean_fn, "label": stem, "builder": cb, "tag": tag, "sync_graph": false, "init_xf": act.transform})
	if compare_builder == null and is_instance_valid(builder.actor):
		builder.actor.camera_midpoint_partner = act
	var start_slot := str(act.graph.get("start", ""))
	var ap_ex: AnimationPlayer = act.get_node_or_null("AnimationPlayer")
	if ap_ex and start_slot != "" and ap_ex.has_animation(start_slot):
		ap_ex.play(start_slot)
		ap_ex.seek(0.0, true)
		ap_ex.pause()
	hat_camera.has_last_actor_pos = false
	_refresh_scene_actor_ui()
	mark_viewport_dirty()
	if was_running and allowed("play"):
		action("play")
	status.text = "보조 캐릭터 추가 · [%d] %s (총 %d명)" % [slot_num, stem, get_all_scene_actors().size()]
	return {"ok": true, "index": extra_builders.size(), "actor": act}

func remove_scene_character(extra_idx: int) -> void:
	if extra_idx < 0 or extra_idx >= extra_builders.size():
		return
	var entry: Dictionary = extra_builders[extra_idx]
	extra_builders.remove_at(extra_idx)
	var b_ex = entry.get("builder")
	if b_ex != null and is_instance_valid(b_ex.actor):
		if b_ex.actor.running:
			b_ex.actor.stop()
		if b_ex.actor.get_parent():
			b_ex.actor.get_parent().remove_child(b_ex.actor)
		b_ex.actor.free()
	if compare_builder == null and is_instance_valid(builder.actor):
		builder.actor.camera_midpoint_partner = extra_builders[0].builder.actor if not extra_builders.is_empty() and is_instance_valid(extra_builders[0].builder.actor) else null
	active_actor_index = clampi(active_actor_index, -1, extra_builders.size())
	_refresh_scene_actor_ui()
	mark_viewport_dirty()

func clear_scene_characters() -> void:
	for entry in extra_builders:
		var b_ex = entry.get("builder")
		if b_ex != null and is_instance_valid(b_ex.actor):
			if b_ex.actor.running:
				b_ex.actor.stop()
			if b_ex.actor.get_parent():
				b_ex.actor.get_parent().remove_child(b_ex.actor)
			b_ex.actor.free()
	extra_builders.clear()
	active_actor_index = 0
	if compare_builder == null and is_instance_valid(builder.actor):
		builder.actor.camera_midpoint_partner = null
	_refresh_scene_actor_ui()
	if is_instance_valid(hat_camera):
		hat_camera.has_last_actor_pos = false

func raise_pair_events(primary_event: String, partner_event: String, partner_idx: int = 1) -> bool:
	if not running or not is_instance_valid(builder.actor):
		return false
	var ok_p := raise_event_live(primary_event, 0) if primary_event != "" else true
	var ok_q := raise_event_live(partner_event, partner_idx) if partner_event != "" and partner_idx > 0 and partner_idx <= extra_builders.size() else false
	return ok_p and ok_q

func _clear_compare_labels():
	for lbl in _compare_labels:
		if is_instance_valid(lbl):
			lbl.queue_free()
	_compare_labels.clear()

func _make_compare_label(parent_actor: Node3D, text_val: String, col: Color):
	var lbl := Label3D.new()
	lbl.name = "CompareTag"
	lbl.text = text_val
	lbl.font_size = 34
	lbl.pixel_size = 0.0030
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	lbl.modulate = col
	lbl.outline_modulate = Color(0.05, 0.08, 0.12, 0.95)
	lbl.outline_size = 9
	lbl.position = Vector3(0.0, 2.08, 0.0)
	parent_actor.add_child(lbl)
	_compare_labels.append(lbl)

func _sync_compare_preview():
	var cmp := get_compare_actor()
	if not is_instance_valid(cmp) or not is_instance_valid(builder.actor):
		return
	var ap_src: AnimationPlayer = builder.actor.get_node_or_null("AnimationPlayer")
	var ap_cmp: AnimationPlayer = cmp.get_node_or_null("AnimationPlayer")
	if ap_src and ap_cmp:
		var anim_name := str(ap_src.current_animation)
		if anim_name != "" and ap_cmp.has_animation(anim_name):
			if ap_cmp.current_animation != anim_name:
				ap_cmp.play(anim_name)
			ap_cmp.seek(ap_src.current_animation_position, true)
			ap_cmp.pause()

func clear_compare_rig():
	var was_running := running
	if was_running:
		action("stop")
	_clear_compare_labels()
	if compare_builder != null and is_instance_valid(compare_builder.actor):
		var old_cmp: Node = compare_builder.actor
		if old_cmp.get_parent():
			old_cmp.get_parent().remove_child(old_cmp)
		old_cmp.free()
	compare_builder = null
	compare_rig_name = ""
	if is_instance_valid(builder.actor):
		builder.actor.position.x = 0.0
		builder.actor.camera_midpoint_partner = null
	if is_instance_valid(btn_compare_rig):
		btn_compare_rig.set_pressed_no_signal(false)
	hat_camera.user_overriding_play_camera = false
	hat_camera.has_last_actor_pos = false
	mark_viewport_dirty()
	if was_running and allowed("play"):
		action("play")

func set_compare_rig(target_rig: String) -> bool:
	if target_rig == "" or replaying or not is_instance_valid(builder.actor):
		return false
	var was_running := running
	if was_running:
		action("stop")
	clear_compare_rig()
	var cb := Builder.new()
	if not cb.add_actor(world, target_rig):
		status.text = "1v1 비교 로드 실패 · " + cb.error
		return false
	var cmp = cb.actor
	cmp.name = "Character_Compare"
	cmp.suppress_camera = true
	cmp.graph = builder.actor.graph.duplicate(true)
	var available: Array = cb.imported_clips.keys() if not cb.imported_clips.is_empty() else cb.manifest.get("clips", {}).keys()
	for slot in cmp.graph.get("nodes", {}):
		var chosen := ""
		if builder.bindings.has(slot) and str(builder.bindings[slot]) in available:
			chosen = str(builder.bindings[slot])
		elif str(slot) in available:
			chosen = str(slot)
		else:
			var sl_low := str(slot).to_lower()
			for av in available:
				if sl_low in str(av).to_lower() or str(av).to_lower() in sl_low:
					chosen = str(av)
					break
		if chosen == "" and not available.is_empty():
			chosen = str(available[0])
		if chosen != "":
			cb.bind_motion(str(slot), chosen)
	builder.actor.position = Vector3(0.95, 0.0, 0.0)
	cmp.position = Vector3(-0.95, 0.0, 0.0)
	builder.actor.camera_midpoint_partner = cmp
	compare_builder = cb
	compare_rig_name = target_rig
	var b1: int = builder.actor.get_node(builder.skeleton_path).get_bone_count()
	var b2: int = cmp.get_node(cb.skeleton_path).get_bone_count()
	_make_compare_label(builder.actor, "원작 · %s (%db)" % [builder.folder.get_file(), b1], Color("7ce8ff"))
	_make_compare_label(cmp, "ODA · %s (%db)" % [target_rig, b2], Color("e0ff66"))
	var start_slot := str(builder.actor.graph.get("start", ""))
	var ap1: AnimationPlayer = builder.actor.get_node_or_null("AnimationPlayer")
	if ap1 and start_slot != "" and ap1.has_animation(start_slot):
		ap1.play(start_slot)
		ap1.seek(0.0, true)
		ap1.pause()
	_sync_compare_preview()
	hat_camera.has_last_actor_pos = false
	hat_camera.pivot = Vector3(0.0, 0.95, 0.0)
	if is_instance_valid(btn_compare_rig):
		btn_compare_rig.set_pressed_no_signal(true)
	refresh()
	mark_viewport_dirty()
	if was_running and allowed("play"):
		action("play")
	status.text = "1 vs 1 비교 활성 · %s (%db) vs %s (%db) · 동일 비헤이비어 (%d 상태)" % [
		builder.folder.get_file(), b1, target_rig, b2, builder.slots().size()
	]
	return true

func swap_rig(target_rig: String) -> bool:
	if compare_rig_name != "":
		clear_compare_rig()
	if target_rig == "" or replaying:
		return false
	var was_running := running
	if was_running:
		action("stop")
	if not builder.swap_character_rig(world, target_rig):
		status.text = builder.error
		return false
	if is_instance_valid(clips):
		clips.clear()
	if is_instance_valid(graph_panel):
		graph_panel.sync_graph()
	refresh()
	if was_running and allowed("play"):
		action("play")
	var bone_cnt := 0
	if is_instance_valid(builder.actor) and builder.actor.has_node(builder.skeleton_path):
		bone_cnt = builder.actor.get_node(builder.skeleton_path).get_bone_count()
	status.text = "Rig 교체 완료 · %s (본 %d개 · 클립 %d/%d)" % [target_rig, bone_cnt, builder.bindings.size(), builder.slots().size()]
	return true

func open_preset(file_name: String) -> bool:
	if file_name == "" or replaying:
		return false
	if compare_rig_name != "":
		clear_compare_rig()
	clear_scene_characters()
	if is_pie_attached():
		set_auto_attach(false, false)
		detach_pie_instance()
	if is_instance_valid(hat_timeline):
		if hat_timeline.is_movie_loaded():
			hat_timeline.unload_movie()
		hat_timeline.clear_live_history()
	if running:
		action("stop")
	if is_instance_valid(graph_panel):
		graph_panel.current_sub_sm = ""
		graph_panel.flow_root_state = ""
		graph_panel.reset_nested_sm_ui_state()
	if file_name.ends_with(".character.json"):
		var clean_fn := file_name.get_file()
		var full_path := file_name if file_name.begins_with("res://") else ("res://Content/Characters/" + clean_fn)
		if lease_role == "WRITER" and history.file_name != "" and history.file_name != clean_fn:
			release_file_lock("switched_file")
		var target_ro := false
		var acq := doc_sync.acquire_lease(clean_fn, studio_id, studio_label, false)
		if bool(acq.get("ok", false)):
			lease_fencing_token = int(acq.get("fencing_token", 1))
			lease_role = "WRITER"
		else:
			lease_fencing_token = 0
			lease_role = "LOCKED_RO"
			target_ro = true
		failure = ""
		if open_v6_character(full_path):
			read_only = target_ro
			history.file_name = clean_fn
			history.dirty = false
			_refresh_lock_ui()
		else:
			if lease_role == "WRITER":
				release_file_lock("open_v6_failed")
	else:
		_v6_active_docs = {}
		load_history(file_name)
	_refresh_presets_list()
	if failure == "" and is_instance_valid(graph_panel):
		graph_panel.zoom_extents_all()
	return failure == ""

func _refresh_control_palette():
	if not is_instance_valid(control_palette_bar):
		return
	var pie_on := is_pie_attached()
	var actor = builder.actor
	var ev_names := []
	if pie_on:
		for ev in live_client.instance_detail.get("events", []):
			var nm := str(ev.get("event_name", ev.get("id", "")))
			if nm != "" and nm not in ev_names:
				ev_names.append(nm)
	elif is_instance_valid(actor):
		for eid in actor.graph.get("edges", {}):
			var e: Dictionary = actor.graph.edges[eid]
			if e.when == "event" or str(e.get("event_name", "")) != "":
				var nm := str(e.get("event_name", eid))
				if nm != "" and nm not in ev_names:
					ev_names.append(nm)
	var sig := str(ev_names) + ":" + str(running) + ":" + str(pie_on)
	if sig == _last_palette_sig:
		return
	_last_palette_sig = sig
	for ch in control_palette_bar.get_children():
		ch.queue_free()
	if ev_names.is_empty():
		var hint := label(control_palette_bar, "Control Palette · 이벤트 전이가 있는 비헤이비어를 열면 빠른 발화 버튼이 표시됩니다.", 11, "7f99b8")
		return
	label(control_palette_bar, "Palette:", 11, "fde578")
	var shown := mini(10, ev_names.size())
	for i in shown:
		var ev_str: String = ev_names[i]
		var b := Button.new()
		b.text = ev_str
		b.custom_minimum_size.y = 24
		b.add_theme_font_size_override("font_size", 11)
		b.tooltip_text = "Control Palette: '%s' 이벤트 즉시 발화" % ev_str
		b.pressed.connect(func():
			if not running and not is_pie_attached() and allowed("play"):
				action("play")
			raise_event_live(ev_str))
		control_palette_bar.add_child(b)

func load_history(file: String, locked := false):
	_v6_active_docs = {}
	if lease_role == "WRITER" and history.file_name != "" and history.file_name != file:
		release_file_lock("switched_file")
	var next := History.new()
	failure = next.read_file(file)
	if not failure:
		var prior := read_only
		var target_ro := locked
		if not locked:
			var acq := doc_sync.acquire_lease(file, studio_id, studio_label, false)
			if bool(acq.get("ok", false)):
				lease_fencing_token = int(acq.get("fencing_token", 1))
				lease_role = "WRITER"
				target_ro = false
			else:
				lease_fencing_token = 0
				lease_role = "LOCKED_RO"
				target_ro = true
		else:
			lease_fencing_token = 0
			lease_role = "LOCKED_RO"
		read_only = target_ro
		move_to(next.position, next)
		if failure:
			read_only = prior
			refresh()
		else:
			history.dirty = false
			history.saved_cursor = history.position
			_refresh_lock_ui()
	if failure:
		status.text = failure

func action(id: String):
	failure = ""
	if read_only and id in ["theme", "save_history", "import", "export", "rig"]:
		failure = "읽기 전용 이력입니다."
		status.text = failure
		return
	if replaying:
		if id == "new":
			finish_replay()
		return
	match id:
		"diagnostics": preview_diagnostics()
		"rig": choose_rig()
		"import", "export":
			var dialog := FileDialog.new()
			add_child(dialog)
			dialog.access = FileDialog.ACCESS_FILESYSTEM
			if id == "import":
				dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
				dialog.filters = PackedStringArray(["*.glb ; glTF 2.0"])
				dialog.file_selected.connect(import_glb)
			else:
				dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
				dialog.dir_selected.connect(export_project)
			dialog.canceled.connect(dialog.queue_free)
			dialog.file_selected.connect(func(_p): dialog.queue_free())
			dialog.dir_selected.connect(func(_p): dialog.queue_free())
			dialog.popup_centered_clamped(Vector2i(800, 550))
		"mcp":
			if mcp.server.is_listening():
				mcp.stop()
			elif not mcp.start():
				status.text = "MCP 연결을 열 수 없습니다. 다른 창의 연결을 확인하세요."
			refresh()
		"undo": move_to(history.position - 1)
		"redo": move_to(history.position + 1)
		"new", "load_history":
			if document_requested.has_connections():
				if id == "new":
					document_requested.emit("", false)
				else:
					change_document(id)
				return
			if not history.dirty:
				change_document(id)
				return
			var confirm := ConfirmationDialog.new()
			confirm.dialog_text = "저장하지 않은 이력을 닫을까요?"
			add_child(confirm)
			confirm.confirmed.connect(change_document.bind(id))
			confirm.confirmed.connect(confirm.queue_free)
			confirm.canceled.connect(confirm.queue_free)
			confirm.popup_centered()
		"save_history":
			if not _v6_active_docs.is_empty():
				var v6_sr: Dictionary = save_v6_documents()
				if not bool(v6_sr.get("ok", false)):
					failure = str(v6_sr.get("error", v6_sr.get("error_code", "v6 저장 실패")))
					status.text = failure
				else:
					failure = ""
					var st_saved: bool = v6_sr.get("sha256_map", {}).has(str(_v6_active_docs.get("st_path", "")))
					status.text = "v6 저장 완료 (%s)" % ("*.st.json + layout 갱신" if st_saved else "*.st.json 무변경 보존 + layout 갱신")
					document_changed.emit()
					_sync_saved_to_live_link()
			elif history.file_name != "":
				var save_res := history.save_atomic(doc_sync, history.file_name, studio_id, lease_fencing_token)
				if not bool(save_res.get("ok", false)):
					var ec := str(save_res.get("error_code", ""))
					if ec == "LEASE_STOLEN":
						lease_role = "LOCKED_RO"
						read_only = true
						var conflict := doc_sync.write_conflict_copy(History.DIR + history.file_name, JSON.stringify(history.document(), "  ", false, true))
						failure = "잠금이 다른 스튜디오에 의해 탈취되어 저장이 차단되었습니다. 충돌 사본: " + conflict.get_file()
					elif ec == "SHA_CONFLICT":
						var conflict := doc_sync.write_conflict_copy(History.DIR + history.file_name, JSON.stringify(history.document(), "  ", false, true))
						failure = "디스크 파일이 외부에서 먼저 수정되었습니다. 충돌 사본: " + conflict.get_file()
					else:
						failure = str(save_res.get("message", "저장에 실패했습니다: " + ec))
				else:
					failure = ""
					document_changed.emit()
					_sync_saved_to_live_link()
			else:
				failure = history.save()
				if not failure:
					history.base_sha256 = doc_sync.compute_file_sha256(History.DIR + history.file_name)
					history.saved_cursor = history.position
					history.saved_doc_revision = history.doc_revision
					acquire_file_lock(false)
					document_changed.emit()
					_sync_saved_to_live_link()
			status.text = failure if failure else "이력 저장 완료   " + history.file_name
			refresh()
		"theme": edit_theme()
		"replay": begin_replay()
		"section": perform(id, {"id": sections.text}, "UI")
		"character": perform(id, {"asset": assets.get_item_text(assets.get_selected_items()[0])}, "UI")
		"bind": perform(id, {"slot": builder.slots()[slots.get_selected_items()[0]], "clip": clips.get_item_text(clips.get_selected_items()[0])}, "UI")
		"graph":
			if not is_instance_valid(graph_panel):
				graph_panel = load("res://addons/motion_studio/graph_panel.gd").new()
				graph_panel.studio = self
				add_child(graph_panel)
			if graph_panel.docked:
				behavior_dock_host.visible = true
				graph_panel.sync_graph()
				graph_panel.focus_scratchpad()
			else:
				graph_panel.open()
		"speed": perform(id, {"value": speed.text.to_float() if speed.text.is_valid_float() else 0}, "UI")
		_: perform(id, {}, "UI")

func preview_diagnostics() -> AcceptDialog:
	var actor = builder.actor
	var report := {"godot": Engine.get_version_info().string, "platform": OS.get_name(),
		"physics_hz": Engine.physics_ticks_per_second, "history_version": history.document().version,
		"steps": history.steps.size(), "cursor": history.position, "read_only": read_only, "running": running,
		"display_count": DisplayServer.get_screen_count(), "scale": get_window().content_scale_factor}
	if is_instance_valid(actor):
		report.graph = {"states": actor.graph.nodes.size(), "edges": actor.graph.edges.size(), "revision": actor.graph.revision,
			"bindings": builder.bindings.size(), "tick": actor.tick, "trace_count": actor.trace.size()}
	var data := JSON.stringify(report, "  ")
	var dialog := AcceptDialog.new()
	dialog.title = "진단 파일 미리보기"
	dialog.dialog_text = "포함 파일 1개 · diagnostics.json\n원본 에셋, 이력 내용, 사용자 경로, 로그는 제외됩니다.\n" + data
	dialog.ok_button_text = "로컬에 저장"
	dialog.add_cancel_button("취소")
	add_child(dialog)
	dialog.confirmed.connect(func():
		var dir := "user://diagnostics/%s-%d/" % [Time.get_datetime_string_from_system().replace(":", "-"), Time.get_ticks_usec()]
		var path := ProjectSettings.globalize_path(dir + "diagnostics.json")
		if FileAccess.file_exists(path) or DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir)) != OK:
			status.text = "진단 폴더를 만들 수 없습니다."
			return
		var file := FileAccess.open(path, FileAccess.WRITE)
		if not file:
			status.text = "진단 파일을 만들 수 없습니다."
			return
		file.store_string(data)
		file.flush()
		status.text = path if file.get_error() == OK else "진단 저장 실패"
		file.close())
	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free())
	dialog.popup_centered()
	return dialog

func change_document(id: String):
	if id == "new":
		read_only = false
		history = History.new()
		reset_map()
		return
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.filters = PackedStringArray(["*.json ; Map History"])
	dialog.add_option("읽기 전용으로 열기", PackedStringArray(), 0)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(History.DIR))
	add_child(dialog)
	dialog.current_dir = ProjectSettings.globalize_path(History.DIR)
	dialog.file_selected.connect(func(path):
		if ProjectSettings.localize_path(path).get_base_dir().trim_suffix("/") != History.DIR.trim_suffix("/"):
			status.text = "Maps/History 폴더의 이력 파일을 선택하세요."
		else:
			var locked: bool = dialog.get_selected_options().get("읽기 전용으로 열기", false)
			if document_requested.has_connections():
				document_requested.emit(path.get_file(), locked)
			else:
				load_history(path.get_file(), locked)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered_clamped(Vector2i(780, 520))

func edit_theme():
	var dialog := ConfirmationDialog.new()
	dialog.title = "리플레이 테마"
	add_child(dialog)
	var stack := VBoxContainer.new()
	stack.custom_minimum_size.x = 390
	dialog.add_child(stack)
	var fields := {}
	for pair in [["label", "포인터 이름"], ["color", "색상  RRGGBB"], ["seconds", "단계당 시간 (초)"]]:
		label(stack, pair[1])
		var field := LineEdit.new()
		field.text = str(history.style[pair[0]])
		fields[pair[0]] = field
		stack.add_child(field)
	label(stack, "작업별 툴팁")
	var picker := OptionButton.new()
	stack.add_child(picker)
	var note := LineEdit.new()
	stack.add_child(note)
	var tips: Dictionary = history.style.tips.duplicate()
	for id in History.TITLES:
		picker.add_item(History.TITLES[id])
	note.text = tips[History.TITLES.keys()[0]]
	picker.item_selected.connect(func(i): note.text = tips[History.TITLES.keys()[i]])
	note.text_changed.connect(func(value): tips[History.TITLES.keys()[picker.selected]] = value)
	var error := label(stack, "", 13, "ffa093")
	var comments: Dictionary = history.style.get("comments", {}).duplicate()
	var key := str(history.position)
	var comment := LineEdit.new()
	if history.position:
		label(stack, "현재 단계 설명 · " + key)
		comment.max_length = 200
		comment.text = comments.get(key, "")
		stack.add_child(comment)
	dialog.dialog_hide_on_ok = false
	dialog.confirmed.connect(func():
		if history.position:
			if comment.text.strip_edges().is_empty():
				comments.erase(key)
			else:
				comments[key] = comment.text
		error.text = history.configure({"label": fields.label.text, "color": fields.color.text, "seconds": fields.seconds.text.to_float(), "tips": tips, "comments": comments})
		if error.text.is_empty():
			refresh()
			dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

func set_viewport_view_mode(mode_idx: int) -> void:
	if hat_camera != null:
		hat_camera.set_view_mode(mode_idx)
		_sync_chrome_menu_checks()

func set_heatmap_inspect_bone(bone_idx: int) -> void:
	if hat_camera != null:
		hat_camera.set_inspect_bone(bone_idx)

func get_active_kawaii_modifier() -> Node:
	if not is_instance_valid(builder.actor) or not builder.actor.has_node(builder.skeleton_path):
		return null
	var rig := builder.actor.get_node_or_null(builder.skeleton_path) as Skeleton3D
	if not is_instance_valid(rig):
		return null
	for child in rig.get_children():
		if child.has_method("get_debug_chain_info"):
			return child
	return null

func ensure_kawaii_modifier() -> Node:
	var existing: Node = get_active_kawaii_modifier()
	if is_instance_valid(existing):
		return existing
	if not is_instance_valid(builder.actor) or not builder.actor.has_node(builder.skeleton_path):
		return null
	var rig := builder.actor.get_node_or_null(builder.skeleton_path) as Skeleton3D
	if not is_instance_valid(rig):
		return null
	var kmod: Node = ExtRegistry.create_skeleton_modifier("KawaiiPhysics")
	if not is_instance_valid(kmod):
		return null
	kmod.name = "KawaiiPhysicsModifier"
	rig.add_child(kmod)
	return kmod

func attach_kawaii_modifiers_from_json(json_path: String) -> Dictionary:
	var kmod: Node = ensure_kawaii_modifier()
	if not is_instance_valid(kmod):
		return {"ok": false, "error": "motion_studio_kawaii addon not enabled or no active Skeleton3D"}
	var res: Dictionary = kmod.call("load_from_json_file", json_path)
	# The same file may carry typed NM records; hand it to the actor's modifier stack too.
	if res.get("ok", false) and builder.actor.has_method("load_modifier_document"):
		var doc_raw = JSON.parse_string(FileAccess.get_file_as_string(json_path))
		if doc_raw is Dictionary:
			var nm_res: Dictionary = builder.actor.load_modifier_document(doc_raw)
			res["typed_modifiers"] = nm_res.get("passthrough", []).size()
			if not nm_res.get("ok", false):
				res["typed_error"] = str(nm_res.get("error", ""))
	if hat_camera != null:
		hat_camera.visual_dirty = true
	if hat_docks != null:
		hat_docks.refresh_extension_panels()
	return res

func attach_kawaii_modifiers_from_glb(glb_path: String) -> Dictionary:
	var kmod: Node = ensure_kawaii_modifier()
	if not is_instance_valid(kmod):
		return {"ok": false, "error": "motion_studio_kawaii addon not enabled or no active Skeleton3D"}
	var res: Dictionary = kmod.call("load_from_glb_extras", glb_path)
	if hat_camera != null:
		hat_camera.visual_dirty = true
	if hat_docks != null:
		hat_docks.refresh_extension_panels()
	return res

func dispatch(name: String, args: Dictionary) -> Dictionary:
	if not PieLiveLink.is_dev_build():
		return {"error": "DEV_ONLY_BLOCKED"}
	failure = ""
	if name == "set_view_mode":
		var mode_val = args.get("mode", 0)
		var mode_idx := int(mode_val)
		if mode_val is String:
			var lower := str(mode_val).to_lower()
			if lower in ["textured", "default"]: mode_idx = HatViewportCamera.ViewMode.TEXTURED
			elif lower in ["xray", "x-ray", "xray_bones"]: mode_idx = HatViewportCamera.ViewMode.XRAY_BONES
			elif lower in ["heatmap", "skinning_heatmap"]: mode_idx = HatViewportCamera.ViewMode.SKINNING_HEATMAP
			elif lower in ["wireframe", "wire"]: mode_idx = HatViewportCamera.ViewMode.WIREFRAME
		set_viewport_view_mode(mode_idx)
		if args.has("inspect_bone"):
			set_heatmap_inspect_bone(int(args.get("inspect_bone", -1)))
		return {"ok": true, "view_mode": hat_camera.view_mode, "inspect_bone": hat_camera.inspect_bone_index}
	if name == "load_kawaii_modifiers":
		var path := str(args.get("path", ""))
		if path == "":
			return {"error": "path 인수가 필요합니다."}
		var res := attach_kawaii_modifiers_from_glb(path) if path.to_lower().ends_with(".glb") else attach_kawaii_modifiers_from_json(path)
		if res.get("ok", false):
			var kmod: Node = get_active_kawaii_modifier()
			return {"ok": true, "format": str(res.get("format", "")), "chains": int(kmod.call("get_chain_count")) if is_instance_valid(kmod) else 0}
		return {"error": str(res.get("error", "load_kawaii_modifiers failed"))}
	if replaying and name not in ["history_get", "history_stop", "v6_list"]:
		return {"error": "리플레이를 먼저 중지하세요."}
	if name == "v6_list":
		var chars := []
		var sts := []
		var cdir := ProjectSettings.globalize_path("res://Content/Characters")
		if DirAccess.dir_exists_absolute(cdir):
			for f in DirAccess.get_files_at(cdir):
				if str(f).ends_with(".character.json"):
					chars.append(str(f))
		var sdir := ProjectSettings.globalize_path("res://Content/StateMachines")
		if DirAccess.dir_exists_absolute(sdir):
			for f in DirAccess.get_files_at(sdir):
				if str(f).ends_with(".st.json"):
					sts.append(str(f))
		chars.sort()
		sts.sort()
		return {"ok": true, "characters": chars, "state_machines": sts, "active_character": str(_v6_active_docs.get("char_path", ""))}
	if name == "v6_open":
		var req_ch := str(args.get("character", ""))
		if req_ch == "":
			return {"error": "character 인수가 필요합니다."}
		var target_ch := req_ch if req_ch.ends_with(".character.json") else (req_ch + ".character.json")
		if not open_preset(target_ch.get_file()):
			return {"error": failure if failure != "" else "v6 character open failed"}
		return {
			"ok": true,
			"char_path": str(_v6_active_docs.get("char_path", "")),
			"st_path": str(_v6_active_docs.get("st_path", "")),
			"layout_path": str(_v6_active_docs.get("layout_path", "")),
			"st_sha256": str(_v6_active_docs.get("st_sha256", "")),
			"semantic_hash": str(_v6_active_docs.get("semantic_hash", "")),
			"st_doc": _v6_active_docs.get("st_doc", {}),
			"char_doc": _v6_active_docs.get("char_doc", {}),
		}
	if name == "v6_validate":
		var req_ch := str(args.get("character", ""))
		if req_ch != "" and str(_v6_active_docs.get("char_path", "")).get_file() != (req_ch if req_ch.ends_with(".character.json") else req_ch + ".character.json"):
			var target_ch := req_ch if req_ch.ends_with(".character.json") else (req_ch + ".character.json")
			if not open_preset(target_ch.get_file()):
				return {"error": failure}
		if _v6_active_docs.is_empty():
			return {"error": "활성화된 v6 캐릭터가 없습니다."}
		const CodecV6 = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
		var sd: Dictionary = _v6_active_docs.st_doc
		var cd: Dictionary = _v6_active_docs.char_doc
		var vst: Dictionary = CodecV6.validate_st(sd)
		var spath := str(cd.get("script", sd.get("script", {}).get("path", "")))
		var sc_errs: Array = CodecV6.validate_script_contract(sd, spath, cd) if spath != "" else []
		return {"ok": vst.ok and sc_errs.is_empty(), "syntax_errors": vst.syntax_errors, "semantic_errors": vst.semantic_errors, "contract_errors": sc_errs, "semantic_hash": CodecV6.compute_semantic_hash(sd)}
	if name == "v6_patch_st":
		if _v6_active_docs.is_empty():
			return {"error": "v6_open으로 v6 캐릭터를 먼저 여세요."}
		if read_only and not bool(args.get("dry_run", false)):
			return {"error": "읽기 전용 잠금 상태이므로 패치를 적용할 수 없습니다."}
		var ops = args.get("ops", [])
		var exp_hash := str(args.get("expected_semantic_hash", ""))
		if not ops is Array or exp_hash == "":
			return {"error": "ops(배열)와 expected_semantic_hash가 필요합니다."}
		const CodecV6 = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
		var pr: Dictionary = CodecV6.apply_json_patch(_v6_active_docs.st_doc, ops, exp_hash)
		if not bool(pr.get("ok", false)):
			return {"error": str(pr.get("error", "JSON Patch failed"))}
		var patched_st: Dictionary = pr.doc
		var vst: Dictionary = CodecV6.validate_st(patched_st)
		if not vst.ok:
			return {"error": "패치 후 스키마/의미 검증 실패: " + str(vst.syntax_errors + vst.semantic_errors)}
		var cd: Dictionary = _v6_active_docs.char_doc
		var spath := str(cd.get("script", patched_st.get("script", {}).get("path", "")))
		var sc_errs: Array = CodecV6.validate_script_contract(patched_st, spath, cd) if spath != "" else []
		if not sc_errs.is_empty():
			return {"error": "스크립트 계약 검증 실패: " + "; ".join(sc_errs)}
		var next_hash := CodecV6.compute_semantic_hash(patched_st)
		var is_dry := bool(args.get("dry_run", false))
		if not is_dry:
			var st_path := str(_v6_active_docs.st_path)
			var sr: Dictionary = doc_sync.save_atomic_bundle({st_path: CodecV6.stringify_canonical(patched_st)}, studio_id, lease_fencing_token)
			if not bool(sr.get("ok", false)):
				return {"error": "원자적 저장 실패: " + str(sr)}
			_v6_active_docs.st_doc = patched_st
			_v6_active_docs.semantic_hash = next_hash
			_v6_active_docs.st_sha256 = str(sr.get("sha256_map", {}).get(st_path, ""))
			if is_instance_valid(builder.actor):
				builder.actor.graph = CodecV6.v6_st_and_layout_to_graph(patched_st, _v6_active_docs.get("layout_doc", {}), cd)
				builder.actor.graph["st_id"] = str(patched_st.get("id", "st_doc"))
				builder.actor.graph["semantic_hash"] = next_hash
				refresh()
		return {"ok": true, "dry_run": is_dry, "saved": not is_dry, "semantic_hash": next_hash, "st_path": str(_v6_active_docs.get("st_path", ""))}
	if name == "v6_cook":
		return cook_active_v6_character()
	if name == "v6_reload":
		if _v6_active_docs.is_empty():
			return {"ok": true, "reloaded": false, "reason": "no active v6 document"}
		var prev_ro := read_only
		var prev_role := lease_role
		var prev_tok := lease_fencing_token
		var prev_fname := history.file_name
		var ch_path := str(_v6_active_docs.get("char_path", ""))
		if ch_path == "" or not open_v6_character(ch_path):
			return {"error": failure if failure != "" else "v6 reload failed"}
		read_only = prev_ro
		lease_role = prev_role
		lease_fencing_token = prev_tok
		history.file_name = prev_fname
		history.dirty = false
		_refresh_lock_ui()
		_refresh_presets_list()
		if is_instance_valid(graph_panel):
			graph_panel.zoom_extents_all()
		status.text = "v6 핫리로드 완료: " + prev_fname
		return {"ok": true, "reloaded": true, "char_path": ch_path, "semantic_hash": str(_v6_active_docs.get("semantic_hash", ""))}
	if name.begins_with("history_") and not args.is_empty() and name not in ["history_theme", "history_load"]:
		return {"error": "이 도구는 인수가 없습니다."}
	match name:
		"history_get": pass
		"history_save": action("save_history")
		"history_load":
			if history.dirty:
				return {"error": "현재 이력을 먼저 저장하세요."}
			if not args.get("name") is String or not args.get("read_only", false) is bool or args.size() != (2 if args.has("read_only") else 1):
				return {"error": "이력 파일명을 지정하세요."}
			if document_requested.has_connections():
				document_requested.emit(args.name, args.get("read_only", false))
			else:
				load_history(args.name, args.get("read_only", false))
		"history_undo": move_to(history.position - 1)
		"history_redo": move_to(history.position + 1)
		"history_theme":
			if read_only:
				return {"error": "읽기 전용 이력입니다."}
			failure = history.configure(args)
			refresh()
		"history_replay": begin_replay()
		"history_stop":
			if not replaying:
				return {"error": "리플레이가 실행 중이 아닙니다."}
			finish_replay()
		_:
			if not name.begins_with("map_") or name.trim_prefix("map_") not in History.TITLES:
				return {"error": "알 수 없는 도구입니다."}
			perform(name.trim_prefix("map_"), args, "MCP")
	if failure:
		return {"error": failure}
	var result := {"cursor": history.position, "count": history.steps.size(), "file": history.file_name, "read_only": read_only,
		"dirty": history.dirty, "nodes": world.get_child_count(), "running": running, "replaying": replaying, "step": step if replaying else 0, "map": last_file}
	if builder.actor:
		result.run_speed = builder.actor.run_speed
	if name == "history_get":
		if builder.actor:
			result.graph = builder.actor.graph
			result.controls = {"keys": builder.actor.keymap(), "settings": builder.actor.parameters()}
			result.signals_now = builder.actor.signals_now
			result.rig_slots = builder.rig_slots()
			if builder.actor.physics_asset:
				result.physics_profile = builder.actor.physical.source
				result.rig_sha256 = builder.asset_hashes.get(builder.actor.physics_asset, "")
			var rig: Skeleton3D = builder.actor.get_node(builder.skeleton_path)
			result.bones = range(rig.get_bone_count()).map(func(i): return str(rig.get_bone_name(i)))
			if builder.actor.has_method("motion_sensors"):
				result.sensors = builder.actor.motion_sensors()
			result.flags = builder.actor.flags if builder.actor.running else {}
			result.last_transition = builder.actor.inspect_frame(builder.actor.last_result)
			result.unreachable = Builder.Graph.unreachable(builder.actor.graph)
		result.merge(history.document())
		result.assets = Builder.catalog()
		result.sections = Builder.sections()
		result.clips = builder.manifest.get("clips", {}).keys()
		result.bindings = builder.bindings
		result.available = []
		for id in History.TITLES:
			if not replaying and allowed(id):
				result.available.append("map_" + id)
	return result

func begin_replay():
	if is_instance_valid(graph_panel) and not graph_panel.docked and graph_panel.visible:
		graph_panel.close_requested.emit()
	events = history.steps.slice(0, history.position)
	if events.is_empty():
		failure = "재생할 작업이 없습니다."
		return
	if not replay_client.start(true):
		failure = "리플레이용 MCP 연결을 열 수 없습니다."
		status.text = failure
		return
	suspend_world()
	replaying = true
	step = 0
	clock = 0
	pulse = 0
	clicked = false
	waiting = false
	pointer = size * 0.5
	accent = Color(history.style.color)
	tip_box.border_color = accent
	cursor.show()
	refresh()
	present_step()

func present_step():
	var entry: Dictionary = events[step]
	var id: String = entry.tool.trim_prefix("map_")
	var args: Dictionary = entry.arguments
	if id == "graph" and builder.actor and args.op in ["state", "link", "controls", "bones"] and get_viewport().gui_embed_subwindows and DisplayServer.get_name() != "headless":
		var mapping: bool = args.op in ["controls", "bones"]
		if is_instance_valid(replay_panel) and replay_panel.has_method("show_edit") != mapping:
			close_replay_panel()
		if not is_instance_valid(replay_panel):
			replay_panel = load("res://addons/motion_studio/mapping_panel.gd" if mapping else "res://addons/motion_studio/graph_panel.gd").new()
			replay_panel.studio = self
			add_child(replay_panel)
			replay_panel.gui_disable_input = true
			replay_panel.popup_centered_clamped(Vector2i(1100, 690), 0.92)
			replay_panel.close_requested.connect(finish_replay, CONNECT_DEFERRED)
			cursor.reparent(replay_panel, false)
			pointer -= Vector2(replay_panel.position)
		if mapping:
			replay_panel.show_edit(args)
		else:
			replay_panel.sync_graph()
		if args.op == "state":
			replay_panel.state_name.text = args.name
			replay_panel.canvas.scroll_offset = Vector2(0, maxf(0, args.y - 210))
		elif args.op == "link":
			replay_panel.choose(replay_panel.edges, args.id)
			if replay_panel.selected(replay_panel.edges) != args.id:
				replay_panel.edges.select(0)
			replay_panel.choose(replay_panel.source, args.from)
			replay_panel.choose(replay_panel.target, args.to)
			replay_panel.choose(replay_panel.condition, args.when)
			replay_panel.event_key.visible = args.when == "event"
			replay_panel.choose(replay_panel.event_key, args.get("key", ""))
			replay_panel.priority.value = args.priority
			replay_panel.fade.value = args.blend
			replay_panel.limit.value = args.value
	else:
		close_replay_panel()
	var note: String = history.style.get("comments", {}).get(str(step + 1), history.style.tips[id])
	tip.text = "%s   ·   %s    %02d / %02d\n%s\n%s" % [history.style.label, entry.source, step + 1, events.size(), describe(id, entry.arguments), note]
	tip.reset_size()
	if id in buttons:
		buttons[id].modulate = accent
	status.text = entry.tool

func close_replay_panel():
	if not is_instance_valid(replay_panel):
		return
	pointer += Vector2(replay_panel.position)
	cursor.reparent(self, false)
	replay_panel.hide()
	replay_panel.queue_free()
	replay_panel = null

func finish_replay():
	close_replay_panel()
	replay_client.stop()
	replaying = false
	cursor.hide()
	for id in History.TITLES:
		if id in buttons:
			buttons[id].modulate = Color.WHITE
	restore_world()
	status.text = failure if failure else "리플레이 종료   ·   편집 중이던 맵으로 복귀했습니다."
	replay_finished.emit()

func replay_call(name: String, args: Dictionary) -> Dictionary:
	if not waiting or name != events[step].tool or args != JSON.parse_string(JSON.stringify(events[step].arguments, "", false, true)):
		return {"error": "기록된 작업과 요청이 다릅니다."}
	var id := name.trim_prefix("map_")
	if not apply_step(id, args):
		return {"error": failure}
	if id in ["event", "input"] or (id == "graph" and args.op == "set_flag"):
		builder.actor.origin = "MCP"
	action_applied.emit(id)
	return {"applied": name}

func pause_replay(paused: bool):
	var mode := Node.PROCESS_MODE_DISABLED if paused else Node.PROCESS_MODE_INHERIT
	if viewport.process_mode == mode:
		return
	PhysicsServer3D.space_set_active(viewport.find_world_3d().space, not paused)
	viewport.process_mode = mode

func _physics_process(_delta):
	if not replaying and is_instance_valid(hat_timeline):
		hat_timeline.sample_physics_tick()
	if not replaying or not running or step >= events.size():
		return
	var entry: Dictionary = events[step]
	if entry.has("tick") and builder.actor.tick >= entry.tick:
		pause_replay(true)

func highlight_item(list: ItemList, value: String) -> Vector2:
	for i in list.item_count:
		if list.get_item_text(i).get_slice("   ·   ", 0) == value:
			list.select(i)
			list.ensure_current_is_visible()
			return list.global_position + list.get_item_rect(i).get_center() - Vector2(0, list.get_v_scroll_bar().value)
	return list.get_global_rect().get_center()

func _process(delta):
	var is_web := OS.has_feature("web")
	if not is_web:
		mcp.poll(dispatch)
		live_client.poll()
		live_client.poll_reconnect(delta)
	_sync_viewport_update_mode()
	if not replaying:
		elapsed += delta
		if not running and is_instance_valid(get_compare_actor()):
			_sync_compare_preview()
		if running and elapsed >= 0.08:
			flush_drag()
		if hat_camera.update_frame(self, delta):
			mark_viewport_dirty()
		if not is_web:
			_pie_discovery_accum += delta
			if _pie_discovery_accum >= 2.0:
				_pie_discovery_accum = 0.0
				if not is_pie_attached():
					refresh_pie_instances()
			if auto_attach_enabled and not is_pie_attached() and not running:
				_auto_attach_accum += delta
				if _auto_attach_accum >= 0.45:
					_auto_attach_accum = 0.0
					try_auto_attach_pie()
		_telemetry_accum += delta
		if _telemetry_accum >= 0.06:
			_telemetry_accum = 0.0
			if running and not (is_instance_valid(hat_timeline) and hat_timeline.is_movie_loaded()) and not is_pie_attached():
				hat_docks.update_live_telemetry()
		_lock_poll_accum += delta
		if _lock_poll_accum >= 0.5:
			_lock_poll_accum = 0.0
			_poll_collab_locks()
	var mode := "REPLAY" if replaying else ("PIE·LIVE" if is_pie_attached() else ("MOVIE" if (is_instance_valid(hat_timeline) and hat_timeline.is_movie_loaded()) else ("REC" if (is_instance_valid(hat_timeline) and hat_timeline.is_recording()) else ("PLAY" if running else "EDIT"))))
	var state_tag: String = str(live_client.last_frame.get("_matched_state_display", live_client.last_frame.get("state", live_client.subscribed_id))) if is_pie_attached() else (str(builder.actor.state) if (running and is_instance_valid(builder.actor)) else ("노드 %d" % world.get_child_count()))
	var next_phase := "%s  ·  %s" % [mode, state_tag]
	if is_pie_attached() and live_client.read_only_mode:
		next_phase += " · RO-LINK"
	if runtime_3d_limited and is_pie_attached():
		next_phase += " · 3D제한"
	if read_only:
		next_phase += " · RO"
	if history.dirty and not replaying:
		next_phase += " · *"
	if next_phase != _last_phase_text:
		_last_phase_text = next_phase
		phase.text = next_phase
	if not replaying:
		return
	replay_client.poll(replay_call)
	pulse = maxf(0, pulse - delta * 2.6)
	cursor.queue_redraw()
	var entry: Dictionary = events[step]
	var id: String = entry.tool.trim_prefix("map_")
	var args: Dictionary = entry.arguments
	var target: Control = buttons.get(id, screen)
	if waiting:
		var result := replay_client.read_step(step)
		if result.is_empty():
			return
		waiting = false
		if result.has("error"):
			failure = result.error
			finish_replay()
			return
		clicked = true
		pulse = 1
		refresh()
		selection.select(step + 1)
	if not clicked:
		clock += delta
	var live_input := id in ["input", "orbit", "zoom", "stop"] or entry.has("tick")
	var duration: float = maxf(0.01, entry.delay) if live_input else history.style.seconds
	var progress := clock / duration
	if running and entry.has("tick"):
		var ticks: int = int(entry.tick) - builder.actor.tick
		progress = 1.0 if ticks <= 0 else minf(0.95, progress)
		if ticks > maxi(3600, ceili(duration * Engine.physics_ticks_per_second) + 120):
			failure = "입력 틱 간격이 너무 큽니다."
			finish_replay()
			return
	var dest := target.get_global_rect().get_center()
	if is_instance_valid(replay_panel):
		var control: Control
		if args.op in ["controls", "bones"]:
			control = replay_panel.replay_target if progress < 0.65 else replay_panel.apply
		elif args.op == "state":
			control = replay_panel.state_name if progress < 0.5 else replay_panel.add_state
		else:
			control = replay_panel.target if progress < 0.3 else replay_panel.condition if progress < 0.55 else replay_panel.apply_edge
		dest = control.get_global_rect().get_center()
	elif id == "bind" and progress < 0.68:
		if progress < 0.34 and builder.slots().has(args.slot):
			var index := builder.slots().find(args.slot)
			slots.select(index)
			slots.ensure_current_is_visible()
			dest = slots.global_position + slots.get_item_rect(index).get_center() - Vector2(0, slots.get_v_scroll_bar().value)
		else:
			dest = highlight_item(clips, args.clip)
	elif id == "character" and progress < 0.48:
		dest = highlight_item(assets, args.asset)
	elif id == "section" and progress < 0.48 and is_instance_valid(sections):
		for i in sections.item_count:
			if sections.get_item_text(i) == args.id:
				sections.select(i)
		dest = sections.get_global_rect().get_center()
	elif id == "speed" and progress < 0.48:
		speed.text = str(args.value)
		dest = speed.get_global_rect().get_center()
	pointer = pointer.lerp(dest, minf(1, delta * 16))
	var bounds := cursor.size
	var tip_y := pointer.y + 25 if pointer.y + tip.size.y + 60 < bounds.y else pointer.y - tip.size.y - 14
	tip.position = Vector2(clampf(pointer.x + 25 if pointer.x < bounds.x / 2 else pointer.x - tip.size.x - 25, 4, bounds.x - tip.size.x - 4), maxf(tip_y, 6))
	if not clicked and progress >= (1.0 if live_input else 0.87):
		if running and entry.has("tick"):
			pause_replay(true)
		waiting = replay_client.send_step(entry, step)
		if not waiting:
			failure = "MCP 요청을 보낼 수 없습니다."
			finish_replay()
		return
	if clicked:
		clock += delta
		if clock < duration and not live_input:
			return
		if id in buttons:
			target.modulate = Color.WHITE
		clock = 0
		clicked = false
		step += 1
		if step < events.size() and (not running or not events[step].has("tick") or events[step].tick > builder.actor.tick):
			pause_replay(false)
		if step == events.size():
			finish_replay()
		else:
			present_step()

func draw_pointer():
	if pulse > 0:
		cursor.draw_arc(pointer, 10 + (1 - pulse) * 25, 0, TAU, 40, Color(accent, pulse), 3, true)
	var points := PackedVector2Array([pointer, pointer + Vector2(3, 28), pointer + Vector2(10, 21), pointer + Vector2(16, 32), pointer + Vector2(22, 29), pointer + Vector2(16, 18), pointer + Vector2(26, 17), pointer])
	cursor.draw_colored_polygon(points, accent)
	cursor.draw_polyline(points, Color("092235"), 2.5, true)

# --- Per-File Collab Lock, Unlock Request, Force-Steal, Idle Auto-Release & Remote Safe Save ---

const IDLE_TIMEOUT_PRESETS := [0.0, 60.0, 180.0, 300.0, 600.0, 1800.0]

func set_idle_unlock_policy(enabled: bool, timeout_sec: float, timeout_ms_override: int = -1):
	doc_sync.update_lock_idle_policy(history.file_name, studio_id, enabled, timeout_sec, timeout_ms_override)
	if live_client and live_client.connected and history.file_name != "":
		live_client.send_lock_command("lock_config", {
			"file": history.file_name,
			"owner_id": studio_id,
			"idle_auto_release": enabled,
			"idle_timeout_sec": timeout_sec,
		})
	_refresh_lock_ui()

func _on_idle_timeout_selected(idx: int):
	if idx < 0 or idx >= IDLE_TIMEOUT_PRESETS.size():
		return
	var sec := float(IDLE_TIMEOUT_PRESETS[idx])
	set_idle_unlock_policy(sec > 0.0, sec)
	status.text = "유휴 자동 잠금 해제: " + ("사용 안 함 (수동 유지)" if sec <= 0.0 else ("%d분" % int(sec / 60.0)))

func acquire_file_lock(force_steal: bool = false) -> bool:
	if history.file_name == "":
		lease_role = "UNLOCKED"
		lease_fencing_token = 0
		_refresh_lock_ui()
		return false
	var res := doc_sync.acquire_lease(history.file_name, studio_id, studio_label, force_steal)
	if bool(res.get("ok", false)):
		lease_fencing_token = int(res.get("fencing_token", 1))
		lease_role = "WRITER"
		read_only = false
		_banner_mode = ""
		if is_instance_valid(collab_banner):
			collab_banner.visible = false
		if live_client and live_client.connected:
			live_client.send_lock_command("lock_force_steal" if force_steal else "lock_acquire", {
				"file": history.file_name,
				"owner_id": studio_id,
				"owner_name": studio_label,
				"fencing_token": lease_fencing_token,
				"stolen_from": str(res.get("stolen_from", "")),
				"idle_auto_release": doc_sync.idle_auto_release,
				"idle_timeout_sec": doc_sync.idle_timeout_sec,
			})
		status.text = ("잠금 강제 탈취 완료 (%s · token=%d)" if force_steal else "편집 잠금 획득 (%s · token=%d)") % [history.file_name, lease_fencing_token]
		_refresh_lock_ui()
		refresh()
		return true
	lease_role = "LOCKED_RO"
	lease_fencing_token = 0
	read_only = true
	var holder: String = str(res.get("lock", {}).get("owner_name", "다른 스튜디오"))
	status.text = "잠금 보유 중 (%s): %s · 읽기 전용(RO)" % [holder, history.file_name]
	_refresh_lock_ui()
	refresh()
	return false

func release_file_lock(reason: String = "manual"):
	if history.file_name == "":
		return
	doc_sync.release_lease(history.file_name, studio_id, reason)
	lease_role = "UNLOCKED"
	lease_fencing_token = 0
	if live_client and live_client.connected:
		live_client.send_lock_command("lock_release", {
			"file": history.file_name,
			"owner_id": studio_id,
			"reason": reason,
		})
	_refresh_lock_ui()

func extend_file_lock():
	if history.file_name == "" or lease_role != "WRITER":
		return
	var res := doc_sync.touch_activity(history.file_name, studio_id)
	if bool(res.get("ok", false)):
		if live_client and live_client.connected:
			live_client.send_lock_command("lock_touch", {"file": history.file_name, "owner_id": studio_id})
		status.text = "편집 잠금 유휴 타이머 연장됨 (%s)" % history.file_name
	_refresh_lock_ui()

func request_file_unlock(reason: String = "") -> Dictionary:
	if history.file_name == "":
		return {"ok": false, "error_code": "NO_FILE"}
	var res := doc_sync.request_unlock(history.file_name, studio_id, studio_label, reason)
	if bool(res.get("ok", false)):
		var req: Dictionary = res.get("request", {})
		_pending_unlock_request_id = str(req.get("request_id", ""))
		if live_client and live_client.connected:
			live_client.send_lock_command("lock_request_release", req)
		status.text = "잠금 해제 요청을 보냈습니다 (%s). 소유자 응답 대기 중..." % history.file_name
	return res

func respond_to_unlock_request(accepted: bool) -> Dictionary:
	if history.file_name == "" or _pending_unlock_request.is_empty():
		return {"ok": false, "error_code": "NO_PENDING_REQUEST"}
	var req_id := str(_pending_unlock_request.get("request_id", ""))
	if accepted:
		if history.dirty:
			var save_res := history.save_atomic(doc_sync, history.file_name, studio_id, lease_fencing_token)
			if bool(save_res.get("ok", false)):
				_sync_saved_to_live_link()
	var res := doc_sync.respond_unlock_request(history.file_name, req_id, studio_id, accepted)
	var resp: Dictionary = res.get("response", {})
	if accepted:
		lease_role = "LOCKED_RO"
		lease_fencing_token = 0
		read_only = true
	if live_client and live_client.connected and not resp.is_empty():
		live_client.send_lock_command("lock_release_response", resp)
	_pending_unlock_request.clear()
	_banner_mode = ""
	if is_instance_valid(collab_banner):
		collab_banner.visible = false
	status.text = "저장 후 잠금을 양보했습니다 (RO 전환)" if accepted else "잠금 해제 요청을 거절했습니다."
	_refresh_lock_ui()
	refresh()
	return res

func force_steal_file_lock() -> Dictionary:
	if history.file_name == "":
		return {"ok": false, "error_code": "NO_FILE"}
	var ok := acquire_file_lock(true)
	return {"ok": ok, "fencing_token": lease_fencing_token, "role": lease_role}

func reload_from_disk_preserving_view():
	if history.file_name == "":
		return
	var cur_file := history.file_name
	var next := History.new()
	var err := next.read_file(cur_file)
	if err != "":
		status.text = "리로드 실패: " + err
		return
	var saved_cam_mode := hat_camera.mode
	var saved_frame: int = hat_timeline.current_frame if is_instance_valid(hat_timeline) else 0
	move_to(next.position, next)
	history.dirty = false
	hat_camera.mode = saved_cam_mode
	if is_instance_valid(hat_timeline) and hat_timeline.get_total_frames() > 0:
		hat_timeline.scrub_to_frame(mini(saved_frame, hat_timeline.get_total_frames() - 1))
	status.text = "외부 저장본을 뷰/타임라인 상태 보존 채 리로드했습니다: " + cur_file

func _sync_saved_to_live_link():
	if live_client and live_client.connected:
		if is_instance_valid(builder.actor):
			live_client.send_reload_graph(builder.actor.graph, builder.bindings)
		live_client.send_lock_command("doc_saved", {
			"file": history.file_name,
			"sha256": history.base_sha256,
			"owner_id": studio_id,
			"owner_name": studio_label,
			"fencing_token": lease_fencing_token,
		})

func handle_remote_save(payload: Dictionary) -> Dictionary:
	# 4-Gate Remote Safe Save Guard
	# Gate 1: Explicit allowance + Origin/Token check
	if not allow_remote_save:
		return {"ok": false, "status": 403, "error_code": "REMOTE_SAVE_DISABLED"}
	var token := str(payload.get("session_token", ""))
	if remote_save_token != "" and token != remote_save_token:
		return {"ok": false, "status": 403, "error_code": "INVALID_SESSION_TOKEN"}
	# Gate 2: Path whitelist under res://Maps/History/*.json
	var safe_path := DocSyncClass.validate_remote_history_path(str(payload.get("file", "")))
	if safe_path == "":
		return {"ok": false, "status": 400, "error_code": "INVALID_PATH"}
	var clean_file := safe_path.get_file()
	# Gate 3: Lock ownership / fencing_token check
	var req_owner := str(payload.get("owner_id", ""))
	var req_tok := int(payload.get("fencing_token", -1))
	var st := doc_sync.get_lock_status(clean_file)
	if bool(st.get("locked", false)):
		var cur_owner := str(st.lock.get("owner_id", ""))
		var cur_tok := int(st.lock.get("fencing_token", 0))
		if req_owner == "" or req_owner != cur_owner or (req_tok >= 0 and req_tok < cur_tok):
			return {"ok": false, "status": 409, "error_code": "LEASE_STOLEN", "current_lock": st.lock}
	# Gate 4: SHA-256 CAS + client_save_id idempotency + atomic rename
	var content_str := str(payload.get("content", ""))
	if content_str == "" and payload.get("document") is Dictionary:
		content_str = JSON.stringify(payload.document, "  ", false, true)
	if content_str == "":
		return {"ok": false, "status": 400, "error_code": "EMPTY_CONTENT"}
	var expected_sha := str(payload.get("expected_sha256", ""))
	var save_id := str(payload.get("client_save_id", ""))
	var save_res := doc_sync.atomic_save(safe_path, content_str, expected_sha, save_id, req_tok, req_owner)
	if not bool(save_res.get("ok", false)):
		var code := 409 if str(save_res.get("error_code", "")) in ["SHA_CONFLICT", "LEASE_STOLEN"] else 500
		return {"ok": false, "status": code, "error_code": str(save_res.get("error_code", "SAVE_FAILED")), "detail": save_res}
	if history.file_name == clean_file and not history.dirty:
		reload_from_disk_preserving_view()
	if live_client and live_client.connected and is_instance_valid(builder.actor):
		live_client.send_reload_graph(builder.actor.graph, builder.bindings)
	return {"ok": true, "status": 200, "sha256": str(save_res.get("sha256", "")), "deduplicated": bool(save_res.get("deduplicated", false))}

func _poll_collab_locks():
	if history.file_name == "":
		_refresh_lock_ui()
		return
	var now_ms := DocSyncClass.now_unix_ms()
	if lease_role == "WRITER":
		var hb := doc_sync.heartbeat(history.file_name, studio_id, now_ms)
		if not bool(hb.get("ok", false)):
			var err_c := str(hb.get("error_code", ""))
			lease_role = "LOCKED_RO"
			lease_fencing_token = 0
			read_only = true
			if err_c == "IDLE_EXPIRED":
				_show_collab_banner("idle_released", "지정 시간 동안 업데이트가 없어 편집 잠금이 자동 해제되었습니다 (RO 전환).", "다시 잠금", "닫기")
				status.text = "유휴 시간 만료로 잠금이 자동 해제되었습니다 (읽기 전용)."
			else:
				_show_collab_banner("idle_released", "다른 스튜디오가 편집 잠금을 강제 탈취해 읽기 전용(RO)으로 전환되었습니다.", "충돌 사본 저장", "해제 요청")
				status.text = "잠금이 다른 스튜디오로 이동되었습니다 (RO)."
			_refresh_lock_ui()
			refresh()
			return
		var req := doc_sync.poll_unlock_request(history.file_name, studio_id, now_ms)
		if not req.is_empty():
			_pending_unlock_request = req
			var rname := str(req.get("requester_name", req.get("requester_id", "동료")))
			_show_collab_banner("unlock_req", "%s님이 '%s' 잠금 해제를 요청했습니다." % [rname, history.file_name], "저장 후 양보", "거절")
	elif lease_role == "LOCKED_RO":
		if _pending_unlock_request_id != "":
			var resp := doc_sync.poll_unlock_response(history.file_name, studio_id)
			if not resp.is_empty():
				_pending_unlock_request_id = ""
				if bool(resp.get("accepted", false)):
					status.text = "상대방이 잠금을 양보했습니다. 자동으로 편집 잠금을 획득합니다."
					acquire_file_lock(false)
					return
				else:
					status.text = "상대방이 잠금 해제 요청을 거절했습니다. 필요 시 [강제 탈취]를 사용할 수 있습니다."
		var ext := doc_sync.check_external_change(History.DIR + history.file_name, history.base_sha256)
		if bool(ext.get("changed", false)):
			if not history.dirty:
				reload_from_disk_preserving_view()
			else:
				_show_collab_banner("external_dirty", "디스크의 '%s' 파일이 외부에서 갱신되었습니다." % history.file_name, "디스크 리로드", "현재 편집 유지")
	_refresh_lock_ui()

func _show_collab_banner(mode: String, msg: String, primary_text: String, secondary_text: String):
	_banner_mode = mode
	if is_instance_valid(collab_banner):
		collab_banner_label.text = msg
		btn_banner_primary.text = primary_text
		btn_banner_secondary.text = secondary_text
		collab_banner.visible = true

func _on_collab_banner_primary():
	match _banner_mode:
		"unlock_req": respond_to_unlock_request(true)
		"external_dirty":
			reload_from_disk_preserving_view()
			collab_banner.visible = false
		"idle_released":
			acquire_file_lock(false)
			collab_banner.visible = false

func _on_collab_banner_secondary():
	match _banner_mode:
		"unlock_req": respond_to_unlock_request(false)
		"external_dirty": collab_banner.visible = false
		"idle_released": collab_banner.visible = false

func _on_pie_lock_event(msg: Dictionary):
	var t := str(msg.get("type", ""))
	var f := str(msg.get("file", ""))
	if f != "" and history.file_name != "" and f != history.file_name:
		return
	if t == "lock_request_release" and lease_role == "WRITER":
		_pending_unlock_request = msg
		var rname := str(msg.get("requester_name", msg.get("requester_id", "원격 스튜디오")))
		_show_collab_banner("unlock_req", "%s님이 '%s' 잠금 해제를 요청했습니다." % [rname, history.file_name], "저장 후 양보", "거절")
	elif t == "lock_release_response" and str(msg.get("requester_id", "")) == studio_id:
		if bool(msg.get("accepted", false)):
			acquire_file_lock(false)
		else:
			status.text = "원격 소유자가 잠금 해제 요청을 거절했습니다."
	elif t == "lock_stolen" and str(msg.get("stolen_from", "")) == studio_id:
		lease_role = "LOCKED_RO"
		lease_fencing_token = 0
		read_only = true
		_refresh_lock_ui()
		refresh()
		status.text = "다른 스튜디오가 잠금을 강제 탈취했습니다 (읽기 전용 전환)."

func _on_pie_doc_saved(msg: Dictionary):
	var f := str(msg.get("file", ""))
	if f != "" and f == history.file_name and lease_role != "WRITER":
		if not history.dirty:
			reload_from_disk_preserving_view()
		else:
			_show_collab_banner("external_dirty", "원격 스튜디오가 '%s'를 저장했습니다." % f, "디스크 리로드", "현재 편집 유지")

func _refresh_lock_ui():
	if not is_instance_valid(lock_badge):
		return
	var has_file := history.file_name != ""
	var st := doc_sync.get_lock_status(history.file_name) if has_file else {}
	if lease_role == "WRITER" and bool(st.get("locked", false)):
		var rem_ms := int(st.get("lock", {}).get("idle_remaining_ms", -1))
		var rem_txt := ""
		if rem_ms >= 0:
			var s := ceili(float(rem_ms) / 1000.0)
			rem_txt = " · %02d:%02d" % [s / 60, s % 60]
		lock_badge.text = "🔒 WRITER%s" % rem_txt
		lock_badge.modulate = Color("66e2c4")
	elif has_file and bool(st.get("locked", false)):
		var owner_n := str(st.get("lock", {}).get("owner_name", "다른 스튜디오"))
		lock_badge.text = "🔒 RO · %s" % owner_n
		lock_badge.modulate = Color("ff9f43")
	else:
		lock_badge.text = "🔓 UNLOCKED"
		lock_badge.modulate = Color("b8c8de")
	if is_instance_valid(btn_extend_lock):
		btn_extend_lock.visible = (lease_role == "WRITER") and has_file
	if is_instance_valid(btn_request_unlock):
		btn_request_unlock.visible = (lease_role == "LOCKED_RO") and has_file and bool(st.get("locked", false))
	if is_instance_valid(btn_force_steal):
		btn_force_steal.visible = (lease_role == "LOCKED_RO") and has_file and bool(st.get("locked", false))
	if is_instance_valid(lock_menu_btn) and is_instance_valid(lock_badge):
		var narrow_lock: bool = size.x > 20.0 and size.x < 1050.0
		if narrow_lock:
			if lease_role == "WRITER" and bool(st.get("locked", false)):
				lock_menu_btn.text = "🔒 WRITER ▾"
			elif has_file and bool(st.get("locked", false)):
				lock_menu_btn.text = "🔒 RO ▾"
			else:
				lock_menu_btn.text = "🔓 ▾"
		else:
			lock_menu_btn.text = lock_badge.text + " ▾"
		lock_menu_btn.modulate = lock_badge.modulate
	if is_instance_valid(_lock_menu_popup):
		var locked_flag := has_file and bool(st.get("locked", false))
		_lock_menu_popup.set_item_disabled(_lock_menu_popup.get_item_index(10), not has_file or lease_role == "LOCKED_RO")
		_lock_menu_popup.set_item_disabled(_lock_menu_popup.get_item_index(11), not (lease_role == "LOCKED_RO" and locked_flag))
		_lock_menu_popup.set_item_disabled(_lock_menu_popup.get_item_index(12), not (lease_role == "LOCKED_RO" and locked_flag))
	if is_instance_valid(_idle_sub_popup) and is_instance_valid(idle_timeout_picker):
		for ii in _idle_sub_popup.item_count:
			_idle_sub_popup.set_item_checked(ii, ii == idle_timeout_picker.selected)
	if is_instance_valid(_network_menu_popup):
		var locked_flag2 := has_file and bool(st.get("locked", false))
		_network_menu_popup.set_item_disabled(_network_menu_popup.get_item_index(10), not has_file or lease_role == "LOCKED_RO")
		_network_menu_popup.set_item_disabled(_network_menu_popup.get_item_index(11), not (lease_role == "LOCKED_RO" and locked_flag2))
		_network_menu_popup.set_item_disabled(_network_menu_popup.get_item_index(12), not (lease_role == "LOCKED_RO" and locked_flag2))

