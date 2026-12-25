extends SceneTree
const Live = preload("live_solver.gd")
const Controller = preload("lod_benchmark.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		quit(1)
		return
	for id in ["ten_02", "countess_shogun", "sparrow_rogue"]:
		var live := Live.new()
		if not live.configure(id, args[0]):
			push_error("LOD configure failed " + id)
			quit(1)
			return
		var ui := Controller.new()
		ui.bind(live)
		var part: String = ui.groups.keys()[0]
		ui.set_lod({"character_lod": 2, "collision_lod": "auto"})
		ui.set_lod({"part": part, "cloth_lod": 1, "collision_lod": 3})
		var c = ui.groups[part][0]
		assert(c.cloth_lod_level == 1 and c.collision_lod_level == 3)
		ui.set_lod({"part": part, "cloth_lod": "inherit", "collision_lod": "inherit"})
		assert(c.cloth_lod_level == 2 and c.collision_lod_level == 2)
		for l in [2, 3, 4, 0]:
			ui.set_lod({"character_lod": l})
			for f in 6:
				assert(not live.step(0, f, f == 0).is_empty())
		ui.start(12)
		ui.finish("cancelled")
		assert(not ui.running() and c.collision_lod_level == 0)
		ui.start(68 if id == "ten_02" else 14)
		while ui.running():
			if live.step(0, ui.frame, ui.frame == 0).is_empty():
				push_error("LOD simulation failed " + id)
				quit(1)
				return
			ui.sample()
		assert(ui.benchmark.rows.size() == 5 and c.collision_lod_level == 0)
		assert(ui.benchmark.rows[4].contacts == 0)
		print("LOD_PASS ", id, " ", JSON.stringify(ui.benchmark.rows))
	quit(0)
