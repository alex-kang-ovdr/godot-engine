extends SceneTree

const Scene = preload("res://demo/cutting_lab.tscn")
const DT := 1.0 / 60.0

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var lab := Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	assert(lab.soft_mask == 7 and lab.dynamics.soft_stats().mask == 7)
	assert(lab.set_soft_mask(0) and lab.dynamics.soft_stats().mask == 0)
	assert(lab.set_soft_mask(7) and lab.dynamics.soft_stats().regions == 2)
	for role in ["eve", "tachy"]:
		if lab.role != role:
			lab.load_actor(role)
		for mode in ["A", "B", "C", "D", "B"]:
			var before: float = lab.elapsed
			assert(lab.set_chest_mode(mode))
			assert(lab.chest_mode == mode and before == lab.elapsed)
			assert(lab.soft_mask == (7 if mode in ["C","D"] else 0))
			if mode in ["C","D"]:
				assert(lab.dynamics.soft_stats().mask == 7)
			lab.pose(DT)
			assert(lab.chest_profile.snapshot().live.n == 1)
		assert(not lab.start_chest_profile("invalid"))
		assert(lab.start_chest_profile("BC"))
		lab.pose(DT)
		lab.chest_profile.stop()
		assert(lab.chest_profile.status == "cancelled")
		assert(lab.idle.CLIP_LABELS == ["대기", "팔 모으기", "걷기", "공격"])
		for clip in lab.idle.CLIP_LABELS.size():
			if clip > 0:
				lab.gizmo("motion")
			assert(lab.idle.clip_index == clip)
			lab.elapsed = 0.0
			lab.pose(0.0)
			assert(lab.start_chest_profile("AB"))
			for i in 210:
				lab.pose(DT)
				if lab.arm_fold_enabled and i in [125, 150, 175]:
					_check_fold(lab.actor.rig, role)
			var state: Dictionary = lab.chest_profile.snapshot()
			assert(state.status == "complete" and state.progress == 1.0)
			assert(state.rows.size() == 2 and state.rows[0].mode == "A" and state.rows[1].mode == "B")
			assert(state.live.n == 120 and lab.chest_mode == "B")
			for row in state.rows:
				assert(row.n == 180 and row.mean_ms > 0 and row.p95_ms > 0)
				assert(is_finite(row.peak_mm) and row.peak_mm < 45.0)
			print("PROFILE ", role, " clip=", clip, " ", JSON.stringify(state.rows))
		lab.gizmo("motion")
		assert(lab.idle.clip_index == 0)
		print("PASS CHEST_PROFILE ", role)
	quit(0)

func _check_fold(rig: Skeleton3D, role: String) -> void:
	var left := rig.get_bone_global_pose(rig.find_bone("Bip001-L-UpperArm")).origin
	var right := rig.get_bone_global_pose(rig.find_bone("Bip001-R-UpperArm")).origin
	var axis := (left - right).normalized()
	var center := (left + right) * 0.5
	var wrists: Array[Vector3] = []
	for side in ["L", "R"]:
		var prefix: String = "Bip001-" + side + "-"
		var elbow := rig.get_bone_global_pose(rig.find_bone(prefix + "Forearm")).origin
		var wrist := rig.get_bone_global_pose(rig.find_bone(prefix + "Hand")).origin
		assert(wrist.is_finite() and absf(wrist.distance_to(elbow) - 0.244) < 0.012)
		# The glove reaches across the midline with the wrist held near the center.
		var finger := rig.get_bone_global_pose(rig.find_bone(prefix + "Finger2")).origin
		var direction := -1.0 if side == "L" else 1.0
		assert((finger - center).dot(axis) * direction > 0.07)
		if role != "tachy": assert((wrist - center).dot(axis) * direction > 0)
		if role != "tachy" or side == "R": assert(wrist.y > elbow.y + 0.06)
		wrists.append(wrist)
	assert(wrists[0].distance_to(wrists[1]) > 0.10)
