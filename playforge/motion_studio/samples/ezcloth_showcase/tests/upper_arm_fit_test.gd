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
			# Eve's loose metal bands and plastic attachments sit above the skin.
			if role == "eve" and not body.mesh.surface_get_name(surface).ends_with("_Skin"): continue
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
					if "-L-UpperArm" in name: w.x += v
					if "-R-UpperArm" in name: w.y += v
					weights.append([binds[k], v, body.skin.get_bind_pose(k)*arr[Mesh.ARRAY_VERTEX][i]])
				for side in 2:
					if w[side] > 0.55: samples[side].append(weights)
		var gaps := PackedFloat32Array()
		var total := 0
		for f in 211:
			if f == 60: lab.toggle_arm_fold()
			lab.pose(1.0/60.0)
			if f%15: continue
			for side in 2:
				var d = lab.dynamics
				var shape: Dictionary = d.arm_shapes[side * 2]
				var local: Transform3D = d.arm_poses[side * 2].inverse() * rig.global_transform
				var height: float = shape.height
				var seen := 0
				for weights in samples[side]:
					var p := Vector3.ZERO
					for row in weights:
						p += (rig.get_bone_global_pose(row[0])*row[2])*row[1]
					p = local*p
					# Compare the sleeve along the tapered shaft, excluding the joint caps.
					if absf(p.y) > height * 0.5: continue
					var t := clampf(p.y / height + 0.5, 0, 1)
					var r := lerpf(shape.radius, shape.endRadius, t)
					p.y -= height * (t - 0.5)
					gaps.append((p.length() - r) * 1000.0)
					seen += 1
				total += seen
				if seen < 150 or height < 0.19 or shape.endRadius < 0.022: failed = true
		if gaps.is_empty():
			failed = true
			continue
		gaps.sort()
		var median := gaps[gaps.size()/2]
		var p05 := gaps[gaps.size()/20]
		print("UPPER_ARM ", role, " samples=", total, " median_mm=", median, " p05_mm=", p05)
		# The skin can sit slightly inside the collider. Guard against both
		# the old undersized capsule and excessive protrusion.
		if absf(median) > 4.0 or p05 < -12.0: failed = true
	quit(1 if failed else 0)
