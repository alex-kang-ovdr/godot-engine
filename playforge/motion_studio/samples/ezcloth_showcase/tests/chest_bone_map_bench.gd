extends SceneTree
## Alternate the output order on the same solved frame. Headless CPU only.
const Scene = preload("res://demo/cutting_lab.tscn")
const Idle = preload("res://scripts/cutting_idle.gd")
const Probe = preload("res://tests/chest_bone_map.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.hud.hide()
	for level in 3:
		for role in ["eve","tachy"]:
			if not measure(lab, role, level):
				push_error("Bone mapping failed for %s LOD%d" % [role,level])
				lab.free()
				quit(1)
				return
	lab.free()
	quit()

func measure(lab, role: String, level: int) -> bool:
	lab.load_actor(role)
	lab.suit.smooth_surface = true
	lab.idle.set_clip(Idle.ARM_FOLD)
	lab.elapsed = 0.0
	if not lab._replace_chest("D", 7, level): return false
	var d = lab.dynamics
	d.restore()
	# Keep the original 4-weight binding even after installing the test skin.
	var frames: Array[Dictionary] = lab.suit._surface_frames.duplicate()
	var empty: Array[Dictionary] = []
	if frames.is_empty(): return false
	var rig := Probe.new()
	if not rig.setup(lab.suit, d, level): return false
	print("BIND ", role, " lod=", level, " quads=",rig.quad_count," children=", rig.children.size(), " mapped=", rig.mapped, " setup_us=", rig.bind_us)
	var samples := [[], [], [], []]
	for frame in 660:
		var elapsed := [0, 0, 0, 0]
		for step in 2:
			lab.idle.sample((2*frame+step+1)/120.0)
			if not d.step(false): return false
			elapsed[0] += d.last_step_us
			if step == 0: d.restore()
		for order in 3:
			var mode := (frame+order)%3
			lab.suit._surface_frames = frames if mode == 1 else empty
			var start := Time.get_ticks_usec()
			if mode < 2: d.update_render_surface(lab.suit)
			else: rig.update(d)
			elapsed[mode+1] = Time.get_ticks_usec()-start
		if frame >= 60:
			for i in 4: samples[i].append(elapsed[i])
			if frame in [120, 301, 540]:
				var peak := 0.0
				for section in frames:
					if section.image == null: return false
					var q: PackedFloat32Array = section.image.get_data().to_float32_array()
					for k in range(0,q.size(),4):
						var v := Vector3(q[k],q[k+1],q[k+2])
						if not v.is_finite() or not is_finite(q[k+3]): return false
						var norm := v.length_squared() + q[k+3]*q[k+3]
						if norm > 0.0 and absf(norm-1.0) > 0.001: return false
						peak = maxf(peak,v.length())
				if peak < 0.00001: return false
				var result := rig.validate(d)
				print("CHECK ", role, " lod=", level, " frame=", frame, " ", result)
				if not result.ok: return false
		d.restore()
	for i in 4:
		var a: Array = samples[i]
		a.sort()
		print("CPU %s lod=%d %s n=%d mean_us=%.2f p95_us=%d" % [role, level, ["solver", "D", "D_smooth", "E_rotation"][i], a.size(), float(a.reduce(func(x,y): return x+y))/a.size(), a[ceili(a.size()*0.95)-1]])
	rig.detach()
	return true
