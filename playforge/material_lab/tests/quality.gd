extends SceneTree

func _initialize() -> void:
	call_deferred("_run")


func _shot(label: String) -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	if img.save_png("res://results/"+label+".png") != OK:
		push_error("Cannot save "+label)
	return img


func _run() -> void:
	Engine.time_scale = 0.0
	var studio := preload("res://demo/studio.gd").new()
	root.add_child(studio)
	var spec := studio.specimen
	spec.show_hero = true
	spec.select("M_CharacterParent_2023")
	spec.step(.4)
	var front := await _shot("hero_front")
	spec.step(1.45)
	var gait := await _shot("hero_pose")
	assert(front.get_data()!=gait.get_data())
	spec.rotation.y = 2.68
	await _shot("hero_cape")
	spec.rotation.y = .18
	spec.select("M_MASTER_AnimeShading")
	spec.step(.4)
	var base := await _shot("hero_npr")
	studio.post.set_mode(1)
	var split := await _shot("hero_split")
	studio.post.set_mode(2)
	var post := await _shot("hero_post")
	var changed := 0
	var half := base.get_width()/2
	for y in range(0,base.get_height(),6):
		for x in range(0,base.get_width(),6):
			if abs(x-half)<5:
				continue
			var original := base.get_pixel(x,y)
			var fx := post.get_pixel(x,y)
			if original != fx:
				changed += 1
			var expected := original if x < half else fx
			assert((Vector3(expected.r,expected.g,expected.b)-Vector3(split.get_pixel(x,y).r,split.get_pixel(x,y).g,split.get_pixel(x,y).b)).length() < .025)
	assert(changed > 100)
	print("QUALITY_OK changed_samples=",changed)
	quit()
