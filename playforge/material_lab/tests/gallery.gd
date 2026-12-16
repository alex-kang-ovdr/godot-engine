extends SceneTree

const Studio := preload("res://demo/studio.gd")
const OUT := "res://results/gallery/"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Engine.time_scale = 0.0
	var studio := Studio.new()
	root.add_child(studio)
	var spec := studio.specimen
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var seen := {}
	for id in Studio.IDS:
		if seen.has(id):
			push_error("Duplicate ID " + id)
			quit(1)
			return
		seen[id] = true
		spec.amount = .45
		spec.select(id)
		if not spec.material or not spec.material.shader:
			push_error("Missing shader " + id)
			quit(1)
			return
		print("RENDER ",id)
		for level in [.45,.83]:
			spec.adjust(level)
			spec.step(1.25)
			await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			var path: String = OUT + id + ("_b" if level > .5 else "") + ".png"
			if img.save_png(path) != OK:
				quit(1)
				return
	print("RENDER_COUNT ",seen.size())
	quit(0 if seen.size() == 73 else 1)
