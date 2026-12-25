extends SceneTree

# Headless, native-only capture. The web player only reads the geometry and
# frame buffers; it does not need to load the desktop solver extension.
const Live = preload("live_solver.gd")
const Paragon = preload("res://scripts/paragon_ten.gd")
const Ten = preload("res://scripts/ten.gd")
const CATALOG := "res://local/paragon_characters/catalog.json"

var output: String

func _initialize() -> void:
	var raw_args := OS.get_cmdline_user_args()
	var header_only := "--header-only" in raw_args
	var args := PackedStringArray()
	for tok in raw_args:
		if tok != "--header-only":
			args.append(tok)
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
	for id in ["ten_01", "ten_02", "ten_03", "ten_05", "ten_06", "ten_07", "ten_09", "ten_10", "ten_12", "ten_13", "ten_14", "ten_16", "toon_hayakawa", "toon_ellen", "toon_firefly"]:
		models.append({"id": id, "label": id.to_upper()})
	var completed := 0
	for entry in models:
		if args.size() > 1 and args[1] != entry.id:
			continue
		if not _capture(entry, header_only):
			push_error("Replay capture failed for " + entry.id)
			quit(1)
			return
		completed += 1
	if completed == 0:
		push_error("No matching characters")
		quit(1)
		return
	print("PASS native replay: ", completed, " characters", " (header-only)" if header_only else "")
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

func _capture(entry: Dictionary, header_only := false) -> bool:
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
		var use_proxy := FileAccess.file_exists("res://local/" + str(entry.id) + ".proxy.json")
		if not model.load_character("res://local/" + str(entry.id) + ".json", true, true, use_proxy):
			return false
		_ten_header(header, model, str(entry.id))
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
	if header_only:
		return true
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
	# Do NOT emit fake untextured PROCEDURAL_SKIRT slab when has_cloth_render is false (sparrow_default).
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

func _ten_header(header: Dictionary, model: Ten, id: String) -> void:
	header.bone_count = model.bones.size()
	var render_parts := {}
	var render_path := "res://local/" + id + ".render.json"
	if FileAccess.file_exists(render_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(render_path))
		if parsed is Dictionary and parsed.get("parts") is Dictionary:
			render_parts = parsed.parts
	var offset := 0
	for part in model.parts:
		var kind: String = part.kind
		if part.name.begins_with("F_Hair"):
			kind = "hair"
		elif kind == "skirt":
			kind = "cloth"
		elif part.name.begins_with("F_Face") or part.name.begins_with("F_B"):
			kind = "skin"
		var verts: PackedVector3Array = part.vertices
		var idxs: PackedInt32Array = part.indices
		var bones: PackedInt32Array = part.joints
		var weights: PackedFloat32Array = part.weights
		var uvs := PackedVector2Array()
		var texture := PackedByteArray()
		var shadow_texture := PackedByteArray()
		var render_map := PackedInt32Array()
		var skin_bones := PackedInt32Array()
		var skin_weights := PackedFloat32Array()
		var is_toon := false
		var render_kind := ""
		var double_sided := true
		var alpha_mode := "opaque"
		if render_parts.has(part.name):
			var rm: Dictionary = render_parts[part.name]
			verts = Ten.vectors(rm.vertices)
			idxs = PackedInt32Array(rm.indices)
			bones = PackedInt32Array(rm.joints)
			weights = PackedFloat32Array(rm.weights)
			var raw_uv: Array = rm.uvs
			for k in range(0, raw_uv.size(), 2):
				uvs.append(Vector2(raw_uv[k], raw_uv[k + 1]))
			texture = Marshalls.base64_to_raw(str(rm.texture_b64))
			if rm.has("shadow_texture_b64") and str(rm.shadow_texture_b64) != "":
				shadow_texture = Marshalls.base64_to_raw(str(rm.shadow_texture_b64))
			if rm.has("render_map"):
				render_map = PackedInt32Array(rm.render_map)
			if rm.has("bone_joints") and rm.has("bone_weights"):
				skin_bones = PackedInt32Array(rm.bone_joints)
				skin_weights = PackedFloat32Array(rm.bone_weights)
			is_toon = bool(rm.get("toon", false))
			render_kind = str(rm.get("render_kind", ""))
			double_sided = bool(rm.get("double_sided", true))
			alpha_mode = str(rm.get("alpha_mode", "opaque"))
		header.sections.append({
			"name": part.name, "kind": kind, "dynamic": part.kind != "body",
			"vertices": verts, "normals": Paragon.compute_normals(verts, idxs),
			"uvs": uvs, "indices": idxs, "bones": bones,
			"weights": weights, "texture": texture,
			"skin_bones": skin_bones, "skin_weights": skin_weights,
			"shadow_texture": shadow_texture,
			"toon": is_toon, "render_kind": render_kind,
			"double_sided": double_sided, "alpha_mode": alpha_mode,
			"render_map": render_map, "outward_normals": true,
		})
		if part.has("ribbons"):
			for ribbon in part.ribbons:
				var r_idxs := Ten.Cloth.grid_indices(Ten.Ribbon.WIDTH, ribbon.centers.size())
				for index in r_idxs:
					header.wire.append(index + offset)
				offset += ribbon.rest.size()
		elif part.has("cloth"):
			for index in part.cloth.triangles:
				header.wire.append(index + offset)
			offset += part.proxy.vertices.size() if part.has("proxy") else part.vertices.size()

func _extra_section(section: String, native_motion: bool) -> bool:
	var name := section.to_lower()
	return "eyelash" in name or (native_motion and ("bow" in name or "arrow" in name or "string" in name))
