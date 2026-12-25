extends CanvasLayer

# In-game Live Tuning HUD drawer for EzCloth simMesh -> Bone hair physics.
# Toggle with T (panel visibility) or V (3D simMesh wireframe overlay).

var targets: Dictionary = {} # label -> EzClothHair ref
var avatar_targets: Dictionary = {} # label -> Avatar ref
var selected := "BOTH"
var panel := PanelContainer.new()
var toggle_btn := Button.new()
var preset_btns: Dictionary = {}
var target_btns: Dictionary = {}
var sliders: Dictionary = {}
var val_labels: Dictionary = {}
var hair_sliders: Dictionary = {}
var hair_val_labels: Dictionary = {}
var chk_enabled := CheckBox.new()
var chk_overlay := CheckBox.new()
var telemetry := Label.new()
var _syncing := false

const SLIDER_SPECS := [
	["stiffness", "Stiffness", 0.10, 1.00, 0.01, "%.2f"],
	["lateral_stiffness", "Lateral Coupling", 0.00, 1.00, 0.01, "%.2f"],
	["bend_stiffness", "Bend Stiffness", 0.00, 1.00, 0.01, "%.2f"],
	["damping", "Damping", 0.005, 0.45, 0.005, "%.3f"],
	["local_range_scale", "Local Range", 0.20, 3.00, 0.05, "%.2f"],
	["local_range_stiffness", "Range Stiffness", 0.00, 1.00, 0.01, "%.2f"],
	["face_clearance_mm", "Face Clear (mm)", 1.00, 8.00, 0.25, "%.2f"],
	["gravity_scale", "Gravity", 0.00, 2.00, 0.05, "%.2f"],
	["wind_strength", "Wind Strength", 0.00, 2.50, 0.05, "%.2f"],
	["bang_alpha_stiff", "Bang Alpha Stiff", 0.00, 1.00, 0.02, "%.2f"],
	["bang_bend_stiffness", "Bang Bend", 0.20, 1.00, 0.02, "%.2f"],
	["bang_max_bend_deg", "Bang Angle °", 2.00, 75.00, 0.50, "%.1f"],
	["bang_lift", "Bang Lift", 0.00, 2.00, 0.05, "%.2f"],
	["side_wisp_scale", "Side Wisp", 0.00, 1.00, 0.05, "%.2f"],
	["iterations", "Iterations", 1.00, 6.00, 1.00, "%.0f"],
]

const HAIR_SLIDER_SPECS := [
	["bangs_opacity", "Bangs Opacity", 0.25, 1.00, 0.01, "%.2f"],
	["wisp_opacity", "Wisp Opacity", 0.15, 1.00, 0.01, "%.2f"],
	["wisp_softness", "Wisp Softness", 0.60, 2.20, 0.05, "%.2f"],
	["wisp_u_cutoff", "Wisp U Split", 0.25, 0.85, 0.02, "%.2f"],
	["rim_translucency", "Rim Glow", 0.00, 0.60, 0.02, "%.2f"],
	["lash_opacity", "Lash Opacity", 0.15, 1.00, 0.02, "%.2f"],
	["tip_softness", "Tip Softness", 0.00, 0.60, 0.02, "%.2f"],
]

func setup(hair_map: Dictionary, open_by_default := false, avatar_map: Dictionary = {}) -> void:
	targets = hair_map
	avatar_targets = avatar_map
	_build_ui()
	panel.visible = open_by_default
	sync_from_target()

func _style_box(bg: Color, border := Color("335170")) -> StyleBoxFlat:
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

func _build_ui() -> void:
	layer = 10
	toggle_btn.text = "T   EzCloth"
	toggle_btn.position = Vector2(996, 12)
	toggle_btn.custom_minimum_size = Vector2(132, 32)
	toggle_btn.focus_mode = Control.FOCUS_NONE
	toggle_btn.add_theme_stylebox_override("normal", _style_box(Color("112338ee"), Color("56efda")))
	toggle_btn.add_theme_color_override("font_color", Color("56efda"))
	toggle_btn.pressed.connect(toggle_panel)
	add_child(toggle_btn)

	panel.position = Vector2(822, 46)
	panel.custom_minimum_size = Vector2(308, 0)
	panel.add_theme_stylebox_override("panel", _style_box(Color("0b1524e6"), Color("3e658a")))
	add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 3)
	panel.add_child(vbox)

	var hdr := Label.new()
	hdr.text = "EZCLOTH  /  SIMMESH → BONE"
	hdr.add_theme_font_size_override("font_size", 13)
	hdr.modulate = Color("56efda")
	vbox.add_child(hdr)

	# Target selector row.
	var trow := HBoxContainer.new()
	trow.add_theme_constant_override("separation", 4)
	vbox.add_child(trow)
	for name in ["BOTH", "EVE", "TACHY"]:
		var b := Button.new()
		b.text = name
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_select_target.bind(name))
		trow.add_child(b)
		target_btns[name] = b
	_refresh_target_buttons()

	# Presets row.
	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 4)
	vbox.add_child(prow)
	for pname in ["Natural", "Silky", "Free Flow", "Stiff", "Wind Test"]:
		var b := Button.new()
		b.text = "Wind" if pname == "Wind Test" else pname
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 11)
		b.pressed.connect(apply_preset.bind(pname))
		prow.add_child(b)
		preset_btns[pname] = b

	# Checkboxes row.
	var crow := HBoxContainer.new()
	crow.add_theme_constant_override("separation", 10)
	vbox.add_child(crow)
	chk_enabled.text = "EzCloth ON"
	chk_enabled.focus_mode = Control.FOCUS_NONE
	chk_enabled.add_theme_font_size_override("font_size", 12)
	chk_enabled.toggled.connect(func(v: bool): _set_param("enabled", v))
	crow.add_child(chk_enabled)

	chk_overlay.text = "simMesh (V)"
	chk_overlay.focus_mode = Control.FOCUS_NONE
	chk_overlay.add_theme_font_size_override("font_size", 12)
	chk_overlay.toggled.connect(func(v: bool): _set_param("debug_sim_mesh", v))
	crow.add_child(chk_overlay)

	# Sliders.
	for spec in SLIDER_SPECS:
		var key: String = spec[0]
		var label_txt: String = spec[1]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var lbl := Label.new()
		lbl.text = label_txt
		lbl.custom_minimum_size = Vector2(108, 0)
		lbl.add_theme_font_size_override("font_size", 11)
		row.add_child(lbl)

		var sl := HSlider.new()
		sl.min_value = spec[2]
		sl.max_value = spec[3]
		sl.step = spec[4]
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sl.focus_mode = Control.FOCUS_NONE
		sl.value_changed.connect(_on_slider.bind(key, spec[5]))
		row.add_child(sl)

		var vlbl := Label.new()
		vlbl.custom_minimum_size = Vector2(40, 0)
		vlbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		vlbl.add_theme_font_size_override("font_size", 11)
		vlbl.modulate = Color("ffa85b")
		row.add_child(vlbl)

		vbox.add_child(row)
		sliders[key] = sl
		val_labels[key] = vlbl

	if not avatar_targets.is_empty():
		vbox.add_child(HSeparator.new())
		var hhdr := Label.new()
		hhdr.text = "HAIR WISPS  /  TRANSLUCENCY"
		hhdr.add_theme_font_size_override("font_size", 11)
		hhdr.modulate = Color("56efda")
		vbox.add_child(hhdr)
		var chk_off := CheckBox.new()
		chk_off.text = "반투명 OFF (Opaque)"
		chk_off.focus_mode = Control.FOCUS_NONE
		chk_off.add_theme_font_size_override("font_size", 11)
		chk_off.toggled.connect(func(v: bool):
			if _syncing:
				return
			for av in _active_avatars():
				av.set_hair_opaque_compare(v)
		)
		vbox.add_child(chk_off)
		for spec in HAIR_SLIDER_SPECS:
			var key: String = spec[0]
			var label_txt: String = spec[1]
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 6)
			var lbl := Label.new()
			lbl.text = label_txt
			lbl.custom_minimum_size = Vector2(108, 0)
			lbl.add_theme_font_size_override("font_size", 11)
			row.add_child(lbl)

			var sl := HSlider.new()
			sl.min_value = spec[2]
			sl.max_value = spec[3]
			sl.step = spec[4]
			sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			sl.focus_mode = Control.FOCUS_NONE
			sl.value_changed.connect(_on_hair_slider.bind(key, spec[5]))
			row.add_child(sl)

			var vlbl := Label.new()
			vlbl.custom_minimum_size = Vector2(40, 0)
			vlbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			vlbl.add_theme_font_size_override("font_size", 11)
			vlbl.modulate = Color("56efda")
			row.add_child(vlbl)

			vbox.add_child(row)
			hair_sliders[key] = sl
			hair_val_labels[key] = vlbl

	var sep := HSeparator.new()
	vbox.add_child(sep)
	telemetry.add_theme_font_size_override("font_size", 11)
	telemetry.modulate = Color("9cc4e4")
	vbox.add_child(telemetry)

func _active_list() -> Array:
	var out := []
	if selected == "BOTH":
		for h in targets.values():
			if h != null:
				out.append(h)
	else:
		var h = targets.get(selected)
		if h != null:
			out.append(h)
	return out

func _active_avatars() -> Array:
	var out := []
	if selected == "BOTH":
		for av in avatar_targets.values():
			if av != null:
				out.append(av)
	else:
		var av = avatar_targets.get(selected)
		if av != null:
			out.append(av)
	return out

func _refresh_target_buttons() -> void:
	for k in target_btns:
		var b: Button = target_btns[k]
		var active: bool = str(k) == selected
		b.add_theme_stylebox_override("normal", _style_box(Color("1c425e") if active else Color("101b2c"), Color("56efda") if active else Color("335170")))
		b.add_theme_font_size_override("font_size", 11)

func _select_target(name: String) -> void:
	selected = name
	_refresh_target_buttons()
	sync_from_target()

func _set_param(key: String, value: Variant) -> void:
	if _syncing:
		return
	for h in _active_list():
		h.params[key] = value

func _on_slider(value: float, key: String, fmt: String) -> void:
	if val_labels.has(key):
		val_labels[key].text = fmt % value
	if _syncing:
		return
	for h in _active_list():
		h.params[key] = int(value) if key == "iterations" else value

func _on_hair_slider(value: float, key: String, fmt: String) -> void:
	if hair_val_labels.has(key):
		hair_val_labels[key].text = fmt % value
	if _syncing:
		return
	for av in _active_avatars():
		if av.has_method("set_hair_material_param"):
			av.set_hair_material_param(key, value)

func apply_preset(preset_name: String) -> void:
	for h in _active_list():
		h.apply_preset(preset_name)
	sync_from_target()

func toggle_panel() -> void:
	panel.visible = not panel.visible

func toggle_overlay() -> void:
	var list := _active_list()
	if list.is_empty():
		return
	var next := not bool(list[0].params.debug_sim_mesh)
	for h in targets.values():
		if h != null:
			h.params.debug_sim_mesh = next
	_syncing = true
	chk_overlay.button_pressed = next
	_syncing = false

func sync_from_target() -> void:
	var list := _active_list()
	if list.is_empty():
		return
	var ref = list[0]
	_syncing = true
	chk_enabled.button_pressed = bool(ref.params.enabled)
	chk_overlay.button_pressed = bool(ref.params.debug_sim_mesh)
	for spec in SLIDER_SPECS:
		var key: String = spec[0]
		var v := float(ref.params[key])
		sliders[key].value = v
		val_labels[key].text = spec[5] % v
	var av_list := _active_avatars()
	if not av_list.is_empty() and not hair_sliders.is_empty():
		var aref = av_list[0]
		for spec in HAIR_SLIDER_SPECS:
			var hkey: String = spec[0]
			var hv := float(aref.hair_mat_params.get(hkey, 0.5))
			hair_sliders[hkey].value = hv
			hair_val_labels[hkey].text = spec[5] % hv
	_syncing = false

func _process(_dt: float) -> void:
	if not panel.visible:
		return
	var parts := 0
	var links := 0
	var bones := 0
	var min_gap := INF
	var peak := 0.0
	for h in _active_list():
		parts += h.particle_count()
		links += h.link_count()
		bones += h.bone_count()
		min_gap = minf(min_gap, h.min_face_gap())
		peak = maxf(peak, h.peak_motion())
	var gap_txt := "%.2f" % (min_gap * 1000.0) if is_finite(min_gap) else "--"
	telemetry.text = "%d pts  /  %d links  /  %d bones\nmin face gap: %s mm   peak: %.1f mm" % [parts, links, bones, gap_txt, peak * 1000.0]
