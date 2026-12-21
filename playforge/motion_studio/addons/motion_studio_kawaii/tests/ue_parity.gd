extends SceneTree

const Codec := preload("res://addons/motion_studio_kawaii/runtime/kawaii_modifiers_codec.gd")
const Modifier := preload("res://addons/motion_studio_kawaii/runtime/kawaii_physics_modifier.gd")

const PARITY_ZIP := "res://local/ovdr-source/parity.zip"
const CSV_ENTRY := "validation/integrated-all-after.csv"
const MAP_DIR := "res://local/kawaii-map/"
const GRAPH_DIR := "res://local/ovdr-source/data/KawaiiDemo/MotionGraphs/"

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, message: String) -> bool:
	if ok:
		return true
	printerr("FAIL: ", message)
	quit(1)
	return false

func _near(a: float, b: float, eps: float = 1.0e-6) -> bool:
	return absf(a - b) <= eps

func _make_chain_rig(bone_count: int = 3, step: Vector3 = Vector3(0.15, 0.0, 0.0)) -> Skeleton3D:
	var skel := Skeleton3D.new()
	skel.add_bone("Root")
	skel.set_bone_rest(0, Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0)))
	var parent := 0
	for i in range(1, bone_count):
		var idx := skel.get_bone_count()
		skel.add_bone("B%d" % i)
		skel.set_bone_parent(idx, parent)
		skel.set_bone_rest(idx, Transform3D(Basis.IDENTITY, step))
		parent = idx
	skel.reset_bone_poses()
	return skel

func _test_unit_contracts() -> bool:
	# 1. Exact UE 5.6 XPBDComplianceValues
	var expected_comp := {
		"Concrete": 4.0e-11, "Wood": 1.6e-10, "Leather": 1.0e-9,
		"Tendon": 2.0e-9, "Rubber": 1.0e-7, "Muscle": 2.0e-5, "Fat": 1.0e-4,
	}
	for k in expected_comp:
		if not _check(_near(float(Codec.COMPLIANCE_VALUES.get(k, -1.0)), float(expected_comp[k]), 1.0e-13),
				"XPBD compliance mismatch for %s" % k):
			return false

	# 2. stiffnessPeriod / stiffnessPeak v6 round-trip & native sine wave
	var doc := {
		"kind": "Modifiers", "version": 6, "order": ["m"],
		"modifiers": {"m": {
			"name": "Pulse", "rootBone": "Root", "stiffness": 0.1, "stiffnessPeak": 0.9,
			"stiffnessPeriod": 2.0, "dummyBoneLength": 0.0, "targetFramerate": 60,
			"gravity": {"x": 0.0, "y": 0.0, "z": -980.0},
		}},
	}
	var parsed: Dictionary = Codec.parse_document(doc)
	if not _check(bool(parsed.ok) and _near(float(parsed.modifiers[0].stiffness_period), 2.0) and _near(float(parsed.modifiers[0].stiffness_peak), 0.9),
			"stiffnessPeriod/stiffnessPeak parse failed"):
		return false
	var encoded: Dictionary = Codec.to_ue_v6_document(parsed.modifiers, "pulse")
	var raw_out: Dictionary = encoded.modifiers[encoded.order[0]]
	if not _check(_near(float(raw_out.get("stiffnessPeriod", 0.0)), 2.0) and _near(float(raw_out.get("stiffnessPeak", 0.0)), 0.9),
			"stiffnessPeriod/stiffnessPeak round-trip failed"):
		return false

	var pulse_skel := _make_chain_rig(3)
	root.add_child(pulse_skel)
	var pulse_mod := Modifier.new()
	pulse_mod.active = false
	pulse_skel.add_child(pulse_mod)
	pulse_mod.set_modifiers(parsed.modifiers)
	pulse_mod.step_simulation(0.0)
	var peak_tip_y := -999.0
	var min_tip_y := 999.0
	for _i in 6:
		pulse_skel.reset_bone_poses()
		pulse_mod.step_simulation(0.1) # t = 0.1..0.6 -> includes peak at 0.5
		peak_tip_y = maxf(peak_tip_y, pulse_skel.get_bone_global_pose(2).origin.y)
	for _i in 10:
		pulse_skel.reset_bone_poses()
		pulse_mod.step_simulation(0.1) # t = 0.7..1.6 -> includes trough at 1.5
		min_tip_y = minf(min_tip_y, pulse_skel.get_bone_global_pose(2).origin.y)
	# Also verify exact sine wave formula vs constant 0.1 stiffness: at t=0.5 stiffness is 0.9 so tip stays much higher than at t=1.5.
	if not _check(peak_tip_y > min_tip_y + 0.01, "Sine stiffness modulation did not differentiate peak (%.4f) vs trough (%.4f)" % [peak_tip_y, min_tip_y]):
		return false
	pulse_skel.free()

	# 3. Fixed-timestep substepping at 30 Hz outputs PrevStepPoseOffset (steps 1, 3, ...)
	var s30 := _make_chain_rig(2, Vector3(0.0, -0.2, 0.0))
	var s60 := _make_chain_rig(2, Vector3(0.0, -0.2, 0.0))
	root.add_child(s30)
	root.add_child(s60)
	var sub_spec := {
		"id": "sub", "name": "Sub", "enabled": true, "alpha": 1.0, "root_bone": "Root",
		"dummy_bone_length": 0.0, "damping": 0.1, "stiffness": 0.05,
		"gravity": Vector3(9.8, 0.0, 0.0), "target_framerate": 60, "time_scale": 1.0,
		"warm_up_frames": 0, "use_fixed_substepping": true, "max_substeps": 4,
	}
	var m30 := Modifier.new(); m30.active = false; s30.add_child(m30); m30.set_modifiers([sub_spec])
	var m60 := Modifier.new(); m60.active = false; s60.add_child(m60); m60.set_modifiers([sub_spec])
	m30.step_simulation(0.0)
	m60.step_simulation(0.0)
	s30.reset_bone_poses(); m30.step_simulation(1.0 / 30.0)
	s60.reset_bone_poses(); m60.step_simulation(1.0 / 60.0)
	s60.reset_bone_poses(); m60.step_simulation(1.0 / 60.0)
	if not _check(s30.get_bone_global_pose(1).origin.distance_to(s60.get_bone_global_pose(1).origin) < 1.0e-5,
			"30Hz fixed-substepped output differed from two 60Hz steps"):
		return false
	s30.free(); s60.free()

	# 4. UE FRotator::Quaternion() + bone-local TaperedCapsule orientation + Planar drivingBone="None"
	var q_leg := Codec.ue_rotator_deg_to_ue_quat({"pitch": 0.0, "yaw": -90.0, "roll": -90.0})
	var leg_z := Basis(q_leg).z
	if not _check(leg_z.distance_to(Vector3(-1.0, 0.0, 0.0)) < 1.0e-5, "UE FRotator(0,-90,-90) +Z mismatch: %s" % leg_z):
		return false
	var q_p90 := Codec.ue_rotator_deg_to_ue_quat({"pitch": 90.0, "yaw": 0.0, "roll": 0.0})
	var p90_z := Basis(q_p90).z
	if not _check(p90_z.distance_to(Vector3(-1.0, 0.0, 0.0)) < 1.0e-5, "UE FRotator(90,0,0) +Z mismatch: %s" % p90_z):
		return false

	var non_id_skel := Skeleton3D.new()
	root.add_child(non_id_skel)
	non_id_skel.add_bone("thigh_l")
	# Simulate UE FBX thigh_l pointing along Godot -Y (UE -Z)
	non_id_skel.set_bone_rest(0, Transform3D(Basis(Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, 1.0)), Vector3(0.08, 0.88, 0.0)))
	non_id_skel.reset_bone_poses()
	var lim_mod := Modifier.new(); lim_mod.active = false; non_id_skel.add_child(lim_mod)
	var tc_lim := Codec.normalize_limit_dict({
		"type": "TaperedCapsule", "drivingBone": "thigh_l", "length": 35.0, "radius0": 6.525, "radius1": 4.6,
		"offsetLocation": {"x": 22.5, "y": 0.0, "z": 0.0}, "offsetRotation": {"pitch": 0.0, "yaw": -90.0, "roll": -90.0},
	}, true)
	var pl_lim := Codec.normalize_limit_dict({
		"type": "Planar", "drivingBone": "None",
		"offsetLocation": {"x": 0.0, "y": 15.0, "z": -60.0}, "offsetRotation": {"pitch": 0.0, "yaw": 0.0, "roll": -90.0},
	}, true)
	var resolved_lims: Array[Dictionary] = lim_mod._resolve_limits_in_skeleton_space(non_id_skel, {"limits": [tc_lim, pl_lim]})
	if not _check(resolved_lims.size() == 2, "Expected both thigh_l TaperedCapsule and Planar(None) limits"):
		return false
	var tc_start: Vector3 = resolved_lims[0].start
	var tc_end: Vector3 = tc_start + Vector3(resolved_lims[0].segment)
	if not _check(tc_start.y > tc_end.y + 0.30, "TaperedCapsule radius0 end should sit above radius1 end: start=%s end=%s" % [tc_start, tc_end]):
		return false
	var pl_origin: Vector3 = resolved_lims[1].origin
	var pl_normal: Vector3 = resolved_lims[1].normal
	if not _check(pl_origin.distance_to(Vector3(0.0, -0.60, 0.15)) < 1.0e-5 and pl_normal.distance_to(Vector3(0.0, 0.0, -1.0)) < 1.0e-5,
			"Planar(None) origin/normal mismatch: %s / %s" % [pl_origin, pl_normal]):
		return false
	non_id_skel.free()

	# 5. bBoneSubdivisionCollisionOnly + BoneConstraintSubdivision bridge dummy creation
	var br_skel := Skeleton3D.new()
	root.add_child(br_skel)
	br_skel.add_bone("P"); br_skel.set_bone_rest(0, Transform3D(Basis.IDENTITY, Vector3(0.0, 1.0, 0.0)))
	br_skel.add_bone("A1"); br_skel.set_bone_parent(1, 0); br_skel.set_bone_rest(1, Transform3D(Basis.IDENTITY, Vector3(-0.10, -0.10, 0.0)))
	br_skel.add_bone("A2"); br_skel.set_bone_parent(2, 1); br_skel.set_bone_rest(2, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.20, 0.0)))
	br_skel.add_bone("B1"); br_skel.set_bone_parent(3, 0); br_skel.set_bone_rest(3, Transform3D(Basis.IDENTITY, Vector3(0.10, -0.10, 0.0)))
	br_skel.add_bone("B2"); br_skel.set_bone_parent(4, 3); br_skel.set_bone_rest(4, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.20, 0.0)))
	br_skel.reset_bone_poses()
	var br_mod := Modifier.new(); br_mod.active = false; br_skel.add_child(br_mod)
	var br_doc := Codec.parse_document({
		"kind": "Modifiers", "version": 6, "order": ["s"],
		"modifiers": {"s": {
			"name": "Bridge", "rootBone": "A1", "additionalRootBones": ["B1"],
			"dummyBoneLength": 0.0, "radius": 2.0, "boneSubdivisionCount": 1,
			"boneConstraintSubdivisionCount": 2, "boneConstraintSubdivisionFeedbackScale": 1.0,
			"boneConstraints": [{"bone1": "A1", "bone2": "B1"}],
			"limits": [{"type": "Sphere", "drivingBone": "P", "radius": 5.0, "offsetLocation": {"x": 0.0, "y": 0.0, "z": -30.0}}],
		}},
	})
	br_mod.set_modifiers(br_doc.modifiers)
	var inter_count := 0
	var bridge_count := 0
	for b in br_mod._chains[0].bones:
		if bool(b.is_inter_bone_dummy): inter_count += 1
		if bool(b.is_bridge_dummy): bridge_count += 1
	if not _check(inter_count == 2 and bridge_count == 4, "Expected 2 inter-bone dummies and 4 bridge dummies; got %d/%d" % [inter_count, bridge_count]):
		return false
	br_skel.reset_bone_poses()
	br_mod.step_simulation(0.0)
	br_skel.reset_bone_poses()
	br_mod.step_simulation(1.0 / 60.0)
	for b in br_mod._chains[0].bones:
		if not _check(Vector3(b.location).is_finite(), "Non-finite location in bridge dummy test"):
			return false
	br_skel.free()

	print("PASS ue_parity unit contracts (compliance, sine stiffness, substep, FRotator/TaperedCapsule, Planar None, collision-only+bridge)")
	return true

func _load_reference_csv(explicit_path: String) -> Dictionary:
	var text := ""
	if not explicit_path.is_empty():
		if not FileAccess.file_exists(explicit_path):
			return {}
		text = FileAccess.get_file_as_string(explicit_path)
	elif FileAccess.file_exists(PARITY_ZIP):
		var zr := ZIPReader.new()
		if zr.open(PARITY_ZIP) != OK:
			return {}
		if zr.file_exists(CSV_ENTRY):
			text = zr.read_file(CSV_ENTRY).get_string_from_utf8()
		zr.close()
	if text.is_empty():
		return {}
	var ref := {}
	var lines := text.split("\n")
	for i in range(1, lines.size()):
		var line := lines[i].strip_edges()
		if line.is_empty():
			continue
		var p := line.split(",")
		if p.size() < 7:
			continue
		var g := p[0]
		var fr := int(p[1])
		if not ref.has(g):
			ref[g] = {}
		if not ref[g].has(fr):
			ref[g][fr] = {}
		ref[g][fr][p[2]] = [float(p[4]), float(p[5]), float(p[6]), int(p[3])]
	return ref

func _run() -> void:
	if not _test_unit_contracts():
		return

	var args := OS.get_cmdline_user_args()
	var csv_arg: String = str(args[0]) if not args.is_empty() else ""
	var has_models := FileAccess.file_exists(MAP_DIR + "Chain.bytes") and FileAccess.file_exists(MAP_DIR + "SkirtFinal.bytes") and FileAccess.file_exists(MAP_DIR + "GrayChan.bytes")
	if csv_arg.is_empty() and (not FileAccess.file_exists(PARITY_ZIP) or not has_models):
		print("SKIP ue_parity 12-graph CSV comparison (local parity.zip or model .bytes missing)")
		quit(0)
		return
	var ref := _load_reference_csv(csv_arg)
	if ref.is_empty():
		printerr("FAIL: Could not load UE parity CSV")
		quit(1)
		return

	# [graph, model, clip, host_rot_deg, clip_len_override, max_thresh_cm, rms_thresh_cm]
	var cases := [
		["KPS_02_09_WarmUp_Off", "Chain", "", Vector3(-90.0, 0.0, 0.0), 0.0, 0.01, 0.005],
		["KPS_02_09_WarmUp_On", "Chain", "", Vector3(-90.0, 0.0, 0.0), 0.0, 0.01, 0.005],
		["KPS_05_01_BoneConstraint_Off", "SkirtFinal", "CheckSkirt", Vector3.ZERO, 0.0, 0.05, 0.01],
		["KPS_05_01_BoneConstraint_On", "SkirtFinal", "CheckSkirt", Vector3.ZERO, 0.0, 0.05, 0.01],
		["KPS_05_01_BoneConstraint_Subdivision", "SkirtFinal", "CheckSkirt", Vector3.ZERO, 0.0, 0.45, 0.025],
		["KPS_05_02_BoneConstraintsDataAsset", "SkirtFinal", "CheckSkirt", Vector3.ZERO, 0.0, 0.05, 0.01],
		["KPS_05_04_SyncBone_Off", "SkirtFinal", "CheckSkirt", Vector3.ZERO, 0.0, 0.05, 0.01],
		["KPS_05_04_SyncBone_On", "SkirtFinal", "CheckSkirt", Vector3.ZERO, 0.0, 0.05, 0.01],
		["KPS_05_05_SkirtCombined_Off", "SkirtFinal", "CheckSkirt", Vector3.ZERO, 0.0, 0.05, 0.01],
		["KPS_05_05_SkirtCombined_On", "SkirtFinal", "CheckSkirt", Vector3.ZERO, 0.0, 0.05, 0.01],
		["KPS_06_08_AnimNodeFunction_Off", "GrayChan", "Run", Vector3.ZERO, 0.6, 0.01, 0.005],
		["KPS_06_08_AnimNodeFunction_On", "GrayChan", "Run", Vector3.ZERO, 0.6, 0.01, 0.005],
	]

	var total_pairs := 0
	var dt := 1.0 / 30.0
	for c in cases:
		var graph_name: String = str(c[0])
		var model_name: String = str(c[1])
		var clip_name: String = str(c[2])
		var host_rot: Vector3 = c[3]
		var clip_len_override: float = float(c[4])
		var max_thresh: float = float(c[5])
		var rms_thresh: float = float(c[6])

		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		if not _check(doc.append_from_buffer(FileAccess.get_file_as_bytes(MAP_DIR + model_name + ".bytes"), "", st) == OK,
				"Failed to load model " + model_name):
			return
		var scene := doc.generate_scene(st) as Node3D
		var host := Node3D.new()
		root.add_child(host)
		host.add_child(scene)
		host.rotation_degrees = host_rot
		var skel := scene.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		var ap: AnimationPlayer = null
		var pls := scene.find_children("*", "AnimationPlayer", true, false)
		if not pls.is_empty():
			ap = pls[0] as AnimationPlayer
			ap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
			if clip_name != "":
				ap.play(clip_name)

		var mod_path := GRAPH_DIR + graph_name + "/graph.modifiers.json"
		var parsed: Dictionary = Codec.load_json_file(mod_path)
		if not _check(bool(parsed.ok), "Failed to parse " + mod_path):
			host.free()
			return

		var modifier := Modifier.new()
		modifier.active = false
		skel.add_child(modifier)
		skel.reset_bone_poses()
		if ap and clip_name != "":
			ap.seek(0.0, true)
		modifier.set_modifiers(parsed.modifiers)
		modifier.step_simulation(0.0)

		var max_err := 0.0
		var sum_sq := 0.0
		var pairs := 0
		var worst_frame := 0
		var worst_bone := ""
		var g_ref: Dictionary = ref[graph_name]
		for fr in range(1, 64):
			skel.reset_bone_poses()
			if ap and clip_name != "":
				var clen := clip_len_override if clip_len_override > 0.0 else ap.get_animation(clip_name).length
				ap.seek(fposmod(float(fr) * dt, clen), true)
			modifier.step_simulation(dt)
			var fr_ref: Dictionary = g_ref[fr]
			for bn in fr_ref.keys():
				var r: Array = fr_ref[bn]
				if int(r[3]) != 1:
					continue
				var idx := skel.find_bone(str(bn))
				if idx < 0:
					continue
				var gp := skel.get_bone_global_pose(idx).origin
				var err := Vector3(gp.x * 100.0, gp.z * 100.0, gp.y * 100.0).distance_to(Vector3(float(r[0]), float(r[1]), float(r[2])))
				pairs += 1
				sum_sq += err * err
				if err > max_err:
					max_err = err
					worst_frame = fr
					worst_bone = str(bn)
		var rms_err := sqrt(sum_sq / maxf(1.0, float(pairs)))
		total_pairs += pairs
		print("PARITY %s | pairs=%d | physMax=%.5f cm | physRms=%.5f cm | worst=f%d:%s" % [graph_name, pairs, max_err, rms_err, worst_frame, worst_bone])
		host.free()
		if not _check(pairs > 0 and max_err <= max_thresh and rms_err <= rms_thresh,
				"%s exceeded parity threshold (max %.5f > %.5f or rms %.5f > %.5f)" % [graph_name, max_err, max_thresh, rms_err, rms_thresh]):
			return

	print("PASS ue_parity graphs=12 pairs=%d" % total_pairs)
	quit(0)
