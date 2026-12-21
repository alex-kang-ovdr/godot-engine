extends SceneTree

# Run with --fixed-fps 60 so every captured frame advances the same physics tick.
func _initialize() -> void:
	call_deferred("record")

func _label_for(actor) -> String:
	if actor.avatar.source == "eve": return "EVE"
	if actor.avatar.source == "tachy": return "TACHY"
	if actor.avatar.source == "Nutty001": return "NUTTY"
	return "AMBER"

func _save_shot(path: String) -> int:
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	return 0 if frame.save_png(path) == OK else 1

func record() -> void:
	var args := OS.get_cmdline_user_args()
	var preview := "--preview" in args
	var stellar := "--stellarblade" in args
	var footwork := "--footwork" in args
	var exchange := preview or stellar or footwork or "--exchange" in args
	var patterns := "--patterns" in args
	var guard := patterns or "--guard" in args
	var scene := preload("guard.tscn") if guard else preload("over_smash.tscn")
	if exchange: scene = preload("exchange.tscn")
	var game := scene.instantiate()
	root.add_child(game)
	game.looping = false
	game.set_physics_process(false)
	var folder := ProjectSettings.globalize_path(
		"res://captures/stellarblade/" if stellar else (
		"res://captures/preview/" if preview else (
		"res://captures/footwork/" if footwork else (
		"res://captures/exchange/" if exchange else (
		"res://captures/patterns/" if patterns else (
		"res://captures/guard/" if guard else "res://captures/nm/"))))))
	DirAccess.make_dir_recursive_absolute(folder)
	var hud: CanvasLayer = game.readout.get_parent()
	for child in hud.get_children(): child.hide()
	if game.get("ez_tuner"):
		game.ez_tuner.visible = false
	var header := ColorRect.new()
	header.color = Color("0c1625ea")
	header.size = Vector2(1152, 112)
	hud.add_child(header)
	var footer := ColorRect.new()
	footer.color = header.color
	footer.position.y = 606
	footer.size = Vector2(1152, 114)
	hud.add_child(footer)
	var title := Label.new()
	title.position = Vector2(115, 25)
	title.add_theme_font_size_override("font_size", 34)
	hud.add_child(title)
	var metrics := Label.new()
	metrics.position = Vector2(116, 642)
	metrics.add_theme_font_size_override("font_size", 22)
	hud.add_child(metrics)
	var tag := Label.new()
	tag.position = Vector2(115, 74)
	tag.add_theme_font_size_override("font_size", 18)
	hud.add_child(tag)
	var camera := root.get_camera_3d()
	camera.fov = 28
	root.msaa_3d = Viewport.MSAA_4X
	var errors := 0
	if not game.attacker.avatar.rig or not game.defender.avatar.rig or game.body.parts.size() != 16 or game.body.joints.size() != 15:
		push_error("Missing skin or physics setup")
		quit(1)
		return
	var name_a := _label_for(game.attacker)
	var name_b := _label_for(game.defender)
	await physics_frame
	await physics_frame

	if preview:
		header.hide()
		footer.hide()
		title.hide()
		metrics.hide()
		tag.hide()
		game.active = true
		game.mode = 1
		game.direction = 0
		game.pattern = 0
		game.restart()
		for _t in 3:
			await physics_frame
			game.simulate(1.0 / 60.0)
		# 1. Full neutral duel front view
		camera.fov = 30
		camera.position = Vector3(0.0, 1.35, 4.9)
		camera.look_at(Vector3(0.0, 0.92, 0.0))
		errors += await _save_shot(folder + "01_neutral.png")
		# 2. Eve face + bangs + hair close-up
		var eve_head: Vector3 = game.attacker.to_global(game.attacker.points.Head)
		camera.fov = 22
		camera.position = eve_head + Vector3(0.45, 0.08, 0.85)
		camera.look_at(eve_head + Vector3(0.0, 0.04, 0.0))
		errors += await _save_shot(folder + "02_eve_face.png")
		# 3. Tachy face + hair close-up
		var tachy_head: Vector3 = game.defender.to_global(game.defender.points.Head)
		camera.fov = 22
		camera.position = tachy_head + Vector3(-0.45, 0.08, 0.85)
		camera.look_at(tachy_head + Vector3(0.0, 0.04, 0.0))
		errors += await _save_shot(folder + "03_tachy_face.png")
		# 4. Mid-clash blades, hands & ponytail motion
		var mid_captured := false
		for _t in 90:
			await physics_frame
			game.simulate(1.0 / 60.0)
			if not mid_captured and game.resolved:
				mid_captured = true
				camera.fov = 26
				camera.position = Vector3(0.0, 1.55, 2.55)
				camera.look_at(Vector3(0.0, 1.25, 0.0))
				errors += await _save_shot(folder + "04_clash_close.png")
				break
		if not mid_captured:
			camera.fov = 28
			camera.position = Vector3(0.0, 1.55, 3.2)
			camera.look_at(Vector3(0.0, 1.15, 0.0))
			errors += await _save_shot(folder + "04_clash_close.png")
		# 5. Feet / boots standing on Y=0 floor
		camera.fov = 24
		camera.position = Vector3(0.0, 0.35, 3.6)
		camera.look_at(Vector3(0.0, 0.14, 0.0))
		errors += await _save_shot(folder + "05_boots_floor.png")
		print("PREVIEW saved to ", folder, " resolved=", mid_captured, " errors=", errors)
		quit(1 if errors else 0)
		return

	var trials := [[0,0],[2,0],[1,1],[0,1],[0,2],[0,3]]
	if guard:
		trials = [[1,0,0],[1,0,1],[1,0,2],[2,0,0],[2,0,1],[2,0,2]]
		if game.striker.parts.size() != 16 or game.striker.joints.size() != 15:
			quit(1)
			return
	if patterns:
		trials = [[1,0,0,0],[1,0,0,1],[1,0,0,2],[2,0,0,0],[2,0,0,1],[2,0,0,2]]
	if exchange:
		trials = [[1,0,0],[1,0,1],[2,0,2]]
		camera.fov = 30
		title.add_theme_font_size_override("font_size", 32)
	for enabled in [false,true]:
		var index := 0
		for trial in trials:
			game.active = enabled
			game.mode = trial[0]
			game.direction = trial[1]
			if patterns: game.pattern = trial[3]
			if exchange: game.pattern = trial[2]
			game.restart()
			var sign_x: float = game.axis
			camera.position.x = (0.45 if game.mode == 2 else 0.16) * sign_x
			title.text = ("NM ON" if enabled else "NM OFF") + "    /    " + game.MODES[game.mode].to_upper() + "    /    " + game.ANGLES[game.direction].to_upper()
			title.modulate = game.TEAL if enabled else game.ORANGE
			tag.text = "%s   vs   %s       +       0.5x" % [name_a, name_b]
			var peak := 0.0
			var counter_peak := 0.0
			if guard:
				var view: int = trial[2]
				title.text = ("NM ON" if enabled else "NM OFF") + "   /   " + game.MODES[game.mode].to_upper() + "   /   " + ["DUEL", "ATTACKER", "DEFENDER"][view]
				tag.text = "ATTACKER    /    LEFT                     DEFENDER    /    RIGHT                     0.5x" if view == 0 else ("BLADE RECOIL      /      0.5x" if view == 1 else "BRACE AND RECOVERY      /      0.5x")
				camera.fov = 28 if view == 0 else 15
				camera.position.y = 2.15 if view == 0 else 2.42
				if view == 0:
					camera.position.z = 6.65
					camera.look_at(Vector3(camera.position.x, 1.0, 0))
				else:
					var focus := Vector3(-0.66 if view == 1 else 0.7, 1.25, 0)
					camera.position = focus + Vector3(3.55 if view == 1 else -3.55, 1.72, 5.5)
					camera.look_at(focus)
			if patterns:
				title.text = ("NM ON" if enabled else "NM OFF") + "   /   " + game.PATTERNS[game.pattern].to_upper()
				tag.text = game.MODES[game.mode].to_upper() + "       /       %s   vs   %s       /       0.5x" % [name_a, name_b]
				camera.fov = 30
				if game.pattern == 2:
					camera.position = Vector3(-1.9, 3.15, 6.0)
					camera.look_at(Vector3(.27, .94, 0))
			if exchange:
				camera.position = Vector3([0.0,1.6,-1.4][game.pattern], 2.15, 6.2)
				camera.look_at(Vector3(.28 if game.mode == 2 else 0.0, 1.0, 0))
				title.text = ("NM ON" if enabled else "NM OFF") + "    /    " + game.sequence_name()
				tag.text = "A   %s      vs      B   %s      /      0.5x      /      %s" % [name_a, name_b, "GUARD BREAK" if game.mode == 2 else "GUARD"]
			var impact_tick := -2
			var blades := PackedVector3Array()
			for tick in (180 if exchange else 90):
				await physics_frame
				var count: int = game.contacts.size() if (footwork or stellar) else 0
				game.simulate(1.0 / 60.0)
				if (footwork or stellar) and enabled:
					if game.contacts.size() > count:
						impact_tick = tick
						blades = PackedVector3Array([game.attacker.edge_point(.85), game.defender.edge_point(.85)])
					elif tick == impact_tick + 1:
						var a: float = blades[0].distance_to(game.attacker.edge_point(.85))
						var b: float = blades[1].distance_to(game.defender.edge_point(.85))
						print("RESPONSE frame=1 A_m=", a, " B_m=", b)
						if minf(a, b) < .001: errors += 1
				var delta: float = game.body.output().LowerTorso.distance_to(game.defender.world_points().LowerTorso) if enabled else 0.0
				peak = maxf(peak, delta)
				metrics.text = "%s     /     %.1f cm push     /     %.1f cm step     /     %s" % [game.balance.phase.to_upper(), game.slide * 100, game.balance.distance * 100, ("32 BODIES" if game.mode else "16 BODIES") if enabled else "ANIMATION"]
				if guard:
					if trial[2] == 2: camera.position.x = 0.7 - 3.55 + game.slide
					if enabled:
						var counter: float = game.striker.output().RightHand.distance_to(game.attacker.world_points().RightHand)
						counter_peak = maxf(counter_peak, counter)
					metrics.text = "ATTACKER    %s          DEFENDER    %s          PUSH    %.1f cm" % [("RECOIL" if game.rest.phase == "Brace" else game.rest.phase.to_upper()), game.balance.phase.to_upper(), game.slide * 100]
				if exchange:
					var action: String = game.BEATS[game.beat]
					var who := "B  >  A" if game.beat == 1 else "A  >  B"
					if game.resolved:
						action = "BREAK" if game.locked else ("RESET" if game.beat == 2 and game.elapsed - game.contact_time > .6 else "PARRY")
					metrics.text = "0%d    %s     /     %s     /     %s     /     %d CLASHES" % [game.beat + 1, who, game.CUTS[game.strike], action, game.contacts.size()]
				await RenderingServer.frame_post_draw
				var frame := root.get_texture().get_image()
				if frame.save_jpg(folder + ("%d_%04d.jpg" % [int(enabled), index]), 0.97) != OK: errors += 1
				index += 1
			if exchange:
				if game.failed or game.contacts.size() != 3: errors += 1
				print("EXCHANGE ", game.sequence_name(), " ", game.contacts)
			if not is_equal_approx(game.slide, [0.36, 0.0, 0.925][game.mode]): errors += 1
			if enabled and (peak < 0.001 or not is_finite(peak) or game.balance.phase != "Idle"): errors += 1
			if game.balance.landed != int(enabled and game.mode != 1): errors += 1
			if guard:
				if enabled and (counter_peak < 0.001 or not is_finite(counter_peak) or game.rest.phase != "Idle"): errors += 1
				if absf(game.gap - game.BLADE_WIDTH) > 0.001: errors += 1
				print("CLASH position=", game.clash, " axis_gap=", game.gap)
				if not is_equal_approx(game.damage, 0.24) or game.locked: errors += 1
				print("GUARD peak_hand_delta=", counter_peak, " attacker_angle=", game.striker.peak_error)
			print("NM_CAPTURE ", enabled, " ", trial, " push=", game.slide, " step=", game.balance.distance, " peak_pelvis_delta=", peak, " body_angle=", game.body.peak_error)
	print("NM_CAPTURE errors=", errors)
	quit(1 if errors else 0)
