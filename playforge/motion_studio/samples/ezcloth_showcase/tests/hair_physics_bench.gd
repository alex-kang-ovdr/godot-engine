extends SceneTree

const Lab = preload("res://demo/cutting_lab.tscn")
const DT := 1.0 / 60.0
const WARMUP := 60
const FRAMES := 240

var lab
var errors := 0

func check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		errors += 1

func pose_at(frame: int) -> Transform3D:
	var t := float(frame) * DT
	var origin := Vector3(0.035 * sin(t * 1.7), 0.018 * sin(t * 2.3), 0.025 * cos(t * 1.3))
	var basis := Basis(Vector3.UP, 0.12 * sin(t * 1.1)) * Basis(Vector3.RIGHT, 0.045 * cos(t * 1.9))
	return Transform3D(basis, origin)

func reset_hair(hair, start_frame: int) -> void:
	hair.reset_state()
	hair._clock = float(start_frame) * DT
	hair.previous = pose_at(start_frame)
	hair.fresh = true
	hair.last_speed = Vector3.ZERO
	hair.last_wind_vec = Vector3.ZERO
	hair.set_wind_angles(27.0, 8.0)
	hair.params.wind_strength = 0.32
	hair.params.wind_gust = 0.18
	hair.params.wind_freq = 3.1

func run_case(role: String) -> void:
	if lab.role != role:
		lab.load_actor(role)
	var hair = lab.actor.hair
	check(hair != null, role + " hair exists")
	if hair == null:
		return
	check(hair.ten != null,role+" EzCloth setup")
	if not hair.ten: return
	reset_hair(hair, 0)
	for i in WARMUP:
		hair.tick(pose_at(i), DT)
	var ticks_before: int = hair.ten.ticks
	var initial: PackedVector3Array = hair.p_pos.duplicate()
	var samples := PackedInt64Array()
	var finite := true
	var total_displacement := 0.0
	for i in FRAMES:
		var frame := WARMUP + i
		var head := pose_at(frame)
		var started := Time.get_ticks_usec()
		hair.tick(head, DT)
		samples.append(Time.get_ticks_usec() - started)
		for p in hair.p_pos.size():
			var pos: Vector3 = hair.p_pos[p]
			if not is_finite(pos.x) or not is_finite(pos.y) or not is_finite(pos.z):
				finite = false
			total_displacement += pos.distance_to(initial[p])
	check(hair.ten != null, role + " solver stayed active")
	if hair.ten: check(hair.ten.ticks-ticks_before == FRAMES, role+" 60Hz tick count")
	check(finite, role + " hair positions remain finite")
	var ordered := samples.duplicate()
	ordered.sort()
	var sum := 0.0
	for value in samples:
		sum += float(value)
	var mean_us := sum / float(samples.size())
	var p50_us := float(ordered[int((samples.size() - 1) * 0.50)])
	var p95_us := float(ordered[int((samples.size() - 1) * 0.95)])
	print("HAIR BENCH role=", role, " mode=", "EzCloth60",
		" mean_us=", mean_us, " p50_us=", p50_us, " p95_us=", p95_us,
		" displacement_mean=", total_displacement / float(samples.size() * hair.p_pos.size()),
		" finite=", finite)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	root.size = Vector2i(1440, 900)
	lab = Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.set_process_unhandled_input(false)
	await process_frame
	for role in ["eve", "tachy"]:
		for repeat in 3:
			run_case(role)
	print("HAIR PHYSICS BENCH errors=", errors)
	quit(1 if errors else 0)
