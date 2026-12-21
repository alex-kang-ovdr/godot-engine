extends SceneTree

var errors := 0
var lab

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, reason: String) -> void:
	if not ok:
		push_error(reason)
		errors += 1

func capture(index: int, label: String) -> Image:
	for f in 8:
		await process_frame
	await RenderingServer.frame_post_draw
	var im := root.get_texture().get_image()
	check(im.save_png("res://results/port_%d_%s.png" % [index,label]) == OK,"Capture failed")
	print("P1_CAPTURE ",index," ",label," draws=",Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	return im

func test_mask(index: int) -> void:
	lab.mask_mode.select(0)
	lab.profile_toggle.button_pressed = false
	lab.select_stage(index)
	var normal := await capture(index,"npr")
	var mask: Image = lab.selection.viewport.get_texture().get_image()
	check(mask.get_size() == normal.get_size()/2,"Half resolution mismatch")
	var visible := 0
	var hidden := 0
	for y in range(0,mask.get_height(),3):
		for x in range(0,mask.get_width(),3):
			var pixel := mask.get_pixel(x,y)
			if pixel.r > 0.5:
				if pixel.g > 0.5:
					hidden += 1
				else:
					visible += 1
	print("P1_MASK visible=",visible," hidden=",hidden)
	check(visible > 100 and hidden > 30,"Missing visible or occluded pixels")
	# Move the wall behind the character. The same projected region must no
	# longer be tagged as obscured, even though both meshes are still present.
	lab.selection.wall.position.z = -1.1
	for f in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	var behind: Image = lab.selection.viewport.get_texture().get_image()
	var behind_count := 0
	for y in range(0,behind.get_height(),3):
		for x in range(0,behind.get_width(),3):
			var px := behind.get_pixel(x,y)
			if px.r > 0.5 and px.g > 0.5:
				behind_count += 1
	check(behind_count < hidden/10.0,"Depth order ignored")
	lab.selection.wall.position.z = 1.17
	lab.mask_debug.button_pressed = true
	var debug := await capture(index,"mask")
	check(debug.get_data() != normal.get_data(),"Mask debug inactive")
	lab.mask_debug.button_pressed = false
	lab.profile_toggle.button_pressed = true
	var variant := await capture(index,"alternate")
	check(variant.get_data() != normal.get_data(),"UE preset unchanged")
	lab.profile_toggle.button_pressed = false
	lab.mask_mode.select(1)
	lab.select_stage(index)
	await capture(index,"full")
	check(lab.selection.viewport.size == normal.get_size(),"Full resolution mismatch")
	lab.mask_mode.select(2)
	lab.select_stage(index)
	var off := await capture(index,"off")
	check(not is_instance_valid(lab.selection.viewport),"Mask viewport still active")
	check(off.get_data() != normal.get_data(),"Effect has no visible result")
	if index == 18:
		lab.mask_mode.select(3)
		lab.select_stage(index)
		var direct := await capture(index,"material")
		check(not is_instance_valid(lab.selection.viewport) and direct.get_data() != off.get_data(),"Material hatch failed")

func inspect_rig(index: int) -> Skeleton3D:
	var rigs: Array = lab.subject.find_children("*","Skeleton3D",true,false)
	var bound := {}
	var count := 0
	for mesh in lab.subject.find_children("*","MeshInstance3D",true,false):
		if mesh.is_visible_in_tree() and mesh.skin:
			var skeleton: Skeleton3D = mesh.get_node_or_null(mesh.skeleton)
			check(skeleton != null,"Missing skeleton for " + mesh.name)
			if skeleton:
				bound[skeleton] = true
			count += 1
	print("P1_RIG ",index," skins=",count," active=",bound.size()," nodes=",rigs.size())
	check(count >= (7 if index == 19 else 4) and bound.size() == 1,"Character parts must share one skeleton")
	if bound.is_empty():
		return null
	var rig: Skeleton3D = bound.keys()[0]
	check(rig.get_bone_count() >= (63 if index == 19 else 68),"Incomplete bone hierarchy")
	return rig

func test_hero(index: int) -> void:
	lab.select_stage(index)
	var first := await capture(index,"npr")
	var rig := inspect_rig(index)
	if not rig:
		return
	var bone := rig.find_bone("upperarm_l")
	check(bone >= 0,"No upper arm joint")
	if bone >= 0:
		var rest := rig.get_bone_global_pose(bone)
		lab.heroes[index-19].advance(0.8)
		var pose := await capture(index,"pose")
		check(not rest.is_equal_approx(rig.get_bone_global_pose(bone)),"Arm pose unchanged")
		check(pose.get_data() != first.get_data(),"No skin deformation")
	lab.heroes[index-19].advance(-0.8)
	lab.swap.button_pressed = true
	var second := await capture(index,"alternate")
	check(inspect_rig(index) == rig,"Swapping replaced the skeleton")
	check(first.get_data() != second.get_data(),"Loadout unchanged")
	lab.swap.button_pressed = false
	var restored := await capture(index,"restored")
	check(first.get_data() == restored.get_data(),"Loadout did not restore deterministically")
	lab.compare.button_pressed = true
	await capture(index,"compare")
	check(lab.companion.rig != rig and lab.companion.alternate,"Comparison actor not independent")
	lab.compare.button_pressed = false
	lab.baseline = true
	lab.select_stage(index)
	var pbr := await capture(index,"pbr")
	check(first.get_data() != pbr.get_data(),"PBR and NPR match")
	lab.baseline = false

func run() -> void:
	lab = load("res://demo/npr/lab.tscn").instantiate()
	root.add_child(lab)
	lab.hud.visible = false
	lab.spinning = false
	for index in [17,18,19,20]:
		if lab.stage_menu.is_item_disabled(index):
			check(false,"Missing local stage %d" % index)
			continue
		if index < 19:
			await test_mask(index)
		else:
			await test_hero(index)
	lab.select_stage(0)
	lab.queue_free()
	await process_frame
	await process_frame
	print("NPR_FINAL_DONE errors=",errors)
	quit(mini(errors,1))

