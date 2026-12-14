extends SceneTree

# PlayForge Extended Physics Contract Suite (C11..C15)
# Ported from OVERDARE MaxForceDemo & PhysicsDemo_NetPhys EdgeCaseTC
#   C11: JoltGeneric6DOFJoint3D FORCE_LIMIT boundary safety (Neg / NaN / +Inf / Lift / Line / Plane / Rot45)
#   C12: NetPhys Lifecycle Core (TC3 Dyn->Static, TC4A Same-Tick ReturnA, TC5B ZeroTick Anchor, TC8C ZeroTick Toggle)
#   C13: NetPhys Runtime Mutation (TC5A ShapeSwap, TC6A Resize, TC8A Dyn Teleport, TC8B Space Reparent)
#   C14: NetPhys UAF Stress (TC7 3-Wave x 20 mixed Box+Convex Destroy / Mode Toggle / Shape Swap / Space Toggle)
#   C15: MaxForce L2 Velocity Actuator Matrix + TeamProfile Filtered ShapeCast (C1/C2/C3/D5/E1/E2/H1c/H2/H3/H4 + 4 Casts)

const DT := 1.0 / 60.0
const G_DEFAULT := 9.8

var _pass := 0
var _fail := 0
var _skip := 0
var _started := false
var _engine := ""

func _initialize() -> void:
	_engine = str(ProjectSettings.get_setting("physics/3d/physics_engine", "Jolt Physics"))
	print("=== PlayForge Extended Contract Suite (C11..C15) | Engine=%s ===" % [_engine])

func _physics_process(_delta: float) -> bool:
	if not _started:
		_started = true
		_run_all()
	return false

func _rec(group: String, id: String, ok: bool, detail: String) -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	print("  [%s] %-4s %-30s | %s" % ["PASS" if ok else "FAIL", group, id, detail])

func _rec_skip(group: String, id: String, reason: String) -> void:
	_skip += 1
	print("  [SKIP] %-4s %-30s | %s" % [group, id, reason])

func _is_finite_v(v: Vector3) -> bool:
	return is_finite(v.x) and is_finite(v.y) and is_finite(v.z)

func _wait_ticks(n: int) -> void:
	for _i in range(n):
		await physics_frame

func _create_space(gravity: float = G_DEFAULT) -> RID:
	var sp := PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(sp, true)
	PhysicsServer3D.area_set_param(sp, PhysicsServer3D.AREA_PARAM_GRAVITY, gravity)
	PhysicsServer3D.area_set_param(sp, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3(0, -1, 0))
	return sp

func _make_box_body(space: RID, pos: Vector3, half_ext: Vector3, mass: float, friction: float = 0.3, bounce: float = 0.0, layer: int = 1, mask: int = 1) -> Dictionary:
	var shape := PhysicsServer3D.box_shape_create()
	PhysicsServer3D.shape_set_data(shape, half_ext)
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC if mass <= 0.0 else PhysicsServer3D.BODY_MODE_RIGID)
	PhysicsServer3D.body_add_shape(body, shape)
	PhysicsServer3D.body_set_space(body, space)
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, pos))
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_FRICTION, friction)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_BOUNCE, bounce)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_LINEAR_DAMP, 0.0)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_ANGULAR_DAMP, 0.0)
	PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_LINEAR_DAMP_MODE, PhysicsServer3D.BODY_DAMP_MODE_REPLACE)
	if mass > 0.0:
		PhysicsServer3D.body_set_param(body, PhysicsServer3D.BODY_PARAM_MASS, mass)
		PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_CAN_SLEEP, false)
	PhysicsServer3D.body_set_collision_layer(body, layer)
	PhysicsServer3D.body_set_collision_mask(body, mask)
	return {"body": body, "shape": shape, "mass": mass}

func _get_pos(b: RID) -> Vector3:
	var xf: Transform3D = PhysicsServer3D.body_get_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM)
	return xf.origin

func _get_vel(b: RID) -> Vector3:
	return PhysicsServer3D.body_get_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY)

func _free_list(rids: Array) -> void:
	for idx in range(rids.size() - 1, -1, -1):
		var r: RID = rids[idx]
		if r.is_valid():
			PhysicsServer3D.free_rid(r)

func _apply_l2_lv_impulse(body: RID, mass: float, gravity: float, target_vel: Vector3, max_force: float, force_limited: bool, mode: String = "Vector", axis: Vector3 = Vector3.RIGHT, plane_u: Vector3 = Vector3.RIGHT, plane_v: Vector3 = Vector3.BACK, ref_vel: Vector3 = Vector3.ZERO) -> void:
	var mf := max_force
	if is_nan(mf) or mf < 0.0:
		mf = 0.0
	var g_vec := Vector3(0.0, -gravity, 0.0)
	var v_free := _get_vel(body) + g_vec * DT - ref_vel
	var dv := Vector3.ZERO
	if mode == "Vector":
		dv = target_vel - v_free
	elif mode == "Line":
		var u := axis.normalized()
		dv = u * (target_vel.dot(u) - v_free.dot(u))
	elif mode == "Plane":
		var u := plane_u.normalized()
		var w := plane_v.normalized()
		dv = u * (target_vel.dot(u) - v_free.dot(u)) + w * (target_vel.dot(w) - v_free.dot(w))
	var f_req := (mass / DT) * dv
	if force_limited and is_finite(mf):
		var mag := f_req.length()
		if mag > mf and mag > 1e-9:
			f_req = f_req * (mf / mag)
	PhysicsServer3D.body_apply_central_impulse(body, f_req * DT)

func _make_6dof_lv(anchor_body: RID, dyn_body: RID, target_vel: Vector3, max_force: float, force_limited: bool, axes_mask: int = 7, ref_basis: Basis = Basis.IDENTITY) -> RID:
	var j := PhysicsServer3D.joint_create()
	var pos_a := _get_pos(anchor_body)
	var pos_b := _get_pos(dyn_body)
	PhysicsServer3D.joint_make_generic_6dof(j, anchor_body, Transform3D(ref_basis, pos_b - pos_a), dyn_body, Transform3D(ref_basis, Vector3.ZERO))
	PhysicsServer3D.joint_disable_collisions_between_bodies(j, true)
	var eff_limit := max_force if force_limited else 1.0e9
	var axes := [Vector3.AXIS_X, Vector3.AXIS_Y, Vector3.AXIS_Z]
	var vels := [target_vel.x, target_vel.y, target_vel.z]
	for idx in range(3):
		var ax: int = axes[idx]
		PhysicsServer3D.generic_6dof_joint_set_flag(j, ax, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_LIMIT, false)
		PhysicsServer3D.generic_6dof_joint_set_flag(j, ax, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_ANGULAR_LIMIT, false)
		var en := ((axes_mask & (1 << idx)) != 0)
		PhysicsServer3D.generic_6dof_joint_set_flag(j, ax, PhysicsServer3D.G6DOF_JOINT_FLAG_ENABLE_LINEAR_MOTOR, en)
		if en:
			PhysicsServer3D.generic_6dof_joint_set_param(j, ax, PhysicsServer3D.G6DOF_JOINT_LINEAR_MOTOR_TARGET_VELOCITY, vels[idx])
			PhysicsServer3D.generic_6dof_joint_set_param(j, ax, PhysicsServer3D.G6DOF_JOINT_LINEAR_MOTOR_FORCE_LIMIT, eff_limit)
	return j

func _run_all() -> void:
	var t0 := Time.get_ticks_usec()
	await _c11_6dof_motor_safety()
	await _c12_c13_c14_netphys_lifecycle_uaf()
	await _c15_maxforce_l2_and_shapecast()
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("=== Extended Contract Suite [%s]: %d PASS / %d FAIL / %d SKIP (%.1f ms) ===" % [_engine, _pass, _fail, _skip, ms])
	quit(0 if _fail == 0 else 1)

func _c11_6dof_motor_safety() -> void:
	if _engine == "HavokPhysics":
		_rec_skip("C11", "6DOF_Motor_Safety_Suite", "Havok GDExt does not expose generic_6dof joint")
		return
	var sp := _create_space(G_DEFAULT)
	var rids := [sp]
	var anchor := _make_box_body(sp, Vector3(0, 500, 0), Vector3(0.5, 0.5, 0.5), 0.0, 0.3, 0.0, 0, 0)
	rids.append(anchor.body); rids.append(anchor.shape)

	var b_neg := _make_box_body(sp, Vector3(0, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var b_nan := _make_box_body(sp, Vector3(6, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var b_inf := _make_box_body(sp, Vector3(12, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var b_ok  := _make_box_body(sp, Vector3(18, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var b_rot := _make_box_body(sp, Vector3(24, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var j_neg := _make_6dof_lv(anchor.body, b_neg.body, Vector3(0, 2.0, 0), -50.0, true, 7)
	var j_nan := _make_6dof_lv(anchor.body, b_nan.body, Vector3(0, 2.0, 0), NAN, true, 7)
	var j_inf := _make_6dof_lv(anchor.body, b_inf.body, Vector3(0, 2.0, 0), INF, true, 7)
	var j_ok  := _make_6dof_lv(anchor.body, b_ok.body,  Vector3(0, 2.0, 0), 2.0 * G_DEFAULT, true, 7)
	var j_rot := _make_6dof_lv(anchor.body, b_rot.body, Vector3(2.0, 0.0, 0), 3.0 * G_DEFAULT, true, 7, Basis(Vector3(0, 0, 1), deg_to_rad(45.0)))
	for x in [b_neg, b_nan, b_inf, b_ok, b_rot]:
		rids.append(x.body); rids.append(x.shape)
	for j in [j_neg, j_nan, j_inf, j_ok, j_rot]:
		rids.append(j)

	await _wait_ticks(60)
	var v_neg := _get_vel(b_neg.body)
	var v_nan := _get_vel(b_nan.body)
	var v_inf := _get_vel(b_inf.body)
	var v_ok  := _get_vel(b_ok.body)
	var v_rot := _get_vel(b_rot.body)
	# Negative & NaN must sanitize to 0 N (pure 1G freefall: vy ~ -9.64 m/s, NEVER -58.8 or +2.0!)
	_rec("C11a", "6DOF_NegativeLimit_Sanitized", _is_finite_v(v_neg) and v_neg.y < -8.0 and v_neg.y > -11.0, "vy=%.3f m/s (exp ~-9.64, no -58.8 explosion)" % [v_neg.y])
	_rec("C11b", "6DOF_NaNLimit_Sanitized", _is_finite_v(v_nan) and v_nan.y < -8.0 and v_nan.y > -11.0, "vy=%.3f m/s (exp ~-9.64, not +2.0 unlimited)" % [v_nan.y])
	_rec("C11c", "6DOF_InfLimit_Safe", _is_finite_v(v_inf) and abs(v_inf.y - 2.0) < 0.15, "vy=%.3f m/s (exp 2.00)" % [v_inf.y])
	_rec("C11d", "6DOF_2W_Lift_Exact", abs(v_ok.y - 2.0) < 0.10, "vy=%.3f m/s (exp 2.00)" % [v_ok.y])
	_rec("C11e", "6DOF_Rot45_Frame", abs(v_rot.x - 1.414) < 0.15 and abs(v_rot.y - 1.414) < 0.15, "v=(%.2f,%.2f,%.2f) exp=(1.41,1.41,0)" % [v_rot.x, v_rot.y, v_rot.z])
	_free_list(rids)

func _c12_c13_c14_netphys_lifecycle_uaf() -> void:
	var sp := _create_space(G_DEFAULT)
	var rids := [sp]
	var fl := _make_box_body(sp, Vector3(0, 50.0, 0), Vector3(40, 0.4, 40), 0.0, 0.5, 0.0, 1, 1)
	rids.append(fl.body); rids.append(fl.shape)

	# C12a (TC3): Dynamic -> Static stop
	var tc3 := _make_box_body(sp, Vector3(-4, 53.5, 3), Vector3(0.3, 0.3, 0.3), 1.0)
	rids.append(tc3.body); rids.append(tc3.shape)
	PhysicsServer3D.body_set_state(tc3.body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(8, 1, 0))
	await _wait_ticks(15)
	PhysicsServer3D.body_set_mode(tc3.body, PhysicsServer3D.BODY_MODE_STATIC)
	var tgt3 := Vector3(3.0, 52.5, 3.0)
	PhysicsServer3D.body_set_state(tc3.body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, tgt3))
	await _wait_ticks(15)
	_rec("C12a", "TC3_DynToStatic_Stop", _get_pos(tc3.body).distance_to(tgt3) < 0.01 and _get_vel(tc3.body).length() < 0.01, "dist=%.4f |v|=%.4f" % [_get_pos(tc3.body).distance_to(tgt3), _get_vel(tc3.body).length()])

	# C12b (TC4A): Anchored -> Dynamic throw -> Same-tick ReturnA + Static
	var pos_a := Vector3(-3.0, 52.5, -3.0)
	var tc4a := _make_box_body(sp, pos_a, Vector3(0.25, 0.25, 0.25), 0.0)
	rids.append(tc4a.body); rids.append(tc4a.shape)
	await _wait_ticks(4)
	PhysicsServer3D.body_set_mode(tc4a.body, PhysicsServer3D.BODY_MODE_RIGID)
	PhysicsServer3D.body_set_param(tc4a.body, PhysicsServer3D.BODY_PARAM_MASS, 1.0)
	PhysicsServer3D.body_set_state(tc4a.body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(6, 1.2, 3))
	await _wait_ticks(15)
	var moved4 := _get_pos(tc4a.body).distance_to(pos_a)
	PhysicsServer3D.body_set_state(tc4a.body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, pos_a))
	PhysicsServer3D.body_set_mode(tc4a.body, PhysicsServer3D.BODY_MODE_STATIC)
	await _wait_ticks(15)
	_rec("C12b", "TC4A_SameTick_ReturnA", moved4 > 1.0 and _get_pos(tc4a.body).distance_to(pos_a) < 0.005, "moved=%.2fm retDist=%.4fm" % [moved4, _get_pos(tc4a.body).distance_to(pos_a)])

	# C12c (TC5B + TC8C): Zero-tick anchor & zero-tick toggle
	var tc5b := _make_box_body(sp, Vector3(3.0, 54.5, -9.0), Vector3(0.25, 0.25, 0.25), 1.0)
	PhysicsServer3D.body_set_mode(tc5b.body, PhysicsServer3D.BODY_MODE_STATIC)
	var tc8c := _make_box_body(sp, Vector3(10.0, 52.5, -6.0), Vector3(0.25, 0.25, 0.25), 0.0)
	rids.append(tc5b.body); rids.append(tc5b.shape); rids.append(tc8c.body); rids.append(tc8c.shape)
	await _wait_ticks(5)
	PhysicsServer3D.body_set_mode(tc8c.body, PhysicsServer3D.BODY_MODE_RIGID)
	PhysicsServer3D.body_set_state(tc8c.body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(13.0, 52.5, -6.0)))
	PhysicsServer3D.body_set_mode(tc8c.body, PhysicsServer3D.BODY_MODE_STATIC)
	await _wait_ticks(15)
	_rec("C12c", "TC5B_TC8C_ZeroTick_Anchor", _get_pos(tc5b.body).distance_to(Vector3(3.0, 54.5, -9.0)) < 0.005 and _get_pos(tc8c.body).distance_to(Vector3(13.0, 52.5, -6.0)) < 0.005, "tc5b_d=%.4f tc8c_d=%.4f" % [_get_pos(tc5b.body).distance_to(Vector3(3.0, 54.5, -9.0)), _get_pos(tc8c.body).distance_to(Vector3(13.0, 52.5, -6.0))])

	# C13a (TC5A): Runtime Shape Swap + Raycast
	var alt_sph := PhysicsServer3D.sphere_shape_create()
	PhysicsServer3D.shape_set_data(alt_sph, 0.45)
	rids.append(alt_sph)
	var tc5a := _make_box_body(sp, Vector3(0, 53.5, -6), Vector3(0.3, 0.3, 0.3), 1.0)
	rids.append(tc5a.body); rids.append(tc5a.shape)
	await _wait_ticks(10)
	PhysicsServer3D.body_set_mode(tc5a.body, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_set_state(tc5a.body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0, 54.0, -9.0)))
	PhysicsServer3D.body_set_shape(tc5a.body, 0, alt_sph)
	await _wait_ticks(6)
	var h5a := PhysicsServer3D.space_get_direct_state(sp).intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(0, 56.0, -9.0), Vector3(0, 52.0, -9.0)))
	var hy5a: float = h5a.position.y if not h5a.is_empty() else -1.0
	_rec("C13a", "TC5A_Runtime_ShapeSwap", not h5a.is_empty() and abs(hy5a - 54.45) < 0.06, "hitY=%.3f exp=54.45" % [hy5a])

	# C13b (TC6A + TC8A + TC8B): Dynamic Resize, Dynamic Teleport, Space Reparent
	var tc6a := _make_box_body(sp, Vector3(4.0, 51.0, 0.0), Vector3(0.25, 0.25, 0.25), 1.0)
	var tc8a := _make_box_body(sp, Vector3(8.0, 51.2, 3.0), Vector3(0.3, 0.3, 0.3), 1.0)
	var tc8b := _make_box_body(sp, Vector3(-8.0, 53.5, 3.0), Vector3(0.3, 0.3, 0.3), 1.0)
	for x in [tc6a, tc8a, tc8b]:
		rids.append(x.body); rids.append(x.shape)
	await _wait_ticks(15)
	PhysicsServer3D.shape_set_data(tc6a.shape, Vector3(0.60, 0.30, 0.60))
	PhysicsServer3D.body_set_state(tc8a.body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(18.0, 52.5, 3.0)))
	PhysicsServer3D.body_set_space(tc8b.body, RID())
	await _wait_ticks(12)
	PhysicsServer3D.body_set_state(tc8b.body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(-8.0, 53.0, 6.0)))
	PhysicsServer3D.body_set_space(tc8b.body, sp)
	await _wait_ticks(12)
	var p8a: Vector3 = _get_pos(tc8a.body)
	var p8b: Vector3 = _get_pos(tc8b.body)
	var ok13b: bool = _is_finite_v(_get_pos(tc6a.body)) and abs(p8a.x - 18.0) < 0.05 and p8a.y < 52.4 and abs(p8b.z - 6.0) < 0.05 and p8b.y < 52.9
	_rec("C13b", "TC6A_TC8A_TC8B_Mutate", ok13b, "p8a=%s p8b=%s" % [p8a, p8b])

	# C14 (TC7): 3-Wave x 20 mixed Box+Convex UAF Stress
	var cvx := PhysicsServer3D.convex_polygon_shape_create()
	PhysicsServer3D.shape_set_data(cvx, PackedVector3Array([
		Vector3(-0.2,-0.2,-0.2), Vector3(0.2,-0.2,-0.2), Vector3(0.2,0.2,-0.2), Vector3(-0.2,0.2,-0.2),
		Vector3(-0.2,-0.2, 0.2), Vector3(0.2,-0.2, 0.2), Vector3(0.2,0.2, 0.2), Vector3(-0.2,0.2, 0.2),
	]))
	rids.append(cvx)
	var surv := []
	var nans := 0
	for wave in range(3):
		var wl := []
		for i in range(20):
			var b := _make_box_body(sp, Vector3(-5.0 + i * 0.55, 54.0 + wave * 0.3, 6.0), Vector3(0.2, 0.2, 0.2), 1.0)
			if i % 2 == 1:
				PhysicsServer3D.body_set_shape(b.body, 0, cvx)
			PhysicsServer3D.body_set_state(b.body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3((i - 10) * 0.6, 1.5, (wave - 1) * 2.0))
			wl.append(b)
		await _wait_ticks(6)
		for idx in range(10):
			PhysicsServer3D.free_rid(wl[idx].body); PhysicsServer3D.free_rid(wl[idx].shape)
		for step in range(6):
			for idx in range(10, 20):
				var b = wl[idx]
				PhysicsServer3D.body_set_mode(b.body, PhysicsServer3D.BODY_MODE_STATIC if (step % 2 == 0) else PhysicsServer3D.BODY_MODE_RIGID)
				if idx % 2 == 1:
					PhysicsServer3D.body_set_shape(b.body, 0, b.shape if (step % 2 == 0) else cvx)
				if idx == 14:
					PhysicsServer3D.body_set_space(b.body, RID() if (step % 2 == 0) else sp)
			await _wait_ticks(2)
		if wave == 2:
			for idx in range(16, 20):
				PhysicsServer3D.body_set_space(wl[idx].body, sp)
				PhysicsServer3D.body_set_mode(wl[idx].body, PhysicsServer3D.BODY_MODE_RIGID)
				surv.append(wl[idx])
			for idx in range(10, 16):
				PhysicsServer3D.free_rid(wl[idx].body); PhysicsServer3D.free_rid(wl[idx].shape)
		else:
			for idx in range(10, 20):
				PhysicsServer3D.free_rid(wl[idx].body); PhysicsServer3D.free_rid(wl[idx].shape)
	await _wait_ticks(12)
	for s in surv:
		if not _is_finite_v(_get_pos(s.body)):
			nans += 1
		rids.append(s.body); rids.append(s.shape)
	_rec("C14", "TC7_3Wave_UAF_Stress", nans == 0 and surv.size() == 4, "survivors=%d nans=%d" % [surv.size(), nans])
	_free_list(rids)

func _c15_maxforce_l2_and_shapecast() -> void:
	# C15a..C15d: L2 Velocity Actuator exact invariants (C1/C2/C3/D5/H1c)
	var sp := _create_space(G_DEFAULT)
	var rids := [sp]
	var b_c1 := _make_box_body(sp, Vector3(0, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var b_c2 := _make_box_body(sp, Vector3(8, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var b_c3 := _make_box_body(sp, Vector3(16, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var b_carr := _make_box_body(sp, Vector3(24, 498, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var b_att1 := _make_box_body(sp, Vector3(24, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	var b_rev := _make_box_body(sp, Vector3(32, 500, 0), Vector3(0.5, 0.5, 0.5), 1.0, 0.3, 0.0, 2, 0)
	PhysicsServer3D.body_set_state(b_rev.body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(0, -6.0, 0))
	for x in [b_c1, b_c2, b_c3, b_carr, b_att1, b_rev]:
		rids.append(x.body); rids.append(x.shape)

	for _t in range(36):
		var carr_v: Vector3 = _get_vel(b_carr.body)
		_apply_l2_lv_impulse(b_c1.body, 1.0, G_DEFAULT, Vector3(40, 0, 0), 2.0 * G_DEFAULT, true)
		_apply_l2_lv_impulse(b_c2.body, 1.0, G_DEFAULT, Vector3(2.0, 0, 0), 2.0 * G_DEFAULT, true)
		_apply_l2_lv_impulse(b_c3.body, 1.0, G_DEFAULT, Vector3(15, 15, 0), 1.5 * G_DEFAULT, true)
		_apply_l2_lv_impulse(b_carr.body, 1.0, G_DEFAULT, Vector3(1.5, 0, 0), 100.0, false)
		_apply_l2_lv_impulse(b_att1.body, 1.0, G_DEFAULT, Vector3(0, 1.5, 0), 3.0 * G_DEFAULT, true, "Vector", Vector3.RIGHT, Vector3.RIGHT, Vector3.BACK, carr_v)
		_apply_l2_lv_impulse(b_rev.body, 1.0, G_DEFAULT, Vector3(0, 2.0, 0), 2.0 * G_DEFAULT, true)
		await physics_frame

	var dt_c := 36.0 * DT
	var vc1 := _get_vel(b_c1.body)
	var vc2 := _get_vel(b_c2.body)
	var vc3 := _get_vel(b_c3.body)
	var vd5 := _get_vel(b_att1.body)
	var imp3 := sqrt(pow(vc3.x / dt_c, 2.0) + pow(vc3.y / dt_c + G_DEFAULT, 2.0))
	_rec("C15a", "L2_C1_Combined_FarSide_Sag", vc1.y < -4.0 and vc1.x > 10.0 and vc1.x < 12.2, "vx=%.2f vy=%.2f" % [vc1.x, vc1.y])
	_rec("C15b", "L2_C2_NoOvershoot_Exact", abs(vc2.x - 2.0) < 0.08 and abs(vc2.y) < 0.08, "v=(%.3f,%.3f,%.3f)" % [vc2.x, vc2.y, vc2.z])
	_rec("C15c", "L2_C3_Diag_1.5W_Cap", imp3 <= 1.55 * G_DEFAULT and imp3 >= 1.40 * G_DEFAULT, "impliedF/W=%.3f (exact=1.500)" % [imp3 / G_DEFAULT])
	_rec("C15d", "L2_D5_RelTo_Att1_Exact", abs(vd5.x - 1.5) < 0.12 and abs(vd5.y - 1.5) < 0.12, "v=(%.2f,%.2f,%.2f) exp=(1.50,1.50,0)" % [vd5.x, vd5.y, vd5.z])
	for _t in range(12):
		_apply_l2_lv_impulse(b_rev.body, 1.0, G_DEFAULT, Vector3(0, 2.0, 0), 2.0 * G_DEFAULT, true)
		await physics_frame
	var vrev := _get_vel(b_rev.body)
	_rec("C15e", "L2_H1c_InitVel_Reversal", abs(vrev.y - 2.0) < 0.25, "vy=%.2f (from -6.0 -> +2.0)" % [vrev.y])
	_free_list(rids)

	# C15f: TeamProfile Filtered Raycast + SphereCast + RotBoxCast + CapsuleCast
	var sp2 := _create_space(G_DEFAULT)
	var r2 := [sp2]
	var fy := [18.0, 12.0, 6.0]
	var masks := [1, 2, 4]
	for i in range(3):
		var fl := _make_box_body(sp2, Vector3(0, fy[i], 0), Vector3(10.0, 0.2, 10.0), 0.0, 0.5, 0.0, masks[i], masks[i])
		r2.append(fl.body); r2.append(fl.shape)
	await _wait_ticks(2)
	var dss := PhysicsServer3D.space_get_direct_state(sp2)
	var ray_ok := true
	var sph_ok := true
	var box_ok := true
	var cap_ok := true
	var sph := SphereShape3D.new(); sph.radius = 0.4
	var bx := BoxShape3D.new(); bx.size = Vector3(0.4, 0.8, 0.4)
	var cap := CapsuleShape3D.new(); cap.radius = 0.2; cap.height = 1.2
	var box_ts := []
	for i in range(3):
		var hr := dss.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(0, 25, 0), Vector3(0, 0, 0), masks[i]))
		if hr.is_empty() or abs(float(hr.position.y) - (fy[i] + 0.2)) > 0.06:
			ray_ok = false
		var pq := PhysicsShapeQueryParameters3D.new()
		pq.transform = Transform3D(Basis.IDENTITY, Vector3(0, 25, 0))
		pq.motion = Vector3(0, -25, 0)
		pq.collision_mask = masks[i]
		pq.shape = sph
		var rs := dss.cast_motion(pq)
		if abs((25.0 - 25.0 * rs[0]) - (fy[i] + 0.6)) > 0.12:
			sph_ok = false
		pq.shape = bx
		pq.transform = Transform3D(Basis.from_euler(Vector3(0.5, 0.25, 0.125)), Vector3(0, 25, 0))
		var rb := dss.cast_motion(pq)
		box_ts.append(rb[0])
		if rb[0] <= 0.0 or rb[0] >= 1.0:
			box_ok = false
		pq.shape = cap
		pq.transform = Transform3D(Basis.IDENTITY, Vector3(0, 25, 0))
		var rc := dss.cast_motion(pq)
		if abs((25.0 - 25.0 * rc[0]) - (fy[i] + 0.8)) > 0.12:
			cap_ok = false
	box_ok = box_ok and box_ts[0] < box_ts[1] and box_ts[1] < box_ts[2]
	_rec("C15f", "TeamFilter_4Query_ShapeCast", ray_ok and sph_ok and box_ok and cap_ok, "ray=%s sph=%s rotBox=%s cap=%s" % [ray_ok, sph_ok, box_ok, cap_ok])
	_free_list(r2)
