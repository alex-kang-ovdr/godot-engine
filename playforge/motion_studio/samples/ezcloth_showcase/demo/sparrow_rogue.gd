extends Node3D

const TearSurface = preload("res://scripts/tear_surface.gd")
var tear := TearSurface.new()
var mend := Button.new()

const SparrowRuntime = preload("res://scripts/sparrow_rogue.gd")
const ViewerProfile = preload("res://scripts/ezcloth_profiles/viewers.gd")
const ClothHistory = preload("res://addons/motion_studio_ezcloth/runtime/cloth_history.gd")
const ParagonLib = preload("res://addons/paragon_materials/runtime/paragon_material_library.gd")
const ParagonStudioEnv = preload("res://addons/paragon_materials/runtime/paragon_studio_env.gd")

const CATALOG_PATH := "res://local/paragon_characters/catalog.json"
const FALLBACK_MANIFEST_PATH := "res://local/sparrow_rogue.json"
const FALLBACK_MATERIALS_PATH := "res://local/paragon_textures/sparrow_rogue/materials.json"
const PRESETS_DIR := "res://local/cloth_presets"
const DEFAULT_MOTION_PATH := "D:/Github/output/FemaleCharacterStudio-2026-12-20/oda_rig_motions.json"
const LOCAL_MOTION_PATH := "res://local/oda_rig_motions.json"

const VIEW_SURFACE := 0
const VIEW_BONE := 1
const VIEW_SIDE_BY_SIDE := 2

const SIM_OFF := 0
const SIM_WIRE := 1
const SIM_GRAYSCALE := 2
const SIM_HEATMAP := 3

const SIDE_OFFSET_X := 0.60

const SECTION_STYLE := {
	"M00_Head": {"color": Color("e2b99f"), "rough": 0.62, "metal": 0.0, "cull": false},
	"M01_ChestAndPack": {"color": Color("48372c"), "rough": 0.56, "metal": 0.16, "cull": false},
	"M02_TorsoArms": {"color": Color("303a44"), "rough": 0.72, "metal": 0.06, "cull": false},
	"M03_LegsandHands": {"color": Color("2a2625"), "rough": 0.58, "metal": 0.12, "cull": false},
	"M08_Cloak": {"color": Color("5f7386"), "rough": 0.88, "metal": 0.0, "cull": true},
	"M09_Hairsheets": {"color": Color("4b3324"), "rough": 0.66, "metal": 0.05, "cull": true},
	"M14_CloakHood": {"color": Color("4e6071"), "rough": 0.78, "metal": 0.02, "cull": true},
	"M16_CloakStraps": {"color": Color("6a4d35"), "rough": 0.58, "metal": 0.10, "cull": true},
	"M16_WaistCloth": {"color": Color("7d2d2d"), "rough": 0.72, "metal": 0.05, "cull": true},
	"M03_LegsCloth_skin03": {"color": Color("45366c"), "rough": 0.74, "metal": 0.05, "cull": true},
	"M09_Hair": {"color": Color("2a2228"), "rough": 0.48, "metal": 0.08, "cull": true},
}

const COLLIDER_GROUP_LABELS := {
	"torso": "Torso / Pelvis",
	"head": "Head / Neck",
	"upper_arm": "Upper Arm (팔 상박)",
	"lower_arm": "Lower Arm (팔 하박)",
	"upper_leg": "Upper Leg (다리 상박)",
	"lower_leg": "Lower Leg (다리 하박)",
	"floor": "Floor",
}

const CAMERA_PRESETS := [
	{"label": "Back 3/4", "yaw": 2.48, "pitch": -0.12, "dist": 3.90, "height": 1.04},
	{"label": "Front 3/4", "yaw": 0.55, "pitch": -0.10, "dist": 3.60, "height": 1.04},
	{"label": "Side", "yaw": 1.62, "pitch": -0.10, "dist": 3.75, "height": 1.04},
]

var sparrow := SparrowRuntime.new()
var history := ClothHistory.new()
var paragon_lib := ParagonLib.new()

var _catalog: Array[Dictionary] = []
var _motion_path := ""
var _paragon_loaded := false
var _studio_rig := {}
var _body_mesh_fallback := ArrayMesh.new()
var _body_mesh_paragon := ArrayMesh.new()
var _bone_cloak_mesh := ArrayMesh.new()
var _cloak_mat_fallback: StandardMaterial3D
var _cloak_mat_paragon: Material

# Dual rigs for Side-by-Side (Surface | Bone Y-Fork) comparison
var rig_primary := Node3D.new()
var skeleton := Skeleton3D.new()
var body_mesh_inst := MeshInstance3D.new()
var cloak_mesh_inst := MeshInstance3D.new()
var cloak_mesh := ArrayMesh.new()
var bone_cloak_mesh_inst := MeshInstance3D.new()

var rig_compare := Node3D.new()
var skeleton_cmp := Skeleton3D.new()
var body_mesh_inst_cmp := MeshInstance3D.new()
var bone_cloak_mesh_inst_cmp := MeshInstance3D.new()

var sim_wire_inst := MeshInstance3D.new()
var sim_wire_mesh := ImmediateMesh.new()
var sim_solid_inst := MeshInstance3D.new()
var sim_solid_mesh := ArrayMesh.new()
var cloak_bones_inst := MeshInstance3D.new()
var cloak_bones_mesh := ImmediateMesh.new()
var collider_inst := MeshInstance3D.new()
var collider_mesh := ImmediateMesh.new()
var brush_cursor_inst := MeshInstance3D.new()
var brush_cursor_mesh := ImmediateMesh.new()
var ground_mesh := ImmediateMesh.new()
var camera := Camera3D.new()

# Top HUD controls
var char_opt := OptionButton.new()
var mode_opt := OptionButton.new()
var clip_opt := OptionButton.new()
var cam_opt := OptionButton.new()
var sim_toggle := CheckButton.new()
var simmesh_opt := OptionButton.new()
var bones_toggle := CheckButton.new()
var collider_toggle := CheckButton.new()
var strap_toggle := CheckButton.new()
var paragon_toggle := CheckButton.new()
var light_opt := OptionButton.new()
var view_mode_opt := OptionButton.new()
var tonemap_toggle := CheckBox.new()
var key_light_toggle := CheckButton.new()
var sky_light_toggle := CheckButton.new()
var tuning_toggle := CheckButton.new()
var sim_method_opt := OptionButton.new()
var undo_btn := Button.new()
var redo_btn := Button.new()
var load_btn := Button.new()
var save_btn := Button.new()
var toast_label := Label.new()
var stats_line1 := Label.new()
var stats_line2 := Label.new()
var sbs_label_row := HBoxContainer.new()
var play_btn := Button.new()
var scrub := HSlider.new()
var frame_label := Label.new()

# Right-side tabbed Tuning panel (Springs | Colliders | Alpha)
var tuning_tabs := TabContainer.new()
var _spring_checks := {}
var _spring_sliders := {}
var _collider_checks := {}
var _collider_scale_slider: HSlider
var _collider_scale_lbl: Label

# Alpha tab widgets
var preset_opt := OptionButton.new()
var ramp_rect := TextureRect.new()
var pin_slider := HSlider.new()
var pin_val := Label.new()
var mid_slider := HSlider.new()
var mid_val := Label.new()
var free_slider := HSlider.new()
var free_val := Label.new()
var max_slider := HSlider.new()
var max_val := Label.new()
var paint_toggle := CheckButton.new()
var paint_alpha_slider := HSlider.new()
var paint_alpha_val := Label.new()
var brush_rad_slider := HSlider.new()
var brush_rad_val := Label.new()

var file_dialog := FileDialog.new()
var _file_dialog_mode := "save"

var _sim_wire_mat := StandardMaterial3D.new()
var _sim_solid_mat := StandardMaterial3D.new()
var _cloak_bones_mat := StandardMaterial3D.new()
var _collider_mat := StandardMaterial3D.new()
var _brush_mat := StandardMaterial3D.new()

var _loaded := false
var _clip_key := "oda_female_run"
var _elapsed := 0.0
var _playing := true
var _pending_reset := true
var _seeking := false
var _painting_drag := false
var _paint_dirty := false
var _paint_reconfig_accum := 0.0
var _last_cursor_hit := {"hit": false}
var _surface_upload_ms := 0.0
var _suppress_ui := false
var _yaw := 2.48
var _pitch := -0.12
var _dist := 3.90
var _cam_height := 1.04
var _capture_dir := ""
var _ref_capture_dir := ""
var _no_tonemap_cli := false
var _capture_light_combos := false
var _ref_lock_origin := false
var _include_weapon_sections := false
var _capturing := false
var _ui_layer: CanvasLayer
var _grid_inst: MeshInstance3D
var _studio_floor: MeshInstance3D

static func _heatmap_color(a: float) -> Color:
	if a <= 0.04:
		return Color("2563eb")
	if a < 0.65:
		return Color("2563eb").lerp(Color("38bdf8"), (a - 0.04) / 0.61)
	return Color("38bdf8").lerp(Color("ff8a4c"), clampf((a - 0.65) / 0.35, 0.0, 1.0))

static func _gray_color(a: float) -> Color:
	var v := clampf(a, 0.0, 1.0)
	return Color(v, v, v, 1.0)

static func _collider_color(grp: String) -> Color:
	match grp:
		"upper_arm", "lower_arm":
			return Color(0.133, 0.827, 0.933, 0.82)
		"upper_leg", "lower_leg":
			return Color(0.204, 0.827, 0.600, 0.82)
		"head":
			return Color(0.984, 0.749, 0.141, 0.78)
		_:
			return Color(0.961, 0.620, 0.043, 0.72)

func _resolve_motion_path() -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--motion" and i + 1 < args.size():
			return args[i + 1]
	if FileAccess.file_exists(LOCAL_MOTION_PATH):
		return LOCAL_MOTION_PATH
	return DEFAULT_MOTION_PATH

func _parse_capture_arg() -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--capture" and i + 1 < args.size():
			return args[i + 1]
	return ""

func _parse_ref_capture_arg() -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--ref-capture" and i + 1 < args.size():
			return args[i + 1]
	return ""

func _parse_no_tonemap_arg() -> bool:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--no-tonemap":
			return true
	return false

func _parse_light_combos_arg() -> bool:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--capture-light-combos":
			return true
	return false

func _exit_tree() -> void:
	ParagonStudioEnv.clear_cache()

func _load_catalog() -> void:
	_catalog.clear()
	if FileAccess.file_exists(CATALOG_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
		if parsed is Dictionary and parsed.has("characters"):
			for entry in parsed.characters:
				if entry is Dictionary and FileAccess.file_exists(str(entry.get("manifest", ""))):
					_catalog.append(entry)
	if _catalog.is_empty():
		_catalog.append({
			"id": "sparrow_rogue",
			"label": "Sparrow (Rogue)",
			"manifest": FALLBACK_MANIFEST_PATH,
			"materials": FALLBACK_MATERIALS_PATH,
			"defaultYaw": 2.48,
			"cameraHeight": 1.04,
		})

func _make_material(name: String) -> StandardMaterial3D:
	var st: Dictionary = SECTION_STYLE.get(name, {"color": Color("8090a0"), "rough": 0.65, "metal": 0.05, "cull": false})
	var mat := StandardMaterial3D.new()
	mat.albedo_color = st.color
	mat.roughness = st.rough
	mat.metallic = st.metal
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED if st.cull else BaseMaterial3D.CULL_BACK
	return mat

func _ready() -> void:
	_motion_path = _resolve_motion_path()
	_no_tonemap_cli = _parse_no_tonemap_arg()
	_capture_light_combos = _parse_light_combos_arg()
	_load_catalog()
	_setup_environment()
	_setup_ground()
	_setup_scene_nodes()
	_setup_ui()
	if _no_tonemap_cli:
		tonemap_toggle.button_pressed = false
		_apply_debug_view_mode(view_mode_opt.selected)

	for i in _catalog.size():
		char_opt.add_item(str(_catalog[i].label), i)
	char_opt.select(0)

	if not _switch_character(0):
		_capture_dir = _parse_capture_arg()
		_ref_capture_dir = _parse_ref_capture_arg()
		if not _capture_dir.is_empty() or not _ref_capture_dir.is_empty():
			get_tree().quit(1)
		return

	_ref_capture_dir = _parse_ref_capture_arg()
	if not _ref_capture_dir.is_empty():
		_capture_dir = _ref_capture_dir
		_playing = false
		call_deferred("_run_ref_capture_sequence")
		return

	_capture_dir = _parse_capture_arg()
	if not _capture_dir.is_empty():
		_playing = false
		call_deferred("_run_capture_sequence")

func _switch_character(idx: int) -> bool:
	if idx < 0 or idx >= _catalog.size():
		return false
	var entry: Dictionary = _catalog[idx]
	var manifest_path := str(entry.manifest)
	var mat_path := str(entry.get("materials", ""))

	tear = TearSurface.new()
	_loaded = sparrow.load_character(manifest_path, _motion_path)
	if not _loaded:
		stats_line1.text = "Load failed: %s" % sparrow.last_error
		push_error(stats_line1.text)
		return false

	_paragon_loaded = (not mat_path.is_empty()) and paragon_lib.load_from_manifest(mat_path)
	var cloth_name := str(sparrow.manifest.get("clothSectionName", "M08_Cloak"))
	_cloak_mat_fallback = _make_material(cloth_name)
	if _paragon_loaded:
		_cloak_mat_paragon = paragon_lib.get_material(cloth_name)
		if _cloak_mat_paragon == null:
			_cloak_mat_paragon = _cloak_mat_fallback
	else:
		_cloak_mat_paragon = null

	paragon_toggle.disabled = not _paragon_loaded
	paragon_toggle.set_pressed_no_signal(_paragon_loaded)
	char_opt.select(idx)

	_yaw = float(entry.get("defaultYaw", 2.48))
	_cam_height = float(entry.get("cameraHeight", 1.04))
	_build_rigs()
	_apply_material_mode()
	if _paragon_loaded:
		paragon_lib.set_debug_view_mode(view_mode_opt.selected)
	ParagonStudioEnv.apply_view_mode(_studio_rig, _studio_floor, view_mode_opt.selected, light_opt.selected, tonemap_toggle.button_pressed)
	_populate_clips()
	_sync_all_ui_from_runtime()
	_reset_history()
	_apply_view_mode_layout()
	_select_clip_by_key(_clip_key if sparrow.motion.clips.has(_clip_key) else "oda_female_run")
	_show_toast("Loaded %s" % sparrow.character_label)
	return true

func _setup_environment() -> void:
	_studio_rig = ParagonStudioEnv.setup(self, camera, ParagonStudioEnv.PRESET_UE4_STUDIO)

func _setup_ground() -> void:
	_studio_floor = ParagonStudioEnv.create_studio_floor(3.4)
	add_child(_studio_floor)

	var gi := MeshInstance3D.new()
	gi.mesh = ground_mesh
	gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_grid_inst = gi
	var gm := StandardMaterial3D.new()
	gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gm.vertex_color_use_as_albedo = true
	gm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	gi.material_override = gm
	add_child(gi)

	ground_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in range(-12, 13):
		var p := float(i) * 0.25
		var c := Color(0.157, 0.220, 0.290, 0.42) if i == 0 else Color(0.094, 0.141, 0.200, 0.28)
		ground_mesh.surface_set_color(c)
		ground_mesh.surface_add_vertex(Vector3(p, 0.0, -3.0))
		ground_mesh.surface_add_vertex(Vector3(p, 0.0, 3.0))
		ground_mesh.surface_set_color(c)
		ground_mesh.surface_add_vertex(Vector3(-3.0, 0.0, p))
		ground_mesh.surface_add_vertex(Vector3(3.0, 0.0, p))
	ground_mesh.surface_end()

func _setup_scene_nodes() -> void:
	_cloak_mat_fallback = _make_material("M08_Cloak")

	add_child(rig_primary)
	rig_primary.add_child(skeleton)
	body_mesh_inst.skeleton = NodePath("..")
	body_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	skeleton.add_child(body_mesh_inst)
	bone_cloak_mesh_inst.skeleton = NodePath("..")
	bone_cloak_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	skeleton.add_child(bone_cloak_mesh_inst)
	cloak_mesh_inst.mesh = cloak_mesh
	cloak_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	rig_primary.add_child(cloak_mesh_inst)

	add_child(rig_compare)
	rig_compare.position = Vector3(-SIDE_OFFSET_X, 0.0, 0.0)
	rig_compare.add_child(skeleton_cmp)
	body_mesh_inst_cmp.skeleton = NodePath("..")
	body_mesh_inst_cmp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	skeleton_cmp.add_child(body_mesh_inst_cmp)
	bone_cloak_mesh_inst_cmp.skeleton = NodePath("..")
	bone_cloak_mesh_inst_cmp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	skeleton_cmp.add_child(bone_cloak_mesh_inst_cmp)

	_sim_wire_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_sim_wire_mat.vertex_color_use_as_albedo = true
	sim_wire_inst.mesh = sim_wire_mesh
	sim_wire_inst.material_override = _sim_wire_mat
	sim_wire_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(sim_wire_inst)

	_sim_solid_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_sim_solid_mat.vertex_color_use_as_albedo = true
	_sim_solid_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	sim_solid_inst.mesh = sim_solid_mesh
	sim_solid_inst.material_override = _sim_solid_mat
	sim_solid_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(sim_solid_inst)

	_cloak_bones_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_cloak_bones_mat.vertex_color_use_as_albedo = true
	_cloak_bones_mat.no_depth_test = true
	cloak_bones_inst.mesh = cloak_bones_mesh
	cloak_bones_inst.material_override = _cloak_bones_mat
	cloak_bones_inst.sorting_offset = 10.0
	cloak_bones_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(cloak_bones_inst)

	_collider_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_collider_mat.vertex_color_use_as_albedo = true
	_collider_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_collider_mat.no_depth_test = true
	collider_inst.mesh = collider_mesh
	collider_inst.material_override = _collider_mat
	collider_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(collider_inst)

	_brush_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_brush_mat.vertex_color_use_as_albedo = true
	_brush_mat.no_depth_test = true
	brush_cursor_inst.mesh = brush_cursor_mesh
	brush_cursor_inst.material_override = _brush_mat
	brush_cursor_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(brush_cursor_inst)

func _add_labeled_slider(parent: Control, text: String, min_v: float, max_v: float, step_v: float, init_v: float, fmt := "%.2f") -> Array:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var lbl := Label.new()
	lbl.text = text
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.modulate = Color("c5d6ea")
	row.add_child(lbl)
	var val_lbl := Label.new()
	val_lbl.text = fmt % init_v
	val_lbl.add_theme_font_size_override("font_size", 11)
	val_lbl.modulate = Color("f8fafc")
	row.add_child(val_lbl)
	var sl := HSlider.new()
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step_v
	sl.value = init_v
	parent.add_child(sl)
	return [sl, val_lbl]

func _setup_ui() -> void:
	var ui := CanvasLayer.new()
	_ui_layer = ui
	add_child(ui)
	var margin := MarginContainer.new()
	ui.add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 14)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root_col := VBoxContainer.new()
	root_col.add_theme_constant_override("separation", 4)
	root_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(root_col)

	# Row 1: Title + Character + Mode + Clip + Camera
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	root_col.add_child(top)
	var title := Label.new()
	title.text = "ezCloth / PARAGON STUDIO"
	title.add_theme_color_override("font_color", Color("52ddd4"))
	title.add_theme_font_size_override("font_size", 16)
	top.add_child(title)
	top.add_spacer(false)

	char_opt.item_selected.connect(func(idx: int): _switch_character(idx))
	top.add_child(char_opt)

	mode_opt.add_item("Surface (CPU)")
	mode_opt.add_item("Bone (Y-Fork 11b)")
	mode_opt.add_item("Side-by-Side")
	mode_opt.select(VIEW_BONE)
	mode_opt.item_selected.connect(func(_i): _apply_view_mode_layout(); _draw_all())
	top.add_child(mode_opt)

	clip_opt.item_selected.connect(func(idx: int): _select_clip_by_key(str(clip_opt.get_item_metadata(idx))))
	top.add_child(clip_opt)

	for preset in CAMERA_PRESETS:
		cam_opt.add_item(preset.label)
	cam_opt.select(0)
	cam_opt.item_selected.connect(func(idx: int):
		var p: Dictionary = CAMERA_PRESETS[idx]
		_yaw = float(p.yaw); _pitch = float(p.pitch)
		_dist = 4.65 if mode_opt.selected == VIEW_SIDE_BY_SIDE else float(p.dist)
		_cam_height = float(p.height)
		_update_camera()
	)
	top.add_child(cam_opt)

	# Row 2: Feature toggles
	var toggles := HBoxContainer.new()
	toggles.add_theme_constant_override("separation", 8)
	root_col.add_child(toggles)

	sim_toggle.text = "Sim"
	sim_toggle.button_pressed = true
	sim_toggle.toggled.connect(func(_v): _draw_all())
	toggles.add_child(sim_toggle)

	var sm_lbl := Label.new()
	sm_lbl.text = "SimMesh:"
	sm_lbl.modulate = Color("9fb6cf")
	toggles.add_child(sm_lbl)
	simmesh_opt.add_item("Off")
	simmesh_opt.add_item("Wireframe")
	simmesh_opt.add_item("Alpha (Gray)")
	simmesh_opt.add_item("Alpha (Heat)")
	simmesh_opt.select(SIM_OFF)
	simmesh_opt.item_selected.connect(func(_idx): _draw_all())
	toggles.add_child(simmesh_opt)

	bones_toggle.text = "Bones"
	bones_toggle.button_pressed = false
	bones_toggle.toggled.connect(func(_v): _draw_all())
	toggles.add_child(bones_toggle)

	collider_toggle.text = "Colliders"
	collider_toggle.button_pressed = false
	collider_toggle.toggled.connect(func(_v): _draw_all())
	toggles.add_child(collider_toggle)

	strap_toggle.text = "Straps"
	strap_toggle.button_pressed = true
	strap_toggle.toggled.connect(func(_v): _pending_reset = true)
	toggles.add_child(strap_toggle)

	paragon_toggle.text = "Paragon"
	paragon_toggle.button_pressed = false
	paragon_toggle.toggled.connect(func(_v): _apply_material_mode(); _draw_all())
	toggles.add_child(paragon_toggle)

	tuning_toggle.text = "Tuning"
	tuning_toggle.button_pressed = true
	tuning_toggle.toggled.connect(func(on: bool): tuning_tabs.visible = on)
	toggles.add_child(tuning_toggle)

	for lp in ParagonStudioEnv.PRESET_LABELS:
		light_opt.add_item(str(lp))
	light_opt.select(ParagonStudioEnv.PRESET_UE4_STUDIO)
	light_opt.item_selected.connect(func(idx: int):
		ParagonStudioEnv.apply_view_mode(_studio_rig, _studio_floor, view_mode_opt.selected, idx, tonemap_toggle.button_pressed)
	)
	toggles.add_child(light_opt)

	for vp in ParagonStudioEnv.VIEW_MODE_LABELS:
		view_mode_opt.add_item(str(vp))
	view_mode_opt.select(ParagonStudioEnv.VIEW_MODE_LIT)
	view_mode_opt.item_selected.connect(func(idx: int):
		_apply_debug_view_mode(idx)
	)
	toggles.add_child(view_mode_opt)

	tonemap_toggle.text = "Tonemap/PP"
	tonemap_toggle.button_pressed = true
	tonemap_toggle.toggled.connect(func(_v: bool):
		_apply_debug_view_mode(view_mode_opt.selected)
	)
	toggles.add_child(tonemap_toggle)

	key_light_toggle.text = "KeyLight"
	key_light_toggle.button_pressed = true
	key_light_toggle.toggled.connect(func(_v: bool):
		_apply_debug_view_mode(view_mode_opt.selected)
	)
	toggles.add_child(key_light_toggle)

	sky_light_toggle.text = "SkyLight"
	sky_light_toggle.button_pressed = true
	sky_light_toggle.toggled.connect(func(_v: bool):
		_apply_debug_view_mode(view_mode_opt.selected)
	)
	toggles.add_child(sky_light_toggle)

	# Row 3: Simulation Method + Undo / Redo / Load / Save
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	root_col.add_child(actions)
	var m_lbl := Label.new()
	m_lbl.text = "Method:"
	m_lbl.modulate = Color("9fb6cf")
	m_lbl.add_theme_font_size_override("font_size", 12)
	actions.add_child(m_lbl)
	for lbl_txt in SparrowRuntime.SIM_METHOD_LABELS:
		sim_method_opt.add_item(lbl_txt)
	sim_method_opt.item_selected.connect(func(idx: int):
		if _suppress_ui or not _loaded:
			return
		sparrow.set_simulation_method(idx)
		_commit_history("Method: " + SparrowRuntime.SIM_METHOD_LABELS[idx])
		_show_toast("Method -> " + SparrowRuntime.SIM_METHOD_LABELS[idx])
	)
	actions.add_child(sim_method_opt)

	undo_btn.text = "Undo"
	undo_btn.pressed.connect(_do_undo)
	actions.add_child(undo_btn)
	redo_btn.text = "Redo"
	redo_btn.pressed.connect(_do_redo)
	actions.add_child(redo_btn)
	load_btn.text = "Load"
	load_btn.pressed.connect(_open_load_dialog)
	actions.add_child(load_btn)
	save_btn.text = "Save"
	save_btn.pressed.connect(_open_save_dialog)
	actions.add_child(save_btn)
	toast_label.modulate = Color("fde68a")
	toast_label.add_theme_font_size_override("font_size", 11)
	actions.add_child(toast_label)

	stats_line1.modulate = Color("d8e5f5")
	stats_line1.add_theme_font_size_override("font_size", 12)
	root_col.add_child(stats_line1)
	stats_line2.modulate = Color("9eead7")
	stats_line2.add_theme_font_size_override("font_size", 12)
	root_col.add_child(stats_line2)

	# Middle row: spacer + right-side TabContainer (Springs | Colliders | Alpha)
	var mid_row := HBoxContainer.new()
	mid_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_col.add_child(mid_row)
	var mid_spacer := Control.new()
	mid_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid_row.add_child(mid_spacer)

	_build_tuning_panel(mid_row)

	# Side-by-Side captions
	var left_lbl := Label.new()
	left_lbl.text = "LEFT: SimMesh -> Surface (CPU)"
	left_lbl.modulate = Color("93c5fd")
	left_lbl.add_theme_font_size_override("font_size", 12)
	var right_lbl := Label.new()
	right_lbl.text = "RIGHT: SimMesh -> Bone Y-Fork 11b (GPU skin)"
	right_lbl.modulate = Color("67e8f9")
	right_lbl.add_theme_font_size_override("font_size", 12)
	right_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	left_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sbs_label_row.add_child(left_lbl)
	sbs_label_row.add_child(right_lbl)
	root_col.add_child(sbs_label_row)

	var help := Label.new()
	help.text = "Left-drag cloth to pull / tear   |   R mend   |   Right-drag orbit   |   Wheel zoom   |   Space pause   |   Ctrl+Z/Y Undo/Redo   |   Ctrl+S/O Save/Load   |   Paint ON: Left-drag"
	help.modulate = Color("8ca3bc")
	help.add_theme_font_size_override("font_size", 11)
	root_col.add_child(help)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	root_col.add_child(bar)
	play_btn.text = "Pause"
	play_btn.custom_minimum_size.x = 70
	play_btn.pressed.connect(_toggle_play)
	bar.add_child(play_btn)
	scrub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scrub.step = 1.0 / 60.0
	scrub.value_changed.connect(_on_scrub)
	scrub.drag_ended.connect(func(_changed): _finish_seek())
	bar.add_child(scrub)
	frame_label.custom_minimum_size.x = 104
	frame_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	bar.add_child(frame_label)
	mend.pressed.connect(_mend_cloth)
	bar.add_child(mend)

	file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	file_dialog.filters = PackedStringArray(["*.json ; Cloth Preset JSON"])
	file_dialog.file_selected.connect(_on_file_dialog_selected)
	ui.add_child(file_dialog)

func _make_tab_scroll(tab_name: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = tab_name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(268, 360)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tuning_tabs.add_child(scroll)
	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		pad.add_theme_constant_override(side, 8)
	scroll.add_child(pad)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 3)
	pad.add_child(col)
	return col

func _add_spring_check(parent: Control, key: String, label: String) -> void:
	var cb := CheckButton.new()
	cb.text = label
	cb.add_theme_font_size_override("font_size", 12)
	cb.toggled.connect(func(on: bool):
		if _suppress_ui or not _loaded:
			return
		sparrow.apply_live_settings({key: on}, false)
		_commit_history("%s=%s" % [label, str(on)])
	)
	parent.add_child(cb)
	_spring_checks[key] = cb

func _add_spring_slider(parent: Control, key: String, label: String, min_v: float, max_v: float, step_v: float, init_v: float, fmt := "%.2f", is_gravity := false, is_int := false, reconfig := false) -> void:
	var pair := _add_labeled_slider(parent, label, min_v, max_v, step_v, init_v, fmt)
	var sl: HSlider = pair[0]
	var vl: Label = pair[1]
	sl.value_changed.connect(func(v: float):
		vl.text = fmt % v
		if _suppress_ui or not _loaded:
			return
		if is_gravity:
			sparrow.apply_live_settings({"gravity": {"x": 0.0, "y": 0.0, "z": v}}, false)
		elif is_int:
			sparrow.apply_live_settings({key: int(roundi(v))}, reconfig)
		else:
			sparrow.apply_live_settings({key: v}, reconfig)
	)
	sl.drag_ended.connect(func(changed: bool):
		if changed and not _suppress_ui and _loaded:
			_commit_history(label)
	)
	_spring_sliders[key] = [sl, vl, fmt, is_gravity, is_int]

func _add_profile_spring_slider(parent: Control, key: String, label: String) -> void:
	var spec: Dictionary = ViewerProfile.SPARROW_VIEWER_SPRINGS[key]
	_add_spring_slider(parent, key, label, float(spec.min), float(spec.max), float(spec.step), float(spec.default),
		str(spec.get("fmt", "%.2f")), bool(spec.get("gravity", false)), bool(spec.get("integer", false)))

func _build_tuning_panel(parent: Control) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.09, 0.14, 0.88)
	sb.border_color = Color(0.32, 0.45, 0.60, 0.72)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	tuning_tabs.add_theme_stylebox_override("panel", sb)
	tuning_tabs.custom_minimum_size = Vector2(276, 390)
	tuning_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(tuning_tabs)

	# Tab 1: Springs (On/Off + Live Tuning)
	var sc := _make_tab_scroll("Springs")
	_add_spring_check(sc, "enableStandard", "Standard Spring")
	_add_profile_spring_slider(sc, "standardStiffness", "  Standard Stiffness")
	sc.add_child(HSeparator.new())
	_add_spring_check(sc, "enableStretch", "Stretch (Tether)")
	_add_profile_spring_slider(sc, "stretchStiffness", "  Stretch Stiffness")
	_add_profile_spring_slider(sc, "allowedStretch", "  Allowed Stretch")
	sc.add_child(HSeparator.new())
	_add_spring_check(sc, "enableBend", "Bend Spring")
	_add_profile_spring_slider(sc, "bendStiffness", "  Bend Stiffness")
	sc.add_child(HSeparator.new())
	_add_spring_check(sc, "enableDistance", "Distance (No Inward)")
	_add_profile_spring_slider(sc, "distanceMinNormalCm", "  Min Normal (cm, 0=NoIn)")
	_add_profile_spring_slider(sc, "distanceNormalStiffness", "  Normal Stiffness")
	_add_profile_spring_slider(sc, "distanceMaxNormalCm", "  Max Normal (-10=Off)")
	_add_profile_spring_slider(sc, "distanceStiffness", "  Radial Stiffness")
	_add_profile_spring_slider(sc, "distanceMaxCm", "  Radial Max (-1=Off)")
	sc.add_child(HSeparator.new())
	var phys_lbl := Label.new()
	phys_lbl.text = "Global Physics"
	phys_lbl.add_theme_color_override("font_color", Color("52ddd4"))
	phys_lbl.add_theme_font_size_override("font_size", 12)
	sc.add_child(phys_lbl)
	_add_profile_spring_slider(sc, "gravityZ", "Gravity Z (cm/s²)")
	_add_profile_spring_slider(sc, "damping", "Damping")
	_add_profile_spring_slider(sc, "stiffness", "Target Pull")
	_add_profile_spring_slider(sc, "worldDampingLocation", "World Damp Loc")
	_add_profile_spring_slider(sc, "worldDampingRotation", "World Damp Rot")
	_add_profile_spring_slider(sc, "subSteps", "SubSteps")
	_add_profile_spring_slider(sc, "particleRadius", "Particle Radius (cm)")
	_add_profile_spring_slider(sc, "particleFriction", "Friction")
	var rst_phys := Button.new()
	rst_phys.text = "Reset Physics Defaults"
	rst_phys.pressed.connect(func():
		sparrow.reset_physics_defaults()
		_sync_all_ui_from_runtime()
		_pending_reset = true
		_commit_history("Reset Defaults")
		_show_toast("Defaults restored")
	)
	sc.add_child(rst_phys)

	# Tab 2: Colliders (Limb Cloth Collidable groups)
	var cc := _make_tab_scroll("Colliders")
	var col_hdr := Label.new()
	col_hdr.text = "Cloth Collidable Groups"
	col_hdr.add_theme_color_override("font_color", Color("52ddd4"))
	col_hdr.add_theme_font_size_override("font_size", 12)
	cc.add_child(col_hdr)
	for grp in SparrowRuntime.COLLIDABLE_GROUP_ORDER:
		var cb := CheckButton.new()
		cb.text = str(COLLIDER_GROUP_LABELS.get(grp, grp))
		cb.button_pressed = true
		cb.add_theme_font_size_override("font_size", 12)
		cb.toggled.connect(func(on: bool):
			if _suppress_ui or not _loaded:
				return
			sparrow.collidable_groups[grp] = on
			_commit_history("Collider %s=%s" % [grp, str(on)])
			_draw_all()
		)
		cc.add_child(cb)
		_collider_checks[grp] = cb
	cc.add_child(HSeparator.new())
	var sc_pair := _add_labeled_slider(cc, "Collider Radius Scale", 0.70, 1.40, 0.02, 1.0, "%.2f")
	_collider_scale_slider = sc_pair[0]
	_collider_scale_lbl = sc_pair[1]
	_collider_scale_slider.value_changed.connect(func(v: float):
		_collider_scale_lbl.text = "%.2f" % v
		if _suppress_ui or not _loaded:
			return
		sparrow.collider_radius_scale = v
		_draw_all()
	)
	_collider_scale_slider.drag_ended.connect(func(changed: bool):
		if changed and not _suppress_ui and _loaded:
			_commit_history("Collider Scale")
	)
	var legend := Label.new()
	legend.text = "Wireframe Colors:\n• Cyan: Upper / Lower Arm\n• Emerald: Upper / Lower Leg\n• Amber: Torso / Head"
	legend.modulate = Color("9fb6cf")
	legend.add_theme_font_size_override("font_size", 11)
	cc.add_child(legend)

	# Tab 3: Alpha (Vertex Alpha Gradient & Brush)
	var ac := _make_tab_scroll("Alpha")
	var pr_row := HBoxContainer.new()
	ac.add_child(pr_row)
	for pr in SparrowRuntime.ALPHA_PRESETS:
		preset_opt.add_item(pr.label)
	preset_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preset_opt.item_selected.connect(func(idx: int):
		if _suppress_ui or not _loaded:
			return
		_sync_gradient_sliders_from_preset(idx)
		_apply_gradient_from_ui(true)
	)
	pr_row.add_child(preset_opt)
	var reset_btn := Button.new()
	reset_btn.text = "Reset"
	reset_btn.pressed.connect(func():
		sparrow.reset_alpha_default()
		_pending_reset = true
		_sync_gradient_sliders_from_preset(0)
		_commit_history("Reset Alpha")
		_draw_all()
	)
	pr_row.add_child(reset_btn)

	ramp_rect.custom_minimum_size = Vector2(236, 16)
	ramp_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ramp_rect.stretch_mode = TextureRect.STRETCH_SCALE
	ac.add_child(ramp_rect)
	var ramp_cap := HBoxContainer.new()
	ac.add_child(ramp_cap)
	var rl := Label.new(); rl.text = "0.0 Stiff"; rl.add_theme_font_size_override("font_size", 10); rl.modulate = Color("9fb6cf"); rl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var rr := Label.new(); rr.text = "1.0 Free"; rr.add_theme_font_size_override("font_size", 10); rr.modulate = Color("f8fafc")
	ramp_cap.add_child(rl); ramp_cap.add_child(rr)

	var p_pair := _add_labeled_slider(ac, "Pin Band", 0.0, 0.45, 0.01, 0.10)
	pin_slider = p_pair[0]; pin_val = p_pair[1]
	var m_pair := _add_labeled_slider(ac, "Mid Alpha", 0.0, 1.0, 0.01, 0.70)
	mid_slider = m_pair[0]; mid_val = m_pair[1]
	var f_pair := _add_labeled_slider(ac, "Free Start", 0.15, 1.0, 0.01, 0.50)
	free_slider = f_pair[0]; free_val = f_pair[1]
	var x_pair := _add_labeled_slider(ac, "Max Alpha", 0.10, 1.0, 0.01, 0.90)
	max_slider = x_pair[0]; max_val = x_pair[1]
	for sl in [pin_slider, mid_slider, free_slider, max_slider]:
		sl.value_changed.connect(func(_v): _apply_gradient_from_ui(false))
		sl.drag_ended.connect(func(changed: bool):
			if changed and not _suppress_ui and _loaded:
				_commit_history("Alpha Gradient")
		)

	ac.add_child(HSeparator.new())
	paint_toggle.text = "Paint Brush (Left-Drag)"
	paint_toggle.button_pressed = false
	paint_toggle.toggled.connect(func(_v):
		if not paint_toggle.button_pressed:
			brush_cursor_mesh.clear_surfaces()
	)
	ac.add_child(paint_toggle)

	var pa_pair := _add_labeled_slider(ac, "Paint Alpha", 0.0, 1.0, 0.02, 0.0)
	paint_alpha_slider = pa_pair[0]; paint_alpha_val = pa_pair[1]
	paint_alpha_slider.value_changed.connect(func(v): paint_alpha_val.text = "%.2f" % v)
	var br_pair := _add_labeled_slider(ac, "Brush Radius (m)", 0.08, 0.35, 0.01, 0.18)
	brush_rad_slider = br_pair[0]; brush_rad_val = br_pair[1]
	brush_rad_slider.value_changed.connect(func(v): brush_rad_val.text = "%.2f" % v)

func _sync_all_ui_from_runtime() -> void:
	_suppress_ui = true
	sim_method_opt.select(sparrow.simulation_method)
	for key in _spring_checks.keys():
		(_spring_checks[key] as CheckButton).button_pressed = bool(sparrow.sim_settings.get(key, true))
	for key in _spring_sliders.keys():
		var info: Array = _spring_sliders[key]
		var sl: HSlider = info[0]
		var vl: Label = info[1]
		var fmt: String = info[2]
		var is_grav: bool = info[3]
		var viewer_gravity_default := float(ViewerProfile.SPARROW_VIEWER_SPRINGS.gravityZ.default)
		var v := float(sparrow.sim_settings.get("gravity", {}).get("z", viewer_gravity_default)) if is_grav else float(sparrow.sim_settings.get(key, sl.value))
		sl.value = v
		vl.text = fmt % v
	for grp in _collider_checks.keys():
		(_collider_checks[grp] as CheckButton).button_pressed = bool(sparrow.collidable_groups.get(grp, true))
	if _collider_scale_slider != null:
		_collider_scale_slider.value = sparrow.collider_radius_scale
		_collider_scale_lbl.text = "%.2f" % sparrow.collider_radius_scale
	_suppress_ui = false
	_sync_gradient_sliders_from_preset(0)
	_refresh_undo_redo_ui()

func _sync_gradient_sliders_from_preset(index: int) -> void:
	if index < 0 or index >= SparrowRuntime.ALPHA_PRESETS.size():
		return
	var pr: Dictionary = SparrowRuntime.ALPHA_PRESETS[index]
	_suppress_ui = true
	preset_opt.select(index)
	pin_slider.value = float(pr.pin_end)
	mid_slider.value = float(pr.mid_alpha)
	free_slider.value = float(pr.free_start)
	max_slider.value = float(pr.max_alpha)
	pin_val.text = "%.2f" % pin_slider.value
	mid_val.text = "%.2f" % mid_slider.value
	free_val.text = "%.2f" % free_slider.value
	max_val.text = "%.2f" % max_slider.value
	_suppress_ui = false
	_refresh_ramp_texture()

func _refresh_ramp_texture() -> void:
	var p0 := clampf(pin_slider.value, 0.0, 0.85)
	var p2 := clampf(maxf(free_slider.value, p0 + 0.06), 0.06, 1.0)
	var p1 := lerpf(p0, p2, 0.45)
	var ma := clampf(mid_slider.value, 0.0, 1.0)
	var mx := clampf(max_slider.value, 0.0, 1.0)
	var img := Image.create(128, 1, false, Image.FORMAT_RGBA8)
	for x in 128:
		var t := float(x) / 127.0
		var a := mx
		if t <= p0: a = 0.0
		elif t < p1: a = lerpf(0.0, ma, (t - p0) / maxf(1e-5, p1 - p0))
		elif t < p2: a = lerpf(ma, mx, (t - p1) / maxf(1e-5, p2 - p1))
		a = clampf(a, 0.0, 1.0)
		var c := _heatmap_color(a) if simmesh_opt.selected == SIM_HEATMAP else _gray_color(a)
		img.set_pixel(x, 0, c)
	ramp_rect.texture = ImageTexture.create_from_image(img)

func _apply_gradient_from_ui(record_history: bool) -> void:
	if _suppress_ui or not _loaded:
		return
	pin_val.text = "%.2f" % pin_slider.value
	mid_val.text = "%.2f" % mid_slider.value
	free_val.text = "%.2f" % free_slider.value
	max_val.text = "%.2f" % max_slider.value
	var p0 := pin_slider.value
	var p2 := maxf(free_slider.value, p0 + 0.06)
	var p1 := lerpf(p0, p2, 0.45)
	sparrow.apply_alpha_gradient(p0, p1, mid_slider.value, p2, max_slider.value)
	_refresh_ramp_texture()
	_pending_reset = true
	if record_history:
		_commit_history("Alpha Preset")
	_draw_all()

func _capture_state() -> Dictionary:
	return sparrow.export_settings_dict({
		"preset": preset_opt.selected,
		"pin": pin_slider.value,
		"mid": mid_slider.value,
		"free": free_slider.value,
		"max": max_slider.value,
	})

func _reset_history() -> void:
	history.reset(_capture_state())
	_refresh_undo_redo_ui()

func _commit_history(label: String) -> void:
	history.push(label, _capture_state())
	_refresh_undo_redo_ui()

func _refresh_undo_redo_ui() -> void:
	undo_btn.disabled = not history.can_undo()
	redo_btn.disabled = not history.can_redo()
	undo_btn.text = "Undo (%d)" % history.undo_count() if history.can_undo() else "Undo"
	redo_btn.text = "Redo (%d)" % history.redo_count() if history.can_redo() else "Redo"

func _apply_history_snapshot(state: Dictionary, msg: String) -> void:
	if state.is_empty():
		return
	sparrow.import_settings_dict(state, false)
	_sync_all_ui_from_runtime()
	if state.has("ui") and state.ui is Dictionary:
		_suppress_ui = true
		var u: Dictionary = state.ui
		if u.has("pin"): pin_slider.value = float(u.pin); pin_val.text = "%.2f" % pin_slider.value
		if u.has("mid"): mid_slider.value = float(u.mid); mid_val.text = "%.2f" % mid_slider.value
		if u.has("free"): free_slider.value = float(u.free); free_val.text = "%.2f" % free_slider.value
		if u.has("max"): max_slider.value = float(u.max); max_val.text = "%.2f" % max_slider.value
		_suppress_ui = false
		_refresh_ramp_texture()
	_refresh_undo_redo_ui()
	_show_toast(msg)
	_draw_all()

func _do_undo() -> void:
	if not history.can_undo():
		return
	var lbl := history.peek_undo_label()
	_apply_history_snapshot(history.undo(), "Undo: " + lbl)

func _do_redo() -> void:
	if not history.can_redo():
		return
	var lbl := history.peek_redo_label()
	_apply_history_snapshot(history.redo(), "Redo: " + lbl)

func _open_save_dialog() -> void:
	_file_dialog_mode = "save"
	var abs_dir := ProjectSettings.globalize_path(PRESETS_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	file_dialog.current_dir = abs_dir
	file_dialog.current_file = sparrow.character_id + "_preset.json"
	file_dialog.popup_centered_ratio(0.6)

func _open_load_dialog() -> void:
	_file_dialog_mode = "load"
	var abs_dir := ProjectSettings.globalize_path(PRESETS_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	file_dialog.current_dir = abs_dir
	file_dialog.popup_centered_ratio(0.6)

func _on_file_dialog_selected(path: String) -> void:
	if _file_dialog_mode == "save":
		if sparrow.save_settings_file(path, _capture_state().ui):
			_show_toast("Saved " + path.get_file())
		else:
			_show_toast("Save ERR: " + sparrow.last_error)
	else:
		var res := sparrow.load_settings_file(path)
		if res.ok:
			_sync_all_ui_from_runtime()
			_commit_history("Load " + path.get_file())
			_pending_reset = true
			_show_toast("Loaded " + path.get_file())
			_draw_all()
		else:
			_show_toast("Load ERR: " + str(res.error))

func _show_toast(msg: String) -> void:
	toast_label.text = msg

func _populate_skeleton_and_skin(skel: Skeleton3D) -> Skin:
	skel.clear_bones()
	var skin := Skin.new()
	for i in sparrow.bone_names.size():
		skel.add_bone(sparrow.bone_names[i])
		var par := sparrow.bone_parents[i]
		if par >= 0:
			skel.set_bone_parent(i, par)
			skel.set_bone_rest(i, Transform3D(Basis.IDENTITY, sparrow.bone_rest[i] - sparrow.bone_rest[par]))
		else:
			skel.set_bone_rest(i, Transform3D(Basis.IDENTITY, sparrow.bone_rest[i]))
		skin.add_bind(i, Transform3D(Basis.IDENTITY, -sparrow.bone_rest[i]))
	skel.reset_bone_poses()
	return skin

func _orient_render_surface(verts: PackedVector3Array, normals: PackedVector3Array, tangents: PackedFloat32Array, indices: PackedInt32Array) -> Dictionary:
	var n_tris := indices.size() / 3
	if n_tris <= 0 or normals.size() != verts.size():
		return {"normals": normals, "tangents": tangents, "flipped": false}
	var stride := maxi(1, n_tris / 300)
	var pos_cnt := 0
	var neg_cnt := 0
	for t in range(0, n_tris, stride):
		var k := t * 3
		var ia := indices[k]
		var ib := indices[k + 1]
		var ic := indices[k + 2]
		if ia < 0 or ib < 0 or ic < 0 or ia >= verts.size() or ib >= verts.size() or ic >= verts.size():
			continue
		var fn := (verts[ib] - verts[ia]).cross(verts[ic] - verts[ia])
		var d := fn.dot(normals[ia])
		if d > 1e-10:
			pos_cnt += 1
		elif d < -1e-10:
			neg_cnt += 1
	if pos_cnt <= neg_cnt:
		return {"normals": normals, "tangents": tangents, "flipped": false}
	var out_n := PackedVector3Array()
	out_n.resize(normals.size())
	for i in normals.size():
		out_n[i] = -normals[i]
	var out_t := tangents
	if tangents.size() == verts.size() * 4:
		out_t = tangents.duplicate()
		for i in verts.size():
			out_t[i * 4 + 3] = -out_t[i * 4 + 3]
	return {"normals": out_n, "tangents": out_t, "flipped": true}

func _build_section_arrays(sec: Dictionary, bones_arr: PackedInt32Array, weights_arr: PackedFloat32Array) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = sec.vertices
	var raw_tan: PackedFloat32Array = sec.get("tangents", PackedFloat32Array())
	var oriented := _orient_render_surface(sec.vertices, sec.normals, raw_tan, sec.indices)
	arrays[Mesh.ARRAY_NORMAL] = oriented.normals
	var uvs: PackedVector2Array = sec.get("uvs", PackedVector2Array())
	if uvs.size() == sec.vertices.size():
		arrays[Mesh.ARRAY_TEX_UV] = uvs
	var tangents: PackedFloat32Array = oriented.tangents
	if tangents.size() == sec.vertices.size() * 4:
		arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_BONES] = bones_arr
	arrays[Mesh.ARRAY_WEIGHTS] = weights_arr
	arrays[Mesh.ARRAY_INDEX] = sec.indices
	return arrays

static func _is_weapon_section(sec_name: String) -> bool:
	var lo := sec_name.to_lower()
	return ("bow" in lo) or ("arrow" in lo) or ("string" in lo)

func _build_rigs() -> void:
	var shared_skin := _populate_skeleton_and_skin(skeleton)
	_populate_skeleton_and_skin(skeleton_cmp)

	_body_mesh_fallback = ArrayMesh.new()
	_body_mesh_paragon = ArrayMesh.new()
	for sec in sparrow.sections:
		if sec.isCloak:
			continue
		var arrays := _build_section_arrays(sec, sec.bones, sec.weights)
		if sec.visibleByDefault:
			_body_mesh_fallback.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			_body_mesh_fallback.surface_set_material(_body_mesh_fallback.get_surface_count() - 1, _make_material(sec.name))
		if _paragon_loaded and (sec.visibleByDefault or "eyelash" in sec.name.to_lower() or (_include_weapon_sections and _is_weapon_section(sec.name))):
			var pmat := paragon_lib.get_material(sec.name)
			var mat: Material = pmat if pmat != null else _make_material(sec.name)
			_body_mesh_paragon.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			_body_mesh_paragon.surface_set_material(_body_mesh_paragon.get_surface_count() - 1, mat)

	_bone_cloak_mesh = ArrayMesh.new()
	var c_arrays := _build_section_arrays(sparrow.cloak_section, sparrow.cloak_bone_skin_bones, sparrow.cloak_bone_skin_weights)
	_bone_cloak_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, c_arrays)

	body_mesh_inst.skin = shared_skin
	bone_cloak_mesh_inst.mesh = _bone_cloak_mesh
	bone_cloak_mesh_inst.skin = shared_skin

	body_mesh_inst_cmp.skin = shared_skin
	bone_cloak_mesh_inst_cmp.mesh = _bone_cloak_mesh
	bone_cloak_mesh_inst_cmp.skin = shared_skin

func _apply_material_mode() -> void:
	var use_paragon := _paragon_loaded and paragon_toggle.button_pressed
	var active_body := _body_mesh_paragon if use_paragon else _body_mesh_fallback
	var active_cloak: Material = _cloak_mat_paragon if (use_paragon and _cloak_mat_paragon != null) else _cloak_mat_fallback
	body_mesh_inst.mesh = active_body
	body_mesh_inst_cmp.mesh = active_body
	cloak_mesh_inst.material_override = active_cloak
	bone_cloak_mesh_inst.material_override = active_cloak
	bone_cloak_mesh_inst_cmp.material_override = active_cloak

func _apply_view_mode_layout() -> void:
	var vm := mode_opt.selected
	if vm == VIEW_SIDE_BY_SIDE:
		rig_primary.position = Vector3(SIDE_OFFSET_X, 0.0, 0.0)
		rig_compare.position = Vector3(-SIDE_OFFSET_X, 0.0, 0.0)
		rig_compare.visible = true
		cloak_mesh_inst.visible = (simmesh_opt.selected < SIM_GRAYSCALE)
		bone_cloak_mesh_inst.visible = false
		bone_cloak_mesh_inst_cmp.visible = true
		sbs_label_row.visible = true
		if _dist < 4.2: _dist = 4.65
	elif vm == VIEW_BONE:
		rig_primary.position = Vector3.ZERO
		rig_compare.visible = false
		cloak_mesh_inst.visible = false
		bone_cloak_mesh_inst.visible = (simmesh_opt.selected < SIM_GRAYSCALE)
		sbs_label_row.visible = false
		if _dist > 4.2: _dist = 3.90
	else:
		rig_primary.position = Vector3.ZERO
		rig_compare.visible = false
		cloak_mesh_inst.visible = (simmesh_opt.selected < SIM_GRAYSCALE)
		bone_cloak_mesh_inst.visible = false
		sbs_label_row.visible = false
		if _dist > 4.2: _dist = 3.90

func _populate_clips() -> void:
	clip_opt.clear()
	for i in sparrow.motion.names.size():
		var key := sparrow.motion.names[i]
		var label := str(sparrow.motion.clips[key].get("label", key))
		clip_opt.add_item("%s (%s)" % [label, key], i)
		clip_opt.set_item_metadata(i, key)

func _select_clip_by_key(key: String) -> void:
	if not sparrow.motion.clips.has(key):
		key = sparrow.motion.names[0]
	_clip_key = key
	for i in clip_opt.item_count:
		if str(clip_opt.get_item_metadata(i)) == key:
			clip_opt.select(i)
			break
	_elapsed = 0.0
	scrub.max_value = float(sparrow.motion.clips[key].duration)
	scrub.set_value_no_signal(0.0)
	_pending_reset = true
	_advance_frame(0.0, true)

func _toggle_play() -> void:
	_playing = not _playing
	play_btn.text = "Pause" if _playing else "Play"

func _on_scrub(value: float) -> void:
	if _playing: _toggle_play()
	_elapsed = value
	_seeking = true
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_finish_seek()

func _finish_seek() -> void:
	if not _loaded or not _seeking: return
	_seeking = false
	_warmup_to(_elapsed)

func _warmup_to(target_time: float) -> void:
	var dt := 1.0 / 60.0
	var steps := maxi(0, roundi(target_time / dt))
	for i in steps:
		sparrow.step(_clip_key, float(i) * dt, dt, i == 0, strap_toggle.button_pressed, SparrowRuntime.MODE_BOTH)
	sparrow.step(_clip_key, target_time, dt, steps == 0, strap_toggle.button_pressed, SparrowRuntime.MODE_BOTH)
	_pending_reset = false
	_draw_all()

func _advance_frame(dt: float, force_reset := false) -> void:
	if not _loaded: return
	var duration := float(sparrow.motion.clips[_clip_key].duration)
	if not force_reset and not _pending_reset:
		_elapsed = fposmod(_elapsed + dt, duration)
	var ok := sparrow.step(_clip_key, _elapsed, 1.0 / 60.0, force_reset or _pending_reset, strap_toggle.button_pressed, SparrowRuntime.MODE_BOTH)
	if not ok:
		stats_line1.text = "Simulation error: %s" % sparrow.last_error
		push_error(stats_line1.text)
		_playing = false
		return
	_pending_reset = false
	scrub.set_value_no_signal(_elapsed)
	_draw_all()

func _physics_process(dt: float) -> void:
	if _capturing or not _loaded: return
	if _seeking and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_finish_seek()
	if _paint_dirty:
		_paint_reconfig_accum += dt
		if _paint_reconfig_accum >= 0.08:
			_paint_reconfig_accum = 0.0
			_paint_dirty = false
			sparrow.reconfigure_cloak_alpha()
			_pending_reset = true
	if _playing or _pending_reset:
		_advance_frame(1.0 / 60.0, _pending_reset)
	elif tear.moving():
		_draw_all()

func _mend_cloth() -> void:
	tear = TearSurface.new()
	_draw_all()

func _cloth_mask(count: int) -> PackedFloat32Array:
	var mask := PackedFloat32Array()
	mask.resize(count)
	for i in count:
		if not sparrow.has_cloth_render:
			if sparrow.sim_travel_cm[i] > 0: mask[i] = sparrow.sim_alpha[i]
			continue
		for j in 3:
			var v := sparrow.map_src_idx[3*i+j]
			if sparrow.sim_travel_cm[v] > 0:
				mask[i] += sparrow.sim_alpha[v]*sparrow.map_bary_dist[4*i+j]
	return mask

func _draw_all() -> void:
	if not _loaded: return
	var sim_on := sim_toggle.button_pressed
	var vm := mode_opt.selected
	var sm_mode := simmesh_opt.selected
	_apply_view_mode_layout()

	sparrow.apply_to_skeleton(skeleton, sim_on)
	if rig_compare.visible:
		sparrow.apply_to_skeleton(skeleton_cmp, sim_on)

	var c_pts := sparrow.cloak_points if sim_on else sparrow.cloak_targets
	var c_nrm := sparrow.cloak_normals if sim_on else sparrow.cloak_target_normals
	var s_pts := sparrow.sim_points if sim_on else sparrow.sim_targets
	var c_ids: PackedInt32Array = sparrow.cloak_section.indices
	var can_tear := sim_on and not "hair" in str(sparrow.cloak_section.get("name", "")).to_lower()
	if can_tear and tear.points.is_empty():
		tear.bind_surface(c_pts, c_ids, _cloth_mask(c_pts.size()))
	if can_tear:
		tear.step(c_pts)
		if tear.moving() or tear.tear_count > 0:
			c_pts = tear.points
			c_ids = tear.indices
			c_nrm = SparrowRuntime.compute_normals(c_pts,c_ids)
	elif tear.grip >= 0:
		tear.release()
	mend.text = "Mend [R]  ·  %d" % tear.tear_count
	mend.disabled = tear.tear_count == 0

	_surface_upload_ms = 0.0
	if vm == VIEW_SURFACE or vm == VIEW_SIDE_BY_SIDE:
		var tu0 := Time.get_ticks_usec()
		cloak_mesh.clear_surfaces()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = c_pts
		var raw_c_tan: PackedFloat32Array = sparrow.cloak_section.get("tangents", PackedFloat32Array())
		if can_tear and tear.tear_count > 0 and not raw_c_tan.is_empty():
			raw_c_tan = raw_c_tan.duplicate()
			for i in range(raw_c_tan.size()/4,c_pts.size()):
				for j in 4: raw_c_tan.append(raw_c_tan[tear.source[i]*4+j])
		var c_oriented := _orient_render_surface(c_pts, c_nrm, raw_c_tan, c_ids)
		arrays[Mesh.ARRAY_NORMAL] = c_oriented.normals
		var c_uvs: PackedVector2Array = sparrow.cloak_section.get("uvs", PackedVector2Array())
		if can_tear and tear.tear_count > 0 and not c_uvs.is_empty():
			c_uvs = c_uvs.duplicate()
			for i in range(c_uvs.size(),c_pts.size()): c_uvs.append(c_uvs[tear.source[i]])
		if c_uvs.size() == c_pts.size():
			arrays[Mesh.ARRAY_TEX_UV] = c_uvs
		var c_tan: PackedFloat32Array = c_oriented.tangents
		if c_tan.size() == c_pts.size() * 4:
			arrays[Mesh.ARRAY_TANGENT] = c_tan
		arrays[Mesh.ARRAY_INDEX] = c_ids
		cloak_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_surface_upload_ms = float(Time.get_ticks_usec() - tu0) * 0.001

	sparrow.evaluate_bone_cloak_comparison()

	var overlay_off := rig_primary.position
	sim_wire_mesh.clear_surfaces()
	sim_solid_mesh.clear_surfaces()
	if sm_mode == SIM_WIRE:
		_draw_sim_wireframe(s_pts, overlay_off, false)
	elif sm_mode == SIM_GRAYSCALE:
		_draw_sim_solid(s_pts, overlay_off, false)
		_draw_sim_wireframe(s_pts, overlay_off, true)
	elif sm_mode == SIM_HEATMAP:
		_draw_sim_solid(s_pts, overlay_off, true)
		_draw_sim_wireframe(s_pts, overlay_off, true)

	cloak_bones_mesh.clear_surfaces()
	if bones_toggle.button_pressed and not sparrow.cloak_bone_defs.is_empty():
		var bone_off := rig_compare.position if vm == VIEW_SIDE_BY_SIDE else rig_primary.position
		_draw_cloak_bones(bone_off, sim_on)

	collider_mesh.clear_surfaces()
	if collider_toggle.button_pressed:
		_draw_colliders(rig_primary.position)

	var surf_map_total := sparrow.surface_map_ms + _surface_upload_ms
	var surf_total := sparrow.sim_solve_ms + surf_map_total + sparrow.straps_ms
	var bone_total := sparrow.sim_solve_ms + sparrow.bone_map_ms + sparrow.straps_ms
	var map_speedup := surf_map_total / maxf(0.001, sparrow.bone_map_ms)

	stats_line1.text = (
		"%s | Sim %dv/%dt | %d caps | Pin %d/Free %d | Dist=%s (MinN %.1f) | Peak S %.1f/B %.1f cm"
		% [
			sparrow.character_label,
			sparrow.sim_rest.size(),
			sparrow.sim_indices.size() / 3,
			sparrow.active_shapes.size(),
			sparrow.sim_fixed_count,
			sparrow.sim_moving_count,
			"ON" if bool(sparrow.sim_settings.get("enableDistance", false)) else "OFF",
			float(sparrow.sim_settings.get("distanceMinNormalCm", 0.0)),
			sparrow.peak_offset_m * 100.0,
			sparrow.bone_peak_offset_m * 100.0,
		]
	)
	stats_line2.text = (
		"%s | Surface %.2f ms (Map/Up %.2f) | Bone %.2f ms (11b Map %.3f, %.0fx) | RMS %.1f cm"
		% [
			SparrowRuntime.SIM_METHOD_LABELS[sparrow.simulation_method],
			surf_total, surf_map_total,
			bone_total, sparrow.bone_map_ms, map_speedup,
			sparrow.bone_vs_surface_rms_m * 100.0,
		]
	)
	var duration := float(sparrow.motion.clips[_clip_key].duration)
	frame_label.text = "%.2f / %.2f s" % [_elapsed, duration]
	_refresh_ramp_texture()
	_update_camera()

func _draw_sim_wireframe(pts: PackedVector3Array, offset: Vector3, subtle_edges: bool) -> void:
	var nrm := SparrowRuntime.compute_normals(pts, sparrow.sim_indices)
	var push_m := 0.004
	sim_wire_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for k in range(0, sparrow.sim_indices.size(), 3):
		var a := sparrow.sim_indices[k]
		var b := sparrow.sim_indices[k + 1]
		var c := sparrow.sim_indices[k + 2]
		for pair in [[a, b], [b, c], [c, a]]:
			var i0: int = pair[0]
			var i1: int = pair[1]
			var c0 := Color(0.28, 0.36, 0.48) if subtle_edges else _heatmap_color(sparrow.sim_alpha[i0])
			var c1 := Color(0.28, 0.36, 0.48) if subtle_edges else _heatmap_color(sparrow.sim_alpha[i1])
			sim_wire_mesh.surface_set_color(c0)
			sim_wire_mesh.surface_add_vertex(pts[i0] + nrm[i0] * push_m + offset)
			sim_wire_mesh.surface_set_color(c1)
			sim_wire_mesh.surface_add_vertex(pts[i1] + nrm[i1] * push_m + offset)
	sim_wire_mesh.surface_end()

func _draw_sim_solid(pts: PackedVector3Array, offset: Vector3, heatmap: bool) -> void:
	var moved := PackedVector3Array()
	moved.resize(pts.size())
	var colors := PackedColorArray()
	colors.resize(pts.size())
	for i in pts.size():
		moved[i] = pts[i] + offset
		colors[i] = _heatmap_color(sparrow.sim_alpha[i]) if heatmap else _gray_color(sparrow.sim_alpha[i])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = moved
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = sparrow.sim_indices
	sim_solid_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

func _add_diamond(mesh: ImmediateMesh, center: Vector3, r: float, color: Color) -> void:
	var pts := [
		center + Vector3(r, 0, 0), center + Vector3(-r, 0, 0),
		center + Vector3(0, r, 0), center + Vector3(0, -r, 0),
		center + Vector3(0, 0, r), center + Vector3(0, 0, -r),
	]
	for p in [[0,2],[0,3],[0,4],[0,5],[1,2],[1,3],[1,4],[1,5],[2,4],[2,5],[3,4],[3,5]]:
		mesh.surface_set_color(color); mesh.surface_add_vertex(pts[p[0]])
		mesh.surface_set_color(color); mesh.surface_add_vertex(pts[p[1]])

func _draw_cloak_bones(offset: Vector3, sim_on: bool) -> void:
	var pos_by_idx := {}
	for k in sparrow.cloak_bone_defs.size():
		var def: Dictionary = sparrow.cloak_bone_defs[k]
		var bidx: int = def.boneIndex
		pos_by_idx[bidx] = (sparrow.world_pos[bidx] if sim_on else sparrow.cloak_bone_anim_pos[k]) + offset

	cloak_bones_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for def in sparrow.cloak_bone_defs:
		var bidx: int = def.boneIndex
		var p_idx: int = def.parent
		var branch: String = def.branch
		var col := Color("facc15")
		if branch == "left": col = Color("22d3ee")
		elif branch == "right": col = Color("fb7185")
		var bp: Vector3 = pos_by_idx[bidx]
		_add_diamond(cloak_bones_mesh, bp, 0.018, col)
		if pos_by_idx.has(p_idx):
			var seg_col := Color("fde68a") if (def.name == "cloak_l_0" or def.name == "cloak_r_0") else col
			cloak_bones_mesh.surface_set_color(seg_col); cloak_bones_mesh.surface_add_vertex(pos_by_idx[p_idx])
			cloak_bones_mesh.surface_set_color(col); cloak_bones_mesh.surface_add_vertex(bp)
	cloak_bones_mesh.surface_end()

func _add_ring(mesh: ImmediateMesh, center: Vector3, u: Vector3, v: Vector3, radius: float, color: Color, segs := 16) -> void:
	for i in segs:
		var t0 := TAU * float(i) / float(segs)
		var t1 := TAU * float(i + 1) / float(segs)
		mesh.surface_set_color(color); mesh.surface_add_vertex(center + (u * cos(t0) + v * sin(t0)) * radius)
		mesh.surface_set_color(color); mesh.surface_add_vertex(center + (u * cos(t1) + v * sin(t1)) * radius)

func _draw_colliders(offset: Vector3) -> void:
	collider_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in sparrow.active_shapes.size():
		var shape: Array = sparrow.active_shapes[i]
		var grp := sparrow.active_shape_groups[i] if i < sparrow.active_shape_groups.size() else "torso"
		if grp == "floor":
			continue
		var a: Vector3 = shape[0] + offset
		var b: Vector3 = shape[1] + offset
		var ra: float = shape[2]
		var rb: float = shape[3]
		if maxf(ra, rb) > 1.0:
			continue
		var col := _collider_color(grp)
		var axis := b - a
		if axis.length_squared() < 1e-6:
			_add_ring(collider_mesh, a, Vector3.RIGHT, Vector3.UP, ra, col, 16)
			_add_ring(collider_mesh, a, Vector3.RIGHT, Vector3.BACK, ra, col, 16)
			_add_ring(collider_mesh, a, Vector3.UP, Vector3.BACK, ra, col, 16)
			continue
		var dir := axis.normalized()
		var u := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
		var v := dir.cross(u).normalized()
		_add_ring(collider_mesh, a, u, v, ra, col, 14)
		_add_ring(collider_mesh, b, u, v, rb, col, 14)
		for side in [u, -u, v, -v]:
			collider_mesh.surface_set_color(col); collider_mesh.surface_add_vertex(a + side * ra)
			collider_mesh.surface_set_color(col); collider_mesh.surface_add_vertex(b + side * rb)
	collider_mesh.surface_end()

func _draw_brush_cursor(hit: Dictionary) -> void:
	brush_cursor_mesh.clear_surfaces()
	if not hit.get("hit", false) or not paint_toggle.button_pressed or simmesh_opt.selected == SIM_OFF:
		return
	var n: Vector3 = hit.normal
	var u := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	var v := n.cross(u).normalized()
	brush_cursor_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	_add_ring(brush_cursor_mesh, hit.pos + n * 0.01, u, v, brush_rad_slider.value, Color("fde047"), 28)
	brush_cursor_mesh.surface_end()

func _update_camera() -> void:
	var target := Vector3(0.0, _cam_height, 0.0)
	if not _ref_lock_origin:
		var pelvis_idx: int = sparrow.bone_index.get("pelvis", 0)
		var pelvis_pos := sparrow.world_pos[pelvis_idx] if sparrow.world_pos.size() > pelvis_idx else Vector3(0.0, 1.0, 0.0)
		target = Vector3(pelvis_pos.x, _cam_height, pelvis_pos.z)
	var cos_p := cos(_pitch)
	var offset := Vector3(sin(_yaw) * cos_p, -sin(_pitch), cos(_yaw) * cos_p) * _dist
	camera.position = target + offset
	camera.look_at(target, Vector3.UP)

func _paint_at_screen_pos(screen_pos: Vector2, shift_held: bool) -> void:
	if not _loaded or simmesh_opt.selected == SIM_OFF: return
	var origin := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	var hit := sparrow.raycast_simmesh(origin, dir, rig_primary.position)
	_last_cursor_hit = hit
	_draw_brush_cursor(hit)
	if not hit.get("hit", false): return
	var target_a := 0.0 if shift_held else paint_alpha_slider.value
	var changed := sparrow.paint_alpha_at_world(hit.pos - rig_primary.position, brush_rad_slider.value, target_a, 0.55, false)
	if changed > 0:
		_paint_dirty = true
		_draw_all()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.ctrl_pressed:
			if event.keycode == KEY_Z and event.shift_pressed:
				_do_redo(); return
			elif event.keycode == KEY_Z:
				_do_undo(); return
			elif event.keycode == KEY_Y:
				_do_redo(); return
			elif event.keycode == KEY_S:
				_open_save_dialog(); return
			elif event.keycode == KEY_O:
				_open_load_dialog(); return
		elif event.keycode == KEY_SPACE:
			_toggle_play(); return
		elif event.keycode == KEY_R:
			_mend_cloth(); return

	if paint_toggle.button_pressed and simmesh_opt.selected != SIM_OFF:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_painting_drag = true
				_paint_at_screen_pos(event.position, event.shift_pressed)
			else:
				_painting_drag = false
				if _paint_dirty:
					_paint_dirty = false
					sparrow.reconfigure_cloak_alpha()
					_commit_history("Brush Paint")
					_pending_reset = true
			return
		elif event is InputEventMouseMotion:
			if _painting_drag:
				_paint_at_screen_pos(event.position, event.shift_pressed)
			else:
				var o := camera.project_ray_origin(event.position)
				var d := camera.project_ray_normal(event.position)
				_last_cursor_hit = sparrow.raycast_simmesh(o, d, rig_primary.position)
				_draw_brush_cursor(_last_cursor_hit)
			return

	if _loaded and sim_toggle.button_pressed and simmesh_opt.selected < SIM_GRAYSCALE:
		if tear.pointer(event,camera,rig_primary.position):
			if tear.grip >= 0 and mode_opt.selected == VIEW_BONE:
				mode_opt.select(VIEW_SURFACE)
			return
	if event is InputEventMouseMotion and (event.button_mask & MOUSE_BUTTON_MASK_RIGHT):
		_yaw -= event.relative.x * 0.008
		_pitch = clampf(_pitch - event.relative.y * 0.006, -1.1, 0.45)
		_update_camera()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_dist = maxf(0.8, _dist * 0.92); _update_camera()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_dist = minf(7.5, _dist / 0.92); _update_camera()

func _save_shot(filename: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var img := get_viewport().get_texture().get_image()
	var path := _capture_dir.path_join(filename)
	var err := img.save_png(path)
	if err != OK:
		push_error("Failed to save capture: " + path)
		get_tree().quit(1)
		return
	print("CAPTURED %s (%dx%d) %s | %s" % [path, img.get_width(), img.get_height(), stats_line1.text, stats_line2.text])

func _step_n(clip_key: String, count: int) -> void:
	_clip_key = clip_key
	for i in clip_opt.item_count:
		if str(clip_opt.get_item_metadata(i)) == clip_key:
			clip_opt.select(i)
			break
	var duration := float(sparrow.motion.clips[clip_key].duration)
	scrub.max_value = duration
	for i in count:
		_elapsed = fposmod(float(i) / 60.0, duration)
		sparrow.step(clip_key, _elapsed, 1.0 / 60.0, i == 0, strap_toggle.button_pressed, SparrowRuntime.MODE_BOTH)
	scrub.set_value_no_signal(_elapsed)

func _find_char_idx(cid: String) -> int:
	for i in _catalog.size():
		if str(_catalog[i].id) == cid:
			return i
	return 0

func _run_capture_sequence() -> void:
	_capturing = true
	DirAccess.make_dir_recursive_absolute(_capture_dir)
	await get_tree().process_frame
	await get_tree().process_frame

	# 1. Sparrow Rogue soft springs default (Back 3/4, sprint 34f, Springs tab open)
	_switch_character(_find_char_idx("sparrow_rogue"))
	mode_opt.select(VIEW_BONE); cam_opt.select(0)
	_yaw = 2.65; _pitch = -0.10; _dist = 3.95; _cam_height = 1.04
	simmesh_opt.select(SIM_OFF); bones_toggle.button_pressed = false; collider_toggle.button_pressed = false
	tuning_toggle.button_pressed = true; tuning_tabs.visible = true; tuning_tabs.current_tab = 0
	_step_n("oda_female_sprint", 34); _draw_all()
	await _save_shot("01_sparrow_rogue_soft_springs.png")

	# 2. Sparrow Rogue color-coded limb Colliders tab
	_yaw = 2.15; _pitch = -0.10; _dist = 4.05; _cam_height = 1.04
	collider_toggle.button_pressed = true; tuning_tabs.current_tab = 1
	_step_n("oda_female_run", 45); _draw_all()
	await _save_shot("02_sparrow_rogue_colliders.png")

	# 3. Sparrow Rogue Side-by-Side Jump (Tuning hidden)
	mode_opt.select(VIEW_SIDE_BY_SIDE); cam_opt.select(2)
	_yaw = 2.38; _pitch = -0.10; _dist = 4.95; _cam_height = 1.12
	collider_toggle.button_pressed = false; bones_toggle.button_pressed = true
	tuning_toggle.button_pressed = false; tuning_tabs.visible = false
	_step_n("oda_female_jump", 42); _draw_all()
	await _save_shot("03_sparrow_rogue_sbs_jump.png")

	# 4. Sparrow Rogue Alpha tab (Grayscale SimMesh)
	mode_opt.select(VIEW_SURFACE); cam_opt.select(0)
	_yaw = 2.52; _pitch = -0.12; _dist = 3.90; _cam_height = 1.04
	simmesh_opt.select(SIM_GRAYSCALE); bones_toggle.button_pressed = false
	tuning_toggle.button_pressed = true; tuning_tabs.visible = true; tuning_tabs.current_tab = 2
	_sync_gradient_sliders_from_preset(1); sparrow.apply_alpha_preset(1)
	_step_n("oda_female_sprint", 36); _draw_all()
	await _save_shot("04_sparrow_rogue_alpha_tab.png")

	# 5. Countess (Shogun) Front 3/4
	_switch_character(_find_char_idx("countess_shogun"))
	mode_opt.select(VIEW_BONE); cam_opt.select(1)
	_yaw = 0.55; _pitch = -0.10; _dist = 3.55; _cam_height = 1.02
	simmesh_opt.select(SIM_OFF); bones_toggle.button_pressed = false; collider_toggle.button_pressed = false
	tuning_toggle.button_pressed = false; tuning_tabs.visible = false
	_step_n("oda_female_run", 30); _draw_all()
	await _save_shot("05_countess_shogun_front34.png")

	# 6. Countess (Shogun) Back 3/4 with Y-Fork bones
	cam_opt.select(0)
	_yaw = 2.60; _pitch = -0.10; _dist = 3.65; _cam_height = 1.02
	bones_toggle.button_pressed = true
	_step_n("oda_female_run", 30); _draw_all()
	await _save_shot("06_countess_shogun_back34.png")

	# 7. Countess (Default) Front 3/4
	_switch_character(_find_char_idx("countess_default"))
	mode_opt.select(VIEW_BONE); cam_opt.select(1)
	_yaw = 0.52; _pitch = -0.08; _dist = 3.45; _cam_height = 1.04
	bones_toggle.button_pressed = false
	_step_n("oda_female_run", 30); _draw_all()
	await _save_shot("07_countess_default_front34.png")

	# 8. Gideon (Default) Front 3/4
	_switch_character(_find_char_idx("gideon_default"))
	mode_opt.select(VIEW_BONE); cam_opt.select(1)
	_yaw = 0.55; _pitch = -0.10; _dist = 3.65; _cam_height = 1.04
	bones_toggle.button_pressed = false
	_step_n("oda_female_run", 30); _draw_all()
	await _save_shot("08_gideon_default_front34.png")

	# 9. Sparrow (Default) Front 3/4
	_switch_character(_find_char_idx("sparrow_default"))
	mode_opt.select(VIEW_SURFACE); cam_opt.select(1)
	_yaw = 0.55; _pitch = -0.10; _dist = 3.55; _cam_height = 1.02
	bones_toggle.button_pressed = false
	_step_n("oda_female_run", 30); _draw_all()
	await _save_shot("09_sparrow_default_front34.png")

	# Close-up hero portraits (10..14) to inspect UE4 shaders, pores, eyes, metals, clearcoat, hair
	tuning_toggle.button_pressed = false; tuning_tabs.visible = false
	bones_toggle.button_pressed = false; collider_toggle.button_pressed = false
	simmesh_opt.select(SIM_OFF)

	# 10. Sparrow (Rogue) Close-up Front 3/4
	_switch_character(_find_char_idx("sparrow_rogue"))
	mode_opt.select(VIEW_BONE); _yaw = 0.42; _pitch = -0.04; _dist = 1.65; _cam_height = 1.44
	_step_n("oda_female_run", 12); _draw_all()
	await _save_shot("10_hero_sparrow_rogue_closeup.png")

	# 11. Countess (Shogun) Close-up Front 3/4
	_switch_character(_find_char_idx("countess_shogun"))
	mode_opt.select(VIEW_BONE); _yaw = 0.42; _pitch = -0.04; _dist = 1.65; _cam_height = 1.42
	_step_n("oda_female_run", 12); _draw_all()
	await _save_shot("11_hero_countess_shogun_closeup.png")

	# 12. Countess (Default) Close-up Front 3/4
	_switch_character(_find_char_idx("countess_default"))
	mode_opt.select(VIEW_BONE); _yaw = 0.42; _pitch = -0.04; _dist = 1.60; _cam_height = 1.44
	_step_n("oda_female_run", 12); _draw_all()
	await _save_shot("12_hero_countess_default_closeup.png")

	# 13. Sparrow (Default) Close-up Front 3/4
	_switch_character(_find_char_idx("sparrow_default"))
	mode_opt.select(VIEW_SURFACE); _yaw = 0.42; _pitch = -0.04; _dist = 1.55; _cam_height = 1.44
	_step_n("oda_female_run", 12); _draw_all()
	await _save_shot("13_hero_sparrow_default_closeup.png")

	# 14. Gideon (Default) Close-up Front 3/4
	_switch_character(_find_char_idx("gideon_default"))
	mode_opt.select(VIEW_BONE); _yaw = 0.48; _pitch = -0.04; _dist = 1.75; _cam_height = 1.46
	_step_n("oda_female_run", 12); _draw_all()
	await _save_shot("14_hero_gideon_closeup.png")

	print("CAPTURE_DONE %s" % _capture_dir)
	get_tree().quit(0)

func _pose_neutral_standing(_cid: String) -> void:
	# Keep skeleton at imported rest pose (exact match to UE5 SkeletalMeshActor ref shots)
	skeleton.reset_bone_poses()
	skeleton_cmp.reset_bone_poses()
	sim_wire_mesh.clear_surfaces()
	sim_solid_mesh.clear_surfaces()
	cloak_bones_mesh.clear_surfaces()
	collider_mesh.clear_surfaces()
	cloak_mesh.clear_surfaces()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = sparrow.cloak_section.vertices
	var raw_c_tan: PackedFloat32Array = sparrow.cloak_section.get("tangents", PackedFloat32Array())
	var c_oriented := _orient_render_surface(sparrow.cloak_section.vertices, sparrow.cloak_section.normals, raw_c_tan, sparrow.cloak_section.indices)
	arrays[Mesh.ARRAY_NORMAL] = c_oriented.normals
	var c_uvs: PackedVector2Array = sparrow.cloak_section.get("uvs", PackedVector2Array())
	if c_uvs.size() == sparrow.cloak_section.vertices.size():
		arrays[Mesh.ARRAY_TEX_UV] = c_uvs
	var c_tan: PackedFloat32Array = c_oriented.tangents
	if c_tan.size() == sparrow.cloak_section.vertices.size() * 4:
		arrays[Mesh.ARRAY_TANGENT] = c_tan
	arrays[Mesh.ARRAY_INDEX] = sparrow.cloak_section.indices
	cloak_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_ref_lock_origin = true
	_update_camera()

func _apply_debug_view_mode(idx: int) -> void:
	if _paragon_loaded:
		paragon_lib.set_debug_view_mode(idx)
	ParagonStudioEnv.set_light_toggles(_studio_rig, key_light_toggle.button_pressed, sky_light_toggle.button_pressed)
	ParagonStudioEnv.apply_view_mode(_studio_rig, _studio_floor, idx, light_opt.selected, tonemap_toggle.button_pressed)

func _run_ref_capture_sequence() -> void:
	_capturing = true
	_ref_lock_origin = true
	_include_weapon_sections = true
	DirAccess.make_dir_recursive_absolute(_capture_dir)
	DirAccess.make_dir_recursive_absolute(_capture_dir.path_join("albedo"))
	DirAccess.make_dir_recursive_absolute(_capture_dir.path_join("lighting"))
	DirAccess.make_dir_recursive_absolute(_capture_dir.path_join("detail"))
	var combo_defs := [
		["k1_s0", true, false],
		["k0_s1", false, true],
		["k0_s0", false, false],
	]
	if _capture_light_combos:
		for cd in combo_defs:
			var croot := _capture_dir.path_join(str(cd[0]))
			DirAccess.make_dir_recursive_absolute(croot.path_join("lighting"))
			DirAccess.make_dir_recursive_absolute(croot.path_join("detail"))
			DirAccess.make_dir_recursive_absolute(croot.path_join("lit"))
	ParagonStudioEnv.set_studio_floor_ue5_match(_studio_floor, true)
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	get_window().borderless = true
	DisplayServer.window_set_size(Vector2i(1280, 720))
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.fov = 50.0
	if _ui_layer != null:
		_ui_layer.visible = false
	if _grid_inst != null:
		_grid_inst.visible = false
	simmesh_opt.select(SIM_OFF)
	bones_toggle.button_pressed = false
	collider_toggle.button_pressed = false
	tuning_toggle.button_pressed = false
	tuning_tabs.visible = false
	await get_tree().process_frame
	await get_tree().process_frame

	var specs := [
		["sparrow_rogue", VIEW_BONE, [
			[deg_to_rad(28.0), deg_to_rad(-4.0), 4.10, 0.94, "front34"],
			[deg_to_rad(152.0), deg_to_rad(-4.0), 4.10, 0.94, "back34"],
			[deg_to_rad(22.0), deg_to_rad(-2.0), 1.45, 1.44, "closeup"],
		]],
		["sparrow_default", VIEW_SURFACE, [
			[deg_to_rad(28.0), deg_to_rad(-4.0), 4.00, 0.94, "front34"],
			[deg_to_rad(22.0), deg_to_rad(-2.0), 1.40, 1.44, "closeup"],
		]],
		["countess_shogun", VIEW_BONE, [
			[deg_to_rad(28.0), deg_to_rad(-4.0), 4.00, 0.96, "front34"],
			[deg_to_rad(152.0), deg_to_rad(-4.0), 4.00, 0.96, "back34"],
			[deg_to_rad(22.0), deg_to_rad(-2.0), 1.48, 1.44, "closeup"],
		]],
		["countess_default", VIEW_BONE, [
			[deg_to_rad(28.0), deg_to_rad(-4.0), 3.90, 0.94, "front34"],
			[deg_to_rad(22.0), deg_to_rad(-2.0), 1.40, 1.44, "closeup"],
		]],
		["gideon_default", VIEW_BONE, [
			[deg_to_rad(28.0), deg_to_rad(-4.0), 4.00, 0.96, "front34"],
			[deg_to_rad(22.0), deg_to_rad(-2.0), 1.48, 1.46, "closeup"],
		]],
	]
	var mode_entries := [
		[ParagonStudioEnv.VIEW_MODE_LIT, ""],
		[ParagonStudioEnv.VIEW_MODE_ALBEDO, "albedo"],
		[ParagonStudioEnv.VIEW_MODE_LIGHTING, "lighting"],
		[ParagonStudioEnv.VIEW_MODE_DETAIL, "detail"],
	]
	for entry in specs:
		var cid: String = entry[0]
		var vm: int = entry[1]
		var shots: Array = entry[2]
		_switch_character(_find_char_idx(cid))
		mode_opt.select(vm)
		_apply_view_mode_layout()
		_pose_neutral_standing(cid)
		for sh in shots:
			_yaw = float(sh[0])
			_pitch = float(sh[1])
			_dist = float(sh[2])
			_cam_height = float(sh[3])
			_update_camera()
			for me in mode_entries:
				var dvm: int = me[0]
				var sub: String = me[1]
				key_light_toggle.set_pressed_no_signal(true)
				sky_light_toggle.set_pressed_no_signal(true)
				view_mode_opt.select(dvm)
				_apply_debug_view_mode(dvm)
				await get_tree().process_frame
				await get_tree().process_frame
				await get_tree().process_frame
				var fname := "godot_%s_%s.png" % [cid, str(sh[4])]
				var rel := fname if sub.is_empty() else sub.path_join(fname)
				await _save_shot(rel)
			if _capture_light_combos:
				var combo_modes := [
					[ParagonStudioEnv.VIEW_MODE_LIGHTING, "lighting"],
					[ParagonStudioEnv.VIEW_MODE_DETAIL, "detail"],
					[ParagonStudioEnv.VIEW_MODE_LIT, "lit"],
				]
				for cd in combo_defs:
					var cname: String = str(cd[0])
					var kon: bool = bool(cd[1])
					var son: bool = bool(cd[2])
					key_light_toggle.set_pressed_no_signal(kon)
					sky_light_toggle.set_pressed_no_signal(son)
					for cme in combo_modes:
						var cdvm: int = cme[0]
						var csub: String = cme[1]
						view_mode_opt.select(cdvm)
						_apply_debug_view_mode(cdvm)
						await get_tree().process_frame
						await get_tree().process_frame
						var cfname := "godot_%s_%s.png" % [cid, str(sh[4])]
						await _save_shot(cname.path_join(csub).path_join(cfname))
	key_light_toggle.set_pressed_no_signal(true)
	sky_light_toggle.set_pressed_no_signal(true)
	view_mode_opt.select(ParagonStudioEnv.VIEW_MODE_LIT)
	_apply_debug_view_mode(ParagonStudioEnv.VIEW_MODE_LIT)
	ParagonStudioEnv.set_studio_floor_ue5_match(_studio_floor, false)

	print("REF_CAPTURE_DONE %s" % _capture_dir)
	get_tree().quit(0)
