extends SceneTree

# Headless Lanczos downscaler for extracted Paragon PNG textures.
# Usage: godot --headless --script res://addons/paragon_materials/tools/resize_textures.gd -- --dir <dir> --max-size 1024

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var dir_path := ""
	var max_size := 1024
	var swap_rb := false
	for i in args.size():
		if args[i] == "--dir" and i + 1 < args.size():
			dir_path = args[i + 1]
		elif args[i] == "--max-size" and i + 1 < args.size():
			max_size = maxi(64, int(args[i + 1]))
		elif args[i] == "--swap-rb":
			swap_rb = true

	if dir_path.is_empty():
		push_error("Missing --dir argument")
		quit(1)
		return

	var marker_path := dir_path.path_join(".needs_swap_rb")
	var do_swap := false
	var swap_only_files := {}
	if swap_rb:
		if FileAccess.file_exists(marker_path):
			do_swap = true
			var marker_txt := FileAccess.get_file_as_string(marker_path)
			for line in marker_txt.split("\n"):
				var trimmed := line.strip_edges()
				if trimmed.to_lower().ends_with(".png"):
					swap_only_files[trimmed.to_lower()] = true
		else:
			print("SKIP_SWAP_RB (already converted, no .needs_swap_rb marker): " + dir_path)

	var da := DirAccess.open(dir_path)
	if da == null:
		push_error("Cannot open dir: " + dir_path)
		quit(1)
		return

	var resized := 0
	var skipped := 0
	da.list_dir_begin()
	var fname := da.get_next()
	while not fname.is_empty():
		if not da.current_is_dir() and fname.to_lower().ends_with(".png"):
			var full := dir_path.path_join(fname)
			var img := Image.load_from_file(full)
			if img == null or img.is_empty():
				push_error("Failed to load PNG: " + full)
				quit(1)
				return
			var w := img.get_width()
			var h := img.get_height()
			var mx := maxi(w, h)
			var did_change := false
			if mx > max_size:
				var scale := float(max_size) / float(mx)
				var nw := maxi(1, roundi(float(w) * scale))
				var nh := maxi(1, roundi(float(h) * scale))
				img.resize(nw, nh, Image.INTERPOLATE_LANCZOS)
				w = nw
				h = nh
				did_change = true
			var should_swap := do_swap and (swap_only_files.is_empty() or swap_only_files.has(fname.to_lower()))
			if should_swap:
				if img.get_format() != Image.FORMAT_RGBA8:
					img.convert(Image.FORMAT_RGBA8)
				var buf := img.get_data()
				for p in range(0, buf.size(), 4):
					var tmp := buf[p]
					buf[p] = buf[p + 2]
					buf[p + 2] = tmp
				img = Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, buf)
				did_change = true
			if did_change:
				var err := img.save_png(full)
				if err != OK:
					push_error("Failed to save PNG: " + full)
					quit(1)
					return
				print("UPDATED %s %dx%d (swap_rb=%s)" % [fname, w, h, str(should_swap)])
				resized += 1
			else:
				skipped += 1
		fname = da.get_next()
	da.list_dir_end()
	if do_swap and FileAccess.file_exists(marker_path):
		DirAccess.remove_absolute(marker_path)
	print("RESIZE_DONE resized=%d skipped=%d max_size=%d swap_rb=%s" % [resized, skipped, max_size, str(do_swap)])
	quit(0)
