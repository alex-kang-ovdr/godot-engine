extends SceneTree

const Lab = preload("res://demo/cutting_lab.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	lab.set_wind([0, 0, 0, 0, 1])
	var hair = lab.actor.hair
	var head: Transform3D = hair.rig.global_transform * hair.rig.get_bone_global_pose(hair.head_bone)
	# Check final mapped bones, including a restart under already inverted gravity.
	var failed := false
	var tail = lab.actor.find_child("CH_P_EVE_Hair_PonyTail_2", true, false)
	var arrays: Array = tail.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var joints: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var pins := 0
	var anchor: Vector3 = hair.rig.get_bone_global_rest(hair._tail_tie_bone).origin
	for v in vertices.size():
		var movable := 0.0
		var total := 0.0
		for j in range(v*4, v*4+4):
			total += weights[j]
			if tail.skin.get_bind_bone(joints[j]) != hair._tail_tie_bone: movable += weights[j]
		if absf(total - 1.0) > 0.001: failed = true
		if movable <= 0.0:
			pins += 1
			if vertices[v].distance_to(anchor) > 0.0101: failed = true
	print("TAIL rigid vertices=", pins, "/", vertices.size())
	if pins == 0 or pins > 50: failed = true
	for phase in 4:
		var up := phase == 1 or phase == 2
		lab.gizmo("gravity_dir", 1.0 if up else 0.0)
		if phase == 2: hair.reset_state()
		for frame in 210:
			hair.tick(head, 1.0 / 60.0)
		var count := 0
		var height := 0.0
		for ribbon in hair.ten.ribbons:
			if ribbon.zone != hair.Zone.PONYTAIL: continue
			var bones: Array = hair.strands[ribbon.sid].bones
			var first: Vector3 = hair.rig.get_bone_global_pose(bones[0]).origin
			var last: Vector3 = hair.rig.get_bone_global_pose(bones[-1]).origin
			var dy: float = (hair.rig.global_basis * (last - first)).y
			var centers := PackedVector3Array()
			for row in hair.TAIL_ROOT_RANGE.size():
				var i: int = ribbon.ids[2*row]
				var j: int = ribbon.ids[2*row+1]
				centers.append((hair.p_pos[i]+hair.p_pos[j])*0.5)
				for id in [i,j]:
					if (hair.p_inv_mass[id] == 0.0) != (row == 0): failed = true
					if row > 0 and hair.p_pos[id].distance_to(hair.p_rest[id]) > hair.TAIL_ROOT_RANGE[row] * hair.params.local_range_scale + 0.0025:
						push_error("Root distance exceeded at row %d" % row)
						failed = true
					if row == 0 and hair.p_pos[id].distance_to(hair._tail_tie_rest.origin) > 0.0121: failed = true
			var angle := (centers[1]-centers[0]).angle_to(centers[2]-centers[1])
			if angle > deg_to_rad(70.0): failed = true
			var counts: Dictionary = ribbon.cloth.solver.read_spring_counts()
			if counts.projection_limits != 2 * (hair.TAIL_ROOT_RANGE.size() - 1) or ribbon.cloth.points[-1] != hair.p_pos[ribbon.ids[-1]]:
				push_error("Unexpected projection mask or divergent solver output")
				failed = true
			if not is_finite(dy) or dy * (1 if up else -1) < 0.25 or counts.distance != 0:
				push_error("Ponytail phase %d strand %d height %f" % [phase, ribbon.sid, dy])
				failed = true
			height += dy
			count += 1
		if count != 10 or hair.ponytail_root_drift_mm() > 0.1 or hair.audit_errors() != 0:
			failed = true
		print("PONY phase=", phase, " strands=", count, " mean height cm=", height * 100 / maxi(count, 1))
	quit(int(failed))
