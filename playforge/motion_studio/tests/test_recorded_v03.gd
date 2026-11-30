extends SceneTree
## Independently reload the files recorded through the native editor UI.
## Does not generate or overwrite the source session, FBX or TSCN fixtures.

const Controller = preload("res://addons/playforge_motion/controller.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const IO = preload("res://addons/playforge_motion/io/motion_io.gd")
const BASE = "res://samples/recorded_v03/"
const SESSION = "Native_v03_Review_Session.json"
const FBX = "GUI_IK_Baked_v03_Final.fbx"
const SCENE = "GUI_IK_Graph_v03_Final.tscn"
const TOLERANCE = 0.00002
const FPS = 30
const FRAME_COUNT = 61
const BONE_COUNT = 17
var checks: Array = []
var failures: Array = []
var report: Dictionary = {}
var controller

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, label: String) -> void:
	checks.append({"name":label, "passed":condition})
	if condition:
		print("PASS: " + label)
	else:
		failures.append(label)
		push_error(label)

func _hash(bytes: PackedByteArray) -> String:
	var context = HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(bytes)
	return context.finish().hex_encode()

func _file_record(filename: String) -> Dictionary:
	var bytes = FileAccess.get_file_as_bytes(BASE + filename)
	return {"filename":filename, "bytes":bytes.size(), "sha256":_hash(bytes)}

func _comparison() -> Dictionary:
	return {"bone_samples":0, "max_translation_m":0.0, "max_basis_column_error":0.0}

func _difference(expected: Transform3D, actual: Transform3D, comparison: Dictionary) -> void:
	comparison.bone_samples += 1
	comparison.max_translation_m = maxf(comparison.max_translation_m, expected.origin.distance_to(actual.origin))
	for axis in range(3):
		comparison.max_basis_column_error = maxf(comparison.max_basis_column_error, (expected.basis[axis] - actual.basis[axis]).length())

func _passed(comparison: Dictionary) -> bool:
	return comparison.bone_samples == FRAME_COUNT * BONE_COUNT and comparison.max_translation_m < TOLERANCE and comparison.max_basis_column_error < TOLERANCE

func _array3(value: Array) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2]))

func _key_frame(document: Dictionary, key_id: String) -> float:
	var keys = document.animationLibrary.clips["clip:walk"].tracks["UpperLeg_L.rotation.x"].keys
	return float(Model.entity(keys, key_id).get("frame", -1))

func _collect(node: Node, kind: String, output: Array) -> void:
	if node.is_class(kind): output.append(node)
	for child in node.get_children(): _collect(child, kind, output)

func _native_comparison(scene: Node, skeleton: Skeleton3D, player: AnimationPlayer, animation_name: String, expected_poses: Array, skeleton_data: Dictionary) -> Dictionary:
	var local_comparison = _comparison()
	var world_comparison = _comparison()
	var hierarchy_matches = skeleton.get_bone_count() == skeleton_data.bones.size()
	for bone in skeleton_data.bones:
		var index = skeleton.find_bone(bone.id)
		if index < 0:
			hierarchy_matches = false
			continue
		var parent_index = skeleton.get_bone_parent(index)
		if bone.parentId == null:
			hierarchy_matches = hierarchy_matches and parent_index == -1
		else:
			hierarchy_matches = hierarchy_matches and parent_index >= 0 and str(skeleton.get_bone_name(parent_index)) == bone.parentId
	if not hierarchy_matches:
		return {"local":local_comparison, "world":world_comparison, "hierarchy_matches":false}
	player.play(animation_name)
	for frame in range(expected_poses.size()):
		player.seek(float(frame) / FPS, true)
		player.advance(0.0)
		var expected = expected_poses[frame]
		for bone in skeleton_data.bones:
			var index = skeleton.find_bone(bone.id)
			var actual_local = Transform3D(Basis(skeleton.get_bone_pose_rotation(index)).scaled_local(skeleton.get_bone_pose_scale(index)), skeleton.get_bone_pose_position(index))
			if bone.parentId == null: actual_local = skeleton.global_transform * actual_local
			_difference(Model.local_transform(expected.locals[bone.id]), actual_local, local_comparison)
			_difference(expected.world[bone.id], skeleton.global_transform * skeleton.get_bone_global_pose(index), world_comparison)
	return {"local":local_comparison, "world":world_comparison, "hierarchy_matches":true, "animation":animation_name, "scene_name":str(scene.name)}

func _finish() -> void:
	report.checks = checks
	report.failures = failures
	report.passed = failures.is_empty()
	report.check_count = checks.size()
	report.passed_count = checks.size() - failures.size()
	report.created_at = Time.get_datetime_string_from_system(true) + "Z"
	var file = FileAccess.open(BASE + "validation.json", FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report, "\t", true, true) + "\n")
		file.close()
	else:
		push_error("Cannot write recorded_v03/validation.json")
		failures.append("Write validation report")
	if is_instance_valid(controller): controller.free()
	print("RECORDED V03 RESULT: " + JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)

func _run() -> void:
	report = {"schema":"playforge.recorded-v03-validation/1", "engine":Engine.get_version_info().string, "platform":OS.get_name(), "fps":FPS, "duration_frames":60, "sample_frames":FRAME_COUNT, "bones":BONE_COUNT, "pose_tolerance":TOLERANCE, "method":"Read recorded files; Controller session load, Graph evaluation, canonical clip sampling, actual FBXDocument scene generation, actual AnimationPlayer and Skeleton3D playback", "files":{}, "comparisons":{}}
	for filename in [SESSION, FBX, SCENE]: report.files[filename] = _file_record(filename)
	var saved = JSON.parse_string(FileAccess.get_file_as_string(BASE + SESSION))
	check(saved is Dictionary, "Recorded native session is readable JSON")
	if not saved is Dictionary: _finish(); return
	controller = Controller.new()
	root.add_child(controller)
	controller.configure()
	var loaded = controller.load_session(BASE + SESSION)
	check(loaded.ok, "Actual Controller.load_session validates and restores recorded native session")
	if not loaded.ok:
		report.load_error = loaded
		_finish(); return
	var session_before = JSON.stringify(controller.journal.export_session(), "", true, true)
	var view = controller.journal.get_view()
	check(controller.journal.entries.size() >= 5 and controller.journal.branches.size() == 1, "Recorded authoring commits and original Main branch survive load")
	var live_id = str(controller.journal.cursor_id)
	check(view.review_id == "c002" and view.selected_id == "c002" and view.cursor_id == live_id and view.revision == controller.journal.entry(live_id).revision and view.reviewing and not view.editable, "Review c002 stays separate from the saved live cursor and revision")
	var c000 = controller.journal.snapshot("c000")
	var c001 = controller.journal.snapshot("c001")
	var c002 = controller.journal.snapshot("c002")
	var c003 = controller.journal.snapshot("c003")
	var c004 = controller.journal.snapshot("c004")
	check(view.document == c002 and view.live_document == controller.journal.snapshot(live_id), "Displayed review and live documents match their saved snapshots")
	check(_key_frame(c000, "key_15") == 15 and _key_frame(c000, "key_30") == 30 and _key_frame(c001, "key_15") == 20 and _key_frame(c001, "key_30") == 35, "Recorded key IDs moved exactly from 15/30 to 20/35")
	var key_commands = controller.journal.entry("c001").arguments.commands
	check(key_commands.size() == 1 and key_commands[0].op == "asset_transform_keys" and key_commands[0].selection.size() == 2 and key_commands[0].frame_offset == 5 and controller.journal.entry("c001").changes.size() == 2, "Two-key move is one semantic command and one commit with two changes")
	var navigation = controller.journal.navigation
	check(navigation.size() == 2 and navigation[0]["from"] == "c001" and navigation[0]["to"] == "c000" and navigation[0].revision == 2 and navigation[1]["from"] == "c000" and navigation[1]["to"] == "c001" and navigation[1].revision == 3, "Saved Undo/Redo navigation records c001 to c000 to c001 without duplicate commits")
	var ik = Model.entity(c002.nodes, "footik")
	check(ik.enabled and ik.ikRootBone == "UpperLeg_L" and ik.ikMidBone == "LowerLeg_L" and ik.ikTipBone == "Foot_L" and is_equal_approx(ik.weight, 1.0) and _array3(ik.ikTarget).distance_to(Vector3(-0.12, 0.38, 0.15)) < 0.000001 and _array3(ik.ikPole).distance_to(Vector3(-0.12, 0.41, 0.56)) < 0.000001, "Recorded IK chain, target, pole and full influence match native settings")
	check(controller.journal.entry("c004").source == "agent" and controller.journal.entry("c004").arguments.commands.size() == 2 and is_equal_approx(c004.defaultParameters.speed, 3.4) and is_equal_approx(c004.defaultParameters.blend, 0.72) and is_equal_approx(Model.entity(c004.events, "stabilise").strength, 0.72), "Agent commit records speed 3.4, blend 0.72 and stabilise strength 0.72")
	var request_id = controller.journal.entry("c004").requestId
	check(not request_id.is_empty() and controller.journal.request_receipts.has(request_id) and controller.journal.request_receipts[request_id].commit_id == "c004", "Agent request identity survives session load")
	check(controller.artifacts.size() >= 2 and controller.artifacts == saved.artifactEvents, "All recorded artifact receipts survive Controller load")
	var fbx_receipt = {}
	var scene_receipt = {}
	var historical_receipts = []
	var historical_files = []
	for receipt in controller.artifacts:
		if str(receipt.filename) not in [FBX, SCENE]:
			historical_receipts.append(receipt.duplicate(true))
			if str(receipt.filename).get_file() == receipt.filename and FileAccess.file_exists(BASE + str(receipt.filename)):
				var historical_file = _file_record(receipt.filename)
				historical_files.append(historical_file)
				check(historical_file.sha256 == receipt.sha256 and historical_file.bytes == receipt.bytes, "Preserved historical output bytes match original receipt for " + str(receipt.filename))
			continue
		var basename_valid = str(receipt.filename).get_file() == receipt.filename and str(receipt.filename) in [FBX, SCENE]
		var actual = report.files.get(receipt.filename, {})
		check(basename_valid and receipt.get("bytes", -1) == actual.get("bytes", -2) and receipt.get("sha256", "") == actual.get("sha256", "missing"), "Receipt basename, byte count and SHA-256 match actual " + str(receipt.filename))
		check(receipt.sourceRevision == controller.journal.entry(receipt.sourceCommitId).revision, "Receipt revision resolves to its source commit for " + str(receipt.filename))
		if receipt.kind == "fbx-export": fbx_receipt = receipt
		elif receipt.kind == "graph-scene": scene_receipt = receipt
	check(fbx_receipt.has("sourceCommitId") and fbx_receipt.get("range") == "work" and fbx_receipt.get("rootMotion") == "in_place" and scene_receipt.has("sourceCommitId") and scene_receipt.get("outputNodeId") == "output", "Selected FBX work/in_place and Graph Scene output receipts identify their actual source commits")
	if fbx_receipt.is_empty() or scene_receipt.is_empty(): _finish(); return
	var clip_id = str(fbx_receipt.clipId)
	var bake_snapshot = controller.journal.snapshot(fbx_receipt.sourceCommitId)
	var baked_clip = bake_snapshot.animationLibrary.clips.get(clip_id, {})
	var bake_source_id = str(baked_clip.get("source", {}).get("commitId", ""))
	var bake_source = controller.journal.snapshot(bake_source_id)
	var scene_source = controller.journal.snapshot(scene_receipt.sourceCommitId)
	check(not baked_clip.is_empty() and not bake_source.is_empty() and not bake_source.animationLibrary.clips.has(clip_id) and baked_clip.source.kind == "graph-bake" and bake_source_id == controller.journal.entry(fbx_receipt.sourceCommitId).parentId and baked_clip.source.revision == controller.journal.entry(bake_source_id).revision, "Selected editable Bake first appears at its recorded commit with exact parent source provenance")
	if baked_clip.is_empty(): _finish(); return
	var recipe = baked_clip.source.graphBake
	var key_count = 0
	for track in baked_clip.tracks.values(): key_count += track.keys.size()
	check(baked_clip.durationFrames == 60 and baked_clip.fps == 30 and baked_clip.tracks.size() == 153 and key_count == 9333 and baked_clip.rootMotion == "preserve" and recipe.parameters == bake_source.defaultParameters and recipe.rootDeltaSamples.size() == FRAME_COUNT, "Recorded Bake contains 153 editable scalar tracks and 9333 keys for 61 samples")
	var prepared2 = Graph.prepare(bake_source, str(recipe.outputId))
	var prepared4 = Graph.prepare(scene_source, str(scene_receipt.outputNodeId))
	check(prepared2.ok and prepared4.ok, "Recorded IK and Agent source snapshots prepare successfully")
	if not prepared2.ok or not prepared4.ok: _finish(); return
	check(recipe.get("sourceDocumentHashScheme") == Graph.SOURCE_HASH_SCHEME and prepared2.program.get_source_hash() == recipe.sourceDocumentSha256, "Selected baked clip canonical source hash matches its precision-restored source snapshot")
	check(scene_receipt.get("sourceDocumentHashScheme") == Graph.SOURCE_HASH_SCHEME and prepared4.program.get_source_hash() == scene_receipt.sourceDocumentSha256, "Selected Graph Scene canonical receipt hash matches its precision-restored source snapshot")
	var disabled = bake_source.duplicate(true)
	Model.entity(disabled.nodes, "footik").enabled = false
	var before_ik = Graph.prepare(disabled)
	var source2_poses: Array = []
	var source4_poses: Array = []
	var graph_ok = true
	var ik_metrics = {"sample_frames":0, "max_tip_distance_m":0.0, "max_segment_length_change_m":0.0, "clamped_frames":0, "diagnostic_codes":[]}
	var canonical_local = _comparison()
	var canonical_world = _comparison()
	var skeleton_data = bake_snapshot.animationLibrary.skeletons[baked_clip.skeletonId]
	var pre_agent = Graph.prepare(c002)
	var different_sources = 0.0
	for frame in range(FRAME_COUNT):
		var pose2 = prepared2.program.evaluate(float(frame) / FPS, recipe.parameters)
		var pose4 = prepared4.program.evaluate(float(frame) / FPS)
		if not pose2.ok or not pose4.ok:
			graph_ok = false
			break
		source2_poses.append(pose2)
		source4_poses.append(pose4)
		var pre = before_ik.program.evaluate(float(frame) / FPS, recipe.parameters)
		graph_ok = graph_ok and pose2.ik.has("footik") and pre.ok
		if pose2.ik.has("footik") and pre.ok:
			var info = pose2.ik.footik
			ik_metrics.sample_frames += 1
			ik_metrics.max_tip_distance_m = maxf(ik_metrics.max_tip_distance_m, pose2.world["Foot_L"].origin.distance_to(_array3(ik.ikTarget)))
			if info.clamped: ik_metrics.clamped_frames += 1
			for pair in [["UpperLeg_L", "LowerLeg_L"], ["LowerLeg_L", "Foot_L"]]:
				var old_length = pre.world[pair[0]].origin.distance_to(pre.world[pair[1]].origin)
				var new_length = pose2.world[pair[0]].origin.distance_to(pose2.world[pair[1]].origin)
				ik_metrics.max_segment_length_change_m = maxf(ik_metrics.max_segment_length_change_m, absf(old_length - new_length))
		for diagnostic in pose2.diagnostics:
			if not ik_metrics.diagnostic_codes.has(diagnostic.code): ik_metrics.diagnostic_codes.append(diagnostic.code)
		var actual = Model.sample_pose(bake_snapshot, clip_id, frame)
		var older = pre_agent.program.evaluate(float(frame) / FPS)
		graph_ok = graph_ok and actual.ok
		for bone in skeleton_data.bones:
			_difference(Model.local_transform(pose2.locals[bone.id]), Model.local_transform(actual.locals[bone.id]), canonical_local)
			_difference(pose2.world[bone.id], actual.world[bone.id], canonical_world)
			different_sources = maxf(different_sources, (older.world[bone.id].basis.x - pose4.world[bone.id].basis.x).length())
	check(graph_ok and source2_poses.size() == FRAME_COUNT and source4_poses.size() == FRAME_COUNT, "Actual graphs evaluate all 61 frames for both recorded output source snapshots")
	check(ik_metrics.sample_frames == FRAME_COUNT and ik_metrics.max_tip_distance_m < TOLERANCE and ik_metrics.max_segment_length_change_m < TOLERANCE and ik_metrics.clamped_frames == 0, "Recorded IK reaches its target and preserves both segment lengths over every sample")
	check(_passed(canonical_local), "Recorded editable baked clip local poses match its source graph at all 1037 bone samples")
	check(_passed(canonical_world), "Recorded editable baked clip FK world poses match its source graph at all 1037 bone samples")
	check(different_sources > 0.001, "Final Graph Scene pose measurably reflects Agent parameters compared with pre-Agent c002")
	report.ik = ik_metrics
	report.comparisons.baked_clip_local_vs_source = canonical_local
	report.comparisons.baked_clip_world_vs_source = canonical_world
	report.sources = {"baked_clip":{"clip_id":clip_id, "commit":bake_source_id, "revision":baked_clip.source.revision, "asset_commit":fbx_receipt.sourceCommitId, "parameters":recipe.parameters, "source_document_sha256":prepared2.program.get_source_hash(), "source_document_hash_scheme":prepared2.program.get_source_hash_scheme()}, "graph_scene":{"commit":scene_receipt.sourceCommitId, "revision":scene_receipt.sourceRevision, "parameters":scene_source.defaultParameters, "source_document_sha256":prepared4.program.get_source_hash(), "source_document_hash_scheme":prepared4.program.get_source_hash_scheme()}, "review_commit":view.review_id, "live_commit":live_id, "revision":view.revision, "commit_count":controller.journal.entries.size(), "artifact_receipt_count":controller.artifacts.size(), "undo_redo_navigation_events":navigation.size()}
	report.historical_receipts = historical_receipts
	report.historical_files = historical_files
	report.legacy_graph_bakes = []
	for historical_clip in c003.animationLibrary.clips.values():
		var historical_source = historical_clip.get("source", {})
		var historical_recipe = historical_source.get("graphBake", {})
		if historical_source.get("kind") == "graph-bake" and not historical_recipe.has("sourceDocumentHashScheme"):
			report.legacy_graph_bakes.append({"clip_id":historical_clip.id, "source_commit_id":historical_source.get("commitId", ""), "source_revision":historical_source.get("revision", -1), "source_document_sha256":historical_recipe.get("sourceDocumentSha256", ""), "hash_scope":"legacy-godot-variant-json", "retained_unchanged":true})
	report.legacy_scope = "Earlier receipts and recipes without sourceDocumentHashScheme retain their original Godot Variant JSON digest. They are historical records; the canonical digest checks apply only to the selected final outputs. No historical digest or file was rewritten."
	if not graph_ok: _finish(); return

	# Use the recorded export policy when constructing the FBX reference.
	var export_document = bake_snapshot.duplicate(true)
	export_document.animationLibrary.clips[clip_id].rootMotion = fbx_receipt.rootMotion
	var export_poses: Array = []
	var policy_comparison = _comparison()
	for frame in range(FRAME_COUNT):
		var sampled = Model.sample_pose(export_document, clip_id, frame)
		export_poses.append({"locals":sampled.preview_locals, "world":sampled.world})
		for bone in skeleton_data.bones:
			_difference(Model.local_transform(source2_poses[frame].locals[bone.id]), Model.local_transform(sampled.preview_locals[bone.id]), policy_comparison)
	check(_passed(policy_comparison), "Recorded work/in_place FBX policy preserves this already in-place graph pose")
	report.comparisons.fbx_export_policy_vs_source = policy_comparison
	var imported = IO.import_fbx(BASE + FBX, {"fps":FPS})
	check(imported.ok, "Actual Godot FBXDocument import reconstructs the recorded FBX clip")
	var imported_local = _comparison()
	var imported_world = _comparison()
	if imported.ok:
		check(imported.report.format == "ascii" and imported.clip.durationFrames == 60 and imported.clip.fps == FPS and imported.skeleton.bones.size() == BONE_COUNT and imported.clip.source.contentSha256 == fbx_receipt.sha256, "FBX import reports actual format, duration, rig size and source file hash")
		check(Model.same_skeleton(skeleton_data, imported.skeleton), "Imported FBX retains bone IDs, hierarchy and rest transforms")
		var imported_document = bake_source.duplicate(true)
		imported_document.animationLibrary.clips = {imported.clip.id:imported.clip}
		imported_document.animationLibrary.skeletons = {imported.skeleton.id:imported.skeleton}
		for frame in range(FRAME_COUNT):
			var actual = Model.sample_pose(imported_document, imported.clip.id, frame, true)
			for bone in skeleton_data.bones:
				_difference(Model.local_transform(export_poses[frame].locals[bone.id]), Model.local_transform(actual.locals[bone.id]), imported_local)
				_difference(export_poses[frame].world[bone.id], actual.world[bone.id], imported_world)
	check(_passed(imported_local), "Imported FBX canonical local poses match all 1037 exported bone samples")
	check(_passed(imported_world), "Imported FBX canonical FK world poses match all 1037 exported bone samples")
	report.comparisons.fbx_import_local = imported_local
	report.comparisons.fbx_import_world = imported_world
	var fbx_metadata = {}
	for line in FileAccess.get_file_as_string(BASE + FBX).split("\n"):
		if line.begins_with("; PlayForgeMeta: "):
			fbx_metadata = JSON.parse_string(Marshalls.base64_to_utf8(line.trim_prefix("; PlayForgeMeta: ").strip_edges()))
			break
	check(fbx_metadata.get("schema") == "playforge.fbx-identity/v1" and fbx_metadata.get("clip_id") == clip_id and fbx_metadata.get("skeleton_id") == baked_clip.skeletonId and fbx_metadata.get("bones", []).size() == BONE_COUNT and fbx_metadata.get("loop") == false, "Embedded FBX identity metadata matches the recorded baked clip and rig")
	var fbx_state = FBXState.new()
	fbx_state.create_animations = true
	fbx_state.handle_binary_image_mode = 0
	var fbx_document = FBXDocument.new()
	var fbx_error = fbx_document.append_from_file(ProjectSettings.globalize_path(BASE + FBX), fbx_state)
	check(fbx_error == OK, "Independent FBXDocument directly opens recorded FBX without import cache")
	var native_fbx = {"local":_comparison(), "world":_comparison(), "hierarchy_matches":false}
	if fbx_error == OK:
		var fbx_scene = fbx_document.generate_scene(fbx_state, FPS)
		check(fbx_scene != null, "FBXDocument generates actual native scene for playback")
		if fbx_scene != null:
			root.add_child(fbx_scene)
			await process_frame
			var skeletons = []; var players = []
			_collect(fbx_scene, "Skeleton3D", skeletons)
			_collect(fbx_scene, "AnimationPlayer", players)
			check(skeletons.size() == 1 and players.size() == 1, "Native FBX scene contains one rig and AnimationPlayer")
			if skeletons.size() == 1 and players.size() == 1:
				var names = Array(players[0].get_animation_list()).filter(func(value): return str(value) != "RESET")
				if names.size() == 1: native_fbx = _native_comparison(fbx_scene, skeletons[0], players[0], str(names[0]), export_poses, skeleton_data)
			fbx_scene.queue_free()
			await process_frame
	check(native_fbx.hierarchy_matches and _passed(native_fbx.local), "Actual FBX AnimationPlayer reproduces all 1037 local bone poses")
	check(_passed(native_fbx.world), "Actual FBX Skeleton3D reproduces all 1037 world bone poses")
	report.comparisons.fbx_native_animation_player = native_fbx.local
	report.comparisons.fbx_native_skeleton_world = native_fbx.world

	var packed = ResourceLoader.load(BASE + SCENE, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	check(packed is PackedScene, "ResourceLoader directly reloads recorded Graph Scene TSCN without import cache")
	var native_scene = {"local":_comparison(), "world":_comparison(), "hierarchy_matches":false}
	if packed is PackedScene:
		var scene = packed.instantiate()
		root.add_child(scene)
		await process_frame
		var player: AnimationPlayer = scene.get_node("AnimationPlayer")
		var skeleton: Skeleton3D = scene.get_node("Skeleton3D")
		var metadata = scene.get_meta("playforge_graph_bake", {})
		check(metadata.get("source_document_sha256") == prepared4.program.get_source_hash() and metadata.get("source_document_hash_scheme") == Graph.SOURCE_HASH_SCHEME and metadata.get("parameters") == scene_source.defaultParameters and metadata.get("output_id") == "output" and metadata.get("fps") == FPS and metadata.get("duration_frames") == 60 and metadata.get("scalar_keys") == 9333 and metadata.get("animation_tree_compiled") == false, "Graph Scene metadata matches its source, hash scheme, fixed parameters, sample count and runtime limits")
		var names = player.get_animation_list()
		check(names.size() == 1 and skeleton.get_bone_count() == BONE_COUNT, "Recorded Graph Scene contains one animation and the complete 17-bone rig")
		if names.size() == 1:
			var animation: Animation = player.get_animation(names[0])
			var animation_recipe = animation.get_meta("playforge_graph_recipe", {})
			check(is_equal_approx(animation.length, 2.0) and animation.get_meta("playforge_clip_id") == scene_receipt.derivedClipId and animation.get_meta("playforge_source_fps") == FPS and animation_recipe.get("sourceDocumentSha256") == prepared4.program.get_source_hash() and animation_recipe.get("sourceDocumentHashScheme") == Graph.SOURCE_HASH_SCHEME and animation_recipe.get("parameters") == scene_source.defaultParameters, "Actual Animation resource retains derived clip ID, two-second duration and versioned source recipe")
			native_scene = _native_comparison(scene, skeleton, player, str(names[0]), source4_poses, skeleton_data)
		report.graph_scene_metadata = metadata
		scene.queue_free()
		await process_frame
	check(native_scene.hierarchy_matches and _passed(native_scene.local), "Recorded Graph Scene AnimationPlayer matches its source graph at all 1037 local bone samples")
	check(_passed(native_scene.world), "Recorded Graph Scene Skeleton3D matches its source graph at all 1037 world bone samples")
	report.comparisons.graph_scene_animation_player_vs_source = native_scene.local
	report.comparisons.graph_scene_skeleton_world_vs_source = native_scene.world
	check(JSON.stringify(controller.journal.export_session(), "", true, true) == session_before, "All independent inspection and playback leave loaded authoring session unchanged")
	var files_unchanged = true
	for filename in [SESSION, FBX, SCENE]: files_unchanged = files_unchanged and _file_record(filename) == report.files[filename]
	check(files_unchanged, "Original recorded session, FBX and TSCN bytes remain unchanged")
	_finish()
