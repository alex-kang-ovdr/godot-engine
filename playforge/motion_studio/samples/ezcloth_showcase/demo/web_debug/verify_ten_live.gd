extends SceneTree

const Live = preload("live_solver.gd")

const TEN_IDS := [
	"ten_01", "ten_02", "ten_03", "ten_05", "ten_06", "ten_07",
	"ten_09", "ten_10", "ten_12", "ten_13", "ten_14", "ten_16",
]

const EXPECTED_BEND := {
	"ten_01": {"hair": 1.0, "skirt": 0.2},
	"ten_02": {"hair": 1.0, "skirt": 0.2},
	"ten_03": {"hair": 0.7, "skirt": 0.2},
	"ten_05": {"hair": 1.0, "skirt": 0.2},
	"ten_06": {"hair": 1.0},
	"ten_07": {"skirt": 0.2},
	"ten_09": {"skirt": 0.2},
	"ten_10": {"hair": 1.0, "skirt": 0.2},
	"ten_12": {"hair": 1.0, "skirt": 0.1},
	"ten_13": {"hair": 0.7, "skirt": 1.0},
	"ten_14": {"hair": 1.0, "skirt": 0.2},
	"ten_16": {"hair": 1.0},
}

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Expected live input directory as first argument")
		quit(1)
		return
	var folder: String = args[0]
	var failed := false
	for id in TEN_IDS:
		if not _verify_ten(id, folder):
			failed = true
	if not failed:
		print("PASS ALL %d TEN_LIVE HKT PRESETS" % TEN_IDS.size())
	quit(1 if failed else 0)

func _verify_ten(id: String, folder: String) -> bool:
	var solver := Live.new()
	if not solver.configure(id, folder):
		push_error("Configure failed: " + id)
		return false
	var exp_b: Dictionary = EXPECTED_BEND[id]
	var meta := solver.get_parts_meta()
	if meta.size() != 1 + exp_b.size() or str(meta[0].id) != "all":
		push_error("Unexpected parts_meta for " + id + ": " + str(meta))
		return false

	# Verify exact original HKT physics defaults on every cloth part
	for i in solver.ten_parts.size():
		var tp: Dictionary = solver.ten_parts[i]
		var pid: String = str(tp.id)
		var sd: Dictionary = tp.default_settings
		if absf(float(sd.gravity.z) - (-981.0)) > 0.1 or absf(float(sd.damping) - 0.001) > 0.0001:
			push_error("Non-HKT gravity/damping on %s/%s: g=%s d=%s" % [id, pid, str(sd.gravity), str(sd.damping)])
			return false
		if absf(float(tp.stiffness) - 1.0) > 0.001 or absf(float(tp.stretch_stiffness) - 1.0) > 0.001 or absf(float(tp.particle_friction) - 0.5) > 0.001:
			push_error("Non-HKT stiffness/friction on %s/%s: std=%s str=%s fric=%s" % [id, pid, tp.stiffness, tp.stretch_stiffness, tp.particle_friction])
			return false
		if absf(float(sd.get("stiffness", -1.0))) > 0.0001 or absf(float(tp.bend_stiffness) - float(exp_b[pid])) > 0.001:
			push_error("Non-HKT pull/bend on %s/%s: pull=%s bend=%s expected=%s" % [id, pid, str(sd.get("stiffness", -1.0)), tp.bend_stiffness, exp_b[pid]])
			return false

	var defs := solver.get_tuning_defaults()
	if defs.is_empty():
		push_error("Empty tuning defaults: " + id)
		return false
	defs.merge({"wind_strength": 0.0, "wind_azimuth_deg": 20.0, "wind_elevation_deg": 10.0, "wind_freq": 4.2, "wind_gust": 0.45})
	if not solver.apply_tuning(defs):
		push_error("apply_tuning defaults failed: " + id)
		return false
	var pt_after_def := solver.get_parts_telemetry()
	for pid_k in exp_b.keys():
		var pp: Dictionary = pt_after_def.get(pid_k, {})
		if pp.is_empty():
			push_error("Missing telemetry after apply_tuning(defs): %s/%s" % [id, pid_k])
			return false
		if absf(float(pp.bend_stiffness) - float(exp_b[pid_k])) > 0.001 or absf(float(pp.damping) - 0.001) > 0.0005 or absf(float(pp.stiffness) - 1.0) > 0.001 or absf(float(pp.stretch_stiffness) - 1.0) > 0.001 or absf(float(pp.particle_friction) - 0.5) > 0.001:
			push_error("apply_tuning(defs) clobbered HKT defaults on %s/%s: %s (expected bend=%s)" % [id, pid_k, str(pp), str(exp_b[pid_k])])
			return false

	var n_cloth: int = solver.ten_parts.size()
	for clip in 3:
		var max_disp := 0.0
		var max_abs := 0.0
		var lens := Live.lengths(solver.model)
		for f in mini(60, int(lens[clip])):
			var sample := solver.step(clip, f, f == 0)
			if sample.is_empty() or sample.cloth.size() != n_cloth or sample.sim.is_empty():
				push_error("Invalid sample %s clip=%d f=%d" % [id, clip, f])
				return false
			for p in sample.sim:
				if not p.is_finite():
					push_error("Non-finite sim vertex %s clip=%d f=%d" % [id, clip, f])
					return false
				max_abs = maxf(max_abs, maxf(absf(p.x), maxf(absf(p.y), absf(p.z))))
			for k in n_cloth:
				var part: Dictionary = solver.model.parts[k]
				for v in mini(part.points.size(), part.targets.size()):
					max_disp = maxf(max_disp, part.points[v].distance_to(part.targets[v]))
		if max_disp < 0.005 or max_disp > 0.85 or max_abs > 3.0:
			push_error("Bad cloth motion %s clip=%d max_disp=%.4f max_abs=%.4f" % [id, clip, max_disp, max_abs])
			return false
		print("TEN_LIVE %s clip=%d max_disp_m=%.4f max_abs=%.3f sim=%d shapes=%d" % [id, clip, max_disp, max_abs, solver.get_sim_alpha().size(), solver.get_active_shapes().size()])

	# Spring toggles OFF/ON on first part
	var p0_id: String = str(solver.ten_parts[0].id)
	if not solver.apply_part_tuning(p0_id, {"enable_bend": false, "enable_local_range": false}):
		push_error("Disable springs failed: " + id + "/" + p0_id)
		return false
	if solver.step(0, 0, true).is_empty() or solver.step(0, 1, false).is_empty():
		push_error("Step after disable springs failed: " + id)
		return false
	var pt := solver.get_parts_telemetry()
	if bool(pt[p0_id].enable_bend) or bool(pt[p0_id].enable_local_range):
		push_error("Telemetry did not reflect disabled springs: " + id)
		return false

	# Alpha curve update on last part (skirt if present, else hair)
	var p_last_idx: int = solver.ten_parts.size() - 1
	var p_last_id: String = str(solver.ten_parts[p_last_idx].id)
	var lock_before := int(pt[p_last_id].locked_count)
	var fe_test := 0.85 if p_last_id == "skirt" else 0.55
	if str(solver.model.parts[p_last_idx].name) == "F_CS_Xmas_I4":
		fe_test = 0.88
	elif str(solver.model.parts[p_last_idx].name) == "F_CS_G3":
		fe_test = 0.85
	elif str(solver.model.parts[p_last_idx].name) == "F_CS_Z1":
		fe_test = 0.60
	elif str(solver.model.parts[p_last_idx].name) == "F_CS_L1":
		fe_test = 0.85
	elif str(solver.model.parts[p_last_idx].name) == "F_CS_I2":
		fe_test = 0.85
	var cv := {"fixed_end": fe_test, "free_start": minf(fe_test + 0.08, 0.99), "mid_x": minf(fe_test + 0.04, 0.97), "mid_y": 0.55, "free_floor": 0.15}
	if not solver.apply_part_tuning(p_last_id, {"use_alpha_curve": true, "alpha_curve": cv}):
		push_error("Alpha curve failed: " + id + "/" + p_last_id)
		return false
	var pt2 := solver.get_parts_telemetry()
	if int(pt2[p_last_id].locked_count) <= lock_before:
		push_error("Alpha curve did not increase locked_count %d -> %d on %s/%s" % [lock_before, int(pt2[p_last_id].locked_count), id, p_last_id])
		return false
	print("TEN_LIVE_CURVE %s/%s locked %d -> %d" % [id, p_last_id, lock_before, int(pt2[p_last_id].locked_count)])

	# Spring curve + allowed_stretch check on ten_02 and ten_13
	if id in ["ten_02", "ten_13"]:
		if not solver.apply_part_tuning(p_last_id, {"allowed_stretch": 0.12, "bend_curve": {"root_y": 1.0, "mid_x": 0.5, "mid_y": 0.6, "tip_y": 0.2}, "local_range_curve": {"root_y": 0.5, "mid_x": 0.5, "mid_y": 0.8, "tip_y": 1.0}}):
			push_error("Spring curve apply failed: " + id + "/" + p_last_id)
			return false
		if solver.step(0, 0, true).is_empty() or solver.step(0, 1, false).is_empty():
			push_error("Step after spring curve failed: " + id)
			return false
		var pt_cv := solver.get_parts_telemetry()
		if absf(float(pt_cv[p_last_id].allowed_stretch) - 0.12) > 0.001 or absf(float(pt_cv[p_last_id].bend_curve.tip_y) - 0.2) > 0.001:
			push_error("Spring curve telemetry mismatch on %s/%s: %s" % [id, p_last_id, str(pt_cv[p_last_id])])
			return false
		print("TEN_LIVE_SPRING_CURVE %s/%s bend_tip=%.2f allowed=%.2f" % [id, p_last_id, float(pt_cv[p_last_id].bend_curve.tip_y), float(pt_cv[p_last_id].allowed_stretch)])

	# enabled=false freeze check on last part
	if not solver.apply_part_tuning(p_last_id, {"enabled": false}):
		push_error("Disable part failed: " + id + "/" + p_last_id)
		return false
	var s_off := solver.step(0, 0, true)
	var s_off2 := solver.step(0, 1, false)
	var last_part: Dictionary = solver.model.parts[p_last_idx]
	if s_off.is_empty() or s_off2.is_empty() or last_part.points != last_part.targets:
		push_error("Disabled part did not match skin target: " + id + "/" + p_last_id)
		return false

	# Reset all restores exact HKT defaults
	if not solver.reset_part("all"):
		push_error("reset_part all failed: " + id)
		return false
	var pt3 := solver.get_parts_telemetry()
	if not bool(pt3[p0_id].enable_bend) or not bool(pt3[p0_id].enable_local_range) or not bool(pt3[p_last_id].enabled):
		push_error("reset_part all did not restore flags: " + id)
		return false
	if absf(float(pt3[p_last_id].bend_stiffness) - float(exp_b[p_last_id])) > 0.001 or absf(float(pt3[p_last_id].damping) - 0.001) > 0.0001:
		push_error("reset_part all did not restore HKT values: " + id)
		return false
	print("PASS TEN_LIVE %s" % id)
	return true
