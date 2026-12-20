extends SceneTree

# Headless, native-only capture. The web player only reads the geometry and
# frame buffers; it does not need to load the desktop solver extension.
const Live = preload("live_solver.gd")
const Paragon = preload("../../runtime/paragon_ten.gd")
const Ten = preload("../../runtime/ten.gd")
const CATALOG := "res://local/paragon_characters/catalog.json"
const CLIPS := ["oda_female_run", "oda_kick", "oda_female_jump"]

var output: String

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		push_error("Expected output directory and ODA motion path, optionally one character ID")
		quit(1)
		return
	output = args[0]
	if DirAccess.make_dir_recursive_absolute(output) != OK:
		push_error("Cannot create " + output)
		quit(1)
		return
	var catalog: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
	if not catalog is Dictionary or not catalog.get("characters") is Array:
		push_error("Missing or invalid Paragon catalog")
		quit(1)
		return
	var models: Array = catalog.characters.duplicate()
	for id in ["ten_02", "ten_03"]:
		models.append({"id": id, "label": id.to_upper()})
	var completed := 0
	for entry in models:
		if args.size() > 2 and args[2] != entry.id:
			continue
		if not _capture(entry, args[1]):
			push_error("Replay capture failed for " + entry.id)
			quit(1)
			return
		completed += 1
	if completed == 0:
		push_error("No matching characters")
		quit(1)
		return
	print("PASS native replay: ", completed, " characters, ", Ten.CLIPS.back(), " frames each")
	quit()

func _save(name: String, data: Dictionary) -> bool:
	var path := output.path_join(name + ".bin")
	var raw := var_to_bytes(data)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file or raw.is_empty() or not file.store_buffer(raw):
		push_error("Cannot write " + path)
		return false
	file.close()
	print(name, " ", raw.size(), " bytes")
	return true

func _capture(entry: Dictionary, motion_path: String) -> bool:
	var model: RefCounted
	var header := {"label": entry.label, "sections": [], "wire": PackedInt32Array()}
	if entry.has("manifest"):
		model = Paragon.new()
		if not model.load_character(entry.manifest, motion_path):
			push_error(model.last_error)
			return false
		_paragon_header(header, model, entry.materials)
	else:
		model = Ten.new()
		if not model.load_character("res://local/" + entry.id + ".json", true, true, true):
			return false
		_ten_header(header, model)
	if header.wire.is_empty() or not _save(entry.id, header):
		return false
	var sizes: Array[int] = []
	for section in header.sections:
		if section.dynamic:
			sizes.append(section.vertices.size())
	for clip in CLIPS.size():
		var frames := []
		var start: int = Ten.CLIPS[clip]
		for f in range(start, Ten.CLIPS[clip+1]):
			var frame: Dictionary
			if model is Paragon:
				frame = Live.paragon_frame(model, CLIPS[clip], f - start, f == start)
			else:
				frame = Live.ten_frame(model, f, f == start)
			if frame.is_empty() or frame.skin.size() != header.bone_count or frame.cloth.size() != sizes.size():
				return false
			if frame.sim.is_empty() or (f != start and frame.us <= 0.0):
				return false
			for i in sizes.size():
				if frame.cloth[i].size() != sizes[i]:
					return false
			frames.append(frame)
		if not _save("%s-%d" % [entry.id, clip], {"frames": frames}):
			return false
	return true

func _paragon_header(header: Dictionary, model: Paragon, materials_path: String) -> void:
	header.bone_count = model.bone_names.size()
	header.wire = model.sim_indices
	var materials := {}
	if FileAccess.file_exists(materials_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(materials_path))
		if parsed is Dictionary:
			materials = parsed.get("materials", {})
	var sections := model.sections.duplicate()
	if not model.has_cloth_render:
		sections.append(model.cloak_section)
	for s in sections:
		if not s.visibleByDefault and not s.isCloak and not "eyelash" in s.name.to_lower():
			continue
		var mat: Dictionary = materials.get(s.name, {})
		var kind: String = mat.get("shader", "")
		if kind not in ["hair", "eyelash", "skin"]:
			kind = "cloth" if s.isCloak else "body"
		header.sections.append({
			"name": s.name, "dynamic": s.isCloak, "kind": kind,
			"vertices": s.vertices, "normals": s.normals, "uvs": s.uvs, "indices": s.indices,
			"bones": s.bones, "weights": s.weights,
			"texture": _texture(materials_path.get_base_dir(), mat, kind),
		})

func _ten_header(header: Dictionary, model: Ten) -> void:
	header.bone_count = model.bones.size()
	var offset := 0
	for part in model.parts:
		var kind: String = part.kind
		if kind == "skirt":
			kind = "cloth"
		elif part.name.begins_with("F_Face") or part.name.begins_with("F_B"):
			kind = "skin"
		header.sections.append({
			"name": part.name, "kind": kind, "dynamic": part.kind != "body",
			"vertices": part.vertices, "normals": Paragon.compute_normals(part.vertices, part.indices),
			"uvs": PackedVector2Array(), "indices": part.indices, "bones": part.joints,
			"weights": part.weights, "texture": PackedByteArray(),
		})
		if part.has("cloth"):
			for index in part.cloth.triangles:
				header.wire.append(index + offset)
			offset += part.proxy.vertices.size()

func _image(folder: String, file: String) -> Image:
	if file.is_empty() or not FileAccess.file_exists(folder.path_join(file)):
		return null
	var img := Image.new()
	if img.load_png_from_buffer(FileAccess.get_file_as_bytes(folder.path_join(file))) != OK:
		return null
	var scale := 512.0 / maxi(img.get_width(), img.get_height())
	if scale < 1.0:
		img.resize(maxi(1, roundi(img.get_width()*scale)), maxi(1, roundi(img.get_height()*scale)), Image.INTERPOLATE_LANCZOS)
	return img

func _color(rgb: Array) -> Color:
	return Color(rgb[0], rgb[1], rgb[2]).linear_to_srgb()

func _texture(folder: String, mat: Dictionary, kind: String) -> PackedByteArray:
	var maps: Dictionary = mat.get("textures", {})
	var params: Dictionary = mat.get("params", {})
	var name: String = maps.get("tex_albedo", maps.get("tex_rgb", maps.get("tex_eye_albedo", "")))
	if kind == "hair":
		name = maps.get("tex_alpha", "")
	var img := _image(folder, name)
	if not img:
		return PackedByteArray()
	# Bake the two card masks into RGBA so opacity can be switched at runtime.
	if kind == "hair" or kind == "eyelash":
		img.convert(Image.FORMAT_RGBA8)
		var roots := _image(folder, maps.get("tex_roots", ""))
		if roots and roots.get_size() != img.get_size():
			roots.resize(img.get_width(), img.get_height())
		var mid := _color(params.get("mid_color", params.get("lash_color", [0.04, 0.02, 0.01])))
		var root := _color(params.get("root_color", [0.01, 0.01, 0.01]))
		var tip := _color(params.get("tip_color", [0.1, 0.04, 0.01]))
		var flip: bool = params.get("invert_roots", false)
		var power: float = params.get("tip_curve_power", 1.0)
		var rgb_only: bool = params.get("alpha_from_rgb", false)
		for y in img.get_height():
			for x in img.get_width():
				var mask := img.get_pixel(x, y)
				var c := mid
				if kind == "hair":
					var t := roots.get_pixel(x, y).r if roots else float(y)/img.get_height()
					t = pow(1.0 - t if flip else t, power)
					c = root.lerp(mid, 2*t) if t < 0.5 else mid.lerp(tip, 2*t - 1)
					c.a = mask.r
				else:
					var lum := mask.get_luminance()
					c.a = lum if rgb_only else maxf(lum, mask.a)
				img.set_pixel(x, y, c)
	else:
		img.convert(Image.FORMAT_RGB8)
	return img.save_webp_to_buffer(true, 0.85)
