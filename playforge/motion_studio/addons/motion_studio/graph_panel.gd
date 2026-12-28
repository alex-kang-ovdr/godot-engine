@tool
extends Window

# MotionStudio Behavior / State Machine Editor with Havok Animation Tool (HAT) 2015.1 Parity
# Supports both Docked (inside HAT workspace) and Floating Window modes, plus:
# - Graph View (G) & Flow View (F / Shift+F)
# - HAT Toolbar: Parent, Zoom Extents (Shift+Z), Zoom Selected (Ctrl+Shift+Z), Organize,
#   Auto-Rename (R), Rename (F2), State & Transition Scratchpad, Review #hashtag Note
# - HAT Mouse Gestures: Ctrl+RMB (Add Empty State at cursor), Alt+RMB (Zoom Extents All),
#   Shift+LMB on State (Live Raise Event), Double-Click (Drill-Down / Scratchpad),
#   Ctrl+Double-Click (Focus Scratchpad), LMB Port Drag (Create Transition)
# - HAT Selection Shortcuts: Ctrl+A (All), Shift+A (States), Ctrl+Shift+A (Transitions),
#   Delete / Shift+Delete

const Graph = preload("res://addons/motion_studio/runtime/motion_graph.gd")
const HatShortcuts = preload("hat_shortcuts.gd")

const ANY_STATE_NODE := "__ANY_STATE__"
const ANY_GRP_PREFIX := "__ANY_GRP__"
const SUBSM_PREFIX := "__SUBSM__"
const FRAME_PREFIX := "__FRAME__"
const GROUP_ACCENTS := [
	Color("#58c7ff"),
	Color("#64e6b8"),
	Color("#f2b66d"),
	Color("#b48eff"),
	Color("#f27999"),
	Color("#7ed957"),
	Color("#5eead4"),
	Color("#facc15"),
]

enum ViewMode { GRAPH, FLOW }

static func _encode_group_node_id(prefix: String, gpath: String) -> String:
	return prefix + gpath.to_utf8_buffer().hex_encode()

static func group_accent_color(gpath: String) -> Color:
	var root_seg := gpath.get_slice("/", 0)
	var h: int = abs(root_seg.hash()) % GROUP_ACCENTS.size()
	var col: Color = GROUP_ACCENTS[h]
	var depth := gpath.count("/")
	if depth > 0:
		col = col.lightened(minf(0.24, 0.10 * float(depth)))
	return col

static func _format_edge_line(eid: String, e: Dictionary, tag: String) -> String:
	var fl := []
	if e.get("disabled", false): fl.append("Dis")
	if e.get("delay_state_change", false): fl.append("Delay")
	if e.get("uninterruptible", false): fl.append("Unint")
	if e.get("abut_end", false): fl.append("Abut")
	if e.get("allow_self", false): fl.append("Self")
	if float(e.get("trigger_enter", 0.0)) > 0.0 or float(e.get("trigger_exit", 0.0)) > 0.0:
		fl.append("Iv%" if bool(e.get("trigger_normalized", false)) else "Iv")
	var fgs = e.get("from_groups", [])
	var exs = e.get("exclude_from", [])
	var src_txt := str(e.get("from", ""))
	if src_txt == "*" and fgs is Array and not fgs.is_empty():
		src_txt = "*[" + ",".join(fgs) + "]"
	if src_txt.begins_with("*") and exs is Array and not exs.is_empty():
		src_txt += "(-%d)" % exs.size()
	var cond_txt := str(e.get("event_name", e.get("when", "")))
	if str(e.get("key", "")) != "":
		cond_txt += " [" + str(e.key) + "]"
	var fsuf := (" {" + ",".join(fl) + "}") if not fl.is_empty() else ""
	var g_txt := str(e.get("guard", "")).strip_edges()
	var gsuf := (" [if " + g_txt + "]") if g_txt != "" else ""
	return "[%s] %s: %s→%s (%s, p=%d)%s%s" % [tag, eid, src_txt, str(e.get("to", "")), cond_txt, int(e.get("priority", 0)), fsuf, gsuf]

static func _make_styled_tooltip(for_text: String) -> Control:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#0e1726")
	sb.border_color = Color("#48789e")
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(5)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 7
	sb.content_margin_bottom = 7
	panel.add_theme_stylebox_override("panel", sb)
	var lbl := Label.new()
	lbl.text = for_text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.custom_minimum_size = Vector2(280, 0)
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", Color("#e8f2ff"))
	panel.add_child(lbl)
	return panel

class SubSMMinimapControl extends Control:
	var owner_panel
	var group_path: String = ""
	var member_ids: Array[String] = []
	var sub_groups: Array[String] = []
	var mini_rects: Dictionary = {}   # sid -> Rect2
	var internal_edges: Array[Dictionary] = []
	var helper_states: Dictionary = {} # sid -> bool (clip-only reference slot)
	var in_count: int = 0
	var out_count: int = 0
	var hovered_state_id: String = ""
	var active_state_id: String = ""
	var active_winner_edge: String = ""
	var accent_color: Color = Color("#58c7ff")
	var _layout_size: Vector2 = Vector2(240.0, 144.0)
	var _doc_ref: Dictionary = {}

	signal mini_state_clicked(sid: String, raise_event: bool)
	signal expand_requested(group_path: String)

	func _init():
		custom_minimum_size = Vector2(240.0, 144.0)
		mouse_filter = MOUSE_FILTER_STOP
		clip_contents = true
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_exited.connect(func():
			if hovered_state_id != "":
				hovered_state_id = ""
				queue_redraw())

	func _notification(what: int):
		if what == NOTIFICATION_RESIZED and size.x >= 120.0 and size.y >= 80.0 and not _doc_ref.is_empty():
			if absf(size.x - _layout_size.x) > 4.0 or absf(size.y - _layout_size.y) > 4.0:
				_compute_layout(size)
				queue_redraw()

	func configure(panel, gpath: String, doc: Dictionary, members: Array, child_groups: Array, accent: Color):
		owner_panel = panel
		group_path = gpath
		_doc_ref = doc
		accent_color = accent
		member_ids.clear()
		var member_set := {}
		for m in members:
			var sid := str(m)
			member_ids.append(sid)
			member_set[sid] = true
		sub_groups.clear()
		for sg in child_groups:
			sub_groups.append(str(sg))

		# Identify helper clip-slot states generically (referenced by blend/selector/layer/generator with 0 outgoing edges)
		helper_states.clear()
		var ref_set := {}
		var has_out := {}
		for sid_v in doc.get("nodes", {}):
			var nd: Dictionary = doc.nodes[sid_v]
			for c in nd.get("blend", {}).get("clips", []): ref_set[str(c)] = true
			if nd.get("blend") is Dictionary and str(nd.blend.get("center_clip", "")) != "": ref_set[str(nd.blend.center_clip)] = true
			for c in nd.get("selector", {}).get("clips", []): ref_set[str(c)] = true
			if nd.has("layer"): ref_set[str(nd.layer.get("clip", ""))] = true
			for ly in nd.get("layers", []):
				if ly is Dictionary: ref_set[str(ly.get("clip", ""))] = true
			if nd.has("generator"):
				for gc in nd.generator.get("clips", []): ref_set[str(gc)] = true

		internal_edges.clear()
		in_count = 0
		out_count = 0
		for eid in doc.get("edges", {}):
			var e: Dictionary = doc.edges[eid]
			if e.get("disabled", false):
				continue
			var ef := str(e.get("from", ""))
			var et := str(e.get("to", ""))
			if ef != "*":
				has_out[ef] = true
				var f_in := member_set.has(ef)
				var t_in := member_set.has(et)
				if f_in and t_in:
					internal_edges.append({"id": str(eid), "from": ef, "to": et})
				elif not f_in and t_in:
					in_count += 1
				elif f_in and not t_in:
					out_count += 1
			else:
				var t_in := member_set.has(et)
				var any_in_matches := false
				var any_out_matches := false
				for sid_all in doc.get("nodes", {}):
					var s_str := str(sid_all)
					if Graph.edge_can_ever_match_source(doc, e, s_str):
						if member_set.has(s_str):
							any_in_matches = true
						else:
							any_out_matches = true
				if t_in and any_out_matches:
					in_count += 1
				if not t_in and any_in_matches:
					out_count += 1
		for sid in member_ids:
			if ref_set.has(sid) and not has_out.has(sid):
				helper_states[sid] = true

		_compute_layout(custom_minimum_size)
		queue_redraw()

	func _compute_layout(target_sz: Vector2):
		_layout_size = target_sz
		mini_rects.clear()
		var cnt := member_ids.size()
		if cnt == 0:
			return
		var plot := Rect2(7.0, 8.0, maxf(100.0, target_sz.x - 14.0), maxf(50.0, target_sz.y - 31.0))
		var box_sz := Vector2(40.0, 18.0)
		if cnt > 22: box_sz = Vector2(18.0, 10.0)
		elif cnt > 14: box_sz = Vector2(22.0, 12.0)
		elif cnt > 8: box_sz = Vector2(28.0, 14.0)
		elif cnt > 4: box_sz = Vector2(36.0, 16.0)

		var min_x := INF
		var max_x := -INF
		var min_y := INF
		var max_y := -INF
		var nodes: Dictionary = _doc_ref.get("nodes", {})
		for sid in member_ids:
			var nd: Dictionary = nodes.get(sid, {})
			var nx := float(nd.get("x", 0.0))
			var ny := float(nd.get("y", 0.0))
			min_x = minf(min_x, nx)
			max_x = maxf(max_x, nx)
			min_y = minf(min_y, ny)
			max_y = maxf(max_y, ny)
		var span_x := max_x - min_x
		var span_y := max_y - min_y
		var avail_w := maxf(4.0, plot.size.x - box_sz.x)
		var avail_h := maxf(4.0, plot.size.y - box_sz.y)

		var rects_arr: Array[Rect2] = []
		var cols := maxi(1, int(ceil(sqrt(float(cnt) * plot.size.x / maxf(1.0, plot.size.y)))))
		var rows := maxi(1, int(ceil(float(cnt) / float(cols))))
		for i in cnt:
			var sid := member_ids[i]
			var nd: Dictionary = nodes.get(sid, {})
			var u := (float(nd.get("x", 0.0)) - min_x) / span_x if span_x > 1.0 else (float(i % cols) / maxf(1.0, float(cols - 1)) if cols > 1 else 0.5)
			var v := (float(nd.get("y", 0.0)) - min_y) / span_y if span_y > 1.0 else (float(floori(float(i) / float(cols))) / maxf(1.0, float(rows - 1)) if rows > 1 else 0.5)
			var px := plot.position.x + u * avail_w
			var py := plot.position.y + v * avail_h
			rects_arr.append(Rect2(Vector2(px, py), box_sz))

		# Lightweight overlap separation (4 iterations)
		var pad := 2.0
		for _it in 4:
			for i in cnt:
				for j in range(i + 1, cnt):
					var a: Rect2 = rects_arr[i].grow(pad * 0.5)
					var b: Rect2 = rects_arr[j].grow(pad * 0.5)
					if a.intersects(b):
						var ox := minf(a.end.x, b.end.x) - maxf(a.position.x, b.position.x)
						var oy := minf(a.end.y, b.end.y) - maxf(a.position.y, b.position.y)
						var ac := a.get_center()
						var bc := b.get_center()
						if ox < oy:
							var sgn := -1.0 if ac.x <= bc.x else 1.0
							var shift := ox * 0.52
							rects_arr[i].position.x += sgn * shift
							rects_arr[j].position.x -= sgn * shift
						else:
							var sgn_y := -1.0 if ac.y <= bc.y else 1.0
							var shift_y := oy * 0.52
							rects_arr[i].position.y += sgn_y * shift_y
							rects_arr[j].position.y -= sgn_y * shift_y
			for i in cnt:
				rects_arr[i].position.x = clampf(rects_arr[i].position.x, plot.position.x, plot.end.x - box_sz.x)
				rects_arr[i].position.y = clampf(rects_arr[i].position.y, plot.position.y, plot.end.y - box_sz.y)

		for i in cnt:
			mini_rects[member_ids[i]] = rects_arr[i]

	func set_live_state(active_sid: String, winner_eid: String):
		if active_state_id == active_sid and active_winner_edge == winner_eid:
			return
		active_state_id = active_sid
		active_winner_edge = winner_eid
		queue_redraw()

	func state_at_point(pt: Vector2) -> String:
		for sid in member_ids:
			var r: Rect2 = mini_rects.get(sid, Rect2())
			if r.has_point(pt):
				return sid
		var best := ""
		var best_d := INF
		for sid in member_ids:
			var r: Rect2 = mini_rects.get(sid, Rect2())
			if r.grow(3.5).has_point(pt):
				var d := r.get_center().distance_to(pt)
				if d < best_d:
					best_d = d
					best = sid
		return best

	func build_state_tooltip(sid: String) -> String:
		var doc: Dictionary = _doc_ref
		var nodes: Dictionary = doc.get("nodes", {})
		if not nodes.has(sid):
			return build_group_tooltip()
		var nd: Dictionary = nodes[sid]
		var star := "★ " if str(doc.get("start", "")) == sid else ""
		var lines := ["%s%s  (%s)" % [star, str(nd.get("name", sid)), sid]]
		if active_state_id == sid:
			lines.append("▶ LIVE ACTIVE" + ("  ·  winner: " + active_winner_edge if active_winner_edge != "" else ""))
		lines.append("Group: %s" % str(nd.get("group", "(Root)")))
		var b_map: Dictionary = owner_panel.binding_cache if is_instance_valid(owner_panel) else {}
		lines.append("Clip: %s" % str(b_map.get(sid, nd.get("clip", "미연결"))))
		var n_tags = nd.get("tags", [])
		if n_tags is Array and not n_tags.is_empty():
			lines.append("Tags: " + ", ".join(n_tags))

		var pb: Dictionary = nd.get("playback", {})
		var ph: Dictionary = nd.get("physics", {})
		var mode_s := str(ph.get("mode", "motion"))
		var pb_parts := ["mode=" + mode_s]
		if pb.has("loop"): pb_parts.append("loop=" + str(pb.loop))
		if pb.has("speed"): pb_parts.append("spd=" + str(pb.speed))
		if pb.has("clip_speed"): pb_parts.append("clip_spd=%.2f" % float(pb.clip_speed))
		if pb.get("mirror", false): pb_parts.append("mirror=true")
		if float(pb.get("phase_offset", 0.0)) > 0.0: pb_parts.append("phase=%.2f" % float(pb.phase_offset))
		lines.append("Playback: " + ", ".join(pb_parts))

		var extras := []
		if nd.has("blend"): extras.append("Blend:" + str(nd.blend.get("mode", "")))
		if nd.has("selector"): extras.append("Selector:" + str(nd.selector.get("var_id", "")))
		if nd.has("layer"): extras.append("Layer:" + str(nd.layer.get("clip", "")))
		if nd.has("generator"): extras.append("Gen:" + str(nd.generator.get("kind", "")))
		if nd.has("script") and not nd.script.is_empty(): extras.append("Script(%d)" % nd.script.size())
		if not extras.is_empty():
			lines.append("Details: " + " | ".join(extras))

		var exp_lines := []
		var any_lines := []
		for eid in doc.get("edges", {}):
			var e: Dictionary = doc.edges[eid]
			var ef := str(e.get("from", ""))
			var et := str(e.get("to", ""))
			if ef == sid:
				exp_lines.append("  " + (owner_panel._format_edge_line(str(eid), e, "OUT") if is_instance_valid(owner_panel) else str(eid)))
			elif et == sid:
				exp_lines.append("  " + (owner_panel._format_edge_line(str(eid), e, "IN") if is_instance_valid(owner_panel) else str(eid)))
			elif ef == "*" and Graph.edge_can_ever_match_source(doc, e, sid):
				any_lines.append("  " + (owner_panel._format_edge_line(str(eid), e, "ANY") if is_instance_valid(owner_panel) else str(eid)))
		var total_tr := exp_lines.size() + any_lines.size()
		if total_tr > 0:
			lines.append("Transitions (%d):" % total_tr)
			var exp_take := mini(exp_lines.size(), maxi(4, 8 - any_lines.size()))
			var any_take := mini(any_lines.size(), 8 - exp_take)
			for ti in exp_take:
				lines.append(exp_lines[ti])
			for ti in any_take:
				lines.append(any_lines[ti])
			var rem := total_tr - exp_take - any_take
			if rem > 0:
				lines.append("  ... +%d more" % rem)
		return "\n".join(lines)

	func build_group_tooltip() -> String:
		var doc: Dictionary = _doc_ref
		var nodes: Dictionary = doc.get("nodes", {})
		var lines := ["[Sub-SM] %s" % group_path]
		lines.append("States: %d   ·   Internal: %d   ·   In: %d / Out: %d" % [member_ids.size(), internal_edges.size(), in_count, out_count])
		if not sub_groups.is_empty():
			var short_subs := []
			for sg in sub_groups:
				short_subs.append(sg.get_slice("/", sg.get_slice_count("/") - 1))
			lines.append("Nested Groups: " + ", ".join(short_subs))
		if active_state_id != "" and active_state_id in member_ids:
			lines.append("▶ LIVE ACTIVE: %s (%s)" % [str(nodes.get(active_state_id, {}).get("name", active_state_id)), active_state_id])
		var names := []
		for mi in mini(16, member_ids.size()):
			var sid := member_ids[mi]
			names.append(str(nodes.get(sid, {}).get("name", sid)))
		var mem_txt := ", ".join(names)
		if member_ids.size() > 16:
			mem_txt += " (+%d)" % (member_ids.size() - 16)
		lines.append("Members: " + mem_txt)
		lines.append("(Double-Click: 펼치기 · Hover mini-box: 상태 세부정보)")
		return "\n".join(lines)

	func _get_tooltip(at_position: Vector2) -> String:
		var sid := state_at_point(at_position)
		if sid != "":
			return build_state_tooltip(sid)
		return build_group_tooltip()

	func _make_custom_tooltip(for_text: String) -> Object:
		if is_instance_valid(owner_panel):
			return owner_panel._make_styled_tooltip(for_text)
		return null

	func _gui_input(event: InputEvent):
		if event is InputEventMouseMotion:
			var hit := state_at_point(event.position)
			if hit != hovered_state_id:
				hovered_state_id = hit
				queue_redraw()
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			if event.double_click:
				expand_requested.emit(group_path)
				accept_event()
				return
			var hit := state_at_point(event.position)
			if hit != "":
				mini_state_clicked.emit(hit, event.shift_pressed)
				accept_event()

	func _draw():
		var font := ThemeDB.fallback_font
		var w := size.x if size.x > 10.0 else custom_minimum_size.x
		var h := size.y if size.y > 10.0 else custom_minimum_size.y
		var full_r := Rect2(Vector2.ZERO, Vector2(w, h))
		var has_active := active_state_id != "" and active_state_id in member_ids
		draw_rect(full_r, Color("#0c1420"))

		var nodes: Dictionary = _doc_ref.get("nodes", {})
		var start_id := str(_doc_ref.get("start", ""))

		# Nested subgroup backdrops
		for sg in sub_groups:
			var first := true
			var sg_r := Rect2()
			for sid in member_ids:
				var mg := str(nodes.get(sid, {}).get("group", ""))
				if Graph.group_matches(mg, sg) and mini_rects.has(sid):
					var rr: Rect2 = mini_rects[sid]
					sg_r = rr if first else sg_r.merge(rr)
					first = false
			if not first:
				var sc: Color = owner_panel.group_accent_color(sg) if is_instance_valid(owner_panel) else accent_color
				var bg := Rect2(sg_r.position - Vector2(3.0, 5.0), sg_r.size + Vector2(6.0, 8.0))
				draw_rect(bg, Color(sc.r, sc.g, sc.b, 0.10))
				draw_rect(bg, Color(sc.r, sc.g, sc.b, 0.42), false, 1.0)
				var short_nm := sg.get_slice("/", sg.get_slice_count("/") - 1)
				draw_string(font, Vector2(bg.position.x + 2.0, maxf(9.0, bg.position.y + 7.0)), short_nm, HORIZONTAL_ALIGNMENT_LEFT, bg.size.x - 4.0, 8, Color(sc.r, sc.g, sc.b, 0.85))

		# Internal transition wires
		for ie in internal_edges:
			var eid: String = str(ie.id)
			var ef: String = str(ie.from)
			var et: String = str(ie.to)
			if not mini_rects.has(ef) or not mini_rects.has(et):
				continue
			var p0: Vector2 = mini_rects[ef].get_center()
			var p1: Vector2 = mini_rects[et].get_center()
			var is_win := active_winner_edge != "" and eid == active_winner_edge
			var wire_col := Color("#fde578") if is_win else Color(0.48, 0.65, 0.84, 0.45)
			draw_line(p0, p1, wire_col, 2.0 if is_win else 1.0, true)
			var dot_p := p0.lerp(p1, 0.72)
			draw_circle(dot_p, 2.1 if is_win else 1.3, wire_col)

		# Mini-state boxes
		for sid in member_ids:
			if not mini_rects.has(sid):
				continue
			var r: Rect2 = mini_rects[sid]
			var nd: Dictionary = nodes.get(sid, {})
			var is_active := active_state_id == sid
			var is_hover := hovered_state_id == sid
			var is_start := start_id == sid
			var is_helper := helper_states.has(sid)

			var fill := Color("#233b56")
			var mode_s := str(nd.get("physics", {}).get("mode", "motion"))
			if mode_s in ["ragdoll", "recover"]:
				fill = Color("#6e4e2a")
			elif nd.has("blend") or nd.has("selector") or nd.has("layer"):
				fill = Color("#24527a")
			elif nd.has("script") and not nd.script.is_empty():
				fill = Color("#5a5824")
			elif is_start:
				fill = Color("#1e5b49")
			if is_helper:
				fill = Color(fill.r * 0.72, fill.g * 0.72, fill.b * 0.72, 0.82)
			if is_active:
				draw_rect(r.grow(2.5), Color(0.45, 0.95, 0.82, 0.40))
				fill = Color("#74f3d0")

			draw_rect(r, fill)
			var border_col := Color("#fde578") if is_hover else (Color("#74f3d0") if is_active else (Color("#fde578") if is_start else Color(accent_color.r, accent_color.g, accent_color.b, 0.65)))
			draw_rect(r, border_col, false, 2.0 if (is_hover or is_active) else (1.4 if is_start else 0.9))

			if r.size.x >= 26.0:
				var short_lbl := str(nd.get("name", sid))
				var tc := Color("#0b1620") if is_active else Color("#dcebff")
				draw_string(font, Vector2(r.position.x + 2.0, r.position.y + r.size.y * 0.72), short_lbl, HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 4.0, 8, tc)

		# Footer status bar
		var bar_h := 19.0
		var bar_r := Rect2(0.0, h - bar_h, w, bar_h)
		draw_rect(bar_r, Color("#132033"))
		draw_line(Vector2(0.0, h - bar_h), Vector2(w, h - bar_h), Color("#253b54"), 1.0)
		var foot_txt := ""
		var foot_col := Color("#8cb0d4")
		if hovered_state_id != "" and nodes.has(hovered_state_id):
			foot_txt = str(nodes[hovered_state_id].get("name", hovered_state_id))
			foot_col = Color("#fde578")
		elif has_active and nodes.has(active_state_id):
			foot_txt = "▶ " + str(nodes[active_state_id].get("name", active_state_id))
			foot_col = Color("#74f3d0")
		else:
			foot_txt = "%d states · %d int · %d in / %d out" % [member_ids.size(), internal_edges.size(), in_count, out_count]
		draw_string(font, Vector2(6.0, h - 5.5), foot_txt, HORIZONTAL_ALIGNMENT_LEFT, w - 12.0, 10, foot_col)

		draw_rect(full_r, Color("#74f3d0") if has_active else Color("#2c4460"), false, 2.0 if has_active else 1.0)

class FlowViewCanvas extends Control:
	var owner_panel
	var pan_offset: Vector2 = Vector2(28.0, 28.0)
	var zoom_scale: float = 1.0
	var collapsed := {}        # node_key -> bool
	var boxes: Array = []      # Built layout nodes {key, parent_key, label, sublabel, type, state_id, rect, has_children}
	var selected_key: String = ""
	var _panning: bool = false
	var _zooming: bool = false
	var _drag_anchor: Vector2 = Vector2.ZERO
	var _drag_start_pan: Vector2 = Vector2.ZERO
	var _drag_start_zoom: float = 1.0

	signal flow_node_selected(state_id: String, open_scratchpad: bool)

	func _ready():
		clip_contents = true
		focus_mode = FOCUS_CLICK
		mouse_filter = MOUSE_FILTER_STOP
		size_flags_horizontal = SIZE_EXPAND_FILL
		size_flags_vertical = SIZE_EXPAND_FILL

	func _layout_group_box(gpath: String, parent_k: String, depth: int, group_meta: Dictionary, layout_state: Callable, add_node: Callable, next_y: Array, box_h: float, row_gap: float, tree_nodes: Array):
		var meta: Dictionary = group_meta[gpath]
		var gkey := "subsm:" + gpath
		var short_nm := gpath.get_slice("/", gpath.get_slice_count("/") - 1)
		var gy0: float = next_y[0]
		if not collapsed.get(gkey, false):
			for sid in meta.direct:
				layout_state.call(sid, gkey, depth + 1)
			for cg in meta.children:
				_layout_group_box(str(cg), gkey, depth + 1, group_meta, layout_state, add_node, next_y, box_h, row_gap, tree_nodes)
		else:
			next_y[0] += box_h + row_gap
		var gy_mid := (gy0 + maxf(gy0, next_y[0] - box_h - row_gap)) * 0.5
		add_node.call(gkey, parent_k, "Sub-SM: " + short_nm, "%d states" % meta.all.size(), "state_machine", str(meta.all[0]), depth, gy_mid, true)
		var last_b: Dictionary = tree_nodes[tree_nodes.size() - 1]
		last_b["group_path"] = gpath
		last_b["member_ids"] = meta.all.duplicate()

	func rebuild_layout():
		boxes.clear()
		if not is_instance_valid(owner_panel) or owner_panel.graph_cache.is_empty():
			queue_redraw()
			return
		var doc: Dictionary = owner_panel.graph_cache
		var bindings: Dictionary = owner_panel.binding_cache
		var root_state: String = owner_panel.flow_root_state
		var actor = owner_panel.current_actor
		var has_mod := is_instance_valid(actor) and actor.modifier != null

		# Build hierarchy tree: Root StateMachine -> States -> Blend/Layer -> Clip & Modifier
		var tree_nodes: Array = []
		var next_y := [0.0]
		var col_w := 220.0
		var box_w := 178.0
		var box_h := 44.0
		var row_gap := 10.0

		var add_node := func(key: String, parent_key: String, label: String, sublabel: String, type_key: String, state_id: String, depth: int, y_pos: float, has_children: bool):
			tree_nodes.append({
				"key": key,
				"parent_key": parent_key,
				"label": label,
				"sublabel": sublabel,
				"type": type_key,
				"state_id": state_id,
				"rect": Rect2(depth * col_w, y_pos, box_w, box_h),
				"has_children": has_children,
			})

		var layout_state := func(sid: String, parent_key: String, depth: int) -> float:
			var n: Dictionary = doc.nodes[sid]
			var skey := "state:" + sid
			var has_sel := n.has("selector")
			var has_blend := n.has("blend")
			var has_layer := n.has("layer")
			var clip_name := str(bindings.get(sid, "Unbound"))
			var has_kids := true
			var y_start: float = next_y[0]
			if not collapsed.get(skey, false):
				var child_depth := depth + 1
				var parent_for_clip := skey
				if has_sel:
					var slkey := "sel:" + sid
					add_node.call(slkey, skey, "Selector (%s)" % str(n.selector.get("var_id", "")), "%d clips" % n.selector.get("clips", []).size(), "generator", sid, child_depth, next_y[0], true)
					parent_for_clip = slkey
					child_depth += 1
				elif has_blend:
					var bkey := "blend:" + sid
					add_node.call(bkey, skey, "Blend (%s)" % n.blend.mode, "%d clips" % n.blend.clips.size(), "blend", sid, child_depth, next_y[0], true)
					parent_for_clip = bkey
					child_depth += 1
				add_node.call("clip:" + sid, parent_for_clip, clip_name, "hkbClipGenerator", "clip", sid, child_depth, next_y[0], false)
				next_y[0] += box_h + row_gap
				if has_layer:
					var wtxt := str(n.layer.weight_var) if str(n.layer.get("weight_var", "")) != "" else ("w=%.2f" % float(n.layer.weight))
					add_node.call("layer:" + sid, skey, "Layer: " + str(n.layer.clip), wtxt, "blend", sid, depth + 1, next_y[0], false)
					next_y[0] += box_h + row_gap
				if n.has("script") and not n.script.is_empty():
					var hook_txt := ", ".join(n.script.values()).left(26)
					add_node.call("script:" + sid, skey, "GDScript (%d)" % n.script.size(), hook_txt, "script", sid, depth + 1, next_y[0], false)
					next_y[0] += box_h + row_gap
				var bref: String = str(n.get("behavior_ref", ""))
				if bref != "":
					add_node.call("bref:" + sid, skey, "Ref: " + bref, "hkbBehaviorReferenceGenerator", "behavior_ref", sid, depth + 1, next_y[0], false)
					next_y[0] += box_h + row_gap
				if has_mod:
					add_node.call("mod:" + sid, skey, "PoseModifier", "FootIK / LookAt", "modifier", sid, depth + 1, next_y[0], false)
					next_y[0] += box_h + row_gap
			else:
				next_y[0] += box_h + row_gap
			var y_mid := (y_start + maxf(y_start, next_y[0] - box_h - row_gap)) * 0.5
			var tag := "★ " if sid == doc.start else ""
			add_node.call(skey, parent_key, tag + str(n.name), "State · " + sid, "state_machine", sid, depth, y_mid, has_kids)
			return y_mid

		if root_state != "" and doc.nodes.has(root_state):
			layout_state.call(root_state, "", 0)
		else:
			var sm_key := "sm:root"
			var state_ids: Array = doc.nodes.keys()
			var y_start: float = next_y[0]
			if not collapsed.get(sm_key, false):
				var has_any_group := false
				for sid in state_ids:
					if str(doc.nodes[sid].get("group", "")) != "":
						has_any_group = true
						break
				if not has_any_group:
					for sid in state_ids:
						layout_state.call(sid, sm_key, 1)
				else:
					# Build hierarchical Nested SM tree split on "/"
					var group_meta := {"": {"direct": [], "children": [], "all": []}}
					for sid in state_ids:
						var gname := str(doc.nodes[sid].get("group", ""))
						group_meta[""].all.append(sid)
						if gname == "":
							group_meta[""].direct.append(sid)
						else:
							var parts := gname.split("/", false)
							var cur := ""
							for pi in parts.size():
								var prev := cur
								cur = parts[pi] if cur == "" else (cur + "/" + parts[pi])
								if not group_meta.has(cur):
									group_meta[cur] = {"direct": [], "children": [], "all": []}
									group_meta[prev].children.append(cur)
								group_meta[cur].all.append(sid)
							group_meta[cur].direct.append(sid)
					for sid in group_meta[""].direct:
						layout_state.call(sid, sm_key, 1)
					for cg in group_meta[""].children:
						_layout_group_box(str(cg), sm_key, 1, group_meta, layout_state, add_node, next_y, box_h, row_gap, tree_nodes)
			else:
				next_y[0] += box_h + row_gap
			var y_mid := (y_start + maxf(y_start, next_y[0] - box_h - row_gap)) * 0.5
			add_node.call(sm_key, "", "Root StateMachine", "%d states / %d trans" % [doc.nodes.size(), doc.edges.size()], "state_machine", doc.start, 0, y_mid, not state_ids.is_empty())

		boxes = tree_nodes
		queue_redraw()

	func _get_tooltip(at_position: Vector2) -> String:
		if not is_instance_valid(owner_panel) or owner_panel.graph_cache.is_empty():
			return ""
		var wp := _screen_to_world(at_position)
		var doc: Dictionary = owner_panel.graph_cache
		for b in boxes:
			if b.rect.has_point(wp):
				if b.has("group_path"):
					var gp := str(b.group_path)
					var mems: Array = b.get("member_ids", [])
					var names := []
					for mi in mini(14, mems.size()):
						var sid := str(mems[mi])
						names.append(str(doc.nodes.get(sid, {}).get("name", sid)))
					var extra := (" (+%d)" % (mems.size() - 14)) if mems.size() > 14 else ""
					return "[Sub-SM] %s (%d states)\nMembers: %s%s" % [gp, mems.size(), ", ".join(names), extra]
				var sid := str(b.get("state_id", ""))
				if sid != "" and doc.nodes.has(sid):
					var nd: Dictionary = doc.nodes[sid]
					var clip_nm := str(owner_panel.binding_cache.get(sid, nd.get("clip", "미연결")))
					return "%s (%s)\nGroup: %s\nClip: %s\nMode: %s" % [
						str(nd.get("name", sid)), sid, str(nd.get("group", "(Root)")), clip_nm,
						str(nd.get("physics", {}).get("mode", "motion"))
					]
				return str(b.label) + "\n" + str(b.sublabel)
		return ""

	func _make_custom_tooltip(for_text: String) -> Object:
		if is_instance_valid(owner_panel):
			return owner_panel._make_styled_tooltip(for_text)
		return null

	func zoom_extents(only_selected := false):
		if boxes.is_empty():
			return
		var bounds := Rect2()
		var first_box := true
		for b in boxes:
			if only_selected and selected_key != "" and b.key != selected_key and b.state_id != owner_panel.state_id:
				continue
			bounds = b.rect if first_box else bounds.merge(b.rect)
			first_box = false
		if first_box:
			for b in boxes:
				bounds = b.rect if first_box else bounds.merge(b.rect)
				first_box = false
		var pad := Vector2(36.0, 36.0)
		var avail := (size - pad * 2.0).max(Vector2(120, 80))
		var sx := avail.x / maxf(1.0, bounds.size.x)
		var sy := avail.y / maxf(1.0, bounds.size.y)
		zoom_scale = clampf(minf(sx, sy), 0.32, 1.4)
		pan_offset = Vector2(
			size.x * 0.5 - (bounds.position.x + bounds.size.x * 0.5) * zoom_scale,
			maxf(30.0, size.y * 0.5 - (bounds.position.y + bounds.size.y * 0.5) * zoom_scale)
		)
		queue_redraw()

	func _screen_to_world(pt: Vector2) -> Vector2:
		return (pt - pan_offset) / maxf(0.1, zoom_scale)

	func _gui_input(event: InputEvent):
		if event is InputEventMouseButton:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
				var before := _screen_to_world(event.position)
				zoom_scale = clampf(zoom_scale * 1.12, 0.3, 2.2)
				pan_offset = event.position - before * zoom_scale
				queue_redraw()
				accept_event()
				return
			if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
				var before := _screen_to_world(event.position)
				zoom_scale = clampf(zoom_scale / 1.12, 0.3, 2.2)
				pan_offset = event.position - before * zoom_scale
				queue_redraw()
				accept_event()
				return
			if event.button_index == MOUSE_BUTTON_MIDDLE:
				if event.pressed:
					_panning = true
					_drag_anchor = event.position
					_drag_start_pan = pan_offset
					accept_event()
				else:
					_panning = false
				return
			if event.button_index == MOUSE_BUTTON_RIGHT:
				if event.pressed and event.alt_pressed:
					zoom_extents(false)
					accept_event()
					return
				if event.pressed:
					_zooming = true
					_drag_anchor = event.position
					_drag_start_zoom = zoom_scale
					accept_event()
				else:
					_zooming = false
				return
			if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
				grab_focus()
				var wp := _screen_to_world(event.position)
				for b in boxes:
					var pm_rect := Rect2(b.rect.end.x - 16.0, b.rect.position.y + 8.0, 14.0, 14.0)
					if b.has_children and pm_rect.has_point(wp):
						collapsed[b.key] = not collapsed.get(b.key, false)
						rebuild_layout()
						accept_event()
						return
					if b.rect.has_point(wp):
						selected_key = b.key
						if b.state_id != "":
							flow_node_selected.emit(b.state_id, event.double_click or event.ctrl_pressed)
						queue_redraw()
						accept_event()
						return
		elif event is InputEventMouseMotion:
			if _panning:
				pan_offset = _drag_start_pan + (event.position - _drag_anchor)
				queue_redraw()
				accept_event()
			elif _zooming:
				var dy: float = event.position.y - _drag_anchor.y
				zoom_scale = clampf(_drag_start_zoom * exp(-dy * 0.006), 0.3, 2.2)
				queue_redraw()
				accept_event()

	func _draw():
		var font := ThemeDB.fallback_font
		draw_rect(Rect2(Vector2.ZERO, size), Color("0f1825"))
		# Subtle background grid
		var step := 32.0 * zoom_scale
		if step >= 10.0:
			var ox := fmod(pan_offset.x, step)
			var oy := fmod(pan_offset.y, step)
			var x := ox
			while x < size.x:
				draw_line(Vector2(x, 0), Vector2(x, size.y), Color(0.18, 0.25, 0.35, 0.28), 1.0)
				x += step
			var y := oy
			while y < size.y:
				draw_line(Vector2(0, y), Vector2(size.x, y), Color(0.18, 0.25, 0.35, 0.28), 1.0)
				y += step

		var by_key := {}
		for b in boxes:
			by_key[b.key] = b

		var active_state: String = owner_panel.active if is_instance_valid(owner_panel) else ""

		# Draw horizontal flow connections
		for b in boxes:
			if b.parent_key != "" and by_key.has(b.parent_key):
				var p: Dictionary = by_key[b.parent_key]
				var p0: Vector2 = pan_offset + Vector2(p.rect.end.x, p.rect.position.y + p.rect.size.y * 0.5) * zoom_scale
				var p1: Vector2 = pan_offset + Vector2(b.rect.position.x, b.rect.position.y + b.rect.size.y * 0.5) * zoom_scale
				var mid_x := (p0.x + p1.x) * 0.5
				var active_wire: bool = (active_state != "" and str(b.state_id) == active_state)
				var wire_col := Color("74f3d0") if active_wire else Color("587494")
				draw_polyline(PackedVector2Array([p0, Vector2(mid_x, p0.y), Vector2(mid_x, p1.y), p1]), wire_col, 2.4 if active_wire else 1.5, true)

		# Draw flow boxes with HAT node-type color swatches
		for b in boxes:
			var r := Rect2(pan_offset + b.rect.position * zoom_scale, b.rect.size * zoom_scale)
			var base_col: Color = HatShortcuts.NODE_COLORS.get(b.type, Color("#AECAE9"))
			var is_active: bool = (active_state != "" and str(b.state_id) == active_state)
			var is_sel: bool = (str(b.key) == selected_key or (is_instance_valid(owner_panel) and str(b.state_id) == str(owner_panel.state_id) and str(b.key).begins_with("state:")))
			draw_rect(r, Color("1a2a3f"))
			# Left HAT color swatch bar
			draw_rect(Rect2(r.position, Vector2(maxf(5.0, 8.0 * zoom_scale), r.size.y)), base_col)
			var border_col := Color("74f3d0") if is_active else (Color("fde578") if is_sel else Color("3b5675"))
			draw_rect(r, border_col, false, 2.5 if (is_active or is_sel) else 1.2)
			var fs := clampi(int(round(12.0 * zoom_scale)), 10, 15)
			var fs_sub := clampi(int(round(10.0 * zoom_scale)), 9, 12)
			var tx := r.position.x + maxf(10.0, 13.0 * zoom_scale)
			var tw := maxf(16.0, r.size.x - 28.0 * zoom_scale)
			if r.size.y >= 28.0:
				draw_string(font, Vector2(tx, r.position.y + r.size.y * 0.44), str(b.label), HORIZONTAL_ALIGNMENT_LEFT, tw, fs, Color("edf5ff"))
				draw_string(font, Vector2(tx, r.position.y + r.size.y * 0.84), str(b.sublabel), HORIZONTAL_ALIGNMENT_LEFT, tw, fs_sub, base_col)
			else:
				draw_string(font, Vector2(tx, r.position.y + r.size.y * 0.68), str(b.label), HORIZONTAL_ALIGNMENT_LEFT, tw, fs, Color("edf5ff"))
			# Draw miniature state dots when a Sub-SM box is collapsed
			if b.has("member_ids") and collapsed.get(b.key, false) and r.size.y >= 26.0:
				var mems: Array = b.member_ids
				var max_dots := mini(18, mems.size())
				var dot_step := maxf(5.0, 6.5 * zoom_scale)
				var dx0 := r.position.x + maxf(10.0, 13.0 * zoom_scale) + 74.0 * zoom_scale
				var dy0 := r.position.y + r.size.y * 0.78
				for di in max_dots:
					var dsid := str(mems[di])
					var dcol := Color("#74f3d0") if (active_state != "" and dsid == active_state) else Color(base_col.r, base_col.g, base_col.b, 0.55)
					var dr := maxf(2.0, (3.1 if dsid == active_state else 2.1) * zoom_scale)
					var px := dx0 + float(di) * dot_step
					if px + dr < r.end.x - 18.0 * zoom_scale:
						draw_circle(Vector2(px, dy0), dr, dcol)
			# +/- expand/collapse box
			if b.has_children:
				var pm := Rect2(r.end.x - 16.0 * zoom_scale, r.position.y + 8.0 * zoom_scale, 13.0 * zoom_scale, 13.0 * zoom_scale)
				draw_rect(pm, Color("243852"))
				draw_rect(pm, Color("84a4c4"), false, 1.0)
				var sym := "+" if collapsed.get(b.key, false) else "-"
				draw_string(font, Vector2(pm.position.x + 3.0 * zoom_scale, pm.end.y - 2.0 * zoom_scale), sym, HORIZONTAL_ALIGNMENT_LEFT, -1, fs_sub, Color.WHITE)

		var root_caption := "Flow View (F)  ·  Root: %s   |   Shift+F: 선택 상태 루트  ·  G: Graph View  ·  Shift+Z: 전체 맞춤" % (
			owner_panel.flow_root_state if (is_instance_valid(owner_panel) and owner_panel.flow_root_state != "") else "Root StateMachine"
		)
		draw_string(font, Vector2(12.0, 18.0), root_caption, HORIZONTAL_ALIGNMENT_LEFT, size.x - 24.0, 12, Color("8cb0d4"))


var studio
var content_root := VBoxContainer.new()
var docked: bool = false
var view_mode: int = ViewMode.GRAPH
var flow_root_state: String = ""
var current_sub_sm: String = ""
var collapsed_groups := {}
var _collapsed_group_pos := {}
var _any_state_custom_pos: Vector2 = Vector2.INF
var _auto_collapsed_init_key: String = ""
var show_anystate_wires: bool = true
var _minimap_controls: Array = []
var _node_to_group := {}
var _frame_to_group := {}
var _group_to_subsm_node := {}
var _group_to_frame_node := {}
var _any_node_to_group := {}
var _group_to_any_node := {}
var _any_live_labels := {}
var _selected_hub_id: String = ""
var _selected_subsm_group: String = ""
var breadcrumb_bar: HFlowContainer
var state_edges_list: ItemList
var canvas := GraphEdit.new()
var flow_canvas: FlowViewCanvas
var btn_graph_view: Button
var btn_flow_view: Button
var btn_anystate_wires: Button
var btn_pad_toggle: Button
var _pad_manual_state: int = -1 # -1=auto, 0=hide, 1=show
var _pad_last_auto: bool = true
var btn_float: CheckButton
var state_id := ""
var state_name := LineEdit.new()
var state_note := LineEdit.new()
var add_state: Button
var apply_edge: Button
var edges := OptionButton.new()
var source := OptionButton.new()
var target := OptionButton.new()
var condition := OptionButton.new()
var event_key := OptionButton.new()
var priority := SpinBox.new()
var fade := SpinBox.new()
var limit := SpinBox.new()
var edge_disabled := CheckBox.new()
var edge_delay_state := CheckBox.new()
var edge_uninterruptible := CheckBox.new()
var edge_abut_end := CheckBox.new()
var edge_allow_self := CheckBox.new()
var edge_self_mode := OptionButton.new()
var edge_trigger_enter := SpinBox.new()
var edge_trigger_exit := SpinBox.new()
var edge_trigger_norm := CheckBox.new()
var edge_event_name := LineEdit.new()
var edge_guard := LineEdit.new()
var edge_transition_clip := LineEdit.new()
var edge_from_groups := LineEdit.new()
var edge_exclude_from := LineEdit.new()
var _anystate_scope_box: VBoxContainer
var scratchpad_tabs: TabContainer
var _gen_kind: OptionButton
var _gen_clips: LineEdit
var _state_tags_edit: LineEdit
var _anim_set_summary: Label
var _layers_list_lbl: Label
var _layer_clip_edit: LineEdit
var _layer_bone_edit: LineEdit
var _layer_weight_spin: SpinBox
var _mods_summary_lbl: Label
var _mod_kind: OptionButton
var _mod_param_edit: LineEdit
var _rig_quad_chk: CheckBox
var _rig_hand_chk: CheckBox
var _rig_slope_chk: CheckBox
var _rig_world_gain: SpinBox
var _payload_event_edit: LineEdit
var _payload_kind: OptionButton
var _payload_val_spin: SpinBox
var _attach_summary_lbl: Label
var _attach_id_edit: LineEdit
var _attach_bone_edit: LineEdit
var _attach_shape_edit: LineEdit
var _attach_ragdoll_chk: CheckBox
var _hook_edits := {}
var report := Label.new()
var trace := RichTextLabel.new()
var freeze := CheckButton.new()
var pause: Button
var stop_on := CheckBox.new()
var timeline := HSlider.new()
var graph_cache := {}
var binding_cache := {}
var active := ""
var active_winner := ""
var frames := []
var current_actor
var take := preload("take.gd").new()
var reference := []
var reference_bones := []
var record: Button
var first := SpinBox.new()
var last := SpinBox.new()
var split := HSplitContainer.new()
var timeline_split := VSplitContainer.new()
var layout_path := "user://motion-layout.cfg"
var mapping
var _last_click_node_id: String = ""
var _last_click_msec: int = 0
var _canvas_rmb_zooming: bool = false
var _canvas_rmb_anchor: Vector2 = Vector2.ZERO
var _canvas_rmb_start_zoom: float = 1.0

func control(parent: Control, widget: Control):
	parent.add_child(widget)
	return widget

func button(parent: Control, caption: String, callback: Callable, tip := ""):
	var b := Button.new()
	b.text = caption
	if tip != "":
		b.tooltip_text = tip
	b.pressed.connect(callback)
	parent.add_child(b)
	return b

func _ready():
	get_tree().physics_frame.connect(sample_previous_tick)
	title = "MotionStudio   /   Behavior Editor"
	min_size = Vector2i(730, 490)
	size = Vector2i(1040, 680)
	visible = false
	close_requested.connect(func():
		take.cancel = true
		if take.recording:
			record_take()
		if is_instance_valid(current_actor):
			current_actor.trace_enabled = false
			current_actor.break_on_edge = ""
			resume()
		stop_on.button_pressed = false
		var layout := ConfigFile.new()
		layout.set_value("graph", "size", size)
		layout.set_value("graph", "position", position)
		layout.set_value("graph", "split", split.split_offset)
		layout.set_value("graph", "timeline", timeline_split.split_offset)
		layout.set_value("graph", "floating", force_native)
		layout.save(layout_path)
		if is_instance_valid(studio) and studio.has_method("redock_graph_panel"):
			studio.redock_graph_panel()
		else:
			hide())

	content_root.name = "BehaviorEditorContent"
	content_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(content_root)
	content_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	# --- Compact Single-Row HAT BehaviorEditor Toolbar ---
	var hat_bar := HFlowContainer.new()
	hat_bar.add_theme_constant_override("h_separation", 4)
	hat_bar.add_theme_constant_override("v_separation", 3)
	content_root.add_child(hat_bar)

	btn_graph_view = button(hat_bar, "Graph", func(): set_view_mode(ViewMode.GRAPH), "G: 상태머신 Graph View")
	btn_flow_view = button(hat_bar, "Flow", func(): set_view_mode(ViewMode.FLOW, ""), "F: 포즈 흐름 Flow View (Shift+F: 선택 상태 루트)")
	button(hat_bar, "↑", func():
		flow_root_state = ""
		if current_sub_sm != "":
			set_sub_sm("")
		elif view_mode == ViewMode.FLOW:
			flow_canvas.rebuild_layout()
			flow_canvas.zoom_extents(false)
		else:
			zoom_extents_all(), "상위 루트 StateMachine으로 이동 (XBtn1 / C)")
	add_state = button(hat_bar, "+ State", func(): write_node(true), "새 상태 추가 (캔버스 Ctrl+RMB로도 즉시 생성)")
	button(hat_bar, "⊟", func(): collapse_all_groups(), "모든 Nested StateMachine 접기")
	button(hat_bar, "⊞", func(): expand_all_groups(), "모든 Nested StateMachine 펼치기")
	btn_anystate_wires = Button.new()
	btn_anystate_wires.text = "✦ Any"
	btn_anystate_wires.toggle_mode = true
	btn_anystate_wires.button_pressed = show_anystate_wires
	btn_anystate_wires.tooltip_text = "AnyState 전이선 표시/숨김"
	btn_anystate_wires.toggled.connect(func(on: bool):
		show_anystate_wires = on
		_update_view_buttons()
		sync_graph(true))
	hat_bar.add_child(btn_anystate_wires)

	var m_gedit := MenuButton.new()
	m_gedit.text = "Edit ▾"
	m_gedit.tooltip_text = "상태 이름/복제/삭제/시작 상태/실행 취소"
	var pge := m_gedit.get_popup()
	pge.add_item("Rename Selected (F2)", 0)
	pge.add_item("Auto-Rename (R)", 1)
	pge.add_item("Duplicate State", 2)
	pge.add_item("Set as Start State", 3)
	pge.add_item("Delete State (Del)", 4)
	pge.add_separator()
	pge.add_item("Consolidate Duplicates → AnyState", 8)
	pge.add_separator()
	pge.add_item("Undo (Ctrl+Z)", 5)
	pge.add_item("Redo (Ctrl+Y)", 6)
	pge.add_item("Clear Graph...", 7)
	pge.id_pressed.connect(func(eid: int):
		match eid:
			0: begin_rename_selected()
			1: auto_rename_selected()
			2: duplicate_state()
			3: edit({"op": "start", "id": state_id})
			4: edit({"op": "remove", "id": state_id})
			5: studio.action("undo")
			6: studio.action("redo")
			8: consolidate_to_anystate()
			7:
				var confirm := ConfirmationDialog.new()
				content_root.add_child(confirm)
				confirm.dialog_text = "모든 상태와 전이를 지울까요? 작업 이력에서 되돌릴 수 있습니다."
				confirm.confirmed.connect(func(): edit({"op": "clear"}))
				confirm.visibility_changed.connect(func():
					if not confirm.visible:
						confirm.queue_free())
				confirm.popup_centered()
	)
	hat_bar.add_child(m_gedit)

	var m_cfg := MenuButton.new()
	m_cfg.text = "Config ▾"
	m_cfg.tooltip_text = "혼합·클립 재생·리그/IK·물리·변수·트리거·GDScript 훅 설정"
	var pgc := m_cfg.get_popup()
	pgc.add_item("Blend / Layer Mix...", 0)
	pgc.add_item("Clip Playback & Mirror...", 1)
	pgc.add_item("Rig / IK / LookAt...", 2)
	pgc.add_item("Physics Dynamics...", 3)
	pgc.add_item("Variables & Flags...", 4)
	pgc.add_item("Triggers, Notify & SM Config...", 5)
	pgc.add_item("Input Mapping & Test...", 6)
	pgc.add_separator()
	pgc.add_item("Open GDScript Dock", 7)
	pgc.about_to_popup.connect(func():
		var has_phys: bool = is_instance_valid(studio) and is_instance_valid(studio.builder.actor) and studio.builder.actor.has_method("motion_sensors")
		pgc.set_item_disabled(pgc.get_item_index(3), not has_phys))
	pgc.id_pressed.connect(func(cid: int):
		match cid:
			0: edit_mix()
			1: edit_playback()
			2: edit_rig()
			3: edit_physics()
			4: edit_flag()
			5: edit_has_state_and_sm()
			6: open_mapping()
			7:
				if is_instance_valid(studio) and studio.has_method("focus_gdscript_dock"):
					studio.focus_gdscript_dock()
	)
	hat_bar.add_child(m_cfg)

	var m_gview := MenuButton.new()
	m_gview.text = "View ▾"
	m_gview.tooltip_text = "그래프 맞춤 · 자동 정렬 · 별도 창 분리"
	var pgv := m_gview.get_popup()
	pgv.add_item("Zoom All (Shift+Z)", 0)
	pgv.add_item("Zoom Selected (Ctrl+Shift+Z)", 1)
	pgv.add_item("Organize Layout", 2)
	pgv.add_separator()
	pgv.add_item("Collapse All Sub-SMs", 4)
	pgv.add_item("Expand All Sub-SMs", 5)
	pgv.add_check_item("Show AnyState Wires", 6)
	pgv.add_separator()
	pgv.add_check_item("Float in Separate Window", 3)
	pgv.about_to_popup.connect(func():
		pgv.set_item_checked(pgv.get_item_index(3), is_instance_valid(btn_float) and btn_float.button_pressed)
		pgv.set_item_checked(pgv.get_item_index(6), show_anystate_wires))
	pgv.id_pressed.connect(func(vid: int):
		match vid:
			0: zoom_extents_all()
			1: zoom_extents_selected()
			2: organize_layout()
			4: collapse_all_groups()
			5: expand_all_groups()
			6:
				show_anystate_wires = not show_anystate_wires
				if is_instance_valid(btn_anystate_wires):
					btn_anystate_wires.set_pressed_no_signal(show_anystate_wires)
				_update_view_buttons()
				sync_graph(true)
			3:
				if is_instance_valid(btn_float):
					btn_float.button_pressed = not btn_float.button_pressed
	)
	hat_bar.add_child(m_gview)

	var bar_spacer := Control.new()
	bar_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hat_bar.add_child(bar_spacer)

	btn_pad_toggle = Button.new()
	btn_pad_toggle.text = "Props"
	btn_pad_toggle.toggle_mode = true
	btn_pad_toggle.button_pressed = false
	btn_pad_toggle.tooltip_text = "선택 상태·전이 Scratchpad 인스펙터 열기/닫기"
	btn_pad_toggle.toggled.connect(func(on: bool): set_inspector_visible(on))
	hat_bar.add_child(btn_pad_toggle)

	btn_float = CheckButton.new()
	btn_float.text = "별도 창"
	btn_float.name = "Floating"
	btn_float.visible = false
	content_root.add_child(btn_float)
	btn_float.toggled.connect(func(enabled):
		if enabled:
			if docked:
				unmount_to_window()
			if DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS):
				hide()
				force_native = true
				popup_centered_clamped(size, 0.95)
		else:
			force_native = false
			if is_instance_valid(studio) and studio.has_method("redock_graph_panel"):
				studio.redock_graph_panel())

	# --- HAT Sub-StateMachine Breadcrumb Bar (Root > Sub-SM) ---
	breadcrumb_bar = HFlowContainer.new()
	breadcrumb_bar.add_theme_constant_override("h_separation", 4)
	breadcrumb_bar.add_theme_constant_override("v_separation", 2)
	content_root.add_child(breadcrumb_bar)

	# --- Main Split: GraphEdit / FlowView + Scratchpad/Inspector ---
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_root.add_child(split)

	var view_stack := Control.new()
	view_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view_stack.custom_minimum_size = Vector2(170, 140)
	split.add_child(view_stack)

	canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas.right_disconnects = true
	canvas.minimap_enabled = false
	canvas.gui_input.connect(_on_canvas_gui_input)
	view_stack.add_child(canvas)

	flow_canvas = FlowViewCanvas.new()
	flow_canvas.owner_panel = self
	flow_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	flow_canvas.visible = false
	flow_canvas.flow_node_selected.connect(func(sid, focus_pad):
		focus_state(sid, true)
		if focus_pad:
			focus_scratchpad())
	view_stack.add_child(flow_canvas)

	canvas.connection_request.connect(func(a, _port, b, _input):
		var a_s := str(a)
		var b_s := str(b)
		if b_s == ANY_STATE_NODE or b_s.begins_with(ANY_GRP_PREFIX) or b_s.begins_with(SUBSM_PREFIX) or b_s.begins_with(FRAME_PREFIX):
			report.text = "도착 대상은 개별 상태여야 합니다."
			return
		if a_s.begins_with(SUBSM_PREFIX):
			if _node_to_group.has(a_s):
				var gp := str(_node_to_group[a_s])
				choose(source, "*")
				choose(target, b_s)
				edge_from_groups.text = gp
				_sync_anystate_scope_visibility()
				edges.select(0)
				write_edge()
			return
		if a_s == ANY_STATE_NODE:
			choose(source, "*")
			edge_from_groups.text = current_sub_sm
		elif a_s.begins_with(ANY_GRP_PREFIX) and _any_node_to_group.has(a_s):
			choose(source, "*")
			edge_from_groups.text = str(_any_node_to_group[a_s])
		else:
			choose(source, a_s)
			edge_from_groups.text = ""
		_sync_anystate_scope_visibility()
		choose(target, b_s)
		edges.select(0)
		write_edge())
	canvas.disconnection_request.connect(func(a, _p, b, _q):
		var a_s := str(a)
		var b_s := str(b)
		for id in graph_cache.edges:
			var e = graph_cache.edges[id]
			if e.from == a_s and e.to == b_s:
				edit({"op": "unlink", "id": id})
				return
			if e.from == "*" and e.to == b_s:
				var fgs = e.get("from_groups", [])
				if a_s == ANY_STATE_NODE and (not fgs is Array or fgs.is_empty() or fgs.size() > 1):
					edit({"op": "unlink", "id": id})
					return
				if a_s.begins_with(ANY_GRP_PREFIX) and _any_node_to_group.has(a_s) and fgs is Array and fgs.size() == 1 and str(fgs[0]) == str(_any_node_to_group[a_s]):
					edit({"op": "unlink", "id": id})
					return)
	canvas.node_selected.connect(func(n):
		var nid := str(n.name)
		var now := Time.get_ticks_msec()
		var is_dbl := (nid == _last_click_node_id and now - _last_click_msec < 380)
		_last_click_node_id = nid
		_last_click_msec = now
		if nid == ANY_STATE_NODE or nid.begins_with(ANY_GRP_PREFIX):
			_selected_hub_id = nid
			_selected_subsm_group = ""
			choose(source, "*")
			edge_from_groups.text = str(_any_node_to_group.get(nid, current_sub_sm)) if nid.begins_with(ANY_GRP_PREFIX) else current_sub_sm
			_sync_anystate_scope_visibility()
			_refresh_state_edges_list()
			if is_dbl:
				focus_scratchpad()
			return
		if nid.begins_with(SUBSM_PREFIX) and _node_to_group.has(nid):
			var gp := str(_node_to_group[nid])
			_selected_hub_id = ""
			_selected_subsm_group = gp
			_refresh_state_edges_list()
			if is_dbl:
				if Input.is_key_pressed(KEY_SHIFT):
					set_sub_sm(gp)
				else:
					set_group_collapsed(gp, false)
			return
		if nid.begins_with(FRAME_PREFIX):
			return
		if not graph_cache.nodes.has(nid):
			return
		_selected_hub_id = ""
		_selected_subsm_group = ""
		# HAT Shift+LMB on a State raises the transition event targeting this state live!
		if Input.is_key_pressed(KEY_SHIFT):
			raise_event_for_state(nid)
		focus_state(nid, false)
		if is_dbl:
			if Input.is_key_pressed(KEY_CTRL):
				focus_scratchpad()
			else:
				drilldown_state(nid))
	canvas.end_node_move.connect(func():
		var updates := []
		for node in canvas.get_children():
			if node is GraphNode:
				var nn := str(node.name)
				if nn == ANY_STATE_NODE:
					_any_state_custom_pos = node.position_offset
				elif nn.begins_with(SUBSM_PREFIX) and _node_to_group.has(nn):
					_collapsed_group_pos[str(_node_to_group[nn])] = node.position_offset
				elif graph_cache.nodes.has(nn):
					var prev = graph_cache.nodes[nn]
					if not node.position_offset.is_equal_approx(Vector2(prev.x, prev.y)):
						updates.append({"op": "move", "id": nn, "x": node.position_offset.x, "y": node.position_offset.y})
		for a in updates:
			edit(a))

	# --- Right Side Scratchpad (Transitions + Notes + Trace) ---
	var side := VBoxContainer.new()
	timeline_split.custom_minimum_size.x = 178
	timeline_split.visible = false
	_pad_last_auto = false
	split.add_child(timeline_split)
	split.resized.connect(func():
		if not is_instance_valid(timeline_split) or not is_instance_valid(split):
			return
		var want_auto := split.size.x >= 680.0
		if want_auto != _pad_last_auto:
			_pad_last_auto = want_auto
			_pad_manual_state = -1
		var show_pad := want_auto if _pad_manual_state < 0 else (_pad_manual_state == 1)
		timeline_split.visible = show_pad
		if is_instance_valid(btn_pad_toggle):
			btn_pad_toggle.set_pressed_no_signal(show_pad)
		if is_instance_valid(studio) and studio.has_method("_sync_chrome_menu_checks"):
			studio._sync_chrome_menu_checks())
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.y = 195
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	timeline_split.add_child(scroll)
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(side)

	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 4)
	side.add_child(name_row)
	state_name.placeholder_text = "상태 이름 (F2)"
	state_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	state_name.text_submitted.connect(func(_t): write_node(false))
	name_row.add_child(state_name)
	button(name_row, "적용", func(): write_node(false))

	scratchpad_tabs = TabContainer.new()
	scratchpad_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scratchpad_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scratchpad_tabs.clip_tabs = true
	side.add_child(scratchpad_tabs)

	var tab_trans := VBoxContainer.new()
	tab_trans.name = "Transitions"
	tab_trans.add_theme_constant_override("separation", 4)
	scratchpad_tabs.add_child(tab_trans)

	control(tab_trans, Label.new()).text = "전이 속성 (우선순위 높은 순)"
	edges.fit_to_longest_item = false
	tab_trans.add_child(edges)
	edges.item_selected.connect(read_edge)
	for pair in [["출발", source], ["도착", target], ["조건", condition], ["우선순위", priority], ["혼합 시간 (초)", fade], ["속도 기준 (m/s)", limit]]:
		var row := HBoxContainer.new()
		tab_trans.add_child(row)
		control(row, Label.new()).text = pair[0]
		pair[1].size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(pair[1])
	for box in [source, target, condition]:
		box.fit_to_longest_item = false
	_anystate_scope_box = VBoxContainer.new()
	_anystate_scope_box.add_theme_constant_override("separation", 3)
	_anystate_scope_box.visible = false
	tab_trans.add_child(_anystate_scope_box)
	edge_from_groups.placeholder_text = "AnyState From Groups (쉼표 구분, 빈 값=전체)"
	edge_from_groups.tooltip_text = "예: Locomotion, Parkour/Hang (하위 그룹 포함)"
	_anystate_scope_box.add_child(edge_from_groups)
	edge_exclude_from.placeholder_text = "Exclude States (쉼표 구분 상태 ID)"
	edge_exclude_from.tooltip_text = "AnyState 출발 대상에서 제외할 상태 ID"
	_anystate_scope_box.add_child(edge_exclude_from)
	source.item_selected.connect(func(_i): _sync_anystate_scope_visibility())
	option(event_key, "단축키 없음", "")
	for key in Graph.KEYS:
		option(event_key, key, key)
	tab_trans.add_child(event_key)
	event_key.visible = false
	event_key.tooltip_text = "이벤트 전이에 연결할 키입니다. 출발 상태가 다르면 같은 키를 사용할 수 있습니다."
	condition.item_selected.connect(func(_i): event_key.visible = selected(condition) == "event")
	priority.min_value = -999
	priority.max_value = 999
	priority.value = 20
	fade.max_value = 5
	fade.step = 0.01
	fade.value = 0.15
	limit.min_value = -10000
	limit.max_value = 10000
	limit.step = 0.1
	# HAS 2015.1 Extended Transition Flags, Trigger Interval & Event+Condition
	var has_flags_row := HFlowContainer.new()
	has_flags_row.add_theme_constant_override("h_separation", 6)
	tab_trans.add_child(has_flags_row)
	edge_disabled.text = "Disabled"
	edge_delay_state.text = "Delay State"
	edge_uninterruptible.text = "Uninterrupt"
	edge_abut_end.text = "Abut End"
	edge_allow_self.text = "Allow Self"
	for cb in [edge_disabled, edge_delay_state, edge_uninterruptible, edge_abut_end, edge_allow_self]:
		cb.add_theme_font_size_override("font_size", 11)
		has_flags_row.add_child(cb)
	var self_row := HBoxContainer.new()
	tab_trans.add_child(self_row)
	control(self_row, Label.new()).text = "Self Mode"
	for sm in Graph.SELF_MODES:
		option(edge_self_mode, sm, sm)
	edge_self_mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	self_row.add_child(edge_self_mode)
	var iv_row := HBoxContainer.new()
	tab_trans.add_child(iv_row)
	control(iv_row, Label.new()).text = "Interval"
	edge_trigger_norm.text = "%"
	edge_trigger_norm.tooltip_text = "정규화 위상 u (0.0~1.0) 기준 구간"
	edge_trigger_norm.add_theme_font_size_override("font_size", 11)
	edge_trigger_norm.toggled.connect(func(on: bool):
		for sb in [edge_trigger_enter, edge_trigger_exit]:
			sb.max_value = 1.0 if on else 60.0
			sb.step = 0.01 if on else 0.05)
	iv_row.add_child(edge_trigger_norm)
	for sb in [edge_trigger_enter, edge_trigger_exit]:
		sb.min_value = 0.0
		sb.max_value = 60.0
		sb.step = 0.05
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		iv_row.add_child(sb)
	edge_event_name.placeholder_text = "Event+Cond 이름 (선택)"
	tab_trans.add_child(edge_event_name)
	edge_guard.placeholder_text = "진입 조건식 (Guard) 예: tag('can_act') && !CarryingBody"
	edge_guard.tooltip_text = "지원: && || ! == != < <= > >= ( ) tag('a') in_group('G') in_state('S') 변수명"
	edge_guard.text_changed.connect(func(txt: String):
		var g_err := Graph.validate_guard_expr(txt)
		if g_err == "":
			edge_guard.remove_theme_color_override("font_color")
			if txt.strip_edges() != "":
				edge_guard.add_theme_color_override("font_color", Color("#74f3d0"))
			edge_guard.tooltip_text = "진입 조건식 문법 정상 (tag/in_group/in_state/변수/&&/||/!)"
		else:
			edge_guard.add_theme_color_override("font_color", Color("#ff7b7b"))
			edge_guard.tooltip_text = "조건식 오류: " + g_err)
	tab_trans.add_child(edge_guard)
	edge_transition_clip.placeholder_text = "GeneratorTransition Clip (선택)"
	tab_trans.add_child(edge_transition_clip)
	var edge_btns := HBoxContainer.new()
	tab_trans.add_child(edge_btns)
	apply_edge = button(edge_btns, "전이 적용", write_edge)
	button(edge_btns, "삭제", func(): edit({"op": "unlink", "id": selected(edges)}))
	button(edge_btns, "이벤트 발화", func():
		var eid := selected(edges)
		if eid != "" and is_instance_valid(studio):
			studio.raise_event_live(eid))

	control(tab_trans, Label.new()).text = "선택 상태 연결 전이 (클릭 시 편집)"
	state_edges_list = ItemList.new()
	state_edges_list.custom_minimum_size.y = 72
	state_edges_list.item_selected.connect(func(idx: int):
		var eid: String = str(state_edges_list.get_item_metadata(idx))
		if eid != "":
			choose(edges, eid)
			read_edge(edges.selected))
	tab_trans.add_child(state_edges_list)

	# Review #hashtag note field for selected state (hkReviewList parity)
	var note_row := HBoxContainer.new()
	tab_trans.add_child(note_row)
	state_note.placeholder_text = "리뷰 노트 (N) 예: #todo 블렌드 확인"
	state_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	state_note.text_submitted.connect(func(_t): save_state_note())
	note_row.add_child(state_note)
	button(note_row, "노트", save_state_note, "선택 상태에 #해시태그 리뷰 노트 저장")

	stop_on.text = "선택한 조건 실패 시 정지"
	tab_trans.add_child(stop_on)
	stop_on.toggled.connect(func(on):
		if is_instance_valid(current_actor):
			current_actor.break_on_edge = selected(edges) if on else "")
	pause = button(tab_trans, "계속 실행", resume)

	# Tab 2: State & Gen (Generator Kind + AnimSets/Bundles)
	var tab_gen := VBoxContainer.new()
	tab_gen.name = "State & Gen"
	tab_gen.add_theme_constant_override("separation", 5)
	scratchpad_tabs.add_child(tab_gen)
	control(tab_gen, Label.new()).text = "Generator Kind (HAS)"
	_gen_kind = OptionButton.new()
	for gk in ["clip", "blend", "selector", "sequence", "pose_matching", "docking", "parametric", "reference_pose", "pin_bones"]:
		option(_gen_kind, gk, gk)
	tab_gen.add_child(_gen_kind)
	_gen_clips = LineEdit.new()
	_gen_clips.placeholder_text = "Clips (쉼표 구분: Idle,Walk)"
	tab_gen.add_child(_gen_clips)
	button(tab_gen, "Generator 적용", func():
		if state_id == "":
			return
		var cl := []
		for part in _gen_clips.text.split(","):
			var p := part.strip_edges()
			if p != "":
				cl.append(p)
		edit({"op": "generator", "id": state_id, "kind": selected(_gen_kind), "clips": cl, "params": {}}))
	control(tab_gen, Label.new()).text = "State Capability Tags (Guard 필터용)"
	var tag_row := HBoxContainer.new()
	tab_gen.add_child(tag_row)
	_state_tags_edit = LineEdit.new()
	_state_tags_edit.placeholder_text = "can_act, can_parkour, vulnerable"
	_state_tags_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tag_row.add_child(_state_tags_edit)
	button(tag_row, "Tags 적용", func():
		if state_id == "":
			return
		var ts := []
		for part in _state_tags_edit.text.split(","):
			var p := part.strip_edges()
			if p != "":
				ts.append(p)
		edit({"op": "state_tags", "id": state_id, "tags": ts}))
	_anim_set_summary = Label.new()
	_anim_set_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_anim_set_summary.text = "AnimSet / Bundle: -"
	tab_gen.add_child(_anim_set_summary)

	# Tab 3: Layers & Mods (Multi-Layers, State Modifiers, Rig IK, Event Payloads)
	var tab_mods := VBoxContainer.new()
	tab_mods.name = "Layers & Mods"
	tab_mods.add_theme_constant_override("separation", 4)
	scratchpad_tabs.add_child(tab_mods)
	_layers_list_lbl = Label.new()
	_layers_list_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_layers_list_lbl.text = "Layers: (없음)"
	tab_mods.add_child(_layers_list_lbl)
	var lrow := HBoxContainer.new()
	tab_mods.add_child(lrow)
	_layer_clip_edit = LineEdit.new()
	_layer_clip_edit.placeholder_text = "Layer Clip/State"
	_layer_clip_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lrow.add_child(_layer_clip_edit)
	_layer_bone_edit = LineEdit.new()
	_layer_bone_edit.placeholder_text = "Root Bone"
	_layer_bone_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lrow.add_child(_layer_bone_edit)
	_layer_weight_spin = SpinBox.new()
	_layer_weight_spin.min_value = 0.0
	_layer_weight_spin.max_value = 1.0
	_layer_weight_spin.step = 0.05
	_layer_weight_spin.value = 1.0
	lrow.add_child(_layer_weight_spin)
	button(tab_mods, "Multi-Layer 추가/갱신", func():
		if state_id == "" or _layer_clip_edit.text.strip_edges() == "":
			return
		var cur_items: Array = graph_cache.get("nodes", {}).get(state_id, {}).get("layers", []).duplicate(true)
		cur_items.append({"clip": _layer_clip_edit.text.strip_edges(), "bone": _layer_bone_edit.text.strip_edges(), "weight": _layer_weight_spin.value, "additive": false, "partition": "upper"})
		edit({"op": "layers", "id": state_id, "items": cur_items}))
	_mods_summary_lbl = Label.new()
	_mods_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mods_summary_lbl.text = "Modifiers: -"
	tab_mods.add_child(_mods_summary_lbl)
	var mrow := HBoxContainer.new()
	tab_mods.add_child(mrow)
	_mod_kind = OptionButton.new()
	for mk in ["timer", "delayed", "event_driven", "expression", "rotate_character"]:
		option(_mod_kind, mk, mk)
	mrow.add_child(_mod_kind)
	_mod_param_edit = LineEdit.new()
	_mod_param_edit.placeholder_text = "param (예: 0.8)"
	_mod_param_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mrow.add_child(_mod_param_edit)
	button(tab_mods, "Modifier 추가", func():
		if state_id == "":
			return
		var cur_m: Array = graph_cache.get("nodes", {}).get(state_id, {}).get("modifiers", []).duplicate(true)
		cur_m.append({"kind": selected(_mod_kind), "params": {"value": _mod_param_edit.text.strip_edges()}})
		edit({"op": "state_modifiers", "id": state_id, "items": cur_m}))
	var rig_row := HFlowContainer.new()
	tab_mods.add_child(rig_row)
	_rig_quad_chk = CheckBox.new(); _rig_quad_chk.text = "Quadruped"
	_rig_hand_chk = CheckBox.new(); _rig_hand_chk.text = "HandIK"
	_rig_slope_chk = CheckBox.new(); _rig_slope_chk.text = "SlopeAlign"
	rig_row.add_child(_rig_quad_chk)
	rig_row.add_child(_rig_hand_chk)
	rig_row.add_child(_rig_slope_chk)
	_rig_world_gain = SpinBox.new()
	_rig_world_gain.min_value = 0.0; _rig_world_gain.max_value = 3.0; _rig_world_gain.step = 0.05; _rig_world_gain.value = 1.0
	rig_row.add_child(_rig_world_gain)
	button(rig_row, "Rig 적용", func():
		var r: Dictionary = graph_cache.get("rig", {}).duplicate(true)
		if r.is_empty():
			return
		r["op"] = "rig"
		r["slope_align"] = _rig_slope_chk.button_pressed
		r["world_gain"] = _rig_world_gain.value
		r["hand_weight"] = 1.0 if _rig_hand_chk.button_pressed else 0.0
		edit(r))
	var prow := HBoxContainer.new()
	tab_mods.add_child(prow)
	_payload_event_edit = LineEdit.new(); _payload_event_edit.placeholder_text = "Event"
	_payload_event_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prow.add_child(_payload_event_edit)
	_payload_kind = OptionButton.new()
	for pk in ["int", "real", "camera_shake", "particle"]:
		option(_payload_kind, pk, pk)
	prow.add_child(_payload_kind)
	_payload_val_spin = SpinBox.new(); _payload_val_spin.min_value = 0.0; _payload_val_spin.max_value = 100.0; _payload_val_spin.step = 0.1; _payload_val_spin.value = 0.5
	prow.add_child(_payload_val_spin)
	button(tab_mods, "Payload 등록", func():
		var ev := _payload_event_edit.text.strip_edges()
		if ev != "":
			edit({"op": "event_payload", "event": ev, "kind": selected(_payload_kind), "value": _payload_val_spin.value, "intensity": _payload_val_spin.value, "duration": 0.5}))

	# Tab 4: Attach & Script
	var tab_att := VBoxContainer.new()
	tab_att.name = "Attach & Script"
	tab_att.add_theme_constant_override("separation", 4)
	scratchpad_tabs.add_child(tab_att)
	_attach_summary_lbl = Label.new()
	_attach_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_attach_summary_lbl.text = "Attachments: (없음)"
	tab_att.add_child(_attach_summary_lbl)
	_attach_id_edit = LineEdit.new(); _attach_id_edit.placeholder_text = "Attachment ID (예: Sword)"
	_attach_bone_edit = LineEdit.new(); _attach_bone_edit.placeholder_text = "Bone (예: RightHand)"
	_attach_shape_edit = LineEdit.new(); _attach_shape_edit.placeholder_text = "Shape (sword/staff/box/glb)"
	_attach_ragdoll_chk = CheckBox.new(); _attach_ragdoll_chk.text = "Ragdoll Detach"
	tab_att.add_child(_attach_id_edit)
	tab_att.add_child(_attach_bone_edit)
	tab_att.add_child(_attach_shape_edit)
	tab_att.add_child(_attach_ragdoll_chk)
	var ab_row := HBoxContainer.new()
	tab_att.add_child(ab_row)
	button(ab_row, "부착 적용", func():
		var aid := _attach_id_edit.text.strip_edges()
		if aid != "":
			edit({"op": "attachment", "id": aid, "bone": _attach_bone_edit.text.strip_edges(), "shape": _attach_shape_edit.text.strip_edges() if _attach_shape_edit.text.strip_edges() != "" else "sword", "ragdoll_detach": _attach_ragdoll_chk.button_pressed}))
	button(ab_row, "부착 제거", func():
		var aid := _attach_id_edit.text.strip_edges()
		if aid != "":
			edit({"op": "attachment", "id": aid, "remove": true}))
	control(tab_att, Label.new()).text = "State GDScript Hooks"
	for hk in Graph.SCRIPT_HOOKS:
		var hrow := HBoxContainer.new()
		tab_att.add_child(hrow)
		control(hrow, Label.new()).text = hk
		var le := LineEdit.new()
		le.placeholder_text = "함수명"
		le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hrow.add_child(le)
		_hook_edits[hk] = le
	button(tab_att, "GDScript Hooks 적용", func():
		if state_id == "":
			return
		var ha := {"op": "state_script", "id": state_id}
		for hk in Graph.SCRIPT_HOOKS:
			ha[hk] = _hook_edits[hk].text.strip_edges()
		edit(ha))

	var debug := VBoxContainer.new()
	debug.custom_minimum_size.y = 110
	timeline_split.add_child(debug)
	freeze.text = "기록 고정 · 틱 탐색"
	debug.add_child(freeze)
	freeze.toggled.connect(func(on):
		frames = current_actor.frames_in_order() if on and is_instance_valid(current_actor) else []
		timeline.max_value = maxi(0, frames.size() - 1)
		timeline.value = timeline.max_value)
	debug.add_child(timeline)
	trace.size_flags_vertical = Control.SIZE_EXPAND_FILL
	debug.add_child(trace)

	var strip := HFlowContainer.new()
	strip.name = "LegacyTakeStrip"
	content_root.add_child(strip)
	record = button(strip, "틱 녹화", record_take)
	button(strip, "입력 재실행", run_inputs)
	button(strip, "기록 열기", open_take)
	button(strip, "검토", func():
		if take.frames and not take.recording:
			review_take()
		else:
			report.text = "녹화를 마치거나 저장된 기록을 여세요.")
	button(strip, "기준 지정", func():
		if take.recording or take.frames.is_empty():
			return
		reference = take.frames.duplicate()
		reference_bones = take.header.bones.duplicate()
		report.text = "비교 기준 · %d틱" % reference.size())
	button(strip, "결과 비교", func():
		if take.recording or reference.is_empty() or take.frames.is_empty() or reference_bones != take.header.bones:
			report.text = "같은 리그의 기준과 새 기록을 선택하세요."
			return
		var result := take.compare(reference)
		report.text = "첫 차이 %s %s · 최대 거리 %.4f m · 최대 회전 %.3f° · 기준 0.01 m, 1°" % [
			str(result.first_tick) if result.first_tick >= 0 else "없음", result.first_part, result.position_m, result.angle_deg
		])
	for box in [first, last]:
		box.max_value = 1799
		strip.add_child(box)
	button(strip, "구간 베이크", bake)
	content_root.add_child(report)
	report.clip_text = true
	report.modulate = Color("83ebcc")
	_update_view_buttons()

# --- Dock / Float Management ---

func mount_in_dock(host: Control):
	if not is_instance_valid(host):
		return
	if content_root.get_parent() != host:
		if content_root.get_parent():
			content_root.get_parent().remove_child(content_root)
		host.add_child(content_root)
		content_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	docked = true
	hide()
	var legacy_strip := content_root.get_node_or_null("LegacyTakeStrip") as Control
	if is_instance_valid(legacy_strip):
		legacy_strip.visible = false
	if is_instance_valid(btn_float):
		btn_float.set_pressed_no_signal(false)
	sync_graph()

func unmount_to_window():
	if content_root.get_parent() != self:
		if content_root.get_parent():
			content_root.get_parent().remove_child(content_root)
		add_child(content_root)
		content_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	docked = false
	var legacy_strip := content_root.get_node_or_null("LegacyTakeStrip") as Control
	if is_instance_valid(legacy_strip):
		legacy_strip.visible = true
	if is_instance_valid(btn_float):
		btn_float.set_pressed_no_signal(true)
	open()

func is_active_view() -> bool:
	return docked or visible

# --- HAT View Mode, Selection, Zoom, Organize, Gestures ---

func _sync_anystate_scope_visibility():
	if is_instance_valid(_anystate_scope_box):
		_anystate_scope_box.visible = selected(source) == "*"

func _update_view_buttons():
	if is_instance_valid(btn_graph_view):
		btn_graph_view.modulate = Color("74f3d0") if view_mode == ViewMode.GRAPH else Color.WHITE
	if is_instance_valid(btn_flow_view):
		btn_flow_view.modulate = Color("74f3d0") if view_mode == ViewMode.FLOW else Color.WHITE
	if is_instance_valid(btn_anystate_wires):
		btn_anystate_wires.modulate = Color("4be8d8") if show_anystate_wires else Color(0.7, 0.75, 0.8)

func reset_nested_sm_ui_state():
	collapsed_groups.clear()
	_collapsed_group_pos.clear()
	_any_state_custom_pos = Vector2.INF
	_auto_collapsed_init_key = ""
	_selected_hub_id = ""
	_selected_subsm_group = ""

func toggle_group_collapsed(gpath: String):
	set_group_collapsed(gpath, not bool(collapsed_groups.get(gpath, false)))

func set_group_collapsed(gpath: String, is_collapsed: bool):
	if gpath == "":
		return
	collapsed_groups[gpath] = is_collapsed
	sync_graph(true)
	call_deferred("zoom_extents_all")

func collapse_all_groups():
	if graph_cache.is_empty():
		return
	var hier := _collect_group_hierarchy(graph_cache, current_sub_sm)
	for gp in hier.groups:
		collapsed_groups[gp] = true
	sync_graph(true)
	call_deferred("zoom_extents_all")

func expand_all_groups():
	if graph_cache.is_empty():
		return
	var hier := _collect_group_hierarchy(graph_cache, current_sub_sm)
	for gp in hier.groups:
		collapsed_groups[gp] = false
	sync_graph(true)
	call_deferred("zoom_extents_all")

func _collect_group_hierarchy(doc: Dictionary, scope: String) -> Dictionary:
	var groups := {}       # gpath -> {"direct": Array, "all": Array, "children": Array, "parent": String}
	var root_states := []  # direct states in scope (group == scope)
	var top_groups := []
	var nodes: Dictionary = doc.get("nodes", {})
	for sid_v in nodes:
		var sid := str(sid_v)
		var sg := str(nodes[sid_v].get("group", ""))
		if scope != "" and not Graph.group_matches(sg, scope):
			continue
		if sg == scope:
			root_states.append(sid)
			continue
		var rel := sg if scope == "" else sg.trim_prefix(scope + "/")
		var parts := rel.split("/", false)
		var cur := scope
		for pi in parts.size():
			var prev := cur
			cur = parts[pi] if cur == "" else (cur + "/" + parts[pi])
			if not groups.has(cur):
				groups[cur] = {"direct": [], "all": [], "children": [], "parent": prev}
				if prev == scope:
					top_groups.append(cur)
				elif groups.has(prev) and cur not in groups[prev].children:
					groups[prev].children.append(cur)
			groups[cur].all.append(sid)
		if groups.has(cur):
			groups[cur].direct.append(sid)
	top_groups.sort()
	for gp in groups:
		groups[gp].children.sort()
	return {"groups": groups, "root_states": root_states, "top_groups": top_groups}

func _ancestor_groups(gpath: String) -> Array:
	var out := []
	if gpath == "":
		return out
	var parts := gpath.split("/", false)
	var cur := ""
	for p in parts:
		cur = p if cur == "" else (cur + "/" + p)
		out.append(cur)
	return out

func consolidate_to_anystate() -> Dictionary:
	if graph_cache.is_empty():
		return {"removed": 0, "created": 0}
	var nodes: Dictionary = graph_cache.get("nodes", {})
	var edges: Dictionary = graph_cache.get("edges", {})
	var buckets := {}
	for eid_v in edges:
		var eid := str(eid_v)
		var e: Dictionary = edges[eid_v]
		if str(e.get("from", "")) == "*":
			continue
		var sig_parts := [
			str(e.get("to", "")),
			str(e.get("when", "")),
			str(e.get("event_name", "")),
			str(int(e.get("priority", 0))),
			"%.4f" % float(e.get("blend", 0.15)),
			"%.4f" % float(e.get("value", 0.0)),
			str(bool(e.get("disabled", false))),
			str(bool(e.get("delay_state_change", false))),
			str(bool(e.get("uninterruptible", false))),
			str(bool(e.get("abut_end", false))),
			str(bool(e.get("allow_self", false))),
			str(e.get("self_mode", "continue")),
			"%.4f" % float(e.get("trigger_enter", 0.0)),
			"%.4f" % float(e.get("trigger_exit", 0.0)),
			str(bool(e.get("trigger_normalized", false))),
			str(e.get("transition_clip", "")),
		]
		var sig := "|".join(sig_parts)
		if not buckets.has(sig):
			buckets[sig] = []
		buckets[sig].append(eid)

	var created := 0
	var removed := 0
	var all_groups := {}
	for sid_v in nodes:
		var sg := str(nodes[sid_v].get("group", ""))
		for ag in _ancestor_groups(sg):
			if not all_groups.has(ag):
				all_groups[ag] = []
			all_groups[ag].append(str(sid_v))

	for sig in buckets:
		var eids: Array = buckets[sig]
		var srcs := {}
		var keys_seen := {}
		for eid in eids:
			var e: Dictionary = edges[eid]
			srcs[str(e.from)] = true
			if str(e.get("key", "")) != "":
				keys_seen[str(e.key)] = true
		if srcs.size() < 3 or keys_seen.size() > 1:
			continue
		var sample_e: Dictionary = (edges[eids[0]] as Dictionary).duplicate(true)
		# Compute minimal covering groups
		var direct_grps := {}
		for s in srcs:
			var sg := str(nodes.get(s, {}).get("group", ""))
			if sg != "":
				direct_grps[sg] = true
		var fgroups: Array = []
		var exs: Array = []
		if direct_grps.is_empty():
			for s_all in nodes:
				if not srcs.has(str(s_all)):
					exs.append(str(s_all))
		else:
			var g_list := direct_grps.keys()
			g_list.sort()
			for g in g_list:
				var g_str := str(g)
				var covered_by_parent := false
				for fg in fgroups:
					if Graph.group_matches(g_str, str(fg)):
						covered_by_parent = true
						break
				if not covered_by_parent:
					fgroups.append(g_str)
			for fg in fgroups:
				for member_id in all_groups.get(fg, []):
					if not srcs.has(member_id) and member_id not in exs:
						exs.append(member_id)
		var base_name := str(sample_e.get("event_name", sample_e.get("when", "Ev"))).replace(":", "_").replace(" ", "_")
		var new_id := "Any_" + base_name + "_" + str(sample_e.get("to", ""))
		new_id = new_id.left(54)
		var suffix := 1
		while graph_cache.edges.has(new_id):
			new_id = ("Any_" + base_name + "_" + str(suffix)).left(58)
			suffix += 1
		var link_args := {
			"op": "link",
			"id": new_id,
			"from": "*",
			"to": str(sample_e.to),
			"when": str(sample_e.when),
			"priority": int(sample_e.priority),
			"blend": float(sample_e.blend),
			"value": float(sample_e.value),
		}
		if not fgroups.is_empty():
			link_args.from_groups = fgroups
		if not exs.is_empty():
			link_args.exclude_from = exs
		if keys_seen.size() == 1:
			link_args.key = str(keys_seen.keys()[0])
		for opt in ["disabled", "delay_state_change", "uninterruptible", "abut_end", "allow_self", "self_mode", "trigger_enter", "trigger_exit", "trigger_normalized", "event_name", "transition_clip"]:
			if sample_e.has(opt):
				link_args[opt] = sample_e[opt]
		edit(link_args)
		if studio.failure == "":
			created += 1
			for eid in eids:
				edit({"op": "unlink", "id": str(eid)})
				if studio.failure == "":
					removed += 1
	report.text = "AnyState 통합 완료 · %d개 중복 전이 → %d개 AnyState 전이 생성" % [removed, created]
	return {"removed": removed, "created": created}

func set_view_mode(next_mode: int, root_state := ""):
	view_mode = next_mode
	if next_mode == ViewMode.FLOW:
		flow_root_state = root_state
		canvas.visible = false
		flow_canvas.visible = true
		flow_canvas.rebuild_layout()
		flow_canvas.zoom_extents(false)
	else:
		canvas.visible = true
		flow_canvas.visible = false
	_update_view_buttons()

func select_all_nodes():
	for child in canvas.get_children():
		if child is GraphNode:
			child.selected = true
	report.text = "HAT Ctrl+A · 전체 선택 (상태 %d, 전이 %d)" % [graph_cache.get("nodes", {}).size(), graph_cache.get("edges", {}).size()]

func select_all_states():
	for child in canvas.get_children():
		if child is GraphNode:
			child.selected = true
	report.text = "HAT Shift+A · 모든 상태 선택 (%d개)" % graph_cache.get("nodes", {}).size()

func select_all_transitions():
	for child in canvas.get_children():
		if child is GraphNode:
			child.selected = false
	if edges.item_count > 1:
		edges.select(1)
		read_edge(1)
	edges.grab_focus()
	report.text = "HAT Ctrl+Shift+A · 모든 전이 선택 (%d개)" % graph_cache.get("edges", {}).size()

func zoom_extents_all():
	if view_mode == ViewMode.FLOW:
		flow_canvas.zoom_extents(false)
		return
	var bounds := _graph_nodes_bounds(false)
	if bounds.size == Vector2.ZERO:
		return
	_fit_canvas_to_bounds(bounds)

func zoom_extents_selected():
	if view_mode == ViewMode.FLOW:
		flow_canvas.zoom_extents(true)
		return
	var bounds := _graph_nodes_bounds(true)
	if bounds.size == Vector2.ZERO:
		bounds = _graph_nodes_bounds(false)
	if bounds.size == Vector2.ZERO:
		return
	_fit_canvas_to_bounds(bounds)

func _graph_nodes_bounds(only_selected: bool) -> Rect2:
	var first_box := true
	var bounds := Rect2()
	for child in canvas.get_children():
		if not (child is GraphElement):
			continue
		if only_selected and not child.selected and str(child.name) != state_id:
			continue
		var min_sz := Vector2(240.0, 175.0) if str(child.name).begins_with(SUBSM_PREFIX) else Vector2(180.0, 90.0)
		var sz: Vector2 = child.size.max(min_sz)
		var r := Rect2(child.position_offset, sz)
		bounds = r if first_box else bounds.merge(r)
		first_box = false
	return bounds

func _fit_canvas_to_bounds(bounds: Rect2):
	var avail := (canvas.size - Vector2(64.0, 64.0)).max(Vector2(200.0, 140.0))
	var z := clampf(minf(avail.x / maxf(1.0, bounds.size.x), avail.y / maxf(1.0, bounds.size.y)), 0.35, 1.35)
	canvas.zoom = z
	var center := bounds.position + bounds.size * 0.5
	canvas.scroll_offset = center * z - canvas.size * 0.5

func organize_layout():
	# HAT BehaviorEditorToolbar 'Organize': BFS layered left-to-right state arrangement
	if graph_cache.is_empty() or graph_cache.nodes.is_empty():
		return
	var nodes: Dictionary = graph_cache.nodes
	var start_id: String = graph_cache.get("start", "")
	if not nodes.has(start_id):
		start_id = nodes.keys()[0]
	var depth_map := {start_id: 0}
	var queue := [start_id]
	while not queue.is_empty():
		var cur: String = queue.pop_front()
		var d: int = depth_map[cur]
		for e in graph_cache.edges.values():
			if not e.get("disabled", false) and Graph.edge_can_ever_match_source(graph_cache, e, cur) and nodes.has(e.to) and not depth_map.has(e.to):
				depth_map[e.to] = d + 1
				queue.append(e.to)
	var max_d := 0
	for k in depth_map:
		max_d = maxi(max_d, depth_map[k])
	for sid in nodes:
		if not depth_map.has(sid):
			max_d += 1
			depth_map[sid] = max_d
	var cols := {}
	for sid in nodes:
		var d: int = depth_map[sid]
		if not cols.has(d):
			cols[d] = []
		cols[d].append(sid)
	var col_keys := cols.keys()
	col_keys.sort()
	for ci in col_keys.size():
		var list: Array = cols[col_keys[ci]]
		for ri in list.size():
			var sid: String = list[ri]
			var nx := 60.0 + float(ci) * 280.0
			var ny := 60.0 + float(ri) * 165.0
			var prev = nodes[sid]
			if absf(prev.x - nx) > 1.0 or absf(prev.y - ny) > 1.0:
				edit({"op": "move", "id": sid, "x": nx, "y": ny})
	sync_graph()
	zoom_extents_all()
	report.text = "HAT Organize 완료 · %d개 상태 계층 정렬" % nodes.size()

func add_empty_state_at(canvas_local_pos: Vector2) -> String:
	# Exact HAT Ctrl+RMB on GraphView canvas: add empty state immediately at pointer
	if graph_cache.is_empty():
		return ""
	var world_pos := (canvas.scroll_offset + canvas_local_pos) / maxf(0.1, canvas.zoom)
	var id := "S" + str(graph_cache.revision + 1)
	while graph_cache.nodes.has(id):
		id += "_"
	state_id = id
	var nm := "State_" + id
	state_name.text = nm
	edit({"op": "state", "id": id, "name": nm, "x": round(world_pos.x), "y": round(world_pos.y)})
	if graph_cache.nodes.has(id):
		focus_state(id, true)
		report.text = "HAT Ctrl+RMB · 빈 상태 생성: %s (%.0f, %.0f)" % [nm, world_pos.x, world_pos.y]
		return id
	return ""

func raise_event_for_state(target_state_id: String) -> String:
	# Exact HAT Shift+LMB on a State (hkBehaviorEditorMouse.GetTheEvent(hkState))
	if graph_cache.is_empty() or not is_instance_valid(current_actor):
		return ""
	var cur_state: String = current_actor.state if studio.running else graph_cache.get("start", "")
	var chosen_edge := ""
	# Prefer direct state-to-state event transition, fallback to wildcard (*) event transition
	for eid in graph_cache.edges:
		var e: Dictionary = graph_cache.edges[eid]
		if e.when == "event" and e.to == target_state_id and e.from == cur_state:
			chosen_edge = eid
			break
	if chosen_edge == "":
		var live_facts: Dictionary = current_actor.signals_now if (studio.running and "signals_now" in current_actor and current_actor.signals_now is Dictionary) else {}
		var fallback_any := ""
		for eid in graph_cache.edges:
			var e: Dictionary = graph_cache.edges[eid]
			if e.when == "event" and e.to == target_state_id and e.from == "*" and Graph.edge_can_ever_match_source(graph_cache, e, cur_state):
				var g_e := str(e.get("guard", "")).strip_edges()
				if studio.running and g_e != "":
					if Graph.eval_guard(graph_cache, cur_state, live_facts, g_e):
						chosen_edge = eid
						break
					elif fallback_any == "":
						fallback_any = eid
				else:
					chosen_edge = eid
					break
		if chosen_edge == "" and fallback_any != "":
			chosen_edge = fallback_any
	if chosen_edge == "":
		report.text = "HAT Shift+LMB · '%s' 상태로 진입하는 이벤트 전이가 없습니다." % target_state_id
		return ""
	var pie_on: bool = is_instance_valid(studio) and studio.has_method("is_pie_attached") and studio.is_pie_attached()
	if pie_on or studio.running:
		studio.raise_event_live(chosen_edge)
		report.text = "HAT Shift+LMB · %s 실시간 이벤트 발화: %s -> %s" % ["[PIE]" if pie_on else "[Local]", chosen_edge, target_state_id]
	else:
		report.text = "HAT Shift+LMB · 이벤트 '%s' 확인 (Space 시뮬레이션 또는 PIE 연동 중 클릭하면 실시간 발화)" % chosen_edge
	return chosen_edge

func begin_rename_selected():
	if state_id == "" or not graph_cache.get("nodes", {}).has(state_id):
		return
	state_name.text = graph_cache.nodes[state_id].name
	state_name.grab_focus()
	state_name.select_all()

func auto_rename_selected() -> String:
	# Exact HAT 'R' shortcut: auto-rename selected node from bound clip
	if state_id == "" or not graph_cache.get("nodes", {}).has(state_id):
		return ""
	var clip_name: String = str(studio.builder.bindings.get(state_id, ""))
	if clip_name == "":
		report.text = "Auto-Rename (R): 연결된 클립이 없습니다."
		return ""
	var pretty := clip_name.replace("_", " ").strip_edges().left(48)
	var n: Dictionary = graph_cache.nodes[state_id]
	state_name.text = pretty
	edit({"op": "state", "id": state_id, "name": pretty, "x": n.x, "y": n.y})
	report.text = "HAT Auto-Rename (R) · %s -> %s" % [state_id, pretty]
	return pretty

func delete_selected():
	if studio.replaying or not is_instance_valid(current_actor):
		return
	var focus_owner := get_viewport().gui_get_focus_owner()
	if focus_owner == edges and selected(edges) != "":
		edit({"op": "unlink", "id": selected(edges)})
	elif state_id != "" and graph_cache.get("nodes", {}).has(state_id):
		edit({"op": "remove", "id": state_id})

func set_sub_sm(group_name: String):
	current_sub_sm = group_name
	graph_cache = {}
	sync_graph()
	call_deferred("zoom_extents_all")

func _rebuild_breadcrumbs(doc: Dictionary):
	if not is_instance_valid(breadcrumb_bar):
		return
	for ch in breadcrumb_bar.get_children():
		ch.queue_free()
	var groups := []
	for sid in doc.get("nodes", {}):
		var g: String = str(doc.nodes[sid].get("group", ""))
		for ag in _ancestor_groups(g):
			if ag not in groups:
				groups.append(ag)
	groups.sort()
	breadcrumb_bar.visible = not groups.is_empty()
	if groups.is_empty():
		return
	var root_btn := Button.new()
	root_btn.text = "Root (%d)" % doc.get("nodes", {}).size()
	root_btn.modulate = Color("74f3d0") if current_sub_sm == "" else Color.WHITE
	root_btn.pressed.connect(func(): set_sub_sm(""))
	breadcrumb_bar.add_child(root_btn)
	for g in groups:
		var gname: String = str(g)
		if current_sub_sm != "" and not Graph.group_matches(current_sub_sm, gname) and not Graph.group_matches(gname, current_sub_sm):
			continue
		var sep := Label.new()
		sep.text = ">"
		sep.add_theme_color_override("font_color", Color("6b87a8"))
		breadcrumb_bar.add_child(sep)
		var gb := Button.new()
		var depth := gname.count("/")
		gb.text = gname if current_sub_sm == "" or depth == 0 else gname.get_slice("/", depth)
		var ac := group_accent_color(gname)
		gb.modulate = Color("74f3d0") if current_sub_sm == gname else ac.lightened(0.3)
		gb.pressed.connect(func(): set_sub_sm(gname))
		breadcrumb_bar.add_child(gb)

func _refresh_state_edges_list():
	if not is_instance_valid(state_edges_list) or graph_cache.is_empty():
		return
	state_edges_list.clear()
	if _selected_hub_id != "":
		var scope_g := str(_any_node_to_group.get(_selected_hub_id, ""))
		for eid in graph_cache.get("edges", {}):
			var e: Dictionary = graph_cache.edges[eid]
			if str(e.get("from", "")) != "*":
				continue
			var fgs = e.get("from_groups", [])
			var show_it := false
			if _selected_hub_id == ANY_STATE_NODE:
				show_it = (not (fgs is Array) or fgs.is_empty() or fgs.size() > 1 or not _group_to_any_node.has(str(fgs[0])))
			else:
				show_it = (fgs is Array and fgs.size() == 1 and str(fgs[0]) == scope_g)
			if show_it:
				var idx := state_edges_list.add_item(_format_edge_line(str(eid), e, "ANY"))
				state_edges_list.set_item_metadata(idx, str(eid))
		return
	if _selected_subsm_group != "":
		for eid in graph_cache.get("edges", {}):
			var e: Dictionary = graph_cache.edges[eid]
			var ef := str(e.get("from", ""))
			var et := str(e.get("to", ""))
			var fg_hit := false
			var t_grp := str(graph_cache.nodes.get(et, {}).get("group", ""))
			var t_in := Graph.group_matches(t_grp, _selected_subsm_group)
			var f_in := false
			if ef != "*":
				var f_grp := str(graph_cache.nodes.get(ef, {}).get("group", ""))
				f_in = Graph.group_matches(f_grp, _selected_subsm_group)
			else:
				var fgs = e.get("from_groups", [])
				if fgs is Array and not fgs.is_empty():
					for fg_v in fgs:
						if Graph.group_matches(str(fg_v), _selected_subsm_group) or Graph.group_matches(_selected_subsm_group, str(fg_v)):
							fg_hit = true
							break
			if f_in or t_in or fg_hit:
				var dir_tag := "INT" if (f_in and t_in) else ("ANY" if ef == "*" else ("OUT" if f_in else "IN"))
				var idx := state_edges_list.add_item(_format_edge_line(str(eid), e, dir_tag))
				state_edges_list.set_item_metadata(idx, str(eid))
		return
	if state_id == "":
		return
	for eid in graph_cache.get("edges", {}):
		var e: Dictionary = graph_cache.edges[eid]
		if e.from == state_id or e.to == state_id or (e.from == "*" and Graph.edge_can_ever_match_source(graph_cache, e, state_id)):
			var fgs = e.get("from_groups", [])
			var dir_tag := "OUT" if e.from == state_id else (("ANY:" + str(fgs[0])) if (e.from == "*" and fgs is Array and fgs.size() == 1) else ("ANY" if e.from == "*" else "IN"))
			var idx := state_edges_list.add_item(_format_edge_line(str(eid), e, dir_tag))
			state_edges_list.set_item_metadata(idx, str(eid))

func drilldown_state(sid: String):
	if not graph_cache.get("nodes", {}).has(sid):
		return
	var n: Dictionary = graph_cache.nodes[sid]
	var grp: String = str(n.get("group", ""))
	if current_sub_sm == "" and grp != "":
		set_sub_sm(grp)
	elif Input.is_key_pressed(KEY_SHIFT) and (n.has("blend") or n.has("layer") or n.has("selector")):
		edit_mix()
	else:
		focus_scratchpad()

func set_inspector_visible(on: bool):
	_pad_manual_state = 1 if on else 0
	if is_instance_valid(timeline_split):
		timeline_split.visible = on
	if is_instance_valid(btn_pad_toggle):
		btn_pad_toggle.set_pressed_no_signal(on)
	if is_instance_valid(studio) and studio.has_method("_sync_chrome_menu_checks"):
		studio._sync_chrome_menu_checks()

func focus_scratchpad():
	set_inspector_visible(true)
	state_name.grab_focus()
	state_name.select_all()

func focus_review_note():
	set_inspector_visible(true)
	state_note.grab_focus()
	state_note.select_all()

func save_state_note():
	if state_id == "" or not is_instance_valid(studio):
		return
	if "state_notes" in studio:
		var txt := state_note.text.strip_edges()
		if txt == "":
			studio.state_notes.erase(state_id)
		else:
			studio.state_notes[state_id] = txt
		if "hat_docks" in studio and studio.hat_docks != null:
			studio.hat_docks.refresh_static()
		report.text = "리뷰 노트 저장 (%s): %s" % [state_id, txt]
	get_viewport().gui_release_focus()

func set_active_state_display(sid: String, winner_edge := ""):
	if active == sid and active_winner == winner_edge:
		return
	active = sid
	active_winner = winner_edge
	var active_grp := str(graph_cache.get("nodes", {}).get(active, {}).get("group", "")) if active != "" else ""
	var winner_e: Dictionary = graph_cache.get("edges", {}).get(active_winner, {}) if active_winner != "" else {}
	var winner_is_any: bool = not winner_e.is_empty() and str(winner_e.get("from", "")) == "*"
	var winner_fgs = winner_e.get("from_groups", [])
	var winner_any_grp := str(winner_fgs[0]) if (winner_is_any and winner_fgs is Array and winner_fgs.size() == 1) else ""

	for n in canvas.get_children():
		if not (n is GraphElement):
			continue
		var nn := str(n.name)
		if nn == ANY_STATE_NODE:
			var pulse := winner_is_any and (winner_any_grp == "" or not _group_to_any_node.has(winner_any_grp))
			n.modulate = Color("#fde578") if pulse else Color.WHITE
			if _any_live_labels.has(nn) and is_instance_valid(_any_live_labels[nn]):
				(_any_live_labels[nn] as Label).text = ("▶ Fired: " + active_winner) if pulse else ""
		elif nn.begins_with(ANY_GRP_PREFIX):
			var gp := str(_any_node_to_group.get(nn, ""))
			var pulse_g := winner_is_any and winner_any_grp == gp
			n.modulate = Color("#fde578") if pulse_g else Color.WHITE
			if _any_live_labels.has(nn) and is_instance_valid(_any_live_labels[nn]):
				(_any_live_labels[nn] as Label).text = ("▶ Fired: " + active_winner) if pulse_g else ""
		elif nn.begins_with(SUBSM_PREFIX):
			var gp := str(_node_to_group.get(nn, ""))
			var has_act := active != "" and gp != "" and Graph.group_matches(active_grp, gp)
			n.modulate = Color("#a8ffe4") if has_act else Color.WHITE
		elif nn.begins_with(FRAME_PREFIX):
			var gp := str(_frame_to_group.get(nn, ""))
			var has_act := active != "" and gp != "" and Graph.group_matches(active_grp, gp)
			var ac := group_accent_color(gp)
			(n as GraphFrame).tint_color = Color(ac.r, ac.g, ac.b, 0.24) if has_act else Color(ac.r, ac.g, ac.b, 0.13)
		elif n is GraphNode:
			n.modulate = Color("74f3d0") if nn == active else Color.WHITE
	for mm in _minimap_controls:
		if is_instance_valid(mm):
			mm.set_live_state(active, active_winner)
	if is_instance_valid(flow_canvas):
		flow_canvas.queue_redraw()

func _on_canvas_gui_input(event: InputEvent):
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				if event.ctrl_pressed:
					add_empty_state_at(event.position)
					canvas.accept_event()
					return
				if event.alt_pressed:
					zoom_extents_all()
					canvas.accept_event()
					return
				_canvas_rmb_zooming = true
				_canvas_rmb_anchor = event.position
				_canvas_rmb_start_zoom = canvas.zoom
			else:
				_canvas_rmb_zooming = false
		elif event.button_index == MOUSE_BUTTON_XBUTTON1 and event.pressed:
			flow_root_state = ""
			zoom_extents_all()
			canvas.accept_event()
	elif event is InputEventMouseMotion and _canvas_rmb_zooming:
		var delta: Vector2 = event.position - _canvas_rmb_anchor
		if delta.length() > 8.0:
			canvas.zoom = clampf(_canvas_rmb_start_zoom * exp(-delta.y * 0.005), 0.3, 2.0)
			canvas.accept_event()

# --- Existing Dialogs & Operations (100% backward compatible) ---

func open_mapping():
	if studio.replaying or not is_instance_valid(current_actor):
		return
	if is_instance_valid(mapping):
		mapping.grab_focus()
		return
	mapping = preload("mapping_panel.gd").new()
	mapping.studio = studio
	(studio if docked else self).add_child(mapping)
	mapping.popup_centered_clamped(Vector2i(1020, 640), 0.95)

func open_take():
	if take.replaying:
		return
	if take.recording:
		report.text = "현재 녹화를 먼저 종료하세요."
		return
	var dialog := FileDialog.new()
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters = PackedStringArray(["*.mst ; MotionStudio"])
	dialog.current_dir = ProjectSettings.globalize_path(take.DIR)
	(studio if docked else self).add_child(dialog)
	dialog.canceled.connect(dialog.queue_free)
	dialog.file_selected.connect(func(path):
		dialog.queue_free()
		var error := take.open_take(path)
		if error:
			report.text = error
			return
		first.value = 0
		last.value = take.frames.size() - 1
		report.text = "%s  ·  %d틱" % [path.get_file(), take.frames.size()]
		review_take())
	dialog.popup_centered_clamped(Vector2i(700, 500))

func pose_preview(parent: Control, caption: String) -> Skeleton3D:
	var actor = studio.builder.actor
	if not is_instance_valid(actor):
		return null
	var src := actor.get_node_or_null(studio.builder.skeleton_path) as Skeleton3D
	if not src or src.get_bone_count() != take.header.bones.size():
		return null
	for i in src.get_bone_count():
		if src.get_bone_name(i) != take.header.bones[i]:
			return null
	var model: Node3D = actor.get_node("Model").duplicate(0)
	model.position.y = 0
	for modifier in model.find_children("*", "SkeletonModifier3D", true, false):
		modifier.free()
	var column := VBoxContainer.new()
	parent.add_child(column)
	control(column, Label.new()).text = caption
	var container := SubViewportContainer.new()
	container.custom_minimum_size = Vector2(228, 228)
	container.stretch = true
	column.add_child(container)
	var view := SubViewport.new()
	view.own_world_3d = true
	container.add_child(view)
	var pivot := Node3D.new()
	view.add_child(pivot)
	pivot.add_child(model)
	var rig: Skeleton3D = pivot.get_node(studio.builder.skeleton_path)
	var bounds := AABB()
	for i in rig.get_bone_count():
		bounds = bounds.expand(rig.global_transform * rig.get_bone_global_rest(i).origin)
	var height := maxf(bounds.size.y, 0.25)
	var cam := Camera3D.new()
	view.add_child(cam)
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = height * 1.62
	var aim := bounds.get_center()
	cam.position = aim + Vector3(1.6, 0.3, -1.0) * height
	cam.look_at(aim)
	var light := DirectionalLight3D.new()
	view.add_child(light)
	light.rotation = cam.rotation
	return rig

func seek_pose(rig: Skeleton3D, frame: Dictionary):
	if not rig:
		return
	var pose: PackedFloat32Array = frame.pose
	for i in rig.get_bone_count():
		var j := i * 7
		rig.set_bone_pose_position(i, Vector3(pose[j], pose[j + 1], pose[j + 2]))
		rig.set_bone_pose_rotation(i, Quaternion(pose[j + 3], pose[j + 4], pose[j + 5], pose[j + 6]).normalized())
	rig.get_viewport().get_child(0).rotation.y = frame.yaw

func review_take():
	var viewer := AcceptDialog.new()
	viewer.title = "기록 검토  ·  읽기 전용"
	(studio if docked else self).add_child(viewer)
	var box := VBoxContainer.new()
	viewer.add_child(box)
	var scene := HBoxContainer.new()
	scene.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(scene)
	var live := pose_preview(scene, "현재 기록")
	var base: Skeleton3D
	var by_tick := {}
	if live and reference and reference_bones == take.header.bones:
		base = pose_preview(scene, "비교 기준")
		for frame in reference:
			by_tick[frame.tick - reference[0].tick] = frame
	elif not live:
		control(box, Label.new()).text = "동일한 본 구성을 가진 모델을 열면 포즈가 표시됩니다."
	var info := RichTextLabel.new()
	info.custom_minimum_size = Vector2(400, 84)
	box.add_child(info)
	var slider := HSlider.new()
	slider.max_value = take.frames.size() - 1
	box.add_child(slider)
	slider.value_changed.connect(func(index):
		var f: Dictionary = take.frames[int(index)]
		seek_pose(live, f)
		var offset: int = f.tick - take.frames[0].tick
		if base:
			base.get_viewport().get_parent().visible = by_tick.has(offset)
			if by_tick.has(offset):
				seek_pose(base, by_tick[offset])
		info.text = "틱 %d   ·   %s\n전이   %s\n실패 조건   %s\n위치   %s" % [
			f.tick, f.state, f.get("winner", "미관측"),
			", ".join(f.failed) if f.has("winner") else "미관측", str(f.position)
		])
	slider.value_changed.emit(0)
	var timer := Timer.new()
	timer.wait_time = 1.0 / take.header.rate
	timer.process_callback = Timer.TIMER_PROCESS_PHYSICS
	box.add_child(timer)
	var controls := HBoxContainer.new()
	box.add_child(controls)
	var play := Button.new()
	play.text = "재생"
	play.toggle_mode = true
	controls.add_child(play)
	play.toggled.connect(func(on):
		play.text = "일시정지" if on else "재생"
		if on:
			if slider.value >= slider.max_value:
				slider.value = 0
			timer.start()
		else:
			timer.stop())
	timer.timeout.connect(func():
		slider.value += 1
		if slider.value >= slider.max_value:
			play.button_pressed = false)
	if base:
		button(controls, "첫 차이로 이동", func():
			play.button_pressed = false
			var result := take.compare(reference)
			if result.first_tick < 0:
				info.text = "허용 범위 내에서 두 기록이 일치합니다."
				return
			for i in take.frames.size():
				if take.frames[i].tick >= result.first_tick:
					slider.value = i
					break
			info.text = "첫 차이 · %d틱 · %s\n" % [result.first_tick, result.first_part] + info.text)
	var edge := LineEdit.new()
	edge.placeholder_text = "전이 ID"
	box.add_child(edge)
	button(box, "첫 실패 틱 찾기", func():
		play.button_pressed = false
		for i in take.frames.size():
			if edge.text in take.frames[i].get("failed", []):
				slider.value = i
				slider.value_changed.emit(i)
				return
		info.text = "녹화 중 이 전이의 실패가 기록되지 않았습니다.")
	var comment := LineEdit.new()
	comment.max_length = 200
	comment.placeholder_text = "현재 틱에 남길 의견"
	box.add_child(comment)
	control(box, Label.new()).text = "상태·전이 ID, 작업 순서와 설명, 의견이 포함됩니다."
	button(box, "읽기 전용 HTML 저장", func():
		report.text = take.export_review(int(slider.value), comment.text)
		viewer.hide())
	viewer.visibility_changed.connect(func():
		if not viewer.visible:
			viewer.queue_free())
	viewer.popup_centered()
	return viewer

func record_take():
	if take.replaying:
		return
	if take.recording:
		report.text = take.save_take()
		last.value = maxi(0, take.frames.size() - 1)
	elif studio.running:
		take.begin(studio.builder)
		take.attach_inputs(studio)
		take.header.guide = {"color": studio.history.style.color, "seconds": studio.history.style.seconds}
		for i in studio.history.position:
			var command: String = studio.history.steps[i].tool.trim_prefix("map_")
			var note: String = studio.history.style.get("comments", {}).get(str(i + 1), studio.history.style.tips[command])
			take.steps.append(studio.history.TITLES[command] + " · " + note)
		report.text = "포즈 기록 중 · 최대 1,800틱"
	else:
		report.text = "플레이 중에 녹화를 시작하세요."

func run_inputs():
	if take.replaying:
		return
	report.text = "기록된 입력으로 별도 월드에서 재실행 중입니다."
	var result: Dictionary = await take.rerun(studio)
	if result.has("error"):
		report.text = result.error
		return
	report.text = "%d틱 재실행 · 첫 차이 %s %s · 최대 거리 %.4f m · 회전 %.3f° · 기준 0.01 m, 1°" % [
		result.compared, str(result.first_tick) if result.first_tick >= 0 else "없음",
		result.first_part, result.position_m, result.angle_deg
	]

func sample_previous_tick():
	if not take.recording:
		return
	if not is_instance_valid(take.actor) or not take.actor.running:
		record_take()
		return
	take.sample()
	if not take.recording:
		report.text = take.save_take()
		last.value = take.frames.size() - 1

func bake():
	if take.recording:
		return
	var motion := take.bake(int(first.value), int(last.value))
	if not motion:
		report.text = "저장한 기록의 시작과 끝 인덱스를 선택하세요."
		return
	var path: String = take.DIR + "Clip_%d.res" % Time.get_ticks_usec()
	if FileAccess.file_exists(path) or ResourceSaver.save(motion, path) != OK:
		report.text = "클립을 저장하지 못했습니다."
	else:
		report.text = path

func edit_flag():
	if not is_instance_valid(current_actor):
		return
	var playing: bool = current_actor.running
	var flags: Dictionary = graph_cache.get("variables", {})
	if playing and flags.is_empty():
		report.text = "플레이 전에 변수를 추가하세요."
		return
	var dialog := ConfirmationDialog.new()
	(studio if docked else self).add_child(dialog)
	dialog.title = "현재 값 변경" if playing else "전이 조건 · 타입 변수 (bool/int/float)"
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = 320
	dialog.add_child(box)
	var picker := OptionButton.new()
	box.add_child(picker)
	if not playing:
		option(picker, "새 변수", "")
	for id in flags:
		option(picker, flags[id].name + " · " + id, id)
	var lbl := LineEdit.new()
	lbl.placeholder_text = "표시 이름"
	lbl.max_length = 60
	lbl.editable = not playing
	box.add_child(lbl)
	var type_picker := OptionButton.new()
	for vt in Graph.VAR_TYPES:
		option(type_picker, vt, vt)
	type_picker.disabled = playing
	box.add_child(type_picker)
	var value := CheckBox.new()
	value.text = "현재 값 (bool)" if playing else "시작 값 (bool)"
	box.add_child(value)
	var num_val := SpinBox.new()
	num_val.min_value = -10000.0
	num_val.max_value = 10000.0
	num_val.step = 0.05
	box.add_child(num_val)
	var update_vt := func():
		var vt := selected(type_picker)
		value.visible = vt == "bool"
		num_val.visible = vt != "bool"
		num_val.step = 1.0 if vt == "int" else 0.05
	type_picker.item_selected.connect(func(_i): update_vt.call())
	var remove = button(box, "삭제", func():
		edit({"op": "erase_flag", "id": selected(picker)})
		dialog.hide())
	var refresh_cb := func(_i):
		var id := selected(picker)
		var spec: Dictionary = flags.get(id, {})
		lbl.text = spec.get("name", "")
		var vtype := str(spec.get("type", Graph.infer_var_type(spec.get("value", false))))
		choose(type_picker, vtype)
		var cur = current_actor.variables.get(id, spec.get("value", false)) if playing else spec.get("value", false)
		value.button_pressed = bool(cur)
		num_val.value = 0.0 if cur is bool else float(cur)
		update_vt.call()
		remove.visible = not playing and picker.selected > 0
	picker.item_selected.connect(refresh_cb)
	refresh_cb.call(picker.selected)
	dialog.confirmed.connect(func():
		var id := selected(picker)
		var vt := selected(type_picker)
		var out_val = value.button_pressed if vt == "bool" else (int(round(num_val.value)) if vt == "int" else float(num_val.value))
		if playing:
			edit({"op": "set_var", "id": id, "value": out_val})
		else:
			if not id:
				id = "V" + str(graph_cache.revision + 1)
				while flags.has(id):
					id += "_"
			edit({"op": "variable", "id": id, "name": lbl.text, "type": vt, "value": out_val}))
	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free())
	dialog.popup_centered()

func edit_physics():
	if not is_instance_valid(current_actor) or not graph_cache.nodes.has(state_id):
		return
	var id := state_id
	var data: Dictionary = graph_cache.nodes[id].get("physics", {})
	var dialog := ConfirmationDialog.new()
	dialog.title = graph_cache.nodes[id].name + " · 상태 물리"
	(studio if docked else self).add_child(dialog)
	var box := VBoxContainer.new()
	dialog.add_child(box)
	var mode := OptionButton.new()
	box.add_child(mode)
	for key in Graph.PHYSICS_MODES:
		if key in ["ragdoll", "recover"] and not current_actor.physics_asset:
			continue
		option(mode, key, key)
	choose(mode, data.get("mode", "motion"))
	var fields := {}
	var rag := VBoxContainer.new()
	var presets := OptionButton.new()
	presets.name = "RigPreset"
	var ccd := CheckBox.new()
	ccd.text = "연속 충돌 감지 (CCD)"
	var profile: Dictionary = current_actor.physical.source
	var choices: Dictionary = profile.get("presets", {})
	var base := {}
	if profile:
		var body: Dictionary = profile.bodies[profile.anchor]
		base = {"friction": body.friction, "drive": 1.0, "damping": body.angular_damping, "ccd": body.ccd}
	presets.add_item("리그 원본 · 강체별 설정")
	for name_ in choices:
		presets.add_item(name_)
	presets.add_item("직접 지정")
	rag.add_child(presets)
	var custom := {}
	for key in base:
		if data.has(key):
			custom[key] = data[key]
	var index := 0
	if custom:
		index = presets.item_count - 1
		for i in choices.size():
			if choices.values()[i] == custom:
				index = i + 1
	presets.select(index)
	for field in [["speed", "이동 속도 (m/s)", 0, 100, 0], ["launch", "점프 초기 속도 (m/s)", 0, 50, 0], ["gravity", "중력 (m/s²)", 0.1, 100, 9.8], ["friction", "래그돌 마찰 계수", 0, 1, 1], ["drive", "래그돌 진입 관절 구동 배율", 0, 3, 0], ["damping", "래그돌 회전 감쇠", 0, 60, 0.1]]:
		var section := rag if field[0] in ["friction", "drive", "damping"] else box
		control(section, Label.new()).text = field[1]
		var value := SpinBox.new()
		value.min_value = field[2]
		value.max_value = field[3]
		value.step = 0.01
		value.value = data.get(field[0], field[4])
		section.add_child(value)
		fields[field[0]] = value
	box.add_child(rag)
	rag.add_child(ccd)
	var hint := Label.new()
	rag.add_child(hint)
	hint.modulate = Color("99cfd9")
	var set_values := func(i: int):
		var manual := i == presets.item_count - 1
		var values: Dictionary = base if i == 0 or manual else choices.values()[i - 1]
		for key in ["friction", "drive", "damping"]:
			fields[key].editable = manual
			if not manual:
				fields[key].value = values[key]
		ccd.disabled = not manual
		if not manual:
			ccd.button_pressed = values.ccd
		hint.text = "표시 기준 본 · " + profile.anchor + "    /    원본 파일 유지" if i == 0 else "현재 상태에만 적용됩니다."
	if profile:
		presets.item_selected.connect(set_values)
		if custom:
			for key in ["friction", "drive", "damping"]:
				fields[key].value = custom.get(key, base[key])
			ccd.button_pressed = custom.get("ccd", base.ccd)
		set_values.call(index)
	rag.visible = selected(mode) == "ragdoll"
	mode.item_selected.connect(func(_i): rag.visible = selected(mode) == "ragdoll")
	dialog.confirmed.connect(func():
		var args := {"op": "physics", "id": id, "mode": selected(mode)}
		for field in ["speed", "launch", "gravity"]:
			args[field] = fields[field].value
		if args.mode == "ragdoll" and presets.selected > 0:
			if presets.selected == presets.item_count - 1:
				for field in ["friction", "drive", "damping"]:
					args[field] = fields[field].value
				args.ccd = ccd.button_pressed
			else:
				args.merge(choices.values()[presets.selected - 1])
		edit(args))
	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free())
	dialog.popup_centered_clamped(Vector2i(390, 600), 0.95)

func edit_rig():
	if not is_instance_valid(current_actor):
		return
	var dialog := ConfirmationDialog.new()
	(studio if docked else self).add_child(dialog)
	var box := VBoxContainer.new()
	dialog.add_child(box)
	if current_actor.running:
		dialog.title = "상체 반응 실험"
		control(box, Label.new()).text = "각속도 변화 (rad/s)"
		var impulse := SpinBox.new()
		impulse.min_value = -10
		impulse.max_value = 10
		impulse.value = 6
		box.add_child(impulse)
		dialog.confirmed.connect(func(): edit({"op": "impulse", "value": impulse.value}))
	else:
		dialog.title = "발 접지 · 상체 반응 실험"
		var saved: Dictionary = graph_cache.get("rig", {})
		var fields := {}
		var rig: Skeleton3D = current_actor.get_node(studio.builder.skeleton_path)
		for pair in [["left", "왼발"], ["right", "오른발"], ["torso", "상체"]]:
			control(box, Label.new()).text = pair[1]
			var picker := OptionButton.new()
			box.add_child(picker)
			option(picker, "사용 안 함", "")
			for i in rig.get_bone_count():
				option(picker, rig.get_bone_name(i), rig.get_bone_name(i))
			choose(picker, saved.get(pair[0], ""))
			fields[pair[0]] = picker
		control(box, Label.new()).text = "발목에서 바닥까지 (m)"
		var height := SpinBox.new()
		height.max_value = 0.5
		height.step = 0.005
		height.value = saved.get("height", 0.1)
		box.add_child(height)
		control(box, Label.new()).text = "발 고정 강도 · 0이면 측정만"
		var weight := SpinBox.new()
		weight.max_value = 1
		weight.step = 0.05
		weight.value = saved.get("weight", 0)
		box.add_child(weight)
		dialog.confirmed.connect(func():
			edit({"op": "rig", "left": selected(fields.left), "right": selected(fields.right),
				"torso": selected(fields.torso), "height": height.value, "weight": weight.value}))
	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free())
	dialog.popup_centered()

func edit_playback():
	if not is_instance_valid(current_actor) or not graph_cache.nodes.has(state_id):
		return
	if current_actor.running or current_actor.uses_physics():
		report.text = "테스트를 중지하세요. 상태 물리 사용 시 물리 메뉴에서 설정합니다."
		return
	var id := state_id
	var saved: Dictionary = graph_cache.nodes[id].get("playback", {})
	var dialog := ConfirmationDialog.new()
	dialog.title = graph_cache.nodes[id].name + " · 클립 재생"
	(studio if docked else self).add_child(dialog)
	var box := VBoxContainer.new()
	dialog.add_child(box)
	var loop := CheckBox.new()
	loop.text = "반복 재생"
	loop.button_pressed = saved.get("loop", id != "Jump")
	box.add_child(loop)
	var fields := {}
	for field in [["speed", "이동 속도 (m/s)   ·   -1 입력에 따름, 0 정지", -1, 100], ["launch", "진입 시 점프 속도 (m/s)", 0, 50]]:
		control(box, Label.new()).text = field[1]
		var spin := SpinBox.new()
		spin.min_value = field[2]
		spin.max_value = field[3]
		spin.step = 0.001
		spin.value = saved.get(field[0], field[2])
		box.add_child(spin)
		fields[field[0]] = spin
	dialog.confirmed.connect(func():
		edit({"op": "playback", "id": id, "loop": loop.button_pressed, "speed": fields.speed.value if fields.speed.value >= 0 else -1, "launch": fields.launch.value}))
	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free())
	dialog.popup_centered()

func edit_mix():
	if not is_instance_valid(current_actor) or not graph_cache.nodes.has(state_id):
		return
	var id := state_id
	var node: Dictionary = graph_cache.nodes[id]
	var dialog := ConfirmationDialog.new()
	(studio if docked else self).add_child(dialog)
	dialog.title = node.name + " · 클립 혼합"
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = 360
	dialog.add_child(box)
	var mode := OptionButton.new()
	for s in ["기본 클립", "속도 · 저속, 고속", "방향 · 앞, 오른쪽, 뒤, 왼쪽", "변수 1D 블렌드 (var_1d)", "변수 2D 블렌드 (var_2d)", "매뉴얼 셀렉터 (selector)"]:
		mode.add_item(s)
	var init_idx := 5 if node.has("selector") else ["off", "speed", "direction", "var_1d", "var_2d"].find(node.get("blend", {}).get("mode", "off"))
	mode.select(maxi(0, init_idx))
	box.add_child(mode)
	var var_row := HBoxContainer.new()
	box.add_child(var_row)
	var var_x := OptionButton.new()
	var var_y := OptionButton.new()
	for vk in graph_cache.get("variables", {}):
		option(var_x, vk, vk)
		option(var_y, vk, vk)
	choose(var_x, str(node.get("selector", {}).get("var_id", node.get("blend", {}).get("param_x", ""))))
	choose(var_y, str(node.get("blend", {}).get("param_y", "")))
	var_x.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var_y.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var_row.add_child(var_x)
	var_row.add_child(var_y)
	var choices := []
	for i in 5:
		if i == 4:
			control(box, Label.new()).text = "레이어 · 하위 본 포함 · 가중치 0이면 해제"
		var picker := OptionButton.new()
		box.add_child(picker)
		for key in graph_cache.nodes:
			option(picker, graph_cache.nodes[key].name + " · " + key, key)
		var values: Array = node.get("selector", {}).get("clips", node.get("blend", {}).get("clips", []))
		choose(picker, node.get("layer", {}).get("clip", id) if i == 4 else values[i] if i < values.size() else id)
		choices.append(picker)
	var update := func(index):
		var show_cnt := 0
		if index == 1: show_cnt = 2
		elif index in [2, 4]: show_cnt = 4
		elif index in [3, 5]: show_cnt = 3
		for j in 4:
			choices[j].visible = j < show_cnt
		var_row.visible = index in [3, 4, 5]
		var_y.visible = index == 4
	mode.item_selected.connect(update)
	update.call(mode.selected)
	var bone := OptionButton.new()
	var rig: Skeleton3D = current_actor.get_node(studio.builder.skeleton_path)
	for i in rig.get_bone_count():
		option(bone, rig.get_bone_name(i), rig.get_bone_name(i))
	choose(bone, node.get("layer", {}).get("bone", ""))
	box.add_child(bone)
	var weight := SpinBox.new()
	weight.max_value = 1
	weight.step = 0.05
	weight.value = node.get("layer", {}).get("weight", 0)
	box.add_child(weight)
	var weight_var := OptionButton.new()
	option(weight_var, "동적 가중치 변수 없음", "")
	for vk in graph_cache.get("variables", {}):
		option(weight_var, "Weight Var: " + vk, vk)
	choose(weight_var, str(node.get("layer", {}).get("weight_var", "")))
	box.add_child(weight_var)
	var additive := CheckBox.new()
	additive.text = "가산 혼합"
	additive.button_pressed = node.get("layer", {}).get("additive", false)
	box.add_child(additive)
	dialog.confirmed.connect(func():
		var idx := mode.selected
		if idx == 5:
			var sclips := []
			for i in 3:
				if choices[i].visible: sclips.append(selected(choices[i]))
			if selected(var_x) != "":
				edit({"op": "selector", "id": id, "var_id": selected(var_x), "clips": sclips})
		else:
			if node.has("selector"):
				edit({"op": "selector", "id": id, "var_id": "", "clips": []})
			var mnames := ["off", "speed", "direction", "var_1d", "var_2d"]
			var mname: String = mnames[idx]
			var clips := []
			for j in 4:
				if choices[j].visible: clips.append(selected(choices[j]))
			if idx > 0 or node.has("blend"):
				var bargs := {"op": "blend", "id": id, "mode": mname, "clips": clips}
				if mname == "var_1d":
					bargs.param_x = selected(var_x)
					bargs.min_x = float(graph_cache.variables.get(bargs.param_x, {}).get("min", 0.0))
					bargs.max_x = float(graph_cache.variables.get(bargs.param_x, {}).get("max", 6.0))
				elif mname == "var_2d":
					bargs.param_x = selected(var_x)
					bargs.param_y = selected(var_y)
					bargs.min_x = -1.0; bargs.max_x = 1.0; bargs.min_y = -1.0; bargs.max_y = 1.0
				edit(bargs)
		var wv := selected(weight_var)
		if weight.value > 0 or wv != "" or node.has("layer"):
			var largs := {"op": "layer", "id": id, "clip": selected(choices[4]), "bone": selected(bone), "weight": weight.value, "additive": additive.button_pressed}
			if wv != "": largs.weight_var = wv
			edit(largs)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered()

func open():
	if docked:
		graph_cache = {}
		sync_graph()
		return
	var layout := ConfigFile.new()
	var bounds := Rect2i(studio.get_viewport().get_visible_rect())
	if layout.load(layout_path) == OK and DisplayServer.get_name() != "headless":
		var floating := find_child("Floating", true, false) as CheckButton
		if floating and not visible:
			var mode = layout.get_value("graph", "floating", false)
			force_native = mode is bool and mode
			floating.set_pressed_no_signal(force_native)
		var origin = layout.get_value("graph", "position", position)
		var extent = layout.get_value("graph", "size", size)
		var saved := Rect2i(origin if origin is Vector2i else position, extent if extent is Vector2i else size)
		var horizontal = layout.get_value("graph", "split", 0)
		var vertical = layout.get_value("graph", "timeline", 0)
		split.split_offset = horizontal if horizontal is int else 0
		timeline_split.split_offset = vertical if vertical is int else 0
		if not is_embedded():
			var scr := DisplayServer.get_screen_from_rect(saved)
			if scr < 0:
				scr = studio.get_window().current_screen
			bounds = DisplayServer.screen_get_usable_rect(scr)
		size = saved.size.max(min_size).min(bounds.size)
		position = saved.position.clamp(bounds.position, bounds.end - size)
		show()
	else:
		popup_centered_clamped(size, 0.95)
	graph_cache = {}
	sync_graph()

func selected(box: OptionButton) -> String:
	return str(box.get_item_metadata(box.selected)) if box.selected >= 0 else ""

func choose(box: OptionButton, id: String):
	for i in box.item_count:
		if box.get_item_metadata(i) == id:
			box.select(i)
			return

func edit(a: Dictionary):
	if studio.replaying:
		return
	studio.perform("graph", a, "UI")
	if studio.failure:
		report.text = studio.failure

func write_node(create: bool):
	var id := state_id
	var i: int = graph_cache.nodes.size()
	var pos := Vector2(52 + 285 * (i % 3), 80 + 165 * floori(i / 3.0))
	if create:
		while graph_cache.nodes.values().any(func(n): return absf(n.x - pos.x) < 270 and absf(n.y - pos.y) < 135):
			i += 1
			pos = Vector2(52 + 285 * (i % 3), 80 + 165 * floori(i / 3.0))
		id = "S" + str(graph_cache.revision + 1)
		while graph_cache.nodes.has(id):
			id += "_"
	elif graph_cache.nodes.has(id):
		var n = graph_cache.nodes[id]
		pos = Vector2(n.x, n.y)
	else:
		return
	state_id = id
	var nm := state_name.text.strip_edges()
	if nm.is_empty():
		nm = id
	edit({"op": "state", "id": id, "name": nm, "x": pos.x, "y": pos.y})

func duplicate_state():
	if not graph_cache.nodes.has(state_id):
		return
	var id := "S" + str(graph_cache.revision + 1)
	while graph_cache.nodes.has(id):
		id += "_"
	edit({"op": "duplicate", "id": id, "from": state_id})
	if graph_cache.nodes.has(id):
		focus_state(id, true)

func focus_state(id: String, select_graph: bool):
	if not graph_cache.nodes.has(id):
		return
	state_id = id
	state_name.text = graph_cache.nodes[id].name
	if is_instance_valid(studio) and "state_notes" in studio:
		state_note.text = str(studio.state_notes.get(id, ""))
	choose(source, id)
	studio.select_state(id, false)
	if select_graph:
		for child in canvas.get_children():
			if child is GraphNode:
				child.selected = str(child.name) == id
	if is_instance_valid(flow_canvas):
		flow_canvas.queue_redraw()
	_refresh_state_edges_list()
	_sync_scratchpad_tabs()

func edit_has_state_and_sm():
	if not is_instance_valid(current_actor) or not graph_cache.nodes.has(state_id):
		return
	var id := state_id
	var node: Dictionary = graph_cache.nodes[id]
	var dialog := ConfirmationDialog.new()
	dialog.title = "%s · HAS 2015.1 State Notify, Triggers & Sub-SM" % node.name
	(studio if docked else self).add_child(dialog)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(440, 420)
	dialog.add_child(box)

	control(box, Label.new()).text = "Sub-StateMachine Group (예: Locomotion, Jump, Cover)"
	var grp_edit := LineEdit.new()
	grp_edit.placeholder_text = "Sub-SM Group 이름 (빈 값이면 Root)"
	grp_edit.text = str(node.get("group", ""))
	box.add_child(grp_edit)

	control(box, Label.new()).text = "State Enter / Exit Notify Events (HAS Manual p.47)"
	var enter_edit := LineEdit.new()
	enter_edit.placeholder_text = "Enter Notify Event (예: OnEnterServe)"
	enter_edit.text = str(node.get("enter_event", ""))
	box.add_child(enter_edit)
	var exit_edit := LineEdit.new()
	exit_edit.placeholder_text = "Exit Notify Event (예: OnExitServe)"
	exit_edit.text = str(node.get("exit_event", ""))
	box.add_child(exit_edit)

	control(box, Label.new()).text = "Clip Triggers (time, event, relative_to_end, acyclic — HAS p.38)"
	var triggers_copy: Array = node.get("triggers", []).duplicate(true)
	var trig_list := ItemList.new()
	trig_list.custom_minimum_size.y = 92
	box.add_child(trig_list)
	var refresh_trigs := func():
		trig_list.clear()
		for t in triggers_copy:
			trig_list.add_item("%.2fs  ·  %s  %s%s" % [float(t.time), str(t.event), "[RelEnd]" if t.get("relative_to_end", false) else "", "[Acyclic]" if t.get("acyclic", false) else "[Cyclic]"])
	refresh_trigs.call()

	var trow := HBoxContainer.new()
	box.add_child(trow)
	var t_time := SpinBox.new()
	t_time.min_value = 0.0
	t_time.max_value = 60.0
	t_time.step = 0.05
	t_time.value = 0.25
	trow.add_child(t_time)
	var t_ev := LineEdit.new()
	t_ev.placeholder_text = "Trigger Event"
	t_ev.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	trow.add_child(t_ev)
	var t_rel := CheckBox.new()
	t_rel.text = "RelEnd"
	trow.add_child(t_rel)
	var t_acyc := CheckBox.new()
	t_acyc.text = "Acyclic"
	trow.add_child(t_acyc)
	button(trow, "+Add", func():
		var evn := t_ev.text.strip_edges()
		if evn == "": return
		triggers_copy.append({"time": t_time.value, "event": evn, "relative_to_end": t_rel.button_pressed, "acyclic": t_acyc.button_pressed})
		t_ev.clear()
		refresh_trigs.call())
	button(trow, "Del", func():
		var sel := trig_list.get_selected_items()
		if sel.size() > 0:
			triggers_copy.remove_at(sel[0])
			refresh_trigs.call())

	control(box, Label.new()).text = "StateMachine Start Mode & Return/Random Events (HAS p.36, 46-47)"
	var sm_mode := OptionButton.new()
	for m in Graph.START_MODES:
		option(sm_mode, "Start Mode: " + m, m)
	choose(sm_mode, str(graph_cache.get("start_mode", "default")))
	box.add_child(sm_mode)
	var ret_edit := LineEdit.new()
	ret_edit.placeholder_text = "Return-to-Previous-State Event (예: ReturnPrev)"
	ret_edit.text = str(graph_cache.get("return_prev_event", ""))
	box.add_child(ret_edit)
	var rnd_edit := LineEdit.new()
	rnd_edit.placeholder_text = "Random Transition Event (예: RandomNext)"
	rnd_edit.text = str(graph_cache.get("random_trans_event", ""))
	box.add_child(rnd_edit)

	dialog.confirmed.connect(func():
		edit({"op": "state_group", "id": id, "group": grp_edit.text.strip_edges()})
		edit({"op": "state_notify", "id": id, "enter_event": enter_edit.text.strip_edges(), "exit_event": exit_edit.text.strip_edges()})
		edit({"op": "triggers", "id": id, "items": triggers_copy})
		edit({"op": "sm_config", "start_mode": selected(sm_mode), "return_prev_event": ret_edit.text.strip_edges(), "random_trans_event": rnd_edit.text.strip_edges()}))
	dialog.visibility_changed.connect(func():
		if not dialog.visible:
			dialog.queue_free())
	dialog.popup_centered()

func write_edge():
	var id := selected(edges)
	if not id:
		id = "T" + str(graph_cache.revision + 1)
		while graph_cache.edges.has(id):
			id += "_"
	var args := {"op": "link", "id": id, "from": selected(source), "to": selected(target),
		"when": selected(condition), "priority": priority.value, "blend": fade.value, "value": limit.value}
	if args.when == "event" and selected(event_key):
		args.key = selected(event_key)
	if edge_disabled.button_pressed: args.disabled = true
	if edge_delay_state.button_pressed: args.delay_state_change = true
	if edge_uninterruptible.button_pressed: args.uninterruptible = true
	if edge_abut_end.button_pressed: args.abut_end = true
	if edge_allow_self.button_pressed: args.allow_self = true
	var sm_val := selected(edge_self_mode)
	if sm_val != "" and sm_val != "continue": args.self_mode = sm_val
	if edge_trigger_enter.value > 0.0: args.trigger_enter = edge_trigger_enter.value
	if edge_trigger_exit.value > 0.0: args.trigger_exit = edge_trigger_exit.value
	if edge_trigger_norm.button_pressed: args.trigger_normalized = true
	if edge_event_name.text.strip_edges() != "": args.event_name = edge_event_name.text.strip_edges()
	if edge_guard.text.strip_edges() != "": args.guard = edge_guard.text.strip_edges()
	if edge_transition_clip.text.strip_edges() != "": args.transition_clip = edge_transition_clip.text.strip_edges()
	if args.from == "*":
		var fgs := []
		for part in edge_from_groups.text.split(","):
			var p := part.strip_edges()
			if p != "":
				fgs.append(p)
		if not fgs.is_empty():
			args.from_groups = fgs
		var exs := []
		for part in edge_exclude_from.text.split(","):
			var p := part.strip_edges()
			if p != "":
				exs.append(p)
		if not exs.is_empty():
			args.exclude_from = exs
	edit(args)
	choose(edges, id)
	if not studio.failure:
		read_edge(edges.selected)

func read_edge(i: int):
	if is_instance_valid(current_actor) and stop_on.button_pressed:
		current_actor.break_on_edge = selected(edges)
	event_key.select(0)
	event_key.visible = selected(condition) == "event"
	if i <= 0:
		edge_disabled.button_pressed = false
		edge_delay_state.button_pressed = false
		edge_uninterruptible.button_pressed = false
		edge_abut_end.button_pressed = false
		edge_allow_self.button_pressed = false
		choose(edge_self_mode, "continue")
		edge_trigger_norm.set_pressed_no_signal(false)
		for sb in [edge_trigger_enter, edge_trigger_exit]:
			sb.max_value = 60.0
			sb.step = 0.05
		edge_trigger_enter.value = 0.0
		edge_trigger_exit.value = 0.0
		edge_event_name.text = ""
		edge_guard.text = ""
		edge_guard.remove_theme_color_override("font_color")
		edge_transition_clip.text = ""
		edge_from_groups.text = ""
		edge_exclude_from.text = ""
		_sync_anystate_scope_visibility()
		return
	var e = graph_cache.edges[selected(edges)]
	event_key.visible = e.when == "event"
	choose(event_key, e.get("key", ""))
	choose(source, e.from)
	choose(target, e.to)
	choose(condition, e.when)
	priority.value = e.priority
	fade.value = e.blend
	limit.value = e.value
	edge_disabled.button_pressed = bool(e.get("disabled", false))
	edge_delay_state.button_pressed = bool(e.get("delay_state_change", false))
	edge_uninterruptible.button_pressed = bool(e.get("uninterruptible", false))
	edge_abut_end.button_pressed = bool(e.get("abut_end", false))
	edge_allow_self.button_pressed = bool(e.get("allow_self", false))
	choose(edge_self_mode, str(e.get("self_mode", "continue")))
	var is_norm_iv: bool = bool(e.get("trigger_normalized", false))
	edge_trigger_norm.set_pressed_no_signal(is_norm_iv)
	for sb in [edge_trigger_enter, edge_trigger_exit]:
		sb.max_value = 1.0 if is_norm_iv else 60.0
		sb.step = 0.01 if is_norm_iv else 0.05
	edge_trigger_enter.value = float(e.get("trigger_enter", 0.0))
	edge_trigger_exit.value = float(e.get("trigger_exit", 0.0))
	edge_event_name.text = str(e.get("event_name", ""))
	edge_guard.text = str(e.get("guard", ""))
	edge_guard.remove_theme_color_override("font_color")
	if edge_guard.text.strip_edges() != "":
		var g_err_r := Graph.validate_guard_expr(edge_guard.text)
		edge_guard.add_theme_color_override("font_color", Color("#74f3d0") if g_err_r == "" else Color("#ff7b7b"))
	edge_transition_clip.text = str(e.get("transition_clip", ""))
	edge_from_groups.text = ", ".join(e.get("from_groups", []))
	edge_exclude_from.text = ", ".join(e.get("exclude_from", []))
	_sync_anystate_scope_visibility()

func _sync_scratchpad_tabs():
	if not is_instance_valid(scratchpad_tabs) or graph_cache.is_empty():
		return
	var nd: Dictionary = graph_cache.get("nodes", {}).get(state_id, {})
	if is_instance_valid(_gen_kind):
		var gk := str(nd.get("generator", {}).get("kind", "clip"))
		choose(_gen_kind, gk)
	if is_instance_valid(_gen_clips):
		var gclips: Array = nd.get("generator", {}).get("clips", [])
		_gen_clips.text = ", ".join(gclips)
	if is_instance_valid(_state_tags_edit):
		var ntags: Array = nd.get("tags", []) if nd.get("tags") is Array else []
		_state_tags_edit.text = ", ".join(ntags)
	if is_instance_valid(_anim_set_summary):
		_anim_set_summary.text = "AnimSet: %s (%d) | Bundle: %s (%d)" % [
			str(graph_cache.get("active_anim_set", "-")), graph_cache.get("animation_sets", {}).size(),
			str(graph_cache.get("active_anim_bundle", "-")), graph_cache.get("animation_bundles", graph_cache.get("anim_bundles", {})).size(),
		]
	if is_instance_valid(_layers_list_lbl):
		var lys: Array = nd.get("layers", [])
		var lparts := []
		for ly in lys:
			lparts.append("%s @ %s (w=%.2f)" % [str(ly.get("clip", "")), str(ly.get("bone", "")), float(ly.get("weight", 1.0))])
		_layers_list_lbl.text = "Layers: " + (", ".join(lparts) if not lparts.is_empty() else "(없음)")
	if is_instance_valid(_mods_summary_lbl):
		var ms: Array = nd.get("modifiers", [])
		var mparts := []
		for m in ms:
			mparts.append(str(m.get("kind", "")))
		_mods_summary_lbl.text = "Modifiers: " + (", ".join(mparts) if not mparts.is_empty() else "(없음)")
	var rig_d: Dictionary = graph_cache.get("rig", {})
	if is_instance_valid(_rig_quad_chk): _rig_quad_chk.set_pressed_no_signal(str(rig_d.get("front_left", "")) != "")
	if is_instance_valid(_rig_hand_chk): _rig_hand_chk.set_pressed_no_signal(str(rig_d.get("hand_left", "")) != "" or str(rig_d.get("hand_right", "")) != "")
	if is_instance_valid(_rig_slope_chk): _rig_slope_chk.set_pressed_no_signal(bool(rig_d.get("slope_align", false)))
	if is_instance_valid(_rig_world_gain): _rig_world_gain.set_value_no_signal(float(rig_d.get("world_gain", 1.0)))
	if is_instance_valid(_attach_summary_lbl):
		var atts: Dictionary = graph_cache.get("attachments", {})
		var aparts := []
		for aid in atts:
			aparts.append("%s->%s" % [str(aid), str(atts[aid].get("bone", ""))])
		_attach_summary_lbl.text = "Attachments: " + (", ".join(aparts) if not aparts.is_empty() else "(없음)")
	var sc_d: Dictionary = nd.get("script", {})
	for hk in _hook_edits:
		if is_instance_valid(_hook_edits[hk]):
			_hook_edits[hk].text = str(sc_d.get(hk, ""))

func option(box: OptionButton, label: String, id: String):
	box.add_item(label)
	box.set_item_metadata(box.item_count - 1, id)

func _make_state_graph_node(id: String, data: Dictionary, doc: Dictionary, show_group_badge: bool) -> GraphNode:
	var node := GraphNode.new()
	node.name = id
	node.title = ("★ " if id == doc.start else "") + str(data.name)
	var grp_str := str(data.get("group", ""))
	if show_group_badge and grp_str != "":
		node.title = "[%s] %s" % [grp_str, node.title]
	if data.has("physics") and data.physics.mode != "motion":
		node.title += " · " + str(data.physics.mode)
	var badges := []
	if data.has("blend"): badges.append("Blend:" + str(data.blend.mode))
	if data.has("selector"): badges.append("Sel:" + str(data.selector.var_id))
	if data.has("layer"): badges.append("Layer:" + str(data.layer.clip))
	if data.has("script") and not data.script.is_empty(): badges.append("GDScript")
	if data.get("playback", {}).get("mirror", false): badges.append("Mirror")
	node.position_offset = Vector2(data.x, data.y)
	node.custom_minimum_size.x = 184
	var clip_lbl: Label = control(node, Label.new())
	clip_lbl.text = id + "  ·  " + str(studio.builder.bindings.get(id, "미연결"))
	if not badges.is_empty():
		clip_lbl.text += "\n[" + " | ".join(badges) + "]"
	clip_lbl.add_theme_color_override("font_color", HatShortcuts.NODE_COLORS.clip)
	node.set_slot(0, true, 0, HatShortcuts.NODE_COLORS.blend, true, 0, HatShortcuts.NODE_COLORS.state_machine)
	return node

func _make_anystate_hub_node(node_id: String, title_txt: String, edge_rows: Array, pos: Vector2, accent: Color) -> GraphNode:
	var hub := GraphNode.new()
	hub.name = node_id
	hub.title = title_txt
	hub.position_offset = pos
	hub.custom_minimum_size = Vector2(204, 86)
	var sb_title := StyleBoxFlat.new()
	sb_title.bg_color = Color(accent.r * 0.24, accent.g * 0.24, accent.b * 0.24, 0.96)
	sb_title.border_color = accent
	sb_title.set_border_width_all(1)
	sb_title.set_corner_radius_all(4)
	sb_title.content_margin_left = 8
	sb_title.content_margin_right = 8
	sb_title.content_margin_top = 4
	sb_title.content_margin_bottom = 4
	hub.add_theme_stylebox_override("titlebar", sb_title)
	hub.add_theme_stylebox_override("titlebar_selected", sb_title)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 2)
	hub.add_child(body)
	var sum_lbl := Label.new()
	sum_lbl.text = "%d AnyState 전이" % edge_rows.size()
	sum_lbl.add_theme_font_size_override("font_size", 11)
	sum_lbl.add_theme_color_override("font_color", accent.lightened(0.25))
	body.add_child(sum_lbl)
	var preview_parts := []
	for ri in mini(4, edge_rows.size()):
		var er: Dictionary = edge_rows[ri]
		preview_parts.append("%s→%s" % [str(er.label), str(er.to)])
	var prev_lbl := Label.new()
	prev_lbl.text = "\n".join(preview_parts) + ("\n... +%d" % (edge_rows.size() - 4) if edge_rows.size() > 4 else "")
	prev_lbl.add_theme_font_size_override("font_size", 10)
	prev_lbl.add_theme_color_override("font_color", Color("#cde0f5"))
	body.add_child(prev_lbl)
	var live_lbl := Label.new()
	live_lbl.text = ""
	live_lbl.add_theme_font_size_override("font_size", 10)
	live_lbl.add_theme_color_override("font_color", Color("#fde578"))
	body.add_child(live_lbl)
	_any_live_labels[node_id] = live_lbl

	var tip_lines := [title_txt + " (%d transitions)" % edge_rows.size()]
	for er in edge_rows:
		tip_lines.append("  " + str(er.detail))
	hub.tooltip_text = "\n".join(tip_lines)
	hub.set_slot(0, false, 0, Color.TRANSPARENT, true, 0, accent)
	return hub

func _nudge_collapsed_rects(rects: Dictionary, card_sz: Vector2):
	var keys := rects.keys()
	keys.sort()
	var pad := Vector2(18.0, 20.0)
	for _it in 8:
		for i in keys.size():
			for j in range(i + 1, keys.size()):
				var ka: String = str(keys[i])
				var kb: String = str(keys[j])
				var ra := Rect2(rects[ka], card_sz + pad)
				var rb := Rect2(rects[kb], card_sz + pad)
				if ra.intersects(rb):
					var oy := minf(ra.end.y, rb.end.y) - maxf(ra.position.y, rb.position.y)
					var shift := maxf(16.0, oy * 0.55)
					if ra.position.y <= rb.position.y:
						rects[kb].y += shift
					else:
						rects[ka].y += shift

func _group_bbox_min(doc: Dictionary, members: Array) -> Vector2:
	var min_x := INF
	var min_y := INF
	for sid in members:
		if doc.nodes.has(sid):
			min_x = minf(min_x, float(doc.nodes[sid].x))
			min_y = minf(min_y, float(doc.nodes[sid].y))
	return Vector2(0.0 if min_x == INF else min_x, 0.0 if min_y == INF else min_y)

func _compute_top_group_bfs_positions(doc: Dictionary, top_groups: Array, groups_meta: Dictionary) -> Dictionary:
	var out := {}
	if top_groups.is_empty():
		return out
	var state_to_top := {}
	for tg in top_groups:
		for sid in groups_meta[tg].all:
			state_to_top[str(sid)] = str(tg)
	var adj := {}
	for tg in top_groups:
		adj[str(tg)] = []
	for eid in doc.edges:
		var e: Dictionary = doc.edges[eid]
		if e.get("disabled", false): continue
		var et := str(e.to)
		var tg_to := str(state_to_top.get(et, ""))
		if tg_to == "": continue
		var ef := str(e.from)
		if ef != "*":
			var tg_from := str(state_to_top.get(ef, ""))
			if tg_from != "" and tg_from != tg_to and tg_to not in adj[tg_from]:
				adj[tg_from].append(tg_to)
		else:
			var fgs = e.get("from_groups", [])
			if fgs is Array and fgs.size() == 1:
				var fg := str(fgs[0])
				for tg in top_groups:
					if Graph.group_matches(fg, str(tg)) and str(tg) != tg_to and tg_to not in adj[str(tg)]:
						adj[str(tg)].append(tg_to)
	var start_tg := str(state_to_top.get(str(doc.start), str(top_groups[0])))
	var depth := {start_tg: 0}
	var queue := [start_tg]
	while not queue.is_empty():
		var cur := str(queue.pop_front())
		var d := int(depth[cur])
		for nxt in adj.get(cur, []):
			if not depth.has(nxt):
				depth[nxt] = d + 1
				queue.append(nxt)
	var max_d := 0
	for k in depth:
		max_d = maxi(max_d, int(depth[k]))
	for tg in top_groups:
		if not depth.has(str(tg)):
			max_d += 1
			depth[str(tg)] = max_d
	var cols := {}
	for tg in top_groups:
		var d := int(depth[str(tg)])
		if not cols.has(d): cols[d] = []
		cols[d].append(str(tg))
	var ckeys := cols.keys()
	ckeys.sort()
	for ci in ckeys.size():
		var lst: Array = cols[ckeys[ci]]
		for ri in lst.size():
			out[str(lst[ri])] = Vector2(80.0 + float(ci) * 320.0, 60.0 + float(ri) * 235.0)
	return out

func _build_group_node_recursive(
	gpath: String,
	parent_frame_name: String,
	sibling_pos_map: Dictionary,
	doc: Dictionary,
	groups_meta: Dictionary,
	group_any_rows: Dictionary,
	vis_of_state: Dictionary,
	vis_of_group: Dictionary,
	attach_pairs: Array
):
	var meta: Dictionary = groups_meta[gpath]
	var short_nm := gpath.get_slice("/", gpath.get_slice_count("/") - 1)
	var accent := group_accent_color(gpath)
	var is_col := bool(collapsed_groups.get(gpath, false))
	if is_col:
		var nid := _encode_group_node_id(SUBSM_PREFIX, gpath)
		var card := GraphNode.new()
		card.name = nid
		card.title = "▸ [Sub-SM] %s (%d)" % [short_nm, meta.all.size()]
		card.custom_minimum_size = Vector2(252, 180)
		card.position_offset = _collapsed_group_pos.get(gpath, sibling_pos_map.get(gpath, _group_bbox_min(doc, meta.all)))
		var sb_t := StyleBoxFlat.new()
		sb_t.bg_color = Color(accent.r * 0.28, accent.g * 0.28, accent.b * 0.28, 0.96)
		sb_t.border_color = accent
		sb_t.set_border_width_all(1)
		sb_t.set_corner_radius_all(4)
		sb_t.content_margin_left = 8
		sb_t.content_margin_right = 6
		sb_t.content_margin_top = 3
		sb_t.content_margin_bottom = 3
		card.add_theme_stylebox_override("titlebar", sb_t)
		card.add_theme_stylebox_override("titlebar_selected", sb_t)
		if card.has_method("get_titlebar_hbox"):
			var th: HBoxContainer = card.get_titlebar_hbox()
			var btn_exp := Button.new()
			btn_exp.text = "▾"
			btn_exp.tooltip_text = "이 Nested StateMachine 펼치기"
			btn_exp.flat = true
			btn_exp.pressed.connect(func(): set_group_collapsed(gpath, false))
			th.add_child(btn_exp)
			var btn_drill := Button.new()
			btn_drill.text = "↗"
			btn_drill.tooltip_text = "이 Sub-SM 내부로 드릴다운"
			btn_drill.flat = true
			btn_drill.pressed.connect(func(): set_sub_sm(gpath))
			th.add_child(btn_drill)
		var mm := SubSMMinimapControl.new()
		var desc_sgs := []
		for gp2 in groups_meta:
			if str(gp2) != gpath and Graph.group_matches(str(gp2), gpath):
				desc_sgs.append(str(gp2))
		mm.configure(self, gpath, doc, meta.all, desc_sgs, accent)
		mm.mini_state_clicked.connect(func(msid: String, do_raise: bool):
			if do_raise:
				raise_event_for_state(msid)
			focus_state(msid, false))
		mm.expand_requested.connect(func(gp_exp: String): set_group_collapsed(gp_exp, false))
		card.add_child(mm)
		card.set_slot(0, true, 0, accent, true, 0, accent)
		canvas.add_child(card)
		_minimap_controls.append(mm)
		_node_to_group[nid] = gpath
		_group_to_subsm_node[gpath] = nid
		for m_sid in meta.all:
			vis_of_state[str(m_sid)] = nid
		vis_of_group[gpath] = nid
		for sg_d in desc_sgs:
			vis_of_group[str(sg_d)] = nid
		if parent_frame_name != "":
			attach_pairs.append([nid, parent_frame_name])
		return

	# Expanded group -> colored autoshrink GraphFrame
	var fid := _encode_group_node_id(FRAME_PREFIX, gpath)
	var frame := GraphFrame.new()
	frame.name = fid
	frame.title = "▾ [Sub-SM] %s (%d)" % [short_nm, meta.all.size()]
	frame.autoshrink_enabled = true
	frame.autoshrink_margin = 34
	frame.tint_color_enabled = true
	frame.tint_color = Color(accent.r, accent.g, accent.b, 0.13)
	if frame.has_method("get_titlebar_hbox"):
		var fth: HBoxContainer = frame.get_titlebar_hbox()
		var fb_col := Button.new()
		fb_col.text = "▸"
		fb_col.tooltip_text = "이 Nested StateMachine 접기"
		fb_col.flat = true
		fb_col.pressed.connect(func(): set_group_collapsed(gpath, true))
		fth.add_child(fb_col)
		var fb_drill := Button.new()
		fb_drill.text = "↗"
		fb_drill.tooltip_text = "이 Sub-SM만 집중 보기"
		fb_drill.flat = true
		fb_drill.pressed.connect(func(): set_sub_sm(gpath))
		fth.add_child(fb_drill)
	canvas.add_child(frame)
	_frame_to_group[fid] = gpath
	_group_to_frame_node[gpath] = fid
	if parent_frame_name != "":
		attach_pairs.append([fid, parent_frame_name])

	for d_sid in meta.direct:
		var sid := str(d_sid)
		var snode := _make_state_graph_node(sid, doc.nodes[sid], doc, false)
		canvas.add_child(snode)
		vis_of_state[sid] = sid
		attach_pairs.append([sid, fid])

	# Precompute collapsed child card positions with overlap nudge
	var child_pos := {}
	for cg in meta.children:
		var cgs := str(cg)
		if bool(collapsed_groups.get(cgs, false)):
			child_pos[cgs] = _collapsed_group_pos.get(cgs, _group_bbox_min(doc, groups_meta[cgs].all))
	_nudge_collapsed_rects(child_pos, Vector2(256, 198))
	for cg in meta.children:
		_build_group_node_recursive(str(cg), fid, child_pos, doc, groups_meta, group_any_rows, vis_of_state, vis_of_group, attach_pairs)

	# Optional per-group AnyState hub inside expanded frame
	if group_any_rows.has(gpath):
		var g_min := _group_bbox_min(doc, meta.all)
		var aid := _encode_group_node_id(ANY_GRP_PREFIX, gpath)
		var ahub := _make_anystate_hub_node(aid, "✦ AnyState (%s)" % short_nm, group_any_rows[gpath], g_min + Vector2(-235.0, 0.0), Color("#4be8d8"))
		canvas.add_child(ahub)
		_any_node_to_group[aid] = gpath
		_group_to_any_node[gpath] = aid
		attach_pairs.append([aid, fid])

func sync_graph(force: bool = false):
	var actor = studio.builder.actor if is_instance_valid(studio) else null
	if not actor:
		graph_cache = {}
		canvas.clear_connections()
		for child in canvas.get_children():
			if child is GraphElement:
				canvas.remove_child(child)
				child.queue_free()
		_minimap_controls.clear()
		_node_to_group.clear()
		_frame_to_group.clear()
		_group_to_subsm_node.clear()
		_group_to_frame_node.clear()
		_any_node_to_group.clear()
		_group_to_any_node.clear()
		_any_live_labels.clear()
		if is_instance_valid(flow_canvas):
			flow_canvas.rebuild_layout()
		report.text = "캐릭터를 배치하면 상태머신 Graph View(G) / Flow View(F)가 표시됩니다."
		if not docked and is_instance_valid(studio) and studio.original.is_empty():
			hide()
		return
	if current_actor != actor:
		current_actor = actor
		freeze.button_pressed = false
		graph_cache = {}
		reset_nested_sm_ui_state()
	actor.trace_enabled = true
	var doc: Dictionary = actor.graph
	if is_instance_valid(studio) and studio.has_method("is_pie_attached") and studio.is_pie_attached():
		var pg = studio.live_client.instance_detail.get("graph", {})
		if pg is Dictionary and pg.has("nodes") and not pg.nodes.is_empty():
			doc = pg
	if not force and graph_cache == doc and binding_cache == studio.builder.bindings:
		return
	binding_cache = studio.builder.bindings.duplicate()
	graph_cache = doc.duplicate(true)
	var prev_active := active
	var prev_winner := active_winner
	active = ""
	active_winner = ""
	canvas.clear_connections()
	for child in canvas.get_children():
		if child is GraphElement:
			canvas.remove_child(child)
			child.queue_free()
	_minimap_controls.clear()
	_node_to_group.clear()
	_frame_to_group.clear()
	_group_to_subsm_node.clear()
	_group_to_frame_node.clear()
	_any_node_to_group.clear()
	_group_to_any_node.clear()
	_any_live_labels.clear()

	var old := selected(edges)
	for box in [edges, source, target, condition]:
		box.clear()
	for key in Graph.CONDITIONS:
		option(condition, key, key)
	for action in actor.keymap():
		for kind in [["pressed", "누름"], ["held", "유지"], ["released", "뗌"]]:
			option(condition, Graph.ACTIONS[action] + " · " + kind[1], kind[0] + ":" + action)
	if actor.has_method("motion_sensors"):
		for key in actor.motion_sensors():
			option(condition, key, "sensor:" + key)
	for key in doc.get("variables", {}):
		var vspec: Dictionary = doc.variables[key]
		option(condition, vspec.name + " · " + key, "flag:" + key)
		for op_key in Graph.VAR_OPS:
			option(condition, "%s (%s) · %s" % [vspec.name, op_key.trim_prefix("var_"), key], op_key + ":" + key)
	option(edges, "새 전이", "")
	option(source, "모든 상태 (*)", "*")
	for id in doc.nodes:
		var data = doc.nodes[id]
		for box in [source, target]:
			option(box, data.name + " · " + id, id)

	var hier := _collect_group_hierarchy(doc, current_sub_sm)
	var groups_meta: Dictionary = hier.groups
	var top_groups: Array = hier.top_groups
	var root_states: Array = hier.root_states

	# One-time auto-collapse default for large multi-group graphs
	if _auto_collapsed_init_key == "":
		_auto_collapsed_init_key = str(doc.get("start", "")) + ":" + str(doc.nodes.size())
		var root_hier := _collect_group_hierarchy(doc, "")
		if doc.nodes.size() > 12 and root_hier.top_groups.size() >= 2:
			for gp in root_hier.groups:
				collapsed_groups[str(gp)] = true

	var all_top_collapsed: bool = not top_groups.is_empty() and root_states.is_empty()
	for tg in top_groups:
		if not bool(collapsed_groups.get(str(tg), false)):
			all_top_collapsed = false
			break
	var top_bfs_pos := _compute_top_group_bfs_positions(doc, top_groups, groups_meta) if all_top_collapsed else {}

	# Collect scoped single-group AnyState transitions vs root AnyState transitions
	var root_any_rows := []
	var group_any_rows := {}
	for eid in doc.edges:
		var e: Dictionary = doc.edges[eid]
		if str(e.get("from", "")) != "*":
			continue
		var erow := {
			"id": str(eid),
			"to": str(e.to),
			"label": str(e.get("event_name", e.when)),
			"detail": _format_edge_line(str(eid), e, "ANY"),
			"edge": e,
		}
		var fgs = e.get("from_groups", [])
		if fgs is Array and fgs.size() == 1:
			var fg := str(fgs[0])
			if groups_meta.has(fg) and not bool(collapsed_groups.get(fg, false)):
				if not group_any_rows.has(fg):
					group_any_rows[fg] = []
				group_any_rows[fg].append(erow)
				continue
		root_any_rows.append(erow)

	var vis_of_state := {} # state_id -> visible GraphNode name
	var vis_of_group := {} # group_path -> visible GraphNode name (if collapsed)
	var attach_pairs := [] # [child_name, frame_name]

	# Direct ungrouped states in current scope
	for r_sid in root_states:
		var sid := str(r_sid)
		var snode := _make_state_graph_node(sid, doc.nodes[sid], doc, false)
		canvas.add_child(snode)
		vis_of_state[sid] = sid

	# Top-level group positions
	var top_pos := {}
	if all_top_collapsed:
		top_pos = top_bfs_pos
	else:
		for tg in top_groups:
			var tgs := str(tg)
			if bool(collapsed_groups.get(tgs, false)):
				top_pos[tgs] = _collapsed_group_pos.get(tgs, _group_bbox_min(doc, groups_meta[tgs].all))
		_nudge_collapsed_rects(top_pos, Vector2(252, 180))

	for tg in top_groups:
		_build_group_node_recursive(str(tg), "", top_pos, doc, groups_meta, group_any_rows, vis_of_state, vis_of_group, attach_pairs)

	for pair in attach_pairs:
		if canvas.has_node(NodePath(pair[0])) and canvas.has_node(NodePath(pair[1])):
			canvas.attach_graph_element_to_frame(pair[0], pair[1])

	# Push any collapsed top-level Sub-SM card clear of expanded sibling GraphFrames
	if not all_top_collapsed:
		var frame_boxes: Array[Rect2] = []
		var child_of_frame := {}
		for pair in attach_pairs:
			var fn := str(pair[1])
			if not child_of_frame.has(fn):
				child_of_frame[fn] = []
			child_of_frame[fn].append(str(pair[0]))
		for tg in top_groups:
			var tgs := str(tg)
			if not bool(collapsed_groups.get(tgs, false)) and _group_to_frame_node.has(tgs):
				var top_fid := str(_group_to_frame_node[tgs])
				var f_first := true
				var f_rect := Rect2()
				for cn_s in child_of_frame.get(top_fid, []):
					if canvas.has_node(NodePath(cn_s)):
						var cn := canvas.get_node(NodePath(cn_s)) as GraphElement
						if cn is GraphNode:
							var c_sz := Vector2(258, 198) if cn_s.begins_with(SUBSM_PREFIX) else Vector2(204, 110)
							var cr := Rect2(cn.position_offset, c_sz)
							f_rect = cr if f_first else f_rect.merge(cr)
							f_first = false
				if not f_first:
					frame_boxes.append(f_rect.grow_individual(42.0, 56.0, 42.0, 44.0))
		for _push_it in 6:
			for tg in top_groups:
				var tgs := str(tg)
				if bool(collapsed_groups.get(tgs, false)) and _group_to_subsm_node.has(tgs):
					var sn_id := str(_group_to_subsm_node[tgs])
					var sn := canvas.get_node_or_null(NodePath(sn_id)) as GraphNode
					if sn == null:
						continue
					var sr := Rect2(sn.position_offset, Vector2(258, 198))
					for fb in frame_boxes:
						if sr.intersects(fb):
							sn.position_offset.y = fb.end.y + 24.0
							sr.position.y = sn.position_offset.y

	# Global / multi-group AnyState Hub
	if not doc.nodes.is_empty():
		var any_pos := _any_state_custom_pos
		if any_pos == Vector2.INF:
			var min_px := INF
			var min_py := INF
			var max_py := -INF
			for ch in canvas.get_children():
				if ch is GraphNode:
					min_px = minf(min_px, ch.position_offset.x)
					min_py = minf(min_py, ch.position_offset.y)
					max_py = maxf(max_py, ch.position_offset.y + 160.0)
			if min_px == INF:
				any_pos = Vector2(-240.0, 120.0)
			else:
				any_pos = Vector2(min_px - 260.0, (min_py + max_py) * 0.5 - 60.0)
		var hub_title := "✦ Any State (*)" if current_sub_sm == "" else ("✦ Any State (%s)" % current_sub_sm)
		var root_hub := _make_anystate_hub_node(ANY_STATE_NODE, hub_title, root_any_rows, any_pos, Color("#4be8d8"))
		canvas.add_child(root_hub)

	# Connect deduplicated wires
	var wired := {}
	var add_wire := func(src_n: String, dst_n: String):
		if src_n == "" or dst_n == "" or src_n == dst_n:
			return
		var wk := src_n + ">" + dst_n
		if wired.has(wk):
			return
		wired[wk] = true
		if canvas.has_node(NodePath(src_n)) and canvas.has_node(NodePath(dst_n)) and not canvas.is_node_connected(src_n, 0, dst_n, 0):
			canvas.connect_node(src_n, 0, dst_n, 0)

	for id in doc.edges:
		var e: Dictionary = doc.edges[id]
		var fgs = e.get("from_groups", [])
		var tag := (" · *[" + ",".join(fgs) + "]") if (e.from == "*" and fgs is Array and not fgs.is_empty()) else ""
		option(edges, "%s  %s → %s  ·  %s  %s%s" % [id, e.from, e.to, e.when, e.get("key", ""), tag], id)
		var et := str(e.to)
		var dst_vis := str(vis_of_state.get(et, ""))
		if dst_vis == "":
			continue
		if e.from != "*":
			var src_vis := str(vis_of_state.get(str(e.from), ""))
			if src_vis != "" and src_vis != dst_vis:
				add_wire.call(src_vis, dst_vis)
		elif show_anystate_wires:
			if fgs is Array and fgs.size() == 1:
				var fg := str(fgs[0])
				if vis_of_group.has(fg):
					add_wire.call(str(vis_of_group[fg]), dst_vis)
				elif _group_to_any_node.has(fg):
					add_wire.call(str(_group_to_any_node[fg]), dst_vis)
				else:
					add_wire.call(ANY_STATE_NODE, dst_vis)
			else:
				add_wire.call(ANY_STATE_NODE, dst_vis)

	_rebuild_breadcrumbs(doc)
	_refresh_state_edges_list()
	choose(edges, old)
	read_edge(edges.selected)
	if not doc.nodes.has(state_id):
		state_id = doc.start
	if state_id and doc.nodes.has(state_id):
		state_name.text = doc.nodes[state_id].name
		if "state_notes" in studio:
			state_note.text = str(studio.state_notes.get(state_id, ""))
	var missing := Graph.unreachable(doc)
	var col_cnt := 0
	for gp in groups_meta:
		if bool(collapsed_groups.get(str(gp), false)):
			col_cnt += 1
	var any_cnt := 0
	for e in doc.edges.values():
		if str(e.get("from", "")) == "*":
			any_cnt += 1
	report.text = "rev.%d  ·  상태 %d  ·  전이 %d (Any %d)  ·  접힘 %d/%d  ·  " % [doc.revision, doc.nodes.size(), doc.edges.size(), any_cnt, col_cnt, groups_meta.size()]
	report.text += "도달 불가 " + ", ".join(missing) if missing else "⊟/⊞ 접기·펼치기 · 미니맵 더블클릭: 펼치기 · 툴팁: 전체 이름/세부정보 · Shift+LMB: 이벤트 발화"
	if is_instance_valid(flow_canvas):
		flow_canvas.rebuild_layout()
	_sync_scratchpad_tabs()
	if prev_active != "":
		set_active_state_display(prev_active, prev_winner)

func resume():
	if is_instance_valid(current_actor) and current_actor.paused:
		current_actor.paused = false
		stop_on.button_pressed = false
		current_actor.tree.active = current_actor.running

func _process(_delta):
	if not is_active_view() or not is_instance_valid(current_actor):
		return
	record.text = "녹화 종료 · %d" % take.frames.size() if take.recording else "틱 녹화"
	pause.disabled = not current_actor.paused
	# If Movie mode is active in HAT timeline, let timeline drive active highlight
	if is_instance_valid(studio) and "hat_timeline" in studio and is_instance_valid(studio.hat_timeline) and studio.hat_timeline.is_movie_loaded():
		return
	var raw: Array = current_actor.last_result
	if freeze.button_pressed and frames:
		raw = frames[int(timeline.value)]
	if raw.is_empty():
		return
	var f: Dictionary = current_actor.inspect_frame(raw)
	set_active_state_display(f.state, f.winner)
	var lines := ["틱 %d  ·  %s  ·  수정 %d" % [f.tick, f.state, f.revision]]
	for c in f.conditions:
		var result := "선택" if c.id == f.winner else ("후순위" if c.passed else "실패")
		var c_line := "%s  %s  ·  우선순위 %d\n%s = %s / %s" % [result, c.id, c.priority, c.condition, str(c.actual) if c.actual != null else "미관측", str(c.expected)]
		if c.has("guard") and str(c.guard) != "":
			c_line += "\n  guard: %s (%s)" % [str(c.guard), "통과" if bool(c.get("guard_ok", false)) else "실패"]
		lines.append(c_line)
	if f.event:
		lines.append("이벤트 · " + f.event)
	if f.fallback:
		lines.append("삭제된 상태 " + f.fallback + " · 시작 상태 복귀")
	if f.source:
		lines.append("입력 · " + f.source)
	lines.append("이동  %.3f m" % f.travel)
	for bone in f.contacts:
		var sample = f.contacts[bone]
		lines.append("%s %s · 관통 %.1f / %.1f mm" % [bone, "접지" if sample.touch else "공중", sample.raw_depth * 1000, sample.penetration * 1000])
	for key in f.weights:
		lines.append("%s  %.2f" % [key, f.weights[key]])
	trace.text = "\n".join(lines)
