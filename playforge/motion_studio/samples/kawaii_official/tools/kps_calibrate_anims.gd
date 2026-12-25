extends SceneTree

## Fit each reconstructed character's base animation clip + start phase to the UE ground truth.
## UE anim blueprints (state machines, blend spaces, start offsets) are not readable from Python, so the
## animation-driven (non-KawaiiPhysics) bones captured at frames 60 and 120 are matched jointly against every
## exported clip: start phase sampled at 1/240 s x candidate play rates; the fit minimises err(f060)+err(f120).
## Output: res://data/kps_anim_calibration.json  {key: {anim, start_offset_s, rate, err_f060_cm, err_f120_cm}}

const KpsWorldScript := preload("res://scripts/kps_world.gd")
const CLIPS := ["ThirdPersonRun", "ThirdPersonIdle", "A_CheckSkirt", "kano_run_cycle_for_UE"]
const SAMPLE_DT := 1.0 / 240.0
const RATES := [1.0, 0.25, 0.5, 0.75, 1.25, 1.5, 2.0]


func _initialize() -> void:
	call_deferred("_run")


func _ue(v: Array) -> Vector3:
	return Vector3(float(v[0]), float(v[2]), float(v[1])) * 0.01


func _err(rt: Dictionary, ue_bones: Dictionary, kp: Dictionary) -> float:
	var skel: Skeleton3D = rt.skeleton
	var to_comp: Transform3D = rt.root.global_transform.affine_inverse() * skel.global_transform
	var s := 0.0
	var n := 0
	for i in skel.get_bone_count():
		var bname := skel.get_bone_name(i)
		if kp.has(bname) or not ue_bones.has(bname):
			continue
		s += (to_comp * skel.get_bone_global_pose(i)).origin.distance_to(_ue(ue_bones[bname]))
		n += 1
	return (s / maxf(1.0, float(n))) * 100.0


func _run() -> void:
	var world: KpsWorld = KpsWorldScript.new()
	root.add_child(world)
	world.load_data()
	world.build(false)
	var frames := world.capture_frames()
	var poses := {}
	for cf in frames:
		poses[int(cf.frame)] = JSON.parse_string(FileAccess.open(KpsWorld.EXPORT_DIR + "/poses_f%03d.json" % int(cf.frame), FileAccess.READ).get_as_text())
	var steps60 := int(frames[0].sim_steps)
	var steps120 := int(frames[1].sim_steps)
	var out := {}
	var clip_anims := {}
	for c in CLIPS:
		clip_anims[c] = world._animation(c)
	for ch in world.data.characters:
		if str(ch.glb) == "":
			continue
		var rt := world.build_character(ch)
		if rt.skeleton == null or not poses[60].has(str(ch.key)):
			continue
		var kp := {}
		if rt.modifier != null:
			for chain in rt.modifier.get("_chains"):
				for b in chain.bones:
					if not bool(b.is_dummy) and int(b.bone_idx) >= 0:
						kp[rt.skeleton.get_bone_name(int(b.bone_idx))] = true
		# Component transform at the capture frames (bone poses are compared in component space).
		var best := {"anim": "", "err": _rest_error(rt, poses[60][str(ch.key)], kp)}
		var player := AnimationPlayer.new()
		rt.root.add_child(player)
		player.root_node = player.get_path_to(rt.root)
		player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		var lib := AnimationLibrary.new()
		for c in CLIPS:
			var a: Animation = clip_anims[c]
			if a == null:
				continue
			var retargeted := world._retarget_animation(a, rt.root, rt.skeleton)
			if retargeted.get_track_count() < 0.6 * a.get_track_count():
				continue
			lib.add_animation(c, retargeted)
		player.add_animation_library("cal", lib)
		var ue60: Dictionary = poses[60][str(ch.key)]
		var ue120: Dictionary = poses[120].get(str(ch.key), {})
		var rest120 := _rest_error(rt, ue120, kp) if not ue120.is_empty() else 0.0
		best["err"] = float(best.err) + rest120
		best["e60"] = float(best.err) - rest120
		best["e120"] = rest120
		best["rate"] = 1.0
		best["offset"] = 0.0
		for c in lib.get_animation_list():
			var a: Animation = lib.get_animation(c)
			player.play("cal/" + c)
			# Precompute f060 errors over phase, then combine with f120 for each rate.
			var t := 0.0
			while t < a.length:
				player.seek(t, true)
				var e60 := _err(rt, ue60, kp)
				if e60 < float(best.err):
					for r in RATES:
						var off := fposmod(t - float(steps60) * KpsWorld.STEP_DT * float(r), a.length)
						player.seek(fposmod(off + float(steps120) * KpsWorld.STEP_DT * float(r), a.length), true)
						var e120 := _err(rt, ue120, kp) if not ue120.is_empty() else 0.0
						if e60 + e120 < float(best.err):
							best = {"anim": str(c), "err": e60 + e120, "e60": e60, "e120": e120, "rate": float(r), "offset": off}
					player.seek(t, true)
				t += SAMPLE_DT
		var err120 := float(best.e120)
		var offset := float(best.offset)
		player.free()
		out[str(ch.key)] = {"anim": str(best.anim), "start_offset_s": offset, "rate": float(best.rate), "err_f060_cm": float(best.e60), "err_f120_cm": err120, "abp": str(ch.anim_instance)}
		print("CAL %-60s %-24s off=%.4f rate=%.2f f060=%.3fcm f120=%.3fcm" % [ch.key, best.anim, offset, float(best.rate), float(best.e60), err120])
	var f := FileAccess.open("res://data/kps_anim_calibration.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out, " ", true))
	print("KPS_CALIBRATION_DONE %d characters" % out.size())
	quit(0)


func _rest_error(rt: Dictionary, ue_bones: Dictionary, kp: Dictionary) -> float:
	rt.skeleton.reset_bone_poses()
	return _err(rt, ue_bones, kp)
