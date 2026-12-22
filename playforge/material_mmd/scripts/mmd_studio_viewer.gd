extends Node3D

const Studio := preload("res://addons/playforge_material_mmd/runtime/mmd_studio.gd")
const Binder := preload("res://addons/playforge_material_mmd/runtime/mmd_material_binder.gd")
const ToonPipeline := preload("res://addons/playforge_material_mmd/runtime/mmd_toon_pipeline.gd")
const InverseLut := preload("res://addons/playforge_material_mmd/runtime/mmd_inverse_lut.gd")

var _assets_root := "D:/Github/output/godot-material-mmd"
var _spec: Dictionary = {}
var _characters: Array = []
var _rig: Dictionary = {}
var _sub_vp: SubViewport
var _vp_root: Node3D
var _camera: Camera3D
var _toon_pipeline: Node
var _model_root: Node3D
var _binder: Node
var _current_idx := 0
var _current_view := "front"
var _current_style: int = Binder.ShaderStyle.BLENDER_PARITY
var _current_preset := Studio.PRESET_BLENDER_TOON_PARITY
var _current_debug_view := Studio.VIEW_MODE_LIT
var _key_enabled := true
var _sky_enabled := true
var _agx_enabled := false
var _is_capture := false

# Runtime face toon state preserved across character switches
var _ft_preset := Binder.FaceToonPreset.OFF_PARITY
var _ft_skin_fix := false
var _ft_normal_mode := 0
var _ft_normal_blend := 0.0
var _ft_pitch_flatten := 0.0
var _ft_smoothstep := false
var _ft_mouth_lift := 0.0
var _ft_sss_strength := 0.0
var _ft_mouth_outline_mask := false
var _ft_pivot_back := 0.35
var _ft_ramp_softness := 0.14
var _ft_face_shadow_w := 1.0
var _ft_syncing_ui := false

# Live render server mode (--live-render-server --port 18521)
var _is_live_server := false
var _live_port := 18521
var _tcp_server: TCPServer = null
var _pending_clients: Array[StreamPeerTCP] = []
var _http_busy := false
var _loaded_slug := ""
var _loaded_style := -999
var _live_render_count := 0
var _pelvis_pivot_godot := Vector3.ZERO

# Interactive UI refs
var _tex_rect: TextureRect
var _char_opt: OptionButton
var _style_opt: OptionButton
var _preset_opt: OptionButton
var _debug_opt: OptionButton
var _key_chk: CheckBox
var _sky_chk: CheckBox
var _agx_chk: CheckBox
var _outline_chk: CheckBox
var _outline_slider: HSlider
var _ft_preset_opt: OptionButton
var _ft_skin_chk: CheckBox
var _ft_normal_opt: OptionButton
var _ft_blend_slider: HSlider
var _ft_pitch_slider: HSlider
var _ft_smooth_chk: CheckBox
var _ft_mouth_slider: HSlider
var _ft_sss_slider: HSlider
var _ft_outline_mask_chk: CheckBox
var _status_lbl: Label


func _get_env_assets_root() -> String:
	var env_val := OS.get_environment("MMD_ASSETS_ROOT").strip_edges()
	if not env_val.is_empty():
		return env_val.replace("\\", "/")
	return "D:/Github/output/godot-material-mmd"


func _parse_user_args() -> Dictionary:
	var out := {}
	var args := OS.get_cmdline_user_args()
	var i := 0
	while i < args.size():
		var a := args[i]
		if a.begins_with("--"):
			var k := a.substr(2)
			if i + 1 < args.size() and not args[i + 1].begins_with("--"):
				out[k] = args[i + 1]
				i += 2
			else:
				out[k] = true
				i += 1
		else:
			i += 1
	return out


func _ready() -> void:
	_assets_root = _get_env_assets_root()
	var uargs := _parse_user_args()
	_is_capture = uargs.has("capture-all") or uargs.has("capture-matrix") or uargs.has("capture-face-toon")
	_is_live_server = uargs.has("live-render-server")
	_live_port = int(uargs.get("port", 18521))

	_setup_subviewport()
	if not _is_capture and not _is_live_server:
		_build_ui()

	var spec_path := str(uargs.get("spec", _assets_root.path_join("shot_spec.json")))
	if not _load_spec(spec_path):
		push_error("Failed to load spec: " + spec_path)
		if _is_capture or _is_live_server:
			get_tree().quit(2)
		return

	if _is_live_server:
		_configure_live_server_window()
		if not _start_live_render_server(_live_port):
			get_tree().quit(3)
			return
		# Pre-warm first character if available (default furina if present).
		var warm_idx := 0
		for i in _characters.size():
			if str(_characters[i].get("slug", "")) == "furina":
				warm_idx = i
				break
		if _characters.size() > 0:
			_load_character(warm_idx)
		return

	if uargs.has("capture-face-toon"):
		var only_ft := str(uargs.get("only", ""))
		await _run_face_toon_capture(only_ft)
		get_tree().quit(0)
	elif uargs.has("capture-matrix"):
		var only_slug := str(uargs.get("only", ""))
		await _run_matrix_capture(only_slug)
		get_tree().quit(0)
	elif _is_capture:
		var pass_name := str(uargs.get("pass", "pass2"))
		var out_dir := str(uargs.get("out", _assets_root.path_join("godot_" + pass_name)))
		var only_slug := str(uargs.get("only", ""))
		var shadow_w := float(uargs.get("shadow-weight", 1.0))
		var outline_scale := float(uargs.get("outline-scale", 1.0))
		await _run_batch_capture(pass_name, out_dir, only_slug, shadow_w, outline_scale)
		get_tree().quit(0)
	else:
		_populate_char_dropdown()
		if _characters.size() > 0:
			_load_character(0)
			_apply_ft_preset(Binder.FaceToonPreset.ANIME_SOFT_ELLIPSOID)


func _setup_subviewport() -> void:
	_sub_vp = SubViewport.new()
	_sub_vp.name = "CaptureViewport"
	_sub_vp.own_world_3d = true
	_sub_vp.size = Vector2i(900, 1200)
	_sub_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_sub_vp.msaa_3d = Viewport.MSAA_4X
	_sub_vp.transparent_bg = false
	add_child(_sub_vp)

	_vp_root = Node3D.new()
	_vp_root.name = "WorldRoot"
	_sub_vp.add_child(_vp_root)

	_camera = Camera3D.new()
	_camera.name = "StudioCamera"
	_camera.current = true
	_rig = Studio.setup(_vp_root, _camera, Studio.PRESET_BLENDER_TOON_PARITY)

	_toon_pipeline = ToonPipeline.new()
	_toon_pipeline.name = "ToonPipeline"
	_sub_vp.add_child(_toon_pipeline)
	_toon_pipeline.setup(_sub_vp, _camera)


func _load_spec(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		return false
	_spec = parsed
	_characters = _spec.get("characters", [])
	return _characters.size() > 0


func _clear_model() -> void:
	if is_instance_valid(_toon_pipeline):
		_toon_pipeline.clear_proxies()
	if is_instance_valid(_binder):
		_binder.restore()
		_binder.queue_free()
		_binder = null
	if is_instance_valid(_model_root):
		_model_root.queue_free()
		_model_root = null
	_loaded_slug = ""
	_loaded_style = -999


func _compute_godot_aabb(root: Node3D) -> AABB:
	var has := false
	var total := AABB()
	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.push_front(root)
	for node in meshes:
		var mi := node as MeshInstance3D
		if not mi.mesh:
			continue
		var mb := mi.mesh.get_aabb()
		var xf := mi.global_transform
		for ci in 8:
			var pt := xf * mb.get_endpoint(ci)
			if not has:
				total = AABB(pt, Vector3.ZERO)
				has = true
			else:
				total = total.expand(pt)
	return total


func _load_glb_scene(glb_path: String) -> Node3D:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file(glb_path, state)
	if err != OK:
		push_error("GLTF load error %d for %s" % [err, glb_path])
		return null
	var scene := doc.generate_scene(state) as Node3D
	return scene


func _apply_camera_shot(shot: Dictionary) -> void:
	var w := int(shot.get("width", 900))
	var h := int(shot.get("height", 1200))
	if _sub_vp.size != Vector2i(w, h):
		_sub_vp.size = Vector2i(w, h)
	_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_camera.fov = float(shot.get("fov_v_deg", 39.5978))
	var cp: Array = shot.get("cam_pos", [0.0, 0.8, 3.0])
	var ct: Array = shot.get("cam_target", [0.0, 0.8, 0.0])
	var pos := Vector3(float(cp[0]), float(cp[1]), float(cp[2]))
	var tgt := Vector3(float(ct[0]), float(ct[1]), float(ct[2]))
	_camera.look_at_from_position(pos, tgt, Vector3.UP)


func _bind_current_character(char_entry: Dictionary, style_val: int, shadow_w: float, outline_scale: float) -> int:
	var manifest_path := _assets_root.path_join(str(char_entry.get("manifest_rel", "")))
	if is_instance_valid(_binder):
		_binder.restore()
		_binder.queue_free()
	_binder = Binder.new()
	_binder.target = NodePath("..")
	_binder.manifest_path = manifest_path
	_binder.style = style_val
	_binder.shadow_receive_weight = shadow_w
	_binder.outline_scale = outline_scale
	_binder.outline_enabled = _outline_chk.button_pressed if is_instance_valid(_outline_chk) else true
	_binder.view = _current_debug_view
	_binder.key_enabled = _key_enabled
	_binder.sky_enabled = _sky_enabled
	_model_root.add_child(_binder)

	if style_val == Binder.ShaderStyle.RAW_PBR:
		# Pass 1 baseline: raw Godot glTF PBR + Blender lighting preset direction
		return 0
	var bound: int = _binder.apply()
	if is_instance_valid(_toon_pipeline):
		_toon_pipeline.bind_proxies(_binder.get_region_proxy_specs())
	_push_face_toon_to_binder()
	return bound


func _push_face_toon_to_binder() -> void:
	if not is_instance_valid(_binder):
		return
	_binder.face_skin_tint_fix = _ft_skin_fix
	_binder.face_normal_mode = _ft_normal_mode
	_binder.face_normal_blend = _ft_normal_blend
	_binder.face_pivot_back_offset = _ft_pivot_back
	_binder.face_light_pitch_flatten = _ft_pitch_flatten
	_binder.face_smoothstep_enabled = _ft_smoothstep
	_binder.face_ramp_softness = _ft_ramp_softness
	_binder.face_mouth_lift = _ft_mouth_lift
	_binder.face_sss_strength = _ft_sss_strength
	_binder.face_shadow_receive_weight = _ft_face_shadow_w
	_binder.face_mouth_outline_suppress = _ft_mouth_outline_mask


func _apply_ft_preset(preset: int) -> void:
	_ft_preset = preset
	if is_instance_valid(_binder):
		_binder.face_toon_preset = preset
		_ft_skin_fix = _binder.face_skin_tint_fix
		_ft_normal_mode = _binder.face_normal_mode
		_ft_normal_blend = _binder.face_normal_blend
		_ft_pivot_back = _binder.face_pivot_back_offset
		_ft_pitch_flatten = _binder.face_light_pitch_flatten
		_ft_smoothstep = _binder.face_smoothstep_enabled
		_ft_ramp_softness = _binder.face_ramp_softness
		_ft_mouth_lift = _binder.face_mouth_lift
		_ft_sss_strength = _binder.face_sss_strength
		_ft_face_shadow_w = _binder.face_shadow_receive_weight
		_ft_mouth_outline_mask = _binder.face_mouth_outline_suppress
	else:
		match preset:
			Binder.FaceToonPreset.ANIME_SOFT_ELLIPSOID:
				_ft_skin_fix = true; _ft_normal_mode = 1; _ft_normal_blend = 0.78; _ft_pivot_back = 0.35; _ft_pitch_flatten = 0.60
				_ft_smoothstep = true; _ft_ramp_softness = 0.14; _ft_mouth_lift = 0.12; _ft_sss_strength = 0.14; _ft_face_shadow_w = 0.85; _ft_mouth_outline_mask = true
			Binder.FaceToonPreset.ANIME_CYLINDRICAL_CLEAN:
				_ft_skin_fix = true; _ft_normal_mode = 3; _ft_normal_blend = 0.85; _ft_pivot_back = 0.35; _ft_pitch_flatten = 0.75
				_ft_smoothstep = true; _ft_ramp_softness = 0.16; _ft_mouth_lift = 0.14; _ft_sss_strength = 0.12; _ft_face_shadow_w = 0.80; _ft_mouth_outline_mask = true
			Binder.FaceToonPreset.ANIME_SPHERICAL_SSS:
				_ft_skin_fix = true; _ft_normal_mode = 2; _ft_normal_blend = 0.72; _ft_pivot_back = 0.30; _ft_pitch_flatten = 0.50
				_ft_smoothstep = true; _ft_ramp_softness = 0.18; _ft_mouth_lift = 0.10; _ft_sss_strength = 0.22; _ft_face_shadow_w = 0.85; _ft_mouth_outline_mask = true
			_:
				_ft_skin_fix = false; _ft_normal_mode = 0; _ft_normal_blend = 0.0; _ft_pivot_back = 0.35; _ft_pitch_flatten = 0.0
				_ft_smoothstep = false; _ft_ramp_softness = 0.14; _ft_mouth_lift = 0.0; _ft_sss_strength = 0.0; _ft_face_shadow_w = 1.0; _ft_mouth_outline_mask = false
	_sync_ft_ui()


func _sync_ft_ui() -> void:
	_ft_syncing_ui = true
	if is_instance_valid(_ft_preset_opt): _ft_preset_opt.select(_ft_preset)
	if is_instance_valid(_ft_skin_chk): _ft_skin_chk.button_pressed = _ft_skin_fix
	if is_instance_valid(_ft_normal_opt): _ft_normal_opt.select(_ft_normal_mode)
	if is_instance_valid(_ft_blend_slider): _ft_blend_slider.value = _ft_normal_blend
	if is_instance_valid(_ft_pitch_slider): _ft_pitch_slider.value = _ft_pitch_flatten
	if is_instance_valid(_ft_smooth_chk): _ft_smooth_chk.button_pressed = _ft_smoothstep
	if is_instance_valid(_ft_mouth_slider): _ft_mouth_slider.value = _ft_mouth_lift
	if is_instance_valid(_ft_sss_slider): _ft_sss_slider.value = _ft_sss_strength
	if is_instance_valid(_ft_outline_mask_chk): _ft_outline_mask_chk.button_pressed = _ft_mouth_outline_mask
	_ft_syncing_ui = false


func _apply_rig_toggles() -> void:
	Studio.set_light_toggles(_rig, _key_enabled, _sky_enabled)
	Studio.set_postprocess_enabled(_rig, _agx_enabled)
	Studio.apply_view_mode(_rig, _binder, _current_debug_view)


func _compute_pelvis_pivot_godot(root: Node3D, entry: Dictionary) -> Vector3:
	if root == null:
		return Vector3.ZERO
	var prev_xf := root.transform
	root.transform = Transform3D.IDENTITY
	var pelvis_cands := ["pelvis", "hips", "hip", "lowerbody", "下半身", "腰", "骨盆", "盆骨"]
	var skels := root.find_children("*", "Skeleton3D", true, false)
	if root is Skeleton3D:
		skels.push_front(root)
	# Priority 1a: exact lowercase bone match
	for cand in pelvis_cands:
		for sk_v in skels:
			var sk := sk_v as Skeleton3D
			for bi in sk.get_bone_count():
				if sk.get_bone_name(bi).to_lower() == cand:
					var pos_exact := sk.global_transform * sk.get_bone_global_pose(bi).origin
					root.transform = prev_xf
					return pos_exact
	# Priority 1b: substring bone match
	for cand in pelvis_cands:
		for sk_v in skels:
			var sk := sk_v as Skeleton3D
			for bi in sk.get_bone_count():
				if sk.get_bone_name(bi).to_lower().contains(cand):
					var pos_sub := sk.global_transform * sk.get_bone_global_pose(bi).origin
					root.transform = prev_xf
					return pos_sub

	# Priority 2: static-mesh spine-pelvis fallback matching blender_cartoon_guide.py
	var total := _compute_godot_aabb(root)
	var py := total.position.y + total.size.y * 0.54
	var manifest_by_name := {}
	var manifest_path := _assets_root.path_join(str(entry.get("manifest_rel", "")))
	if FileAccess.file_exists(manifest_path):
		var mp: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
		if mp is Dictionary and mp.get("materials") is Array:
			for m_v in mp["materials"]:
				if m_v is Dictionary:
					var mn := str(m_v.get("name", "")).to_lower()
					if not mn.is_empty():
						manifest_by_name[mn] = m_v
					var on := str(m_v.get("orig_name", "")).to_lower()
					if not on.is_empty() and not manifest_by_name.has(on):
						manifest_by_name[on] = m_v

	var best_vol := -1.0
	var face_center := Vector3.ZERO
	var face_rad := Vector3(0.09, 0.10, 0.07)
	var meshes := _collect_meshes(root)
	for node in meshes:
		var mi := node as MeshInstance3D
		if not mi.mesh or mi.name.ends_with("_OutlineProxy") or mi.name.ends_with("_RegionProxy"):
			continue
		for si in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(si)
			var mat_name := src.resource_name if src else ""
			var surf_name := (mi.mesh as ArrayMesh).surface_get_name(si) if mi.mesh is ArrayMesh else ""
			var ment: Dictionary = {}
			for raw in [mat_name, surf_name]:
				var low := str(raw).to_lower()
				if manifest_by_name.has(low):
					ment = manifest_by_name[low]
					break
				var dot_i := low.rfind(".")
				if dot_i > 0 and manifest_by_name.has(low.substr(0, dot_i)):
					ment = manifest_by_name[low.substr(0, dot_i)]
					break
			if bool(ment.get("use_alpha", false)):
				continue
			var is_face := str(ment.get("role", "")).to_lower() == "face"
			if not is_face:
				var comb := (str(ment.get("orig_name", "")) + " " + mat_name + " " + surf_name).to_lower()
				var excl := false
				for ex in ["blush", "脸红", "cheek", "face01", "eye", "lash", "brow", "mouth", "morth", "tongue", "teeth", "lens", "neck", "body", "hair", "cloth", "眼", "睫", "唇", "嘴", "舌", "齿", "牙", "腮红", "高光"]:
					if comb.contains(ex):
						excl = true
						break
				if not excl:
					for inc in ["face", "脸", "颜", "顔"]:
						if comb.contains(inc):
							is_face = true
							break
			if not is_face:
				continue
			var arr := mi.mesh.surface_get_arrays(si)
			if arr.size() <= Mesh.ARRAY_VERTEX or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			if verts.is_empty():
				continue
			var xf := mi.global_transform
			var wp0 := xf * verts[0]
			var wbox := AABB(wp0, Vector3.ZERO)
			for vi in range(1, verts.size()):
				wbox = wbox.expand(xf * verts[vi])
			var vol := wbox.size.x * wbox.size.y * wbox.size.z
			if vol > best_vol:
				best_vol = vol
				face_center = wbox.get_center()
				face_rad = Vector3(maxf(0.005, wbox.size.x * 0.5), maxf(0.005, wbox.size.y * 0.5), maxf(0.005, wbox.size.z * 0.5))

	root.transform = prev_xf
	if best_vol > 0.0:
		return Vector3(face_center.x, py, face_center.z - face_rad.z * 0.35)
	return Vector3(total.get_center().x, py, total.get_center().z)


func _load_character(idx: int) -> void:
	if idx < 0 or idx >= _characters.size():
		return
	_current_idx = idx
	var entry: Dictionary = _characters[idx]
	_clear_model()
	var glb_path := _assets_root.path_join(str(entry.get("glb_rel", "")))
	_model_root = _load_glb_scene(glb_path)
	if _model_root == null:
		return
	_vp_root.add_child(_model_root)
	_pelvis_pivot_godot = _compute_pelvis_pivot_godot(_model_root, entry)
	Studio.apply_lighting_override(_rig, entry.get("lighting", {}))
	Studio.apply_preset(_rig, _current_preset)
	_bind_current_character(entry, _current_style, 1.0, _outline_slider.value if is_instance_valid(_outline_slider) else 1.0)
	_loaded_slug = str(entry.get("slug", ""))
	_loaded_style = _current_style
	_apply_rig_toggles()
	var shots: Dictionary = entry.get("shots", {})
	if shots.has(_current_view):
		_apply_camera_shot(shots[_current_view])
	if is_instance_valid(_status_lbl):
		var aabb := _compute_godot_aabb(_model_root)
		_status_lbl.text = "%s | %s tris | Godot H=%.3fm" % [str(entry.get("display_name")), str(entry.get("tris")), aabb.size.y]


func _settle_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw


func _run_batch_capture(pass_name: String, out_dir: String, only_slug: String, shadow_w: float, outline_scale: float) -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	var style_val: int = Binder.ShaderStyle.RAW_PBR if pass_name == "pass1" else Binder.ShaderStyle.BLENDER_PARITY
	var log_items: Array = []

	for entry_v in _characters:
		var entry: Dictionary = entry_v
		var slug := str(entry.get("slug", ""))
		if not only_slug.is_empty() and slug != only_slug:
			continue
		var glb_path := _assets_root.path_join(str(entry.get("glb_rel", "")))
		_clear_model()
		_model_root = _load_glb_scene(glb_path)
		if _model_root == null:
			push_error("Skipping missing GLB: " + glb_path)
			continue
		_vp_root.add_child(_model_root)
		await _settle_frames(2)

		var aabb := _compute_godot_aabb(_model_root)
		var expected_h := float(entry.get("height_m", 1.6))
		var h_err := absf(aabb.size.y - expected_h)
		if h_err > 0.05:
			push_warning("AABB height drift for %s: godot=%.4f expected=%.4f" % [slug, aabb.size.y, expected_h])

		Studio.apply_lighting_override(_rig, entry.get("lighting", {}))
		if pass_name == "pass1":
			# Standard Godot PBR baseline with neutral directional light & matching bg for silhouette check
			Studio.apply_preset(_rig, Studio.PRESET_BLENDER_TOON_PARITY)
			var key: DirectionalLight3D = _rig.key
			key.light_energy = 1.6
			key.light_color = Color.WHITE
			var env: Environment = _rig.env
			env.ambient_light_energy = 0.5
			env.tonemap_mode = Environment.TONE_MAPPER_ACES
		else:
			Studio.apply_preset(_rig, Studio.PRESET_BLENDER_TOON_PARITY)

		var bound_count := _bind_current_character(entry, style_val, shadow_w, outline_scale)

		var shots: Dictionary = entry.get("shots", {})
		for view_name in ["front", "face", "back"]:
			if not shots.has(view_name):
				continue
			_apply_camera_shot(shots[view_name])
			await _settle_frames(4)
			var img := _sub_vp.get_texture().get_image()
			var out_path := out_dir.path_join("%s_%s.png" % [slug, view_name])
			var serr := img.save_png(out_path)
			if serr != OK:
				push_error("Failed saving " + out_path)
			print("CAPTURED %s %s %dx%d bound=%d h=%.4f" % [slug, view_name, img.get_width(), img.get_height(), bound_count, aabb.size.y])

		log_items.append({
			"slug": slug,
			"godot_height_m": snappedf(aabb.size.y, 0.0001),
			"expected_height_m": expected_h,
			"height_diff_m": snappedf(h_err, 0.0001),
			"aabb_min": [snappedf(aabb.position.x, 0.0001), snappedf(aabb.position.y, 0.0001), snappedf(aabb.position.z, 0.0001)],
			"aabb_max": [snappedf(aabb.end.x, 0.0001), snappedf(aabb.end.y, 0.0001), snappedf(aabb.end.z, 0.0001)],
			"bound_surfaces": bound_count,
		})

	var log_path := out_dir.path_join("capture_log.json")
	var f := FileAccess.open(log_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({
			"pass": pass_name,
			"shadow_receive_weight": shadow_w,
			"outline_scale": outline_scale,
			"characters": log_items,
		}, "  "))
		f.close()
	print("CAPTURE_ALL_DONE pass=%s chars=%d -> %s" % [pass_name, log_items.size(), log_path])


func _collect_meshes(root: Node3D) -> Array:
	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.push_front(root)
	return meshes


func _apply_before_override(root: Node3D, mode: String) -> void:
	var clay_lin := Color(0.18, 0.18, 0.18, 1.0).linear_to_srgb()
	for node in _collect_meshes(root):
		var mi := node as MeshInstance3D
		if not mi.mesh or mi.material_override:
			continue
		for si in mi.mesh.get_surface_count():
			if mode == "lit":
				mi.set_surface_override_material(si, null)
				continue
			var src := mi.mesh.surface_get_material(si)
			var mat := StandardMaterial3D.new()
			if src is BaseMaterial3D:
				var bm := src as BaseMaterial3D
				mat.cull_mode = bm.cull_mode
				mat.transparency = bm.transparency
				mat.alpha_scissor_threshold = bm.alpha_scissor_threshold
				mat.alpha_hash_scale = bm.alpha_hash_scale
				mat.depth_draw_mode = bm.depth_draw_mode
				if mode == "albedo":
					mat.albedo_texture = bm.albedo_texture
					mat.albedo_color = bm.albedo_color
					mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			if mode == "albedo":
				mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			elif mode == "lighting":
				mat.albedo_color = clay_lin
				mat.roughness = 1.0
				mat.metallic = 0.0
				mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
			elif mode == "detail":
				mat.albedo_color = clay_lin
				mat.roughness = 0.55
				mat.metallic = 0.0
			mi.set_surface_override_material(si, mat)


func _save_shot(out_dir: String, slug: String, view_name: String, copy_dir := "") -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	var img := _sub_vp.get_texture().get_image()
	var out_path := out_dir.path_join("%s_%s.png" % [slug, view_name])
	var err := img.save_png(out_path)
	if err != OK:
		push_error("Failed saving " + out_path)
	if not copy_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(copy_dir)
		var copy_path := copy_dir.path_join("%s_%s.png" % [slug, view_name])
		img.save_png(copy_path)


func _capture_views_to(shots: Dictionary, slug: String, out_dir: String, copy_dir := "") -> int:
	var n := 0
	for view_name in ["front", "face", "back"]:
		if not shots.has(view_name):
			continue
		_apply_camera_shot(shots[view_name])
		await _settle_frames(3)
		_save_shot(out_dir, slug, view_name, copy_dir)
		n += 1
	return n


func _run_matrix_capture(only_slug: String) -> void:
	var after_root := _assets_root.path_join("captures/godot_after")
	var before_root := _assets_root.path_join("captures/godot_before")
	var pass1_dir := _assets_root.path_join("godot_pass1")
	var pass3_dir := _assets_root.path_join("godot_pass3")
	var log_items: Array = []

	var combos := [
		["k1_s1", true, true],
		["k1_s0", true, false],
		["k0_s1", false, true],
		["k0_s0", false, false],
	]
	var modes := [
		["lighting", Studio.VIEW_MODE_LIGHTING],
		["detail", Studio.VIEW_MODE_DETAIL],
		["lit", Studio.VIEW_MODE_LIT],
	]

	for entry_v in _characters:
		var entry: Dictionary = entry_v
		var slug := str(entry.get("slug", ""))
		if not only_slug.is_empty() and slug != only_slug:
			continue
		var glb_path := _assets_root.path_join(str(entry.get("glb_rel", "")))
		_clear_model()
		_model_root = _load_glb_scene(glb_path)
		if _model_root == null:
			push_error("Skipping missing GLB: " + glb_path)
			continue
		_vp_root.add_child(_model_root)
		await _settle_frames(2)

		var shots: Dictionary = entry.get("shots", {})
		var env: Environment = _rig.env
		var key: DirectionalLight3D = _rig.key

		# --- AFTER (Blender Toon Parity) ---
		Studio.apply_lighting_override(_rig, entry.get("lighting", {}))
		Studio.apply_preset(_rig, Studio.PRESET_BLENDER_TOON_PARITY)
		_key_enabled = true
		_sky_enabled = true
		_agx_enabled = false
		_current_debug_view = Studio.VIEW_MODE_LIT
		var bound_count := _bind_current_character(entry, Binder.ShaderStyle.BLENDER_PARITY, 1.0, 1.0)
		var after_n := 0

		# Raw albedo (k1_s1, LINEAR)
		Studio.set_postprocess_enabled(_rig, false)
		Studio.set_light_toggles(_rig, true, true)
		Studio.apply_view_mode(_rig, _binder, Studio.VIEW_MODE_ALBEDO)
		after_n += await _capture_views_to(shots, slug, after_root.path_join("raw/albedo"))

		# Raw 4 combos x 3 modes
		for c_arr in combos:
			var cname := str(c_arr[0])
			var k_on := bool(c_arr[1])
			var s_on := bool(c_arr[2])
			Studio.set_postprocess_enabled(_rig, false)
			Studio.set_light_toggles(_rig, k_on, s_on)
			for m_arr in modes:
				var mname := str(m_arr[0])
				var mid := int(m_arr[1])
				Studio.apply_view_mode(_rig, _binder, mid)
				var copy_d := pass3_dir if (cname == "k1_s1" and mname == "lit") else ""
				after_n += await _capture_views_to(shots, slug, after_root.path_join("raw/%s/%s" % [cname, mname]), copy_d)

		# AgX (k1_s1) x 3 modes
		Studio.set_postprocess_enabled(_rig, true)
		Studio.set_light_toggles(_rig, true, true)
		for m_arr in modes:
			var mname := str(m_arr[0])
			var mid := int(m_arr[1])
			Studio.apply_view_mode(_rig, _binder, mid)
			after_n += await _capture_views_to(shots, slug, after_root.path_join("agx/k1_s1/%s" % mname))

		# --- BEFORE (Pass 1 Raw glTF PBR baseline, k1_s1 only) ---
		if is_instance_valid(_binder):
			_binder.restore()
			_binder.queue_free()
			_binder = null
		Studio.apply_lighting_override(_rig, entry.get("lighting", {}))
		Studio.apply_preset(_rig, Studio.PRESET_BLENDER_TOON_PARITY)
		key.visible = true
		key.shadow_enabled = true
		key.light_energy = 1.6
		key.light_color = Color.WHITE
		env.ambient_light_energy = 0.5
		var before_n := 0

		# lit (ACES)
		env.tonemap_mode = Environment.TONE_MAPPER_ACES
		_apply_before_override(_model_root, "lit")
		before_n += await _capture_views_to(shots, slug, before_root.path_join("raw/k1_s1/lit"), pass1_dir)

		# albedo / lighting / detail (LINEAR)
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		env.tonemap_exposure = 1.0
		_apply_before_override(_model_root, "albedo")
		before_n += await _capture_views_to(shots, slug, before_root.path_join("raw/albedo"))

		_apply_before_override(_model_root, "lighting")
		before_n += await _capture_views_to(shots, slug, before_root.path_join("raw/k1_s1/lighting"))

		_apply_before_override(_model_root, "detail")
		before_n += await _capture_views_to(shots, slug, before_root.path_join("raw/k1_s1/detail"))

		print("CAPTURED_MATRIX %s after=%d before=%d bound=%d" % [slug, after_n, before_n, bound_count])
		log_items.append({"slug": slug, "after_shots": after_n, "before_shots": before_n, "bound_surfaces": bound_count})

	var log_path := _assets_root.path_join("captures/capture_matrix_log.json")
	DirAccess.make_dir_recursive_absolute(log_path.get_base_dir())
	var f := FileAccess.open(log_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"chars": log_items}, "  "))
		f.close()
	print("CAPTURE_MATRIX_DONE chars=%d -> %s" % [log_items.size(), log_path])


func _run_face_toon_capture(only_slug: String) -> void:
	var ft_root := _assets_root.path_join("captures/godot_face_toon")
	var log_items: Array = []
	var modes := [
		["lighting", Studio.VIEW_MODE_LIGHTING],
		["detail", Studio.VIEW_MODE_DETAIL],
		["lit", Studio.VIEW_MODE_LIT],
	]
	for entry_v in _characters:
		var entry: Dictionary = entry_v
		var slug := str(entry.get("slug", ""))
		if not only_slug.is_empty() and slug != only_slug:
			continue
		var glb_path := _assets_root.path_join(str(entry.get("glb_rel", "")))
		_clear_model()
		_model_root = _load_glb_scene(glb_path)
		if _model_root == null:
			push_error("Skipping missing GLB: " + glb_path)
			continue
		_vp_root.add_child(_model_root)
		await _settle_frames(2)

		var shots: Dictionary = entry.get("shots", {})
		Studio.apply_lighting_override(_rig, entry.get("lighting", {}))
		Studio.apply_preset(_rig, Studio.PRESET_BLENDER_TOON_PARITY)
		_key_enabled = true
		_sky_enabled = true
		_agx_enabled = false
		_current_debug_view = Studio.VIEW_MODE_LIT
		var bound_count := _bind_current_character(entry, Binder.ShaderStyle.BLENDER_PARITY, 1.0, 1.0)
		_apply_ft_preset(Binder.FaceToonPreset.ANIME_SOFT_ELLIPSOID)
		await _settle_frames(2)

		var n := 0
		Studio.set_postprocess_enabled(_rig, false)
		Studio.set_light_toggles(_rig, true, true)
		Studio.apply_view_mode(_rig, _binder, Studio.VIEW_MODE_ALBEDO)
		n += await _capture_views_to(shots, slug, ft_root.path_join("raw/albedo"))

		for m_arr in modes:
			var mname := str(m_arr[0])
			var mid := int(m_arr[1])
			Studio.apply_view_mode(_rig, _binder, mid)
			n += await _capture_views_to(shots, slug, ft_root.path_join("raw/k1_s1/%s" % mname))

		print("CAPTURED_FACE_TOON %s shots=%d bound=%d" % [slug, n, bound_count])
		log_items.append({"slug": slug, "shots": n, "bound_surfaces": bound_count})

	var log_path := ft_root.path_join("capture_face_toon_log.json")
	DirAccess.make_dir_recursive_absolute(log_path.get_base_dir())
	var f := FileAccess.open(log_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"preset": "ANIME_SOFT_ELLIPSOID", "chars": log_items}, "  "))
		f.close()
	print("CAPTURE_FACE_TOON_DONE chars=%d -> %s" % [log_items.size(), log_path])


func _configure_live_server_window() -> void:
	var win := get_window()
	win.borderless = true
	win.unfocusable = true
	win.size = Vector2i(64, 64)
	win.position = Vector2i(-2400, -2400)
	Engine.max_fps = 60


func _start_live_render_server(port: int) -> bool:
	_tcp_server = TCPServer.new()
	var err := _tcp_server.listen(port, "127.0.0.1")
	if err != OK:
		push_error("Failed to listen on 127.0.0.1:%d (err=%d)" % [port, err])
		return false
	print("LIVE_RENDER_SERVER_READY http://127.0.0.1:%d/" % port)
	return true


func _process(_delta: float) -> void:
	if not _is_live_server or _tcp_server == null:
		return
	while _tcp_server.is_connection_available():
		var peer := _tcp_server.take_connection()
		if peer != null:
			peer.set_no_delay(true)
			_pending_clients.append(peer)
	if not _http_busy and _pending_clients.size() > 0:
		var next_peer: StreamPeerTCP = _pending_clients.pop_front()
		_http_busy = true
		_handle_http_client(next_peer)


func _read_http_request(peer: StreamPeerTCP) -> String:
	var buf := PackedByteArray()
	var start_ms := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start_ms < 2000:
		peer.poll()
		var status := peer.get_status()
		var avail := peer.get_available_bytes()
		if avail > 0:
			var res := peer.get_partial_data(avail)
			if res[0] == OK:
				buf.append_array(res[1])
				var text := buf.get_string_from_utf8()
				if text.contains("\r\n\r\n") or text.contains("\n\n"):
					return text
		elif status == StreamPeerTCP.STATUS_ERROR or status == StreamPeerTCP.STATUS_NONE:
			break
		await get_tree().process_frame
	return buf.get_string_from_utf8()


func _write_all(peer: StreamPeerTCP, payload: PackedByteArray) -> void:
	var offset := 0
	var total := payload.size()
	var start_ms := Time.get_ticks_msec()
	while offset < total and Time.get_ticks_msec() - start_ms < 4000:
		peer.poll()
		var status := peer.get_status()
		if status != StreamPeerTCP.STATUS_CONNECTED:
			break
		var end_idx := mini(offset + 65536, total)
		var chunk := payload.slice(offset, end_idx)
		var res := peer.put_partial_data(chunk)
		var err: int = res[0]
		var sent: int = res[1]
		if err != OK and err != ERR_BUSY:
			break
		if sent > 0:
			offset += sent
		else:
			await get_tree().process_frame


func _send_http(peer: StreamPeerTCP, code: int, status_text: String, content_type: String, body: PackedByteArray, extra_headers := {}) -> void:
	var hdr := "HTTP/1.1 %d %s\r\n" % [code, status_text]
	hdr += "Content-Type: %s\r\n" % content_type
	hdr += "Content-Length: %d\r\n" % body.size()
	hdr += "Cache-Control: no-store\r\n"
	hdr += "Connection: close\r\n"
	for k in extra_headers.keys():
		hdr += "%s: %s\r\n" % [str(k), str(extra_headers[k])]
	hdr += "\r\n"
	var payload := hdr.to_utf8_buffer()
	payload.append_array(body)
	await _write_all(peer, payload)
	peer.disconnect_from_host()


func _parse_query(qs: String) -> Dictionary:
	var out := {}
	if qs.is_empty():
		return out
	for part in qs.split("&"):
		if part.is_empty():
			continue
		var eq := part.find("=")
		if eq < 0:
			out[part.uri_decode()] = ""
		else:
			var k := part.substr(0, eq).replace("+", " ").uri_decode()
			var v := part.substr(eq + 1).replace("+", " ").uri_decode()
			out[k] = v
	return out


func _srgb_to_linear(c: float) -> float:
	var x := clampf(c, 0.0, 1.0)
	return x / 12.92 if x <= 0.04045 else pow((x + 0.055) / 1.055, 2.4)


func _parse_hex_linear(hex_str: String, fallback: Vector3) -> Vector3:
	var s := hex_str.strip_edges().trim_prefix("#")
	if s.length() != 6:
		return fallback
	if not s.is_valid_hex_number(false):
		return fallback
	var val := s.hex_to_int()
	var r := float((val >> 16) & 0xFF) / 255.0
	var g := float((val >> 8) & 0xFF) / 255.0
	var b := float(val & 0xFF) / 255.0
	return Vector3(_srgb_to_linear(r), _srgb_to_linear(g), _srgb_to_linear(b))


func _key_temp_tint(t: float) -> Vector3:
	var x := clampf(t, -1.0, 1.0)
	if x >= 0.0:
		return Vector3(1.0, 1.0 - 0.22 * x, 1.0 - 0.48 * x)
	return Vector3(1.0 + 0.40 * x, 1.0 + 0.14 * x, 1.0)


func _rotate_dir_godot(base_dir: Vector3, yaw_deg: float, pitch_deg: float) -> Vector3:
	var d := base_dir.normalized()
	if absf(yaw_deg) > 0.01:
		d = d.rotated(Vector3.UP, deg_to_rad(yaw_deg))
	if absf(pitch_deg) > 0.01:
		var right := Vector3.UP.cross(d)
		if right.length_squared() > 0.0001:
			d = d.rotated(right.normalized(), deg_to_rad(pitch_deg))
	d.y = clampf(d.y, -0.95, 0.95)
	return d.normalized()


func _find_char_idx(slug: String) -> int:
	for i in _characters.size():
		if str(_characters[i].get("slug", "")) == slug:
			return i
	return -1


func _handle_http_client(peer: StreamPeerTCP) -> void:
	var req_text := await _read_http_request(peer)
	if req_text.is_empty():
		peer.disconnect_from_host()
		_http_busy = false
		return

	var first_line := req_text.get_slice("\n", 0).strip_edges()
	var parts := first_line.split(" ")
	if parts.size() < 2:
		await _send_http(peer, 400, "Bad Request", "application/json; charset=utf-8", JSON.stringify({"ok": false, "error": "Bad Request"}).to_utf8_buffer())
		_http_busy = false
		return

	var target := parts[1]
	var qpos := target.find("?")
	var path := target.substr(0, qpos) if qpos >= 0 else target
	var qs := target.substr(qpos + 1) if qpos >= 0 else ""

	if path == "/health":
		var info := {
			"ok": true,
			"engine": "godot-4.7.2-vulkan",
			"loadedSlug": _loaded_slug,
			"renderCount": _live_render_count,
			"characters": _characters.size(),
			"pelvisPivot": [
				snappedf(_pelvis_pivot_godot.x, 0.0001),
				snappedf(_pelvis_pivot_godot.y, 0.0001),
				snappedf(_pelvis_pivot_godot.z, 0.0001),
			],
		}
		await _send_http(peer, 200, "OK", "application/json; charset=utf-8", JSON.stringify(info).to_utf8_buffer())
		_http_busy = false
		return

	if path != "/render":
		await _send_http(peer, 404, "Not Found", "application/json; charset=utf-8", JSON.stringify({"ok": false, "error": "Not Found"}).to_utf8_buffer())
		_http_busy = false
		return

	var q := _parse_query(qs)
	var t0 := Time.get_ticks_msec()
	var slug := str(q.get("slug", str(_characters[0].get("slug", ""))))
	var cidx := _find_char_idx(slug)
	if cidx < 0:
		await _send_http(peer, 404, "Not Found", "application/json; charset=utf-8", JSON.stringify({"ok": false, "error": "Unknown character: " + slug}).to_utf8_buffer())
		_http_busy = false
		return

	var entry: Dictionary = _characters[cidx]
	var view_name := str(q.get("view", "face"))
	var shots: Dictionary = entry.get("shots", {})
	if not shots.has(view_name):
		view_name = "face" if shots.has("face") else ("front" if shots.has("front") else str(shots.keys()[0]))

	var mode_str := str(q.get("mode", "lit")).to_lower()
	var mode_id := Studio.VIEW_MODE_LIT
	match mode_str:
		"albedo": mode_id = Studio.VIEW_MODE_ALBEDO
		"lighting": mode_id = Studio.VIEW_MODE_LIGHTING
		"detail": mode_id = Studio.VIEW_MODE_DETAIL
		_: mode_id = Studio.VIEW_MODE_LIT; mode_str = "lit"

	var key_on := str(q.get("key", "1")) != "0"
	var sky_on := str(q.get("sky", "1")) != "0"
	var agx_on := str(q.get("agx", "0")) == "1"
	var cast_shadow := str(q.get("cast_shadow", "1")) != "0"
	var key_scale := clampf(float(q.get("key_scale", 1.0)), 0.2, 2.5)
	var key_temp := clampf(float(q.get("key_temp", 0.0)), -1.0, 1.0)
	var fill_on := str(q.get("fill", "1")) != "0"
	var fill_scale := clampf(float(q.get("fill_scale", 1.0)), 0.0, 2.5)
	var fill_yaw_deg := clampf(float(q.get("fill_yaw_deg", 0.0)), -180.0, 180.0)
	var sky_scale := clampf(float(q.get("sky_scale", 1.0)), 0.0, 2.5)
	var exposure_ev := clampf(float(q.get("exposure", 0.0)), -2.0, 2.0)
	var ramp_shift := clampf(float(q.get("ramp_shift", 0.0)), -0.35, 0.35)
	var ramp_width_scale := clampf(float(q.get("ramp_width_scale", 1.0)), 0.1, 5.0)
	var rim_scale := clampf(float(q.get("rim_scale", 1.0)), 0.0, 3.0)
	var outline_color_hex := str(q.get("outline_color", ""))
	var cam_lens_scale := clampf(float(q.get("cam_lens_scale", 1.0)), 0.5, 2.0)
	var req_style := clampi(int(q.get("style", Binder.ShaderStyle.BLENDER_PARITY)), 0, 3)
	var req_preset := clampi(int(q.get("preset", Studio.PRESET_BLENDER_TOON_PARITY)), 0, 3)
	var outline_on := str(q.get("outline", "1")) != "0"
	var outline_scale := clampf(float(q.get("outline_scale", 1.0)), 0.0, 4.0)
	var shadow_w := clampf(float(q.get("shadow_w", 1.0)), 0.0, 1.0)
	var eff_shadow_w := shadow_w if cast_shadow else 0.0
	var key_yaw_deg := clampf(float(q.get("key_yaw_deg", 0.0)), -180.0, 180.0)
	var key_pitch_deg := clampf(float(q.get("key_pitch_deg", 0.0)), -45.0, 45.0)
	var char_yaw_deg := clampf(float(q.get("char_yaw_deg", 0.0)), -180.0, 180.0)
	var cam_yaw_deg := clampf(float(q.get("cam_yaw_deg", 0.0)), -180.0, 180.0)
	var backlight_strength := clampf(float(q.get("backlight", 1.0)), 0.0, 3.0)
	var ft_preset_q := int(q.get("ft_preset", 1))
	var fmt := str(q.get("fmt", "webp")).to_lower()
	var webp_q := clampf(float(q.get("q", 0.92)), 0.5, 1.0)

	# Cartoon Guide parameters (all default OFF for exact Pass 3 parity)
	var out_proxy := str(q.get("out_proxy", "0")) == "1"
	var out_ss := str(q.get("out_ss", "0")) == "1"
	var out_px := clampf(float(q.get("out_px", 2.4)), 0.0, 12.0)
	var out_far_scale := clampf(float(q.get("out_far_scale", 0.45)), 0.1, 1.0)
	var out_face_scale := clampf(float(q.get("out_face_scale", 1.0)), 0.0, 1.5)
	var out_far_col := clampf(float(q.get("out_far_col", 0.0)), 0.0, 1.0)

	var ft_fweight := str(q.get("ft_fweight", "0")) == "1"
	var ft_fw_falloff := clampf(float(q.get("ft_fw_falloff", 1.0)), 0.2, 3.0)

	var uv_check := str(q.get("uv_check", "0")) == "1"
	var uv_scale := clampf(float(q.get("uv_scale", 24.0)), 4.0, 64.0)
	var uv_blend := clampf(float(q.get("uv_blend", 0.85)), 0.0, 1.0)

	var df_ink := str(q.get("df_ink", "0")) == "1"
	var df_near := clampf(float(q.get("df_near", 0.24)), 0.05, 0.70)
	var df_far := clampf(float(q.get("df_far", 0.38)), 0.05, 0.85)
	var df_str := clampf(float(q.get("df_str", 0.85)), 0.0, 1.0)
	var df_col := _parse_hex_linear(str(q.get("df_col", "")), Vector3(0.04, 0.03, 0.06))

	var ao_on := str(q.get("ao_on", "0")) == "1"
	var ao_str := clampf(float(q.get("ao_str", 0.50)), 0.0, 1.0)
	var ao_pre := str(q.get("ao_pre", "1")) != "0"

	var cel_tones := clampi(int(q.get("cel_tones", 2)), 2, 4)
	var cel_mid := clampf(float(q.get("cel_mid", 0.34)), 0.10, 0.75)
	var cel_deep := clampf(float(q.get("cel_deep", 0.72)), 0.40, 0.95)
	var sh_lift := clampf(float(q.get("sh_lift", 0.0)), 0.0, 0.40)
	var hi_guard := str(q.get("hi_guard", "0")) == "1"

	var ht_mode := clampi(int(q.get("ht_mode", 0)), 0, 3)
	var ht_pitch := clampf(float(q.get("ht_pitch", 10.0)), 4.0, 32.0)
	var ht_str := clampf(float(q.get("ht_str", 0.78)), 0.0, 1.0)
	var ht_lo := clampf(float(q.get("ht_lo", 0.16)), 0.0, 0.6)
	var ht_hi := clampf(float(q.get("ht_hi", 0.72)), 0.2, 1.0)

	var hair_gloss := str(q.get("hair_gloss", "0")) == "1"
	var hg_mode := clampi(int(q.get("hg_mode", 0)), 0, 1)
	var hg_str := clampf(float(q.get("hg_str", 0.65)), 0.0, 1.5)
	var hg_shift := clampf(float(q.get("hg_shift", -0.10)), -0.6, 0.6)
	var hg_exp := clampf(float(q.get("hg_exp", 68.0)), 8.0, 180.0)
	var hg_step := str(q.get("hg_step", "1")) != "0"

	var fx_glow := str(q.get("fx_glow", "0")) == "1"
	var fx_mode := clampi(int(q.get("fx_mode", 0)), 0, 2)
	var fx_str := clampf(float(q.get("fx_str", 1.4)), 0.0, 3.0)
	var fx_thresh := clampf(float(q.get("fx_thresh", 0.05)), 0.01, 0.45)

	var ovl_on := str(q.get("ovl_on", "0")) == "1"
	var ovl_rad := clampf(float(q.get("ovl_rad", 1.5)), 1.0, 4.0)
	var ovl_thr := clampf(float(q.get("ovl_thr", 0.10)), 0.02, 0.5)
	var ovl_str := clampf(float(q.get("ovl_str", 0.88)), 0.0, 1.0)
	var ovl_col_hex := str(q.get("ovl_col", "")).strip_edges().trim_prefix("#")
	var ovl_col_srgb := Vector3(0.06, 0.04, 0.10)
	if ovl_col_hex.length() == 6 and ovl_col_hex.is_valid_hex_number(false):
		var ov := ovl_col_hex.hex_to_int()
		ovl_col_srgb = Vector3(float((ov >> 16) & 0xFF) / 255.0, float((ov >> 8) & 0xFF) / 255.0, float(ov & 0xFF) / 255.0)

	var tonemap_req := str(q.get("tonemap", "auto")).to_lower()
	var inv_lut_on := str(q.get("inv_lut", "0")) == "1"
	var inv_lut_str := clampf(float(q.get("inv_lut_str", 1.0)), 0.0, 1.0)
	var diag_mode := clampi(int(q.get("diag", 0)), 0, 7)

	var lighting: Dictionary = entry.get("lighting", {})
	var defaults: Dictionary = entry.get("shader_defaults", {})

	# 1) Cache GLB on GPU memory across tweaks on the active character
	var reloaded_glb := false
	if slug != _loaded_slug or not is_instance_valid(_model_root):
		_clear_model()
		var glb_path := _assets_root.path_join(str(entry.get("glb_rel", "")))
		_model_root = _load_glb_scene(glb_path)
		if _model_root == null:
			await _send_http(peer, 500, "Internal Server Error", "application/json; charset=utf-8", JSON.stringify({"ok": false, "error": "Failed loading GLB"}).to_utf8_buffer())
			_http_busy = false
			return
		_vp_root.add_child(_model_root)
		_pelvis_pivot_godot = _compute_pelvis_pivot_godot(_model_root, entry)
		_current_idx = cidx
		_loaded_slug = slug
		_loaded_style = -999
		reloaded_glb = true

	# 2) Cache binder unless shader style changes
	if reloaded_glb or req_style != _loaded_style or not is_instance_valid(_binder):
		if _loaded_style == Binder.ShaderStyle.RAW_PBR and req_style != Binder.ShaderStyle.RAW_PBR:
			_apply_before_override(_model_root, "lit")
		_current_style = req_style
		_bind_current_character(entry, req_style, eff_shadow_w, outline_scale)
		_loaded_style = req_style

	if absf(char_yaw_deg) > 0.01:
		var rot_b := Basis(Vector3.UP, deg_to_rad(char_yaw_deg))
		_model_root.transform = Transform3D(rot_b, _pelvis_pivot_godot - rot_b * _pelvis_pivot_godot)
	else:
		_model_root.transform = Transform3D.IDENTITY

	# 3) Lighting, preset, toggles, exposure
	_current_preset = req_preset
	_key_enabled = key_on
	_sky_enabled = sky_on
	_agx_enabled = agx_on
	_current_debug_view = mode_id
	Studio.apply_lighting_override(_rig, lighting)
	Studio.apply_preset(_rig, _current_preset)
	_apply_rig_toggles()

	var env: Environment = _rig.env
	var key_light: DirectionalLight3D = _rig.key
	key_light.shadow_enabled = key_on and cast_shadow
	if mode_str != "albedo":
		match tonemap_req:
			"linear":
				env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
				env.tonemap_white = 1.0
			"agx":
				env.tonemap_mode = Environment.TONE_MAPPER_AGX
				env.tonemap_white = 1.0
			"aces":
				env.tonemap_mode = Environment.TONE_MAPPER_ACES
				env.tonemap_white = 1.0
	if diag_mode > 0:
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		env.tonemap_white = 1.0
		env.tonemap_exposure = 1.0
	else:
		env.tonemap_exposure = 1.0 if mode_str == "albedo" else pow(2.0, exposure_ev)

	# Compute shared lighting/toon/outline parameters from character manifest base values
	var base_key_dir: Vector3 = (_rig.get("key_dir", Studio.DEFAULT_KEY_DIR) as Vector3).normalized()
	var final_key_dir := _rotate_dir_godot(base_key_dir, key_yaw_deg, key_pitch_deg)
	Studio.set_directional_to_light(key_light, final_key_dir)

	var fd_arr: Array = lighting.get("fill_dir_godot", [])
	var base_fill_dir := Vector3(float(fd_arr[0]), float(fd_arr[1]), float(fd_arr[2])).normalized() if fd_arr.size() == 3 else Studio.DEFAULT_FILL_DIR.normalized()
	var final_fill_dir := _rotate_dir_godot(base_fill_dir, fill_yaw_deg, 0.0)

	var kc_arr: Array = lighting.get("key_color", [1.0, 0.98, 0.95])
	var base_key_col := Vector3(float(kc_arr[0]), float(kc_arr[1]), float(kc_arr[2])) if kc_arr.size() == 3 else Vector3(1.0, 0.98, 0.95)
	var tint := _key_temp_tint(key_temp)
	var final_key_col := Vector3(base_key_col.x * tint.x, base_key_col.y * tint.y, base_key_col.z * tint.z)

	var eff_key_energy := float(lighting.get("key_energy", 3.0)) * key_scale
	var eff_fill_energy := float(lighting.get("fill_energy", 0.65)) * (fill_scale if fill_on else 0.0) * backlight_strength
	var eff_world_scale := 0.86 * sky_scale

	var base_lo := float(defaults.get("ramp_lo", 0.44))
	var base_hi := float(defaults.get("ramp_hi", 0.49))
	var mid := 0.5 * (base_lo + base_hi) + ramp_shift
	var half := maxf(0.002, 0.5 * (base_hi - base_lo) * ramp_width_scale)
	var eff_ramp_lo := clampf(mid - half, 0.0, 0.99)
	var eff_ramp_hi := clampf(mid + half, eff_ramp_lo + 0.002, 1.0)
	var eff_rim_strength := float(defaults.get("rim_strength", 0.14)) * rim_scale * backlight_strength

	var oc_arr: Array = defaults.get("outline_color", [0.09, 0.06, 0.08])
	var base_out_col := Vector3(float(oc_arr[0]), float(oc_arr[1]), float(oc_arr[2])) if oc_arr.size() == 3 else Vector3(0.09, 0.06, 0.08)
	var eff_out_col := _parse_hex_linear(outline_color_hex, base_out_col)

	if req_style != Binder.ShaderStyle.RAW_PBR and is_instance_valid(_binder):
		for slot_v in _binder._slots:
			var mat: Variant = slot_v.get("material")
			if mat is ShaderMaterial:
				var sm := mat as ShaderMaterial
				if _binder._is_parity_shader(sm):
					sm.set_shader_parameter("key_dir_world", final_key_dir)
					sm.set_shader_parameter("fill_dir_world", final_fill_dir)
					sm.set_shader_parameter("key_energy", eff_key_energy)
					sm.set_shader_parameter("key_color", final_key_col)
					sm.set_shader_parameter("fill_energy", eff_fill_energy)
					sm.set_shader_parameter("world_ambient_scale", eff_world_scale)
					sm.set_shader_parameter("ramp_lo", eff_ramp_lo)
					sm.set_shader_parameter("ramp_hi", eff_ramp_hi)
					sm.set_shader_parameter("rim_strength", eff_rim_strength)
				if sm.next_pass is ShaderMaterial:
					(sm.next_pass as ShaderMaterial).set_shader_parameter("outline_color", eff_out_col)

	# 4) Style-specific uniforms / overrides
	if req_style == Binder.ShaderStyle.RAW_PBR:
		key_light.visible = key_on
		key_light.shadow_enabled = key_on and cast_shadow
		key_light.light_energy = 1.6 * key_scale
		key_light.light_color = Color(final_key_col.x, final_key_col.y, final_key_col.z)
		env.ambient_light_energy = (0.5 * sky_scale) if sky_on else 0.0
		if mode_str == "lit":
			if tonemap_req == "linear":
				env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			elif tonemap_req == "agx":
				env.tonemap_mode = Environment.TONE_MAPPER_AGX
			elif tonemap_req == "aces":
				env.tonemap_mode = Environment.TONE_MAPPER_ACES
			else:
				env.tonemap_mode = Environment.TONE_MAPPER_AGX if agx_on else Environment.TONE_MAPPER_ACES
			env.tonemap_white = 1.0
		else:
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
		if diag_mode > 0:
			env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
			env.tonemap_white = 1.0
			env.tonemap_exposure = 1.0
		else:
			env.tonemap_exposure = 1.0 if mode_str == "albedo" else pow(2.0, exposure_ev)
		_apply_before_override(_model_root, mode_str)
	elif is_instance_valid(_binder):
		_binder.outline_enabled = outline_on
		_binder.outline_scale = outline_scale
		_binder.shadow_receive_weight = eff_shadow_w
		if ft_preset_q >= 0:
			_apply_ft_preset(clampi(ft_preset_q, 0, 3))
		if q.has("ft_skin"): _ft_skin_fix = str(q["ft_skin"]) != "0"
		if q.has("ft_nmode"): _ft_normal_mode = clampi(int(q["ft_nmode"]), 0, 5)
		if q.has("ft_nblend"): _ft_normal_blend = clampf(float(q["ft_nblend"]), 0.0, 1.0)
		if q.has("ft_back"): _ft_pivot_back = clampf(float(q["ft_back"]), 0.0, 1.0)
		if q.has("ft_pitch"): _ft_pitch_flatten = clampf(float(q["ft_pitch"]), 0.0, 1.0)
		if q.has("ft_smooth"): _ft_smoothstep = str(q["ft_smooth"]) != "0"
		if q.has("ft_soft"): _ft_ramp_softness = clampf(float(q["ft_soft"]), 0.02, 0.35)
		if q.has("ft_mouth"): _ft_mouth_lift = clampf(float(q["ft_mouth"]), 0.0, 0.5)
		if q.has("ft_sss"): _ft_sss_strength = clampf(float(q["ft_sss"]), 0.0, 0.6)
		if q.has("ft_fshw"): _ft_face_shadow_w = clampf(float(q["ft_fshw"]), 0.0, 1.0)
		if q.has("ft_omask"): _ft_mouth_outline_mask = str(q["ft_omask"]) != "0"
		_push_face_toon_to_binder()
		_binder.apply_cartoon_guide_params({
			"outline_proxy_mode": out_proxy,
			"outline_screen_space": out_ss,
			"outline_width_px": out_px,
			"outline_far_scale": out_far_scale,
			"outline_face_scale": out_face_scale,
			"outline_far_color_blend": out_far_col,
			"outline_color": eff_out_col,
			"face_weight_enabled": ft_fweight,
			"face_weight_falloff": ft_fw_falloff,
			"uv_check_enabled": uv_check,
			"uv_check_scale": uv_scale,
			"uv_check_blend": uv_blend,
			"df_ink_enabled": df_ink,
			"df_ink_near": df_near,
			"df_ink_far": df_far,
			"df_ink_strength": df_str,
			"df_ink_color": df_col,
			"ao_enabled": ao_on,
			"ao_strength": ao_str,
			"ao_pre_ramp": ao_pre,
			"cel_tones": cel_tones,
			"cel_mid_pos": cel_mid,
			"cel_deep_dark": cel_deep,
			"shadow_lift": sh_lift,
			"highlight_guard": hi_guard,
			"halftone_mode": ht_mode,
			"halftone_pitch_px": ht_pitch,
			"halftone_strength": ht_str,
			"halftone_lo": ht_lo,
			"halftone_hi": ht_hi,
			"hair_gloss_enabled": hair_gloss,
			"hair_gloss_mode": hg_mode,
			"hair_gloss_strength": hg_str,
			"hair_gloss_shift": hg_shift,
			"hair_gloss_exp": hg_exp,
			"hair_gloss_toon_step": hg_step,
			"fx_glow_enabled": fx_glow,
			"fx_glow_mode": fx_mode,
			"fx_glow_strength": fx_str,
			"fx_glow_thresh": fx_thresh,
			"diag_mode": diag_mode,
		})

	# Configure Part-ID Overlap Buffer + 33^3 Inverse LUT post-pass
	if is_instance_valid(_toon_pipeline):
		var lut_tex: Texture3D = null
		if inv_lut_on and mode_str != "albedo" and diag_mode == 0:
			if env.tonemap_mode == Environment.TONE_MAPPER_ACES:
				lut_tex = InverseLut.get_aces_lut()
			elif env.tonemap_mode == Environment.TONE_MAPPER_AGX:
				lut_tex = InverseLut.get_agx_lut(env.tonemap_agx_contrast, env.tonemap_agx_white)
		_toon_pipeline.configure({
			"overlap_enabled": ovl_on and diag_mode == 0 and req_style != Binder.ShaderStyle.RAW_PBR and mode_str != "albedo" and mode_str != "lighting",
			"overlap_radius_px": ovl_rad,
			"overlap_threshold": ovl_thr,
			"overlap_strength": ovl_str,
			"overlap_color": ovl_col_srgb,
			"inv_lut_enabled": inv_lut_on and diag_mode == 0 and lut_tex != null,
			"inv_lut_strength": inv_lut_str,
			"inv_lut_tex": lut_tex,
			"debug_regions": diag_mode == 1,
		})

	# 5) Camera & lens scale & render
	_current_view = view_name
	var shot: Dictionary = shots[view_name]
	_apply_camera_shot(shot)
	if absf(cam_yaw_deg) > 0.01:
		var cp_arr: Array = shot.get("cam_pos", [0.0, 0.8, 3.0])
		var ct_arr: Array = shot.get("cam_target", [0.0, 0.8, 0.0])
		var cpos := Vector3(float(cp_arr[0]), float(cp_arr[1]), float(cp_arr[2]))
		var ctgt := Vector3(float(ct_arr[0]), float(ct_arr[1]), float(ct_arr[2]))
		var p_pos := Vector3(_pelvis_pivot_godot.x, cpos.y, _pelvis_pivot_godot.z)
		var p_tgt := Vector3(_pelvis_pivot_godot.x, ctgt.y, _pelvis_pivot_godot.z)
		var rad := deg_to_rad(cam_yaw_deg)
		var orbit_pos := p_pos + (cpos - p_pos).rotated(Vector3.UP, rad)
		var orbit_tgt := p_tgt + (ctgt - p_tgt).rotated(Vector3.UP, rad)
		_camera.look_at_from_position(orbit_pos, orbit_tgt, Vector3.UP)
	if absf(cam_lens_scale - 1.0) > 0.0001:
		var sw := float(shot.get("width", 900))
		var sh := float(shot.get("height", 900))
		var sensor_v := 36.0 if sh >= sw else 36.0 * (sh / maxf(sw, 1.0))
		var eff_lens := maxf(float(shot.get("lens_mm", 50.0)) * cam_lens_scale, 0.1)
		_camera.fov = rad_to_deg(2.0 * atan(sensor_v / (2.0 * eff_lens)))
	if is_instance_valid(_toon_pipeline):
		_toon_pipeline.sync_camera(_camera, _sub_vp.size)
	await _settle_frames(3 if (is_instance_valid(_toon_pipeline) and _toon_pipeline.is_active()) else 2)

	var img := _sub_vp.get_texture().get_image()
	var enc := img.save_png_to_buffer() if fmt == "png" else img.save_webp_to_buffer(true, webp_q)
	var mime := "image/png" if fmt == "png" else "image/webp"
	var render_ms := Time.get_ticks_msec() - t0
	_live_render_count += 1

	await _send_http(peer, 200, "OK", mime, enc, {
		"X-Render-Ms": str(render_ms),
		"X-Godot-Slug": slug,
	})
	_http_busy = false


func _unhandled_input(event: InputEvent) -> void:
	if _is_capture or _is_live_server or not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	match ke.keycode:
		KEY_1:
			_current_debug_view = Studio.VIEW_MODE_ALBEDO
			if is_instance_valid(_debug_opt): _debug_opt.select(_current_debug_view)
			_apply_rig_toggles()
		KEY_2:
			_current_debug_view = Studio.VIEW_MODE_LIGHTING
			if is_instance_valid(_debug_opt): _debug_opt.select(_current_debug_view)
			_apply_rig_toggles()
		KEY_3:
			_current_debug_view = Studio.VIEW_MODE_DETAIL
			if is_instance_valid(_debug_opt): _debug_opt.select(_current_debug_view)
			_apply_rig_toggles()
		KEY_4:
			_current_debug_view = Studio.VIEW_MODE_LIT
			if is_instance_valid(_debug_opt): _debug_opt.select(_current_debug_view)
			_apply_rig_toggles()
		KEY_K:
			_key_enabled = not _key_enabled
			if is_instance_valid(_key_chk): _key_chk.button_pressed = _key_enabled
			_apply_rig_toggles()
		KEY_S:
			_sky_enabled = not _sky_enabled
			if is_instance_valid(_sky_chk): _sky_chk.button_pressed = _sky_enabled
			_apply_rig_toggles()
		KEY_P:
			_agx_enabled = not _agx_enabled
			if is_instance_valid(_agx_chk): _agx_chk.button_pressed = _agx_enabled
			_apply_rig_toggles()
		KEY_F:
			var next_p: int = Binder.FaceToonPreset.OFF_PARITY if _ft_preset != Binder.FaceToonPreset.OFF_PARITY else Binder.FaceToonPreset.ANIME_SOFT_ELLIPSOID
			_apply_ft_preset(next_p)


func _build_ui() -> void:
	var cl := CanvasLayer.new()
	add_child(cl)
	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.09, 0.12)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	cl.add_child(bg)

	var hbox := HBoxContainer.new()
	hbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	cl.add_child(hbox)

	_tex_rect = TextureRect.new()
	_tex_rect.texture = _sub_vp.get_texture()
	_tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_tex_rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tex_rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hbox.add_child(_tex_rect)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(316, 0)
	hbox.add_child(panel)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_child(scroll)

	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 8)
	scroll.add_child(vb)

	var title := Label.new()
	title.text = "Godot-Material-MMD Studio"
	vb.add_child(title)

	_char_opt = OptionButton.new()
	_char_opt.item_selected.connect(func(i: int): _load_character(i))
	vb.add_child(_char_opt)

	var cam_row := HBoxContainer.new()
	for vname in ["front", "face", "back"]:
		var btn := Button.new()
		btn.text = vname.capitalize()
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var vn: String = vname
		btn.pressed.connect(func():
			_current_view = vn
			if _current_idx < _characters.size():
				var s: Dictionary = _characters[_current_idx].get("shots", {})
				if s.has(vn):
					_apply_camera_shot(s[vn])
		)
		cam_row.add_child(btn)
	vb.add_child(cam_row)

	_style_opt = OptionButton.new()
	for lbl in ["Blender Toon Parity", "Raw Godot PBR (Pass 1)", "FortLab 4-Tone Anime", "FortLab MToon"]:
		_style_opt.add_item(lbl)
	_style_opt.item_selected.connect(func(i: int):
		_current_style = i
		if _current_idx < _characters.size():
			_bind_current_character(_characters[_current_idx], _current_style, 1.0, _outline_slider.value)
	)
	vb.add_child(_style_opt)

	_preset_opt = OptionButton.new()
	for lbl in Studio.PRESET_LABELS:
		_preset_opt.add_item(lbl)
	_preset_opt.item_selected.connect(func(i: int):
		_current_preset = i
		Studio.apply_preset(_rig, _current_preset)
		_apply_rig_toggles()
	)
	vb.add_child(_preset_opt)

	_debug_opt = OptionButton.new()
	for lbl in Studio.VIEW_MODE_LABELS:
		_debug_opt.add_item(lbl)
	_debug_opt.item_selected.connect(func(i: int):
		_current_debug_view = i
		_apply_rig_toggles()
	)
	vb.add_child(_debug_opt)

	var light_row := HBoxContainer.new()
	_key_chk = CheckBox.new()
	_key_chk.text = "KeyLight (K)"
	_key_chk.button_pressed = true
	_key_chk.toggled.connect(func(on: bool):
		_key_enabled = on
		_apply_rig_toggles()
	)
	light_row.add_child(_key_chk)

	_sky_chk = CheckBox.new()
	_sky_chk.text = "SkyLight (S)"
	_sky_chk.button_pressed = true
	_sky_chk.toggled.connect(func(on: bool):
		_sky_enabled = on
		_apply_rig_toggles()
	)
	light_row.add_child(_sky_chk)
	vb.add_child(light_row)

	_agx_chk = CheckBox.new()
	_agx_chk.text = "AgX Tonemap (P)"
	_agx_chk.button_pressed = false
	_agx_chk.toggled.connect(func(on: bool):
		_agx_enabled = on
		_apply_rig_toggles()
	)
	vb.add_child(_agx_chk)

	_outline_chk = CheckBox.new()
	_outline_chk.text = "Inverted-Hull Outline"
	_outline_chk.button_pressed = true
	_outline_chk.toggled.connect(func(on: bool):
		if is_instance_valid(_binder):
			_binder.outline_enabled = on
	)
	vb.add_child(_outline_chk)

	_outline_slider = HSlider.new()
	_outline_slider.min_value = 0.0
	_outline_slider.max_value = 2.5
	_outline_slider.step = 0.05
	_outline_slider.value = 1.0
	_outline_slider.value_changed.connect(func(v: float):
		if is_instance_valid(_binder):
			_binder.outline_scale = v
	)
	vb.add_child(_outline_slider)

	var sep := HSeparator.new()
	vb.add_child(sep)
	var ft_hdr := Label.new()
	ft_hdr.text = "Face Toon (Runtime) [F]"
	vb.add_child(ft_hdr)

	_ft_preset_opt = OptionButton.new()
	for lbl in ["OFF (Blender Parity)", "Anime Soft Ellipsoid", "Anime Cylindrical Clean", "Anime Spherical SSS"]:
		_ft_preset_opt.add_item(lbl)
	_ft_preset_opt.item_selected.connect(func(i: int):
		if _ft_syncing_ui: return
		_apply_ft_preset(i)
	)
	vb.add_child(_ft_preset_opt)

	_ft_skin_chk = CheckBox.new()
	_ft_skin_chk.text = "Skin Tint Fix (颜)"
	_ft_skin_chk.toggled.connect(func(on: bool):
		if _ft_syncing_ui: return
		_ft_skin_fix = on
		_push_face_toon_to_binder()
	)
	vb.add_child(_ft_skin_chk)

	_ft_normal_opt = OptionButton.new()
	for lbl in ["Normal: Mesh Raw", "Normal: Ellipsoid Pivot", "Normal: Spherical Pivot", "Normal: Cylindrical Yaw", "Normal: Head Forward +Z", "Normal: FaceRegions 10-Zone"]:
		_ft_normal_opt.add_item(lbl)
	_ft_normal_opt.item_selected.connect(func(i: int):
		if _ft_syncing_ui: return
		_ft_normal_mode = i
		_push_face_toon_to_binder()
	)
	vb.add_child(_ft_normal_opt)

	var nb_lbl := Label.new()
	nb_lbl.text = "Normal Blend"
	vb.add_child(nb_lbl)
	_ft_blend_slider = HSlider.new()
	_ft_blend_slider.min_value = 0.0; _ft_blend_slider.max_value = 1.0; _ft_blend_slider.step = 0.02
	_ft_blend_slider.value_changed.connect(func(v: float):
		if _ft_syncing_ui: return
		_ft_normal_blend = v
		_push_face_toon_to_binder()
	)
	vb.add_child(_ft_blend_slider)

	var pf_lbl := Label.new()
	pf_lbl.text = "Light Pitch Flatten"
	vb.add_child(pf_lbl)
	_ft_pitch_slider = HSlider.new()
	_ft_pitch_slider.min_value = 0.0; _ft_pitch_slider.max_value = 1.0; _ft_pitch_slider.step = 0.02
	_ft_pitch_slider.value_changed.connect(func(v: float):
		if _ft_syncing_ui: return
		_ft_pitch_flatten = v
		_push_face_toon_to_binder()
	)
	vb.add_child(_ft_pitch_slider)

	_ft_smooth_chk = CheckBox.new()
	_ft_smooth_chk.text = "Face Smoothstep + fwidth AA"
	_ft_smooth_chk.toggled.connect(func(on: bool):
		if _ft_syncing_ui: return
		_ft_smoothstep = on
		_push_face_toon_to_binder()
	)
	vb.add_child(_ft_smooth_chk)

	var ml_lbl := Label.new()
	ml_lbl.text = "Mouth / Philtrum Lift"
	vb.add_child(ml_lbl)
	_ft_mouth_slider = HSlider.new()
	_ft_mouth_slider.min_value = 0.0; _ft_mouth_slider.max_value = 0.4; _ft_mouth_slider.step = 0.01
	_ft_mouth_slider.value_changed.connect(func(v: float):
		if _ft_syncing_ui: return
		_ft_mouth_lift = v
		_push_face_toon_to_binder()
	)
	vb.add_child(_ft_mouth_slider)

	var sss_lbl := Label.new()
	sss_lbl.text = "SSS Terminator Band"
	vb.add_child(sss_lbl)
	_ft_sss_slider = HSlider.new()
	_ft_sss_slider.min_value = 0.0; _ft_sss_slider.max_value = 0.5; _ft_sss_slider.step = 0.01
	_ft_sss_slider.value_changed.connect(func(v: float):
		if _ft_syncing_ui: return
		_ft_sss_strength = v
		_push_face_toon_to_binder()
	)
	vb.add_child(_ft_sss_slider)

	_ft_outline_mask_chk = CheckBox.new()
	_ft_outline_mask_chk.text = "Mouth Outline Suppress"
	_ft_outline_mask_chk.toggled.connect(func(on: bool):
		if _ft_syncing_ui: return
		_ft_mouth_outline_mask = on
		_push_face_toon_to_binder()
	)
	vb.add_child(_ft_outline_mask_chk)

	_status_lbl = Label.new()
	_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(_status_lbl)


func _populate_char_dropdown() -> void:
	_char_opt.clear()
	for c in _characters:
		_char_opt.add_item(str(c.get("display_name", c.get("slug", "?"))))
