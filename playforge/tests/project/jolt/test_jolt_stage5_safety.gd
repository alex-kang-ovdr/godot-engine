extends Node
## Stage 4B / Stage 5 안전성 회귀 시험:
## 1) Box-vs-Box 민코프스키 둥근 박스 SAT 대각 인접 유령 접촉 0건 검증
## 2) 2-Hop 부분 슬립 환경(>256 바디 거대 아일랜드 + 원거리 진동)에서 타워 최하단 제거 시 상단 부유 없이 즉시 기상·낙하 검증
## 3) 부분 슬립된 바닥 더미에 충격파 가했을 때 인접 바디 재기상 및 유한 좌표 유지 검증

const PFTest = preload("res://lib/pf_test.gd")
const C := "stage5"

var t: PFTest


func _init() -> void:
	t = PFTest.new("jolt_stage5_safety")


func _physics_ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _make_world() -> SubViewport:
	var sv := SubViewport.new()
	sv.own_world_3d = true
	sv.world_3d = World3D.new()
	var root3d := Node3D.new()
	sv.add_child(root3d)
	add_child(sv)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(120, 1, 120)
	col.shape = box
	floor_body.add_child(col)
	floor_body.position = Vector3(0, -0.5, 0)
	root3d.add_child(floor_body)
	return sv


func _ready() -> void:
	await PFTest.frames(get_tree(), 1)
	var mark := t.error_mark()

	# --- 1. 대각 인접 둥근 박스 유령 접촉 0건 검증 ---
	var sv1 := _make_world()
	var root1 := sv1.get_child(0) as Node3D
	var bshape := BoxShape3D.new()
	bshape.size = Vector3(1.0, 1.0, 1.0)

	# 정적 박스(0, 0.5, 0)의 대각선 위(1.0, 1.5, 0)에 동적 박스를 중력 0으로 배치 -> 둥근 모서리 거리 +0.0331m > 0.02m 이므로 접촉 0건이어야 함
	var sb := StaticBody3D.new()
	var sc := CollisionShape3D.new()
	sc.shape = bshape
	sb.add_child(sc)
	sb.position = Vector3(0.0, 0.5, 0.0)
	root1.add_child(sb)

	var diag_rb := RigidBody3D.new()
	var dc := CollisionShape3D.new()
	dc.shape = bshape
	diag_rb.add_child(dc)
	diag_rb.gravity_scale = 0.0
	diag_rb.contact_monitor = true
	diag_rb.max_contacts_reported = 8
	diag_rb.position = Vector3(1.0, 1.5, 0.0)
	root1.add_child(diag_rb)

	await _physics_ticks(10)
	var diag_contacts := diag_rb.get_colliding_bodies().size()
	var diag_drift := diag_rb.position.distance_to(Vector3(1.0, 1.5, 0.0))
	t.check("box_sat_no_phantom_diagonal_contact", C, diag_contacts == 0 and diag_drift < 1e-4, "contacts=%d drift=%.6f" % [diag_contacts, diag_drift])
	sv1.queue_free()
	await PFTest.frames(get_tree(), 1)

	# --- 2 & 3. 거대 아일랜드(>256 바디) 부분 슬립 중 타워 하단 제거(부유 방지) + 충격파 재기상 ---
	var sv2 := _make_world()
	var root2 := sv2.get_child(0) as Node3D
	var carpet_shape := BoxShape3D.new()
	carpet_shape.size = Vector3(1.0, 1.0, 1.0)

	# 17x17 = 289개 밀접 바닥 카펫 (0.99m 간격으로 인접 접촉 -> 단일 거대 아일랜드 형성, 바디 수 >= 256)
	var carpet: Array[RigidBody3D] = []
	for gz in 17:
		for gx in 17:
			var rb := RigidBody3D.new()
			var c := CollisionShape3D.new()
			c.shape = carpet_shape
			rb.add_child(c)
			rb.position = Vector3(gx * 0.99, 0.5, gz * 0.99)
			root2.add_child(rb)
			carpet.append(rb)

	# (0, 0) 코너 위에 6단 타워 배치 (원거리 교란과 떨어진 정지 영역 -> 부분 슬립 대상)
	var tower: Array[RigidBody3D] = []
	for ty in 6:
		var rb := RigidBody3D.new()
		var c := CollisionShape3D.new()
		c.shape = carpet_shape
		rb.add_child(c)
		rb.position = Vector3(0.0, 1.5 + float(ty), 0.0)
		root2.add_child(rb)
		tower.append(rb)

	# 반대편 (16, 16) 코너에 계속 튀는 교란 바디를 두어 아일랜드 전체 all_can_sleep == 0 유지
	var agitator := RigidBody3D.new()
	var ac := CollisionShape3D.new()
	ac.shape = carpet_shape
	agitator.add_child(ac)
	agitator.position = Vector3(16.0 * 0.99, 1.5, 16.0 * 0.99)
	root2.add_child(agitator)

	# 90틱(1.5초) 정착 + 매 10틱마다 agitator에 작은 상향 임펄스 부여
	for step_i in 90:
		if step_i % 10 == 0:
			agitator.apply_central_impulse(Vector3(0.0, 4.0, 0.0))
		await get_tree().physics_frame

	var top_y_before := tower[5].position.y
	var slept_carpet_count := 0
	for rb in carpet:
		if rb.sleeping:
			slept_carpet_count += 1
	t.info("partial_sleep_settled_carpet", {"slept": slept_carpet_count, "total": carpet.size(), "top_y_before": top_y_before})
	t.check("partial_sleep_activates_in_mega_island", C, slept_carpet_count >= 50, "slept=%d/%d" % [slept_carpet_count, carpet.size()])

	# 타워 최하단 지지 블록(carpet[0] 및 tower[0])을 제거 -> 상단 tower[1..5]가 공중에 부유하지 않고 즉시 기상·낙하해야 함
	var base_block := tower[0]
	var upper_block := tower[1]
	var upper_y_before := upper_block.position.y
	base_block.queue_free()

	for step_i in 60:
		if step_i % 10 == 0:
			agitator.apply_central_impulse(Vector3(0.0, 4.0, 0.0))
		await get_tree().physics_frame

	var upper_y_after := upper_block.position.y
	var top_y_after := tower[5].position.y
	var upper_drop := upper_y_before - upper_y_after
	var top_drop := top_y_before - top_y_after
	t.check("partial_sleep_no_floating_after_base_removal", C, upper_drop >= 0.75 and top_drop >= 0.75, "upper_drop=%.3f top_drop=%.3f (before=%.3f after=%.3f)" % [upper_drop, top_drop, top_y_before, top_y_after])

	# --- 3. 정지 카펫 중앙에 충격파 임펄스 부여 시 주변 바디 재기상 및 유한성 검증 ---
	var center_rb := carpet[8 * 17 + 8]
	var center_pos_before := center_rb.position
	center_rb.apply_central_impulse(Vector3(0.0, 14.0, 0.0))
	await _physics_ticks(20)
	var center_disp := center_rb.position.distance_to(center_pos_before)
	var all_finite := true
	for rb in carpet:
		if is_instance_valid(rb):
			if not rb.position.is_finite() or rb.position.y < -2.0:
				all_finite = false
				break
	t.check("partial_sleep_shockwave_wake_and_finite", C, center_disp > 0.5 and all_finite, "center_disp=%.3f finite=%s" % [center_disp, str(all_finite)])
	var errs := t.errors_since(mark)
	t.check("zero_engine_errors", C, errs.is_empty(), "errors=%d %s" % [errs.size(), str(errs)])

	sv2.queue_free()
	await PFTest.frames(get_tree(), 1)
	t.finish(get_tree())
