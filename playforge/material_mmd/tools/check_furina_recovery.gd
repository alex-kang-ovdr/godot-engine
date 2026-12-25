extends SceneTree
## Run with: Godot_v4.7.2-stable_win64.exe --headless --path <project> --script res://tools/check_furina_recovery.gd -- <tuned.json> <output_dir>
const Solver := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
const DT := 1.0 / 60.0
const SETTLE_FRAMES := 120
var wind_frames := 180 if OS.get_environment("MMD_LONG_WIND") == "1" else 48
const RECOVERY_FRAMES := 600
const SAMPLE_FRAMES := [0, 30, 60, 120, 300, 600]

var failed := false
var rows := 0
var csv_lines := PackedStringArray(["scenario,seconds_after_release,part,rms_mm,max_mm,pin_max_mm,release_jump_max_mm,non_finite"])

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var duration := "3s" if wind_frames == 180 else "0p8s"
	var slug := args[2] if args.size() > 2 else "furina"
	if args.size() < 2:
		push_error("Expected tuned.json and output directory user args")
		quit(2)
		return
	var profile_doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if not (profile_doc is Dictionary) or not profile_doc.has(slug) or not profile_doc[slug].has("MMD Fit"):
		push_error("Character MMD Fit profile missing")
		quit(2)
		return
	var cfg: Dictionary = profile_doc[slug]["MMD Fit"].duplicate(true)
	var out_dir := args[1]
	DirAccess.make_dir_recursive_absolute(out_dir)
	var asset_root := OS.get_environment("MMD_ASSETS_ROOT")
	if asset_root.is_empty():
		asset_root = "D:/Github/output/godot-material-mmd"
	var model_path := asset_root.path_join("assets/%s/%s_ezcloth" % [slug,slug])
	var spec: Variant = JSON.parse_string(FileAccess.get_file_as_string(model_path + ".json"))
	if not (spec is Dictionary):
		push_error("Unable to parse GLB-adjacent cloth spec: " + model_path + ".json")
		quit(1)
		return
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(model_path + ".glb", state) != OK:
		push_error("Unable to load character GLB: " + model_path)
		quit(1)
		return
	var model := doc.generate_scene(state) as Node3D
	root.add_child(model)
	var sim := Solver.new()
	root.add_child(sim)
	if not sim.setup(model, spec):
		push_error("Solver setup failed")
		quit(1)
		return
	sim.apply_config(cfg)
	var reference := _run_scenario(sim, "no_wind_control", cfg, 0.0, {})
	_run_scenario(sim, "wind_0_3_%s_recovery" % duration, cfg, 0.0, reference)
	_run_scenario(sim, "wind_plus90_3_%s_recovery" % duration, cfg, 90.0, reference)
	_run_scenario(sim, "wind_180_3_%s_recovery" % duration, cfg, 180.0, reference)
	_run_scenario(sim, "wind_minus90_3_%s_recovery" % duration, cfg, -90.0, reference)
	var csv := FileAccess.open(out_dir.path_join(slug + "_recovery.csv"), FileAccess.WRITE)
	if csv == null:
		push_error("Cannot write output CSV")
		quit(1)
		return
	csv.store_string("\n".join(csv_lines) + "\n")
	csv.close()
	print("RECOVERY_DONE rows=%d failed=%s output=%s" % [rows, str(failed), out_dir.path_join(slug + "_recovery.csv")])
	var expected := sim._parts.size() * 5 * SAMPLE_FRAMES.size()
	sim.free()
	model.free()
	quit(1 if failed or expected == 0 or rows != expected else 0)

func _run_scenario(sim: Node, scenario: String, cfg: Dictionary, wind_azimuth: float, reference: Dictionary) -> Dictionary:
	var quiet_cfg := cfg.duplicate(true)
	quiet_cfg["motionMode"] = "static"
	quiet_cfg["wind"] = {"strength": 0.0, "azimuth_deg": 90.0, "elevation_deg": 0.0, "gust": 0.0}
	sim.apply_config(quiet_cfg)
	if OS.get_environment("MMD_NO_BODY") == "1":
		sim._collider_defs.clear()
	sim.reset_sim()
	for _i in SETTLE_FRAMES:
		_step_checked(sim)
	var jumps := {}
	for pid in sim._parts:
		jumps[pid] = 0.0
	var previous := _snapshot_positions(sim)
	if scenario != "no_wind_control":
		sim.apply_config({"wind": {"strength": 3.0, "azimuth_deg": wind_azimuth, "gust": 0.0}})
	for _i in wind_frames:
		_step_checked(sim)
		_update_jumps(sim, previous, jumps)
	sim.apply_config({"wind": {"strength": 0.0, "azimuth_deg": 90.0, "elevation_deg": 0.0, "gust": 0.0}})
	var scenario_reference := {}
	for pid in jumps:
		jumps[pid] = 0.0
	previous = _snapshot_positions(sim)
	for frame in RECOVERY_FRAMES + 1:
		if SAMPLE_FRAMES.has(frame):
			scenario_reference[frame] = _snapshot_positions(sim)
			_record_sample(scenario, frame, sim, jumps, reference.get(frame, {}))
		if frame == RECOVERY_FRAMES:
			break
		_step_checked(sim)
		_update_jumps(sim, previous, jumps)
	return scenario_reference

func _update_jumps(sim: Node, previous: Dictionary, jumps: Dictionary) -> void:
	for pid in sim._parts:
		var pos: PackedVector3Array = sim._parts[pid]["pos"]
		var prev: PackedVector3Array = previous[pid]
		for i in pos.size():
			jumps[pid] = maxf(float(jumps[pid]), pos[i].distance_to(prev[i]))
		previous[pid] = pos.duplicate()

func _step_checked(sim: Node) -> void:
	sim.step(DT)
	for pid in sim._parts:
		var part: Dictionary = sim._parts[pid]
		var pos: PackedVector3Array = part["pos"]
		for v in pos:
			if not v.is_finite():
				failed = true

func _snapshot_positions(sim: Node) -> Dictionary:
	var result := {}
	for pid in sim._parts:
		result[pid] = (sim._parts[pid]["pos"] as PackedVector3Array).duplicate()
	return result

func _record_sample(scenario: String, frame: int, sim: Node, jumps: Dictionary, reference: Dictionary) -> void:
	var seconds := float(frame) / 60.0
	for pid in sim._parts:
		var part: Dictionary = sim._parts[pid]
		var pos: PackedVector3Array = part["pos"]
		var targets: PackedVector3Array = part["targets"]
		var alpha: PackedFloat32Array = part["eff_alpha"]
		var ref_pos: PackedVector3Array = reference.get(pid, pos)
		var sum_sq := 0.0
		var peak := 0.0
		var pin_max := 0.0
		var non_finite := 0
		for i in pos.size():
			if not pos[i].is_finite() or not targets[i].is_finite():
				non_finite += 1
				failed = true
				continue
			var offset := pos[i].distance_to(ref_pos[i])
			sum_sq += offset * offset
			peak = maxf(peak, offset)
			if alpha[i] <= 0.000001:
				pin_max = maxf(pin_max, pos[i].distance_to(targets[i]))
		if (pid == "hair" and float(jumps[pid]) > 0.025) or pin_max > 0.0005 or (seconds >= 2.0 and peak > 0.001):
			failed = true
		var rms := sqrt(sum_sq / maxf(1.0, float(pos.size())))
		csv_lines.append("%s,%.3f,%s,%.4f,%.4f,%.4f,%.4f,%d" % [scenario, seconds, pid, rms * 1000.0, peak * 1000.0, pin_max * 1000.0, float(jumps[pid]) * 1000.0, non_finite])
		rows += 1
		print("QA,%s,%.3f,%s,rms_mm=%.4f,max_mm=%.4f,pin_mm=%.4f,frame_jump_mm=%.4f,non_finite=%d" % [scenario, seconds, pid, rms * 1000.0, peak * 1000.0, pin_max * 1000.0, float(jumps[pid]) * 1000.0, non_finite])
