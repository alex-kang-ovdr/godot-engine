class_name UnrealMaterialLibrary
extends RefCounted
## Builds a complete set of section materials from one UE-style character manifest.

const SHADERS := {
	"layered_pbr": preload("../shaders/layered_pbr.gdshader"),
	"layered_pbr_tear": preload("../shaders/cutting/layered_pbr_tear.gdshader"),
	"skin": preload("../shaders/skin.gdshader"),
	"hair": preload("../shaders/hair.gdshader"),
	"eye": preload("../shaders/eye.gdshader"),
	"eyelash": preload("../shaders/eyelash.gdshader"),
}
const FRINGE := preload("../shaders/hair_fringe.gdshader")
const BUILTIN_PRESETS := {
	"countess_shogun": "res://addons/playforge_material_unreal/presets/countess_shogun_ue.json",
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
	"layered_pbr_tear": {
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

var last_error := ""
var _materials := {}
var _textures := {}
var _shared_textures := {}


func get_material(section_name: String) -> ShaderMaterial:
	return _materials.get(section_name)


func get_section_names() -> PackedStringArray:
	return PackedStringArray(_materials.keys())


func get_loaded_texture_count() -> int:
	return _textures.size()


func get_shared_texture_count() -> int:
	return _shared_textures.size()


func get_shader_count() -> int:
	return SHADERS.size()


func set_debug_view_mode(mode: int) -> void:
	for material in _materials.values():
		material.set_shader_parameter("debug_view_mode", mode)
		if material.next_pass:
			material.next_pass.set_shader_parameter("debug_view_mode", mode)


func _load_image(path: String) -> Image:
	if FileAccess.file_exists(path):
		var bytes := FileAccess.get_file_as_bytes(path)
		if not bytes.is_empty():
			var ext := path.get_extension().to_lower()
			var image := Image.new()
			var err := FAILED
			if ext == "png":
				err = image.load_png_from_buffer(bytes)
			elif ext == "jpg" or ext == "jpeg":
				err = image.load_jpg_from_buffer(bytes)
			elif ext == "webp":
				err = image.load_webp_from_buffer(bytes)
			if err == OK and not image.is_empty():
				return image
	var abs_path := ProjectSettings.globalize_path(path) if path.begins_with("res://") else path
	if FileAccess.file_exists(abs_path):
		var fallback := Image.load_from_file(abs_path)
		if fallback and not fallback.is_empty():
			return fallback
	return null


func _texture(path: String, shared: bool) -> Texture2D:
	var cache := _shared_textures if shared else _textures
	if cache.has(path):
		return cache[path]
	var texture: Texture2D
	if path.begins_with("res://") and ResourceLoader.exists(path, "Texture2D"):
		texture = load(path) as Texture2D
	else:
		var image := _load_image(path)
		if image and not image.is_empty():
			if not image.is_compressed() and not image.has_mipmaps():
				image.generate_mipmaps()
			texture = ImageTexture.create_from_image(image)
	if texture:
		cache[path] = texture
	elif not shared:
		last_error = "Cannot load texture: " + path
	return texture


static func _parameter(value: Variant, linear: bool) -> Variant:
	if value is String:
		return CHANNEL_MAP.get(value)
	if value is Array:
		for component in value:
			if not (component is float or component is int):
				return null
		if value.size() == 3:
			var color := Color(value[0], value[1], value[2]).clamp()
			return color.linear_to_srgb() if linear else color
		if value.size() == 4:
			return Vector4(value[0], value[1], value[2], value[3])
	elif value is bool or value is float or value is int:
		return value
	return null


func _build_section(spec: Dictionary, base_dir: String, linear: bool) -> ShaderMaterial:
	var key := str(spec.get("shader", "layered_pbr"))
	if not SHADERS.has(key):
		last_error = "Unknown shader: " + key
		return null
	for field in ["textures", "params", "layers"]:
		if not spec.get(field, {}) is Dictionary:
			last_error = "Expected a dictionary for " + field
			return null
	var uniforms := {}
	var textures: Dictionary = spec.get("textures", {})
	for name in textures:
		var filename: Variant = textures[name]
		if not filename is String or filename.is_empty() or filename.is_absolute_path() or ".." in filename.replace("\\", "/").split("/"):
			last_error = "Invalid texture path for " + name
			return null
		var tex := _texture(base_dir.path_join(filename), false)
		if tex == null:
			return null
		uniforms[name] = tex
		uniforms["use_" + name] = true

	var shared_dir := base_dir.get_base_dir().path_join("_shared")
	var shared: Dictionary = SHARED_DETAIL_BINDINGS.get(key, {})
	for name in shared:
		if not textures.has(name):
			var detail := _texture(shared_dir.path_join(shared[name]), true)
			if detail:
				uniforms[name] = detail
				uniforms["use_" + name] = true

	for name in spec.get("params", {}):
		var value: Variant = _parameter(spec.params[name], linear)
		if value == null:
			last_error = "Invalid parameter: " + name
			return null
		uniforms[name] = value
	for slot in spec.get("layers", {}):
		var layer: Variant = spec.layers[slot]
		if not layer is Dictionary:
			last_error = "Invalid layer: " + slot
			return null
		var prefix := str(slot).get_slice("_", 0)
		if slot != "l0_bg":
			uniforms[prefix + "_enabled"] = true
			var channel: Variant = _parameter(layer.get("src", 0), false)
			if not (channel is int or channel is float) or channel < 0 or channel >= CHANNEL_MAP.size():
				last_error = "Invalid channel: " + slot
				return null
			uniforms[prefix + "_src"] = int(channel)
		for field in ["color", "pbr"]:
			if layer.has(field):
				var value: Variant = _parameter(layer[field], linear)
				if (field == "color" and not value is Color) or (field == "pbr" and not value is Vector4):
					last_error = "Invalid " + slot + " " + field
					return null
				uniforms[slot + "_" + field] = value

	var material := ShaderMaterial.new()
	material.shader = SHADERS[key]
	if key == "hair" and textures.has("tex_alpha"):
		var fringe := ShaderMaterial.new()
		fringe.shader = FRINGE
		fringe.render_priority = 2
		material.next_pass = fringe
	for name in uniforms:
		material.set_shader_parameter(name, uniforms[name])
		if material.next_pass:
			material.next_pass.set_shader_parameter(name, uniforms[name])
	return material


func load_preset(preset_id: String, texture_dir: String) -> bool:
	if not BUILTIN_PRESETS.has(preset_id):
		last_error = "Unknown preset: " + preset_id
		return false
	return load_from_manifest(str(BUILTIN_PRESETS[preset_id]), texture_dir)


## A failed reload leaves the previous complete set usable, including its caches.
func load_from_manifest(path: String, texture_dir_override: String = "") -> bool:
	last_error = ""
	var read_path := path
	if not FileAccess.file_exists(read_path) and path.begins_with("res://"):
		read_path = ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(read_path):
		last_error = "Missing manifest: " + read_path
		return false
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(read_path)) != OK:
		last_error = "Invalid JSON at line %d: %s" % [parser.get_error_line(), parser.get_error_message()]
		return false
	var data: Variant = parser.data
	if not data is Dictionary or not data.get("materials") is Dictionary or data.materials.is_empty():
		last_error = "Expected non-empty materials dictionary"
		return false
	var tex_base_dir := texture_dir_override if not texture_dir_override.is_empty() else path.get_base_dir()
	var previous_textures := _textures
	var previous_shared := _shared_textures
	_textures = {}
	_shared_textures = {}
	var pending := {}
	for section in data.materials:
		var spec: Variant = data.materials[section]
		if spec is Dictionary:
			pending[section] = _build_section(spec, tex_base_dir, bool(data.get("linearColors", true)))
		else:
			last_error = "Invalid section"
		if not pending.get(section):
			last_error = "%s: %s" % [section, last_error]
			_textures = previous_textures
			_shared_textures = previous_shared
			return false
	_materials = pending
	return true
