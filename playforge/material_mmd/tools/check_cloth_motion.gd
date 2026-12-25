extends SceneTree
## Godot --headless --path . --script res://tools/check_cloth_motion.gd -- profiles.json [slug ...]
const Solver := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
const DT := 1.0 / 60.0
var failed := false

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var folder := OS.get_environment("MMD_ASSETS_ROOT")
	if folder.is_empty():
		folder = "D:/Github/output/godot-material-mmd"
	var count := 0
	for slug in profiles:
		if args.size() > 1 and not args.slice(1).has(slug):
			continue
		var path := folder.path_join("assets/%s/%s_ezcloth" % [slug, slug])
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
		for preset in profiles[slug]:
			for test in ["turn_sway", "jump_bounce", "storm"]:
				var cfg: Dictionary = profiles[slug][preset].duplicate(true)
				cfg.motionMode = "static" if test == "storm" else test
				cfg.wind = {"strength": 3.0 if test == "storm" else 0.0, "azimuth_deg": 90.0, "gust": 0.0}
				model.rotation.y = 0.0
				sim.apply_config(cfg)
				sim.reset_sim()
				var metrics := {}
				for key in sim._parts:
					var part: Dictionary = sim._parts[key]
					var zero := 0
					for v: Vector3 in part.spring_settings.local_range:
						if v.z == 0.0:
							zero += 1
					metrics[key] = {"peak":0.0,"step":0.0,"pin":0.0,"end":0.0,"last":part.pos.duplicate(),"zero":zero,"total":part.pos.size()}
				for frame in 78:
					if test == "turn_sway":
						model.rotation.y = PI * smoothstep(0.1, 0.95, frame * DT)
					if test == "storm" and frame == 48:
						sim.apply_config({"wind":{"strength":0.0}})
					sim.step(DT)
					for key in sim._parts:
						var part: Dictionary = sim._parts[key]
						var m: Dictionary = metrics[key]
						var pos: PackedVector3Array = part.pos
						var targets: PackedVector3Array = part.targets
						var prev: PackedVector3Array = m.last
						var alpha: PackedFloat32Array = part.eff_alpha
						var delta := 0.0
						for i in pos.size():
							if not pos[i].is_finite():
								failed = true
							var offset := pos[i].distance_to(targets[i])
							if alpha[i] == 0.0:
								m.pin = maxf(m.pin, offset)
							delta = maxf(delta, offset)
							m.step = maxf(m.step, pos[i].distance_to(prev[i]))
						m.last = pos.duplicate()
						m.peak = maxf(m.peak, delta)
						m.end = delta
				for key in metrics:
					var m: Dictionary = metrics[key]
					if m.pin > 0.0005 or m.peak > 2.0:
						failed = true
					print("QA,%s,%s,%s,%s,%.3f,%.3f,%.3f,%.3f,%d,%d" % [slug,preset,test,key,m.peak*1000,m.step*1000,m.pin*1000,m.end*1000,m.zero,m.total])
					count += 1
		sim.free()
		model.free()
	print("MOTION_DONE rows=", count, " failed=", failed)
	quit(1 if failed or count == 0 else 0)

