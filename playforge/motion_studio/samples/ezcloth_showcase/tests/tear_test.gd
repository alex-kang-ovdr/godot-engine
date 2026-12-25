extends SceneTree
const Tear = preload("res://scripts/tear_surface.gd")

func _initialize() -> void:
	var x := PackedVector3Array()
	var ids := PackedInt32Array()
	var mobility := PackedFloat32Array()
	for y in 19:
		for i in 21:
			var a := x.size()
			x.append(Vector3(i * 0.02, -y * 0.02, 0))
			mobility.append(0 if y < 2 else 1)
			if y > 0 and i > 0:
				ids.append_array([a-22,a-1,a,a-22,a,a-21])
	var cloth := Tear.new()
	cloth.bind_surface(x,ids,mobility)
	if not cloth.grab_vertex(220):return fail("grab")
	cloth.drag(Vector3(.028,0,0))
	for i in 10:cloth.step(x)
	if cloth.tear_count or cloth.points[220].distance_to(x[220]) < .01:return fail("gentle pull")
	cloth.release()
	for i in 40:cloth.step(x)
	if cloth.tear_count or cloth.indices!=ids:return fail("release")
	if not cloth.grab_vertex(220):return fail("second grab")
	for i in 32:
		cloth.drag(Vector3(.007*i,.001*i,0))
		cloth.step(x)
	cloth.release()
	for i in 70:cloth.step(x)
	if cloth.tear_count!=1 or cloth.points.size()<=x.size() or cloth.indices==ids:return fail("no split")
	if cloth.indices.size()!=ids.size():return fail("deleted triangles")
	var gap := 0.0
	for i in range(x.size(),cloth.points.size()):
		gap=maxf(gap,cloth.points[i].distance_to(cloth.points[cloth.source[i]]))
	for i in 42:
		if cloth.points[i].distance_to(x[i])>.00001:return fail("pins")
	print("split verts ",cloth.points.size()-x.size()," gap_m ",gap," peak ",cloth.peak_strain)
	if gap < .008:return fail("edges closed")
	cloth.reset()
	if cloth.indices!=ids or cloth.points!=x:return fail("reset")
	print("PASS tear")
	quit(0)

func fail(message:String) -> void:
	push_error(message)
	quit(1)
