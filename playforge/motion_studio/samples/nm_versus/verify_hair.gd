extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func _swing_preset(h: Variant, preset_name: String) -> Dictionary:
	h.apply_preset(preset_name)
	h.reset_state()
	var dt := 1.0 / 60.0
	var errs := 0
	var base := Transform3D(Basis.IDENTITY, Vector3(0.0, 1.5, 0.0))
	for f in 60:
		var t := float(f) * dt
		var x := sin(t * 10.0) * 0.14
		var yaw := sin(t * 8.0) * 0.35
		var tf := Transform3D(Basis(Vector3.UP, yaw), base.origin + Vector3(x, absf(sin(t * 10.0)) * 0.02, 0.0))
		h.tick(tf, dt)
		errs += h.audit_errors()
	return {"peak": h.peak_motion(), "gap": h.min_face_gap(), "errors": errs}

func run() -> void:
	var game := preload("exchange.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.looping = false
	game.active = true
	var actors := [
		["attacker", game.attacker.avatar.source, game.attacker.avatar.hair, 232, 95],
		["defender", game.defender.avatar.source, game.defender.avatar.hair, 100, 40],
	]
	var total_errors := 0
	for entry in actors:
		var h: Variant = entry[2]
		assert(h != null, "Missing hair solver on " + str(entry[0]) + " (" + str(entry[1]) + ")")
		assert(h.particle_count() == int(entry[3]), "Expected %d particles on %s, got %d" % [entry[3], entry[1], h.particle_count()])
		assert(h.bone_count() == int(entry[4]), "Expected %d bones on %s, got %d" % [entry[4], entry[1], h.bone_count()])
	for pattern in 3:
		game.pattern = pattern
		game.mode = 2 if pattern == 2 else 1
		game.restart()
		for frame in 180:
			await physics_frame
			game.simulate(1.0 / 60.0)
			for entry in actors:
				var h: Variant = entry[2]
				total_errors += h.audit_errors()
	for entry in actors:
		var h: Variant = entry[2]
		var gap: float = h.min_face_gap()
		var peak: float = h.peak_motion()
		print("HAIR actor=", entry[1], " pts=", h.particle_count(), " bones=", h.bone_count(), " links=", h.link_count(), " minimum_gap_m=", gap, " peak_m=", peak)
		if gap < 0.00099 or peak < 0.001:
			total_errors += 1

	# Verify EzCloth live-tuning preset monotonicity on both characters.
	for entry in actors:
		var h: Variant = entry[2]
		var r_stiff: Dictionary = _swing_preset(h, "Stiff")
		var r_nat: Dictionary = _swing_preset(h, "Natural")
		var r_silky: Dictionary = _swing_preset(h, "Silky")
		var r_wind: Dictionary = _swing_preset(h, "Wind Test")
		h.apply_preset("Natural")
		print("EZ_PRESETS actor=", entry[1],
			" stiff=", snappedf(r_stiff.peak * 1000.0, 0.1), "mm",
			" natural=", snappedf(r_nat.peak * 1000.0, 0.1), "mm",
			" silky=", snappedf(r_silky.peak * 1000.0, 0.1), "mm",
			" wind=", snappedf(r_wind.peak * 1000.0, 0.1), "mm")
		total_errors += int(r_stiff.errors) + int(r_nat.errors) + int(r_silky.errors) + int(r_wind.errors)
		if not (float(r_stiff.peak) < float(r_nat.peak) and float(r_nat.peak) < float(r_silky.peak)):
			push_error("Preset monotonicity failed on " + str(entry[1]))
			total_errors += 1
		if not (float(r_wind.peak) > float(r_nat.peak)):
			push_error("Wind Test did not exceed Natural on " + str(entry[1]))
			total_errors += 1
		for r in [r_stiff, r_nat, r_silky, r_wind]:
			if float(r.gap) < 0.00099:
				total_errors += 1

	print("HAIR frames=540 total_errors=", total_errors)
	quit(1 if total_errors else 0)
