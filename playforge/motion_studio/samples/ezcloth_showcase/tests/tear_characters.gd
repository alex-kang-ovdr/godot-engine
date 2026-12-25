extends SceneTree

var errors := 0

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var paragon = load("res://demo/paragon_ten.tscn").instantiate()
	root.add_child(paragon)
	paragon.set_physics_process(false)
	for i in paragon._catalog.size():
		if i: paragon._switch_character(i)
		paragon._advance_frame(1.0/60,true)
		var id: String = paragon._catalog[i].id
		if "hair" in paragon.sparrow.cloak_section.name.to_lower():
			if not paragon.tear.points.is_empty(): errors+=1
			continue
		var size_before: int = paragon.sparrow.cloak_section.uvs.size()
		probe(paragon.tear,id)
		for j in 8: paragon._advance_frame(1.0/60)
		if paragon.sparrow.cloak_section.uvs.size()!=size_before: errors+=1
		paragon._mend_cloth()
		if paragon.tear.tear_count or paragon.tear.points.size()!=paragon.sparrow.cloak_points.size(): errors+=1
	paragon.free()
	var ten = load("res://demo/ten.tscn").instantiate()
	root.add_child(ten)
	ten.set_physics_process(false)
	for i in 2:
		ten._load_preset(i)
		probe(ten.tear,"TEN_%02d"%(i+2))
		for j in 12: ten._physics_process(1.0/60)
		for v in ten.tear.points:
			if not v.is_finite(): errors+=1
	ten.free()
	print("CLOTH CHARACTER errors=",errors)
	quit(1 if errors else 0)

func probe(t, label: String) -> void:
	var base: PackedVector3Array = t.points.duplicate()
	var indices: PackedInt32Array = t.indices.duplicate()
	for v in range(base.size()/2,base.size()):
		if not t._interior(v): continue
		t.grab_vertex(v)
		t.drag(Vector3(0.18,0.06,0.11))
		t.step(base)
		t.release()
		if t.tear_count>0: break
		t.reset()
	if t.tear_count!=1 or t.indices==indices or indices.size()!=t.indices.size() or t.points.size()<=base.size():
		push_error(label+" tear failed")
		errors+=1
	print(label," ",base.size()," -> ",t.points.size()," faces ",indices.size()/3)
