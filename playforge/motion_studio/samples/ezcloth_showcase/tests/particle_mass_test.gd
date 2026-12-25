extends SceneTree

const Cloth = preload("res://addons/motion_studio_ezcloth/runtime/cloth.gd")

var errors := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1

func run() -> void:
	if not Cloth.available():
		push_error("Missing EzClothSolver native extension")
		quit(1)
		return
	_test_solver("mesh", Cloth.new(), false)
	_test_solver("packed", Cloth.new(), true)
	_test_graph()
	print("PARTICLE MASS errors=", errors)
	quit(1 if errors else 0)

func _test_solver(label: String, cloth: RefCounted, packed: bool) -> void:
	var rest := PackedVector3Array([
		Vector3(-0.02, 0.0, 0.0), Vector3(0.02, 0.0, 0.0),
		Vector3(-0.02, -0.04, 0.0), Vector3(0.02, -0.04, 0.0),
	])
	var weights := PackedFloat32Array([0.0, 0.0, 1.0, 1.0])
	var config := {"packedConstraints":packed, "particleMass": 2.0, "maxTravelCm": 20.0, "useFixedTimeStep": false}
	check(cloth.configure(rest, Cloth.grid_indices(2, 2), weights, config), label + " configure")
	var solver: RefCounted = cloth.solver
	check(solver.get_class() == "EzClothSolver",label+" common class")
	check(solver.has_method("set_mass_scale") and solver.has_method("get_particle_mass"), label + " native mass API missing")
	if not solver.has_method("set_mass_scale") or not solver.has_method("get_particle_mass"):
		return

	check(is_finite(solver.get_particle_mass(0)) and is_finite(solver.get_particle_mass(2)), label + " initial masses not finite")
	check(absf(solver.get_particle_mass(0)) < 0.00001, label + " pinned particle mass must be zero")
	check(absf(solver.get_particle_mass(2) - 2.0) < 0.0001, label + " configured particle mass must be 2")

	# Advance once so scaling can be checked against live simulation state.
	cloth.acceleration = Vector3(0.0, 0.0, -4.0)
	check(cloth.step(rest, Transform3D.IDENTITY, [], 1.0 / 60.0, true), label + " initial step")
	for _i in 8:
		check(cloth.step(rest, Transform3D.IDENTITY, [], 1.0 / 60.0, false), label + " follow-up step")
	var live_points: PackedVector3Array = cloth.points.duplicate()
	var live_solver: RefCounted = cloth.solver
	check(live_points[2].distance_to(rest[2]) > 0.00001, label + " setup did not create live motion")

	check(solver.set_mass_scale(3.0), label + " scale 3 rejected")
	check(absf(solver.get_particle_mass(2) - 6.0) < 0.0001, label + " scale should be absolute from base mass")
	check(solver.set_mass_scale(0.5), label + " scale 0.5 rejected")
	check(absf(solver.get_particle_mass(2) - 1.0) < 0.0001, label + " repeated scale should not compound")
	check(solver.set_mass_scale(1.0), label + " dry restore rejected")
	check(absf(solver.get_particle_mass(2) - 2.0) < 0.0001, label + " dry restore should return base mass")
	check(absf(solver.get_particle_mass(0)) < 0.00001, label + " pinned mass changed after scaling")

	for invalid_scale in [0.0, 0.009, 100.01, INF, NAN]:
		check(not solver.set_mass_scale(invalid_scale), label + " accepted invalid scale " + str(invalid_scale))
		check(absf(solver.get_particle_mass(2) - 2.0) < 0.0001, label + " invalid scale changed mass")

	check(cloth.solver == live_solver, label + " scaling replaced solver")
	check(cloth.points == live_points, label + " scaling reset live cloth points")
	check(cloth.step(rest, Transform3D.IDENTITY, [], 1.0 / 60.0, false), label + " post-scale step")
	check(cloth.points[2].distance_to(rest[2]) > 0.00001, label + " scaling reset native simulation state")
	for point in cloth.points:
		check(point.is_finite(), label + " produced non-finite point")
	for i in rest.size():
		check(is_finite(solver.get_particle_mass(i)), label + " non-finite mass at " + str(i))
	for wet in [1.0,0.5,0.0]:
		check(solver.set_mass_scale(1.0+wet),label+" mass scale")
		check(solver.set_standard_rest_scale(1.0-0.03*wet),label+" rest scale")
		check(is_equal_approx(solver.get_standard_rest_scale(),1.0-0.03*wet),label+" Standard shrink")
		check(is_equal_approx(solver.get_particle_mass(2),2.0*(1.0+wet)),label+" wet mass")
	for bad in [0.0, -0.1, INF, NAN]:
		check(not solver.set_standard_rest_scale(bad),label+" invalid rest scale")
	check(solver.set_standard_rest_scale(1.05),label+" independent expansion")
	check(is_equal_approx(solver.get_particle_mass(2),2.0),label+" rest scale changed mass")
	check(solver.set_mass_scale(1.5) and is_equal_approx(solver.get_standard_rest_scale(),1.05),label+" mass changed rest scale")
	check(solver.configure(rest, Cloth.grid_indices(2,2), weights, {"packedConstraints":not packed,"particleMass":2.0}),label+" reconfigure")
	check(is_equal_approx(solver.get_standard_rest_scale(),1.0) and is_equal_approx(solver.get_particle_mass(2),2.0),label+" stale solver data")
	print("PASS PARTICLE MASS %s mass=%.3f pinned=%.3f" % [label, solver.get_particle_mass(2), solver.get_particle_mass(0)])

# A third-party mesh can provide one spring without rig, motion or normal data.
func _test_graph() -> void:
	var cloth := Cloth.new()
	var points := PackedVector3Array([Vector3.ZERO,Vector3.RIGHT,Vector3.UP])
	var faces := PackedInt32Array([0,1,2])
	var weights := PackedFloat32Array([0,1,0])
	var graph := {"links":PackedFloat32Array([0,1,100,1])}
	var cfg := {"constraintProfile":graph,"particleMass":1.0}
	check(cloth.configure(points,faces,weights,cfg),"graph without animation")
	if not cloth.solver: return
	var solver := cloth.solver
	check(solver.read_spring_counts().standard == 1,"graph was supplemented with mesh springs")
	var empty := PackedVector4Array()
	var frame := Transform3D.IDENTITY
	solver.advance(points,empty,frame,Vector3.ZERO,1.0/60,true)
	check(solver.set_standard_rest_scale(0.8),"graph scale")
	var solved: PackedVector3Array = solver.advance(points,empty,frame,Vector3.ZERO,1.0/60,false)
	check(solved.size()==3 and absf(solved[1].x-0.8)<0.0001 and solved[0]==points[0],"graph only spring")
	check(solver.configure(points,faces,weights,{}),"graph to mesh")
	check(solver.read_spring_counts().standard==2,"stale graph links")
	graph.transferMotion = true
	check(not solver.configure(points,faces,weights,cfg),"missing requested motion data accepted")
