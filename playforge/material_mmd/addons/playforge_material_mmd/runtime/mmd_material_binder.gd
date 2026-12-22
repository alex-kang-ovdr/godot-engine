class_name MmdMaterialBinder
extends Node
## Applies instance-local MMD/Cartoon shader overrides with clean rollback.
## Patterned on UnrealMaterialBinder (Godot-UnrealMaterial).

enum ShaderStyle { BLENDER_PARITY, RAW_PBR, FORTLAB_4TONE, FORTLAB_MTOON }
enum View { LIT, ALBEDO, LIGHTING, DETAIL }
enum FaceToonPreset { OFF_PARITY, ANIME_SOFT_ELLIPSOID, ANIME_CYLINDRICAL_CLEAN, ANIME_SPHERICAL_SSS }

const Studio := preload("mmd_studio.gd")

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
@export_range(0, 3) var face_normal_mode := 0:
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

var last_error := ""
var _slots: Array[Dictionary] = []
var _tex_cache: Dictionary = {}
var _cast_shadow_prev: Dictionary = {}
var _alpha_order := 0
var _head_skeleton: Skeleton3D = null
var _head_bone_idx := -1
var _in_preset_apply := false


func _ready() -> void:
	if apply_on_ready and apply() == 0:
		push_warning("MMD Material: " + last_error)


func _process(_delta: float) -> void:
	if _head_skeleton == null or _head_bone_idx < 0 or not is_instance_valid(_head_skeleton):
		return
	if face_normal_mode == 0 and face_mouth_lift <= 0.001 and not face_mouth_outline_suppress:
		return
	if not _head_skeleton.is_inside_tree():
		return
	var bone_world := _head_skeleton.global_transform * _head_skeleton.get_bone_global_pose(_head_bone_idx)
	for slot in _slots:
		if not bool(slot.get("is_face", false)):
			continue
		var inst: MeshInstance3D = slot.get("instance")
		if not is_instance_valid(inst) or not inst.is_inside_tree():
			continue
		var mat: Material = slot.get("material")
		if not _is_parity_shader(mat):
			continue
		var piv_b: Vector3 = slot.get("head_pivot_bone_local", Vector3.ZERO)
		var fwd_b: Vector3 = slot.get("head_fwd_bone_local", Vector3.BACK)
		var inv_xf := inst.global_transform.affine_inverse()
		var piv_l := inv_xf * (bone_world * piv_b)
		var fwd_l := (inv_xf.basis * (bone_world.basis * fwd_b)).normalized()
		var sm := mat as ShaderMaterial
		sm.set_shader_parameter("face_pivot_local", piv_l)
		sm.set_shader_parameter("face_forward_local", fwd_l)
		if sm.next_pass is ShaderMaterial:
			(sm.next_pass as ShaderMaterial).set_shader_parameter("face_pivot_local", piv_l)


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


func _is_face_entry(entry: Dictionary, mat_name: String, surface_name: String) -> bool:
	if bool(entry.get("use_alpha", false)):
		return false
	if str(entry.get("role", "")).to_lower() == "face":
		return true
	var combined := (str(entry.get("orig_name", "")) + " " + mat_name + " " + surface_name).to_lower()
	for ex in ["blush", "脸红", "cheek", "face01", "eye", "lash", "brow", "mouth", "morth", "tongue", "teeth", "lens", "neck", "body", "hair", "cloth"]:
		if combined.contains(ex):
			return false
	for inc in ["face", "脸", "颜", "顔"]:
		if combined.contains(inc):
			return true
	return false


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


func _sync_outline_state() -> void:
	for slot in _slots:
		var mat: Material = slot.get("material")
		if mat is ShaderMaterial and slot.has("outline_width_m"):
			var np_mat: Material = (mat as ShaderMaterial).next_pass
			if np_mat is ShaderMaterial:
				var w := float(slot.outline_width_m) * outline_scale if outline_enabled else 0.0
				(np_mat as ShaderMaterial).set_shader_parameter("outline_width_m", w)


func _load_external_tex(base_dir: String, rel_path: Variant) -> Texture2D:
	if rel_path == null or str(rel_path).is_empty():
		return null
	var full := base_dir.path_join(str(rel_path))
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
		# Prefix fallback for glTF material suffixing like Mat_Face_001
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


func _build_material(source: Material, entry: Dictionary, lighting: Dictionary, defaults: Dictionary, base_dir: String) -> Dictionary:
	var albedo_tex: Texture2D = null
	var albedo_color := Color.WHITE
	if source is BaseMaterial3D:
		albedo_tex = (source as BaseMaterial3D).albedo_texture
		albedo_color = (source as BaseMaterial3D).albedo_color

	if style == ShaderStyle.RAW_PBR:
		return {"material": source, "outline_width_m": 0.0}

	var is_alpha := bool(entry.get("use_alpha", false))
	var alpha_scissor := float(entry.get("alpha_scissor", 0.0))
	var alpha_mode := str(entry.get("alpha_mode", "blend" if is_alpha else "opaque")).to_lower()
	var is_cutout := is_alpha and (alpha_mode == "scissor" or alpha_scissor > 0.0)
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

		var shadow_tex := _load_external_tex(base_dir, entry.get("shadow_tex"))
		sh_mat.set_shader_parameter("use_shadow_tex", shadow_tex != null)
		if shadow_tex != null:
			sh_mat.set_shader_parameter("shadow_tex", shadow_tex)

		var em_tex := _load_external_tex(base_dir, entry.get("emissive_tex"))
		sh_mat.set_shader_parameter("use_emissive_tex", em_tex != null)
		if em_tex != null:
			sh_mat.set_shader_parameter("emissive_tex", em_tex)

		if is_cutout:
			var sc_val := alpha_scissor if alpha_scissor > 0.0 else 0.5
			var clip_tex := _load_external_tex(base_dir, entry.get("clip_tex"))
			sh_mat.set_shader_parameter("use_alpha_scissor", true)
			sh_mat.set_shader_parameter("use_clip_tex", clip_tex != null)
			if clip_tex != null:
				sh_mat.set_shader_parameter("clip_tex", clip_tex)
			sh_mat.set_shader_parameter("alpha_scissor", sc_val)
		elif is_alpha:
			sh_mat.set_shader_parameter("diffuse_alpha", float(entry.get("diffuse_alpha", 1.0)))
			var clip_tex := _load_external_tex(base_dir, entry.get("clip_tex"))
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
	if bool(entry.get("has_outline", false)) and not is_alpha and style != ShaderStyle.RAW_PBR:
		outline_w = float(entry.get("outline_width_m", defaults.get("outline_width_m", 0.0018)))
		if outline_w > 0.0:
			var out_mat := ShaderMaterial.new()
			out_mat.shader = SHADER_OUTLINE
			out_mat.set_shader_parameter("outline_width_m", outline_w * outline_scale if outline_enabled else 0.0)
			out_mat.set_shader_parameter("outline_color", _vec3_from_arr(entry.get("outline_color", defaults.get("outline_color")), Vector3(0.09, 0.06, 0.08)))
			out_mat.set_shader_parameter("use_vertex_mask", false)
			sh_mat.next_pass = out_mat

	return {"material": sh_mat, "outline_width_m": outline_w}


func apply(manifest_override: Dictionary = {}) -> int:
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
	var default_skin_st := _vec3_from_arr(defaults.get("shadow_tint_skin"), Vector3(0.91, 0.78, 0.75))
	var default_other_st := _vec3_from_arr(defaults.get("shadow_tint_other"), Vector3(0.74, 0.70, 0.81))
	var default_ramp_lo := float(defaults.get("ramp_lo", 0.44))
	var default_ramp_hi := float(defaults.get("ramp_hi", 0.49))
	var primary_face_vol := -1.0
	var primary_world_center := Vector3(0.0, 1.45, 0.0)
	var primary_world_radii := Vector3(0.09, 0.10, 0.07)
	var has_primary_face := false
	_alpha_order = 0
	for mesh_node in meshes:
		var instance := mesh_node as MeshInstance3D
		if not instance.mesh or instance.material_override:
			continue
		for index in instance.mesh.get_surface_count():
			var source := instance.mesh.surface_get_material(index)
			var mat_name := source.resource_name if source else ""
			var surface_name := (instance.mesh as ArrayMesh).surface_get_name(index) if instance.mesh is ArrayMesh else ""
			var entry := _lookup_entry(by_name, mat_name, surface_name)
			if entry.is_empty():
				entry = _auto_classify_role(mat_name if not mat_name.is_empty() else surface_name)
			var built := _build_material(source, entry, lighting, defaults, base_dir)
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
			var is_skin := bool(entry.get("is_skin", false))
			var base_st := _vec3_from_arr(entry.get("shadow_tint"), default_skin_st if is_skin else default_other_st)
			pending.append({
				"instance": instance,
				"mesh": instance.mesh,
				"index": index,
				"material": mat,
				"outline_width_m": float(built.outline_width_m),
				"is_alpha": is_alpha,
				"is_face": is_face,
				"base_shadow_tint": base_st,
				"skin_shadow_tint": default_skin_st,
				"base_ramp_lo": default_ramp_lo,
				"base_ramp_hi": default_ramp_hi,
				"face_pivot_local": primary_world_center,
				"face_ellipsoid_radii": primary_world_radii,
				"face_forward_local": Vector3.BACK,
				"head_pivot_bone_local": Vector3.ZERO,
				"head_fwd_bone_local": Vector3.BACK,
			})

	if pending.is_empty():
		last_error = "No mesh surfaces under " + str(root.name)
		return 0

	var head_info := _find_head_bone(root)
	_head_skeleton = head_info.skeleton
	_head_bone_idx = int(head_info.bone_idx)
	var has_head_xf := has_primary_face and _head_skeleton != null and _head_bone_idx >= 0 and _head_skeleton.is_inside_tree()
	var head_bone_world := (_head_skeleton.global_transform * _head_skeleton.get_bone_global_pose(_head_bone_idx)) if has_head_xf else Transform3D.IDENTITY
	if has_primary_face:
		for slot in pending:
			if not bool(slot.is_face):
				continue
			var inst: MeshInstance3D = slot.instance
			if inst.is_inside_tree():
				var inv_xf := inst.global_transform.affine_inverse()
				var sc := inst.global_transform.basis.get_scale()
				slot["face_pivot_local"] = inv_xf * primary_world_center
				slot["face_ellipsoid_radii"] = Vector3(
					maxf(0.005, primary_world_radii.x / maxf(absf(sc.x), 0.001)),
					maxf(0.005, primary_world_radii.y / maxf(absf(sc.y), 0.001)),
					maxf(0.005, primary_world_radii.z / maxf(absf(sc.z), 0.001)),
				)
				slot["face_forward_local"] = (inv_xf.basis * Vector3.BACK).normalized()
			else:
				slot["face_pivot_local"] = primary_world_center
				slot["face_ellipsoid_radii"] = primary_world_radii
				slot["face_forward_local"] = Vector3.BACK
			if has_head_xf:
				var inv_bone := head_bone_world.affine_inverse()
				slot["head_pivot_bone_local"] = inv_bone * primary_world_center
				slot["head_fwd_bone_local"] = (inv_bone.basis * Vector3.BACK).normalized()

	restore()
	for slot in pending:
		var inst: MeshInstance3D = slot.instance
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
	_sync_light_weights()
	_sync_face_toon_state()
	return _slots.size()


func restore() -> void:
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
	_slots.clear()
	_head_skeleton = null
	_head_bone_idx = -1
