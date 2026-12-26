extends SceneTree

const Live = preload("res://demo/web_debug/live_solver.gd")
const IDS := ["toon_ellen", "ten_02", "ten_03"]

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		_fail("Expected the live data directory")
		return
	for id in IDS:
		if not _check_actor(str(args[0]), id):
			return
	for id in ["sparrow_rogue", "sparrow_default", "gideon_default", "countess_shogun", "countess_default"]:
		var live := Live.new()
		if not live.configure(id, args[0]):
			_fail("Cannot configure " + id)
			return
		for frame in 30:
			var enabled := frame < 10 or frame >= 20
			live.model.collidable_groups["floor"] = enabled
			var sample := live.step(0, frame, frame == 0)
			if sample.is_empty() or not _finite_sample(sample) or "floor" in live.model.active_shape_groups:
				_fail("Invalid sample or duplicate floor on " + id)
				return
			if (live.model.cloak_cloth.get_collision_set() != null) != enabled:
				_fail("Floor toggle out of sync on " + id)
				return
		print("LIVE_STANDARD floor on/off/on ", id)
	print("PASS live standard smoke")
	quit(0)

func _fail(message: String) -> void:
	push_error(message)
	quit(1)

func _check_actor(folder: String, id: String) -> bool:
	var live := Live.new()
	if not live.configure(id, folder):
		_fail("Live.configure failed for " + id)
		return false
	if live.model == null or live.model.parts.is_empty() or live.bone_count <= 0:
		_fail("Missing Ten parts or bone palette for " + id)
		return false
	var proxy_parts := 0
	var mesh_parts := 0
	for part in live.model.parts:
		if not part.has("vertices") or not part.has("indices"):
			_fail("Missing mesh arrays in %s part %s" % [id, str(part.get("name", "?"))])
			return false
		mesh_parts += 1
		if part.has("proxy"):
			proxy_parts += 1
			if part.proxy.vertices.is_empty() or part.proxy.indices.is_empty():
				_fail("Empty proxy mesh in %s part %s" % [id, str(part.get("name", "?"))])
				return false
	if proxy_parts == 0 or mesh_parts == 0:
		_fail("Expected proxy and source mesh parts for " + id)
		return false

	for i in live.model.parts.size():
		var part: Dictionary = live.model.parts[i]
		if not part.has("proxy"):
			continue
		var tp: Dictionary = live.ten_parts[i]
		if not live.apply_part_tuning(tp.id, {"enable_stitch":true, "stitch_stiffness":0.8, "allowed_stitch_distance":0.001}):
			_fail("Cannot activate seams for " + id)
			return false
		var counts: Dictionary = part.cloth.solver.read_spring_counts()
		if counts.stitch != tp.stitch_pairs.size() or counts.stitch == 0:
			_fail("Missing native boundary constraints for " + id)
			return false

	# Surface mode produces the full skinned mesh output.
	live.bone_mode = false
	var surface_sample: Dictionary = live.step(0, 0, true)
	if surface_sample.is_empty() or not _finite_sample(surface_sample):
		_fail("Invalid surface sample for " + id)
		return false
	var surface_state := _core_snapshot(surface_sample)
	live.map_sample(surface_sample)
	if not _core_unchanged(surface_sample, surface_state) or not _finite_sample(surface_sample):
		_fail("map_sample mutated simulation data in surface mode for " + id)
		return false

	# Bone mode uses the same live solver step while deferring proxy surfaces.
	live.bone_mode = true
	var bone_sample: Dictionary = live.step(0, 1, false)
	if bone_sample.is_empty() or not bone_sample.has("body_skin") or not bone_sample.has("part_sim"):
		_fail("Missing bone-mode payload for " + id)
		return false
	if not _finite_sample(bone_sample) or not bone_sample.cloth.is_empty():
		_fail("Invalid bone-mode output for " + id)
		return false
	var bone_state := _core_snapshot(bone_sample)
	live.map_sample(bone_sample)
	if not _core_unchanged(bone_sample, bone_state) or not _finite_sample(bone_sample):
		_fail("map_sample mutated simulation data in bone mode for " + id)
		return false

	# Mapping the same sample after a mode switch must remain a pure remap.
	live.bone_mode = false
	var switched_state := _core_snapshot(bone_sample)
	live.map_sample(bone_sample)
	if not _core_unchanged(bone_sample, switched_state) or not _finite_sample(bone_sample):
		_fail("Bone-to-surface remap changed simulation data for " + id)
		return false
	print("LIVE_STANDARD id=%s mesh_parts=%d proxy_parts=%d bones=%d" % [id, mesh_parts, proxy_parts, live.bone_count])
	return true

func _finite_sample(sample: Dictionary) -> bool:
	if sample.has("sim") and not _finite_points(sample.sim):
		return false
	for key in ["skin", "body_skin"]:
		if not sample.has(key):
			continue
		for xf in sample[key]:
			if not (xf as Transform3D).is_finite():
				return false
	for key in ["cloth", "surface_cloth", "part_sim", "particle_targets"]:
		if not sample.has(key):
			continue
		for points in sample[key]:
			if points is PackedVector3Array and not _finite_points(points):
				return false
	return true

func _finite_points(points: PackedVector3Array) -> bool:
	for point in points:
		if not point.is_finite():
			return false
	return true

func _core_snapshot(sample: Dictionary) -> Dictionary:
	var state := {"sim": (sample.sim as PackedVector3Array).duplicate()}
	for key in ["body_skin", "part_sim", "particle_targets", "part_enabled"]:
		if sample.has(key):
			state[key] = sample[key].duplicate(true)
	return state

func _core_unchanged(sample: Dictionary, state: Dictionary) -> bool:
	if (sample.sim as PackedVector3Array).to_byte_array() != (state.sim as PackedVector3Array).to_byte_array():
		return false
	for key in ["body_skin", "part_sim", "particle_targets", "part_enabled"]:
		if state.has(key) and sample.get(key) != state[key]:
			return false
	return true
