extends SceneTree

const SparrowRuntime = preload("res://scripts/sparrow_rogue.gd")

const MANIFEST_PATH := "res://local/sparrow_rogue.json"
const DEFAULT_MOTION_PATH := "D:/Github/output/FemaleCharacterStudio-2026-12-20/oda_rig_motions.json"
const TEST_CLIPS := ["oda_female_run", "oda_female_sprint", "oda_kick", "oda_female_jump", "oda_backflip"]
const GROUNDED_CLIPS := ["oda_female_run", "oda_female_sprint"]
const EXPECTED_PARENTS := {
	"cloak_stem_0": "spine_03",
	"cloak_stem_1": "cloak_stem_0",
	"cloak_stem_2": "cloak_stem_1",
	"cloak_l_0": "cloak_stem_2",
	"cloak_l_1": "cloak_l_0",
	"cloak_l_2": "cloak_l_1",
	"cloak_l_3": "cloak_l_2",
	"cloak_r_0": "cloak_stem_2",
	"cloak_r_1": "cloak_r_0",
	"cloak_r_2": "cloak_r_1",
	"cloak_r_3": "cloak_r_2",
}
const DT := 1.0 / 60.0

func _fail(msg: String) -> void:
	printerr("FAIL SPARROW_COMPARE: ", msg)
	quit(1)

func _percentile(sorted: Array[float], p: float) -> float:
	if sorted.is_empty():
		return 0.0
	var idx := clampi(int(round(p * float(sorted.size() - 1))), 0, sorted.size() - 1)
	return sorted[idx]

func _stats(samples: Array[float]) -> Dictionary:
	var s := samples.duplicate()
	s.sort()
	var total := 0.0
	for v in s:
		total += v
	return {
		"mean": total / maxf(1.0, float(s.size())),
		"p50": _percentile(s, 0.50),
		"p95": _percentile(s, 0.95),
	}

func _measure_preset_peak(sp: SparrowRuntime, preset_idx: int, clip_key: String, frames: int) -> float:
	if not sp.apply_alpha_preset(preset_idx):
		return -1.0
	var dur := float(sp.motion.clips[clip_key].duration)
	var peak := 0.0
	for f in frames:
		if not sp.step(clip_key, fposmod(float(f) * DT, dur), DT, f == 0, false, SparrowRuntime.MODE_SURFACE):
			return -1.0
		peak = maxf(peak, sp.peak_offset_m)
	return peak

func _make_skeleton(sp: SparrowRuntime) -> Skeleton3D:
	var skel := Skeleton3D.new()
	for i in sp.bone_names.size():
		skel.add_bone(sp.bone_names[i])
		var par := sp.bone_parents[i]
		if par >= 0:
			skel.set_bone_parent(i, par)
			skel.set_bone_rest(i, Transform3D(Basis.IDENTITY, sp.bone_rest[i] - sp.bone_rest[par]))
		else:
			skel.set_bone_rest(i, Transform3D(Basis.IDENTITY, sp.bone_rest[i]))
	skel.reset_bone_poses()
	return skel

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var motion_path := args[0] if not args.is_empty() else DEFAULT_MOTION_PATH

	var sp := SparrowRuntime.new()
	if not sp.load_character(MANIFEST_PATH, motion_path):
		_fail("load_character failed: " + sp.last_error); return

	# 1. Y-fork bone structure & rest accuracy
	if sp.bone_names.size() != 176:
		_fail("Expected 176 bones, got %d" % sp.bone_names.size()); return
	if sp.cloak_bone_defs.size() != 11:
		_fail("Expected 11 cloak bones, got %d" % sp.cloak_bone_defs.size()); return
	for def in sp.cloak_bone_defs:
		var bname: String = def.name
		if not EXPECTED_PARENTS.has(bname):
			_fail("Unexpected cloak bone: " + bname); return
		var expected_parent := str(EXPECTED_PARENTS[bname])
		var actual_parent := sp.bone_names[def.parent]
		if actual_parent != expected_parent:
			_fail("Bone %s parent mismatch: expected %s got %s" % [bname, expected_parent, actual_parent]); return

	if not sp.step_rest():
		_fail("step_rest failed"); return
	var rest_bone_pts := sp.evaluate_bone_cloak_comparison()
	if rest_bone_pts.size() != sp.cloak_points.size():
		_fail("Rest bone cloak vertex count mismatch"); return
	if sp.bone_vs_surface_max_m >= 0.0001:
		_fail("Rest Surface vs Bone error too large: %.6f m" % sp.bone_vs_surface_max_m); return
	print("CHECK Y-FORK bones=176 cloak_bones=11 rest_surface_vs_bone_max=%.6f m" % sp.bone_vs_surface_max_m)

	# 2. Vertex Alpha gradient stiffness monotonicity & 3D brush paint lock
	var peak_soft := _measure_preset_peak(sp, 1, "oda_female_sprint", 90)
	var peak_default := _measure_preset_peak(sp, 0, "oda_female_sprint", 90)
	var peak_stiff := _measure_preset_peak(sp, 3, "oda_female_sprint", 90)
	if peak_soft < 0.0 or peak_default < 0.0 or peak_stiff < 0.0:
		_fail("Alpha preset simulation failed"); return
	print("CHECK ALPHA_STIFFNESS peak_soft=%.4fm peak_default=%.4fm peak_stiff=%.4fm" % [peak_soft, peak_default, peak_stiff])
	if not (peak_soft > peak_default and peak_default > peak_stiff):
		_fail("Stiffness monotonicity violated: soft=%.4f default=%.4f stiff=%.4f" % [peak_soft, peak_default, peak_stiff]); return

	# Brush paint lock test on lower-center SimMesh
	if not sp.reset_alpha_default() or not sp.step_rest():
		_fail("Reset alpha failed"); return
	var paint_center := Vector3(0.0, 0.50, -0.32)
	var painted := sp.paint_alpha_at_world(paint_center, 0.25, 0.0, 1.0, true)
	if painted <= 10:
		_fail("Expected >10 vertices painted, got %d" % painted); return
	var locked_ids: Array[int] = []
	for i in sp.sim_points.size():
		if sp.sim_raw_max_dist_cm[i] <= 0.0:
			continue
		var d_brush := sp.sim_points[i].distance_to(paint_center)
		if d_brush < 0.08:
			if sp.sim_alpha[i] >= sp.sim_default_alpha[i]:
				_fail("Core brush vertex %d did not soften/stiffen downward (alpha=%.4f)" % [i, sp.sim_alpha[i]]); return
		if d_brush < 0.24 and sp.sim_alpha[i] == 0.0:
			locked_ids.append(i)
	if locked_ids.is_empty():
		# Stamp a second pass so cosine core reaches 0.0 lock cleanly
		sp.paint_alpha_at_world(paint_center, 0.25, 0.0, 1.0, true)
		for i in sp.sim_points.size():
			if sp.sim_raw_max_dist_cm[i] > 0.0 and sp.sim_points[i].distance_to(paint_center) < 0.24 and sp.sim_alpha[i] == 0.0:
				locked_ids.append(i)
	if locked_ids.is_empty():
		_fail("Expected at least one brush-painted vertex locked to alpha=0.0"); return
	var dur_sp := float(sp.motion.clips["oda_female_sprint"].duration)
	for f in 45:
		if not sp.step("oda_female_sprint", fposmod(float(f) * DT, dur_sp), DT, f == 0, false, SparrowRuntime.MODE_SURFACE):
			_fail("Brush lock sim failed"); return
	for i in locked_ids:
		var drift := sp.sim_points[i].distance_to(sp.sim_targets[i])
		if drift >= 0.0001:
			_fail("Painted locked vertex %d drifted %.6f m" % [i, drift]); return
	print("CHECK BRUSH_PAINT affected=%d locked_verified=%d max_drift<0.0001m" % [painted, locked_ids.size()])

	# Restore default alpha before fidelity & perf comparison
	if not sp.reset_alpha_default():
		_fail("Failed to restore default alpha"); return

	# 3. Quality / geometric fidelity comparison (5 clips x 120 frames = 600 frames)
	print("FIDELITY_TABLE clip | surf_peak_cm | bone_peak_cm | mean_rms_cm | max_diff_cm")
	for clip_key in TEST_CLIPS:
		var dur := float(sp.motion.clips[clip_key].duration)
		var surf_peak := 0.0
		var bone_peak := 0.0
		var rms_sum := 0.0
		var max_diff := 0.0
		for f in 120:
			var t := fposmod(float(f) * DT, dur)
			if not sp.step(clip_key, t, DT, f == 0, true, SparrowRuntime.MODE_BOTH):
				_fail("MODE_BOTH failed clip=%s frame=%d" % [clip_key, f]); return
			for def in sp.cloak_bone_defs:
				if not sp.world_pos[def.boneIndex].is_finite():
					_fail("Non-finite cloak bone %s" % def.name); return
			var bone_pts := sp.evaluate_bone_cloak_comparison()
			for bp in bone_pts:
				if not bp.is_finite():
					_fail("Non-finite bone-skinned vertex clip=%s frame=%d" % [clip_key, f]); return
			surf_peak = maxf(surf_peak, sp.peak_offset_m)
			bone_peak = maxf(bone_peak, sp.bone_peak_offset_m)
			rms_sum += sp.bone_vs_surface_rms_m
			max_diff = maxf(max_diff, sp.bone_vs_surface_max_m)
		var mean_rms := rms_sum / 120.0
		if bone_peak <= 0.04:
			_fail("Bone mode peak too small on %s: %.4f m" % [clip_key, bone_peak]); return
		if clip_key in GROUNDED_CLIPS and mean_rms >= 0.08:
			_fail("Grounded clip %s mean RMS too large: %.4f m" % [clip_key, mean_rms]); return
		print("  %-18s | %12.2f | %12.2f | %11.2f | %11.2f" % [
			clip_key, surf_peak * 100.0, bone_peak * 100.0, mean_rms * 100.0, max_diff * 100.0
		])

	# 4. End-to-end CPU Performance Benchmark (60f warmup + 600 measured frames per mode)
	var bench_clip := "oda_female_run"
	var bench_dur := float(sp.motion.clips[bench_clip].duration)
	var skel := _make_skeleton(sp)
	var cloak_mesh := ArrayMesh.new()
	var indices: PackedInt32Array = sp.cloak_section.indices

	# Warmup + measure Surface (SimMesh -> 2,388v + ArrayMesh upload)
	var surf_sim: Array[float] = []
	var surf_map: Array[float] = []
	var surf_total: Array[float] = []
	for f in 660:
		var t := fposmod(float(f) * DT, bench_dur)
		var t0 := Time.get_ticks_usec()
		if not sp.step(bench_clip, t, DT, f == 0, false, SparrowRuntime.MODE_SURFACE):
			_fail("Surface bench step failed"); return
		var tu0 := Time.get_ticks_usec()
		cloak_mesh.clear_surfaces()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = sp.cloak_points
		arrays[Mesh.ARRAY_NORMAL] = sp.cloak_normals
		arrays[Mesh.ARRAY_INDEX] = indices
		cloak_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var tu1 := Time.get_ticks_usec()
		if f >= 60:
			var upload_ms := float(tu1 - tu0) * 0.001
			var map_ms := sp.surface_map_ms + upload_ms
			surf_sim.append(sp.sim_solve_ms)
			surf_map.append(map_ms)
			surf_total.append(float(tu1 - t0) * 0.001)

	# Warmup + measure Bone (SimMesh -> 11 Y-fork bones + Skeleton3D pose apply)
	var bone_sim: Array[float] = []
	var bone_map: Array[float] = []
	var bone_total: Array[float] = []
	for f in 660:
		var t := fposmod(float(f) * DT, bench_dur)
		var t0 := Time.get_ticks_usec()
		if not sp.step(bench_clip, t, DT, f == 0, false, SparrowRuntime.MODE_BONE):
			_fail("Bone bench step failed"); return
		var ta0 := Time.get_ticks_usec()
		sp.apply_to_skeleton(skel, true)
		var ta1 := Time.get_ticks_usec()
		if f >= 60:
			var apply_ms := float(ta1 - ta0) * 0.001
			var map_ms := sp.bone_map_ms + apply_ms
			bone_sim.append(sp.sim_solve_ms)
			bone_map.append(map_ms)
			bone_total.append(float(ta1 - t0) * 0.001)

	skel.free()

	var ss := _stats(surf_sim); var sm := _stats(surf_map); var st := _stats(surf_total)
	var bs := _stats(bone_sim); var bm := _stats(bone_map); var bt := _stats(bone_total)
	var map_speedup: float = float(sm.mean) / maxf(0.001, float(bm.mean))
	var total_speedup: float = float(st.mean) / maxf(0.001, float(bt.mean))

	print("PERF_SUMMARY frames=600 (60 warmup, clip=%s, CPU headless)" % bench_clip)
	print("  Surface_Sim     mean=%.3fms p50=%.3fms p95=%.3fms" % [ss.mean, ss.p50, ss.p95])
	print("  Surface_Map+Up  mean=%.3fms p50=%.3fms p95=%.3fms" % [sm.mean, sm.p50, sm.p95])
	print("  Surface_Total   mean=%.3fms p50=%.3fms p95=%.3fms" % [st.mean, st.p50, st.p95])
	print("  Bone_Sim        mean=%.3fms p50=%.3fms p95=%.3fms" % [bs.mean, bs.p50, bs.p95])
	print("  Bone_Map+Skel   mean=%.3fms p50=%.3fms p95=%.3fms" % [bm.mean, bm.p50, bm.p95])
	print("  Bone_Total      mean=%.3fms p50=%.3fms p95=%.3fms" % [bt.mean, bt.p50, bt.p95])
	print("  Speedup         map=%.2fx total=%.2fx" % [map_speedup, total_speedup])

	if bm.mean >= sm.mean:
		_fail("Expected Bone map+skel (%.3fms) < Surface map+upload (%.3fms)" % [bm.mean, sm.mean]); return
	if bt.mean >= st.mean:
		_fail("Expected Bone total (%.3fms) < Surface total (%.3fms)" % [bt.mean, st.mean]); return

	print("PASS SPARROW_COMPARE map_speedup=%.2fx total_speedup=%.2fx" % [map_speedup, total_speedup])
	quit(0)
