@tool
extends VBoxContainer

# KawaiiPhysics Inspector Dock Panel (owned by optional `motion_studio_kawaii` addon).
# Mounted into MotionStudio Core's right_tabs via MotionExtensionRegistry.

const KawaiiCodec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const KawaiiModScript := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")

var studio
var _kp_mod_picker: OptionButton
var _kp_status_lbl: Label
var _kp_limit_picker: OptionButton
var _kp_limit_type: OptionButton
var _kp_limit_bone: LineEdit
var _kp_limit_r: SpinBox
var _kp_limit_r0: SpinBox
var _kp_limit_r1: SpinBox
var _kp_limit_len: SpinBox
var _kp_sync_picker: OptionButton
var _kp_sync_bone: LineEdit
var _kp_sync_targets: LineEdit
var _kp_sync_inc_child: CheckBox
var _kp_sync_gx: SpinBox
var _kp_sync_gy: SpinBox
var _kp_sync_gz: SpinBox
var _kp_sync_dx: OptionButton
var _kp_sync_dy: OptionButton
var _kp_sync_dz: OptionButton
var _kp_sync_atten: CheckBox
var _kp_sync_inner: SpinBox
var _kp_sync_outer: SpinBox
var _kp_sync_rate: SpinBox
var _kp_xpbd_comp: OptionButton
var _kp_xpbd_before: SpinBox
var _kp_xpbd_after: SpinBox
var _kp_xpbd_dummy: CheckBox
var _kp_xpbd_subdiv: SpinBox
var _kp_xpbd_fb: SpinBox
var _kp_xpbd_auto_net: CheckBox
var _kp_xpbd_closed: CheckBox
var _kp_pair_b1: LineEdit
var _kp_pair_b2: LineEdit
var _kp_pair_ovr: CheckBox
var _kp_pair_comp: OptionButton
var _kp_pair_ex_sub: CheckBox
var _kp_pair_tree: Tree
var _kp_suppress_cb: bool = false

static func build_panel(owner_studio) -> Control:
	var panel := new()
	panel.setup(owner_studio)
	return panel

static func refresh_panel(panel: Control, owner_studio) -> void:
	if is_instance_valid(panel) and panel.has_method("refresh_inspector"):
		panel.studio = owner_studio
		panel.refresh_inspector()

func _header(parent: Control, text: String, color := "78dec7") -> Label:
	var l := Label.new()
	l.text = text
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.add_theme_color_override("font_color", Color(color))
	l.add_theme_font_size_override("font_size", 13)
	parent.add_child(l)
	return l

func _kp_make_spin(min_v: float, max_v: float, step_v: float, val: float) -> SpinBox:
	var sp := SpinBox.new()
	sp.min_value = min_v
	sp.max_value = max_v
	sp.step = step_v
	sp.value = val
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp.custom_minimum_size = Vector2(0, 22)
	return sp

func _kp_make_dir_opt() -> OptionButton:
	var ob := OptionButton.new()
	ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ob.custom_minimum_size = Vector2(0, 22)
	for d in KawaiiCodec.SYNC_DIRECTIONS:
		ob.add_item(str(d))
	return ob

func _kp_make_comp_opt() -> OptionButton:
	var ob := OptionButton.new()
	ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ob.custom_minimum_size = Vector2(0, 22)
	for c in KawaiiCodec.COMPLIANCE_TYPES:
		ob.add_item(str(c))
	return ob

func _kp_row(parent: Control, label_text: String, ctrl: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	var l := Label.new()
	l.text = label_text
	l.custom_minimum_size = Vector2(76, 0)
	l.clip_text = true
	l.add_theme_font_size_override("font_size", 11)
	row.add_child(l)
	row.add_child(ctrl)
	parent.add_child(row)
	return row

func setup(owner_studio) -> void:
	studio = owner_studio
	name = "KawaiiPhysics"
	add_theme_constant_override("separation", 4)
	_header(self, "KawaiiPhysics v6 · Limits / SyncBone / XPBD")

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 5)
	scroll.add_child(body)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 4)
	_kp_mod_picker = OptionButton.new()
	_kp_mod_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kp_mod_picker.item_selected.connect(func(_i): refresh_inspector())
	top_row.add_child(_kp_mod_picker)
	var btn_add_mod := Button.new()
	btn_add_mod.text = "+Mod"
	btn_add_mod.pressed.connect(_on_kp_add_modifier)
	top_row.add_child(btn_add_mod)
	var btn_rst := Button.new()
	btn_rst.text = "Reset"
	btn_rst.pressed.connect(func():
		var km = studio.get_active_kawaii_modifier() if studio != null else null
		if is_instance_valid(km):
			km.call("reset_dynamics"))
	top_row.add_child(btn_rst)
	body.add_child(top_row)

	_kp_status_lbl = Label.new()
	_kp_status_lbl.text = "모디파이어 없음"
	_kp_status_lbl.clip_text = true
	_kp_status_lbl.add_theme_color_override("font_color", Color("9fb6cc"))
	_kp_status_lbl.add_theme_font_size_override("font_size", 11)
	body.add_child(_kp_status_lbl)

	# 1. Collision Limits
	_header(body, "Collision Limits (TaperedCapsule 지원)", "fb923c")
	var lim_bar := HBoxContainer.new()
	lim_bar.add_theme_constant_override("separation", 4)
	_kp_limit_picker = OptionButton.new()
	_kp_limit_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kp_limit_picker.item_selected.connect(func(_i): _load_kp_limit_fields())
	lim_bar.add_child(_kp_limit_picker)
	var btn_add_lim := Button.new()
	btn_add_lim.text = "+Limit"
	btn_add_lim.pressed.connect(_on_kp_add_limit)
	lim_bar.add_child(btn_add_lim)
	var btn_del_lim := Button.new()
	btn_del_lim.text = "-Del"
	btn_del_lim.pressed.connect(_on_kp_del_limit)
	lim_bar.add_child(btn_del_lim)
	body.add_child(lim_bar)

	_kp_limit_type = OptionButton.new()
	_kp_limit_type.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for lt in KawaiiCodec.LIMIT_TYPES:
		_kp_limit_type.add_item(str(lt))
	_kp_limit_type.item_selected.connect(func(_i): _apply_kp_limit_fields())
	_kp_row(body, "Type", _kp_limit_type)

	_kp_limit_bone = LineEdit.new()
	_kp_limit_bone.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kp_limit_bone.placeholder_text = "DrivingBone"
	_kp_limit_bone.text_submitted.connect(func(_t): _apply_kp_limit_fields())
	_kp_row(body, "DrivingBone", _kp_limit_bone)

	_kp_limit_r = _kp_make_spin(0.0, 200.0, 0.5, 5.0)
	_kp_limit_r.value_changed.connect(func(_v): _apply_kp_limit_fields())
	_kp_row(body, "Radius (cm)", _kp_limit_r)

	_kp_limit_r0 = _kp_make_spin(0.0, 200.0, 0.5, 5.0)
	_kp_limit_r0.value_changed.connect(func(_v): _apply_kp_limit_fields())
	_kp_row(body, "Radius0 +Z", _kp_limit_r0)

	_kp_limit_r1 = _kp_make_spin(0.0, 200.0, 0.5, 3.0)
	_kp_limit_r1.value_changed.connect(func(_v): _apply_kp_limit_fields())
	_kp_row(body, "Radius1 -Z", _kp_limit_r1)

	_kp_limit_len = _kp_make_spin(0.0, 300.0, 0.5, 10.0)
	_kp_limit_len.value_changed.connect(func(_v): _apply_kp_limit_fields())
	_kp_row(body, "Length (cm)", _kp_limit_len)

	# 2. SyncBone
	_header(body, "SyncBone (본 기반 절차적 밀어내기)", "22d3ee")
	var sync_bar := HBoxContainer.new()
	sync_bar.add_theme_constant_override("separation", 4)
	_kp_sync_picker = OptionButton.new()
	_kp_sync_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kp_sync_picker.item_selected.connect(func(_i): _load_kp_sync_fields())
	sync_bar.add_child(_kp_sync_picker)
	var btn_add_sync := Button.new()
	btn_add_sync.text = "+Sync"
	btn_add_sync.pressed.connect(_on_kp_add_sync_bone)
	sync_bar.add_child(btn_add_sync)
	var btn_del_sync := Button.new()
	btn_del_sync.text = "-Del"
	btn_del_sync.pressed.connect(_on_kp_del_sync_bone)
	sync_bar.add_child(btn_del_sync)
	body.add_child(sync_bar)

	_kp_sync_bone = LineEdit.new()
	_kp_sync_bone.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kp_sync_bone.placeholder_text = "Source Bone"
	_kp_sync_bone.text_submitted.connect(func(_t): _apply_kp_sync_fields())
	_kp_row(body, "Source Bone", _kp_sync_bone)

	_kp_sync_targets = LineEdit.new()
	_kp_sync_targets.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kp_sync_targets.placeholder_text = "Target1, Target2..."
	_kp_sync_targets.text_submitted.connect(func(_t): _apply_kp_sync_fields())
	_kp_row(body, "TargetRoots", _kp_sync_targets)

	_kp_sync_inc_child = CheckBox.new()
	_kp_sync_inc_child.text = "Include Child Bones"
	_kp_sync_inc_child.button_pressed = true
	_kp_sync_inc_child.toggled.connect(func(_b): _apply_kp_sync_fields())
	body.add_child(_kp_sync_inc_child)

	var gs_row := HBoxContainer.new()
	gs_row.add_theme_constant_override("separation", 2)
	_kp_sync_gx = _kp_make_spin(0.0, 1.0, 0.05, 1.0)
	_kp_sync_gy = _kp_make_spin(0.0, 1.0, 0.05, 1.0)
	_kp_sync_gz = _kp_make_spin(0.0, 1.0, 0.05, 1.0)
	for sp in [_kp_sync_gx, _kp_sync_gy, _kp_sync_gz]:
		sp.value_changed.connect(func(_v): _apply_kp_sync_fields())
		gs_row.add_child(sp)
	_kp_row(body, "Scale XYZ", gs_row)

	var dir_row := HBoxContainer.new()
	dir_row.add_theme_constant_override("separation", 2)
	_kp_sync_dx = _kp_make_dir_opt()
	_kp_sync_dy = _kp_make_dir_opt()
	_kp_sync_dz = _kp_make_dir_opt()
	for ob in [_kp_sync_dx, _kp_sync_dy, _kp_sync_dz]:
		ob.item_selected.connect(func(_i): _apply_kp_sync_fields())
		dir_row.add_child(ob)
	_kp_row(body, "Dir X/Y/Z", dir_row)

	_kp_sync_atten = CheckBox.new()
	_kp_sync_atten.text = "Distance Attenuation"
	_kp_sync_atten.toggled.connect(func(_b): _apply_kp_sync_fields())
	body.add_child(_kp_sync_atten)

	var att_row := HBoxContainer.new()
	att_row.add_theme_constant_override("separation", 2)
	_kp_sync_inner = _kp_make_spin(0.0, 300.0, 1.0, 0.0)
	_kp_sync_outer = _kp_make_spin(0.0, 300.0, 1.0, 0.0)
	_kp_sync_rate = _kp_make_spin(0.0, 1.0, 0.05, 1.0)
	for sp in [_kp_sync_inner, _kp_sync_outer, _kp_sync_rate]:
		sp.value_changed.connect(func(_v): _apply_kp_sync_fields())
		att_row.add_child(sp)
	_kp_row(body, "In/Out/Rate", att_row)

	# 3. XPBD BoneConstraints & Sibling Net
	_header(body, "XPBD BoneConstraints · Sibling Net", "4ade80")
	_kp_xpbd_comp = _kp_make_comp_opt()
	_kp_xpbd_comp.select(2)
	_kp_xpbd_comp.item_selected.connect(func(_i): _apply_kp_xpbd_settings())
	_kp_row(body, "Compliance", _kp_xpbd_comp)

	var it_row := HBoxContainer.new()
	it_row.add_theme_constant_override("separation", 2)
	_kp_xpbd_before = _kp_make_spin(0, 16, 1, 1)
	_kp_xpbd_after = _kp_make_spin(0, 16, 1, 1)
	_kp_xpbd_before.value_changed.connect(func(_v): _apply_kp_xpbd_settings())
	_kp_xpbd_after.value_changed.connect(func(_v): _apply_kp_xpbd_settings())
	it_row.add_child(_kp_xpbd_before)
	it_row.add_child(_kp_xpbd_after)
	_kp_row(body, "Iter Pre/Post", it_row)

	var sub_row := HBoxContainer.new()
	sub_row.add_theme_constant_override("separation", 2)
	_kp_xpbd_subdiv = _kp_make_spin(0, 10, 1, 0)
	_kp_xpbd_fb = _kp_make_spin(0.0, 2.0, 0.05, 1.0)
	_kp_xpbd_subdiv.value_changed.connect(func(_v): _apply_kp_xpbd_settings())
	_kp_xpbd_fb.value_changed.connect(func(_v): _apply_kp_xpbd_settings())
	sub_row.add_child(_kp_xpbd_subdiv)
	sub_row.add_child(_kp_xpbd_fb)
	_kp_row(body, "Subdiv/FB", sub_row)

	_kp_xpbd_dummy = CheckBox.new()
	_kp_xpbd_dummy.text = "Auto Child Dummy Constraint"
	_kp_xpbd_dummy.button_pressed = true
	_kp_xpbd_dummy.toggled.connect(func(_b): _apply_kp_xpbd_settings())
	body.add_child(_kp_xpbd_dummy)

	var net_chk_row := HBoxContainer.new()
	net_chk_row.add_theme_constant_override("separation", 4)
	_kp_xpbd_auto_net = CheckBox.new()
	_kp_xpbd_auto_net.text = "Auto Sibling Net"
	_kp_xpbd_auto_net.toggled.connect(func(_b): _apply_kp_xpbd_settings())
	net_chk_row.add_child(_kp_xpbd_auto_net)
	_kp_xpbd_closed = CheckBox.new()
	_kp_xpbd_closed.text = "Closed Loop"
	_kp_xpbd_closed.toggled.connect(func(_b): _apply_kp_xpbd_settings())
	net_chk_row.add_child(_kp_xpbd_closed)
	body.add_child(net_chk_row)

	var btn_build_net := Button.new()
	btn_build_net.text = "Build Sibling Net"
	btn_build_net.pressed.connect(_on_kp_build_sibling_net)
	body.add_child(btn_build_net)

	var pair_in := HBoxContainer.new()
	pair_in.add_theme_constant_override("separation", 2)
	_kp_pair_b1 = LineEdit.new()
	_kp_pair_b1.placeholder_text = "Bone1"
	_kp_pair_b1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_kp_pair_b2 = LineEdit.new()
	_kp_pair_b2.placeholder_text = "Bone2"
	_kp_pair_b2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pair_in.add_child(_kp_pair_b1)
	pair_in.add_child(_kp_pair_b2)
	body.add_child(pair_in)

	var pair_opt := HBoxContainer.new()
	pair_opt.add_theme_constant_override("separation", 2)
	_kp_pair_ovr = CheckBox.new()
	_kp_pair_ovr.text = "Ovr"
	_kp_pair_comp = _kp_make_comp_opt()
	_kp_pair_comp.select(2)
	_kp_pair_ex_sub = CheckBox.new()
	_kp_pair_ex_sub.text = "NoSub"
	var btn_add_pair := Button.new()
	btn_add_pair.text = "+Pair"
	btn_add_pair.pressed.connect(_on_kp_add_pair)
	var btn_del_pair := Button.new()
	btn_del_pair.text = "-Del"
	btn_del_pair.pressed.connect(_on_kp_del_pair)
	for ctrl in [_kp_pair_ovr, _kp_pair_comp, _kp_pair_ex_sub, btn_add_pair, btn_del_pair]:
		pair_opt.add_child(ctrl)
	body.add_child(pair_opt)

	_kp_pair_tree = Tree.new()
	_kp_pair_tree.custom_minimum_size = Vector2(0, 96)
	_kp_pair_tree.columns = 3
	_kp_pair_tree.column_titles_visible = true
	_kp_pair_tree.hide_root = true
	_kp_pair_tree.set_column_title(0, "Bone1")
	_kp_pair_tree.set_column_title(1, "Bone2")
	_kp_pair_tree.set_column_title(2, "Comp")
	body.add_child(_kp_pair_tree)

func _kp_current_spec() -> Dictionary:
	if studio == null:
		return {}
	var km: Node = studio.get_active_kawaii_modifier()
	if not is_instance_valid(km):
		return {}
	var specs: Array = km.modifier_specs
	if specs.is_empty():
		return {}
	var idx := clampi(_kp_mod_picker.selected if _kp_mod_picker.selected >= 0 else 0, 0, specs.size() - 1)
	return specs[idx]

func _kp_commit_rebuild() -> void:
	if studio == null:
		return
	var km: Node = studio.get_active_kawaii_modifier()
	if is_instance_valid(km):
		km.call("rebuild_chains")
		if studio.hat_camera != null:
			studio.hat_camera.visual_dirty = true

func refresh_inspector() -> void:
	if not is_instance_valid(_kp_mod_picker) or studio == null:
		return
	_kp_suppress_cb = true
	var km: Node = studio.get_active_kawaii_modifier()
	var prev_idx := _kp_mod_picker.selected
	_kp_mod_picker.clear()
	if not is_instance_valid(km) or km.modifier_specs.is_empty():
		_kp_status_lbl.text = "활성 KawaiiPhysics 모디파이어 없음"
		_kp_limit_picker.clear()
		_kp_sync_picker.clear()
		_kp_pair_tree.clear()
		_kp_suppress_cb = false
		return
	var specs: Array = km.modifier_specs
	for i in specs.size():
		_kp_mod_picker.add_item("%d: %s" % [i, str(specs[i].get("name", "KawaiiPhysics"))])
	_kp_mod_picker.select(clampi(prev_idx if prev_idx >= 0 else 0, 0, specs.size() - 1))
	var spec := _kp_current_spec()
	var limits: Array = spec.get("limits", [])
	var syncs: Array = spec.get("sync_bones", [])
	var bcs: Array = spec.get("bone_constraints", [])
	_kp_status_lbl.text = "Root: %s · Limits %d · Sync %d · Pairs %d" % [str(spec.get("root_bone", "-")), limits.size(), syncs.size(), bcs.size()]

	var prev_lim := _kp_limit_picker.selected
	_kp_limit_picker.clear()
	for i in limits.size():
		_kp_limit_picker.add_item("%d: %s (%s)" % [i, str(limits[i].get("type", "Sphere")), str(limits[i].get("driving_bone", ""))])
	if not limits.is_empty():
		_kp_limit_picker.select(clampi(prev_lim if prev_lim >= 0 else 0, 0, limits.size() - 1))

	var prev_sync := _kp_sync_picker.selected
	_kp_sync_picker.clear()
	for i in syncs.size():
		_kp_sync_picker.add_item("%d: %s (%d)" % [i, str(syncs[i].get("bone", "")), syncs[i].get("target_roots", []).size()])
	if not syncs.is_empty():
		_kp_sync_picker.select(clampi(prev_sync if prev_sync >= 0 else 0, 0, syncs.size() - 1))

	_kp_xpbd_comp.select(maxi(0, KawaiiCodec.COMPLIANCE_TYPES.find(str(spec.get("bone_constraint_compliance", "Leather")))))
	_kp_xpbd_before.value = float(spec.get("bone_constraint_iterations_before_collision", 1))
	_kp_xpbd_after.value = float(spec.get("bone_constraint_iterations_after_collision", 1))
	_kp_xpbd_dummy.button_pressed = bool(spec.get("auto_add_child_dummy_bone_constraint", true))
	_kp_xpbd_subdiv.value = float(spec.get("bone_constraint_subdivision_count", 0))
	_kp_xpbd_fb.value = float(spec.get("bone_constraint_subdivision_feedback_scale", 1.0))
	_kp_xpbd_auto_net.button_pressed = bool(spec.get("auto_sibling_net", false))
	_kp_xpbd_closed.button_pressed = bool(spec.get("auto_sibling_net_closed_loop", false))

	_kp_pair_tree.clear()
	var proot := _kp_pair_tree.create_item()
	for i in bcs.size():
		var bc: Dictionary = bcs[i]
		var it := _kp_pair_tree.create_item(proot)
		it.set_text(0, str(bc.get("bone1", "")))
		it.set_text(1, str(bc.get("bone2", "")))
		it.set_text(2, str(bc.get("compliance_type", "Leather")) if bool(bc.get("override_compliance", false)) else "Global")
		it.set_metadata(0, i)

	_kp_suppress_cb = false
	_load_kp_limit_fields()
	_load_kp_sync_fields()

func _load_kp_limit_fields() -> void:
	var spec := _kp_current_spec()
	var limits: Array = spec.get("limits", [])
	if limits.is_empty() or _kp_limit_picker.selected < 0 or _kp_limit_picker.selected >= limits.size():
		return
	_kp_suppress_cb = true
	var lim: Dictionary = limits[_kp_limit_picker.selected]
	_kp_limit_type.select(maxi(0, KawaiiCodec.LIMIT_TYPES.find(str(lim.get("type", "Sphere")))))
	_kp_limit_bone.text = str(lim.get("driving_bone", ""))
	_kp_limit_r.value = float(lim.get("radius", 0.05)) * KawaiiCodec.M_TO_UE_CM
	_kp_limit_r0.value = float(lim.get("radius0", 0.05)) * KawaiiCodec.M_TO_UE_CM
	_kp_limit_r1.value = float(lim.get("radius1", 0.03)) * KawaiiCodec.M_TO_UE_CM
	_kp_limit_len.value = float(lim.get("length", 0.10)) * KawaiiCodec.M_TO_UE_CM
	_kp_suppress_cb = false

func _apply_kp_limit_fields() -> void:
	if _kp_suppress_cb:
		return
	var spec := _kp_current_spec()
	var limits: Array = spec.get("limits", [])
	if limits.is_empty() or _kp_limit_picker.selected < 0 or _kp_limit_picker.selected >= limits.size():
		return
	var lim: Dictionary = limits[_kp_limit_picker.selected]
	lim["type"] = KawaiiCodec.LIMIT_TYPES[clampi(_kp_limit_type.selected, 0, KawaiiCodec.LIMIT_TYPES.size() - 1)]
	lim["driving_bone"] = _kp_limit_bone.text.strip_edges()
	lim["radius"] = _kp_limit_r.value * KawaiiCodec.UE_CM_TO_M
	lim["radius0"] = _kp_limit_r0.value * KawaiiCodec.UE_CM_TO_M
	lim["radius1"] = _kp_limit_r1.value * KawaiiCodec.UE_CM_TO_M
	lim["length"] = _kp_limit_len.value * KawaiiCodec.UE_CM_TO_M
	_kp_commit_rebuild()

func _load_kp_sync_fields() -> void:
	var spec := _kp_current_spec()
	var syncs: Array = spec.get("sync_bones", [])
	if syncs.is_empty() or _kp_sync_picker.selected < 0 or _kp_sync_picker.selected >= syncs.size():
		return
	_kp_suppress_cb = true
	var sb: Dictionary = syncs[_kp_sync_picker.selected]
	_kp_sync_bone.text = str(sb.get("bone", ""))
	var tnames: PackedStringArray = []
	var inc_child := true
	for tr in sb.get("target_roots", []):
		if tr is Dictionary:
			tnames.append(str(tr.get("bone", "")))
			inc_child = bool(tr.get("include_child_bones", true))
	_kp_sync_targets.text = ", ".join(tnames)
	_kp_sync_inc_child.button_pressed = inc_child
	var gs: Vector3 = sb.get("global_scale", Vector3.ONE) if sb.get("global_scale") is Vector3 else Vector3.ONE
	_kp_sync_gx.value = gs.x
	_kp_sync_gy.value = gs.y
	_kp_sync_gz.value = gs.z
	_kp_sync_dx.select(maxi(0, KawaiiCodec.SYNC_DIRECTIONS.find(str(sb.get("apply_direction_x", "Both")))))
	_kp_sync_dy.select(maxi(0, KawaiiCodec.SYNC_DIRECTIONS.find(str(sb.get("apply_direction_y", "Both")))))
	_kp_sync_dz.select(maxi(0, KawaiiCodec.SYNC_DIRECTIONS.find(str(sb.get("apply_direction_z", "Both")))))
	_kp_sync_atten.button_pressed = bool(sb.get("enable_distance_attenuation", false))
	_kp_sync_inner.value = float(sb.get("attenuation_inner_radius", 0.0)) * KawaiiCodec.M_TO_UE_CM
	_kp_sync_outer.value = float(sb.get("attenuation_outer_radius", 0.0)) * KawaiiCodec.M_TO_UE_CM
	_kp_sync_rate.value = float(sb.get("max_attenuation_rate", 1.0))
	_kp_suppress_cb = false

func _apply_kp_sync_fields() -> void:
	if _kp_suppress_cb:
		return
	var spec := _kp_current_spec()
	var syncs: Array = spec.get("sync_bones", [])
	if syncs.is_empty() or _kp_sync_picker.selected < 0 or _kp_sync_picker.selected >= syncs.size():
		return
	var sb: Dictionary = syncs[_kp_sync_picker.selected]
	sb["bone"] = _kp_sync_bone.text.strip_edges()
	var trs: Array[Dictionary] = []
	for part in _kp_sync_targets.text.split(","):
		var s := part.strip_edges()
		if s != "":
			trs.append({"bone": s, "include_child_bones": _kp_sync_inc_child.button_pressed})
	sb["target_roots"] = trs
	sb["global_scale"] = Vector3(_kp_sync_gx.value, _kp_sync_gy.value, _kp_sync_gz.value)
	sb["apply_direction_x"] = KawaiiCodec.SYNC_DIRECTIONS[clampi(_kp_sync_dx.selected, 0, KawaiiCodec.SYNC_DIRECTIONS.size() - 1)]
	sb["apply_direction_y"] = KawaiiCodec.SYNC_DIRECTIONS[clampi(_kp_sync_dy.selected, 0, KawaiiCodec.SYNC_DIRECTIONS.size() - 1)]
	sb["apply_direction_z"] = KawaiiCodec.SYNC_DIRECTIONS[clampi(_kp_sync_dz.selected, 0, KawaiiCodec.SYNC_DIRECTIONS.size() - 1)]
	sb["enable_distance_attenuation"] = _kp_sync_atten.button_pressed
	sb["attenuation_inner_radius"] = _kp_sync_inner.value * KawaiiCodec.UE_CM_TO_M
	sb["attenuation_outer_radius"] = _kp_sync_outer.value * KawaiiCodec.UE_CM_TO_M
	sb["max_attenuation_rate"] = _kp_sync_rate.value
	_kp_commit_rebuild()

func _apply_kp_xpbd_settings() -> void:
	if _kp_suppress_cb:
		return
	var spec := _kp_current_spec()
	if spec.is_empty():
		return
	spec["bone_constraint_compliance"] = KawaiiCodec.COMPLIANCE_TYPES[clampi(_kp_xpbd_comp.selected, 0, KawaiiCodec.COMPLIANCE_TYPES.size() - 1)]
	spec["bone_constraint_iterations_before_collision"] = int(_kp_xpbd_before.value)
	spec["bone_constraint_iterations_after_collision"] = int(_kp_xpbd_after.value)
	spec["auto_add_child_dummy_bone_constraint"] = _kp_xpbd_dummy.button_pressed
	spec["bone_constraint_subdivision_count"] = int(_kp_xpbd_subdiv.value)
	spec["bone_constraint_subdivision_feedback_scale"] = float(_kp_xpbd_fb.value)
	spec["auto_sibling_net"] = _kp_xpbd_auto_net.button_pressed
	spec["auto_sibling_net_closed_loop"] = _kp_xpbd_closed.button_pressed
	_kp_commit_rebuild()

func _on_kp_add_modifier() -> void:
	if studio == null:
		return
	var km: Node = studio.ensure_kawaii_modifier()
	if not is_instance_valid(km):
		return
	var parsed: Dictionary = KawaiiCodec.parse_document({
		"schemaVersion": 6,
		"modifiers": [{"type": "KawaiiPhysics", "name": "Kawaii_%d" % km.modifier_specs.size(), "rootBone": "Root"}]
	})
	if parsed.get("ok", false) and not parsed.modifiers.is_empty():
		km.modifier_specs.append(parsed.modifiers[0])
		_kp_commit_rebuild()
		refresh_inspector()

func _on_kp_add_limit() -> void:
	var spec := _kp_current_spec()
	if spec.is_empty():
		return
	if not spec.has("limits") or not (spec["limits"] is Array):
		spec["limits"] = []
	spec["limits"].append(KawaiiCodec.normalize_limit_dict({"type": "TaperedCapsule", "radius0": 5.0, "radius1": 3.0, "length": 10.0}, true))
	_kp_commit_rebuild()
	refresh_inspector()

func _on_kp_del_limit() -> void:
	var spec := _kp_current_spec()
	var limits: Array = spec.get("limits", [])
	if _kp_limit_picker.selected >= 0 and _kp_limit_picker.selected < limits.size():
		limits.remove_at(_kp_limit_picker.selected)
		_kp_commit_rebuild()
		refresh_inspector()

func _on_kp_add_sync_bone() -> void:
	var spec := _kp_current_spec()
	if spec.is_empty():
		return
	if not spec.has("sync_bones") or not (spec["sync_bones"] is Array):
		spec["sync_bones"] = []
	spec["sync_bones"].append(KawaiiCodec.normalize_sync_bone_dict({"bone": "", "targetRoots": []}, true))
	_kp_commit_rebuild()
	refresh_inspector()

func _on_kp_del_sync_bone() -> void:
	var spec := _kp_current_spec()
	var syncs: Array = spec.get("sync_bones", [])
	if _kp_sync_picker.selected >= 0 and _kp_sync_picker.selected < syncs.size():
		syncs.remove_at(_kp_sync_picker.selected)
		_kp_commit_rebuild()
		refresh_inspector()

func _on_kp_build_sibling_net() -> void:
	var spec := _kp_current_spec()
	if spec.is_empty() or studio == null:
		return
	var km: Node = studio.get_active_kawaii_modifier()
	if not is_instance_valid(km):
		return
	var skel: Skeleton3D = km.call("get_skeleton") as Skeleton3D
	var built: Array = KawaiiModScript.build_sibling_net_pairs(skel, spec)
	spec["bone_constraints"] = built
	_kp_commit_rebuild()
	refresh_inspector()
	if studio.hat_docks != null and studio.hat_docks.has_method("log_output"):
		studio.hat_docks.log_output("KawaiiPhysics Build Sibling Net: %d pairs generated" % built.size())

func _on_kp_add_pair() -> void:
	var spec := _kp_current_spec()
	if spec.is_empty():
		return
	var b1 := _kp_pair_b1.text.strip_edges()
	var b2 := _kp_pair_b2.text.strip_edges()
	if b1 == "" or b2 == "" or b1 == b2:
		return
	if not spec.has("bone_constraints") or not (spec["bone_constraints"] is Array):
		spec["bone_constraints"] = []
	spec["bone_constraints"].append({
		"bone1": b1,
		"bone2": b2,
		"override_compliance": _kp_pair_ovr.button_pressed,
		"compliance_type": KawaiiCodec.COMPLIANCE_TYPES[clampi(_kp_pair_comp.selected, 0, KawaiiCodec.COMPLIANCE_TYPES.size() - 1)],
		"exclude_from_subdivision": _kp_pair_ex_sub.button_pressed,
	})
	_kp_commit_rebuild()
	refresh_inspector()

func _on_kp_del_pair() -> void:
	var spec := _kp_current_spec()
	var bcs: Array = spec.get("bone_constraints", [])
	var sel := _kp_pair_tree.get_selected()
	if sel == null:
		return
	var idx := int(sel.get_metadata(0))
	if idx >= 0 and idx < bcs.size():
		bcs.remove_at(idx)
		_kp_commit_rebuild()
		refresh_inspector()
