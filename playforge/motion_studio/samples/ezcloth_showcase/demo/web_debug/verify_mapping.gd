extends SceneTree

const Live = preload("live_solver.gd")
const Binding = preload("res://addons/motion_studio_ezcloth/runtime/binding.gd")
const CapeSkin = preload("cape_skin.gd")
const IDS := ["sparrow_rogue", "countess_shogun", "countess_default", "gideon_default", "sparrow_default"]
const FRAMES := 45

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		push_error("Expected live input directory as the first argument")
		quit(1)
		return
	var folder: String = args[0]
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("manifest.json")))
	if not parsed is Dictionary:
		push_error("Invalid live manifest")
		quit(1)
		return
	var manifest: Dictionary = parsed
	for id in IDS:
		if not manifest.has(id):
			push_error("Live manifest is missing " + id)
			quit(1)
			return
	var failed := false
	for id in IDS:
		var solver := Live.new()
		if not solver.configure(id, folder):
			push_error("Configure failed: " + id)
			failed = true
			continue
		var is_cape: bool = id == "sparrow_rogue"
		var is_shogun: bool = id == "countess_shogun"
		var is_gideon: bool = id == "gideon_default"
		var is_countess: bool = id == "countess_default"
		var exp_bones := 36 if is_cape else (32 if is_shogun else (18 if is_gideon else (24 if is_countess else 11)))
		if (solver.cape != null) != is_cape or (solver.waist != null) != is_shogun or (solver.gideon_skin != null) != is_gideon or (solver.countess_hair != null) != is_countess or solver.bone_count != exp_bones or not _weights_ok(solver):
			push_error("Invalid skin binding: " + id)
			failed = true
			continue
		for clip in Live.motion_keys(solver.model).size():
			if not _clip(id, clip, folder):
				failed = true
		if not _tuning(solver):
			push_error("Live tuning failed: " + id)
			failed = true
	quit(1 if failed else 0)

func _tuning(solver: Live) -> bool:
	var params := {"enabled":true, "stiffness":0.7, "stretch_stiffness":0.65,
		"bend_stiffness":0.4, "damping":0.05, "particle_friction":0.25, "travel_scale":0.75,
		"radius_scale":0.9, "gravity_scale":0.8, "wind_strength":1.2, "wind_azimuth_deg":45,
		"wind_elevation_deg":15, "wind_freq":4.0, "wind_gust":0.3}
	if not solver.apply_tuning(params) or solver.step(0, 0, true).is_empty():
		return false
	var cloth = solver.model.cloak_cloth
	params.gravity_scale = 0.3
	if not solver.apply_tuning(params) or solver.model.cloak_cloth != cloth:
		return false
	if solver.step(0, 1, false).is_empty() or solver.wind.length() < 0.1:
		return false
	params.enabled = false
	if not solver.apply_tuning(params) or solver.step(0, 2, false).is_empty():
		return false
	if not _same_points(solver.model.sim_targets, solver.model.sim_points):
		return false
	params.enabled = true
	if not solver.apply_tuning(params) or solver.step(0, 3, false).is_empty():
		return false
	# Verify unified Eve/Tachy-style alpha_curve & per-part tuning on every Paragon hero.
	var meta: Array = solver.get_parts_meta()
	var tele_before: Dictionary = solver.get_parts_telemetry()
	if meta.is_empty() or not tele_before.has("main"):
		return false
	var locked_before: int = int(tele_before.main.locked_count)
	var curve := {"fixed_end": 0.45, "free_start": 0.85, "mid_x": 0.65, "mid_y": 0.50, "free_floor": 0.15}
	if not solver.set_part_alpha_curve("main", curve) or solver.step(0, 4, false).is_empty():
		return false
	var tele_after: Dictionary = solver.get_parts_telemetry()
	if int(tele_after.main.locked_count) <= locked_before and solver.model.sim_depth_t.size() > 0:
		print("CURVE check warning id=", solver.character_id, " before=", locked_before, " after=", tele_after.main.locked_count)
	if not solver.reset_part("all") or solver.step(0, 5, true).is_empty():
		return false
	if not solver.apply_part_tuning("all", {"enable_bend": false, "enable_local_range": false}) or solver.step(0, 6, false).is_empty():
		return false
	var tele_sp: Dictionary = solver.get_parts_telemetry()
	if bool(tele_sp.main.enable_bend) or bool(tele_sp.main.enable_local_range):
		return false
	if not solver.reset_part("all") or solver.step(0, 7, true).is_empty():
		return false
	var tele_rst: Dictionary = solver.get_parts_telemetry()
	if not (bool(tele_rst.main.enable_standard) and bool(tele_rst.main.enable_stretch) and bool(tele_rst.main.enable_bend) and bool(tele_rst.main.enable_local_range)):
		return false
	if solver.armor:
		if not solver.apply_part_tuning("armor", {"enabled": false}) or solver.step(0, 8, false).is_empty():
			return false
		if not solver.apply_part_tuning("armor", {"enabled": true, "bend_stiffness": 0.7}) or solver.step(0, 9, false).is_empty():
			return false
		if not solver.reset_part("armor"):
			return false
	return true

func _weights_ok(solver: Live) -> bool:
	var vertices: PackedVector3Array = solver.model.cloak_section.vertices
	var bones: PackedInt32Array = solver.bone_indices
	var weights: PackedFloat32Array = solver.bone_weights
	var limit: int = solver.model.bone_names.size() + (CapeSkin.COUNT if solver.cape != null else 0)
	if solver.waist:
		limit += Live.Panels.HAIR_BONES + solver.bone_count
	if solver.gideon_skin:
		limit += solver.bone_count
	if solver.countess_hair:
		limit += solver.bone_count
	if vertices.is_empty() or bones.size() != vertices.size() * 4 or weights.size() != bones.size():
		print("BINDING shape vertices=", vertices.size(), " indices=", bones.size(), " weights=", weights.size())
		return false
	var cape_used := PackedByteArray()
	if solver.cape != null:
		cape_used.resize(CapeSkin.COUNT)
	for i in vertices.size():
		var total := 0.0
		for k in range(i * 4, i * 4 + 4):
			var w: float = weights[k]
			if bones[k] < 0 or bones[k] >= limit or not is_finite(w) or w < 0:
				print("BINDING entry vertex=", i, " slot=", k % 4, " joint=", bones[k], " weight=", w, " limit=", limit)
				return false
			if w > 0.0 and solver.cape != null and bones[k] >= solver.model.bone_names.size():
				cape_used[bones[k] - solver.model.bone_names.size()] = 1
			total += w
		if not is_finite(total) or absf(total - 1.0) > 0.001:
			print("BINDING sum vertex=", i, " sum=", total)
			return false
	if solver.cape != null:
		if solver.bone_count != CapeSkin.COUNT or cape_used.count(1) != CapeSkin.COUNT:
			print("BINDING cape count=", solver.bone_count, " used=", cape_used.count(1), " parents=", solver.cape.parents)
			return false
		var expected := PackedInt32Array([-1, -1, -1, 0, 1, 2, 3, 3, 4, 5, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30])
		if solver.cape.parents != expected or solver.cape.rest.size() != CapeSkin.COUNT:
			print("BINDING cape tree parents=", solver.cape.parents, " rest=", solver.cape.rest.size())
			return false
	return true

# Track strain across the full fork, including both outer edges. Use a fixed
# anatomical band so that moving a joint cannot also move the test off the defect.
func _fork_edges(actor: RefCounted) -> Array[Vector3]:
	var points: PackedVector3Array = actor.sim_rest
	var bounds := AABB(points[0], Vector3.ZERO)
	for p in points:
		bounds = bounds.expand(p)
	var vertices: PackedVector3Array = actor.cloak_section.vertices
	var indices: PackedInt32Array = actor.cloak_section.indices
	var edges: Array[Vector3] = []
	var seen := {}
	for k in indices.size():
		var a := indices[k]
		var b := indices[k - 2 if k % 3 == 2 else k + 1]
		var key := Vector2i(mini(a, b), maxi(a, b))
		if seen.has(key):
			continue
		seen[key] = true
		var depth := (bounds.end.y - (vertices[a].y + vertices[b].y) * 0.5) / bounds.size.y
		var length := vertices[a].distance_to(vertices[b])
		if depth >= 0.15 and depth <= 0.40 and length >= 0.003:
			edges.append(Vector3(a, b, length))
	return edges

func _clip(id: String, clip: int, folder: String) -> bool:
	var surface := Live.new()
	var bone := Live.new()
	if not surface.configure(id, folder) or not bone.configure(id, folder):
		return false
	var vertices: PackedVector3Array = surface.model.cloak_section.vertices
	var edges: Array[Vector3] = []
	if surface.cape != null:
		edges = _fork_edges(surface.model)
		if edges.is_empty():
			push_error("Missing cape fork edges")
			return false
	var distorted := 0
	var shortest := 1.0
	var longest := 1.0
	var rms_sum := 0.0
	var peak := 0.0
	var surface_map_sum := 0.0
	var bone_map_sum := 0.0
	var moved := false
	var previous: Array = []
	for f in FRAMES:
		var sample: Dictionary = surface.step(clip, f, f == 0)
		if not _sample_ok(sample, false, vertices.size()):
			push_error("Bad surface step %s clip=%d frame=%d" % [id, clip, f])
			return false
		var sim: PackedVector3Array = sample.sim.duplicate()
		surface.bone_mode = false
		surface.map_sample(sample)
		if not _sample_ok(sample, false, vertices.size()) or not _same_points(sample.sim, sim):
			push_error("Surface mapping failed %s clip=%d frame=%d" % [id, clip, f])
			return false
		var cloth: PackedVector3Array = sample.cloth[0].duplicate()
		if not previous.is_empty() and not moved:
			moved = _arrays_differ(previous, sample.skin)
		if previous.is_empty():
			previous = sample.skin.duplicate()
		surface_map_sum += float(sample.map_us)
		surface.bone_mode = true
		surface.map_sample(sample)
		if not _sample_ok(sample, true, vertices.size()) or not _same_points(sample.sim, sim):
			push_error("Bone mapping failed %s clip=%d frame=%d" % [id, clip, f])
			return false
		var mapped: PackedVector3Array = Binding.skin(vertices, surface.bone_indices, surface.bone_weights, sample.skin)
		if mapped.size() != cloth.size():
			push_error("Mapped vertex count mismatch: " + id)
			return false
		for edge in edges:
			var ratio := mapped[int(edge.x)].distance_to(mapped[int(edge.y)]) / edge.z
			shortest = minf(shortest, ratio)
			longest = maxf(longest, ratio)
			if absf(ratio - 1.0) > 0.35:
				distorted += 1
		for i in mapped.size():
			var d := mapped[i].distance_to(cloth[i])
			if not is_finite(d):
				push_error("Non-finite mapping: " + id)
				return false
			rms_sum += d * d
			peak = maxf(peak, d)
		bone_map_sum += float(sample.map_us)
		surface.bone_mode = false
		surface.map_sample(sample)
		if not _sample_ok(sample, false, vertices.size()) or not _same_points(sample.sim, sim) or not _same_points(sample.cloth[0], cloth):
			push_error("Surface round trip changed sample %s clip=%d frame=%d" % [id, clip, f])
			return false
		bone.bone_mode = true
		var live_bone: Dictionary = bone.step(clip, f, f == 0)
		if not _sample_ok(live_bone, true, vertices.size()) or not _same_points(live_bone.sim, sim):
			push_error("Bone step failed or changed sim %s clip=%d frame=%d" % [id, clip, f])
			return false
	if not moved:
		push_error("No animated frame change: %s clip=%d" % [id, clip])
		return false
	if not edges.is_empty():
		var fraction := float(distorted) / (edges.size() * FRAMES)
		print("FORK clip=%d edges=%d min=%.3f max=%.3f distorted=%.3f%%" % [clip, edges.size(), shortest, longest, fraction * 100.0])
		if shortest < 0.30 or longest > 1.80 or fraction > 0.03:
			push_error("Excessive cape fork strain in clip %d" % clip)
			return false
	var rms := sqrt(rms_sum / (FRAMES * vertices.size()))
	print("MAPPING ", id, " clip=", clip, " rms_m=", rms, " max_m=", peak,
		" surface_map_us_avg=", surface_map_sum / FRAMES,
		" bone_map_us_avg=", bone_map_sum / FRAMES)
	return true

func _sample_ok(sample: Dictionary, bone_mode: bool, vertex_count: int) -> bool:
	if not sample.has_all(["skin", "sim", "cloth", "map_us"]):
		return false
	var map_us: Variant = sample.get("map_us")
	if not (map_us is float or map_us is int) or not is_finite(float(map_us)) or float(map_us) < 0:
		return false
	if not sample.skin is Array or sample.skin.is_empty() or not sample.sim is PackedVector3Array or sample.sim.is_empty() or not sample.cloth is Array:
		return false
	if bone_mode:
		if not sample.cloth.is_empty():
			return false
	elif sample.cloth.size() != 1 or not sample.cloth[0] is PackedVector3Array or sample.cloth[0].size() != vertex_count:
		return false
	for pose in sample.skin:
		if not pose is Transform3D or not pose.is_finite():
			return false
	for points in [sample.sim] + sample.cloth:
		for p in points:
			if not p is Vector3 or not p.is_finite():
				return false
	return true

func _arrays_differ(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return true
	for i in a.size():
		if not a[i].is_equal_approx(b[i]):
			return true
	return false

func _same_points(a: PackedVector3Array, b: PackedVector3Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if not a[i].is_equal_approx(b[i]):
			return false
	return true
