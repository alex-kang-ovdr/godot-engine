extends RefCounted

const SHADER := preload("res://addons/playforge_npr/shaders/cel_print.gdshader")
const PORTRAIT := preload("portrait.gd")
const ROOT := "res://demo/npr/private/coast/"
const PRINTS := ["", "PrintDots.png", "watercolour_texture.png"]
const INKS := ["312047","140e17","784f50"]
const SHADOWS := ["775184","372f53","ad8198"]
const MIDS := ["ffb896","cd8959","f4c4a4"]
var lines: Array[ShaderMaterial] = []

func available() -> bool:
	return OS.has_feature("editor") and OS.get_environment("NPR_DISABLE_LOCAL") != "1" and FileAccess.file_exists(ROOT + PRINTS[1]) and FileAccess.file_exists(ROOT + PRINTS[2])

func spawn(lab) -> void:
	lines.clear()
	for i in 3:
		var bust := PORTRAIT.new()
		lab.subject.add_child(bust)
		bust.position.x = (i - 1) * 2.02
		bust.scale = Vector3.ONE * 0.91
		var line: ShaderMaterial = lab.kit.line.duplicate()
		line.set_shader_parameter("ink_color",Color(INKS[i]))
		lines.append(line)
		var pattern: Texture2D = lab.local._tex(ProjectSettings.globalize_path(ROOT + PRINTS[i])) if i else null
		bust.build(func(mode,color,rough,metal):
			if lab.baseline:
				return lab._material(mode,color,rough,metal)
			var mat := ShaderMaterial.new()
			mat.shader = SHADER
			mat.set_shader_parameter("style",i)
			mat.set_shader_parameter("tint",color)
			mat.set_shader_parameter("shadow_color",Color(SHADOWS[i]))
			mat.set_shader_parameter("mid_color",Color(MIDS[i]))
			if pattern:
				mat.set_shader_parameter("pattern",pattern)
			if lab.ink and mode not in [4,6]:
				mat.next_pass = line
			return mat, true)
		_batch_spheres(bust)
	set_width(lab.kit.width)

func set_width(width: float) -> void:
	for i in lines.size():
		lines[i].set_shader_parameter("width_px",width * [0.82,1.35,0.48][i])

# Portrait builds unit spheres with different transforms. Keep one draw per
# shared material, preserving each piece's scale and local rotation.
func _batch_spheres(bust: Node3D) -> void:
	var groups := {}
	for piece in bust.get_children():
		if piece is MeshInstance3D and piece.mesh is SphereMesh:
			var material: Material = piece.material_override
			if not groups.has(material):
				groups[material] = []
			groups[material].append(piece)
	for material in groups:
		var pieces: Array = groups[material]
		if pieces.size() < 2:
			continue
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = pieces[0].mesh
		batch.instance_count = pieces.size()
		for i in pieces.size():
			batch.set_instance_transform(i,pieces[i].transform)
			pieces[i].free()
		var group := MultiMeshInstance3D.new()
		group.multimesh = batch
		group.material_override = material
		bust.add_child(group)
