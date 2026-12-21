extends RefCounted

const PATTERNS := [
	{"name": "Halftone dots", "file": "dot_25.png", "tint": Color("f2c66d")},
	{"name": "Halftone lines", "file": "line_25.png", "tint": Color("78c9c1")},
	{"name": "Pencil sketch", "file": "pencil_25.png", "tint": Color("e9a0a3")},
]



func available() -> bool:
	if not OS.has_feature("editor") or OS.get_environment("NPR_DISABLE_LOCAL") == "1":
		return false
	var folder := ProjectSettings.globalize_path("res://demo/npr/private/patterns")
	for entry in PATTERNS:
		if not FileAccess.file_exists(folder.path_join(entry.file)):
			return false
	return true

func spawn(lab) -> void:
	var folder := ProjectSettings.globalize_path("res://demo/npr/private/patterns")
	for i in PATTERNS.size():
		var entry: Dictionary = PATTERNS[i]
		var tex: Texture2D = lab.local._tex(folder.path_join(entry.file))
		var mat: Material = lab._material(1, entry.tint, 0.78, 0.0)
		if mat is StandardMaterial3D:
			mat.albedo_texture = tex
		else:
			mat.set_shader_parameter("albedo_tex", tex)
		lab._sphere(Vector3((i - 1) * 1.86, 1.4, 0), 0.84, mat)
