extends SceneTree

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var demo = load("res://addons/motion_studio_kawaii/demo/kawaii.tscn").instantiate()
	root.add_child(demo)
	demo.set_physics_process(false)
	await process_frame
	demo._select_example(0)
	assert(demo.chains.item_count == 2)
	demo._step()
	assert(not demo.playing and demo.subject.frame == 1)
	demo.sliders.damping[0].value = 0.41
	assert(is_equal_approx(demo.subject.modifier.modifier_specs[0].damping, 0.41))
	demo._reset_settings()
	assert(is_equal_approx(demo.subject.modifier.modifier_specs[0].damping, 0.14))
	var before = demo.subject
	assert(not demo.open_character("res://missing.glb") and demo.subject == before)
	for index in demo.examples.item_count:
		demo._select_example(index)
		assert(demo.examples.selected == index)
		for key in demo.toggles:
			var toggle = demo.toggles[key]
			toggle.button_pressed = not toggle.button_pressed
			toggle.button_pressed = not toggle.button_pressed
		demo._step()
		assert(demo.subject.frame == 1)
		assert(demo.subject.overlay.mesh.get_surface_count() == 1)
		assert(demo.camera.size > 0.5 and demo.camera.size < 10.0)
		print("PASS demo ", demo.examples.get_item_text(index), " focus=", demo.focus, " size=", demo.camera.size)
	print("PASS demo samples=", demo.examples.item_count, " tune, reset, step, view modes and invalid load")
	demo.free()
	await process_frame
	await process_frame
	quit()
