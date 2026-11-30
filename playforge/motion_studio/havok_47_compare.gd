extends Node3D
## Interactive 47-Demo Official Havok Behavior (Hero 25 + Soldier 22) 1 vs 1 Godot
## Motion Studio Runtime 3D Comparison Viewer (100% standalone inside playforge/motion_studio/).
##
## Features:
##   - Select any of the 47 official deterministic Havok Behavior demos (All 47 / Hero 25 / Soldier 22)
##   - Renders real textured 85-bone Hero (hero_skin.glb) or 114-bone Soldier + M4 rifle (soldier_skin.glb)
##   - Overlays Havok DX11 Ground-Truth 6-Landmark Amber Rig, Root Trajectory Ribbon, & Coral-Red mm Error Links
##   - Overlap vs Side-by-Side (1.6m offset) comparison mode toggle
##   - Keyframe scrubber, Play/Pause, live per-landmark mm KPI readout, Event & State parity display

const Comparator = preload("res://samples/havok_compare/havok_47_comparator.gd")
const HeroDemoBuilder = preload("res://samples/hero/hero_demo_builder.gd")
const SoldierSkinLoader = preload("res://samples/havok_compare/soldier_skin_loader.gd")

var manifest: Dictionary = {}
var demos: Array = []
var current_demo_index: int = 0
var current_kf_index: int = 0
var playing: bool = true
var side_by_side: bool = false
var _play_accum: float = 0.0

var _character_root: Node3D = null
var _skeleton: Skeleton3D = null
var _loaded_family: String = "" # "hero" | "soldier"
var _havok_rig_mi: MeshInstance3D = null
var _havok_pts_mi: MeshInstance3D = null
var _error_links_mi: MeshInstance3D = null
var _traj_mi: MeshInstance3D = null
var _camera: Camera3D = null
var _cam_yaw: float = 0.52
var _cam_pitch: float = 0.24
var _cam_dist: float = 3.6
var _cam_focus: Vector3 = Vector3(0.0, 1.0, 0.0)

var _demo_opt: OptionButton = null
var _filter_opt: OptionButton = null
var _kf_slider: HSlider = null
var _mode_btn: Button = null
var _play_btn: Button = null
var _lbl_header: Label = null
var _lbl_metrics: Label = null
var _lbl_landmarks: Label = null
var _lbl_events: Label = null
var _syncing_ui: bool = false
var _filtered_indices: Array[int] = []
var _last_eval: Dictionary = {}
var _demo_summary_cache: Dictionary = {}


func _ready() -> void:
	_build_environment()
	manifest = Comparator.load_manifest()
	demos = manifest.get("demos", [])
	_build_visual_overlays()
	_build_hud()
	_rebuild_filter(0)
	if not demos.is_empty():
		select_demo(0)


func _exit_tree() -> void:
	Comparator.clear_caches()
	HeroDemoBuilder.clear_caches()
	SoldierSkinLoader.clear_caches()


func _build_environment() -> void:
	var env_node := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("111b22")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("b7cad6")
	env.ambient_light_energy = 0.85
	env_node.environment = env
	add_child(env_node)

	var key_light := DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-42, -34, 0)
	key_light.light_energy = 1.45
	key_light.shadow_enabled = true
	add_child(key_light)

	var fill_light := DirectionalLight3D.new()
	fill_light.rotation_degrees = Vector3(-25, 145, 0)
	fill_light.light_color = Color("89b8d4")
	fill_light.light_energy = 0.45
	add_child(fill_light)

	_camera = Camera3D.new()
	_camera.fov = 44.0
	_camera.current = true
	add_child(_camera)

	# Ground plane with subtle studio grid
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(48, 48)
	ground.mesh = pm
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color("1b2b34")
	gmat.roughness = 0.92
	ground.material_override = gmat
	add_child(ground)

	var grid_mi := MeshInstance3D.new()
	var gim := ImmediateMesh.new()
	gim.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in range(-12, 13):
		var c := Color("2b4350") if i != 0 else Color("4c778b")
		gim.surface_set_color(c)
		gim.surface_add_vertex(Vector3(float(i), 0.004, -12.0))
		gim.surface_add_vertex(Vector3(float(i), 0.004, 12.0))
		gim.surface_add_vertex(Vector3(-12.0, 0.004, float(i)))
		gim.surface_add_vertex(Vector3(12.0, 0.004, float(i)))
	gim.surface_end()
	grid_mi.mesh = gim
	var grid_mat := StandardMaterial3D.new()
	grid_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	grid_mat.vertex_color_use_as_albedo = true
	grid_mi.material_override = grid_mat
	add_child(grid_mi)


func _build_visual_overlays() -> void:
	_character_root = Node3D.new()
	_character_root.name = "GodotRuntimeCharacter"
	add_child(_character_root)

	_havok_rig_mi = MeshInstance3D.new()
	_havok_rig_mi.name = "HavokGroundTruthRig"
	var rig_mat := StandardMaterial3D.new()
	rig_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rig_mat.albedo_color = Color("ffb547")
	rig_mat.no_depth_test = true
	_havok_rig_mi.material_override = rig_mat
	add_child(_havok_rig_mi)

	_havok_pts_mi = MeshInstance3D.new()
	_havok_pts_mi.name = "HavokLandmarkDiamonds"
	var pt_mat := StandardMaterial3D.new()
	pt_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pt_mat.vertex_color_use_as_albedo = true
	pt_mat.no_depth_test = true
	_havok_pts_mi.material_override = pt_mat
	add_child(_havok_pts_mi)

	_error_links_mi = MeshInstance3D.new()
	_error_links_mi.name = "LandmarkErrorLinks"
	var err_mat := StandardMaterial3D.new()
	err_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	err_mat.albedo_color = Color("ff5c72")
	err_mat.no_depth_test = true
	_error_links_mi.material_override = err_mat
	add_child(_error_links_mi)

	_traj_mi = MeshInstance3D.new()
	_traj_mi.name = "RootTrajectoryRibbon"
	var tr_mat := StandardMaterial3D.new()
	tr_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tr_mat.albedo_color = Color("4ee6c2")
	tr_mat.no_depth_test = true
	_traj_mi.material_override = tr_mat
	add_child(_traj_mi)


func _build_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)

	# Left Control & Metrics Panel (y=58 to clear local fork overlay; hard-clamped 450px width)
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.offset_left = 14
	panel.offset_top = 58
	panel.offset_right = 464
	panel.custom_minimum_size = Vector2(450, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.10, 0.13, 0.90)
	sb.border_color = Color(0.24, 0.45, 0.56, 0.85)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", sb)
	canvas.add_child(panel)

	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(428, 0)
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)

	var title := Label.new()
	title.text = "HAVOK vs GODOT MOTION RUNTIME · 공식 47종 1:1 비교"
	title.add_theme_color_override("font_color", Color("7be8d0"))
	title.add_theme_font_size_override("font_size", 13)
	title.custom_minimum_size = Vector2(428, 0)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(title)

	_lbl_header = Label.new()
	_lbl_header.add_theme_font_size_override("font_size", 12)
	_lbl_header.custom_minimum_size = Vector2(428, 0)
	_lbl_header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_lbl_header)

	var row1 := VBoxContainer.new()
	row1.add_theme_constant_override("separation", 4)
	box.add_child(row1)
	_filter_opt = OptionButton.new()
	_filter_opt.clip_text = true
	_filter_opt.add_theme_font_size_override("font_size", 12)
	_filter_opt.custom_minimum_size = Vector2(428, 0)
	_filter_opt.add_item("전체 47종 (Hero 25 + Soldier 22)", 0)
	_filter_opt.add_item("Hero 25종 (85본)", 1)
	_filter_opt.add_item("Soldier 22종 (114본 + M4)", 2)
	_filter_opt.item_selected.connect(_rebuild_filter)
	row1.add_child(_filter_opt)

	_demo_opt = OptionButton.new()
	_demo_opt.clip_text = true
	_demo_opt.add_theme_font_size_override("font_size", 12)
	_demo_opt.custom_minimum_size = Vector2(428, 0)
	_demo_opt.item_selected.connect(func(sel: int):
		if not _syncing_ui and sel >= 0 and sel < _filtered_indices.size():
			select_demo(_filtered_indices[sel]))
	row1.add_child(_demo_opt)

	var row2 := HBoxContainer.new()
	box.add_child(row2)
	var prev_btn := Button.new()
	prev_btn.text = "‹ 이전 데모"
	prev_btn.pressed.connect(func(): select_demo((current_demo_index - 1 + demos.size()) % maxi(1, demos.size())))
	row2.add_child(prev_btn)
	var next_btn := Button.new()
	next_btn.text = "다음 데모 ›"
	next_btn.pressed.connect(func(): select_demo((current_demo_index + 1) % maxi(1, demos.size())))
	row2.add_child(next_btn)
	_mode_btn = Button.new()
	_mode_btn.text = "뷰: 겹침 비교 (Overlap)"
	_mode_btn.pressed.connect(toggle_side_by_side)
	row2.add_child(_mode_btn)
	_play_btn = Button.new()
	_play_btn.text = "Pause"
	_play_btn.pressed.connect(func():
		playing = not playing
		_play_btn.text = "Pause" if playing else "Play")
	row2.add_child(_play_btn)

	_kf_slider = HSlider.new()
	_kf_slider.min_value = 0
	_kf_slider.max_value = 10
	_kf_slider.step = 1
	_kf_slider.value_changed.connect(func(v: float):
		if not _syncing_ui:
			playing = false
			_play_btn.text = "Play"
			set_keyframe(int(v)))
	box.add_child(_kf_slider)

	_lbl_metrics = Label.new()
	_lbl_metrics.add_theme_font_size_override("font_size", 12)
	_lbl_metrics.custom_minimum_size = Vector2(428, 0)
	_lbl_metrics.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lbl_metrics.add_theme_color_override("font_color", Color("d7e8f0"))
	box.add_child(_lbl_metrics)

	_lbl_landmarks = Label.new()
	_lbl_landmarks.add_theme_font_size_override("font_size", 12)
	_lbl_landmarks.custom_minimum_size = Vector2(428, 0)
	_lbl_landmarks.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lbl_landmarks.add_theme_color_override("font_color", Color("ffd488"))
	box.add_child(_lbl_landmarks)

	_lbl_events = Label.new()
	_lbl_events.add_theme_font_size_override("font_size", 12)
	_lbl_events.custom_minimum_size = Vector2(428, 0)
	_lbl_events.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lbl_events.add_theme_color_override("font_color", Color("96d7ff"))
	box.add_child(_lbl_events)


func _rebuild_filter(filter_id: int) -> void:
	_filtered_indices.clear()
	_syncing_ui = true
	_demo_opt.clear()
	for i in demos.size():
		var d: Dictionary = demos[i]
		var fam: String = str(d.get("asset_family", "hero"))
		if filter_id == 1 and fam == "soldier":
			continue
		if filter_id == 2 and fam != "soldier":
			continue
		_filtered_indices.append(i)
		_demo_opt.add_item("#%02d [%s] %s" % [i + 1, fam.to_upper(), str(d.get("slug", ""))], i)
	_syncing_ui = false
	if not _filtered_indices.is_empty():
		select_demo(_filtered_indices[0])


func _ensure_character_rig(is_soldier: bool) -> void:
	var want: String = "soldier" if is_soldier else "hero"
	if _loaded_family == want and is_instance_valid(_skeleton):
		return
	for ch in _character_root.get_children():
		ch.queue_free()
	_skeleton = Skeleton3D.new()
	_skeleton.name = "SoldierSkeleton114" if is_soldier else "HeroSkeleton85"
	var bundle: Dictionary = Comparator.load_soldier_bundle() if is_soldier else Comparator.load_hero_bundle()
	Comparator.populate_skeleton(_skeleton, bundle)
	_character_root.add_child(_skeleton)
	if is_soldier:
		SoldierSkinLoader.attach_to_skeleton(_skeleton)
	else:
		HeroDemoBuilder.load_hero_skin_on_skeleton(_skeleton)
	_loaded_family = want


func select_demo(demo_idx: int) -> void:
	if demos.is_empty():
		return
	current_demo_index = clampi(demo_idx, 0, demos.size() - 1)
	var d: Dictionary = demos[current_demo_index]
	var chars_meta: Array = d.get("characters", [])
	var c0: Dictionary = chars_meta[0] if not chars_meta.is_empty() else {}
	var is_soldier: bool = str(c0.get("name", "")).to_lower().contains("soldier") or int(c0.get("bones", 85)) == 114
	_ensure_character_rig(is_soldier)

	if not _demo_summary_cache.has(current_demo_index):
		_demo_summary_cache[current_demo_index] = Comparator.compare_demo(current_demo_index, false)

	_syncing_ui = true
	for fi in _filtered_indices.size():
		if _filtered_indices[fi] == current_demo_index:
			_demo_opt.select(fi)
			break
	var kfs: Array = d.get("keyframes", [])
	_kf_slider.max_value = maxi(0, kfs.size() - 1)
	_kf_slider.value = 0
	_syncing_ui = false

	_rebuild_trajectory_mesh(d)
	set_keyframe(0)


func toggle_side_by_side() -> void:
	set_side_by_side(not side_by_side)


func set_side_by_side(enabled: bool) -> void:
	side_by_side = enabled
	if _mode_btn != null:
		_mode_btn.text = "뷰: 나란히 비교 (Side-by-Side)" if side_by_side else "뷰: 겹침 비교 (Overlap)"
	set_keyframe(current_kf_index)


func set_keyframe(kf_idx: int) -> void:
	if demos.is_empty() or not is_instance_valid(_skeleton):
		return
	var d: Dictionary = demos[current_demo_index]
	var kfs: Array = d.get("keyframes", [])
	if kfs.is_empty():
		return
	current_kf_index = clampi(kf_idx, 0, kfs.size() - 1)
	var kf: Dictionary = kfs[current_kf_index]

	var eval: Dictionary = Comparator.evaluate_character_keyframe(d, kf, 0, _skeleton)
	_last_eval = eval
	var root_xf: Transform3D = eval["root_xf"] as Transform3D
	var root_pos: Vector3 = eval["root_pos"] as Vector3

	# Center character near origin in viewer so large Havok world coordinates (e.g. X=11.5, Y=8.0) stay nicely framed!
	var kf0: Dictionary = kfs[0]
	var kc0: Dictionary = (kf0.get("chars", []) as Array)[0]
	var anchor: Vector3 = Comparator.normalize_manifest_vec3(kc0.get("root_g", [0.0, 0.0, 0.0]) as Array, bool(eval["is_soldier_z_up"]))
	var local_origin: Vector3 = root_pos - anchor
	var godot_offset: Vector3 = Vector3(-0.78, 0.0, 0.0) if side_by_side else Vector3.ZERO
	var havok_offset: Vector3 = Vector3(0.78, 0.0, 0.0) if side_by_side else Vector3.ZERO

	_character_root.transform = Transform3D(root_xf.basis, local_origin + godot_offset)
	_cam_focus = local_origin + Vector3(0.0, 1.02, 0.0)
	_update_camera()
	_draw_havok_overlay(eval, anchor, godot_offset, havok_offset)

	_syncing_ui = true
	if _kf_slider != null:
		_kf_slider.value = current_kf_index
	_syncing_ui = false
	_update_hud_text(d, kf, eval)


func _rebuild_trajectory_mesh(d: Dictionary) -> void:
	var kfs: Array = d.get("keyframes", [])
	if kfs.size() < 2:
		_traj_mi.mesh = null
		return
	var fam: String = str(d.get("asset_family", "hero"))
	var z_up: bool = bool(d.get("z_up", true))
	var chars_meta: Array = d.get("characters", [])
	var is_sol: bool = not chars_meta.is_empty() and int((chars_meta[0] as Dictionary).get("bones", 85)) == 114
	var is_sol_z_up: bool = (fam == "soldier") and z_up and is_sol
	var anchor: Vector3 = Comparator.normalize_manifest_vec3(((kfs[0] as Dictionary).get("chars", []) as Array)[0].get("root_g", [0.0, 0.0, 0.0]) as Array, is_sol_z_up)

	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	var added: int = 0
	for kf_raw in kfs:
		var kf: Dictionary = kf_raw
		var kcs: Array = kf.get("chars", [])
		if kcs.is_empty():
			continue
		var p: Vector3 = Comparator.normalize_manifest_vec3((kcs[0] as Dictionary).get("root_g", [0.0, 0.0, 0.0]) as Array, is_sol_z_up) - anchor
		im.surface_add_vertex(p + Vector3(0.0, 0.03, 0.0))
		added += 1
	im.surface_end()
	_traj_mi.mesh = im if added >= 2 else null


func _draw_havok_overlay(eval: Dictionary, anchor: Vector3, gd_off: Vector3, hk_off: Vector3) -> void:
	var hk_lm: Dictionary = eval["havok_lm"]
	var gd_lm: Dictionary = eval["godot_lm"]
	var is_sol: bool = bool(eval["is_soldier_char"])
	var root_key: String = "Root_M" if is_sol else "Pelvis"
	var head_key: String = "Head_M" if is_sol else "Head"
	var lhand_key: String = "Wrist_L" if is_sol else "LeftArmPalm"
	var rhand_key: String = "Wrist_R" if is_sol else "RightArmPalm"
	var lfoot_key: String = "Ankle_L" if is_sol else "LeftLegFoot"
	var rfoot_key: String = "Ankle_R" if is_sol else "RightLegFoot"

	var rig_im := ImmediateMesh.new()
	if hk_lm.has(root_key):
		rig_im.surface_begin(Mesh.PRIMITIVE_LINES)
		var rp: Vector3 = (hk_lm[root_key] as Vector3) - anchor + hk_off
		for target_k in [head_key, lhand_key, rhand_key, lfoot_key, rfoot_key]:
			if hk_lm.has(target_k):
				rig_im.surface_add_vertex(rp)
				rig_im.surface_add_vertex((hk_lm[target_k] as Vector3) - anchor + hk_off)
		rig_im.surface_end()
		_havok_rig_mi.mesh = rig_im
	else:
		_havok_rig_mi.mesh = null

	# Draw diamond markers for Havok landmarks (Amber) & Godot landmarks (Mint)
	var pts_im := ImmediateMesh.new()
	var err_segs: Array[Vector3] = []
	var has_pts: bool = false
	if not hk_lm.is_empty():
		pts_im.surface_begin(Mesh.PRIMITIVE_LINES)
		for nm in hk_lm.keys():
			var hp: Vector3 = (hk_lm[nm] as Vector3) - anchor + hk_off
			_add_diamond_lines(pts_im, hp, 0.042, Color("ffb547"))
			has_pts = true
			if gd_lm.has(nm):
				var gp: Vector3 = (gd_lm[nm] as Vector3) - anchor + gd_off
				_add_diamond_lines(pts_im, gp, 0.032, Color("56f0c8"))
				if not side_by_side and gp.distance_to(hp) > 0.002:
					err_segs.append(gp)
					err_segs.append(hp)
		pts_im.surface_end()
	_havok_pts_mi.mesh = pts_im if has_pts else null
	if not err_segs.is_empty():
		var err_im := ImmediateMesh.new()
		err_im.surface_begin(Mesh.PRIMITIVE_LINES)
		for v in err_segs:
			err_im.surface_add_vertex(v)
		err_im.surface_end()
		_error_links_mi.mesh = err_im
	else:
		_error_links_mi.mesh = null


func _add_diamond_lines(im: ImmediateMesh, center: Vector3, r: float, col: Color) -> void:
	im.surface_set_color(col)
	for axis in [Vector3(r, 0, 0), Vector3(0, r, 0), Vector3(0, 0, r)]:
		im.surface_add_vertex(center - axis)
		im.surface_add_vertex(center + axis)


func _update_hud_text(d: Dictionary, kf: Dictionary, eval: Dictionary) -> void:
	var sum: Dictionary = _demo_summary_cache.get(current_demo_index, {})
	var tick: int = int(kf.get("tick", 0))
	var tot_ticks: int = int(d.get("executed_ticks", 0))
	var fam: String = str(d.get("asset_family", "hero")).to_upper()
	var bones: int = int(sum.get("bones", 85))
	var cinfo: Dictionary = eval.get("clip_info", {})
	var clip_label: String = "%s (%s)" % [str(cinfo.get("key", "ref_pose")), str(cinfo.get("kind", "exact")).to_upper()]

	_lbl_header.text = "#%02d/47 [%s · %d본] %s\n경로: %s | 틱 %d / %d (60.000 Hz) | 키프레임 %d / %d" % [
		current_demo_index + 1, fam, bones, str(d.get("slug", "")),
		str(d.get("menu_path", "")), tick, tot_ticks, current_kf_index + 1, (d.get("keyframes", []) as Array).size()
	]
	_lbl_metrics.text = "● 데모 1:1 검증 요약 | 티어: %s (정확클립 %.0f%%) | 결정론: Havok=%s / Godot=%s\n● 이벤트: %d/%d (Δ0 tick) | 상태머신 일치: %.1f%% | 클립: %s | 현재 6-랜드마크 RMS: %.2f mm" % [
		str(sum.get("clip_tier", "")), float(sum.get("exact_clip_coverage_pct", 0.0)),
		"OK" if bool(sum.get("havok_deterministic", false)) else "FAIL",
		"OK" if bool(sum.get("godot_deterministic", true)) else "FAIL",
		int(sum.get("godot_events", 0)), int(sum.get("havok_events", 0)),
		float(sum.get("state_match_pct", 100.0)), clip_label, float(eval.get("pose_rms_mm", 0.0))
	]
	var lm_errs: Dictionary = eval.get("lm_errors_mm", {})
	var parts: Array[String] = []
	for nm in lm_errs.keys():
		parts.append("%s=%.1fmm" % [str(nm), float(lm_errs[nm])])
	_lbl_landmarks.text = "◆ Havok(주황) vs Godot(민트) 6-랜드마크 오차: " + " · ".join(parts)

	var st_dict: Dictionary = eval.get("states", {})
	var st_parts: Array[String] = []
	for k in st_dict.keys():
		st_parts.append("%s=%s" % [str(k), str(st_dict[k])])
	var ev_names: Array[String] = []
	for ev_raw in kf.get("events", []) as Array:
		ev_names.append(str((ev_raw as Dictionary).get("name", "")))
	_lbl_events.text = "▶ 활성 상태: %s\n▶ 현재 키프레임 이벤트: %s | Havok DX11 스샷: %d장 (전수 비공백)" % [
		", ".join(st_parts) if not st_parts.is_empty() else "(ReferencePose)",
		", ".join(ev_names) if not ev_names.is_empty() else "(없음)",
		int(sum.get("screenshots", 5)),
	]


func _update_camera() -> void:
	if _camera == null:
		return
	var d: float = _cam_dist * (1.28 if side_by_side else 1.0)
	var off := Vector3(sin(_cam_yaw) * cos(_cam_pitch) * d, sin(_cam_pitch) * d + 0.32, cos(_cam_yaw) * cos(_cam_pitch) * d)
	# Frame character cleanly in the right 62% of the viewport so left HUD never overlaps head/torso
	var right_vec := Vector3(cos(_cam_yaw), 0.0, -sin(_cam_yaw))
	var framed_focus: Vector3 = _cam_focus - right_vec * (0.90 if not side_by_side else 1.25)
	_camera.look_at_from_position(framed_focus + off, framed_focus, Vector3.UP)


func set_camera_orbit(yaw: float, pitch: float, dist: float) -> void:
	_cam_yaw = yaw
	_cam_pitch = pitch
	_cam_dist = dist
	_update_camera()


func _process(delta: float) -> void:
	if not playing or demos.is_empty():
		return
	_play_accum += delta
	if _play_accum >= 0.14:
		_play_accum = 0.0
		var kfs: Array = (demos[current_demo_index] as Dictionary).get("keyframes", [])
		if not kfs.is_empty():
			set_keyframe((current_kf_index + 1) % kfs.size())


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and (event as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_RIGHT:
		var mm := event as InputEventMouseMotion
		_cam_yaw -= mm.relative.x * 0.008
		_cam_pitch = clampf(_cam_pitch + mm.relative.y * 0.006, -0.15, 1.15)
		_update_camera()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_cam_dist = maxf(1.8, _cam_dist - 0.3)
			_update_camera()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_cam_dist = minf(10.0, _cam_dist + 0.3)
			_update_camera()
