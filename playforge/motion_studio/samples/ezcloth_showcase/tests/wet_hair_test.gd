extends SceneTree

const Lab = preload("res://demo/cutting_lab.tscn")
const DT := 1.0 / 60.0

var lab
var errors := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1

func hair_point(role: String) -> Vector3:
	if role == "shogun":
		for i in lab.hair_cut._shogun_lanes.size():
			var lane: Dictionary = lab.hair_cut._shogun_lanes[i]
			if lane.kind == "hair":
				return lab.hair_cut.center(i, 0).lerp(lab.hair_cut.center(i, 1), 0.55)
		return Vector3.ZERO
	return lab.hair_cut.center(5, 2) if role == "tachy" else lab.hair_cut.center(8, 4)

func prepare(role: String) -> void:
	lab.load_actor(role)
	lab.framing(false)
	lab.yaw = deg_to_rad(155.0)
	lab.update_camera()
	lab.choose_tool(4)
	for i in 30: lab._physics_process(DT)

func tips() -> PackedVector3Array:
	var out := PackedVector3Array()
	var wet = lab.water.hair_wet
	for i in wet.lanes.size():
		out.append(lab.hair_cut.center(wet.lanes[i], wet.rows(i) - 1))
	return out

func run_role(role: String) -> void:
	prepare(role)
	for i in 72: lab._physics_process(DT)
	var dry := tips()
	prepare(role)
	var p: Vector2 = lab.camera.unproject_position(hair_point(role))
	var hit: bool = lab.water.press(lab.camera, p)
	check(hit and lab.water._aim.has("lane"), role + " water.press hit hair")
	if not lab.water._aim.has("lane"):
		return
	var lane: int = lab.water._aim.lane
	var wet = lab.water.hair_wet
	for i in 72:
		lab._physics_process(DT)
		if i < 20: check(wet.wet == 0.0, role + " wet before impact")
		check(wet.wet >= 0.0 and wet.wet <= 1.0, role + " wetness remains clamped")
	var soaked := tips()
	if role != "shogun" and lab.actor.hair.ten:
		for ribbon in lab.actor.hair.ten.ribbons:
			var strength: float = wet.strength(ribbon.sid)
			var expected := Vector2.ONE.lerp(ribbon.region,strength)
			for j in ribbon.ids.size():
				var actual: float = ribbon.cloth.solver.get_particle_mass(j)
				var base: float = ribbon.cloth.settings.particleMass if lab.actor.hair.p_inv_mass[ribbon.ids[j]] > 0 and lab.actor.hair.p_max_dist[ribbon.ids[j]] > 0 else 0.0
				check(is_equal_approx(actual,base*expected.x),role+" native particle mass")
			check(is_equal_approx(ribbon.cloth.solver.get_standard_rest_scale(),1.0-0.03*strength),role+" Standard shrink")
			check(ribbon.scale.is_equal_approx(expected),role+" local mass and wind scale")
	var drop := dry[lane].y - soaked[lane].y
	var neighbors := 0
	var convergence := 0.0
	for i in soaked.size():
		if i == lane or wet.strength(i) < 0.1: continue
		neighbors += 1
		convergence += dry[i].distance_to(dry[lane]) - soaked[i].distance_to(soaked[lane])
	print("WET HAIR ", role, " lane=", lane, " wet=", wet.wet, " drop=", drop, " nearby=", neighbors, " convergence=", convergence)
	check(wet.wet == 1.0, role + " saturated")
	check(drop > 0.001, role + " tip drooped vs dry motion")
	check(neighbors > 0 and convergence > 0.0, role + " wet strands gathered")
	lab.water.held = false
	lab.paused = true
	for i in 15: lab._physics_process(DT)
	check(tips() == soaked and wet.wet == 1.0, role + " pause")
	lab.paused = false
	for i in 240: lab._physics_process(DT)
	check(wet.wet == 1.0, role + " four-second hold")
	for i in 90: lab._physics_process(DT)
	check(wet.wet > 0.0 and wet.wet < 1.0, role + " still wet after five seconds")
	for i in 300: lab._physics_process(DT)
	check(wet.wet == 0.0, role + " dried after last impact")
	if role != "shogun" and lab.actor.hair.ten:
		for ribbon in lab.actor.hair.ten.ribbons:
			check(ribbon.scale == Vector2.ONE,role+" dry scales")
	wet.soak(lane, 1)
	check(wet.wet > 0.0 and wet.wet < 1.0, role + " single spray")
	lab.reset()
	check(wet.wet == 0.0, role + " reset clears hair wetness")

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	root.size = Vector2i(1440, 900)
	lab = Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.set_process_unhandled_input(false)
	await process_frame
	for role in ["tachy","eve","shogun"]:
		run_role(role)
		if role != "shogun": check(lab.actor.hair.ten != null,role+" TEN solver active")
	print("WET HAIR errors=", errors)
	quit(1 if errors else 0)
