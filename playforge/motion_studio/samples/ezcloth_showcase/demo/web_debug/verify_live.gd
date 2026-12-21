extends SceneTree

# Run with -- <live input folder> <reference capture folder>. Reference
# frames are read only by this test, never passed to the live solver.
const Live = preload("live_solver.gd")
const IDS = ["sparrow_rogue", "countess_shogun", "countess_default", "gideon_default",
	"sparrow_default", "ten_02", "ten_03"]
const EPS_M := 0.000001
const PROBE_FRAMES := 60

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		push_error("Expected live input and reference capture directories")
		quit(1)
		return
	var failures := 0
	for id in IDS:
		var solver := Live.new()
		if not solver.configure(id, args[0]):
			push_error("Failed to configure " + id)
			quit(1)
			return
		var lengths := Live.lengths(solver.model)
		for clip in lengths.size():
			var name := "%s-%d" % [id, clip]
			var path := args[1].path_join(name + ".bin")
			var data: Variant = bytes_to_var(FileAccess.get_file_as_bytes(path))
			if not data is Dictionary or not data.get("frames") is Array or data.frames.size() != lengths[clip]:
				push_error("Missing or invalid reference " + path)
				quit(1)
				return
			if not _check_clip(solver, name, clip, data.frames):
				failures += 1
	print("LIVE_VERIFY clips=", IDS.size() * 3, " failures=", failures)
	quit(1 if failures else 0)

func _check_clip(solver: Live, name: String, clip: int, reference: Array) -> bool:
	var baseline := Vector2.ZERO
	var wind := Vector2.ZERO
	var reset := Vector2.ZERO
	# First play the complete clip. Then switch on wind during motion, and
	# finally reset the same solver so lingering velocity would be observable.
	for pass_id in 3:
		solver.wind = Vector3.ZERO
		var count := reference.size() if pass_id == 0 else mini(PROBE_FRAMES, reference.size())
		for f in count:
			if pass_id == 1 and f == mini(8, count / 2):
				solver.wind = Vector3(12.0, 1.5, -4.0)
			var frame: Dictionary = solver.step(clip, f, f == 0)
			var under_wind := pass_id == 1 and f >= mini(8, count / 2)
			var delta := _error(frame, reference[f], not under_wind)
			if not delta.is_finite():
				push_error("%s pass=%d frame=%d invalid geometry or timing" % [name, pass_id, f])
				solver.wind = Vector3.ZERO
				return false
			if pass_id == 0:
				baseline = baseline.max(delta)
			elif under_wind:
				wind = wind.max(delta)
			else:
				reset = reset.max(delta)
	var matches := maxf(baseline.x, baseline.y) <= EPS_M and maxf(reset.x, reset.y) <= EPS_M
	var responds := wind.x > EPS_M and wind.y > EPS_M
	print("PASS " if matches and responds else "FAIL ", name, " frames=", reference.size(),
		" max_mm(sim,cloth)=", baseline * 1000, " reset_mm=", reset * 1000, " wind_mm=", wind * 1000)
	return matches and responds

func _error(frame: Dictionary, ref: Dictionary, check_skin: bool) -> Vector2:
	if not frame.has_all(["skin", "sim", "cloth", "us"]) or not is_finite(frame.us) or frame.us < 0:
		return Vector2.INF
	if frame.skin.size() != ref.skin.size() or frame.cloth.size() != ref.cloth.size() or frame.cloth.is_empty():
		return Vector2.INF
	for i in frame.skin.size():
		var pose: Transform3D = frame.skin[i]
		if not pose.is_finite() or (check_skin and not pose.is_equal_approx(ref.skin[i])):
			return Vector2.INF
	var sim := _max_distance(frame.sim, ref.sim)
	var cloth := 0.0
	for i in frame.cloth.size():
		cloth = maxf(cloth, _max_distance(frame.cloth[i], ref.cloth[i]))
	return Vector2(sim, cloth)

func _max_distance(a: PackedVector3Array, b: PackedVector3Array) -> float:
	if a.size() != b.size() or a.is_empty():
		return INF
	var peak := 0.0
	for i in a.size():
		var d := a[i].distance_squared_to(b[i])
		if not is_finite(d):
			return INF
		peak = maxf(peak, d)
	return sqrt(peak)
