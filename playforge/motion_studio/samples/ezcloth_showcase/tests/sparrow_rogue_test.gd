extends SceneTree

const SparrowRuntime = preload("res://scripts/sparrow_rogue.gd")

const MANIFEST_PATH := "res://local/sparrow_rogue.json"
const DEFAULT_MOTION_PATH := "D:/Github/output/FemaleCharacterStudio-2026-12-20/oda_rig_motions.json"
const TEST_CLIPS := ["oda_female_run", "oda_female_sprint", "oda_kick", "oda_female_jump", "oda_backflip"]
const GROUNDED_CLIPS := ["oda_female_run", "oda_female_sprint"]
const FRAMES_PER_CLIP := 120
const DT := 1.0 / 60.0

func _fail(msg: String) -> void:
	printerr("FAIL SPARROW_ROGUE: ", msg)
	quit(1)

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var motion_path := args[0] if not args.is_empty() else DEFAULT_MOTION_PATH

	var sp := SparrowRuntime.new()
	if not sp.load_character(MANIFEST_PATH, motion_path):
		_fail("load_character failed: " + sp.last_error)
		return

	# 1. Exact asset counts
	if sp.sim_rest.size() != 432:
		_fail("Expected 432 SimMesh verts, got %d" % sp.sim_rest.size()); return
	if sp.sim_indices.size() != 776 * 3:
		_fail("Expected 776 SimMesh tris, got %d indices" % sp.sim_indices.size()); return
	if sp.sim_fixed_count != 69 or sp.sim_moving_count != 363:
		_fail("Expected 69/363 fixed/moving, got %d/%d" % [sp.sim_fixed_count, sp.sim_moving_count]); return
	if sp.cloak_section.vertices.size() != 2388:
		_fail("Expected 2388 cloak render verts, got %d" % sp.cloak_section.vertices.size()); return
	if sp.connection_defs.size() != 18 or sp.standalone_ids.size() != 3:
		_fail("Expected 18 connections + 3 standalone spheres, got %d + %d" % [sp.connection_defs.size(), sp.standalone_ids.size()]); return
	if sp.strap_chains.size() != 3:
		_fail("Expected 3 strap chains, got %d" % sp.strap_chains.size()); return

	# 2. Rest-pose transfer accuracy
	if not sp.step_rest():
		_fail("step_rest failed: " + sp.last_error); return
	var rest_err := 0.0
	var imported_err := 0.0
	var cloak_rest: PackedVector3Array = sp.cloak_section.vertices
	for i in sp.cloak_points.size():
		rest_err = maxf(rest_err, sp.cloak_points[i].distance_to(sp.cloak_targets[i]))
		imported_err = maxf(imported_err, sp.cloak_targets[i].distance_to(cloak_rest[i]))
	if rest_err >= 0.0001:
		_fail("Rest cloak point/target mismatch: %.6f m" % rest_err); return
	if imported_err >= 0.001:
		_fail("Rest cloak target vs imported mesh mismatch: %.6f m" % imported_err); return

	# 3. Multi-clip stress test (600 simulated frames)
	var peaks := {}
	var foot_ranges := {}
	var cloak_min_ys := {}
	var total_solve_ms := 0.0
	var total_frames := 0
	var foot_l_idx: int = sp.bone_index["foot_l"]
	var foot_r_idx: int = sp.bone_index["foot_r"]

	for clip_key in TEST_CLIPS:
		var duration := float(sp.motion.clips[clip_key].duration)
		var clip_peak := 0.0
		var clip_cloak_min_y := INF
		var clip_foot_min_y := INF
		var clip_foot_max_y := -INF
		for frame in FRAMES_PER_CLIP:
			var t := fposmod(float(frame) * DT, duration)
			if not sp.step(clip_key, t, DT, frame == 0, true):
				_fail("step failed clip=%s frame=%d: %s" % [clip_key, frame, sp.last_error]); return
			total_solve_ms += sp.solve_ms
			total_frames += 1

			for i in sp.sim_points.size():
				var p := sp.sim_points[i]
				var tgt := sp.sim_targets[i]
				if not p.is_finite():
					_fail("Non-finite SimMesh vertex %d clip=%s frame=%d" % [i, clip_key, frame]); return
				var d := p.distance_to(tgt)
				if sp.sim_alpha[i] == 0.0 and d >= 0.0001:
					_fail("Pinned SimMesh vertex %d moved %.6f m clip=%s frame=%d" % [i, d, clip_key, frame]); return
				var max_tr := sp.sim_travel_cm[i] * 0.01 + 0.001
				if d > max_tr:
					_fail("SimMesh vertex %d exceeded travel %.4f > %.4f clip=%s frame=%d" % [i, d, max_tr, clip_key, frame]); return
			for i in sp.cloak_points.size():
				var cp := sp.cloak_points[i]
				if not cp.is_finite():
					_fail("Non-finite cloak vertex %d clip=%s frame=%d" % [i, clip_key, frame]); return
				clip_cloak_min_y = minf(clip_cloak_min_y, cp.y)
			if sp.max_strap_angle_deg > 75.0 or not is_finite(sp.max_strap_angle_deg):
				_fail("Strap angle out of bounds: %.2f deg clip=%s frame=%d" % [sp.max_strap_angle_deg, clip_key, frame]); return
			clip_peak = maxf(clip_peak, sp.peak_offset_m)
			var fy := minf(sp.world_pos[foot_l_idx].y, sp.world_pos[foot_r_idx].y)
			clip_foot_min_y = minf(clip_foot_min_y, fy)
			clip_foot_max_y = maxf(clip_foot_max_y, fy)

		if clip_peak <= 0.05:
			_fail("Clip %s peak offset too small: %.4f m" % [clip_key, clip_peak]); return
		if clip_key in GROUNDED_CLIPS:
			if clip_cloak_min_y <= -0.03:
				_fail("Grounded clip %s cloak sunk below floor: min_y=%.4f m" % [clip_key, clip_cloak_min_y]); return
			if clip_foot_min_y <= -0.10 or clip_foot_min_y >= 0.30:
				_fail("Grounded clip %s foot height out of range: min_y=%.4f m" % [clip_key, clip_foot_min_y]); return
		peaks[clip_key] = snappedf(clip_peak, 0.001)
		cloak_min_ys[clip_key] = snappedf(clip_cloak_min_y, 0.001)
		foot_ranges[clip_key] = [snappedf(clip_foot_min_y, 0.001), snappedf(clip_foot_max_y, 0.001)]

	# 4. Deterministic reset/rewind check
	var dur_run := float(sp.motion.clips["oda_female_run"].duration)
	for i in 40:
		if not sp.step("oda_female_run", fposmod(float(i) * DT, dur_run), DT, i == 0, true):
			_fail("Determinism run A failed at frame %d" % i); return
	var ref_sim := sp.sim_points.duplicate()
	var ref_cloak := sp.cloak_points.duplicate()
	for i in 40:
		if not sp.step("oda_female_run", fposmod(float(i) * DT, dur_run), DT, i == 0, true):
			_fail("Determinism run B failed at frame %d" % i); return
	if sp.sim_points != ref_sim or sp.cloak_points != ref_cloak:
		_fail("Deterministic rewind mismatch on oda_female_run frame 40"); return

	print("PASS SPARROW_ROGUE clips=%d frames=%d rest_err=%.6f imported_err=%.6f peak_m=%s cloak_min_y=%s foot_y=%s avg_solve_ms=%.3f" % [
		TEST_CLIPS.size(), total_frames, rest_err, imported_err, peaks, cloak_min_ys, foot_ranges, total_solve_ms / maxf(1.0, float(total_frames))
	])
	quit(0)
