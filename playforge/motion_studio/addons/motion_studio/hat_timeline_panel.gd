@tool
extends VBoxContainer

# Havok Animation Tool (HAT) 2015.1 Unified Playback Control & Clip Flow Timeline
# Direct parity with hkPlaybackControl.cs, hkVdbPlaybackHandler.cs, hkTimeline.xaml(.cs),
# hkTimelineCanvas.cs, and hkPanZoomCanvas.cs.
#
# - Playback States: Disabled / SimulationReady / SimulationPlaying / SimulationPaused /
#                    Recording / MoviePlaying / MoviePaused / RemoteConnection
# - Shortcuts: Space (Simulate/Pause or Movie Play/Pause), Ctrl+Space (Simulate from Root),
#              Shift+Space (Record -> Stop & Load Movie -> Unload Movie),
#              [ / ] (Prev/Next Frame), Ctrl+[ / Ctrl+] (First/Last Frame)
# - Timeline Canvas:
#     * Top pinned 'User Raised Events' track (#B0BAC4)
#     * Exact HAT node-type color bars:
#       Clip #AECAE9 | Blend/Layer #5FABE5 | StateMachine #C0EDC2 |
#       Modifier #EEC18F | Transition #F0F0F0 | BehaviorRef #4BD7AF | Generator/Script #F0F078
#     * Yellow Current Frame Cursor (#FDE578 / dragging #FDE500)
#     * 9 HAT node-type filter checkboxes + Track Vertical Extents + Zoom Extents
#     * Mouse: LMB scrub, MMB pan X/Y, RMB zoom X/Y, Wheel zoom X, hover tooltip

const HatShortcuts = preload("hat_shortcuts.gd")
const TakeClass = preload("take.gd")
const TakeV4Class = preload("res://addons/motion_studio/runtime/motion_take_data.gd")
const CodecClass = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")

enum PlaybackState {
	DISABLED,
	SIMULATION_READY,
	SIMULATION_PLAYING,
	SIMULATION_PAUSED,
	RECORDING,
	MOVIE_PLAYING,
	MOVIE_PAUSED,
	REMOTE_CONNECTION,
}

const STATE_LABELS := {
	PlaybackState.DISABLED: ["Disabled", Color("66788e")],
	PlaybackState.SIMULATION_READY: ["Ready", Color("4bd7af")],
	PlaybackState.SIMULATION_PLAYING: ["Simulating", Color("3dd68c")],
	PlaybackState.SIMULATION_PAUSED: ["Paused", Color("e8b948")],
	PlaybackState.RECORDING: ["● Recording", Color("ff5c6c")],
	PlaybackState.MOVIE_PLAYING: ["Movie Playing", Color("5fabe5")],
	PlaybackState.MOVIE_PAUSED: ["Movie Paused", Color("fde578")],
	PlaybackState.REMOTE_CONNECTION: ["Remote VDB", Color("4bd7af")],
}

const FILTER_DEFS := [
	["script", "Script", "#F0F078"],
	["clip", "Clip", "#AECAE9"],
	["blend", "Blend / Layer", "#5FABE5"],
	["transition", "Transition", "#F0F0F0"],
	["state_machine", "State Machine", "#C0EDC2"],
	["generator", "Generator", "#F0F078"],
	["modifier", "Modifier", "#EEC18F"],
	["modifier_generator", "Modifier Gen", "#EEC18F"],
	["behavior_ref", "Behavior Ref", "#4BD7AF"],
]

const SPEED_PRESETS := [0.1, 0.25, 0.5, 1.0, 1.5, 2.0]

class TimelineCanvas extends Control:
	const LEFT_GUTTER := 92.0
	var panel
	var pixels_per_frame: float = 12.0
	var row_height: float = 22.0
	var scroll_frame: float = 0.0
	var scroll_y: float = 0.0
	var ruler_height: float = 22.0
	var event_track_height: float = 24.0
	var dragging_cursor: bool = false
	var panning: bool = false
	var zooming: bool = false
	var drag_anchor: Vector2 = Vector2.ZERO
	var drag_start_scroll_frame: float = 0.0
	var drag_start_scroll_y: float = 0.0
	var drag_start_ppf: float = 12.0
	var drag_start_rh: float = 22.0
	var zoom_anchor_frame: float = 0.0
	var hover_item: Dictionary = {}
	var selected_bar_key: String = ""

	signal frame_scrubbed(frame_idx: int)
	signal node_bar_clicked(bar: Dictionary)
	signal node_bar_double_clicked(bar: Dictionary)

	func _ready():
		clip_contents = true
		focus_mode = FOCUS_CLICK
		mouse_filter = MOUSE_FILTER_STOP
		custom_minimum_size = Vector2(320, 130)

	func frame_to_x(frame_val: float) -> float:
		return (frame_val - scroll_frame) * pixels_per_frame + LEFT_GUTTER

	func x_to_frame(x: float) -> float:
		return scroll_frame + (x - LEFT_GUTTER) / maxf(0.5, pixels_per_frame)

	func zoom_extents(total_frames: int):
		var span := maxf(10.0, float(total_frames + 2))
		var avail := maxf(80.0, size.x - LEFT_GUTTER - 12.0)
		pixels_per_frame = clampf(avail / span, 1.5, 64.0)
		scroll_frame = 0.0
		scroll_y = 0.0
		queue_redraw()

	func track_vertical_extents(row_count: int):
		var body_h := maxf(40.0, size.y - ruler_height - event_track_height - 8.0)
		if row_count > 0:
			row_height = clampf(body_h / float(row_count) - 2.0, 14.0, 32.0)
		scroll_y = 0.0
		queue_redraw()

	func _visible_rows() -> Array:
		if not is_instance_valid(panel):
			return []
		return panel.get_filtered_rows()

	func _hit_test(pos: Vector2) -> Dictionary:
		if not is_instance_valid(panel):
			return {}
		var ev_top := ruler_height
		var ev_bottom := ruler_height + event_track_height
		if pos.y >= ev_top and pos.y <= ev_bottom:
			for ev in panel.user_events:
				var ex := frame_to_x(float(ev.frame))
				if absf(pos.x - ex) <= 8.0:
					return {"kind": "event", "data": ev}
			return {}
		var rows := _visible_rows()
		var base_y := ev_bottom + 4.0 - scroll_y
		for r_idx in rows.size():
			var ry := base_y + r_idx * (row_height + 2.0)
			if pos.y >= ry and pos.y <= ry + row_height:
				var row_entry: Dictionary = rows[r_idx]
				for seg in row_entry.segments:
					var x0 := frame_to_x(float(seg.start))
					var x1 := maxf(x0 + 6.0, frame_to_x(float(seg.end + 1)))
					if pos.x >= x0 and pos.x <= x1:
						return {"kind": "bar", "data": seg, "row": row_entry}
		return {}

	func _get_tooltip(at_position: Vector2) -> String:
		var hit := _hit_test(at_position)
		if hit.is_empty():
			return ""
		if hit.kind == "event":
			var ev: Dictionary = hit.data
			return "Event: %s\nFrame: %d" % [ev.name, ev.frame]
		var seg: Dictionary = hit.data
		var dur := maxi(1, int(seg.end) - int(seg.start) + 1)
		return "%s\nType: %s\nStart: %d  |  End: %d  |  Duration: %d frames" % [
			seg.name, seg.type_label, seg.start, seg.end, dur
		]

	func _gui_input(event: InputEvent):
		if not is_instance_valid(panel):
			return
		if event is InputEventMouseButton:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
				var anchor := x_to_frame(event.position.x)
				pixels_per_frame = clampf(pixels_per_frame * 1.18, 1.5, 80.0)
				scroll_frame = maxf(0.0, anchor - (event.position.x - LEFT_GUTTER) / pixels_per_frame)
				queue_redraw()
				accept_event()
				return
			if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
				var anchor := x_to_frame(event.position.x)
				pixels_per_frame = clampf(pixels_per_frame / 1.18, 1.5, 80.0)
				scroll_frame = maxf(0.0, anchor - (event.position.x - LEFT_GUTTER) / pixels_per_frame)
				queue_redraw()
				accept_event()
				return
			if event.button_index == MOUSE_BUTTON_LEFT:
				if event.pressed:
					grab_focus()
					var hit := _hit_test(event.position)
					if hit.get("kind") == "bar":
						selected_bar_key = str(hit.data.get("key", ""))
						node_bar_clicked.emit(hit.data)
						if event.double_click:
							node_bar_double_clicked.emit(hit.data)
					dragging_cursor = true
					_scrub_from_x(event.position.x)
					queue_redraw()
					accept_event()
				else:
					dragging_cursor = false
					queue_redraw()
				return
			if event.button_index == MOUSE_BUTTON_MIDDLE:
				if event.pressed:
					panning = true
					drag_anchor = event.position
					drag_start_scroll_frame = scroll_frame
					drag_start_scroll_y = scroll_y
					accept_event()
				else:
					panning = false
				return
			if event.button_index == MOUSE_BUTTON_RIGHT:
				if event.pressed:
					zooming = true
					drag_anchor = event.position
					drag_start_ppf = pixels_per_frame
					drag_start_rh = row_height
					zoom_anchor_frame = x_to_frame(event.position.x)
					accept_event()
				else:
					zooming = false
				return
		elif event is InputEventMouseMotion:
			if dragging_cursor:
				_scrub_from_x(event.position.x)
				accept_event()
				return
			if panning:
				var delta: Vector2 = event.position - drag_anchor
				scroll_frame = maxf(0.0, drag_start_scroll_frame - delta.x / maxf(0.5, pixels_per_frame))
				scroll_y = maxf(0.0, drag_start_scroll_y - delta.y)
				queue_redraw()
				accept_event()
				return
			if zooming:
				var delta: Vector2 = event.position - drag_anchor
				pixels_per_frame = clampf(drag_start_ppf * exp(delta.x * 0.008), 1.5, 80.0)
				row_height = clampf(drag_start_rh * exp(-delta.y * 0.005), 14.0, 42.0)
				scroll_frame = maxf(0.0, zoom_anchor_frame - (drag_anchor.x - LEFT_GUTTER) / pixels_per_frame)
				queue_redraw()
				accept_event()
				return
			hover_item = _hit_test(event.position)
			queue_redraw()

	func _scrub_from_x(x: float):
		var max_f := maxi(0, panel.get_total_frames() - 1)
		var f := clampi(int(round(x_to_frame(x))), 0, max_f)
		frame_scrubbed.emit(f)

	func _draw():
		var font := ThemeDB.fallback_font
		var w := size.x
		var h := size.y
		draw_rect(Rect2(Vector2.ZERO, size), Color("111b29"))

		# Adaptive major/minor grid step (exact hkPanZoomCanvas logic)
		var step := 1
		for candidate in [1, 2, 5, 10, 20, 50, 100, 200]:
			if float(candidate) * pixels_per_frame >= 44.0:
				step = candidate
				break
		var first_frame := maxi(0, int(floor(x_to_frame(LEFT_GUTTER))))
		var last_frame := int(ceil(x_to_frame(w))) + 1
		var aligned_start := (first_frame / step) * step

		# Ruler background
		draw_rect(Rect2(0, 0, w, ruler_height), Color("182538"))
		draw_line(Vector2(0, ruler_height), Vector2(w, ruler_height), Color("2f4662"), 1.0)
		draw_string(font, Vector2(8.0, 15.0), "Frame", HORIZONTAL_ALIGNMENT_LEFT, LEFT_GUTTER - 10.0, 11, Color("8da5be"))

		# Vertical frame gridlines + ruler ticks
		for f in range(aligned_start, last_frame + step, step):
			var gx := frame_to_x(float(f))
			if gx < LEFT_GUTTER - 4.0 or gx > w + 20.0:
				continue
			draw_line(Vector2(gx, ruler_height), Vector2(gx, h), Color(0.24, 0.34, 0.46, 0.38), 1.0)
			draw_line(Vector2(gx, ruler_height - 7.0), Vector2(gx, ruler_height), Color("7b96b4"), 1.0)
			draw_string(font, Vector2(gx + 3.0, 15.0), str(f), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("b8cde2"))

		# Top pinned 'User Raised Events' track (#B0BAC4 HAT accent band) + fixed left label gutter
		var ev_top := ruler_height
		draw_rect(Rect2(0, ev_top, w, event_track_height), Color(0.690, 0.729, 0.769, 0.24))
		draw_line(Vector2(0, ev_top + event_track_height), Vector2(w, ev_top + event_track_height), Color("536982"), 1.0)
		draw_rect(Rect2(0, ev_top, LEFT_GUTTER - 4.0, event_track_height), Color("1d2b3c"))
		draw_line(Vector2(LEFT_GUTTER - 4.0, ev_top), Vector2(LEFT_GUTTER - 4.0, h), Color("334a66"), 1.0)
		draw_string(font, Vector2(6.0, ev_top + 16.0), "Raised Events", HORIZONTAL_ALIGNMENT_LEFT, LEFT_GUTTER - 12.0, 10, Color("dce7f2"))

		if is_instance_valid(panel):
			var last_ev_label_x := -1000.0
			for ev in panel.user_events:
				var ex := frame_to_x(float(ev.frame))
				if ex < LEFT_GUTTER - 4.0 or ex > w + 80.0:
					continue
				var cy := ev_top + event_track_height * 0.5
				var pts := PackedVector2Array([
					Vector2(ex, cy - 6.0), Vector2(ex + 6.0, cy),
					Vector2(ex, cy + 6.0), Vector2(ex - 6.0, cy),
				])
				draw_colored_polygon(pts, Color("ff9f43"))
				draw_polyline(pts, Color("101824"), 1.2, true)
				if ex - last_ev_label_x >= 72.0:
					draw_string(font, Vector2(ex + 9.0, cy + 4.0), str(ev.name), HORIZONTAL_ALIGNMENT_LEFT, 82.0, 11, Color("ffe2b8"))
					last_ev_label_x = ex

			# Node-flow horizontal bars (exact HAT hex palette)
			var rows := _visible_rows()
			var base_y := ev_top + event_track_height + 4.0 - scroll_y
			for r_idx in rows.size():
				var ry := base_y + r_idx * (row_height + 2.0)
				if ry + row_height < ev_top + event_track_height or ry > h:
					continue
				var row_entry: Dictionary = rows[r_idx]
				var row_bg := Color(0.11, 0.16, 0.24, 0.65) if r_idx % 2 == 0 else Color(0.09, 0.14, 0.21, 0.45)
				draw_rect(Rect2(LEFT_GUTTER - 4.0, ry, w - (LEFT_GUTTER - 4.0), row_height), row_bg)
				var row_tag_col: Color = HatShortcuts.NODE_COLORS.get(row_entry.type, Color("#AECAE9"))
				draw_rect(Rect2(4.0, ry + 3.0, 4.0, row_height - 6.0), row_tag_col)
				draw_string(font, Vector2(12.0, ry + row_height * 0.5 + 4.0), str(row_entry.type).capitalize(), HORIZONTAL_ALIGNMENT_LEFT, LEFT_GUTTER - 20.0, 10, Color("9cb4cc"))
				for seg in row_entry.segments:
					var x0 := maxf(LEFT_GUTTER, frame_to_x(float(seg.start)))
					var x1 := maxf(x0 + 6.0, frame_to_x(float(seg.end + 1)))
					if x1 < LEFT_GUTTER or x0 > w:
						continue
					var bar_col: Color = HatShortcuts.NODE_COLORS.get(seg.type, Color("#AECAE9"))
					var rect := Rect2(x0, ry + 1.0, x1 - x0, row_height - 2.0)
					draw_rect(rect, bar_col)
					var border_col := Color("122030")
					var border_w := 1.0
					if str(seg.get("key", "")) == selected_bar_key and selected_bar_key != "":
						border_col = Color("fde500")
						border_w = 2.0
					elif hover_item.get("kind") == "bar" and hover_item.data == seg:
						border_col = Color.WHITE
						border_w = 1.6
					draw_rect(rect, border_col, false, border_w)
					var avail_w := rect.size.x - 8.0
					if avail_w > 18.0:
						var label_txt := str(seg.name)
						draw_string(font, Vector2(rect.position.x + 5.0, ry + row_height * 0.5 + 4.0), label_txt, HORIZONTAL_ALIGNMENT_LEFT, avail_w, 11, Color("0d1622"))

			# Empty hint
			if rows.is_empty():
				draw_string(font, Vector2(LEFT_GUTTER + 8.0, ev_top + event_track_height + 34.0),
					"Space: 시뮬레이션 시작   |   Shift+Space: 녹화 시작 -> 종료 시 즉시 Movie 타임라인 스크럽   |   LMB: 프레임 스크럽, MMB: 팬, RMB/휠: 줌",
					HORIZONTAL_ALIGNMENT_LEFT, maxf(100.0, w - LEFT_GUTTER - 16.0), 12, Color("8da5be"))

			# Yellow Current Frame Cursor (#FDE578 / dragging #FDE500)
			var cx := frame_to_x(float(panel.current_frame))
			var cursor_col: Color = HatShortcuts.NODE_COLORS.cursor_drag if dragging_cursor else HatShortcuts.NODE_COLORS.cursor
			draw_line(Vector2(cx, 0.0), Vector2(cx, h), cursor_col, 2.0)
			var tri := PackedVector2Array([
				Vector2(cx - 6.0, 0.0), Vector2(cx + 6.0, 0.0), Vector2(cx, 9.0),
			])
			draw_colored_polygon(tri, cursor_col)


const MAX_MOVIE_BYTES := 64 * 1024 * 1024

var studio
var playback_state: int = PlaybackState.SIMULATION_READY
var always_record: bool = false
var loop_movie: bool = true
var speed_multiplier: float = 1.0
var current_frame: int = 0
var movie_accumulator: float = 0.0
var max_movie_bytes: int = MAX_MOVIE_BYTES
var _recorded_movie_bytes: int = 0

# Recorded / Live Take & Timeline data
var take = TakeClass.new()
var take_v4: TakeV4Class = null
var take_v4_mismatch: bool = false
var live_frames: Array = []       # Rolling live capture during simulation (when not recording)
var user_events: Array = []       # Array of {frame: int, name: String}
var filter_flags: Dictionary = {} # type_key -> bool
var _cached_rows: Array = []
var _rows_by_key: Dictionary = {}
var _row_order: Array = []
var _rows_dirty: bool = true
var _canvas_needs_redraw: bool = false
var _pre_movie_pose := {}         # Saved actor transform before Movie pose scrubbing

# UI controls
var state_badge: Label
var btn_sim: Button
var btn_root_sim: Button
var btn_stop: Button
var btn_record: Button
var chk_always_rec: CheckBox
var btn_save_movie: Button
var btn_load_movie: Button
var btn_first: Button
var btn_prev: Button
var btn_movie_play: Button
var btn_next: Button
var btn_last: Button
var chk_loop: CheckBox
var speed_picker: OptionButton
var frame_label: Label
var quick_scrubber: HSlider
var filter_checks := {}
var btn_filters_toggle: Button
var _filters_manual: bool = false
var filter_scroll: ScrollContainer
var canvas: TimelineCanvas

signal playback_state_changed(new_state: int)
signal movie_frame_changed(frame_idx: int, frame_data: Dictionary)
signal node_focused_from_timeline(state_id: String, open_scratchpad: bool)

func _ready():
	add_theme_constant_override("separation", 4)
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL

	for def in FILTER_DEFS:
		filter_flags[def[0]] = true

	# --- Compact Single-Row Playback Control Strip (hkPlaybackControl parity) ---
	var transport := HFlowContainer.new()
	transport.add_theme_constant_override("h_separation", 4)
	transport.add_theme_constant_override("v_separation", 3)
	add_child(transport)

	state_badge = Label.new()
	state_badge.custom_minimum_size.x = 92
	state_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var badge_box := StyleBoxFlat.new()
	badge_box.bg_color = Color("1b2b40")
	badge_box.set_corner_radius_all(4)
	badge_box.set_content_margin_all(4)
	state_badge.add_theme_stylebox_override("normal", badge_box)
	state_badge.add_theme_font_size_override("font_size", 11)
	transport.add_child(state_badge)

	btn_sim = _mk_btn(transport, "▶", "Space: 시뮬레이션 시작/일시정지 (무비 시 재생/일시정지)", toggle_simulate_pause)
	btn_stop = _mk_btn(transport, "■", "시뮬레이션 중지 및 편집 위치 복귀", stop_all)
	btn_record = _mk_btn(transport, "●", "Shift+Space: 녹화 시작 -> 녹화 종료·Movie 로드 -> Movie 해제", toggle_movie_state)

	btn_first = _mk_btn(transport, "|<", "Ctrl+[: 첫 프레임", go_to_start)
	btn_prev = _mk_btn(transport, "<", "[: 이전 프레임", step_backward)
	btn_movie_play = _mk_btn(transport, "▶|", "Movie 재생/일시정지", toggle_movie_play_pause)
	btn_next = _mk_btn(transport, ">", "]: 다음 프레임", step_forward)
	btn_last = _mk_btn(transport, ">|", "Ctrl+]: 마지막 프레임", go_to_end)

	frame_label = Label.new()
	frame_label.text = "Frame 0 / 0  (0.00s)"
	frame_label.add_theme_color_override("font_color", Color("dce9f8"))
	frame_label.add_theme_font_size_override("font_size", 11)
	transport.add_child(frame_label)

	quick_scrubber = HSlider.new()
	quick_scrubber.min_value = 0
	quick_scrubber.max_value = 0
	quick_scrubber.step = 1
	quick_scrubber.custom_minimum_size.x = 90
	quick_scrubber.size_flags_horizontal = SIZE_EXPAND_FILL
	quick_scrubber.value_changed.connect(func(val):
		if int(val) != current_frame:
			scrub_to_frame(int(val)))
	transport.add_child(quick_scrubber)

	btn_filters_toggle = Button.new()
	btn_filters_toggle.text = "Filters"
	btn_filters_toggle.toggle_mode = true
	btn_filters_toggle.button_pressed = false
	btn_filters_toggle.custom_minimum_size.y = 26
	btn_filters_toggle.add_theme_font_size_override("font_size", 11)
	btn_filters_toggle.tooltip_text = "9종 HAT 노드 타입 필터 사이드바 표시/숨김"
	btn_filters_toggle.toggled.connect(func(on: bool): set_filters_visible(on))
	transport.add_child(btn_filters_toggle)

	var m_tl_opts := MenuButton.new()
	m_tl_opts.text = "Options ▾"
	m_tl_opts.custom_minimum_size.y = 26
	m_tl_opts.add_theme_font_size_override("font_size", 11)
	m_tl_opts.tooltip_text = "Root 시뮬레이션 · 자동 녹화 · 반복 · 속도 · .mst 저장/열기"
	var pto := m_tl_opts.get_popup()
	pto.add_item("Simulate from Root (Ctrl+Space)", 0)
	pto.add_check_item("Always Record", 1)
	pto.add_check_item("Loop Movie", 2)
	var spd_sub := PopupMenu.new()
	spd_sub.name = "SpeedMenu"
	for si in SPEED_PRESETS.size():
		spd_sub.add_radio_check_item(String.num(SPEED_PRESETS[si], 2) + "x", si)
	spd_sub.id_pressed.connect(func(si: int):
		speed_multiplier = SPEED_PRESETS[si]
		if is_instance_valid(speed_picker):
			speed_picker.select(si))
	pto.add_child(spd_sub)
	pto.add_submenu_item("Playback Speed", "SpeedMenu", 3)
	pto.add_separator()
	pto.add_item("Zoom Extents", 4)
	pto.add_item("Fit Track Vertical", 5)
	pto.add_separator()
	pto.add_item("Save Movie (.mst)", 6)
	pto.add_item("Load Movie (.take.res / .mst)...", 7)
	pto.add_item("Save Take v4 (.take.res)", 8)
	pto.about_to_popup.connect(func():
		pto.set_item_checked(pto.get_item_index(1), always_record)
		pto.set_item_checked(pto.get_item_index(2), loop_movie)
		for si in SPEED_PRESETS.size():
			spd_sub.set_item_checked(si, absf(speed_multiplier - SPEED_PRESETS[si]) < 0.01))
	pto.id_pressed.connect(func(oid: int):
		match oid:
			0: toggle_simulate_from_root()
			1:
				always_record = not always_record
				if is_instance_valid(chk_always_rec): chk_always_rec.set_pressed_no_signal(always_record)
			2:
				loop_movie = not loop_movie
				if is_instance_valid(chk_loop): chk_loop.set_pressed_no_signal(loop_movie)
			4: canvas.zoom_extents(get_total_frames())
			5: canvas.track_vertical_extents(get_filtered_rows().size())
			6: save_current_movie()
			7: open_load_movie_dialog()
			8: save_current_movie_v4()
	)
	transport.add_child(m_tl_opts)

	# Hidden compatibility controls kept intact for existing _update_ui() sync
	var compat_tl := HBoxContainer.new()
	compat_tl.visible = false
	add_child(compat_tl)
	btn_root_sim = _mk_btn(compat_tl, "Root", "", toggle_simulate_from_root)
	chk_always_rec = CheckBox.new()
	chk_always_rec.toggled.connect(func(on): always_record = on)
	compat_tl.add_child(chk_always_rec)
	btn_save_movie = _mk_btn(compat_tl, "Save", "", save_current_movie)
	btn_load_movie = _mk_btn(compat_tl, "Load", "", open_load_movie_dialog)
	chk_loop = CheckBox.new()
	chk_loop.button_pressed = true
	chk_loop.toggled.connect(func(on): loop_movie = on)
	compat_tl.add_child(chk_loop)
	speed_picker = OptionButton.new()
	for s in SPEED_PRESETS:
		speed_picker.add_item(String.num(s, 2) + "x")
	speed_picker.select(3)
	speed_picker.item_selected.connect(func(i): speed_multiplier = SPEED_PRESETS[i])
	compat_tl.add_child(speed_picker)

	# --- Bottom Split: Filter Sidebar + Custom Timeline Canvas (hkTimeline.xaml parity) ---
	var body := HSplitContainer.new()
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	add_child(body)

	filter_scroll = ScrollContainer.new()
	filter_scroll.custom_minimum_size.x = 128
	filter_scroll.visible = false
	filter_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(filter_scroll)
	resized.connect(func():
		if is_instance_valid(filter_scroll):
			filter_scroll.visible = _filters_manual and size.x >= 420.0
			filter_scroll.custom_minimum_size.x = 108 if size.x < 680.0 else 138)

	var filter_box := VBoxContainer.new()
	filter_box.size_flags_horizontal = SIZE_EXPAND_FILL
	filter_box.add_theme_constant_override("separation", 2)
	filter_scroll.add_child(filter_box)

	var ext_row := HBoxContainer.new()
	ext_row.add_theme_constant_override("separation", 4)
	filter_box.add_child(ext_row)
	var btn_zoom := _mk_btn(ext_row, "Zoom Extents", "타임라인 전체 범위 맞춤", func(): canvas.zoom_extents(get_total_frames()))
	btn_zoom.size_flags_horizontal = SIZE_EXPAND_FILL
	var btn_vext := _mk_btn(ext_row, "Fit Y", "Track Vertical Extents", func(): canvas.track_vertical_extents(get_filtered_rows().size()))
	btn_vext.size_flags_horizontal = SIZE_EXPAND_FILL

	for def in FILTER_DEFS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		filter_box.add_child(row)
		var swatch := ColorRect.new()
		swatch.color = Color(def[2])
		swatch.custom_minimum_size = Vector2(10, 12)
		swatch.size_flags_vertical = SIZE_SHRINK_CENTER
		row.add_child(swatch)
		var cb := CheckBox.new()
		cb.text = def[1]
		cb.button_pressed = true
		cb.add_theme_font_size_override("font_size", 11)
		var type_key: String = def[0]
		cb.toggled.connect(func(on):
			filter_flags[type_key] = on
			_rows_dirty = true
			canvas.queue_redraw())
		row.add_child(cb)
		filter_checks[type_key] = cb

	canvas = TimelineCanvas.new()
	canvas.panel = self
	canvas.size_flags_horizontal = SIZE_EXPAND_FILL
	canvas.size_flags_vertical = SIZE_EXPAND_FILL
	canvas.frame_scrubbed.connect(scrub_to_frame)
	canvas.node_bar_clicked.connect(func(bar):
		if bar.has("state_id") and bar.state_id != "":
			node_focused_from_timeline.emit(bar.state_id, false))
	canvas.node_bar_double_clicked.connect(func(bar):
		if bar.has("state_id") and bar.state_id != "":
			node_focused_from_timeline.emit(bar.state_id, true))
	body.add_child(canvas)

	_update_ui()

func set_filters_visible(on: bool):
	_filters_manual = on
	if is_instance_valid(filter_scroll):
		filter_scroll.visible = on
	if is_instance_valid(btn_filters_toggle):
		btn_filters_toggle.set_pressed_no_signal(on)
	if is_instance_valid(studio) and studio.has_method("_sync_chrome_menu_checks"):
		studio._sync_chrome_menu_checks()

func _mk_btn(parent: Control, caption: String, tip: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = caption
	b.tooltip_text = tip
	b.custom_minimum_size.y = 26
	b.add_theme_font_size_override("font_size", 12)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b

func is_movie_loaded() -> bool:
	return playback_state in [PlaybackState.MOVIE_PLAYING, PlaybackState.MOVIE_PAUSED]

func is_movie_mode() -> bool:
	return is_movie_loaded()

func current_movie_frame() -> Dictionary:
	var frames := active_frame_list()
	if current_frame >= 0 and current_frame < frames.size():
		return frames[current_frame]
	return {}

func clear_live_history():
	live_frames.clear()
	user_events.clear()
	_cached_rows.clear()
	take = TakeClass.new()
	_pre_movie_pose = {}
	current_frame = 0
	movie_accumulator = 0.0
	_rows_dirty = true
	if is_instance_valid(canvas):
		canvas.scroll_frame = 0.0
		canvas.scroll_y = 0.0
		canvas.selected_bar_key = ""
		canvas.queue_redraw()
	_set_state(PlaybackState.SIMULATION_READY if is_instance_valid(studio) and studio.allowed("play") else PlaybackState.DISABLED)

func is_recording() -> bool:
	return playback_state == PlaybackState.RECORDING

func active_frame_list() -> Array:
	if is_movie_loaded() or is_recording():
		return take.frames
	if not take.frames.is_empty():
		return take.frames
	return live_frames

func get_total_frames() -> int:
	return active_frame_list().size()

func record_user_event(event_name: String, at_frame: int = -1):
	var f_idx := at_frame if at_frame >= 0 else maxi(0, get_total_frames() - 1)
	if not user_events.is_empty():
		var prev: Dictionary = user_events[user_events.size() - 1]
		if prev.name == event_name and abs(int(prev.frame) - f_idx) <= 2:
			return
	user_events.append({"frame": f_idx, "name": event_name})
	_rows_dirty = true
	canvas.queue_redraw()

func set_remote_connected(connected: bool):
	if connected:
		_set_state(PlaybackState.REMOTE_CONNECTION)
	else:
		sync_from_studio()

func _set_state(next_state: int):
	if playback_state == next_state:
		_update_ui()
		return
	playback_state = next_state
	_update_ui()
	playback_state_changed.emit(playback_state)

func sync_from_studio():
	if not is_instance_valid(studio):
		return
	if is_movie_loaded():
		_update_ui()
		return
	if is_recording():
		var pie_on: bool = studio.has_method("is_pie_attached") and studio.is_pie_attached()
		if not studio.running and not pie_on:
			_finish_recording_into_movie()
		return
	if studio.has_method("is_pie_attached") and studio.is_pie_attached():
		_set_state(PlaybackState.REMOTE_CONNECTION)
		return
	if studio.running:
		var actor = studio.builder.actor
		if is_instance_valid(actor) and actor.paused:
			_set_state(PlaybackState.SIMULATION_PAUSED)
		else:
			_set_state(PlaybackState.SIMULATION_PLAYING)
	else:
		if studio.allowed("play"):
			_set_state(PlaybackState.SIMULATION_READY)
		else:
			_set_state(PlaybackState.DISABLED)

# --- Exact HAT Playback Actions (hkVdbPlaybackHandler + hkPlaybackControl) ---

func toggle_simulate_pause():
	# Space shortcut:
	# - If Movie loaded: toggle Movie Playing / Paused (HAT hkPlaybackControl Spacebar)
	# - If Recording: stop recording and enter Movie Paused
	# - If Simulating: pause/resume actor
	# - If Ready: start simulation (or start Recording if Always Record is checked)
	if not is_instance_valid(studio) or studio.replaying:
		return
	if playback_state == PlaybackState.MOVIE_PLAYING:
		_set_state(PlaybackState.MOVIE_PAUSED)
		return
	if playback_state == PlaybackState.MOVIE_PAUSED:
		if current_frame >= maxi(0, get_total_frames() - 1):
			current_frame = 0
		_set_state(PlaybackState.MOVIE_PLAYING)
		return
	if playback_state == PlaybackState.RECORDING:
		_finish_recording_into_movie()
		return
	if studio.running:
		var actor = studio.builder.actor
		if is_instance_valid(actor):
			actor.paused = not actor.paused
			if actor.tree:
				actor.tree.active = not actor.paused
			_set_state(PlaybackState.SIMULATION_PAUSED if actor.paused else PlaybackState.SIMULATION_PLAYING)
		return
	if studio.allowed("play"):
		if always_record:
			start_recording()
		else:
			live_frames.clear()
			user_events.clear()
			_rows_dirty = true
			studio.action("play")
			if studio.running:
				if is_instance_valid(studio.builder.actor):
					studio.builder.actor.trace_enabled = true
				_set_state(PlaybackState.SIMULATION_PLAYING)

func toggle_simulate_from_root():
	# Ctrl+Space: Reset to root StateMachine and Start/Stop
	if not is_instance_valid(studio) or studio.replaying:
		return
	if is_movie_loaded():
		unload_movie()
	if studio.running:
		stop_all()
		return
	if studio.allowed("play"):
		live_frames.clear()
		user_events.clear()
		_rows_dirty = true
		studio.action("play")
		if studio.running:
			var actor = studio.builder.actor
			if is_instance_valid(actor):
				actor.trace_enabled = true
				actor.state = actor.graph.start
				if actor.playback:
					actor.playback.start(actor.graph.start, true)
			if always_record:
				_begin_take_capture()
				_set_state(PlaybackState.RECORDING)
			else:
				_set_state(PlaybackState.SIMULATION_PLAYING)

func stop_all():
	if not is_instance_valid(studio) or studio.replaying:
		return
	if is_recording():
		_finish_recording_into_movie()
		return
	if is_movie_loaded():
		unload_movie()
		return
	if studio.running:
		studio.action("stop")
	sync_from_studio()

func toggle_movie_state():
	# Exact HAT Shift+Space workflow:
	# 1. Not recording & no movie -> Start simulation (if needed) + Start Recording
	# 2. Recording -> Stop Recording & immediately load Movie (MoviePaused, frame 0 or last)
	# 3. Movie loaded -> Unload Movie & return to Live Ready
	if not is_instance_valid(studio) or studio.replaying:
		return
	if is_movie_loaded():
		unload_movie()
		return
	if is_recording():
		_finish_recording_into_movie()
		return
	start_recording()

func start_recording() -> bool:
	if not is_instance_valid(studio) or studio.replaying:
		return false
	if is_movie_loaded():
		unload_movie()
	# PIE Live Link recording: record live frames directly from attached PIE instance!
	if studio.has_method("is_pie_attached") and studio.is_pie_attached():
		user_events.clear()
		live_frames.clear()
		take = TakeClass.new()
		take.frames.clear()
		take.recording = true
		_recorded_movie_bytes = 0
		var bones: Array = studio.live_client.instance_detail.get("bones", [])
		take.header = {
			"version": 1, "engine": Engine.get_version_info().string, "rate": 30,
			"asset": studio.live_client.subscribed_name, "bindings": studio.live_client.instance_detail.get("bindings", {}),
			"graph": studio.live_client.instance_detail.get("graph", {}), "origin": [0.0, 0.0, 0.0],
			"bones": bones, "skeleton": NodePath("Model/Skeleton3D"),
		}
		current_frame = 0
		_rows_dirty = true
		_set_state(PlaybackState.RECORDING)
		studio.status.text = "● PIE Live 인스턴스 녹화 중 (%s) · Shift+Space로 종료 후 Movie 스크럽" % studio.live_client.subscribed_id
		return true
	if not studio.running:
		if not studio.allowed("play"):
			studio.status.text = "녹화하려면 바닥·카메라·캐릭터·클립 바인딩이 완료된 맵이 필요합니다."
			return false
		studio.action("play")
	if not studio.running or not is_instance_valid(studio.builder.actor):
		return false
	studio.builder.actor.trace_enabled = true
	studio.builder.actor.paused = false
	if studio.builder.actor.tree:
		studio.builder.actor.tree.active = true
	_begin_take_capture()
	_set_state(PlaybackState.RECORDING)
	studio.status.text = "● HAT 타임라인 녹화 중 (Shift+Space로 종료 후 즉시 무비 스크럽)"
	return true

func _begin_take_capture():
	user_events.clear()
	live_frames.clear()
	_recorded_movie_bytes = 0
	take_v4_mismatch = false
	take = TakeClass.new()
	take.begin(studio.builder)
	take.attach_inputs(studio)
	take.header.guide = {"color": studio.history.style.color, "seconds": studio.history.style.seconds}
	take_v4 = TakeV4Class.new()
	var actor = studio.builder.actor if is_instance_valid(studio) else null
	if is_instance_valid(actor):
		var rig := actor.get_node_or_null(studio.builder.skeleton_path) as Skeleton3D
		var v6_docs: Dictionary = studio._v6_active_docs
		var st_id := str(v6_docs.get("st_doc", {}).get("id", actor.graph.get("st_id", actor.graph.get("name", "st_active"))))
		var sem_hash := str(actor.graph.get("semantic_hash", ""))
		if sem_hash == "" and not v6_docs.get("st_doc", {}).is_empty():
			sem_hash = CodecClass.compute_semantic_hash(v6_docs.st_doc)
		take_v4.begin_capture(st_id, sem_hash, rig, actor.graph.nodes.keys(), Array(actor.graph.get("transitionOrder", [])))
	current_frame = 0
	_rows_dirty = true
	canvas.queue_redraw()

func _finish_recording_into_movie():
	take.recording = false
	if is_instance_valid(studio.builder.actor) and studio.builder.actor.modifier:
		studio.builder.actor.modifier.capture = false
	if studio.running:
		studio.action("stop")
	if take.frames.is_empty():
		sync_from_studio()
		studio.status.text = "녹화된 프레임이 없어 대기 상태로 복귀했습니다."
		return
	_save_pre_movie_pose()
	_rows_dirty = true
	current_frame = maxi(0, take.frames.size() - 1)
	_set_state(PlaybackState.MOVIE_PAUSED)
	canvas.zoom_extents(take.frames.size())
	_apply_movie_frame(current_frame)
	studio.status.text = "Movie 모드 진입 · %d 프레임 기록됨 (Space 재생, [/] 스텝, Shift+Space 언로드)" % take.frames.size()

func unload_movie():
	if not is_movie_loaded():
		return
	take_v4 = null
	take_v4_mismatch = false
	_restore_pre_movie_pose()
	_set_state(PlaybackState.SIMULATION_READY if studio.allowed("play") else PlaybackState.DISABLED)
	studio.status.text = "Movie 언로드 완료 · Live 편집/시뮬레이션 모드로 복귀했습니다."

func toggle_movie_play_pause():
	if playback_state == PlaybackState.MOVIE_PLAYING:
		_set_state(PlaybackState.MOVIE_PAUSED)
	elif playback_state == PlaybackState.MOVIE_PAUSED:
		if current_frame >= maxi(0, get_total_frames() - 1):
			current_frame = 0
		_set_state(PlaybackState.MOVIE_PLAYING)
	else:
		toggle_simulate_pause()

func step_forward():
	var total := get_total_frames()
	if total <= 0:
		return
	if is_movie_loaded():
		_set_state(PlaybackState.MOVIE_PAUSED)
	scrub_to_frame(mini(total - 1, current_frame + 1))

func step_backward():
	var total := get_total_frames()
	if total <= 0:
		return
	if is_movie_loaded():
		_set_state(PlaybackState.MOVIE_PAUSED)
	scrub_to_frame(maxi(0, current_frame - 1))

func go_to_start():
	if get_total_frames() <= 0:
		return
	if is_movie_loaded():
		_set_state(PlaybackState.MOVIE_PAUSED)
	scrub_to_frame(0)

func go_to_end():
	var total := get_total_frames()
	if total <= 0:
		return
	if is_movie_loaded():
		_set_state(PlaybackState.MOVIE_PAUSED)
	scrub_to_frame(total - 1)

func scrub_to_frame(frame_idx: int):
	var frames := active_frame_list()
	if frames.is_empty():
		current_frame = 0
		_update_ui()
		return
	current_frame = clampi(frame_idx, 0, frames.size() - 1)
	if playback_state == PlaybackState.MOVIE_PLAYING:
		_set_state(PlaybackState.MOVIE_PAUSED)
	if is_movie_loaded():
		_apply_movie_frame(current_frame)
	else:
		movie_frame_changed.emit(current_frame, frames[current_frame])
	_update_ui()
	canvas.queue_redraw()

func save_current_movie() -> String:
	if take.frames.is_empty():
		if is_instance_valid(studio):
			studio.status.text = "저장할 무비 프레임이 없습니다. 먼저 Shift+Space로 녹화하세요."
		return ""
	var res: String = take.save_take()
	if is_instance_valid(studio):
		studio.status.text = "Movie 저장: " + res
	return res

func save_current_movie_v4(path_override: String = "") -> String:
	if take_v4 == null or take_v4.frame_count() <= 0:
		if is_instance_valid(studio):
			studio.status.text = "저장할 Take v4 프레임이 없습니다. 먼저 Shift+Space로 녹화하세요."
		return ""
	var takes_dir := "user://Takes"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(takes_dir))
	var save_path := path_override if path_override != "" else takes_dir.path_join("take_%d.take.res" % int(Time.get_unix_time_from_system()))
	var err := ResourceSaver.save(take_v4, save_path, ResourceSaver.FLAG_COMPRESS)
	if err != OK:
		if is_instance_valid(studio):
			studio.status.text = "Take v4 저장 실패 (err=%d)" % err
		return ""
	if is_instance_valid(studio):
		studio.status.text = "Take v4 저장 완료 (%d프레임): %s" % [take_v4.frame_count(), save_path]
	return save_path

func open_load_movie_dialog():
	if not is_instance_valid(studio):
		return
	var dialog := FileDialog.new()
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters = PackedStringArray(["*.take.res ; MotionFlow v6 Take v4", "*.mst ; Legacy MotionStudio Movie"])
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://Takes"))
	dialog.current_dir = ProjectSettings.globalize_path("user://Takes")
	studio.add_child(dialog)
	dialog.canceled.connect(dialog.queue_free)
	dialog.file_selected.connect(func(path):
		dialog.queue_free()
		load_movie_file(path))
	dialog.popup_centered_clamped(Vector2i(740, 500))

func load_movie_file(path: String) -> String:
	if is_recording():
		_finish_recording_into_movie()
	if is_instance_valid(studio) and studio.running:
		studio.action("stop")
	if path.ends_with(".take.res"):
		var loaded := ResourceLoader.load(path) as TakeV4Class
		if loaded == null or loaded.frame_count() <= 0:
			var err_msg := "Take v4 로드 실패: " + path.get_file()
			if is_instance_valid(studio):
				studio.status.text = err_msg
			return err_msg
		take_v4 = loaded
		var actor = studio.builder.actor if is_instance_valid(studio) else null
		var cur_st_id := ""
		var cur_hash := ""
		if is_instance_valid(actor):
			var v6_docs: Dictionary = studio._v6_active_docs
			cur_st_id = str(v6_docs.get("st_doc", {}).get("id", actor.graph.get("st_id", actor.graph.get("name", ""))))
			cur_hash = str(actor.graph.get("semantic_hash", ""))
			if cur_hash == "" and not v6_docs.get("st_doc", {}).is_empty():
				cur_hash = CodecClass.compute_semantic_hash(v6_docs.st_doc)
		take_v4_mismatch = not loaded.matches_graph(cur_st_id, cur_hash)
		take = TakeClass.new()
		user_events.clear()
		for i in loaded.frame_count():
			var s_idx := int(loaded.frame_state_idx[i])
			var s_id := str(loaded.index_to_state_id[s_idx]) if (not take_v4_mismatch and s_idx >= 0 and s_idx < loaded.index_to_state_id.size()) else ""
			var evs: Array = loaded.frame_events[i] if i < loaded.frame_events.size() else []
			var ev_str := str(evs[0]) if not evs.is_empty() else ""
			take.frames.append({"tick": i, "time": float(loaded.frame_times[i]), "state": s_id, "event": ev_str})
			if ev_str != "":
				user_events.append({"frame": i, "name": ev_str})
		_save_pre_movie_pose()
		_rows_dirty = true
		current_frame = 0
		_set_state(PlaybackState.MOVIE_PAUSED)
		canvas.zoom_extents(loaded.frame_count())
		_apply_movie_frame(0)
		if is_instance_valid(studio):
			studio.status.text = "Take v4 로드됨 (그래프 해시 불일치 — 순수 포즈 재생 전용)" if take_v4_mismatch else ("Take v4 로드 완료: %s (%d프레임)" % [path.get_file(), loaded.frame_count()])
		return ""
	take_v4 = null
	take_v4_mismatch = false
	var loader := TakeClass.new()
	var err: String = loader.open_take(path)
	if err != "":
		if is_instance_valid(studio):
			studio.status.text = "Movie 로드 실패: " + err
		return err
	take = loader
	user_events.clear()
	for i in take.frames.size():
		var ev: String = str(take.frames[i].get("event", ""))
		if ev != "":
			user_events.append({"frame": i, "name": ev})
	_save_pre_movie_pose()
	_rows_dirty = true
	current_frame = 0
	_set_state(PlaybackState.MOVIE_PAUSED)
	canvas.zoom_extents(take.frames.size())
	_apply_movie_frame(0)
	if is_instance_valid(studio):
		studio.status.text = "Movie 로드 완료: %s (%d 프레임)" % [path.get_file(), take.frames.size()]
	return ""

func _save_pre_movie_pose():
	if not is_instance_valid(studio) or not is_instance_valid(studio.builder.actor):
		return
	var actor = studio.builder.actor
	_pre_movie_pose = {"transform": actor.transform}

func _restore_pre_movie_pose():
	if _pre_movie_pose.is_empty() or not is_instance_valid(studio) or not is_instance_valid(studio.builder.actor):
		_pre_movie_pose = {}
		return
	var actor = studio.builder.actor
	actor.transform = _pre_movie_pose.transform
	var rig := actor.get_node_or_null(studio.builder.skeleton_path) as Skeleton3D
	if is_instance_valid(rig):
		rig.reset_bone_poses()
	var player := actor.get_node_or_null("AnimationPlayer") as AnimationPlayer
	if is_instance_valid(player) and player.has_animation(actor.graph.start):
		player.play(actor.graph.start)
		player.seek(0, true)
		player.pause()
	_pre_movie_pose = {}

func _apply_movie_frame(frame_idx: int):
	if frame_idx < 0 or frame_idx >= take.frames.size():
		return
	var f: Dictionary = take.frames[frame_idx]
	if is_instance_valid(studio) and is_instance_valid(studio.builder.actor):
		var actor = studio.builder.actor
		var rig := actor.get_node_or_null(studio.builder.skeleton_path) as Skeleton3D
		if take_v4 != null and frame_idx < take_v4.frame_count():
			take_v4.apply_frame(frame_idx, actor, rig, true)
			var evs: Array = take_v4.frame_events[frame_idx] if frame_idx < take_v4.frame_events.size() else []
			var state_out := ""
			if not take_v4_mismatch:
				var s_idx := int(take_v4.frame_state_idx[frame_idx])
				if s_idx >= 0 and s_idx < take_v4.index_to_state_id.size():
					state_out = str(take_v4.index_to_state_id[s_idx])
			movie_frame_changed.emit(frame_idx, {"frame": frame_idx, "time": float(take_v4.frame_times[frame_idx]), "state": state_out, "event": str(evs[0]) if not evs.is_empty() else "", "mismatch": take_v4_mismatch})
			return
		if is_instance_valid(rig) and f.has("pose"):
			var pose: PackedFloat32Array = f.pose
			var count := mini(rig.get_bone_count(), pose.size() / 7)
			for i in count:
				var j := i * 7
				rig.set_bone_pose_position(i, Vector3(pose[j], pose[j + 1], pose[j + 2]))
				rig.set_bone_pose_rotation(i, Quaternion(pose[j + 3], pose[j + 4], pose[j + 5], pose[j + 6]).normalized())
		if f.has("position") and f.position.size() == 3:
			actor.position = Vector3(f.position[0], f.position[1], f.position[2])
		if f.has("yaw"):
			actor.rotation.y = float(f.yaw)
	movie_frame_changed.emit(frame_idx, f)

static func _estimate_frame_bytes(entry: Dictionary) -> int:
	var bytes := 256
	if entry.has("pose"):
		var pose = entry.pose
		if pose is PackedFloat32Array or pose is Array:
			bytes += pose.size() * 4
	if entry.has("global_pose") and (entry.global_pose is PackedFloat32Array or entry.global_pose is Array):
		bytes += entry.global_pose.size() * 4
	return bytes

func _check_movie_budget_after_append(entry: Dictionary) -> bool:
	_recorded_movie_bytes += _estimate_frame_bytes(entry)
	if max_movie_bytes > 0 and _recorded_movie_bytes >= max_movie_bytes:
		_finish_recording_into_movie()
		if is_instance_valid(studio):
			studio.status.text = "Movie 용량 상한(%d KB)에 도달해 자동 종료되었습니다 (%d 프레임)." % [maxi(1, max_movie_bytes / 1024), take.frames.size()]
		return true
	return false

func ingest_live_frame(frame: Dictionary):
	# Ingest real-time telemetry + optional pose streamed from a PIE instance over Live Link
	if is_movie_loaded():
		return
	var entry := {
		"tick": int(frame.get("tick", live_frames.size() + 1)),
		"state": str(frame.get("state", "")),
		"clip": str(frame.get("clip", frame.get("state", ""))),
		"state_time": float(frame.get("state_time", 0.0)),
		"blend_mode": str(frame.get("blend_mode", "")),
		"layer_clip": str(frame.get("layer_clip", "")),
		"winner": str(frame.get("winner", "")),
		"event": str(frame.get("event", "")),
		"position": frame.get("position", [0.0, 0.0, 0.0]),
		"yaw": float(frame.get("yaw", 0.0)),
		"weights": frame.get("weights", {}),
		"failed": [],
	}
	var recording := is_recording()
	if recording and frame.has("pose") and frame.pose is Array:
		var pf := PackedFloat32Array()
		pf.resize(frame.pose.size())
		for i in frame.pose.size():
			pf[i] = float(frame.pose[i])
		entry.pose = pf
	var emitted: Array = frame.get("emitted_events", [])
	if recording:
		take.frames.append(entry)
		var f_idx: int = take.frames.size() - 1
		if entry.event != "":
			record_user_event(entry.event, f_idx)
		for ev in emitted:
			if str(ev) != "":
				record_user_event(str(ev), f_idx)
		current_frame = f_idx
		if not _rows_dirty:
			_append_frame_to_rows(entry, f_idx)
		if _check_movie_budget_after_append(entry):
			return
		if take.frames.size() >= 1800:
			_finish_recording_into_movie()
		else:
			_update_ui()
			_queue_canvas_redraw()
	else:
		var popped := false
		live_frames.append(entry)
		if live_frames.size() > 600:
			live_frames.pop_front()
			popped = true
			for ev_item in user_events:
				ev_item.frame -= 1
			user_events = user_events.filter(func(e): return e.frame >= 0)
		var f_idx: int = live_frames.size() - 1
		if entry.event != "":
			record_user_event(entry.event, f_idx)
		for ev in emitted:
			if str(ev) != "":
				record_user_event(str(ev), f_idx)
		current_frame = f_idx
		if popped or _rows_dirty:
			_rows_dirty = true
		else:
			_append_frame_to_rows(entry, f_idx)
		_update_ui()
		_queue_canvas_redraw()

# Called every physics frame from map_studio to capture live/recorded ticks cleanly
func sample_physics_tick():
	if not is_instance_valid(studio) or studio.replaying or not studio.running:
		return
	var actor = studio.builder.actor
	if not is_instance_valid(actor) or actor.paused or actor.tick <= 0:
		return
	if is_recording():
		var before_n: int = take.frames.size()
		take.sample()
		if take.frames.size() > before_n:
			if take_v4 != null:
				var rig := actor.get_node_or_null(studio.builder.skeleton_path) as Skeleton3D
				take_v4.record_frame(float(take_v4.frame_count()) / 60.0, actor, rig, str(actor.state), actor.emitted_events)
			var latest: Dictionary = take.frames[take.frames.size() - 1]
			var ev: String = str(latest.get("event", ""))
			if ev != "":
				record_user_event(ev, take.frames.size() - 1)
			current_frame = take.frames.size() - 1
			_rows_dirty = true
			if _check_movie_budget_after_append(latest):
				return
			if not take.recording:
				_finish_recording_into_movie()
			else:
				_update_ui()
				canvas.queue_redraw()
	else:
		if live_frames and live_frames[live_frames.size() - 1].tick == actor.tick:
			return
		var node_def: Dictionary = actor.graph.nodes.get(actor.state, {})
		var frame_sub_group: String = ""
		var frame_selector: String = ""
		if actor.graph.nodes.has(actor.state):
			var nd_def: Dictionary = actor.graph.nodes[actor.state]
			frame_sub_group = str(nd_def.get("group", ""))
			if nd_def.has("selector"):
				frame_selector = str(nd_def.selector.get("var_id", ""))
		var rag_active: bool = actor.get("physical") != null and not actor.physical.bodies.is_empty()
		var script_hook: String = ""
		if actor.graph.nodes.has(actor.state):
			var sh_dict: Dictionary = actor.graph.nodes[actor.state].get("script", {})
			if not sh_dict.is_empty():
				script_hook = ", ".join(sh_dict.values())
		var entry := {
			"tick": actor.tick,
			"state": actor.state,
			"sub_sm": frame_sub_group,
			"clip": str(studio.builder.bindings.get(actor.state, actor.state)),
			"state_time": actor.state_time,
			"blend_mode": str(node_def.get("blend", {}).get("mode", "")),
			"selector_var": frame_selector,
			"layer_clip": str(node_def.get("layer", {}).get("clip", "")),
			"script_hook": script_hook,
			"ragdoll": rag_active,
			"winner": "",
			"event": "",
		}
		if actor.last_result and actor.last_result[0] == actor.tick:
			var trace: Dictionary = actor.inspect_frame(actor.last_result)
			entry.winner = trace.winner
			entry.event = trace.event
			if trace.event != "":
				record_user_event(trace.event, live_frames.size())
		live_frames.append(entry)
		if live_frames.size() > 600:
			live_frames.pop_front()
			for ev_item in user_events:
				ev_item.frame -= 1
			user_events = user_events.filter(func(e): return e.frame >= 0)
		current_frame = live_frames.size() - 1
		_rows_dirty = true
		_update_ui()
		canvas.queue_redraw()

func _process(delta: float):
	if playback_state != PlaybackState.MOVIE_PLAYING:
		return
	var total: int = take.frames.size()
	if total <= 1:
		return
	var rate := float(take.header.get("rate", 60))
	movie_accumulator += delta * rate * speed_multiplier
	var steps := int(floor(movie_accumulator))
	if steps <= 0:
		return
	movie_accumulator -= float(steps)
	var next_f := current_frame + steps
	if next_f >= total:
		if loop_movie:
			next_f = next_f % total
		else:
			next_f = total - 1
			_set_state(PlaybackState.MOVIE_PAUSED)
	current_frame = next_f
	_apply_movie_frame(current_frame)
	_update_ui()
	canvas.queue_redraw()

# Build grouped horizontal node-flow rows (StateMachine, States, Clips, Blends/Layers, Transitions, Modifiers)
func _queue_canvas_redraw():
	if not is_instance_valid(canvas):
		return
	if canvas.is_visible_in_tree():
		_canvas_needs_redraw = false
		canvas.queue_redraw()
	else:
		_canvas_needs_redraw = true

func redraw_if_needed():
	if _canvas_needs_redraw and is_instance_valid(canvas) and canvas.is_visible_in_tree():
		_canvas_needs_redraw = false
		canvas.queue_redraw()

func _add_row_span(rows_by_key: Dictionary, row_order: Array, row_list: Array, row_key: String, type_key: String, type_label: String, display_name: String, state_id: String, f_idx: int):
	if not filter_flags.get(type_key, true):
		return
	if not rows_by_key.has(row_key):
		var row_dict := {"key": row_key, "type": type_key, "segments": []}
		rows_by_key[row_key] = row_dict
		row_order.append(row_key)
		row_list.append(row_dict)
	var segs: Array = rows_by_key[row_key].segments
	if not segs.is_empty() and segs[segs.size() - 1].end == f_idx - 1 and segs[segs.size() - 1].name == display_name:
		segs[segs.size() - 1].end = f_idx
	else:
		segs.append({
			"key": row_key + ":" + str(f_idx),
			"type": type_key,
			"type_label": type_label,
			"name": display_name,
			"state_id": state_id,
			"start": f_idx,
			"end": f_idx,
		})

func _get_modifier_info(actor) -> Array:
	var has_modifier := is_instance_valid(actor) and actor.modifier != null
	var mod_label := "PoseModifier"
	if has_modifier:
		var mparts := []
		if not actor.modifier.feet.is_empty(): mparts.append("FootIK")
		if actor.modifier.torso >= 0: mparts.append("Torso")
		if actor.modifier.look_bone >= 0: mparts.append("LookAtIK")
		if actor.modifier.get("mirror_active"): mparts.append("Mirror")
		if not mparts.is_empty():
			mod_label = "Modifier (" + "/".join(mparts) + ")"
	return [has_modifier, mod_label]

func _append_frame_to_rows(f: Dictionary, f_idx: int, actor = null, has_modifier: bool = false, mod_label: String = "PoseModifier"):
	if actor == null and is_instance_valid(studio):
		actor = studio.builder.actor
		var mi := _get_modifier_info(actor)
		has_modifier = bool(mi[0])
		mod_label = str(mi[1])
	var st: String = str(f.get("state", ""))
	var node_def: Dictionary = actor.graph.nodes.get(st, {}) if is_instance_valid(actor) else {}
	var sub_sm: String = str(f.get("sub_sm", node_def.get("group", "")))
	var clip_name: String = str(f.get("clip", st))
	var blend_mode: String = str(f.get("blend_mode", node_def.get("blend", {}).get("mode", "")))
	var selector_var: String = str(f.get("selector_var", node_def.get("selector", {}).get("var_id", "")))
	var layer_clip: String = str(f.get("layer_clip", node_def.get("layer", {}).get("clip", "")))
	var script_hook: String = str(f.get("script_hook", ""))
	if script_hook == "" and not node_def.is_empty():
		var sh: Dictionary = node_def.get("script", {})
		if not sh.is_empty():
			script_hook = ", ".join(sh.values())
	var winner: String = str(f.get("winner", ""))
	var rag_on: bool = bool(f.get("ragdoll", false))

	_add_row_span(_rows_by_key, _row_order, _cached_rows, "sm:root", "state_machine", "State Machine", "Root StateMachine", st, f_idx)
	if sub_sm != "":
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "subsm:" + sub_sm, "state_machine", "Sub-StateMachine", "Sub-SM: " + sub_sm, st, f_idx)
	if st != "":
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "state:" + st, "state_machine", "State", "State: " + st, st, f_idx)
	if clip_name != "":
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "clip:" + clip_name, "clip", "Clip Generator", "Clip: " + clip_name, st, f_idx)
	if selector_var != "":
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "sel:" + st, "generator", "ManualSelector", "Selector (" + selector_var + "): " + st, st, f_idx)
	if blend_mode != "":
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "blend:" + st, "blend", "Blend Generator", "Blend (" + blend_mode + "): " + st, st, f_idx)
	if layer_clip != "":
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "layer:" + st, "blend", "Layer Generator", "Layer: " + layer_clip, st, f_idx)
	if script_hook != "":
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "script:" + st, "script", "GDScript Behavior Hook", "GDScript: " + script_hook, st, f_idx)
	var bref_name: String = str(node_def.get("behavior_ref", ""))
	if bref_name != "":
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "bref:" + st, "behavior_ref", "Behavior Reference", "BehaviorRef: " + bref_name, st, f_idx)
	if winner != "":
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "trans:" + winner, "transition", "Transition Effect", "Transition: " + winner, st, f_idx)
	if rag_on:
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "mod:ragdoll", "modifier", "Ragdoll Physics", "PhysicsRagdoll (RigidBody)", st, f_idx)
	elif has_modifier:
		_add_row_span(_rows_by_key, _row_order, _cached_rows, "mod:rig", "modifier", "Modifier", mod_label, st, f_idx)

func get_filtered_rows() -> Array:
	if not _rows_dirty:
		return _cached_rows
	_rows_dirty = false
	_cached_rows = []
	_rows_by_key.clear()
	_row_order.clear()
	var frames := active_frame_list()
	if frames.is_empty():
		return _cached_rows

	var actor = studio.builder.actor if is_instance_valid(studio) else null
	var mi := _get_modifier_info(actor)
	var has_modifier := bool(mi[0])
	var mod_label := str(mi[1])
	for i in frames.size():
		_append_frame_to_rows(frames[i], i, actor, has_modifier, mod_label)
	return _cached_rows

func _update_ui():
	var info: Array = STATE_LABELS.get(playback_state, ["Ready", Color("4bd7af")])
	state_badge.text = info[0]
	state_badge.add_theme_color_override("font_color", info[1])

	var total := get_total_frames()
	var rate := float(take.header.get("rate", Engine.physics_ticks_per_second))
	var sec := float(current_frame) / maxf(1.0, rate)
	frame_label.text = "%d/%d (%.2fs)" % [current_frame, maxi(0, total - 1), sec]

	quick_scrubber.set_block_signals(true)
	quick_scrubber.max_value = maxi(0, total - 1)
	quick_scrubber.value = clampi(current_frame, 0, maxi(0, total - 1))
	quick_scrubber.set_block_signals(false)

	if playback_state == PlaybackState.SIMULATION_PLAYING or playback_state == PlaybackState.MOVIE_PLAYING:
		btn_sim.text = "❚❚"
	else:
		btn_sim.text = "▶"

	if is_recording():
		btn_record.text = "■ Rec"
		btn_record.modulate = Color("ff7684")
	elif is_movie_loaded():
		btn_record.text = "⏏"
		btn_record.modulate = Color("fde578")
	else:
		btn_record.text = "●"
		btn_record.modulate = Color.WHITE

	btn_movie_play.text = "❚❚" if playback_state == PlaybackState.MOVIE_PLAYING else "▶|"
	var can_step := total > 0
	for b in [btn_first, btn_prev, btn_next, btn_last]:
		b.disabled = not can_step
	btn_save_movie.disabled = take.frames.is_empty() or is_recording()
