extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	if lab.role != "tachy": lab.load_actor("tachy")
	lab.set_chest_mode("D")
	var rig: Skeleton3D = lab.actor.rig
	var body: MeshInstance3D = lab.suit._body
	var binds := PackedInt32Array()
	var samples := []
	for k in body.skin.get_bind_count():
		var bone := body.skin.get_bind_bone(k)
		if bone < 0: bone = rig.find_bone(body.skin.get_bind_name(k))
		binds.append(bone)
	for surface in body.mesh.get_surface_count():
		var arr := body.mesh.surface_get_arrays(surface)
		if arr[Mesh.ARRAY_BONES] == null: continue
		var count: int = arr[Mesh.ARRAY_BONES].size() / arr[Mesh.ARRAY_VERTEX].size()
		for i in arr[Mesh.ARRAY_VERTEX].size():
			var hand_weight := 0.0
			var weights := []
			for j in count:
				var idx: int = count*i+j
				var v: float = arr[Mesh.ARRAY_WEIGHTS][idx]
				if v <= 0: continue
				var k: int = arr[Mesh.ARRAY_BONES][idx]
				var name := String(rig.get_bone_name(binds[k]))
				if "-R-Hand" in name or "-R-Finger" in name: hand_weight += v
				weights.append([binds[k], v, body.skin.get_bind_pose(k)*arr[Mesh.ARRAY_VERTEX][i]])
			if hand_weight > 0.55: samples.append(weights)
	lab.toggle_arm_fold()
	var d = lab.dynamics
	var worst := INF
	var supported := 0
	for f in 300:
		lab.pose(1.0/60.0)
		d.update_garment_poses()
		var gap := INF
		var below := INF
		for weights in samples:
			var p := Vector3.ZERO
			for row in weights:
				p += (rig.get_bone_global_pose(row[0]) * row[2]) * row[1]
			p = rig.global_transform * p
			for i in 2:
				var delta: Vector3 = p-d.garment_poses[d.arm_poses.size()+i].origin
				gap = minf(gap, delta.length() - d.shell_radius)
				if i == 0 and delta.y < -0.025 and delta.z > 0 and absf(delta.x) < 0.045:
					below = minf(below,delta.length() - d.shell_radius)
		if f >= 120 and f < 180 and below < 0.010: supported += 1
		worst = minf(worst,gap)
	print("Supported frames ",supported," / 60")
	print("Tachy right glove vertices=", samples.size(), " minimum clearance mm=",worst*1000)
	lab.free()
	quit(0 if supported == 60 and not samples.is_empty() and worst > 0.001 and worst < 0.012 else 1)
