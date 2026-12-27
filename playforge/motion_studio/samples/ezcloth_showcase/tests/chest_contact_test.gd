extends SceneTree

const Scene = preload("res://demo/cutting_lab.tscn")
const DT := 1.0 / 60
var failed := false

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failed = true

func run() -> void:
	root.size = Vector2i(960, 760)
	var lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.set_turn(63.0)
	var initial: Transform3D = lab.actor.transform
	var axes := [Vector3.DOWN, Vector3.UP, Vector3.LEFT, Vector3.RIGHT, Vector3.BACK, Vector3.FORWARD]
	lab.gizmo("gravity_scale", 2.5)
	for i in axes.size():
		lab.gizmo("gravity_dir", float(i))
		for system in [lab.actor.hair, lab.tie, lab.dynamics, lab.hair_cut]:
			check(system.gravity_vector == axes[i] * 2.0, "gravity axis %d" % i)
		lab._physics_process(DT)
		check(lab.actor.transform.is_equal_approx(initial), "gravity rotated actor")
	lab.gizmo("gravity_scale", 0.0)
	check(lab.tie.gravity_vector == Vector3.ZERO, "zero gravity")
	lab.gizmo("home")
	check(lab.actor.transform.is_equal_approx(Transform3D.IDENTITY), "yaw reset %s" % lab.actor.transform)
	check(lab.actor.hair.gravity_vector == Vector3.DOWN, "gravity reset %s" % lab.actor.hair.gravity_vector)
	for speed in [0.0, 0.25, 0.5, 0.75, 1.0, 1.5]:
		lab.gizmo("speed", speed)
		var start: float = lab.elapsed
		for k in 12:
			lab._physics_process(DT)
		check(absf(lab.elapsed - start - 12 * DT * speed) < 0.00001, "wrong time scale")
	lab.gizmo("speed", 2.0)
	check(lab.playback_rate == 1.5, "removed 2x preset")
	lab.gizmo("home")
	check(lab.playback_rate == 1.0, "speed reset")
	for role in ["tachy", "eve"]:
		if lab.role != role:
			lab.load_actor(role)
		lab.yaw = -0.5
		lab.height = 1.31
		lab.span = 0.72
		lab.update_camera()
		lab.camera.h_offset = 0
		var d = lab.dynamics
		for side in 2:
			for tool in [5, 3]:
				lab.elapsed = 0.0
				lab.pose(0.0)
				var input: Transform3D = d._inputs[side]
				var p: Vector2 = lab.camera.unproject_position(input * Vector3(0.022 if side == 0 else -0.022, 0, 0.105))
				# Aim at flexible fabric, clear of Eve's armor trim.
				if role == "eve" and side == 0 and tool == 3:
					p = lab.camera.unproject_position(input * Vector3(0.0, -0.018, 0.105))
				var before: float = lab.elapsed
				lab.choose_tool(tool)
				lab.begin_press(p)
				if tool == 3:
					check(lab.pull_target() == "suit", role + " pull hit " + lab.pull_target())
					lab.move_press(p + Vector2(75, -36))
				for k in 20:
					lab._physics_process(DT)
				check(lab.elapsed == before, "animation advanced while picking")
				check(d._inputs[side].origin.distance_to(input.origin) < 0.00001, "contact translated the native animation input")
				print(role, " tool=",tool," side=",side," tip_mm=",d.offsets[side].length()*1000)
				check(d.offsets[side].is_finite() and d.offsets[side].length() > 0.0001 and d.offsets[side].length() <= d.profile.travel + 0.0001, "contact travel")
				lab.release_press()
				check(not lab.pressure.held and not lab.pull.held, "contact release retained input")
		lab.choose_tool(5)
		lab.begin_press(lab.camera.unproject_position(d._inputs[0] * Vector3(-0.04, -0.19, 0.04)))
		for k in 15:
			lab._physics_process(DT)
		check(lab.pressure.depth > 0.01 and lab.pressure.contact_pins.all(func(pin): return pin[0] not in d.tips), "abdomen isolation")
		lab.release_press()
	print("FAIL" if failed else "PASS chest contact")
	quit(1 if failed else 0)
