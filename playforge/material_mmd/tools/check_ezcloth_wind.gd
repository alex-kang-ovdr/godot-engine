extends SceneTree

const Solver := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
const STEP := 1.0 / 60.0
const RECOVERY_STEPS := 90
const NO_FORCE_TOLERANCE_M := 0.0001
const YAW_TOLERANCE_M := 0.0005
const MAX_STEP_M := 0.025
const TETHER_SOLVE_TOLERANCE_M := 0.005
const MIN_RELEASE_EFFECT_M := 0.01
const INITIAL_CURVE := {"fixed_end": 0.1, "mid_x": 0.34, "mid_y": 0.42, "free_start": 0.56, "free_floor": 0.2}
const EDITED_CURVE := {"points": [{"x": 0.0, "y": 1.0}, {"x": 0.3, "y": 0.1}, {"x": 1.0, "y": 0.0}]}

var _failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error(message)


func _run() -> void:
	var root_path := OS.get_environment("MMD_ASSETS_ROOT")
	if root_path.is_empty():
		root_path = "D:/Github/output/godot-material-mmd"
	var path := root_path.path_join("assets/firefly/firefly_ezcloth")
	var spec: Variant = JSON.parse_string(FileAccess.get_file_as_string(path + ".json"))
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if not (spec is Dictionary) or doc.append_from_file(path + ".glb", state) != OK:
		push_error("Failed loading the Firefly EzCloth fixture at " + path)
		quit(1)
		return
	var model := doc.generate_scene(state) as Node3D
	if model == null:
		push_error("Failed creating the Firefly scene from GLB")
		quit(1)
		return
	var turntable := Node3D.new()
	root.add_child(turntable)
	turntable.add_child(model)
	for collision in [false, true]:
		for gravity in [0.0, 1.0]:
			turntable.rotation.y = 0.0
			var original := _run_case(model, spec, collision, gravity, 0)
			turntable.rotation.y = PI * 0.5
			var rotated := _run_case(model, spec, collision, gravity, 90)
			if original.is_empty() or rotated.is_empty():
				continue
			# The particles are in skeleton space. Equal positions correspond to a
			# rigid 90-degree rotation of the complete cloth in world space.
			var yaw_error := 0.0
			for frame in original.size():
				yaw_error = maxf(yaw_error, _max_position_delta(original[frame], rotated[frame]))
			var label := "collision=%s gravity=%.0f" % [collision, gravity]
			_check(yaw_error <= YAW_TOLERANCE_M, "Turntable yaw changed the trajectory for " + label)
			print("%s yaw_0_to_90_max_mm=%.6f" % [label, yaw_error * 1000])
			if not collision and gravity > 0.0:
				turntable.rotation.y = 0.0
				var constrained := _run_case(model, spec, collision, gravity, 0, false)
				if not constrained.is_empty():
					var release_effect := _max_position_delta(original.back(), constrained.back())
					_check(release_effect >= MIN_RELEASE_EFFECT_M, "Local Range release did not affect the settled cloth")
					print("local_range_release_effect_mm=%.6f" % (release_effect * 1000))
	turntable.free()
	print("EZCLOTH_WIND_CHECK failures=", _failures)
	quit(0 if _failures == 0 else 1)


func _run_case(model: Node3D, spec: Dictionary, collision: bool, gravity: float, yaw: int, release_range := true) -> Array[Dictionary]:
	var label := "collision=%s gravity=%.0f yaw=%d local_range_released=%s" % [collision, gravity, yaw, release_range]
	var sim := Solver.new()
	root.add_child(sim)
	if not sim.setup(model, spec):
		_check(false, "Failed setting up EzCloth for " + label)
		sim.free()
		return []
	if not collision:
		sim._collider_defs.clear()
		sim._ground_enabled = false
	else:
		_check(not sim._collider_defs.is_empty(), "No colliders in fixture for " + label)

	var cfg := {"enabled": true, "motionMode": "static", "wind": {"strength": 0.0}, "gravityScale": gravity, "parts": {}}
	for key: String in spec.parts:
		cfg.parts[key] = {"alphaCurve": INITIAL_CURVE, "params": {"enable_local_range": true}}
	sim.apply_config(cfg)
	sim.simulate_to_time(0.5)

	var original_alpha := {}
	for key: String in sim._parts:
		original_alpha[key] = sim._parts[key].eff_alpha.duplicate()
		cfg.parts[key].alphaCurve = EDITED_CURVE
	sim.apply_config(cfg)
	for key: String in sim._parts:
		var alpha: PackedFloat32Array = sim._parts[key].eff_alpha
		var before: PackedFloat32Array = original_alpha[key]
		var peak_alpha_change := 0.0
		for i in alpha.size():
			peak_alpha_change = maxf(peak_alpha_change, absf(alpha[i] - before[i]))
		_check(peak_alpha_change > 0.05, "Alpha curve did not change " + key + " for " + label)
	sim.step(STEP)

	var before_release := _positions(sim)
	if release_range:
		for key: String in cfg.parts:
			cfg.parts[key].params.enable_local_range = false
		sim.apply_config(cfg)
		_check(_max_position_delta(before_release, _positions(sim)) <= NO_FORCE_TOLERANCE_M,
			"Local Range toggle moved particles before stepping for " + label)
		for key: String in sim._parts:
			var part: Dictionary = sim._parts[key]
			_check(not part.params.enable_local_range, "Local Range stayed enabled on " + key + " for " + label)
			_check(part.prev == part.pos, "Local Range toggle retained velocity on " + key + " for " + label)

	var trajectory: Array[Dictionary] = [before_release]
	var peak_step := 0.0
	var peak_tether_excess := 0.0
	for frame in RECOVERY_STEPS:
		sim.step(STEP)
		var current := _positions(sim)
		peak_step = maxf(peak_step, _max_position_delta(trajectory[frame], current))
		trajectory.append(current)
		# A free wing can swing farther from its starting position than its
		# length. Test the anchored length instead, on every simulated frame.
		for key: String in sim._parts:
			var part: Dictionary = sim._parts[key]
			for link: Array in part.stretch_links:
				var anchor: Vector3 = part.targets[link[0]]
				var distance := anchor.distance_to(part.pos[link[1]])
				var limit := float(link[2]) * (1.0 + float(part.params.allowed_stretch))
				peak_tether_excess = maxf(peak_tether_excess, distance - limit)

	var final_offset := 0.0
	for key: String in sim._parts:
		var part: Dictionary = sim._parts[key]
		var positions: PackedVector3Array = part.pos
		var targets: PackedVector3Array = part.targets
		for i in positions.size():
			final_offset = maxf(final_offset, positions[i].distance_to(targets[i]))
	_check(is_equal_approx(sim._clock, 0.5 + STEP * (RECOVERY_STEPS + 1)), "Unexpected simulation duration for " + label)
	_check(peak_step <= MAX_STEP_M, "Local Range release exceeded motion bounds for " + label)
	print(label, " peak_tether_excess_mm=", peak_tether_excess * 1000)
	_check(peak_tether_excess <= TETHER_SOLVE_TOLERANCE_M, "Cloth exceeded anchor length for " + label)
	if gravity == 0.0 and not collision:
		var drift := 0.0
		for frame: Dictionary in trajectory:
			drift = maxf(drift, _max_position_delta(before_release, frame))
		_check(drift <= NO_FORCE_TOLERANCE_M and final_offset <= NO_FORCE_TOLERANCE_M,
			"Cloth drifted without forces after the Local Range release for " + label)
		print("%s unforced_drift_mm=%.6f" % [label, drift * 1000])
	elif gravity > 0.0:
		_check(final_offset > 0.001, "No gravity response for " + label)
	print("%s first_step_mm=%.6f peak_step_mm=%.6f final_offset_mm=%.6f" % [
		label, _max_position_delta(trajectory[0], trajectory[1]) * 1000, peak_step * 1000, final_offset * 1000,
	])
	sim.free()
	return trajectory


func _positions(sim: Solver) -> Dictionary:
	var current := {}
	for key: String in sim._parts:
		current[key] = sim._parts[key].pos.duplicate()
	return current


func _max_position_delta(a: Dictionary, b: Dictionary) -> float:
	var peak := 0.0
	for key: String in a:
		var initial: PackedVector3Array = a[key]
		var current: PackedVector3Array = b[key]
		for i in initial.size():
			if not initial[i].is_finite() or not current[i].is_finite():
				return INF
			peak = maxf(peak, initial[i].distance_to(current[i]))
	return peak
