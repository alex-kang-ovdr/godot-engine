extends SceneTree
func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	for role in ["tachy","eve"]:
		if role != lab.role: lab.load_actor(role)
		var full: int = lab.model_lod.triangles
		var prev := full
		lab.gizmo("motion")
		lab.gizmo("view_mode")
		for lod in [1,2,0]:
			lab.gizmo("lod")
			var count: int = lab.model_lod.triangles
			var d = lab.dynamics
			print(role," lod=",lab.lod_level," points=",d.surface_rest.size()," triangles=",count," full=",full)
			if lab.lod_level != lod or d.surface_rest.size() != [112,60,24][lod] * (2 if role == "tachy" else 1) or (count >= prev if lod else count != full):
				quit(1)
				return
			for k in d.rest.size():
				var pinned: bool = k < d.columns or k >= (d.rows-1)*d.columns or k % d.columns in [0,d.columns-1]
				if pinned != (d.surface_weights[k] == 0.0):
					push_error("Incorrect surface border at %s / %d / %d" % [role,lod,k])
					quit(1)
					return
			for k in d.samples:
				assert(d.surface_weights[k] > 0.0)
			for i in 90: lab._physics_process(1.0/60)
			var states: PackedByteArray = d.patches[0].solver.read_particle_states()
			var pins := 0
			for k in states.size():
				if states[k] == 0: pins += 1
				if (states[k] == 0) != (d.surface_weights[k % d.rest.size()] == 0.0):
					push_error("Native fixed particle mismatch")
					quit(1)
					return
			print("Surface pins=", pins, " error_mm=", d.pin_error*1000)
			if states.size() != d.surface_rest.size() or d.pin_error > 0.0001:
				quit(1)
				return
			if lab.idle.clip_index != 1 or d.soft_stats().regions != 2 or not d.offsets[0].is_finite():
				quit(1)
				return
			prev = count
		lab.gizmo("view_mode")
		if role == "eve": lab.gizmo("yaw",145)
		var center: Vector3 = lab.hair_cut.center(lab.actor.hair._tail_strand_ids[0],4) if role=="eve" else lab.hair_cut.center(1,2)
		var p: Vector2 = lab.camera.unproject_position(center)
		if not lab.hair_cut.stroke(lab.camera,p-Vector2(230,3),p+Vector2(230,3)):
			push_error("Could not cut " + role)
			quit(1)
			return
		var links: int = lab.actor.hair.link_count()
		for level in [1,2,0]:
			lab.gizmo("lod")
			if lab.lod_level != level or lab.hair_cut.cuts != 1 or lab.actor.hair.link_count() != links:
				quit(1)
				return
			# The live cut must preserve all untouched surfaces at the active LOD.
			for node in lab.hair_cut._static_arrays:
				var source: ArrayMesh
				for slot in lab.hair_cut._surfaces:
					if slot.node == node: source = slot.original
				for idx in lab.hair_cut._static_arrays[node]:
					if node.mesh.surface_get_arrays(idx)[Mesh.ARRAY_INDEX] != source.surface_get_arrays(idx)[Mesh.ARRAY_INDEX]:
						push_error("Sibling LOD changed during cut at %s / %d / %d" % [role,level,idx])
						quit(1)
						return
			for slot in lab.hair_cut._surfaces:
				if not slot.ids.is_empty() and slot.node.mesh.surface_get_array_index_len(slot.slot) != slot.ids.size():
					quit(1)
					return
		lab.gizmo("home")
		if lab.hair_cut.cuts or lab.actor.hair.link_count() != lab.links:
			quit(1)
			return
		print("PASS LOD cut and reset ", role)
	print("PASS LOD")
	quit()
