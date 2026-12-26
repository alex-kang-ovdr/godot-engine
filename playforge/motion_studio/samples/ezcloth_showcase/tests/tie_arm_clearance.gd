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
	lab.gizmo("motion")
	var tie = lab.tie
	var driver = lab.dynamics
	if lab.chest_mode != "C" or not lab.arm_fold_enabled or not tie.available:
		quit(1)
		return
	var arrays: Array = tie._cloth.get_node("Necktie").mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var transforms: Array[Transform3D] = []
	transforms.resize(2 * tie.BANDS)
	var minimum := INF
	var torso := INF
	for frame in 1200:
		if frame == 600:
			lab.gizmo("motion")
			assert(lab.idle.clip_index == lab.idle.ARMS_CROSSED)
		lab.pose(1.0 / 60)
		if frame % 600 >= 300:
			tie.wind = Vector3.ZERO
		tie.advance(1.0 / 60)
		if not tie.ten or tie.ten.solver.get_collision_set() == null:
			quit(1)
			return
		for i in transforms.size():
			transforms[i] = tie._cloth.global_transform * tie._cloth.get_bone_global_pose(i)
		for k in vertices.size():
			if vertices[k].y > tie.TOP:
				continue
			var p := Vector3.ZERO
			for j in range(k * 4, k * 4 + 2):
				p += transforms[bones[j]] * vertices[k] * weights[j]
			for j in driver.garment_shapes.size():
				var shape: Dictionary = driver.garment_shapes[j]
				var local: Vector3 = driver.garment_poses[j].inverse() * p
				var radius: float = shape.radius
				if shape.type == "taperedCapsule":
					var t := clampf(local.y / shape.height + 0.5, 0, 1)
					local.y -= (t - 0.5) * shape.height
					radius = lerpf(radius, shape.endRadius, t)
				if j < driver.arm_shapes.size():
					minimum = minf(minimum, local.length() - radius)
				else:
					torso = minf(torso, local.length() - radius)
	print("Tie skin vs arm clearance mm=", minimum * 1000, " torso mm=", torso * 1000)
	quit(0 if is_finite(minimum) and minimum >= 0 and is_finite(torso) and torso >= 0 else 1)
