@tool
extends EditorPlugin

## PlayForge YEBIS Studio EditorPlugin: Preset switcher, A/B Split-Screen slider, and PassGraph status dock.

var _dock: VBoxContainer
var _status_label: Label
var _split_slider: HSlider
var _active_effect: YebisCompositorEffect


func _enter_tree() -> void:
	_build_dock()
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)


func _exit_tree() -> void:
	if _dock != null:
		remove_control_from_docks(_dock)
		_dock.queue_free()
		_dock = null


func _build_dock() -> void:
	_dock = VBoxContainer.new()
	_dock.name = "YEBIS Studio"

	var title := Label.new()
	title.text = "PlayForge YEBIS Studio (Zone A)"
	_dock.add_child(title)

	var preset_row := GridContainer.new()
	preset_row.columns = 2
	_dock.add_child(preset_row)

	var presets := {
		"Vanilla (OFF)": func(): return YebisProfile.create_preset_vanilla(),
		"Cinematic": func(): return YebisProfile.create_preset_cinematic(),
		"Glare / Flare": func(): return YebisProfile.create_preset_glare_showcase(),
		"N-Blade Bokeh": func(): return YebisProfile.create_preset_bokeh_showcase(),
		"Motion Blur": func(): return YebisProfile.create_preset_motion_showcase(),
		"Mobile Balanced": func(): return YebisProfile.create_preset_mobile_balanced(),
	}
	for label_txt in presets.keys():
		var btn := Button.new()
		btn.text = label_txt
		var factory: Callable = presets[label_txt]
		btn.pressed.connect(func(): _apply_preset(factory.call()))
		preset_row.add_child(btn)

	var split_lbl := Label.new()
	split_lbl.text = "A/B Split-Screen (Left Vanilla | Right YEBIS)"
	_dock.add_child(split_lbl)

	_split_slider = HSlider.new()
	_split_slider.min_value = 0.0
	_split_slider.max_value = 1.0
	_split_slider.step = 0.01
	_split_slider.value = 0.0
	_split_slider.value_changed.connect(_on_split_changed)
	_dock.add_child(_split_slider)

	_status_label = Label.new()
	_status_label.text = "Select a WorldEnvironment with YebisCompositorEffect."
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dock.add_child(_status_label)


func _find_active_yebis_effect() -> YebisCompositorEffect:
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return null
	for node in root.find_children("*", "WorldEnvironment", true, false):
		var we := node as WorldEnvironment
		if we != null and we.compositor != null:
			for fx in we.compositor.compositor_effects:
				if fx is YebisCompositorEffect:
					return fx
	return null


func _apply_preset(new_profile: YebisProfile) -> void:
	_active_effect = _find_active_yebis_effect()
	if _active_effect == null:
		_status_label.text = "No YebisCompositorEffect found in current edited scene."
		return
	if _split_slider != null:
		new_profile.split_compare_ratio = _split_slider.value
	_active_effect.profile = new_profile
	var passes := ", ".join(_active_effect.get_last_schedule_names())
	_status_label.text = "Preset applied | Tier=%d | Passes=[%s]" % [_active_effect.get_last_tier(), passes]


func _on_split_changed(val: float) -> void:
	_active_effect = _find_active_yebis_effect()
	if _active_effect != null and _active_effect.profile != null:
		_active_effect.profile.split_compare_ratio = val
