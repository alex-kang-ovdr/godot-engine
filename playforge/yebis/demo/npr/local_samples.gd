extends RefCounted

const LUT = preload("res://addons/playforge_npr/local_luts.gd")
const CICI_SLOTS := ["Eye_Sp_M","OutLine","Hair","Cloth_Bag","Cloth_Add_01_M","Cloth_Add_02_M","EyeGlass_Lens_M","Cloth_M","Head_M","Face_Eye_Mask_M","Face_Eyebrow_Mask_M","Face_Iris_Mask_M","Face_Iris_Out_M","Eff_Eye_M","Eff_Cheek_M","Eff_Forehead_M","Face_Eye_White","Hair_Shadow","Body_M"]
var textures := {}
var static_meshes := {}

func static_mesh(path: String) -> Mesh:
	if static_meshes.has(path):
		return static_meshes[path]
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(ProjectSettings.globalize_path(path), state) != OK:
		push_error("Could not read " + path)
		return null
	var scene := doc.generate_scene(state)
	var nodes := scene.find_children("*","MeshInstance3D",true,false)
	if nodes.size() == 1:
		static_meshes[path] = nodes[0].mesh
	else:
		push_error("Expected one static mesh in " + path)
	scene.free()
	return static_meshes.get(path)


func lut_paths() -> PackedStringArray:
	return LUT.list_paths()

func lut(path: String) -> String:
	return LUT.bake(path)

func model_path(index: int) -> String:
	if not OS.has_feature("editor") or OS.get_environment("NPR_DISABLE_LOCAL") == "1":
		return ""
	var folder := ProjectSettings.globalize_path("res://demo/npr/private/"+("owl" if index == 8 else "cici"))
	if DirAccess.dir_exists_absolute(folder):
		for extension in ["glb","fbx","gltf"]:
			for file in DirAccess.get_files_at(folder):
				if file.get_extension().to_lower() == extension:
					return folder.path_join(file)
	return ""

func _tex(path: String) -> Texture2D:
	if not FileAccess.file_exists(path):
		return null
	if not textures.has(path):
		var im := Image.load_from_file(path)
		if not im or im.is_empty():
			return null
		if im.get_width() > 2048:
			im.resize(2048,roundi(im.get_height()*2048.0/im.get_width()),Image.INTERPOLATE_LANCZOS)
		im.generate_mipmaps()
		textures[path] = ImageTexture.create_from_image(im)
	return textures[path]

func spawn(lab, index: int) -> void:
	var path := model_path(index)
	var folder := path.get_base_dir()
	if index == 9:
		folder = folder.path_join("textures")
	var fbx := path.get_extension().to_lower() == "fbx"
	var doc: GLTFDocument = FBXDocument.new() if fbx else GLTFDocument.new()
	var state: GLTFState = FBXState.new() if fbx else GLTFState.new()
	if path.is_empty() or doc.append_from_file(path,state) != OK:
		push_error("Could not open local model "+path)
		return
	var root := doc.generate_scene(state) as Node3D
	lab.subject.add_child(root)
	if index == 9:
		for sk in root.find_children("*","Skeleton3D",true,false):
			for side in ["L","R"]:
				var bone: int = sk.find_bone(side+"_UpperArm")
				if bone < 0:
					continue
				var rest: Transform3D = sk.get_bone_global_rest(bone)
				var rot := Basis(Vector3.BACK,deg_to_rad(-66.0 if rest.origin.x > 0 else 66.0))
				rest.basis = rot * rest.basis
				sk.set_bone_global_pose(bone,rest)
	var bounds := AABB()
	for node in root.find_children("*","MeshInstance3D",true,false):
		var mi := node as MeshInstance3D
		var box := mi.global_transform * mi.get_aabb()
		bounds = box if not bounds.has_surface() else bounds.merge(box)
		for i in mi.mesh.get_surface_count():
			var orig := mi.get_active_material(i)
			var slot := orig.resource_name if orig else ""
			if index == 9 and slot not in CICI_SLOTS and i < CICI_SLOTS.size():
				slot = CICI_SLOTS[i]
			var mode := 1
			var stem := "Cloth"
			if index == 9:
				match slot:
					"Hair":
						mode = 5
						stem = "Head"
					"Head_M":
						mode = 4
						stem = "Head"
					"Body_M":
						mode = 3
						stem = "Body"
					"Eye_Sp_M":
						stem = "Eye_Sp"
						mode = 6
					"Cloth_Bag","Cloth_M":
						stem = "Cloth"
					"Face_Eye_White","Face_Iris_Out_M","Face_Iris_Mask_M","Face_Eye_Mask_M","Face_Eyebrow_Mask_M":
						stem = "Head"
						mode = 6
					_:
						var hidden := StandardMaterial3D.new()
						hidden.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
						hidden.albedo_color = Color.TRANSPARENT
						mi.set_surface_override_material(i,hidden)
						continue
			var tex := _tex(folder.path_join("albedo.png" if index == 8 else "T_"+stem+"_Tex_Color.png"))
			var mat: Material = lab._material(mode,Color.WHITE,0.58,0.0)
			if mat is BaseMaterial3D:
				mat = mat.duplicate()
				mat.albedo_texture = tex
			else:
				if tex:
					mat.set_shader_parameter("albedo_tex",tex)
				if index == 9:
					var sdf := _tex(folder.path_join("T_SDF.png"))
					var cap := _tex(folder.path_join("T_Matcap.png"))
					var shadow := _tex(folder.path_join("T_"+stem+"_Tex_ShadowColor.png"))
					if cap:
						mat.set_shader_parameter("matcap_tex",cap)
					if shadow:
						mat.set_shader_parameter("shadow_tex",shadow)
						mat.set_shader_parameter("shadow_mix",0.32)
					if mode == 4 and sdf:
						mat.set_shader_parameter("face_tex",sdf)
						mat.set_shader_parameter("use_face_uv",true)
			mi.set_surface_override_material(i,mat)
	var scale_factor := 2.85/maxf(bounds.size.y,0.001)
	root.scale *= scale_factor
	root.position = (root.position - bounds.get_center())*scale_factor + Vector3.UP*1.425
	print("NPR_LOCAL ",path.get_file()," bounds=",bounds," textures=",textures.size())

