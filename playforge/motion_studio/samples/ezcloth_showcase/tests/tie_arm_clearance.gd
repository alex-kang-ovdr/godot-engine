extends SceneTree

# Measure the rendered blade as well as the proxy. A cuff can pass through
# the short rear panels even when every centre-column particle is clear.
const Scene = preload("res://demo/cutting_lab.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	if "--mode-c" in OS.get_cmdline_user_args(): lab.set_chest_mode("C")
	lab.gizmo("motion")
	var tie = lab.tie
	var driver = lab.dynamics
	if lab.chest_mode not in ["C","D"] or not lab.arm_fold_enabled or not tie.available:
		quit(1)
		return
	var arrays: Array = tie._cloth.get_node("Necktie").mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var transforms: Array[Transform3D] = []
	transforms.resize(2 * tie.BANDS)
	var ids := PackedInt32Array()
	for i in vertices.size():
		if vertices[i].y <= tie.TOP: ids.append(i)
	var positions := PackedVector3Array()
	positions.resize(ids.size())
	var minimum := INF
	var torso := INF
	for frame in 1200:
		if frame == 600:
			lab.gizmo("motion")
			assert(lab.idle.clip_index == lab.idle.WALK)
		lab.pose(1.0 / 60)
		if frame % 600 >= 300:
			tie.wind = Vector3.ZERO
		tie.advance(1.0 / 60)
		if not tie.ten or tie.ten.solver.get_collision_set() == null:
			quit(1)
			return
		for i in transforms.size():
			transforms[i] = tie._cloth.global_transform * tie._cloth.get_bone_global_pose(i)
		for i in ids.size():
			var k := ids[i]
			var j := 4*k
			positions[i] = transforms[bones[j]] * vertices[k] * weights[j] + transforms[bones[j+1]] * vertices[k] * weights[j+1]
		for j in driver.garment_shapes.size():
			var shape: Dictionary = driver.garment_shapes[j]
			var local_points: PackedVector3Array = driver.garment_poses[j].inverse() * positions
			var radius: float = shape.get("radius",0.0)
			var height: float = shape.get("height",0.0)
			var delta: float = shape.get("endRadius",radius) - radius
			var gap := INF
			for local in local_points:
				if shape.type == "box":
					var q: Vector3 = local.abs() - shape.halfExtents
					gap = minf(gap,q.max(Vector3.ZERO).length()+minf(0.0,q[q.max_axis_index()]))
					continue
				var t := clampf(local.y / height + 0.5, 0, 1) if height else 0.0
				local.y -= (t - 0.5) * height
				gap = minf(gap, local.length() - radius - t*delta)
			if j < driver.arm_shapes.size():
				minimum = minf(minimum, gap)
			else:
				torso = minf(torso, gap)
	print(lab.chest_mode," Tie skin vs arm clearance mm=", minimum * 1000, " torso mm=", torso * 1000)
	quit(0 if is_finite(minimum) and minimum >= 0 and is_finite(torso) and torso >= 0 else 1)
