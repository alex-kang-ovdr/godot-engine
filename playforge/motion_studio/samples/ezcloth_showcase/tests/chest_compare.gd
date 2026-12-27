extends SceneTree

# Fixed 60 Hz actor trajectory, two 120 Hz physics steps per frame.
# Run headless for metrics, or pass -- capture <output> [eve|tachy] for 30 fps frames.
const Scene = preload("res://demo/cutting_lab.tscn")
const FPS := 60
const COUNT := 600
var lab
var output := ""
var render := false
var preview := false
var failed := false
var runs := {}

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	if not ok:
		failed = true
		push_error(label)

func drive(t: float) -> void:
	var vertical := clampf(t / 2.0, 0, 1)
	var lateral := clampf((t - 2.0) / 2.0, 0, 1)
	var turn := clampf((t - 4.0) / 2.0, 0, 1)
	var close := smoothstep(6.0, 7.4, t)
	var repeat := clampf((t - 7.0) / 2.0, 0, 1)
	var y := 0.050 * sin(TAU * 3 * vertical) * sin(PI * vertical)
	var x := 0.055 * sin(TAU * 3 * lateral) * sin(PI * lateral)
	y += 0.028 * sin(TAU * 4 * repeat) * sin(PI * repeat)
	var angle := 38.0 * sin(TAU * turn) * sin(PI * turn) + close * 24.0
	lab.actor.position = Vector3(x, y, 0)
	lab.set_turn(angle)
	lab.height = 1.425 - close * 0.045
	lab.yaw = 0
	lab.span = lerpf(0.86, 0.49, close)
	lab.update_camera()
	lab.camera.h_offset = 0

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	render = "capture" in args or "preview" in args
	preview = "preview" in args
	output = args[1] if args.size() > 1 else OS.get_user_data_dir().path_join("chest_compare")
	DirAccess.make_dir_recursive_absolute(output)
	if render and DisplayServer.get_name() == "headless":
		quit(1)
		return
	lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.set_process_unhandled_input(false)
	lab.hud.hide()
	root.msaa_3d = Viewport.MSAA_2X
	for role in ["eve", "tachy"]:
		if args.size() > 2 and role != args[2]:
			continue
		if lab.role != role:
			lab.load_actor(role)
		for mode in (["A", "B", "C"] if render else ["A", "B", "C", "C", "B", "A"]):
			if args.size() > 3 and mode != args[3]:
				continue
			if render and mode != lab.chest_mode:
				lab.load_actor(role)
			var original_camera := [lab.yaw, lab.height, lab.span, lab.elapsed]
			check(lab.set_chest_mode(mode), "Mode switch failed")
			check(not lab.set_chest_mode("bad") and lab.chest_mode == mode, "Invalid mode accepted")
			check(original_camera == [lab.yaw, lab.height, lab.span, lab.elapsed], "Mode switch moved camera or restarted clip")
			if failed:
				quit(1)
				return
			await _take(role, mode)
			if failed:
				quit(1)
				return
	print("PASS CHEST_COMPARE")
	quit(0)

func _take(role: String, mode: String) -> void:
	var tag := role + "_" + mode
	var d = lab.dynamics
	var directory := output.path_join(tag)
	if render:
		DirAccess.make_dir_recursive_absolute(directory)
	runs[tag] = int(runs.get(tag, 0)) + 1
	var suffix := "" if render else "_%d" % runs[tag]
	var raw := FileAccess.open(output.path_join(tag + suffix + ".csv"), FileAccess.WRITE)
	raw.store_line("frame,us,left_x,left_y,left_z,right_x,right_y,right_z,surface_mm")
	drive(0.0)
	lab.idle.set_clip(0)
	lab.elapsed = 0.0
	lab.pose(0.0)
	check(d.patches.size() == {"A": 2, "B": 0, "C": 1}[mode], "Unexpected particle solver count")
	if render:
		for i in 3:
			await RenderingServer.frame_post_draw
	var times := PackedInt32Array()
	var squared := 0.0
	var peak := 0.0
	var residual := 0.0
	for frame in range(-30, COUNT):
		var total := 0
		for sub in 2:
			var t := (frame + sub * 0.5) / FPS
			drive(maxf(t, 0))
			d.restore()
			# Hold the last pose for a full second to measure residual drift.
			check(lab.idle.sample(minf(t + 0.5, 9.5)), "Motion sampling failed")
			if not d.step(false):
				check(false, "Native solve failed " + tag)
				return
			total += d.last_step_us
		if render:
			lab.actor.hair.tick(lab.actor.rig.global_transform * lab.actor.rig.get_bone_global_pose(lab.actor.hair.head_bone), 1.0 / FPS)
			lab.tie.advance(1.0 / FPS)
		if frame < 0:
			continue
		var left: Vector3 = d.offsets[0] * 1000
		var right: Vector3 = d.offsets[1] * 1000
		var mm := maxf(left.length(), right.length())
		peak = maxf(peak, mm)
		squared += (left.length_squared() + right.length_squared()) * 0.5
		if frame >= COUNT - 12:
			residual = maxf(residual, mm)
		times.append(total)
		raw.store_csv_line([frame,total,left.x,left.y,left.z,right.x,right.y,right.z,d.render_deltas[d.samples[0]].length()*1000 if not d.render_deltas.is_empty() else 0.0])
		if render and frame % 2 == 0 and (not preview or frame in [0, 304, 478]):
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			check(img.save_jpg(directory.path_join("%04d.jpg" % (frame / 2)), 0.96) == OK, "Capture failed")
	raw.close()
	times.sort()
	check(peak > 0.1 and peak <= d.profile.travel * 1000 + 0.01, "Travel outside limits")
	check(d.pin_error < 0.0001 and residual < 0.5, "Pin or settling tolerance exceeded")
	print("CHEST ", tag, " n=", times.size(), " med_us=", times[COUNT / 2], " p95_us=", times[COUNT * 95 / 100],
		" peak_mm=", peak, " rms_mm=", sqrt(squared / COUNT), " settled_mm=", residual, " pin_mm=", d.pin_error * 1000)
