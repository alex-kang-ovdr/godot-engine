extends "sparrow_rogue.gd"

const ParagonTen = preload("res://scripts/paragon_ten.gd")

func _switch_character(idx: int) -> bool:
	if idx < 0 or idx >= _catalog.size():
		return false
	var hero := str(_catalog[idx].id).get_slice("_", 0)
	var path := "res://local/paragon_motions/" + hero + ".motion.json"
	_motion_path = _resolve_motion_path()
	if _motion_path.is_empty() and not FileAccess.file_exists(path):
		_motion_path = super._resolve_motion_path()
	_include_weapon_sections = _motion_path.is_empty()
	return super._switch_character(idx)

func _resolve_motion_path() -> String:
	return super._resolve_motion_path() if "--motion" in OS.get_cmdline_user_args() else ""

func _ready() -> void:
	sparrow = ParagonTen.new()
	super._ready()
	get_window().title = "MotionStudio · Paragon / TEN Cloth"

func _setup_ui() -> void:
	# The studio replaces its initial controls with the labelled slider rows.
	var placeholders := [pin_slider, pin_val, mid_slider, mid_val, free_slider, free_val,
		max_slider, max_val, paint_alpha_slider, paint_alpha_val, brush_rad_slider, brush_rad_val]
	super._setup_ui()
	for control in placeholders:
		if is_instance_valid(control) and not control.get_parent():
			control.free()
	mode_opt.select(VIEW_SURFACE)
	# Keep the camera, material controls and tuning panel inside 1152 px.
	var actions := sim_method_opt.get_parent()
	toast_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toast_label.clip_text = true
	for option in [light_opt, view_mode_opt, tonemap_toggle]:
		option.reparent(actions)
	for option in [char_opt, mode_opt, clip_opt, cam_opt, sim_toggle, simmesh_opt,
			bones_toggle, collider_toggle, strap_toggle, paragon_toggle, tuning_toggle,
			light_opt, view_mode_opt, tonemap_toggle]:
		option.add_theme_font_size_override("font_size", 13)
	clip_opt.fit_to_longest_item = false
	clip_opt.custom_minimum_size.x = 239
	clip_opt.clip_text = true
	tuning_toggle.button_pressed = false
	sim_method_opt.set_item_text(0, "TEN · 60 Hz")
	sim_method_opt.disabled = true
	# TEN uses one fixed step, profile motion transfer and local range
	# constraints. Keep controls which tune the imported profile editable.
	_spring_checks.enableDistance.disabled = true
	for key in _spring_sliders:
		if key.begins_with("distance") or key in ["stiffness", "worldDampingLocation", "worldDampingRotation", "subSteps"]:
			_spring_sliders[key][0].editable = false

func _draw_all() -> void:
	super._draw_all()
	if not _loaded:
		return
	var model := sparrow as ParagonTen
	var total := model.sim_rest.size()
	var elapsed := model.main_ns * 0.001
	stats_line2.text = "TEN · 60 Hz  |  Physics %.2f µs  |  %.2f µs / 1,000 particles  |  Rails %.2f µs" % [
		elapsed, elapsed * 1000.0 / total, model.rails_ns * 0.001]
