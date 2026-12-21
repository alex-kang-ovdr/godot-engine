extends CanvasLayer

# Fighting Game HUD + Live Motion Graph Inspector & Tuning Drawer (toggle with G).

const TEAL := Color("56efda")
const ORANGE := Color("ffa85b")
const GOLD := Color("ffd46b")
const RED := Color("ff5c6c")
const BLUE := Color("5caeff")

var eve_ref: Node3D
var tachy_ref: Node3D
var cam_ref = null
var panel := PanelContainer.new()
var toggle_btn := Button.new()
var root_motion_btn := Button.new()
var graph_box := VBoxContainer.new()
var cam_box := VBoxContainer.new()
var tab_graph_btn := Button.new()
var tab_cam_btn := Button.new()
var active_tab := "GRAPH"
var cam_toggle_btn := Button.new()
var cam_telemetry_lbl := Label.new()
var sliders: Dictionary = {}
var val_labels: Dictionary = {}
var cam_sliders: Dictionary = {}
var cam_val_labels: Dictionary = {}
var _syncing := false

# Top bars
var eve_hp_trail := ColorRect.new()
var eve_hp_fill := ColorRect.new()
var eve_post_fill := ColorRect.new()
var eve_stam_fill := ColorRect.new()
var eve_combo := Label.new()

var tachy_hp_trail := ColorRect.new()
var tachy_hp_fill := ColorRect.new()
var tachy_post_fill := ColorRect.new()
var tachy_stam_fill := ColorRect.new()
var tachy_combo := Label.new()

var timer_lbl := Label.new()
var mode_lbl := Label.new()
var score_lbl := Label.new()
var callout_lbl := Label.new()
var _callout_timer := 0.0

# Graph inspector widgets
var g_eve_state := Label.new()
var g_eve_hist := Label.new()
var g_eve_bar := Control.new()
var g_tachy_state := Label.new()
var g_tachy_hist := Label.new()
var g_tachy_bar := Control.new()

const TUNER_SPECS := [
	["anim_speed", "Anim Speed", 0.60, 1.60, 0.05, "%.2f"],
	["blend_scale", "Blend Scale", 0.30, 2.00, 0.05, "%.2f"],
	["cancel_open_shift", "Cancel Shift", -0.15, 0.15, 0.01, "%+.2f"],
	["parry_window", "Parry Window", 0.06, 0.30, 0.01, "%.2f"],
	["hitstop_scale", "Hitstop Scale", 0.00, 2.00, 0.10, "%.1f"],
	["root_motion_scale", "Root Scale", 0.00, 1.40, 0.05, "%.2f"],
]

const CAM_TUNER_SPECS := [
	["orbit_yaw_deg", "Orbit Yaw°", 0.0, 24.0, 0.5, "%.1f"],
	["zoom_strength", "Zoom", 0.0, 1.6, 0.05, "%.2f"],
	["dutch_roll_deg", "Dutch Roll°", 0.0, 10.0, 0.5, "%.1f"],
	["slowmo_rate", "Slow-Mo", 0.15, 1.0, 0.05, "%.2f"],
	["cam_damping", "Damping", 4.0, 18.0, 0.5, "%.1f"],
]

class TimelineBar extends Control:
	var active_range := Vector2(-1.0, -1.0)
	var cancel_range := Vector2(-1.0, -1.0)
	var iframe_range := Vector2(-1.0, -1.0)
	var cursor := 0.0
	func _draw() -> void:
		var sz := size
		draw_rect(Rect2(Vector2.ZERO, sz), Color("111d2e"), true)
		if iframe_range.y > iframe_range.x:
			draw_rect(Rect2(sz.x * iframe_range.x, 2, sz.x * (iframe_range.y - iframe_range.x), sz.y - 4), Color("3c82c4cc"), true)
		if cancel_range.y > cancel_range.x:
			draw_rect(Rect2(sz.x * cancel_range.x, 3, sz.x * (cancel_range.y - cancel_range.x), sz.y - 6), Color("56efda88"), true)
		if active_range.y > active_range.x:
			draw_rect(Rect2(sz.x * active_range.x, 1, sz.x * (active_range.y - active_range.x), sz.y - 2), Color("ff5c6cdd"), true)
		var cx := clampf(cursor, 0.0, 1.0) * sz.x
		draw_line(Vector2(cx, 0), Vector2(cx, sz.y), Color.WHITE, 2.0)

func setup(eve_f: Node3D, tachy_f: Node3D, tekken_cam_ref = null, open_graph := false) -> void:
	eve_ref = eve_f
	tachy_ref = tachy_f
	cam_ref = tekken_cam_ref
	layer = 9
	_build_top_hud()
	_build_graph_drawer()
	_build_footer()
	panel.visible = open_graph
	set_tab("GRAPH")
	sync_from_graph()

func _style(bg: Color, border := Color("335170")) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb

func _bar_bg(pos: Vector2, sz: Vector2, col := Color("0d1828e0")) -> ColorRect:
	var r := ColorRect.new()
	r.position = pos
	r.size = sz
	r.color = col
	add_child(r)
	return r

func _build_top_hud() -> void:
	# EVE (left)
	var ename := Label.new()
	ename.text = "EVE"
	ename.position = Vector2(26, 12)
	ename.add_theme_font_size_override("font_size", 18)
	ename.modulate = TEAL
	add_child(ename)
	_bar_bg(Vector2(26, 38), Vector2(420, 18))
	eve_hp_trail.position = Vector2(26, 38); eve_hp_trail.size = Vector2(420, 18); eve_hp_trail.color = Color("fff0c2"); add_child(eve_hp_trail)
	eve_hp_fill.position = Vector2(26, 38); eve_hp_fill.size = Vector2(420, 18); eve_hp_fill.color = Color("43d9ad"); add_child(eve_hp_fill)
	_bar_bg(Vector2(26, 60), Vector2(320, 7))
	eve_post_fill.position = Vector2(26, 60); eve_post_fill.size = Vector2(320, 7); eve_post_fill.color = GOLD; add_child(eve_post_fill)
	_bar_bg(Vector2(26, 70), Vector2(230, 5))
	eve_stam_fill.position = Vector2(26, 70); eve_stam_fill.size = Vector2(230, 5); eve_stam_fill.color = BLUE; add_child(eve_stam_fill)
	eve_combo.position = Vector2(26, 80); eve_combo.add_theme_font_size_override("font_size", 18); eve_combo.modulate = GOLD; add_child(eve_combo)

	# Center header
	var cbox := _bar_bg(Vector2(476, 14), Vector2(200, 62), Color("0b1524dc"))
	cbox.z_index = -1
	timer_lbl.position = Vector2(476, 14); timer_lbl.size = Vector2(200, 36)
	timer_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	timer_lbl.add_theme_font_size_override("font_size", 28)
	add_child(timer_lbl)
	mode_lbl.position = Vector2(476, 48); mode_lbl.size = Vector2(200, 18)
	mode_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mode_lbl.add_theme_font_size_override("font_size", 11); mode_lbl.modulate = TEAL
	add_child(mode_lbl)
	score_lbl.position = Vector2(476, 64); score_lbl.size = Vector2(200, 16)
	score_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score_lbl.add_theme_font_size_override("font_size", 11); score_lbl.modulate = ORANGE
	add_child(score_lbl)

	# TACHY (right, mirrored)
	var tname := Label.new()
	tname.text = "TACHY"
	tname.position = Vector2(706, 12); tname.size = Vector2(420, 22)
	tname.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tname.add_theme_font_size_override("font_size", 18)
	tname.modulate = ORANGE
	add_child(tname)
	_bar_bg(Vector2(706, 38), Vector2(420, 18))
	tachy_hp_trail.position = Vector2(706, 38); tachy_hp_trail.size = Vector2(420, 18); tachy_hp_trail.color = Color("fff0c2"); add_child(tachy_hp_trail)
	tachy_hp_fill.position = Vector2(706, 38); tachy_hp_fill.size = Vector2(420, 18); tachy_hp_fill.color = Color("f28d3b"); add_child(tachy_hp_fill)
	_bar_bg(Vector2(806, 60), Vector2(320, 7))
	tachy_post_fill.position = Vector2(806, 60); tachy_post_fill.size = Vector2(320, 7); tachy_post_fill.color = GOLD; add_child(tachy_post_fill)
	_bar_bg(Vector2(896, 70), Vector2(230, 5))
	tachy_stam_fill.position = Vector2(896, 70); tachy_stam_fill.size = Vector2(230, 5); tachy_stam_fill.color = BLUE; add_child(tachy_stam_fill)
	tachy_combo.position = Vector2(706, 80); tachy_combo.size = Vector2(420, 24)
	tachy_combo.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	tachy_combo.add_theme_font_size_override("font_size", 18); tachy_combo.modulate = GOLD; add_child(tachy_combo)

	# Big center callout
	callout_lbl.position = Vector2(276, 152); callout_lbl.size = Vector2(600, 56)
	callout_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	callout_lbl.add_theme_font_size_override("font_size", 36)
	callout_lbl.add_theme_color_override("font_outline_color", Color("091320"))
	callout_lbl.add_theme_constant_override("outline_size", 6)
	callout_lbl.visible = false
	add_child(callout_lbl)

func _build_graph_drawer() -> void:
	toggle_btn.text = "G   Graph"
	toggle_btn.position = Vector2(24, 108)
	toggle_btn.custom_minimum_size = Vector2(118, 30)
	toggle_btn.focus_mode = Control.FOCUS_NONE
	toggle_btn.add_theme_stylebox_override("normal", _style(Color("112338ee"), TEAL))
	toggle_btn.add_theme_color_override("font_color", TEAL)
	toggle_btn.add_theme_font_size_override("font_size", 12)
	toggle_btn.pressed.connect(toggle_graph)
	add_child(toggle_btn)

	root_motion_btn.position = Vector2(150, 108)
	root_motion_btn.custom_minimum_size = Vector2(164, 30)
	root_motion_btn.focus_mode = Control.FOCUS_NONE
	root_motion_btn.toggle_mode = true
	root_motion_btn.tooltip_text = "Use animation movement for walking, evades, sidesteps, dashes and attacks (M)"
	root_motion_btn.add_theme_font_size_override("font_size", 12)
	root_motion_btn.add_theme_stylebox_override("normal", _style(Color("2b2330ee"), ORANGE))
	root_motion_btn.add_theme_stylebox_override("pressed", _style(Color("173d47ee"), TEAL))
	root_motion_btn.add_theme_color_override("font_color", ORANGE)
	root_motion_btn.add_theme_color_override("font_pressed_color", TEAL)
	root_motion_btn.toggled.connect(_on_root_motion_toggled)
	add_child(root_motion_btn)

	panel.position = Vector2(20, 142)
	panel.custom_minimum_size = Vector2(276, 0)
	panel.add_theme_stylebox_override("panel", _style(Color("0b1524cc"), Color("3e658a")))
	add_child(panel)

	var root_vbox := VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 6)
	panel.add_child(root_vbox)

	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	tab_graph_btn.text = "GRAPH"
	tab_graph_btn.focus_mode = Control.FOCUS_NONE
	tab_graph_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_graph_btn.add_theme_font_size_override("font_size", 11)
	tab_graph_btn.pressed.connect(set_tab.bind("GRAPH"))
	tabs.add_child(tab_graph_btn)
	tab_cam_btn.text = "CAMERA"
	tab_cam_btn.focus_mode = Control.FOCUS_NONE
	tab_cam_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_cam_btn.add_theme_font_size_override("font_size", 11)
	tab_cam_btn.pressed.connect(set_tab.bind("CAMERA"))
	tabs.add_child(tab_cam_btn)
	root_vbox.add_child(tabs)

	graph_box.add_theme_constant_override("separation", 4)
	root_vbox.add_child(graph_box)
	var vbox := graph_box

	var hdr := Label.new()
	hdr.text = "MOTION GRAPH  /  LIVE TUNING"
	hdr.add_theme_font_size_override("font_size", 12); hdr.modulate = TEAL
	vbox.add_child(hdr)

	g_eve_state.add_theme_font_size_override("font_size", 11); g_eve_state.modulate = TEAL
	vbox.add_child(g_eve_state)
	g_eve_bar = TimelineBar.new(); g_eve_bar.custom_minimum_size = Vector2(290, 14); vbox.add_child(g_eve_bar)
	g_eve_hist.add_theme_font_size_override("font_size", 10); g_eve_hist.modulate = Color("9cc4e4"); g_eve_hist.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(g_eve_hist)

	g_tachy_state.add_theme_font_size_override("font_size", 11); g_tachy_state.modulate = ORANGE
	vbox.add_child(g_tachy_state)
	g_tachy_bar = TimelineBar.new(); g_tachy_bar.custom_minimum_size = Vector2(290, 14); vbox.add_child(g_tachy_bar)
	g_tachy_hist.add_theme_font_size_override("font_size", 10); g_tachy_hist.modulate = Color("c9b8a8"); g_tachy_hist.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(g_tachy_hist)

	var legend := Label.new()
	legend.text = "RED=Active  TEAL=Cancel  BLUE=iFrame/Step"
	legend.add_theme_font_size_override("font_size", 10); legend.modulate = Color("8aa6c1")
	vbox.add_child(legend)
	vbox.add_child(HSeparator.new())

	for spec in TUNER_SPECS:
		var key: String = spec[0]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var lbl := Label.new()
		lbl.text = str(spec[1]); lbl.custom_minimum_size = Vector2(96, 0)
		lbl.add_theme_font_size_override("font_size", 11)
		row.add_child(lbl)
		var sl := HSlider.new()
		sl.min_value = float(spec[2]); sl.max_value = float(spec[3]); sl.step = float(spec[4])
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sl.focus_mode = Control.FOCUS_NONE
		sl.value_changed.connect(_on_slider.bind(key, str(spec[5])))
		row.add_child(sl)
		var vlbl := Label.new()
		vlbl.custom_minimum_size = Vector2(42, 0)
		vlbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		vlbl.add_theme_font_size_override("font_size", 11); vlbl.modulate = ORANGE
		row.add_child(vlbl)
		vbox.add_child(row)
		sliders[key] = sl
		val_labels[key] = vlbl

	# CAMERA tab inside the same G drawer
	cam_box.add_theme_constant_override("separation", 5)
	cam_box.visible = false
	root_vbox.add_child(cam_box)
	var chdr := Label.new()
	chdr.text = "TEKKEN 3D CAMERA  /  LIVE TUNING"
	chdr.add_theme_font_size_override("font_size", 12); chdr.modulate = TEAL
	cam_box.add_child(chdr)
	cam_telemetry_lbl.text = "EVENT: NEUTRAL\nYAW: +0.0°   FOV: 31.0°\nDIST: 5.30m  SLOWMO: 1.00x"
	cam_telemetry_lbl.add_theme_font_size_override("font_size", 11); cam_telemetry_lbl.modulate = Color("d8ebff")
	cam_box.add_child(cam_telemetry_lbl)
	cam_toggle_btn.text = "Tekken Cam: ON"
	cam_toggle_btn.focus_mode = Control.FOCUS_NONE
	cam_toggle_btn.add_theme_font_size_override("font_size", 11)
	cam_toggle_btn.pressed.connect(_on_cam_toggle)
	cam_box.add_child(cam_toggle_btn)
	cam_box.add_child(HSeparator.new())
	for spec in CAM_TUNER_SPECS:
		var key: String = spec[0]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var lbl := Label.new()
		lbl.text = str(spec[1]); lbl.custom_minimum_size = Vector2(96, 0)
		lbl.add_theme_font_size_override("font_size", 11)
		row.add_child(lbl)
		var sl := HSlider.new()
		sl.min_value = float(spec[2]); sl.max_value = float(spec[3]); sl.step = float(spec[4])
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sl.focus_mode = Control.FOCUS_NONE
		sl.value_changed.connect(_on_cam_slider.bind(key, str(spec[5])))
		row.add_child(sl)
		var vlbl := Label.new()
		vlbl.custom_minimum_size = Vector2(42, 0)
		vlbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		vlbl.add_theme_font_size_override("font_size", 11); vlbl.modulate = ORANGE
		row.add_child(vlbl)
		cam_box.add_child(row)
		cam_sliders[key] = sl
		cam_val_labels[key] = vlbl

func _build_footer() -> void:
	var bg := _bar_bg(Vector2(0, 682), Vector2(1152, 38), Color("091320d8"))
	bg.z_index = -1
	var foot := Label.new()
	foot.text = "A/D Move · W/S Sidestep · J Light · K Heavy · Space Guard/Parry · L Evade · M Root Motion · C Cam · G Graph/Cam · T Hair · F1 Mode · R Rematch"
	foot.position = Vector2(0, 690); foot.size = Vector2(1152, 24)
	foot.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	foot.add_theme_font_size_override("font_size", 11)
	foot.modulate = Color("c5daf0")
	add_child(foot)

func set_tab(tab_name: String) -> void:
	active_tab = "CAMERA" if tab_name.to_upper() == "CAMERA" else "GRAPH"
	graph_box.visible = (active_tab == "GRAPH")
	cam_box.visible = (active_tab == "CAMERA")
	tab_graph_btn.add_theme_stylebox_override("normal", _style(Color("1c3a57") if active_tab == "GRAPH" else Color("0f1d2e"), TEAL if active_tab == "GRAPH" else Color("335170")))
	tab_cam_btn.add_theme_stylebox_override("normal", _style(Color("1c3a57") if active_tab == "CAMERA" else Color("0f1d2e"), TEAL if active_tab == "CAMERA" else Color("335170")))
	sync_from_graph()

func toggle_root_motion() -> void:
	root_motion_btn.button_pressed = not root_motion_btn.button_pressed

func _on_root_motion_toggled(enabled: bool) -> void:
	for fighter in [eve_ref, tachy_ref]:
		fighter.graph.root_motion_enabled = enabled
	_sync_root_motion()

func _sync_root_motion() -> void:
	var enabled: bool = eve_ref.graph.root_motion_enabled
	root_motion_btn.set_pressed_no_signal(enabled)
	root_motion_btn.text = "M   Root Motion: ON" if enabled else "M   Root Motion: OFF"
	sliders["root_motion_scale"].editable = enabled

func _on_cam_toggle() -> void:
	if cam_ref == null:
		return
	cam_ref.params.enabled = not bool(cam_ref.params.enabled)
	sync_from_graph()

func _on_cam_slider(value: float, key: String, fmt: String) -> void:
	if cam_val_labels.has(key):
		cam_val_labels[key].text = fmt % value
	if _syncing or cam_ref == null:
		return
	cam_ref.params[key] = value

func _on_slider(value: float, key: String, fmt: String) -> void:
	if val_labels.has(key):
		val_labels[key].text = fmt % value
	if _syncing:
		return
	for f in [eve_ref, tachy_ref]:
		if f and f.graph:
			f.graph.tuning[key] = value

func sync_from_graph() -> void:
	if not eve_ref or not eve_ref.graph:
		return
	_syncing = true
	_sync_root_motion()
	for spec in TUNER_SPECS:
		var k: String = spec[0]
		var v: float = float(eve_ref.graph.tuning.get(k, 1.0))
		sliders[k].value = v
		val_labels[k].text = str(spec[5]) % v
	if cam_ref != null:
		var en: bool = bool(cam_ref.params.enabled)
		cam_toggle_btn.text = "Tekken Cam: ON" if en else "Tekken Cam: OFF (2.5D)"
		cam_toggle_btn.add_theme_stylebox_override("normal", _style(Color("173d47") if en else Color("2b2330"), TEAL if en else ORANGE))
		for spec in CAM_TUNER_SPECS:
			var ck: String = spec[0]
			var cv: float = float(cam_ref.params.get(ck, 1.0))
			cam_sliders[ck].value = cv
			cam_val_labels[ck].text = str(spec[5]) % cv
	_syncing = false

func toggle_graph() -> void:
	panel.visible = not panel.visible

func show_callout(text: String, color: Color, dur := 1.0) -> void:
	callout_lbl.text = text
	callout_lbl.modulate = color
	callout_lbl.visible = true
	_callout_timer = dur

func _update_bar(bar: TimelineBar, fighter: Node3D) -> void:
	var g = fighter.graph
	var nd: Dictionary = g.current_node()
	var info: Dictionary = g.phase_info()
	var dur: float = maxf(0.05, float(info.dur))
	var spd: float = maxf(0.35, float(info.spd))
	bar.cursor = float(info.norm_time)
	bar.active_range = Vector2(-1, -1)
	bar.cancel_range = Vector2(-1, -1)
	bar.iframe_range = Vector2(-1, -1)
	if nd.has("active"):
		var a: Array = nd.active
		bar.active_range = Vector2(clampf(float(a[0]) / spd / dur, 0, 1), clampf(float(a[1]) / spd / dur, 0, 1))
	if nd.has("cancel"):
		var c: Array = nd.cancel
		var sh: float = float(g.tuning.cancel_open_shift)
		bar.cancel_range = Vector2(clampf((float(c[0]) / spd + sh) / dur, 0, 1), clampf((float(c[1]) / spd + 0.08) / dur, 0, 1))
	if nd.has("iframe"):
		var ifr: Array = nd.iframe
		bar.iframe_range = Vector2(clampf(float(ifr[0]) / spd / dur, 0, 1), clampf(float(ifr[1]) / spd / dur, 0, 1))
	elif nd.has("sidestep_win"):
		var sw: Array = nd.sidestep_win
		bar.iframe_range = Vector2(clampf(float(sw[0]) / spd / dur, 0, 1), clampf(float(sw[1]) / spd / dur, 0, 1))
	bar.queue_redraw()

func update_state(match_timer: float, mode_name: String, score_txt: String, dt: float) -> void:
	if not eve_ref or not tachy_ref:
		return
	var ew: float = clampf(eve_ref.hp / 100.0, 0.0, 1.0) * 420.0
	var etw: float = clampf(eve_ref.trail_hp / 100.0, 0.0, 1.0) * 420.0
	eve_hp_fill.size.x = ew
	eve_hp_trail.size.x = etw
	eve_post_fill.size.x = clampf(eve_ref.posture / 100.0, 0.0, 1.0) * 320.0
	eve_stam_fill.size.x = clampf(eve_ref.stamina / 100.0, 0.0, 1.0) * 230.0
	eve_combo.text = ("%d HIT COMBO!" % eve_ref.combo_count) if eve_ref.combo_count >= 2 else ""

	var tw: float = clampf(tachy_ref.hp / 100.0, 0.0, 1.0) * 420.0
	var ttw: float = clampf(tachy_ref.trail_hp / 100.0, 0.0, 1.0) * 420.0
	tachy_hp_fill.position.x = 706.0 + (420.0 - tw); tachy_hp_fill.size.x = tw
	tachy_hp_trail.position.x = 706.0 + (420.0 - ttw); tachy_hp_trail.size.x = ttw
	tachy_post_fill.position.x = 806.0 + (320.0 - clampf(tachy_ref.posture / 100.0, 0.0, 1.0) * 320.0)
	tachy_post_fill.size.x = clampf(tachy_ref.posture / 100.0, 0.0, 1.0) * 320.0
	tachy_stam_fill.position.x = 896.0 + (230.0 - clampf(tachy_ref.stamina / 100.0, 0.0, 1.0) * 230.0)
	tachy_stam_fill.size.x = clampf(tachy_ref.stamina / 100.0, 0.0, 1.0) * 230.0
	tachy_combo.text = ("%d HIT COMBO!" % tachy_ref.combo_count) if tachy_ref.combo_count >= 2 else ""

	timer_lbl.text = "%02d" % int(ceilf(maxf(0.0, match_timer)))
	mode_lbl.text = mode_name
	score_lbl.text = score_txt

	if _callout_timer > 0.0:
		_callout_timer -= dt
		if _callout_timer <= 0.0:
			callout_lbl.visible = false

	if panel.visible:
		if active_tab == "CAMERA" and cam_ref != null:
			var tm: Dictionary = cam_ref.telemetry()
			cam_telemetry_lbl.text = "EVENT: %s\nYAW: %+.1f°   FOV: %.1f°\nDIST: %.2fm  SLOWMO: %.2fx" % [
				str(tm.event), float(tm.yaw_deg), float(tm.fov), float(tm.dist), float(tm.time_scale)
			]
		else:
			var ei: Dictionary = eve_ref.graph.phase_info()
			var ti: Dictionary = tachy_ref.graph.phase_info()
			g_eve_state.text = "EVE   %s  [%s]" % [eve_ref.graph.state, str(ei.phase)]
			g_eve_hist.text = eve_ref.graph.transition_summary()
			_update_bar(g_eve_bar as TimelineBar, eve_ref)
			g_tachy_state.text = "TACHY %s  [%s]" % [tachy_ref.graph.state, str(ti.phase)]
			g_tachy_hist.text = tachy_ref.graph.transition_summary()
			_update_bar(g_tachy_bar as TimelineBar, tachy_ref)
