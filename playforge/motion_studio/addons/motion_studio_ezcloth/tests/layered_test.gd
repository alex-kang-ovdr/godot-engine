extends SceneTree

# EzClothSolver GDExtension의 LayeredSpring 바인딩과 Cloth 래퍼 통합 검수 테스트.
const Cloth = preload("../runtime/cloth.gd")

func _initialize() -> void:
	if not Cloth.available():
		push_error("Missing EzClothSolver native extension")
		quit(1)
		return
	if not _test_external_layered():
		quit(1)
		return
	if not _test_multi_layer_offset():
		quit(1)
		return
	if not _test_zero_overhead_without_links():
		quit(1)
		return
	quit(0)

# 단일 내곽 시트에 대해 강한 역풍/중력(-Z)으로 밀어 넣어도 레이어 역전이 0건인지 검증한다.
func _test_external_layered() -> bool:
	var outer := PackedVector3Array()
	var weights := PackedFloat32Array()
	for r in 4:
		for c in 3:
			outer.append(Vector3(float(c - 1) * 0.03, -float(r) * 0.04, 0.012))
			weights.append(0.0 if r == 0 else 1.0)
	var tris := Cloth.grid_indices(3, 4)

	var inner := PackedVector3Array([
		Vector3(-0.08, -0.18, 0.0),
		Vector3( 0.08, -0.18, 0.0),
		Vector3(-0.08,  0.04, 0.0),
		Vector3( 0.08,  0.04, 0.0),
	])
	var inner_tris := PackedInt32Array([0, 1, 2, 1, 3, 2])

	var c_off := Cloth.new()
	var c_on := Cloth.new()
	var cfg := {"maxTravelCm": 25.0, "subSteps": 2, "targetFramerate": 60, "useFixedTimeStep": false}
	assert(c_off.configure(outer, tris, weights, cfg))
	assert(c_on.configure(outer, tris, weights, cfg))

	var bound := c_on.bind_layered_external(inner, inner_tris, {
		"minGapCm": 0.6,
		"minGapFloorCm": 0.3,
		"restGapRatio": 0.75,
		"maxBindDistCm": 10.0,
		"stiffness": 0.95,
		"outwardHint": Vector3(0, 0, 1),
	})
	assert(bound == 9)
	assert(int(c_on.read_spring_counts().get("layered", 0)) == 9)
	assert(int(c_off.read_spring_counts().get("layered", 0)) == 0)

	c_off.acceleration = Vector3(0, -4, -18)
	c_on.acceleration = Vector3(0, -4, -18)
	for tick in 45:
		assert(c_on.update_layered_reference(inner))
		assert(c_off.step(outer, Transform3D.IDENTITY, [], 1.0 / 60.0, tick == 0))
		assert(c_on.step(outer, Transform3D.IDENTITY, [], 1.0 / 60.0, tick == 0))

	var min_z_off := INF
	var min_z_on := INF
	for i in range(3, outer.size()):
		min_z_off = minf(min_z_off, c_off.points[i].z)
		min_z_on = minf(min_z_on, c_on.points[i].z)
	var st := c_on.read_layered_stats()
	print("PASS layered external bound=%d min_z_off=%.4fm min_z_on=%.4fm post_inv=%d solve_ns=%d" % [
		bound, min_z_off, min_z_on, int(st.get("post_inversions", -1)), int(st.get("solve_ns", 0))
	])
	assert(min_z_off < 0.0)
	assert(min_z_on >= 0.0055)
	assert(int(st.get("post_inversions", 1)) == 0)
	return true

# append + innerVertexOffset으로 다중 내곽 레이어(이브 넥타이: 가슴+앞플랩 패턴)를 동시 바인딩 검증한다.
func _test_multi_layer_offset() -> bool:
	var outer := PackedVector3Array()
	var weights := PackedFloat32Array()
	for r in 3:
		for c in 2:
			outer.append(Vector3(float(c) * 0.02 - 0.01, -float(r) * 0.05, 0.02))
			weights.append(0.0 if r == 0 else 1.0)
	var tris := Cloth.grid_indices(2, 3)

	var layer0 := PackedVector3Array([
		Vector3(-0.05, -0.15, 0.0), Vector3(0.05, -0.15, 0.0),
		Vector3(-0.05,  0.02, 0.0), Vector3(0.05,  0.02, 0.0),
	])
	var layer1 := PackedVector3Array([
		Vector3(-0.05, -0.15, 0.008), Vector3(0.05, -0.15, 0.008),
		Vector3(-0.05,  0.02, 0.008), Vector3(0.05,  0.02, 0.008),
	])
	var qtris := PackedInt32Array([0, 1, 2, 1, 3, 2])
	var cloth := Cloth.new()
	assert(cloth.configure(outer, tris, weights, {"maxTravelCm": 20.0, "useFixedTimeStep": false}))
	var b0 := cloth.bind_layered_external(layer0, qtris, {
		"minGapCm": 0.4, "outwardHint": Vector3(0, 0, 1), "append": false, "innerVertexOffset": 0
	})
	var b1 := cloth.bind_layered_external(layer1, qtris, {
		"minGapCm": 0.6, "outwardHint": Vector3(0, 0, 1), "append": true, "innerVertexOffset": 4
	})
	assert(b0 == 4 and b1 == 4)
	var combined := PackedVector3Array()
	combined.append_array(layer0)
	combined.append_array(layer1)
	cloth.acceleration = Vector3(0, -2, -20)
	for tick in 30:
		assert(cloth.update_layered_reference(combined))
		assert(cloth.step(outer, Transform3D.IDENTITY, [], 1.0 / 60.0, tick == 0))
	var st := cloth.read_layered_stats()
	assert(int(st.get("count", 0)) == 8)
	assert(int(st.get("post_inversions", 1)) == 0)
	# 레이어1(z=0.008) + minGap(0.006) = 0.014m 이상 유지 확인
	assert(cloth.points[4].z >= 0.0135)
	cloth.clear_layered_links()
	assert(int(cloth.read_spring_counts().get("layered", -1)) == 0)
	print("PASS layered multi-layer offset b0=%d b1=%d tip_z=%.4fm" % [b0, b1, cloth.points[4].z])
	return true

# 링크가 없을 때 solve_ns == 0 인지 검증한다.
func _test_zero_overhead_without_links() -> bool:
	var outer := PackedVector3Array([Vector3(0, 0, 0), Vector3(0.04, 0, 0), Vector3(0, -0.05, 0), Vector3(0.04, -0.05, 0)])
	var cloth := Cloth.new()
	assert(cloth.configure(outer, Cloth.grid_indices(2, 2), PackedFloat32Array([0, 0, 1, 1]), {"useFixedTimeStep": false}))
	cloth.acceleration = Vector3(0, -9.81, 0)
	assert(cloth.step(outer, Transform3D.IDENTITY, [], 1.0 / 60.0, true))
	assert(cloth.step(outer, Transform3D.IDENTITY, [], 1.0 / 60.0, false))
	var st := cloth.read_layered_stats()
	assert(int(st.get("count", -1)) == 0 and int(st.get("solve_ns", -1)) == 0)
	print("PASS layered zero-overhead count=0 solve_ns=0")
	return true
