extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var game := preload("character_motion.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.looping = false
	var errors := 0

	if not game.motions.loaded or game.motions.clips.size() != 12:
		push_error("Expected 12 clips in character_motions.json, got " + str(game.motions.clips.size()))
		quit(1)
		return
	if game.eve.rig.get_bone_count() != 288:
		push_error("Expected 288 bones on EveRig, got " + str(game.eve.rig.get_bone_count()))
		errors += 1
	if game.tachy.rig.get_bone_count() != 213:
		push_error("Expected 213 bones on TachyRig, got " + str(game.tachy.rig.get_bone_count()))
		errors += 1
	if game.eve.hair == null or game.tachy.hair == null:
		push_error("Missing EzClothHair on Eve or Tachy")
		quit(1)
		return

	# 1. Play every one of the 12 extracted clips end-to-end on its target rig.
	for cname in game.motions.clip_order:
		var clip_info: Dictionary = game.motions.clips[cname]
		var role: String = str(clip_info.character)
		var av = game.eve if role == "eve" else game.tachy
		var face := 1.0 if role == "eve" else -1.0
		var dur: float = float(clip_info.duration)
		av.reset_pose()
		av.hair.reset_state()
		var first_rh := Vector3.ZERO
		var first_head_y := 0.0
		var max_move := 0.0
		var min_head_y := INF
		var min_foot_y := INF
		var hair_errs := 0
		var steps := 24
		for s in (steps + 1):
			var t := dur * float(s) / float(steps)
			var fr: Dictionary = game.motions.sample(cname, t)
			var pts: Dictionary = av.apply_animation_pose(fr, face)
			if pts.is_empty():
				errors += 1
				continue
			for k in pts:
				var p: Vector3 = pts[k]
				if not p.is_finite():
					errors += 1
			var rh: Vector3 = pts.RightHand
			if s == 0:
				first_rh = rh
				first_head_y = (pts.Head as Vector3).y
			else:
				max_move = maxf(max_move, rh.distance_to(first_rh))
			min_head_y = minf(min_head_y, (pts.Head as Vector3).y)
			min_foot_y = minf(min_foot_y, minf((pts.LeftFoot as Vector3).y, (pts.RightFoot as Vector3).y))
			var hw: Transform3D = av.rig.global_transform * av.rig.get_bone_global_pose(av.bones.Head)
			av.hair.tick(hw, maxf(1.0 / 60.0, dur / float(steps)))
			hair_errs += av.hair.audit_errors()
		var hgap: float = av.hair.min_face_gap()
		var head_floor := 1.0 if "Idle" in cname else 0.45
		var clip_ok := (first_head_y > 1.0 and min_head_y > head_floor and min_foot_y > -0.15 and max_move > 0.001 and hair_errs == 0 and hgap >= 0.00099)
		print("SB_CLIP ", role, "/", cname, " dur=", snappedf(dur, 0.01), "s move=", snappedf(max_move, 0.001), "m start_hd=", snappedf(first_head_y, 0.01), "m min_hd=", snappedf(min_head_y, 0.01), "m foot_y=", snappedf(min_foot_y, 0.01), "m hgap=", snappedf(hgap * 1000.0, 0.01), "mm ok=", clip_ok)
		if not clip_ok:
			errors += 1

	# 2. Verify live NM 16-body impulse reaction + EzCloth in Reel 0.
	game.reel = 0
	game.nm_active = true
	game.eve.hair.apply_preset("Natural")
	game.tachy.hair.apply_preset("Natural")
	game.restart()
	var nm_peak := 0.0
	var sim_errs := 0
	for tick in 90:
		await physics_frame
		if tick == 15:
			game.trigger_hit(1.0)
		game.simulate(1.0 / 60.0)
		var out_t: Dictionary = game.tachy_body.output()
		var anim_t: Vector3 = game.tachy.to_global(game._tachy_pts.UpperTorso02)
		nm_peak = maxf(nm_peak, (out_t.UpperTorso02 as Vector3).distance_to(anim_t))
		sim_errs += game.eve.hair.audit_errors() + game.tachy.hair.audit_errors()
	print("SB_NM_CHECK nm_peak_m=", snappedf(nm_peak, 0.001), " hair_errs=", sim_errs, " eve_gap_mm=", snappedf(game.eve.hair.min_face_gap() * 1000.0, 0.01), " tachy_gap_mm=", snappedf(game.tachy.hair.min_face_gap() * 1000.0, 0.01))
	if nm_peak < 0.005 or sim_errs > 0 or game.eve.hair.min_face_gap() < 0.00099 or game.tachy.hair.min_face_gap() < 0.00099:
		errors += 1

	print("SB_MOTION_VERIFY errors=", errors)
	quit(1 if errors else 0)
