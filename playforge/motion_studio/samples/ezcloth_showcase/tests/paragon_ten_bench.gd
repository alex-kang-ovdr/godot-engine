extends SceneTree
const Runtime = preload("res://addons/motion_studio_ezcloth/runtime/paragon_ten.gd")
const MOTION = "D:/Github/output/FemaleCharacterStudio-2026-12-20/oda_rig_motions.json"
const CATALOG = "res://local/paragon_characters/catalog.json"

const Ten = preload("../runtime/ten.gd")
const CLIPS := ["oda_female_run", "oda_kick", "oda_female_jump"]
const RUNS := 5
var report := {}
var collisions := true

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	collisions = not args.has("--no-paragon-collisions")
	var motion := args[0] if args.size() else MOTION
	var dest := args[1] if args.size() > 1 else "user://paragon-ten.json"
	var characters := {}
	for id in ["ten_02", "ten_03"]:
		var ten := Ten.new()
		if not ten.load_character("res://local/" + id + ".json", false, true, true):
			return _fail(id)
		for p in ten.parts:
			if not p.has("motion") or p.cloth.settings.subSteps != 1:
				return _fail(id + " requires the original TEN profile")
		characters[id] = ten
		_register(id, ten.parts.map(func(p): return p.cloth))
		for p in ten.parts:
			_register(id + "_" + p.name, [p.cloth])
	var catalog = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	if not catalog is Dictionary or catalog.get("characters", []).size() != 5:
		return _fail(CATALOG)
	for entry in catalog.characters:
		var model := Runtime.new()
		if not model.load_character(entry.manifest, motion):
			return _fail(str(entry.id) + " " + model.last_error)
		if not collisions:
			for key in model.collidable_groups:
				model.collidable_groups[key] = false
		characters[entry.id] = model
		_register(entry.id, [model.cloak_cloth])
		if not model.strap_chains.is_empty():
			_register(entry.id + "_rails", model.strap_chains.map(func(chain): return chain.cloth))
			_register(entry.id + "_all", [model.cloak_cloth] + model.strap_chains.map(func(chain): return chain.cloth))
	var ids := characters.keys()
	# One complete warmup, then rotate the order to reduce run-order bias.
	for run in range(-1, RUNS):
		for id in ids:
			if not _replay(id, characters[id], run):
				return _fail(id + " invalid physics samples")
		ids.push_back(ids.pop_front())
	var file := FileAccess.open(dest, FileAccess.WRITE)
	if not file:
		return _fail(dest)
	for id in report:
		var row: Dictionary = report[id]
		var means: Array = []
		var frames: Array = []
		for samples in row.ns:
			if samples.size() != 657 or samples.min() <= 0:
				return _fail(id)
			means.append(float(samples.reduce(func(a,b): return a+b)) / samples.size())
			frames.append_array(samples)
		means.sort()
		frames.sort()
		row.us = means[RUNS >> 1] / 1000.0
		row.p95_us = frames[ceili(frames.size() * 0.95) - 1] / 1000.0
		row.us_per_1000 = row.us * 1000.0 / row.total
		row.us_per_1000_moving = row.us * 1000.0 / row.moving
		print("%s %d/%d moving %.3f us %.3f us/1k %.3f us/1k moving" % [
			id, row.moving, row.total, row.us, row.us_per_1000, row.us_per_1000_moving])
	file.store_string(JSON.stringify({"hz":60, "substeps":1, "warmups":1, "runs":RUNS,
		"cpu":OS.get_processor_name(), "godot":Engine.get_version_info().string, "paragonCollisions":collisions,
		"metric":"Median of five per-run mean native solve times. ns contains the 657 measured frame times per run. _all includes secondary rails.",
		"clips":CLIPS, "boundaries":Ten.CLIPS, "physics":report}, "\t"))
	file.close()
	print("PASS TEN and Paragon physics ", dest)
	quit()

func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)

func _register(id: String, cloths: Array) -> void:
	var row := {"total":0, "moving":0, "links":0, "tethers":0, "hinges":0, "ns":[]}
	for cloth in cloths:
		var travel: PackedFloat32Array = cloth.settings.travelCm
		if cloth.settings.has("tenProfile"):
			var profile: Dictionary = cloth.settings.tenProfile
			row.links += int(profile.links.size() / 4)
			row.tethers += int(profile.tethers.size() / 4)
			row.hinges += int(profile.quads.size() / 10)
		row.total += travel.size()
		for limit in travel:
			row.moving += int(limit > 0)
	for run in RUNS:
		row.ns.append([])
	report[id] = row

func _replay(id: String, model: RefCounted, run: int) -> bool:
	var rails := report.has(id + "_rails")
	for clip in CLIPS.size():
		var start: int = Ten.CLIPS[clip]
		for f in range(start, Ten.CLIPS[clip+1]):
			var ns := 0
			if model is Ten:
				if not model.sample(f, f == start):
					return false
				for part in model.parts:
					var elapsed: int = part.cloth.solver.read_ns()
					ns += elapsed
					if f != start and run >= 0:
						report[id + "_" + part.name].ns[run].append(elapsed)
			else:
				if not model.step(CLIPS[clip], (f-start)/60.0, 1.0/60.0, f == start, true, Runtime.MODE_BONE):
					return false
				ns = model.main_ns
				if not collisions and not model.active_shapes.is_empty():
					return false
				if model.sim_moving_count != report[id].moving or not is_finite(model.sim_peak_offset_m):
					return false
			# TEN can solve on reset, while the retargeted mesh only initializes.
			# Consume both timers and exclude the same three frames for all rigs.
			if f != start and run >= 0:
				report[id].ns[run].append(ns)
				if rails:
					report[id + "_rails"].ns[run].append(model.rails_ns)
					report[id + "_all"].ns[run].append(ns + model.rails_ns)
	return true
