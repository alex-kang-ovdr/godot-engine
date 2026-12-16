extends SceneTree

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var lab := preload("res://demo/gallery.tscn").instantiate()
	root.add_child(lab)
	await process_frame
	assert(lab.list.item_count == 27)
	var rig := lab.specimen.model.get_child(0) as Skeleton3D
	assert(rig.get_bone_count() == 13)
	for side in [-1,1]:
		var foot := rig.find_bone("foot_l" if side < 0 else "foot_r")
		var expected := Vector3(side * .17, -1.11, .075)
		assert(rig.get_bone_global_pose(foot).origin.is_equal_approx(expected))
		assert(rig.get_child(foot).position.is_equal_approx(expected))
	var hero_button := lab.find_children("*","CheckButton",true,false).filter(func(b): return b.text == "Skin")[0] as CheckButton
	hero_button.button_pressed = true
	assert(lab.specimen.model.get_child(0).get("skeleton") is Skeleton3D)
	hero_button.button_pressed = false
	lab.tab.current_tab = 1
	assert(lab.list.item_count == 46)
	lab.filter.text = "no_such_sample"
	lab.filter.text_changed.emit(lab.filter.text)
	assert(not lab.specimen.visible)
	lab.filter.text = "pencil"
	lab.filter.text_changed.emit(lab.filter.text)
	assert(lab.list.item_count == 1 and lab.specimen.current == "M_MED_Pencil_A")
	lab.slider.value = .72
	assert(is_equal_approx(lab.specimen.material.get_shader_parameter("phase"),.72))
	lab.filter.text = ""
	lab.filter.text_changed.emit(lab.filter.text)
	lab._choose(44)
	lab.list.select(44)
	lab.list.ensure_current_is_visible()
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://results/gallery-ui.png")
	lab.tab.current_tab = 0
	assert(lab.list.item_count == 27 and lab.specimen.current == "M_CharacterParent_2023")
	print("NAVIGATION_OK")
	quit()
