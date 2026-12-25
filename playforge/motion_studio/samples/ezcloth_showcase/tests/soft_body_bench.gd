extends SceneTree

const Scene = preload("res://demo/cutting_lab.tscn")
const Idle = preload("res://scripts/cutting_idle.gd")
const Dynamics = preload("res://scripts/chest_dynamics.gd")
const DT := 1.0 / 60.0
const MASKS := [0, 1, 2, 4, 3, 7]
const FULL_RUNS := 5
const FULL_FRAMES := 300 # One complete five-second arm-fold cycle.
const WARMUP_FRAMES := 30

var lab
var failures := 0
var frames_per_run := FULL_FRAMES
var runs := FULL_RUNS
var report := {}
var reset_points := {}

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.has("--short"):
		runs = 1
		frames_per_run = 120
	var output := "user://soft-body-bench.json"
	for arg in args:
		if arg.begins_with("--output="):
			output = arg.trim_prefix("--output=")

	lab = Scene.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.hud.hide()
	await process_frame

	for role in ["eve", "tachy"]:
		if lab.role != role:
			lab.load_actor(role)
			await process_frame
		check(lab.set_chest_mode("C"), role + " COMBINED setup")
		if not lab.dynamics or lab.dynamics.patches.is_empty():
			check(false, role + " COMBINED surface patch missing")
			continue
		check(lab.dynamics.mode == Dynamics.Mode.COMBINED, role + " COMBINED mode active")

		if args.has("--paired"):
			_paired(role)
			continue
		var rows := {}
		for mask in MASKS:
			rows[mask] = _new_row()
		for run in runs:
			# Rotate the sweep on each repetition to reduce mask-order bias.
			for slot in MASKS.size():
				var mask: int = MASKS[(slot + run) % MASKS.size()]
				if not _replay(role, mask, run, rows[mask]):
					continue
		for mask in MASKS:
			var row: Dictionary = rows[mask]
			_finish_row(row)
			report[role + ":" + str(mask)] = row
			print("SOFT_BODY_BENCH role=", role, " mask=", mask, " ", JSON.stringify(row))

	var file := FileAccess.open(output, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify({
			"dt": DT,
			"framesPerRun": frames_per_run,
			"warmupFrames": WARMUP_FRAMES,
			"runs": runs,
			"masks": MASKS,
			"cpu": OS.get_processor_name(),
			"godot": Engine.get_version_info().string,
			"timing": "60 Hz frame, sum of both 120 Hz COMBINED passes, pooled p95",
			"paired": args.has("--paired"),
			"surfaceDisplacement": "mean and peak distance in metres from each patch point to its animated input-bone rest point",
			"physics": report,
		}, "\t"))
		file.close()
		print("SOFT_BODY_BENCH output=", output)
	else:
		check(false, "could not write " + output)
	print("SOFT_BODY_BENCH failures=", failures)
	quit(1 if failures else 0)

func _new_row() -> Dictionary:
	return {
		"samplesUs": [], "postVolumePeak": 0.0, "postStrainPeak": 0.0,
		"runMeanUs": [],
		"displacementSum": 0.0,
		"displacementSamples": 0,
		"displacementPeak": 0.0,
		"volumeErrorPeak": 0.0,
		"maxStrainPeak": 0.0,
		"regions": -1,
		"finite": true,
	}

func _replay(role: String, mask: int, run: int, row: Dictionary) -> bool:
	# set_soft_mask rebuilds/resets the soft-body solver; replay starts from the
	# same animation timestamp and arm-fold clip for every mask and repetition.
	if not lab.set_soft_mask(mask):
		check(false, role + " rejected soft mask " + str(mask))
		return false
	check(lab.soft_mask == mask, role + " soft mask mismatch " + str(mask))
	lab.idle.set_clip(Idle.ARM_FOLD)
	lab.elapsed = 0.0
	lab.pose(0.0)
	var reset_surface: PackedVector3Array = lab.dynamics.patches[0].points
	var reset_key := role + ":" + str(mask)
	if not reset_points.has(reset_key):
		reset_points[reset_key] = reset_surface.duplicate()
	else:
		var expected: PackedVector3Array = reset_points[reset_key]
		check(reset_surface.size() == expected.size(), role + " reset surface size changed")
		for i in mini(reset_surface.size(), expected.size()):
			check(reset_surface[i].distance_to(expected[i]) < 0.00001,
				"%s mask=%d run=%d did not reset surface point %d" % [role, mask, run, i])
	for frame in WARMUP_FRAMES:
		lab.pose(DT)

	var reference: PackedVector3Array = lab.dynamics.rest.duplicate()
	if mask & 1:
		for i in reference.size():
			reference[i].y += 0.003 * Dynamics.WEIGHTS[i]
	var faces := Dynamics.Cloth.grid_indices(3, 4)
	var shell := _shell(reference, faces)
	var v0 := _six_volume(shell, faces)
	check(absf(v0) > 1e-9, "degenerate reference volume")
	var timings: Array = []
	for frame in frames_per_run:
		lab.pose(DT)
		var dynamics = lab.dynamics
		var live = lab.chest_profile.live
		var elapsed_us: int = live.times[(live.cursor + live.times.size() - 1) % live.times.size()]
		check(elapsed_us > 0, "%s mask=%d run=%d frame=%d missing timing" % [role, mask, run, frame])
		timings.append(elapsed_us)
		var patch = dynamics.patches[0]
		var points: PackedVector3Array = patch.points
		check(points.size() == dynamics.rest.size() * 2, "%s mask=%d patch point count" % [role, mask])
		if points.size() != dynamics.rest.size() * 2:
			continue
		for side in 2:
			for point_id in dynamics.rest.size():
				var actual: Vector3 = points[side * dynamics.rest.size() + point_id]
				var animated: Vector3 = dynamics._inputs[side] * dynamics.rest[point_id]
				if not actual.is_finite():
					row.finite = false
					continue
				var displacement := actual.distance_to(animated)
				row.displacementSum += displacement
				row.displacementSamples += 1
				row.displacementPeak = maxf(row.displacementPeak, displacement)
		# Independent post-contact measurements, outside the timed solver.
		# The first three pinned vertices span the local XZ plane.
		for side in 2:
			var j := side * 12
			var x := (points[j+2] - points[j]).normalized()
			var z := (points[j+1] - points[j]).normalized()
			var y := z.cross(x).normalized()
			var inv := Basis(x, y, x.cross(y)).transposed()
			for k in 12:
				shell[k] = inv * (points[j+k] - points[j]) + reference[0]
			row.postVolumePeak = maxf(row.postVolumePeak, absf(_six_volume(shell, faces) / v0 - 1.0))
			for k in range(0, faces.size(), 3):
				for e in 3:
					var a := faces[k+e]
					var b := faces[k+(e+1)%3]
					var strain := shell[a].distance_to(shell[b]) / reference[a].distance_to(reference[b]) - 1.0
					row.postStrainPeak = maxf(row.postStrainPeak, strain)
		var stats: Dictionary = patch.solver.get_soft_body_stats()
		check(int(stats.get("mask", -1)) == mask, "%s mask=%d stats mask mismatch: %s" % [role, mask, str(stats)])
		var regions := int(stats.get("regions", -1))
		check(regions == (2 if mask & 4 else 0), "invalid volume region count")
		if row.regions == -1:
			row.regions = regions
		else:
			check(row.regions == regions, "%s mask=%d region count changed" % [role, mask])
		var volume_error := float(stats.get("volumeError", 0.0))
		var max_strain := float(stats.get("maxStrain", 0.0))
		check(is_finite(volume_error) and is_finite(max_strain), "%s mask=%d non-finite soft-body stats" % [role, mask])
		row.volumeErrorPeak = maxf(row.volumeErrorPeak, absf(volume_error))
		row.maxStrainPeak = maxf(row.maxStrainPeak, max_strain)
	row.samplesUs.append_array(timings)
	check(row.finite, "%s mask=%d non-finite surface point" % [role, mask])
	var run_sum := 0.0
	for sample in timings:
		run_sum += float(sample)
	row.runMeanUs.append(run_sum / maxf(1.0, float(timings.size())))
	return true

func _finish_row(row: Dictionary) -> void:
	var samples: Array = row.samplesUs
	var ordered := samples.duplicate()
	ordered.sort()
	var total := 0.0
	for sample in samples:
		total += float(sample)
	row["meanUs"] = total / maxf(1.0, float(samples.size()))
	row["p95Us"] = float(ordered[ceili(ordered.size() * 0.95) - 1]) if not ordered.is_empty() else 0.0
	row["surfaceDisplacementMean"] = row.displacementSum / maxf(1.0, float(row.displacementSamples))
	row.erase("samplesUs")
	row.erase("displacementSum")
	row.erase("displacementSamples")


# Independently close the 3 x 4 grid with a 30 mm backing and side walls.
func _shell(rest: PackedVector3Array, faces: PackedInt32Array) -> PackedVector3Array:
	var points := rest.duplicate()
	points.resize(24)
	for k in range(0, faces.size(), 3):
		var a := faces[k]
		var b := faces[k+1]
		var c := faces[k+2]
		var n := (rest[b]-rest[a]).cross(rest[c]-rest[a])
		for v in [a,b,c]:
			points[12+v] += n
	for i in 12:
		points[i+12] = rest[i] - points[i+12].normalized() * 0.03
	return points

func _six_volume(p: PackedVector3Array, faces: PackedInt32Array) -> float:
	var v := 0.0
	for k in range(0, faces.size(), 3):
		var a := faces[k]
		var b := faces[k+1]
		var c := faces[k+2]
		v += p[a].dot(p[b].cross(p[c])) - p[a+12].dot(p[b+12].cross(p[c+12]))
	const RIM := [0,1,2,5,8,11,10,9,6,3,0]
	for k in 10:
		var a: int = RIM[k]
		var b: int = RIM[k+1]
		v += p[b].dot(p[a].cross(p[a+12]) + p[a+12].cross(p[b+12]))
	return v


# Cycle the execution order for every shared animation sample. This controls
# for varying machine load and for the first reader of a dirty skeleton.
func _paired(role: String) -> void:
	var times := {}
	var native := {}
	for mask in MASKS:
		times[mask] = []
		native[mask] = []
	lab.dynamics.restore()
	lab.idle.set_clip(Idle.ARM_FOLD)
	for run in runs:
		var probes := {}
		lab.idle.sample(0.0)
		for mask in MASKS:
			var probe := Dynamics.new()
			if not probe.setup(lab.actor.rig, role, Dynamics.Mode.COMBINED, mask):
				check(false, "paired setup")
				return
			probes[mask] = probe
			check(probe.step(true), "reset")
			probe.restore()
		var t := 0.0
		for frame in WARMUP_FRAMES + frames_per_run:
			var cost := [0,0,0,0,0,0]
			var patch_ns := [0,0,0,0,0,0]
			for sub in 2:
				t += Dynamics.DT
				lab.idle.sample(t)
				for slot in MASKS.size():
					var i := (slot + frame + sub + run) % MASKS.size()
					var probe = probes[MASKS[i]]
					check(probe.step(false), "paired step")
					cost[i] += probe.last_step_us
					patch_ns[i] += probe.patches[0].solver.read_last_advance_ns()
					probe.restore()
			if frame >= WARMUP_FRAMES:
				for i in MASKS.size():
					times[MASKS[i]].append(cost[i])
					native[MASKS[i]].append(patch_ns[i] * 0.001)
	for mask in MASKS:
		var result := {"chest": _summary(times[mask]), "patch": _summary(native[mask])}
		report[role + ":" + str(mask)] = result
		print("PAIRED ", role, " ", mask, " ", JSON.stringify(result))

func _summary(values: Array) -> Dictionary:
	values.sort()
	var total := 0.0
	for v in values:
		total += v
	return {"meanUs": total / values.size(), "p95Us": values[ceili(values.size()*0.95)-1],
		"medianUs": values[values.size()/2], "n": values.size()}
