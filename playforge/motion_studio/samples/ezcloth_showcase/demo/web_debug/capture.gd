extends SceneTree

# Headless, native-only capture. The web player only reads the geometry and
# frame buffers; it does not need to load the desktop solver extension.
const Live = preload("live_solver.gd")
const Paragon = preload("../../runtime/paragon_ten.gd")
const Ten = preload("../../runtime/ten.gd")
const CATALOG := "res://local/paragon_characters/catalog.json"

var output: String

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Expected output directory, optionally one character ID")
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
		if args.size() > 1 and args[1] != entry.id:
			continue
		if not _capture(entry):
			push_error("Replay capture failed for " + entry.id)
			quit(1)
			return
		completed += 1
	if completed == 0:
		push_error("No matching characters")
		quit(1)
		return
	print("PASS native replay: ", completed, " characters")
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

func _capture(entry: Dictionary) -> bool:
	var model: RefCounted
	var header := {"label": entry.label, "sections": [], "wire": PackedInt32Array()}
	if entry.has("manifest"):
		model = Paragon.new()
		var motion_path := ""
		var source := "res://local/paragon_motions/" + str(entry.id).get_slice("_", 0) + ".motion.json"
		if not FileAccess.file_exists(source):
			motion_path = OS.get_environment("EZCLOTH_ODA_MOTION")
		if not model.load_character(entry.manifest, motion_path):
			push_error(model.last_error)
			return false
		_paragon_header(header, model, entry.materials)
	else:
		model = Ten.new()
		if not model.load_character("res://local/" + entry.id + ".json", true, true, true):
			return false
		_ten_header(header, model)
	header.lengths = Live.lengths(model)
	header.labels = ["달리기", "킥", "점프"]
	if model is Paragon:
		header.native_motion = model.motion is Paragon.HeroMotion
		if header.native_motion:
			header.labels = model.motion.names.map(func(key): return model.motion.clips[key].label)
		else:
			header.labels = ["ODA 달리기", "ODA 킥", "ODA 점프"]
	if header.wire.is_empty() or not _save(entry.id, header):
		return false
	var sizes: Array[int] = []
	for section in header.sections:
		if section.dynamic:
			sizes.append(section.vertices.size())
	for clip in Ten.CLIPS.size()-1:
		var frames := []
		var start: int = Ten.CLIPS[clip]
		for f in range(start, start + int(header.lengths[clip])):
			var frame: Dictionary
			if model is Paragon:
				frame = Live.paragon_frame(model, Live.motion_keys(model)[clip], f - start, f == start)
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
		if not s.visibleByDefault and not s.isCloak and not _extra_section(s.name, model.motion is Paragon.HeroMotion):
			continue
		var mat: Dictionary = materials.get(s.name, {})
		var kind: String = mat.get("shader", "")
		if kind not in ["hair", "eyelash", "skin"]:
			kind = "cloth" if s.isCloak else "body"
		header.sections.append({
			"name": s.name, "dynamic": s.isCloak, "kind": kind,
			"vertices": s.vertices, "normals": s.normals, "uvs": s.uvs, "indices": s.indices,
			"bones": s.bones, "weights": s.weights,
			"tangents": s.get("tangents", PackedFloat32Array()),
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

func _extra_section(section: String, native_motion: bool) -> bool:
	var name := section.to_lower()
	return "eyelash" in name or (native_motion and ("bow" in name or "arrow" in name or "string" in name))
