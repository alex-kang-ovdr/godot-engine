@tool
class_name NativeSceneAssets
extends RefCounted

var error := ""
var character_root: Node3D
var environment_root: Node3D
var mesh_count := 0
var vertex_count := 0
var triangle_count := 0
var texture_count := 0
var missing_textures: Array[String] = []
var cameras: Array = []
var _textures: Dictionary = {}
var _texture_alpha: Dictionary = {}

func clear() -> void:
	if is_instance_valid(character_root):
		character_root.queue_free()
	if is_instance_valid(environment_root):
		environment_root.queue_free()
	character_root = null
	environment_root = null
	_textures.clear()
	_texture_alpha.clear()

func load_manifest(path: String, skeleton: Skeleton3D, model_parent: Node3D, world_parent: Node3D, world_basis: Basis, expected_bones: Array) -> bool:
	error = ""
	var source := FileAccess.open(path, FileAccess.READ)
	if source == null or source.get_length() > 256 * 1024 * 1024:
		error = "원본 장면 변환 파일을 읽을 수 없습니다: " + path
		return false
	var json := JSON.new()
	if json.parse(source.get_as_text()) != OK or not json.data is Dictionary:
		error = "원본 장면 변환 파일의 JSON 형식이 올바르지 않습니다."
		return false
	var manifest: Dictionary = json.data
	if int(manifest.get("version", 0)) != 1 or not manifest.get("meshes") is Array:
		error = "지원하지 않는 원본 장면 변환 형식입니다."
		return false
	var next_character := Node3D.new()
	next_character.name = "OriginalCharacterAssets"
	var next_environment := Node3D.new()
	next_environment.name = "OriginalEnvironmentAssets"
	next_environment.basis = world_basis
	mesh_count = 0
	vertex_count = 0
	triangle_count = 0
	texture_count = 0
	missing_textures.clear()
	_textures.clear()
	_texture_alpha.clear()
	for mesh in manifest.meshes:
		var instance := _make_mesh(mesh, expected_bones)
		if instance == null:
			next_character.free()
			next_environment.free()
			return false
		next_character.add_child(instance)
	for mesh in manifest.get("environment", []):
		var instance := _make_mesh(mesh, [])
		if instance == null:
			next_character.free()
			next_environment.free()
			return false
		next_environment.add_child(instance)
		# 원본 환경 메시의 삼각형을 그대로 정적 충돌에도 사용한다.
		var faces: PackedVector3Array = instance.get_meta("source_collision_faces", PackedVector3Array())
		if faces.size() > 0:
			var collision := StaticBody3D.new()
			instance.add_child(collision)
			var shape := CollisionShape3D.new()
			var triangle_shape := ConcavePolygonShape3D.new()
			triangle_shape.set_faces(faces)
			shape.shape = triangle_shape
			collision.add_child(shape)
	if is_instance_valid(character_root):
		character_root.queue_free()
	if is_instance_valid(environment_root):
		environment_root.queue_free()
	character_root = next_character
	environment_root = next_environment
	model_parent.add_child(character_root)
	world_parent.add_child(environment_root)
	for child in character_root.get_children():
		if child is MeshInstance3D and child.skin != null:
			child.skeleton = child.get_path_to(skeleton)
	cameras = manifest.get("cameras", [])
	texture_count = _textures.size()
	return true

func _make_mesh(data: Variant, expected_bones: Array) -> MeshInstance3D:
	if not data is Dictionary or not data.get("surfaces") is Array:
		error = "장면 메시의 표면 데이터가 없습니다."
		return null
	var skin: Skin
	var names: Array = data.get("bone_names", [])
	var binds: Array = data.get("inverse_bind", [])
	if not names.is_empty():
		if names.size() != expected_bones.size() or binds.size() != names.size():
			error = "원본 메시와 실행 캐릭터의 본 수가 다릅니다: " + str(data.get("name", ""))
			return null
		skin = Skin.new()
		for index in names.size():
			if str(names[index]) != str(expected_bones[index]) or not _valid_matrix(binds[index]):
				error = "원본 메시의 스킨 바인딩이 실행 스켈레톤과 다릅니다."
				return null
			# SDK boneFromSkinMesh를 그대로 inverse bind로 사용한다.
			skin.add_bind(index, _matrix(binds[index]))
	var mesh := ArrayMesh.new()
	var collision_faces := PackedVector3Array()
	for surface in data.surfaces:
		var arrays := _surface_arrays(surface, names.size())
		if arrays.is_empty():
			return null
		var surface_index := mesh.get_surface_count()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		if mesh.get_surface_count() != surface_index + 1:
			error = "Godot 메시 표면 생성에 실패했습니다."
			return null
		mesh.surface_set_material(surface_index, _material(surface.get("material", {})))
		if names.is_empty():
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for index in arrays[Mesh.ARRAY_INDEX]:
				collision_faces.append(vertices[index])
	var instance := MeshInstance3D.new()
	var mesh_name := str(data.get("name", "")).strip_edges()
	if mesh_name.is_empty():
		mesh_name = str(data.get("source", "")).get_file().get_basename()
	if mesh_name.is_empty():
		mesh_name = "SourceMesh"
	instance.name = (mesh_name + "_" + str(mesh_count)).validate_node_name()
	instance.mesh = mesh
	instance.skin = skin
	instance.set_meta("source_collision_faces", collision_faces)
	instance.extra_cull_margin = 1.0
	if data.has("transform_cols"):
		if not _valid_matrix(data.transform_cols):
			error = "원본 장면 노드의 변환 행렬이 올바르지 않습니다."
			instance.free()
			return null
		instance.transform = _matrix(data.transform_cols)
	mesh_count += 1
	return instance

func _surface_arrays(surface: Variant, bone_count: int) -> Array:
	if not surface is Dictionary or not surface.get("positions") is Array or not surface.get("indices") is Array:
		error = "메시 정점 또는 인덱스 데이터가 없습니다."
		return []
	var positions: Array = surface.positions
	var indices: Array = surface.indices
	if positions.is_empty() or positions.size() > 2000000 or indices.is_empty() or indices.size() % 3 != 0:
		error = "메시 크기 또는 삼각형 인덱스 수가 올바르지 않습니다."
		return []
	var normals: Array = surface.get("normals", [])
	var uvs: Array = surface.get("uvs", [])
	var bones: Array = surface.get("bones", [])
	var weights: Array = surface.get("weights", [])
	if (not normals.is_empty() and normals.size() != positions.size()) or (not uvs.is_empty() and uvs.size() != positions.size()):
		error = "정점과 노멀 또는 UV 수가 다릅니다."
		return []
	if bone_count > 0 and (bones.size() != positions.size() or weights.size() != positions.size()):
		error = "정점과 스킨 웨이트 수가 다릅니다."
		return []
	var vertices := PackedVector3Array()
	var vertex_normals := PackedVector3Array()
	var vertex_uvs := PackedVector2Array()
	var vertex_bones := PackedInt32Array()
	var vertex_weights := PackedFloat32Array()
	for index in positions.size():
		if not _valid_vector(positions[index], 3):
			error = "유효하지 않은 메시 정점입니다."
			return []
		vertices.append(_vector(positions[index]))
		if not normals.is_empty():
			if not _valid_vector(normals[index], 3):
				error = "유효하지 않은 메시 노멀입니다."
				return []
			vertex_normals.append(_vector(normals[index]).normalized())
		if not uvs.is_empty():
			if not _valid_vector(uvs[index], 2):
				error = "유효하지 않은 메시 UV입니다."
				return []
			vertex_uvs.append(Vector2(uvs[index][0], uvs[index][1]))
		if bone_count > 0:
			if not _valid_vector(bones[index], 4) or not _valid_vector(weights[index], 4):
				error = "유효하지 않은 스킨 웨이트입니다."
				return []
			var weight_sum := 0.0
			for influence in 4:
				var weight := float(weights[index][influence])
				var bone := int(bones[index][influence])
				if weight < 0 or (weight > 0 and (bone < 0 or bone >= bone_count)):
					error = "스킨 웨이트의 본 인덱스가 범위를 벗어났습니다."
					return []
				weight_sum += weight
			if weight_sum < 0.0001:
				error = "본에 연결되지 않은 스킨 정점이 있습니다."
				return []
			for influence in 4:
				var weight := float(weights[index][influence]) / weight_sum
				vertex_bones.append(int(bones[index][influence]) if weight > 0 else 0)
				vertex_weights.append(weight)
	var triangles := PackedInt32Array()
	for value in indices:
		if (not value is int and not value is float) or int(value) != float(value) or value < 0 or value >= vertices.size():
			error = "삼각형 인덱스가 정점 범위를 벗어났습니다."
			return []
		triangles.append(int(value))
	# Godot은 시계 방향을 앞면으로 사용한다. 원본 노멀과 삼각형의 방향으로 변환 여부를 결정한다.
	var winding := 0.0
	if not vertex_normals.is_empty():
		for triangle in range(0, mini(triangles.size(), 3000), 3):
			var a := triangles[triangle]
			var b := triangles[triangle + 1]
			var c := triangles[triangle + 2]
			winding += (vertices[b] - vertices[a]).cross(vertices[c] - vertices[a]).dot(vertex_normals[a] + vertex_normals[b] + vertex_normals[c])
	if winding > 0.0 or surface.get("front_face", "") == "ccw":
		for triangle in range(0, triangles.size(), 3):
			var temporary := triangles[triangle + 1]
			triangles[triangle + 1] = triangles[triangle + 2]
			triangles[triangle + 2] = temporary
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = triangles
	if not vertex_normals.is_empty():
		arrays[Mesh.ARRAY_NORMAL] = vertex_normals
	if not vertex_uvs.is_empty():
		arrays[Mesh.ARRAY_TEX_UV] = vertex_uvs
	if not vertex_normals.is_empty() and not vertex_uvs.is_empty():
		arrays[Mesh.ARRAY_TANGENT] = _tangents(vertices, vertex_normals, vertex_uvs, triangles)
	if bone_count > 0:
		arrays[Mesh.ARRAY_BONES] = vertex_bones
		arrays[Mesh.ARRAY_WEIGHTS] = vertex_weights
	vertex_count += vertices.size()
	triangle_count += triangles.size() / 3
	return arrays

func _material(data: Dictionary) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.resource_name = str(data.get("name", "SourceMaterial"))
	var diffuse: Array = data.get("diffuse", [1, 1, 1, 1])
	if _valid_vector(diffuse, 4):
		material.albedo_color = Color(diffuse[0], diffuse[1], diffuse[2], diffuse[3])
	material.roughness = 0.8
	if data.get("double_sided", false):
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var texture_path := str(data.get("texture_path", ""))
	if not texture_path.is_empty():
		material.albedo_texture = _load_texture(texture_path)
		if material.albedo_texture != null:
			if _texture_alpha.get(texture_path, Image.ALPHA_NONE) != Image.ALPHA_NONE:
				material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
	for item in data.get("textures", []):
		var usage := int(item.get("usage", 0))
		var path := str(item.get("path", ""))
		if path.is_empty():
			continue
		if usage == 4 and int(item.get("uv_channel", 0)) == 0:
			material.normal_texture = _load_texture(path)
			material.normal_enabled = material.normal_texture != null
		elif usage == 6 or usage == 7:
			# SDK의 specular/gloss 맵은 보존한다. Godot의 metallic/roughness 맵으로 임의 변환하지 않는다.
			material.set_meta("source_specular_texture", _load_texture(path))
			material.set_meta("source_specular_usage", usage)
	if material.albedo_color.a < 0.999:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
	return material

func _load_texture(path: String) -> Texture2D:
	if _textures.has(path):
		return _textures[path]
	var image := Image.new()
	if image.load(path) != OK:
		if not missing_textures.has(path):
			missing_textures.append(path)
		return null
	var texture := ImageTexture.create_from_image(image)
	_textures[path] = texture
	_texture_alpha[path] = image.detect_alpha()
	return texture

func _tangents(vertices: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array, indices: PackedInt32Array) -> PackedFloat32Array:
	var tangent_s := PackedVector3Array()
	var tangent_t := PackedVector3Array()
	tangent_s.resize(vertices.size())
	tangent_t.resize(vertices.size())
	for triangle in range(0, indices.size(), 3):
		var a := indices[triangle]
		var b := indices[triangle + 1]
		var c := indices[triangle + 2]
		var edge_1 := vertices[b] - vertices[a]
		var edge_2 := vertices[c] - vertices[a]
		var uv_1 := uvs[b] - uvs[a]
		var uv_2 := uvs[c] - uvs[a]
		var determinant := uv_1.cross(uv_2)
		if absf(determinant) < 0.0000001:
			continue
		var s := (edge_1 * uv_2.y - edge_2 * uv_1.y) / determinant
		var t := (edge_2 * uv_1.x - edge_1 * uv_2.x) / determinant
		for index in [a, b, c]:
			tangent_s[index] += s
			tangent_t[index] += t
	var result := PackedFloat32Array()
	for index in vertices.size():
		var normal := normals[index]
		var tangent := tangent_s[index] - normal * normal.dot(tangent_s[index])
		if tangent.length_squared() < 0.0000001:
			tangent = normal.cross(Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT)
		tangent = tangent.normalized()
		var handedness := -1.0 if normal.cross(tangent).dot(tangent_t[index]) < 0.0 else 1.0
		result.append_array(PackedFloat32Array([tangent.x, tangent.y, tangent.z, handedness]))
	return result

func _valid_vector(value: Variant, count: int) -> bool:
	if not value is Array or value.size() != count:
		return false
	for component in value:
		if (not component is int and not component is float) or not is_finite(float(component)):
			return false
	return true

func _valid_matrix(value: Variant) -> bool:
	if not value is Array or value.size() != 4:
		return false
	for column in value:
		if not _valid_vector(column, 3):
			return false
	return true

func _vector(value: Array) -> Vector3:
	return Vector3(value[0], value[1], value[2])

func _matrix(value: Array) -> Transform3D:
	return Transform3D(Basis(_vector(value[0]), _vector(value[1]), _vector(value[2])), _vector(value[3]))
