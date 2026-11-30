extends Node3D

var _left_bundle: Dictionary = {}
var _right_bundle: Dictionary = {}
var _cloth_world: Object = null
var _wind_zone: ClothWindZone3D = null
var _hud_label: Label = null

var _sim_time: float = 0.0
var _wind_enabled: bool = true
var _kick_enabled: bool = true
var _skin_only_lod: bool = false
var _paused: bool = false


static func build_highres_skirt_mesh(
		p_skeleton: Skeleton3D,
		p_pelvis_bone: int,
		p_cols: int = 48,
		p_rows: int = 32,
		p_top_r: float = 0.23,
		p_bottom_r: float = 0.42,
		p_height: float = 0.68,
		p_color: Color = Color(0.20, 0.62, 0.94)) -> Dictionary:
	var pelvis_y: float = p_skeleton.get_bone_global_rest(p_pelvis_bone).origin.y - 0.02
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()

	for r in range(p_rows):
		var v: float = float(r) / float(p_rows - 1)
		var rad: float = lerpf(p_top_r, p_bottom_r, v)
		var y: float = pelvis_y - v * p_height
		for c in range(p_cols):
			var u: float = float(c) / float(p_cols)
			var ang: float = u * TAU
			var dir := Vector3(cos(ang), 0.0, sin(ang))
			verts.append(Vector3(dir.x * rad, y, dir.z * rad))
			normals.append(dir)
			uvs.append(Vector2(u, v))
			bones.append(p_pelvis_bone)
			bones.append(0)
			bones.append(0)
			bones.append(0)
			weights.append(1.0)
			weights.append(0.0)
			weights.append(0.0)
			weights.append(0.0)

	for r in range(p_rows - 1):
		for c in range(p_cols):
			var cn: int = (c + 1) % p_cols
			var v00: int = r * p_cols + c
			var v10: int = r * p_cols + cn
			var v01: int = (r + 1) * p_cols + c
			var v11: int = (r + 1) * p_cols + cn
			indices.append(v00)
			indices.append(v10)
			indices.append(v11)
			indices.append(v00)
			indices.append(v11)
			indices.append(v01)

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
	mat.roughness = 0.50
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	arr_mesh.surface_set_material(0, mat)

	var cd := ClothData.new()
	cd.initialize_for_mesh(arr_mesh, 0, ClothData.VertexState.MOVE, 0.0, 0.015, 1.0)
	# Pin the top 2 rows cleanly to Pelvis.
	for r in range(2):
		for c in range(p_cols):
			cd.vertex_states[r * p_cols + c] = int(ClothData.VertexState.FIXED)

	return {"mesh": arr_mesh, "cloth_data": cd}


static func build_highres_cape_mesh(
		p_skeleton: Skeleton3D,
		p_spine_bone: int,
		p_cols: int = 50,
		p_rows: int = 50,
		p_width: float = 0.54,
		p_height: float = 0.88,
		p_color: Color = Color(0.86, 0.24, 0.34)) -> Dictionary:
	var spine_origin: Vector3 = p_skeleton.get_bone_global_rest(p_spine_bone).origin
	var top_y: float = spine_origin.y + 0.06
	var base_z: float = -0.18

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()

	for r in range(p_rows):
		var v: float = float(r) / float(p_rows - 1)
		var y: float = top_y - v * p_height
		var z: float = base_z - v * 0.06
		for c in range(p_cols):
			var u: float = float(c) / float(p_cols - 1)
			var x: float = (u - 0.5) * p_width * (1.0 + 0.25 * v)
			verts.append(Vector3(x, y, z))
			# Outward normal points away from character back (-Z).
			normals.append(Vector3(0.0, 0.0, -1.0))
			uvs.append(Vector2(u, v))
			bones.append(p_spine_bone)
			bones.append(0)
			bones.append(0)
			bones.append(0)
			weights.append(1.0)
			weights.append(0.0)
			weights.append(0.0)
			weights.append(0.0)

	for r in range(p_rows - 1):
		for c in range(p_cols - 1):
			var v00: int = r * p_cols + c
			var v10: int = r * p_cols + (c + 1)
			var v01: int = (r + 1) * p_cols + c
			var v11: int = (r + 1) * p_cols + (c + 1)
			indices.append(v00)
			indices.append(v01)
			indices.append(v11)
			indices.append(v00)
			indices.append(v11)
			indices.append(v10)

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
	mat.roughness = 0.48
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	arr_mesh.surface_set_material(0, mat)

	var cd := ClothData.new()
	cd.initialize_for_mesh(arr_mesh, 0, ClothData.VertexState.MOVE, 0.0, 0.015, 1.0)
	for r in range(2):
		for c in range(p_cols):
			cd.vertex_states[r * p_cols + c] = int(ClothData.VertexState.FIXED)

	return {"mesh": arr_mesh, "cloth_data": cd}


static func build_mesh_cloth_character(
		p_name: String,
		p_bend_stiffness: float,
		p_reduction_cell: float,
		p_skirt_color: Color,
		p_cape_color: Color,
		p_include_visuals: bool = true) -> Dictionary:
	var root := Node3D.new()
	root.name = p_name

	var sk := Skeleton3D.new()
	sk.name = "Skeleton3D"
	sk.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
	root.add_child(sk)

	var pelvis := ClothCharacterBuilder._add_bone(sk, "Pelvis", -1, Vector3(0.0, 0.95, 0.0))
	var spine := ClothCharacterBuilder._add_bone(sk, "Spine", pelvis, Vector3(0.0, 0.42, 0.0))
	var head := ClothCharacterBuilder._add_bone(sk, "Head", spine, Vector3(0.0, 0.14, 0.0))
	var thigh_l := ClothCharacterBuilder._add_bone(sk, "Thigh_L", pelvis, Vector3(-0.11, -0.04, 0.0))
	var shin_l := ClothCharacterBuilder._add_bone(sk, "Shin_L", thigh_l, Vector3(0.0, -0.44, 0.0))
	var thigh_r := ClothCharacterBuilder._add_bone(sk, "Thigh_R", pelvis, Vector3(0.11, -0.04, 0.0))
	var shin_r := ClothCharacterBuilder._add_bone(sk, "Shin_R", thigh_r, Vector3(0.0, -0.44, 0.0))
	sk.reset_bone_poses()
	sk.force_update_all_bone_transforms()

	if p_include_visuals:
		ClothCharacterBuilder._attach_body_visuals(sk, pelvis, spine, head, thigh_l, shin_l, thigh_r, shin_r)

	var skin := sk.create_skin_from_rest_transforms()

	# High-res 1,536-vertex skirt + 2,500-vertex cape.
	var skirt_pkg := build_highres_skirt_mesh(sk, pelvis, 48, 32, 0.23, 0.42, 0.68, p_skirt_color)
	var skirt_mi := MeshInstance3D.new()
	skirt_mi.name = "HighResSkirtMesh"
	skirt_mi.mesh = skirt_pkg["mesh"]
	skirt_mi.skin = skin
	sk.add_child(skirt_mi)

	var skirt_mod := MeshClothModifier3D.new()
	skirt_mod.name = "SkirtMeshCloth"
	skirt_mod.target_mesh_path = NodePath("../HighResSkirtMesh")
	skirt_mod.cloth_data = skirt_pkg["cloth_data"]
	skirt_mod.reduction_cell_size = p_reduction_cell
	skirt_mod.bend_stiffness = p_bend_stiffness
	skirt_mod.stretch_stiffness = 0.99
	skirt_mod.enable_backstop = true
	skirt_mod.backstop_distance = 0.015
	skirt_mod.backstop_radius = 0.30
	skirt_mod.edge_collision = true
	for side in ["L", "R"]:
		var tc := ClothCollider3D.new()
		tc.shape_type = ClothCollider3D.ShapeType.TAPERED_CAPSULE
		tc.bone_name = "Thigh_" + side
		tc.local_p0 = Vector3(0.0, -0.08, 0.0)
		tc.local_p1 = Vector3(0.0, -0.44, 0.0)
		tc.radius_0 = 0.095
		tc.radius_1 = 0.072
		skirt_mod.add_child(tc)
	var pc := ClothCollider3D.new()
	pc.shape_type = ClothCollider3D.ShapeType.SPHERE
	pc.bone_name = "Pelvis"
	pc.local_p0 = Vector3(0.0, -0.02, 0.0)
	pc.radius_0 = 0.165
	skirt_mod.add_child(pc)
	sk.add_child(skirt_mod)

	var cape_pkg := build_highres_cape_mesh(sk, spine, 50, 50, 0.54, 0.88, p_cape_color)
	var cape_mi := MeshInstance3D.new()
	cape_mi.name = "HighResCapeMesh"
	cape_mi.mesh = cape_pkg["mesh"]
	cape_mi.skin = skin
	sk.add_child(cape_mi)

	var cape_mod := MeshClothModifier3D.new()
	cape_mod.name = "CapeMeshCloth"
	cape_mod.target_mesh_path = NodePath("../HighResCapeMesh")
	cape_mod.cloth_data = cape_pkg["cloth_data"]
	cape_mod.reduction_cell_size = p_reduction_cell
	cape_mod.bend_stiffness = p_bend_stiffness
	cape_mod.stretch_stiffness = 0.98
	cape_mod.enable_backstop = true
	cape_mod.backstop_distance = 0.015
	cape_mod.backstop_radius = 0.35
	var torso_c := ClothCollider3D.new()
	torso_c.shape_type = ClothCollider3D.ShapeType.TAPERED_CAPSULE
	torso_c.bone_name = "Pelvis"
	torso_c.local_p0 = Vector3(0.0, 0.02, 0.02)
	torso_c.local_p1 = Vector3(0.0, 0.44, 0.02)
	torso_c.radius_0 = 0.16
	torso_c.radius_1 = 0.17
	cape_mod.add_child(torso_c)
	sk.add_child(cape_mod)

	return {
		"root": root,
		"skeleton": sk,
		"pelvis": pelvis,
		"spine": spine,
		"thigh_l": thigh_l,
		"shin_l": shin_l,
		"thigh_r": thigh_r,
		"shin_r": shin_r,
		"skirt_mi": skirt_mi,
		"skirt_mod": skirt_mod,
		"cape_mi": cape_mi,
		"cape_mod": cape_mod,
	}


func _ready() -> void:
	_setup_environment()
	_setup_characters()
	_setup_hud()


func _setup_environment() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.look_at_from_position(Vector3(0.42, 1.38, 3.10), Vector3(0.0, 0.88, 0.0), Vector3.UP)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38.0, 32.0, 0.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	add_child(sun)

	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-15.0, -135.0, 0.0)
	fill.light_energy = 0.45
	add_child(fill)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.10, 0.12, 0.16)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.28, 0.32, 0.40)
	env.ambient_light_energy = 0.78
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var floor_mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12.0, 12.0)
	floor_mi.mesh = plane
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.17, 0.19, 0.24)
	floor_mat.roughness = 0.85
	floor_mi.material_override = floor_mat
	add_child(floor_mi)


func _setup_characters() -> void:
	if MeshClothModifier3D.is_native_available():
		_cloth_world = ClassDB.instantiate(&"PlayForgeClothWorld")
		_cloth_world.call("configure_worker_pool", 4)

	_wind_zone = ClothWindZone3D.new()
	_wind_zone.wind_direction = Vector3(1.0, 0.06, -0.35).normalized()
	_wind_zone.wind_speed = 7.0
	_wind_zone.turbulence = 0.40
	_wind_zone.frequency = 1.6
	_wind_zone.moving_wind_factor = 0.40
	add_child(_wind_zone)

	# Left: Soft silk (bend=0.05) | Right: Structured fabric (Dihedral Bend=0.80 + Proxy Reduction)
	_left_bundle = build_mesh_cloth_character("MeshClothSilk", 0.05, 0.085, Color(0.86, 0.56, 0.22), Color(0.74, 0.34, 0.24), true)
	(_left_bundle["root"] as Node3D).position = Vector3(-1.12, 0.0, 0.0)
	add_child(_left_bundle["root"])

	_right_bundle = build_mesh_cloth_character("MeshClothStructured", 0.80, 0.085, Color(0.22, 0.64, 0.96), Color(0.88, 0.24, 0.36), true)
	(_right_bundle["root"] as Node3D).position = Vector3(1.12, 0.0, 0.0)
	add_child(_right_bundle["root"])

	if _cloth_world != null:
		for b in [_left_bundle, _right_bundle]:
			(b["skirt_mod"] as MeshClothModifier3D).set_shared_world(_cloth_world)
			(b["cape_mod"] as MeshClothModifier3D).set_shared_world(_cloth_world)

	_add_label("Skinned MeshCloth (Soft Bend 0.05)\n4,036 렌더 정점 → 자동 프록시 리덕션", Vector3(-1.12, 2.00, 0.0))
	_add_label("Skinned MeshCloth (Dihedral Bend 0.80)\n4,036 렌더 정점 · LRA · 백스톱 · 엣지 충돌", Vector3(1.12, 2.00, 0.0))


func _add_label(p_text: String, p_pos: Vector3) -> void:
	var lbl := Label3D.new()
	lbl.text = p_text
	lbl.position = p_pos
	lbl.font_size = 22
	lbl.pixel_size = 0.0038
	lbl.outline_size = 8
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(lbl)


func _setup_hud() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(16, 16)
	layer.add_child(panel)
	_hud_label = Label.new()
	panel.add_child(_hud_label)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_W: _wind_enabled = not _wind_enabled
			KEY_K: _kick_enabled = not _kick_enabled
			KEY_L: _skin_only_lod = not _skin_only_lod
			KEY_SPACE: _paused = not _paused
			KEY_R:
				_sim_time = 0.0
				for b in [_left_bundle, _right_bundle]:
					(b["skirt_mod"] as MeshClothModifier3D).reset_cloth()
					(b["cape_mod"] as MeshClothModifier3D).reset_cloth()


func step_simulation(p_delta: float) -> void:
	_sim_time += p_delta
	if _cloth_world != null and _wind_zone != null:
		_wind_zone.wind_speed = 7.0 if _wind_enabled else 0.0
		_wind_zone.apply_to_world(_cloth_world)

	var lod_state := MeshClothModifier3D.SimState.SKIN_ONLY if _skin_only_lod else MeshClothModifier3D.SimState.SIMULATE
	for b in [_left_bundle, _right_bundle]:
		(b["skirt_mod"] as MeshClothModifier3D).sim_state = lod_state
		(b["cape_mod"] as MeshClothModifier3D).sim_state = lod_state
		ClothCharacterBuilder.apply_animated_motion(b, _sim_time, _kick_enabled)
		ClothCharacterBuilder.step_skeleton_modifiers_sync(b["skeleton"] as Skeleton3D, p_delta)


func _physics_process(delta: float) -> void:
	if not _paused:
		step_simulation(delta)

	var rs: Dictionary = (_right_bundle["skirt_mod"] as MeshClothModifier3D).get_diagnostics()
	var rc: Dictionary = (_right_bundle["cape_mod"] as MeshClothModifier3D).get_diagnostics()
	var st_s: Dictionary = (_right_bundle["skirt_mod"] as MeshClothModifier3D).get_last_stats()
	var st_c: Dictionary = (_right_bundle["cape_mod"] as MeshClothModifier3D).get_last_stats()
	var total_render: int = int(rs.get("render_vertex_count", 0)) + int(rc.get("render_vertex_count", 0))
	var total_proxy: int = int(rs.get("proxy_vertex_count", 0)) + int(rc.get("proxy_vertex_count", 0))
	var red_pct: float = (1.0 - float(total_proxy) / maxf(1.0, float(total_render))) * 100.0
	_hud_label.text = (
		"PlayForge Cloth Phase 2 MeshCloth Lab  |  [W] Wind: %s  [K] Kick: %s  [L] LOD: %s\n" +
		"Proxy Reduction: %d Render Verts -> %d Proxy Verts (%.1f%% Reduced)  |  Dihedral Bends: %d  |  LRAs: %d\n" +
		"Right Char Solve: %.3f ms  |  GPU Upload: %.3f ms  |  Max Pen: %.4f m  |  LRA Ratio: %.3f"
	) % [
		"ON" if _wind_enabled else "OFF",
		"ON" if _kick_enabled else "OFF",
		"SKIN_ONLY" if _skin_only_lod else "SIMULATE",
		total_render, total_proxy, red_pct,
		int(rs.get("dihedral_bend_count", 0)) + int(rc.get("dihedral_bend_count", 0)),
		int(rs.get("lra_count", 0)) + int(rc.get("lra_count", 0)),
		float(st_s.get("solve_ms", 0.0)) + float(st_c.get("solve_ms", 0.0)),
		float(st_s.get("upload_ms", 0.0)) + float(st_c.get("upload_ms", 0.0)),
		maxf(float(rs.get("max_collider_penetration", 0.0)), float(rc.get("max_collider_penetration", 0.0))),
		maxf(float(rs.get("max_lra_stretch_ratio", 0.0)), float(rc.get("max_lra_stretch_ratio", 0.0))),
	]
