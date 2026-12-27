@tool
class_name YebisResourcePool
extends RefCounted

## Manages intermediate RD textures, resize lifecycle, and Camera-Cut history invalidation (G04-3).

const CONTEXT := &"playforge_material_yebis"

var _cached_size: Vector2i = Vector2i.ZERO
var _has_prev_camera: bool = false
var _prev_cam_transform: Transform3D = Transform3D.IDENTITY
var _prev_view_proj: Projection = Projection.IDENTITY
var _camera_cut_pending: bool = true
var _cut_position_threshold: float = 3.5
var _cut_angle_threshold_rad: float = 0.75


func notify_camera_cut() -> void:
	_camera_cut_pending = true


func evaluate_camera_history(cam_transform: Transform3D, view_proj: Projection) -> Dictionary:
	var is_cut := _camera_cut_pending or not _has_prev_camera
	if not is_cut:
		var dist := cam_transform.origin.distance_to(_prev_cam_transform.origin)
		var dot_fwd := clampf((-cam_transform.basis.z).dot(-_prev_cam_transform.basis.z), -1.0, 1.0)
		var angle := acos(dot_fwd)
		if dist > _cut_position_threshold or angle > _cut_angle_threshold_rad:
			is_cut = true

	var prev_vp := view_proj if is_cut else _prev_view_proj
	var prev_tf := cam_transform if is_cut else _prev_cam_transform
	_prev_cam_transform = cam_transform
	_prev_view_proj = view_proj
	_has_prev_camera = true
	_camera_cut_pending = false

	return {
		"camera_cut": is_cut,
		"prev_view_proj": prev_vp,
		"prev_cam_transform": prev_tf,
	}


func reset_history() -> void:
	_has_prev_camera = false
	_camera_cut_pending = true


func ensure_textures(rb: RenderSceneBuffersRD, size: Vector2i, need_motion_work: bool, need_dof: bool, need_glare: bool, need_local_luma: bool, need_raw_copy: bool = false) -> bool:
	if rb == null or size.x < 8 or size.y < 8:
		return false

	var resized := (size != _cached_size)
	if resized:
		rb.clear_context(CONTEXT)
		_cached_size = size
		_camera_cut_pending = true

	var usage_rw := RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT

	# Always ensure work_a so final_composite never samples color_image while writing to color_image
	_ensure_tex(rb, &"work_a", RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, usage_rw, size)
	if need_raw_copy:
		_ensure_tex(rb, &"raw_copy", RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, usage_rw, size)
	if need_dof:
		var dof_half := Vector2i(maxi(size.x / 2, 2), maxi(size.y / 2, 2))
		_ensure_tex(rb, &"coc", RenderingDevice.DATA_FORMAT_R16G16_SFLOAT, usage_rw, size)
		_ensure_tex(rb, &"bokeh_half", RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, usage_rw, dof_half)

	if need_glare or need_local_luma:
		var half := Vector2i(maxi(size.x / 2, 2), maxi(size.y / 2, 2))
		var qtr := Vector2i(maxi(size.x / 4, 2), maxi(size.y / 4, 2))
		var oct := Vector2i(maxi(size.x / 8, 2), maxi(size.y / 8, 2))
		var hex16 := Vector2i(maxi(size.x / 16, 2), maxi(size.y / 16, 2))
		var fmt := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
		_ensure_tex(rb, &"mip_1", fmt, usage_rw, half)
		_ensure_tex(rb, &"mip_2", fmt, usage_rw, qtr)
		_ensure_tex(rb, &"mip_3", fmt, usage_rw, oct)
		_ensure_tex(rb, &"mip_4", fmt, usage_rw, hex16)
		_ensure_tex(rb, &"up_1", fmt, usage_rw, half)
		_ensure_tex(rb, &"up_2", fmt, usage_rw, qtr)
		_ensure_tex(rb, &"up_3", fmt, usage_rw, oct)
		_ensure_tex(rb, &"glare_streak", fmt, usage_rw, qtr)
		_ensure_tex(rb, &"glare_ghost", fmt, usage_rw, qtr)
		_ensure_tex(rb, &"glare_accum", fmt, usage_rw, half)
		_ensure_tex(rb, &"local_luma", RenderingDevice.DATA_FORMAT_R16G16_SFLOAT, usage_rw, qtr)

	return true


func _ensure_tex(rb: RenderSceneBuffersRD, name: StringName, format: RenderingDevice.DataFormat, usage_bits: int, size: Vector2i) -> void:
	if not rb.has_texture(CONTEXT, name):
		rb.create_texture(CONTEXT, name, format, usage_bits, RenderingDevice.TEXTURE_SAMPLES_1, size, 1, 1, true, false)


func get_tex(rb: RenderSceneBuffersRD, name: StringName) -> RID:
	if rb == null or not rb.has_texture(CONTEXT, name):
		return RID()
	return rb.get_texture(CONTEXT, name)
