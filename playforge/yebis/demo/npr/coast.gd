extends RefCounted

const ROOT := "res://demo/npr/private/coast/"
const WATER := preload("res://addons/playforge_npr/shaders/coast.gdshader")
const ROCKS := [Vector3(-2.8,1.25,0.59),Vector3(-2.1,1.57,0.28),Vector3(2.7,-1.86,0.72),Vector3(1.87,-2.03,0.38)]
const BOAT := Vector3(0.78,0.324,0.46)
const YAW := -0.43
var phase := 0.0
var foam := true
var boat: MeshInstance3D
var water: ShaderMaterial

func available() -> bool:
	if not OS.has_feature("editor") or OS.get_environment("NPR_DISABLE_LOCAL") == "1":
		return false
	for file in ["SM_Rowboat.glb","SM_Dock.glb","SM_Rock.glb","T_FantasyHouse_BC.png","T_Rock_BC.png","T_StylizedWater_Ocean_DP.png","T_CartoonFoam_M.png","T_WaterCaustic_M.png"]:
		if not FileAccess.file_exists(ROOT + file):
			return false
	return true

func _prop(lab, key: String, pos: Vector3, yaw: float, size: float, mat: Material) -> MeshInstance3D:
	var mesh: Mesh = lab.local.static_mesh(ROOT + key + ".glb")
	if not mesh:
		return null
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.name = key
	node.material_override = mat
	node.scale = Vector3.ONE * size
	node.rotation.y = yaw
	node.position = pos
	lab.subject.add_child(node)
	return node

func spawn(lab) -> void:
	phase = 0.0
	var surface := MeshInstance3D.new()
	surface.name = "Ocean"
	var plane := PlaneMesh.new()
	plane.size = Vector2(24,24)
	plane.subdivide_width = 95
	plane.subdivide_depth = 95
	surface.mesh = plane
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water = null
	if lab.baseline:
		surface.material_override = lab._material(1,Color("2589ae"),0.28,0.0)
	else:
		water = ShaderMaterial.new()
		water.shader = WATER
		for pair in [["swell","T_StylizedWater_Ocean_DP"],["foam","T_CartoonFoam_M"],["caustic","T_WaterCaustic_M"]]:
			water.set_shader_parameter(pair[0],lab.local._tex(ProjectSettings.globalize_path(ROOT + pair[1] + ".png")))
		water.set_shader_parameter("rocks",PackedVector3Array(ROCKS))
		water.set_shader_parameter("boat_center",Vector2(BOAT.x,BOAT.z))
		water.set_shader_parameter("boat_yaw",YAW)
		water.set_shader_parameter("show_foam",foam)
		surface.material_override = water
	lab.subject.add_child(surface)
	var materials := []
	for key in ["T_FantasyHouse_BC","T_Rock_BC"]:
		var mat: Material = lab._material(1,Color.WHITE,0.81,0.0)
		var tex: Texture2D = lab.local._tex(ProjectSettings.globalize_path(ROOT + key + ".png"))
		if mat is StandardMaterial3D:
			mat.albedo_texture = tex
		else:
			mat.set_shader_parameter("albedo_tex",tex)
		materials.append(mat)
	_prop(lab,"SM_Dock",Vector3(-0.84,0.36,-0.76),-0.21,0.78,materials[0])
	boat = _prop(lab,"SM_Rowboat",BOAT,YAW,0.82,materials[0])
	for rock in ROCKS:
		_prop(lab,"SM_Rock",Vector3(rock.x,0.03,rock.y),rock.x,rock.z * 0.54,materials[1])
	advance(0.0)

func advance(delta: float) -> void:
	phase += delta
	if water:
		water.set_shader_parameter("phase",phase)
	if is_instance_valid(boat):
		boat.position.y = BOAT.y + 0.033 * sin(phase * 1.4)
		boat.rotation = Vector3(0.042 * sin(phase),YAW,0.023 * cos(phase * 1.4))
