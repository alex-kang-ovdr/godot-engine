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
			for side in ["LF","RF"]:
				var prefix: String = "EzHair_Side_" + side + "_"
				var first: int = h.rig.find_bone(prefix+"01")
				var last: int = h.rig.find_bone(prefix+"03")
				var pivot: Vector3 = h.rig.get_bone_global_pose(first).origin
				var delta: Vector3 = h.rig.get_bone_global_pose(last).origin - pivot
				var rise: float = (h.rig.global_basis * delta).y * 1000.0
				var anchor: Vector3 = h.rig.get_bone_global_pose(h.head_bone) * (h._head_rest_inv * h.rig.get_bone_global_rest(first)).origin
				print(side," rise_mm=",rise)
				if pivot.distance_to(anchor) > 0.0001 or not is_finite(rise) or (rise < 5 if up else rise > 0): failed = true
			print("MEASURE free=",free," phase=",phase," tips_mm=",tips," bones_mm=",bones)
			if tips.size() != 4: failed = true
			for i in tips.size():
				if not is_finite(tips[i]) or not is_finite(bones[i]): failed = true
				if up and (tips[i] < 20 or bones[i] < 5): failed = true
				if not up and tips[i] > 0: failed = true
	lab.free()
	print("FAIL" if failed else "PASS fringe gravity")
	quit(1 if failed else 0)
