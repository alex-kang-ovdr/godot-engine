extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var viewer := preload("web_viewer.tscn").instantiate()
	root.add_child(viewer)
	viewer.set_physics_process(false)
	var errors := 0
	var dt := 1.0 / 60.0

	if not viewer.eve_loaded or not viewer.tachy_loaded:
		push_error("Failed to load Eve or Tachy in web_viewer.tscn")
		quit(1)
		return
	if viewer.eve.rig.get_bone_count() != 288 or viewer.tachy.rig.get_bone_count() != 213:
		push_error("Unexpected bone counts")
		errors += 1
	if viewer.motions.clips.size() != 41:
		push_error("Expected 41 clips, got " + str(viewer.motions.clips.size()))
		errors += 1

	# 1. Character modes & motion switching
	for mode in ["eve", "tachy", "both"]:
		viewer.apply_command({"type": "set_character", "value": mode})
		viewer._physics_process(dt)
		var tm: Dictionary = viewer.get_telemetry()
		if str(tm.active_char) != mode or int(tm.hair_bones) <= 0:
			push_error("Character switch failed for " + mode)
			errors += 1
	viewer.apply_command({"type": "set_character", "value": "eve"})
	for ck in ["eve/Eve_Sword_Beta_Idle", "eve/P_Eve_Sword_Normal_LightAttack1_Connect1_Rfront", "eve/Eve_Sword_CrescentSlash", "eve/Proto_Lockon_Evade_Left", "eve/Eve_Sword_DoubleParry_Loop"]:
		viewer.apply_command({"type": "set_motion", "clip_key": ck, "role": "eve"})
		viewer._physics_process(dt)
		if viewer.clip_eve != ck or viewer.motions.duration(ck) <= 0.1:
			push_error("Motion switch failed: " + ck)
			errors += 1
	print("WV_CHAR_MOTION ok=", errors == 0)

	# 2. Wind strength/direction/gust test (0.0 vs 2.0)
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_Beta_Idle", "role": "eve"})
	viewer.apply_command({"type": "set_ezcloth", "preset": "Natural", "reset_cloth": true, "target": "eve"})
	viewer.apply_command({"type": "set_wind", "strength": 0.0, "target": "eve"})
	for _i in 60:
		await physics_frame
		viewer._physics_process(dt)
	var peak_calm: float = viewer.eve.hair.peak_motion() * 1000.0

	viewer.apply_command({"type": "set_ezcloth", "reset_cloth": true, "target": "eve"})
	viewer.apply_command({"type": "set_wind", "strength": 2.0, "azimuth_deg": 65.0, "elevation_deg": 25.0, "gust": 0.6, "freq": 5.0, "target": "eve"})
	for _i in 90:
		await physics_frame
		viewer._physics_process(dt)
	var peak_wind: float = viewer.eve.hair.peak_motion() * 1000.0
	var wind_mag: float = viewer.eve.hair.last_wind_vec.length()
	var gap_mm: float = viewer.eve.hair.min_face_gap() * 1000.0
	var w_errs: int = viewer.eve.hair.audit_errors()
	var wind_ok: bool = (peak_wind - peak_calm) > 12.0 and wind_mag > 5.0 and w_errs == 0 and gap_mm >= 1.49
	print("WV_WIND calm_mm=", snappedf(peak_calm, 0.1), " wind_mm=", snappedf(peak_wind, 0.1), " mag=", snappedf(wind_mag, 0.01), " gap_mm=", snappedf(gap_mm, 0.01), " errs=", w_errs, " ok=", wind_ok)
	if not wind_ok: errors += 1

	# 3. Cheat NM impulse + Camera presets + Profiler telemetry
	viewer.apply_command({"type": "trigger_cheat", "action": "hit_front", "strength": 1.2})
	for _i in 12:
		await physics_frame
		viewer._physics_process(dt)
	var nm_ok: bool = viewer._eve_nm_age < 0.35
	var cam_ok := true
	for p in ["face", "upper", "full", "side", "back", "grip"]:
		viewer.apply_command({"type": "set_camera", "preset": p})
		viewer._update_camera(0.0)
		if not viewer._camera.position.is_finite():
			cam_ok = false
	var tm2: Dictionary = viewer.get_telemetry()
	var prof_ok: bool = is_finite(float(tm2.ezcloth_ms)) and float(tm2.ezcloth_ms) >= 0.0 and int(tm2.particles) > 0 and int(tm2.links) > 0 and int(tm2.hair_bones) == 95 and int(tm2.audit_errors) == 0
	print("WV_CHEAT_PROF nm_ok=", nm_ok, " cam_ok=", cam_ok, " prof_ok=", prof_ok, " ez_ms=", tm2.ezcloth_ms, " pts=", tm2.particles, " links=", tm2.links, " bones=", tm2.hair_bones)
	if not (nm_ok and cam_ok and prof_ok): errors += 1

	# 4. Multi-touch pinch-zoom, 2-finger pan, single-finger guard, magnify gesture, and Free Flow sway
	viewer.apply_command({"type": "set_camera", "preset": "upper"})
	var d0: float = viewer.cam_dist
	var y0: float = viewer.cam_target_y
	var yaw0: float = viewer.cam_yaw_deg
	var send_touch := func(idx: int, pressed: bool, pos: Vector2):
		var ev := InputEventScreenTouch.new()
		ev.index = idx; ev.pressed = pressed; ev.position = pos
		viewer._unhandled_input(ev)
	var send_drag := func(idx: int, pos: Vector2, rel: Vector2):
		var ev := InputEventScreenDrag.new()
		ev.index = idx; ev.position = pos; ev.relative = rel
		viewer._unhandled_input(ev)
	# Two fingers start 100px apart, spread to 220px (zoom in)
	send_touch.call(0, true, Vector2(400, 300))
	send_touch.call(1, true, Vector2(500, 300))
	send_drag.call(0, Vector2(340, 300), Vector2(-60, 0))
	send_drag.call(1, Vector2(560, 300), Vector2(60, 0))
	var d_in: float = viewer.cam_dist
	# Pinch back together to 110px and shift vertically +40px (zoom out + pan)
	send_drag.call(0, Vector2(395, 340), Vector2(55, 40))
	send_drag.call(1, Vector2(505, 340), Vector2(-55, 40))
	var d_out: float = viewer.cam_dist
	var y_pan: float = viewer.cam_target_y
	# Release one finger and drag remaining finger -> must NOT orbit while _was_pinching
	send_touch.call(1, false, Vector2(505, 340))
	send_drag.call(0, Vector2(465, 340), Vector2(70, 0))
	var yaw_guarded: float = viewer.cam_yaw_deg
	# Release last finger, then fresh 1-finger drag -> MUST orbit
	send_touch.call(0, false, Vector2(465, 340))
	send_touch.call(0, true, Vector2(465, 340))
	send_drag.call(0, Vector2(525, 340), Vector2(60, 0))
	var yaw_orbit: float = viewer.cam_yaw_deg
	send_touch.call(0, false, Vector2(525, 340))
	# Trackpad MagnifyGesture zoom in
	var d_pre_mg: float = viewer.cam_dist
	var mg := InputEventMagnifyGesture.new()
	mg.factor = 1.35
	viewer._unhandled_input(mg)
	var d_mg: float = viewer.cam_dist
	var pinch_ok: bool = (d_in < d0 - 0.5) and (d_out > d_in + 0.4) and (absf(y_pan - y0) > 0.02) and is_equal_approx(yaw_guarded, yaw0) and (absf(yaw_orbit - yaw0) > 5.0) and (d_mg < d_pre_mg - 0.25)

	viewer.apply_command({"type": "set_character", "value": "eve"})
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_CrescentSlash", "role": "eve"})
	viewer.apply_command({"type": "set_ezcloth", "preset": "Free Flow", "reset_cloth": true, "target": "eve"})
	for _i in 90:
		await physics_frame
		viewer._physics_process(dt)
	var ff_peak_mm: float = viewer.eve.hair.peak_motion() * 1000.0
	var ff_gap_mm: float = viewer.eve.hair.min_face_gap() * 1000.0
	var ff_errs: int = viewer.eve.hair.audit_errors()
	var ff_ok: bool = ff_peak_mm > 120.0 and ff_errs == 0 and ff_gap_mm >= 1.49
	print("WV_PINCH_FREEFLOW d0=", snappedf(d0, 0.01), " d_in=", snappedf(d_in, 0.01), " d_out=", snappedf(d_out, 0.01), " y_delta=", snappedf(y_pan - y0, 0.001), " d_mg=", snappedf(d_mg, 0.01), " pinch_ok=", pinch_ok, " ff_peak_mm=", snappedf(ff_peak_mm, 0.1), " ff_gap_mm=", snappedf(ff_gap_mm, 0.01), " ff_errs=", ff_errs, " ff_ok=", ff_ok)
	if not (pinch_ok and ff_ok): errors += 1

	# 5. Translucent eyelash shader + real opaque ON/OFF material swap check
	var lash_cnt_ok: bool = viewer.eve.eyelash_materials.size() >= 1 and viewer.tachy.eyelash_materials.size() >= 1
	var eve_lash_slot: Dictionary = {}
	for slot in viewer.eve.translucent_slots:
		if str(slot.kind) == "eyelash":
			eve_lash_slot = slot
			break
	viewer.apply_command({"type": "set_hair_mat", "target": "both", "opaque_compare": true})
	var off_mat: Material = (eve_lash_slot.mesh.mesh.surface_get_material(int(eve_lash_slot.surface))) if not eve_lash_slot.is_empty() else null
	var off_ok: bool = viewer.opaque_compare and (off_mat is BaseMaterial3D)
	viewer.apply_command({"type": "set_hair_mat", "target": "both", "opaque_compare": false, "lash_opacity": 0.55})
	var on_mat: Material = (eve_lash_slot.mesh.mesh.surface_get_material(int(eve_lash_slot.surface))) if not eve_lash_slot.is_empty() else null
	var on_ok: bool = (not viewer.opaque_compare) and (on_mat is ShaderMaterial) and is_equal_approx(float(viewer.eve.hair_mat_params.lash_opacity), 0.55)
	viewer.apply_command({"type": "set_hair_mat", "target": "both", "lash_opacity": 0.78})
	var lash_ok: bool = lash_cnt_ok and off_ok and on_ok
	print("WV_EYELASH_TOGGLE eve_lash=", viewer.eve.eyelash_materials.size(), " tachy_lash=", viewer.tachy.eyelash_materials.size(), " off_ok=", off_ok, " on_ok=", on_ok, " ok=", lash_ok)
	if not lash_ok: errors += 1

	# 6. Uniform 2-col quad cards, isolated Front Bangs (skyward updraft lift) vs locked Side Hair, ponytail arm capsules
	var eve_q: Dictionary = viewer.eve.hair.quad_quality_stats()
	var tachy_q: Dictionary = viewer.tachy.hair.quad_quality_stats()
	var quad_ok: bool = (int(eve_q.min_cols) == 2) and (int(eve_q.two_col_cards) == 18) and (int(eve_q.quad_count) == 98) and (float(eve_q.max_dy_err) < 0.05) and (absf(float(eve_q.avg_corner_deg) - 90.0) < 6.0) \
		and (int(tachy_q.min_cols) == 2) and (int(tachy_q.two_col_cards) == 10) and (int(tachy_q.quad_count) == 40) and (float(tachy_q.max_dy_err) < 0.05) and (absf(float(tachy_q.avg_corner_deg) - 90.0) < 6.0)
	print("WV_QUAD_CARDS eve=", eve_q, " tachy=", tachy_q, " ok=", quad_ok)
	if not quad_ok: errors += 1

	viewer.apply_command({"type": "set_character", "value": "eve"})
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_Beta_Idle", "role": "eve"})
	viewer.apply_command({"type": "set_ezcloth", "preset": "Free Flow", "reset_cloth": true, "target": "eve"})
	viewer.apply_command({"type": "set_wind", "strength": 3.0, "azimuth_deg": -165.0, "elevation_deg": 12.0, "gust": 0.45, "freq": 4.2, "target": "eve"})
	var min_arm_clr := 99.0
	var max_bend := 0.0
	var max_side := 0.0
	var max_tail_root_mm := 0.0
	var min_tail_sep_mm := 9999.0
	var max_tail_indep_mm := 0.0
	var peak_r1_mm := 0.0
	var peak_tip_mm := 0.0
	var peak_lift_y_mm := -999.0
	var w3_errs := 0
	for _i in 90:
		await physics_frame
		viewer._physics_process(dt)
		min_arm_clr = minf(min_arm_clr, viewer.eve.hair.min_ponytail_arm_clearance())
		max_bend = maxf(max_bend, viewer.eve.hair.max_bang_joint_bend_deg())
		max_side = maxf(max_side, viewer.eve.hair.max_side_root_disp_mm())
		max_tail_root_mm = maxf(max_tail_root_mm, viewer.eve.hair.ponytail_root_drift_mm())
		min_tail_sep_mm = minf(min_tail_sep_mm, viewer.eve.hair.ponytail_min_chain_sep_mm())
		max_tail_indep_mm = maxf(max_tail_indep_mm, viewer.eve.hair.ponytail_chain_independence_mm())
		peak_lift_y_mm = maxf(peak_lift_y_mm, viewer.eve.hair.max_bang_lift_y_mm())
		var bp1: Dictionary = viewer.eve.hair.bang_motion_profile_mm()
		peak_r1_mm = maxf(peak_r1_mm, float(bp1.row1_mm))
		peak_tip_mm = maxf(peak_tip_mm, float(bp1.tip_mm))
		w3_errs += viewer.eve.hair.audit_errors()
	viewer.apply_command({"type": "set_wind", "strength": 2.85, "azimuth_deg": -60.0, "elevation_deg": 36.0, "gust": 1.05, "freq": 4.2, "target": "eve"})
	for _i in 90:
		await physics_frame
		viewer._physics_process(dt)
		min_arm_clr = minf(min_arm_clr, viewer.eve.hair.min_ponytail_arm_clearance())
		max_bend = maxf(max_bend, viewer.eve.hair.max_bang_joint_bend_deg())
		max_side = maxf(max_side, viewer.eve.hair.max_side_root_disp_mm())
		max_tail_root_mm = maxf(max_tail_root_mm, viewer.eve.hair.ponytail_root_drift_mm())
		min_tail_sep_mm = minf(min_tail_sep_mm, viewer.eve.hair.ponytail_min_chain_sep_mm())
		max_tail_indep_mm = maxf(max_tail_indep_mm, viewer.eve.hair.ponytail_chain_independence_mm())
		peak_lift_y_mm = maxf(peak_lift_y_mm, viewer.eve.hair.max_bang_lift_y_mm())
		var bpu: Dictionary = viewer.eve.hair.bang_motion_profile_mm()
		peak_r1_mm = maxf(peak_r1_mm, float(bpu.row1_mm))
		peak_tip_mm = maxf(peak_tip_mm, float(bpu.tip_mm))
		w3_errs += viewer.eve.hair.audit_errors()
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_CrescentSlash", "role": "eve"})
	for _i in 90:
		await physics_frame
		viewer._physics_process(dt)
		min_arm_clr = minf(min_arm_clr, viewer.eve.hair.min_ponytail_arm_clearance())
		max_bend = maxf(max_bend, viewer.eve.hair.max_bang_joint_bend_deg())
		max_side = maxf(max_side, viewer.eve.hair.max_side_root_disp_mm())
		max_tail_root_mm = maxf(max_tail_root_mm, viewer.eve.hair.ponytail_root_drift_mm())
		min_tail_sep_mm = minf(min_tail_sep_mm, viewer.eve.hair.ponytail_min_chain_sep_mm())
		max_tail_indep_mm = maxf(max_tail_indep_mm, viewer.eve.hair.ponytail_chain_independence_mm())
		peak_lift_y_mm = maxf(peak_lift_y_mm, viewer.eve.hair.max_bang_lift_y_mm())
		var bp2: Dictionary = viewer.eve.hair.bang_motion_profile_mm()
		peak_r1_mm = maxf(peak_r1_mm, float(bp2.row1_mm))
		peak_tip_mm = maxf(peak_tip_mm, float(bp2.tip_mm))
		w3_errs += viewer.eve.hair.audit_errors()
	var tail_c: int = viewer.eve.hair.ponytail_chain_count()
	var arm_c: int = viewer.eve.hair.arm_collider_count()
	var inter_links: int = viewer.eve.hair.inter_chain_link_count()
	var bs_gap: float = viewer.eve.hair.min_face_gap() * 1000.0
	var va: Dictionary = viewer.eve.hair.bang_vtx_alpha_stats()
	var va_ok: bool = bool(va.sampled) and float(va.root_avg) >= 0.85 and float(va.tip_avg) <= 0.35 and (peak_tip_mm > peak_r1_mm * 1.6) and (peak_lift_y_mm >= 22.0)
	var tail_indep_ok: bool = (max_tail_root_mm < 0.05) and (inter_links == 0) and (min_tail_sep_mm >= 10.0) and (max_tail_indep_mm >= 20.0) and (max_tail_indep_mm <= 420.0)
	var bsat_ok: bool = (tail_c == 10) and (arm_c == 4) and (min_arm_clr >= -0.002) and (max_side < 0.05) and (w3_errs == 0) and (bs_gap >= 1.49) and va_ok and tail_indep_ok
	print("WV_BANG_SIDE_ARM_TAIL tail_chains=", tail_c, " arm_caps=", arm_c, " min_arm_mm=", snappedf(min_arm_clr * 1000.0, 0.1), " root_drift_mm=", snappedf(max_tail_root_mm, 0.001), " inter_links=", inter_links, " min_tail_sep_mm=", snappedf(min_tail_sep_mm, 0.1), " tail_indep_mm=", snappedf(max_tail_indep_mm, 0.1), " max_side_mm=", snappedf(max_side, 0.001), " max_bang_deg=", snappedf(max_bend, 0.01), " lift_y_mm=", snappedf(peak_lift_y_mm, 0.2), " gap_mm=", snappedf(bs_gap, 0.01), " vtx_alpha=", va.root_avg, "->", va.tip_avg, " sampled=", va.sampled, " r1_mm=", snappedf(peak_r1_mm, 0.2), " tip_mm=", snappedf(peak_tip_mm, 0.2), " errs=", w3_errs, " ok=", bsat_ok)
	if not bsat_ok: errors += 1

	# 7. Character turntable yaw scrub & position-only ballistic jump (no motion switch)
	viewer.apply_command({"type": "set_character", "value": "eve"})
	viewer.apply_command({"type": "set_turntable", "yaw": 135.0})
	var tt_errs := 0
	for _i in 35:
		await physics_frame
		viewer._physics_process(dt)
		tt_errs += viewer.eve.hair.audit_errors()
	var tm_yaw: Dictionary = viewer.get_telemetry()
	var yaw_135_ok: bool = absf(rad_to_deg(viewer.eve.rotation.y) - 135.0) < 1.0 and absf(float(tm_yaw.char_yaw_deg) - 135.0) < 1.0 and tt_errs == 0
	viewer.apply_command({"type": "set_turntable", "yaw": 0.0})
	for _i in 35:
		await physics_frame
		viewer._physics_process(dt)
		tt_errs += viewer.eve.hair.audit_errors()
	var yaw_ok: bool = yaw_135_ok and absf(rad_to_deg(viewer.eve.rotation.y)) < 1.0 and tt_errs == 0

	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_Beta_Idle", "role": "eve"})
	viewer.apply_command({"type": "set_wind", "strength": 0.0, "target": "eve"})
	viewer.apply_command({"type": "set_ezcloth", "preset": "Free Flow", "reset_cloth": true, "target": "eve"})
	viewer.apply_command({"type": "set_playback", "playing": false})
	for _i in 20:
		await physics_frame
		viewer._physics_process(dt)
	var clip_before: String = viewer.clip_eve
	var time_before: float = viewer.clip_time_eve
	viewer.apply_command({"type": "trigger_jump"})
	var peak_jump_y := 0.0
	var peak_lift_jump := -999.0
	var peak_mot_jump := 0.0
	var jump_errs := 0
	for _i in 50:
		await physics_frame
		viewer._physics_process(dt)
		peak_jump_y = maxf(peak_jump_y, viewer.jump_y)
		peak_lift_jump = maxf(peak_lift_jump, viewer.eve.hair.max_bang_lift_y_mm())
		peak_mot_jump = maxf(peak_mot_jump, viewer.eve.hair.peak_motion() * 1000.0)
		jump_errs += viewer.eve.hair.audit_errors()
	var jump_gap_mm: float = viewer.eve.hair.min_face_gap() * 1000.0
	var clip_unchanged: bool = (viewer.clip_eve == clip_before) and is_equal_approx(viewer.clip_time_eve, time_before) and (not viewer.playing)
	var jump_ok: bool = (peak_jump_y > 0.45) and is_zero_approx(viewer.jump_y) and (not viewer.jump_active) and clip_unchanged and (peak_mot_jump > 15.0) and (jump_gap_mm >= 1.49) and (jump_errs == 0)
	viewer.apply_command({"type": "set_playback", "playing": true})
	var tt_jump_ok: bool = yaw_ok and jump_ok
	print("WV_TURNTABLE_JUMP yaw_ok=", yaw_ok, " jump_peak_m=", snappedf(peak_jump_y, 0.001), " jump_lift_mm=", snappedf(peak_lift_jump, 0.2), " jump_mot_mm=", snappedf(peak_mot_jump, 0.2), " gap_mm=", snappedf(jump_gap_mm, 0.01), " clip_unchanged=", clip_unchanged, " errs=", tt_errs + jump_errs, " ok=", tt_jump_ok)
	if not tt_jump_ok: errors += 1

	# 8. Tuning state Save/Load/Reset command roundtrip
	viewer.apply_command({
		"type": "apply_tuning_state",
		"target": "both",
		"opaque_compare": true,
		"char_yaw_deg": 75.0,
		"ez_params": {"stiffness": 0.42, "bang_lift": 1.85},
		"hair_params": {"bangs_opacity": 0.62},
		"wind": {"strength": 1.9, "azimuth_deg": -90.0, "elevation_deg": 24.0, "gust": 0.7, "freq": 5.5, "show_gizmo": false},
	})
	for _i in 5:
		await physics_frame
		viewer._physics_process(dt)
	var apply_ok: bool = is_equal_approx(float(viewer.eve.hair.params.bang_lift), 1.85) \
		and is_equal_approx(float(viewer.tachy.hair.params.stiffness), 0.42) \
		and is_equal_approx(float(viewer.eve.hair_mat_params.bangs_opacity), 0.62) \
		and viewer.opaque_compare \
		and absf(viewer.char_yaw_deg - 75.0) < 0.5 \
		and is_equal_approx(float(viewer.eve.hair.params.wind_strength), 1.9)
	viewer.apply_command({"type": "reset_tuning"})
	for _i in 5:
		await physics_frame
		viewer._physics_process(dt)
	var reset_errs: int = viewer.eve.hair.audit_errors() + viewer.tachy.hair.audit_errors()
	var reset_ok: bool = is_equal_approx(float(viewer.eve.hair.params.stiffness), 0.52) \
		and is_equal_approx(float(viewer.eve.hair.params.bang_lift), 1.25) \
		and is_equal_approx(float(viewer.eve.hair_mat_params.bangs_opacity), 1.0) \
		and is_equal_approx(float(viewer.eve.hair_mat_params.wisp_opacity), 1.0) \
		and is_equal_approx(float(viewer.eve.hair_mat_params.wisp_softness), 1.0) \
		and is_equal_approx(float(viewer.eve.hair_mat_params.tip_softness), 0.0) \
		and (not viewer.opaque_compare) \
		and is_equal_approx(float(viewer.eve.hair.params.wind_strength), 0.28) \
		and absf(viewer.char_yaw_deg) < 0.5 \
		and reset_errs == 0
	var tuning_ok: bool = apply_ok and reset_ok
	print("WV_TUNING_SAVE_LOAD_RESET apply_ok=", apply_ok, " reset_ok=", reset_ok, " errs=", reset_errs, " ok=", tuning_ok)
	if not tuning_ok: errors += 1

	# 9. Per-part cloth tuning isolation, Alpha Fixed<->Free Curve live weights, and CPU perf target
	viewer.apply_command({"type": "set_character", "value": "eve"})
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_Beta_Idle", "role": "eve"})
	viewer.apply_command({"type": "set_wind", "strength": 2.4, "azimuth_deg": 45.0, "elevation_deg": 10.0, "gust": 0.45, "freq": 4.2, "target": "eve"})
	viewer.apply_command({"type": "select_cloth_part", "part": "ponytail", "target": "eve"})
	viewer.apply_command({"type": "set_ezcloth_part", "part": "ponytail", "target": "eve", "stiffness": 0.36, "wind_scale": 1.65})
	var tail_pp: Dictionary = viewer.eve.hair.part_params[2]
	var bang_pp: Dictionary = viewer.eve.hair.part_params[0]
	var iso_ok: bool = is_equal_approx(float(tail_pp.stiffness), 0.36) and is_equal_approx(float(tail_pp.wind_scale), 1.65) \
		and is_equal_approx(float(bang_pp.stiffness), 0.52) and is_equal_approx(float(bang_pp.wind_scale), 1.0)

	viewer.apply_command({"type": "set_ezcloth_part", "part": "ponytail", "target": "eve", "alpha_curve": {"fixed_end": 0.50, "free_start": 0.85, "mid_x": 0.68, "mid_y": 0.45, "free_floor": 0.05}})
	var p9_errs := 0
	for _i in 60:
		await physics_frame
		viewer._physics_process(dt)
		p9_errs += viewer.eve.hair.audit_errors()
	var locked_disp := 0.0
	var locked_im := 0.0
	var tip_disp := 0.0
	var h_ev = viewer.eve.hair
	for i in h_ev.p_pos.size():
		if h_ev.p_zone[i] != 2:
			continue
		var disp_mm: float = h_ev.p_pos[i].distance_to(h_ev.p_rest[i]) * 1000.0
		if h_ev.p_row[i] <= 3:
			locked_im = maxf(locked_im, h_ev.p_inv_mass[i])
			locked_disp = maxf(locked_disp, disp_mm)
		else:
			tip_disp = maxf(tip_disp, disp_mm)
	var curve_tail_ok: bool = (locked_im == 0.0) and (locked_disp < 0.05) and (tip_disp > 30.0) and (h_ev.ponytail_root_drift_mm() < 0.05) and (p9_errs == 0)

	# Side hair unlock & reset restores temple lock
	viewer.apply_command({"type": "set_ezcloth_part", "part": "side_hair", "target": "eve", "alpha_curve": {"fixed_end": 0.25, "free_start": 0.85, "mid_x": 0.55, "mid_y": 0.50, "free_floor": 0.12}})
	var side_unlocked := false
	for i in h_ev.p_pos.size():
		if h_ev.p_zone[i] == 1 and (h_ev.p_row[i] == 1 or h_ev.p_row[i] == 2) and h_ev.p_inv_mass[i] > 0.0:
			side_unlocked = true
	viewer.apply_command({"type": "set_ezcloth_part", "part": "side_hair", "target": "eve", "reset_part": true})
	for _i in 15:
		await physics_frame
		viewer._physics_process(dt)
	var side_reset_ok: bool = side_unlocked and (h_ev.max_side_root_disp_mm() < 0.05)

	# Local Range signed Normal Distance bounds (Max outward & Min inward) + reset restoration
	viewer.apply_command({"type": "set_wind", "strength": 2.8, "azimuth_deg": -60.0, "elevation_deg": 35.0, "gust": 0.5, "freq": 4.2, "target": "eve"})
	viewer.apply_command({"type": "set_ezcloth_part", "part": "front_bang", "target": "eve", "use_min_normal_dist": false, "use_max_normal_dist": true, "max_normal_dist": 0.02, "normal_stiffness": 1.0})
	var nd_errs := 0
	for _i in 30:
		await physics_frame
		viewer._physics_process(dt)
		nd_errs += viewer.eve.hair.audit_errors()
	var max_proj_n := -99.0
	for i in h_ev.p_pos.size():
		if h_ev.p_zone[i] == 0 and h_ev.p_inv_mass[i] > 0.0:
			max_proj_n = maxf(max_proj_n, (h_ev.p_pos[i] - h_ev.p_rest[i]).dot(h_ev.p_norm[i]))
	viewer.apply_command({"type": "set_ezcloth_part", "part": "front_bang", "target": "eve", "use_min_normal_dist": true, "min_normal_dist": 0.0, "use_max_normal_dist": false, "normal_stiffness": 1.0})
	for _i in 20:
		await physics_frame
		viewer._physics_process(dt)
		nd_errs += viewer.eve.hair.audit_errors()
	var min_proj_n := 99.0
	for i in h_ev.p_pos.size():
		if h_ev.p_zone[i] == 0 and h_ev.p_inv_mass[i] > 0.0:
			min_proj_n = minf(min_proj_n, (h_ev.p_pos[i] - h_ev.p_rest[i]).dot(h_ev.p_norm[i]))

	viewer.apply_command({"type": "reset_tuning"})
	var nd_reset_ok: bool = (not bool(viewer.eve.hair.part_params[0].use_max_normal_dist)) and bool(viewer.eve.hair.part_params[1].use_min_normal_dist)
	var nd_ok: bool = (max_proj_n <= 0.024) and (min_proj_n >= -0.002) and nd_reset_ok and (nd_errs == 0)
	var ez_sum := 0.0
	var perf_ticks := 20
	for _i in perf_ticks:
		await physics_frame
		viewer._physics_process(dt)
		ez_sum += viewer._ez_ms
	var avg_ez_ms := ez_sum / float(perf_ticks)
	var p9_reset_errs: int = viewer.eve.hair.audit_errors() + viewer.tachy.hair.audit_errors()
	var part_perf_ok: bool = iso_ok and curve_tail_ok and side_reset_ok and nd_ok and (avg_ez_ms < 5.0) and (p9_reset_errs == 0)
	print("WV_PART_ALPHA_PERF iso_ok=", iso_ok, " locked_im=", locked_im, " locked_mm=", snappedf(locked_disp, 0.01), " tip_mm=", snappedf(tip_disp, 0.1), " curve_tail_ok=", curve_tail_ok, " side_unlocked=", side_unlocked, " side_reset_ok=", side_reset_ok, " nd_max_mm=", snappedf(max_proj_n * 1000.0, 0.1), " nd_min_mm=", snappedf(min_proj_n * 1000.0, 0.1), " nd_ok=", nd_ok, " avg_ez_ms=", snappedf(avg_ez_ms, 0.01), " errs=", p9_errs + nd_errs + p9_reset_errs, " ok=", part_perf_ok)
	if not part_perf_ok: errors += 1

	print("WEB_VIEWER_VERIFY errors=", errors)
	quit(1 if errors else 0)
