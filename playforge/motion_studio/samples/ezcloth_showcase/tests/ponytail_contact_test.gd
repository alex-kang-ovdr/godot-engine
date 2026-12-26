extends SceneTree

const Lab = preload("res://demo/cutting_lab.tscn")
const DT := 1.0 / 60.0

var failed := false

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	# Exercise both the showcase default and real time against the same limits.
	for rate in [0.75, 1.0]:
		run_contact(rate)
	quit(int(failed))

func run_contact(rate: float) -> void:
	seed(4781)
	var lab = Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] in ["legacy", "history", "edge1", "edge", "triangle"]:
		lab.contact_mode = args[0]
	elif lab.contact_mode != "edge":
		push_error("Expected Edge as the default ponytail preset")
		failed = true
	lab.load_actor("eve")
	lab.actor.hair.ten.slow_motion_factor = rate
	for ribbon in lab.actor.hair.ten.ribbons:
		ribbon.cloth.solver.slow_motion_factor = rate
	lab.set_wind([0, 0, 0, 0, 1])
	lab.pose(0.0)
	var hair = lab.actor.hair
	var head: Transform3D = hair.rig.global_transform * hair.rig.get_bone_global_pose(hair.head_bone)
	hair.reset_state()
	var d = lab.dynamics
	hair.ten.update_body(hair.rig, head, d.arm_poses)
	print("CONTACT_SETUP chains=", hair.ponytail_chain_count(), " shapes=", hair.ten.tail_shapes.size(), " fixed_hz=60 wind=0 slomo=", rate)
	for ribbon in hair.ten.ribbons:
		if ribbon.cloth.solver.slow_motion_factor != rate:
			push_error("Incorrect solver time scale")
			failed = true
	var peak_step := 0.0
	var peak_accel := 0.0
	var root_mm := 0.0
	var release_count := 0
	var slide_speed := 0.0
	var descent := 0.0
	var jitter_sq := 0.0
	var release_jitter_sq := 0.0
	var settled_count := 0
	var last: PackedVector3Array = hair.p_pos.duplicate()
	var velocity := PackedVector3Array()
	velocity.resize(last.size())
	# Press the free ends against the back, then release down the body.
	# Keep the animation, wind and head frame fixed for both intervals.
	var hits := 0
	var pinches := 0
	var elapsed_us := 0
	for frame in 240:
		hair.gravity_vector = Vector3.BACK if frame < 120 else Vector3.DOWN
		lab._step_chest(0.0, false)
		var start := Time.get_ticks_usec()
		hair.tick(head, DT)
		elapsed_us += Time.get_ticks_usec() - start
		for ribbon in hair.ten.ribbons:
			if ribbon.zone != hair.Zone.PONYTAIL: continue
			var stats: Dictionary = ribbon.cloth.solver.get_collision_stats()
			hits += int(stats.virtual_contacts)
			pinches += int(stats.pinched_particles)
			var states: PackedByteArray = ribbon.cloth.solver.read_particle_states()
			if states.size() != ribbon.ids.size():
				push_error("Missing contact states")
				failed = true
				lab.free()
				return
			for j in range(2, states.size()):
				var id: int = ribbon.ids[j]
				var v: Vector3 = head.basis * (hair.p_pos[id] - last[id]) / DT
				var change := v - velocity[id]
				velocity[id] = v
				last[id] = hair.p_pos[id]
				if not v.is_finite(): failed = true
				if states[j] != 2: continue
				peak_step = maxf(peak_step, v.length() * DT * 1000.0)
				peak_accel = maxf(peak_accel, change.length() / DT)
				if frame >= 120:
					release_jitter_sq += change.length_squared()
					slide_speed += v.length()
					descent -= v.y
					release_count += 1
				elif frame >= 80:
					jitter_sq += change.length_squared()
					settled_count += 1
		root_mm = maxf(root_mm, hair.ponytail_root_drift_mm())
	var jitter := sqrt(jitter_sq / maxi(1, settled_count)) * DT * 1000.0
	var release_jitter := sqrt(release_jitter_sq / maxi(1, release_count)) * DT * 1000.0
	slide_speed /= maxi(1, release_count)
	descent /= maxi(1, release_count)
	print("CONTACT_MODE ", lab.contact_mode, " mean_us=", elapsed_us/240.0, " virtual_hits=", hits, " pinches=", pinches)
	if lab.contact_mode in ["edge1", "edge", "triangle"] and hits == 0:
		push_error("Missing virtual contacts")
		failed = true
	print("CONTACT_METRICS peak_step_mm=%.3f peak_accel_mps2=%.3f held_jitter_mm=%.4f release_jitter_mm=%.4f slide_mps=%.4f down_mps=%.4f contacts=%d/%d root_mm=%.4f audit=%d" % [
		peak_step, peak_accel, jitter, release_jitter, slide_speed, descent, settled_count, release_count, root_mm, hair.audit_errors()])
	if settled_count < 100 or release_count < 100 or descent <= 0.01 or slide_speed > 0.4:
		push_error("Expected sustained contact and gradual downward motion")
		failed = true
	if peak_step > 60.0 or peak_accel > 170.0 or jitter > 0.75 or release_jitter > 3.0 or root_mm > 0.1 or hair.audit_errors() != 0:
		push_error("Ponytail impact, jitter or pin regression")
		failed = true
	lab.free()
