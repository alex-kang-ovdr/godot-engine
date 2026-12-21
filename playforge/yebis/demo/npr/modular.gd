extends "rigged_set.gd"

func _init() -> void:
	folder = "res://demo/npr/private/modular/"
	parts = ["face","shirt_a","shirt_b","hands","legs","legs_b","hair_a","hair_b"]
	permanent = ["face","hands"]
	colors = {"MI_Body":Color("ffc39a"),"MI_Casual":Color("8fb9d9"),"MI_Soldier":Color("c7cdac"),
		"MI_HairSet_03":Color("9c5f42"),"MI_CasualGlovesFingers":Color("ecac83")}
	textures = {"MI_Body":"T_Body_C","MI_Casual":"T_Casual_C","MI_CasualGlovesFingers":"T_Casual_C",
		"MI_Soldier":"T_Soldier_C","MI_HairSet_01":"T_HairSet01_C","MI_HairSet_03":"T_HairSet03_C"}
	drop_angle = deg_to_rad(21.0)

func spawn(lab) -> void:
	begin(lab)
	for key in ["face","legs","legs_b","hands","shirt_a","shirt_b"]:
		attach(lab,key)
	if not rig:
		return
	var head := BoneAttachment3D.new()
	rig.add_child(head)
	head.bone_name = "head"
	for key in ["hair_a","hair_b"]:
		var hair := MeshInstance3D.new()
		hair.name = key
		hair.mesh = lab.local.static_mesh(folder + key + ".glb")
		head.add_child(hair)
		hair.transform = rig.get_bone_global_rest(rig.find_bone("head")).affine_inverse() * Transform3D(Basis.IDENTITY,Vector3(0,1.67,-0.035))
		paint(lab,hair,key)
		register_part(key,hair)
	actor.scale = Vector3.ONE * 1.57
	actor.position.y = 0.03
	advance(0.0)
