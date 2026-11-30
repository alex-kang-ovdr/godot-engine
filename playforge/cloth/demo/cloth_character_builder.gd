class_name ClothCharacterBuilder
extends RefCounted

## Builds an articulated humanoid figure with:
## - Pelvis, Spine, Head, Left/Right Thigh + Shin bones
## - 8-chain x 4-bone wrapped skirt (32 skirt bones) + skinned cloth skirt mesh
## - 5-chain x 4-bone cape (20 cape bones) + skinned cloth cape mesh
## - Tapered Capsule leg colliders & torso sphere collider
## Returns a Dictionary with node references and bone chain metadata.

const SKIRT_CHAINS := 8
const SKIRT_SEGMENTS := 4
const SKIRT_SEG_LEN := 0.16
const SKIRT_TOP_RADIUS := 0.23
const SKIRT_FLARE := 0.036

const CAPE_CHAINS := 5
const CAPE_SEGMENTS := 4
const CAPE_SEG_LEN := 0.19
const CAPE_WIDTH := 0.44


static func build_character(
		p_name: String,
		p_mode: String, # "playforge" or "springbone"
		p_skirt_color: Color = Color(0.24, 0.56, 0.92),
		p_cape_color: Color = Color(0.84, 0.26, 0.30),
		p_include_cape: bool = true,
		p_include_visuals: bool = true) -> Dictionary:
	var root := Node3D.new()
	root.name = p_name

	var sk := Skeleton3D.new()
	sk.name = "Skeleton3D"
	sk.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
	root.add_child(sk)

	# 1. Core body skeleton.
	var pelvis := _add_bone(sk, "Pelvis", -1, Vector3(0.0, 0.95, 0.0))
	var spine := _add_bone(sk, "Spine", pelvis, Vector3(0.0, 0.42, 0.0))
	var head := _add_bone(sk, "Head", spine, Vector3(0.0, 0.14, 0.0))
	var thigh_l := _add_bone(sk, "Thigh_L", pelvis, Vector3(-0.11, -0.04, 0.0))
	var shin_l := _add_bone(sk, "Shin_L", thigh_l, Vector3(0.0, -0.44, 0.0))
	var thigh_r := _add_bone(sk, "Thigh_R", pelvis, Vector3(0.11, -0.04, 0.0))
	var shin_r := _add_bone(sk, "Shin_R", thigh_r, Vector3(0.0, -0.44, 0.0))

	# 2. Skirt chains (8 chains around Pelvis, 4 bones each = 32 cloth bones).
	var skirt_chains: Array = []
	var skirt_chain_names: Array = []
	for c in range(SKIRT_CHAINS):
		var angle: float = TAU * float(c) / float(SKIRT_CHAINS)
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		var ids := PackedInt32Array()
		var names := PackedStringArray()
		var parent_idx: int = pelvis
		for k in range(SKIRT_SEGMENTS):
			var bname := "Skirt_%d_%d" % [c, k]
			var offset: Vector3
			if k == 0:
				offset = radial * SKIRT_TOP_RADIUS + Vector3(0.0, -0.02, 0.0)
			else:
				offset = Vector3(radial.x * SKIRT_FLARE, -SKIRT_SEG_LEN, radial.z * SKIRT_FLARE)
			var bidx := _add_bone(sk, bname, parent_idx, offset)
			ids.append(bidx)
			names.append(bname)
			parent_idx = bidx
		skirt_chains.append(ids)
		skirt_chain_names.append(names)

	# 3. Cape chains (5 chains hanging from Spine shoulders, 4 bones each = 20 bones).
	var cape_chains: Array = []
	var cape_chain_names: Array = []
	if p_include_cape:
		for c in range(CAPE_CHAINS):
			var u: float = float(c) / float(CAPE_CHAINS - 1) - 0.5
			var ids := PackedInt32Array()
			var names := PackedStringArray()
			var parent_idx: int = spine
			for k in range(CAPE_SEGMENTS):
				var bname := "Cape_%d_%d" % [c, k]
				var offset: Vector3
				if k == 0:
					offset = Vector3(u * CAPE_WIDTH, 0.08, -0.17)
				else:
					offset = Vector3(0.0, -CAPE_SEG_LEN, -0.025)
				var bidx := _add_bone(sk, bname, parent_idx, offset)
				ids.append(bidx)
				names.append(bname)
				parent_idx = bidx
			cape_chains.append(ids)
			cape_chain_names.append(names)

	sk.reset_bone_poses()
	sk.force_update_all_bone_transforms()

	# 4. Visual body & skinned cloth meshes.
	if p_include_visuals:
		_attach_body_visuals(sk, pelvis, spine, head, thigh_l, shin_l, thigh_r, shin_r)
		var skirt_mesh := _build_skinned_grid_mesh(sk, skirt_chains, true, SKIRT_SEG_LEN, p_skirt_color)
		skirt_mesh.name = "SkirtMesh"
		sk.add_child(skirt_mesh)
		if p_include_cape:
			var cape_mesh := _build_skinned_grid_mesh(sk, cape_chains, false, CAPE_SEG_LEN, p_cape_color)
			cape_mesh.name = "CapeMesh"
			sk.add_child(cape_mesh)

	# 5. Cloth solver attachment (PlayForge BoneCloth vs Godot SpringBoneSimulator3D).
	var skirt_mod: Node = null
	var cape_mod: Node = null
	var spring_sim: SpringBoneSimulator3D = null

	if p_mode == "playforge":
		var sm := ClothModifier3D.new()
		sm.name = "PlayForgeSkirtCloth"
		sm.chain_bone_names = skirt_chain_names
		sm.wrap_loop = true
		sm.end_bone_length = SKIRT_SEG_LEN
		sm.lateral_stiffness = 0.99
		sm.shear_stiffness = 0.80
		sm.bend_stiffness = 0.45
		sm.pose_stiffness = 0.14
		sm.enable_backstop = true
		sm.backstop_distance = 0.015
		sm.backstop_radius = 0.28
		sm.edge_collision = true
		sm.particle_radius = 0.022
		sm.damping = 3.0
		_add_playforge_leg_colliders(sm)
		sk.add_child(sm)
		skirt_mod = sm

		if p_include_cape:
			var cm := ClothModifier3D.new()
			cm.name = "PlayForgeCapeCloth"
			cm.chain_bone_names = cape_chain_names
			cm.wrap_loop = false
			cm.end_bone_length = CAPE_SEG_LEN
			cm.lateral_stiffness = 0.92
			cm.shear_stiffness = 0.65
			cm.bend_stiffness = 0.35
			cm.pose_stiffness = 0.08
			cm.enable_backstop = true
			cm.backstop_distance = 0.02
			cm.backstop_radius = 0.35
			cm.edge_collision = true
			cm.particle_radius = 0.022
			cm.damping = 2.6
			_add_playforge_torso_collider(cm)
			sk.add_child(cm)
			cape_mod = cm
	elif p_mode == "springbone":
		spring_sim = SpringBoneSimulator3D.new()
		spring_sim.name = "GodotSpringBone"
		var total_chains: Array = []
		total_chains.append_array(skirt_chain_names)
		if p_include_cape:
			total_chains.append_array(cape_chain_names)
		spring_sim.setting_count = total_chains.size()
		for i in range(total_chains.size()):
			var names: PackedStringArray = total_chains[i]
			spring_sim.set_root_bone_name(i, names[0])
			spring_sim.set_end_bone_name(i, names[names.size() - 1])
			spring_sim.set_extend_end_bone(i, true)
			spring_sim.set_end_bone_length(i, SKIRT_SEG_LEN if i < skirt_chain_names.size() else CAPE_SEG_LEN)
			spring_sim.set_radius(i, 0.022)
			spring_sim.set_stiffness(i, 0.35)
			spring_sim.set_drag(i, 0.25)
			spring_sim.set_gravity(i, 0.45)
			spring_sim.set_enable_all_child_collisions(i, true)
		_add_springbone_leg_colliders(spring_sim)
		sk.add_child(spring_sim)
		# Resolve bone names immediately so synchronous frame-0 headless tests also step SpringBoneSimulator3D.
		for i in range(total_chains.size()):
			var names: PackedStringArray = total_chains[i]
			spring_sim.set_root_bone_name(i, names[0])
			spring_sim.set_end_bone_name(i, names[names.size() - 1])
		spring_sim.reset()

	return {
		"root": root,
		"skeleton": sk,
		"pelvis": pelvis,
		"spine": spine,
		"thigh_l": thigh_l,
		"shin_l": shin_l,
		"thigh_r": thigh_r,
		"shin_r": shin_r,
		"skirt_chains": skirt_chains,
		"skirt_chain_names": skirt_chain_names,
		"cape_chains": cape_chains,
		"cape_chain_names": cape_chain_names,
		"skirt_modifier": skirt_mod,
		"cape_modifier": cape_mod,
		"spring_sim": spring_sim,
	}


static func _add_bone(sk: Skeleton3D, p_name: String, p_parent: int, p_origin: Vector3) -> int:
	var idx := sk.add_bone(p_name)
	if p_parent >= 0:
		sk.set_bone_parent(idx, p_parent)
	sk.set_bone_rest(idx, Transform3D(Basis.IDENTITY, p_origin))
	sk.set_bone_pose_position(idx, p_origin)
	sk.set_bone_pose_rotation(idx, Quaternion.IDENTITY)
	return idx


static func _add_playforge_leg_colliders(p_mod: ClothModifier3D) -> void:
	for side in ["L", "R"]:
		var thigh_col := ClothCollider3D.new()
		thigh_col.name = "ThighCollider_" + side
		thigh_col.shape_type = ClothCollider3D.ShapeType.TAPERED_CAPSULE
		thigh_col.bone_name = "Thigh_" + side
		thigh_col.local_p0 = Vector3(0.0, -0.08, 0.0)
		thigh_col.local_p1 = Vector3(0.0, -0.44, 0.0)
		thigh_col.radius_0 = 0.095
		thigh_col.radius_1 = 0.072
		p_mod.add_child(thigh_col)

		var shin_col := ClothCollider3D.new()
		shin_col.name = "ShinCollider_" + side
		shin_col.shape_type = ClothCollider3D.ShapeType.TAPERED_CAPSULE
		shin_col.bone_name = "Shin_" + side
		shin_col.local_p0 = Vector3(0.0, 0.0, 0.0)
		shin_col.local_p1 = Vector3(0.0, -0.40, 0.0)
		shin_col.radius_0 = 0.068
		shin_col.radius_1 = 0.052
		p_mod.add_child(shin_col)

	var pelvis_col := ClothCollider3D.new()
	pelvis_col.name = "PelvisCollider"
	pelvis_col.shape_type = ClothCollider3D.ShapeType.SPHERE
	pelvis_col.bone_name = "Pelvis"
	pelvis_col.local_p0 = Vector3(0.0, -0.02, 0.0)
	pelvis_col.radius_0 = 0.165
	p_mod.add_child(pelvis_col)


static func _add_playforge_torso_collider(p_mod: ClothModifier3D) -> void:
	var torso_col := ClothCollider3D.new()
	torso_col.name = "TorsoCollider"
	torso_col.shape_type = ClothCollider3D.ShapeType.TAPERED_CAPSULE
	torso_col.bone_name = "Pelvis"
	torso_col.local_p0 = Vector3(0.0, 0.02, 0.02)
	torso_col.local_p1 = Vector3(0.0, 0.44, 0.02)
	torso_col.radius_0 = 0.16
	torso_col.radius_1 = 0.17
	p_mod.add_child(torso_col)


static func _add_springbone_leg_colliders(p_sim: SpringBoneSimulator3D) -> void:
	for side in ["L", "R"]:
		var cap := SpringBoneCollisionCapsule3D.new()
		cap.name = "SpringThigh_" + side
		cap.bone_name = "Thigh_" + side
		cap.position_offset = Vector3(0.0, -0.22, 0.0)
		cap.radius = 0.10
		cap.height = 0.56
		p_sim.add_child(cap)
	var sph := SpringBoneCollisionSphere3D.new()
	sph.name = "SpringPelvis"
	sph.bone_name = "Pelvis"
	sph.radius = 0.165
	p_sim.add_child(sph)


static func _attach_body_visuals(
		sk: Skeleton3D,
		pelvis: int, spine: int, head: int,
		thigh_l: int, shin_l: int, thigh_r: int, shin_r: int) -> void:
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.24, 0.27, 0.33)
	body_mat.roughness = 0.65

	var accent_mat := StandardMaterial3D.new()
	accent_mat.albedo_color = Color(0.86, 0.78, 0.70)
	accent_mat.roughness = 0.55

	_attach_bone_capsule(sk, pelvis, Vector3(0.0, 0.21, 0.0), 0.16, 0.50, body_mat)
	_attach_bone_sphere(sk, head, Vector3(0.0, 0.0, 0.0), 0.125, accent_mat)
	_attach_bone_capsule(sk, thigh_l, Vector3(0.0, -0.22, 0.0), 0.095, 0.46, body_mat)
	_attach_bone_capsule(sk, shin_l, Vector3(0.0, -0.20, 0.0), 0.068, 0.42, body_mat)
	_attach_bone_capsule(sk, thigh_r, Vector3(0.0, -0.22, 0.0), 0.095, 0.46, body_mat)
	_attach_bone_capsule(sk, shin_r, Vector3(0.0, -0.20, 0.0), 0.068, 0.42, body_mat)


static func _attach_bone_capsule(sk: Skeleton3D, bone_idx: int, offset: Vector3, radius: float, height: float, mat: Material) -> void:
	var ba := BoneAttachment3D.new()
	ba.bone_idx = bone_idx
	sk.add_child(ba)
	var mi := MeshInstance3D.new()
	var m := CapsuleMesh.new()
	m.radius = radius
	m.height = height
	mi.mesh = m
	mi.position = offset
	mi.material_override = mat
	ba.add_child(mi)


static func _attach_bone_sphere(sk: Skeleton3D, bone_idx: int, offset: Vector3, radius: float, mat: Material) -> void:
	var ba := BoneAttachment3D.new()
	ba.bone_idx = bone_idx
	sk.add_child(ba)
	var mi := MeshInstance3D.new()
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	mi.mesh = m
	mi.position = offset
	mi.material_override = mat
	ba.add_child(mi)


static func _build_skinned_grid_mesh(
		sk: Skeleton3D,
		p_chains: Array,
		p_wrap: bool,
		p_end_len: float,
		p_color: Color) -> MeshInstance3D:
	var cols: int = p_chains.size()
	var rows: int = (p_chains[0] as PackedInt32Array).size() + 1

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()

	for c in range(cols):
		var chain: PackedInt32Array = p_chains[c]
		for r in range(rows):
			var pos: Vector3
			var bone_idx: int
			if r < chain.size():
				bone_idx = chain[r]
				pos = sk.get_bone_global_rest(bone_idx).origin
			else:
				bone_idx = chain[chain.size() - 1]
				var prev_pos: Vector3 = sk.get_bone_global_rest(chain[chain.size() - 2]).origin
				var last_pos: Vector3 = sk.get_bone_global_rest(bone_idx).origin
				var dir: Vector3 = (last_pos - prev_pos).normalized()
				pos = last_pos + dir * p_end_len
			verts.append(pos)
			normals.append(Vector3(0.0, 0.0, 1.0))
			uvs.append(Vector2(float(c) / float(max(1, cols - 1)), float(r) / float(max(1, rows - 1))))
			bones.append(bone_idx)
			bones.append(0)
			bones.append(0)
			bones.append(0)
			weights.append(1.0)
			weights.append(0.0)
			weights.append(0.0)
			weights.append(0.0)

	var col_pairs: int = cols if p_wrap else (cols - 1)
	for c in range(col_pairs):
		var cn: int = (c + 1) % cols
		for r in range(rows - 1):
			var v00: int = c * rows + r
			var v01: int = c * rows + (r + 1)
			var v10: int = cn * rows + r
			var v11: int = cn * rows + (r + 1)
			indices.append(v00)
			indices.append(v10)
			indices.append(v11)
			indices.append(v00)
			indices.append(v11)
			indices.append(v01)

	# Compute smooth rest normals.
	var acc_n := PackedVector3Array()
	acc_n.resize(verts.size())
	for i in range(0, indices.size(), 3):
		var a := verts[indices[i]]
		var b := verts[indices[i + 1]]
		var c := verts[indices[i + 2]]
		var fn := (b - a).cross(c - a)
		acc_n[indices[i]] += fn
		acc_n[indices[i + 1]] += fn
		acc_n[indices[i + 2]] += fn
	for i in range(acc_n.size()):
		normals[i] = acc_n[i].normalized() if acc_n[i].length_squared() > 1e-6 else Vector3.UP

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	arrays[Mesh.ARRAY_INDEX] = indices

	var arr_mesh := ArrayMesh.new()
	arr_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mat := StandardMaterial3D.new()
	mat.albedo_color = p_color
	mat.roughness = 0.55
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	arr_mesh.surface_set_material(0, mat)

	var mi := MeshInstance3D.new()
	mi.mesh = arr_mesh
	mi.skin = sk.create_skin_from_rest_transforms()
	return mi


static func step_skeleton_modifiers_sync(p_skeleton: Skeleton3D, p_delta: float) -> void:
	p_skeleton.advance(p_delta)
	p_skeleton.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)


static func apply_animated_motion(p_char: Dictionary, p_time: float, p_kick_enabled: bool) -> void:
	var sk: Skeleton3D = p_char["skeleton"]
	# Reset animated bones before modifiers run.
	sk.reset_bone_poses()

	if p_kick_enabled:
		var phase: float = sin(p_time * 3.8)
		var kick_l: float = max(0.0, phase) * 1.15
		var kick_r: float = max(0.0, -phase) * 1.15
		sk.set_bone_pose_rotation(p_char["thigh_l"], Quaternion(Vector3.RIGHT, kick_l))
		sk.set_bone_pose_rotation(p_char["shin_l"], Quaternion(Vector3.RIGHT, -kick_l * 0.45))
		sk.set_bone_pose_rotation(p_char["thigh_r"], Quaternion(Vector3.RIGHT, kick_r))
		sk.set_bone_pose_rotation(p_char["shin_r"], Quaternion(Vector3.RIGHT, -kick_r * 0.45))
		# Subtle hip sway.
		sk.set_bone_pose_rotation(p_char["pelvis"], Quaternion(Vector3.UP, sin(p_time * 1.9) * 0.18))


static func step_and_measure_skirt_lateral_stretch(
		p_char: Dictionary,
		p_rest_lengths: PackedFloat32Array,
		p_delta: float) -> float:
	# Skeleton3D restores BonePoseBackup immediately after emitting skeleton_updated,
	# so modified poses (both SpringBoneSimulator3D and ClothModifier3D) MUST be sampled
	# inside skeleton_updated — the exact pose uploaded to RenderingServer skins.
	var sk: Skeleton3D = p_char["skeleton"]
	var result := [0.0]
	var cb := func() -> void:
		result[0] = measure_skirt_lateral_stretch(p_char, p_rest_lengths)
	sk.skeleton_updated.connect(cb, CONNECT_ONE_SHOT)
	step_skeleton_modifiers_sync(sk, p_delta)
	return float(result[0])


static func measure_skirt_lateral_stretch(p_char: Dictionary, p_rest_lengths: PackedFloat32Array) -> float:
	var sk: Skeleton3D = p_char["skeleton"]
	sk.force_update_all_bone_transforms()
	var chains: Array = p_char["skirt_chains"]
	var max_err: float = 0.0
	var idx: int = 0
	for c in range(chains.size()):
		var cn: int = (c + 1) % chains.size()
		var ch0: PackedInt32Array = chains[c]
		var ch1: PackedInt32Array = chains[cn]
		for k in range(1, ch0.size()):
			var p0: Vector3 = sk.get_bone_global_pose(ch0[k]).origin
			var p1: Vector3 = sk.get_bone_global_pose(ch1[k]).origin
			var cur_d: float = p0.distance_to(p1)
			var rest_d: float = p_rest_lengths[idx]
			idx += 1
			if rest_d > 1e-5:
				max_err = max(max_err, abs(cur_d - rest_d) / rest_d)
	return max_err


static func capture_skirt_rest_lateral_lengths(p_char: Dictionary) -> PackedFloat32Array:
	var sk: Skeleton3D = p_char["skeleton"]
	sk.force_update_all_bone_transforms()
	var chains: Array = p_char["skirt_chains"]
	var out := PackedFloat32Array()
	for c in range(chains.size()):
		var cn: int = (c + 1) % chains.size()
		var ch0: PackedInt32Array = chains[c]
		var ch1: PackedInt32Array = chains[cn]
		for k in range(1, ch0.size()):
			var p0: Vector3 = sk.get_bone_global_pose(ch0[k]).origin
			var p1: Vector3 = sk.get_bone_global_pose(ch1[k]).origin
			out.append(p0.distance_to(p1))
	return out
