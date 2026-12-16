extends SceneTree

const Hero := preload("res://addons/playforge_material_lab/skinned_hero.gd")

func _initialize() -> void:
	var hero := Hero.new()
	root.add_child(hero)
	var mats: Array[Material] = []
	for color in [Color("687b9d"), Color("d89f79"), Color("302a35"), Color("bcecff"), Color("526b88")]:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = color
		mats.append(mat)
	hero.build(mats[0], mats[1], mats[2], mats[3], mats[4])
	assert(hero.skeleton.get_bone_count() >= 18)
	assert(hero.body_mesh.skin != null)
	assert(hero.body_mesh.skin.get_bind_count() == hero.skeleton.get_bone_count())
	assert(hero.body_mesh.get_node_or_null(hero.body_mesh.skeleton) == hero.skeleton)
	assert(hero.body_mesh.mesh.get_surface_count() == 2)
	assert(hero.body_mesh.get_surface_override_material(0) == mats[0])
	assert(hero.body_mesh.get_surface_override_material(1) == mats[1])
	var used_bones := {}
	var vertex_total := 0
	for surface in hero.body_mesh.mesh.get_surface_count():
		var arrays: Array = hero.body_mesh.mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		vertex_total += vertices.size()
		assert(bones.size() == vertices.size() * 4)
		assert(weights.size() == vertices.size() * 4)
		for vertex_i in vertices.size():
			var total := 0.0
			for influence in 4:
				var slot := vertex_i * 4 + influence
				total += weights[slot]
				if weights[slot] > 0.0:
					assert(bones[slot] >= 0 and bones[slot] < hero.skeleton.get_bone_count())
					used_bones[bones[slot]] = true
			assert(absf(total - 1.0) < .001)
	assert(vertex_total > 1000)
	assert(used_bones.size() >= 10)
	for bone_name in ["upper_arm_l", "forearm_l", "hand_l", "thigh_l", "shin_l", "foot_l", "upper_arm_r", "forearm_r", "thigh_r", "shin_r"]:
		assert(used_bones.has(hero._bone_ids[bone_name]))
	var bounds: AABB = hero.body_mesh.mesh.get_aabb()
	assert(bounds.position.y >= -1.15 and bounds.end.y <= 1.15)
	var face_attachment := hero.skeleton.get_node("FaceDetails") as BoneAttachment3D
	assert(face_attachment.bone_name == "head")
	for eye_name in ["Eye_L", "Eye_R"]:
		var eye := face_attachment.get_node(eye_name) as MeshInstance3D
		assert(eye.mesh.radius == .5)
		assert(eye.scale.is_equal_approx(Vector3(.052, .052, .026)))
	var cape_attachment := hero.skeleton.get_node("CapeAttachment") as BoneAttachment3D
	assert(cape_attachment.bone_name == "chest")
	var cape_plane := cape_attachment.get_node("Cape").mesh as PlaneMesh
	assert(cape_plane.orientation == PlaneMesh.FACE_Z)
	assert(cape_plane.subdivide_width >= 32 and cape_plane.subdivide_depth >= 24)
	var arm_index: int = hero._bone_ids["upper_arm_l"]
	var before := hero.skeleton.get_bone_pose_rotation(arm_index)
	hero.pose(1.25)
	var after := hero.skeleton.get_bone_pose_rotation(arm_index)
	assert(not before.is_equal_approx(after))
	assert(not hero.skeleton.get_bone_pose_rotation(hero._bone_ids["thigh_r"]).is_equal_approx(Quaternion.IDENTITY))
	assert(not hero.skeleton.get_bone_pose_rotation(hero._bone_ids["head"]).is_equal_approx(Quaternion.IDENTITY))
	print("SKINNED_HERO_OK vertices=%d bones=%d used=%d bounds=%s" % [vertex_total, hero.skeleton.get_bone_count(), used_bones.size(), bounds])
	quit()
