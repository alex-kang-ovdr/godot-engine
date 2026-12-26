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
			if lab.lod_level != lod or d.surface_rest.size() != [112,60,24][lod] or (count >= prev if lod else count != full):
				quit(1)
				return
			for i in 90: lab._physics_process(1.0/60)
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
