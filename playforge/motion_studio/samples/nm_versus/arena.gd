extends Node3D

func mesh(shape: Mesh, pos: Vector3, tint: Color, glow := false) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.roughness = 0.64
	if glow:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	node.mesh = shape
	node.material_override = mat
	node.position = pos
	add_child(node)
	return node

func box(size: Vector3, at: Vector3, color: Color, glow := false) -> MeshInstance3D:
	var shape := BoxMesh.new()
	shape.size = size
	return mesh(shape, at, color, glow)

func ring(radius: float, color: Color) -> MeshInstance3D:
	var shape := TorusMesh.new()
	shape.inner_radius = radius - 0.008
	shape.outer_radius = radius + 0.008
	shape.rings = 96
	return mesh(shape, Vector3.ZERO, color, true)

func _append_colored_mesh(st: SurfaceTool, shape: PrimitiveMesh, xform: Transform3D, col: Color) -> void:
	var arrays: Array = shape.get_mesh_arrays()
	if arrays.is_empty():
		return
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms_v: Variant = arrays[Mesh.ARRAY_NORMAL]
	var norms: PackedVector3Array = norms_v if norms_v is PackedVector3Array else PackedVector3Array()
	var idxs_v: Variant = arrays[Mesh.ARRAY_INDEX]
	var idxs: PackedInt32Array = idxs_v if idxs_v is PackedInt32Array else PackedInt32Array()
	var n_xf := xform.basis.inverse().transposed()
	var has_n := norms.size() == verts.size()
	var count := idxs.size() if not idxs.is_empty() else verts.size()
	for k in count:
		var vi := idxs[k] if not idxs.is_empty() else k
		st.set_color(col)
		if has_n:
			st.set_normal((n_xf * norms[vi]).normalized())
		st.add_vertex(xform * verts[vi])

func _add_batched(st: SurfaceTool, unshaded: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 0.64
	if unshaded:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi

func _ready() -> void:
	var camera := Camera3D.new()
	camera.fov = 31
	camera.position = Vector3(0, 2.15, 6.65)
	add_child(camera)
	camera.look_at(Vector3(0, 1, 0))
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("121c2c")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("cde0ff")
	env.ambient_light_energy = 0.46
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.90
	world.environment = env
	add_child(world)
	var lights := [
		[Vector3(-42, -32, 0), Color("fff2df"), 0.72, true],
		[Vector3(-22, 150, 0), Color("9adfff"), 0.48, false],
		[Vector3(-12, 18, 0), Color("ffeede"), 0.26, false],
	]
	for cfg in lights:
		var light := DirectionalLight3D.new()
		light.rotation_degrees = cfg[0]
		light.light_color = cfg[1]
		light.light_energy = cfg[2]
		light.shadow_enabled = cfg[3]
		if cfg[3]:
			light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
			light.directional_shadow_max_distance = 14.0
		add_child(light)
	var floor_body := StaticBody3D.new()
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(16, 0.2, 12)
	collider.shape = shape
	floor_body.position.y = -0.1
	floor_body.add_child(collider)
	add_child(floor_body)

	# Batch all static shaded & glow arena geometry into 2 draw calls.
	var st_shaded := SurfaceTool.new()
	st_shaded.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_glow := SurfaceTool.new()
	st_glow.begin(Mesh.PRIMITIVE_TRIANGLES)

	var bm := BoxMesh.new()
	bm.size = shape.size
	_append_colored_mesh(st_shaded, bm, Transform3D(Basis.IDENTITY, floor_body.position), Color("1b283a"))

	var grid_z := BoxMesh.new()
	grid_z.size = Vector3(0.007, 0.002, 10)
	var grid_x := BoxMesh.new()
	grid_x.size = Vector3(16, 0.002, 0.007)
	var col_grid := Color("475973")
	for i in range(-7, 8):
		_append_colored_mesh(st_glow, grid_z, Transform3D(Basis.IDENTITY, Vector3(i, 0, 0)), col_grid)
		_append_colored_mesh(st_glow, grid_x, Transform3D(Basis.IDENTITY, Vector3(0, 0, i)), col_grid)

	var col_ring := Color("52718b")
	for radius in [1.85, 1.94, 3.8]:
		var tm := TorusMesh.new()
		tm.inner_radius = radius - 0.008
		tm.outer_radius = radius + 0.008
		tm.rings = 48
		tm.ring_segments = 12
		_append_colored_mesh(st_glow, tm, Transform3D.IDENTITY, col_ring)

	var wall_m := BoxMesh.new()
	wall_m.size = Vector3(0.67, 6, 0.22)
	var bar_v := BoxMesh.new()
	bar_v.size = Vector3(0.03, 1.5, 0.04)
	var col_wall := Color("172438")
	var col_bar_v := Color("416984")
	for i in range(-9, 10):
		var x := i * 0.72
		_append_colored_mesh(st_shaded, wall_m, Transform3D(Basis.IDENTITY, Vector3(x, 2, -4.8)), col_wall)
		_append_colored_mesh(st_glow, bar_v, Transform3D(Basis.IDENTITY, Vector3(x, 1, -4.65)), col_bar_v)

	var bar_h := BoxMesh.new()
	bar_h.size = Vector3(16, 0.016, 0.04)
	var col_bar_h := Color("71b6ce")
	for y in [0.12, 0.18]:
		_append_colored_mesh(st_glow, bar_h, Transform3D(Basis.IDENTITY, Vector3(0, y, -4.45)), col_bar_h)

	var halo_m := TorusMesh.new()
	halo_m.inner_radius = 1.53 - 0.008
	halo_m.outer_radius = 1.53 + 0.008
	halo_m.rings = 48
	halo_m.ring_segments = 12
	_append_colored_mesh(st_glow, halo_m, Transform3D(Basis(Vector3.RIGHT, PI / 2), Vector3(0, 1.05, -4.2)), Color("729aba"))

	_add_batched(st_shaded, false)
	_add_batched(st_glow, true)
