@tool
extends RefCounted

# Havok Animation Tool (HAT) 2015.1 Inspection, Control, Review & Connection Docks
# Direct parity with:
# - hkActiveNodeList.xaml.cs (Active Nodes)
# - hkInternalStatePanel.cs (Node Internal State)
# - Events dock (Shift+E) & Variables dock (Shift+V)
# - hkReviewList.xaml.cs (#hashtag Reviews)
# - Output / Rebuild Errors (Ctrl+E) / Find Results (Ctrl+F)
# - ConnectDialog.cs (Network > Connect..., Shift+N)

const HatShortcuts = preload("hat_shortcuts.gd")
const Graph = preload("res://runtime/motion_graph.gd")

var studio
var active_nodes_panel: VBoxContainer
var internal_state_panel: VBoxContainer
var events_panel: VBoxContainer
var variables_panel: VBoxContainer
var reviews_panel: VBoxContainer
var output_panel: VBoxContainer
var rebuild_panel: VBoxContainer
var find_panel: VBoxContainer

var _active_tree: Tree
var _internal_tree: Tree
var _events_list: VBoxContainer
var _vars_list: VBoxContainer
var _var_name_edit: LineEdit
var _reviews_tag_bar: HFlowContainer
var _reviews_tree: Tree
var _review_filter_tag: String = ""
var _output_log: RichTextLabel
var _rebuild_tree: Tree
var _find_input: LineEdit
var _find_tree: Tree

var _last_events_sig: String = ""
var _last_vars_sig: String = ""
var _last_reviews_sig: String = ""
var remote_host: String = "127.0.0.1"
var remote_port: int = 17643
var remote_connected: bool = false
var remote_debug_enabled: bool = true

signal node_selected(state_id: String, open_scratchpad: bool)
signal event_raised(edge_id: String)
signal connection_changed(mode: String, connected: bool)

func build_all(owner_studio):
	studio = owner_studio
	_build_active_nodes()
	_build_internal_state()
	_build_events()
	_build_variables()
	_build_reviews()
	_build_output()
	_build_rebuild_errors()
	_build_find_results()
	log_output("MotionStudio HAT 2015.1 워크스페이스 초기화 완료 (F1: 단축키, Shift+N: 연동)")

func _header(parent: Control, text: String, color := "78dec7") -> Label:
	var l := Label.new()
	l.text = text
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
	_header(internal_state_panel, "Node Internal State  ·  실시간/무비 프레임 내부 상태")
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
	_header(events_panel, "Events (Shift+E)  ·  실시간 이벤트 발화")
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
	_header(variables_panel, "Variables (Shift+V)  ·  그래프 논리 변수")
	var add_row := HBoxContainer.new()
	add_row.add_theme_constant_override("separation", 4)
	variables_panel.add_child(add_row)
	_var_name_edit = LineEdit.new()
	_var_name_edit.placeholder_text = "새 변수 이름"
	_var_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_row.add_child(_var_name_edit)
	var btn_add := Button.new()
	btn_add.text = "+ Add"
	btn_add.pressed.connect(func():
		var actor = studio.builder.actor
		if not is_instance_valid(actor) or studio.running:
			log_output("변수는 편집 모드에서 캐릭터가 있을 때 추가할 수 있습니다.")
			return
		var nm := _var_name_edit.text.strip_edges()
		if nm.is_empty():
			nm = "Var_%d" % (actor.graph.get("variables", {}).size() + 1)
		var id := "V" + str(actor.graph.revision + 1)
		while actor.graph.get("variables", {}).has(id):
			id += "_"
		studio.perform("graph", {"op": "variable", "id": id, "name": nm, "value": false}, "UI")
		_var_name_edit.clear()
		refresh_static())
	add_row.add_child(btn_add)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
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
	var h := _header(row, "Output  ·  HAT 이벤트·리빌드·연동 로그")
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
			row.set_text(2, "Default: %s" % str(v.value))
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

func refresh_static():
	_refresh_events_panel()
	_refresh_variables_panel()
	_refresh_reviews_panel()

func _refresh_events_panel():
	var actor = studio.builder.actor if is_instance_valid(studio) else null
	var sig := ""
	if is_instance_valid(actor):
		sig = str(actor.graph.revision) + ":" + str(studio.running) + ":" + str(actor.graph.edges.size())
	if sig == _last_events_sig:
		return
	_last_events_sig = sig
	for c in _events_list.get_children():
		c.queue_free()
	if not is_instance_valid(actor):
		var empty := Label.new()
		empty.text = "캐릭터를 배치하면 이벤트 목록이 표시됩니다."
		empty.add_theme_color_override("font_color", Color("8da5be"))
		_events_list.add_child(empty)
		return
	var found := 0
	for eid in actor.graph.edges:
		var e: Dictionary = actor.graph.edges[eid]
		if e.when != "event":
			continue
		found += 1
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		_events_list.add_child(row)
		var lbl := Label.new()
		lbl.text = "%s (%s→%s)" % [eid, e.from, e.to]
		lbl.tooltip_text = "%s (%s -> %s)" % [eid, e.from, e.to]
		lbl.clip_text = true
		lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.add_theme_font_size_override("font_size", 12)
		row.add_child(lbl)
		var btn := Button.new()
		btn.text = "Raise"
		btn.custom_minimum_size = Vector2(54, 24)
		btn.disabled = not studio.running
		var edge_id: String = eid
		btn.pressed.connect(func():
			if studio.running:
				studio.perform("event", {"id": edge_id}, "UI")
				event_raised.emit(edge_id)
				log_output("Event Raised: " + edge_id))
		row.add_child(btn)
	if found == 0:
		var none_lbl := Label.new()
		none_lbl.text = "등록된 이벤트 전이가 없습니다. (전이 조건을 'event'로 설정하세요)"
		none_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		none_lbl.add_theme_color_override("font_color", Color("8da5be"))
		_events_list.add_child(none_lbl)

func _refresh_variables_panel():
	var actor = studio.builder.actor if is_instance_valid(studio) else null
	var sig := ""
	if is_instance_valid(actor):
		sig = str(actor.graph.revision) + ":" + str(studio.running) + ":" + str(actor.flags)
	if sig == _last_vars_sig:
		return
	_last_vars_sig = sig
	for c in _vars_list.get_children():
		c.queue_free()
	if not is_instance_valid(actor):
		return
	var vars: Dictionary = actor.graph.get("variables", {})
	if vars.is_empty():
		var empty := Label.new()
		empty.text = "등록된 변수가 없습니다."
		empty.add_theme_color_override("font_color", Color("8da5be"))
		_vars_list.add_child(empty)
		return
	for vid in vars:
		var v: Dictionary = vars[vid]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		_vars_list.add_child(row)
		var cb := CheckBox.new()
		cb.text = "%s (%s)" % [v.name, vid]
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.button_pressed = bool(actor.flags.get(vid, v.value)) if studio.running else bool(v.value)
		var var_id: String = vid
		var var_name: String = v.name
		cb.toggled.connect(func(on):
			if studio.running:
				studio.perform("graph", {"op": "set_flag", "id": var_id, "value": on}, "UI")
				log_output("Variable Set: %s = %s" % [var_id, str(on)])
			else:
				studio.perform("graph", {"op": "variable", "id": var_id, "name": var_name, "value": on}, "UI"))
		row.add_child(cb)

func collect_review_notes() -> Array:
	# Extract #hashtag annotations from history comments and graph state notes (hkReviewList parity)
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

func update_live_telemetry(movie_frame: Dictionary = {}):
	if not is_instance_valid(studio):
		return
	var actor = studio.builder.actor
	if not is_instance_valid(actor):
		_active_tree.clear()
		_internal_tree.clear()
		return

	var state_id: String = str(movie_frame.get("state", actor.state if studio.running else actor.graph.start))
	var doc: Dictionary = actor.graph
	var node_def: Dictionary = doc.nodes.get(state_id, {})
	var clip_name: String = str(movie_frame.get("clip", studio.builder.bindings.get(state_id, "미연결")))
	var weights: Dictionary = movie_frame.get("weights", actor.weights if studio.running else {})

	# --- Active Nodes Tree (hkActiveNodeList) ---
	_active_tree.clear()
	var aroot := _active_tree.create_item()
	var sm_item := _active_tree.create_item(aroot)
	sm_item.set_text(0, "Root StateMachine")
	sm_item.set_text(1, "StateMachine")
	sm_item.set_text(2, "1.00")
	sm_item.set_custom_color(0, HatShortcuts.NODE_COLORS.state_machine)
	sm_item.set_metadata(0, state_id)

	if state_id != "":
		var st_item := _active_tree.create_item(sm_item)
		st_item.set_text(0, "%s (%s)" % [node_def.get("name", state_id), state_id])
		st_item.set_text(1, "State")
		st_item.set_text(2, "1.00")
		st_item.set_custom_color(0, HatShortcuts.NODE_COLORS.state_machine)
		st_item.set_metadata(0, state_id)

		var parent_for_clip := st_item
		if node_def.has("blend"):
			var bl := _active_tree.create_item(st_item)
			bl.set_text(0, "Blend (%s)" % node_def.blend.mode)
			bl.set_text(1, "Blend")
			bl.set_text(2, "1.00")
			bl.set_custom_color(0, HatShortcuts.NODE_COLORS.blend)
			bl.set_metadata(0, state_id)
			parent_for_clip = bl
		if node_def.has("layer"):
			var ly := _active_tree.create_item(st_item)
			ly.set_text(0, "Layer (%s)" % node_def.layer.clip)
			ly.set_text(1, "Layer")
			ly.set_text(2, "%.2f" % float(node_def.layer.weight))
			ly.set_custom_color(0, HatShortcuts.NODE_COLORS.blend)
			ly.set_metadata(0, state_id)

		var cl := _active_tree.create_item(parent_for_clip)
		cl.set_text(0, clip_name)
		cl.set_text(1, "Clip")
		cl.set_text(2, "1.00")
		cl.set_custom_color(0, HatShortcuts.NODE_COLORS.clip)
		cl.set_metadata(0, state_id)

		if actor.modifier != null:
			var md := _active_tree.create_item(st_item)
			md.set_text(0, "PoseModifier (FootIK/Torso)")
			md.set_text(1, "Modifier")
			md.set_text(2, "1.00" if actor.modifier.active else "0.00")
			md.set_custom_color(0, HatShortcuts.NODE_COLORS.modifier)
			md.set_metadata(0, state_id)

	# --- Node Internal State Tree (hkInternalStatePanel) ---
	_internal_tree.clear()
	var iroot := _internal_tree.create_item()
	var add_kv := func(parent_item: TreeItem, k: String, v: String, col := Color("dce8f5")):
		var row := _internal_tree.create_item(parent_item)
		row.set_text(0, k)
		row.set_text(1, v)
		row.set_custom_color(1, col)
		return row

	var mode_tag := "Movie Frame" if not movie_frame.is_empty() else ("Live Simulation" if studio.running else "Edit / Ready")
	add_kv.call(iroot, "Source Mode", mode_tag, Color("fde578") if not movie_frame.is_empty() else Color("4bd7af"))
	add_kv.call(iroot, "Active State", "%s (%s)" % [node_def.get("name", state_id), state_id], HatShortcuts.NODE_COLORS.state_machine)
	add_kv.call(iroot, "Bound Clip", clip_name, HatShortcuts.NODE_COLORS.clip)
	var tick_val: int = int(movie_frame.get("tick", actor.tick))
	var st_time: float = float(movie_frame.get("state_time", actor.state_time))
	var clip_len := 0.0
	var player := actor.get_node_or_null("AnimationPlayer") as AnimationPlayer
	if is_instance_valid(player) and player.has_animation(state_id):
		clip_len = player.get_animation(state_id).length
	add_kv.call(iroot, "Tick / Graph Rev", "%d  /  rev.%d" % [tick_val, doc.revision])
	add_kv.call(iroot, "Local Time / Duration", "%.3fs / %.3fs" % [st_time, clip_len])
	var pos_arr = movie_frame.get("position", [actor.position.x, actor.position.y, actor.position.z])
	add_kv.call(iroot, "World Position", "(%.2f, %.2f, %.2f)" % [pos_arr[0], pos_arr[1], pos_arr[2]])
	add_kv.call(iroot, "Heading Yaw", "%.1f°" % rad_to_deg(float(movie_frame.get("yaw", actor.rotation.y))))

	if not weights.is_empty():
		var w_branch := add_kv.call(iroot, "Blend Weights", "%d channels" % weights.size(), HatShortcuts.NODE_COLORS.blend)
		for wk in weights:
			add_kv.call(w_branch, str(wk), "%.3f" % float(weights[wk]))

	var winner: String = str(movie_frame.get("winner", ""))
	if movie_frame.is_empty() and actor.last_result:
		var tr: Dictionary = actor.inspect_frame(actor.last_result)
		winner = tr.winner
		add_kv.call(iroot, "Transition Winner", winner if winner != "" else "—", Color("4bd7af") if winner != "" else Color("8da5be"))
		if tr.event != "":
			add_kv.call(iroot, "Last Raised Event", tr.event, Color("ff9f43"))
		var cond_branch := add_kv.call(iroot, "Condition Trace", "%d evaluated" % tr.conditions.size())
		for c in tr.conditions:
			var status_txt := "WINNER" if c.id == tr.winner else ("PASS" if c.passed else "FAIL")
			add_kv.call(cond_branch, "%s (%s)" % [c.id, c.condition], "%s [pri:%d]" % [status_txt, c.priority],
				Color("4bd7af") if c.passed else Color("ff7b88"))
	elif not movie_frame.is_empty():
		add_kv.call(iroot, "Transition Winner", winner if winner != "" else "—")
		var failed: Array = movie_frame.get("failed", [])
		if not failed.is_empty():
			add_kv.call(iroot, "Failed Conditions", ", ".join(failed), Color("ff7b88"))

	if not actor.flags.is_empty():
		var f_branch := add_kv.call(iroot, "Active Variables", "%d flags" % actor.flags.size())
		for fid in actor.flags:
			add_kv.call(f_branch, fid, str(actor.flags[fid]))

func show_connect_dialog() -> AcceptDialog:
	# Exact HAT Network > Connect... (Shift+N) ConnectDialog.cs parity
	var existing := studio.get_node_or_null("HatConnectDialog") as AcceptDialog
	if is_instance_valid(existing):
		existing.popup_centered_clamped(Vector2i(560, 420), 0.9)
		return existing
	var dialog := AcceptDialog.new()
	dialog.name = "HatConnectDialog"
	dialog.title = "Network > Connect... (Shift+N)  ·  HAT Live Link / Remote VDB"
	dialog.ok_button_text = "닫기"
	studio.add_child(dialog)

	var root := VBoxContainer.new()
	root.custom_minimum_size = Vector2(520, 340)
	root.add_theme_constant_override("separation", 8)
	dialog.add_child(root)

	_header(root, "Connection Mode (Local Simulation / Remote MCP-VDB / Movie File)")

	var mode_tabs := TabContainer.new()
	mode_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(mode_tabs)

	# Tab 1: Remote TCP / MCP-VDB
	var remote_tab := VBoxContainer.new()
	remote_tab.name = "Remote Connection"
	remote_tab.add_theme_constant_override("separation", 6)
	mode_tabs.add_child(remote_tab)

	var host_row := HBoxContainer.new()
	host_row.add_theme_constant_override("separation", 6)
	remote_tab.add_child(host_row)
	var h_lbl := Label.new()
	h_lbl.text = "Host / IP:"
	host_row.add_child(h_lbl)
	var host_edit := LineEdit.new()
	host_edit.text = remote_host
	host_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host_row.add_child(host_edit)
	var p_lbl := Label.new()
	p_lbl.text = "Port:"
	host_row.add_child(p_lbl)
	var port_spin := SpinBox.new()
	port_spin.min_value = 1024
	port_spin.max_value = 65535
	port_spin.value = remote_port
	host_row.add_child(port_spin)

	var status_lbl := Label.new()
	status_lbl.text = "Status: Connected (MCP/VDB Listening on 127.0.0.1:17643)" if studio.mcp.server.is_listening() else "Status: Disconnected (Local Simulation Mode)"
	status_lbl.add_theme_color_override("font_color", Color("4bd7af") if studio.mcp.server.is_listening() else Color("fde578"))
	remote_tab.add_child(status_lbl)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 6)
	remote_tab.add_child(btn_row)
	var btn_connect := Button.new()
	btn_connect.text = "Disconnect" if studio.mcp.server.is_listening() else "Connect / Listen"
	btn_connect.pressed.connect(func():
		remote_host = host_edit.text.strip_edges()
		remote_port = int(port_spin.value)
		studio.action("mcp")
		remote_connected = studio.mcp.server.is_listening()
		btn_connect.text = "Disconnect" if remote_connected else "Connect / Listen"
		status_lbl.text = "Status: Connected (%s:%d)" % [remote_host, remote_port] if remote_connected else "Status: Disconnected"
		status_lbl.add_theme_color_override("font_color", Color("4bd7af") if remote_connected else Color("fde578"))
		connection_changed.emit("remote", remote_connected)
		log_output("Network Connection: %s (%s:%d)" % ["Connected" if remote_connected else "Disconnected", remote_host, remote_port]))
	btn_row.add_child(btn_connect)

	var char_tree := Tree.new()
	char_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	char_tree.columns = 3
	char_tree.column_titles_visible = true
	char_tree.hide_root = true
	char_tree.set_column_title(0, "Enable Debug")
	char_tree.set_column_title(1, "Character Name")
	char_tree.set_column_title(2, "Active State")
	var croot := char_tree.create_item()
	if is_instance_valid(studio.builder.actor):
		var crow := char_tree.create_item(croot)
		crow.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		crow.set_checked(0, remote_debug_enabled)
		crow.set_editable(0, true)
		crow.set_text(1, studio.builder.folder.get_file() if studio.builder.folder != "" else "Character")
		crow.set_text(2, studio.builder.actor.state if studio.running else studio.builder.actor.graph.start)
	char_tree.item_edited.connect(func():
		var sel := char_tree.get_edited()
		if sel:
			remote_debug_enabled = sel.is_checked(0))
	remote_tab.add_child(char_tree)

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
		if studio.mcp.server.is_listening():
			studio.action("mcp")
		remote_connected = false
		connection_changed.emit("local", true)
		log_output("Switched to Local Simulation mode.")
		dialog.hide())
	local_tab.add_child(btn_local)

	# Tab 3: File Connection (Movie .mst)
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
	dialog.popup_centered_clamped(Vector2i(560, 420), 0.9)
	return dialog
