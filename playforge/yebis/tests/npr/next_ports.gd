extends SceneTree

var errors := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, reason: String) -> void:
	if not ok:
		push_error(reason)
		errors += 1

func capture(index: int, variant: String) -> Image:
	for frame in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(not image.is_empty(),"No frame")
	check(image.save_png("res://results/port_%d_%s.png" % [index,variant]) == OK,"Cannot save frame")
	print("NPR_NEXT ",index," ",variant," draws=",Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	return image

func run() -> void:
	var lab = load("res://demo/npr/lab.tscn").instantiate()
	root.add_child(lab)
	lab.hud.visible = false
	lab.spinning = false
	for index in [13,14,15,16]:
		if lab.stage_menu.is_item_disabled(index):
			check(false,"Missing inputs for " + lab.TITLES[index])
			continue
		lab.baseline = false
		lab.select_stage(index)
		check(lab.subject.get_child_count() > 1,"Empty scene")
		var npr: Image = await capture(index,"npr")
		if index == 13:
			check(lab.subject.get_child_count() == 8,"Expected water, dock, boat, four rocks and floor")
			var start: Transform3D = lab.coast.boat.transform
			lab.coast.advance(1.1)
			check(not start.is_equal_approx(lab.coast.boat.transform),"Boat did not move")
			var moved: Image = await capture(index,"motion")
			check(moved.get_data() != npr.get_data(),"Frozen waves")
			lab.foam_toggle.button_pressed = false
			var clear: Image = await capture(index,"nofoam")
			check(clear.get_data() != moved.get_data(),"Contact foam unchanged")
			lab.foam_toggle.button_pressed = true
		if index == 14:
			check(lab.prints.lines.size() == 3,"Missing cel style")
			lab.ink = false
			lab.select_stage(index)
			var plain: Image = await capture(index,"noink")
			check(plain.get_data() != npr.get_data(),"Ink toggle unchanged")
			lab.ink = true
		if index == 15:
			check(lab.subject.get_child_count() == 15,"Expected three turrets, bases, rocks and five flower clusters")
			var petals: ShaderMaterial = lab.subject.get_child(9).get_surface_override_material(0)
			check(petals.get_shader_parameter("cutout") != null,"Missing flower alpha mask")
		if index == 16:
			var house: MeshInstance3D = lab.subject.get_child(0)
			check(house.mesh.get_surface_count() == 7,"Missing house material slots")
			var bounds := house.transform * house.get_aabb()
			check(absf(bounds.position.y) < 0.001 and absf(bounds.size.y - 3.2) < 0.001,"House framing")
			var roof: ShaderMaterial = house.get_surface_override_material(2)
			check(roof.get_shader_parameter("albedo_tex") != null,"Missing roof texture")
		lab.baseline = true
		lab.select_stage(index)
		var pbr: Image = await capture(index,"pbr")
		check(pbr.get_data() != npr.get_data(),"No NPR difference for " + lab.TITLES[index])
	lab.queue_free()
	await process_frame
	await process_frame
	print("NPR_NEXT_DONE errors=",errors)
	quit(mini(errors,1))
