@tool
class_name YebisCompositorEffect
extends CompositorEffect

## Zone A (100% Pure Addon) YEBIS optical post-processing CompositorEffect.
## Automatically scales between Desktop Forward+ (Compute) and Forward Mobile (Raster-safe Fragment Composite).

const SHADER_DIR := "res://addons/playforge_material_yebis/shaders/"

@export var profile: YebisProfile = YebisProfile.create_preset_cinematic():
	set(value):
		profile = value
		_update_motion_vector_flag()

var _pool: YebisResourcePool = YebisResourcePool.new()
var _lut_baker: YebisColorLutBaker = YebisColorLutBaker.new()
var _last_graph: YebisPassGraph = null
var _cached_graph_key: int = -1
var _last_tier: int = YebisProfile.QualityTier.DESKTOP_HIGH
var _last_schedule_names: PackedStringArray = PackedStringArray()

var _rd_initialized: bool = false
var _rd: RenderingDevice = null
var _sampler_linear: RID
var _sampler_nearest: RID
var _dummy_white_tex: RID
var _lut_rd_tex: RID
var _dirt_rd_tex: RID
var _dirt_tex_cache_id: int = 0
var _lut_rd_dirty: bool = true

var _hist_ssbo: RID
var _exp_ssbo: RID
var _frame_mats_ubo: RID
var _composite_ubo: RID

var _shaders: Dictionary = {}
var _compute_pipelines: Dictionary = {}
var _fb_cache: Dictionary = {}
var _final_pipelines: Dictionary = {}

var _last_frame_usec: int = 0
var _elapsed_time: float = 0.0
var _force_disable_velocity_for_test: bool = false


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_color = true
	access_resolved_depth = true
	_update_motion_vector_flag()


func _update_motion_vector_flag() -> void:
	if profile != null:
		profile.ensure_subresources()
		needs_motion_vectors = profile.enabled and profile.motion_lens.motion_blur_enabled
	else:
		needs_motion_vectors = false


func notify_camera_cut() -> void:
	_pool.notify_camera_cut()


func get_last_tier() -> int:
	return _last_tier


func get_last_schedule_names() -> PackedStringArray:
	return _last_schedule_names


func get_lut_baker() -> YebisColorLutBaker:
	return _lut_baker


func cleanup() -> void:
	_cleanup_rd_resources()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if _rd_initialized and _rd != null:
			_cleanup_rd_resources()


func _cleanup_rd_resources() -> void:
	if _rd == null:
		return
	for p in _compute_pipelines.values():
		if _rd.compute_pipeline_is_valid(p):
			_rd.free_rid(p)
	_compute_pipelines.clear()
	for p in _final_pipelines.values():
		if _rd.render_pipeline_is_valid(p):
			_rd.free_rid(p)
	_final_pipelines.clear()
	for fb in _fb_cache.values():
		if _rd.framebuffer_is_valid(fb):
			_rd.free_rid(fb)
	_fb_cache.clear()
	for s in _shaders.values():
		if s.is_valid():
			_rd.free_rid(s)
	_shaders.clear()
	for rid in [_sampler_linear, _sampler_nearest, _dummy_white_tex, _lut_rd_tex, _dirt_rd_tex, _hist_ssbo, _exp_ssbo, _frame_mats_ubo, _composite_ubo]:
		if rid.is_valid():
			_rd.free_rid(rid)
	_sampler_linear = RID()
	_sampler_nearest = RID()
	_dummy_white_tex = RID()
	_lut_rd_tex = RID()
	_dirt_rd_tex = RID()
	_hist_ssbo = RID()
	_exp_ssbo = RID()
	_frame_mats_ubo = RID()
	_composite_ubo = RID()
	_rd_initialized = false


func _ensure_rd_resources() -> bool:
	if _rd_initialized:
		return true
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return false

	var ss_lin := RDSamplerState.new()
	ss_lin.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss_lin.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss_lin.mip_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	ss_lin.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	ss_lin.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	ss_lin.repeat_w = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler_linear = _rd.sampler_create(ss_lin)

	var ss_near := RDSamplerState.new()
	ss_near.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	ss_near.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	ss_near.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	ss_near.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_sampler_nearest = _rd.sampler_create(ss_near)

	var tf_white := RDTextureFormat.new()
	tf_white.width = 2
	tf_white.height = 2
	tf_white.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	tf_white.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var white_bytes := PackedByteArray()
	white_bytes.resize(16)
	white_bytes.fill(255)
	_dummy_white_tex = _rd.texture_create(tf_white, RDTextureView.new(), [white_bytes])

	var tf_lut := RDTextureFormat.new()
	tf_lut.width = YebisColorLutBaker.LUT_SIZE * YebisColorLutBaker.LUT_SIZE
	tf_lut.height = YebisColorLutBaker.LUT_SIZE
	tf_lut.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	tf_lut.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	var lut_init := PackedByteArray()
	lut_init.resize(tf_lut.width * tf_lut.height * 4)
	_lut_rd_tex = _rd.texture_create(tf_lut, RDTextureView.new(), [lut_init])

	var hist_zero := PackedByteArray()
	hist_zero.resize(64 * 4)
	hist_zero.fill(0)
	_hist_ssbo = _rd.storage_buffer_create(256, hist_zero)

	var exp_init := PackedFloat32Array([1.0, 0.0, 1.0, 0.0]).to_byte_array()
	_exp_ssbo = _rd.storage_buffer_create(16, exp_init)

	var mats_zero := PackedFloat32Array()
	mats_zero.resize(32)
	_frame_mats_ubo = _rd.uniform_buffer_create(128, mats_zero.to_byte_array())

	var comp_zero := PackedFloat32Array()
	comp_zero.resize(32)
	_composite_ubo = _rd.uniform_buffer_create(128, comp_zero.to_byte_array())

	var comp_files := {
		"copy": "yebis_copy_color.comp.glsl",
		"motion_blur": "yebis_motion_blur.comp.glsl",
		"bokeh_coc": "yebis_bokeh_coc.comp.glsl",
		"bokeh_gather": "yebis_bokeh_gather.comp.glsl",
		"histogram": "yebis_histogram.comp.glsl",
		"exposure_adapt": "yebis_exposure_adapt.comp.glsl",
		"glare_prefilter": "yebis_glare_prefilter.comp.glsl",
		"glare_kawase": "yebis_glare_kawase.comp.glsl",
		"glare_streak": "yebis_glare_streak.comp.glsl",
		"glare_ghost": "yebis_glare_ghost.comp.glsl",
	}
	for k in comp_files.keys():
		var sh := _compile_compute_shader(SHADER_DIR + String(comp_files[k]))
		if not sh.is_valid():
			_cleanup_rd_resources()
			return false
		_shaders[k] = sh
		_compute_pipelines[k] = _rd.compute_pipeline_create(sh)

	var final_sh := _compile_raster_shader(
		SHADER_DIR + "yebis_final_composite.vert.glsl",
		SHADER_DIR + "yebis_final_composite.frag.glsl"
	)
	if not final_sh.is_valid():
		_cleanup_rd_resources()
		return false
	_shaders["final"] = final_sh

	_rd_initialized = true
	return true


func _compile_compute_shader(path: String) -> RID:
	var src := RDShaderSource.new()
	src.source_compute = FileAccess.get_file_as_string(path)
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_compute != "":
		push_error("YEBIS compute shader compile error (%s): %s" % [path, spirv.compile_error_compute])
		return RID()
	return _rd.shader_create_from_spirv(spirv)


func _compile_raster_shader(vert_path: String, frag_path: String) -> RID:
	var src := RDShaderSource.new()
	src.source_vertex = FileAccess.get_file_as_string(vert_path)
	src.source_fragment = FileAccess.get_file_as_string(frag_path)
	var spirv := _rd.shader_compile_spirv_from_source(src)
	if spirv.compile_error_vertex != "" or spirv.compile_error_fragment != "":
		push_error("YEBIS raster shader compile error (%s / %s): V=%s F=%s" % [
			vert_path, frag_path, spirv.compile_error_vertex, spirv.compile_error_fragment
		])
		return RID()
	return _rd.shader_create_from_spirv(spirv)


func _sync_lut_and_dirt(grading: YebisGradingSettings, glare: YebisGlareSettings) -> void:
	if _lut_baker.ensure_baked(grading, false) or _lut_rd_dirty:
		var img := _lut_baker.get_strip_image()
		if img != null:
			_rd.texture_update(_lut_rd_tex, 0, img.get_data())
			_lut_rd_dirty = false

	if glare != null and glare.lens_dirt_texture != null:
		var tid := glare.lens_dirt_texture.get_instance_id()
		if tid != _dirt_tex_cache_id:
			var img := glare.lens_dirt_texture.get_image()
			if img != null:
				img = img.duplicate()
				if img.get_format() != Image.FORMAT_RGBA8:
					img.convert(Image.FORMAT_RGBA8)
				if _dirt_rd_tex.is_valid():
					_rd.free_rid(_dirt_rd_tex)
				var tf := RDTextureFormat.new()
				tf.width = img.get_width()
				tf.height = img.get_height()
				tf.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
				tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
				_dirt_rd_tex = _rd.texture_create(tf, RDTextureView.new(), [img.get_data()])
				_dirt_tex_cache_id = tid


func _render_callback(p_effect_callback_type: int, p_render_data: RenderData) -> void:
	if p_effect_callback_type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT:
		return
	if profile == null or not profile.enabled:
		return
	profile.ensure_subresources()

	if not _ensure_rd_resources():
		return

	var rb := p_render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene_data := p_render_data.get_render_scene_data()
	if rb == null or scene_data == null:
		return

	var size: Vector2i = rb.get_internal_size()
	if size.x < 8 or size.y < 8:
		return

	var now_us := Time.get_ticks_usec()
	var dt := 0.016
	if _last_frame_usec > 0:
		dt = clampf(float(now_us - _last_frame_usec) * 1e-6, 0.001, 0.1)
	_last_frame_usec = now_us
	_elapsed_time += dt

	var rendering_method := RenderingServer.get_current_rendering_method()
	var tier := profile.resolve_tier(rendering_method)
	_last_tier = tier
	var is_mobile := (tier == YebisProfile.QualityTier.MOBILE_BALANCED)

	_sync_lut_and_dirt(profile.grading, profile.glare)

	var need_motion := profile.motion_lens.motion_blur_enabled
	var need_dof := profile.dof.enabled
	var need_glare := profile.glare.enabled
	var need_local := profile.exposure.auto_exposure_enabled or profile.local_exposure.enabled
	var need_raw_copy := profile.split_compare_ratio > 0.001

	if not _pool.ensure_textures(rb, size, need_motion, need_dof, need_glare, need_local, need_raw_copy):
		return

	var graph_key := (1 if need_motion else 0) | ((1 if need_dof else 0) << 1) | ((1 if need_local else 0) << 2) | ((1 if need_glare else 0) << 3) | ((1 if is_mobile else 0) << 4)
	if graph_key != _cached_graph_key or _last_graph == null:
		_last_graph = YebisPassGraph.build_standard_graph(profile, is_mobile)
		if not _last_graph.compile():
			push_warning("YEBIS PassGraph validation error: %s" % ", ".join(_last_graph.get_last_errors()))
			return
		_last_schedule_names.clear()
		for sname in _last_graph.get_last_schedule():
			_last_schedule_names.append(String(sname))
		_cached_graph_key = graph_key

	var cam_tf := scene_data.get_cam_transform()
	var cam_proj := scene_data.get_cam_projection()
	var hist := _pool.evaluate_camera_history(cam_tf, cam_proj)
	var camera_cut: bool = hist["camera_cut"]
	var prev_proj: Projection = hist["prev_view_proj"]
	var prev_cam_tf: Transform3D = hist["prev_cam_transform"]

	# Build reprojection matrix: prev_proj * prev_view * inv_curr_view * inv_curr_proj
	var inv_proj := cam_proj.inverse()
	var reproj := prev_proj * Projection(prev_cam_tf.affine_inverse()) * Projection(cam_tf) * inv_proj
	var mats_bytes := _pack_two_mat4(inv_proj, reproj)
	_rd.buffer_update(_frame_mats_ubo, 0, mats_bytes.size(), mats_bytes)

	var view_count := rb.get_view_count()
	for view in range(view_count):
		var color_image := rb.get_color_layer(view)
		var depth_image := rb.get_depth_layer(view)
		var velocity_image := rb.get_velocity_layer(view)
		if not color_image.is_valid() or not depth_image.is_valid():
			continue

		var lum_mul := _detect_luminance_multiplier(color_image)
		var work_a := _pool.get_tex(rb, &"work_a")
		var raw_copy := _pool.get_tex(rb, &"raw_copy")
		var coc_tex := _pool.get_tex(rb, &"coc")
		var bokeh_half := _pool.get_tex(rb, &"bokeh_half")
		var local_luma_tex := _pool.get_tex(rb, &"local_luma")
		var glare_accum := _pool.get_tex(rb, &"glare_accum")

		var cl := _rd.compute_list_begin()

		# 1. Raw snapshot + Motion Blur or linear color copy into work_a
		if need_raw_copy and raw_copy.is_valid():
			_dispatch_copy(cl, color_image, raw_copy, size, 1.0)

		if need_motion:
			var has_vel := (not is_mobile) and (not _force_disable_velocity_for_test) and velocity_image.is_valid()
			var vel_bind := velocity_image if has_vel else depth_image
			var mb_samples := mini(profile.motion_lens.motion_blur_samples, 6) if is_mobile else profile.motion_lens.motion_blur_samples
			var mb_scale := profile.motion_lens.velocity_scale * (profile.motion_lens.shutter_angle / 180.0)
			_dispatch_motion_blur(
				cl, color_image, depth_image, vel_bind, work_a,
				size, mb_samples, 1 if has_vel else 0,
				mb_scale, profile.motion_lens.max_velocity, lum_mul
			)
		else:
			_dispatch_copy(cl, color_image, work_a, size, lum_mul)

		# 2a. CoC can compute in parallel while work_a finishes, then barrier before passes reading work_a
		if need_dof:
			_dispatch_bokeh_coc(cl, depth_image, coc_tex, size, profile.dof)

		_rd.compute_list_add_barrier(cl)

		# 2b / 3a / 4a: Bokeh Gather (half-res), Histogram AE, and Glare Prefilter can overlap reading work_a
		if need_dof:
			var half_size := Vector2i(maxi(size.x / 2, 2), maxi(size.y / 2, 2))
			var dof_samples := 12 if is_mobile else (36 if tier == YebisProfile.QualityTier.DESKTOP_ULTRA else 24)
			_dispatch_bokeh_gather(cl, work_a, coc_tex, bokeh_half, half_size, dof_samples, profile.dof)

		if need_local:
			var qtr_size := Vector2i(maxi(size.x / 4, 2), maxi(size.y / 4, 2))
			_dispatch_histogram(cl, work_a, local_luma_tex, qtr_size, profile.exposure)

		if need_glare:
			_dispatch_glare_prefilter(cl, rb, work_a, size, profile.glare)

		if need_local or need_glare:
			_rd.compute_list_add_barrier(cl)

		if need_local:
			_dispatch_exposure_adapt(cl, profile.exposure, dt, camera_cut)

		if need_glare:
			_dispatch_glare_rest(cl, rb, glare_accum, size, is_mobile, profile.glare)

		_rd.compute_list_end()

		# 5. Final Composite Raster Pass (Mobile & Desktop unified, zero storage writes to color_image)
		var fallback_tex := raw_copy if (need_raw_copy and raw_copy.is_valid()) else work_a
		var glare_bind := glare_accum if (need_glare and glare_accum.is_valid()) else _dummy_white_tex
		var luma_bind := local_luma_tex if (need_local and local_luma_tex.is_valid()) else _dummy_white_tex
		var bokeh_bind := bokeh_half if (need_dof and bokeh_half.is_valid()) else _dummy_white_tex
		var coc_bind := coc_tex if (need_dof and coc_tex.is_valid()) else _dummy_white_tex
		_dispatch_final_composite(
			color_image, fallback_tex, work_a, glare_bind, luma_bind, bokeh_bind, coc_bind,
			size, lum_mul
		)


func _detect_luminance_multiplier(color_tex: RID) -> float:
	var tf := _rd.texture_get_format(color_tex)
	match tf.format:
		RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, \
		RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT, \
		RenderingDevice.DATA_FORMAT_B10G11R11_UFLOAT_PACK32:
			return 1.0
		_:
			return 2.0


func _dispatch_copy(cl: int, src_tex: RID, dst_tex: RID, size: Vector2i, scale: float) -> void:
	var sh: RID = _shaders["copy"]
	var u0 := RDUniform.new()
	u0.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u0.binding = 0
	u0.add_id(_sampler_linear)
	u0.add_id(src_tex)
	var u1 := RDUniform.new()
	u1.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u1.binding = 1
	u1.add_id(dst_tex)
	var us := UniformSetCacheRD.get_cache(sh, 0, [u0, u1])

	var pc := PackedByteArray()
	pc.append_array(PackedInt32Array([size.x, size.y]).to_byte_array())
	pc.append_array(PackedFloat32Array([scale, 0.0]).to_byte_array())

	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["copy"])
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)


func _dispatch_motion_blur(cl: int, src_color: RID, src_depth: RID, src_vel: RID, dst: RID, size: Vector2i, samples: int, use_vel: int, vel_scale: float, max_vel: float, lum_mul: float) -> void:
	var sh: RID = _shaders["motion_blur"]
	var u0 := _sampler_uniform(0, src_color, _sampler_linear)
	var u1 := _sampler_uniform(1, src_depth, _sampler_nearest)
	var u2 := _sampler_uniform(2, src_vel, _sampler_nearest)
	var u3 := _image_uniform(3, dst)
	var u4 := RDUniform.new()
	u4.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u4.binding = 4
	u4.add_id(_frame_mats_ubo)
	var us := UniformSetCacheRD.get_cache(sh, 0, [u0, u1, u2, u3, u4])

	var pc := PackedByteArray()
	pc.append_array(PackedInt32Array([size.x, size.y, samples, use_vel]).to_byte_array())
	pc.append_array(PackedFloat32Array([vel_scale, max_vel, lum_mul, 0.0]).to_byte_array())

	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["motion_blur"])
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)


func _dispatch_bokeh_coc(cl: int, src_depth: RID, dst_coc: RID, size: Vector2i, dof: YebisDofSettings) -> void:
	var sh: RID = _shaders["bokeh_coc"]
	var u0 := _sampler_uniform(0, src_depth, _sampler_nearest)
	var u1 := _image_uniform(1, dst_coc)
	var u2 := RDUniform.new()
	u2.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u2.binding = 2
	u2.add_id(_frame_mats_ubo)
	var us := UniformSetCacheRD.get_cache(sh, 0, [u0, u1, u2])

	var pc := PackedByteArray()
	pc.append_array(PackedInt32Array([size.x, size.y]).to_byte_array())
	pc.append_array(PackedFloat32Array([
		dof.focus_distance, dof.focal_length_mm, dof.f_stop, dof.sensor_width_mm,
		dof.max_blur_radius, dof.near_blur_scale, dof.far_blur_scale,
		0.0, 0.0, 0.0
	]).to_byte_array())

	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["bokeh_coc"])
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)


func _dispatch_bokeh_gather(cl: int, src_color: RID, src_coc: RID, dst_color: RID, size: Vector2i, sample_count: int, dof: YebisDofSettings) -> void:
	var sh: RID = _shaders["bokeh_gather"]
	var u0 := _sampler_uniform(0, src_color, _sampler_linear)
	var u1 := _sampler_uniform(1, src_coc, _sampler_nearest)
	var u2 := _image_uniform(2, dst_color)
	var us := UniformSetCacheRD.get_cache(sh, 0, [u0, u1, u2])

	var pc := PackedByteArray()
	pc.append_array(PackedInt32Array([size.x, size.y, sample_count, dof.blade_count]).to_byte_array())
	pc.append_array(PackedFloat32Array([
		dof.blade_curvature,
		deg_to_rad(dof.blade_rotation_deg),
		dof.anamorphic_squeeze,
		dof.cats_eye_strength,
		dof.onion_ring_strength,
		dof.longitudinal_ca,
		dof.bokeh_highlight_boost,
		1.0
	]).to_byte_array())

	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["bokeh_gather"])
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)


func _dispatch_histogram(cl: int, src_color: RID, dst_local_luma: RID, qtr_size: Vector2i, exp_cfg: YebisExposureSettings) -> void:
	var sh: RID = _shaders["histogram"]
	var u0 := _sampler_uniform(0, src_color, _sampler_linear)
	var u1 := _image_uniform(1, dst_local_luma)
	var u2 := _ssbo_uniform(2, _hist_ssbo)
	var us := UniformSetCacheRD.get_cache(sh, 0, [u0, u1, u2])

	var pc := PackedByteArray()
	pc.append_array(PackedInt32Array([qtr_size.x, qtr_size.y]).to_byte_array())
	pc.append_array(PackedFloat32Array([
		exp_cfg.min_ev, exp_cfg.max_ev, exp_cfg.center_weight, 1.0, 0.0, 0.0
	]).to_byte_array())

	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["histogram"])
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, ceili(qtr_size.x / 16.0), ceili(qtr_size.y / 16.0), 1)


func _dispatch_exposure_adapt(cl: int, exp_cfg: YebisExposureSettings, dt: float, camera_cut: bool) -> void:
	var sh: RID = _shaders["exposure_adapt"]
	var u0 := _ssbo_uniform(0, _hist_ssbo)
	var u1 := _ssbo_uniform(1, _exp_ssbo)
	var us := UniformSetCacheRD.get_cache(sh, 0, [u0, u1])

	var pc := PackedByteArray()
	pc.append_array(PackedFloat32Array([
		exp_cfg.min_ev, exp_cfg.max_ev, exp_cfg.low_percentile, exp_cfg.high_percentile,
		exp_cfg.exposure_compensation_ev, exp_cfg.key_value, exp_cfg.speed_up, exp_cfg.speed_down,
		dt
	]).to_byte_array())
	pc.append_array(PackedInt32Array([
		1 if exp_cfg.auto_exposure_enabled else 0,
		1 if camera_cut else 0,
		0
	]).to_byte_array())

	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["exposure_adapt"])
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, 1, 1, 1)


func _dispatch_glare_prefilter(cl: int, rb: RenderSceneBuffersRD, src_color: RID, size: Vector2i, glare: YebisGlareSettings) -> void:
	var half := Vector2i(maxi(size.x / 2, 2), maxi(size.y / 2, 2))
	var mip1 := _pool.get_tex(rb, &"mip_1")
	var sh_pre: RID = _shaders["glare_prefilter"]
	var us_pre := UniformSetCacheRD.get_cache(sh_pre, 0, [
		_sampler_uniform(0, src_color, _sampler_linear),
		_image_uniform(1, mip1),
	])
	var pc_pre := PackedByteArray()
	pc_pre.append_array(PackedInt32Array([half.x, half.y]).to_byte_array())
	pc_pre.append_array(PackedFloat32Array([glare.threshold, glare.soft_knee, 1.0, 0.0, 0.0, 0.0]).to_byte_array())

	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["glare_prefilter"])
	_rd.compute_list_bind_uniform_set(cl, us_pre, 0)
	_rd.compute_list_set_push_constant(cl, pc_pre, pc_pre.size())
	_rd.compute_list_dispatch(cl, ceili(half.x / 8.0), ceili(half.y / 8.0), 1)


func _dispatch_glare_rest(cl: int, rb: RenderSceneBuffersRD, glare_accum: RID, size: Vector2i, is_mobile: bool, glare: YebisGlareSettings) -> void:
	var half := Vector2i(maxi(size.x / 2, 2), maxi(size.y / 2, 2))
	var qtr := Vector2i(maxi(size.x / 4, 2), maxi(size.y / 4, 2))
	var oct := Vector2i(maxi(size.x / 8, 2), maxi(size.y / 8, 2))
	var hex16 := Vector2i(maxi(size.x / 16, 2), maxi(size.y / 16, 2))

	var mip1 := _pool.get_tex(rb, &"mip_1")
	var mip2 := _pool.get_tex(rb, &"mip_2")
	var mip3 := _pool.get_tex(rb, &"mip_3")
	var mip4 := _pool.get_tex(rb, &"mip_4")
	var up1 := _pool.get_tex(rb, &"up_1")
	var up2 := _pool.get_tex(rb, &"up_2")
	var up3 := _pool.get_tex(rb, &"up_3")
	var streak_tex := _pool.get_tex(rb, &"glare_streak")
	var ghost_tex := _pool.get_tex(rb, &"glare_ghost")

	# 2. Dual Kawase Downsample mip1 -> mip2 -> mip3 -> mip4
	_dispatch_kawase(cl, mip1, mip2, mip1, qtr, 0, glare.bloom_radius, 1.0, 0.0)
	_rd.compute_list_add_barrier(cl)
	_dispatch_kawase(cl, mip2, mip3, mip2, oct, 0, glare.bloom_radius, 1.0, 0.0)
	# Streak reads mip2 so it can run alongside downsample mip3 & mip4
	var sh_st: RID = _shaders["glare_streak"]
	var us_st := UniformSetCacheRD.get_cache(sh_st, 0, [
		_sampler_uniform(0, mip2, _sampler_linear),
		_image_uniform(1, streak_tex),
	])
	var star_int := 0.0 if is_mobile else glare.star_intensity
	var pc_st := PackedByteArray()
	pc_st.append_array(PackedInt32Array([qtr.x, qtr.y, glare.star_rays]).to_byte_array())
	pc_st.append_array(PackedFloat32Array([
		deg_to_rad(glare.star_angle_deg), star_int, glare.star_length,
		glare.anamorphic_intensity, glare.anamorphic_stretch,
		glare.anamorphic_tint.r, glare.anamorphic_tint.g, glare.anamorphic_tint.b, 1.0
	]).to_byte_array())
	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["glare_streak"])
	_rd.compute_list_bind_uniform_set(cl, us_st, 0)
	_rd.compute_list_set_push_constant(cl, pc_st, pc_st.size())
	_rd.compute_list_dispatch(cl, ceili(qtr.x / 8.0), ceili(qtr.y / 8.0), 1)
	_rd.compute_list_add_barrier(cl)

	_dispatch_kawase(cl, mip3, mip4, mip3, hex16, 0, glare.bloom_radius, 1.0, 0.0)
	# Ghost reads mip2 & streak_tex (ready after barrier above)
	var sh_gh: RID = _shaders["glare_ghost"]
	var us_gh := UniformSetCacheRD.get_cache(sh_gh, 0, [
		_sampler_uniform(0, mip2, _sampler_linear),
		_sampler_uniform(1, streak_tex, _sampler_linear),
		_image_uniform(2, ghost_tex),
	])
	var g_cnt := mini(glare.ghost_count, 3) if is_mobile else glare.ghost_count
	var pc_gh := PackedByteArray()
	pc_gh.append_array(PackedInt32Array([qtr.x, qtr.y, g_cnt]).to_byte_array())
	pc_gh.append_array(PackedFloat32Array([
		glare.ghost_intensity, glare.ghost_dispersal, glare.halo_intensity,
		glare.halo_radius, glare.ghost_chromatic_shift
	]).to_byte_array())
	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["glare_ghost"])
	_rd.compute_list_bind_uniform_set(cl, us_gh, 0)
	_rd.compute_list_set_push_constant(cl, pc_gh, pc_gh.size())
	_rd.compute_list_dispatch(cl, ceili(qtr.x / 8.0), ceili(qtr.y / 8.0), 1)
	_rd.compute_list_add_barrier(cl)

	# 3. Upsample mip4 -> up3 -> up2 -> up1
	_dispatch_kawase(cl, mip4, up3, mip3, oct, 1, glare.bloom_radius, 0.50, 0.50)
	_rd.compute_list_add_barrier(cl)
	_dispatch_kawase(cl, up3, up2, mip2, qtr, 1, glare.bloom_radius, 0.50, 0.50)
	_rd.compute_list_add_barrier(cl)
	_dispatch_kawase(cl, up2, up1, mip1, half, 1, glare.bloom_radius, 0.50, 0.50)
	_rd.compute_list_add_barrier(cl)

	# 6. Combine Bloom (up1) + Streak/Ghost (ghost_tex) -> glare_accum (1/2)
	_dispatch_kawase(cl, up1, glare_accum, ghost_tex, half, 2, 1.0, glare.bloom_intensity, 1.0)


func _dispatch_kawase(cl: int, src_tex: RID, dst_tex: RID, extra_tex: RID, dst_size: Vector2i, mode: int, radius: float, wa: float, wb: float) -> void:
	var sh: RID = _shaders["glare_kawase"]
	var us := UniformSetCacheRD.get_cache(sh, 0, [
		_sampler_uniform(0, src_tex, _sampler_linear),
		_image_uniform(1, dst_tex),
		_sampler_uniform(2, extra_tex, _sampler_linear),
	])
	var pc := PackedByteArray()
	pc.append_array(PackedInt32Array([dst_size.x, dst_size.y, mode]).to_byte_array())
	pc.append_array(PackedFloat32Array([radius, wa, wb, 0.0, 0.0]).to_byte_array())

	_rd.compute_list_bind_compute_pipeline(cl, _compute_pipelines["glare_kawase"])
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, ceili(dst_size.x / 8.0), ceili(dst_size.y / 8.0), 1)


func _dispatch_final_composite(color_image: RID, raw_tex: RID, proc_tex: RID, glare_tex: RID, local_luma_tex: RID, bokeh_tex: RID, coc_tex: RID, size: Vector2i, lum_mul: float) -> void:
	var fb := _get_or_create_framebuffer(color_image)
	if not fb.is_valid():
		return
	var fmt_id := _rd.framebuffer_get_format(fb)
	var pipe := _get_or_create_final_pipeline(fmt_id)
	if not pipe.is_valid():
		return

	var has_dirt := 1.0 if (profile.glare.lens_dirt_texture != null and _dirt_rd_tex.is_valid()) else 0.0
	var dirt_bind := _dirt_rd_tex if has_dirt > 0.5 else _dummy_white_tex
	var local_on := 1.0 if (profile.local_exposure.enabled and (profile.exposure.auto_exposure_enabled or profile.local_exposure.enabled)) else 0.0

	var ubo_arr := PackedFloat32Array([
		# glare_bloom_tint (4)
		profile.glare.bloom_tint.r, profile.glare.bloom_tint.g, profile.glare.bloom_tint.b,
		1.0 if profile.glare.enabled else 0.0,
		# lens_params (4)
		profile.motion_lens.radial_ca_intensity, profile.motion_lens.lens_distortion,
		profile.motion_lens.vignette_intensity, profile.motion_lens.vignette_roundness,
		# film_params (4)
		profile.motion_lens.halation_intensity, profile.motion_lens.halation_threshold,
		profile.motion_lens.film_grain_intensity, profile.motion_lens.film_grain_size,
		# local_exp_params (4)
		local_on, profile.local_exposure.highlight_contrast,
		profile.local_exposure.shadow_contrast, profile.local_exposure.detail_strength,
		# misc_params (4)
		float(profile.tonemap_mode), 1.0 if profile.preserve_alpha else 0.0,
		profile.split_compare_ratio, _elapsed_time,
		# scalar_params (4)
		lum_mul, profile.glare.lens_dirt_intensity, has_dirt,
		1.0 if profile.grading.enabled else 0.0,
		# screen_params (4)
		float(size.x), float(size.y), profile.local_exposure.middle_grey_bias,
		pow(2.0, profile.exposure.exposure_compensation_ev),
		# extra_params (4)
		1.0 if profile.dof.enabled else 0.0, 0.0, 0.0, 0.0,
	])
	var ubo_bytes := ubo_arr.to_byte_array()
	_rd.buffer_update(_composite_ubo, 0, ubo_bytes.size(), ubo_bytes)

	var sh: RID = _shaders["final"]
	var us := UniformSetCacheRD.get_cache(sh, 0, [
		_sampler_uniform(0, raw_tex, _sampler_linear),
		_sampler_uniform(1, proc_tex, _sampler_linear),
		_sampler_uniform(2, glare_tex, _sampler_linear),
		_sampler_uniform(3, local_luma_tex, _sampler_linear),
		_sampler_uniform(4, _lut_rd_tex, _sampler_linear),
		_sampler_uniform(5, dirt_bind, _sampler_linear),
		_ssbo_uniform(6, _exp_ssbo),
		_ubo_uniform(7, _composite_ubo),
		_sampler_uniform(8, bokeh_tex, _sampler_linear),
		_sampler_uniform(9, coc_tex, _sampler_nearest),
	])

	var dl := _rd.draw_list_begin(fb, RenderingDevice.DRAW_IGNORE_ALL)
	_rd.draw_list_bind_render_pipeline(dl, pipe)
	_rd.draw_list_bind_uniform_set(dl, us, 0)
	_rd.draw_list_draw(dl, false, 1, 3)
	_rd.draw_list_end()


func _get_or_create_framebuffer(color_tex: RID) -> RID:
	if _fb_cache.has(color_tex):
		var cached: RID = _fb_cache[color_tex]
		if _rd.framebuffer_is_valid(cached):
			return cached
		_fb_cache.erase(color_tex)

	if _fb_cache.size() > 16:
		for k in _fb_cache.keys():
			var fb_old: RID = _fb_cache[k]
			if not _rd.framebuffer_is_valid(fb_old):
				_fb_cache.erase(k)

	var fb := _rd.framebuffer_create([color_tex])
	_fb_cache[color_tex] = fb
	return fb


func _get_or_create_final_pipeline(fb_format: int) -> RID:
	if _final_pipelines.has(fb_format):
		var cached: RID = _final_pipelines[fb_format]
		if _rd.render_pipeline_is_valid(cached):
			return cached
		_final_pipelines.erase(fb_format)

	var rast := RDPipelineRasterizationState.new()
	rast.cull_mode = RenderingDevice.POLYGON_CULL_DISABLED

	var ms := RDPipelineMultisampleState.new()
	var ds := RDPipelineDepthStencilState.new()
	var blend := RDPipelineColorBlendState.new()
	var att := RDPipelineColorBlendStateAttachment.new()
	att.enable_blend = false
	blend.attachments = [att]

	var pipe := _rd.render_pipeline_create(
		_shaders["final"],
		fb_format,
		RenderingDevice.INVALID_FORMAT_ID,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES,
		rast,
		ms,
		ds,
		blend
	)
	_final_pipelines[fb_format] = pipe
	return pipe


func _sampler_uniform(binding: int, tex: RID, samp: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(samp)
	u.add_id(tex)
	return u


func _image_uniform(binding: int, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(tex)
	return u


func _ssbo_uniform(binding: int, buf: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	u.binding = binding
	u.add_id(buf)
	return u


func _ubo_uniform(binding: int, buf: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	u.binding = binding
	u.add_id(buf)
	return u


static func _pack_two_mat4(m0: Projection, m1: Projection) -> PackedByteArray:
	var arr := PackedFloat32Array([
		m0.x.x, m0.x.y, m0.x.z, m0.x.w,
		m0.y.x, m0.y.y, m0.y.z, m0.y.w,
		m0.z.x, m0.z.y, m0.z.z, m0.z.w,
		m0.w.x, m0.w.y, m0.w.z, m0.w.w,
		m1.x.x, m1.x.y, m1.x.z, m1.x.w,
		m1.y.x, m1.y.y, m1.y.z, m1.y.w,
		m1.z.x, m1.z.y, m1.z.z, m1.z.w,
		m1.w.x, m1.w.y, m1.w.z, m1.w.w,
	])
	return arr.to_byte_array()
