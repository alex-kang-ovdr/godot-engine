extends SceneTree

const OUT_DIR := "res://test-results/oda_tennis_swap"
const POSES := [
	{"state": "Ready", "t": 0.25},
	{"state": "Serve", "t": 1.15},
	{"state": "Forehand", "t": 0.90},
	{"state": "Backhand", "t": 0.95},
	{"state": "Smash", "t": 1.05},
	{"state": "Slice", "t": 0.85},
	{"state": "Forward", "t": 0.30},
	{"state": "Split", "t": 0.35},
]

func _initialize():
	run.call_deferred()

func _set_compare_camera(studio, yaw_val: float, pitch_val: float, dist_val: float):
	studio.hat_camera.mode = studio.hat_camera.CameraMode.TRACKING
	studio.hat_camera.yaw = yaw_val
	studio.hat_camera.pitch = pitch_val
	studio.hat_camera.distance = dist_val
	studio.hat_camera.pivot = Vector3(0.0, 0.95, 0.0)
	studio.hat_camera.has_last_actor_pos = true
	studio.hat_camera.last_actor_pos = Vector3.ZERO
	studio.hat_camera.visual_dirty = true
	studio.mark_viewport_dirty()

func _bone_dir(skel: Skeleton3D, a_name: String, b_name: String) -> Vector3:
	var ia := skel.find_bone(a_name)
	var ib := skel.find_bone(b_name)
	if ia < 0 or ib < 0:
		return Vector3.ZERO
	var pa := (skel.global_transform * skel.get_bone_global_pose(ia)).origin
	var pb := (skel.global_transform * skel.get_bone_global_pose(ib)).origin
	var d := pb - pa
	return d.normalized() if d.length() > 1e-4 else Vector3.ZERO

func _bone_pos(skel: Skeleton3D, nm: String) -> Vector3:
	var idx := skel.find_bone(nm)
	if idx < 0:
		return Vector3.ZERO
	return (skel.global_transform * skel.get_bone_global_pose(idx)).origin

func _deg_between(u: Vector3, v: Vector3) -> float:
	if u.length() < 0.5 or v.length() < 0.5:
		return -1.0
	return rad_to_deg(acos(clampf(u.dot(v), -1.0, 1.0)))

func _capture_1v1(studio, state_name: String, seek_t: float) -> Dictionary:
	var a1 = studio.builder.actor
	var a2 = studio.get_compare_actor()
	var ap1: AnimationPlayer = a1.get_node("AnimationPlayer")
	var ap2: AnimationPlayer = a2.get_node("AnimationPlayer")
	var len1: float = ap1.get_animation(state_name).length
	var len2: float = ap2.get_animation(state_name).length
	ap1.play(state_name)
	ap1.seek(seek_t, true)
	ap1.pause()
	ap2.play(state_name)
	ap2.seek(seek_t, true)
	ap2.pause()
	_set_compare_camera(studio, PI - 0.25, 0.22, 4.35)
	for _i in 4:
		studio.mark_viewport_dirty()
		await process_frame
	if absf(len1 - len2) > 0.005:
		print("  [WARN] len mismatch %s: orig=%.4f oda=%.4f" % [state_name, len1, len2])

	var sk1: Skeleton3D = a1.get_node(studio.builder.skeleton_path)
	var sk2: Skeleton3D = a2.get_node(studio.compare_builder.skeleton_path)

	# Measure limb direction parity (degrees difference between RallyPlayer and ODA_Nutty)
	var err_r_uarm := _deg_between(_bone_dir(sk1, "Bip001 R UpperArm", "Bip001 R Forearm"), _bone_dir(sk2, "RightUpperArm", "RightLowerArm"))
	var err_r_farm := _deg_between(_bone_dir(sk1, "Bip001 R Forearm", "Bip001 R Hand"), _bone_dir(sk2, "RightLowerArm", "RightHand"))
	var err_l_uarm := _deg_between(_bone_dir(sk1, "Bip001 L UpperArm", "Bip001 L Forearm"), _bone_dir(sk2, "LeftUpperArm", "LeftLowerArm"))
	var err_l_farm := _deg_between(_bone_dir(sk1, "Bip001 L Forearm", "Bip001 L Hand"), _bone_dir(sk2, "LeftLowerArm", "LeftHand"))
	var err_r_leg := _deg_between(_bone_dir(sk1, "Bip001 R Thigh", "Bip001 R Calf"), _bone_dir(sk2, "RightUpperLeg", "RightLowerLeg"))
	var err_l_leg := _deg_between(_bone_dir(sk1, "Bip001 L Thigh", "Bip001 L Calf"), _bone_dir(sk2, "LeftUpperLeg", "LeftLowerLeg"))
	var err_spine := _deg_between(_bone_dir(sk1, "Bip001 Pelvis", "Bip001 Neck"), _bone_dir(sk2, "LowerTorso", "Neck"))
	var f1_min := minf(_bone_pos(sk1, "Bip001 L Foot").y, _bone_pos(sk1, "Bip001 R Foot").y)
	var f2_min := minf(_bone_pos(sk2, "LeftFoot").y, _bone_pos(sk2, "RightFoot").y)

	var img: Image = studio.get_viewport().get_texture().get_image()
	var out_path := ProjectSettings.globalize_path(OUT_DIR.path_join("1v1_%s.png" % state_name))
	img.save_png(out_path)
	return {
		"r_uarm": snappedf(err_r_uarm, 0.1),
		"r_farm": snappedf(err_r_farm, 0.1),
		"l_uarm": snappedf(err_l_uarm, 0.1),
		"l_farm": snappedf(err_l_farm, 0.1),
		"r_leg": snappedf(err_r_leg, 0.1),
		"l_leg": snappedf(err_l_leg, 0.1),
		"spine": snappedf(err_spine, 0.1),
		"f1_y": snappedf(f1_min, 0.001),
		"f2_y": snappedf(f2_min, 0.001),
		"path": out_path,
	}

func run():
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var studio := preload("res://addons/motion_studio/map_studio.gd").new()
	studio.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(studio)
	await process_frame
	studio.set_auto_attach(false, false)
	studio.detach_pie_instance()
	studio.load_history("RallyPlayer.json")
	studio.read_only = false
	if studio.failure or not studio.builder.actor:
		printerr("FAIL load RallyPlayer.json: ", studio.failure)
		quit(1)
		return
	if studio.allowed("floor"): studio.perform("floor", {}, "UI")
	if studio.allowed("lighting"): studio.perform("lighting", {}, "UI")
	if studio.allowed("camera"): studio.perform("camera", {}, "UI")
	await process_frame

	if not studio.set_compare_rig("ODA_Nutty"):
		printerr("FAIL set_compare_rig ODA_Nutty: ", studio.status.text)
		quit(1)
		return
	await process_frame

	print("=== 1v1 Side-by-Side Retargeting Audit (RallyPlayer vs ODA_Nutty) ===")
	for p in POSES:
		var m := await _capture_1v1(studio, p.state, p.t)
		print("  %-10s | RArm=%4.1f°/%4.1f° LArm=%4.1f°/%4.1f° Leg=%4.1f°/%4.1f° Spine=%4.1f° | FootY: orig=%.3f oda=%.3f" % [
			p.state, m.r_uarm, m.r_farm, m.l_uarm, m.l_farm, m.r_leg, m.l_leg, m.spine, m.f1_y, m.f2_y
		])

	# Verify 1v1 Live Play lockstep transitions
	studio.action("play")
	for _i in 3: await process_frame
	var lockstep_ok := true
	for ev in ["PlayServe", "PlaySmash", "PlayForehand", "PlayBackhand", "PlayReady"]:
		studio.perform("event", {"id": ev}, "UI")
		for _j in 4: await process_frame
		var s1 := str(studio.builder.actor.state)
		var s2 := str(studio.get_compare_actor().state)
		print("  1v1 LIVE %-13s -> orig=%-10s oda=%-10s match=%s" % [ev, s1, s2, str(s1 == s2)])
		if s1 != s2:
			lockstep_ok = false
	studio.action("stop")
	await process_frame

	# Verify Swap Rig round-trip (RallyPlayer -> ODA_Nutty -> RallyPlayer)
	studio.clear_compare_rig()
	await process_frame
	var swap_ok: bool = studio.swap_rig("ODA_Nutty") and studio.builder.bindings.size() == 15
	var back_ok: bool = studio.swap_rig("RallyPlayer") and studio.builder.bindings.size() == 15
	print("SWAP ROUNDTRIP: to_oda=%s back_to_orig=%s lockstep=%s" % [str(swap_ok), str(back_ok), str(lockstep_ok)])
	if not (swap_ok and back_ok and lockstep_ok):
		quit(2)
		return
	print("ODA_1V1_COMPARE_AUDIT_PASS")
	quit(0)
