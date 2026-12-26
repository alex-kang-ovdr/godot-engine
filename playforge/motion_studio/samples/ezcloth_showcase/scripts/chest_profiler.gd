extends RefCounted

const Dynamics = preload("res://scripts/chest_dynamics.gd")
const MODES := {"A": Dynamics.Mode.DYNAMIC, "B": Dynamics.Mode.BONE, "C": Dynamics.Mode.COMBINED, "D": Dynamics.Mode.COMBINED, "E": Dynamics.Mode.COMBINED}
const WARMUP := 30
const LENGTH := 180
const WINDOW := 120

class Samples:
	var mode: String
	var times := PackedInt64Array()
	var peaks := PackedFloat32Array()
	var cursor := 0
	var frame_us := 0
	var frame_peak := 0.0

	func _init(key: String) -> void:
		mode = key

	func record(solver) -> void:
		frame_us += solver.last_step_us
		frame_peak = maxf(frame_peak, maxf(solver.offsets[0].length(), solver.offsets[1].length()) * 1000.0)

	func close(limit: int, keep: bool) -> void:
		if keep:
			if times.size() < limit:
				times.append(frame_us)
				peaks.append(frame_peak)
			else:
				times[cursor] = frame_us
				peaks[cursor] = frame_peak
				cursor = (cursor + 1) % limit
		frame_us = 0
		frame_peak = 0.0

	func report() -> Dictionary:
		var n := times.size()
		var total := 0
		for value in times:
			total += value
		var peak := 0.0
		for value in peaks:
			peak = maxf(peak, value)
		var sorted := times.duplicate()
		sorted.sort()
		return {"mode": mode, "n": n, "mean_ms": total / (1000.0 * maxi(n, 1)),
			"p95_ms": sorted[ceili(n * 0.95) - 1] * 0.001 if n else 0.0,
			"peak_mm": peak}

var live := Samples.new("B")
var status := "idle"
var pair := "AB"
var rows := []
var frame := 0
var _probes := []
var _samples := []

func reset(mode: String) -> void:
	stop("idle")
	live = Samples.new(mode)
	rows.clear()
	frame = 0

func stop(reason := "cancelled") -> void:
	status = reason
	_probes.clear()
	_samples.clear()

func start(rig: Skeleton3D, role: String, requested: String) -> bool:
	if requested not in ["AB", "BC"] or role not in ["eve", "tachy"]:
		return false
	reset(live.mode)
	pair = requested
	for key in pair:
		var probe := Dynamics.new()
		if not probe.setup(rig, role, MODES[key]):
			stop("error")
			return false
		_probes.append(probe)
		_samples.append(Samples.new(key))
	status = "running"
	return true

# Both independent solvers see the same sampled rig. Restore it immediately
# between probes, before the selected visible solver writes its result.
func compare(substep: int) -> void:
	for j in 2:
		var i := (frame + j) % 2
		var probe = _probes[i]
		var ok: bool = probe.step(frame == 0 and substep == 0)
		probe.restore()
		if not ok:
			stop("error")
			return
		_samples[i].record(probe)

func end_frame() -> void:
	live.close(WINDOW, true)
	if status != "running":
		return
	for samples in _samples:
		samples.close(LENGTH, frame >= WARMUP)
	frame += 1
	if frame == WARMUP + LENGTH:
		for samples in _samples:
			rows.append(samples.report())
		stop("complete")

func snapshot() -> Dictionary:
	return {"status": status, "pair": pair, "live": live.report(), "rows": rows,
		"progress": float(frame) / (WARMUP + LENGTH)}
