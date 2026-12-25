extends SceneTree
## --script res://tools/check_mmd_distance.gd -- profiles.json output_dir
const Solver := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
const Characters := preload("res://tools/check_ezcloth.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		quit(2)
		return
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var folder := OS.get_environment("MMD_ASSETS_ROOT")
	if folder.is_empty():
		folder = "D:/Github/output/godot-material-mmd"
	DirAccess.make_dir_recursive_absolute(args[1])
	var file := FileAccess.open(args[1].path_join("distance.csv"), FileAccess.WRITE)
	file.store_line("slug,part,particles,active,movable_active,max_depth,invalid")
	var errors := 0
	for slug in Characters.SLUGS:
		var path := folder.path_join("assets/%s/%s_ezcloth" % [slug,slug])
		var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path + ".json"))
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(path + ".glb", state) != OK:
			quit(1)
			return
		var model := doc.generate_scene(state) as Node3D
		root.add_child(model)
		var sim := Solver.new()
		root.add_child(sim)
		if not sim.setup(model, spec):
			quit(1)
			return
		sim.apply_config(profiles[slug]["MMD Fit"])
		sim.step(1.0 / 60.0)
		for pid in sim._parts:
			var part: Dictionary = sim._parts[pid]
			var active: PackedInt32Array = part.spring_settings.local_range_active
			var invalid := 0
			var movable := 0
			var deepest := 0.0
			for i in part.depth_t.size():
				var depth := float(part.depth_t[i])
				var enabled := active.has(i)
				if enabled != (part.spring_settings.local_range[i].z > 0.0) or (depth >= 0.32 and enabled):
					invalid += 1
				if enabled:
					deepest = maxf(deepest, depth)
					if part.eff_alpha[i] > 0.000001:
						movable += 1
			if active.is_empty():
				invalid += 1
			errors += invalid
			file.store_line("%s,%s,%d,%d,%d,%.4f,%d" % [slug,pid,part.depth_t.size(),active.size(),movable,deepest,invalid])
		sim.free()
		model.free()
	file.close()
	print("DISTANCE errors=", errors)
	quit(1 if errors else 0)