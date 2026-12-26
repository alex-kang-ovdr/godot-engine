extends SceneTree
const DT := 1.0 / 60.0
const RESPONSE_FLOOR_MM := 0.05
const ANIMATION_TOLERANCE_MM := 0.01

func _initialize() -> void:
	run.call_deferred()

func append_points(out: Dictionary, key: String, src: PackedVector3Array) -> void:
	var dst: PackedVector3Array = out[key]
	dst.append_array(src)
	out[key] = dst

func capture(lab) -> Dictionary:
	var actor = lab.actor
	var waist: PackedVector3Array = actor.model.sim_points.duplicate()
	for i in waist.size(): waist[i] -= actor.model.sim_targets[i]
	var out := {"hair": PackedVector3Array(), "armor": PackedVector3Array(),
		"tassel": PackedVector3Array(), "waist": waist,
		"skin": actor.model.skin_xforms.duplicate()}
	for panel in actor.armor.panels:
		var key := str(panel.kind)
		if key in ["hair", "armor", "tassel"]:
			var local: PackedVector3Array = actor.model.skin_xforms[panel.parent].affine_inverse() * panel.points
			for i in local.size(): local[i] -= panel.rest[i]
			append_points(out, key, local)
	return out

func point_delta_mm(a: PackedVector3Array, b: PackedVector3Array) -> float:
	if a.size() != b.size() or a.is_empty(): return -1.0
	var peak := 0.0
	for i in a.size():
		if not a[i].is_finite() or not b[i].is_finite(): return -1.0
		peak = maxf(peak, a[i].distance_to(b[i]) * 1000.0)
	return peak

func animation_delta_mm(a: Array, b: Array) -> float:
	if a.size() != b.size() or a.is_empty(): return -1.0
	var peak := 0.0
	for i in a.size():
		peak = maxf(peak, a[i].origin.distance_to(b[i].origin) * 1000.0)
	return peak

func run() -> void:
	var pack := OS.get_environment("SHOGUN_PCK")
	if pack.is_empty() or not ProjectSettings.load_resource_pack(pack, false):
		push_error("SHOGUN_PCK is required for shogun_turn_test")
		quit(1)
		return
	var lab = preload("res://demo/cutting_lab.tscn").instantiate()
	root.add_child(lab)
	lab.set_physics_process(false)
	lab.load_actor("shogun")
	lab.set_wind([0, 0, 0, 0, 1])
	var baseline: Array[Dictionary] = []
	var turned: Array[Dictionary] = []
	var frozen: Array[Dictionary] = []
	var failed := false

	# Both passes advance the same clip on the same fixed timestamps; turn is the only input difference.
	for pass_index in 3:
		lab.set_turn(175.0)
		lab.actor.reset_sim()
		var samples: Array[Dictionary] = []
		for frame in 181:
			var turn_deg := 175.0 if pass_index != 1 else 175.0 + clampf(float(frame - 59) * 1.5, 0.0, 90.0)
			lab.set_turn(turn_deg)
			if pass_index == 2:
				if not lab.actor.step_sim(0.0,Vector3.ZERO,false): failed = true
			else: lab.pose(DT)
			var sample := capture(lab)
			if sample.waist.is_empty() or sample.skin.is_empty(): failed = true
			samples.append(sample)
		if pass_index == 0: baseline = samples
		elif pass_index == 1: turned = samples
		else: frozen = samples

	if baseline.size() != turned.size():
		push_error("Shogun turn pass sample count mismatch")
		quit(1)
		return
	var groups := ["hair", "armor", "tassel", "waist"]
	for group in groups:
		var peak := 0.0
		var motion := 0.0
		var settled := 0.0
		for frame in baseline.size():
			var moving := point_delta_mm(baseline[frame][group], frozen[frame][group])
			if moving < 0: failed = true
			motion = maxf(motion,moving)
			var delta := point_delta_mm(baseline[frame][group], turned[frame][group])
			if delta < 0.0:
				failed = true
			else:
				peak = maxf(peak, delta)
				if frame >= 165: settled = maxf(settled,delta)
		print("SHOGUN_TURN group=", group, " turn_mm=", peak," motion_mm=",motion," settled_mm=",settled)
		if group == "waist" and (peak > 170.0 or settled > 75.0): failed = true
		if peak < RESPONSE_FLOOR_MM or motion < RESPONSE_FLOOR_MM: failed = true

	var anim_peak := 0.0
	for frame in baseline.size():
		var delta := animation_delta_mm(baseline[frame].skin, turned[frame].skin)
		if delta < 0.0: failed = true
		else: anim_peak = maxf(anim_peak, delta)
	print("SHOGUN_TURN animation_skin_peak_mm=", anim_peak)
	if anim_peak > ANIMATION_TOLERANCE_MM: failed = true
	print("SHOGUN_TURN failed=", failed)
	lab.queue_free()
	quit(int(failed))




\n