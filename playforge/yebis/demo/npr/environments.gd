extends RefCounted

const ROOT := "res://demo/npr/private/environment/"
const FOREST := {
	"SM_ConiferousTree01": ["855037", "287365"],
	"SM_DecidiousTree01": ["d8a33c", "794730"],
	"SM_Bush01": ["86ae48"], "SM_rock01": ["77869a"],
	"SM_Fence01": ["b97644"], "SM_Logpile01": ["824930", "edb270"]
}
const VILLAGE := ["Small_house", "Well", "Barrel", "Fence_1", "Rock_1"]
var meshes := {}
var unshaded := false

func available(stage: int) -> bool:
	if not OS.has_feature("editor") or OS.get_environment("NPR_DISABLE_LOCAL") == "1":
		return false
	for key in (FOREST.keys() if stage == 10 else VILLAGE):
		if not FileAccess.file_exists(ROOT + key + ".glb"):
			return false
		if stage == 11 and not FileAccess.file_exists(ROOT + key + ".png"):
			return false
	return true

func _mesh(key: String) -> Mesh:
	if not meshes.has(key):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(ProjectSettings.globalize_path(ROOT + key + ".glb"), state) != OK:
			return null
		var scene := doc.generate_scene(state)
		var nodes := scene.find_children("*", "MeshInstance3D", true, false)
		if nodes.size() == 1:
			meshes[key] = nodes[0].mesh
		scene.free()
	return meshes.get(key)

func spawn(lab, stage: int) -> void:
	# Each row shares one mesh and material set. Positions are x, z, target height, yaw.
	var layout := {
		"SM_ConiferousTree01": [[-2.6,-1.1,3.1,20],[-1.6,-1.8,3.28,0],[-0.6,-1.5,2.7,40],[2.8,-1.5,3.2,15]],
		"SM_DecidiousTree01": [[1.35,-0.65,3.4,-25],[2.65,0.35,2.15,15]],
		"SM_Bush01": [[-2.6,0.45,0.9,0],[-2.0,0.8,0.65,70],[1.75,0.3,0.72,10]],
		"SM_Fence01": [[-1.6,0,0.73,-12],[-0.2,0.3,0.73,-12]],
		"SM_Logpile01": [[0.87,1.0,0.47,14]],
		"SM_rock01": [[-1.45,1.2,0.62,-20],[-0.87,1.5,0.32,35],[2.42,1,0.58,15]]
	} if stage == 10 else {
		"Small_house": [[-0.95,-0.5,3.2,148]],
		"Well": [[1.85,0.2,1.67,24]],
		"Barrel": [[0.4,1.45,0.61,10],[0.88,1.23,0.53,35]],
		"Fence_1": [[1.35,-1.2,0.83,-8],[2.62,-1.03,0.83,-8]],
		"Rock_1": [[-2.8,0.8,0.56,50],[2.8,0.87,0.42,5]]
	}
	for key in layout:
		var mesh := _mesh(key)
		if not mesh:
			push_error("Missing static mesh " + key)
			continue
		var materials := []
		for i in mesh.get_surface_count():
			var tint := Color(FOREST[key][i]) if stage == 10 else Color.WHITE
			var mat: Material = lab._material(1, tint, 0.85, 0.0)
			if stage == 11:
				var tex: Texture2D = lab.local._tex(ProjectSettings.globalize_path(ROOT + key + ".png"))
				if mat is StandardMaterial3D:
					mat.albedo_texture = tex
				else:
					mat.set_shader_parameter("albedo_tex", tex)
				if unshaded and not lab.baseline:
					var flat := StandardMaterial3D.new()
					flat.albedo_texture = tex
					flat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
					mat = flat
			materials.append(mat)
		# Keep the cached source mesh immutable when switching render modes.
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = mesh.duplicate()
		for i in materials.size():
			batch.mesh.surface_set_material(i, materials[i])
		batch.instance_count = layout[key].size()
		var box := mesh.get_aabb()
		var pivot := Vector3(box.get_center().x, box.position.y, box.get_center().z)
		for i in batch.instance_count:
			var row: Array = layout[key][i]
			var basis := Basis(Vector3.UP, deg_to_rad(row[3])).scaled(Vector3.ONE * (row[2] / box.size.y))
			var origin := Vector3(row[0], 0, row[1]) - basis * pivot
			batch.set_instance_transform(i, Transform3D(basis, origin))
		var group := MultiMeshInstance3D.new()
		group.multimesh = batch
		lab.subject.add_child(group)
