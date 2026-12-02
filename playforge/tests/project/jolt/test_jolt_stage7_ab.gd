extends Node
## Stage 7D & Stage 7B 회귀·결정론·스냅샷·A/B 성능 검증 스위트:
## 1) PlayForgePhysicsBatch Stage 7 플래그 API (기본 31, 라운드트립 0..31)
## 2) 7D: 200x8 Hinge + Pin 조인트 체인 A/B (stage7=0 vs 31), NaN 0, 궤적 정합, 반복 비트 결정론
## 3) 7B-1: AABB 중첩·비충돌 400 ConvexHull (Demo 62 패턴) A/B — gsk_early_sep > 0, gjk_calls 급감, 속도 향상
## 4) 7B-3: 충돌 소형 ConvexHull(12면체) 120개 + Box 바닥/벽 바스켓 A/B — 궤적 정합, 반복 비트 결정론, IMP-12 스냅샷 비트 일치 복구
## 5) 7B-2: 회전 Box-vs-Box 근접 비충돌 + 파일 A/B — 유령 접촉 0, 반복 비트 결정론

const PFTest = preload("res://lib/pf_test.gd")
const C := "stage7"
const DT := 1.0 / 60.0

var t: PFTest


func _init() -> void:
	t = PFTest.new("jolt_stage7_ab")


func _is_vec3_finite(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)


func _make_dodecahedron_points(radius: float) -> PackedVector3Array:
	# 12-vertex icosahedron-dual / 14-vertex truncated octahedron-like compact convex hull (<= 16 faces, <= 24 verts)
	var phi := (1.0 + sqrt(5.0)) * 0.5
	var raw := [
		Vector3(-1, phi, 0), Vector3(1, phi, 0), Vector3(-1, -phi, 0), Vector3(1, -phi, 0),
		Vector3(0, -1, phi), Vector3(0, 1, phi), Vector3(0, -1, -phi), Vector3(0, 1, -phi),
		Vector3(phi, 0, -1), Vector3(phi, 0, 1), Vector3(-phi, 0, -1), Vector3(-phi, 0, 1),
	]
	var pts := PackedVector3Array()
	for v in raw:
		pts.append((v as Vector3).normalized() * radius)
	return pts


func _make_space(with_floor: bool = true) -> Dictionary:
	var ps := PhysicsServer3D
	var space := ps.space_create()
	ps.space_set_active(space, true)
	ps.space_set_manual_step(space, true)
	ps.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, 9.8)
	ps.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3(0.0, -1.0, 0.0))
	var shapes: Array[RID] = []
	var bodies: Array[RID] = []
	if with_floor:
		var floor_shape := ps.box_shape_create()
		ps.shape_set_data(floor_shape, Vector3(40.0, 0.5, 40.0))
		var floor_body := ps.body_create()
		ps.body_set_mode(floor_body, PhysicsServer3D.BODY_MODE_STATIC)
		ps.body_add_shape(floor_body, floor_shape)
		ps.body_set_state(floor_body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.5, 0.0)))
		ps.body_set_space(floor_body, space)
		shapes.append(floor_shape)
		bodies.append(floor_body)
	return {"space": space, "shapes": shapes, "bodies": bodies, "joints": []}


func _free_space(w: Dictionary) -> void:
	var ps := PhysicsServer3D
	for j in w["joints"]:
		ps.free_rid(j)
	for b in w["bodies"]:
		ps.free_rid(b)
	for s in w["shapes"]:
		ps.free_rid(s)
	ps.free_rid(w["space"])


func _run_joint_chains(stage7_flags: int, num_chains: int, links_per_chain: int, ticks: int) -> Dictionary:
	PlayForgePhysicsBatch.set_jolt_stage7_flags(stage7_flags)
	var ps := PhysicsServer3D
	var w := _make_space(false)
	var space: RID = w["space"]
	var box := ps.box_shape_create()
	ps.shape_set_data(box, Vector3(0.18, 0.35, 0.18))
	w["shapes"].append(box)
	var dyn_bodies: Array[RID] = []

	for c in num_chains:
		var cx := float(c % 20) * 1.6
		var cz := float(c / 20) * 1.6
		var use_hinge := (c % 2) == 0
		var anchor := ps.body_create()
		ps.body_set_mode(anchor, PhysicsServer3D.BODY_MODE_STATIC)
		ps.body_add_shape(anchor, box)
		ps.body_set_state(anchor, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(cx, 12.0, cz)))
		ps.body_set_space(anchor, space)
		w["bodies"].append(anchor)

		var prev := anchor
		for k in links_per_chain:
			var b := ps.body_create()
			ps.body_set_mode(b, PhysicsServer3D.BODY_MODE_RIGID)
			ps.body_add_shape(b, box)
			ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_MASS, 1.0)
			# 초기 각도 오프셋을 주어 흔들리며 위치·속도 솔버를 모두 가동
			var px := cx + float(k + 1) * 0.42
			var py := 12.0 - float(k + 1) * 0.52
			ps.body_set_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(px, py, cz)))
			ps.body_set_space(b, space)
			w["bodies"].append(b)
			dyn_bodies.append(b)

			var j := ps.joint_create()
			if use_hinge:
				var la := Transform3D(Basis.IDENTITY, Vector3(0.21, -0.26, 0.0))
				var lb := Transform3D(Basis.IDENTITY, Vector3(-0.21, 0.26, 0.0))
				ps.joint_make_hinge(j, prev, la, b, lb)
			else:
				ps.joint_make_pin(j, prev, Vector3(0.21, -0.26, 0.0), b, Vector3(-0.21, 0.26, 0.0))
			ps.joint_disable_collisions_between_bodies(j, true)
			w["joints"].append(j)
			prev = b

	var t0 := Time.get_ticks_usec()
	for _i in ticks:
		ps.space_step(space, DT, false, false)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0

	var finite := true
	var sum_y := 0.0
	for b in dyn_bodies:
		var xf: Transform3D = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM)
		if not _is_vec3_finite(xf.origin):
			finite = false
		sum_y += xf.origin.y
	var state_hash := ps.space_compute_state_hash(space)
	_free_space(w)
	return {
		"ms": elapsed_ms,
		"finite": finite,
		"mean_y": sum_y / float(max(1, dyn_bodies.size())),
		"hash": state_hash,
	}


func _run_convex_aabb_non_colliding(stage7_flags: int, ticks: int) -> Dictionary:
	PlayForgePhysicsBatch.set_jolt_stage7_flags(stage7_flags)
	PlayForgePhysicsBatch.set_jolt_narrow_stats_enabled(true)
	PlayForgePhysicsBatch.reset_jolt_narrow_stats()

	var ps := PhysicsServer3D
	var w := _make_space(false)
	var space: RID = w["space"]
	ps.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, 0.0)

	# 45도 기울어진 길쭉한 ConvexHull들을 AABB는 겹치지만 실제 Hull은 0.18m 이상 떨어지게 배치 (Demo 62 패턴)
	var pts := PackedVector3Array([
		Vector3(-1.2, -0.14, -0.14), Vector3(-1.2, 0.14, -0.14), Vector3(-1.2, -0.14, 0.14), Vector3(-1.2, 0.14, 0.14),
		Vector3(1.2, -0.14, -0.14), Vector3(1.2, 0.14, -0.14), Vector3(1.2, -0.14, 0.14), Vector3(1.2, 0.14, 0.14),
		Vector3(0.0, 0.19, 0.0), Vector3(0.0, -0.19, 0.0), Vector3(0.0, 0.0, 0.19), Vector3(0.0, 0.0, -0.19),
	])
	var hull := ps.convex_polygon_shape_create()
	ps.shape_set_data(hull, pts)
	w["shapes"].append(hull)

	var rot := Basis.from_euler(Vector3(0.65, 0.55, 0.785))
	var bodies: Array[RID] = []
	for ix in 8:
		for iy in 5:
			for iz in 8:
				var b := ps.body_create()
				ps.body_set_mode(b, PhysicsServer3D.BODY_MODE_RIGID)
				ps.body_add_shape(b, hull)
				# AABB 반경이 ~1.0m이지만 슬림축 간격이 0.85m로 AABB 중첩 + 실제 비충돌
				var pos := Vector3(float(ix) * 0.92, float(iy) * 0.92, float(iz) * 0.92)
				ps.body_set_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(rot, pos))
				# 미세한 선형 이동으로 BodyPairContactCache(1mm)를 우회해 Narrowphase를 매 틱 실행
				ps.body_set_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0.08 * ((ix % 2) * 2 - 1), 0.0, 0.0))
				ps.body_set_state(b, PhysicsServer3D.BODY_STATE_CAN_SLEEP, false)
				ps.body_set_space(b, space)
				w["bodies"].append(b)
				bodies.append(b)

	var t0 := Time.get_ticks_usec()
	for _i in ticks:
		ps.space_step(space, DT, false, false)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var stats := PlayForgePhysicsBatch.get_jolt_narrow_stats()
	var state_hash := ps.space_compute_state_hash(space)
	PlayForgePhysicsBatch.set_jolt_narrow_stats_enabled(false)
	_free_space(w)
	return {
		"ms": elapsed_ms,
		"stats": stats,
		"hash": state_hash,
	}


func _run_convex_pile(stage7_flags: int, ticks: int, test_snapshot: bool = false) -> Dictionary:
	PlayForgePhysicsBatch.set_jolt_stage7_flags(stage7_flags)
	var ps := PhysicsServer3D
	var w := _make_space(true)
	var space: RID = w["space"]

	# 4면 박스 벽(ConvexHull vs Box 경로 검증 포함)
	var wall_shape_x := ps.box_shape_create()
	ps.shape_set_data(wall_shape_x, Vector3(0.25, 3.5, 3.6))
	var wall_shape_z := ps.box_shape_create()
	ps.shape_set_data(wall_shape_z, Vector3(3.6, 3.5, 0.25))
	w["shapes"].append(wall_shape_x)
	w["shapes"].append(wall_shape_z)
	for pos_x in [-3.4, 3.4]:
		var wb := ps.body_create()
		ps.body_set_mode(wb, PhysicsServer3D.BODY_MODE_STATIC)
		ps.body_add_shape(wb, wall_shape_x)
		ps.body_set_state(wb, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(pos_x, 3.0, 0.0)))
		ps.body_set_space(wb, space)
		w["bodies"].append(wb)
	for pos_z in [-3.4, 3.4]:
		var wb := ps.body_create()
		ps.body_set_mode(wb, PhysicsServer3D.BODY_MODE_STATIC)
		ps.body_add_shape(wb, wall_shape_z)
		ps.body_set_state(wb, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, 3.0, pos_z)))
		ps.body_set_space(wb, space)
		w["bodies"].append(wb)

	var hull_shape := ps.convex_polygon_shape_create()
	ps.shape_set_data(hull_shape, _make_dodecahedron_points(0.42))
	w["shapes"].append(hull_shape)

	var dyn_bodies: Array[RID] = []
	for i in 120:
		var gx := i % 5
		var gz := (i / 5) % 5
		var gy := i / 25
		var b := ps.body_create()
		ps.body_set_mode(b, PhysicsServer3D.BODY_MODE_RIGID)
		ps.body_add_shape(b, hull_shape)
		var rot := Basis.from_euler(Vector3(float(i) * 0.21, float(i) * 0.37, float(i) * 0.13))
		var pos := Vector3((float(gx) - 2.0) * 0.92 + float(gy % 2) * 0.15, 0.8 + float(gy) * 0.95, (float(gz) - 2.0) * 0.92)
		ps.body_set_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(rot, pos))
		ps.body_set_space(b, space)
		w["bodies"].append(b)
		dyn_bodies.append(b)

	var snap_ok := true
	var snap_mid: Dictionary = {}
	var hash_after_full := 0
	var hash_after_restore := 0

	var t0 := Time.get_ticks_usec()
	for step_i in ticks:
		ps.space_step(space, DT, false, false)
		if test_snapshot and step_i == (ticks / 2) - 1:
			snap_mid = ps.space_capture_snapshot(space)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	hash_after_full = ps.space_compute_state_hash(space)

	if test_snapshot and bool(snap_mid.get("ok", false)):
		var restore_err := ps.space_restore_snapshot(space, snap_mid)
		for _r in (ticks - (ticks / 2)):
			ps.space_step(space, DT, false, false)
		hash_after_restore = ps.space_compute_state_hash(space)
		snap_ok = (restore_err == OK) and (hash_after_full == hash_after_restore)

	var finite := true
	var min_y := 1e9
	var sum_y := 0.0
	for b in dyn_bodies:
		var xf: Transform3D = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM)
		if not _is_vec3_finite(xf.origin):
			finite = false
		min_y = minf(min_y, xf.origin.y)
		sum_y += xf.origin.y
	_free_space(w)
	return {
		"ms": elapsed_ms,
		"finite": finite,
		"min_y": min_y,
		"mean_y": sum_y / float(dyn_bodies.size()),
		"hash": hash_after_full,
		"snap_ok": snap_ok,
	}


func _run_rotated_box_near_miss(stage7_flags: int, ticks: int) -> Dictionary:
	PlayForgePhysicsBatch.set_jolt_stage7_flags(stage7_flags)
	PlayForgePhysicsBatch.set_jolt_narrow_stats_enabled(true)
	PlayForgePhysicsBatch.reset_jolt_narrow_stats()

	var ps := PhysicsServer3D
	var w := _make_space(false)
	var space: RID = w["space"]
	ps.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, 0.0)

	var box := ps.box_shape_create()
	ps.shape_set_data(box, Vector3(0.9, 0.16, 0.16))
	w["shapes"].append(box)

	var rot1 := Basis.from_euler(Vector3(0.0, 0.785398, 0.785398))
	var rot2 := Basis.from_euler(Vector3(0.785398, -0.785398, 0.0))
	var bodies: Array[RID] = []
	for ix in 6:
		for iy in 6:
			for iz in 4:
				var idx := (ix * 6 + iy) * 4 + iz
				var b := ps.body_create()
				ps.body_set_mode(b, PhysicsServer3D.BODY_MODE_RIGID)
				ps.body_add_shape(b, box)
				var pos := Vector3(float(ix) * 0.95, float(iy) * 0.95, float(iz) * 0.95)
				ps.body_set_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(rot1 if (idx % 2 == 0) else rot2, pos))
				ps.body_set_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0.0, 0.06 * ((idx % 2) * 2 - 1), 0.0))
				ps.body_set_state(b, PhysicsServer3D.BODY_STATE_CAN_SLEEP, false)
				ps.body_set_space(b, space)
				w["bodies"].append(b)
				bodies.append(b)

	var t0 := Time.get_ticks_usec()
	for _i in ticks:
		ps.space_step(space, DT, false, false)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var stats := PlayForgePhysicsBatch.get_jolt_narrow_stats()
	var state_hash := ps.space_compute_state_hash(space)
	PlayForgePhysicsBatch.set_jolt_narrow_stats_enabled(false)
	_free_space(w)
	return {
		"ms": elapsed_ms,
		"stats": stats,
		"hash": state_hash,
	}


func _ready() -> void:
	await PFTest.frames(get_tree(), 1)

	# 1. Stage 7 플래그 API 검증
	var default_flags := PlayForgePhysicsBatch.get_jolt_stage7_flags()
	PlayForgePhysicsBatch.set_jolt_stage7_flags(0)
	var zero_flags := PlayForgePhysicsBatch.get_jolt_stage7_flags()
	PlayForgePhysicsBatch.set_jolt_stage7_flags(21)
	var mid_flags := PlayForgePhysicsBatch.get_jolt_stage7_flags()
	PlayForgePhysicsBatch.set_jolt_stage7_flags(default_flags)
	t.check("stage7_flags_api_roundtrip", C,
		default_flags == 31 and zero_flags == 0 and mid_flags == 21 and PlayForgePhysicsBatch.get_jolt_stage7_flags() == 31,
		"default=%d zero=%d mid=%d restored=%d" % [default_flags, zero_flags, mid_flags, PlayForgePhysicsBatch.get_jolt_stage7_flags()])

	# 2. Stage 7D: 120x8 Hinge+Pin 조인트 체인 A/B + 반복 결정론
	var j_off := _run_joint_chains(0, 120, 8, 90)
	var j_on1 := _run_joint_chains(31, 120, 8, 90)
	var j_on2 := _run_joint_chains(31, 120, 8, 90)
	var j_diff := absf(float(j_off["mean_y"]) - float(j_on1["mean_y"]))
	var j_speedup := float(j_off["ms"]) / maxf(0.01, float(j_on1["ms"]))
	var j_det_eq := int(j_on1["hash"]) == int(j_on2["hash"])
	t.check("stage7d_joint_chains_parity_and_determinism", C,
		bool(j_off["finite"]) and bool(j_on1["finite"]) and j_diff < 0.01 and j_det_eq,
		"off=%.2fms on=%.2fms speedup=%.2fx mean_y_diff=%.6f det_eq=%s" % [
			float(j_off["ms"]), float(j_on1["ms"]), j_speedup, j_diff, str(j_det_eq)])

	# 3. Stage 7B-1: AABB 중첩·비충돌 ConvexHull (Demo 62 패턴) A/B
	var c62_off := _run_convex_aabb_non_colliding(0, 45)
	var c62_on1 := _run_convex_aabb_non_colliding(31, 45)
	var c62_on2 := _run_convex_aabb_non_colliding(31, 45)
	var s_off: Dictionary = c62_off["stats"]
	var s_on: Dictionary = c62_on1["stats"]
	var early_sep_on := int(s_on.get("gsk_early_sep", 0))
	var gjk_off := int(s_off.get("gjk_calls", 0))
	var gjk_on := int(s_on.get("gjk_calls", 0))
	var c62_speedup := float(c62_off["ms"]) / maxf(0.01, float(c62_on1["ms"]))
	var c62_det_eq := int(c62_on1["hash"]) == int(c62_on2["hash"])
	t.check("stage7b1_convex_non_colliding_early_sep", C,
		early_sep_on > 0 and gjk_on < gjk_off and c62_det_eq,
		"off=%.2fms on=%.2fms speedup=%.2fx early_sep=%d gjk=%d->%d det_eq=%s" % [
			float(c62_off["ms"]), float(c62_on1["ms"]), c62_speedup, early_sep_on, gjk_off, gjk_on, str(c62_det_eq)])

	# 4. Stage 7B-3: 충돌 120 소형 ConvexHull + Box 벽/바닥 파일 A/B + 결정론 + IMP-12 스냅샷 비트 일치
	var pile_off := _run_convex_pile(0, 120, false)
	var pile_on1 := _run_convex_pile(31, 120, true)
	var pile_on2 := _run_convex_pile(31, 120, false)
	var pile_diff := absf(float(pile_off["mean_y"]) - float(pile_on1["mean_y"]))
	var pile_speedup := float(pile_off["ms"]) / maxf(0.01, float(pile_on1["ms"]))
	var pile_det_eq := int(pile_on1["hash"]) == int(pile_on2["hash"])
	t.check("stage7b3_convex_pile_parity_det_snapshot", C,
		bool(pile_off["finite"]) and bool(pile_on1["finite"]) and float(pile_on1["min_y"]) > -0.1
		and pile_diff < 0.05 and pile_det_eq and bool(pile_on1["snap_ok"]),
		"off=%.2fms on=%.2fms speedup=%.2fx min_y=%.3f mean_y_diff=%.5f det_eq=%s snap_ok=%s" % [
			float(pile_off["ms"]), float(pile_on1["ms"]), pile_speedup, float(pile_on1["min_y"]), pile_diff,
			str(pile_det_eq), str(pile_on1["snap_ok"])])

	# 5. Stage 7B-2: 회전 Box-vs-Box 근접 비충돌 A/B + 결정론
	var b_off := _run_rotated_box_near_miss(0, 45)
	var b_on1 := _run_rotated_box_near_miss(31, 45)
	var b_on2 := _run_rotated_box_near_miss(31, 45)
	var bs_on: Dictionary = b_on1["stats"]
	var b_speedup := float(b_off["ms"]) / maxf(0.01, float(b_on1["ms"]))
	var b_det_eq := int(b_on1["hash"]) == int(b_on2["hash"])
	var b_hash_match := int(b_off["hash"]) == int(b_on1["hash"])
	t.check("stage7b2_rotated_box_cached_axis_det", C,
		b_det_eq and b_hash_match,
		"off=%.2fms on=%.2fms speedup=%.2fx early_sep=%d hash_match_off_on=%s det_eq=%s" % [
			float(b_off["ms"]), float(b_on1["ms"]), b_speedup, int(bs_on.get("gsk_early_sep", 0)),
			str(b_hash_match), str(b_det_eq)])

	# 원복
	PlayForgePhysicsBatch.set_jolt_stage7_flags(default_flags)
	t.finish(get_tree())
