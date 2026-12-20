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
		add_child(light)
	var floor_body := StaticBody3D.new()
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(16, 0.2, 12)
	collider.shape = shape
	floor_body.position.y = -0.1
	floor_body.add_child(collider)
	add_child(floor_body)
	box(shape.size, floor_body.position, Color("1b283a"))
	for i in range(-7, 8):
		box(Vector3(0.007, 0.002, 10), Vector3(i, 0, 0), Color("475973"))
		box(Vector3(16, 0.002, 0.007), Vector3(0, 0, i), Color("475973"))
	for radius in [1.85, 1.94, 3.8]:
		ring(radius, Color("52718b"))
	for i in range(-9, 10):
		var x := i * 0.72
		box(Vector3(0.67, 6, 0.22), Vector3(x, 2, -4.8), Color("172438"))
		box(Vector3(0.03, 1.5, 0.04), Vector3(x, 1, -4.65), Color("416984"), true)
	for y in [0.12, 0.18]:
		box(Vector3(16, 0.016, 0.04), Vector3(0, y, -4.45), Color("71b6ce"), true)
	var halo := ring(1.53, Color("729aba"))
	halo.rotation.x = PI / 2
	halo.position = Vector3(0, 1.05, -4.2)
