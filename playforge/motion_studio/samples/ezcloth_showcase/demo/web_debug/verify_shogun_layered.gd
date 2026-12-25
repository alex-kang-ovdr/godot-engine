extends SceneTree

# 파라곤 쇼군(countess_shogun) LayeredSpring 도입 검수 및 Before/After A-B 성능 벤치마크.
# 실행: Godot_console --headless --path samples/ezcloth_showcase --script res://demo/web_debug/verify_shogun_layered.gd -- <live_dir>
const Live = preload("live_solver.gd")
const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Pass the live data directory")
		quit(1)
		return
	var data_dir: String = args[0]

	var res_off := _run_suite(data_dir, false)
	var res_on := _run_suite(data_dir, true)
	if res_off.is_empty() or res_on.is_empty():
		push_error("Shogun layered suite failed to run")
		quit(1)
		return

	var overhead_panel_pct := 0.0
	if res_off.avg_panel_us > 0.0:
		overhead_panel_pct = ((res_on.avg_panel_us - res_off.avg_panel_us) / res_off.avg_panel_us) * 100.0
	var overhead_total_pct := 0.0
	if res_off.avg_total_us > 0.0:
		overhead_total_pct = ((res_on.avg_total_us - res_off.avg_total_us) / res_off.avg_total_us) * 100.0

	print("SHOGUN_AB_OFF avg_panel_us=%.2f avg_total_us=%.2f geo_inv=%d geo_min_mm=%.2f hinge_deg=%.2f armor_deg=%.2f bad_xf=%d" % [
		res_off.avg_panel_us, res_off.avg_total_us, res_off.geo_inv, res_off.geo_min_mm,
		res_off.hinge_deg, res_off.armor_deg, res_off.bad_xf
	])
	print("SHOGUN_AB_ON  avg_panel_us=%.2f avg_total_us=%.2f avg_layered_ns=%.1f links=%d corrections=%d pre_inv=%d post_inv=%d geo_inv=%d geo_min_mm=%.2f pre_min_mm=%.2f post_min_mm=%.2f hinge_deg=%.2f armor_deg=%.2f bad_xf=%d" % [
		res_on.avg_panel_us, res_on.avg_total_us, res_on.avg_layered_ns, res_on.links,
		res_on.corrections, res_on.pre_inv, res_on.post_inv, res_on.geo_inv, res_on.geo_min_mm,
		res_on.pre_min_mm, res_on.post_min_mm, res_on.hinge_deg, res_on.armor_deg, res_on.bad_xf
	])
	print("SHOGUN_AB_DELTA panel_overhead_pct=%.2f%% total_overhead_pct=%.2f%% inv_delta=%d->%d" % [
		overhead_panel_pct, overhead_total_pct, res_off.geo_inv, res_on.geo_inv
	])
	print("SHOGUN_PANEL_DETAIL ", JSON.stringify(res_on.by_panel))

	# 기본 포즈(바인드 휴지 자세)에서 앞/뒤 로인클로스 갑옷이 외곽으로 ~5도 세워졌는지 별도 인스턴스로 검증한다.
	var rest_qa := _measure_loincloth_rest_standoff(data_dir)
	var lc: Dictionary = res_on.loincloth_qa
	print("SHOGUN_LOINCLOTH_QA rest_fr_deg=%.2f rest_bk_deg=%.2f max_fr_deg=%.2f max_bk_deg=%.2f max_fr_world_deg=%.2f max_fr_root_deg=%.2f fr_leg_pen=%d fr_active_leg_pen=%d fr_leg_min_mm=%.2f fr_active_min_mm=%.2f bk_leg_pen=%d bk_leg_min_mm=%.2f" % [
		rest_qa.rest_fr_deg, rest_qa.rest_bk_deg, lc.max_fr_deg, lc.max_bk_deg,
		lc.max_fr_world_deg, lc.max_fr_root_deg, lc.fr_leg_pen, lc.fr_active_leg_pen,
		lc.fr_leg_min_mm, lc.fr_active_min_mm, lc.bk_leg_pen, lc.bk_leg_min_mm
	])

	# 충돌 활성 그래프 마스크(기본 9 → 전체 12 → 복원 9) 검증.
	var cg_qa := _test_collision_graph(data_dir)
	print("SHOGUN_COLLISION_GRAPH_QA ok=%s default_col=%d row1_max=%.2f rows24_min=%.2f uniform_col=%d restored_col=%d" % [
		str(cg_qa.ok), int(cg_qa.default_col), float(cg_qa.row1_max), float(cg_qa.rows24_min),
		int(cg_qa.uniform_col), int(cg_qa.restored_col)
	])

	# 무풍(wind=0) 90프레임 x 3클립 떨림·루트 이탈 안정성 및 두꺼운 가죽 곡률 검수.
	var stab := _measure_loincloth_stability(data_dir)
	print("SHOGUN_LEATHER_ARC_QA idle_fr_arc=%.2f sprint_fr_arc=%.2f attack_fr_arc=%.2f sprint_bk_arc=%.2f" % [
		float(stab.idle_fr_arc_deg), float(stab.sprint_fr_arc_deg),
		float(stab.attack_fr_arc_deg), float(stab.sprint_bk_arc_deg)
	])
	print("SHOGUN_STABILITY_QA ok=%s idle_max_dfr=%.2f idle_max_dbk=%.2f idle_max_pfr=%.2f idle_max_rshift_mm=%.3f sprint_max_dfr=%.2f sprint_frames_gt_15=%d sprint_max_dbk=%.2f sprint_max_rshift_mm=%.3f attack_max_dfr=%.2f attack_max_dbk=%.2f zero_wind_active_pen=%d" % [
		str(stab.ok), float(stab.idle_max_dfr), float(stab.idle_max_dbk), float(stab.idle_max_pfr),
		float(stab.idle_max_rshift_mm), float(stab.sprint_max_dfr), int(stab.sprint_frames_gt_15),
		float(stab.sprint_max_dbk), float(stab.sprint_max_rshift_mm), float(stab.attack_max_dfr),
		float(stab.attack_max_dbk), int(stab.zero_wind_active_pen)
	])

	var ok_layered: bool = (res_on.links > 0) and (res_on.post_inv == 0) and (res_on.bad_xf == 0) \
		and (res_on.armor_deg <= 14.1) and (res_on.hinge_deg > 0.1) and (res_on.hinge_deg <= 10.1) \
		and (res_on.geo_inv <= res_off.geo_inv)
	var ok_loincloth: bool = (rest_qa.rest_fr_deg >= 4.5 and rest_qa.rest_fr_deg <= 6.0) \
		and (rest_qa.rest_bk_deg >= 4.5 and rest_qa.rest_bk_deg <= 6.0) \
		and (lc.fr_active_leg_pen == 0) and (lc.bk_leg_pen == 0) \
		and (lc.max_fr_world_deg >= 60.0 and lc.max_fr_world_deg <= 98.0) \
		and (lc.max_fr_root_deg >= 20.0)
	var ok: bool = ok_layered and ok_loincloth and bool(cg_qa.ok) and bool(stab.ok)
	print("SHOGUN_LAYERED_VERIFY ok=", ok, " ok_layered=", ok_layered, " ok_loincloth=", ok_loincloth, " ok_collision_graph=", cg_qa.ok, " ok_stability=", stab.ok)
	quit(0 if ok else 1)

# 충돌 활성 그래프 마스크 토글 동작을 검증한다: 기본(row 1 비활성)=9 -> 전체 1.0=12 -> 복원=9.
func _test_collision_graph(data_dir: String) -> Dictionary:
	var solver := Live.new()
	solver.segments = 4
	solver.bone_mode = true
	if not solver.configure("countess_shogun", data_dir):
		return {"ok": false, "default_col": -1, "row1_max": -1.0, "rows24_min": -1.0, "uniform_col": -1, "restored_col": -1}
	var armor = solver.armor
	var fr := {}
	for p in armor.panels:
		if str(p.get("panel_id", "")) == "loincloth_fr":
			fr = p
			break
	if fr.is_empty():
		return {"ok": false, "default_col": -1, "row1_max": -1.0, "rows24_min": -1.0, "uniform_col": -1, "restored_col": -1}
	var cm0: PackedFloat32Array = fr.collision_mask
	var row1_max := 0.0
	for i in range(3, 6):
		row1_max = maxf(row1_max, cm0[i])
	var rows24_min := 1.0
	for i in range(6, cm0.size()):
		rows24_min = minf(rows24_min, cm0[i])
	var default_col := int(fr.cloth.solver.read_spring_counts().get("collidable", -1))

	var ok_u: bool = armor.set_group_tuning("armor", {"collision_curve": {"root_y": 1.0, "mid_x": 0.5, "mid_y": 1.0, "tip_y": 1.0}}, false, armor.group_tuning.armor.alpha_curve)
	var uniform_col := int(fr.cloth.solver.read_spring_counts().get("collidable", -1)) if ok_u else -1

	var ok_r: bool = armor.set_group_tuning("armor", {"collision_curve": armor.DEFAULT_LOINCLOTH_COLLISION_CURVE}, false, armor.group_tuning.armor.alpha_curve)
	var restored_col := int(fr.cloth.solver.read_spring_counts().get("collidable", -1)) if ok_r else -1

	var ok_cg := (default_col == 9) and (row1_max == 0.0) and (rows24_min == 1.0) and (uniform_col == 12) and (restored_col == 9)
	return {"ok": ok_cg, "default_col": default_col, "row1_max": row1_max, "rows24_min": rows24_min, "uniform_col": uniform_col, "restored_col": restored_col}

# 무풍(wind=0) 90프레임 x 3클립에서 프레임 간 각도 점프, 루트 이탈, 최대 피치 및 활성 정점 관통을 측정한다.
func _measure_loincloth_stability(data_dir: String) -> Dictionary:
	var solver := Live.new()
	solver.segments = 4
	solver.bone_mode = true
	if not solver.configure("countess_shogun", data_dir):
		return {"ok": false, "idle_max_dfr": 999.0, "idle_max_dbk": 999.0, "idle_max_pfr": 999.0, "idle_max_rshift_mm": 999.0, "sprint_max_dfr": 999.0, "sprint_frames_gt_15": 999, "sprint_max_dbk": 999.0, "sprint_max_rshift_mm": 999.0, "attack_max_dfr": 999.0, "attack_max_dbk": 999.0, "zero_wind_active_pen": 999, "idle_fr_arc_deg": 0.0, "sprint_fr_arc_deg": 0.0, "attack_fr_arc_deg": 0.0, "sprint_bk_arc_deg": 0.0}
	var actor: RefCounted = solver.model
	var armor = solver.armor
	var fr_p := {}
	var bk_p := {}
	for p in armor.panels:
		var pid := str(p.get("panel_id", ""))
		if pid == "loincloth_fr":
			fr_p = p
		elif pid == "loincloth_bk":
			bk_p = p
	var fr_active_verts := _collect_loincloth_verts(actor, (fr_p.ids as PackedInt32Array).slice(2))
	var bk_verts := _collect_loincloth_verts(actor, bk_p.ids)
	var fr_bind: PackedVector3Array = fr_p.get("bind_rest", fr_p.rest)
	var fr_axis := fr_bind[1].direction_to(fr_bind[4])
	var res := {
		"idle_max_dfr": 0.0, "idle_max_dbk": 0.0, "idle_max_pfr": 0.0, "idle_max_rshift_mm": 0.0,
		"sprint_max_dfr": 0.0, "sprint_frames_gt_15": 0, "sprint_max_dbk": 0.0, "sprint_max_rshift_mm": 0.0,
		"attack_max_dfr": 0.0, "attack_max_dbk": 0.0,
		"idle_fr_arc_deg": 0.0, "sprint_fr_arc_deg": 0.0, "attack_fr_arc_deg": 0.0, "sprint_bk_arc_deg": 0.0,
		"zero_wind_active_pen": 0,
	}
	solver.wind = Vector3.ZERO
	for clip in 3:
		var prev_fr: Array[Quaternion] = []
		var prev_bk: Array[Quaternion] = []
		var c_dfr := 0.0
		var c_gt15 := 0
		var c_dbk := 0.0
		var c_pfr := 0.0
		var c_rshift := 0.0
		var c_fr_arc := 0.0
		var c_bk_arc := 0.0
		for f in 90:
			var sample := solver.step(clip, f, f == 0)
			if sample.is_empty():
				return {"ok": false, "idle_max_dfr": 999.0, "idle_max_dbk": 999.0, "idle_max_pfr": 999.0, "idle_max_rshift_mm": 999.0, "sprint_max_dfr": 999.0, "sprint_frames_gt_15": 999, "sprint_max_dbk": 999.0, "sprint_max_rshift_mm": 999.0, "attack_max_dfr": 999.0, "attack_max_dbk": 999.0, "zero_wind_active_pen": 999, "idle_fr_arc_deg": 0.0, "sprint_fr_arc_deg": 0.0, "attack_fr_arc_deg": 0.0, "sprint_bk_arc_deg": 0.0}
			var pf: Transform3D = sample.skin[fr_p.parent]
			var pb: Transform3D = sample.skin[bk_p.parent]
			var pf_q_inv := pf.basis.orthonormalized().get_rotation_quaternion().inverse()
			var pb_q_inv := pb.basis.orthonormalized().get_rotation_quaternion().inverse()
			var cur_fr: Array[Quaternion] = []
			var f_dfr := 0.0
			for j in (fr_p.ids as PackedInt32Array).size():
				var q_j := (pf_q_inv * (sample.skin[fr_p.ids[j]] as Transform3D).basis.orthonormalized().get_rotation_quaternion()).normalized()
				cur_fr.append(q_j)
				if f > 0:
					var d_j := rad_to_deg(prev_fr[j].angle_to(q_j))
					f_dfr = maxf(f_dfr, d_j)
					c_dfr = maxf(c_dfr, d_j)
				var ax_w := (pf.basis * fr_axis).normalized()
				var dr_w := ((sample.skin[fr_p.ids[j]] as Transform3D).basis * fr_axis).normalized()
				c_pfr = maxf(c_pfr, rad_to_deg(armor._outward_pitch_rad(ax_w, dr_w, pf.basis.x.normalized(), 1.0)))
			if f > 0 and f_dfr > 15.0:
				c_gt15 += 1
			var cur_bk: Array[Quaternion] = []
			for j in (bk_p.ids as PackedInt32Array).size():
				var q_bj := (pb_q_inv * (sample.skin[bk_p.ids[j]] as Transform3D).basis.orthonormalized().get_rotation_quaternion()).normalized()
				cur_bk.append(q_bj)
				if f > 0:
					c_dbk = maxf(c_dbk, rad_to_deg(prev_bk[j].angle_to(q_bj)))
			# 뿌리 본과 끝단 본 사이의 전체 호(arc) 굽힘 각도를 기록해 철판 퇴화를 감지한다.
			if cur_fr.size() >= 2:
				c_fr_arc = maxf(c_fr_arc, rad_to_deg(cur_fr[0].angle_to(cur_fr[-1])))
			if cur_bk.size() >= 2:
				c_bk_arc = maxf(c_bk_arc, rad_to_deg(cur_bk[0].angle_to(cur_bk[-1])))
			prev_fr = cur_fr
			prev_bk = cur_bk
			var rshift_mm := ((sample.skin[fr_p.ids[0]] as Transform3D) * fr_bind[1]).distance_to(pf * fr_bind[1]) * 1000.0
			c_rshift = maxf(c_rshift, rshift_mm)
			var exact_legs: Array = armor._build_loincloth_leg_shapes(actor, 0.0)
			res.zero_wind_active_pen = int(res.zero_wind_active_pen) + int(_check_verts_vs_legs(sample.skin, fr_active_verts, exact_legs).pen) + int(_check_verts_vs_legs(sample.skin, bk_verts, exact_legs).pen)
		if clip == 0:
			res.idle_max_dfr = c_dfr; res.idle_max_dbk = c_dbk; res.idle_max_pfr = c_pfr; res.idle_max_rshift_mm = c_rshift; res.idle_fr_arc_deg = c_fr_arc
		elif clip == 1:
			res.sprint_max_dfr = c_dfr; res.sprint_frames_gt_15 = c_gt15; res.sprint_max_dbk = c_dbk; res.sprint_max_rshift_mm = c_rshift; res.sprint_fr_arc_deg = c_fr_arc; res.sprint_bk_arc_deg = c_bk_arc
		else:
			res.attack_max_dfr = c_dfr; res.attack_max_dbk = c_dbk; res.attack_fr_arc_deg = c_fr_arc
	res["ok"] = (res.idle_max_dfr <= 3.5) and (res.idle_max_dbk <= 3.0) and (res.idle_max_pfr <= 40.0) \
		and (res.idle_max_rshift_mm <= 0.1) and (res.sprint_max_dfr <= 30.0) and (int(res.sprint_frames_gt_15) <= 8) \
		and (res.sprint_max_rshift_mm <= 0.1) and (res.attack_max_dfr <= 14.0) and (int(res.zero_wind_active_pen) == 0) \
		and (res.idle_fr_arc_deg >= 8.0) and (res.sprint_fr_arc_deg >= 25.0) and (res.attack_fr_arc_deg >= 14.0)
	return res

# 바인드 휴지 자세에서 로인클로스 앞/뒤 판이 외곽(+Z / -Z)으로 몇 도 회전해 있는지 측정한다.
func _measure_loincloth_rest_standoff(data_dir: String) -> Dictionary:
	var solver := Live.new()
	solver.segments = 4
	solver.bone_mode = true
	if not solver.configure("countess_shogun", data_dir):
		return {"rest_fr_deg": -1.0, "rest_bk_deg": -1.0}
	var actor: RefCounted = solver.model
	var armor = solver.armor
	actor._build_rest_pose()
	actor.sim_points = actor.sim_rest.duplicate()
	actor.active_shapes = []
	armor.step(actor, Vector3.ZERO, 0.0, true)
	var out := {"rest_fr_deg": -1.0, "rest_bk_deg": -1.0}
	for panel in armor.panels:
		if not bool(panel.get("is_loincloth", false)):
			continue
		var pid := str(panel.get("panel_id", ""))
		var out_sign := float(panel.get("outward_sign", 1.0))
		var bind_rest: PackedVector3Array = panel.get("bind_rest", panel.rest)
		var axis := bind_rest[1].direction_to(bind_rest[4])
		var root_xf: Transform3D = armor.skin[panel.ids[0]]
		var dir := (root_xf.basis * axis).normalized()
		var deg := rad_to_deg(armor._outward_pitch_rad(axis, dir, Vector3.RIGHT, out_sign))
		if pid == "loincloth_fr":
			out.rest_fr_deg = deg
		elif pid == "loincloth_bk":
			out.rest_bk_deg = deg
	return out

# 실제 렌더 메시(M01_lowerbody)의 모든 로인클로스 정점(fr 1,041 / bk 1,050)과 해부학 다리 캡슐 간 거리를 계측한다.
func _collect_loincloth_verts(actor: RefCounted, ids: PackedInt32Array) -> Array:
	var id_set := {}
	for bi in ids:
		id_set[int(bi)] = true
	var out: Array = []
	for sec in actor.sections:
		var verts: PackedVector3Array = sec.vertices
		var bones: PackedInt32Array = sec.bones
		var weights: PackedFloat32Array = sec.weights
		for vi in verts.size():
			var base := vi * 4
			var tot := 0.0
			for k in 4:
				if id_set.has(int(bones[base + k])) and float(weights[base + k]) > 0.0:
					tot += float(weights[base + k])
			if tot > 0.25:
				out.append({
					"pos": verts[vi],
					"b": [int(bones[base]), int(bones[base + 1]), int(bones[base + 2]), int(bones[base + 3])],
					"w": [float(weights[base]), float(weights[base + 1]), float(weights[base + 2]), float(weights[base + 3])],
				})
	return out

func _check_verts_vs_legs(skin: Array, lc_verts: Array, leg_shapes: Array) -> Dictionary:
	var pen := 0
	var min_mm := INF
	for item in lc_verts:
		var v: Vector3 = item.pos
		var bs: Array = item.b
		var ws: Array = item.w
		var p := Vector3.ZERO
		for k in 4:
			var wk := float(ws[k])
			if wk > 0.0:
				p += (skin[int(bs[k])] as Transform3D) * v * wk
		for sh in leg_shapes:
			var a: Vector3 = sh[0]
			var b: Vector3 = sh[1]
			var ra: float = float(sh[2])
			var rb: float = float(sh[3])
			var ab := b - a
			var ab2 := ab.length_squared()
			var t := clampf((p - a).dot(ab) / ab2, 0.0, 1.0) if ab2 > 1e-10 else 0.0
			var c := a + ab * t
			var r := ra + (rb - ra) * t
			var sd_mm := (p.distance_to(c) - r) * 1000.0
			min_mm = minf(min_mm, sd_mm)
			if sd_mm < 0.0:
				pen += 1
				break
	return {"pen": pen, "min_mm": min_mm if min_mm < 1e8 else 0.0}

# 3개 클립 x 74프레임 + 강한 횡풍/역풍 스트레스 시나리오로 패널별 기하 간격과 연산 시간을 측정한다.
func _run_suite(data_dir: String, layered_on: bool) -> Dictionary:
	var solver := Live.new()
	solver.segments = 4
	solver.bone_mode = true
	if not solver.configure("countess_shogun", data_dir):
		return {}
	var actor: RefCounted = solver.model
	var armor = solver.armor
	armor.set_layered_enabled(layered_on)

	var by_id := {}
	var fr_verts: Array = []
	var fr_active_verts: Array = []
	var bk_verts: Array = []
	for p in armor.panels:
		var pid := str(p.get("panel_id", ""))
		by_id[pid] = p
		if pid == "loincloth_fr":
			fr_verts = _collect_loincloth_verts(actor, p.ids)
			# 충돌 활성 세그먼트(seg >= 1: loincloth_fr_SHOGUN_03..06) 정점을 분리 집계한다.
			fr_active_verts = _collect_loincloth_verts(actor, (p.ids as PackedInt32Array).slice(2))
		elif pid == "loincloth_bk":
			bk_verts = _collect_loincloth_verts(actor, p.ids)

	# 스트레스 풍향: 허리/어깨 외곽 패널을 내곽 방향으로 밀어 넣는 강한 횡풍/역풍을 클립별로 인가.
	var winds := [
		Vector3(0.0, 0.0, 10.0),   # clip 0: 정면 역풍 (앞/뒤/태슬 스트레스)
		Vector3(-12.0, 0.0, 6.0),  # clip 1: 우측 횡풍 + 역풍
		Vector3(12.0, 0.0, -6.0),  # clip 2: 좌측 횡풍 + 배면풍
	]
	var panel_us_sum := 0.0
	var total_us_sum := 0.0
	var layered_ns_sum := 0.0
	var frames_measured := 0
	var links := 0
	var corrections := 0
	var pre_inv := 0
	var post_inv := 0
	var pre_min_mm := INF
	var post_min_mm := INF
	var geo_inv := 0
	var geo_min_mm := INF
	var hinge_deg := 0.0
	var armor_deg := 0.0
	var max_fr_deg := 0.0
	var max_bk_deg := 0.0
	var max_fr_world_deg := 0.0
	var max_fr_root_deg := 0.0
	var fr_leg_pen := 0
	var fr_leg_min_mm := INF
	var fr_active_leg_pen := 0
	var fr_active_min_mm := INF
	var bk_leg_pen := 0
	var bk_leg_min_mm := INF
	var bad_xf := 0
	var by_panel := {}

	for clip in 3:
		solver.wind = winds[clip]
		for f in 74:
			var t0 := Time.get_ticks_usec()
			var sample := solver.step(clip, f, f == 0)
			var step_us := float(Time.get_ticks_usec() - t0)
			if sample.is_empty():
				return {}
			if f == 0:
				continue
			frames_measured += 1
			panel_us_sum += armor.solve_us
			total_us_sum += step_us
			var lt: Dictionary = armor.get_layered_telemetry()
			links = maxi(links, int(lt.get("links", 0)))
			corrections += int(lt.get("corrections", 0))
			pre_inv += int(lt.get("pre_inversions", 0))
			post_inv += int(lt.get("post_inversions", 0))
			layered_ns_sum += float(lt.get("solve_ns", 0))
			if int(lt.get("links", 0)) > 0:
				pre_min_mm = minf(pre_min_mm, float(lt.get("pre_min_gap_mm", 0.0)))
				post_min_mm = minf(post_min_mm, float(lt.get("min_gap_mm", 0.0)))

			# 각 패널 본 변환 정규직교/각도 제한 검수 (고정 갑옷 vs 로인클로스 분리 집계)
			for panel in armor.panels:
				var is_lc := bool(panel.get("is_loincloth", false))
				var pid := str(panel.get("panel_id", ""))
				var parent: Transform3D = sample.skin[panel.parent]
				var prev := parent
				var bind_rest: PackedVector3Array = panel.get("bind_rest", panel.rest)
				var bind_axis := bind_rest[1].direction_to(bind_rest[4])
				for j in panel.ids.size():
					var xf: Transform3D = sample.skin[panel.ids[j]]
					if not xf.is_finite() or absf(xf.basis.determinant() - 1.0) > 0.001:
						bad_xf += 1
					if is_lc:
						var lang := rad_to_deg(parent.basis.get_rotation_quaternion().angle_to(xf.basis.get_rotation_quaternion()))
						if pid == "loincloth_fr":
							max_fr_deg = maxf(max_fr_deg, lang)
							if j == 0:
								max_fr_root_deg = maxf(max_fr_root_deg, lang)
							var wdir := (xf.basis * bind_axis).normalized()
							var welev := rad_to_deg(acos(clampf(wdir.dot(Vector3.DOWN), -1.0, 1.0)))
							max_fr_world_deg = maxf(max_fr_world_deg, welev)
						elif pid == "loincloth_bk":
							max_bk_deg = maxf(max_bk_deg, lang)
					elif panel.kind == "armor":
						var ang := rad_to_deg(parent.basis.get_rotation_quaternion().angle_to(xf.basis.get_rotation_quaternion()))
						armor_deg = maxf(armor_deg, ang)
						if j > 0:
							var h := rad_to_deg(prev.basis.get_rotation_quaternion().angle_to(xf.basis.get_rotation_quaternion()))
							hinge_deg = maxf(hinge_deg, h)
					prev = xf

			# 전수 실제 렌더 메시 정점 vs 다리 해부학 캡슐(pad=0.0, 실제 피부 표면) 겹침 검사
			var exact_legs: Array = armor._build_loincloth_leg_shapes(actor, 0.0)
			var fr_chk := _check_verts_vs_legs(sample.skin, fr_verts, exact_legs)
			var fr_act_chk := _check_verts_vs_legs(sample.skin, fr_active_verts, exact_legs)
			var bk_chk := _check_verts_vs_legs(sample.skin, bk_verts, exact_legs)
			fr_leg_pen += int(fr_chk.pen)
			fr_leg_min_mm = minf(fr_leg_min_mm, float(fr_chk.min_mm))
			fr_active_leg_pen += int(fr_act_chk.pen)
			fr_active_min_mm = minf(fr_active_min_mm, float(fr_act_chk.min_mm))
			bk_leg_pen += int(bk_chk.pen)
			bk_leg_min_mm = minf(bk_leg_min_mm, float(bk_chk.min_mm))

			# 독립 기하 검사: 바인딩된 7개 외곽 패널의 휴지 바인딩 기준 실제 부호 법선 간격 계측.
			var p_info: Dictionary = _measure_shogun_geo(armor, actor, by_id)
			geo_inv += int(p_info.inv)
			geo_min_mm = minf(geo_min_mm, float(p_info.min_mm))
			for pk in p_info.panels:
				var cur_p: Dictionary = by_panel.get(pk, {"inv": 0, "min_mm": 9999.0})
				cur_p.inv = int(cur_p.inv) + int(p_info.panels[pk].inv)
				cur_p.min_mm = minf(float(cur_p.min_mm), float(p_info.panels[pk].min_mm))
				by_panel[pk] = cur_p

	return {
		"avg_panel_us": panel_us_sum / maxf(1.0, float(frames_measured)),
		"avg_total_us": total_us_sum / maxf(1.0, float(frames_measured)),
		"avg_layered_ns": layered_ns_sum / maxf(1.0, float(frames_measured)),
		"links": links,
		"corrections": corrections,
		"pre_inv": pre_inv,
		"post_inv": post_inv,
		"pre_min_mm": pre_min_mm if pre_min_mm < 1e8 else 0.0,
		"post_min_mm": post_min_mm if post_min_mm < 1e8 else 0.0,
		"geo_inv": geo_inv,
		"geo_min_mm": geo_min_mm if geo_min_mm < 1e8 else 0.0,
		"hinge_deg": hinge_deg,
		"armor_deg": armor_deg,
		"bad_xf": bad_xf,
		"by_panel": by_panel,
		"loincloth_qa": {
			"max_fr_deg": max_fr_deg,
			"max_bk_deg": max_bk_deg,
			"max_fr_world_deg": max_fr_world_deg,
			"max_fr_root_deg": max_fr_root_deg,
			"fr_leg_pen": fr_leg_pen,
			"fr_leg_min_mm": fr_leg_min_mm if fr_leg_min_mm < 1e8 else 0.0,
			"fr_active_leg_pen": fr_active_leg_pen,
			"fr_active_min_mm": fr_active_min_mm if fr_active_min_mm < 1e8 else 0.0,
			"bk_leg_pen": bk_leg_pen,
			"bk_leg_min_mm": bk_leg_min_mm if bk_leg_min_mm < 1e8 else 0.0,
		},
	}

# 동일 척도로 OFF/ON 모두의 실제 내곽 삼각형 대비 외곽 입자 최소 부호 간격 및 관통 수를 계산한다.
func _measure_shogun_geo(armor, actor: RefCounted, by_id: Dictionary) -> Dictionary:
	var inv_total := 0
	var min_mm_total := INF
	var out_panels := {}
	for panel in armor.panels:
		var lsrc := str(panel.get("layered_source", ""))
		if lsrc == "":
			continue
		var pid := str(panel.get("panel_id", ""))
		var hint: Vector3 = panel.get("layered_hint", Vector3.ZERO)
		var max_bind_m := float((panel.get("layered_options", {}) as Dictionary).get("maxBindDistCm", 14.0)) * 0.01
		var ref_pts: PackedVector3Array
		var ref_rest: PackedVector3Array
		var ref_tris: PackedInt32Array
		if lsrc == "waist":
			ref_pts = actor.sim_points
			ref_rest = actor.sim_rest
			ref_tris = actor.sim_indices
		elif by_id.has(lsrc):
			var rp: Dictionary = by_id[lsrc]
			ref_pts = rp.points
			ref_rest = rp.rest
			ref_tris = Cloth.grid_indices(3, int(rp.divisions) + 1)
		else:
			continue

		var p_rest: PackedVector3Array = panel.rest
		var p_pts: PackedVector3Array = panel.points
		var p_mask: PackedFloat32Array = panel.mask
		var p_inv := 0
		var p_min := INF
		for i in p_pts.size():
			if p_mask[i] <= 0.0:
				continue
			# 휴지 자세에서 가장 가까운 내곽 삼각형 페어링(ON/OFF 완전히 동일한 링크 쌍 비교).
			var best_d2 := max_bind_m * max_bind_m
			var best_tri := -1
			var best_sign := 1.0
			var best_bary := Vector3(1, 0, 0)
			for k in range(0, ref_tris.size(), 3):
				var i0 := ref_tris[k]; var i1 := ref_tris[k + 1]; var i2 := ref_tris[k + 2]
				var a := ref_rest[i0]; var b := ref_rest[i1]; var c := ref_rest[i2]
				var fn := (b - a).cross(c - a)
				if fn.length_squared() <= 1e-12:
					continue
				var unit_n := fn.normalized()
				var q: Dictionary = _closest_pt_bary(p_rest[i], a, b, c)
				var diff: Vector3 = p_rest[i] - (q.p as Vector3)
				var d2: float = diff.length_squared()
				if d2 >= best_d2:
					continue
				# hint가 영벡터이면 휴지 자세(p_rest - q)가 놓인 쪽을 외곽으로 자동 정렬한다(C++ 바인딩과 동일 규칙).
				var has_hint := hint.length_squared() > 1e-8
				var sgn := (1.0 if unit_n.dot(hint) >= 0.0 else -1.0) if has_hint else (1.0 if diff.dot(unit_n) >= 0.0 else -1.0)
				var rg: float = diff.dot(unit_n * sgn)
				if has_hint and rg < -max_bind_m * 0.5:
					continue
				best_d2 = d2
				best_tri = k
				best_sign = sgn
				best_bary = q.b as Vector3
			if best_tri < 0:
				continue
			var a_l := ref_pts[ref_tris[best_tri]]
			var b_l := ref_pts[ref_tris[best_tri + 1]]
			var c_l := ref_pts[ref_tris[best_tri + 2]]
			var fn_l := (b_l - a_l).cross(c_l - a_l)
			if fn_l.length_squared() <= 1e-12:
				continue
			var q_l := a_l * best_bary.x + b_l * best_bary.y + c_l * best_bary.z
			var n_l := fn_l.normalized() * best_sign
			var g_mm := (p_pts[i] - q_l).dot(n_l) * 1000.0
			p_min = minf(p_min, g_mm)
			if g_mm < -0.1:
				p_inv += 1
		var pm := p_min if p_min < 1e8 else 0.0
		out_panels[pid] = {"inv": p_inv, "min_mm": snappedf(pm, 0.01)}
		inv_total += p_inv
		min_mm_total = minf(min_mm_total, p_min)
	return {"inv": inv_total, "min_mm": min_mm_total if min_mm_total < 1e8 else 0.0, "panels": out_panels}

static func _closest_pt_bary(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Dictionary:
	var ab := b - a
	var ac := c - a
	var ap := p - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return {"p": a, "b": Vector3(1, 0, 0)}
	var bp := p - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return {"p": b, "b": Vector3(0, 1, 0)}
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		var v := d1 / (d1 - d3)
		return {"p": a + ab * v, "b": Vector3(1.0 - v, v, 0)}
	var cp := p - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return {"p": c, "b": Vector3(0, 0, 1)}
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		var w := d2 / (d2 - d6)
		return {"p": a + ac * w, "b": Vector3(1.0 - w, 0, w)}
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		var w2 := (d4 - d3) / ((d4 - d3) + (d5 - d6))
		return {"p": b + (c - b) * w2, "b": Vector3(0, 1.0 - w2, w2)}
	var denom := 1.0 / (va + vb + vc)
	var v_f := vb * denom
	var w_f := vc * denom
	return {"p": a + ab * v_f + ac * w_f, "b": Vector3(1.0 - v_f - w_f, v_f, w_f)}
