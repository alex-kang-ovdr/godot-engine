extends SceneTree
## Dump skinned render surfaces and repeatable EzCloth stress poses.
## godot --headless --path . --script res://tools/capture_render_poses.gd -- <profiles.json> <outdir> <slug> [stride]

const SOLVER := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
const DT := 1.0 / 60.0
const DEFAULT_STRIDE := 10

var frame_labels: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")


func _fail(message: String) -> void:
	push_error(message)
	quit(1)


func _skin_bone_index(skin: Skin, bind_slot: int, skeleton: Skeleton3D) -> int:
	if skin == null or bind_slot < 0 or bind_slot >= skin.get_bind_count():
		return -1
	var bi := skin.get_bind_bone(bind_slot)
	if bi < 0:
		bi = skeleton.find_bone(skin.get_bind_name(bind_slot))
	return bi if bi >= 0 and bi < skeleton.get_bone_count() else -1


func _write_matrix(file: FileAccess, xf: Transform3D) -> void:
	# Row-major 3x4 affine matrix, with translation as the fourth value per row.
	for row in 3:
		file.store_float(xf.basis[0][row])
		file.store_float(xf.basis[1][row])
		file.store_float(xf.basis[2][row])
		file.store_float(xf.origin[row])


func _write_pose(file: FileAccess, skeleton: Skeleton3D) -> void:
	for bi in skeleton.get_bone_count():
		var rest := skeleton.get_bone_global_rest(bi)
		var pose := skeleton.get_bone_global_pose(bi)
		_write_matrix(file, pose * rest.affine_inverse())


func _capture_surfaces(model: Node3D, skeleton: Skeleton3D, file: FileAccess) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var world_to_skeleton := skeleton.global_transform.affine_inverse()
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or mi.name.begins_with("SimMesh_"):
			continue
		for surface_index in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(surface_index) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var arrays := mi.mesh.surface_get_arrays(surface_index)
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] if arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array else PackedVector3Array()
			if vertices.is_empty():
				continue
			var source_bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES] if arrays[Mesh.ARRAY_BONES] is PackedInt32Array else PackedInt32Array()
			var source_weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS] if arrays[Mesh.ARRAY_WEIGHTS] is PackedFloat32Array else PackedFloat32Array()
			var slots_per_vertex := int(source_bones.size() / vertices.size()) if source_bones.size() % vertices.size() == 0 else 0
			var out_bones := PackedInt32Array()
			var out_weights := PackedFloat32Array()
			out_bones.resize(vertices.size() * 4)
			out_weights.resize(vertices.size() * 4)
			for vi in vertices.size():
				var influences: Array[Vector2] = []
				for slot in slots_per_vertex:
					var source_index := vi * slots_per_vertex + slot
					var weight := float(source_weights[source_index]) if source_index < source_weights.size() else 0.0
					if weight <= 0.000001:
						continue
					var bone_index := _skin_bone_index(mi.skin, int(source_bones[source_index]), skeleton)
					if bone_index >= 0:
						influences.append(Vector2(bone_index, weight))
				influences.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y > b.y)
				if influences.size() > 4:
					influences.resize(4)
				var total := 0.0
				for inf in influences:
					total += inf.y
				for lane in mini(4, influences.size()):
					out_bones[vi * 4 + lane] = int(influences[lane].x)
					out_weights[vi * 4 + lane] = influences[lane].y / total if total > 0.0 else 0.0

			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
			if indices.is_empty():
				indices.resize(vertices.size())
				for i in vertices.size():
					indices[i] = i
			if indices.size() % 3 != 0:
				push_error("Non-triangle index list %s surface %d" % [mi.name, surface_index])
				continue
			var material_name := ""
			var material := mi.get_active_material(surface_index)
			if material != null:
				material_name = material.resource_name
				if material_name.is_empty() and mi.mesh.surface_get_material(surface_index) != null:
					material_name = mi.mesh.surface_get_material(surface_index).resource_name
			var vertex_offset := file.get_position()
			for p in vertices:
				# Store skeleton-local metres. This accounts for model and mesh-root
				# transforms such as NormRoot while matching the skin rest space.
				var q := world_to_skeleton * mi.global_transform * p
				file.store_float(q.x)
				file.store_float(q.y)
				file.store_float(q.z)
			var bone_offset := file.get_position()
			for value in out_bones:
				file.store_32(value)
			var weight_offset := file.get_position()
			for value in out_weights:
				file.store_float(value)
			var index_offset := file.get_position()
			for value in indices:
				file.store_32(value)
			result.append({
				"name": str(mi.name), "surface": surface_index, "material": material_name,
				"nv": vertices.size(), "nt": int(indices.size() / 3),
				"vertex_offset": vertex_offset, "joints_offset": bone_offset,
				"weights_offset": weight_offset, "triangles_offset": index_offset,
				"skin_influences": slots_per_vertex,
			})
	return result


func _advance(sim: Node, skeleton: Skeleton3D, bin: FileAccess, stride: int, label: String, frame_count: int) -> void:
	for frame in frame_count:
		sim.step(DT)
		if frame % stride != 0 and frame != frame_count - 1:
			continue
		frame_labels.append("%s_%03d" % [label, frame + 1])
		_write_pose(bin, skeleton)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 3:
		_fail("Expected <profiles.json> <outdir> <slug> [stride]")
		return
	var profiles: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var slug := args[2]
	if not (profiles is Dictionary) or not profiles.has(slug) or not profiles[slug].has("MMD Fit"):
		_fail("MMD Fit profile missing for " + slug)
		return
	var stride := clampi(int(args[3]) if args.size() > 3 else DEFAULT_STRIDE, 1, 60)
	var out_dir := args[1]
	DirAccess.make_dir_recursive_absolute(out_dir)
	var base := OS.get_environment("MMD_ASSETS_ROOT")
	if base.is_empty():
		base = "D:/Github/output/godot-material-mmd"
	var asset := base.path_join("assets/%s/%s_ezcloth" % [slug, slug])
	var spec: Variant = JSON.parse_string(FileAccess.get_file_as_string(asset + ".json"))
	if not (spec is Dictionary):
		_fail("Invalid cloth metadata " + asset + ".json")
		return
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(asset + ".glb", state) != OK:
		_fail("Could not load " + asset + ".glb")
		return
	var model := doc.generate_scene(state) as Node3D
	root.add_child(model)
	var skeletons := model.find_children("*", "Skeleton3D", true, false)
	if skeletons.is_empty():
		_fail("No skeleton for " + slug)
		return
	var skeleton := skeletons[0] as Skeleton3D
	var sim := SOLVER.new()
	root.add_child(sim)
	if not sim.setup(model, spec):
		_fail("EzCloth setup failed for " + slug)
		return
	var config: Dictionary = profiles[slug]["MMD Fit"].duplicate(true)
	config["motionMode"] = "static"
	config["wind"] = {"strength": 0.0, "gust": 0.0, "azimuth_deg": 0.0, "elevation_deg": 0.0}
	sim.apply_config(config)
	sim.reset_sim()
	var bin := FileAccess.open(out_dir.path_join(slug + ".bin"), FileAccess.WRITE)
	if bin == null:
		_fail("Cannot open binary output for " + slug)
		return
	var surfaces := _capture_surfaces(model, skeleton, bin)
	var parents: Array[int] = []
	var bones: Array[String] = []
	for bi in skeleton.get_bone_count():
		parents.append(skeleton.get_bone_parent(bi))
		bones.append(skeleton.get_bone_name(bi))
	frame_labels.append("rest")
	_write_pose(bin, skeleton)
	_advance(sim, skeleton, bin, stride, "no_wind", 60)
	for wind in [{"label": "front", "azimuth_deg": 0.0}, {"label": "left", "azimuth_deg": 90.0}, {"label": "back", "azimuth_deg": 180.0}, {"label": "right", "azimuth_deg": -90.0}]:
		sim.apply_config({"motionMode": "static", "wind": {"strength": 3.0, "gust": 0.0, "azimuth_deg": wind.azimuth_deg, "elevation_deg": 0.0}})
		_advance(sim, skeleton, bin, stride, "wind_" + str(wind.label), 60)
	sim.apply_config({"wind": {"strength": 0.0, "gust": 0.0}})
	_advance(sim, skeleton, bin, stride, "wind_release", 60)
	sim.apply_config({"motionMode": "turn_sway", "wind": {"strength": 0.0, "gust": 0.0}})
	_advance(sim, skeleton, bin, stride, "turn_sway", 60)
	sim.apply_config({"motionMode": "jump_bounce", "wind": {"strength": 0.0, "gust": 0.0}})
	_advance(sim, skeleton, bin, stride, "jump_bounce", 60)
	sim.apply_config({"motionMode": "static", "wind": {"strength": 0.0, "gust": 0.0}})
	_advance(sim, skeleton, bin, stride, "recovery", 60)
	var binary_bytes := bin.get_position()
	bin.flush()
	bin.close()
	var metadata := {"slug": slug, "stride": stride, "bones": bones, "parents": parents,
		"surfaces": surfaces, "frames": frame_labels, "binary": slug + ".bin",
		"layout": "surface arrays (model-to-skeleton rest xyz f32, joints i32x4, weights f32x4, triangles i32), then per frame bone pose deltas (row-major 3x4 f32)",
		"frame_bones": skeleton.get_bone_count(), "frame_matrix_floats": 12,
		"coordinate_space": "skeleton local, metres", "binary_bytes": binary_bytes}
	var json_file := FileAccess.open(out_dir.path_join(slug + ".json"), FileAccess.WRITE)
	json_file.store_string(JSON.stringify(metadata, "\t"))
	json_file.close()
	print("POSE_CAPTURE_OK %s surfaces=%d bones=%d frames=%d stride=%d bytes=%d" % [slug, surfaces.size(), bones.size(), frame_labels.size(), stride, binary_bytes])
	sim.free()
	model.free()
	quit(0)
