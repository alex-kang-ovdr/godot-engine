class_name ParagonMaterialLibrary
extends RefCounted

const SHADER_PATHS := {
	"layered_pbr": "res://addons/paragon_materials/shaders/paragon_layered_pbr.gdshader",
	"skin": "res://addons/paragon_materials/shaders/paragon_skin.gdshader",
	"hair": "res://addons/paragon_materials/shaders/paragon_hair.gdshader",
	"eye": "res://addons/paragon_materials/shaders/paragon_eye.gdshader",
	"eyelash": "res://addons/paragon_materials/shaders/paragon_eyelash.gdshader",
}
# 이방성 헤어 반투명 외곽 프린지 패스(기존 SHADER_PATHS 5종 계약 유지)
const HAIR_FRINGE_SHADER_PATH := "res://addons/paragon_materials/shaders/paragon_hair_fringe.gdshader"
# 내장 UE 공식 매칭 프리셋 경로
const BUILTIN_PRESETS := {
	"countess_shogun": "res://addons/paragon_materials/presets/countess_shogun_ue.json",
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
var _hair_fringe_shader: Shader = null
var _textures := {}
var _shared_textures := {}
var _materials := {}
var last_error := ""

func _ensure_shaders() -> bool:
	if _shaders.size() == SHADER_PATHS.size() and _hair_fringe_shader != null:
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
	if not ResourceLoader.exists(HAIR_FRINGE_SHADER_PATH):
		last_error = "Missing Paragon hair fringe shader: " + HAIR_FRINGE_SHADER_PATH
		return false
	_hair_fringe_shader = load(HAIR_FRINGE_SHADER_PATH) as Shader
	if _hair_fringe_shader == null:
		last_error = "Failed to load Paragon hair fringe shader: " + HAIR_FRINGE_SHADER_PATH
		return false
	return true

func _load_texture(base_dir: String, filename: String, is_shared := false) -> Texture2D:
	if filename.is_empty():
		return null
	var full_path := base_dir.path_join(filename)
	if is_shared and _shared_textures.has(full_path):
		return _shared_textures[full_path]
	if _textures.has(full_path):
		return _textures[full_path]
	var img := Image.new()
	var loaded := false
	# Web .pck 내부 리소스는 globalize_path로 열 수 없으므로 res:// FileAccess 버퍼 읽기를 우선 시도한다.
	if FileAccess.file_exists(full_path):
		var bytes := FileAccess.get_file_as_bytes(full_path)
		if not bytes.is_empty():
			var ext := filename.get_extension().to_lower()
			var err := FAILED
			if ext == "png":
				err = img.load_png_from_buffer(bytes)
			elif ext == "jpg" or ext == "jpeg":
				err = img.load_jpg_from_buffer(bytes)
			elif ext == "webp":
				err = img.load_webp_from_buffer(bytes)
			loaded = (err == OK and not img.is_empty())
	if not loaded:
		var abs_path := ProjectSettings.globalize_path(full_path) if full_path.begins_with("res://") else full_path
		if FileAccess.file_exists(abs_path):
			img = Image.load_from_file(abs_path)
			loaded = (img != null and not img.is_empty())
	if not loaded:
		if is_shared:
			return null
		last_error = "Missing or unreadable texture file: " + full_path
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

# 내장 프리셋(예: countess_shogun)을 지정 텍스처 디렉터리와 함께 로드한다.
func load_preset(preset_id: String, texture_dir: String) -> bool:
	if not BUILTIN_PRESETS.has(preset_id):
		last_error = "Unknown preset: " + preset_id
		return false
	return load_from_manifest(str(BUILTIN_PRESETS[preset_id]), texture_dir)

# 하위 호환을 유지하며 texture_dir_override가 주어지면 매니페스트 경로 대신 해당 폴더에서 텍스처를 읽는다.
func load_from_manifest(manifest_path: String, texture_dir_override: String = "") -> bool:
	last_error = ""
	_materials.clear()
	_textures.clear()
	if not _ensure_shaders():
		return false
	# Web .pck 내부 매니페스트 호환을 위해 res:// 경로 직접 읽기를 우선 시도한다.
	var read_path := manifest_path
	if not FileAccess.file_exists(read_path):
		read_path = ProjectSettings.globalize_path(manifest_path) if manifest_path.begins_with("res://") else manifest_path
	if not FileAccess.file_exists(read_path):
		last_error = "Missing Paragon material manifest: " + read_path
		return false
	var text := FileAccess.get_file_as_string(read_path)
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary or not parsed.has("materials"):
		last_error = "Invalid Paragon material manifest JSON: " + read_path
		return false

	var base_dir := texture_dir_override if not texture_dir_override.is_empty() else manifest_path.get_base_dir()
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
		var fringe: ShaderMaterial = null
		if shader_key == "hair" and tex_dict.has("tex_alpha") and _hair_fringe_shader != null:
			# 2패스 헤어: 불투명 코어 + 반투명 프린지 next_pass(파라미터 동일 미러링)
			fringe = ShaderMaterial.new()
			fringe.shader = _hair_fringe_shader
			fringe.render_priority = 2
			mat.next_pass = fringe
		for uniform_name in tex_dict.keys():
			var fname := str(tex_dict[uniform_name])
			var tex := _load_texture(base_dir, fname, false)
			if tex != null:
				mat.set_shader_parameter(uniform_name, tex)
				mat.set_shader_parameter("use_" + uniform_name, true)
				if fringe != null:
					fringe.set_shader_parameter(uniform_name, tex)
					fringe.set_shader_parameter("use_" + uniform_name, true)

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
			var out_val: Variant = val
			if val is Array:
				var arr: Array = val
				if arr.size() == 3:
					out_val = _linear_to_shader_color(arr) if use_linear_flag else Color(
						clampf(float(arr[0]), 0.0, 1.0),
						clampf(float(arr[1]), 0.0, 1.0),
						clampf(float(arr[2]), 0.0, 1.0),
						1.0
					)
				elif arr.size() == 4:
					out_val = _as_vec4(arr)
			elif val is String and CHANNEL_MAP.has(val):
				out_val = CHANNEL_MAP[val]
			mat.set_shader_parameter(param_name, out_val)
			if fringe != null:
				fringe.set_shader_parameter(param_name, out_val)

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
			var sm := mat as ShaderMaterial
			sm.set_shader_parameter("debug_view_mode", mode)
			if sm.next_pass is ShaderMaterial:
				(sm.next_pass as ShaderMaterial).set_shader_parameter("debug_view_mode", mode)
