class_name MmdMaterialBinder
extends Node
## Applies instance-local MMD/Cartoon shader overrides with clean rollback.
## Supports Cartoon Guide modeling/texturing/shader features (all default OFF for Pass 3 parity).

enum ShaderStyle { BLENDER_PARITY, RAW_PBR, FORTLAB_4TONE, FORTLAB_MTOON }
enum View { LIT, ALBEDO, LIGHTING, DETAIL }
enum FaceToonPreset { OFF_PARITY, ANIME_SOFT_ELLIPSOID, ANIME_CYLINDRICAL_CLEAN, ANIME_SPHERICAL_SSS }

const Studio := preload("mmd_studio.gd")
const MeshBaker := preload("mmd_cartoon_mesh_baker.gd")

const SHADER_TOON := preload("../shaders/mmd_toon.gdshader")
const SHADER_TOON_CULL_BACK := preload("../shaders/mmd_toon_cull_back.gdshader")
const SHADER_TOON_ALPHA := preload("../shaders/mmd_toon_alpha.gdshader")
const SHADER_OUTLINE := preload("../shaders/mmd_outline.gdshader")
const SHADER_ANIME_4TONE := preload("../shaders/mmd_anime_4tone.gdshader")
const SHADER_VRM_MTOON := preload("../shaders/mmd_vrm_mtoon.gdshader")

@export var target := NodePath("..")
@export_file("*.json") var manifest_path := ""
@export var style := ShaderStyle.BLENDER_PARITY
@export var apply_on_ready := false
@export var outline_enabled := true:
	set(value):
		outline_enabled = value
		_sync_outline_state()
@export_range(0.0, 4.0) var outline_scale := 1.0:
	set(value):
		outline_scale = value
		_sync_outline_state()
@export_range(0.0, 1.0) var shadow_receive_weight := 1.0:
	set(value):
		shadow_receive_weight = value
		for slot in _slots:
			if slot.material is ShaderMaterial and _is_parity_shader(slot.material):
				(slot.material as ShaderMaterial).set_shader_parameter("shadow_receive_weight", shadow_receive_weight)
@export var key_enabled := true:
	set(value):
		key_enabled = value
		_sync_light_weights()
@export var sky_enabled := true:
	set(value):
		sky_enabled = value
		_sync_light_weights()
@export var view := View.LIT:
	set(value):
		view = value
		for slot in _slots:
			_set_view(slot.material)
		_sync_outline_state()

@export var face_toon_preset := FaceToonPreset.OFF_PARITY:
	set(value):
		if _in_preset_apply:
			face_toon_preset = value
			return
		apply_face_toon_preset(value)
@export var face_skin_tint_fix := false:
	set(value):
		face_skin_tint_fix = value
		_sync_face_toon_state()
@export_range(0, 5) var face_normal_mode := 0:
	set(value):
		face_normal_mode = value
		_sync_face_toon_state()
@export_range(0.0, 1.0) var face_normal_blend := 0.0:
	set(value):
		face_normal_blend = value
		_sync_face_toon_state()
@export_range(0.0, 1.0) var face_pivot_back_offset := 0.35:
	set(value):
		face_pivot_back_offset = value
		_sync_face_toon_state()
@export_range(0.0, 1.0) var face_light_pitch_flatten := 0.0:
	set(value):
		face_light_pitch_flatten = value
		_sync_face_toon_state()
@export var face_smoothstep_enabled := false:
	set(value):
		face_smoothstep_enabled = value
		_sync_face_toon_state()
@export_range(0.02, 0.35) var face_ramp_softness := 0.14:
	set(value):
		face_ramp_softness = value
		_sync_face_toon_state()
@export_range(0.0, 0.5) var face_mouth_lift := 0.0:
	set(value):
		face_mouth_lift = value
		_sync_face_toon_state()
@export_range(0.0, 0.6) var face_sss_strength := 0.0:
	set(value):
		face_sss_strength = value
		_sync_face_toon_state()
@export var face_sss_color := Vector3(0.95, 0.42, 0.30):
	set(value):
		face_sss_color = value
		_sync_face_toon_state()
@export_range(0.0, 1.0) var face_shadow_receive_weight := 1.0:
	set(value):
		face_shadow_receive_weight = value
		_sync_face_toon_state()
@export var face_mouth_outline_suppress := false:
	set(value):
		face_mouth_outline_suppress = value
		_sync_face_toon_state()
		_sync_outline_state()

# Cartoon Guide feature state (all default OFF / neutral Parity)
var outline_proxy_mode := false
var outline_screen_space := false
var outline_width_px := 2.4
var outline_far_scale := 0.45
var outline_face_scale := 1.0
var outline_far_color_blend := 0.0
var _outline_color_override: Variant = null

var face_weight_enabled := false
var face_weight_falloff := 1.0

var uv_check_enabled := false
var uv_check_scale := 24.0
var uv_check_blend := 0.85

var df_ink_enabled := false
var df_ink_near := 0.24
var df_ink_far := 0.38
var df_ink_strength := 0.85
var df_ink_color := Vector3(0.04, 0.03, 0.06)

var ao_enabled := false
var ao_strength := 0.50
var ao_pre_ramp := true

var cel_tones := 2
var cel_mid_pos := 0.34
var cel_deep_dark := 0.72
var shadow_lift := 0.0
var highlight_guard := false

var halftone_mode := 0
var halftone_pitch_px := 10.0
var halftone_strength := 0.78
var halftone_lo := 0.16
var halftone_hi := 0.72

var hair_gloss_enabled := false
var hair_gloss_mode := 0
var hair_gloss_strength := 0.65
var hair_gloss_shift := -0.10
var hair_gloss_exp := 68.0
var hair_gloss_toon_step := true

var fx_glow_enabled := false
var fx_glow_mode := 0
var fx_glow_strength := 1.4
var fx_glow_thresh := 0.05

var diag_mode := 0
var _face_region_anchors := Vector4(0.06, -0.44, -0.165, -0.35)

var last_error := ""
var _slots: Array[Dictionary] = []
var _tex_cache: Dictionary = {}
var _cast_shadow_prev: Dictionary = {}
var _orig_mesh_prev: Dictionary = {}
var _outline_proxies: Array[MeshInstance3D] = []
var _outline_proxy_mats: Array[Dictionary] = []
var _region_proxy_specs: Array = []
var _alpha_order := 0
var _head_skeleton: Skeleton3D = null
var _head_bone_idx := -1
var _in_preset_apply := false


func _ready() -> void:
	if apply_on_ready and apply() == 0:
		push_warning("MMD Material: " + last_error)


func get_region_proxy_specs() -> Array:
	return _region_proxy_specs


func _process(_delta: float) -> void:
	if _head_skeleton == null or _head_bone_idx < 0 or not is_instance_valid(_head_skeleton):
		return
	var need_face := face_normal_mode > 0 or face_mouth_lift > 0.001 or face_mouth_outline_suppress
	var need_hair := hair_gloss_enabled
	if not need_face and not need_hair:
		return
	if not _head_skeleton.is_inside_tree():
		return
	var bone_world := _head_skeleton.global_transform * _head_skeleton.get_bone_global_pose(_head_bone_idx)
	for slot in _slots:
		var inst: MeshInstance3D = slot.get("instance")
		if not is_instance_valid(inst) or not inst.is_inside_tree():
			continue
		var mat: Material = slot.get("material")
		if not _is_parity_shader(mat):
			continue
		var sm := mat as ShaderMaterial
		var inv_xf := inst.global_transform.affine_inverse()
		if need_face and bool(slot.get("is_face", false)):
			var piv_b: Vector3 = slot.get("head_pivot_bone_local", Vector3.ZERO)
			var fwd_b: Vector3 = slot.get("head_fwd_bone_local", Vector3.BACK)
			var piv_l := inv_xf * (bone_world * piv_b)
			var fwd_l := (inv_xf.basis * (bone_world.basis * fwd_b)).normalized()
			sm.set_shader_parameter("face_pivot_local", piv_l)
			sm.set_shader_parameter("face_forward_local", fwd_l)
			if sm.next_pass is ShaderMaterial:
				(sm.next_pass as ShaderMaterial).set_shader_parameter("face_pivot_local", piv_l)
		if need_hair and bool(slot.get("is_hair", false)):
			var hp_b: Vector3 = slot.get("hair_center_bone_local", Vector3.ZERO)
			var hu_b: Vector3 = slot.get("hair_up_bone_local", Vector3.UP)
			var hp_l := inv_xf * (bone_world * hp_b)
			var hu_l := (inv_xf.basis * (bone_world.basis * hu_b)).normalized()
			sm.set_shader_parameter("hair_center_local", hp_l)
			sm.set_shader_parameter("hair_up_local", hu_l)
	if need_face:
		for pm in _outline_proxy_mats:
			if not bool(pm.get("is_face", false)):
				continue
			var pinst: MeshInstance3D = pm.get("instance")
			if not is_instance_valid(pinst) or not pinst.is_inside_tree():
				continue
			var pinv := pinst.global_transform.affine_inverse()
			var piv_l := pinv * (bone_world * (pm.get("head_pivot_bone_local", Vector3.ZERO) as Vector3))
			(pm.mat as ShaderMaterial).set_shader_parameter("face_pivot_local", piv_l)


func apply_face_toon_preset(preset: int) -> void:
	_in_preset_apply = true
	face_toon_preset = preset
	match preset:
		FaceToonPreset.ANIME_SOFT_ELLIPSOID:
			face_skin_tint_fix = true
			face_normal_mode = 1
			face_normal_blend = 0.78
			face_pivot_back_offset = 0.35
			face_light_pitch_flatten = 0.60
			face_smoothstep_enabled = true
			face_ramp_softness = 0.14
			face_mouth_lift = 0.12
			face_sss_strength = 0.14
			face_shadow_receive_weight = 0.85
			face_mouth_outline_suppress = true
		FaceToonPreset.ANIME_CYLINDRICAL_CLEAN:
			face_skin_tint_fix = true
			face_normal_mode = 3
			face_normal_blend = 0.85
			face_pivot_back_offset = 0.35
			face_light_pitch_flatten = 0.75
			face_smoothstep_enabled = true
			face_ramp_softness = 0.16
			face_mouth_lift = 0.14
			face_sss_strength = 0.12
			face_shadow_receive_weight = 0.80
			face_mouth_outline_suppress = true
		FaceToonPreset.ANIME_SPHERICAL_SSS:
			face_skin_tint_fix = true
			face_normal_mode = 2
			face_normal_blend = 0.72
			face_pivot_back_offset = 0.30
			face_light_pitch_flatten = 0.50
			face_smoothstep_enabled = true
			face_ramp_softness = 0.18
			face_mouth_lift = 0.10
			face_sss_strength = 0.22
			face_shadow_receive_weight = 0.85
			face_mouth_outline_suppress = true
		_:
			face_skin_tint_fix = false
			face_normal_mode = 0
			face_normal_blend = 0.0
			face_pivot_back_offset = 0.35
			face_light_pitch_flatten = 0.0
			face_smoothstep_enabled = false
			face_ramp_softness = 0.14
			face_mouth_lift = 0.0
			face_sss_strength = 0.0
			face_shadow_receive_weight = 1.0
			face_mouth_outline_suppress = false
	_in_preset_apply = false
	_sync_face_toon_state()
	_sync_outline_state()


func apply_cartoon_guide_params(cfg: Dictionary) -> void:
	if cfg.has("outline_proxy_mode"): outline_proxy_mode = bool(cfg["outline_proxy_mode"])
	if cfg.has("outline_screen_space"): outline_screen_space = bool(cfg["outline_screen_space"])
	if cfg.has("outline_width_px"): outline_width_px = clampf(float(cfg["outline_width_px"]), 0.0, 12.0)
	if cfg.has("outline_far_scale"): outline_far_scale = clampf(float(cfg["outline_far_scale"]), 0.1, 1.0)
	if cfg.has("outline_face_scale"): outline_face_scale = clampf(float(cfg["outline_face_scale"]), 0.0, 1.5)
	if cfg.has("outline_far_color_blend"): outline_far_color_blend = clampf(float(cfg["outline_far_color_blend"]), 0.0, 1.0)
	if cfg.has("outline_color"): _outline_color_override = cfg["outline_color"]

	if cfg.has("face_weight_enabled"): face_weight_enabled = bool(cfg["face_weight_enabled"])
	if cfg.has("face_weight_falloff"): face_weight_falloff = clampf(float(cfg["face_weight_falloff"]), 0.2, 3.0)

	if cfg.has("uv_check_enabled"): uv_check_enabled = bool(cfg["uv_check_enabled"])
	if cfg.has("uv_check_scale"): uv_check_scale = clampf(float(cfg["uv_check_scale"]), 4.0, 64.0)
	if cfg.has("uv_check_blend"): uv_check_blend = clampf(float(cfg["uv_check_blend"]), 0.0, 1.0)

	if cfg.has("df_ink_enabled"): df_ink_enabled = bool(cfg["df_ink_enabled"])
	if cfg.has("df_ink_near"): df_ink_near = clampf(float(cfg["df_ink_near"]), 0.05, 0.70)
	if cfg.has("df_ink_far"): df_ink_far = clampf(float(cfg["df_ink_far"]), 0.05, 0.85)
	if cfg.has("df_ink_strength"): df_ink_strength = clampf(float(cfg["df_ink_strength"]), 0.0, 1.0)
	if cfg.has("df_ink_color"): df_ink_color = cfg["df_ink_color"]

	if cfg.has("ao_enabled"): ao_enabled = bool(cfg["ao_enabled"])
	if cfg.has("ao_strength"): ao_strength = clampf(float(cfg["ao_strength"]), 0.0, 1.0)
	if cfg.has("ao_pre_ramp"): ao_pre_ramp = bool(cfg["ao_pre_ramp"])

	if cfg.has("cel_tones"): cel_tones = clampi(int(cfg["cel_tones"]), 2, 4)
	if cfg.has("cel_mid_pos"): cel_mid_pos = clampf(float(cfg["cel_mid_pos"]), 0.10, 0.75)
	if cfg.has("cel_deep_dark"): cel_deep_dark = clampf(float(cfg["cel_deep_dark"]), 0.40, 0.95)
	if cfg.has("shadow_lift"): shadow_lift = clampf(float(cfg["shadow_lift"]), 0.0, 0.40)
	if cfg.has("highlight_guard"): highlight_guard = bool(cfg["highlight_guard"])

	if cfg.has("halftone_mode"): halftone_mode = clampi(int(cfg["halftone_mode"]), 0, 3)
	if cfg.has("halftone_pitch_px"): halftone_pitch_px = clampf(float(cfg["halftone_pitch_px"]), 4.0, 32.0)
	if cfg.has("halftone_strength"): halftone_strength = clampf(float(cfg["halftone_strength"]), 0.0, 1.0)
	if cfg.has("halftone_lo"): halftone_lo = clampf(float(cfg["halftone_lo"]), 0.0, 0.6)
	if cfg.has("halftone_hi"): halftone_hi = clampf(float(cfg["halftone_hi"]), 0.2, 1.0)

	if cfg.has("hair_gloss_enabled"): hair_gloss_enabled = bool(cfg["hair_gloss_enabled"])
	if cfg.has("hair_gloss_mode"): hair_gloss_mode = clampi(int(cfg["hair_gloss_mode"]), 0, 1)
	if cfg.has("hair_gloss_strength"): hair_gloss_strength = clampf(float(cfg["hair_gloss_strength"]), 0.0, 1.5)
	if cfg.has("hair_gloss_shift"): hair_gloss_shift = clampf(float(cfg["hair_gloss_shift"]), -0.6, 0.6)
	if cfg.has("hair_gloss_exp"): hair_gloss_exp = clampf(float(cfg["hair_gloss_exp"]), 8.0, 180.0)
	if cfg.has("hair_gloss_toon_step"): hair_gloss_toon_step = bool(cfg["hair_gloss_toon_step"])

	if cfg.has("fx_glow_enabled"): fx_glow_enabled = bool(cfg["fx_glow_enabled"])
	if cfg.has("fx_glow_mode"): fx_glow_mode = clampi(int(cfg["fx_glow_mode"]), 0, 2)
	if cfg.has("fx_glow_strength"): fx_glow_strength = clampf(float(cfg["fx_glow_strength"]), 0.0, 3.0)
	if cfg.has("fx_glow_thresh"): fx_glow_thresh = clampf(float(cfg["fx_glow_thresh"]), 0.01, 0.45)

	if cfg.has("diag_mode"): diag_mode = clampi(int(cfg["diag_mode"]), 0, 7)

	_sync_cartoon_guide_state()
	_sync_outline_state()


func _sync_cartoon_guide_state() -> void:
	for slot in _slots:
		var mat: Material = slot.get("material")
		if not (mat is ShaderMaterial):
			continue
		var sm := mat as ShaderMaterial
		if sm.shader == SHADER_TOON_ALPHA:
			sm.set_shader_parameter("uv_check_enabled", uv_check_enabled)
			sm.set_shader_parameter("uv_check_scale", uv_check_scale)
			sm.set_shader_parameter("uv_check_blend", uv_check_blend)
			sm.set_shader_parameter("cel_tones", cel_tones)
			sm.set_shader_parameter("cel_mid_pos", cel_mid_pos)
			sm.set_shader_parameter("cel_deep_dark", cel_deep_dark)
			sm.set_shader_parameter("diag_mode", diag_mode)
			sm.set_shader_parameter("head_subrole", int(slot.get("head_subrole", 0)))
			sm.set_shader_parameter("face_pivot_local", slot.get("face_pivot_local", Vector3(0.0, 1.45, 0.0)))
			sm.set_shader_parameter("face_ellipsoid_radii", slot.get("face_ellipsoid_radii", Vector3(0.09, 0.10, 0.07)))
			sm.set_shader_parameter("face_region_anchors", _face_region_anchors)
			continue
		if not _is_parity_shader(sm):
			continue
		sm.set_shader_parameter("is_hair_surface", bool(slot.get("is_hair", false)))
		sm.set_shader_parameter("is_eye_or_detail", bool(slot.get("is_eye", false)))
		sm.set_shader_parameter("head_subrole", int(slot.get("head_subrole", 0)))
		sm.set_shader_parameter("face_pivot_local", slot.get("face_pivot_local", Vector3(0.0, 1.45, 0.0)))
		sm.set_shader_parameter("face_ellipsoid_radii", slot.get("face_ellipsoid_radii", Vector3(0.09, 0.10, 0.07)))
		sm.set_shader_parameter("face_region_anchors", _face_region_anchors)
		sm.set_shader_parameter("face_weight_enabled", face_weight_enabled)
		sm.set_shader_parameter("face_weight_falloff", face_weight_falloff)

		sm.set_shader_parameter("uv_check_enabled", uv_check_enabled)
		sm.set_shader_parameter("uv_check_scale", uv_check_scale)
		sm.set_shader_parameter("uv_check_blend", uv_check_blend)

		sm.set_shader_parameter("df_ink_enabled", df_ink_enabled)
		sm.set_shader_parameter("df_ink_near", df_ink_near)
		sm.set_shader_parameter("df_ink_far", df_ink_far)
		sm.set_shader_parameter("df_ink_strength", df_ink_strength)
		sm.set_shader_parameter("df_ink_color", df_ink_color)

		sm.set_shader_parameter("ao_enabled", ao_enabled)
		sm.set_shader_parameter("ao_strength", ao_strength)
		sm.set_shader_parameter("ao_pre_ramp", ao_pre_ramp)

		sm.set_shader_parameter("cel_tones", cel_tones)
		sm.set_shader_parameter("cel_mid_pos", cel_mid_pos)
		sm.set_shader_parameter("cel_deep_dark", cel_deep_dark)
		sm.set_shader_parameter("shadow_lift", shadow_lift)
		sm.set_shader_parameter("highlight_guard", highlight_guard)

		sm.set_shader_parameter("halftone_mode", halftone_mode)
		sm.set_shader_parameter("halftone_pitch_px", halftone_pitch_px)
		sm.set_shader_parameter("halftone_strength", halftone_strength)
		sm.set_shader_parameter("halftone_lo", halftone_lo)
		sm.set_shader_parameter("halftone_hi", halftone_hi)

		sm.set_shader_parameter("hair_gloss_enabled", hair_gloss_enabled)
		sm.set_shader_parameter("hair_gloss_mode", hair_gloss_mode)
		sm.set_shader_parameter("hair_gloss_strength", hair_gloss_strength)
		sm.set_shader_parameter("hair_gloss_shift", hair_gloss_shift)
		sm.set_shader_parameter("hair_gloss_exp", hair_gloss_exp)
		sm.set_shader_parameter("hair_gloss_toon_step", hair_gloss_toon_step)
		sm.set_shader_parameter("hair_center_local", slot.get("hair_center_local", Vector3(0.0, 1.50, 0.0)))
		sm.set_shader_parameter("hair_up_local", slot.get("hair_up_local", Vector3.UP))

		sm.set_shader_parameter("fx_glow_enabled", fx_glow_enabled)
		sm.set_shader_parameter("fx_glow_mode", fx_glow_mode)
		sm.set_shader_parameter("fx_glow_strength", fx_glow_strength)
		sm.set_shader_parameter("fx_glow_thresh", fx_glow_thresh)

		sm.set_shader_parameter("diag_mode", diag_mode)


func _is_face_entry(entry: Dictionary, mat_name: String, surface_name: String) -> bool:
	if bool(entry.get("use_alpha", false)):
		return false
	if str(entry.get("role", "")).to_lower() == "face":
		return true
	var combined := (str(entry.get("orig_name", "")) + " " + mat_name + " " + surface_name).to_lower()
	for ex in ["blush", "脸红", "cheek", "face01", "eye", "lash", "brow", "mouth", "morth", "tongue", "teeth", "lens", "neck", "body", "hair", "cloth", "眼", "睫", "唇", "嘴", "舌", "齿", "牙", "腮红", "高光"]:
		if combined.contains(ex):
			return false
	for inc in ["face", "脸", "颜", "顔"]:
		if combined.contains(inc):
			return true
	return false


func _is_hair_entry(entry: Dictionary, mat_name: String, surface_name: String) -> bool:
	if bool(entry.get("use_alpha", false)):
		return false
	if str(entry.get("role", "")).to_lower() == "hair":
		return true
	var combined := (str(entry.get("orig_name", "")) + " " + mat_name + " " + surface_name).to_lower()
	for ex in ["eye", "face", "lash", "brow", "body", "cloth", "dress", "skirt", "ribbon", "bow", "hat", "flower", "headband"]:
		if combined.contains(ex):
			return false
	for inc in ["hair", "髪", "发", "髮", "發", "bang", "pony", "tail", "braid", "ahoge", "twintail"]:
		if combined.contains(inc):
			return true
	return false


func _is_eye_or_detail_entry(entry: Dictionary, mat_name: String, surface_name: String) -> bool:
	var combined := (str(entry.get("orig_name", "")) + " " + mat_name + " " + surface_name).to_lower()
	for inc in ["eye", "iris", "pupil", "lash", "brow", "mouth", "morth", "tongue", "teeth", "blush", "lens", "highlight", "cheek", "瞳", "目", "眉", "まつ毛", "口", "歯", "脸红", "眼", "睫", "唇", "嘴", "舌", "齿", "牙", "腮红", "高光"]:
		if combined.contains(inc):
			return true
	return false


func _classify_head_subrole(entry: Dictionary, mat_name: String, surface_name: String) -> int:
	var combined := (str(entry.get("orig_name", "")) + " " + mat_name + " " + surface_name).to_lower()
	if combined.contains("神之眼") or combined.contains("vision"):
		return 0
	var role_str := str(entry.get("role", "")).to_lower()
	if role_str == "face":
		var is_blush := combined.contains("face01") or combined.contains("blush") or combined.contains("脸红") or combined.contains("cheek")
		if not is_blush:
			return 1
	for ex in ["blush", "脸红", "cheek", "face01"]:
		if combined.contains(ex):
			return 0
	if combined.contains("morth"):
		var has_lip := combined.contains("mouth") or combined.contains("lip") or combined.contains("口") or combined.contains("舌") or combined.contains("唇")
		if not has_lip:
			return 0
	for k in ["mouth", "tongue", "teeth", "lip", "口", "舌", "唇", "齿", "牙"]:
		if combined.contains(k):
			return 5
	for k in ["brow", "lash", "目枠", "眉", "睫"]:
		if combined.contains(k):
			return 3
	for k in ["eye", "iris", "sclera", "白目", "眼白", "目", "星目", "目光", "眼", "瞳"]:
		if combined.contains(k):
			return 4
	if role_str == "hair":
		return 0
	for k in ["hair", "髪", "发", "髮", "發", "cloth", "dress", "skirt", "ribbon", "bow", "hat", "flower", "jacket", "shirt", "swimsuit", "shoe", "boot", "glove", "sock", "wing", "ring"]:
		if combined.contains(k):
			return 0
	if not bool(entry.get("use_alpha", false)):
		for k in ["face", "脸", "颜", "顔"]:
			if combined.contains(k):
				return 1
	var is_body_tok := bool(entry.get("is_skin", false)) or (combined.contains("手") and combined.contains("足"))
	if not is_body_tok:
		for k in ["skin", "body", "neck", "体", "肌", "肤", "首", "皮肤", "身体", "手・足"]:
			if combined.contains(k):
				is_body_tok = true
				break
	if is_body_tok:
		for ex in ["手甲", "手套", "胸饰", "glove"]:
			if combined.contains(ex):
				return 0
		return 2
	return 0


static func _median_float(vals: Array[float], fallback: float) -> float:
	if vals.is_empty():
		return fallback
	vals.sort()
	var n := vals.size()
	if n % 2 == 1:
		return vals[n / 2]
	return 0.5 * (vals[n / 2 - 1] + vals[n / 2])


func _compute_part_id(entry: Dictionary, mat_name: String, surface_name: String, is_face: bool, is_hair: bool, is_eye: bool, counters: Dictionary) -> float:
	if is_face or is_eye:
		return 0.12
	var combined := (str(entry.get("orig_name", "")) + " " + mat_name + " " + surface_name).to_lower()
	if bool(entry.get("is_skin", false)) or combined.contains("skin") or combined.contains("body") or combined.contains("neck") or combined.contains("arm") or combined.contains("leg"):
		return 0.18
	if is_hair:
		var hi := int(counters.get("hair", 0))
		counters["hair"] = hi + 1
		return 0.34 + float(hi % 4) * 0.05
	for acc in ["ribbon", "bow", "collar", "flower", "gem", "jewel", "metal", "gold", "silver", "ring", "brooch", "ornament", "hat", "cape", "tie", "acc", "decor", "star", "crown", "earring", "clip"]:
		if combined.contains(acc):
			var ai := int(counters.get("acc", 0))
			counters["acc"] = ai + 1
			return 0.80 + float(ai % 4) * 0.05
	var ci := int(counters.get("cloth", 0))
	counters["cloth"] = ci + 1
	return 0.54 + float(ci % 5) * 0.06


func _compute_surface_aabb(mesh: Mesh, surface_idx: int) -> AABB:
	var arrays := mesh.surface_get_arrays(surface_idx)
	if arrays.size() <= Mesh.ARRAY_VERTEX:
		return AABB()
	var verts: Variant = arrays[Mesh.ARRAY_VERTEX]
	if not (verts is PackedVector3Array) or (verts as PackedVector3Array).is_empty():
		return AABB()
	var pva := verts as PackedVector3Array
	var box := AABB(pva[0], Vector3.ZERO)
	for i in range(1, pva.size()):
		box = box.expand(pva[i])
	return box


func _find_head_bone(root: Node) -> Dictionary:
	var skels := root.find_children("*", "Skeleton3D", true, false)
	if root is Skeleton3D:
		skels.push_front(root)
	for sk_v in skels:
		var sk := sk_v as Skeleton3D
		for candidate in ["Head", "頭", "head"]:
			var bidx := sk.find_bone(candidate)
			if bidx >= 0:
				return {"skeleton": sk, "bone_idx": bidx}
	return {"skeleton": null, "bone_idx": -1}


func _sync_face_toon_state() -> void:
	for slot in _slots:
		var mat: Material = slot.get("material")
		if not _is_parity_shader(mat):
			continue
		var sm := mat as ShaderMaterial
		var is_face := bool(slot.get("is_face", false))
		sm.set_shader_parameter("is_face_surface", is_face)
		if not is_face:
			var is_neck_vreg := int(slot.get("head_subrole", 0)) == 2
			if is_neck_vreg and face_normal_mode == 5:
				sm.set_shader_parameter("face_normal_mode", 5)
				sm.set_shader_parameter("face_normal_blend", face_normal_blend * 0.72)
				sm.set_shader_parameter("face_light_pitch_flatten", face_light_pitch_flatten)
				sm.set_shader_parameter("face_forward_local", slot.get("face_forward_local", Vector3.BACK))
			else:
				sm.set_shader_parameter("face_normal_mode", 0)
				sm.set_shader_parameter("face_normal_blend", 0.0)
			sm.set_shader_parameter("face_smoothstep_enabled", false)
			sm.set_shader_parameter("face_mouth_lift", 0.0)
			sm.set_shader_parameter("face_sss_strength", 0.0)
			sm.set_shader_parameter("face_shadow_receive_weight", 1.0)
			if sm.next_pass is ShaderMaterial:
				(sm.next_pass as ShaderMaterial).set_shader_parameter("face_mouth_outline_suppress", false)
			continue
		var base_st: Vector3 = slot.get("base_shadow_tint", Vector3(0.91, 0.78, 0.75))
		var skin_st: Vector3 = slot.get("skin_shadow_tint", Vector3(0.91, 0.78, 0.75))
		sm.set_shader_parameter("shadow_tint", skin_st if face_skin_tint_fix else base_st)
		sm.set_shader_parameter("face_normal_mode", face_normal_mode)
		sm.set_shader_parameter("face_normal_blend", face_normal_blend)
		sm.set_shader_parameter("face_pivot_back_offset", face_pivot_back_offset)
		sm.set_shader_parameter("face_light_pitch_flatten", face_light_pitch_flatten)
		sm.set_shader_parameter("face_smoothstep_enabled", face_smoothstep_enabled)
		var base_hi := float(slot.get("base_ramp_hi", 0.49))
		var f_lo := maxf(0.04, base_hi - face_ramp_softness)
		sm.set_shader_parameter("face_ramp_lo", f_lo)
		sm.set_shader_parameter("face_ramp_hi", base_hi)
		sm.set_shader_parameter("face_mouth_lift", face_mouth_lift)
		sm.set_shader_parameter("face_sss_strength", face_sss_strength)
		sm.set_shader_parameter("face_sss_color", face_sss_color)
		sm.set_shader_parameter("face_shadow_receive_weight", face_shadow_receive_weight)
		var piv_l: Vector3 = slot.get("face_pivot_local", Vector3(0.0, 1.45, 0.0))
		var rad_l: Vector3 = slot.get("face_ellipsoid_radii", Vector3(0.09, 0.10, 0.07))
		var fwd_l: Vector3 = slot.get("face_forward_local", Vector3.BACK)
		sm.set_shader_parameter("face_pivot_local", piv_l)
		sm.set_shader_parameter("face_ellipsoid_radii", rad_l)
		sm.set_shader_parameter("face_forward_local", fwd_l)
		if sm.next_pass is ShaderMaterial:
			var om := sm.next_pass as ShaderMaterial
			om.set_shader_parameter("face_mouth_outline_suppress", face_mouth_outline_suppress)
			om.set_shader_parameter("face_pivot_local", piv_l)
			om.set_shader_parameter("face_ellipsoid_radii", rad_l)


func _exit_tree() -> void:
	restore()


func _set_view(material: Material) -> void:
	var cur: Material = material
	while cur is ShaderMaterial:
		(cur as ShaderMaterial).set_shader_parameter("debug_view_mode", int(view))
		cur = cur.next_pass


func _is_parity_shader(material: Material) -> bool:
	if not (material is ShaderMaterial):
		return false
	var sh := (material as ShaderMaterial).shader
	return sh == SHADER_TOON or sh == SHADER_TOON_CULL_BACK or sh == SHADER_TOON_ALPHA


func _sync_light_weights() -> void:
	var kw := 1.0 if key_enabled else 0.0
	var sw := 1.0 if sky_enabled else 0.0
	for slot in _slots:
		var mat: Material = slot.get("material")
		if _is_parity_shader(mat):
			(mat as ShaderMaterial).set_shader_parameter("key_enabled_weight", kw)
			(mat as ShaderMaterial).set_shader_parameter("sky_enabled_weight", sw)


func _apply_outline_uniforms(om: ShaderMaterial, base_w: float, base_col: Vector3, is_face: bool, active_pass: bool) -> void:
	var eff_w := (base_w * outline_scale) if (outline_enabled and active_pass) else 0.0
	var eff_px := (outline_width_px * outline_scale) if (outline_enabled and active_pass) else 0.0
	om.set_shader_parameter("outline_width_m", eff_w)
	om.set_shader_parameter("outline_width_px", eff_px)
	om.set_shader_parameter("screen_space_mode", outline_screen_space)
	om.set_shader_parameter("outline_far_scale", outline_far_scale)
	om.set_shader_parameter("outline_far_color_blend", outline_far_color_blend)
	om.set_shader_parameter("is_face_surface", is_face)
	om.set_shader_parameter("outline_face_scale", outline_face_scale)
	om.set_shader_parameter("face_mouth_outline_suppress", face_mouth_outline_suppress if is_face else false)
	om.set_shader_parameter("debug_view_mode", int(view))
	var col: Vector3 = (_outline_color_override as Vector3) if (_outline_color_override is Vector3) else base_col
	om.set_shader_parameter("outline_color", col)


func _sync_outline_state() -> void:
	var use_proxy := outline_proxy_mode and style != ShaderStyle.RAW_PBR
	var view_allows := (view != View.ALBEDO and view != View.LIGHTING and diag_mode != 7)
	var show_proxy := use_proxy and outline_enabled and view_allows and outline_scale > 0.001

	for slot in _slots:
		var mat: Material = slot.get("material")
		if mat is ShaderMaterial and slot.has("outline_width_m"):
			var np_mat: Material = (mat as ShaderMaterial).next_pass
			if np_mat is ShaderMaterial:
				var bc: Vector3 = slot.get("base_outline_color", Vector3(0.09, 0.06, 0.08))
				_apply_outline_uniforms(np_mat as ShaderMaterial, float(slot.outline_width_m), bc, bool(slot.get("is_face", false)), (not use_proxy) and view_allows)

	for proxy in _outline_proxies:
		if is_instance_valid(proxy):
			proxy.visible = show_proxy
	for pm in _outline_proxy_mats:
		var om: ShaderMaterial = pm.mat
		if om != null:
			_apply_outline_uniforms(om, float(pm.base_width_m), pm.base_color as Vector3, bool(pm.is_face), use_proxy)


func _load_external_tex(base_dir: String, rel_path: Variant, ext_textures: Dictionary = {}) -> Texture2D:
	if rel_path == null or str(rel_path).is_empty():
		return null
	var rel_str := str(rel_path).replace("\\", "/")
	if not ext_textures.is_empty():
		if ext_textures.has(rel_str) and ext_textures[rel_str] is Texture2D:
			return ext_textures[rel_str] as Texture2D
		var base_name := rel_str.get_file()
		if ext_textures.has(base_name) and ext_textures[base_name] is Texture2D:
			return ext_textures[base_name] as Texture2D
	if base_dir.is_empty():
		return null
	var full := base_dir.path_join(rel_str)
	if _tex_cache.has(full):
		return _tex_cache[full]
	if not FileAccess.file_exists(full):
		return null
	var img := Image.load_from_file(full)
	if img == null or img.is_empty():
		return null
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[full] = tex
	return tex


func _vec3_from_arr(arr: Variant, fallback: Vector3) -> Vector3:
	if arr is Array and arr.size() == 3:
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return fallback


func _index_manifest_materials(manifest: Dictionary) -> Dictionary:
	var by_name: Dictionary = {}
	var mats: Variant = manifest.get("materials", [])
	if mats is Array:
		for m in mats:
			if m is Dictionary:
				var n := str(m.get("name", ""))
				if not n.is_empty():
					by_name[n.to_lower()] = m
				var on := str(m.get("orig_name", ""))
				if not on.is_empty() and not by_name.has(on.to_lower()):
					by_name[on.to_lower()] = m
	return by_name


func _lookup_entry(by_name: Dictionary, mat_name: String, surface_name: String) -> Dictionary:
	var candidates := [mat_name, surface_name]
	for raw_v in candidates:
		var raw: String = str(raw_v)
		if raw.is_empty():
			continue
		var low: String = raw.to_lower()
		if by_name.has(low):
			return by_name[low]
		var stripped: String = low.trim_suffix("_0").trim_suffix("_1")
		var re_idx: int = low.rfind(".")
		if re_idx > 0:
			stripped = low.substr(0, re_idx)
			if by_name.has(stripped):
				return by_name[stripped]
		for k_v in by_name.keys():
			var k: String = str(k_v)
			if low.begins_with(k) and (low.length() == k.length() or low[k.length()] == "_" or low[k.length()] == "."):
				return by_name[k]
	return {}


func _auto_classify_role(mat_name: String) -> Dictionary:
	var low := mat_name.to_lower()
	var is_alpha := low.contains("lash") or low.contains("blush") or low.contains("highlight") or low.contains("lens") or low.contains("bandaid") or low.contains("brow")
	var is_skin := low.contains("face") or low.contains("skin") or low.contains("neck") or low.contains("body") or low.contains("head")
	var is_eye := low.contains("eye") or low.contains("iris") or low.contains("pupil")
	return {
		"is_skin": is_skin,
		"use_alpha": is_alpha,
		"alpha_mode": "blend" if is_alpha else "opaque",
		"alpha_scissor": 0.0,
		"has_outline": (not is_alpha) and (not is_eye),
		"outline_width_m": 0.0018,
		"outline_color": [0.09, 0.06, 0.08],
		"shadow_tint": [0.91, 0.77, 0.74] if is_skin else [0.74, 0.70, 0.81],
		"diffuse_alpha": 1.0,
	}


func _build_material(source: Material, entry: Dictionary, lighting: Dictionary, defaults: Dictionary, base_dir: String, ext_textures: Dictionary = {}) -> Dictionary:
	var albedo_tex: Texture2D = null
	var albedo_color := Color.WHITE
	if source is BaseMaterial3D:
		albedo_tex = (source as BaseMaterial3D).albedo_texture
		albedo_color = (source as BaseMaterial3D).albedo_color

	if style == ShaderStyle.RAW_PBR:
		return {"material": source, "outline_width_m": 0.0, "outline_color": Vector3(0.09, 0.06, 0.08), "albedo_tex": albedo_tex, "clip_tex": null}

	var is_alpha := bool(entry.get("use_alpha", false))
	var alpha_scissor := float(entry.get("alpha_scissor", 0.0))
	var alpha_mode := str(entry.get("alpha_mode", "blend" if is_alpha else "opaque")).to_lower()
	var is_cutout := is_alpha and (alpha_mode == "scissor" or alpha_scissor > 0.0)
	var clip_tex: Texture2D = null
	var sh_mat := ShaderMaterial.new()

	if style == ShaderStyle.FORTLAB_4TONE and not is_alpha:
		sh_mat.shader = SHADER_ANIME_4TONE
		if albedo_tex:
			sh_mat.set_shader_parameter("albedo_tex", albedo_tex)
		sh_mat.set_shader_parameter("ml_base_color", albedo_color)
	elif style == ShaderStyle.FORTLAB_MTOON and not is_alpha:
		sh_mat.shader = SHADER_VRM_MTOON
		if albedo_tex:
			sh_mat.set_shader_parameter("albedo_tex", albedo_tex)
		sh_mat.set_shader_parameter("ml_lit_color", albedo_color)
	else:
		var is_double_sided := bool(entry.get("double_sided", defaults.get("double_sided_default", true)))
		if is_cutout:
			sh_mat.shader = SHADER_TOON if is_double_sided else SHADER_TOON_CULL_BACK
		elif is_alpha:
			sh_mat.shader = SHADER_TOON_ALPHA
		else:
			sh_mat.shader = SHADER_TOON if is_double_sided else SHADER_TOON_CULL_BACK
		if albedo_tex:
			sh_mat.set_shader_parameter("albedo_tex", albedo_tex)
		sh_mat.set_shader_parameter("albedo_color", Color(albedo_color.r, albedo_color.g, albedo_color.b, albedo_color.a if is_alpha else 1.0))

		var is_skin := bool(entry.get("is_skin", false))
		var default_st := _vec3_from_arr(defaults.get("shadow_tint_skin" if is_skin else "shadow_tint_other"), Vector3(0.91, 0.77, 0.74) if is_skin else Vector3(0.74, 0.70, 0.81))
		var st := _vec3_from_arr(entry.get("shadow_tint"), default_st)
		sh_mat.set_shader_parameter("shadow_tint", st)

		var shadow_tex := _load_external_tex(base_dir, entry.get("shadow_tex"), ext_textures)
		sh_mat.set_shader_parameter("use_shadow_tex", shadow_tex != null)
		if shadow_tex != null:
			sh_mat.set_shader_parameter("shadow_tex", shadow_tex)

		var em_tex := _load_external_tex(base_dir, entry.get("emissive_tex"), ext_textures)
		sh_mat.set_shader_parameter("use_emissive_tex", em_tex != null)
		if em_tex != null:
			sh_mat.set_shader_parameter("emissive_tex", em_tex)

		if is_cutout:
			var sc_val := alpha_scissor if alpha_scissor > 0.0 else 0.5
			clip_tex = _load_external_tex(base_dir, entry.get("clip_tex"), ext_textures)
			sh_mat.set_shader_parameter("use_alpha_scissor", true)
			sh_mat.set_shader_parameter("use_clip_tex", clip_tex != null)
			if clip_tex != null:
				sh_mat.set_shader_parameter("clip_tex", clip_tex)
			sh_mat.set_shader_parameter("alpha_scissor", sc_val)
		elif is_alpha:
			sh_mat.set_shader_parameter("diffuse_alpha", float(entry.get("diffuse_alpha", 1.0)))
			clip_tex = _load_external_tex(base_dir, entry.get("clip_tex"), ext_textures)
			sh_mat.set_shader_parameter("use_clip_tex", clip_tex != null)
			if clip_tex != null:
				sh_mat.set_shader_parameter("clip_tex", clip_tex)
			sh_mat.set_shader_parameter("alpha_scissor", 0.0)
			sh_mat.render_priority = mini(127, 1 + _alpha_order)
			_alpha_order += 1
		else:
			sh_mat.set_shader_parameter("use_alpha_scissor", false)

		sh_mat.set_shader_parameter("key_dir_world", _vec3_from_arr(lighting.get("key_dir_godot"), Studio.DEFAULT_KEY_DIR))
		sh_mat.set_shader_parameter("key_energy", float(lighting.get("key_energy", 3.0)))
		sh_mat.set_shader_parameter("key_color", _vec3_from_arr(lighting.get("key_color"), Vector3(1.0, 0.98, 0.95)))
		sh_mat.set_shader_parameter("fill_dir_world", _vec3_from_arr(lighting.get("fill_dir_godot"), Studio.DEFAULT_FILL_DIR))
		sh_mat.set_shader_parameter("fill_energy", float(lighting.get("fill_energy", 0.65)))
		sh_mat.set_shader_parameter("fill_color", _vec3_from_arr(lighting.get("fill_color"), Vector3(0.82, 0.88, 1.0)))
		sh_mat.set_shader_parameter("world_ambient_linear", _vec3_from_arr(lighting.get("world_ambient_linear"), Vector3(0.104, 0.1235, 0.156)))

		sh_mat.set_shader_parameter("ramp_lo", float(defaults.get("ramp_lo", 0.44)))
		sh_mat.set_shader_parameter("ramp_hi", float(defaults.get("ramp_hi", 0.49)))
		sh_mat.set_shader_parameter("rim_blend", float(defaults.get("rim_blend", 0.35)))
		sh_mat.set_shader_parameter("rim_lo", float(defaults.get("rim_lo", 0.77)))
		sh_mat.set_shader_parameter("rim_hi", float(defaults.get("rim_hi", 0.91)))
		sh_mat.set_shader_parameter("rim_strength", float(defaults.get("rim_strength", 0.14)))
		sh_mat.set_shader_parameter("shadow_receive_weight", shadow_receive_weight)
		sh_mat.set_shader_parameter("key_enabled_weight", 1.0 if key_enabled else 0.0)
		sh_mat.set_shader_parameter("sky_enabled_weight", 1.0 if sky_enabled else 0.0)

	var outline_w := 0.0
	var out_col := _vec3_from_arr(entry.get("outline_color", defaults.get("outline_color")), Vector3(0.09, 0.06, 0.08))
	if bool(entry.get("has_outline", false)) and not is_alpha and style != ShaderStyle.RAW_PBR:
		outline_w = float(entry.get("outline_width_m", defaults.get("outline_width_m", 0.0018)))
		if outline_w > 0.0:
			var out_mat := ShaderMaterial.new()
			out_mat.shader = SHADER_OUTLINE
			out_mat.set_shader_parameter("outline_width_m", outline_w * outline_scale if outline_enabled else 0.0)
			out_mat.set_shader_parameter("outline_color", out_col)
			out_mat.set_shader_parameter("use_vertex_mask", false)
			sh_mat.next_pass = out_mat

	return {"material": sh_mat, "outline_width_m": outline_w, "outline_color": out_col, "albedo_tex": albedo_tex, "clip_tex": clip_tex}


func apply(manifest_override: Dictionary = {}, ext_textures: Dictionary = {}) -> int:
	last_error = ""
	var root := get_node_or_null(target)
	if root == null:
		last_error = "Missing target: " + str(target)
		return 0

	var manifest := manifest_override
	var base_dir := ""
	if manifest.is_empty() and not manifest_path.is_empty():
		if not FileAccess.file_exists(manifest_path):
			last_error = "Manifest not found: " + manifest_path
			return 0
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
		if not (parsed is Dictionary):
			last_error = "Invalid manifest JSON: " + manifest_path
			return 0
		manifest = parsed
		base_dir = manifest_path.get_base_dir()
	elif not manifest_path.is_empty():
		base_dir = manifest_path.get_base_dir()

	var by_name := _index_manifest_materials(manifest)
	var lighting: Dictionary = manifest.get("lighting", {})
	var defaults: Dictionary = manifest.get("shader_defaults", {})

	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.push_front(root)

	var pending: Array[Dictionary] = []
	var needs_double_sided_shadow: Dictionary = {}
	var per_instance_surfaces: Dictionary = {}
	var part_counters := {}

	var default_skin_st := _vec3_from_arr(defaults.get("shadow_tint_skin"), Vector3(0.91, 0.78, 0.75))
	var default_other_st := _vec3_from_arr(defaults.get("shadow_tint_other"), Vector3(0.74, 0.70, 0.81))
	var default_ramp_lo := float(defaults.get("ramp_lo", 0.44))
	var default_ramp_hi := float(defaults.get("ramp_hi", 0.49))

	var primary_face_vol := -1.0
	var primary_world_center := Vector3(0.0, 1.45, 0.0)
	var primary_world_radii := Vector3(0.09, 0.10, 0.07)
	var has_primary_face := false

	var has_hair_box := false
	var hair_world_box := AABB()

	_alpha_order = 0
	for mesh_node in meshes:
		var instance := mesh_node as MeshInstance3D
		if not instance.mesh or instance.material_override:
			continue
		if instance.name.ends_with("_OutlineProxy") or instance.name.ends_with("_RegionProxy") or instance.name.begins_with("SimMesh_"):
			continue
		var inst_surfs: Array = []
		for index in instance.mesh.get_surface_count():
			var source := instance.mesh.surface_get_material(index)
			var mat_name := source.resource_name if source else ""
			var surface_name := (instance.mesh as ArrayMesh).surface_get_name(index) if instance.mesh is ArrayMesh else ""
			var entry := _lookup_entry(by_name, mat_name, surface_name)
			if entry.is_empty():
				entry = _auto_classify_role(mat_name if not mat_name.is_empty() else surface_name)
			var built := _build_material(source, entry, lighting, defaults, base_dir, ext_textures)
			var mat: Material = built.material
			if mat != source:
				_set_view(mat)
			var is_alpha := bool(entry.get("use_alpha", false))
			var alpha_scissor := float(entry.get("alpha_scissor", 0.0))
			var alpha_mode := str(entry.get("alpha_mode", "blend" if is_alpha else "opaque")).to_lower()
			var is_cutout := is_alpha and (alpha_mode == "scissor" or alpha_scissor > 0.0)
			var is_double_sided := bool(entry.get("double_sided", defaults.get("double_sided_default", true)))
			if (not is_alpha or is_cutout) and (is_double_sided or is_cutout):
				needs_double_sided_shadow[instance] = true

			var is_face := _is_face_entry(entry, mat_name, surface_name)
			var is_hair := _is_hair_entry(entry, mat_name, surface_name)
			var is_eye := _is_eye_or_detail_entry(entry, mat_name, surface_name)
			var head_subrole := _classify_head_subrole(entry, mat_name, surface_name)
			var part_id := _compute_part_id(entry, mat_name, surface_name, is_face, is_hair, is_eye, part_counters)

			if is_face:
				var saabb := _compute_surface_aabb(instance.mesh, index)
				var vol := saabb.size.x * saabb.size.y * saabb.size.z
				if saabb.size != Vector3.ZERO and vol > primary_face_vol:
					primary_face_vol = vol
					has_primary_face = true
					var lc := saabb.position + saabb.size * 0.5
					var lr := saabb.size * 0.5
					if instance.is_inside_tree():
						primary_world_center = instance.global_transform * lc
						var sc := instance.global_transform.basis.get_scale()
						primary_world_radii = Vector3(maxf(0.005, lr.x * absf(sc.x)), maxf(0.005, lr.y * absf(sc.y)), maxf(0.005, lr.z * absf(sc.z)))
					else:
						primary_world_center = lc
						primary_world_radii = Vector3(maxf(0.005, lr.x), maxf(0.005, lr.y), maxf(0.005, lr.z))
			elif is_hair:
				var haabb := _compute_surface_aabb(instance.mesh, index)
				if haabb.size != Vector3.ZERO:
					var hmin := instance.global_transform * haabb.position if instance.is_inside_tree() else haabb.position
					var hmax := instance.global_transform * haabb.end if instance.is_inside_tree() else haabb.end
					var hb := AABB(hmin, Vector3.ZERO).expand(hmax)
					if not has_hair_box:
						hair_world_box = hb
						has_hair_box = true
					else:
						hair_world_box = hair_world_box.merge(hb)

			var is_skin := bool(entry.get("is_skin", false))
			var base_st := _vec3_from_arr(entry.get("shadow_tint"), default_skin_st if is_skin else default_other_st)
			var outline_w := float(built.outline_width_m)
			var s_info := {
				"is_face": is_face,
				"is_hair": is_hair,
				"is_eye": is_eye,
				"head_subrole": head_subrole,
				"is_alpha": is_alpha,
				"is_cutout": is_cutout,
				"is_soft_alpha": is_alpha and not is_cutout,
				"alpha_scissor": alpha_scissor if alpha_scissor > 0.0 else 0.5,
				"albedo_tex": built.albedo_tex,
				"clip_tex": built.clip_tex,
				"has_outline": bool(entry.get("has_outline", false)) and not is_alpha and outline_w > 0.0,
				"outline_width_m": outline_w,
				"outline_color": built.outline_color,
				"part_id": part_id,
			}
			inst_surfs.append(s_info)

			pending.append({
				"instance": instance,
				"orig_mesh": instance.mesh,
				"mesh": instance.mesh,
				"index": index,
				"material": mat,
				"outline_width_m": outline_w,
				"base_outline_color": built.outline_color,
				"is_alpha": is_alpha,
				"is_face": is_face,
				"is_hair": is_hair,
				"is_eye": is_eye,
				"head_subrole": head_subrole,
				"base_shadow_tint": base_st,
				"skin_shadow_tint": default_skin_st,
				"base_ramp_lo": default_ramp_lo,
				"base_ramp_hi": default_ramp_hi,
				"face_pivot_local": primary_world_center,
				"face_ellipsoid_radii": primary_world_radii,
				"face_forward_local": Vector3.BACK,
				"head_pivot_bone_local": Vector3.ZERO,
				"head_fwd_bone_local": Vector3.BACK,
				"hair_center_local": Vector3(0.0, 1.50, 0.0),
				"hair_up_local": Vector3.UP,
				"hair_center_bone_local": Vector3.ZERO,
				"hair_up_bone_local": Vector3.UP,
			})
		per_instance_surfaces[instance] = inst_surfs

	if pending.is_empty():
		last_error = "No mesh surfaces under " + str(root.name)
		return 0

	var head_info := _find_head_bone(root)
	_head_skeleton = head_info.skeleton
	_head_bone_idx = int(head_info.bone_idx)
	var has_head_xf := _head_skeleton != null and _head_bone_idx >= 0 and _head_skeleton.is_inside_tree()
	var head_bone_world := (_head_skeleton.global_transform * _head_skeleton.get_bone_global_pose(_head_bone_idx)) if has_head_xf else Transform3D.IDENTITY

	var hair_world_center := (hair_world_box.position + hair_world_box.size * 0.5) if has_hair_box else (primary_world_center + Vector3(0.0, 0.05, 0.0))

	if has_primary_face or has_hair_box:
		for slot in pending:
			var inst: MeshInstance3D = slot.instance
			var inv_xf := inst.global_transform.affine_inverse() if inst.is_inside_tree() else Transform3D.IDENTITY
			var sc := inst.global_transform.basis.get_scale() if inst.is_inside_tree() else Vector3.ONE
			if has_primary_face:
				slot["face_pivot_local"] = inv_xf * primary_world_center
				slot["face_ellipsoid_radii"] = Vector3(
					maxf(0.005, primary_world_radii.x / maxf(absf(sc.x), 0.001)),
					maxf(0.005, primary_world_radii.y / maxf(absf(sc.y), 0.001)),
					maxf(0.005, primary_world_radii.z / maxf(absf(sc.z), 0.001))
				)
				slot["face_forward_local"] = (inv_xf.basis * Vector3.BACK).normalized()
				if has_head_xf:
					var inv_bone := head_bone_world.affine_inverse()
					slot["head_pivot_bone_local"] = inv_bone * primary_world_center
					slot["head_fwd_bone_local"] = (inv_bone.basis * Vector3.BACK).normalized()
			slot["hair_center_local"] = inv_xf * hair_world_center
			slot["hair_up_local"] = (inv_xf.basis * Vector3.UP).normalized()
			if has_head_xf:
				var inv_bone_h := head_bone_world.affine_inverse()
				slot["hair_center_bone_local"] = inv_bone_h * hair_world_center
				slot["hair_up_bone_local"] = (inv_bone_h.basis * Vector3.UP).normalized()

	restore()
	# Re-assign head bone after restore() cleared it
	_head_skeleton = head_info.skeleton
	_head_bone_idx = int(head_info.bone_idx)

	var baked_by_inst: Dictionary = {}
	var new_proxies: Array[MeshInstance3D] = []
	var new_proxy_mats: Array[Dictionary] = []
	var new_region_specs: Array = []

	if style != ShaderStyle.RAW_PBR:
		var eye_y_pts: Array[float] = []
		var brow_y_pts: Array[float] = []
		var mouth_y_pts: Array[float] = []
		var neck_z_min := INF
		var neck_z_max := -INF
		var has_neck_z := false
		var rx_w := maxf(primary_world_radii.x, 0.005)
		var ry_w := maxf(primary_world_radii.y, 0.005)
		var rz_w := maxf(primary_world_radii.z, 0.005)
		for inst_v in per_instance_surfaces.keys():
			var ainst: MeshInstance3D = inst_v
			var asurfs: Array = per_instance_surfaces[ainst]
			var axf := ainst.global_transform if ainst.is_inside_tree() else Transform3D.IDENTITY
			for si in mini(asurfs.size(), ainst.mesh.get_surface_count()):
				var sr := int((asurfs[si] as Dictionary).get("head_subrole", 0))
				if sr != 4 and sr != 3 and sr != 5 and sr != 2:
					continue
				var sarr := ainst.mesh.surface_get_arrays(si)
				if sarr.size() <= Mesh.ARRAY_VERTEX or not (sarr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
					continue
				var sverts: PackedVector3Array = sarr[Mesh.ARRAY_VERTEX]
				for vi in sverts.size():
					var wp := axf * sverts[vi]
					var nx := (wp.x - primary_world_center.x) / rx_w
					var ny := (wp.y - primary_world_center.y) / ry_w
					var nz := (wp.z - primary_world_center.z) / rz_w
					if sr == 4 and absf(nx) < 1.5 and absf(ny) < 1.5 and absf(nz) < 1.6:
						eye_y_pts.append(ny)
					elif sr == 3 and absf(nx) < 1.5 and ny > -0.60 and ny < 0.45 and absf(nz) < 1.6:
						brow_y_pts.append(ny)
					elif sr == 5 and absf(nx) < 1.0 and ny > -1.2 and ny < 0.2 and nz > -0.2 and nz < 1.8:
						mouth_y_pts.append(ny)
					elif sr == 2 and ny > -1.75 and ny < -1.00 and absf(nx) < 0.55 and absf(nz) < 2.2:
						if not has_neck_z:
							neck_z_min = nz
							neck_z_max = nz
							has_neck_z = true
						else:
							neck_z_min = minf(neck_z_min, nz)
							neck_z_max = maxf(neck_z_max, nz)
		var raw_eye_ny := _median_float(eye_y_pts, _median_float(brow_y_pts, 0.06))
		var eye_ny := clampf(raw_eye_ny, -0.30, 0.45)
		var mouth_low: Array[float] = []
		for mv in mouth_y_pts:
			if mv < (eye_ny - 0.30) and mv > -0.95:
				mouth_low.append(mv)
		var mouth_fb := minf(-0.44, eye_ny - 0.36)
		var mouth_ny := clampf(_median_float(mouth_low, mouth_fb), -0.82, eye_ny - 0.28)
		var neck_cz := (0.5 * (neck_z_min + neck_z_max)) if has_neck_z else -0.35
		var face_anchors := {
			"eye_ny": eye_ny,
			"mouth_ny": mouth_ny,
			"nose_ny": 0.55 * eye_ny + 0.45 * mouth_ny,
			"neck_cz": neck_cz,
		}
		_face_region_anchors = Vector4(eye_ny, mouth_ny, 0.55 * eye_ny + 0.45 * mouth_ny, neck_cz)

		for inst_v in per_instance_surfaces.keys():
			var inst: MeshInstance3D = inst_v
			var surfs: Array = per_instance_surfaces[inst]
			var inv_xf := inst.global_transform.affine_inverse() if inst.is_inside_tree() else Transform3D.IDENTITY
			var sc := inst.global_transform.basis.get_scale() if inst.is_inside_tree() else Vector3.ONE
			var fp_l := inv_xf * primary_world_center
			var fr_l := Vector3(
				maxf(0.005, primary_world_radii.x / maxf(absf(sc.x), 0.001)),
				maxf(0.005, primary_world_radii.y / maxf(absf(sc.y), 0.001)),
				maxf(0.005, primary_world_radii.z / maxf(absf(sc.z), 0.001))
			)
			var ff_l := (inv_xf.basis * Vector3.BACK).normalized()
			var baked := MeshBaker.bake_instance_mesh(inst.mesh, surfs, fp_l, fr_l, ff_l, face_anchors)
			var baked_mesh: ArrayMesh = baked.get("baked_mesh")
			if baked_mesh != null:
				_orig_mesh_prev[inst] = inst.mesh
				inst.mesh = baked_mesh
				baked_by_inst[inst] = baked_mesh
				new_region_specs.append({
					"instance": inst,
					"baked_mesh": baked_mesh,
					"surfaces": surfs,
				})
			var proxy_mesh: ArrayMesh = baked.get("outline_proxy_mesh")
			var proxy_surfs: Array = baked.get("outline_proxy_surfaces", [])
			if proxy_mesh != null and inst.get_parent() != null:
				var proxy := MeshInstance3D.new()
				proxy.name = inst.name + "_OutlineProxy"
				proxy.mesh = proxy_mesh
				proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				proxy.transform = inst.transform
				if inst.skin != null:
					proxy.skin = inst.skin
				if not str(inst.skeleton).is_empty():
					var sk_n := inst.get_node_or_null(inst.skeleton)
					if sk_n != null:
						proxy.skeleton = inst.skeleton
				proxy.visible = false
				inst.get_parent().add_child(proxy)
				var inv_bone_p := head_bone_world.affine_inverse() if has_head_xf else Transform3D.IDENTITY
				for psi in proxy_mesh.get_surface_count():
					var pinfo: Dictionary = proxy_surfs[psi] if psi < proxy_surfs.size() else {}
					var om := ShaderMaterial.new()
					om.shader = SHADER_OUTLINE
					om.set_shader_parameter("use_vertex_mask", true)
					om.set_shader_parameter("face_pivot_local", fp_l)
					om.set_shader_parameter("face_ellipsoid_radii", fr_l)
					proxy.set_surface_override_material(psi, om)
					new_proxy_mats.append({
						"mat": om,
						"instance": proxy,
						"base_width_m": float(pinfo.get("outline_width_m", defaults.get("outline_width_m", 0.0018))),
						"base_color": pinfo.get("outline_color", Vector3(0.09, 0.06, 0.08)),
						"is_face": bool(pinfo.get("is_face", false)),
						"head_pivot_bone_local": (inv_bone_p * primary_world_center) if has_head_xf else Vector3.ZERO,
					})
				new_proxies.append(proxy)

	for slot in pending:
		var inst: MeshInstance3D = slot.instance
		if baked_by_inst.has(inst):
			slot.mesh = baked_by_inst[inst]
		slot.previous = inst.get_surface_override_material(slot.index)
		if style != ShaderStyle.RAW_PBR:
			inst.set_surface_override_material(slot.index, slot.material)
		else:
			inst.set_surface_override_material(slot.index, null)

	if style != ShaderStyle.RAW_PBR:
		for inst_v in needs_double_sided_shadow.keys():
			var ds_inst: MeshInstance3D = inst_v
			_cast_shadow_prev[ds_inst] = ds_inst.cast_shadow
			ds_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED

	_slots = pending
	_outline_proxies = new_proxies
	_outline_proxy_mats = new_proxy_mats
	_region_proxy_specs = new_region_specs
	_sync_light_weights()
	_sync_face_toon_state()
	_sync_cartoon_guide_state()
	_sync_outline_state()
	return _slots.size()


func restore() -> void:
	for proxy in _outline_proxies:
		if is_instance_valid(proxy):
			proxy.visible = false
			if proxy.get_parent() != null:
				proxy.get_parent().remove_child(proxy)
			proxy.queue_free()
	_outline_proxies.clear()
	_outline_proxy_mats.clear()
	_region_proxy_specs.clear()

	for inst_v in _cast_shadow_prev.keys():
		if is_instance_valid(inst_v):
			(inst_v as MeshInstance3D).cast_shadow = _cast_shadow_prev[inst_v]
	_cast_shadow_prev.clear()

	for slot in _slots:
		if not is_instance_valid(slot.instance):
			continue
		var instance: MeshInstance3D = slot.instance
		if instance.mesh != slot.mesh:
			continue
		if slot.index < instance.mesh.get_surface_count():
			var cur := instance.get_surface_override_material(slot.index)
			if cur == slot.material or (style == ShaderStyle.RAW_PBR and cur == null):
				instance.set_surface_override_material(slot.index, slot.previous)

	for inst_v in _orig_mesh_prev.keys():
		if is_instance_valid(inst_v):
			(inst_v as MeshInstance3D).mesh = _orig_mesh_prev[inst_v]
	_orig_mesh_prev.clear()

	_slots.clear()
	_head_skeleton = null
	_head_bone_idx = -1
