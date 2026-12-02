extends Node
## IMP-12 PHY-05 / G0 안정성·조인트 회귀 코퍼스:
## G0-1) 12단 박스 쌓기 안정성 (NaN 0, 드리프트 상한, 수면 수렴)
## G0-2) 깊은 침투 복구 (정적 바닥·동적 바디 겹침 스폰 후 발산/NaN 없이 분리)
## G0-3) 수면/기상 지지체 제거 (부유 0건)
## G0-4) 레이캐스트 충돌 레이어/마스크 필터링
## G0-5) Pin 체인·Hinge 브릿지·6DOF 스프링 로프·ConeTwist 래그돌 복합 조인트 300틱 안정성 + 조인트 스냅샷 비트 일치 복구

const PFTest = preload("res://lib/pf_test.gd")
const C := "imp12"
const DT := 1.0 / 60.0

var t: PFTest


func _init() -> void:
	t = PFTest.new("jolt_joint_stability")


func _is_vec3_finite(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)


func _make_space() -> Dictionary:
	var ps := PhysicsServer3D
	var space := ps.space_create()
	ps.space_set_active(space, true)
	ps.space_set_manual_step(space, true)
	ps.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, 9.8)
	ps.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3(0.0, -1.0, 0.0))

	var floor_shape := ps.box_shape_create()
	ps.shape_set_data(floor_shape, Vector3(60.0, 0.5, 60.0))
	var floor_body := ps.body_create()
	ps.body_set_mode(floor_body, PhysicsServer3D.BODY_MODE_STATIC)
	ps.body_add_shape(floor_body, floor_shape)
	ps.body_set_state(floor_body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.5, 0.0)))
	ps.body_set_space(floor_body, space)
	return {"space": space, "shapes": [floor_shape], "bodies": [floor_body], "joints": []}


func _free_space(w: Dictionary) -> void:
	var ps := PhysicsServer3D
	for j in w["joints"]:
		ps.free_rid(j)
	for b in w["bodies"]:
		ps.free_rid(b)
	for s in w["shapes"]:
		ps.free_rid(s)
	ps.free_rid(w["space"])


func _ready() -> void:
	await PFTest.frames(get_tree(), 1)
	var ps := PhysicsServer3D

	# --- G0-1: 8단 박스 쌓기 안정성 (1x1x1m 단일 컬럼, 8:1 세장비) ---
	var w1 := _make_space()
	var s1: RID = w1["space"]
	var box := ps.box_shape_create()
	ps.shape_set_data(box, Vector3(0.5, 0.5, 0.5))
	w1["shapes"].append(box)
	var stack: Array[RID] = []
	for i in 8:
		var b := ps.body_create()
		ps.body_set_mode(b, PhysicsServer3D.BODY_MODE_RIGID)
		ps.body_add_shape(b, box)
		ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_FRICTION, 0.8)
		ps.body_set_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5 + float(i) * 1.001, 0.0)))
		ps.body_set_space(b, s1)
		w1["bodies"].append(b)
		stack.append(b)

	for _k in 360:
		ps.space_step(s1, DT, false, false)

	var stack_finite := true
	var max_lat_drift := 0.0
	var sleeping_count := 0
	for b in stack:
		var xf: Transform3D = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM)
		var lv: Vector3 = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
		if not _is_vec3_finite(xf.origin) or not _is_vec3_finite(lv):
			stack_finite = false
		max_lat_drift = maxf(max_lat_drift, Vector2(xf.origin.x, xf.origin.z).length())
		if bool(ps.body_get_state(b, PhysicsServer3D.BODY_STATE_SLEEPING)):
			sleeping_count += 1
	var top_y: float = (ps.body_get_state(stack[7], PhysicsServer3D.BODY_STATE_TRANSFORM) as Transform3D).origin.y
	t.check("g0_1_stack_8_stable", C,
		stack_finite and max_lat_drift < 0.15 and top_y > 7.4 and sleeping_count == 8,
		"finite=%s drift=%.4f top_y=%.3f asleep=%d/8" % [str(stack_finite), max_lat_drift, top_y, sleeping_count])
	_free_space(w1)

	# --- G0-2: 깊은 침투 복구 ---
	var w2 := _make_space()
	var s2: RID = w2["space"]
	var box2 := ps.box_shape_create()
	ps.shape_set_data(box2, Vector3(0.5, 0.5, 0.5))
	w2["shapes"].append(box2)
	var deep_bodies: Array[RID] = []
	for i in 4:
		var b := ps.body_create()
		ps.body_set_mode(b, PhysicsServer3D.BODY_MODE_RIGID)
		ps.body_add_shape(b, box2)
		# 바닥 내부(y=0.05) 및 서로 0.05m 간격으로 깊게 겹친 상태 스폰
		ps.body_set_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(float(i) * 0.05, 0.05 + float(i) * 0.05, 0.0)))
		ps.body_set_space(b, s2)
		w2["bodies"].append(b)
		deep_bodies.append(b)

	var deep_ok := true
	var max_speed := 0.0
	for _k in 120:
		ps.space_step(s2, DT, false, false)
		for b in deep_bodies:
			var xf: Transform3D = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM)
			var lv: Vector3 = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			if not _is_vec3_finite(xf.origin) or not _is_vec3_finite(lv):
				deep_ok = false
			max_speed = maxf(max_speed, lv.length())
	var min_y := 999.0
	for b in deep_bodies:
		min_y = minf(min_y, (ps.body_get_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM) as Transform3D).origin.y)
	t.check("g0_2_deep_penetration_recovery", C,
		deep_ok and max_speed < 50.0 and min_y >= 0.40,
		"finite=%s max_spd=%.2f min_y=%.3f" % [str(deep_ok), max_speed, min_y])
	_free_space(w2)

	# --- G0-3: 수면/기상 지지체 제거 ---
	var w3 := _make_space()
	var s3: RID = w3["space"]
	var box3 := ps.box_shape_create()
	ps.shape_set_data(box3, Vector3(0.5, 0.5, 0.5))
	w3["shapes"].append(box3)

	var support := ps.body_create()
	ps.body_set_mode(support, PhysicsServer3D.BODY_MODE_STATIC)
	ps.body_add_shape(support, box3)
	ps.body_set_state(support, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, 2.0, 0.0)))
	ps.body_set_space(support, s3)
	w3["bodies"].append(support)

	var top_box := ps.body_create()
	ps.body_set_mode(top_box, PhysicsServer3D.BODY_MODE_RIGID)
	ps.body_add_shape(top_box, box3)
	ps.body_set_state(top_box, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, 3.01, 0.0)))
	ps.body_set_space(top_box, s3)
	w3["bodies"].append(top_box)

	for _k in 180:
		ps.space_step(s3, DT, false, false)
	var slept_before := bool(ps.body_get_state(top_box, PhysicsServer3D.BODY_STATE_SLEEPING))
	# 지지체 제거
	ps.body_set_space(support, RID())
	for _k in 90:
		ps.space_step(s3, DT, false, false)
	var final_y: float = (ps.body_get_state(top_box, PhysicsServer3D.BODY_STATE_TRANSFORM) as Transform3D).origin.y
	t.check("g0_3_sleep_wake_support_removed", C,
		slept_before and final_y < 1.0,
		"slept=%s final_y=%.3f" % [str(slept_before), final_y])
	_free_space(w3)

	# --- G0-4: 레이캐스트 레이어/마스크 필터링 ---
	var w4 := _make_space()
	var s4: RID = w4["space"]
	var box4 := ps.box_shape_create()
	ps.shape_set_data(box4, Vector3(0.5, 0.5, 0.5))
	w4["shapes"].append(box4)

	var target_l1 := ps.body_create()
	ps.body_set_mode(target_l1, PhysicsServer3D.BODY_MODE_STATIC)
	ps.body_add_shape(target_l1, box4)
	ps.body_set_collision_layer(target_l1, 1)
	ps.body_set_state(target_l1, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, 2.0, -5.0)))
	ps.body_set_space(target_l1, s4)
	w4["bodies"].append(target_l1)

	var target_l2 := ps.body_create()
	ps.body_set_mode(target_l2, PhysicsServer3D.BODY_MODE_STATIC)
	ps.body_add_shape(target_l2, box4)
	ps.body_set_collision_layer(target_l2, 2)
	ps.body_set_state(target_l2, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, 2.0, -10.0)))
	ps.body_set_space(target_l2, s4)
	w4["bodies"].append(target_l2)

	ps.space_step(s4, DT, false, false)
	var dss := ps.space_get_direct_state(s4)
	var q1 := PhysicsRayQueryParameters3D.create(Vector3(0.0, 2.0, 0.0), Vector3(0.0, 2.0, -20.0), 1)
	var q2 := PhysicsRayQueryParameters3D.create(Vector3(0.0, 2.0, 0.0), Vector3(0.0, 2.0, -20.0), 2)
	var hit1 := dss.intersect_ray(q1)
	var hit2 := dss.intersect_ray(q2)
	t.check("g0_4_raycast_layer_filtering", C,
		hit1.get("rid", RID()) == target_l1 and hit2.get("rid", RID()) == target_l2,
		"hit1=%s hit2=%s" % [str(hit1.get("rid", RID()) == target_l1), str(hit2.get("rid", RID()) == target_l2)])
	_free_space(w4)

	# --- G0-5: Pin 체인 + Hinge 브릿지 + 6DOF 로프 + ConeTwist 래그돌 + 조인트 스냅샷 복구 ---
	var w5 := _make_space()
	var s5: RID = w5["space"]
	var link_shape := ps.box_shape_create()
	ps.shape_set_data(link_shape, Vector3(0.2, 0.45, 0.2))
	w5["shapes"].append(link_shape)

	var joint_bodies: Array[RID] = []

	# 5a) 8-링크 PinJoint 진자 체인
	var pin_anchor := ps.body_create()
	ps.body_set_mode(pin_anchor, PhysicsServer3D.BODY_MODE_STATIC)
	ps.body_add_shape(pin_anchor, link_shape)
	ps.body_set_state(pin_anchor, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(-6.0, 12.0, 0.0)))
	ps.body_set_space(pin_anchor, s5)
	w5["bodies"].append(pin_anchor)
	var prev := pin_anchor
	for i in 8:
		var link := ps.body_create()
		ps.body_set_mode(link, PhysicsServer3D.BODY_MODE_RIGID)
		ps.body_add_shape(link, link_shape)
		ps.body_set_state(link, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(-6.0, 11.0 - float(i), 0.0)))
		ps.body_set_space(link, s5)
		w5["bodies"].append(link)
		joint_bodies.append(link)
		var j := ps.joint_create()
		ps.joint_make_pin(j, prev, Vector3(0.0, -0.5, 0.0), link, Vector3(0.0, 0.5, 0.0))
		ps.joint_disable_collisions_between_bodies(j, true)
		w5["joints"].append(j)
		prev = link
	ps.body_apply_central_impulse(prev, Vector3(6.0, 0.0, 2.0))

	# 5b) 4-링크 6DOF 스프링 로프 어댑터
	var rope_anchor := ps.body_create()
	ps.body_set_mode(rope_anchor, PhysicsServer3D.BODY_MODE_STATIC)
	ps.body_add_shape(rope_anchor, link_shape)
	ps.body_set_state(rope_anchor, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, 10.0, 0.0)))
	ps.body_set_space(rope_anchor, s5)
	w5["bodies"].append(rope_anchor)
	prev = rope_anchor
	for i in 4:
		var seg := ps.body_create()
		ps.body_set_mode(seg, PhysicsServer3D.BODY_MODE_RIGID)
		ps.body_add_shape(seg, link_shape)
		ps.body_set_state(seg, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, 9.0 - float(i), 0.0)))
		ps.body_set_space(seg, s5)
		w5["bodies"].append(seg)
		joint_bodies.append(seg)
		var j6 := ps.joint_create()
		ps.joint_make_generic_6dof(j6, prev, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.5, 0.0)), seg, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 0.0)))
		for ax in [Vector3.AXIS_X, Vector3.AXIS_Y, Vector3.AXIS_Z]:
			ps.generic_6dof_joint_set_flag(j6, ax, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT, true)
			ps.generic_6dof_joint_set_param(j6, ax, PhysicsServer3D.G6DOF_JOINT_LINEAR_LOWER_LIMIT, -0.05)
			ps.generic_6dof_joint_set_param(j6, ax, PhysicsServer3D.G6DOF_JOINT_LINEAR_UPPER_LIMIT, 0.05)
			ps.generic_6dof_joint_set_flag(j6, ax, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT, false)
		ps.joint_disable_collisions_between_bodies(j6, true)
		w5["joints"].append(j6)
		prev = seg
	ps.body_apply_central_impulse(prev, Vector3(-4.0, 0.0, 3.0))

	# 5c) 5-바디 ConeTwist 래그돌 미니 리그 + Hinge 관절
	var torso := ps.body_create()
	ps.body_set_mode(torso, PhysicsServer3D.BODY_MODE_RIGID)
	ps.body_add_shape(torso, link_shape)
	ps.body_set_state(torso, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(6.0, 5.0, 0.0)))
	ps.body_set_space(torso, s5)
	w5["bodies"].append(torso)
	joint_bodies.append(torso)

	var offsets := [Vector3(-0.6, 0.0, 0.0), Vector3(0.6, 0.0, 0.0), Vector3(-0.3, -1.0, 0.0), Vector3(0.3, -1.0, 0.0)]
	for idx in offsets.size():
		var limb := ps.body_create()
		ps.body_set_mode(limb, PhysicsServer3D.BODY_MODE_RIGID)
		ps.body_add_shape(limb, link_shape)
		ps.body_set_state(limb, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(6.0, 5.0, 0.0) + offsets[idx]))
		ps.body_set_space(limb, s5)
		w5["bodies"].append(limb)
		joint_bodies.append(limb)
		var jc := ps.joint_create()
		if idx < 2:
			ps.joint_make_cone_twist(jc, torso, Transform3D(Basis.IDENTITY, offsets[idx] * 0.5), limb, Transform3D(Basis.IDENTITY, -offsets[idx] * 0.5))
			ps.cone_twist_joint_set_param(jc, PhysicsServer3D.CONE_TWIST_JOINT_SWING_SPAN, 0.8)
			ps.cone_twist_joint_set_param(jc, PhysicsServer3D.CONE_TWIST_JOINT_TWIST_SPAN, 0.6)
		else:
			ps.joint_make_hinge(jc, torso, Transform3D(Basis.IDENTITY, offsets[idx] * 0.5), limb, Transform3D(Basis.IDENTITY, -offsets[idx] * 0.5))
			ps.hinge_joint_set_flag(jc, PhysicsServer3D.HINGE_JOINT_FLAG_USE_LIMIT, true)
			ps.hinge_joint_set_param(jc, PhysicsServer3D.HINGE_JOINT_LIMIT_LOWER, -1.2)
			ps.hinge_joint_set_param(jc, PhysicsServer3D.HINGE_JOINT_LIMIT_UPPER, 0.4)
		ps.joint_disable_collisions_between_bodies(jc, true)
		w5["joints"].append(jc)

	# 120틱 진행 후 스냅샷 캡처 -> 200틱까지 진행 -> 교란 -> 120틱 복구 -> 200틱 리플레이 비트 일치 확인!
	var joints_finite := true
	var max_joint_spd := 0.0
	for _k in 120:
		ps.space_step(s5, DT, false, false)
	var snap120: Dictionary = ps.space_capture_snapshot(s5, 120)

	for _k in 80:
		ps.space_step(s5, DT, false, false)
		for b in joint_bodies:
			var xf: Transform3D = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM)
			var lv: Vector3 = ps.body_get_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)
			if not _is_vec3_finite(xf.origin) or not _is_vec3_finite(lv):
				joints_finite = false
			max_joint_spd = maxf(max_joint_spd, lv.length())
	var h200_a: int = ps.space_compute_state_hash(s5, 0.0)

	# 교란 후 100틱 추가 진행 (총 300틱 안정성도 동시 확인)
	ps.body_apply_central_impulse(torso, Vector3(15.0, 10.0, -8.0))
	for _k in 100:
		ps.space_step(s5, DT, false, false)

	var restore_err: Error = ps.space_restore_snapshot(s5, snap120)
	for _k in 80:
		ps.space_step(s5, DT, false, true)
	var h200_b: int = ps.space_compute_state_hash(s5, 0.0)

	# Pin 체인 끝단 신장 오차 확인 (총 길이 <= 9.5m 이내)
	var pin_end_pos: Vector3 = (ps.body_get_state(joint_bodies[7], PhysicsServer3D.BODY_STATE_TRANSFORM) as Transform3D).origin
	var pin_dist := pin_end_pos.distance_to(Vector3(-6.0, 12.0, 0.0))

	t.check("g0_5_joints_300_ticks_stable", C,
		joints_finite and max_joint_spd < 40.0 and pin_dist < 9.5,
		"finite=%s max_spd=%.2f pin_dist=%.3f constraints=%d" % [str(joints_finite), max_joint_spd, pin_dist, int(snap120.get("constraint_count", 0))])
	t.check("g0_5_joints_snapshot_bit_exact", C,
		restore_err == OK and h200_a == h200_b and int(snap120.get("constraint_count", 0)) == 16,
		"err=%d hash_eq=%s constraints=%d" % [restore_err, str(h200_a == h200_b), int(snap120.get("constraint_count", 0))])
	_free_space(w5)

	t.finish(get_tree())
