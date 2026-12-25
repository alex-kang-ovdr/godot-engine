## Run with Godot --headless --path <project> --script res://tools/check_ezcloth.gd
extends SceneTree

const Solver := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
const SLUGS := ["firefly", "hayakawa", "kiana", "kiana_hof", "furina", "bronya", "ellen_campus", "himeko", "mei", "theresa", "camellya", "nanally", "chitose", "avywenna", "tololo"]
const EXPECTED_COMPONENTS := {"hair": 11, "skirt": 1, "wing": 2}
const EXPECTED_TOTAL_BONES := 1926
const REST_POSITION_TOLERANCE := 0.0005

func _initialize() -> void:
	call_deferred("_run")

func _count_index_components(indices: PackedInt32Array, vertex_count: int) -> int:
	var parents: Array[int] = []
	parents.resize(vertex_count)
	for i in vertex_count:
		parents[i] = i
	var used := {}
	for t in range(0, indices.size() - 2, 3):
		var a := indices[t]
		var b := indices[t + 1]
		var c := indices[t + 2]
		if a < 0 or b < 0 or c < 0 or a >= vertex_count or b >= vertex_count or c >= vertex_count:
			continue
		used[a] = true
		used[b] = true
		used[c] = true
		_union_vertices(parents, a, b)
		_union_vertices(parents, b, c)
	var roots := {}
	for vertex in used:
		roots[_find_root(parents, int(vertex))] = true
	return roots.size()

func _find_root(parents: Array[int], vertex: int) -> int:
	var root := vertex
	while parents[root] != root:
		root = parents[root]
	var current := vertex
	while parents[current] != current:
		var next := parents[current]
		parents[current] = root
		current = next
	return root

func _union_vertices(parents: Array[int], a: int, b: int) -> void:
	var root_a := _find_root(parents, a)
	var root_b := _find_root(parents, b)
	if root_a != root_b:
		parents[root_b] = root_a

func _count_welded_mesh_components(mesh: Mesh) -> int:
	var welded_ids := {}
	var indices := PackedInt32Array()
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		if arrays.size() <= Mesh.ARRAY_VERTEX or not (arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array):
			continue
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var surface_indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
		if surface_indices.is_empty():
			surface_indices.resize(vertices.size())
			for i in vertices.size():
				surface_indices[i] = i
		var local_to_welded := PackedInt32Array()
		local_to_welded.resize(vertices.size())
		for i in vertices.size():
			var p := vertices[i]
			var key := Vector3i(roundi(p.x * 100000.0), roundi(p.y * 100000.0), roundi(p.z * 100000.0))
			if not welded_ids.has(key):
				welded_ids[key] = welded_ids.size()
			local_to_welded[i] = int(welded_ids[key])
		for index in surface_indices:
			if index >= 0 and index < local_to_welded.size():
				indices.append(local_to_welded[index])
	return _count_index_components(indices, welded_ids.size())

func _find_sim_mesh(model: Node3D, node_name: String) -> MeshInstance3D:
	for node in model.find_children("*", "MeshInstance3D", true, false):
		if node.name == node_name:
			return node as MeshInstance3D
	return null

func _validate_indices(indices: PackedInt32Array, vertex_count: int, expected_triangles: int) -> Dictionary:
	var result := {"ok": true, "triangles": int(indices.size() / 3), "vertex_count": vertex_count, "used_vertices": {}, "duplicate_triangles": 0}
	if indices.is_empty() or indices.size() % 3 != 0 or int(result.triangles) != expected_triangles:
		result.ok = false
	var unique_triangles := {}
	for t in range(0, indices.size() - 2, 3):
		var tri := [indices[t], indices[t + 1], indices[t + 2]]
		for index in tri:
			if index < 0 or index >= vertex_count:
				result.ok = false
			else:
				result.used_vertices[index] = true
		if tri[0] == tri[1] or tri[1] == tri[2] or tri[2] == tri[0]:
			result.ok = false
		var sorted_tri := tri.duplicate()
		sorted_tri.sort()
		var tri_key := "%d,%d,%d" % [sorted_tri[0], sorted_tri[1], sorted_tri[2]]
		if unique_triangles.has(tri_key):
			result.duplicate_triangles += 1
			result.ok = false
		unique_triangles[tri_key] = true
	return result

func _validate_mesh_indices(mesh: Mesh, expected_triangles: int) -> Dictionary:
	var combined_indices := PackedInt32Array()
	var vertex_offset := 0
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		if arrays.size() <= Mesh.ARRAY_VERTEX or not (arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array):
			continue
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var surface_indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] is PackedInt32Array else PackedInt32Array()
		if surface_indices.is_empty():
			surface_indices.resize(vertices.size())
			for i in vertices.size():
				surface_indices[i] = i
		for index in surface_indices:
			combined_indices.append(index + vertex_offset)
		vertex_offset += vertices.size()
	return _validate_indices(combined_indices, vertex_offset, expected_triangles)

func _validate_spring_config(sim: Variant) -> bool:
	var payload := {}
	var expected := {}
	for part_id: String in sim._parts:
		var params: Dictionary = sim._parts[part_id].params
		var changed := {}
		for key in params:
			var value: Variant = params[key]
			changed[key] = not value if value is bool else float(value) + 0.001
		payload[part_id] = {"params": changed}
		expected[part_id] = changed
	sim.apply_config({"parts": payload})
	var ok := true
	for part_id: String in expected:
		var params: Dictionary = sim._parts[part_id].params
		var changed: Dictionary = expected[part_id]
		for key in changed:
			ok = ok and params.has(key) and params[key] == changed[key]
	return ok

func _validate_bone_mapping(model: Node3D, skeleton: Skeleton3D, spec_part: Dictionary, runtime_part: Dictionary) -> Dictionary:
	var result := {"ok": true, "bones": 0, "max_rest_error": 0.0, "max_grid_midpoint_rest_error": 0.0}
	var centerlines: Array = spec_part.get("centerlines", [])
	var chains: Array = runtime_part.get("chains", [])
	var prefix := str(spec_part.get("bonePrefix", ""))
	var anchor_bi := int(runtime_part.get("anchor_bi", -1))
	var prefix_bones := 0
	for bi in skeleton.get_bone_count():
		if skeleton.get_bone_name(bi).begins_with(prefix):
			prefix_bones += 1
	if prefix_bones != int(spec_part.get("boneCount", -1)):
		result.ok = false
	if centerlines.size() != chains.size():
		result.ok = false
	for ci in mini(centerlines.size(), chains.size()):
		var centers: Array = centerlines[ci]
		var runtime_chain: Dictionary = chains[ci]
		var runtime_bones: Array = runtime_chain.get("bones", [])
		if centers.size() != runtime_bones.size() + 1:
			result.ok = false
		if str(runtime_chain.get("name", "")) != "%s%02d_00" % [prefix, int(runtime_chain.get("cid", ci))]:
			result.ok = false
		var expected_parent := anchor_bi
		for row in runtime_bones.size():
			var bone: Dictionary = runtime_bones[row]
			var bi := int(bone.get("bi", -1))
			var cid := int(runtime_chain.get("cid", ci))
			var expected_name := "%s%02d_%02d" % [prefix, cid, row]
			if bi < 0 or bi >= skeleton.get_bone_count() or skeleton.find_bone(expected_name) != bi:
				result.ok = false
			else:
				if skeleton.get_bone_name(bi) != expected_name or skeleton.get_bone_parent(bi) != expected_parent or int(bone.get("parent_bi", -999)) != expected_parent:
					result.ok = false
				var rest_g: Transform3D = bone.get("rest_g", Transform3D.IDENTITY)
				if row < centers.size():
					var source_point: Array = centers[row]
					var expected_pos := Vector3(float(source_point[0]), float(source_point[1]), float(source_point[2]))
					var model_pos := model.to_local(skeleton.to_global(rest_g.origin))
					var rest_error := model_pos.distance_to(expected_pos)
					result.max_rest_error = maxf(float(result.max_rest_error), rest_error)
					if rest_error > REST_POSITION_TOLERANCE:
						print("  rest_mismatch ", expected_name, " expected=", expected_pos, " actual=", model_pos, " error=", rest_error)
						result.ok = false
				var head_row: Vector2i = bone.get("head_row", Vector2i(-1, -1))
				var rest_vertices: PackedVector3Array = runtime_part.get("rest_local", PackedVector3Array())
				if head_row.x >= 0 and head_row.x < rest_vertices.size():
					var grid_midpoint := rest_vertices[head_row.x]
					if head_row.y >= 0 and head_row.y < rest_vertices.size():
						grid_midpoint = (grid_midpoint + rest_vertices[head_row.y]) * 0.5
					var midpoint_error := grid_midpoint.distance_to(rest_g.origin)
					result.max_grid_midpoint_rest_error = maxf(float(result.max_grid_midpoint_rest_error), midpoint_error)
				expected_parent = bi
			result.bones += 1
	return result

func _run() -> void:
	var base := OS.get_environment("MMD_ASSETS_ROOT")
	if base.is_empty():
		base = "D:/Github/output/godot-material-mmd"
	var all_bones := 0
	for slug in SLUGS:
		var path := base.path_join("assets/%s/%s_ezcloth" % [slug, slug])
		var spec: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path + ".json"))
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(path + ".glb", state) != OK:
			quit(1)
			return
		var model := doc.generate_scene(state) as Node3D
		root.add_child(model)
		var sim := Solver.new()
		root.add_child(sim)
		if not sim.setup(model, spec):
			push_error("Setup failed for " + slug)
			quit(1)
			return
		var skel := model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		var stats := sim.get_stats()
		var ok: bool = int(stats.totalBones) == int(spec.totalPlantedBones) and stats.collidersTotal == 14
		ok = _check_collider_space(sim, model, skel, spec) and ok
		# No curve, no wind and no Local Range must still retain every authored root.
		var free_parts := {}
		for id in sim._parts:
			free_parts[id] = {"alphaCurve": {}, "params": {"enable_local_range": false}}
		sim.apply_config({"enabled": true, "motionMode": "static", "parts": free_parts, "wind": {"strength": 0.0}})
		sim.simulate_to_time(0.75)
		for id in sim._parts:
			var part: Dictionary = sim._parts[id]
			for ch in part.chains:
				var pair: Vector2i = ch.rows[0]
				for vi in [pair.x, pair.y]:
					if part.eff_alpha[vi] > 0.0001 or part.pos[vi].distance_to(part.targets[vi]) > 0.0001:
						push_error("%s/%s root detached: %s" % [slug, id, ch.name])
						ok = false
		var spring_config_ok := _validate_spring_config(sim)
		ok = ok and spring_config_ok
		print("  spring_params_forwarded=", spring_config_ok)
		sim.apply_config({"enabled": true, "motionMode": "idle", "wind": {"strength": 2.0, "azimuth_deg": 75.0}})
		sim.simulate_to_time(0.4)
		var seen_bones := {}
		var mapped_bones := 0
		for key: String in spec.parts:
			var part: Dictionary = spec.parts[key]
			var bones := int(part.boneCount)
			var runtime: Dictionary = sim._parts[key]
			ok = ok and runtime.ribbon_quads.size() == bones
			var index_check := _validate_indices(runtime.indices, int(runtime.vert_count), 2 * bones)
			ok = ok and bool(index_check.ok) and index_check.used_vertices.size() == int(runtime.vert_count)
			var unique_quads := {}
			for quad: Vector4i in runtime.ribbon_quads:
				var unique_quad := {}
				for vertex_id in [quad.x, quad.y, quad.z, quad.w]:
					if int(vertex_id) < 0 or int(vertex_id) >= int(runtime.vert_count):
						ok = false
					unique_quad[int(vertex_id)] = true
				ok = ok and unique_quad.size() == 4
				var sorted_quad := [quad.x, quad.y, quad.z, quad.w]
				sorted_quad.sort()
				var quad_key := "%d,%d,%d,%d" % [sorted_quad[0], sorted_quad[1], sorted_quad[2], sorted_quad[3]]
				if unique_quads.has(quad_key):
					ok = false
				unique_quads[quad_key] = true
			var sim_mesh_name := str(part.get("simMeshNode", "SimMesh_" + key.capitalize()))
			var sim_mesh := _find_sim_mesh(model, sim_mesh_name)
			var source_index_check := _validate_mesh_indices(sim_mesh.mesh, int(part.tris)) if sim_mesh != null and sim_mesh.mesh != null else {"ok": false, "triangles": 0, "vertex_count": 0, "used_vertices": {}, "duplicate_triangles": 0}
			ok = ok and bool(source_index_check.ok) and source_index_check.used_vertices.size() == int(source_index_check.vertex_count)
			var bone_check := _validate_bone_mapping(model, skel, part, runtime)
			ok = ok and bool(bone_check.ok) and int(bone_check.bones) == bones
			for chain: Dictionary in runtime.chains:
				for bone: Dictionary in chain.bones:
					var bi := int(bone.bi)
					if seen_bones.has(bi):
						ok = false
					seen_bones[bi] = true
					mapped_bones += 1
			print("  map bones=", bone_check.bones, " max_bone_rest_centerline_error=", bone_check.max_rest_error, " max_grid_midpoint_bone_rest_error=", bone_check.max_grid_midpoint_rest_error, " sim_tris=", index_check.triangles, " source_tris=", source_index_check.triangles, " duplicate_sim_tris=", index_check.duplicate_triangles, " map_ok=", bone_check.ok)
			if EXPECTED_COMPONENTS.has(key) or key == "tail" or part.get("detail", false):
				var expected_components := int(EXPECTED_COMPONENTS.get(key, int(part.chains) if part.get("detail", false) else (3 if slug == "furina" else 1)))
				if slug == "furina" and key == "hair":
					expected_components = 10
				var runtime_components := _count_index_components(runtime.indices, int(runtime.vert_count))
				var source_components := _count_welded_mesh_components(sim_mesh.mesh) if sim_mesh != null and sim_mesh.mesh != null else -1
				ok = ok and runtime_components == expected_components and source_components == expected_components
				print("  components runtime=", runtime_components, " source_welded=", source_components, " expected=", expected_components)
			if key == "skirt":
				var closed_loop := bool(part.get("closedLoop", true))
				var cols := int({"hayakawa": 20, "kiana_hof": 19, "firefly": 18}.get(slug, 16))
				var rows := 7 if slug == "hayakawa" else 6
				var width := cols if closed_loop else cols + 1
				var expected_grid_verts := width * rows
				var cells := cols * (rows - 1)
				ok = ok and bool(runtime.closed_loop) == closed_loop and runtime.shared_grid
				ok = ok and runtime.std_vertical.size() == width * (rows - 1)
				ok = ok and runtime.std_lateral.size() == cols * rows and runtime.std_shear.size() == 2 * cells
				ok = ok and runtime.bend_links.size() == width * (rows - 2) + (cols if closed_loop else cols - 1) * (rows - 1)
				ok = ok and runtime.stitch_links.is_empty()
				for particle: Vector3 in runtime.pos:
					ok = ok and particle.is_finite()
				ok = ok and int(runtime.vert_count) == expected_grid_verts and runtime.ribbon_quads.size() == cells
				print("  skirt closedLoop=", closed_loop, " grid_verts=", runtime.vert_count, " quads=", runtime.ribbon_quads.size())
			var movable := PackedFloat32Array()
			for value in [0.0, 1.0]:
				var curve := {"points": [{"x": 0, "y": value}, {"x": 0.5, "y": value}, {"x": 1, "y": value}]}
				sim.apply_config({"debugSimMesh": true, "parts": {key: {"alphaCurve": curve}}})
				var max_alpha := 0.0
				for alpha: float in runtime.eff_alpha:
					max_alpha = maxf(alpha, max_alpha)
				movable.append(max_alpha)
			ok = ok and movable[0] > 0.9 and movable[1] < 0.001
			print("  quads=", runtime.ribbon_quads.size(), " alpha=", movable)
			ok = ok and stats[key+"Bones"] == bones and stats[key+"Tris"] == 2*bones
			ok = ok and part.maxSurfaceErrorMm <= 0.1 and part.reskinnedVerts > 0
			if slug == "ellen_campus" and key == "skirt":
				var x_span := Vector2(INF, -INF)
				for strip in part.gridRows:
					var x := float(part.gridVertices[strip[0][0]][0])
					x_span = Vector2(minf(x_span.x, x), maxf(x_span.y, x))
				ok = ok and x_span.y - x_span.x >= .298
			for chain: Array in part.centerlines:
				var last := 0.0
				for i in range(1, chain.size()):
					var p := Vector3(chain[i][0],chain[i][1],chain[i][2])
					var q := Vector3(chain[i-1][0],chain[i-1][1],chain[i-1][2])
					var length := p.distance_to(q)
					# The train curls up again where it meets the ground.
					ok = ok and length > 0.001
					if key in ["finup", "findown"]:
						ok = ok and ((p.y > q.y) if key == "finup" else (p.y < q.y))
						if i == 1:
							var fork: Array = spec.parts.tail.centerlines[0][-1]
							ok = ok and q.distance_to(Vector3(fork[0], fork[1], fork[2])) < .0001
					elif not part.get("detail", false):
						ok = ok and (p.y < q.y or (key == "tail" and slug == "kiana_hof" and p.y < 0.05))
					if key == "skirt":
						var belt_height := .035 if slug == "ellen_campus" else 0.0
						ok = ok and q.y <= spec.referenceBonesGodot.Hips[1] + belt_height + .0001
						if slug == "ellen_campus" and i == 1:
							ok = ok and q.y > spec.referenceBonesGodot.Hips[1] + .012
						if last > 0:
							ok = ok and absf(length / last - 0.85) < 0.003
					last = length
			var peak := 0.0
			for bi in skel.get_bone_count():
				if skel.get_bone_name(bi).begins_with(part.bonePrefix):
					var pose := skel.get_bone_pose_rotation(bi)
					ok = ok and pose.is_finite()
					peak = maxf(peak, pose.angle_to(skel.get_bone_rest(bi).basis.get_rotation_quaternion()))
			ok = ok and peak > 0.0001
			print(slug, "/", key, " bones=", stats[key+"Bones"], " tris=", stats[key+"Tris"], " peak_rad=", peak, " ok=", ok)
		ok = ok and mapped_bones == int(spec.totalPlantedBones)
		all_bones += mapped_bones
		print(slug, " mapped_bones=", mapped_bones, " expected=", spec.totalPlantedBones, " all_checks_ok=", ok)
		sim.free()
		model.free()
		if not ok:
			quit(1)
			return
	if all_bones != EXPECTED_TOTAL_BONES:
		push_error("Mapped planted bone total mismatch: %d != %d" % [all_bones, EXPECTED_TOTAL_BONES])
		quit(1)
		return
	print("EZCLOTH_CHECK_OK ", SLUGS.size(), " bones=", all_bones)
	quit(0)

# A non-identity armature root (Hayakawa) must not offset or rescale the proxies twice.
func _check_collider_space(sim: Node, model: Node3D, skel: Skeleton3D, spec: Dictionary) -> bool:
	var xf := model.global_transform.affine_inverse() * skel.global_transform
	var scale_factor := xf.basis.x.length()
	var max_error := 0.0
	var authored := {}
	for shape in spec.colliders:
		authored[shape.id] = shape
	for shape in sim._collider_defs:
		var ref: Dictionary = authored[shape.id]
		for key in ["center_rest", "p0_rest", "p1_rest", "half_extents"]:
			if not ref.has(key):
				continue
			var point := Vector3(ref[key][0], ref[key][1], ref[key][2])
			var local: Vector3 = shape.rest_xf.origin if key == "center_rest" and shape.type == "box" else shape[key]
			var restored := local * scale_factor if key == "half_extents" else xf * local
			max_error = maxf(max_error, restored.distance_to(point))
		for key in ["radius", "radius_a", "radius_b"]:
			if ref.has(key):
				max_error = maxf(max_error, absf(float(shape[key]) * scale_factor - float(ref[key])))
	print("COLLIDER_SPACE ", spec.slug, " max_mm=", max_error * 1000.0)
	return max_error < 0.0001 and authored.size() == sim._collider_defs.size()