extends SceneTree
## Rebuild portable native resources and verify the files that were actually saved.
## godot --headless --path . --script res://tools/generate_samples.gd

const IO = preload("res://addons/playforge_motion/io/motion_io.gd")
const GraphExport = preload("res://addons/playforge_motion/io/graph_export.gd")
const SOURCE = "res://addons/playforge_motion/resources/default_document.json"
const OUT = "res://samples/generated/"
const CLIP_ID = "clip:walk"
const EPSILON = 0.00001
var checks: Array = []
var failures: Array = []

func _initialize() -> void:
	call_deferred("_run")

func _check(condition: bool, label: String) -> void:
	checks.append({"name": label, "passed": condition})
	if not condition:
		failures.append(label)
		push_error(label)

func _channel(clip: Dictionary, bone: Dictionary, property: String, axis: int, frame: float) -> float:
	for track in clip.tracks.values():
		if track.boneId == bone.id and track.property == property and track.axis == ["x", "y", "z"][axis]:
			return IO.sample_track(track, frame, float(bone[property][axis]))
	return float(bone[property][axis])

func _local(clip: Dictionary, bone: Dictionary, frame: int, root_policy: String) -> Transform3D:
	var translation = Vector3.ZERO
	var rotation = []
	var scale = Vector3.ONE
	for axis in range(3):
		var translation_frame = int(clip.rangeStart) if bone.parentId == null and axis != 1 and root_policy != "preserve" else frame
		translation[axis] = _channel(clip, bone, "translation", axis, translation_frame)
		rotation.append(_channel(clip, bone, "rotation", axis, frame))
		scale[axis] = _channel(clip, bone, "scale", axis, frame)
	return Transform3D(IO.rotation_basis(rotation).scaled_local(scale), translation)

func _error_accumulate(report: Dictionary, expected: Transform3D, actual: Transform3D) -> void:
	report.bone_samples += 1
	report.max_translation_m = maxf(report.max_translation_m, expected.origin.distance_to(actual.origin))
	for axis in range(3):
		report.max_basis_column_error = maxf(report.max_basis_column_error, (expected.basis[axis] - actual.basis[axis]).length())

func _empty_comparison() -> Dictionary:
	return {"bone_samples": 0, "max_translation_m": 0.0, "max_basis_column_error": 0.0}

func _compare_import(source: Dictionary, target: Dictionary, source_rig: Dictionary, target_rig: Dictionary) -> Dictionary:
	var report = _empty_comparison()
	if source_rig.bones.size() != target_rig.bones.size():
		report["error"] = "Bone count mismatch"
		return report
	for i in range(source_rig.bones.size()):
		for frame in range(int(source.durationFrames) + 1):
			_error_accumulate(report, _local(source, source_rig.bones[i], frame, "preserve"), _local(target, target_rig.bones[i], frame, "preserve"))
	return report

func _compare_player(scene: Node3D, library: Dictionary, mapping: Dictionary) -> Dictionary:
	var report = _empty_comparison()
	var player: AnimationPlayer = scene.get_node("AnimationPlayer")
	var skeleton: Skeleton3D = scene.get_node("Skeleton3D")
	for clip_id in mapping:
		var clip = library.clips[clip_id]
		var rig = library.skeletons[clip.skeletonId]
		player.stop()
		player.play(mapping[clip_id])
		for frame in range(int(clip.durationFrames) + 1):
			player.seek(float(frame) / float(clip.fps), true)
			player.advance(0.0)
			for i in range(rig.bones.size()):
				var actual = Transform3D(Basis(skeleton.get_bone_pose_rotation(i)).scaled_local(skeleton.get_bone_pose_scale(i)), skeleton.get_bone_pose_position(i))
				_error_accumulate(report, _local(clip, rig.bones[i], frame, str(clip.rootMotion)), actual)
	player.stop()
	return report

func _within_tolerance(report: Dictionary) -> bool:
	return not report.has("error") and report.bone_samples > 0 and report.max_translation_m < EPSILON and report.max_basis_column_error < EPSILON

func _artifact(path: String, kind: String) -> Dictionary:
	var bytes = FileAccess.get_file_as_bytes(path)
	var hash = HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(bytes)
	return {"path": path.trim_prefix("res://"), "kind": kind, "bytes": bytes.size(), "sha256": hash.finish().hex_encode()}

func _generate_graph_samples(document: Dictionary) -> Dictionary:
	var first_check = checks.size()
	var options = {"fps": 30, "duration_frames": 60, "clip_id": "clip:graph_demo", "name": "Graph_Locomotion", "parameters": {"speed": 3.4}, "loop": false}
	var baked = GraphExport.bake(document, options)
	_check(baked.ok, "Graph: bake actual blend and masked layer evaluator")
	if not baked.ok: return baked
	var library = {"schema": "playforge.animation-assets/v1", "clips": {baked.clip.id: baked.clip}, "skeletons": {baked.skeleton.id: baked.skeleton}}
	var library_path = OUT + "Graph_Locomotion.tres"
	var scene_path = OUT + "Graph_Locomotion_Preview.tscn"
	var fbx_path = OUT + "Graph_Locomotion_ASCII_7400.fbx"
	var library_save = IO.save_animation_library(library, library_path, baked.skeleton.id)
	_check(library_save.ok, "Graph: save real AnimationLibrary")
	var native_library = ResourceLoader.load(library_path, "AnimationLibrary", ResourceLoader.CACHE_MODE_IGNORE) if library_save.ok else null
	_check(native_library is AnimationLibrary and native_library.get_animation_list().size() == 1, "Graph: reload AnimationLibrary")
	if native_library is AnimationLibrary:
		for name in native_library.get_animation_list():
			native_library.get_animation(name).set_meta("playforge_graph_recipe", baked.clip.source.graphBake)
		_check(ResourceSaver.save(native_library, library_path) == OK, "Graph: retain bake recipe on native Animation")
		native_library = ResourceLoader.load(library_path, "AnimationLibrary", ResourceLoader.CACHE_MODE_IGNORE)
	var scene_save = GraphExport.save_scene(document, scene_path, options)
	_check(scene_save.ok, "Graph: save native scene and verify saved frames against evaluator")
	var library_comparison = {}
	if scene_save.ok and native_library is AnimationLibrary:
		var packed = ResourceLoader.load(scene_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
		_check(packed is PackedScene, "Graph: reload actual PackedScene")
		if packed is PackedScene:
			var scene = packed.instantiate()
			root.add_child(scene)
			await process_frame
			var player: AnimationPlayer = scene.get_node("AnimationPlayer")
			player.remove_animation_library("")
			player.add_animation_library("", native_library)
			library_comparison = _compare_player(scene, library, library_save.mapping)
			_check(_within_tolerance(library_comparison), "Graph: actual AnimationPlayer matches 1037 baked sample poses")
			scene.queue_free()
			await process_frame
	var fbx_save = IO.export_fbx(baked.clip, baked.skeleton, fbx_path, {"range": "full", "root_motion": "preserve"})
	_check(fbx_save.ok, "Graph: export actual ASCII FBX")
	var imported = IO.import_fbx(fbx_path, {"fps": 30}) if fbx_save.ok else {"ok": false}
	_check(imported.ok, "Graph: native FBXDocument reads generated graph FBX")
	var fbx_comparison = {}
	if imported.ok:
		fbx_comparison = _compare_import(baked.clip, imported.clip, baked.skeleton, imported.skeleton)
		_check(_within_tolerance(fbx_comparison), "Graph: native FBX roundtrip matches baked pose data")
	var artifacts = []
	for specification in [[library_path, "AnimationLibrary"], [scene_path, "PackedScene"], [fbx_path, "FBX-ASCII-7.4"]]:
		if FileAccess.file_exists(specification[0]): artifacts.append(_artifact(specification[0], specification[1]))
	var graph_checks = checks.slice(first_check)
	var graph_failures = graph_checks.filter(func(c): return not c.passed)
	var manifest = {"schema": "playforge.graph-sample-manifest/v1", "engine": Engine.get_version_info().string, "platform": OS.get_name(), "generated_at_utc": Time.get_datetime_string_from_system(true) + "Z", "generator": "tools/generate_samples.gd", "source": _artifact(SOURCE, "PlayForgeDocument"), "options": options, "artifacts": artifacts, "graph_bake": baked.report, "scene_verification": scene_save.get("report", {}).get("saved_pose_verification", {}), "verification": {"checks": graph_checks, "failures": graph_failures, "standalone_library": library_comparison, "native_fbx_roundtrip": fbx_comparison}, "animation_tree_compiled": false, "parameters_change_after_bake": false, "external_engine_compatibility": "not-validated"}
	var file = FileAccess.open(OUT + "graph_sample_manifest.json", FileAccess.WRITE)
	if file == null:
		_check(false, "Graph: save manifest")
		return {"ok": false}
	file.store_string(JSON.stringify(manifest, "  ") + "\n")
	file.close()
	return manifest

func _run() -> void:
	var source = JSON.parse_string(FileAccess.get_file_as_string(SOURCE))
	if not source is Dictionary or not source.has("animationLibrary"):
		push_error("Cannot read the bundled source document")
		quit(1)
		return
	var library: Dictionary = source.animationLibrary
	var clip: Dictionary = library.clips[CLIP_ID]
	var rig: Dictionary = library.skeletons[clip.skeletonId]
	var directory_error = DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_check(directory_error == OK, "Create sample output directory")
	var library_path = OUT + "ForgeBiped_Animations.tres"
	var scene_path = OUT + "ForgeBiped_Preview.tscn"
	var fbx_path = OUT + "Walk_Fwd_Native_7400.fbx"
	var library_save = IO.save_animation_library(library, library_path, clip.skeletonId)
	var scene_save = IO.save_preview_scene(library, CLIP_ID, scene_path)
	var fbx_save = IO.export_fbx(clip, rig, fbx_path, {"range": "full", "root_motion": "preserve"})
	_check(library_save.ok, "Save all same-rig AnimationLibrary animations")
	_check(scene_save.ok, "Save Skeleton3D and AnimationPlayer PackedScene")
	_check(fbx_save.ok, "Export actual ASCII FBX7.4 Walk with preserved root motion")
	var native_library = ResourceLoader.load(library_path, "AnimationLibrary", ResourceLoader.CACHE_MODE_IGNORE) if library_save.ok else null
	_check(native_library is AnimationLibrary and native_library.get_animation_list().size() == library_save.get("mapping", {}).size(), "Reload standalone AnimationLibrary from disk")
	if native_library is AnimationLibrary:
		for clip_id in library_save.mapping:
			var animation = native_library.get_animation(library_save.mapping[clip_id])
			_check(animation.get_track_count() == rig.bones.size() * 3 and animation.get_meta("playforge_clip_id") == clip_id and animation.get_meta("playforge_skeleton_id") == rig.id, "Animation metadata and 51 TRS tracks: " + clip_id)
	var packed = ResourceLoader.load(scene_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) if scene_save.ok else null
	_check(packed is PackedScene, "Reload preview PackedScene from disk")
	var scene_comparison = {}
	var library_comparison = {}
	if packed is PackedScene and native_library is AnimationLibrary:
		var scene = packed.instantiate()
		root.add_child(scene)
		await process_frame
		scene_comparison = _compare_player(scene, library, library_save.mapping)
		_check(_within_tolerance(scene_comparison), "Saved scene AnimationPlayer applies every source frame and bone")
		var player: AnimationPlayer = scene.get_node("AnimationPlayer")
		player.remove_animation_library("")
		player.add_animation_library("", native_library)
		library_comparison = _compare_player(scene, library, library_save.mapping)
		_check(_within_tolerance(library_comparison), "Reloaded standalone library applies every source frame and bone")
		scene.queue_free()
		await process_frame
	var imported = IO.import_fbx(fbx_path, {"fps": clip.fps}) if fbx_save.ok else {"ok": false}
	_check(imported.ok, "Godot FBXDocument reimports saved FBX")
	var fbx_comparison = {}
	if imported.ok:
		fbx_comparison = _compare_import(clip, imported.clip, rig, imported.skeleton)
		_check(_within_tolerance(fbx_comparison), "Native FBX reimport preserves 17 bones across 61 frames")
	var artifacts = []
	for specification in [[library_path, "AnimationLibrary"], [scene_path, "PackedScene"], [fbx_path, "FBX-ASCII-7.4"]]:
		if FileAccess.file_exists(specification[0]):
			artifacts.append(_artifact(specification[0], specification[1]))
	var manifest = {
		"schema": "playforge.native-sample-manifest/v1",
		"engine": Engine.get_version_info().string,
		"platform": OS.get_name(),
		"generated_at_utc": Time.get_datetime_string_from_system(true) + "Z",
		"generator": "tools/generate_samples.gd",
		"source": _artifact(SOURCE, "PlayForgeDocument"),
		"skeleton_id": rig.id,
		"clip_mapping": library_save.get("mapping", {}),
		"resource_root_motion": "Uses each source clip rootMotion policy",
		"fbx_root_motion": "preserve",
		"fbx_range": "full",
		"coordinate_profile": "canonical meter / Y-up / local TRS / Rz*Ry*Rx degrees; FBX centimeter",
		"artifacts": artifacts,
		"verification": {"checks": checks.duplicate(true), "failures": failures.duplicate(true), "tolerance": EPSILON, "preview_scene": scene_comparison, "standalone_library": library_comparison, "native_fbx_roundtrip": fbx_comparison},
		"external_engine_compatibility": "not-validated"
	}
	var manifest_file = FileAccess.open(OUT + "native_sample_manifest.json", FileAccess.WRITE)
	if manifest_file == null:
		push_error("Cannot save sample verification manifest")
		quit(1)
		return
	manifest_file.store_string(JSON.stringify(manifest, "  ") + "\n")
	manifest_file.close()
	var graph_manifest = await _generate_graph_samples(source)
	print("PLAYFORGE_SAMPLE_RESULT=" + JSON.stringify(manifest))
	print("PLAYFORGE_GRAPH_SAMPLE_RESULT=" + JSON.stringify(graph_manifest))
	quit(0 if failures.is_empty() else 1)
