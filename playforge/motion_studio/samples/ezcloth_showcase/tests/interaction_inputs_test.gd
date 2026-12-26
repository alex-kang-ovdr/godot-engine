extends SceneTree

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

const DT := 1.0 / 60.0
const EPS := 0.00001

var errors := 0
var rest := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
var faces := PackedInt32Array([0, 1, 2])

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1

func run() -> void:
	if not Cloth.available() or not ClassDB.class_exists("EzClothBoneSolver"):
		push_error("Missing EzClothSolver or EzClothBoneSolver native extension")
		quit(1)
		return
	_test_particle_forces_and_wind()
	_test_backends()
	_test_dynamic_attachments()
	_test_bone_inputs()
	print("INTERACTION INPUTS errors=", errors)
	quit(1 if errors else 0)

func _new_particle_solver(mass: float = 1.0, weights: PackedFloat32Array = PackedFloat32Array([1, 1, 1])) -> RefCounted:
	var cloth := Cloth.new()
	var configured := cloth.configure(rest, faces, weights, {
		"particleMass": mass,
		"enableStandard": false,
		"enableStretch": false,
		"enableBend": false,
		"enableDistance": false,
		"subSteps": 1, "stiffness": 0.0, "damping": 0.0, "simulationMethod": 1,
	})
	check(configured, "particle solver configure")
	return cloth.solver if configured else null

func _particle_step(solver: RefCounted, acceleration: Vector3 = Vector3.ZERO, dt: float = DT, reset: bool = false) -> PackedVector3Array:
	return solver.advance(rest, PackedVector4Array(), Transform3D.IDENTITY, acceleration, dt, reset)

func _test_particle_forces_and_wind() -> void:
	var solver := _new_particle_solver(2.0, PackedFloat32Array([0, 1, 1]))
	if solver == null:
		return
	check(solver.get_particle_mass(0) == 0.0 and absf(solver.get_particle_mass(1) - 2.0) < EPS,
		"particle mass and pinned inverse mass")
	check(not solver.apply_local_force(0, Vector3.RIGHT), "pinned particle accepted local force")
	check(not solver.apply_local_force(-1, Vector3.RIGHT) and not solver.apply_local_force(9, Vector3.RIGHT),
		"invalid force index accepted")
	check(not solver.apply_local_force(1, Vector3(INF, 0, 0)), "non-finite local force accepted")
	check(not solver.set_wind(Vector3(NAN, 0, 0)), "non-finite wind accepted")
	check(absf(solver.wind_scale - 1.0) < EPS, "default wind scale is not one")

	var baseline := _new_particle_solver(2.0)
	var force := _new_particle_solver(2.0)
	if baseline == null or force == null:
		return
	_particle_step(baseline, Vector3.ZERO, DT, true)
	_particle_step(force, Vector3.ZERO, DT, true)
	check(force.apply_local_force(1, Vector3(8, 0, 0)), "valid local force rejected")
	var no_force := _particle_step(baseline)
	var moved := _particle_step(force)
	check(moved[1].x > no_force[1].x + EPS, "local force did not move particle")
	var after_force := _particle_step(force)
	check(absf(after_force[1].x - 2.0 * moved[1].x + no_force[1].x) < EPS, "local force persisted past its next tick")

	var reset_force := _new_particle_solver()
	if reset_force != null:
		_particle_step(reset_force, Vector3.ZERO, DT, true)
		check(reset_force.apply_local_force(1, Vector3(100, 0, 0)), "reset force setup")
		_particle_step(reset_force, Vector3.ZERO, DT, true)
		var reset_points := _particle_step(reset_force)
		check(reset_points[1].distance_to(rest[1]) < EPS, "reset did not clear pending local force")

	var mass_light := _new_particle_solver(1.0)
	var mass_heavy := _new_particle_solver(2.0)
	if mass_light != null and mass_heavy != null:
		_particle_step(mass_light, Vector3.ZERO, DT, true)
		_particle_step(mass_heavy, Vector3.ZERO, DT, true)
		mass_light.apply_local_force(1, Vector3(8, 0, 0))
		mass_heavy.apply_local_force(1, Vector3(8, 0, 0))
		var light_delta := _particle_step(mass_light)[1].x - rest[1].x
		var heavy_delta := _particle_step(mass_heavy)[1].x - rest[1].x
		check(light_delta > heavy_delta * 1.5, "particle force ignored inverse mass")

	var wind_only := _new_particle_solver()
	var gravity_only := _new_particle_solver()
	if wind_only != null and gravity_only != null:
		_particle_step(wind_only, Vector3.ZERO, DT, true)
		_particle_step(gravity_only, Vector3.ZERO, DT, true)
		check(wind_only.set_wind(Vector3(0, 0, 3)), "valid wind rejected")
		var w := _particle_step(wind_only, Vector3.ZERO)
		var g := _particle_step(gravity_only, Vector3(0, 0, 3))
		check(w[1].z > EPS and absf(w[1].z - g[1].z) < 0.001, "wind persistence or gravity independence")
		var w_again := _particle_step(wind_only, Vector3.ZERO)
		check(w_again[1].z > w[1].z, "wind did not persist across ticks")

func _test_backends() -> void:
	for mode in ["mesh", "packed", "xpbd", "profile"]:
		var settings := {"particleMass": 2.0, "subSteps": 1, "windScale": 0.5,
			"enableStandard": false, "enableStretch": false, "enableBend": false}
		if mode == "packed": settings.packedConstraints = true
		if mode == "xpbd": settings.simulationMethod = 2
		if mode == "profile":
			settings.sourceMotion = true
			settings.constraintProfile = {"links": PackedFloat32Array([0,2,100,1])}
		var solver = ClassDB.instantiate("EzClothSolver")
		if not solver.configure(rest, faces, PackedFloat32Array([1,1,1]), settings):
			check(false, mode + " interaction configure")
			continue
		_particle_step(solver, Vector3.ZERO, DT, true)
		check(solver.set_mass_scale(2.0) and solver.set_wind(Vector3.BACK * 8.0), mode + " wet wind setup")
		check(solver.apply_local_force(1, Vector3.RIGHT * 4.0) and solver.apply_local_force(1, Vector3.RIGHT * 8.0), mode + " force sum")
		var p := _particle_step(solver, Vector3.DOWN)
		var expected := Vector3(3,-1,2) * DT * DT
		check((p[1] - rest[1]).distance_to(expected) < EPS, mode + " force or wind scaling " + str(p[1] - rest[1]))
		check(absf(p[0].x) < EPS, mode + " force leaked to another particle")
		solver.wind_scale = 0.0
		_particle_step(solver, Vector3.ZERO, DT, true)
		var calm := _particle_step(solver, Vector3.DOWN)
		check(absf(calm[1].z) < EPS and calm[1].y < -EPS, mode + " zero wind changed gravity")
		check(solver.set_dynamic_attachment(1, rest[1] + Vector3.BACK * 0.02, 0.5), mode + " soft target")
		var pulled := _particle_step(solver)
		check(absf(pulled[1].z - 0.01) < EPS, mode + " soft attachment")

func _test_dynamic_attachments() -> void:
	var solver := _new_particle_solver(1.0, PackedFloat32Array([0, 1, 1]))
	if solver == null:
		return
	_particle_step(solver, Vector3.ZERO, DT, true)
	check(not solver.set_dynamic_attachment(0, Vector3(2, 0, 0)), "pinned particle accepted dynamic attachment")
	check(not solver.set_dynamic_attachment(-1, Vector3.ZERO), "invalid attachment index accepted")
	check(not solver.set_dynamic_attachment(1, Vector3(INF, 0, 0)), "non-finite attachment target accepted")
	check(not solver.set_dynamic_attachment(1, Vector3.ZERO, -0.1), "negative attachment strength accepted")
	check(not solver.set_dynamic_attachment(1, Vector3.ZERO, 1.1), "attachment strength above one accepted")
	var target := Vector3(1.05, 0, 0)
	check(solver.set_dynamic_attachment(1, target), "valid attachment rejected")
	var attached := _particle_step(solver)
	check(attached[1].distance_to(target) < EPS, "full strength attachment did not reach target")
	var persistent := _particle_step(solver)
	check(persistent[1].distance_to(target) < EPS, "attachment was not persistent")
	check(solver.remove_dynamic_attachment(1), "attachment release failed")
	check(not solver.remove_dynamic_attachment(1), "removing absent attachment returned true")
	check(solver.apply_local_force(1, Vector3(-10000, 0, 0)), "release motion force rejected")
	var released := _particle_step(solver)
	check(released[1].x < target.x - EPS, "removed attachment still held particle")
	check(solver.set_dynamic_attachment(1, Vector3(-2, 0, 0)), "second attachment rejected")
	solver.clear_dynamic_attachments()
	check(solver.apply_local_force(1, Vector3(10000, 0, 0)), "clear motion force rejected")
	var cleared := _particle_step(solver)
	check(cleared[1].x > -1.9, "clear_dynamic_attachments did not release target")

func _new_bone_solver(wind_scale: float = 1.0) -> RefCounted:
	var solver: RefCounted = ClassDB.instantiate("EzClothBoneSolver")
	var configured: bool = solver.configure(PackedInt32Array([-1]), PackedVector3Array([Vector3.UP]), {
		"targetFramerate": 60,
		"stiffness": 0.0,
		"damping": 0.0,
		"windScale": wind_scale,
		"teleportDistance": 0.0,
	})
	check(configured, "bone solver configure")
	return solver if configured else null

func _bone_step(solver: RefCounted, acceleration: Vector3 = Vector3.ZERO, dt: float = DT, reset: bool = false) -> Array:
	return solver.advance([Transform3D.IDENTITY], acceleration, dt, reset)

func _test_bone_inputs() -> void:
	var solver := _new_bone_solver()
	if solver == null:
		return
	check(absf(solver.wind_scale - 1.0) < EPS, "bone default wind scale is not one")
	check(not solver.apply_local_force(-1, Vector3.RIGHT), "bone accepted invalid force index")
	check(not solver.apply_local_force(0, Vector3(NAN, 0, 0)), "bone accepted non-finite force")
	check(not solver.set_wind(Vector3(INF, 0, 0)), "bone accepted non-finite wind")
	var reset_pose := _bone_step(solver, Vector3.ZERO, DT, true)
	check(reset_pose.size() == 1, "bone reset failed")
	check(solver.apply_local_force(0, Vector3(30, 0, 0)), "bone rejected local force")
	var half_a := _bone_step(solver, Vector3.ZERO, DT * 0.5)
	check((half_a[0] * Vector3.UP).distance_to(Vector3.UP) < EPS, "bone fractional dt advanced early")
	var half_b := _bone_step(solver, Vector3.ZERO, DT * 0.5)
	check((half_b[0] * Vector3.UP).x > EPS, "bone accumulated fractional dt did not apply force")
	var after_force := _bone_step(solver, Vector3.ZERO, DT)
	check(absf((after_force[0] * Vector3.UP).x - 2.0 * (half_b[0] * Vector3.UP).x) < 0.0001,
		"bone local force persisted after its tick")

	var reset_solver := _new_bone_solver()
	if reset_solver != null:
		_bone_step(reset_solver, Vector3.ZERO, DT, true)
		reset_solver.apply_local_force(0, Vector3(100, 0, 0))
		_bone_step(reset_solver, Vector3.ZERO, DT, true)
		var reset_again := _bone_step(reset_solver)
		check((reset_again[0] * Vector3.UP).distance_to(Vector3.UP) < EPS,
			"bone reset did not clear pending force")
	var wind_solver := _new_bone_solver(0.5)
	if wind_solver != null:
		_bone_step(wind_solver, Vector3.ZERO, DT, true)
		check(wind_solver.set_wind(Vector3(0, 0, 4)), "bone rejected valid wind")
		var wind_pose := _bone_step(wind_solver)
		var gravity_solver := _new_bone_solver()
		if gravity_solver != null:
			_bone_step(gravity_solver, Vector3.ZERO, DT, true)
			var gravity_pose := _bone_step(gravity_solver, Vector3(0, 0, 2))
			check(absf((wind_pose[0] * Vector3.UP).z - (gravity_pose[0] * Vector3.UP).z) < EPS,
				"bone wind was not an independent acceleration")
			var wind_again := _bone_step(wind_solver)
			check((wind_again[0] * Vector3.UP).z > (wind_pose[0] * Vector3.UP).z,
				"bone wind did not persist")
