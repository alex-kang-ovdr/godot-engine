extends SceneTree

const Export = preload("res://addons/playforge_motion/io/graph_export.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const IO = preload("res://addons/playforge_motion/io/motion_io.gd")
var checks: Array = []
var failures: Array = []

func _initialize():
	call_deferred("_run")

func check(condition: bool, label: String):
	checks.append({"name": label, "passed": condition})
	if not condition:
		failures.append(label)
		push_error(label)

func _difference(a: Transform3D, b: Transform3D, comparison: Dictionary):
	comparison.bone_samples += 1
	comparison.max_translation_m = maxf(comparison.max_translation_m, a.origin.distance_to(b.origin))
	for axis in range(3): comparison.max_basis_column_error = maxf(comparison.max_basis_column_error, (a.basis[axis] - b.basis[axis]).length())

func _comparison() -> Dictionary:
	return {"bone_samples": 0, "max_translation_m": 0.0, "max_basis_column_error": 0.0}

func _passed(comparison: Dictionary) -> bool:
	return comparison.bone_samples > 0 and comparison.max_translation_m < 0.00002 and comparison.max_basis_column_error < 0.00002

func _run():
	var doc = JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
	var configured = Model.preview_commands(doc, [
		{"op": "set_node", "node_id": "walk", "values": {"playback_speed": 0.7, "phase_offset": 0.2}},
		{"op": "set_node", "node_id": "run", "values": {"playback_speed": 1.3, "phase_offset": 0.1}},
		{"op": "set_node", "node_id": "upper", "values": {"weight": 0.42, "mask_bones": ["Chest"], "playback_speed": 0.9, "phase_offset": 0.15}},
		{"op": "asset_set_settings", "clip_id": "clip:walk", "values": {"range_start": 6, "range_end": 48, "root_motion": "preserve"}}
	])
	check(configured.ok, "Configure real three-way blend, source timing, work range and masked layer")
	if not configured.ok:
		print("GRAPH EXPORT RESULT: " + JSON.stringify(configured))
		quit(1)
		return
	doc = configured.document
	var before = JSON.stringify(doc)
	var options = {"fps": 24, "duration_frames": 48, "clip_id": "clip:test_graph", "name": "Graph_Baked_Test", "parameters": {"speed": 3.4}, "start_seconds": 0.125, "loop": false}
	var baked = Export.bake(doc, options)
	check(baked.ok, "Actual graph samples produce editable canonical clip")
	check(JSON.stringify(doc) == before, "Bake does not mutate source document or source clips")
	if not baked.ok:
		print("GRAPH EXPORT RESULT: " + JSON.stringify(baked))
		quit(1)
		return
	check(baked.clip.rootMotion == "preserve", "Evaluated root policy is not applied twice")
	check(baked.clip.tracks.size() == 153 and baked.report.scalar_keys == 7497, "All 17 bones and 9 channels baked at 49 samples")
	check(baked.clip.source.kind == "graph-bake" and baked.clip.source.graphBake.sourceDocumentSha256.length() == 64, "Bake provenance stores source document hash and recipe")
	check(baked.report.animation_tree_compiled == false and baked.report.warnings.size() >= 2, "Sampling and fixed-parameter limitations are explicit")
	check(baked.clip.source.graphBake.rootDeltaSamples.size() == 49, "Evaluated root delta retained separately from policy-adjusted pose")
	var imported = Model.preview_commands(doc, [{"op": "asset_import_clip", "clip": baked.clip, "skeleton": baked.skeleton}])
	check(imported.ok, "Baked clip enters the existing undoable asset_import_clip contract")
	var pose_comparison = _comparison()
	if imported.ok:
		for frame in range(49):
			var expected = Graph.evaluate(doc, options.start_seconds + float(frame) / 24.0, options.parameters)
			var actual = Model.sample_pose(imported.document, baked.clip.id, frame)
			for bone in baked.skeleton.bones:
				_difference(Model.local_transform(expected.locals[bone.id]), Model.local_transform(actual.locals[bone.id]), pose_comparison)
	check(_passed(pose_comparison), "Baked canonical local TRS matches graph including mixed rotations and masks")
	var saved = Export.save_scene(doc, "user://playforge_graph_baked_scene.tscn", options)
	check(saved.ok, "Save actual graph-baked Skeleton3D and AnimationPlayer scene")
	var native_comparison = _comparison()
	var world_comparison = _comparison()
	if saved.ok:
		check(saved.receipt.bytes > 1000 and saved.receipt.sha256.length() == 64, "Scene export receipt identifies actual bytes and source snapshot")
		check(saved.receipt.kind == "graph-scene" and saved.receipt.outputNodeId == "output" and saved.receipt.derivedClipId == baked.clip.id, "Scene receipt references source graph output instead of requiring a source baked clip")
		check(saved.report.saved_pose_verification.bone_samples == 833, "Scene writer reloads saved data and verifies all 833 poses")
		var packed = ResourceLoader.load(saved.path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
		check(packed is PackedScene, "ResourceLoader reloads real graph scene")
		if packed is PackedScene:
			var scene = packed.instantiate()
			root.add_child(scene)
			await process_frame
			check(scene.has_meta("playforge_graph_bake") and not scene.get_meta("playforge_graph_bake").animation_tree_compiled, "Scene retains explicit sampled-graph metadata")
			var player: AnimationPlayer = scene.get_node("AnimationPlayer")
			var skeleton: Skeleton3D = scene.get_node("Skeleton3D")
			check(player.get_animation_list().size() == 1 and skeleton.get_bone_count() == 17, "Standalone scene contains actual baked animation and same rig")
			player.play("Graph_Baked_Test")
			for frame in range(49):
				player.seek(float(frame) / 24.0, true)
				player.advance(0.0)
				var expected = Graph.evaluate(doc, options.start_seconds + float(frame) / 24.0, options.parameters)
				for index in range(skeleton.get_bone_count()):
					var bone = baked.skeleton.bones[index]
					var local = Transform3D(Basis(skeleton.get_bone_pose_rotation(index)).scaled_local(skeleton.get_bone_pose_scale(index)), skeleton.get_bone_pose_position(index))
					_difference(Model.local_transform(expected.locals[bone.id]), local, native_comparison)
					_difference(expected.world[bone.id], skeleton.get_bone_global_pose(index), world_comparison)
			scene.queue_free()
			await process_frame
	check(_passed(native_comparison), "Real AnimationPlayer matches graph at all sampled frames")
	check(_passed(world_comparison), "Real Skeleton3D FK world poses match graph evaluator")
	var fbx = IO.export_fbx(baked.clip, baked.skeleton, "user://playforge_graph_baked.fbx", {"range": "full", "root_motion": "preserve"})
	check(fbx.ok, "Baked graph clip exports through existing native FBX pipeline")
	var fbx_import = IO.import_fbx("user://playforge_graph_baked.fbx", {"fps": 24}) if fbx.ok else {"ok": false}
	check(fbx_import.ok, "Real Godot FBXDocument reads exported graph motion")
	var fbx_comparison = _comparison()
	if fbx_import.ok:
		var fbx_doc = doc.duplicate(true)
		fbx_doc.animationLibrary.clips = {fbx_import.clip.id: fbx_import.clip}
		fbx_doc.animationLibrary.skeletons = {fbx_import.skeleton.id: fbx_import.skeleton}
		for frame in range(49):
			var expected = Graph.evaluate(doc, options.start_seconds + float(frame) / 24.0, options.parameters)
			var actual = Model.sample_pose(fbx_doc, fbx_import.clip.id, frame, true)
			for index in range(baked.skeleton.bones.size()):
				_difference(Model.local_transform(expected.locals[baked.skeleton.bones[index].id]), Model.local_transform(actual.locals[fbx_import.skeleton.bones[index].id]), fbx_comparison)
	check(_passed(fbx_comparison), "Native FBX roundtrip preserves baked graph sample poses")
	var warned = doc.duplicate(true)
	Model.entity(warned.nodes, "footik").enabled = true
	var warning_bake = Export.bake(warned, {"duration_frames": 2})
	check(warning_bake.ok and warning_bake.report.diagnostics.any(func(d): return d.code == "IK_BYPASSED"), "Enabled IK remains explicit pass-through diagnostic in bake result")
	var invalid = doc.duplicate(true)
	invalid.edges = invalid.edges.filter(func(e): return e["to"] != "output")
	check(not Export.bake(invalid).ok, "Disconnected output rejects export")
	var parameter_branch = doc.duplicate(true)
	parameter_branch.defaultParameters.speed = 6.0
	Model.entity(parameter_branch.nodes, "run").erase("clipAssetId")
	check(Export.bake(parameter_branch, {"duration_frames": 2, "parameters": {"speed": 0.0}}).ok, "Bake validates requested parameter branch rather than failing on unused default branch")
	check(not Export.bake(parameter_branch, {"duration_frames": 2, "parameters": {"speed": 6.0}}).ok, "Selecting the unbound branch still rejects bake")
	check(not Export.bake(doc, {"fps": 0}).ok, "Reject invalid FPS before work")
	check(not Export.bake(doc, {"duration_frames": 4095}).ok, "Reject total scalar key budget overflow")
	check(not Export.bake(doc, {"parameters": {"speed": 99}}).ok, "Reject out-of-range graph parameters")
	check(not Export.bake(doc, {"output_id": "missing"}).ok, "Reject nonexistent output")
	check(not Export.bake(doc, {"shell": "unused"}).ok, "Reject unknown bake options")
	check(not Export.save_scene(doc, "user://bad_graph.json").ok, "Reject non-native scene extension")
	check(JSON.stringify(doc) == before, "Scene export and FBX verification keep source unchanged")
	print("GRAPH EXPORT RESULT: " + JSON.stringify({"engine": Engine.get_version_info().string, "checks": checks, "failures": failures, "canonical_clip": pose_comparison, "native_animation_player": native_comparison, "native_skeleton_world": world_comparison, "fbx_roundtrip": fbx_comparison, "scene_receipt": saved.get("receipt", {}), "native_animation_tree_compilation": false}))
	quit(0 if failures.is_empty() else 1)
