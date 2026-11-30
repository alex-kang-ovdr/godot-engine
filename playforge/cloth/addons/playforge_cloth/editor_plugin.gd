@tool
extends EditorPlugin

## PlayForge Cloth Editor Plugin:
## - 3D Viewport Brush Weight Painter for MeshClothModifier3D / ClothData
##   (Fixed / Move / Invalid / MaxDistance / Backstop / Stiffness)
## - RGBA Mask Texture Importer into ClothData
## - Live 3D vertex color overlay gizmo on the selected cloth mesh

var _panel: VBoxContainer = null
var _channel_opt: OptionButton = null
var _value_spin: SpinBox = null
var _radius_spin: SpinBox = null
var _status_lbl: Label = null
var _paint_toggle: CheckButton = null
var _file_dialog: EditorFileDialog = null

var _selected_mod: MeshClothModifier3D = null
var _is_painting: bool = false
var _paint_mode_active: bool = false
var _overlay_mi: MeshInstance3D = null


func _enter_tree() -> void:
	_panel = VBoxContainer.new()
	_panel.name = "PlayForge Cloth Paint"

	var row1 := HBoxContainer.new()
	_panel.add_child(row1)

	_paint_toggle = CheckButton.new()
	_paint_toggle.text = "3D 브러시 페인트"
	_paint_toggle.toggled.connect(func(v: bool) -> void:
		_paint_mode_active = v
		_refresh_overlay()
	)
	row1.add_child(_paint_toggle)

	_channel_opt = OptionButton.new()
	_channel_opt.add_item("State (0=Fixed, 1=Move, 2=Invalid)", 0)
	_channel_opt.add_item("MaxDistance (m)", 1)
	_channel_opt.add_item("BackstopDistance (m)", 2)
	_channel_opt.add_item("Stiffness (0.05..1)", 3)
	row1.add_child(_channel_opt)

	var val_lbl := Label.new()
	val_lbl.text = "값:"
	row1.add_child(val_lbl)
	_value_spin = SpinBox.new()
	_value_spin.min_value = 0.0
	_value_spin.max_value = 2.0
	_value_spin.step = 0.01
	_value_spin.value = 0.0
	row1.add_child(_value_spin)

	var rad_lbl := Label.new()
	rad_lbl.text = "반경(m):"
	row1.add_child(rad_lbl)
	_radius_spin = SpinBox.new()
	_radius_spin.min_value = 0.01
	_radius_spin.max_value = 2.0
	_radius_spin.step = 0.01
	_radius_spin.value = 0.12
	row1.add_child(_radius_spin)

	var import_btn := Button.new()
	import_btn.text = "마스크 텍스처 임포트 (RGBA)"
	import_btn.pressed.connect(_on_import_mask_pressed)
	row1.add_child(import_btn)

	_status_lbl = Label.new()
	_status_lbl.text = "MeshClothModifier3D 노드를 선택하면 3D 브러시 페인트와 마스크 임포트가 활성화됩니다."
	_panel.add_child(_status_lbl)

	add_control_to_bottom_panel(_panel, "Cloth Paint")

	_file_dialog = EditorFileDialog.new()
	_file_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = EditorFileDialog.ACCESS_RESOURCES
	_file_dialog.add_filter("*.png, *.webp, *.jpg ; Mask Image")
	_file_dialog.file_selected.connect(_on_mask_file_selected)
	EditorInterface.get_base_control().add_child(_file_dialog)


func _exit_tree() -> void:
	_clear_overlay()
	if _panel != null:
		remove_control_from_bottom_panel(_panel)
		_panel.queue_free()
		_panel = null
	if _file_dialog != null:
		_file_dialog.queue_free()
		_file_dialog = null


func _handles(object: Object) -> bool:
	return object is MeshClothModifier3D


func _edit(object: Object) -> void:
	_clear_overlay()
	_selected_mod = object as MeshClothModifier3D
	if _selected_mod != null:
		_status_lbl.text = "선택됨: %s | 브러시 ON 후 3D 뷰포트 좌클릭 드래그로 페인트" % _selected_mod.name
		_refresh_overlay()
	else:
		_status_lbl.text = "MeshClothModifier3D 노드를 선택하세요."


func _get_selected_channel_name() -> String:
	match _channel_opt.selected:
		0: return "state"
		1: return "max_distance"
		2: return "backstop_distance"
		3: return "stiffness"
	return "state"


func _forward_3d_gui_input(viewport_camera: Camera3D, event: InputEvent) -> int:
	if not _paint_mode_active or _selected_mod == null:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_is_painting = event.pressed
		if _is_painting:
			_apply_brush_at_screen_pos(viewport_camera, event.position)
		return EditorPlugin.AFTER_GUI_INPUT_STOP
	if event is InputEventMouseMotion and _is_painting:
		_apply_brush_at_screen_pos(viewport_camera, event.position)
		return EditorPlugin.AFTER_GUI_INPUT_STOP
	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _apply_brush_at_screen_pos(p_cam: Camera3D, p_screen_pos: Vector2) -> void:
	if _selected_mod == null or p_cam == null:
		return
	var mi := _selected_mod.get_target_mesh_instance()
	if mi == null or mi.mesh == null:
		return
	if _selected_mod.cloth_data == null:
		var cd := ClothData.new()
		cd.initialize_for_mesh(mi.mesh, _selected_mod.surface_index)
		_selected_mod.cloth_data = cd

	var arrays: Array = mi.mesh.surface_get_arrays(_selected_mod.surface_index)
	if arrays.size() <= Mesh.ARRAY_INDEX:
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]

	var ray_orig: Vector3 = p_cam.project_ray_origin(p_screen_pos)
	var ray_dir: Vector3 = p_cam.project_ray_normal(p_screen_pos)
	var inv_xf: Transform3D = mi.global_transform.affine_inverse()
	var local_orig: Vector3 = inv_xf * ray_orig
	var local_dir: Vector3 = (inv_xf.basis * ray_dir).normalized()

	var best_t: float = INF
	var hit_local := Vector3.ZERO
	for i in range(0, indices.size(), 3):
		var hit = Geometry3D.ray_intersects_triangle(
			local_orig, local_dir,
			verts[indices[i]], verts[indices[i + 1]], verts[indices[i + 2]]
		)
		if hit != null:
			var t: float = local_orig.distance_to(hit)
			if t < best_t:
				best_t = t
				hit_local = hit

	if best_t < INF:
		var hit_world: Vector3 = mi.global_transform * hit_local
		var channel := _get_selected_channel_name()
		var count: int = _selected_mod.cloth_data.paint_sphere(
			verts, mi.global_transform, hit_world, float(_radius_spin.value), channel, float(_value_spin.value)
		)
		if count > 0:
			_selected_mod.sync_masks_from_cloth_data()
			_status_lbl.text = "페인트 적용: %d 정점 (%s = %.2f)" % [count, channel, float(_value_spin.value)]
			_refresh_overlay()


func _on_import_mask_pressed() -> void:
	if _selected_mod == null:
		_status_lbl.text = "먼저 MeshClothModifier3D 노드를 선택하세요."
		return
	_file_dialog.popup_centered_ratio(0.6)


func _on_mask_file_selected(p_path: String) -> void:
	if _selected_mod == null:
		return
	var mi := _selected_mod.get_target_mesh_instance()
	if mi == null or mi.mesh == null:
		return
	var img := Image.load_from_file(ProjectSettings.globalize_path(p_path))
	if img == null or img.is_empty():
		_status_lbl.text = "마스크 이미지 로드 실패: %s" % p_path
		return
	if _selected_mod.cloth_data == null:
		_selected_mod.cloth_data = ClothData.new()
	var ok: bool = _selected_mod.cloth_data.import_from_mask_texture(mi.mesh, _selected_mod.surface_index, img)
	if ok:
		_selected_mod.sync_masks_from_cloth_data()
		_status_lbl.text = "마스크 임포트 완료: %s (%d 정점)" % [p_path.get_file(), _selected_mod.cloth_data.vertex_count]
		_refresh_overlay()


func _clear_overlay() -> void:
	if _overlay_mi != null and is_instance_valid(_overlay_mi):
		_overlay_mi.queue_free()
	_overlay_mi = null


func _refresh_overlay() -> void:
	_clear_overlay()
	if not _paint_mode_active or _selected_mod == null or _selected_mod.cloth_data == null:
		return
	var mi := _selected_mod.get_target_mesh_instance()
	if mi == null or mi.mesh == null:
		return
	var arrays: Array = mi.mesh.surface_get_arrays(_selected_mod.surface_index)
	if arrays.is_empty():
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var cd: ClothData = _selected_mod.cloth_data
	if cd.vertex_states.size() != verts.size():
		return

	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_POINTS)
	for i in range(verts.size()):
		var st: int = cd.vertex_states[i]
		var col: Color = Color(0.95, 0.2, 0.2) if st == ClothData.VertexState.FIXED else (Color(0.5, 0.5, 0.5) if st == ClothData.VertexState.INVALID else Color(0.2, 0.9, 0.4))
		im.surface_set_color(col)
		im.surface_add_vertex(verts[i])
	im.surface_end()

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.use_point_size = true
	mat.point_size = 7.0
	im.surface_set_material(0, mat)

	_overlay_mi = MeshInstance3D.new()
	_overlay_mi.mesh = im
	mi.add_child(_overlay_mi)
