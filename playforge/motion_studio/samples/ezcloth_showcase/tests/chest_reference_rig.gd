extends SceneTree

# Compare native DistanceSpring centres against the actual rendered rig,
# independently of the palette used by the solver.
const Scene = preload("res://demo/cutting_lab.tscn")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	for role in ["tachy", "eve"]:
		lab.load_actor(role)
		for mode in ["D", "E"]:
			if mode == "E" and not lab.ChestProfiler.MODES.has(mode): continue
			if not lab.set_chest_mode(mode) or not check_pose(lab):
				push_error("Reference pose mismatch: " + role + " " + mode)
				quit(1)
				return
	lab.free()
	quit(0)

func check_pose(lab) -> bool:
	lab.idle.set_clip(lab.idle.ARM_FOLD)
	lab.elapsed = 0.0
	var d = lab.dynamics
	if not d.tune_motion({"stiffness":0.043, "damping":0.162, "angle":24.2, "alpha":1.0, "sync":1.06, "soft_mm":0.0}):
		return false
	lab.pose(0.0)
	var error := 0.0
	var travel := 0.0
	var tip_error := 0.0
	var tip: Vector3 = Vector3.BACK * d.lever_length
	var shift: Vector3 = d._surface_settings.softBody.get("restOffsetLocalM", Vector3.ZERO)
	for frame in 120:
		lab._step_chest(1.0/60, true)
		var refs: PackedVector3Array = d.patches[0].solver.get_reference_positions()
		if refs.size() != 2*d.rest.size(): return false
		var spine: Transform3D = d.rig.global_transform * d.rig.get_bone_global_pose(d.spine) * d.rig.get_bone_global_rest(d.spine).affine_inverse()
		for side in 2:
			var bind: Transform3D = d.rig.get_bone_global_rest(d.tips[side])
			var skin: Transform3D = d.rig.global_transform * d.rig.get_bone_global_pose(d.tips[side]) * bind.affine_inverse()
			var end := skin * (bind.origin + tip)
			travel = maxf(travel, end.distance_to(d._inputs[side] * tip))
			tip_error = maxf(tip_error, end.distance_to(d._palette[side+1] * (bind.origin + tip)))
			for j in d.rest.size():
				var k: int = side*d.rest.size()+j
				var w: float = d._surface_weights[j]
				if w == 0: continue
				var p: Vector3 = bind.origin + d.surface_rest[k] + shift*w
				var expected := (spine*p).lerp(skin*p, w)
				if not refs[k].is_finite(): return false
				error = maxf(error, refs[k].distance_to(expected))
	print(lab.role, " ", lab.chest_mode, " travel_mm=", travel*1000, " tip_error_mm=", tip_error*1000, " ref_error_mm=", error*1000)
	return travel > 0.001 and travel <= d.profile.travel+0.00001 and tip_error < 0.00001 and error < 0.00001
