extends SceneTree
const Runtime = preload("res://scripts/paragon_ten.gd")
const MOTION = "D:/Github/output/FemaleCharacterStudio-2026-12-20/oda_rig_motions.json"
const CATALOG = "res://local/paragon_characters/catalog.json"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var path := args[0] if args.size() else MOTION
	var catalog = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	if not catalog is Dictionary or catalog.get("characters", []).size() != 5:
		push_error("Expected five local Paragon manifests")
		quit(1)
		return
	var model := Runtime.new()
	for entry in catalog.characters:
		if not model.load_character(entry.manifest, path) or not _exercise(model):
			push_error("Paragon TEN regression: %s %s" % [entry.id, model.last_error])
			quit(1)
			return
	quit()

func _exercise(model: Runtime) -> bool:
	var cfg := model.cloak_cloth.settings
	if cfg.subSteps != 1 or not cfg.sourceMotion or cfg.targetFramerate != 60:
		return false
	if cfg.constraintProfile.tethers.size() != 4 * model.sim_moving_count:
		return false
	for i in model.sim_rest.size():
		if model.sim_travel_cm[i] > model.sim_raw_max_dist_cm[i] + 0.0001:
			return false
	var peak := 0.0
	var render_peak := 0.0
	var last := PackedVector3Array()
	for clip in ["oda_female_run", "oda_kick", "oda_female_jump"]:
		var moving := 0
		for f in 180 if clip == "oda_female_jump" else 240:
			var surface := f % 15 == 0 or f == 59
			var mode := Runtime.MODE_BOTH if surface else Runtime.MODE_BONE
			if not model.step(clip, f/60.0, 1.0/60.0, f == 0, true, mode):
				return false
			if f and (model.main_ns <= 0 or (not model.strap_chains.is_empty() and model.rails_ns <= 0)):
				return false
			for i in model.sim_points.size():
				var d := model.sim_points[i].distance_to(model.sim_targets[i])
				if not is_finite(d) or d > 1.5:
					return false
				var pinned := model.sim_travel_cm[i] == 0 or model.sim_alpha[i] <= Runtime.FIXED_ALPHA_THRESHOLD
				if pinned or f == 0:
					var expected: Vector3 = model.sim_targets[i]
					# The sample projects movable points above the stage after a reset.
					if not pinned and model.collidable_groups.get("floor",true):
						var radius := maxf(0.005,float(cfg.get("particleRadius",0.8))*0.01)
						expected.y = maxf(expected.y,model.ground_plane_y-model.stage_jump_y+radius)
					if model.sim_points[i].distance_to(expected) > 0.00001:
						return false
			peak = maxf(peak, model.sim_peak_offset_m)
			moving += int(model.sim_peak_offset_m > 0.001)
			if surface:
				if model.cloak_points.size() != model.cloak_section.vertexCount:
					return false
				for p in model.cloak_points:
					if not p.is_finite():
						return false
				render_peak = maxf(render_peak, model.peak_offset_m)
			if f == 59 and clip == "oda_female_run":
				last = model.sim_points.duplicate()
		if moving < 150:
			return false
	if render_peak < 0.001 or render_peak > 1.5:
		return false
	# Switching collider groups must not reuse another capsule's previous frame.
	model.collidable_groups.lower_leg = false
	if not model.step("oda_female_run", 0, 1.0/60.0, true):
		return false
	model.collidable_groups.lower_leg = true
	for f in 60:
		if not model.step("oda_female_run", f/60.0, 1.0/60.0, f == 0, true, Runtime.MODE_BONE):
			return false
	if last != model.sim_points:
		return false
	print("PASS ", model.character_id, " pins=", model.sim_fixed_count, " movable=", model.sim_moving_count,
		" shapes=", model.active_shapes.size(), " sim_peak_m=", peak, " render_peak_m=", render_peak)
	return true
