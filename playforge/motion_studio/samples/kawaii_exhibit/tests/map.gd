extends SceneTree

const MAIN_SCENE := preload("res://addons/motion_studio_kawaii/web/main.tscn")
const EPS := 0.0001

func _initialize() -> void:
	call_deferred("_run")

func _check(ok: bool, message: String) -> bool:
	if ok:
		return true
	printerr("FAIL: ", message)
	quit(1)
	return false

func _pose_snapshot(subject: Node, names: Array[String]) -> Dictionary:
	var result := {}
	for name in names:
		var index: int = subject.skeleton.find_bone(name)
		if index >= 0:
			result[name] = subject.skeleton.get_bone_global_pose(index)
	return result

func _max_pose_delta(a: Dictionary, b: Dictionary) -> float:
	var maximum := 0.0
	for name in a:
		if not b.has(name):
			continue
		var xa: Transform3D = a[name]
		var xb: Transform3D = b[name]
		maximum = maxf(maximum, xa.origin.distance_to(xb.origin))
		maximum = maxf(maximum, xa.basis.get_rotation_quaternion().angle_to(xb.basis.get_rotation_quaternion()))
	return maximum

func _all_bones_finite(subject: Node) -> bool:
	for index in subject.skeleton.get_bone_count():
		var transform: Transform3D = subject.skeleton.get_bone_global_pose(index)
		if not transform.origin.is_finite() or not transform.basis.is_finite():
			return false
	return true

func _dynamic_tip(subject: Node) -> Vector3:
	var debug: Dictionary = subject.modifier.get_debug_chain_info()
	var dynamic: Dictionary = debug.get("dynamic_bones", {})
	if dynamic.is_empty():
		return Vector3(NAN, NAN, NAN)
	var last_index := -1
	for key in dynamic:
		last_index = maxi(last_index, int(key))
	return subject.skeleton.get_bone_global_pose(last_index).origin

func _run() -> void:
	var map := MAIN_SCENE.instantiate()
	root.add_child(map)
	await process_frame
	if not _check(map.actors.size() == 2, "main.tscn did not load both characters"): return
	var gray: Node = map.actors[0]
	var kano: Node = map.actors[1]
	if not _check(gray.skeleton.get_bone_count() > 0 and kano.skeleton.get_bone_count() > 0, "One character has no skeleton"): return
	if not _check(gray.modifier.get_chain_count() == gray.profile.chains().size() and kano.modifier.get_chain_count() == kano.profile.chains().size(), "Loaded Kawaii chains differ from settings"): return
	if not _check(gray.get_parent().position.is_equal_approx(Vector3(-0.58, 0.0, 0.0)) and kano.get_parent().position.is_equal_approx(Vector3(0.58, 0.0, 0.0)), "Character stage positions changed"): return
	if not _check(gray.profile != kano.profile and gray.profile.document != kano.profile.document, "Character settings are shared"): return
	print("PASS loaded GrayChan bones=", gray.skeleton.get_bone_count(), " chains=", gray.modifier.get_chain_count(), " pos=", gray.get_parent().position,
		"; Kano bones=", kano.skeleton.get_bone_count(), " chains=", kano.modifier.get_chain_count(), " pos=", kano.get_parent().position)

	for subject in [gray, kano]:
		var names: Array = map.clips[subject]
		var label := "GrayChan" if subject == gray else "Kano"
		if not _check(names.has("Run"), "%s state machine lacks Run: %s" % [label, str(names)]): return
		var pose_names: Array[String] = []
		for name in ["Root", "Pelvis", "Spine_01", "spine1", "Thigh_L", "L_leg1"]:
			if subject.skeleton.find_bone(name) >= 0:
				pose_names.append(name)
		if not _check(not pose_names.is_empty(), "%s has no representative pose bones" % subject.name): return
		subject.enabled = false
		map._play_clip(subject, names.find("Run"))
		if names.has("Idle"):
			subject.clip = "Idle"
			subject.player.play(subject.clip)
			subject.player.advance(0)
		else:
			subject.frame = 0
		subject.frame = 30
		subject.sample(true, false)
		var first_pose := _pose_snapshot(subject, pose_names)
		if names.has("Idle"):
			subject.clip = "Run"
			subject.player.play(subject.clip)
			subject.player.advance(0)
		subject.frame = 60 if names.has("Idle") else 0
		subject.sample(true, false)
		var second_pose := _pose_snapshot(subject, pose_names)
		if not _check(_max_pose_delta(first_pose, second_pose) > 0.01, "%s animation did not change sampled pose (delta %.6f)" % [label, _max_pose_delta(first_pose, second_pose)]): return
		print("PASS ", label, " animation pose delta=", _max_pose_delta(first_pose, second_pose), " states=", names, " sampled bones=", pose_names)

		# Run the actual subject/solver path for 60 frames and ensure the simulated tip moves.
		subject.enabled = true
		subject.frame = 0
		subject.sample(true, false)
		var tip_start := _dynamic_tip(subject)
		if not _check(tip_start.is_finite(), "%s has no finite dynamic Kawaii tip" % subject.name): return
		for _frame in 60:
			subject.advance()
		var tip_end := _dynamic_tip(subject)
		if not _check(_all_bones_finite(subject), "%s has non-finite bone transform after 60 frames" % subject.name): return
		if not _check(tip_end.is_finite() and tip_start.distance_to(tip_end) > 0.0005, "%s Kawaii tip did not move: %s -> %s" % [subject.name, tip_start, tip_end]): return
		print("PASS ", label, " 60-frame simulation finite; Kawaii tip delta=", tip_start.distance_to(tip_end))

	# Exercise the UI selection/tune command path without a browser bridge; _report is a no-op headlessly.
	map._receive([JSON.stringify({"action": "character", "value": 0})])
	var gray_before: Dictionary = gray.profile.document.duplicate(true)
	map._receive([JSON.stringify({"action": "character", "value": 1})])
	if not _check(map.actor == kano, "Character selection did not select Kano"): return
	var active_value: float = float(kano.modifier.modifier_specs[0].stiffness)
	var tuned := clampf(active_value * 0.5 + 0.1, 0.0, 1.0)
	map._receive([JSON.stringify({"action": "tune", "key": "stiffness", "value": tuned})])
	if not _check(gray.profile.document == gray_before, "Tuning Kano modified GrayChan settings"): return
	if not _check(kano.profile != gray.profile and not is_equal_approx(float(kano.modifier.modifier_specs[0].stiffness), active_value), "Kano tune was not isolated/applied"): return
	print("PASS character select and independent tune")

	# With dynamics reset, replaying the same clip/frame count must reproduce poses and tip state.
	map._play_clip(kano, map.clips[kano].find("Run"))
	kano.enabled = true
	kano.frame = 0
	kano.sample(true, false)
	for _frame in 30:
		kano.advance()
	var repeat_names: Array[String] = []
	for bone_name in ["Pelvis", "spine1", "L_leg1"]:
		if kano.skeleton.find_bone(bone_name) >= 0:
			repeat_names.append(bone_name)
	var first_replay := _pose_snapshot(kano, repeat_names)
	var first_tip := _dynamic_tip(kano)
	kano.frame = 0
	kano.sample(true, false)
	for _frame in 30:
		kano.advance()
	var second_replay := _pose_snapshot(kano, repeat_names)
	var second_tip := _dynamic_tip(kano)
	var repeat_delta := _max_pose_delta(first_replay, second_replay)
	if not _check(repeat_delta < EPS and first_tip.distance_to(second_tip) < EPS, "Frame reset replay diverged: pose %.7f tip %.7f" % [repeat_delta, first_tip.distance_to(second_tip)]): return
	print("PASS 30-frame reset replay reproducible; pose_delta=", repeat_delta, " tip_delta=", first_tip.distance_to(second_tip))

	print("PASS actual web/main.tscn map regression")
	quit(0)
