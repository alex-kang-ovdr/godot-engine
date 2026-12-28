extends RefCounted
## Share the original rig and materials. Only the draw indices change.
const PATH := "res://scripts/model_lod.res"
var entries: Array[Dictionary] = []
var triangles := 0
var _fixed := 0

func bind(actor, role: String) -> void:
	entries.clear()
	_fixed = 0
	triangles = 0
	if role == "shogun" or not ResourceLoader.exists(PATH): return
	var models: Dictionary = load(PATH).get_meta(role,{})
	for node in actor.find_children("*","MeshInstance3D",true,false):
		var mesh := node.mesh as ArrayMesh
		if not mesh or not node.skin: continue
		var surfaces: Dictionary = models.get(str(node.name),{})
		var count := 0
		for i in mesh.get_surface_count():
			count += mesh.surface_get_array_index_len(i) / 3
		triangles += count
		if surfaces.is_empty():
			_fixed += count
			continue
		entries.append({"node":node,"source":mesh,"surfaces":surfaces})

func apply(level: int, hair_cut) -> bool:
	var total := _fixed
	var next: Array[ArrayMesh] = []
	for entry in entries:
		var src: ArrayMesh = entry.source
		var mesh := src if level == 0 else ArrayMesh.new()
		if level != 0:
			mesh.custom_aabb = src.custom_aabb
			for i in src.get_surface_count():
				var arrays := src.surface_get_arrays(i)
				if entry.surfaces.has(i):
					var baked: Array = entry.surfaces[i]
					if hash(arrays[Mesh.ARRAY_INDEX]) != baked[0]:
						push_error("Rebake model LOD for %s surface %d" % [entry.node.name,i])
						return false
					arrays[Mesh.ARRAY_INDEX] = baked[level]
				mesh.add_surface_from_arrays(src.surface_get_primitive_type(i),arrays,[],{},src.surface_get_format(i))
				mesh.surface_set_material(i,src.surface_get_material(i))
				mesh.surface_set_name(i,src.surface_get_name(i))
		next.append(mesh)
	for j in entries.size():
		var node: MeshInstance3D = entries[j].node
		var mesh := next[j]
		var clipped := false
		for slot in hair_cut._surfaces:
			if slot.node == node:
				clipped = clipped or node.mesh != slot.original
				slot.original = mesh
		hair_cut.set_sibling_lod(node, entries[j].surfaces, level)
		if clipped:
			hair_cut._rebuild_hair(node,mesh)
		else:
			node.mesh = mesh
		for i in node.mesh.get_surface_count():
			total += node.mesh.surface_get_array_index_len(i) / 3
	triangles = total
	return true
