extends SceneTree
const DT := 1.0/60.0

func _initialize() -> void:
	run.call_deferred()

func center(h) -> Vector3:
	var p := Vector3.ZERO
	var count := 0
	for r in h.ten.ribbons:
		if r.zone != h.Zone.PONYTAIL: continue
		var bones: Array = h.strands[r.sid].bones
		p += h.rig.get_bone_global_pose(bones[-1]).origin
		count += 1
	return p/count

func run() -> void:
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	lab.set_wind([0,0,0,0,1])
	var h = lab.actor.hair
	var baseline := PackedVector3Array()
	var failed := false
	# Fixed clip time isolates rig rotation from idle animation and wind.
	for rate in [0,30,-30,90,-90,15,360]:
		lab.gizmo("turn", 0.0)
		h.reset_state()
		var peak := 0.0
		var end := 0.0
		var root_mm := 0.0
		for i in 300:
			var step := clampi(i-119,0,60)
			if rate == 360:
				lab.gizmo("yaw",step * 2.0)
			elif rate == 15:
				lab.gizmo("turn",15.0 if step > 0 else 0.0)
			else:
				lab.gizmo("turn",step * rate * DT)
			lab.pose(0.0)
			var p := center(h)
			if rate == 0: baseline.append(p)
			if rate == 360 and p.distance_to(baseline[i]) > 0.00001: failed = true
			if not p.is_finite() or h.audit_errors() != 0: failed = true
			root_mm = maxf(root_mm, h.ponytail_root_drift_mm())
			var lag := (p.x - baseline[i].x) * signi(rate) * 1000.0
			if i >= 120 and i <= 179:
				peak = maxf(peak,lag)
				end = lag
			if i == 299:
				print("TURN rate=",rate," peak_mm=",peak," end_mm=",end," settled_mm=",lag," root_mm=",root_mm)
		if root_mm > 0.1: failed = true
		if rate not in [0,360] and peak < (75.0 if absi(rate)==90 else 15.0): failed = true
	# Exercise the same automatic spin command as the mobile dial across the yaw seam.
	lab.gizmo("turn", 175.0)
	h.reset_state()
	lab.gizmo("spin", 30.0)
	for i in 30:
		lab._simulation_tick(DT)
		if h.audit_errors() != 0 or h.ponytail_root_drift_mm() > 0.1: failed = true
	if absf(lab.gizmo_value("turn") + 170.0) > 0.01: failed = true
	print("TURN automatic wrap=", lab.gizmo_value("turn"), " failed=",failed)
	quit(int(failed))
