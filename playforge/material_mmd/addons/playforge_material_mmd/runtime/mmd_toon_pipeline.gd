class_name MmdToonPipeline
extends CanvasLayer
## Dedicated Part-ID SubViewport + fullscreen composite post-pass
## for 1-sided overlap internal lines (Ch.01/05/13A) and 33^3 Inverse LUT (Ch.10/13C).

const MASK_LAYER := 1 << 19
const SHADER_REGIONS := preload("../shaders/mmd_toon_regions.gdshader")
const SHADER_COMPOSITE := preload("../shaders/mmd_toon_composite.gdshader")

var _source_cam: Camera3D = null
var _buffer: SubViewport = null
var _eye: Camera3D = null
var _screen: ColorRect = null
var _composite := ShaderMaterial.new()
var _proxies: Array[MeshInstance3D] = []
var _active := false


func setup(host_viewport: Viewport, source_camera: Camera3D) -> void:
	layer = 1
	process_priority = 90
	_source_cam = source_camera
	if _source_cam != null:
		_source_cam.cull_mask &= ~MASK_LAYER

	_buffer = SubViewport.new()
	_buffer.name = "ToonRegionsViewport"
	_buffer.own_world_3d = false
	if host_viewport != null:
		_buffer.world_3d = host_viewport.find_world_3d()
	_buffer.msaa_3d = Viewport.MSAA_DISABLED
	_buffer.use_hdr_2d = false
	_buffer.disable_3d = false
	_buffer.transparent_bg = false
	_buffer.positional_shadow_atlas_size = 0
	_buffer.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if host_viewport is SubViewport:
		var sv_sz := (host_viewport as SubViewport).size
		_buffer.size = Vector2i(maxi(2, sv_sz.x), maxi(2, sv_sz.y))
	elif host_viewport != null:
		var vr_sz := Vector2i(host_viewport.get_visible_rect().size)
		_buffer.size = Vector2i(maxi(2, vr_sz.x), maxi(2, vr_sz.y))
	add_child(_buffer)

	_eye = Camera3D.new()
	_eye.name = "ToonRegionsCamera"
	_eye.environment = Environment.new()
	_eye.environment.background_mode = Environment.BG_COLOR
	_eye.environment.background_color = Color.BLACK
	_eye.environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_eye.cull_mask = MASK_LAYER
	_buffer.add_child(_eye)
	_eye.make_current()

	_screen = ColorRect.new()
	_screen.name = "ToonCompositeRect"
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_composite = ShaderMaterial.new()
	_composite.shader = SHADER_COMPOSITE
	_composite.set_shader_parameter("regions", _buffer.get_texture())
	_screen.material = _composite
	add_child(_screen)

	visible = false
	set_process(false)


func clear_proxies() -> void:
	for proxy in _proxies:
		if is_instance_valid(proxy):
			proxy.visible = false
			if proxy.get_parent() != null:
				proxy.get_parent().remove_child(proxy)
			proxy.queue_free()
	_proxies.clear()


func bind_proxies(proxy_specs: Array) -> void:
	clear_proxies()
	for spec_v in proxy_specs:
		if not (spec_v is Dictionary):
			continue
		var spec: Dictionary = spec_v
		var orig: MeshInstance3D = spec.get("instance")
		var baked: Mesh = spec.get("baked_mesh")
		var surfaces: Array = spec.get("surfaces", [])
		if not is_instance_valid(orig) or baked == null or orig.get_parent() == null:
			continue
		var proxy := MeshInstance3D.new()
		proxy.name = orig.name + "_RegionProxy"
		proxy.mesh = baked
		proxy.layers = MASK_LAYER
		proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		proxy.transform = orig.transform
		if orig.skin != null:
			proxy.skin = orig.skin
		if not str(orig.skeleton).is_empty():
			var sk_node := orig.get_node_or_null(orig.skeleton)
			if sk_node != null:
				proxy.skeleton = orig.skeleton
		orig.get_parent().add_child(proxy)
		for si in baked.get_surface_count():
			var sinfo: Dictionary = surfaces[si] if si < surfaces.size() else {}
			var rm := ShaderMaterial.new()
			rm.shader = SHADER_REGIONS
			var is_soft_alpha := bool(sinfo.get("is_soft_alpha", false))
			var is_cutout := bool(sinfo.get("is_cutout", false))
			rm.set_shader_parameter("skip_surface", is_soft_alpha)
			rm.set_shader_parameter("occluder", false)
			rm.set_shader_parameter("use_alpha_scissor", is_cutout)
			if is_cutout:
				rm.set_shader_parameter("alpha_scissor", float(sinfo.get("alpha_scissor", 0.5)))
				var clip_tex: Texture2D = sinfo.get("clip_tex")
				var albedo_tex: Texture2D = sinfo.get("albedo_tex")
				rm.set_shader_parameter("use_clip_tex", clip_tex != null)
				if clip_tex != null:
					rm.set_shader_parameter("clip_tex", clip_tex)
				if albedo_tex != null:
					rm.set_shader_parameter("albedo_tex", albedo_tex)
			proxy.set_surface_override_material(si, rm)
		proxy.visible = _active
		_proxies.append(proxy)


func configure(cfg: Dictionary) -> void:
	var ovl_on := bool(cfg.get("overlap_enabled", false))
	var inv_on := bool(cfg.get("inv_lut_enabled", false))
	var inv_tex: Texture3D = cfg.get("inv_lut_tex", null)
	var dbg_reg := bool(cfg.get("debug_regions", false))
	var eff_inv := inv_on and inv_tex != null

	_composite.set_shader_parameter("draw_lines", ovl_on)
	_composite.set_shader_parameter("radius_px", clampf(float(cfg.get("overlap_radius_px", 1.5)), 1.0, 4.0))
	_composite.set_shader_parameter("threshold", clampf(float(cfg.get("overlap_threshold", 0.10)), 0.02, 0.5))
	_composite.set_shader_parameter("line_strength", clampf(float(cfg.get("overlap_strength", 0.88)), 0.0, 1.0))
	var ink_col: Vector3 = cfg.get("overlap_color", Vector3(0.06, 0.04, 0.10))
	_composite.set_shader_parameter("ink_color", ink_col)
	_composite.set_shader_parameter("undo_tonemap", eff_inv)
	_composite.set_shader_parameter("inv_lut_strength", clampf(float(cfg.get("inv_lut_strength", 1.0)), 0.0, 1.0))
	if inv_tex != null:
		_composite.set_shader_parameter("inverse_cube", inv_tex)
	_composite.set_shader_parameter("debug_regions", dbg_reg)

	_active = ovl_on or eff_inv or dbg_reg
	visible = _active
	for proxy in _proxies:
		if is_instance_valid(proxy):
			proxy.visible = _active
	if _buffer != null:
		_buffer.render_target_update_mode = SubViewport.UPDATE_ALWAYS if _active else SubViewport.UPDATE_DISABLED
	set_process(_active)
	if _active and _source_cam != null and _buffer != null:
		sync_camera(_source_cam, _buffer.size)


func sync_camera(source_camera: Camera3D, vp_size: Vector2i) -> void:
	if _buffer == null or _eye == null or source_camera == null:
		return
	var safe_sz := Vector2i(maxi(2, vp_size.x), maxi(2, vp_size.y))
	if _buffer.size != safe_sz:
		_buffer.size = safe_sz
	if source_camera.is_inside_tree() and _eye.is_inside_tree():
		_eye.global_transform = source_camera.global_transform
	else:
		_eye.transform = source_camera.transform
	_eye.keep_aspect = source_camera.keep_aspect
	_eye.set_perspective(source_camera.fov, source_camera.near, source_camera.far)
	_eye.h_offset = source_camera.h_offset
	_eye.v_offset = source_camera.v_offset


func is_active() -> bool:
	return _active


func _process(_delta: float) -> void:
	if not _active or _source_cam == null or _buffer == null:
		return
	var host := get_viewport()
	if host is SubViewport:
		sync_camera(_source_cam, (host as SubViewport).size)
	elif host != null:
		sync_camera(_source_cam, Vector2i(host.get_visible_rect().size))
