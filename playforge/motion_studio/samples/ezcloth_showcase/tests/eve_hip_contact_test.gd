extends SceneTree

func _initialize() -> void:
	run.call_deferred()

# Signed clearance from the linearly tapered family of spheres, in metres.
func gap(p: Vector3, shape: Dictionary) -> float:
	var slope: float = (shape.endRadius - shape.radius) / shape.height
	var radial := Vector2(p.x, p.z).length()
	var t := clampf(p.y + shape.height * 0.5 + slope * radial / sqrt(1.0 - slope*slope), 0, shape.height)
	p.y -= t - shape.height * 0.5
	return p.length() - shape.radius - slope*t

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	var rig: Skeleton3D = lab.actor.rig
	var ten = lab.actor.hair.ten
	var body: MeshInstance3D = lab.actor.find_child("CH_P_EVE_09", true, false)
	var arrays := body.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var stride := bones.size() / vertices.size()
	var ids := PackedInt32Array()
	for i in vertices.size():
		var p := vertices[i]
		if p.y >= 0.84 and p.y <= 1.06 and p.z <= 0.0 and absf(p.x) < 0.205:
			ids.append(i)
	var palette: Array[Transform3D] = []
	var joints := PackedInt32Array()
	for i in body.skin.get_bind_count():
		var joint := body.skin.get_bind_bone(i)
		if joint < 0: joint = rig.find_bone(body.skin.get_bind_name(i))
		joints.append(joint)
		palette.append(Transform3D.IDENTITY)
	var failed := ids.size() < 500
	for clip in lab.idle.CLIP_LABELS.size():
		lab.idle.set_clip(clip)
		var worst := -INF
		var outside := 0
		for frame in 32:
			lab.elapsed = frame * 0.05
			lab.pose(0.0)
			for i in joints.size():
				palette[i] = rig.get_bone_global_pose(joints[i]) * body.skin.get_bind_pose(i)
			var left: Transform3D = ten.tail_poses[3].affine_inverse() * rig.global_transform
			var right: Transform3D = ten.tail_poses[5].affine_inverse() * rig.global_transform
			for id in ids:
				var p := Vector3.ZERO
				for j in stride:
					var k := id * stride + j
					if weights[k] > 0: p += (palette[bones[k]] * vertices[id]) * weights[k]
				var d := minf(gap(left * p, ten.tail_shapes[3]), gap(right * p, ten.tail_shapes[5]))
				worst = maxf(worst, d)
				if d > 0.0: outside += 1
		print("HIP clip=", clip, " vertices=",ids.size()," outside=", outside, " max_gap_mm=",worst*1000)
		if outside > 0 or not is_finite(worst): failed = true
	quit(int(failed))
