extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	var failed := false
	for role in ["eve","tachy"]:
		if lab.role != role: lab.load_actor(role)
		lab.set_chest_mode("C")
		var rig: Skeleton3D = lab.actor.rig
		var body: MeshInstance3D = lab.suit._body
		var binds := PackedInt32Array()
		var samples := [[],[]]
		for k in body.skin.get_bind_count():
			var bone := body.skin.get_bind_bone(k)
			if bone < 0: bone = rig.find_bone(body.skin.get_bind_name(k))
			binds.append(bone)
		for surface in body.mesh.get_surface_count():
			var arr := body.mesh.surface_get_arrays(surface)
			if arr[Mesh.ARRAY_BONES] == null: continue
			var count: int = arr[Mesh.ARRAY_BONES].size() / arr[Mesh.ARRAY_VERTEX].size()
			for i in arr[Mesh.ARRAY_VERTEX].size():
				var w := Vector2.ZERO
				var weights := []
				for j in count:
					var idx: int = count*i+j
					var v: float = arr[Mesh.ARRAY_WEIGHTS][idx]
					if v <= 0: continue
					var k: int = arr[Mesh.ARRAY_BONES][idx]
					var name := String(rig.get_bone_name(binds[k]))
					if "-L-Hand" in name or "-L-Finger0" in name: w.x += v
					if "-R-Hand" in name or "-R-Finger0" in name: w.y += v
					weights.append([binds[k], v, body.skin.get_bind_pose(k)*arr[Mesh.ARRAY_VERTEX][i]])
				for side in 2:
					if w[side] > 0.55: samples[side].append(weights)

		for f in 121:
			if f == 60: lab.toggle_arm_fold()
			lab.pose(1.0/60.0)
		var worst := -INF
		var total := 0
		for side in 2:
			var d = lab.dynamics
			var base := 4 + side * 16
			var palm: Transform3D = d.arm_poses[base].inverse() * rig.global_transform
			var half: Vector3 = d.arm_shapes[base].halfExtents
			for weights in samples[side]:
				var p := Vector3.ZERO
				for row in weights:
					p += (rig.get_bone_global_pose(row[0]) * row[2]) * row[1]
				var box := (palm * p).abs() - half
				var gap := box.max(Vector3.ZERO).length() + minf(0.0, box[box.max_axis_index()])
				for j in range(base + 1, base + 4):
					var shape: Dictionary = d.arm_shapes[j]
					var v: Vector3 = d.arm_poses[j].inverse() * (rig.global_transform * p)
					var t := clampf(v.y / shape.height + 0.5, 0.0, 1.0)
					v.y -= (t - 0.5) * shape.height
					gap = minf(gap, v.length() - lerpf(shape.radius, shape.endRadius, t))
				worst = maxf(worst, gap)
				total += 1
		print("HAND_ENVELOPE ", role, " samples=", total, " max_gap_mm=", worst * 1000.0)
		if total < 2000 or worst > 0.0001:
			push_error(role + " exposed palm or thumb during fold entry")
			failed = true
	quit(1 if failed else 0)
