## Inspect full render-mesh skinning for cloth bones in the EZCloth GLBs.
## Run with Godot --headless --path <project> --script res://tools/check_ezcloth_skin.gd
extends SceneTree

const SLUGS := ["firefly", "hayakawa", "kiana", "kiana_hof", "furina", "bronya", "ellen_campus", "himeko", "mei", "theresa", "camellya", "nanally", "chitose", "avywenna", "tololo"]
const WEIGHT_EPSILON := 0.0001
const WEIGHT_SUM_TOLERANCE := 0.02

func _initialize() -> void:
	call_deferred("_run")

func _percentile(values: Array, fraction: float) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	var idx := clampi(roundi(float(sorted.size() - 1) * fraction), 0, sorted.size() - 1)
	return sorted[idx]

func _skin_bone_index(skin: Skin, bind_slot: int, skeleton: Skeleton3D) -> int:
	if skin == null or bind_slot < 0 or bind_slot >= skin.get_bind_count():
		return -1
	var bi := skin.get_bind_bone(bind_slot)
	if bi < 0:
		bi = skeleton.find_bone(skin.get_bind_name(bind_slot))
	return bi if bi >= 0 and bi < skeleton.get_bone_count() else -1

func _point_from_metadata(point: Variant) -> Vector3:
	if point is Array and point.size() >= 3:
		return Vector3(float(point[0]), float(point[1]), float(point[2]))
	var values := str(point).strip_edges().split(" ", false)
	if values.size() >= 3:
		return Vector3(float(values[0]), float(values[1]), float(values[2]))
	return Vector3.ZERO

func _point_segment_distance(point: Vector3, start: Vector3, finish: Vector3) -> float:
	var delta := finish - start
	var length_sq := delta.length_squared()
	var t := clampf((point - start).dot(delta) / length_sq, 0.0, 1.0) if length_sq > 1e-10 else 0.0
	return point.distance_to(start + delta * t)

func _run() -> void:
	var base := OS.get_environment("MMD_ASSETS_ROOT")
	if base.is_empty():
		base = "D:/Github/output/godot-material-mmd"
	var total_cloth_vertices := 0
	var total_unmapped_influences := 0
	var total_weight_sum_bad := 0
	var total_empty_bones := 0
	var distant_ribbon_weights := 0
	var total_rest_bind_bad := 0
	var total_unmapped_segment_influences := 0
	for slug in SLUGS:
		var path := base.path_join("assets/%s/%s_ezcloth" % [slug, slug])
		var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path + ".json"))
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(path + ".glb", state) != OK:
			push_error("Could not load " + path + ".glb")
			quit(1)
			return
		var model := doc.generate_scene(state) as Node3D
		root.add_child(model)
		var skeletons := model.find_children("*", "Skeleton3D", true, false)
		if skeletons.is_empty():
			push_error("No Skeleton3D in " + slug)
			quit(1)
			return
		var skeleton := skeletons[0] as Skeleton3D
		var per_part := {}
		var bone_to_part := {}
		var model_to_skeleton := skeleton.global_transform.affine_inverse() * model.global_transform
		var part_specs: Dictionary = spec.get("parts", {})
		var prefixes := {}
		for key in part_specs:
			prefixes[key] = part_specs[key].bonePrefix
		for part_id: String in prefixes:
			per_part[part_id] = {"bones": {}, "bone_segments": {}, "vertex_keys": {}, "distances": [], "weights": [], "rest_errors": [], "bind_origin_errors": [], "bind_basis_errors_deg": [], "influences": 0, "weighted_vertices": 0, "weight_gt_15cm": 0, "weight_gt_30cm": 0, "strong_gt_15cm": 0, "strong_gt_30cm": 0, "unmapped_segment_influences": 0}
			for bi in skeleton.get_bone_count():
				var bone_name := skeleton.get_bone_name(bi)
				if bone_name.begins_with(str(prefixes[part_id])):
					per_part[part_id].bones[bi] = {"name": bone_name, "weight": 0.0, "vertices": 0}
					bone_to_part[bi] = part_id
			var part_spec: Dictionary = part_specs.get(part_id, {})
			var centerlines: Array = part_spec.get("centerlines", [])
			var bone_prefix := str(part_spec.get("bonePrefix", prefixes[part_id]))
			for chain_index in centerlines.size():
				var centerline: Array = centerlines[chain_index]
				for row in maxi(0, centerline.size() - 1):
					var bone_idx := skeleton.find_bone("%s%02d_%02d" % [bone_prefix, chain_index, row])
					if bone_idx < 0:
						continue
					var segment_start := model.global_transform * _point_from_metadata(centerline[row])
					var segment_end := model.global_transform * _point_from_metadata(centerline[row + 1])
					per_part[part_id].bone_segments[bone_idx] = [segment_start, segment_end]
		var influenced_vertex_total := 0
		var bad_weight_vertices := 0
		var unmapped_influences := 0
		var rest_bind_errors: Array[float] = []
		var rest_bind_worst := 0.0
		var rest_bind_worst_mesh := ""
		var rest_bind_worst_cloth := 0.0
		var rest_bind_worst_cloth_mesh := ""
		var render_meshes := 0
		var skin_surfaces := 0
		for node in model.find_children("*", "MeshInstance3D", true, false):
			var mesh_instance := node as MeshInstance3D
			if mesh_instance.mesh == null or mesh_instance.name.begins_with("SimMesh_"):
				continue
			render_meshes += 1
			for surface in mesh_instance.mesh.get_surface_count():
				var arrays := mesh_instance.mesh.surface_get_arrays(surface)
				if arrays.size() <= Mesh.ARRAY_WEIGHTS or not (arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array):
					continue
				var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES] if arrays[Mesh.ARRAY_BONES] is PackedInt32Array else PackedInt32Array()
				var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS] if arrays[Mesh.ARRAY_WEIGHTS] is PackedFloat32Array else PackedFloat32Array()
				if vertices.is_empty() or bones.is_empty() or bones.size() != weights.size() or bones.size() % vertices.size() != 0:
					continue
				skin_surfaces += 1
				var influences_per_vertex := int(bones.size() / vertices.size())
				for vi in vertices.size():
					var weight_sum := 0.0
					var cloth_weight := 0.0
					var weighted_rest := Vector3.ZERO
					var raw_pos := vertices[vi]
					var render_pos_world := model.global_transform * raw_pos
					var rest_target := model_to_skeleton * raw_pos
					var influence_details: Array[String] = []
					for influence in influences_per_vertex:
						var slot := vi * influences_per_vertex + influence
						var weight := float(weights[slot])
						if weight <= WEIGHT_EPSILON:
							continue
						weight_sum += weight
						var bi := _skin_bone_index(mesh_instance.skin, int(bones[slot]), skeleton)
						if bi < 0:
							unmapped_influences += 1
							continue
						var bone_rest := skeleton.get_bone_global_rest(bi)
						var bind_pose := mesh_instance.skin.get_bind_pose(int(bones[slot])) if mesh_instance.skin != null and int(bones[slot]) < mesh_instance.skin.get_bind_count() else Transform3D.IDENTITY
						weighted_rest += (bone_rest * bind_pose * raw_pos) * weight
						if bone_to_part.has(bi):
							influence_details.append("%s:%.4f@%s" % [skeleton.get_bone_name(bi), weight, (bone_rest * bind_pose * raw_pos)])
							var part_id: String = bone_to_part[bi]
							var part: Dictionary = per_part[part_id]
							var bone_stats: Dictionary = part.bones[bi]
							var bone_distance := (render_pos_world - skeleton.global_transform * bone_rest.origin).length()
							if part.bone_segments.has(bi):
								var segment: Array = part.bone_segments[bi]
								bone_distance = _point_segment_distance(render_pos_world, segment[0], segment[1])
							else:
								part.unmapped_segment_influences += 1
							var bind_xform := bone_rest * bind_pose
							part.bind_origin_errors.append(bind_xform.origin.distance_to(model_to_skeleton.origin))
							part.bind_basis_errors_deg.append(rad_to_deg(bind_xform.basis.get_rotation_quaternion().angle_to(model_to_skeleton.basis.get_rotation_quaternion())))
							part.distances.append(bone_distance)
							part.weights.append(weight)
							part.influences += 1
							bone_stats.weight += weight
							bone_stats.vertices += 1
							cloth_weight += weight
					if weight_sum > 0.0 and absf(weight_sum - 1.0) > WEIGHT_SUM_TOLERANCE:
						bad_weight_vertices += 1
					if cloth_weight > WEIGHT_EPSILON:
						influenced_vertex_total += 1
						var key := "%s:%d:%d" % [str(mesh_instance.get_instance_id()), surface, vi]
						for part_id: String in prefixes:
							var part: Dictionary = per_part[part_id]
							var part_weight := 0.0
							for influence in influences_per_vertex:
								var slot := vi * influences_per_vertex + influence
								var bi := _skin_bone_index(mesh_instance.skin, int(bones[slot]), skeleton)
								if bone_to_part.get(bi, "") == part_id:
									part_weight += float(weights[slot])
							if part_weight > WEIGHT_EPSILON:
								part.vertex_keys[key] = true
					var rest_error := (weighted_rest - rest_target).length()
					rest_bind_errors.append(rest_error)
					if rest_error > rest_bind_worst:
						rest_bind_worst = rest_error
						rest_bind_worst_mesh = "%s surface=%d vertex=%d target=%s weighted_world=%s influences=%s" % [mesh_instance.name, surface, vi, render_pos_world, skeleton.global_transform * weighted_rest, influence_details]
					if rest_error > 0.001:
						total_rest_bind_bad += 1
					if cloth_weight > WEIGHT_EPSILON and rest_error > rest_bind_worst_cloth:
						rest_bind_worst_cloth = rest_error
						rest_bind_worst_cloth_mesh = "%s surface=%d vertex=%d target=%s weighted_world=%s influences=%s" % [mesh_instance.name, surface, vi, render_pos_world, skeleton.global_transform * weighted_rest, influence_details]
					for part_id: String in prefixes:
						var part: Dictionary = per_part[part_id]
						var part_weight := 0.0
						for influence in influences_per_vertex:
							var slot := vi * influences_per_vertex + influence
							var bi := _skin_bone_index(mesh_instance.skin, int(bones[slot]), skeleton)
							if bone_to_part.get(bi, "") == part_id:
								part_weight += float(weights[slot])
						if part_weight > WEIGHT_EPSILON:
							part.rest_errors.append(rest_error)
		var slug_empty_bones := 0
		print("SKIN ", slug, " render_meshes=", render_meshes, " skinned_surfaces=", skin_surfaces, " cloth_vertices=", influenced_vertex_total, " bad_weight_sums=", bad_weight_vertices, " unmapped_influences=", unmapped_influences, " rest_bind_p95_m=", _percentile(rest_bind_errors, 0.95), " rest_bind_max_m=", _percentile(rest_bind_errors, 1.0), " worst=", rest_bind_worst_mesh)
		if rest_bind_worst_cloth > 0.001:
			print("  cloth_rest_bind_worst_m=", rest_bind_worst_cloth, " detail=", rest_bind_worst_cloth_mesh)
		for part_id: String in prefixes:
			var part: Dictionary = per_part[part_id]
			var bone_count := int(part.bones.size())
			var empty_bones: Array[String] = []
			for bi in part.bones:
				var bone_stats: Dictionary = part.bones[bi]
				if int(bone_stats.vertices) == 0:
					empty_bones.append(str(bone_stats.name))
			var distances: Array = part.distances
			for influence_index in distances.size():
				var distance: float = distances[influence_index]
				var influence_weight: float = part.weights[influence_index]
				if distance > 0.15:
					part.weight_gt_15cm += 1
					if influence_weight >= 0.25:
						part.strong_gt_15cm += 1
				if distance > 0.30:
					part.weight_gt_30cm += 1
					if influence_weight >= 0.25:
						part.strong_gt_30cm += 1
			print("  ", part_id, " bones=", bone_count, " vertices=", part.vertex_keys.size(), " positive_influences=", part.influences, " zero_weight_bones=", empty_bones.size(), " unmapped_centerline_segments=", part.unmapped_segment_influences, " influence_segment_distance_p50/p95/max_m=", _percentile(distances, 0.50), "/", _percentile(distances, 0.95), "/", _percentile(distances, 1.0), " influences_gt15cm/gt30cm=", part.weight_gt_15cm, "/", part.weight_gt_30cm, " strong(weight>=.25)_gt15cm/gt30cm=", part.strong_gt_15cm, "/", part.strong_gt_30cm, " rest_bind_p95/max_m=", _percentile(part.rest_errors, 0.95), "/", _percentile(part.rest_errors, 1.0), " bind_xform_origin_p95/max_m=", _percentile(part.bind_origin_errors, 0.95), "/", _percentile(part.bind_origin_errors, 1.0), " bind_xform_basis_p95/max_deg=", _percentile(part.bind_basis_errors_deg, 0.95), "/", _percentile(part.bind_basis_errors_deg, 1.0))
			if not empty_bones.is_empty():
				print("    zero_weight_bone_names=", empty_bones)
			if slug == "furina" and part_id == "tail":
				distant_ribbon_weights += int(part.weight_gt_15cm)
			slug_empty_bones += empty_bones.size()
			total_cloth_vertices += part.vertex_keys.size()
			total_empty_bones += empty_bones.size()
			total_unmapped_segment_influences += int(part.unmapped_segment_influences)
		total_unmapped_influences += unmapped_influences
		total_weight_sum_bad += bad_weight_vertices
		print("  empty cloth bones: ", slug_empty_bones)
		model.free()
	print("SKIN_CHECK_SUMMARY cloth_vertices=", total_cloth_vertices, " unmapped_influences=", total_unmapped_influences, " bad_weight_sums=", total_weight_sum_bad, " zero_weight_bones=", total_empty_bones, " rest_bind_errors_gt_1mm=", total_rest_bind_bad, " unmapped_centerline_segments=", total_unmapped_segment_influences)
	if distant_ribbon_weights:
		push_error("Furina ribbon influences beyond 15 cm: %d" % distant_ribbon_weights)
		quit(1)
		return
	if total_unmapped_influences > 0 or total_weight_sum_bad > 0 or total_empty_bones > 0 or total_rest_bind_bad > 0 or total_unmapped_segment_influences > 0:
		push_error("Skin validation failed: inspect summary above")
		quit(1)
		return
	print("EZCLOTH_SKIN_CHECK_DONE ", SLUGS.size())
	quit(0)
