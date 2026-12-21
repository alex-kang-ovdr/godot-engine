extends RefCounted

# The replay skeleton contains flat, already inverse-bound body poses. Keep its
# palette unchanged and use local joint poses only for the new cape hierarchy.
var mesh := ArrayMesh.new()
var skin := Skin.new()
var overlay := MeshInstance3D.new()
var _lines := ImmediateMesh.new()
var _ids := PackedInt32Array()
var _parents := PackedInt32Array()
var _rest := PackedVector3Array()
var _hierarchical := false

func bind(rig: Skeleton3D, solver: RefCounted, surface_arrays: Array) -> void:
	var actor = solver.model
	for i in rig.get_bone_count():
		skin.add_bind(i, Transform3D.IDENTITY)
	_hierarchical = solver.cape != null or solver.waist != null
	if _hierarchical:
		var sheet: RefCounted = solver.cape if solver.cape else solver.waist
		_rest = sheet.rest
		_parents = sheet.parents
		for i in _rest.size():
			var id := rig.get_bone_count()
			rig.add_bone(("cape_%02d" if solver.cape else "waist_%02d") % i)
			_ids.append(id)
			var parent := _parents[i]
			if parent >= 0:
				rig.set_bone_parent(id, _ids[parent])
			var offset := _rest[i] - (_rest[parent] if parent >= 0 else Vector3.ZERO)
			rig.set_bone_rest(id, Transform3D(Basis.IDENTITY, offset))
			skin.add_bind(id, Transform3D(Basis.IDENTITY, -_rest[i]))
	else:
		for joint in actor.cloak_bone_defs:
			_parents.append(_ids.find(joint.parent))
			_ids.append(joint.boneIndex)
			_rest.append(joint.rest)

	var section: Dictionary = actor.cloak_section
	var arrays := surface_arrays.duplicate()
	var normals: PackedVector3Array = section.normals.duplicate()
	for i in normals.size():
		normals[i] = -normals[i]
	arrays[Mesh.ARRAY_VERTEX] = section.vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_BONES] = solver.bone_indices
	arrays[Mesh.ARRAY_WEIGHTS] = solver.bone_weights
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.render_priority = 100
	overlay.material_override = material
	overlay.mesh = _lines
	overlay.visible = false
	rig.add_child(overlay)

func apply(rig: Skeleton3D, palette: Array, show_bones: bool) -> void:
	overlay.visible = show_bones
	if not _hierarchical and not show_bones:
		return
	var world: Array[Transform3D] = []
	for k in _ids.size():
		var pose: Transform3D = palette[_ids[k]]
		pose.origin = pose * _rest[k]
		world.append(pose)
		var parent := _parents[k]
		if _hierarchical:
			rig.set_bone_pose(_ids[k], world[parent].inverse() * pose if parent >= 0 else pose)
	if show_bones:
		_draw_bones(world)

func _draw_bones(world: Array[Transform3D]) -> void:
	_lines.clear_surfaces()
	_lines.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in world.size():
		var p := world[i].origin
		_lines.surface_set_color(Color("ffcf5c"))
		# Small octahedra keep the joints visible from either side of the cape.
		var axes := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
		for sx in [-1, 1]:
			for sy in [-1, 1]:
				for sz in [-1, 1]:
					_lines.surface_add_vertex(p + Vector3(sx * 0.013, 0, 0))
					_lines.surface_add_vertex(p + Vector3(0, sy * 0.013, 0))
					_lines.surface_add_vertex(p + Vector3(0, 0, sz * 0.013))
		if _parents[i] < 0:
			continue
		var q := world[_parents[i]].origin
		_lines.surface_set_color(Color("ff8d42"))
		for axis in axes:
			var side: Vector3 = (q - p).normalized().cross(axis) * 0.005
			_lines.surface_add_vertex(q - side)
			_lines.surface_add_vertex(q + side)
			_lines.surface_add_vertex(p)
	_lines.surface_end()
