@tool
extends EditorPlugin

## PlayForge Cloth Studio EditorPlugin (Unified StaticMesh & SkeletalMesh):
## - 1-Click "+ Attach PlayForge Cloth" toolbar button on any MeshInstance3D (Static or Skeletal)
## - 4-tab PlayForge Cloth Studio bottom panel (Sections / Paint & Mask / Physics & Motion / Preview & Debug)
## - 3D Viewport Brush Painter in Bind/Rest pose space (Ctrl+Wheel radius, X-mirror, EditorUndoRedoManager)
## - 3D Gizmos for ClothCollider3D & ClothWindZone3D
## - Debug Vertex / Floating Island / Stitch link overlays

var _studio_panel: PlayForgeClothStudioPanel = null
var _gizmo_plugin: PlayForgeClothGizmoPlugin = null
var _attach_btn: Button = null
var _file_dialog: EditorFileDialog = null

var _selected_cloth: PlayForgeCloth3D = null
var _selected_legacy_mod: MeshClothModifier3D = null
var _selected_mesh_mi: MeshInstance3D = null

var _is_painting: bool = false
var _stroke_undo_before: Dictionary = {}
var _stroke_cloth_data: ClothData = null
var _stroke_surface_idx: int = 0
var _overlay_mi: MeshInstance3D = null


func _enter_tree() -> void:
	_gizmo_plugin = PlayForgeClothGizmoPlugin.new()
	add_node_3d_gizmo_plugin(_gizmo_plugin)

	_studio_panel = PlayForgeClothStudioPanel.new()
	_studio_panel.overlay_refresh_requested.connect(_refresh_overlay)
	_studio_panel.import_mask_requested.connect(_on_import_mask_requested)
	add_control_to_bottom_panel(_studio_panel, "Cloth Studio")

	_attach_btn = Button.new()
	_attach_btn.text = "+ Attach PlayForge Cloth"
	_attach_btn.tooltip_text = "선택한 MeshInstance3D (Static 또는 Skeletal)에 통합 PlayForgeCloth3D 노드를 부착합니다."
	_attach_btn.visible = false
	_attach_btn.pressed.connect(_on_attach_cloth_pressed)
	add_control_to_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, _attach_btn)

	_file_dialog = EditorFileDialog.new()
	_file_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = EditorFileDialog.ACCESS_RESOURCES
	_file_dialog.add_filter("*.png, *.webp, *.jpg ; Mask Image")
	_file_dialog.file_selected.connect(_on_mask_file_selected)
	EditorInterface.get_base_control().add_child(_file_dialog)


func _exit_tree() -> void:
	_clear_overlay()
	if _gizmo_plugin != null:
		remove_node_3d_gizmo_plugin(_gizmo_plugin)
		_gizmo_plugin = null
	if _attach_btn != null:
		remove_control_from_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, _attach_btn)
		_attach_btn.queue_free()
		_attach_btn = null
	if _studio_panel != null:
		remove_control_from_bottom_panel(_studio_panel)
		_studio_panel.queue_free()
		_studio_panel = null
	if _file_dialog != null:
		_file_dialog.queue_free()
		_file_dialog = null


func _handles(p_object: Object) -> bool:
	return (p_object is PlayForgeCloth3D) or (p_object is MeshClothModifier3D) or (p_object is MeshInstance3D)


func _edit(p_object: Object) -> void:
	_clear_overlay()
	_selected_cloth = p_object as PlayForgeCloth3D
	_selected_legacy_mod = p_object as MeshClothModifier3D
	_selected_mesh_mi = p_object as MeshInstance3D

	if _attach_btn != null:
		_attach_btn.visible = (_selected_mesh_mi != null and _selected_mesh_mi.mesh != null)

	if _selected_cloth != null:
		_studio_panel.set_target_node(_selected_cloth)
		_refresh_overlay()
	elif _selected_legacy_mod != null:
		_studio_panel.set_target_node(_selected_legacy_mod)
		_refresh_overlay()
	else:
		_studio_panel.set_target_node(null)


func _on_attach_cloth_pressed() -> void:
	if _selected_mesh_mi == null or _selected_mesh_mi.mesh == null:
		return
	var scene_root := EditorInterface.get_edited_scene_root()
	var cloth := PlayForgeCloth3D.new()
	cloth.name = "PlayForgeCloth3D"
	cloth.cloth_asset = ClothAssetData.new()
	cloth.cloth_asset.scan_from_mesh(_selected_mesh_mi.mesh, ClothSectionConfig.SectionRole.SIM_AND_RENDER)

	var ur := get_undo_redo()
	ur.create_action("Attach PlayForgeCloth3D")
	ur.add_do_method(_selected_mesh_mi, "add_child", cloth)
	if scene_root != null:
		ur.add_do_property(cloth, "owner", scene_root)
	ur.add_do_reference(cloth)
	ur.add_undo_method(_selected_mesh_mi, "remove_child", cloth)
	ur.commit_action()

	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(cloth)


func _resolve_active_paint_context() -> Dictionary:
	if _selected_cloth != null:
		var mi := _selected_cloth.get_target_mesh_instance()
		var mesh := _selected_cloth.get_original_mesh()
		var sidx := _studio_panel.get_selected_surface_index()
		if mi == null or mesh == null or _selected_cloth.cloth_asset == null:
			return {}
		var cd := _selected_cloth.cloth_asset.ensure_section_mask(mesh, sidx)
		var xf: Transform3D = _selected_cloth.get_resolved_skeleton().global_transform if (_selected_cloth.is_skeletal_mesh() and _selected_cloth.get_resolved_skeleton() != null) else mi.global_transform
		return {"mi": mi, "mesh": mesh, "surface_index": sidx, "cloth_data": cd, "space_xform": xf, "unified": _selected_cloth}
	if _selected_legacy_mod != null:
		var mi := _selected_legacy_mod.get_target_mesh_instance()
		if mi == null or mi.mesh == null:
			return {}
		if _selected_legacy_mod.cloth_data == null:
			var cd := ClothData.new()
			cd.initialize_for_mesh(mi.mesh, _selected_legacy_mod.surface_index)
			_selected_legacy_mod.cloth_data = cd
		return {"mi": mi, "mesh": mi.mesh, "surface_index": _selected_legacy_mod.surface_index, "cloth_data": _selected_legacy_mod.cloth_data, "space_xform": mi.global_transform, "legacy": _selected_legacy_mod}
	return {}


func _sync_context_masks(p_ctx: Dictionary) -> void:
	if p_ctx.has("unified"):
		(p_ctx["unified"] as PlayForgeCloth3D).sync_masks_from_asset(int(p_ctx["surface_index"]))
	elif p_ctx.has("legacy"):
		(p_ctx["legacy"] as MeshClothModifier3D).sync_masks_from_cloth_data()


func _forward_3d_gui_input(p_viewport_camera: Camera3D, p_event: InputEvent) -> int:
	if _studio_panel == null or not _studio_panel.paint_toggle.button_pressed:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if _selected_cloth == null and _selected_legacy_mod == null:
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	# Ctrl + Mouse Wheel adjusts brush radius cleanly.
	if p_event is InputEventMouseButton and p_event.ctrl_pressed and p_event.pressed:
		if p_event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_studio_panel.radius_spin.value = minf(2.0, _studio_panel.radius_spin.value + 0.02)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		if p_event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_studio_panel.radius_spin.value = maxf(0.01, _studio_panel.radius_spin.value - 0.02)
			return EditorPlugin.AFTER_GUI_INPUT_STOP

	if p_event is InputEventMouseButton and p_event.button_index == MOUSE_BUTTON_LEFT:
		if p_event.pressed:
			var ctx := _resolve_active_paint_context()
			if not ctx.is_empty():
				_stroke_cloth_data = ctx["cloth_data"] as ClothData
				_stroke_surface_idx = int(ctx["surface_index"])
				_stroke_undo_before = _stroke_cloth_data.capture_undo_snapshot()
				_is_painting = true
				_apply_brush_at_screen_pos(p_viewport_camera, p_event.position)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
		else:
			if _is_painting:
				_is_painting = false
				_commit_paint_stroke_undo()
				return EditorPlugin.AFTER_GUI_INPUT_STOP

	if p_event is InputEventMouseMotion and _is_painting:
		_apply_brush_at_screen_pos(p_viewport_camera, p_event.position)
		return EditorPlugin.AFTER_GUI_INPUT_STOP

	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _commit_paint_stroke_undo() -> void:
	if _stroke_cloth_data == null or _stroke_undo_before.is_empty():
		return
	var after_snap: Dictionary = _stroke_cloth_data.capture_undo_snapshot()
	var cd := _stroke_cloth_data
	var ur := get_undo_redo()
	ur.create_action("PlayForge Cloth 3D Brush Paint")
	ur.add_do_method(cd, "restore_undo_snapshot", after_snap)
	ur.add_undo_method(cd, "restore_undo_snapshot", _stroke_undo_before)
	if _selected_cloth != null:
		ur.add_do_method(_selected_cloth, "sync_masks_from_asset", _stroke_surface_idx)
		ur.add_undo_method(_selected_cloth, "sync_masks_from_asset", _stroke_surface_idx)
	elif _selected_legacy_mod != null:
		ur.add_do_method(_selected_legacy_mod, "sync_masks_from_cloth_data")
		ur.add_undo_method(_selected_legacy_mod, "sync_masks_from_cloth_data")
	ur.add_do_method(self, "_refresh_overlay")
	ur.add_undo_method(self, "_refresh_overlay")
	ur.commit_action(false)
	_stroke_cloth_data = null
	_stroke_undo_before = {}


func _apply_brush_at_screen_pos(p_cam: Camera3D, p_screen_pos: Vector2) -> void:
	if p_cam == null:
		return
	var ctx := _resolve_active_paint_context()
	if ctx.is_empty():
		return
	var mesh: Mesh = ctx["mesh"]
	var sidx: int = int(ctx["surface_index"])
	var cd: ClothData = ctx["cloth_data"]
	var space_xf: Transform3D = ctx["space_xform"]

	var arrays: Array = mesh.surface_get_arrays(sidx)
	if arrays.size() <= Mesh.ARRAY_VERTEX:
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if (arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] != null) else PackedInt32Array()
	if indices.is_empty():
		indices.resize(verts.size())
		for i in range(verts.size()):
			indices[i] = i

	var ray_orig: Vector3 = p_cam.project_ray_origin(p_screen_pos)
	var ray_dir: Vector3 = p_cam.project_ray_normal(p_screen_pos)
	var inv_xf: Transform3D = space_xf.affine_inverse()
	var local_orig: Vector3 = inv_xf * ray_orig
	var local_dir: Vector3 = (inv_xf.basis * ray_dir).normalized()

	var best_t: float = INF
	var hit_local := Vector3.ZERO
	for i in range(0, indices.size() - 2, 3):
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
		var hit_world: Vector3 = space_xf * hit_local
		var channel := _studio_panel.get_selected_channel_name()
		var count: int = cd.paint_sphere(
			verts, space_xf, hit_world,
			float(_studio_panel.radius_spin.value),
			channel,
			float(_studio_panel.value_spin.value),
			_studio_panel.mirror_x_toggle.button_pressed
		)
		if count > 0:
			_sync_context_masks(ctx)
			_studio_panel.set_status("페인트 적용: %d 정점 (%s = %.2f)" % [count, channel, float(_studio_panel.value_spin.value)])
			_refresh_overlay()


func _on_import_mask_requested() -> void:
	if _selected_cloth == null and _selected_legacy_mod == null:
		_studio_panel.set_status("먼저 PlayForgeCloth3D 또는 MeshClothModifier3D를 선택하세요.")
		return
	_file_dialog.popup_centered_ratio(0.6)


func _on_mask_file_selected(p_path: String) -> void:
	var ctx := _resolve_active_paint_context()
	if ctx.is_empty():
		return
	var img := Image.load_from_file(ProjectSettings.globalize_path(p_path))
	if img == null or img.is_empty():
		_studio_panel.set_status("마스크 이미지 로드 실패: %s" % p_path)
		return
	var cd: ClothData = ctx["cloth_data"]
	var ok: bool = cd.import_from_mask_texture(ctx["mesh"] as Mesh, int(ctx["surface_index"]), img)
	if ok:
		_sync_context_masks(ctx)
		_studio_panel.set_status("마스크 임포트 완료: %s (%d 정점)" % [p_path.get_file(), cd.vertex_count])
		_refresh_overlay()


func _clear_overlay() -> void:
	if _overlay_mi != null and is_instance_valid(_overlay_mi):
		_overlay_mi.queue_free()
	_overlay_mi = null


func _refresh_overlay() -> void:
	_clear_overlay()
	if _studio_panel == null:
		return
	var show_paint: bool = _studio_panel.paint_toggle.button_pressed and _studio_panel.show_paint_overlay_chk.button_pressed
	var show_debug: bool = _studio_panel.show_debug_links_chk.button_pressed
	if not show_paint and not show_debug:
		return
	var ctx := _resolve_active_paint_context()
	if ctx.is_empty():
		return
	var mesh: Mesh = ctx["mesh"]
	var sidx: int = int(ctx["surface_index"])
	var cd: ClothData = ctx["cloth_data"]
	var mi: MeshInstance3D = ctx["mi"]

	var im := ImmediateMesh.new()
	if show_paint and cd != null:
		var arrays: Array = mesh.surface_get_arrays(sidx)
		if not arrays.is_empty():
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			if cd.vertex_states.size() == verts.size():
				im.surface_begin(Mesh.PRIMITIVE_POINTS)
				for i in range(verts.size()):
					var st: int = cd.vertex_states[i]
					var col: Color = Color(0.95, 0.2, 0.2) if st == ClothData.VertexState.FIXED else (Color(0.5, 0.5, 0.5) if st == ClothData.VertexState.INVALID else Color(0.2, 0.9, 0.4))
					im.surface_set_color(col)
					im.surface_add_vertex(verts[i])
				im.surface_end()
				var pmat := StandardMaterial3D.new()
				pmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				pmat.vertex_color_use_as_albedo = true
				pmat.use_point_size = true
				pmat.point_size = 7.0
				im.surface_set_material(im.get_surface_count() - 1, pmat)

	if show_debug and _selected_cloth != null:
		var dbg: Dictionary = _selected_cloth.get_debug_data(sidx)
		if bool(dbg.get("ok", false)):
			var ppos: PackedVector3Array = dbg.get("proxy_local_positions", PackedVector3Array())
			var pflt: PackedByteArray = dbg.get("proxy_floating", PackedByteArray())
			var spairs: PackedInt32Array = dbg.get("stitch_pairs", PackedInt32Array())
			if not spairs.is_empty():
				im.surface_begin(Mesh.PRIMITIVE_LINES)
				for i in range(0, spairs.size() - 1, 2):
					im.surface_set_color(Color(0.2, 0.95, 0.95))
					im.surface_add_vertex(ppos[spairs[i]])
					im.surface_add_vertex(ppos[spairs[i + 1]])
				im.surface_end()
				var lmat := StandardMaterial3D.new()
				lmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				lmat.vertex_color_use_as_albedo = true
				im.surface_set_material(im.get_surface_count() - 1, lmat)
			var any_flt := false
			for f in pflt:
				if f != 0:
					any_flt = true
					break
			if any_flt:
				im.surface_begin(Mesh.PRIMITIVE_POINTS)
				for i in range(ppos.size()):
					if pflt[i] != 0:
						im.surface_set_color(Color(1.0, 0.88, 0.15))
						im.surface_add_vertex(ppos[i])
				im.surface_end()
				var fmat := StandardMaterial3D.new()
				fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				fmat.vertex_color_use_as_albedo = true
				fmat.use_point_size = true
				fmat.point_size = 10.0
				im.surface_set_material(im.get_surface_count() - 1, fmat)

	if im.get_surface_count() == 0:
		return
	var host: Node = _selected_cloth.get_resolved_skeleton() if (_selected_cloth != null and _selected_cloth.is_skeletal_mesh() and _selected_cloth.get_resolved_skeleton() != null) else mi
	_overlay_mi = MeshInstance3D.new()
	_overlay_mi.mesh = im
	host.add_child(_overlay_mi)
	_overlay_mi.owner = null
