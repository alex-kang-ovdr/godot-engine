extends SceneTree

const INPUT_DIR := "res://local/ovdr-source/fbx"
const OUTPUT_DIR := "res://local/kawaii-map"
const MODELS := ["Pedestal", "BoardFrame", "Placard_176", "Placard_230", "Placard_280"]

var bounds_min := Vector3.ZERO
var bounds_max := Vector3.ZERO
var has_bounds := false

func _initialize() -> void:
	print("FBX prop cook start")
	call_deferred("_cook_all")

func _cook_all() -> void:
	var dir := DirAccess.open(OUTPUT_DIR)
	if dir == null and DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT_DIR)) != OK:
		_fail("Cannot create output directory")
		return
	for model in MODELS:
		if not _cook_one(model):
			quit(1)
			return
	quit(0)

func _cook_one(model: String) -> bool:
	var input_path := INPUT_DIR + "/SM_KPS_" + model + ".fbx"
	var output_path := OUTPUT_DIR + "/SM_KPS_" + model + ".bytes"
	var fbx := FBXDocument.new()
	var fbx_state := FBXState.new()
	var err := fbx.append_from_file(ProjectSettings.globalize_path(input_path), fbx_state)
	if err != OK:
		_fail("FBX import failed %s (%s)" % [input_path, error_string(err)])
		return false
	var imported := fbx.generate_scene(fbx_state)
	if imported == null:
		_fail("FBX scene generation failed: " + input_path)
		return false
	var baked_root := Node3D.new()
	baked_root.name = "SM_KPS_" + model
	bounds_min = Vector3.ZERO
	bounds_max = Vector3.ZERO
	has_bounds = false
	_collect_meshes(imported, Transform3D.IDENTITY, baked_root)
	imported.free()
	if baked_root.get_child_count() == 0:
		baked_root.free()
		_fail("No mesh surfaces found: " + input_path)
		return false
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	err = gltf.append_from_scene(baked_root, state)
	if err != OK:
		baked_root.free()
		_fail("GLB scene encoding failed %s (%s)" % [model, error_string(err)])
		return false
	var bytes := gltf.generate_buffer(state)
	baked_root.free()
	if bytes.size() < 20 or bytes.decode_u32(0) != 0x46546C67 or bytes.decode_u32(4) != 2 or bytes.decode_u32(8) != bytes.size():
		_fail("Generated data is not a complete GLB 2.0: " + model)
		return false
	var json_length := bytes.decode_u32(12)
	if json_length <= 0 or 20 + json_length > bytes.size():
		_fail("Generated GLB JSON chunk is invalid: " + model)
		return false
	var glb_json: Variant = JSON.parse_string(bytes.slice(20, 20 + json_length).get_string_from_utf8().strip_edges())
	if not glb_json is Dictionary or glb_json.get("meshes", []).is_empty() or not glb_json.get("images", []).is_empty():
		_fail("Generated GLB must contain mesh geometry and no external textures: " + model)
		return false
	if glb_json.get("buffers", []).size() != 1 or glb_json.buffers[0].has("uri"):
		_fail("Generated GLB is not self-contained: " + model)
		return false
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if file == null:
		_fail("Cannot write " + output_path)
		return false
	file.store_buffer(bytes)
	file.close()
	var bounds_size := bounds_max - bounds_min
	print("COOKED %s AABB origin=%s size=%s front=+X (FBX target is right-handed Y-up)" % [output_path, bounds_min, bounds_size])
	return true

func _collect_meshes(node: Node, parent_xf: Transform3D, output_root: Node3D) -> void:
	var node_xf := parent_xf
	if node is Node3D:
		node_xf = parent_xf * (node as Node3D).transform
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var source_mesh: Mesh = (node as MeshInstance3D).mesh
		var baked := ArrayMesh.new()
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color.WHITE
		for surface in source_mesh.get_surface_count():
			var arrays: Array = source_mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			if vertices.is_empty():
				continue
			var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var normal_matrix := node_xf.basis.inverse().transposed()
			for i in vertices.size():
				var p: Vector3 = node_xf * vertices[i]
				vertices[i] = p
				if not has_bounds:
					bounds_min = p
					bounds_max = p
					has_bounds = true
				else:
					bounds_min = bounds_min.min(p)
					bounds_max = bounds_max.max(p)
			arrays[Mesh.ARRAY_VERTEX] = vertices
			if not normals.is_empty():
				for i in normals.size():
					normals[i] = (normal_matrix * normals[i]).normalized()
				arrays[Mesh.ARRAY_NORMAL] = normals
			var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
			if tangents.size() >= vertices.size() * 4:
				for i in vertices.size():
					var base := i * 4
					var tangent := (node_xf.basis * Vector3(tangents[base], tangents[base + 1], tangents[base + 2])).normalized()
					tangents[base] = tangent.x
					tangents[base + 1] = tangent.y
					tangents[base + 2] = tangent.z
				arrays[Mesh.ARRAY_TANGENT] = tangents
			baked.add_surface_from_arrays(source_mesh.surface_get_primitive_type(surface), arrays)
			baked.surface_set_material(baked.get_surface_count() - 1, mat)
		if baked.get_surface_count() > 0:
			var instance := MeshInstance3D.new()
			instance.name = String(node.name).validate_node_name()
			instance.mesh = baked
			output_root.add_child(instance)
	for child in node.get_children():
		_collect_meshes(child, node_xf, output_root)

func _fail(message: String) -> void:
	push_error(message)
	quit(1)
