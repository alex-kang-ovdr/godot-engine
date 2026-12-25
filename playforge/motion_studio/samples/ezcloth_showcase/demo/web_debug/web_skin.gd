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
var is_ten_skin := false
var meshes: Array[ArrayMesh] = []
var _anchor_bones := PackedInt32Array()
var _body_rest := PackedVector3Array()

func bind(rig: Skeleton3D, solver: RefCounted, surface_arrays: Array) -> void:
	var actor = solver.model
	for i in rig.get_bone_count():
		skin.add_bind(i, Transform3D.IDENTITY)
	_hierarchical = solver.cape != null or solver.waist != null or solver.gideon_skin != null or solver.countess_hair != null
	if _hierarchical:
		var sheet: RefCounted = solver.cape if solver.cape else (solver.waist if solver.waist else (solver.gideon_skin if solver.gideon_skin else solver.countess_hair))
		var prefix := "cape_%02d" if solver.cape else ("waist_%02d" if solver.waist else ("gideon_%02d" if solver.gideon_skin else "hair_c_%02d"))
		_rest = sheet.rest
		_parents = sheet.parents
		for i in _rest.size():
			var id := rig.get_bone_count()
			rig.add_bone(prefix % i)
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

func bind_ten(rig: Skeleton3D, solver: RefCounted, dynamic_list: Array) -> void:
	is_ten_skin = true
	meshes.clear()
	_ids.clear()
	_parents.clear()
	_rest.clear()
	_anchor_bones.clear()
	var ts: RefCounted = solver.ten_skin
	for i in ts.body_bone_count:
		skin.add_bind(i, Transform3D.IDENTITY)
	for k in ts.total_bones:
		var id := rig.get_bone_count()
		rig.add_bone(ts.names[k])
		skin.add_bind(id, Transform3D.IDENTITY)
		_ids.append(id)
	_parents = ts.parents.duplicate()
	_rest = ts.rest.duplicate()
	_anchor_bones = ts.anchor_bones.duplicate()
	_body_rest = solver.model.rest.duplicate()
	for dyn in dynamic_list:
		if ts.generated:
			var binding: Dictionary = ts.render_weights(meshes.size(), dyn.render_map, dyn.rest_vertices.size())
			dyn.skin_bones = binding.joints
			dyn.skin_weights = binding.weights
		var arr: Array = (dyn.arrays as Array).duplicate()
		arr[Mesh.ARRAY_VERTEX] = dyn.rest_vertices
		arr[Mesh.ARRAY_NORMAL] = dyn.rest_normals
		arr[Mesh.ARRAY_BONES] = dyn.skin_bones
		arr[Mesh.ARRAY_WEIGHTS] = dyn.skin_weights
		var m := ArrayMesh.new()
		var flags := Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS if dyn.skin_bones.size() == 8 * dyn.rest_vertices.size() else 0
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, flags)
		meshes.append(m)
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

func apply_ten(rig: Skeleton3D, palette: Array, show_bones: bool) -> void:
	for k in _ids.size():
		var idx := _ids[k]
		if idx < palette.size():
			rig.set_bone_pose(idx, palette[idx])
	overlay.visible = show_bones
	if show_bones:
		_draw_ten_bones(palette)

func apply_ten_overlay(palette: Array) -> void:
	overlay.visible = true
	_draw_ten_bones(palette)

func _draw_ten_bones(palette: Array) -> void:
	_lines.clear_surfaces()
	_lines.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var axes := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	for k in _ids.size():
		var idx := _ids[k]
		if idx >= palette.size():
			continue
		var p: Vector3 = (palette[idx] as Transform3D) * _rest[k]
		_lines.surface_set_color(Color("ffcf5c"))
		for sx in [-1, 1]:
			for sy in [-1, 1]:
				for sz in [-1, 1]:
					_lines.surface_add_vertex(p + Vector3(sx * 0.011, 0, 0))
					_lines.surface_add_vertex(p + Vector3(0, sy * 0.011, 0))
					_lines.surface_add_vertex(p + Vector3(0, 0, sz * 0.011))
		var par := _parents[k]
		var q := p
		var has_q := false
		if par >= 0 and par < _ids.size() and _ids[par] < palette.size():
			q = (palette[_ids[par]] as Transform3D) * _rest[par]
			has_q = true
		elif k < _anchor_bones.size():
			var ab := _anchor_bones[k]
			if ab >= 0 and ab < palette.size() and ab < _body_rest.size():
				q = (palette[ab] as Transform3D) * _body_rest[ab]
				has_q = true
		if not has_q or (q - p).length_squared() <= 1e-8:
			continue
		var dir := (q - p).normalized()
		_lines.surface_set_color(Color("ff8d42"))
		for axis in axes:
			var side: Vector3 = dir.cross(axis) * 0.0045
			_lines.surface_add_vertex(q - side)
			_lines.surface_add_vertex(q + side)
			_lines.surface_add_vertex(p)
	_lines.surface_end()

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
