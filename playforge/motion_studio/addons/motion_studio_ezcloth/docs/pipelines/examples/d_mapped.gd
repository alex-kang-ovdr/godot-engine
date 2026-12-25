extends SceneTree

# Dynamic ArrayMesh with a fixed index buffer. World and mesh coordinates match.
const DT := 1.0 / 60.0
const RENDER := 9
const SIM := 3
var cloth: RefCounted
var mesh := ArrayMesh.new()
var rest := PackedVector3Array()
var render_rest := PackedVector3Array()
var frame := 0
var peak := 0.0

func grid(n: int) -> PackedVector3Array:
	var vertices := PackedVector3Array()
	for y in n:
		for x in n:
			vertices.append(Vector3(float(x) / (n - 1) - 0.5, 0.5 - float(y) / (n - 1), 0))
	return vertices

func indices(n: int) -> PackedInt32Array:
	var faces := PackedInt32Array()
	for y in n - 1:
		for x in n - 1:
			var i := y * n + x
			faces.append_array([i, i + n, i + 1, i + 1, i + n, i + n + 1])
	return faces

# Same diagonal as indices(). Bind the three barycentric weights once.
func bind_render() -> bool:
	var ids := PackedInt32Array()
	var weights := PackedFloat32Array()
	var travel := PackedFloat32Array()
	for y in RENDER:
		for x in RENDER:
			var uv := Vector2(x, y) * float(SIM - 1) / (RENDER - 1)
			var col := mini(int(uv.x), SIM - 2)
			var row := mini(int(uv.y), SIM - 2)
			var i := row * SIM + col
			var u := uv.x - col
			var v := uv.y - row
			if u + v <= 1:
				ids.append_array([i, i + SIM, i + 1])
				weights.append_array([1 - u - v, v, u])
			else:
				ids.append_array([i + 1, i + SIM, i + SIM + 1])
				weights.append_array([1 - v, 1 - u, u + v - 1])
			travel.append(30.0) # centimetres
	return cloth.bind_render(ids, weights, travel)

func _initialize() -> void:
	if not ClassDB.class_exists("EzClothSolver"):
		GDExtensionManager.load_extension("res://addons/motion_studio_ezcloth/bin/ezcloth.gdextension")
	cloth = ClassDB.instantiate("EzClothSolver")
	rest = grid(SIM)
	render_rest = grid(RENDER)
	var weights := PackedFloat32Array()
	for i in rest.size():
		weights.append(0.0 if i < SIM else 1.0)
	if not cloth.configure(rest, indices(SIM), weights, {"subSteps": 2, "maxTravelCm": 30.0}) or not bind_render():
		quit(1)
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = render_rest
	arrays[Mesh.ARRAY_INDEX] = indices(RENDER)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE)
	mesh.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	var node := MeshInstance3D.new()
	node.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color("49c5ad")
	node.material_override = mat
	root.add_child(node)
	var camera := Camera3D.new()
	camera.position.z = 1.25
	root.add_child(camera)

func _physics_process(_delta: float) -> bool:
	var force := Vector3(6.0 * sin(frame * DT * 5), -9.8, 7)
	var points: PackedVector3Array = cloth.advance(rest, PackedVector4Array(),
			Transform3D.IDENTITY, force, DT, frame == 0)
	if points.size() != rest.size():
		quit(1)
		return false
	var vertices: PackedVector3Array = cloth.transfer(render_rest)
	if vertices.size() != render_rest.size() or not vertices[0].is_equal_approx(render_rest[0]):
		quit(1)
		return false
	for i in vertices.size():
		if not vertices[i].is_finite() or (frame == 0 and not vertices[i].is_equal_approx(render_rest[i])):
			quit(1)
			return false
	peak = maxf(peak, vertices[-1].distance_to(render_rest[-1]))
	mesh.surface_update_vertex_region(0, 0, vertices.to_byte_array())
	frame += 1
	if frame == 120:
		print("d_mapped frames=120 sim=", rest.size(), " render=", vertices.size(), " peak_m=", peak)
		quit(0 if peak > 0.00001 else 1)
	return false
