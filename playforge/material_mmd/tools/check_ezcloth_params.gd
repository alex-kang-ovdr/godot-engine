## Run with Godot --headless --path <project> --script res://tools/check_ezcloth_params.gd
extends SceneTree

const Solver := preload("res://addons/playforge_material_mmd/runtime/mmd_ezcloth_sim.gd")
const ROWS := 5
const COLUMNS := 3
const EPSILON := 0.00001

const BASE := {
	"stiffness": 0.57, "lateral_stiffness": 0.52, "shear_stiffness": 0.42,
	"stretch_limit": 1.20, "compression_limit": 0.85, "stretch_stiffness": 0.50,
	"allowed_stretch": 0.12, "stretch_rigid_factor": 0.22,
	"bend_stiffness": 0.43, "bend_curvature": 1.20, "bend_flatness": 0.40, "bend_max_angle_deg": 70.0,
	"stitch_stiffness": 0.46, "allowed_stitch_distance": 0.10,
	"local_range_scale": 2.5, "local_range_max_cm": 60.0, "local_range_stiffness": 0.14,
	"min_normal_dist": -0.08, "max_normal_dist": 0.12, "normal_stiffness": 0.55,
	"use_min_normal_dist": true, "use_max_normal_dist": true,
	"iterations": 2, "substeps": 3, "world_damp_loc": 0.3, "world_damp_rot": 0.3,
	"teleport_velocity": 5000.0,
}

var _model: Node3D
var _sim: MmdEzClothSim
var _part: Dictionary
var _default_params: Dictionary
var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	call_deferred("_run")


func _setup_fixture() -> bool:
	_model = Node3D.new()
	var skel := Skeleton3D.new()
	_model.add_child(skel)
	skel.add_bone("Hips")
	var positions := PackedVector3Array()
	var colors := PackedColorArray()
	var authored := []
	for col in COLUMNS + 1:
		for row in ROWS:
			var point := Vector3(0.38 + 0.025 * row, 1.28 - 0.18 * row, 0.15 * col - 0.22)
			positions.append(point)
			authored.append([point.x, point.y, point.z])
			colors.append(Color(1.0, 1.0, 1.0, float(row) / (ROWS - 1)))
	var triangles := PackedInt32Array()
	var grid := []
	for col in COLUMNS:
		var parent := 0
		var parent_position := Vector3.ZERO
		var rows := []
		for row in ROWS:
			var a := col * ROWS + row
			var b := a + ROWS
			rows.append([a, b])
			if row < ROWS - 1:
				triangles.append_array(PackedInt32Array([a, b, b + 1, a, b + 1, a + 1]))
				var p := (positions[a] + positions[b]) * 0.5
				var bi := skel.add_bone("EzSkirt_%02d_%02d" % [col, row])
				skel.set_bone_parent(bi, parent)
				skel.set_bone_rest(bi, Transform3D(Basis.IDENTITY, p - parent_position))
				parent = bi
				parent_position = p
		grid.append(rows)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = triangles
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var proxy := MeshInstance3D.new()
	proxy.name = "SimMesh_Skirt"
	proxy.mesh = mesh
	_model.add_child(proxy)
	root.add_child(_model)
	_sim = Solver.new()
	root.add_child(_sim)
	if not _sim.setup(_model, {
		"parts": {"skirt": {"gridRows": grid, "gridVertices": authored, "closedLoop": false}},
		"groundPlane": {"enabled": false},
		"colliders": [{"id": "test_sphere", "type": "sphere", "bone": "Hips", "center_rest": [0.45, 0.73, 0.10], "radius": 0.27}],
	}):
		return false
	_part = _sim._parts["skirt"]
	_default_params = _sim.get_applied_config().appliedParts.skirt.params.merged(BASE, true)
	# The shipped proxies share vertices or use independent islands. Add a test
	# seam between two distinct particles to exercise the separate stitch family.
	_part["stitch_links"].append([9, 14, 0.15])
	return true


func _curve(y: float) -> Dictionary:
	return {"y_min": 0.0, "y_max": 2.0, "points": [{"x": 0.0, "y": y}, {"x": 0.5, "y": y}, {"x": 1.0, "y": y}]}


func _snapshot(params: Dictionary, curves := {}, overrides := {}, translate := false) -> Dictionary:
	_model.position = Vector3.ZERO
	_sim.reset_sim()
	var cfg := {
		"enabled": true, "motionMode": "turn_sway", "gravityScale": 0.7,
		"globalParams": {"radius_scale": 1.0},
		"wind": {"strength": 1.4, "azimuth_deg": 75.0, "elevation_deg": 9.0, "gust": 0.7, "freq": 3.9},
		"parts": {"skirt": {"params": _default_params.merged(params, true), "paramCurves": curves, "alphaCurve": {}, "rootBones": []}},
	}
	_sim.apply_config(cfg.merged(overrides, true))
	var positions: PackedVector3Array = _part["rest_local"]
	positions = positions.duplicate()
	var previous := positions.duplicate()
	for i in positions.size():
		if i % ROWS == 0:
			continue
		positions[i] += Vector3(0.26 * cos(1.7 * i), 0.17 * sin(1.2 * i), 0.25 * sin(2.1 * i))
		previous[i] = positions[i] - Vector3(0.021 * sin(1.1 * i), -0.025, 0.013)
	_part["pos"] = positions
	_part["prev"] = previous
	_part["fresh_pose"] = false
	_part["last_anchor_pos"] = Vector3.ZERO
	_part["last_anchor_basis"] = Basis.IDENTITY
	_part["last_skeleton_transform"] = _model.global_transform
	_part["last_substep_dt"] = 1.0 / 180.0
	_part["last_step_clock"] = 0.0
	if translate:
		_model.position.x = 0.38
	for delta in [0.021, 0.016, 0.023, 0.019, 0.022]:
		_sim.step(delta)
	var rotations := PackedFloat32Array()
	for bi in range(1, _sim._skeleton.get_bone_count()):
		var rot := _sim._skeleton.get_bone_pose_rotation(bi)
		rotations.append_array(PackedFloat32Array([rot.x, rot.y, rot.z, rot.w]))
	return {"pos": (_part["pos"] as PackedVector3Array).duplicate(), "rot": rotations, "applied": _sim.get_applied_config()}


func _delta(a: Dictionary, b: Dictionary) -> float:
	var peak := 0.0
	for i in (a.pos as PackedVector3Array).size():
		if not (a.pos[i] as Vector3).is_finite() or not (b.pos[i] as Vector3).is_finite():
			return -1.0
		peak = maxf(peak, (a.pos[i] as Vector3).distance_to(b.pos[i]))
	for i in (a.rot as PackedFloat32Array).size():
		peak = maxf(peak, absf(a.rot[i] - b.rot[i]))
	return peak


func _expect(label: String, ok: bool, delta := 0.0) -> void:
	_checks += 1
	print(label, " delta=", delta, " ok=", ok)
	if not ok:
		_failures.append(label)


func _isolated_family(key: String) -> Dictionary:
	if key in ["enable_stretch", "stretch_use_substep", "stretch_stiffness", "stretch_rigid_factor", "allowed_stretch"]:
		return {"enable_standard": false, "enable_bend": false, "enable_stitch": false, "enable_local_range": false}
	if key in ["enable_stitch", "stitch_use_substep", "stitch_stiffness", "allowed_stitch_distance"]:
		return {"enable_standard": false, "enable_bend": false, "enable_stretch": false, "enable_local_range": false}
	return {}


func _run() -> void:
	if not _setup_fixture():
		push_error("EZCloth fixture setup failed")
		quit(1)
		return
	var cases := [
		["stiffness", 0.1, 1.0], ["lateral_stiffness", 0.0, 1.0], ["shear_stiffness", 0.0, 1.0],
		["stretch_limit", 0.5, 2.0], ["compression_limit", 0.5, 1.0],
		["stretch_stiffness", 0.1, 1.0], ["allowed_stretch", 0.0, 0.5], ["stretch_rigid_factor", 0.0, 1.0],
		["bend_stiffness", 0.0, 1.0], ["bend_curvature", 0.3, 1.6], ["bend_flatness", 0.0, 1.0],
		["bend_max_angle_deg", 5.0, 180.0], ["stitch_stiffness", 0.0, 1.0], ["allowed_stitch_distance", 0.0, 0.5],
		["local_range_scale", 0.2, 3.0], ["local_range_max_cm", 2.0, 100.0], ["local_range_stiffness", 0.0, 1.0],
		["min_normal_dist", -0.19, 0.04], ["max_normal_dist", 0.01, 0.34], ["normal_stiffness", 0.0, 1.0],
		["damping", 0.0, 0.45], ["particle_friction", 0.0, 1.0], ["particle_radius", 0.0, 5.0],
		["world_damp_loc", 0.0, 1.0], ["world_damp_rot", 0.0, 1.0], ["wind_scale", 0.0, 2.5],
		["iterations", 1, 6], ["substeps", 1, 4], ["limit_angle", 0.0, 180.0],
		["pin_mode", 0, 1], ["fixed_vertex_alpha", 0.0, 200.0], ["top_pin_band", 0.0, 0.5, {"pin_mode": 1}],
		["particle_mass", 0.5, 50.0], ["slow_motion_factor", 0.2, 2.0], ["target_framerate", 30.0, 120.0],
		["teleport_velocity", 500.0, 5000.0, {}, true], ["reset_after_teleport", false, true, {"teleport_velocity": 500.0}, true],
		["use_blend_translation", false, true, {"min_translation_blend": 0.9}],
		["min_translation_blend", 0.0, 0.9, {"use_blend_translation": true}],
		["max_translation_blend", 0.0, 1.0, {"use_blend_translation": true}],
	]
	for key in ["enable_standard", "enable_stretch", "enable_bend", "enable_stitch", "enable_local_range", "use_min_normal_dist", "use_max_normal_dist",
			"standard_use_substep", "stretch_use_substep", "bend_use_substep", "stitch_use_substep", "use_substep_collidable", "use_mesh_topology", "use_fixed_timestep"]:
		cases.append([key, false, true])
	for row in cases:
		var key: String = row[0]
		var shared := _isolated_family(key)
		if row.size() >= 4:
			shared.merge(row[3], true)
		var translate: bool = row.size() >= 5 and bool(row[4])
		var low := _snapshot(shared.merged({key: row[1]}, true), {}, {}, translate)
		var high := _snapshot(shared.merged({key: row[2]}, true), {}, {}, translate)
		var delta := _delta(low, high)
		var applied: bool = low.applied.appliedParts.skirt.params[key] == row[1] and high.applied.appliedParts.skirt.params[key] == row[2]
		_expect(key, applied and delta > EPSILON, delta)
	var narrow := _snapshot({}, {}, {"globalParams": {"radius_scale": 0.8}})
	var wide := _snapshot({}, {}, {"globalParams": {"radius_scale": 1.2}})
	var radius_delta := _delta(narrow, wide)
	_expect("radius_scale", narrow.applied.globalParams.radius_scale == 0.8 and wide.applied.globalParams.radius_scale == 1.2 and radius_delta > EPSILON, radius_delta)
	for key: String in Solver.SPRING_PARAM_RANGES:
		var shared := _isolated_family(key)
		var low := _snapshot(shared, {key: _curve(0.10)})
		var high := _snapshot(shared, {key: _curve(0.80)})
		var delta := _delta(low, high)
		_expect("curve/" + key, low.applied.appliedParts.skirt.paramCurveKeys == [key] and delta > EPSILON, delta)
	var no_curve := _snapshot({})
	_expect("curve/clear", no_curve.applied.appliedParts.skirt.paramCurveKeys.is_empty())
	_check_live_spring_curve_refresh()
	_check_alpha_release()
	_sim.free()
	_model.free()
	print("EZCLOTH_PARAMS checked=", _checks, " failed=", _failures)
	quit(0 if _failures.is_empty() else 1)


func _check_live_spring_curve_refresh() -> void:
	var zero_curve := _curve(0.0)
	_sim.apply_config({"parts": {"skirt": {"paramCurves": {"local_range_stiffness": zero_curve, "stiffness": zero_curve, "bend_stiffness": zero_curve}}}})
	var spring_settings: Dictionary = _part["spring_settings"]
	var zero_excluded: bool = spring_settings.local_range_active.is_empty() and spring_settings.std_vertical_active.is_empty() and spring_settings.bend_links_active.is_empty() and spring_settings.bend_hinges_active.is_empty()
	_expect("spring_curve/zero_excluded_immediately", zero_excluded)
	_sim.apply_config({"parts": {"skirt": {"paramCurves": {"local_range_stiffness": _curve(1.0), "stiffness": _curve(1.0), "bend_stiffness": _curve(1.0)}}}})
	spring_settings = _part["spring_settings"]
	var reactivated: bool = not spring_settings.local_range_active.is_empty() and not spring_settings.std_vertical_active.is_empty() and not spring_settings.bend_links_active.is_empty() and not spring_settings.bend_hinges_active.is_empty()
	_expect("spring_curve/graph_edit_reactivates_immediately", reactivated)
	_sim.apply_config({"parts": {"skirt": {"paramCurves": {"local_range_stiffness": _curve(0.0005)}}}})
	spring_settings = _part["spring_settings"]
	_expect("spring_curve/positive_subthreshold_keeps_distance_limit", not spring_settings.local_range_active.is_empty())


func _check_alpha_release() -> void:
	_snapshot({"enable_local_range": false})
	var fixed := _curve(1.0)
	_sim.apply_config({"parts": {"skirt": {"alphaCurve": fixed}}})
	var pinned: PackedFloat32Array = _part["eff_alpha"]
	var pinned_pose: PackedVector3Array = _part["pos"]
	_sim.apply_config({"parts": {"skirt": {"alphaCurve": _curve(0.0)}}})
	var released: PackedFloat32Array = _part["eff_alpha"]
	var released_pose: PackedVector3Array = _part["pos"]
	var previous: PackedVector3Array = _part["prev"]
	_expect("alpha/release_without_velocity", pinned[9] == 0.0 and released[9] > 0.99 and released_pose[9] == pinned_pose[9] and released_pose[9] == previous[9])
