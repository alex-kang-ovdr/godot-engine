extends SceneTree

func _tail_tips(hair) -> Array[Vector3]:
	var tips: Array[Vector3] = []
	for sid in hair._tail_strand_ids:
		var strand: Dictionary = hair.strands[sid]
		var left_ids = strand.left_ids
		var right_ids = strand.right_ids
		tips.append(0.5 * (hair.p_pos[int(left_ids[-1])] + hair.p_pos[int(right_ids[-1])]))
	return tips

func _tail_motion_rms_mm(start: Array[Vector3], finish: Array[Vector3]) -> float:
	if start.size() != finish.size() or start.is_empty():
		return INF
	var sum_sq := 0.0
	for i in start.size():
		sum_sq += start[i].distance_squared_to(finish[i])
	return sqrt(sum_sq / start.size()) * 1000.0

func _tail_wind_delta_rms_mm(calm_start: Array[Vector3], calm_end: Array[Vector3],
		wind_start: Array[Vector3], wind_end: Array[Vector3]) -> float:
	if calm_start.size() != calm_end.size() or calm_start.size() != wind_start.size() or calm_start.size() != wind_end.size() or calm_start.is_empty():
		return INF
	var sum_sq := 0.0
	for i in calm_start.size():
		var calm_delta := calm_end[i] - calm_start[i]
		var wind_delta := wind_end[i] - wind_start[i]
		sum_sq += calm_delta.distance_squared_to(wind_delta)
	return sqrt(sum_sq / calm_start.size()) * 1000.0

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
	if viewer.eve.rig.get_bone_count() != 415 or viewer.tachy.rig.get_bone_count() != 213:
		push_error("Unexpected bone counts: eve=" + str(viewer.eve.rig.get_bone_count()) + " tachy=" + str(viewer.tachy.rig.get_bone_count()))
		errors += 1
	if viewer.motions.clips.size() != 41:
		push_error("Expected 41 clips, got " + str(viewer.motions.clips.size()))
		errors += 1
	var ponytail_default: Dictionary = viewer.eve.hair.part_params.get(2, {})
	var ponytail_restore_peak := 0.0
	for i in viewer.eve.hair.p_zone.size():
		if viewer.eve.hair.p_zone[i] == 2:
			ponytail_restore_peak = maxf(ponytail_restore_peak, viewer.eve.hair.p_alpha_restore[i])
	var ponytail_default_ok := is_equal_approx(float(ponytail_default.get("local_range_stiffness", INF)), 0.0) and is_zero_approx(ponytail_restore_peak)
	if not ponytail_default_ok:
		push_error("Ponytail should default to no local-range or alpha-restore spring")
		errors += 1
	print("WV_PONYTAIL_DEFAULT local_range=", ponytail_default.get("local_range_stiffness", -1.0), " alpha_restore_peak=", ponytail_restore_peak, " ok=", ponytail_default_ok)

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

	# Forward travel is absent from the in-place transform. Verify motion
	# reaches the actual rig with ambient wind disabled.
	viewer.apply_command({"type":"set_motion", "clip_key":"eve/Eve_Sword_CrescentSlash", "role":"eve"})
	viewer.apply_command({"type":"set_wind", "strength":0.0})
	viewer.apply_command({"type":"set_ezcloth", "reset_cloth":true, "bone_mapping":true})
	var root_peak := 0.0
	var bone_peak := 0.0
	var rig: Skeleton3D = viewer.eve.rig
	var head: int = viewer.eve.bones.Head
	var head_rest_inv := rig.get_bone_global_rest(head).affine_inverse()
	for frame in 90:
		viewer._physics_process(dt)
		root_peak = maxf(root_peak, viewer._eve_velocity.length())
		var head_inv := rig.get_bone_global_pose(head).affine_inverse()
		for index in viewer.eve.hair._bone_idx:
			if rig.get_bone_name(index).begins_with("EzWing_") or rig.get_bone_name(index).begins_with("EzTie_") or rig.get_bone_name(index).begins_with("EzFlap_"):
				continue
			var current := head_inv * rig.get_bone_global_pose(index)
			var rest := head_rest_inv * rig.get_bone_global_rest(index)
			bone_peak = maxf(bone_peak, current.origin.distance_to(rest.origin))
	if root_peak < 4.0 or bone_peak < 0.05 or not viewer.eve.hair.last_wind_vec.is_zero_approx():
		push_error("CrescentSlash zero-wind motion did not reach the hair rig")
		errors += 1
	print("WV_CRESCENT root_mps=", root_peak, " bone_mm=", bone_peak * 1000.0)

	# 2. Same-start, same-duration wind test: compare actual ponytail endpoint displacement.
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_Beta_Idle", "role": "eve"})
	viewer.apply_command({"type": "set_ezcloth", "preset": "Natural", "reset_cloth": true, "target": "eve"})
	viewer.apply_command({"type": "set_wind", "strength": 0.0, "target": "eve"})
	viewer.eve.hair._clock = 0.0
	var calm_start: Array[Vector3] = _tail_tips(viewer.eve.hair)
	for _i in 90:
		await physics_frame
		viewer._physics_process(dt)
	var peak_calm: float = viewer.eve.hair.peak_motion() * 1000.0
	var calm_end: Array[Vector3] = _tail_tips(viewer.eve.hair)
	var calm_tip_mm := _tail_motion_rms_mm(calm_start, calm_end)

	viewer.apply_command({"type": "set_ezcloth", "reset_cloth": true, "target": "eve"})
	viewer.apply_command({"type": "set_wind", "strength": 2.0, "azimuth_deg": 65.0, "elevation_deg": 25.0, "gust": 0.6, "freq": 5.0, "target": "eve"})
	viewer.eve.hair._clock = 0.0
	var wind_start: Array[Vector3] = _tail_tips(viewer.eve.hair)
	for _i in 90:
		await physics_frame
		viewer._physics_process(dt)
	var peak_wind: float = viewer.eve.hair.peak_motion() * 1000.0
	var wind_end: Array[Vector3] = _tail_tips(viewer.eve.hair)
	var wind_tip_mm := _tail_motion_rms_mm(wind_start, wind_end)
	var tip_wind_delta_mm := _tail_wind_delta_rms_mm(calm_start, calm_end, wind_start, wind_end)
	var same_start_mm := _tail_motion_rms_mm(calm_start, wind_start)
	var wind_mag: float = viewer.eve.hair.last_wind_vec.length()
	var gap_mm: float = viewer.eve.hair.min_face_gap() * 1000.0
	var w_errs: int = viewer.eve.hair.audit_errors()
	var wind_ok: bool = (tip_wind_delta_mm > 5.0) and (same_start_mm < 0.01) and wind_mag > 5.0 and w_errs == 0 and gap_mm >= 1.49
	print("WV_WIND calm_peak_mm=", snappedf(peak_calm, 0.1), " wind_peak_mm=", snappedf(peak_wind, 0.1), " calm_tip_mm=", snappedf(calm_tip_mm, 0.1), " wind_tip_mm=", snappedf(wind_tip_mm, 0.1), " tip_delta_mm=", snappedf(tip_wind_delta_mm, 0.1), " same_start_mm=", snappedf(same_start_mm, 0.001), " mag=", snappedf(wind_mag, 0.01), " gap_mm=", snappedf(gap_mm, 0.01), " errs=", w_errs, " ok=", wind_ok)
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
	var prof_ok: bool = is_finite(float(tm2.ezcloth_ms)) and float(tm2.ezcloth_ms) >= 0.0 and int(tm2.particles) > 0 and int(tm2.links) > 0 and int(tm2.hair_bones) == 198 and int(tm2.audit_errors) == 0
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
	var quad_ok: bool = (int(eve_q.min_cols) == 2) and (int(eve_q.two_col_cards) == 38) and (int(eve_q.quad_count) == 197) and (float(eve_q.max_dy_err) < 0.05) and (absf(float(eve_q.avg_corner_deg) - 90.0) < 6.0) \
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
	var bang_c: int = viewer.eve.hair.bang_chain_count()
	var bang_lc: Dictionary = viewer.eve.hair.bang_layer_counts()
	var side_c: int = viewer.eve.hair.side_chain_count()
	var bang_sep_mm: float = viewer.eve.hair.bang_parting_sep_mm()
	var arm_c: int = viewer.eve.hair.arm_collider_count()
	var inter_links: int = viewer.eve.hair.inter_chain_link_count()
	var bs_gap: float = viewer.eve.hair.min_face_gap() * 1000.0
	var va: Dictionary = viewer.eve.hair.bang_vtx_alpha_stats()
	var va_ok: bool = bool(va.sampled) and float(va.root_avg) >= 0.85 and float(va.tip_avg) <= 0.35 and (peak_tip_mm > peak_r1_mm * 1.6) and (peak_lift_y_mm >= 22.0)
	var tail_indep_ok: bool = (max_tail_root_mm < 0.05) and (inter_links == 0) and (min_tail_sep_mm >= 8.5) and (max_tail_indep_mm >= 20.0) and (max_tail_indep_mm <= 420.0)
	var bang_split_ok: bool = (bang_c == 16) and (int(bang_lc.get("in", 0)) == 8) and (int(bang_lc.get("out", 0)) == 8) and (side_c == 2) and (bang_sep_mm > 2.0)
	var bsat_ok: bool = (tail_c == 15) and bang_split_ok and (arm_c == 4) and (min_arm_clr >= -0.002) and (max_side < 0.05) and (w3_errs == 0) and (bs_gap >= 1.49) and va_ok and tail_indep_ok
	print("WV_BANG_SIDE_ARM_TAIL tail_chains=", tail_c, " bang_chains=", bang_c, " bang_layers=", bang_lc, " side_chains=", side_c, " bang_sep_mm=", snappedf(bang_sep_mm, 0.1), " arm_caps=", arm_c, " min_arm_mm=", snappedf(min_arm_clr * 1000.0, 0.1), " root_drift_mm=", snappedf(max_tail_root_mm, 0.001), " inter_links=", inter_links, " min_tail_sep_mm=", snappedf(min_tail_sep_mm, 0.1), " tail_indep_mm=", snappedf(max_tail_indep_mm, 0.1), " max_side_mm=", snappedf(max_side, 0.001), " max_bang_deg=", snappedf(max_bend, 0.01), " lift_y_mm=", snappedf(peak_lift_y_mm, 0.2), " gap_mm=", snappedf(bs_gap, 0.01), " vtx_alpha=", va.root_avg, "->", va.tip_avg, " sampled=", va.sampled, " r1_mm=", snappedf(peak_r1_mm, 0.2), " tip_mm=", snappedf(peak_tip_mm, 0.2), " errs=", w3_errs, " ok=", bsat_ok)
	if not bsat_ok: errors += 1

	# 7. Character turntable yaw scrub, direct floor drag & position-only ballistic jump (no motion switch)
	viewer.apply_command({"type": "set_character", "value": "eve"})
	var tt_node_ok: bool = viewer.turntable != null and viewer.turntable.visible and is_zero_approx(viewer.turntable.position.y) and is_equal_approx(viewer.eve.position.y, viewer.Turntable.TOP_Y)
	viewer.set_camera_preset("full")
	viewer._apply_camera_immediate()
	var cam_before_ptr: float = viewer.cam_yaw_deg
	var vp_sz: Vector2 = viewer.get_viewport().get_visible_rect().size
	var disc_sp: Vector2 = viewer._camera.unproject_position(Vector3(0.0, viewer.Turntable.TOP_Y, 0.30))
	var p0 := disc_sp / vp_sz
	var p1 := (disc_sp + Vector2(60.0, 0.0)) / vp_sz
	viewer.apply_command({"type": "pointer", "phase": "start", "x": p0.x, "y": p0.y})
	viewer.apply_command({"type": "pointer", "phase": "move", "x": p1.x, "y": p1.y, "dx": 60.0, "dy": 0.0})
	viewer.apply_command({"type": "pointer", "phase": "end", "x": p1.x, "y": p1.y})
	var ptr_drag_ok: bool = absf(viewer.char_yaw_deg) > 10.0 and absf(viewer.cam_yaw_deg - cam_before_ptr) < 0.01 and absf(rad_to_deg(viewer.turntable.rotation.y) - viewer.char_yaw_deg) < 0.1
	viewer.apply_command({"type": "set_turntable", "yaw": 0.0, "immediate": true})

	viewer.apply_command({"type": "set_turntable", "yaw": 135.0})
	var tt_errs := 0
	for _i in 35:
		await physics_frame
		viewer._physics_process(dt)
		tt_errs += viewer.eve.hair.audit_errors()
	var tm_yaw: Dictionary = viewer.get_telemetry()
	var yaw_135_ok: bool = absf(rad_to_deg(viewer.eve.rotation.y) - 135.0) < 1.0 and absf(rad_to_deg(viewer.turntable.rotation.y) - 135.0) < 1.0 and absf(float(tm_yaw.char_yaw_deg) - 135.0) < 1.0 and tt_errs == 0
	viewer.apply_command({"type": "set_turntable", "yaw": 0.0})
	for _i in 35:
		await physics_frame
		viewer._physics_process(dt)
		tt_errs += viewer.eve.hair.audit_errors()
	var yaw_ok: bool = tt_node_ok and ptr_drag_ok and yaw_135_ok and absf(rad_to_deg(viewer.eve.rotation.y)) < 1.0 and tt_errs == 0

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
	var tt_planted := true
	var jump_errs := 0
	for _i in 50:
		await physics_frame
		viewer._physics_process(dt)
		peak_jump_y = maxf(peak_jump_y, viewer.jump_y)
		if not is_zero_approx(viewer.turntable.position.y):
			tt_planted = false
		peak_lift_jump = maxf(peak_lift_jump, viewer.eve.hair.max_bang_lift_y_mm())
		peak_mot_jump = maxf(peak_mot_jump, viewer.eve.hair.peak_motion() * 1000.0)
		jump_errs += viewer.eve.hair.audit_errors()
	var jump_gap_mm: float = viewer.eve.hair.min_face_gap() * 1000.0
	var clip_unchanged: bool = (viewer.clip_eve == clip_before) and is_equal_approx(viewer.clip_time_eve, time_before) and (not viewer.playing)
	var jump_ok: bool = tt_planted and (peak_jump_y > 0.45) and is_zero_approx(viewer.jump_y) and (not viewer.jump_active) and clip_unchanged and (peak_mot_jump > 15.0) and (jump_gap_mm >= 1.49) and (jump_errs == 0)
	viewer.apply_command({"type": "set_playback", "playing": true})
	var tt_jump_ok: bool = yaw_ok and jump_ok
	print("WV_TURNTABLE_JUMP tt_node=", tt_node_ok, " ptr_drag=", ptr_drag_ok, " tt_planted=", tt_planted, " yaw_ok=", yaw_ok, " jump_peak_m=", snappedf(peak_jump_y, 0.001), " jump_lift_mm=", snappedf(peak_lift_jump, 0.2), " jump_mot_mm=", snappedf(peak_mot_jump, 0.2), " gap_mm=", snappedf(jump_gap_mm, 0.01), " clip_unchanged=", clip_unchanged, " errs=", tt_errs + jump_errs, " ok=", tt_jump_ok)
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
	for _i in 4:
		await physics_frame
		viewer._physics_process(dt)
	var ez_samples: Array[float] = []
	var perf_ticks := 40
	for _i in perf_ticks:
		await physics_frame
		viewer._physics_process(dt)
		ez_samples.append(viewer._ez_ms)
	ez_samples.sort()
	var keep_n := int(floor(float(perf_ticks) * 0.8))
	var ez_sum := 0.0
	for i in keep_n:
		ez_sum += ez_samples[i]
	var avg_ez_ms := ez_sum / float(maxi(1, keep_n))
	var p9_reset_errs: int = viewer.eve.hair.audit_errors() + viewer.tachy.hair.audit_errors()
	var part_perf_ok: bool = iso_ok and curve_tail_ok and side_reset_ok and nd_ok and (avg_ez_ms < 5.0) and (p9_reset_errs == 0)
	print("WV_PART_ALPHA_PERF iso_ok=", iso_ok, " locked_im=", locked_im, " locked_mm=", snappedf(locked_disp, 0.01), " tip_mm=", snappedf(tip_disp, 0.1), " curve_tail_ok=", curve_tail_ok, " side_unlocked=", side_unlocked, " side_reset_ok=", side_reset_ok, " nd_max_mm=", snappedf(max_proj_n * 1000.0, 0.1), " nd_min_mm=", snappedf(min_proj_n * 1000.0, 0.1), " nd_ok=", nd_ok, " avg_ez_ms=", snappedf(avg_ez_ms, 0.01), " errs=", p9_errs + nd_errs + p9_reset_errs, " ok=", part_perf_ok)
	if not part_perf_ok: errors += 1

	# 5. Unified StageBackground switching across all 5 shared presets
	var bg_ok := true
	for bg_id in ["arena", "ue4_studio", "dramatic_rim", "neutral_lab", "hero_select", "arena"]:
		viewer.apply_command({"type": "set_background", "value": bg_id})
		var tm_bg: Dictionary = viewer.get_telemetry()
		if str(tm_bg.get("background", "")) != bg_id:
			push_error("Background mismatch: expected=" + bg_id + " got=" + str(tm_bg.get("background", "")))
			bg_ok = false
		if bg_id == "arena":
			if not viewer.arena.stage_rig.arena_visuals.visible or (viewer.arena.stage_rig.has("studio_root") and viewer.arena.stage_rig.studio_root.visible):
				bg_ok = false
		else:
			if viewer.arena.stage_rig.arena_visuals.visible or not viewer.arena.stage_rig.has("studio_root") or not viewer.arena.stage_rig.studio_root.visible:
				bg_ok = false
		var env_bg: Environment = viewer._camera.environment
		if env_bg == null or env_bg.background_mode != Environment.BG_SKY or env_bg.sky == null or not (env_bg.sky.sky_material is ShaderMaterial):
			push_error("Missing BG_SKY cubemap shader for " + bg_id)
			bg_ok = false
		else:
			var sm: ShaderMaterial = env_bg.sky.sky_material
			if not bool(sm.get_shader_parameter("show_cubemap_bg")) or not (sm.get_shader_parameter("panorama_tex") is ImageTexture):
				push_error("Cubemap bg disabled or texture missing for " + bg_id)
				bg_ok = false
	print("WV_BACKGROUND ok=", bg_ok)
	if not bg_ok: errors += 1

	# 6. Spring-type group toggles (Standard / Stretch / Bend / Local Range)
	viewer.apply_command({"type": "set_ezcloth", "target": "eve", "enable_bend": false, "enable_local_range": false})
	for _i in 5:
		await physics_frame
		viewer._physics_process(dt)
	var tm_sp: Dictionary = viewer.get_telemetry()
	var sp_off_ok: bool = (not bool(tm_sp.ez_params.enable_bend)) and (not bool(tm_sp.ez_params.enable_local_range)) and int(tm_sp.audit_errors) == 0
	viewer.apply_command({"type": "reset_tuning"})
	var tm_sp2: Dictionary = viewer.get_telemetry()
	var sp_on_ok: bool = bool(tm_sp2.ez_params.enable_standard) and bool(tm_sp2.ez_params.enable_stretch) and bool(tm_sp2.ez_params.enable_bend) and bool(tm_sp2.ez_params.enable_local_range)
	print("WV_SPRING_TOGGLES off_ok=", sp_off_ok, " on_ok=", sp_on_ok)
	if not (sp_off_ok and sp_on_ok): errors += 1

	# 7. Arm translucent wing bones/sim, anatomical colliders, ponytail arm segment clearance
	var hw = viewer.eve.hair
	var wing_names_ok := true
	for sk in ["L", "R"]:
		for tag in ["In", "Out"]:
			for bi in range(1, 8):
				if viewer.eve.rig.find_bone("EzWing_%s_%s_%02d" % [sk, tag, bi]) < 0:
					wing_names_ok = false
	var wing_bones_ok: bool = (hw.wing_bone_count() == 28) and wing_names_ok and (viewer.eve.wing_reskinned_verts > 1000)
	var col_spheres: int = hw.shoulder_sphere_count()
	var col_chest: int = hw.chest_sphere_count()
	var col_boxes: int = hw.torso_box_count()
	var col_arm_caps: int = hw.arm_collider_count()
	var col_leg_caps: int = hw.leg_collider_count()
	var col_head_sph: bool = hw.has_head_sphere()
	var col_head_tcap: bool = hw.has_head_tapered_capsule()
	var col_neck_cap: bool = hw.has_neck_capsule()
	var col_layout_ok: bool = (col_spheres == 0) and (col_chest == 2) and (col_boxes == 2) and (col_arm_caps == 4) and (col_leg_caps == 4) and col_head_sph and (not col_head_tcap) and col_neck_cap
	viewer.apply_command({"type": "set_character", "value": "eve"})
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_CrescentSlash", "role": "eve"})
	viewer.apply_command({"type": "set_ezcloth_part", "part": "ponytail", "target": "eve", "enable_local_range": false, "local_range_stiffness": 0.0})
	viewer.apply_command({"type": "set_ezcloth", "reset_cloth": true, "target": "eve"})
	var min_seg_clr := 99.0
	var wing_errs := 0
	for _i in 60:
		await physics_frame
		viewer._physics_process(dt)
		min_seg_clr = minf(min_seg_clr, hw.min_ponytail_arm_segment_clearance())
		wing_errs += hw.audit_errors()
	var wing_peak_mm: float = hw.wing_peak_motion_mm()
	viewer.apply_command({"type": "set_ezcloth_part", "part": "arm_wing", "target": "eve", "root_bones": ["EzWing_L_In_03", "EzWing_L_Out_03", "EzWing_R_In_03", "EzWing_R_Out_03"]})
	var w_locked := 0
	for i in hw.p_pos.size():
		if hw.p_zone[i] == hw.Zone.ARM_WING and hw.p_row[i] <= 2 and hw.p_inv_mass[i] == 0.0:
			w_locked += 1
	var wing_roots_ok: bool = (w_locked == 18)
	viewer.apply_command({"type": "set_ezcloth_part", "part": "arm_wing", "target": "eve", "enabled": false})
	for _i in 5:
		await physics_frame
		viewer._physics_process(dt)
	var wing_off_drift := 0.0
	for i in hw.p_pos.size():
		if hw.p_zone[i] == hw.Zone.ARM_WING:
			wing_off_drift = maxf(wing_off_drift, hw.p_pos[i].distance_to(hw.p_rest[i]) * 1000.0)
	viewer.apply_command({"type": "set_ezcloth_part", "part": "arm_wing", "target": "eve", "reset_part": true})
	var wing_col_ok: bool = wing_bones_ok and col_layout_ok and (wing_peak_mm > 25.0) and (min_seg_clr >= -0.002) and wing_roots_ok and (wing_off_drift < 0.05) and (wing_errs == 0)
	print("WV_ARM_WINGS_AND_COLLIDERS wing_bones=", hw.wing_bone_count(), " reskinned=", viewer.eve.wing_reskinned_verts, " spheres=", col_spheres, " chest=", col_chest, " boxes=", col_boxes, " arm_caps=", col_arm_caps, " leg_caps=", col_leg_caps, " head_sph=", col_head_sph, " head_tcap=", col_head_tcap, " neck_cap=", col_neck_cap, " wing_peak_mm=", snappedf(wing_peak_mm, 0.1), " min_seg_mm=", snappedf(min_seg_clr * 1000.0, 0.1), " w_locked=", w_locked, " off_drift_mm=", snappedf(wing_off_drift, 0.01), " errs=", wing_errs, " ok=", wing_col_ok)
	if not wing_col_ok: errors += 1

	# 8. Rigging, layered bangs, ear wisps, ponytail root alpha texture, skeleton toggle & perf audit
	viewer.apply_command({"type": "set_ezcloth", "target": "eve", "debug_skeleton": true, "debug_bones": false})
	viewer._physics_process(dt)
	var skel_on_ok: bool = bool(viewer.get_telemetry().get("show_skeleton", false)) and bool(hw.params.get("debug_skeleton", false))
	viewer.apply_command({"type": "set_ezcloth", "target": "eve", "debug_skeleton": false})
	viewer._physics_process(dt)
	var skel_off_ok: bool = (not bool(viewer.get_telemetry().get("show_skeleton", true)))
	var rig_ok: bool = (viewer.eve.tail_repaired_verts == 17) \
		and (viewer.eve.tail_arch_freed_verts > 1500) \
		and (viewer.eve.tail_planted_bones == 35) \
		and (viewer.eve.bang_planted_bones == 48) \
		and (viewer.eve.bang_reskinned_verts == 4272) \
		and (viewer.eve.side_planted_bones == 4) \
		and (viewer.eve.side_reskinned_verts > 800) \
		and (viewer.eve.side_cleared_temple_verts >= 900) \
		and bool(viewer.eve.tail_root_tex_thickened) \
		and skel_on_ok and skel_off_ok and (avg_ez_ms < 5.0)
	print("WV_RIGGING_AND_TEXTURE_AUDIT tail_fix=", viewer.eve.tail_repaired_verts, " arch_freed=", viewer.eve.tail_arch_freed_verts, " tail_bones=", viewer.eve.tail_planted_bones, " bang_bones=", viewer.eve.bang_planted_bones, " bang_verts=", viewer.eve.bang_reskinned_verts, " side_bones=", viewer.eve.side_planted_bones, " side_verts=", viewer.eve.side_reskinned_verts, " cleared_temple=", viewer.eve.side_cleared_temple_verts, " root_tex=", viewer.eve.tail_root_tex_thickened, " skel_ok=", (skel_on_ok and skel_off_ok), " avg_ez_ms=", snappedf(avg_ez_ms, 0.01), " ok=", rig_ok)
	if not rig_ok: errors += 1

	# 9. Canonical 51-key Spring + Build Setup + Advanced parameters, prop curves & legacy migration
	viewer.apply_command({
		"type": "set_ezcloth_part",
		"part": "front_bang",
		"target": "eve",
		"stretch_limit": 0.92,
		"compression_limit": 0.88,
		"shear_stiffness": 0.65,
		"stretch_rigid_factor": 0.35,
		"bend_curvature": 0.75,
		"bend_flatness": 0.25,
		"bend_max_angle_deg": 120.0,
		"enable_stitch": true,
		"stitch_stiffness": 0.42,
		"allowed_stitch_distance": 0.02,
		"local_range_stiffness": 0.55,
		"local_range_max_cm": 14.0,
		"normal_stiffness": 0.80,
		"min_normal_dist": -0.015,
		"max_normal_dist": 0.065,
		"pin_mode": 1,
		"top_pin_band": 0.12,
		"particle_mass": 22.0,
		"fixed_vertex_alpha": 14,
		"double_sided": false,
		"teleport_velocity": 900.0,
		"reset_after_teleport": false,
		"target_framerate": 90.0,
		"slow_motion_factor": 0.35,
		"simulation_method": 1,
		"prop_curves": {
			"stiffness": {"fixed_end": 0.05, "free_start": 0.85, "mid_x": 0.45, "mid_y": 0.55, "free_floor": 0.25},
			"bend_stiffness": {"fixed_end": 0.1, "free_start": 0.9, "mid_x": 0.5, "mid_y": 0.4, "free_floor": 0.2},
			"stitch_stiffness": {"fixed_end": 0.0, "free_start": 1.0, "mid_x": 0.5, "mid_y": 0.6, "free_floor": 0.3},
		},
	})
	for _i in 6:
		await physics_frame
		viewer._physics_process(dt)
	var fp_new: Dictionary = hw.part_params[0]
	var new_errs: int = hw.audit_errors()
	var canonical_ok: bool = is_equal_approx(float(fp_new.get("stretch_limit", -1.0)), 0.92) \
		and is_equal_approx(float(fp_new.get("compression_limit", -1.0)), 0.88) \
		and is_equal_approx(float(fp_new.get("shear_stiffness", -1.0)), 0.65) \
		and is_equal_approx(float(fp_new.get("stretch_rigid_factor", -1.0)), 0.35) \
		and is_equal_approx(float(fp_new.get("bend_curvature", -1.0)), 0.75) \
		and is_equal_approx(float(fp_new.get("bend_flatness", -1.0)), 0.25) \
		and is_equal_approx(float(fp_new.get("bend_max_angle_deg", -1.0)), 120.0) \
		and bool(fp_new.get("enable_stitch", false)) \
		and is_equal_approx(float(fp_new.get("stitch_stiffness", -1.0)), 0.42) \
		and is_equal_approx(float(fp_new.get("allowed_stitch_distance", -1.0)), 0.02) \
		and is_equal_approx(float(fp_new.get("local_range_stiffness", -1.0)), 0.55) \
		and is_equal_approx(float(fp_new.get("local_range_max_cm", -1.0)), 14.0) \
		and is_equal_approx(float(fp_new.get("normal_stiffness", -1.0)), 0.80) \
		and is_equal_approx(float(fp_new.get("min_normal_dist", -1.0)), -0.015) \
		and is_equal_approx(float(fp_new.get("max_normal_dist", -1.0)), 0.065) \
		and int(fp_new.get("pin_mode", -1)) == 1 \
		and is_equal_approx(float(fp_new.get("top_pin_band", -1.0)), 0.12) \
		and is_equal_approx(float(fp_new.get("particle_mass", -1.0)), 22.0) \
		and int(fp_new.get("fixed_vertex_alpha", -1)) == 14 \
		and (not bool(fp_new.get("double_sided", true))) \
		and is_equal_approx(float(fp_new.get("teleport_velocity", -1.0)), 900.0) \
		and (not bool(fp_new.get("reset_after_teleport", true))) \
		and is_equal_approx(float(fp_new.get("target_framerate", -1.0)), 90.0) \
		and is_equal_approx(float(fp_new.get("slow_motion_factor", -1.0)), 0.35) \
		and int(fp_new.get("simulation_method", -1)) == 1 \
		and fp_new.get("prop_curves", {}).has("stiffness") \
		and fp_new.get("prop_curves", {}).has("bend_stiffness") \
		and fp_new.get("prop_curves", {}).has("stitch_stiffness") \
		and (new_errs == 0)
	# Legacy alias migration check (solve_stitch / distance_*)
	viewer.apply_command({
		"type": "set_ezcloth_part",
		"part": "front_bang",
		"target": "eve",
		"solve_stitch": 0.35,
		"distance_stiffness": 0.45,
		"distance_max_cm": 12.0,
		"distance_normal_stiffness": 0.75,
		"distance_min_normal_cm": -1.5,
		"distance_max_normal_cm": 6.5,
	})
	var fp_mig: Dictionary = hw.part_params[0]
	var mig_ok: bool = bool(fp_mig.get("enable_stitch", false)) \
		and is_equal_approx(float(fp_mig.get("stitch_stiffness", -1.0)), 0.35) \
		and is_equal_approx(float(fp_mig.get("local_range_stiffness", -1.0)), 0.45) \
		and is_equal_approx(float(fp_mig.get("local_range_max_cm", -1.0)), 12.0) \
		and is_equal_approx(float(fp_mig.get("normal_stiffness", -1.0)), 0.75) \
		and is_equal_approx(float(fp_mig.get("min_normal_dist", -1.0)), -0.015) \
		and is_equal_approx(float(fp_mig.get("max_normal_dist", -1.0)), 0.065)
	var new_params_ok: bool = canonical_ok and mig_ok
	viewer.apply_command({"type": "reset_tuning"})
	print("WV_NEW_SPRING_AND_ADVANCED_PARAMS canonical_ok=", canonical_ok, " mig_ok=", mig_ok, " ok=", new_params_ok, " errs=", new_errs, " pc_keys=", fp_new.get("prop_curves", {}).keys())
	if not new_params_ok: errors += 1

	# 10. Necktie (4-bone chain) & two-layer front cloth flaps (L/R 4-bone chains)
	viewer.apply_command({"type": "set_character", "value": "eve"})
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_CrescentSlash", "role": "eve"})
	viewer.apply_command({"type": "set_wind", "strength": 2.4, "azimuth_deg": 18.0, "elevation_deg": 8.0, "gust": 0.45, "freq": 4.2, "target": "eve"})
	viewer.apply_command({"type": "set_ezcloth", "reset_cloth": true, "target": "eve"})
	var tie_names_ok := true
	for bi in range(1, 5):
		if viewer.eve.rig.find_bone("EzTie_%02d" % bi) < 0:
			tie_names_ok = false
	var flap_names_ok := true
	for sk in ["L", "R"]:
		for bi in range(1, 5):
			if viewer.eve.rig.find_bone("EzFlap_%s_%02d" % [sk, bi]) < 0:
				flap_names_ok = false
	var fc_errs := 0
	var fc_ez_sum := 0.0
	for i in 60:
		if i == 10:
			viewer.apply_command({"type": "trigger_jump"})
		await physics_frame
		viewer._physics_process(dt)
		fc_errs += hw.audit_errors()
		fc_ez_sum += viewer._ez_ms
	var fc_avg_ms := fc_ez_sum / 60.0
	var tie_peak_mm: float = hw.tie_peak_motion_mm()
	var flap_peak_mm: float = hw.flap_peak_motion_mm()
	var tie_clr_mm: float = hw.min_tie_front_clearance_mm()
	var flap_clr_mm: float = hw.min_flap_front_clearance_mm()
	# Disable drift test
	viewer.apply_command({"type": "set_ezcloth_part", "part": "necktie", "target": "eve", "enabled": false})
	viewer.apply_command({"type": "set_ezcloth_part", "part": "front_flap", "target": "eve", "enabled": false})
	for _i in 5:
		await physics_frame
		viewer._physics_process(dt)
	var fc_off_drift := 0.0
	for i in hw.p_pos.size():
		if hw.p_zone[i] == hw.Zone.NECKTIE or hw.p_zone[i] == hw.Zone.FRONT_FLAP:
			fc_off_drift = maxf(fc_off_drift, hw.p_pos[i].distance_to(hw.p_rest[i]) * 1000.0)
	viewer.apply_command({"type": "set_ezcloth_part", "part": "necktie", "target": "eve", "enabled": true})
	viewer.apply_command({"type": "set_ezcloth_part", "part": "front_flap", "target": "eve", "enabled": true})
	# Root start bone lock test
	viewer.apply_command({"type": "set_ezcloth_part", "part": "necktie", "target": "eve", "root_bones": ["EzTie_02"]})
	viewer.apply_command({"type": "set_ezcloth_part", "part": "front_flap", "target": "eve", "root_bones": ["EzFlap_L_02", "EzFlap_R_02"]})
	var t_locked := 0
	var f_locked := 0
	for i in hw.p_pos.size():
		if hw.p_zone[i] == hw.Zone.NECKTIE and hw.p_row[i] <= 1 and hw.p_inv_mass[i] == 0.0:
			t_locked += 1
		elif hw.p_zone[i] == hw.Zone.FRONT_FLAP and hw.p_row[i] <= 1 and hw.p_inv_mass[i] == 0.0:
			f_locked += 1
	viewer.apply_command({"type": "set_ezcloth_part", "part": "necktie", "target": "eve", "reset_part": true})
	viewer.apply_command({"type": "set_ezcloth_part", "part": "front_flap", "target": "eve", "reset_part": true})
	var fc_ok: bool = tie_names_ok and flap_names_ok \
		and (hw.tie_bone_count() == 4) and (hw.flap_bone_count() == 8) \
		and (viewer.eve.tie_planted_bones == 4) and (viewer.eve.flap_planted_bones == 8) \
		and (viewer.eve.tie_reskinned_verts > 1500) and (viewer.eve.flap_reskinned_verts > 250) \
		and (tie_peak_mm >= 18.0) and (tie_peak_mm <= 250.0) and (tie_clr_mm >= -1.0) \
		and (flap_peak_mm >= 4.0) and (flap_peak_mm <= 65.0) and (flap_clr_mm >= -1.0) \
		and (fc_off_drift < 0.05) and (t_locked == 4) and (f_locked == 8) \
		and (fc_errs == 0) and (fc_avg_ms < 5.0)
	print("WV_NECKTIE_AND_FRONT_FLAPS tie_bones=", hw.tie_bone_count(), " tie_verts=", viewer.eve.tie_reskinned_verts, " flap_bones=", hw.flap_bone_count(), " flap_verts=", viewer.eve.flap_reskinned_verts, " tie_peak_mm=", snappedf(tie_peak_mm, 0.1), " flap_peak_mm=", snappedf(flap_peak_mm, 0.1), " tie_clr_mm=", snappedf(tie_clr_mm, 0.1), " flap_clr_mm=", snappedf(flap_clr_mm, 0.1), " off_drift_mm=", snappedf(fc_off_drift, 0.01), " t_locked=", t_locked, " f_locked=", f_locked, " avg_ez_ms=", snappedf(fc_avg_ms, 0.01), " errs=", fc_errs, " ok=", fc_ok)
	if not fc_ok: errors += 1

	# Ground collision plane verification (single mode y=0.045, both mode y=0.0, KnockDown floor clamp)
	viewer.apply_command({"type": "set_character", "value": "eve"})
	viewer._physics_process(dt)
	var gp_single_ok: bool = hw.has_ground_plane() and is_equal_approx(hw.ground_plane_y_world(), 0.045)
	viewer.apply_command({"type": "set_character", "value": "both"})
	viewer._physics_process(dt)
	var gp_both_ok: bool = is_equal_approx(hw.ground_plane_y_world(), 0.0)
	viewer.apply_command({"type": "set_character", "value": "eve"})
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Result_State_KnockDown_S_Bw", "role": "eve"})
	viewer.apply_command({"type": "set_ezcloth", "reset_cloth": true, "target": "eve"})
	for _gi in 45:
		await physics_frame
		viewer._physics_process(dt)
	var gp_clr_mm: float = hw.min_ground_clearance_mm()
	var gp_errs: int = hw.audit_errors()
	var gp_ok: bool = gp_single_ok and gp_both_ok and gp_clr_mm >= -0.5 and gp_errs == 0
	print("WV_GROUND_PLANE single_ok=", gp_single_ok, " both_ok=", gp_both_ok, " min_clr_mm=", snappedf(gp_clr_mm, 0.01), " audit_errs=", gp_errs, " ok=", gp_ok)
	if not gp_ok: errors += 1
	viewer.apply_command({"type": "set_motion", "clip_key": "eve/Eve_Sword_Beta_Idle", "role": "eve"})

	print("WEB_VIEWER_VERIFY errors=", errors)
	viewer.queue_free()
	await process_frame
	quit(1 if errors else 0)
