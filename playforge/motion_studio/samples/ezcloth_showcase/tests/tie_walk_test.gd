extends SceneTree

const Lab = preload("res://demo/cutting_lab.tscn")
const DT := 1.0 / 60.0

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var lab = Lab.instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("eve")
	for i in lab.idle.WALK: lab.gizmo("motion")
	if lab.idle.CLIP_LABELS[lab.idle.clip_index] != "걷기" or not lab.tie.available:
		quit(1)
		return
	var previous := PackedVector3Array()
	var older := PackedVector3Array()
	var squared := 0.0
	var peak := 0.0
	var count := 0
	for frame in 720:
		if frame == 360: lab.set_wind([0,0,0,0,1])
		lab.pose(DT)
		lab.tie.advance(DT)
		var cloth = lab.tie.ten
		if not cloth or not cloth.solver.get_collision_set():
			quit(1)
			return
		var points: PackedVector3Array = cloth.points
		# Measure local changes in frame displacement, ignoring startup after each wind change.
		if frame % 360 >= 32:
			for i in range(3,points.size()):
				var delta := (points[i] - 2.0 * previous[i] + older[i]).length() * 1000
				squared += delta * delta
				count += 1
				if i >= 12 and i < 27: peak = maxf(peak,delta)
		older = previous
		previous = points
	var rms := sqrt(squared / max(1,count))
	print("WALK tie RMS mm=", rms, " middle peak mm=", peak)
	quit(0 if count > 0 and rms < 3.0 and peak < 15.0 else 1)
