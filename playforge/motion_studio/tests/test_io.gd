extends SceneTree
const IO = preload("res://addons/playforge_motion/io/motion_io.gd")
var failures: Array = []
var checks: Array = []

func _initialize():
	call_deferred("_run")

func check(value: bool, name: String):
	checks.append({"name": name, "passed": value})
	if not value:
		failures.append(name)
		push_error("FAIL " + name)

func _sample(clip, bone, property, ai, frame):
	for track in clip.tracks.values():
		if track.boneId == bone.id and track.property == property and track.axis == ["x", "y", "z"][ai]:
			return IO.sample_track(track, frame, bone[property][ai])
	return float(bone[property][ai])

func compare_local(a, b, rig_a, rig_b, frames):
	var max_translation = 0.0
	var max_basis = 0.0
	var max_scale = 0.0
	for i in range(rig_a.bones.size()):
		var bone_a = rig_a.bones[i]
		var bone_b = rig_b.bones[i]
		for frame in range(frames + 1):
			var pa = Vector3.ZERO
			var pb = Vector3.ZERO
			var ra = []
			var rb = []
			for axis in range(3):
				max_scale = maxf(max_scale, absf(_sample(a, bone_a, "scale", axis, frame) - _sample(b, bone_b, "scale", axis, frame)))
				pa[axis] = _sample(a, bone_a, "translation", axis, frame)
				pb[axis] = _sample(b, bone_b, "translation", axis, frame)
				ra.append(_sample(a, bone_a, "rotation", axis, frame))
				rb.append(_sample(b, bone_b, "rotation", axis, frame))
			max_translation = maxf(max_translation, pa.distance_to(pb))
			var ba = IO.rotation_basis(ra)
			var bb = IO.rotation_basis(rb)
			max_basis = maxf(max_basis, maxf((ba.x - bb.x).length(), maxf((ba.y - bb.y).length(), (ba.z - bb.z).length())))
	return {"max_scale_error": max_scale, "max_translation_m": max_translation, "max_basis_component_norm": max_basis, "bone_samples": rig_a.bones.size() * (frames + 1)}

func _run():
	var document = JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
	var library = document.animationLibrary
	var clip = library.clips["clip:walk"].duplicate(true)
	clip.rootMotion = "preserve"
	var rig = library.skeletons[clip.skeletonId]
	var inspect = IO.inspect_fbx("res://samples/Walk_Fwd_ASCII_7400.fbx")
	check(inspect.ok and inspect.bone_count == 17 and inspect.takes.size() == 1, "Godot FBXDocument legacy sample preflight")
	var imported = IO.import_fbx("res://samples/Walk_Fwd_ASCII_7400.fbx", {"fps": 30})
	check(imported.ok, "Godot native FBX import")
	var legacy_comparison = {}
	if imported.ok:
		legacy_comparison = compare_local(clip, imported.clip, rig, imported.skeleton, 60)
		check(legacy_comparison.max_translation_m < 0.00001 and legacy_comparison.max_basis_component_norm < 0.00001, "Legacy exact-creator axis correction preserves canonical local pose")
		check(imported.report.warnings[0].contains("FrontAxisSign"), "Legacy correction explicit report")
	var binary_path = "res://addons/playforge_motion/io/fixtures/Walk_Fwd_Binary_7400.fbx"
	var binary_inspect = IO.inspect_fbx(binary_path)
	check(binary_inspect.ok and binary_inspect.format == "binary" and binary_inspect.bone_count == 17, "Actual Binary FBX fixture native preflight")
	var binary_import = IO.import_fbx(binary_path, {"fps": 30})
	check(binary_import.ok, "Actual Binary FBX fixture native import")
	var binary_comparison = {}
	if binary_import.ok:
		binary_comparison = compare_local(clip, binary_import.clip, rig, binary_import.skeleton, 60)
		check(binary_comparison.max_translation_m < 0.00001 and binary_comparison.max_basis_component_norm < 0.00001, "Binary FBX17bones x61frames canonical sampling")
	var exported = IO.export_fbx(clip, rig, "user://playforge_native_test.fbx", {"range": "full", "root_motion": "preserve"})
	check(exported.ok and exported.receipt.bytes > 1000 and exported.receipt.sha256.length() == 64, "Native GDScript FBX writer and receipt")
	var reimported = IO.import_fbx("user://playforge_native_test.fbx", {"fps": 30})
	check(reimported.ok, "Native FBX writer consumed by real Godot FBXDocument")
	var roundtrip = {}
	if reimported.ok:
		roundtrip = compare_local(clip, reimported.clip, rig, reimported.skeleton, 60)
		check(roundtrip.max_translation_m < 0.00001 and roundtrip.max_basis_component_norm < 0.00001, "17 bones x61frames full local TRS rotation/translation roundtrip")
		check(reimported.skeleton.id == rig.id, "FBX stable skeleton identity metadata")
		check(not str(reimported.report.warnings).contains("FrontAxisSign"), "Native writer needs no legacy axis correction")
	var stress_clip = clip.duplicate(true)
	for specification in [["Spine", "rotation", "x", 15.0], ["Spine", "rotation", "y", -20.0], ["Spine", "rotation", "z", 30.0], ["Foot_L", "scale", "x", 1.2]]:
		var id = ".".join(specification.slice(0, 3))
		stress_clip.tracks[id] = {"id": id, "boneId": specification[0], "property": specification[1], "axis": specification[2], "keys": [{"id": "k0", "frame": 0, "value": specification[3], "interpolation": "linear", "inTangent": 0, "outTangent": 0}, {"id": "k60", "frame": 60, "value": specification[3] * 0.7, "interpolation": "linear", "inTangent": 0, "outTangent": 0}]}
	var stress_export = IO.export_fbx(stress_clip, rig, "user://playforge_trs_test.fbx", {"root_motion": "preserve"})
	var stress_import = IO.import_fbx("user://playforge_trs_test.fbx", {"fps": 30}) if stress_export.ok else stress_export
	check(stress_export.ok and stress_import.ok, "Simultaneous XYZ rotation and positive nonuniform scale native I/O")
	var stress_comparison = {}
	if stress_import.ok:
		stress_comparison = compare_local(stress_clip, stress_import.clip, rig, stress_import.skeleton, 60)
		check(stress_comparison.max_translation_m < 0.00001 and stress_comparison.max_basis_component_norm < 0.00001 and stress_comparison.max_scale_error < 0.00001, "Canonical RzRyRx and scale preserved across actual native parser")
	var extracted = IO.export_fbx(clip, rig, "user://playforge_extract_test.fbx", {"root_motion": "extract"})
	check(extracted.ok and FileAccess.file_exists(extracted.sidecar_path), "Root-motion delta sidecar")
	if extracted.ok:
		var sidecar = JSON.parse_string(FileAccess.get_file_as_string(extracted.sidecar_path))
		check(absf(sidecar.samples[-1].translation[2] - 1.6) < 0.000001, "Root displacement reaches1.6meters")
	var native_animation = IO.to_animation(clip, rig)
	check(native_animation != null and native_animation.get_track_count() == 51, "Native Animation has51bone TRS tracks")
	var saved = IO.save_animation_library(library, "user://playforge_library_test.tres")
	check(saved.ok, "Save AnimationLibrary .tres")
	var reloaded = ResourceLoader.load("user://playforge_library_test.tres", "AnimationLibrary", ResourceLoader.CACHE_MODE_IGNORE)
	check(reloaded is AnimationLibrary and reloaded.get_animation_list().size() == library.clips.size(), "Reload native AnimationLibrary")
	var scene_saved = IO.save_preview_scene(library, "clip:walk", "user://playforge_scene_test.tscn")
	check(scene_saved.ok, "Save native Skeleton3D AnimationPlayer scene")
	var packed = ResourceLoader.load("user://playforge_scene_test.tscn", "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	check(packed is PackedScene, "Reload PackedScene")
	if packed is PackedScene:
		var scene = packed.instantiate()
		root.add_child(scene)
		await process_frame
		var player = scene.get_node("AnimationPlayer")
		player.play("Walk_Fwd")
		player.seek(0.5, true)
		player.advance(0.0)
		var skeleton = scene.get_node("Skeleton3D")
		var hip = skeleton.find_bone("Hips")
		check(absf(skeleton.get_bone_pose_position(hip).y - 1.045) < 0.00001, "Real AnimationPlayer applies absolute-local Hips pose")
		var arm = skeleton.find_bone("UpperArm_L")
		var target = IO.rotation_basis([0, 0, 70])
		var actual = Basis(skeleton.get_bone_pose_rotation(arm))
		check((actual.x - target.x).length() < 0.00001, "Real AnimationPlayer preserves nonidentity rest rotation")
		scene.queue_free()
		await process_frame
	var invalid = IO.import_fbx("res://samples/Walk_Fwd_ASCII_7400.fbx", {"fps": 0})
	check(not invalid.ok and invalid.error.code == "INVALID_FPS", "Invalid sampling input rejects before import")
	var missing = IO.inspect_fbx("user://does_not_exist.fbx")
	check(not missing.ok and missing.error.code == "FILE_NOT_FOUND", "Missing source gives explicit diagnostic")
	var report = {"engine": Engine.get_version_info().string, "checks": checks, "failures": failures, "legacy_comparison": legacy_comparison, "roundtrip": roundtrip, "stress_comparison": stress_comparison, "export_receipt": exported.get("receipt", {}), "native_binary_fixture": binary_comparison, "external_engine_compatibility": "not-validated"}
	print("PLAYFORGE_IO_RESULT=" + JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
