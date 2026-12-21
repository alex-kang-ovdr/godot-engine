extends RefCounted

const ROOT := "res://demo/npr/private/fairy/"
const PROPS := ["Flower", "Rock", "Roof"]
const PETALS := preload("res://addons/playforge_npr/shaders/petals.gdshader")

func available() -> bool:
	if not OS.has_feature("editor") or OS.get_environment("NPR_DISABLE_LOCAL") == "1":
		return false
	for key in PROPS:
		if not FileAccess.file_exists(ROOT + key + ".glb") or not FileAccess.file_exists(ROOT + key + ".png"):
			return false
	return FileAccess.file_exists(ROOT + "FlowerAlpha.png") and FileAccess.file_exists(ROOT + "RoofRed.png")

func _material_for(lab, key: String, slot: int, tint: Color) -> Material:
	if key == "Flower":
		var petals := ShaderMaterial.new()
		petals.shader = PETALS
		petals.set_shader_parameter("petals",lab.local._tex(ProjectSettings.globalize_path(ROOT + "Flower.png")))
		petals.set_shader_parameter("cutout",lab.local._tex(ProjectSettings.globalize_path(ROOT + "FlowerAlpha.png")))
		petals.set_shader_parameter("tint",tint)
		petals.set_shader_parameter("toon",not lab.baseline)
		return petals
	if key == "Roof" and slot not in [1,6]:
		var colors := ["a13034","ffffff","e2a264","613f35","d69453","60c9e7","ffffff"]
		return lab._material(1,Color(colors[slot]),0.73,0.0)
	var file := "RoofRed" if key == "Roof" and slot == 6 else key
	var texture: Texture2D = lab.local._tex(ProjectSettings.globalize_path(ROOT + file + ".png"))
	# The stone and wall sources have baked dark values. Lift the diffuse
	# response equally in both modes, leaving the red roof texture unchanged.
	var gain := 0.78 if file == "RoofRed" else (2.0 if file == "Roof" else 1.55)
	var material: Material = lab._material(1,Color(tint.r*gain,tint.g*gain,tint.b*gain),0.86,0.0)
	if material is StandardMaterial3D:
		material.albedo_texture = texture
	else:
		material.set_shader_parameter("albedo_tex",texture)
	return material

func _place(lab, key: String, x: float, z: float, target_height: float, yaw: float, tint: Color = Color.WHITE) -> void:
	var source: Mesh = lab.local.static_mesh(ROOT + key + ".glb")
	if not source:
		return
	var instance := MeshInstance3D.new()
	instance.mesh = source
	for surface in source.get_surface_count():
		instance.set_surface_override_material(surface, _material_for(lab, key, surface, tint))
	var box := source.get_aabb()
	if box.size.y <= 0.0001:
		return
	var basis := Basis(Vector3.UP, deg_to_rad(yaw)).scaled(Vector3.ONE * (target_height / box.size.y))
	var pivot := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	instance.transform = Transform3D(basis, Vector3(x, 0, z) - basis * pivot)
	lab.subject.add_child(instance)
	if key == "Roof":
		var base := MeshInstance3D.new()
		var drum := CylinderMesh.new()
		drum.radial_segments = 12
		drum.top_radius = target_height * 0.14
		drum.bottom_radius = target_height * 0.162
		drum.height = target_height * 0.212
		base.mesh = drum
		base.position = Vector3(x,drum.height * 0.5,z) + basis * Vector3(0,0,0.24)
		base.material_override = lab._material(1,Color("b99c79"),0.9,0.0)
		lab.subject.add_child(base)

func spawn(lab) -> void:
	_place(lab,"Roof",0.14,-0.8,3.15,-18.0)
	_place(lab,"Roof",-1.26,-0.42,2.26,16.0)
	_place(lab,"Roof",1.58,-0.26,2.08,-35.0)
	_place(lab,"Rock",-1.95,0.28,0.7,14.0)
	_place(lab,"Rock",1.94,0.55,0.58,-21.0)
	_place(lab,"Rock",1.36,0.84,0.33,10.0)
	for row in [[-1.13,0.93,0.36],[-0.44,0.54,0.27],[0.64,0.72,0.34],[2.4,0.95,0.32],[-2.42,0.96,0.29]]:
		_place(lab,"Flower",row[0],row[1],row[2],row[0]*43.0)
