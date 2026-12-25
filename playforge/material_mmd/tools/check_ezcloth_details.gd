extends SceneTree
## Pass the exported browser profile dictionary as the first user argument.
const Solver := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var profiles: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	var base := OS.get_environment("MMD_ASSETS_ROOT")
	if base.is_empty():
		base = "D:/Github/output/godot-material-mmd"
	for slug in ["ellen_campus", "firefly", "furina", "kiana_hof"]:
		var path := base.path_join("assets/%s/%s_ezcloth" % [slug,slug])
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
		var cfg: Dictionary = profiles[slug]["MMD Fit"]
		var checks := {}
		for key in spec.parts:
			if not spec.parts[key].get("detail", false):
				continue
			if not cfg.parts.has(key) or not sim._parts.has(key):
				failures += 1
				continue
			checks[key] = {"peak":0.0,"inward":0.0,"root":0.0,"wind":0.0,"baseline":[]}
			for preset in profiles[slug].values():
				var item: Dictionary = preset.parts[key]
				var curve: Array = item.paramCurves.get("local_range_stiffness", {}).get("points", [])
				if curve.size() < 3 or not (curve[0].y > curve[-1].y and curve[-1].y > 0):
					failures += 1
		if checks.is_empty() or cfg.parts.size() != spec.parts.size():
			failures += 1
		cfg.motionMode = "static"
		cfg.wind = {"strength":0.0, "gust":0.0, "azimuth_deg":0.0, "elevation_deg":0.0}
		sim.apply_config(cfg)
		sim.reset_sim()
		for phase in range(8):
			sim.apply_config({"motionMode":"jump_bounce" if phase == 5 else ("turn_sway" if phase == 6 else "static"),
				"wind":{"strength":3.0 if phase in [1,2,3,4] else 0.0,"azimuth_deg":90*(phase-1)}})
			for frame in 60:
				sim.step(1.0/60.0)
				for key in checks:
					var check: Dictionary = checks[key]
					var part: Dictionary = sim._parts[key]
					var sk := sim._skeleton as Skeleton3D
					var delta := sk.get_bone_global_pose(part.anchor_bi) * sk.get_bone_global_rest(part.anchor_bi).affine_inverse()
					for i in part.pos.size():
						var offset: Vector3 = part.pos[i] - part.targets[i]
						if not offset.is_finite():
							failures += 1
						if phase == 0 and frame == 59:
							check.baseline.append(offset)
						elif phase in [1,2,3,4]:
							check.wind = maxf(check.wind, offset.distance_to(check.baseline[i]))
						if part.depth_t[i] == 0:
							check.root = maxf(check.root, offset.length())
						check.peak = maxf(check.peak, offset.length())
						if part.params.use_min_normal_dist:
							var normal: Vector3 = part.outward if part.backstop_normals.is_empty() else part.backstop_normals[i]
							check.inward = maxf(check.inward, -offset.dot((delta.basis * normal).normalized()))
		for key in checks:
			var q: Dictionary = checks[key]
			var cap := float(cfg.parts[key].params.local_range_max_cm) * .01
			var ok: bool = q.root < .0001 and q.inward < .0001 and q.peak <= cap + .0001 and q.wind > .00001
			print("%s/%s peak_mm=%.3f wind_delta_mm=%.3f inward_mm=%.4f root_mm=%.4f ok=%s" % [slug,key,q.peak*1000,q.wind*1000,q.inward*1000,q.root*1000,ok])
			if not ok:
				failures += 1
		sim.free()
		model.free()
	print("DETAIL_FAILURES ", failures)
	quit(1 if failures else 0)
