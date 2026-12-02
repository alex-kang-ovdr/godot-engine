extends Node
## IMP-12 회귀 검증:
## 1) Backend capability matrix (JoltPhysics3D C2, settings/topology hash)
## 2) 공간별 수동 스텝(space_set_manual_step / space_step) 및 메인 루프 중복 틱 방지
## 3) 네이티브 Jolt 스냅샷 저장·복구 비트 일치 (GSK 모드 0/1/2, constant_force, kinematic 포함)
## 4) 100회 랜덤 롤백 + 1/4/8틱 리플레이 비용·정합성
## 5) settings_hash / topology_hash 불일치 거절 및 수명 저널 정렬 후 복구
## 6) 리플레이 중 suppress_events=true 접촉/영역 콜백 0중복 검증 및 수동 transform flush

const PFTest = preload("res://lib/pf_test.gd")
const C := "imp12"
const DT := 1.0 / 60.0

var t: PFTest
var _sync_count: int = 0
var _area_event_count: int = 0
var _reported_contact_ticks: int = 0


func _init() -> void:
	t = PFTest.new("jolt_manual_step_snapshot")


func _make_manual_space() -> Dictionary:
	var ps := PhysicsServer3D
	var space := ps.space_create()
	ps.space_set_active(space, true)
	ps.space_set_manual_step(space, true)
	ps.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, 9.8)
	ps.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3(0.0, -1.0, 0.0))

	var floor_shape := ps.box_shape_create()
	ps.shape_set_data(floor_shape, Vector3(40.0, 0.5, 40.0))
	var floor_body := ps.body_create()
	ps.body_set_mode(floor_body, PhysicsServer3D.BODY_MODE_STATIC)
	ps.body_add_shape(floor_body, floor_shape)
	ps.body_set_state(floor_body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.5, 0.0)))
	ps.body_set_space(floor_body, space)

	return {
		"space": space,
		"shapes": [floor_shape],
		"bodies": [floor_body],
		"areas": [],
	}


func _free_world_dict(w: Dictionary) -> void:
	var ps := PhysicsServer3D
	for a in w["areas"]:
		ps.free_rid(a)
	for b in w["bodies"]:
		ps.free_rid(b)
	for s in w["shapes"]:
		ps.free_rid(s)
	ps.free_rid(w["space"])


func _populate_dynamic_scene(w: Dictionary, count: int) -> Dictionary:
	var ps := PhysicsServer3D
	var space: RID = w["space"]
	var box_shape := ps.box_shape_create()
	ps.shape_set_data(box_shape, Vector3(0.45, 0.45, 0.45))
	w["shapes"].append(box_shape)

	var dyn_bodies: Array[RID] = []
	for i in count:
		var b := ps.body_create()
		ps.body_set_mode(b, PhysicsServer3D.BODY_MODE_RIGID)
		ps.body_add_shape(b, box_shape)
		ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_MASS, 1.0 + float(i % 4) * 0.5)
		ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_FRICTION, 0.6)
		ps.body_set_param(b, PhysicsServer3D.BODY_PARAM_BOUNCE, 0.15)
		var col := i % 4
		var row := (i / 4) % 4
		var layer := i / 16
		var pos := Vector3((col - 1.5) * 1.05, 1.0 + layer * 1.15 + float(col) * 0.05, (row - 1.5) * 1.05)
		var basis := Basis(Vector3(0.3, 1.0, 0.2).normalized(), float(i) * 0.17)
		ps.body_set_state(b, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(basis, pos))
		ps.body_set_state(b, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3(float((i % 3) - 1) * 0.6, 0.0, float(((i / 3) % 3) - 1) * 0.6))
		ps.body_set_space(b, space)
		if i == 0:
			ps.body_set_constant_force(b, Vector3(2.5, 0.0, -1.25))
			ps.body_set_constant_torque(b, Vector3(0.0, 1.5, 0.0))
		w["bodies"].append(b)
		dyn_bodies.append(b)

	# 키네마틱 푸셔 바디 추가 (Godot-side kinematic_transform 복원 검증 포함)
	var kin := ps.body_create()
	ps.body_set_mode(kin, PhysicsServer3D.BODY_MODE_KINEMATIC)
	ps.body_add_shape(kin, box_shape)
	ps.body_set_state(kin, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(-4.0, 0.8, 0.0)))
	ps.body_set_space(kin, space)
	w["bodies"].append(kin)

	return {"dyn": dyn_bodies, "kin": kin, "box_shape": box_shape}


func _on_body_sync(state: PhysicsDirectBodyState3D) -> void:
	_sync_count += 1
	if state.get_contact_count() > 0:
		_reported_contact_ticks += 1


func _on_area_monitor(_status: int, _body_rid: RID, _inst_id: int, _body_shape_idx: int, _self_shape_idx: int) -> void:
	_area_event_count += 1


func _ready() -> void:
	await PFTest.frames(get_tree(), 1)
	var ps := PhysicsServer3D

	# --- 1. Capability matrix 검증 ---
	var w1 := _make_manual_space()
	var s1: RID = w1["space"]
	var caps: Dictionary = ps.space_get_capabilities(s1)
	t.info("jolt_capabilities", caps)
	t.check("cap_backend_jolt", C, String(caps.get("backend_id", "")) == "JoltPhysics3D", str(caps.get("backend_id", "")))
	t.check("cap_tier_c2", C, String(caps.get("capability_tier", "")) == "C2", str(caps.get("capability_tier", "")))
	t.check("cap_manual_step", C, bool(caps.get("supports_manual_step", false)))
	t.check("cap_native_snapshot", C, bool(caps.get("supports_native_snapshot", false)))
	t.check("cap_replay_suppress", C, bool(caps.get("supports_replay_event_suppression", false)))
	t.check("cap_same_host_det", C, bool(caps.get("deterministic_same_host", false)))
	t.check("cap_cross_platform_honest", C, not bool(caps.get("cross_platform_deterministic", true)))
	t.check("cap_hashes_nonzero", C, int(caps.get("settings_hash", 0)) != 0 and int(caps.get("topology_hash", 0)) != 0)

	# --- 2. Auto/Manual 모드 전환 및 메인 루프 중복 틱 방지 ---
	# 수동 모드 공간이 활성화(active=true) 상태여도 메인 루프가 5 물리 프레임 동안 절대 스텝하지 않아야 한다.
	for _i in 5:
		await get_tree().physics_frame
	t.check("manual_space_not_auto_stepped", C, ps.space_get_step_count(s1) == 0, "steps=%d" % ps.space_get_step_count(s1))

	# 자동 모드 공간에서 space_step() 호출 시 ERR_UNAVAILABLE 거절 확인
	ps.space_set_manual_step(s1, false)
	t.check("auto_mode_rejects_space_step", C, ps.space_step(s1, DT) == ERR_UNAVAILABLE)
	ps.space_set_manual_step(s1, true)
	t.check("invalid_dt_rejected", C, ps.space_step(s1, 0.0) == ERR_INVALID_PARAMETER and ps.space_step(s1, -0.01) == ERR_INVALID_PARAMETER and ps.space_step(s1, NAN) == ERR_INVALID_PARAMETER)

	# 200회 모드 전환 + 1,000회 수동 스텝: 중복·누락 0건
	var all_ok := true
	for i in 1000:
		if i % 5 == 0:
			ps.space_set_manual_step(s1, false)
			ps.space_set_manual_step(s1, true)
		if ps.space_step(s1, DT, false, false) != OK:
			all_ok = false
			break
	t.check("manual_1000_ticks_exact", C, all_ok and ps.space_get_step_count(s1) == 1000, "steps=%d" % ps.space_get_step_count(s1))
	_free_world_dict(w1)

	# --- 3. GSK 모드 0/1/2 전수 비트 일치 스냅샷 저장·복구 검증 ---
	var saved_gsk := int(ClassDB.class_call_static("PlayForgePhysicsBatch", "get_jolt_gsk_mode"))
	for gsk_mode in [0, 1, 2]:
		ClassDB.class_call_static("PlayForgePhysicsBatch", "set_jolt_gsk_mode", gsk_mode)
		var w := _make_manual_space()
		var sp: RID = w["space"]
		var scene := _populate_dynamic_scene(w, 32)
		var kin: RID = scene["kin"]

		for tick in 40:
			ps.body_set_state(kin, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(-4.0 + float(tick) * 0.05, 0.8, 0.0)))
			ps.space_step(sp, DT, false, false)

		var snap40: Dictionary = ps.space_capture_snapshot(sp, 40)
		var snap_ok := bool(snap40.get("ok", false)) and (snap40.get("backend_blob", PackedByteArray()) as PackedByteArray).size() > 0

		for tick in range(40, 100):
			ps.body_set_state(kin, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(-4.0 + float(tick) * 0.05, 0.8, 0.0)))
			ps.space_step(sp, DT, false, false)
		var h100_a: int = ps.space_compute_state_hash(sp, 0.0)
		var steps_a: int = ps.space_get_step_count(sp)

		# 의도적 교란(충격·추가 진행)
		var dyn: Array = scene["dyn"]
		ps.body_apply_central_impulse(dyn[0], Vector3(25.0, 18.0, -14.0))
		ps.body_set_constant_force(dyn[0], Vector3(-99.0, 0.0, 42.0))
		for _k in 30:
			ps.space_step(sp, DT, false, false)
		var h_perturbed: int = ps.space_compute_state_hash(sp, 0.0)

		var restore_err: Error = ps.space_restore_snapshot(sp, snap40)
		var steps_after_restore: int = ps.space_get_step_count(sp)

		for tick in range(40, 100):
			ps.body_set_state(kin, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(-4.0 + float(tick) * 0.05, 0.8, 0.0)))
			ps.space_step(sp, DT, false, false)
		var h100_b: int = ps.space_compute_state_hash(sp, 0.0)

		t.check("snapshot_bit_exact_gsk_mode_%d" % gsk_mode, C,
			snap_ok and restore_err == OK and steps_a == 100 and steps_after_restore == 40 and h_perturbed != h100_a and h100_a == h100_b,
			"err=%d steps=%d->%d hA=%d hB=%d blob=%dB" % [restore_err, steps_a, steps_after_restore, h100_a, h100_b, (snap40.get("backend_blob", PackedByteArray()) as PackedByteArray).size()])
		_free_world_dict(w)
	ClassDB.class_call_static("PlayForgePhysicsBatch", "set_jolt_gsk_mode", saved_gsk)

	# --- 4. 100회 랜덤 롤백 + 1/4/8틱 리플레이 비용·정합성 ---
	var w4 := _make_manual_space()
	var s4: RID = w4["space"]
	_populate_dynamic_scene(w4, 48)
	var ring_snaps: Dictionary = {}
	var ring_hashes: Dictionary = {}
	var cap_us: Array[int] = []
	var res_us: Array[int] = []
	var replay8_us: Array[int] = []

	for tick in 120:
		ps.space_step(s4, DT, false, false)
		var t0 := Time.get_ticks_usec()
		ring_snaps[tick + 1] = ps.space_capture_snapshot(s4, tick + 1)
		cap_us.append(Time.get_ticks_usec() - t0)
		ring_hashes[tick + 1] = ps.space_compute_state_hash(s4, 0.0)

	var rollback_matches := 0
	var rollback_total := 100
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261130
	for _r in rollback_total:
		var replay_len: int = [1, 4, 8][rng.randi_range(0, 2)]
		var start_tick: int = rng.randi_range(20, 120 - replay_len)
		var t0 := Time.get_ticks_usec()
		var err: Error = ps.space_restore_snapshot(s4, ring_snaps[start_tick])
		res_us.append(Time.get_ticks_usec() - t0)
		if err != OK:
			continue
		var tr0 := Time.get_ticks_usec()
		for _s in replay_len:
			ps.space_step(s4, DT, false, true)
		var elapsed := Time.get_ticks_usec() - tr0
		if replay_len == 8:
			replay8_us.append(elapsed)
		if ps.space_compute_state_hash(s4, 0.0) == int(ring_hashes[start_tick + replay_len]):
			rollback_matches += 1

	cap_us.sort()
	res_us.sort()
	replay8_us.sort()
	var cap_p95: int = cap_us[int(cap_us.size() * 0.95)]
	var res_p95: int = res_us[int(res_us.size() * 0.95)]
	var rep8_p95: int = replay8_us[int(replay8_us.size() * 0.95)] if replay8_us.size() > 0 else 0
	var blob_bytes: int = (ring_snaps[120]["backend_blob"] as PackedByteArray).size() + (ring_snaps[120]["godot_body_blob"] as PackedByteArray).size()
	t.info("snapshot_100_rollbacks_perf", {
		"bodies": 48,
		"snapshot_bytes": blob_bytes,
		"capture_p95_us": cap_p95,
		"restore_p95_us": res_p95,
		"replay8_p95_us": rep8_p95,
		"matches": rollback_matches,
		"total": rollback_total,
	})
	t.check("rollback_100_random_bit_exact", C, rollback_matches == rollback_total, "%d/%d" % [rollback_matches, rollback_total])

	# --- 5. 호환성 검증 (settings_hash / topology_hash 거절 + 저널 정렬 복구) ---
	var snap_base: Dictionary = ring_snaps[60]
	# 5a) settings_hash 불일치
	ClassDB.class_call_static("PlayForgePhysicsBatch", "set_jolt_gsk_mode", 0)
	var err_settings := ps.space_restore_snapshot(s4, snap_base)
	ClassDB.class_call_static("PlayForgePhysicsBatch", "set_jolt_gsk_mode", saved_gsk)
	t.check("reject_settings_hash_mismatch", C, err_settings == ERR_INVALID_DATA, "err=%d" % err_settings)

	# 5b) topology_hash 불일치 (바디 1개 추가) -> 저널 롤백(제거) 후 복구 성공
	var extra_body := ps.body_create()
	ps.body_set_mode(extra_body, PhysicsServer3D.BODY_MODE_RIGID)
	ps.body_add_shape(extra_body, w4["shapes"][1])
	ps.body_set_state(extra_body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(10.0, 5.0, 0.0)))
	ps.body_set_space(extra_body, s4)
	var err_topo_mismatch := ps.space_restore_snapshot(s4, snap_base)
	ps.free_rid(extra_body)
	var err_topo_aligned := ps.space_restore_snapshot(s4, snap_base)
	t.check("reject_topology_mismatch_and_recover", C,
		err_topo_mismatch == ERR_INVALID_DATA and err_topo_aligned == OK,
		"mismatch=%d aligned=%d" % [err_topo_mismatch, err_topo_aligned])
	_free_world_dict(w4)

	# --- 6. 리플레이 중 접촉/영역 이벤트 억제 (중복 부작용 0건) ---
	var w6 := _make_manual_space()
	var s6: RID = w6["space"]
	var ball_shape := ps.sphere_shape_create()
	ps.shape_set_data(ball_shape, 0.5)
	w6["shapes"].append(ball_shape)

	var ball := ps.body_create()
	ps.body_set_mode(ball, PhysicsServer3D.BODY_MODE_RIGID)
	ps.body_add_shape(ball, ball_shape)
	ps.body_set_max_contacts_reported(ball, 4)
	ps.body_set_state(ball, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(Basis.IDENTITY, Vector3(0.0, 1.5, 0.0)))
	ps.body_set_state_sync_callback(ball, Callable(self, "_on_body_sync"))
	ps.body_set_space(ball, s6)
	w6["bodies"].append(ball)

	var sensor := ps.area_create()
	var sensor_shape := ps.box_shape_create()
	ps.shape_set_data(sensor_shape, Vector3(2.0, 1.0, 2.0))
	w6["shapes"].append(sensor_shape)
	ps.area_add_shape(sensor, sensor_shape)
	ps.area_set_transform(sensor, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 0.0)))
	ps.area_set_monitor_callback(sensor, Callable(self, "_on_area_monitor"))
	ps.area_set_space(sensor, s6)
	w6["areas"].append(sensor)

	# 틱 0에서 스냅샷 캡처
	var snap0: Dictionary = ps.space_capture_snapshot(s6, 0)

	# 정상(live) 45틱 실행 -> 바닥 충돌 + 영역 진입 이벤트 발생 확인
	_sync_count = 0
	_area_event_count = 0
	_reported_contact_ticks = 0
	for _i in 45:
		ps.space_step(s6, DT, true, false)
	var live_hash: int = ps.space_compute_state_hash(s6, 0.0)
	var live_area_events := _area_event_count
	var live_contact_ticks := _reported_contact_ticks
	var live_syncs := _sync_count

	# 복원 후 suppress_events=true 로 45틱 리플레이 -> 콜백 0건, 최종 물리 상태는 비트 일치!
	var r6 := ps.space_restore_snapshot(s6, snap0)
	_sync_count = 0
	_area_event_count = 0
	_reported_contact_ticks = 0
	for _i in 45:
		ps.space_step(s6, DT, true, true)
	var replay_hash: int = ps.space_compute_state_hash(s6, 0.0)
	var replay_area_events := _area_event_count
	var replay_contact_ticks := _reported_contact_ticks
	var replay_syncs := _sync_count

	# 리플레이 종료 후 space_flush_queries() 로 transform sync 만 1회 반영 (영역/접촉 이벤트는 여전히 0건)
	ps.space_flush_queries(s6)
	var post_flush_syncs := _sync_count
	var post_flush_area_events := _area_event_count

	t.check("live_events_observed", C, live_area_events > 0 and live_contact_ticks > 0 and live_syncs > 0,
		"area=%d contacts=%d syncs=%d" % [live_area_events, live_contact_ticks, live_syncs])
	t.check("replay_suppresses_all_side_effects_bit_exact", C,
		r6 == OK and replay_hash == live_hash and replay_area_events == 0 and replay_contact_ticks == 0 and replay_syncs == 0,
		"err=%d hash_eq=%s area=%d contacts=%d syncs=%d" % [r6, str(replay_hash == live_hash), replay_area_events, replay_contact_ticks, replay_syncs])
	t.check("post_replay_flush_syncs_transform_without_duplicate_area", C,
		post_flush_syncs >= 1 and post_flush_area_events == 0,
		"syncs=%d area=%d" % [post_flush_syncs, post_flush_area_events])
	_free_world_dict(w6)

	t.finish(get_tree())
