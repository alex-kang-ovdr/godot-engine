extends SceneTree

const Effect := preload("../runtime/bone_chain.gd")

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var a := Effect.new()
	var b := Effect.new()
	a.build(root)
	b.build(root)
	var info := a.modifier.get_debug_chain_info()
	assert(info.chains.size() == 2 and info.constraint_links.size() == 24)
	assert(info.limits.size() == 2)
	assert(info.limits[1].type == "TaperedCapsule")
	assert(is_equal_approx(info.limits[1].radius0, 0.14) and is_equal_approx(info.limits[1].radius1, 0.10))
	var pose := {"Head": Vector3(0, 1.5, 0), "LowerTorso": Vector3(0, 0.9, 0)}
	var dt := 1.0 / 60.0
	a.advance(pose, dt, true)
	b.advance(pose, dt, true)
	var baseline := b.points.duplicate()
	var max_error := 0.0
	var sway := 0.0
	for i in 120:
		var offset := Vector3.RIGHT * 0.19 * sin(i * 0.12)
		a.advance({"Head": pose.Head + offset, "LowerTorso": pose.LowerTorso + offset}, dt, false)
		sway = maxf(sway, absf(a.points[-1].x - a.points[0].x))
		for chain in a.modifier._chains:
			for node in chain.bones:
				assert(node.location.is_finite())
				if node.parent_idx < 0: continue
				var length: float = node.location.distance_to(chain.bones[node.parent_idx].location)
				max_error = maxf(max_error, absf(length - node.length_from_parent))
	assert(max_error < 0.00001 and sway > 0.01 and b.points == baseline)
	a.advance(pose, dt, true)
	assert(a.points == baseline)
	assert(a.profile.tune("hair", "damping", 0.32))
	assert(is_equal_approx(a.modifier.modifier_specs[0].damping, 0.32))
	assert(is_equal_approx(b.modifier.modifier_specs[0].damping, 0.14))
	print("PASS preview instances=2 links=24 frames=120 sway_m=%.6f length_error_m=%.9f" % [sway, max_error])
	quit()
