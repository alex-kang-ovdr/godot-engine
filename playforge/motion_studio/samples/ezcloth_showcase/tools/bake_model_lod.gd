extends SceneTree
## Bake alternate triangle lists after suit and tie extraction. Run with Godot 4.7.2 editor --headless -s res://tools/bake_model_lod.gd.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	var resource := Resource.new()
	for role in ["tachy","eve"]:
		if lab.role != role: lab.load_actor(role)
		var models := {}
		for node in lab.actor.find_children("*","MeshInstance3D",true,false):
			var mesh := node.mesh as ArrayMesh
			if not mesh or not node.skin or mesh.get_blend_shape_count() or node.name == "Necktie": continue
			var surfaces := {}
			for i in mesh.get_surface_count():
				var dynamic := false
				for slot in lab.hair_cut._surfaces:
					if slot.node == node and slot.slot == i: dynamic = true
				if dynamic or mesh.surface_get_array_index_len(i) < 3000: continue
				var arrays := mesh.surface_get_arrays(i)
				var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
				var importer := ImporterMesh.new()
				importer.add_surface(Mesh.PRIMITIVE_TRIANGLES,arrays,[],{},null,"",mesh.surface_get_format(i))
				importer.generate_lods(45.0,25.0,[])
				var levels := [ids,ids]
				for j in importer.get_surface_lod_count(0):
					var alt := importer.get_surface_lod_indices(0,j)
					for k in 2:
						var target: float = ids.size() * [0.55,0.28][k]
						if absf(alt.size()-target) < absf(levels[k].size()-target): levels[k] = alt
				if levels[0].size() >= ids.size(): continue
				print(role," ",node.name," ",i," ",ids.size()/3," ",levels[0].size()/3," ",levels[1].size()/3)
				surfaces[i] = [hash(ids),levels[0],levels[1]]
			if not surfaces.is_empty(): models[str(node.name)] = surfaces
		if models.is_empty():
			quit(1)
			return
		resource.set_meta(role,models)
	quit(ResourceSaver.save(resource,"res://scripts/model_lod.res",ResourceSaver.FLAG_COMPRESS))
