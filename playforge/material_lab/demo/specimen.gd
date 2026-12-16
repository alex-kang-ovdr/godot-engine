extends Node3D

const Materials := preload("res://addons/playforge_material_lab/library.gd")
const Samples := preload("res://samples/library.gd")
var current: String
var material: ShaderMaterial
var bus := Materials.Bus.new()
var model: Node3D
const Hero := preload("res://addons/playforge_material_lab/skinned_hero.gd")
var show_hero := false
var instanced := OS.has_feature("lab_instancing")
var cape: ShaderMaterial
var amount := 0.45


func select(id: String) -> void:
	if model:
		remove_child(model)
		model.queue_free()
	model = Node3D.new()
	add_child(model)
	current = id
	var provider := Materials if id in Materials.IDS else Samples
	material = provider.create(id, amount)
	var shape: String = provider.shape(id)
	if id == "GlobalMaterialParameters_Bus":
		bus.bind(material)
	if show_hero:
		var hero := Hero.new()
		model.add_child(hero)
		var skin := ShaderMaterial.new()
		skin.shader = preload("res://shaders/ml_skin_sss.gdshader")
		cape = material if shape == "cloth" else Materials.create("MF_ClothSimWPO_v2")
		var eyes := material if shape == "eyes" else Materials.create("Eye_System")
		var hair := material if id == "M_Character_Hair_MASTER" else Materials.create("M_Character_Hair_MASTER")
		var suit := Materials.create("M_CharacterParent_2023") if shape in ["cloth","eyes"] or hair == material else material
		hero.build(suit,skin,hair,eyes,cape)
		step(0.0)
		return
	match shape:
		"body", "pair":
			if instanced and shape == "body" and id not in ["Base_CharacterGMapColor","Core_HideElementsWithVertexColor"]:
				_batch_body()
				step(0.0)
				return
			for i in (2 if shape == "pair" else 1):
				var rig := Materials.Mannequin.build(material, i == 1)
				rig.position.x = (i - .5) * 1.52 if shape == "pair" else 0.0
				model.add_child(rig)
				if id in ["Base_CharacterGMapColor", "Core_HideElementsWithVertexColor"]:
					for bone in rig.get_children():
						var piece := bone.get_child(0) as MeshInstance3D
						var colors := [Color.RED, Color(0,1,0,0), Color(0,0,1,0), Color(0,0,0,1)]
						colors[0].a = 0.0
						_paint(piece, colors[bone.bone_idx % 4])
		"cloth":
			var plane := PlaneMesh.new()
			plane.orientation = PlaneMesh.FACE_Z
			plane.size = Vector2(2.48,2.02)
			plane.subdivide_width = 64
			plane.subdivide_depth = 48
			_mesh(plane)
		"box":
			_mesh(BoxMesh.new()).scale = Vector3.ONE * 1.56
			model.rotation = Vector3(.28,-.52,0)
		"torus":
			_mesh(TorusMesh.new()).rotation.x = 1.03
		"eyes":
			for side in [-1,1]:
				_ball(Vector3(.65*side,0,0),Vector3.ONE*1.16)
		"pet":
			_ball(Vector3(0,-.4,0),Vector3(1.2,1.35,1.1))
			_ball(Vector3(0,.42,.2),Vector3(1.55,1.25,1.18))
			for s in [-1,1]:
				_ball(Vector3(.51*s,.91,.1),Vector3(.35,.61,.33)).rotation.z = -.45*s
				var eye := _ball(Vector3(.29*s,.5,.74),Vector3(.135,.21,.14))
				var dark := StandardMaterial3D.new()
				dark.albedo_color = Color("172033")
				eye.material_override = dark
				_ball(Vector3(.36*s,-.93,.35),Vector3(.48,.34,.51))
		"sphere":
			_ball(Vector3.ZERO, Vector3.ONE*1.98)
		_:
			push_error("Unknown preview geometry: " + shape)
	step(0.0)


# Static parts share one mesh. Keep rigged pairs and vertex channel tests on their original path.
func _batch_body() -> void:
	var rig := Materials.Mannequin.build(material)
	var mesh := SphereMesh.new()
	mesh.radial_segments = 32
	mesh.rings = 16
	var batch := MultiMesh.new()
	batch.use_custom_data = true
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh
	batch.instance_count = rig.get_bone_count()
	for i in rig.get_bone_count():
		var part := rig.get_child(i).get_child(0) as MeshInstance3D
		batch.set_instance_transform(i,rig.get_bone_global_rest(i) * part.transform)
		# Forward Mobile multiplies normals by the instance basis directly.
		# Pre-correct each axis to recover the inverse transpose for nonuniform scale.
		var correction := (part.scale * part.scale).inverse()
		batch.set_instance_custom_data(i,Color(correction.x,correction.y,correction.z))
	rig.free()
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = batch
	var variant := Shader.new()
	var source := material.shader.code
	var vertex := RegEx.new()
	vertex.compile("void\\s+vertex\\s*\\(\\s*\\)\\s*\\{")
	var adjust_normal := "NORMAL = normalize(NORMAL * INSTANCE_CUSTOM.rgb);"
	if vertex.search(source):
		source = vertex.sub(source, "void vertex() { " + adjust_normal)
	else:
		source += "\nvoid vertex(){ " + adjust_normal + " }"
	variant.code = source
	material.shader = variant
	adjust(amount)
	instance.material_override = material
	model.add_child(instance)


func _paint(piece: MeshInstance3D, color: Color) -> void:
	var arrays := piece.mesh.surface_get_arrays(0)
	var colors := PackedColorArray()
	colors.resize(arrays[Mesh.ARRAY_VERTEX].size())
	colors.fill(color)
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	piece.mesh = mesh


func _mesh(mesh: Mesh) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	model.add_child(instance)
	return instance


func _ball(pos: Vector3, size: Vector3) -> MeshInstance3D:
	var ball := _mesh(SphereMesh.new())
	ball.position = pos
	ball.scale = size
	return ball


func adjust(t: float) -> void:
	amount = t
	if current in Materials.IDS:
		Materials.adjust(material,current,t)
	else:
		Samples.adjust(material,current,t)


func step(t: float) -> void:
	if current == "GlobalMaterialParameters_Bus":
		bus.update(t,Vector3(cos(t),.7,sin(t)),.4+amount,amount*1.6)
	elif current in ["MF_ClothSimWPO_v2","Accessories_Capes","M_CharacterParent_2023","M_Character_Legacy_MASTER"]:
		material.set_shader_parameter("ml_time",t)
	if show_hero:
		cape.set_shader_parameter("ml_time",t)
		model.get_child(0).pose(t)
		return
	if current in ["Player_Base_Female_Male","Characters_Mannequins_UE5"]:
		for rig in model.get_children():
			rig.set_bone_pose_rotation(1,Quaternion(Vector3.UP,.28*sin(t+rig.get_index())))
