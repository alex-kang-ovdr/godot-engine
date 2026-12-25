extends RefCounted

const PARENTS := {
	"Root":"", "LowerTorso":"Root", "UpperTorso01":"LowerTorso",
	"UpperTorso02":"UpperTorso01", "Head":"UpperTorso02",
	"LeftUpperArm":"UpperTorso02","LeftLowerArm":"LeftUpperArm","LeftHand":"LeftLowerArm",
	"RightUpperArm":"UpperTorso02","RightLowerArm":"RightUpperArm","RightHand":"RightLowerArm",
	"LeftUpperLeg":"LowerTorso","LeftLowerLeg":"LeftUpperLeg","LeftFoot":"LeftLowerLeg",
	"RightUpperLeg":"LowerTorso","RightLowerLeg":"RightUpperLeg","RightFoot":"RightLowerLeg"
}

static func vec(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])

static func build(parent: Node3D, data: Dictionary) -> Skeleton3D:
	var rig := Skeleton3D.new()
	parent.add_child(rig)
	var skin := Skin.new()
	for key in PARENTS:
		var id := rig.add_bone(key)
		var pos := vec(data.rest[key])
		skin.add_bind(id, Transform3D(Basis.IDENTITY, -pos))
		if PARENTS[key] != "":
			rig.set_bone_parent(id, rig.find_bone(PARENTS[key]))
			pos -= vec(data.rest[PARENTS[key]])
		rig.set_bone_rest(id, Transform3D(Basis.IDENTITY, pos))
	rig.reset_bone_poses()
	for section in data.sections:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		var positions := PackedVector3Array()
		var normals := PackedVector3Array()
		var uv := PackedVector2Array()
		var ids := PackedInt32Array()
		var weights := PackedFloat32Array()
		for i in section.positions.size():
			positions.append(vec(section.positions[i]))
			normals.append(vec(section.normals[i]).normalized())
			uv.append(Vector2(section.uv[i][0], section.uv[i][1]))
			var pairs: Array = section.weights[i]
			assert(pairs.size() <= 8)
			for j in 8:
				ids.append(rig.find_bone(pairs[j][0]) if j < pairs.size() else 0)
				weights.append(pairs[j][1] if j < pairs.size() else 0.0)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_BONES] = ids
		arrays[Mesh.ARRAY_WEIGHTS] = weights
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(section.indices)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS)
		var surface := MeshInstance3D.new()
		rig.add_child(surface)
		surface.mesh = mesh
		surface.skin = skin
		surface.skeleton = NodePath("..")
		var mat := StandardMaterial3D.new()
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.roughness = 0.82
		var textures := {"Head":"Head","Torso":"Body","LeftArm":"L_Arm","RightArm":"R_Arm","LeftLeg":"L_Leg","RightLeg":"R_Leg"}
		var path := "res://local/nm/Nutty_" + str(textures[section.name]) + ".png"
		if section.name != "Head":
			mat.albedo_color = Color("46b9b2") if not section.name.ends_with("Leg") else Color("335577")
		if FileAccess.file_exists(path):
			mat.albedo_texture = ImageTexture.create_from_image(Image.load_from_file(ProjectSettings.globalize_path(path)))
		else:
			mat.albedo_color = Color("78cdd3") if section.name != "Head" else Color("ffbd86")
		surface.material_override = mat
	return rig
