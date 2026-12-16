extends SceneTree

## Headless validation of the KawaiiPhysics official-demo reconstruction.
##  1. data integrity: 34 per-example cameras, characters, KP modifier specs parse through KawaiiModifiersCodec
##  2. camera parity: Godot cameras built from kps_scene.json == camera nodes in UE's own glTF export
##  3. per example: characters build (skeleton, retargeted base animation, KP chains resolve their root bones)
##  4. pose parity at UE capture frames: animation-driven bones vs UE component-space bone poses,
##     and KawaiiPhysics-simulated bones vs UE (reported per example; gross divergence fails)
## Writes test-results/kps_reconstruction_report.json.

const KpsWorldScript := preload("res://scripts/kps_world.gd")
const S_CM := 100.0

var _pass := 0
var _fail := 0
var _report := {"examples": {}, "camera_parity": {}, "summary": {}}


func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS ", msg)
	else:
		_fail += 1
		print("  FAIL ", msg)


func _initialize() -> void:
	call_deferred("_run")


func _ue_pose_to_godot(v: Array) -> Vector3:
	return Vector3(float(v[0]), float(v[2]), float(v[1])) * 0.01


func _component_space_positions(rt: Dictionary) -> Dictionary:
	var out := {}
	var skel: Skeleton3D = rt.skeleton
	var to_comp: Transform3D = rt.root.global_transform.affine_inverse() * skel.global_transform
	for i in skel.get_bone_count():
		out[skel.get_bone_name(i)] = (to_comp * skel.get_bone_global_pose(i)).origin
	return out


func _kp_bone_names(rt: Dictionary) -> Dictionary:
	var names := {}
	if rt.modifier == null:
		return names
	var skel: Skeleton3D = rt.skeleton
	for chain in rt.modifier.get("_chains"):
		for b in chain.bones:
			if not bool(b.is_dummy) and int(b.bone_idx) >= 0:
				names[skel.get_bone_name(int(b.bone_idx))] = true
	return names


func _run() -> void:
	var world: KpsWorld = KpsWorldScript.new()
	root.add_child(world)
	print("[1] data integrity")
	_check(world.load_data(), "kps_scene.json loads")
	var cams: Array = world.data.get("cameras", [])
	_check(cams.size() == 34, "34 per-example cameras (got %d)" % cams.size())
	var chars: Array = world.data.get("characters", [])
	_check(chars.size() >= 140, "characters captured (%d)" % chars.size())
	var parse_fail := 0
	var mod_total := 0
	for ch in chars:
		var parsed := KawaiiModifiersCodec.parse_document(ch.modifiers)
		if not bool(parsed.ok):
			parse_fail += 1
		mod_total += parsed.modifiers.size()
	_check(parse_fail == 0, "all KP modifier docs parse via KawaiiModifiersCodec (%d modifiers)" % mod_total)

	var have_export := KpsWorld.has_ue_export()
	if not have_export:
		print("  SKIP UE glTF export not present locally (.local-assets/ue_export) - run tools/kps_pipeline.py")
		_finish()
		return
	world.build(true)
	_check(world.load_errors.is_empty(), "world builds without load errors %s" % [world.load_errors])
	# Skin weights: every skinned vertex must carry normalized weights (UE 5.6's glTF exporter corrupts
	# variable-influence sections; KpsWorld repairs them from a sidecar FBX).
	var skin_bad := {}
	for glb in ["test_kano1", "GrayChan", "S_Chain", "SKM_Skirt", "S_Skirt"]:
		var inst := world._instantiate("characters/%s.glb" % glb)
		if inst == null:
			continue
		var bad := 0
		for n in inst.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			if mi.skin == null or mi.mesh == null:
				continue
			for si in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(si)
				var w: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
				var vcount: int = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
				var k := w.size() / maxi(1, vcount)
				for v in vcount:
					var sum := 0.0
					for j in k:
						sum += w[v * k + j]
					if absf(sum - 1.0) > 0.02:
						bad += 1
		inst.free()
		if bad > 0:
			skin_bad[glb] = bad
	_check(skin_bad.is_empty(), "skinned meshes carry normalized weights %s" % [skin_bad])

	print("[2] camera parity vs UE glTF export")
	var env := world.get_node_or_null("Environment/UE_Environment")
	var max_pos_err := 0.0
	var max_dir_err := 0.0
	var matched := 0
	if env != null:
		for id in world.cameras:
			var cam: Camera3D = world.cameras[id]
			var node := env.find_child(cam.name, true, false) as Node3D
			if node == null:
				continue
			var gcam: Camera3D = null
			for c in node.find_children("*", "Camera3D", true, false):
				gcam = c
			if gcam == null:
				continue
			matched += 1
			max_pos_err = maxf(max_pos_err, cam.global_position.distance_to(gcam.global_position))
			var fwd_a := -cam.global_basis.z.normalized()
			var fwd_b := -gcam.global_basis.z.normalized()
			max_dir_err = maxf(max_dir_err, fwd_a.angle_to(fwd_b))
	_report.camera_parity = {"matched": matched, "max_pos_err_m": max_pos_err, "max_dir_err_deg": rad_to_deg(max_dir_err)}
	_check(matched == 34, "all 34 cameras found in UE glTF (%d)" % matched)
	_check(max_pos_err < 0.001 and max_dir_err < deg_to_rad(0.05), "camera pose parity (pos %.5f m, dir %.4f deg)" % [max_pos_err, rad_to_deg(max_dir_err)])

	print("[3][4] per-example build + pose parity")
	var poses := {}
	for cf in world.capture_frames():
		var f := FileAccess.open(KpsWorld.EXPORT_DIR + "/poses_f%03d.json" % int(cf.frame), FileAccess.READ)
		if f != null:
			poses[int(cf.frame)] = JSON.parse_string(f.get_as_text())
	var anim_errs: Array[float] = []
	var kp_errs: Array[float] = []
	var unresolved_chains := 0
	for id in world.example_ids():
		var rts := world.activate_example(id, false)
		var ex := {"characters": rts.size(), "frames": {}}
		for rt in rts:
			var ch: Dictionary = rt.data
			if str(ch.glb) == "":
				continue
			if rt.skeleton == null:
				_check(false, "%s %s has skeleton" % [id, ch.key])
				continue
			var specs: Array = ch.modifiers.modifiers
			var resolvable := 0
			for s in specs:
				if rt.skeleton.find_bone(str(s.rootBone)) >= 0:
					resolvable += 1
			if int(rt.chains) != resolvable:
				unresolved_chains += 1
		for cf in world.capture_frames():
			var frame := int(cf.frame)
			world.simulate_to(int(cf.sim_steps))
			var ue: Dictionary = poses.get(frame, {})
			var a_sum := 0.0
			var a_n := 0
			var k_sum := 0.0
			var k_n := 0
			var k_max := 0.0
			for rt in rts:
				if rt.skeleton == null or not ue.has(str(rt.key)):
					continue
				var ue_bones: Dictionary = ue[str(rt.key)]
				var gd := _component_space_positions(rt)
				var kp := _kp_bone_names(rt)
				for bname in ue_bones:
					if not gd.has(bname):
						continue
					var err_cm: float = (gd[bname] as Vector3).distance_to(_ue_pose_to_godot(ue_bones[bname])) * S_CM
					if kp.has(bname):
						k_sum += err_cm
						k_n += 1
						k_max = maxf(k_max, err_cm)
					elif rt.player != null and float(rt.calibration.get("err_f060_cm", 99.0)) < 3.0 and float(rt.calibration.get("err_f120_cm", 99.0)) < 3.0:
						a_sum += err_cm
						a_n += 1
			var a_mean := a_sum / maxf(1.0, float(a_n))
			var k_mean := k_sum / maxf(1.0, float(k_n))
			ex.frames[str(frame)] = {"anim_bones": a_n, "anim_err_mean_cm": a_mean, "kp_bones": k_n, "kp_err_mean_cm": k_mean, "kp_err_max_cm": k_max}
			if a_n > 0:
				anim_errs.append(a_mean)
			if k_n > 0:
				kp_errs.append(k_mean)
		_report.examples[id] = ex
		print("   %-5s chars=%2d  f060 anim=%.2fcm kp=%.2fcm (max %.1f)  f120 anim=%.2fcm kp=%.2fcm" % [id, rts.size(),
			ex.frames.get("60", {}).get("anim_err_mean_cm", 0.0), ex.frames.get("60", {}).get("kp_err_mean_cm", 0.0), ex.frames.get("60", {}).get("kp_err_max_cm", 0.0),
			ex.frames.get("120", {}).get("anim_err_mean_cm", 0.0), ex.frames.get("120", {}).get("kp_err_mean_cm", 0.0)])
	var anim_mean := 0.0
	for e in anim_errs:
		anim_mean += e
	anim_mean /= maxf(1.0, float(anim_errs.size()))
	var kp_mean := 0.0
	for e in kp_errs:
		kp_mean += e
	kp_mean /= maxf(1.0, float(kp_errs.size()))
	_report.summary = {"anim_err_mean_cm": anim_mean, "kp_err_mean_cm": kp_mean, "unresolved_chains": unresolved_chains}
	_check(unresolved_chains == 0, "every KP chain with a valid root bone was built (%d mismatches)" % unresolved_chains)
	_check(anim_mean < 1.5, "calibrated animation-driven bones match UE pose (mean %.3f cm)" % anim_mean)
	_check(kp_mean < 25.0 and not is_nan(kp_mean), "KawaiiPhysics bones within gross-divergence bound (mean %.2f cm, reported per example)" % kp_mean)
	_finish()


func _finish() -> void:
	_report.summary["pass"] = _pass
	_report.summary["fail"] = _fail
	var dir := ProjectSettings.globalize_path("res://test-results")
	DirAccess.make_dir_recursive_absolute(dir)
	var f := FileAccess.open(dir + "/kps_reconstruction_report.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "  "))
	print("KPS_RECONSTRUCTION_%s pass=%d fail=%d" % ["PASS" if _fail == 0 else "FAIL", _pass, _fail])
	quit(0 if _fail == 0 else 1)
