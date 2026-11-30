@tool
class_name PlayForgeClothStudioPanel
extends VBoxContainer

## Unified PlayForge Cloth Studio Bottom Panel (StaticMesh & SkeletalMesh).
## 4 Tabs:
##   1. Sections       — Multi-surface roles, Sim->Display target, Reduction, Explode Preview
##   2. Paint & Mask   — 3D Brush (X-mirror + Undo/Redo), Vertex Color RGBA import, Mask Texture, Gradient Fill
##   3. Physics & Motion — Fabric Presets, Live Solver Sliders, TransferMotion Ramp, Reference Bone
##   4. Preview & Debug — Editor Live Simulation, Test Wind, Show Sim Mesh, Overlay Toggles

signal overlay_refresh_requested()
signal import_mask_requested()

var _target_node: Node = null
var _updating_ui: bool = false

# Header controls
var _header_badge: Label = null
var _status_lbl: Label = null
var _tabs: TabContainer = null

# Tab 1: Sections
var _surface_opt: OptionButton = null
var _role_opt: OptionButton = null
var _sim_target_spin: SpinBox = null
var _reduction_spin: SpinBox = null
var _floating_chk: CheckBox = null
var _explode_slider: HSlider = null
var _explode_val_lbl: Label = null
var _section_stats_lbl: Label = null

# Tab 2: Paint & Mask
var paint_toggle: CheckButton = null
var mirror_x_toggle: CheckBox = null
var channel_opt: OptionButton = null
var value_spin: SpinBox = null
var radius_spin: SpinBox = null
var _fixed_alpha_spin: SpinBox = null
var _grad_axis_opt: OptionButton = null
var _grad_fixed_spin: SpinBox = null

# Tab 3: Physics & Motion
var _preset_opt: OptionButton = null
var _stretch_spin: SpinBox = null
var _bend_spin: SpinBox = null
var _damping_spin: SpinBox = null
var _friction_spin: SpinBox = null
var _stitch_overlap_spin: SpinBox = null
var _ramp_chk: CheckBox = null
var _ref_bone_opt: OptionButton = null

# Tab 4: Preview & Debug
var _live_sim_chk: CheckButton = null
var _test_wind_chk: CheckButton = null
var _sim_state_opt: OptionButton = null
var show_paint_overlay_chk: CheckBox = null
var show_sim_mesh_chk: CheckBox = null
var show_debug_links_chk: CheckBox = null
var _perf_lbl: Label = null


func _init() -> void:
	name = "PlayForge Cloth Studio"
	custom_minimum_size = Vector2(0, 178)
	_build_ui()


func _build_ui() -> void:
	# Header bar
	var hdr := HBoxContainer.new()
	add_child(hdr)

	_header_badge = Label.new()
	_header_badge.text = "[NO SELECTION]"
	hdr.add_child(_header_badge)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(spacer)

	var rebuild_btn := Button.new()
	rebuild_btn.text = "Rebuild"
	rebuild_btn.pressed.connect(_on_rebuild_pressed)
	hdr.add_child(rebuild_btn)

	var reset_btn := Button.new()
	reset_btn.text = "Reset Cloth"
	reset_btn.pressed.connect(_on_reset_pressed)
	hdr.add_child(reset_btn)

	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_tabs)

	_build_tab_sections()
	_build_tab_paint()
	_build_tab_physics()
	_build_tab_preview()

	_status_lbl = Label.new()
	_status_lbl.text = "PlayForgeCloth3D 또는 MeshInstance3D(Static / Skeletal)를 선택하세요."
	add_child(_status_lbl)


func _build_tab_sections() -> void:
	var box := VBoxContainer.new()
	box.name = "1. Sections"
	_tabs.add_child(box)

	var r1 := HBoxContainer.new()
	box.add_child(r1)
	r1.add_child(_make_lbl("Surface:"))
	_surface_opt = OptionButton.new()
	_surface_opt.item_selected.connect(func(_idx: int) -> void:
		_sync_section_controls_from_target()
		overlay_refresh_requested.emit()
	)
	r1.add_child(_surface_opt)

	var scan_btn := Button.new()
	scan_btn.text = "Scan Surfaces"
	scan_btn.pressed.connect(_on_scan_surfaces_pressed)
	r1.add_child(scan_btn)

	r1.add_child(_make_lbl("Role:"))
	_role_opt = OptionButton.new()
	_role_opt.add_item("RIGID (GPU 0ms)", ClothSectionConfig.SectionRole.RIGID)
	_role_opt.add_item("SIM_AND_RENDER", ClothSectionConfig.SectionRole.SIM_AND_RENDER)
	_role_opt.add_item("SIM_ONLY (Proxy)", ClothSectionConfig.SectionRole.SIM_ONLY)
	_role_opt.add_item("DEFORMED_BY_SIM", ClothSectionConfig.SectionRole.DEFORMED_BY_SIM)
	_role_opt.item_selected.connect(_on_section_param_changed)
	r1.add_child(_role_opt)

	r1.add_child(_make_lbl("Sim Target:"))
	_sim_target_spin = _make_spin(0.0, 32.0, 1.0, 0.0)
	_sim_target_spin.value_changed.connect(func(_v: float) -> void: _on_section_param_changed(0))
	r1.add_child(_sim_target_spin)

	var r2 := HBoxContainer.new()
	box.add_child(r2)
	r2.add_child(_make_lbl("Reduction Cell(m):"))
	_reduction_spin = _make_spin(0.0, 0.5, 0.005, 0.0)
	_reduction_spin.value_changed.connect(func(_v: float) -> void: _on_section_param_changed(0))
	r2.add_child(_reduction_spin)

	_floating_chk = CheckBox.new()
	_floating_chk.text = "Auto-Bind Floating Islands"
	_floating_chk.button_pressed = true
	_floating_chk.toggled.connect(func(_v: bool) -> void: _on_section_param_changed(0))
	r2.add_child(_floating_chk)

	r2.add_child(_make_lbl("Explode Preview:"))
	_explode_slider = HSlider.new()
	_explode_slider.min_value = 0.0
	_explode_slider.max_value = 0.25
	_explode_slider.step = 0.005
	_explode_slider.custom_minimum_size = Vector2(110, 0)
	_explode_slider.value_changed.connect(_on_explode_changed)
	r2.add_child(_explode_slider)

	_explode_val_lbl = _make_lbl("0.000m")
	r2.add_child(_explode_val_lbl)

	_section_stats_lbl = _make_lbl("Render: - | Proxy: - | Floating: -")
	box.add_child(_section_stats_lbl)


func _build_tab_paint() -> void:
	var box := VBoxContainer.new()
	box.name = "2. Paint & Mask"
	_tabs.add_child(box)

	var r1 := HBoxContainer.new()
	box.add_child(r1)

	paint_toggle = CheckButton.new()
	paint_toggle.text = "3D 브러시 페인트"
	paint_toggle.toggled.connect(func(_v: bool) -> void: overlay_refresh_requested.emit())
	r1.add_child(paint_toggle)

	mirror_x_toggle = CheckBox.new()
	mirror_x_toggle.text = "X-미러 대칭"
	r1.add_child(mirror_x_toggle)

	channel_opt = OptionButton.new()
	channel_opt.add_item("State (0=Fixed, 1=Move, 2=Invalid)", 0)
	channel_opt.add_item("MaxDistance (m)", 1)
	channel_opt.add_item("BackstopDistance (m)", 2)
	channel_opt.add_item("Stiffness (0.05..1)", 3)
	channel_opt.add_item("StitchWeight (0..1)", 4)
	r1.add_child(channel_opt)

	r1.add_child(_make_lbl("값:"))
	value_spin = _make_spin(0.0, 2.0, 0.01, 0.0)
	r1.add_child(value_spin)

	r1.add_child(_make_lbl("반경(m):"))
	radius_spin = _make_spin(0.01, 2.0, 0.01, 0.12)
	r1.add_child(radius_spin)

	var r2 := HBoxContainer.new()
	box.add_child(r2)

	r2.add_child(_make_lbl("Fixed Alpha <=:"))
	_fixed_alpha_spin = _make_spin(0.0, 1.0, 0.01, 0.05)
	r2.add_child(_fixed_alpha_spin)

	var vc_btn := Button.new()
	vc_btn.text = "Vertex Color 임포트"
	vc_btn.pressed.connect(_on_import_vertex_colors_pressed)
	r2.add_child(vc_btn)

	var tex_btn := Button.new()
	tex_btn.text = "RGBA 마스크 임포트"
	tex_btn.pressed.connect(func() -> void: import_mask_requested.emit())
	r2.add_child(tex_btn)

	r2.add_child(_make_lbl("Gradient 축:"))
	_grad_axis_opt = OptionButton.new()
	_grad_axis_opt.add_item("Top -> Bottom (-Y)", 0)
	_grad_axis_opt.add_item("Left -> Right (+X)", 1)
	_grad_axis_opt.add_item("Back -> Front (+Z)", 2)
	r2.add_child(_grad_axis_opt)

	r2.add_child(_make_lbl("Pin 비율:"))
	_grad_fixed_spin = _make_spin(0.01, 0.8, 0.01, 0.12)
	r2.add_child(_grad_fixed_spin)

	var grad_btn := Button.new()
	grad_btn.text = "Gradient 자동 핀"
	grad_btn.pressed.connect(_on_apply_gradient_pressed)
	r2.add_child(grad_btn)


func _build_tab_physics() -> void:
	var box := VBoxContainer.new()
	box.name = "3. Physics & Motion"
	_tabs.add_child(box)

	var r1 := HBoxContainer.new()
	box.add_child(r1)
	r1.add_child(_make_lbl("Preset:"))
	_preset_opt = OptionButton.new()
	for pname in ["Silk", "Cotton", "Leather", "HeavyCape", "Flag", "Curtain"]:
		_preset_opt.add_item(pname)
	r1.add_child(_preset_opt)

	var apply_preset_btn := Button.new()
	apply_preset_btn.text = "프리셋 적용"
	apply_preset_btn.pressed.connect(_on_apply_preset_pressed)
	r1.add_child(apply_preset_btn)

	r1.add_child(_make_lbl("Stretch:"))
	_stretch_spin = _make_spin(0.0, 1.0, 0.01, 0.98)
	_stretch_spin.value_changed.connect(func(_v: float) -> void: _on_physics_changed())
	r1.add_child(_stretch_spin)

	r1.add_child(_make_lbl("Bend:"))
	_bend_spin = _make_spin(0.0, 1.0, 0.01, 0.55)
	_bend_spin.value_changed.connect(func(_v: float) -> void: _on_physics_changed())
	r1.add_child(_bend_spin)

	r1.add_child(_make_lbl("Damp:"))
	_damping_spin = _make_spin(0.0, 20.0, 0.1, 3.0)
	_damping_spin.value_changed.connect(func(_v: float) -> void: _on_physics_changed())
	r1.add_child(_damping_spin)

	var r2 := HBoxContainer.new()
	box.add_child(r2)
	r2.add_child(_make_lbl("Friction:"))
	_friction_spin = _make_spin(0.0, 1.0, 0.05, 0.25)
	_friction_spin.value_changed.connect(func(_v: float) -> void: _on_physics_changed())
	r2.add_child(_friction_spin)

	r2.add_child(_make_lbl("Stitch Overlap(m):"))
	_stitch_overlap_spin = _make_spin(0.0, 0.2, 0.005, 0.0)
	_stitch_overlap_spin.value_changed.connect(func(_v: float) -> void: _on_physics_changed())
	r2.add_child(_stitch_overlap_spin)

	_ramp_chk = CheckBox.new()
	_ramp_chk.text = "TransferMotion 2-Point Ramp"
	_ramp_chk.button_pressed = true
	_ramp_chk.toggled.connect(func(_v: bool) -> void: _on_physics_changed())
	r2.add_child(_ramp_chk)

	r2.add_child(_make_lbl("Ref Bone (Skeletal):"))
	_ref_bone_opt = OptionButton.new()
	_ref_bone_opt.item_selected.connect(func(_i: int) -> void: _on_physics_changed())
	r2.add_child(_ref_bone_opt)


func _build_tab_preview() -> void:
	var box := VBoxContainer.new()
	box.name = "4. Preview & Debug"
	_tabs.add_child(box)

	var r1 := HBoxContainer.new()
	box.add_child(r1)

	_live_sim_chk = CheckButton.new()
	_live_sim_chk.text = "Editor Live Sim"
	_live_sim_chk.toggled.connect(_on_live_sim_toggled)
	r1.add_child(_live_sim_chk)

	_test_wind_chk = CheckButton.new()
	_test_wind_chk.text = "Test Wind (6 m/s)"
	_test_wind_chk.toggled.connect(_on_test_wind_toggled)
	r1.add_child(_test_wind_chk)

	r1.add_child(_make_lbl("LOD State:"))
	_sim_state_opt = OptionButton.new()
	_sim_state_opt.add_item("SIMULATE", 0)
	_sim_state_opt.add_item("BYPASS (Original GPU)", 1)
	_sim_state_opt.item_selected.connect(_on_sim_state_selected)
	r1.add_child(_sim_state_opt)

	var r2 := HBoxContainer.new()
	box.add_child(r2)

	show_paint_overlay_chk = CheckBox.new()
	show_paint_overlay_chk.text = "Paint Vertices"
	show_paint_overlay_chk.button_pressed = true
	show_paint_overlay_chk.toggled.connect(func(_v: bool) -> void: overlay_refresh_requested.emit())
	r2.add_child(show_paint_overlay_chk)

	show_sim_mesh_chk = CheckBox.new()
	show_sim_mesh_chk.text = "Show Sim Proxy Mesh"
	show_sim_mesh_chk.toggled.connect(_on_show_sim_mesh_toggled)
	r2.add_child(show_sim_mesh_chk)

	show_debug_links_chk = CheckBox.new()
	show_debug_links_chk.text = "Show Floating Islands & Stitch"
	show_debug_links_chk.toggled.connect(func(_v: bool) -> void: overlay_refresh_requested.emit())
	r2.add_child(show_debug_links_chk)

	_perf_lbl = _make_lbl("Perf: -")
	box.add_child(_perf_lbl)


func _make_lbl(p_text: String) -> Label:
	var l := Label.new()
	l.text = p_text
	return l


func _make_spin(p_min: float, p_max: float, p_step: float, p_val: float) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = p_min
	s.max_value = p_max
	s.step = p_step
	s.value = p_val
	return s


func set_status(p_text: String) -> void:
	if _status_lbl != null:
		_status_lbl.text = p_text


func get_selected_channel_name() -> String:
	match channel_opt.selected:
		0: return "state"
		1: return "max_distance"
		2: return "backstop_distance"
		3: return "stiffness"
		4: return "stitch_weight"
	return "state"


func get_selected_surface_index() -> int:
	if _target_node is MeshClothModifier3D:
		return (_target_node as MeshClothModifier3D).surface_index
	if _surface_opt != null and _surface_opt.selected >= 0:
		return _surface_opt.get_item_id(_surface_opt.selected)
	return 0


func set_target_node(p_node: Node) -> void:
	_target_node = p_node
	_updating_ui = true
	_surface_opt.clear()
	_ref_bone_opt.clear()
	_ref_bone_opt.add_item("(None / Root)", 0)

	if _target_node is PlayForgeCloth3D:
		var cloth := _target_node as PlayForgeCloth3D
		var orig_mesh := cloth.get_original_mesh()
		if cloth.cloth_asset == null and orig_mesh != null:
			cloth.cloth_asset = ClothAssetData.new()
			cloth.cloth_asset.scan_from_mesh(orig_mesh)
		if cloth.cloth_asset != null:
			cloth.cloth_asset.ensure_profile()
			for sec in cloth.cloth_asset.sections:
				if sec != null:
					_surface_opt.add_item("%d: %s" % [sec.surface_index, sec.surface_name], sec.surface_index)
		var sk := cloth.get_resolved_skeleton()
		if cloth.is_skeletal_mesh() and sk != null:
			_header_badge.text = "[SKELETAL MESH · %d Bones] %s" % [sk.get_bone_count(), cloth.name]
			for b in range(sk.get_bone_count()):
				_ref_bone_opt.add_item(sk.get_bone_name(b), b + 1)
				if cloth.cloth_asset != null and sk.get_bone_name(b) == cloth.cloth_asset.reference_bone_name:
					_ref_bone_opt.select(b + 1)
			_ref_bone_opt.disabled = false
		else:
			_header_badge.text = "[STATIC MESH] %s" % cloth.name
			_ref_bone_opt.disabled = true

		_live_sim_chk.button_pressed = cloth.editor_live_simulation
		show_sim_mesh_chk.button_pressed = cloth.show_sim_mesh
		_sim_state_opt.select(int(cloth.sim_state))
		_sync_section_controls_from_target()
		_sync_physics_controls_from_target()
		set_status("통합 Cloth 선택됨: %s | 3D 브러시(Ctrl+휠 반경, Undo/Redo) 및 섹션/프리셋 편집 가능" % cloth.name)
	elif _target_node is MeshClothModifier3D:
		var mod := _target_node as MeshClothModifier3D
		_header_badge.text = "[LEGACY SKELETAL MODIFIER] %s" % mod.name
		_surface_opt.add_item("%d: Surface_%d" % [mod.surface_index, mod.surface_index], mod.surface_index)
		_ref_bone_opt.disabled = true
		set_status("레거시 MeshClothModifier3D 선택됨: %s" % mod.name)
	else:
		_header_badge.text = "[NO SELECTION]"
		set_status("PlayForgeCloth3D 또는 MeshInstance3D를 선택하세요.")

	_updating_ui = false
	refresh_diagnostics()


func _sync_section_controls_from_target() -> void:
	if not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	if cloth.cloth_asset == null:
		return
	var sec := cloth.cloth_asset.get_section_config(get_selected_surface_index())
	if sec == null:
		return
	_updating_ui = true
	_role_opt.select(int(sec.role))
	_sim_target_spin.value = sec.sim_surface_index
	_reduction_spin.value = sec.reduction_cell_size
	_floating_chk.button_pressed = sec.auto_bind_floating_islands
	_explode_slider.value = sec.explode_preview_offset
	_explode_val_lbl.text = "%.3fm" % sec.explode_preview_offset
	_fixed_alpha_spin.value = sec.fixed_alpha_threshold
	_updating_ui = false
	refresh_diagnostics()


func _sync_physics_controls_from_target() -> void:
	if not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	if cloth.cloth_asset == null:
		return
	var p := cloth.cloth_asset.ensure_profile()
	_updating_ui = true
	_stretch_spin.value = p.stretch_stiffness
	_bend_spin.value = p.bend_stiffness
	_damping_spin.value = p.damping
	_friction_spin.value = p.contact_friction
	_stitch_overlap_spin.value = p.stitch_overlap_distance
	_ramp_chk.button_pressed = p.use_transfer_motion_ramp
	_updating_ui = false


func refresh_diagnostics() -> void:
	if _target_node is PlayForgeCloth3D:
		var cloth := _target_node as PlayForgeCloth3D
		var diag: Dictionary = cloth.get_diagnostics(get_selected_surface_index())
		if bool(diag.get("ok", false)):
			_section_stats_lbl.text = "Render: %d | Proxy: %d (%.0f%%) | Floating: %d | Stitch: %d | Deformed: %d" % [
				int(diag.get("render_vertex_count", 0)),
				int(diag.get("proxy_vertex_count", 0)),
				float(diag.get("reduction_ratio", 0.0)) * 100.0,
				int(diag.get("floating_island_count", 0)),
				int(diag.get("stitch_count", 0)),
				int(diag.get("deformed_surface_count", 0)),
			]
		else:
			_section_stats_lbl.text = "Render: - (RIGID 또는 미빌드)"
		var st := cloth.get_last_stats()
		if not st.is_empty():
			_perf_lbl.text = "Solve: %.3f ms | Upload: %.3f ms | Mode: %s" % [
				float(st.get("solve_ms", 0.0)),
				float(st.get("upload_ms", 0.0)),
				"Skeletal" if cloth.is_skeletal_mesh() else "Static",
			]


func _on_scan_surfaces_pressed() -> void:
	if not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	var mesh := cloth.get_original_mesh()
	if mesh == null:
		return
	if cloth.cloth_asset == null:
		cloth.cloth_asset = ClothAssetData.new()
	cloth.cloth_asset.scan_from_mesh(mesh)
	set_target_node(cloth)
	set_status("서피스 스캔 완료: %d개" % mesh.get_surface_count())


func _on_section_param_changed(_idx: int) -> void:
	if _updating_ui or not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	if cloth.cloth_asset == null:
		return
	var sec := cloth.cloth_asset.get_section_config(get_selected_surface_index())
	if sec == null:
		return
	sec.role = _role_opt.get_selected_id() as ClothSectionConfig.SectionRole
	sec.sim_surface_index = int(_sim_target_spin.value)
	sec.reduction_cell_size = float(_reduction_spin.value)
	sec.auto_bind_floating_islands = _floating_chk.button_pressed
	cloth.rebuild()
	refresh_diagnostics()
	overlay_refresh_requested.emit()


func _on_explode_changed(p_val: float) -> void:
	_explode_val_lbl.text = "%.3fm" % p_val
	if _updating_ui or not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	if cloth.cloth_asset == null:
		return
	var sec := cloth.cloth_asset.get_section_config(get_selected_surface_index())
	if sec != null:
		sec.explode_preview_offset = p_val
		cloth.sync_config_live()


func _on_import_vertex_colors_pressed() -> void:
	if not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	var mesh := cloth.get_original_mesh()
	if mesh == null or cloth.cloth_asset == null:
		return
	var sidx := get_selected_surface_index()
	var sec := cloth.cloth_asset.get_section_config(sidx)
	if sec == null:
		return
	sec.fixed_alpha_threshold = float(_fixed_alpha_spin.value)
	sec.use_vertex_color_import = true
	if sec.mask_data == null:
		sec.mask_data = ClothData.new()
	var ok := sec.mask_data.import_from_vertex_colors(mesh, sidx, sec.build_vertex_color_options(cloth.cloth_asset.solver_profile))
	if ok:
		cloth.sync_masks_from_asset(sidx)
		set_status("Vertex Color 임포트 완료 (Surface %d, %d 정점)" % [sidx, sec.mask_data.vertex_count])
		overlay_refresh_requested.emit()
	else:
		set_status("Surface %d에 Mesh.ARRAY_COLOR 버텍스 컬러가 없습니다." % sidx)


func _on_apply_gradient_pressed() -> void:
	if not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	var mesh := cloth.get_original_mesh()
	if mesh == null or cloth.cloth_asset == null:
		return
	var sidx := get_selected_surface_index()
	var cd := cloth.cloth_asset.ensure_section_mask(mesh, sidx)
	if cd == null:
		return
	var axis := Vector3(0.0, -1.0, 0.0)
	match _grad_axis_opt.selected:
		1: axis = Vector3(1.0, 0.0, 0.0)
		2: axis = Vector3(0.0, 0.0, 1.0)
	cd.fill_gradient(mesh, sidx, axis, "state", 0.0, 1.0, float(_grad_fixed_spin.value))
	cloth.sync_masks_from_asset(sidx)
	set_status("Gradient 자동 핀 적용 완료 (Surface %d)" % sidx)
	overlay_refresh_requested.emit()


func _on_apply_preset_pressed() -> void:
	if not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	if cloth.cloth_asset == null:
		return
	var pname := _preset_opt.get_item_text(_preset_opt.selected)
	cloth.cloth_asset.solver_profile = ClothSolverProfile.create_preset(pname)
	_sync_physics_controls_from_target()
	cloth.sync_config_live()
	set_status("프리셋 '%s' 적용 완료" % pname)


func _on_physics_changed() -> void:
	if _updating_ui or not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	if cloth.cloth_asset == null:
		return
	var p := cloth.cloth_asset.ensure_profile()
	p.stretch_stiffness = float(_stretch_spin.value)
	p.bend_stiffness = float(_bend_spin.value)
	p.damping = float(_damping_spin.value)
	p.contact_friction = float(_friction_spin.value)
	p.stitch_overlap_distance = float(_stitch_overlap_spin.value)
	p.use_transfer_motion_ramp = _ramp_chk.button_pressed
	if _ref_bone_opt.selected > 0:
		cloth.cloth_asset.reference_bone_name = _ref_bone_opt.get_item_text(_ref_bone_opt.selected)
	else:
		cloth.cloth_asset.reference_bone_name = ""
	cloth.sync_config_live()
	refresh_diagnostics()


func _on_live_sim_toggled(p_on: bool) -> void:
	if _updating_ui or not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	cloth.editor_live_simulation = p_on
	if p_on:
		cloth.rebuild()
	else:
		cloth.sim_state = PlayForgeCloth3D.SimState.BYPASS
		cloth.step_simulation(0.0, false)
		cloth.sim_state = PlayForgeCloth3D.SimState.SIMULATE
	refresh_diagnostics()


func _on_test_wind_toggled(p_on: bool) -> void:
	if not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	var w := cloth.get_cloth_world()
	if w != null:
		w.call("set_wind", Vector3(1.0, 0.1, -0.3).normalized(), 6.0 if p_on else 0.0, 0.35, 1.8, 0.35)


func _on_sim_state_selected(p_idx: int) -> void:
	if _updating_ui or not (_target_node is PlayForgeCloth3D):
		return
	var cloth := _target_node as PlayForgeCloth3D
	cloth.sim_state = p_idx as PlayForgeCloth3D.SimState
	cloth.step_simulation(0.0, false)
	refresh_diagnostics()


func _on_show_sim_mesh_toggled(p_on: bool) -> void:
	if _updating_ui or not (_target_node is PlayForgeCloth3D):
		return
	(_target_node as PlayForgeCloth3D).show_sim_mesh = p_on


func _on_rebuild_pressed() -> void:
	if _target_node is PlayForgeCloth3D:
		(_target_node as PlayForgeCloth3D).rebuild()
		refresh_diagnostics()
		overlay_refresh_requested.emit()
	elif _target_node is MeshClothModifier3D:
		(_target_node as MeshClothModifier3D).rebuild()


func _on_reset_pressed() -> void:
	if _target_node is PlayForgeCloth3D:
		(_target_node as PlayForgeCloth3D).reset_cloth()
	elif _target_node is MeshClothModifier3D:
		(_target_node as MeshClothModifier3D).reset_cloth()
