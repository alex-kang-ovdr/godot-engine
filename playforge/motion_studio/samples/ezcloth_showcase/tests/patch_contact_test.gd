extends SceneTree

# Exercise the display path with real motion. The independent reference scan
# samples ALL patch centres at 32 intervals, including pairs outside the fast path.
const Live = preload("res://demo/web_debug/live_solver.gd")
const Contact = preload("res://demo/web_debug/patch_contact.gd")
const MODES := ["off", "local", "swept", "both"]
const REPEATS := 5

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not _test_history():
		push_error("Expected live folder and valid contact history")
		quit(1)
		return
	for id in ["countess_default", "countess_shogun"]:
		if not _actor(args[0], id):
			push_error("Patch contact regression: " + id)
			quit(1)
			return
	print("PASS patch contact")
	quit(0)

func _test_history() -> bool:
	var c := Contact.new(false, true)
	c.begin_frame(0, 0, true)
	for step in [[0, 1, false, true], [0, 3, false, false], [1, 4, false, false], [1, 5, true, false]]:
		c._current.append(Vector3.ONE)
		c.begin_frame(step[0], step[1], step[2])
		if (not c._prior.is_empty()) != step[3]:
			return false
	# A clean clip need not exhibit tunnelling. Force a crossing of a tapered leg
	# and a static near miss to exercise the swept path independently of animation.
	var shapes := PackedVector4Array([Vector4(0,-1,0,0.04), Vector4(0,1,0,0.06)])
	var before := PackedVector3Array([Vector3(-0.1,0,0.049), Vector3(-0.1,0,0.055)])
	var after := PackedVector3Array([Vector3(0.1,0,0.049), Vector3(0.1,0,0.055)])
	var result: PackedVector3Array = c._contacts.project_samples(after, shapes, before, shapes, 0.00005, 1.0, 0.003)
	return result.size() == 2 and is_equal_approx(result[0].z, 0.0511) and result[1] == after[1] and not Live.new().set_patch_contact(true)

func _actor(folder: String, id: String) -> bool:
	var solvers: Array[Live] = []
	var costs := [[], [], [], []]
	var crossings := [0, 0, 0, 0]
	var hair := id == "countess_default"
	for m in 4:
		var solver := Live.new()
		if not solver.configure(id, folder) or solver._patch_contact != null:
			return false
		solver.bone_mode = true
		if m and not solver.set_patch_contact(m in [1, 3], m >= 2):
			return false
		solvers.append(solver)
	for stress in [false, true]:
		for clip in 3:
			var previous := [{}, {}, {}, {}]
			for f in (54 if stress else 45):
				var reference: Dictionary
				for m in 4:
					var solver := solvers[m]
					if stress:
						solver.wind = Vector3(12.0, 1.5, -4.0) if f >= 8 and f < 34 else Vector3.ZERO
						var t := clampf((f - 12.0) / 30.0, 0.0, 1.0)
						solver.set_stage_transform(smoothstep(5.0, 30.0, float(f)) * PI * 0.5, 0.8 * t * (1.0 - t))
					var sample := solver.step(clip, f, f == 0)
					if sample.is_empty():
						return false
					if m == 0:
						reference = sample
					var before: Array = sample.skin
					var start := Time.get_ticks_usec()
					for repeat in REPEATS:
						solver.map_sample(sample)
					costs[m].append(float(Time.get_ticks_usec() - start) / REPEATS)
					if before != sample.skin or sample.sim.to_byte_array() != reference.sim.to_byte_array():
						push_error("Remap or simulation changed at %s %d/%d" % [MODES[m], clip, f])
						return false
					var part = solver.countess_hair if hair else solver.waist
					var points := PackedVector3Array()
					for i in before.size():
						var pose: Transform3D = before[i]
						var ref_pose: Transform3D = reference.skin[i]
						if not pose.is_finite() or pose.basis != ref_pose.basis:
							return false
						if i < part._base:
							if pose != ref_pose:
								return false
						else:
							if pose.origin.distance_to(ref_pose.origin) > 0.00901:
								return false
							points.append(pose * part.rest[i - part._base])
					var shapes: Array = []
					var actor = solver.model
					for i in actor.active_shape_groups.size():
						var group: String = actor.active_shape_groups[i]
						var shape: Array = actor.active_shapes[i]
						if (hair and group == "head" and shape[0] == shape[1]) or (not hair and group == "upper_leg"):
							shapes.append(shape)
					if shapes.size() != (1 if hair else 2):
						return false
					if f:
						crossings[m] += _crossings(previous[m], points, shapes)
					previous[m] = {"points": points, "shapes": shapes}
	for m in 4:
		var times: Array = costs[m]
		times.sort()
		print("BENCH %s %s n=%d map_us median=%.1f p95=%.1f crossings=%d" % [
			id, MODES[m], times.size(), times[times.size() >> 1], times[floori(times.size() * 0.95)], crossings[m]])
	var configured := solvers[3]
	var original := configured._patch_contact
	if not configured.set_patch_contact(true, true) or configured._patch_contact != original:
		return false
	var sample := configured.step(0, 0, true)
	configured.main_enable_collision = false
	configured.map_sample(sample)
	var disabled: Array = sample.skin
	configured.main_enable_collision = true
	configured.set_patch_contact(false)
	configured.map_sample(sample)
	if disabled != sample.skin or configured._patch_contact:
		return false
	configured.set_patch_contact(true, true)
	var defaults := configured.get_tuning_defaults()
	# The live controls supply wind separately from character defaults.
	defaults.merge({"wind_strength": 0.0, "wind_azimuth_deg": 0.0, "wind_elevation_deg": 0.0,
			"wind_freq": 1.0, "wind_gust": 0.0})
	if defaults.local_patch_contact or defaults.swept_patch_contact or not configured.apply_tuning(defaults) or configured._patch_contact:
		return false
	defaults.swept_patch_contact = true
	if not configured.apply_tuning(defaults) or not configured._patch_contact.sweep_enabled:
		return false
	defaults.local_patch_contact = "false"
	if configured.apply_tuning(defaults) or not configured.configure(id, folder) or configured._patch_contact:
		return false
	if hair and (crossings[0] == 0 or crossings[1] == 0):
		return false
	return crossings[2] == 0 and crossings[3] == 0

static func _depth(p: Vector3, a: Vector3, b: Vector3, ra: float, rb: float) -> float:
	var axis := b - a
	var t := clampf((p - a).dot(axis) / maxf(axis.length_squared(), 1e-12), 0.0, 1.0)
	return lerpf(ra, rb, t) - p.distance_to(a.lerp(b, t))

static func _crossings(previous: Dictionary, points: PackedVector3Array, shapes: Array) -> int:
	var hits := 0
	for i in shapes.size():
		var a: Array = previous.shapes[i]
		var b: Array = shapes[i]
		for j in points.size():
			var p: Vector3 = previous.points[j]
			var q := points[j]
			if _depth(p, a[0], a[1], a[2], a[3]) >= 0 or _depth(q, b[0], b[1], b[2], b[3]) >= 0:
				continue
			for k in range(1, 32):
				var t := k / 32.0
				if _depth(p.lerp(q, t), a[0].lerp(b[0], t), a[1].lerp(b[1], t),
						lerpf(a[2], b[2], t), lerpf(a[3], b[3], t)) > 0.0001:
					hits += 1
					break
	return hits
