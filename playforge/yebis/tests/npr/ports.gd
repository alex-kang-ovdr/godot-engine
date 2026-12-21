extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var lab = load("res://demo/npr/lab.tscn").instantiate()
	root.add_child(lab)
	lab.spinning = false
	lab.hud.visible = false
	var errors := 0
	for index in [10,11,12]:
		if lab.stage_menu.is_item_disabled(index):
			push_error("Missing P1 inputs for stage %d" % index)
			errors += 1
			continue
		var previous := PackedByteArray()
		for variant in (["npr","pbr","flat"] if index == 11 else ["npr","pbr"]):
			lab.baseline = variant == "pbr"
			lab.environments.unshaded = variant == "flat"
			lab.select_stage(index)
			var instances := 0
			for child in lab.subject.get_children():
				if child is MultiMeshInstance3D:
					instances += child.multimesh.instance_count
			if lab.subject.get_child_count() != {10:7,11:6,12:4}[index] or instances != {10:15,11:8,12:0}[index]:
				print("Unexpected node count ",index," ",lab.subject.get_child_count())
				errors += 1
			for f in 6:
				await process_frame
			await RenderingServer.frame_post_draw
			var im := root.get_texture().get_image()
			if im.is_empty() or im.get_data() == previous or im.save_png("res://results/port_%d_%s.png" % [index,variant]) != OK:
				errors += 1
			previous = im.get_data()
			print("NPR_PORT ", index," ",variant," draws=",Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var strip := ""
	for path in lab.local.lut_paths():
		if path.ends_with("/Base/BlueContrast.png"):
			strip = path
	if strip.is_empty():
		push_error("Missing Amplify BlueContrast")
		errors += 1
	else:
		lab.baseline = false
		lab.environments.unshaded = false
		lab.select_stage(11)
		var group_found := false
		for i in range(1, lab.lut_group.item_count):
			if lab.lut_group.get_item_metadata(i) == strip.get_base_dir():
				lab.lut_group.select(i)
				lab.lut_group.item_selected.emit(i)
				group_found = true
				break
		if not group_found:
			errors += 1
		for i in range(1, lab.looks.item_count):
			if lab.looks.get_item_metadata(i) == strip:
				lab.looks.select(i)
				lab.looks.item_selected.emit(i)
				break
		if lab.selected_lut.is_empty():
			errors += 1
		for f in 10:
			await process_frame
		await RenderingServer.frame_post_draw
		var graded := root.get_texture().get_image()
		if graded.save_png("res://results/port_amplify.png") != OK:
			errors += 1
		var before := Image.load_from_file(ProjectSettings.globalize_path("res://results/port_11_npr.png"))
		if before.get_data() == graded.get_data():
			errors += 1
		lab.lut_group.item_selected.emit(0)
		if not lab.selected_lut.is_empty() or lab.looks.visible:
			errors += 1
	print("NPR_PORTS_DONE errors=",errors)
	lab.queue_free()
	await process_frame
	await process_frame
	quit(mini(errors,1))
