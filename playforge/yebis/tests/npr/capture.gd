extends SceneTree

var failed := false

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, what: String) -> void:
	if not ok:
		push_error(what)
		failed = true

func run() -> void:
	var lab = load("res://demo/npr/lab.tscn").instantiate()
	root.add_child(lab)
	lab.spinning = false
	lab.count = 10
	var out := ProjectSettings.globalize_path("res://results/"+RenderingServer.get_current_rendering_method())
	DirAccess.make_dir_recursive_absolute(out)
	for i in 10:
		lab.hud.visible = i == 9
		lab.manual = i == 7
		lab.fx = i == 8
		var before: Image
		for base in [true,false]:
			lab.baseline = base
			lab.select_stage(i if i < 7 else [3,0,4][i-7])
			if i in [0,2,6]:
				check(lab.anims.size() == (10 if i == 6 else (2 if i == 0 else 1)),"Missing idle clip")
			if not base:
				check(not lab.kit.active.is_empty(),"No shader materials")
			for f in 8:
				await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			check(img.save_png(out+"/%02d_%s.png" % [i,"base" if base else "npr"]) == OK,"PNG write")
			img.resize(96,54,Image.INTERPOLATE_BILINEAR)
			img.convert(Image.FORMAT_RGB8)
			if base:
				before = img
			else:
				var diff := 0.0
				for y in 54:
					for x in 96:
						var a := img.get_pixel(x,y)
						var b := before.get_pixel(x,y)
						diff += absf(a.r-b.r)+absf(a.g-b.g)+absf(a.b-b.b)
				print("NPR_COMPARE stage=",i," RGB_delta=",diff)
				check(diff > 1.0,"Identical A/B images")
	lab.queue_free()
	await process_frame
	await process_frame
	print("NPR_CAPTURE_OK" if not failed else "NPR_CAPTURE_FAILED")
	quit(1 if failed else 0)

