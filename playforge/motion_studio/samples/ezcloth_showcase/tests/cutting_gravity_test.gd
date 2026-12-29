extends SceneTree

const Scene = preload("res://demo/cutting_lab.tscn")
var failed := false

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true

func _run() -> void:
	var pack := OS.get_environment("SHOGUN_PCK")
	if not pack.is_empty() and not ProjectSettings.load_resource_pack(pack, false):
		push_error("Failed loading SHOGUN_PCK")
		quit(1)
		return
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	lab.set_wind([0, 0, 0, 0, 1])
	lab.gizmo("gravity_scale", 2.0)
	for direction in [4, 5]:
		lab.gizmo("gravity_dir", float(direction))
		var expected := Vector3(0, 0, 2 if direction == 4 else -2)
		check(lab.actor.hair.gravity_vector == expected and lab.tie.gravity_vector == expected, "front/back gravity for hair and tie")
	var tips := PackedVector3Array()
	for direction in [2, 3]:
		lab.gizmo("gravity_dir", float(direction))
		lab.elapsed = 0
		lab.reset()
		for i in 45:
			lab._physics_process(1.0 / 60.0)
		tips.append(lab.tie._pieces[0].pos[-1])
	print("Tie tips left/right ", tips)
	check(tips[1].x > tips[0].x + 0.001, "tie force direction")
	lab.set_turn(90.0)
	for role in ["tachy", "shogun"]:
		lab.load_actor(role)
		await process_frame
		await process_frame
		check(lab.role == role and lab.hair_cut.gravity_vector == Vector3.RIGHT * 2, "switch " + role)
	lab.set_wind([0, 0, 0, 0, 1])
	# Shogun solves in stage space. Gravity and wind are already world vectors.
	check(is_equal_approx(lab.turntable.rotation_degrees.y,90.0),"rotated stage fixture")
	for scale in [0.0, 0.5, 2.0]:
		lab.gizmo("gravity_scale", scale)
		lab.pose(1.0 / 60.0)
		var world: Vector3 = lab.actor.model.cloak_cloth.acceleration
		print("Shogun world acceleration ", world)
		check(world.is_equal_approx(Vector3.RIGHT * scale * 9.81), "cloak gravity at %s" % scale)
	for direction in [4, 5]:
		lab.gizmo("gravity_dir", float(direction))
		lab.pose(1.0 / 60.0)
		var world: Vector3 = lab.actor.model.cloak_cloth.acceleration
		print("Shogun world Z direction ", direction, " ", world)
		check(world.is_equal_approx(Vector3(0, 0, 19.62 if direction == 4 else -19.62)), "front/back gravity")
	lab.set_wind([2, -90, 0, 0.5, TAU / 4.0])
	var peak: Vector3 = lab.actor.compute_wind(1.0)
	var trough: Vector3 = lab.actor.compute_wind(3.0)
	check(peak.normalized().is_equal_approx(Vector3.FORWARD) and peak.length() > trough.length(), "wind direction and period")
	print("FAIL" if failed else "PASS cutting gravity")
	quit(int(failed))
