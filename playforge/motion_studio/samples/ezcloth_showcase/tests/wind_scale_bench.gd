extends SceneTree

# Headless CPU timings for the actual 60 Hz lab loop and the wet-load adapter.
const Wet = preload("res://scripts/wet_load.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var pack := OS.get_environment("SHOGUN_PCK")
	if not pack.is_empty() and not ProjectSettings.load_resource_pack(pack,false):
		quit(1)
		return
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	var roles := ["eve","tachy"]
	if not pack.is_empty(): roles.append("shogun")
	for role in roles:
		lab.load_actor(role)
		if role == "eve":
			var cloth = lab.tie.ten
			var load_cache := Wet.new()
			for scale in [1.0,0.0]:
				var costs := PackedFloat64Array()
				for batch in 21:
					var begin := Time.get_ticks_usec()
					for i in 5000:
						load_cache.load_accel(cloth,Vector3.DOWN,Vector3(i%32,0,0),Wet.TIE,0.5,Wet.SHRINK,scale)
					costs.append((Time.get_ticks_usec()-begin)/5.0)
				costs.sort()
				print("LOAD scale=",scale," ns=",costs[10])
		for scale in [-1.0,0.0]:
			if scale == 0 and not lab.sim_graphs.change(lab,"ez_wind_scale_set",{"part":"all","value":0.0}):
				quit(1)
				return
			var frames := PackedInt64Array()
			for i in 360:
				var begin := Time.get_ticks_usec()
				lab._physics_process(1.0/60)
				if i >= 60: frames.append(Time.get_ticks_usec()-begin)
			frames.sort()
			print("CPU ",role," scale=",scale," median_us=",frames[150]," p95_us=",frames[285])
	lab.free()
	quit()
