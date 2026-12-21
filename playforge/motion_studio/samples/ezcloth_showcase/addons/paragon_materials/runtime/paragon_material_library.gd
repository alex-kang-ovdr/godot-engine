class_name ParagonMaterialLibrary
extends RefCounted

const SHADER_PATHS := {
	"layered_pbr": "res://addons/paragon_materials/shaders/paragon_layered_pbr.gdshader",
	"skin": "res://addons/paragon_materials/shaders/paragon_skin.gdshader",
	"hair": "res://addons/paragon_materials/shaders/paragon_hair.gdshader",
	"eye": "res://addons/paragon_materials/shaders/paragon_eye.gdshader",
	"eyelash": "res://addons/paragon_materials/shaders/paragon_eyelash.gdshader",
}

const CHANNEL_MAP := {
	"M1.R": 0,
	"M1.G": 1,
	"M1.B": 2,
	"M1.A": 3,
	"M2.R": 4,
	"M2.G": 5,
	"M2.B": 6,
	"M2.A": 7,
	"RGB.R": 8,
	"RGB.G": 9,
	"RGB.B": 10,
}

const SHARED_DETAIL_BINDINGS := {
	"layered_pbr": {
		"tex_detail_wool_n": "T_Whool01_N.png",
		"tex_detail_fabric_n": "T_FineFabric01_N.png",
		"tex_detail_leather_n": "T_ML_FineLeather01_N.png",
		"tex_detail_metal_n": "T_Metal_SandCast_Med_N.png",
	},
	"skin": {
		"tex_pore_normal": "T_Pore_Normals2.png",
		"tex_pore_spec": "T_Pore_Specular.png",
	},
}

var _shaders := {}
var _textures := {}
var _shared_textures := {}
var _materials := {}
var last_error := ""

func _ensure_shaders() -> bool:
	if _shaders.size() == SHADER_PATHS.size():
		return true
	_shaders.clear()
	for key in SHADER_PATHS.keys():
		var path: String = SHADER_PATHS[key]
		if not ResourceLoader.exists(path):
			last_error = "Missing Paragon shader: " + path
			return false
		var sh := load(path) as Shader
		if sh == null:
			last_error = "Failed to load Paragon shader: " + path
			return false
		_shaders[key] = sh
	return true

func _load_texture(base_dir: String, filename: String, is_shared := false) -> Texture2D:
	if filename.is_empty():
		return null
	var full_path := base_dir.path_join(filename)
	if is_shared and _shared_textures.has(full_path):
		return _shared_textures[full_path]
	if _textures.has(full_path):
		return _textures[full_path]
	var abs_path := ProjectSettings.globalize_path(full_path) if full_path.begins_with("res://") else full_path
	if not FileAccess.file_exists(abs_path):
		if is_shared:
			return null
		last_error = "Missing texture file: " + abs_path
		push_warning(last_error)
		return null
	var img := Image.load_from_file(abs_path)
	if img == null or img.is_empty():
		if is_shared:
			return null
		last_error = "Failed to decode texture: " + abs_path
		push_warning(last_error)
		return null
	if not img.is_compressed() and not img.has_mipmaps():
		img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	if is_shared:
		_shared_textures[full_path] = tex
	else:
		_textures[full_path] = tex
	return tex

static func _linear_to_shader_color(arr: Array) -> Color:
	var c := Color(
		clampf(float(arr[0]), 0.0, 1.0),
		clampf(float(arr[1]), 0.0, 1.0),
		clampf(float(arr[2]), 0.0, 1.0),
		1.0
	)
	# Both gl_compatibility (scene.glsl:2439) and Forward+/Mobile expect sRGB in ALBEDO / source_color.
	return c.linear_to_srgb()

static func _as_vec4(arr: Array) -> Vector4:
	return Vector4(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3]))

func load_from_manifest(manifest_path: String) -> bool:
	last_error = ""
	_materials.clear()
	_textures.clear()
	if not _ensure_shaders():
		return false
	var abs_manifest := ProjectSettings.globalize_path(manifest_path) if manifest_path.begins_with("res://") else manifest_path
	if not FileAccess.file_exists(abs_manifest):
		last_error = "Missing Paragon material manifest: " + abs_manifest
		return false
	var text := FileAccess.get_file_as_string(abs_manifest)
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary or not parsed.has("materials"):
		last_error = "Invalid Paragon material manifest JSON: " + abs_manifest
		return false

	var base_dir := manifest_path.get_base_dir()
	var shared_dir := base_dir.get_base_dir().path_join("_shared")
	var mats_dict: Dictionary = parsed.materials
	var use_linear_flag: bool = bool(parsed.get("linearColors", true))

	for section_name in mats_dict.keys():
		var spec: Dictionary = mats_dict[section_name]
		var shader_key := str(spec.get("shader", "layered_pbr"))
		if not _shaders.has(shader_key):
			last_error = "Unknown shader key '%s' for section %s" % [shader_key, section_name]
			return false
		var mat := ShaderMaterial.new()
		mat.shader = _shaders[shader_key]

		var tex_dict: Dictionary = spec.get("textures", {})
		for uniform_name in tex_dict.keys():
			var fname := str(tex_dict[uniform_name])
			var tex := _load_texture(base_dir, fname, false)
			if tex != null:
				mat.set_shader_parameter(uniform_name, tex)
				mat.set_shader_parameter("use_" + uniform_name, true)

		# Auto-bind shared UE4 Global MaterialLayer detail textures unless explicitly overridden
		if SHARED_DETAIL_BINDINGS.has(shader_key):
			var shared_map: Dictionary = SHARED_DETAIL_BINDINGS[shader_key]
			for sh_uniform in shared_map.keys():
				var sh_name := str(sh_uniform)
				if tex_dict.has(sh_name):
					continue
				var sh_file := str(shared_map[sh_uniform])
				var sh_tex := _load_texture(shared_dir, sh_file, true)
				if sh_tex != null:
					mat.set_shader_parameter(sh_name, sh_tex)
					mat.set_shader_parameter("use_" + sh_name, true)

		var params_dict: Dictionary = spec.get("params", {})
		for param_name in params_dict.keys():
			var val: Variant = params_dict[param_name]
			if val is Array:
				var arr: Array = val
				if arr.size() == 3:
					var c := _linear_to_shader_color(arr) if use_linear_flag else Color(
						clampf(float(arr[0]), 0.0, 1.0),
						clampf(float(arr[1]), 0.0, 1.0),
						clampf(float(arr[2]), 0.0, 1.0),
						1.0
					)
					mat.set_shader_parameter(param_name, c)
				elif arr.size() == 4:
					mat.set_shader_parameter(param_name, _as_vec4(arr))
			elif val is String and CHANNEL_MAP.has(val):
				mat.set_shader_parameter(param_name, CHANNEL_MAP[val])
			else:
				mat.set_shader_parameter(param_name, val)

		var layers_dict: Dictionary = spec.get("layers", {})
		for slot_key_var in layers_dict.keys():
			var slot_key := str(slot_key_var)
			var ldata: Dictionary = layers_dict[slot_key_var]
			var prefix: String = slot_key.split("_")[0]
			var en_name: String = prefix + "_enabled"
			if slot_key != "l0_bg":
				mat.set_shader_parameter(en_name, true)
				if ldata.has("src"):
					var src_v: Variant = ldata.src
					var src_idx: int = int(CHANNEL_MAP.get(str(src_v), 0)) if src_v is String else int(src_v)
					mat.set_shader_parameter(prefix + "_src", src_idx)
			if ldata.has("color"):
				var c_arr: Array = ldata.color
				var lc := _linear_to_shader_color(c_arr) if use_linear_flag else Color(
					clampf(float(c_arr[0]), 0.0, 1.0),
					clampf(float(c_arr[1]), 0.0, 1.0),
					clampf(float(c_arr[2]), 0.0, 1.0),
					1.0
				)
				mat.set_shader_parameter(slot_key + "_color", lc)
			if ldata.has("pbr"):
				mat.set_shader_parameter(slot_key + "_pbr", _as_vec4(ldata.pbr))

		_materials[str(section_name)] = mat

	return not _materials.is_empty()

func get_material(section_name: String) -> ShaderMaterial:
	return _materials.get(section_name, null)

func get_section_names() -> PackedStringArray:
	var out := PackedStringArray()
	for k in _materials.keys():
		out.append(str(k))
	return out

func get_loaded_texture_count() -> int:
	return _textures.size()

func get_shared_texture_count() -> int:
	return _shared_textures.size()

func get_shader_count() -> int:
	return _shaders.size()

func set_debug_view_mode(mode: int) -> void:
	for mat in _materials.values():
		if mat is ShaderMaterial:
			(mat as ShaderMaterial).set_shader_parameter("debug_view_mode", mode)
