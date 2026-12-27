extends SceneTree
## Same animation samples, alternating evaluation order. Timings include both
## bone and SimMesh steps and the palette update, excluding rendering.
const Scene = preload("res://demo/cutting_lab.tscn")
const Idle = preload("res://scripts/cutting_idle.gd")
const FRAMES := 480

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	print("CPU ",OS.get_processor_name())
	for role in ["eve","tachy"]:
		var lab = Scene.instantiate()
		root.add_child(lab)
		lab.set_physics_process(false)
		lab.load_actor(role)
		var ok := compare(lab,role)
		lab.free()
		if not ok:
			push_error("reference benchmark failed "+role)
			quit(1)
			return
	quit(0)

func compare(lab, role: String) -> bool:
	lab.idle.set_clip(Idle.ARM_FOLD)
	var probes := []
	var costs := [[],[]]
	for mode in ["rest","skinned"]:
		var opts := {"reference_mode":mode,"ref_enabled":true,"min_normal":true,"min_cm":0.3}
		if not lab._replace_chest("D",7,0,opts): return false
		probes.append(lab.dynamics)
		lab.dynamics.restore()
	var max_pos := 0.0
	var max_normal := 0.0
	var max_surface := 0.0
	for frame in FRAMES+60:
		var us := [0,0]
		for step in 2:
			lab.idle.sample((2*frame+step+1)/120.0)
			for index in 2:
				var i := (index+frame+step)%2
				var d = probes[i]
				if not d.step(frame==0 and step==0): return false
				us[i] += d.last_step_us
				d.restore()
		if frame < 60: continue
		for i in 2: costs[i].append(us[i])
		var a = probes[0].patches[0]
		var b = probes[1].patches[0]
		var pa: PackedVector3Array = a.solver.get_reference_positions()
		var pb: PackedVector3Array = b.solver.get_reference_positions()
		var na: PackedVector3Array = a.solver.get_reference_normals()
		var nb: PackedVector3Array = b.solver.get_reference_normals()
		var count := 224 if role == "tachy" else 112
		if pa.size()!=count or pb.size()!=count or na.size()!=count or nb.size()!=count: return false
		for j in pa.size():
			if not a.points[j].is_finite() or not b.points[j].is_finite(): return false
			if absf(nb[j].length()-1)>0.0001 or absf(na[j].length()-1)>0.0001: return false
			max_pos = maxf(max_pos,pa[j].distance_to(pb[j]))
			max_normal = maxf(max_normal,na[j].angle_to(nb[j]))
			max_surface = maxf(max_surface,a.points[j].distance_to(b.points[j]))
	for i in 2:
		costs[i].sort()
		print(role," ",probes[i].reference_mode," median_us=",costs[i][FRAMES/2]," p95_us=",costs[i][int(FRAMES*0.95)]," pin_m=",probes[i].pin_error)
	print(role," max_reference_mm=",max_pos*1000," max_normal_deg=",rad_to_deg(max_normal)," max_surface_mm=",max_surface*1000)
	return max_pos>0.00001 and max_normal>0.00001 and max_surface>0.000001
