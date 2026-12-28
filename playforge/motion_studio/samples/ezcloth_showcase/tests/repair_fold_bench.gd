extends SceneTree
## Per-call CPU timings, isolated from rendering. Compare like-for-like
## triangle counts and never assert a hardware-dependent frame budget.
const Scene = preload("res://demo/cutting_lab.tscn")
var errors := 0
func _initialize(): run.call_deferred()
func run():
	root.size=Vector2i(1440,900)
	var lab=Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	for role in ["tachy","eve"]:
		if lab.role!=role: lab.load_actor(role)
		lab.choose_tool(1)
		lab.yaw=lab.turntable.rotation.y+(2.53 if role=="eve" else 0.24)
		lab.pitch=0.0
		lab.height=1.08 if role=="eve" else 1.49
		lab.span=1.48 if role=="eve" else 0.64
		lab.update_camera()
		for i in 40:lab._physics_process(1.0/60)
		for trial in 2:
			var cut=lab.hair_cut
			var id=lab.actor.hair._tail_strand_ids[0] if role=="eve" else 2
			var row=4 if role=="eve" else 1
			var p=lab.camera.unproject_position(cut.center(id,row).lerp(cut.center(id,row+1),0.35 if role=="eve" else 0.05))
			var w=900/lab.span
			var at=Time.get_ticks_usec()
			var hit=cut.stroke(lab.camera,Vector2(518,p.y+0.012*w),Vector2(1210,p.y-0.012*w))
			print("BENCH ",role," ",trial," hit=",hit," faces=",cut.detached_triangles," stroke_us=",Time.get_ticks_usec()-at)
			if not hit: errors += 1
			measure(cut,180)
			if cut.cuts != 0 or not cut.removed.is_empty(): errors += 1
			for surface in cut._surfaces:
				if surface.has("fold") or surface.has("builder") or surface.node.mesh != surface.original:
					errors += 1
			cut.reset()
		if role=="eve":
			lab.yaw=0
			lab.update_camera()
			var p=lab.camera.unproject_position(lab.tie.center_world(0.5))
			print("BENCH tie ",lab.tie.stroke(lab.camera,p-Vector2(100,0),p+Vector2(100,0)))
			if not lab.tie.count: errors += 1
			measure(lab.tie,180)
			if lab.tie.count: errors += 1
	print("FOLD_BENCH errors=",errors)
	quit(1 if errors else 0)
func measure(cut,delay):
	var times=[]
	for i in delay+280:
		var at=Time.get_ticks_usec()
		cut.advance(1.0/60)
		times.append(Time.get_ticks_usec()-at)
		if times[-1]>5000: print("HITCH ", i, " ", times[-1])
	print("BENCH wait/start/fold/end/total us ",[times.slice(0,delay-2).max(),times.slice(delay-2,delay+4).max(),times.slice(delay+4,delay+267).max(),times.slice(delay+267).max(),times.reduce(func(a,b):return a+b,0)])
