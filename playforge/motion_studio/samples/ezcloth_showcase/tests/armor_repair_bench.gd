extends SceneTree
## Run with --disable-vsync --resolution 1440x900 --script res://tests/armor_repair_bench.gd -- --pack <shogun.pck>
const Scene = preload("res://demo/cutting_lab.tscn")

func _initialize():
	run.call_deferred()

func run():
	var args := OS.get_cmdline_user_args()
	if "--pack" in args and not ProjectSettings.load_resource_pack(args[args.find("--pack")+1], false):
		quit(1)
		return
	root.size = Vector2i(1440, 900)
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("shogun")
	await process_frame
	await process_frame
	var strip := -1
	for i in lab.actor.get_cut_strip_count():
		if lab.actor.get_cut_strip(i).name == "loincloth_fr":
			strip = i
	if strip < 0:
		quit(1)
		return
	lab.choose_tool(1)
	lab.yaw = 0.0
	lab.pitch = 0.0
	lab.height = 0.98
	lab.span = 0.82
	lab.update_camera()
	for i in 10:
		lab._physics_process(1.0/60)
	var cut = lab.hair_cut
	var p: Vector2 = lab.camera.unproject_position(cut.center(strip, 3))
	var frames := []
	var prep := []
	var steps := []
	for trial in 6:
		if not cut.stroke(lab.camera, p-Vector2(160,0), p+Vector2(160,0)):
			push_error("armor stroke missed")
			quit(1)
			return
		var faces := 0
		for surface in cut._surfaces:
			if surface.has("repair") and not surface.grow:
				for pieces in surface.repair.values():
					for piece in pieces: faces += int(piece.ids.size()/3)
		if faces == 0:
			push_error("no rotating triangles")
			quit(1)
			return
		var cost := 0
		var last := Time.get_ticks_usec()
		for tick in 460:
			var start := Time.get_ticks_usec()
			var building: bool = cut._preparing
			cut.advance(1.0/60)
			var elapsed := Time.get_ticks_usec()-start
			if building: cost += elapsed
			if trial and building: steps.append(elapsed)
			if tick < 178: continue
			await process_frame
			var now := Time.get_ticks_usec()
			if trial and tick >= 179: frames.append(now-last)
			last = now
		if cut.cuts or not lab.actor.cut_strips.is_empty():
			push_error("incomplete repair")
			quit(1)
			return
		print("trial=", trial, " faces=", faces, " prep_us=", cost)
		if trial: prep.append(cost)
		cut.reset()
	for values in [prep,steps,frames]:
		values.sort()
		print("n/median/p95/max/over50ms (us) ",[values.size(),values[values.size()/2],values[int(values.size()*0.95)],values.back(),values.filter(func(x):return x>50000).size()])
	quit()
