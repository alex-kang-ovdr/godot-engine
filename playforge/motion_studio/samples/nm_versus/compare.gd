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
	if "--sb-preview" in args:
		await _record_sb_preview()
		return
	if "--sb-motion" in args:
		await _record_sb_motion()
		return
	if "--hair-compare" in args:
		await _record_hair_compare()
		return
	if "--bangs-sort-qa" in args:
		await _record_bangs_sort_qa()
		return
	if "--versus-preview" in args:
		await _record_versus_preview()
		return
	if "--versus-video" in args:
		await _record_versus_video()
		return
	if "--grip-qa" in args:
		await _record_grip_qa()
		return
	var preview := "--preview" in args
	var character := "--character" in args
	var footwork := "--footwork" in args
	var exchange := preview or character or footwork or "--exchange" in args
	var patterns := "--patterns" in args
	var guard := patterns or "--guard" in args
	var scene := preload("guard.tscn") if guard else preload("over_smash.tscn")
	if exchange: scene = preload("exchange.tscn")
	var game := scene.instantiate()
	root.add_child(game)
	game.looping = false
	game.set_physics_process(false)
	var folder := ProjectSettings.globalize_path(
		"res://captures/character/" if character else (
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
				var count: int = game.contacts.size() if (footwork or character) else 0
				game.simulate(1.0 / 60.0)
				if (footwork or character) and enabled:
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

func _record_sb_preview() -> void:
	var game := preload("character_motion.tscn").instantiate()
	root.add_child(game)
	game.looping = false
	game.set_physics_process(false)
	root.msaa_3d = Viewport.MSAA_4X
	var folder := ProjectSettings.globalize_path("res://captures/sb_preview/")
	DirAccess.make_dir_recursive_absolute(folder)
	var camera := root.get_camera_3d()
	var errors := 0
	await physics_frame
	await physics_frame

	# 1. Full duel action frame with swords & NM (tuner closed so characters are clear).
	game.reel = 0
	game.nm_active = true
	game.ez_tuner.panel.visible = false
	game.ez_tuner.toggle_btn.visible = false
	for av in [game.eve, game.tachy]:
		av.hair.apply_preset("Natural")
		av.hair.params.debug_sim_mesh = false
	game.restart()
	for _t in 58:
		await physics_frame
		game.simulate(1.0 / 60.0)
	camera.fov = 31.0
	camera.position = Vector3(0.0, 1.95, 5.65)
	camera.look_at(Vector3(0.0, 0.95, 0.0))
	errors += await _save_shot(folder + "01_sb_action.png")

	# 2. Eve 24-bone bangs + 9-bone ponytail simMesh wireframe close-up (Wind Test so motion is visible).
	game.eve.hair.apply_preset("Wind Test")
	game.eve.hair.params.debug_sim_mesh = true
	game.tachy.hair.params.debug_sim_mesh = true
	for _t in 24:
		await physics_frame
		game.simulate(1.0 / 60.0)
	var eve_head: Vector3 = (game.eve.rig.global_transform * game.eve.rig.get_bone_global_pose(game.eve.bones.Head)).origin
	camera.fov = 22.0
	camera.position = eve_head + Vector3(0.45, 0.06, 0.88)
	camera.look_at(eve_head + Vector3(0.0, 0.01, 0.0))
	errors += await _save_shot(folder + "02_eve_simmesh.png")

	# 3. Tachy 40-bone native hair simMesh wireframe close-up.
	var tachy_head: Vector3 = (game.tachy.rig.global_transform * game.tachy.rig.get_bone_global_pose(game.tachy.bones.Head)).origin
	camera.fov = 22.0
	camera.position = tachy_head + Vector3(-0.45, 0.06, 0.88)
	camera.look_at(tachy_head + Vector3(0.0, 0.01, 0.0))
	errors += await _save_shot(folder + "03_tachy_simmesh.png")

	# 4. Full duel with Live Tuning HUD drawer open and simMesh overlay active.
	game.ez_tuner.toggle_btn.visible = true
	game.ez_tuner.panel.visible = true
	game.ez_tuner.sync_from_target()
	camera.fov = 31.0
	camera.position = Vector3(-0.45, 1.85, 5.45)
	camera.look_at(Vector3(0.45, 0.95, 0.0))
	errors += await _save_shot(folder + "04_live_tuner.png")
	print("SB_PREVIEW saved to ", folder, " errors=", errors)
	quit(1 if errors else 0)

func _record_sb_motion() -> void:
	var game := preload("character_motion.tscn").instantiate()
	root.add_child(game)
	game.looping = false
	game.set_physics_process(false)
	root.msaa_3d = Viewport.MSAA_4X
	var folder := ProjectSettings.globalize_path("res://captures/sb_motion/")
	DirAccess.make_dir_recursive_absolute(folder)

	# Hide default interactive HUD buttons; keep crisp comparison banner & metrics.
	game._hud_layer.visible = false
	game.ez_tuner.visible = false
	var overlay := CanvasLayer.new()
	overlay.layer = 12
	game.add_child(overlay)
	var header := ColorRect.new()
	header.color = Color("0c1625ea")
	header.size = Vector2(1152, 108)
	overlay.add_child(header)
	var footer := ColorRect.new()
	footer.color = header.color
	footer.position.y = 608
	footer.size = Vector2(1152, 112)
	overlay.add_child(footer)
	var title := Label.new()
	title.position = Vector2(112, 22)
	title.add_theme_font_size_override("font_size", 30)
	overlay.add_child(title)
	var tag := Label.new()
	tag.position = Vector2(114, 68)
	tag.add_theme_font_size_override("font_size", 17)
	overlay.add_child(tag)
	var metrics := Label.new()
	metrics.position = Vector2(114, 642)
	metrics.add_theme_font_size_override("font_size", 21)
	overlay.add_child(metrics)

	var camera := root.get_camera_3d()
	var errors := 0
	await physics_frame
	await physics_frame

	# 3 reels × 180 frames = 540 frames @ 60Hz (18.0s @ 30fps, 0.5x slow-mo).
	# Left (0): EzCloth OFF (Rigid Hair)   |   Right (1): EzCloth ON (Natural -> Silky -> Wind + simMesh).
	var reels := [0, 1, 2]
	var preset_seq := ["Natural", "Silky", "Wind Test"]
	for enabled in [false, true]:
		var idx := 0
		for seg in 3:
			var r_id: int = reels[seg]
			var pname: String = preset_seq[seg]
			game.reel = r_id
			game.nm_active = true
			for av in [game.eve, game.tachy]:
				av.hair.apply_preset(pname)
				av.hair.params.enabled = enabled
				av.hair.params.debug_sim_mesh = enabled and seg == 2
			game.restart()
			var solo_eve: bool = seg == 1
			game.tachy.visible = not solo_eve
			game.tachy_sword.visible = not solo_eve
			if solo_eve:
				game.tachy.hair.params.debug_sim_mesh = false
			var spec: Dictionary = game.REELS[r_id]
			title.text = ("EZCLOTH ON   /   " + pname.to_upper()) if enabled else "EZCLOTH OFF   /   RIGID HAIR"
			title.modulate = game.TEAL if enabled else game.ORANGE
			if solo_eve:
				tag.text = "EVE CLOSE-UP (24 PLANTED EZHAIR + 9 TAIL)   •   CRESCENT SLASH"
			else:
				tag.text = "EVE (225B)  vs  TACHY (213B)   •   " + str(spec.label) + ("   •   SIMMESH OVERLAY" if (enabled and seg == 2) else "")
			for tick in 180:
				await physics_frame
				if enabled and seg == 1 and tick == 80:
					game.eve.hair.params.debug_sim_mesh = true
					tag.text = "EVE CLOSE-UP (24 PLANTED EZHAIR + 9 TAIL)   •   CRESCENT SLASH   •   SIMMESH OVERLAY"
				game.simulate(1.0 / 60.0)
				if seg == 0:
					camera.fov = 30.0
					camera.position = Vector3(0.0, 1.95, 5.85)
					camera.look_at(Vector3(0.0, 0.96, 0.0))
				elif seg == 1:
					var hp: Vector3 = (game.eve.rig.global_transform * game.eve.rig.get_bone_global_pose(game.eve.bones.Head)).origin
					camera.fov = 24.0
					camera.position = hp + Vector3(0.42, 0.08, 1.38)
					camera.look_at(hp + Vector3(0.0, -0.02, 0.0))
				else:
					camera.fov = 29.0
					camera.position = Vector3(0.0, 1.85, 5.35)
					camera.look_at(Vector3(0.0, 1.05, 0.0))
				var ep: float = game.eve.hair.peak_motion() * 1000.0
				var tp: float = game.tachy.hair.peak_motion() * 1000.0
				var eg_val: float = game.eve.hair.min_face_gap()
				var eg: String = "%.2f" % (eg_val * 1000.0) if is_finite(eg_val) else "--"
				metrics.text = ("42+50 PTS  /  73 BONES  /  EVE %.1fmm  TACHY %.1fmm  /  GAP %smm" % [ep, tp, eg]) if enabled else ("RIGID HEAD BIND  /  " + str(spec.label) + "  /  0.5x")
				await RenderingServer.frame_post_draw
				var img := root.get_texture().get_image()
				if img.save_jpg(folder + ("%d_%04d.jpg" % [int(enabled), idx]), 0.97) != OK:
					errors += 1
				idx += 1
			errors += game.eve.hair.audit_errors() + game.tachy.hair.audit_errors()
			print("SB_MOTION ", enabled, " reel=", r_id, " preset=", pname, " eve_peak_mm=", snappedf(game.eve.hair.peak_motion() * 1000.0, 0.1), " tachy_peak_mm=", snappedf(game.tachy.hair.peak_motion() * 1000.0, 0.1))
	print("NM_CAPTURE errors=", errors)
	quit(1 if errors else 0)

func _record_hair_compare() -> void:
	var game := preload("character_motion.tscn").instantiate()
	root.add_child(game)
	game.looping = false
	game.set_physics_process(false)
	root.msaa_3d = Viewport.MSAA_4X
	var folder := ProjectSettings.globalize_path("res://captures/hair_compare/")
	DirAccess.make_dir_recursive_absolute(folder)
	game._hud_layer.visible = false
	game.ez_tuner.visible = false
	game.reel = 0
	game.nm_active = true
	for av in [game.eve, game.tachy]:
		av.hair.apply_preset("Natural")
		av.hair.params.debug_sim_mesh = false
	game.restart()
	var errors := 0
	await physics_frame
	await physics_frame
	for _t in 27:
		await physics_frame
		game.simulate(1.0 / 60.0)
	var camera := root.get_camera_3d()
	camera.fov = 21.0

	# Eve close-ups (hide Tachy so zero occlusion).
	game.tachy.visible = false
	game.tachy_sword.visible = false
	var eve_hw: Transform3D = game.eve.rig.global_transform * game.eve.rig.get_bone_global_pose(game.eve.bones.Head)
	var eve_hp: Vector3 = eve_hw.origin
	camera.position = eve_hp + Vector3(0.42, 0.05, 0.85)
	camera.look_at(eve_hp + Vector3(0.0, 0.01, 0.0))
	game.eve.set_hair_opaque_compare(true)
	errors += await _save_shot(folder + "eve_before.png")
	game.eve.set_hair_opaque_compare(false)
	errors += await _save_shot(folder + "eve_after.png")

	# Eve front-3/4 bangs + cheek wisps + ponytail flyaways.
	camera.fov = 20.0
	camera.position = eve_hp + Vector3(0.24, 0.03, 0.82)
	camera.look_at(eve_hp + Vector3(-0.01, 0.01, 0.0))
	errors += await _save_shot(folder + "eve_bangs_after.png")

	# Tachy close-ups (hide Eve so zero occlusion).
	game.eve.visible = false
	game.eve_sword.visible = false
	game.tachy.visible = true
	game.tachy_sword.visible = true
	var tachy_hw: Transform3D = game.tachy.rig.global_transform * game.tachy.rig.get_bone_global_pose(game.tachy.bones.Head)
	var tachy_hp: Vector3 = tachy_hw.origin
	camera.fov = 21.0
	camera.position = tachy_hp + Vector3(-0.42, 0.05, 0.85)
	camera.look_at(tachy_hp + Vector3(0.0, 0.01, 0.0))
	game.tachy.set_hair_opaque_compare(true)
	errors += await _save_shot(folder + "tachy_before.png")
	game.tachy.set_hair_opaque_compare(false)
	errors += await _save_shot(folder + "tachy_after.png")

	print("HAIR_COMPARE saved to ", folder, " errors=", errors)
	quit(1 if errors else 0)

func _head_frame_xz(av: Node3D) -> Array:
	var rest_h: Transform3D = av.bind["Head"]
	var local_fwd: Vector3 = rest_h.basis.inverse() * Vector3.BACK
	var hw: Transform3D = av.rig.global_transform * av.rig.get_bone_global_pose(av.bones.Head)
	var fwd: Vector3 = hw.basis * local_fwd
	fwd.y = 0.0
	if fwd.length_squared() < 1e-6:
		fwd = Vector3.RIGHT
	fwd = fwd.normalized()
	var left: Vector3 = Vector3.UP.cross(fwd).normalized()
	return [hw.origin, fwd, left]

func _record_bangs_sort_qa() -> void:
	var game := preload("character_motion.tscn").instantiate()
	root.add_child(game)
	game.looping = false
	game.set_physics_process(false)
	root.msaa_3d = Viewport.MSAA_4X
	var folder := ProjectSettings.globalize_path("res://captures/bangs_sort_qa/")
	DirAccess.make_dir_recursive_absolute(folder)
	game._hud_layer.visible = false
	game.ez_tuner.visible = false
	var eve_fr: Dictionary = game.motions.sample("Eve_Sword_Beta_Idle", 0.2)
	var tachy_fr: Dictionary = game.motions.sample("P_Eve_Tachy_Idle", 0.2)
	game.eve.reset_pose()
	game.tachy.reset_pose()
	game.eve.hair.apply_preset("Natural")
	game.tachy.hair.apply_preset("Natural")
	game.eve.hair.params.debug_sim_mesh = false
	game.tachy.hair.params.debug_sim_mesh = false
	game.eve.hair.reset_state()
	game.tachy.hair.reset_state()
	game.eve.apply_animation_pose(eve_fr, 1.0)
	game.tachy.apply_animation_pose(tachy_fr, -1.0)
	game._update_swords()
	var errors := 0
	for _t in 12:
		await physics_frame
		game.eve.apply_animation_pose(eve_fr, 1.0)
		game.tachy.apply_animation_pose(tachy_fr, -1.0)
		game._update_swords()
		game.eve.hair.tick(game.eve.rig.global_transform * game.eve.rig.get_bone_global_pose(game.eve.bones.Head), 1.0 / 60.0)
		game.tachy.hair.tick(game.tachy.rig.global_transform * game.tachy.rig.get_bone_global_pose(game.tachy.bones.Head), 1.0 / 60.0)

	var camera := root.get_camera_3d()
	camera.fov = 22.0

	# Eve 4 angles (hide Tachy).
	game.tachy.visible = false
	game.tachy_sword.visible = false
	var eh: Array = _head_frame_xz(game.eve)
	var ep: Vector3 = eh[0]
	var ef: Vector3 = eh[1]
	var el: Vector3 = eh[2]
	var e_target := ep + Vector3(0.0, 0.025, 0.0)
	var eve_shots := [
		["eve_front.png", ep + ef * 0.72 + Vector3(0.0, 0.035, 0.0)],
		["eve_34_left.png", ep + (ef * 0.78 + el * 0.62).normalized() * 0.76 + Vector3(0.0, 0.035, 0.0)],
		["eve_34_right.png", ep + (ef * 0.78 - el * 0.62).normalized() * 0.76 + Vector3(0.0, 0.035, 0.0)],
		["eve_profile.png", ep - el * 0.76 + Vector3(0.0, 0.025, 0.0)],
	]
	for sh in eve_shots:
		camera.position = sh[1]
		camera.look_at(e_target)
		errors += await _save_shot(folder + str(sh[0]))

	# Tachy 2 angles (hide Eve).
	game.eve.visible = false
	game.eve_sword.visible = false
	game.tachy.visible = true
	game.tachy_sword.visible = true
	var th: Array = _head_frame_xz(game.tachy)
	var tp: Vector3 = th[0]
	var tf: Vector3 = th[1]
	var tl: Vector3 = th[2]
	var t_target := tp + Vector3(0.0, 0.025, 0.0)
	var tachy_shots := [
		["tachy_front.png", tp + tf * 0.72 + Vector3(0.0, 0.035, 0.0)],
		["tachy_34.png", tp + (tf * 0.78 + tl * 0.62).normalized() * 0.78 + Vector3(0.0, 0.035, 0.0)],
	]
	for sh in tachy_shots:
		camera.position = sh[1]
		camera.look_at(t_target)
		errors += await _save_shot(folder + str(sh[0]))

	print("BANGS_SORT_QA saved to ", folder, " eve_mats=", game.eve.hair_materials.size(), " tachy_mats=", game.tachy.hair_materials.size(), " errors=", errors)
	quit(1 if errors else 0)

func _idle_in() -> Dictionary:
	return {"move_x": 0.0, "guard": false, "light": false, "heavy": false, "evade": false}

func _record_grip_qa() -> void:
	var game := preload("character_versus.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	root.msaa_3d = Viewport.MSAA_4X
	game.hud.visible = false
	game.ez_tuner.visible = false
	var folder := ProjectSettings.globalize_path("res://captures/grip_qa/")
	DirAccess.make_dir_recursive_absolute(folder)
	var dt := 1.0 / 60.0
	var errors := 0
	var cam: Camera3D = game._camera
	await physics_frame
	await physics_frame

	var shots := [
		["01_eve_idle.png", "eve", "Idle", 12],
		["02_eve_attack.png", "eve", "Light1", 10],
		["03_eve_guard.png", "eve", "GuardHold", 12],
		["04_tachy_idle.png", "tachy", "Idle", 12],
		["05_tachy_attack.png", "tachy", "Heavy", 16],
		["06_tachy_guard.png", "tachy", "GuardHold", 12],
	]
	for sh in shots:
		game.restart_round()
		var fighter = game.eve if str(sh[1]) == "eve" else game.tachy
		var other = game.tachy if str(sh[1]) == "eve" else game.eve
		other.visible = false
		fighter.visible = true
		fighter.position = Vector3.ZERO
		fighter.graph.transition_to(str(sh[2]), true)
		var st_in := _idle_in()
		st_in.guard = (str(sh[2]) == "GuardHold")
		st_in.sidestep = 0
		for _t in int(sh[3]):
			await physics_frame
			fighter.step_fighter(dt, st_in, false, Vector3(1.5 if str(sh[1]) == "eve" else -1.5, 0.0, 0.0))
		var grip_tf: Transform3D = fighter.sword.global_transform
		var hand_w: Vector3 = (fighter.avatar.rig.global_transform * fighter.avatar.rig.get_bone_global_pose(fighter.avatar._r_hand_idx)).origin
		var target: Vector3 = grip_tf.origin.lerp(grip_tf * Vector3(0.0, 0.12, 0.0), 0.35)
		var blade_y: Vector3 = grip_tf.basis.y.normalized()
		var blade_z: Vector3 = grip_tf.basis.z.normalized()
		var side_dir: Vector3 = (blade_z + Vector3(0.0, 0.28, 0.55) - blade_y * 0.12).normalized()
		if side_dir.length_squared() < 1e-4:
			side_dir = Vector3.BACK
		cam.fov = 30.0
		cam.global_position = target + side_dir * 0.48
		cam.look_at(target, Vector3.UP)
		errors += await _save_shot(folder + str(sh[0]))
		print("GRIP_QA ", sh[0], " hand_to_hilt=", snappedf(hand_w.distance_to(grip_tf.origin), 0.001), "m")
	print("GRIP_QA_DONE errors=", errors)
	quit(1 if errors else 0)

func _record_versus_preview() -> void:
	var game := preload("character_versus.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	root.msaa_3d = Viewport.MSAA_4X
	var folder := ProjectSettings.globalize_path("res://captures/versus_preview/")
	DirAccess.make_dir_recursive_absolute(folder)
	var dt := 1.0 / 60.0
	var errors := 0
	await physics_frame
	await physics_frame

	# 1. Tekken neutral arena framing with full Arcade HUD.
	game.restart_round()
	for _t in 10:
		await physics_frame
		game.simulate(dt, _idle_in(), _idle_in())
	errors += await _save_shot(folder + "01_tekken_neutral.png")

	# 2. Clash / Just Parry slow-mo orbit moment.
	game.eve.position = Vector3(-0.78, 0.0, 0.0)
	game.tachy.position = Vector3(0.78, 0.0, 0.0)
	var saw_jp := false
	for t in 45:
		await physics_frame
		var p1 := _idle_in()
		var p2 := _idle_in()
		if t == 1: p1.heavy = true
		if t >= 10 and t <= 18 and not saw_jp: p2.guard = true
		game.simulate(dt, p1, p2)
		if game.last_event == "JUST_PARRY" and not saw_jp:
			saw_jp = true
			for _k in 6:
				await physics_frame
				game.simulate(dt, _idle_in(), _idle_in())
			break
	errors += await _save_shot(folder + "02_tekken_parry_orbit.png")

	# 3. G Drawer open on CAMERA tab showing live Tekken telemetry & sliders!
	game.hud.panel.visible = true
	game.hud.set_tab("CAMERA")
	for t in 18:
		await physics_frame
		var p2 := _idle_in()
		if t == 1: p2.heavy = true
		game.simulate(dt, _idle_in(), p2)
	errors += await _save_shot(folder + "03_tekken_cam_hud.png")

	# 4. Corner KO Slow-Mo Orbit framing check (x = +2.1 / +3.25 -> zero off-screen clipping!).
	game.hud.panel.visible = false
	game.round_over = false
	game.eve.position = Vector3(2.10, 0.0, 0.0)
	game.tachy.position = Vector3(3.25, 0.0, 0.0)
	game.tachy.hp = 12.0
	game.eve.graph.transition_to("Idle", true)
	game.tachy.graph.transition_to("Idle", true)
	game.hitstop_timer = 0.0
	game.tekken_cam.reset()
	var ko_ticks := 0
	for t in 110:
		await physics_frame
		var p1 := _idle_in()
		if t == 2: p1.heavy = true
		game.simulate(dt, p1, _idle_in())
		if game.round_over:
			ko_ticks += 1
			if ko_ticks >= 40:
				break
	errors += await _save_shot(folder + "04_tekken_ko_orbit.png")
	print("VERSUS_PREVIEW saved to ", folder, " jp=", saw_jp, " round_over=", game.round_over, " cam=", game.tekken_cam.telemetry(), " errors=", errors)
	quit(1 if errors else 0)

func _record_versus_video() -> void:
	var game := preload("character_versus.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	root.msaa_3d = Viewport.MSAA_4X
	var folder := ProjectSettings.globalize_path("res://captures/versus/")
	DirAccess.make_dir_recursive_absolute(folder)
	var dt := 1.0 / 60.0
	var errors := 0
	await physics_frame
	await physics_frame

	# Capture 540 frames @ 30fps (step 2× 60Hz ticks per output frame -> 18.0s crisp real-time match!).
	game.mode_idx = 0
	game.restart_round()
	game.tachy.hp = 100.0
	var jp_done := false
	var ss_done := false
	var vid_prev_pos: Vector3 = game._camera.position
	var vid_prev_dp_vec := Vector3.ZERO
	var vid_prev_yaw: float = float(game.tekken_cam.telemetry().yaw_deg)
	var vid_max_dp := 0.0
	var vid_max_acc := 0.0
	var vid_max_dy := 0.0
	for out_i in 540:
		# Show live Motion Graph Inspector (180..270) then Tekken CAMERA tab (270..350)!
		if out_i >= 180 and out_i < 270:
			game.hud.panel.visible = true
			if game.hud.active_tab != "GRAPH":
				game.hud.set_tab("GRAPH")
		elif out_i >= 270 and out_i < 350:
			game.hud.panel.visible = true
			if game.hud.active_tab != "CAMERA":
				game.hud.set_tab("CAMERA")
		else:
			game.hud.panel.visible = false
		for _sub in 2:
			var t: int = out_i * 2 + _sub
			var p1 := _idle_in()
			var p2 := _idle_in()
			p1.sidestep = 0
			p2.sidestep = 0
			if t < 192:
				# Act 1 (0..3.2s): Approach -> Tachy linear Heavy -> Eve 3D Sidestep + Side Punish!
				if t < 72 and absf(game.tachy.position.x - game.eve.position.x) > 1.55:
					p1.move_x = 0.9
					p2.move_x = -0.6
				if t == 76:
					p2.heavy = true
				if t == 86 and not ss_done:
					p1.sidestep = -1
					ss_done = true
				if t in [112, 120]:
					p1.heavy = true
			elif t < 372:
				# Act 2 (3.2..6.2s): Eve Light 3-hit combo (COMBO_PUNCH)
				if absf(game.tachy.position.x - game.eve.position.x) > 1.55 and game.eve.graph.is_neutral():
					p1.move_x = 0.95
				if t == 206: p1.light = true
				elif t in [226, 232, 248, 256, 266]: p1.light = true
				elif t == 320: p1.heavy = true
				if t >= 312 and t < 345: p2.guard = true
			elif t < 690:
				# Act 3 (6.2..11.5s): Guard -> Just Parry Slow-Mo Orbit + Counter (G drawer GRAPH -> CAMERA)
				if absf(game.tachy.position.x - game.eve.position.x) > 1.60 and game.eve.graph.is_neutral():
					p1.move_x = 1.0
				if t == 420: p2.heavy = true
				if t >= 430 and t <= 442 and not jp_done:
					p1.guard = true
				if game.last_event == "JUST_PARRY" and not jp_done:
					jp_done = true
				if t in [456, 466]:
					p1.heavy = true
				if t == 580:
					p1.sidestep = 1
				if t == 602:
					p1.light = true
			elif t < 888:
				# Act 4 (11.5..14.8s): Guard Break Crush Zoom
				if absf(game.tachy.position.x - game.eve.position.x) > 1.60 and game.eve.graph.is_neutral():
					p1.move_x = 1.0
				if t in [700, 755, 810, 860]:
					p1.heavy = true
				if t >= 695 and t < 875 and game.tachy.guard_lock_timer <= 0.0:
					p2.guard = true
			else:
				# Act 5 (14.8..18.0s): Seamless Corner Heavy KO Slow-Mo Orbit (no teleport cut!).
				if not game.round_over:
					if t == 892:
						game.tachy.hp = minf(game.tachy.hp, 16.0)
					if absf(game.tachy.position.x - game.eve.position.x) > 1.70:
						p1.move_x = 1.0
					if t in [904, 948, 990]:
						p1.heavy = true
			await physics_frame
			game.simulate(dt, p1, p2)
			var vcpos: Vector3 = game._camera.position
			var vcyaw: float = float(game.tekken_cam.telemetry().yaw_deg)
			var vdp_vec: Vector3 = vcpos - vid_prev_pos
			if t >= 2:
				vid_max_dp = maxf(vid_max_dp, vdp_vec.length())
				if t >= 3:
					vid_max_acc = maxf(vid_max_acc, (vdp_vec - vid_prev_dp_vec).length())
				vid_max_dy = maxf(vid_max_dy, absf(vcyaw - vid_prev_yaw))
			vid_prev_pos = vcpos
			vid_prev_dp_vec = vdp_vec
			vid_prev_yaw = vcyaw
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		if img.save_jpg(folder + ("0_%04d.jpg" % out_i), 0.96) != OK:
			errors += 1
	print("VERSUS_VIDEO frames=540 round_over=", game.round_over, " winner=", game.winner, " ss=", ss_done, " jp=", jp_done, " vid_max_dp=", snappedf(vid_max_dp, 0.001), " vid_max_acc=", snappedf(vid_max_acc, 0.001), " vid_max_dy=", snappedf(vid_max_dy, 0.01), " errors=", errors)
	quit(1 if errors else 0)
