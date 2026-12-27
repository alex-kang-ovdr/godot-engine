extends SceneTree

const DT := 1.0/60.0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	lab.set_wind([0,0,0,0,1])
	lab.pose(0.0)
	var tie = lab.tie
	var baseline := PackedVector3Array()
	var failed := false
	# Freeze the clip and compare local displacement against the unturned rig.
	for rate in [0,30,-30,90,-90,360]:
		lab.set_turn(175.0)
		tie.reset()
		var peak := 0.0
		var root_error := 0.0
		var drift := 0.0
		var end := 0.0
		for i in 210:
			var step := clampi(i-89,0,60)
			if rate == 360: lab.gizmo("yaw",step*2.0)
			else: lab.set_turn(175.0+step*rate*DT)
			tie.advance(DT)
			var inv: Transform3D = tie._frame().affine_inverse()
			var tip: Vector3 = inv * tie.center_world(1.0)
			root_error = maxf(root_error,(inv * tie.center_world(0.0)).distance_to(tie._rest[0]))
			if not tip.is_finite(): failed = true
			if rate == 0: baseline.append(tip)
			drift = maxf(drift,tip.distance_to(baseline[i]))
			end = (baseline[i].x-tip.x)*signi(rate)*1000.0
			if i >= 90 and i < 150: peak = maxf(peak,end)
		print("TIE turn=",rate," lag_mm=",peak," root_mm=",root_error*1000," end_mm=",end," drift_mm=",drift*1000)
		if absi(rate) == 30 and peak < 5.0: failed = true
		if absi(rate) == 90 and peak < 20.0: failed = true
		if absf(end) > 5.0: failed = true
		if rate == 360 and drift > 0.0001: failed = true
		if root_error > 0.0001 or drift > 0.13: failed = true
	quit(int(failed))
