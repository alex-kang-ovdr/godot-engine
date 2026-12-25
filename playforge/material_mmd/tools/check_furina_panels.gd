extends SceneTree
## Godot --headless --path . --script res://tools/check_furina_panels.gd -- tuned.json output_dir [slug]
const Solver := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
const DT := 1.0 / 60.0

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var slug := args[2] if args.size() > 2 else "furina"
	if args.size() < 2:
		quit(2)
		return
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))[slug]["MMD Fit"]
	var folder := OS.get_environment("MMD_ASSETS_ROOT")
	if folder.is_empty():
		folder = "D:/Github/output/godot-material-mmd"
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
	DirAccess.make_dir_recursive_absolute(args[1])
	var output := FileAccess.open(args[1].path_join("panels.jsonl"), FileAccess.WRITE)
	if output == null:
		quit(1)
		return
	for yaw in [0,90,180,-90]:
		cfg.motionMode = "static"
		cfg.wind = {"strength":0.0,"gust":0.0,"azimuth_deg":0.0,"elevation_deg":0.0}
		sim.apply_config(cfg)
		sim.reset_sim()
		for i in 120:
			sim.step(DT)
		sim.apply_config({"wind":{"strength":3.0,"azimuth_deg":yaw}})
		for frame in range(181):
			if frame > 0:
				sim.step(DT)
			if frame % 12 != 0:
				continue
			var record := {"yaw":yaw,"frame":frame,"parts":{},"shapes":[]}
			for pid in sim._parts:
				var part: Dictionary = sim._parts[pid]
				var points: PackedVector3Array = part.pos
				var data := {"xyz":points.to_byte_array().to_float32_array()}
				if frame == 0:
					data.indices = part.indices
					data.alpha = part.eff_alpha
					data.head = part.head_r_rest
					data.edges = part.panel_edges.size()
				record.parts[pid] = data
			for c in sim._live_colliders:
				var shape := {"id":c.id,"part":c.part,"type":c.type}
				if c.type == "box":
					var xf: Transform3D = c.inv_xf
					shape.v = PackedVector3Array([xf.basis.x,xf.basis.y,xf.basis.z,xf.origin,c.half]).to_byte_array().to_float32_array()
				else:
					shape.v = PackedVector3Array([c.p0,c.get("p1",c.p0)]).to_byte_array().to_float32_array()
					shape.r = [c.r0,c.get("r1",c.r0)]
					shape.clamp_head = c.get("use_head_rest_clamp",false)
				record.shapes.append(shape)
			output.store_line(JSON.stringify(record))
	output.close()
	print("PANEL_CAPTURE_DONE ",slug)
	sim.free()
	model.free()
	quit(0)
