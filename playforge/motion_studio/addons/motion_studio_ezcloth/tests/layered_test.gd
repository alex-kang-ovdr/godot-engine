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
	if not _test_layered_pressure_state():
		quit(1)
		return
	quit(0)

func _test_layered_pressure_state() -> bool:
	var outer := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(0.04, 0, 0),
		Vector3(0, -0.05, 0), Vector3(0.04, -0.05, 0),
	])
	# The first row is pinned (weight 0); the second row remains movable.
	var weights := PackedFloat32Array([0, 0, 1, 1])
	var cloth := Cloth.new()
	assert(cloth.configure(outer, Cloth.grid_indices(2, 2), weights, {}))
	var refs := PackedVector3Array([
		Vector3(0, 0, 0.01), Vector3(0.04, 0, 0.01), Vector3(0, -0.05, 0.01),
		Vector3(0, 0, 0.012), Vector3(0.04, 0, 0.012), Vector3(0, -0.05, 0.012),
	])
	assert(cloth.update_layered_reference(refs))
	var links := PackedFloat32Array()
	# Two distinct reference triangles both press outer vertex 2.
	links.append_array([2, 0, 1, 2, 0, 0, 1, 1, 0.5, -1, 1, 1])
	links.append_array([2, 3, 4, 5, 0, 0, 1, 1, 0.5, -1, 1, 1])
	var sleep_options := {
		"mode": Cloth.LayeredMode.PRESS_AND_SLEEP,
		"priority": 1,
		"reference_priority": 0,
		"direction": Cloth.LayeredDirection.MIN_NORMAL,
	}
	assert(cloth.set_layered_pressure(links, sleep_options))
	assert(cloth.step(outer, Transform3D.IDENTITY, [], 1.0/60, true))
	# Both triangle normals face -Z. A 5 mm gap from Z=10 mm puts the
	# minimum at Z=5 mm, while the original fixed row stays untouched.
	var shifted := outer.duplicate()
	shifted[2].z = 0.02
	assert(cloth.step(shifted, Transform3D.IDENTITY, [], 1.0/60, false))
	assert(absf(cloth.points[2].z-0.005)<0.00001 and cloth.points[0]==outer[0])
	assert(not cloth.remove_layered_vertices(PackedInt32Array([0,99])))
	var state := cloth.read_layered_state()
	var sleeping: PackedByteArray = state.get("sleeping", PackedByteArray())
	var link_counts: PackedInt32Array = state.get("link_counts", PackedInt32Array())
	assert(sleeping.size() == outer.size() and link_counts.size() == outer.size())
	assert(link_counts[2] == 2)
	assert(sleeping[2] == 1)
	assert(sleeping[0] == 0) # Original pin state is normalized and preserved.
	assert(int(state.get("active_count", -1)) == 1)

	# Removing one reference triangle keeps the target asleep; removing the last wakes it.
	assert(cloth.remove_layered_vertices(PackedInt32Array([0, 1, 2])))
	state = cloth.read_layered_state()
	sleeping = state.get("sleeping", PackedByteArray())
	link_counts = state.get("link_counts", PackedInt32Array())
	assert(link_counts[2] == 1 and sleeping[2] == 1)
	assert(cloth.remove_layered_vertices(PackedInt32Array([3, 4, 5])))
	state = cloth.read_layered_state()
	sleeping = state.get("sleeping", PackedByteArray())
	link_counts = state.get("link_counts", PackedInt32Array())
	assert(link_counts[2] == 0 and sleeping[2] == 0)
	assert(int(state.get("active_count", -1)) == 2)

	# The original graph resumes without configure(), even after moving the reference.
	cloth.acceleration = Vector3(0,0,10)
	for tick in 4:
		assert(cloth.step(outer,Transform3D.IDENTITY,[],1.0/60,false))
	assert(cloth.points[2].distance_to(Vector3(0,-0.05,0.005))>0.0001)
	assert(cloth.points[0]==outer[0] and cloth.points[1]==outer[1])

	# Equal priorities are invalid, and PRESS leaves vertices awake.
	var invalid := sleep_options.duplicate()
	invalid["priority"] = 0
	assert(not cloth.set_layered_pressure(links, invalid))
	var press_options := sleep_options.duplicate()
	press_options["mode"] = Cloth.LayeredMode.PRESS
	assert(cloth.set_layered_pressure(links, press_options))
	state = cloth.read_layered_state()
	sleeping = state.get("sleeping", PackedByteArray())
	link_counts = state.get("link_counts", PackedInt32Array())
	assert(link_counts[2] == 2 and sleeping[2] == 0)
	assert(cloth.set_layered_pressure(links, sleep_options))
	assert(cloth.update_layered_reference(refs.slice(0,3)))
	assert(cloth.read_layered_state().link_counts[2]==1)
	assert(cloth.update_layered_reference(PackedVector3Array()))
	assert(cloth.read_layered_state().active_count==2)
	assert(cloth.update_layered_reference(refs))
	assert(cloth.set_layered_pressure(links, sleep_options))
	cloth.clear_layered_links()
	state = cloth.read_layered_state()
	link_counts = state.get("link_counts", PackedInt32Array())
	assert(link_counts[2] == 0)
	assert(int(state.get("active_count", -1)) == 2)
	var auto := sleep_options.duplicate()
	auto["outwardHint"] = Vector3.FORWARD
	auto["minGapCm"] = 0.5
	var triangle := PackedInt32Array([0,1,2])
	assert(cloth.bind_layered_external(refs.slice(0,3),triangle,auto)==2)
	assert(cloth.read_layered_state().active_count==0)
	assert(cloth.step(shifted,Transform3D.IDENTITY,[],1.0/60,false))
	assert(cloth.points[2].z<shifted[2].z)
	cloth.clear_layered_links()
	assert(cloth.read_layered_state().active_count==2)
	print("PASS layered pressure state links=2 last-link-wake=1 pins=preserved")
	return true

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
