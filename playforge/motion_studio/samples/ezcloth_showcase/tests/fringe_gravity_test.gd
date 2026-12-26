extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	lab.set_wind([0,0,0,0,1])
	var h = lab.actor.hair
	var head: Transform3D = h.rig.global_transform * h.rig.get_bone_global_pose(h.head_bone)
	var g = lab.sim_graphs
	var failed := false
	var checked := 0
	var fringe_slot: Dictionary
	for slot in lab.actor.translucent_slots:
		if slot.kind != "hair" or not "Hair_Seperate" in slot.mesh.name: continue
		var arrays: Array = slot.mesh.mesh.surface_get_arrays(slot.surface)
		var joints: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var fringe: bool = slot.surface == 1
		for i in joints.size():
			if weights[i] <= 0: continue
			var bone: int = slot.mesh.skin.get_bind_bone(joints[i])
			var name: String = h.rig.get_bone_name(bone)
			if name.begins_with("EzHair_Bang_") != fringe: failed = true
		if fringe:
			fringe_slot = slot
			checked += arrays[Mesh.ARRAY_VERTEX].size()
	print("Fringe vertices checked=",checked)
	if checked == 0: failed = true
	for free in [false,true]:
		if free:
			for key in ["ref_enabled","bend_enabled","min_normal","standard","stretch"]:
				if not g.change(lab,"ez_"+key+"_set",{"part":"fringe","value":1.0 if key in ["standard","stretch"] else false}):
					quit(1)
					return
		for phase in 4:
			var up := phase in [1,2]
			lab.gizmo("gravity_dir",1.0 if up else 0.0)
			if phase == 2: h.reset_state()
			for frame in 210: h.tick(head,1.0/60)
			var tips := PackedFloat32Array()
			var bones := PackedFloat32Array()
			for r in h.ten.ribbons:
				if r.zone != h.Zone.FRONT_BANG: continue
				var ids: PackedInt32Array = r.ids
				var span: Vector3 = (h.p_pos[ids[-1]]+h.p_pos[ids[-2]]-h.p_pos[ids[0]]-h.p_pos[ids[1]])*0.5
				var chain: Array = h.strands[r.sid].bones
				var axis: Vector3 = h.rig.get_bone_global_pose(chain[-1]).origin-h.rig.get_bone_global_pose(chain[0]).origin
				tips.append((head.basis*span).y*1000)
				bones.append((h.rig.global_basis*axis).y*1000)
				if (r.cloth.solver.read_spring_counts().projection_limits == 0) != free: failed = true
			for side in ["LF","RF","L","R"]:
				for k in [1,2,3]:
					var id: int = h.rig.find_bone("EzHair_Side_%s_0%d" % [side,k])
					var rest: Transform3D = h._head_rest_inv * h.rig.get_bone_global_rest(id)
					var pose: Transform3D = h.rig.get_bone_global_pose(h.head_bone).affine_inverse() * h.rig.get_bone_global_pose(id)
					if pose.origin.distance_to(rest.origin) > 0.0001 or pose.basis.x.distance_to(rest.basis.x) > 0.001:
						failed = true
			if up and not fringe_slot.is_empty():
				if not _check_edges(h.rig, fringe_slot): failed = true
			print("MEASURE free=",free," phase=",phase," tips_mm=",tips," bones_mm=",bones)
			if tips.size() != 4: failed = true
			for i in tips.size():
				if not is_finite(tips[i]) or not is_finite(bones[i]): failed = true
				if up and (tips[i] < 20 or bones[i] < 5): failed = true
				if not up and tips[i] > 0: failed = true
	lab.free()
	print("FAIL" if failed else "PASS fringe gravity")
	quit(1 if failed else 0)

# Evaluate the skinned outer tips, not just the solver particles.
func _check_edges(rig: Skeleton3D, slot: Dictionary) -> bool:
	var mesh: MeshInstance3D = slot.mesh
	var a := mesh.mesh.surface_get_arrays(slot.surface)
	var transforms: Array[Transform3D] = []
	for i in mesh.skin.get_bind_count():
		transforms.append(rig.get_bone_global_pose(mesh.skin.get_bind_bone(i)) * mesh.skin.get_bind_pose(i))
	var counts := [0,0]
	var lowest := [INF,INF]
	for v in a[Mesh.ARRAY_VERTEX].size():
		var p: Vector3 = a[Mesh.ARRAY_VERTEX][v]
		if absf(p.x) < 0.055 or p.y > 1.625: continue
		var skinned := Vector3.ZERO
		for j in range(4*v,4*v+4):
			skinned += (transforms[a[Mesh.ARRAY_BONES][j]] * p) * a[Mesh.ARRAY_WEIGHTS][j]
		var side := int(p.x > 0)
		counts[side] += 1
		lowest[side] = minf(lowest[side],(skinned.y - p.y) * 1000.0)
	print("Outer tips ",counts," minimum lift mm=",lowest)
	return counts.min() > 0 and lowest.min() > 10.0
