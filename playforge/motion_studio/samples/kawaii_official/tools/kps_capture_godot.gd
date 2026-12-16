extends SceneTree

## Render the Godot reconstruction through every per-example camera at the UE capture frames and collect
## evidence:  .local-assets/evidence/
##   original/<id>_fNNN.png     UE 5.6 reference (copied from ue_export/ref)
##   studio/<id>_fNNN.png       Godot reconstruction, same camera / resolution / simulation frame
##   compare/<id>_fNNN.png      2x2: original | studio / overlay 50% | difference x3
##   metrics.json               per shot MAE + large-diff ratio
## Needs a rendering display driver (not --headless); kps_pipeline.py launches it off-screen, unfocused.
## Optional user args:  -- --examples=1-2,2-1  --frames=60

const CompareScene := preload("res://scenes/kps_compare.tscn")
const OUT := "res://.local-assets/evidence"


func _initialize() -> void:
	call_deferred("_run")


func _arg(name: String, def: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--%s=" % name):
			return a.split("=", true, 1)[1]
	return def


func _wait_frames(n: int) -> void:
	for _i in n:
		await process_frame
	await RenderingServer.frame_post_draw


func _run() -> void:
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_NO_FOCUS, true)
	var out_abs := ProjectSettings.globalize_path(OUT)
	for sub in ["original", "studio", "compare"]:
		DirAccess.make_dir_recursive_absolute(out_abs + "/" + sub)
	var cmp: KpsCompare = CompareScene.instantiate()
	cmp.show_panel = false
	root.add_child(cmp)
	await _wait_frames(2)
	var ids := cmp.world.example_ids()
	var only := _arg("examples", "")
	if only != "":
		ids = PackedStringArray(only.split(","))
	var frames: Array = []
	for f in cmp.world.capture_frames():
		frames.append(int(f.frame))
	var only_f := _arg("frames", "")
	if only_f != "":
		frames = Array(only_f.split(",")).map(func(s): return int(s))
	var metrics := {}
	for id in ids:
		for frame in frames:
			cmp.example_id = id
			cmp.capture_frame = str(frame)
			cmp.refresh()
			await _wait_frames(3)
			var shot := "%s_f%03d" % [id, frame]
			var g := cmp.viewport.get_texture().get_image()
			g.convert(Image.FORMAT_RGB8)
			g.save_png(out_abs + "/studio/" + shot + ".png")
			var u := Image.load_from_file(ProjectSettings.globalize_path(cmp.ue_reference_path(id, frame)))
			if u != null and not u.is_empty():
				u.convert(Image.FORMAT_RGB8)
				u.save_png(out_abs + "/original/" + shot + ".png")
				_compose(g, u).save_png(out_abs + "/compare/" + shot + ".png")
			var m := cmp.compute_metrics()
			m["sim_steps"] = cmp.world.step_index
			m["characters"] = cmp.world.active_runtimes().size()
			metrics[shot] = m
			print("KPS_SHOT %s mae=%.4f large=%.3f" % [shot, float(m.get("mae", -1.0)), float(m.get("large_diff_ratio", -1.0))])
	var f := FileAccess.open(out_abs + "/metrics.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(metrics, " ", true))
	print("KPS_CAPTURE_GODOT_DONE shots=%d" % metrics.size())
	quit(0)


func _compose(g: Image, u: Image) -> Image:
	var w := 800
	var h := 450
	var gs := g.duplicate()
	var us := u.duplicate()
	gs.resize(w, h, Image.INTERPOLATE_BILINEAR)
	us.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var ov := Image.create(w, h, false, Image.FORMAT_RGB8)
	var df := Image.create(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		for x in w:
			var a: Color = gs.get_pixel(x, y)
			var b: Color = us.get_pixel(x, y)
			ov.set_pixel(x, y, a.lerp(b, 0.5))
			df.set_pixel(x, y, Color(minf(absf(a.r - b.r) * 3.0, 1.0), minf(absf(a.g - b.g) * 3.0, 1.0), minf(absf(a.b - b.b) * 3.0, 1.0)))
	var out := Image.create(w * 2, h * 2, false, Image.FORMAT_RGB8)
	out.blit_rect(us, Rect2i(0, 0, w, h), Vector2i(0, 0))
	out.blit_rect(gs, Rect2i(0, 0, w, h), Vector2i(w, 0))
	out.blit_rect(ov, Rect2i(0, 0, w, h), Vector2i(0, h))
	out.blit_rect(df, Rect2i(0, 0, w, h), Vector2i(w, h))
	return out
