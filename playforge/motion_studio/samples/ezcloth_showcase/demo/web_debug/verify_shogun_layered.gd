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

	var ok_layered: bool = (res_on.links > 0) and (res_on.post_inv == 0) and (res_on.bad_xf == 0) \
		and (res_on.geo_inv <= res_off.geo_inv)
	print("SHOGUN_LAYERED_VERIFY ok=", ok_layered, " ok_layered=", ok_layered)
	quit(0 if ok_layered else 1)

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
	for p in armor.panels:
		var pid := str(p.get("panel_id", ""))
		by_id[pid] = p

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

			# Panel output transforms are checked for finite orthonormal mappings.
			for panel in armor.panels:
				for bone_id in panel.ids:
					var panel_xf: Transform3D = sample.skin[bone_id]
					if not panel_xf.is_finite() or absf(panel_xf.basis.determinant() - 1.0) > 0.001:
						bad_xf += 1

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
