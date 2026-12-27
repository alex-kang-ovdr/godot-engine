extends SceneTree
## Same animated inputs for every solve. No render upload or animation sampling in timings.
const Scene = preload("res://demo/cutting_lab.tscn")
const Idle = preload("res://scripts/cutting_idle.gd")
const PASSES := [[1,1],[3,1],[1,3],[3,3]]
const FRAMES := 360

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	lab.idle.set_clip(Idle.ARM_FOLD)
	var probes := []
	var costs := []
	var errors := []
	var diff := [0.0,0.0,0.0,0.0]
	for pair in PASSES:
		var opts := {"standard":1.0,"volume":1.0,"volume_enabled":true,
			"standard_iterations":pair[0],"volume_iterations":pair[1]}
		if not lab._replace_chest("D",4,0,opts):
			push_error("failed to create chest solver")
			quit(1)
			return
		probes.append(lab.dynamics)
		lab.dynamics.restore()
		costs.append([])
		errors.append([])
	print("CPU ",OS.get_processor_name()," particles=",probes[0].surface_rest.size())
	for frame in FRAMES+60:
		var us := [0,0,0,0]
		for step in 2:
			lab.idle.sample((2*frame+step+1)/120.0)
			for index in PASSES.size():
				var i := (index+frame+step)%PASSES.size()
				var d = probes[i]
				if not d.step(false):
					quit(1)
					return
				us[i] += d.last_step_us
				d.restore()
		if frame < 60: continue
		for i in PASSES.size():
			costs[i].append(us[i])
			errors[i].append(probes[i].soft_stats().volumeError)
			var p: PackedVector3Array = probes[i].patches[0].points
			var ref: PackedVector3Array = probes[0].patches[0].points
			for j in p.size(): diff[i] = maxf(diff[i],p[j].distance_to(ref[j]))
	var ok := true
	for i in PASSES.size():
		costs[i].sort()
		errors[i].sort()
		if i and diff[i] < 0.0000001: ok = false
		print("ITER ",PASSES[i]," median_us=",costs[i][FRAMES/2]," p95_us=",costs[i][342],
			" median_volume_error=",errors[i][FRAMES/2]," max_change_mm=",diff[i]*1000.0)
	lab.free()
	quit(0 if ok else 1)
