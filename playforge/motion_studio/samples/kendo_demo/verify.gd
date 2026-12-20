extends SceneTree

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var game := preload("over_smash.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.looping = false
	await physics_frame
	await physics_frame
	var errors := 0
	for mode in 3:
		for direction in (4 if mode == 0 else 2):
			for active in [false, true]:
				game.mode = mode
				game.direction = direction
				game.active = active
				game.restart()
				var drop := 0.0
				for frame in 180:
					game.advance(1.0 / 120)
					drop = maxf(drop, 1.0 - game.balance.hips.y)
					if game.locked != (mode == 2 and frame >= 27 and frame < 147):
						errors += 1
					if frame == 45 and active and direction == 0 and mode == 0 and DisplayServer.get_name() != "headless":
						await RenderingServer.frame_post_draw
						root.get_texture().get_image().save_png("user://nm-strike.png")
				var step: bool = active and mode != 1
				var ok: bool = game.balance.landed == int(step) and game.balance.phase == "Idle" \
					and is_equal_approx(game.slide, [0.36, 0.0, 0.925][mode]) \
					and is_equal_approx(game.damage, 3.0 if mode == 0 else 0.24) \
					and (drop > 0.001) == active and (game.balance.clearance > 0.05) == step \
					and (game.balance.distance > 0.07) == step and game.balance.hips == Vector3.UP
				if not ok: errors += 1
				print("mode=%d direction=%d active=%s slide=%.3f step=%.3f drop=%.3f ok=%s" % [
					mode, direction, active, game.slide, game.balance.distance, drop, ok])
	game.balance.hit(Vector3.RIGHT, 1)
	for frame in 120:
		game.balance.tick(1.0 / 120, game.get_world_3d().direct_space_state, Vector3(30, 0, 0))
	if game.balance.landed != 0: errors += 1
	var guard := preload("guard.tscn").instantiate()
	root.add_child(guard)
	guard.set_physics_process(false)
	guard.looping = false
	guard.attacker.position.x -= 3.0
	for frame in 35: guard.advance(1.0 / 60)
	if guard.resolved or guard.damage != 0 or guard.pulse.visible: errors += 1
	for key in [6, 7, 6, 7]:
		guard._action(key)
		for frame in 75:
			await physics_frame
			guard.simulate(1.0 / 60)
		if absf(guard.gap - guard.BLADE_WIDTH) > 0.001 or not is_equal_approx(guard.damage, 0.24): errors += 1
		if (guard.striker.peak_error > 0) != (guard.active and guard.attack_nm): errors += 1
		if (guard.body.peak_error > 0) != (guard.active and guard.defense_nm): errors += 1
		print("Guard A=", guard.attack_nm, " B=", guard.defense_nm, " axis_gap=", guard.gap)
	for technique in 3:
		for m in [1,2]:
			for side in 2:
				guard.mode = m
				guard.direction = side
				guard._choose_pattern(technique)
				for tick in 96: guard.advance(1.0/60)
				if not guard.resolved or absf(guard.gap - guard.BLADE_WIDTH) > .001 or guard.locked: errors += 1
				print("pattern=", technique, " mode=", m, " direction=", side, " gap=", guard.gap, " contact=", guard.clash)
	print("NM regression errors=", errors)
	quit(1 if errors else 0)
