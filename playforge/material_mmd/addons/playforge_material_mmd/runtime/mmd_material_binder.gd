class_name MmdMaterialBinder
extends Node
## Applies instance-local MMD/Cartoon shader overrides with clean rollback.
## Patterned on UnrealMaterialBinder (Godot-UnrealMaterial).

enum ShaderStyle { BLENDER_PARITY, RAW_PBR, FORTLAB_4TONE, FORTLAB_MTOON }
enum View { LIT, ALBEDO, LIGHTING, DETAIL }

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

var last_error := ""
var _slots: Array[Dictionary] = []
var _tex_cache: Dictionary = {}
var _cast_shadow_prev: Dictionary = {}
var _alpha_order := 0


func _ready() -> void:
	if apply_on_ready and apply() == 0:
		push_warning("MMD Material: " + last_error)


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
			pending.append({
				"instance": instance,
				"mesh": instance.mesh,
				"index": index,
				"material": mat,
				"outline_width_m": float(built.outline_width_m),
				"is_alpha": is_alpha,
			})

	if pending.is_empty():
		last_error = "No mesh surfaces under " + str(root.name)
		return 0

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
