extends SceneTree

const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const Export = preload("res://addons/playforge_motion/io/graph_export.gd")
const Controller = preload("res://addons/playforge_motion/controller.gd")
const SCHEME = "playforge.motion-document/canonical-json-number-v1"
var passed = 0
var failed = 0

func check(condition: bool, label: String) -> void:
	if condition:
		passed += 1
		print("PASS: " + label)
	else:
		failed += 1
		push_error(label)

func _precise_json(value) -> String:
	return JSON.stringify(value, "", true, true)

func _hash(document: Dictionary) -> String:
	var ready = Graph.prepare(document)
	return ready.program.get_source_hash() if ready.ok else ""

func _initialize() -> void:
	var initial = JSON.parse_string(FileAccess.get_file_as_string("res://addons/playforge_motion/resources/default_document.json"))
	var edited = Model.preview_commands(initial, [{"op":"asset_transform_keys", "clip_id":"clip:walk", "mode":"move", "selection":[{"track_id":"UpperLeg_L.rotation.x", "key_id":"key_15"}, {"track_id":"UpperLeg_L.rotation.x", "key_id":"key_30"}], "frame_offset":5, "value_offset":0.0}])
	check(edited.ok, "Real key-batch command creates integer frame edits for hash regression")
	if not edited.ok: quit(1); return
	var source = edited.document
	source["hashRegression"] = {"fraction":0.12000000000000455, "baked_like":24.625707626342773, "ordered":[1.0, 2.0, 3.0]}
	var original = _precise_json(source)
	var ready = Graph.prepare(source)
	check(ready.ok and ready.source_document_hash_scheme == SCHEME and ready.program.get_source_hash_scheme() == SCHEME, "Prepare identifies the versioned canonical-number SHA-256 scheme")
	var source_hash = ready.program.get_source_hash()
	check(source_hash.length() == 64 and _precise_json(source) == original, "Source hash leaves all original values, types and containers unchanged")
	var typed_equivalent = source.duplicate(true)
	for key in typed_equivalent.animationLibrary.clips["clip:walk"].tracks["UpperLeg_L.rotation.x"].keys:
		if key.id in ["key_15", "key_30"]: key.frame = float(key.frame)
	check(_precise_json(typed_equivalent) != original and _hash(typed_equivalent) == source_hash, "Integer 20/35 and float 20.0/35.0 have the same source identity")
	var roundtrip = JSON.parse_string(original)
	check(typeof(Model.entity(source.animationLibrary.clips["clip:walk"].tracks["UpperLeg_L.rotation.x"].keys, "key_15").frame) == TYPE_INT and typeof(Model.entity(roundtrip.animationLibrary.clips["clip:walk"].tracks["UpperLeg_L.rotation.x"].keys, "key_15").frame) == TYPE_FLOAT, "Test exercises the real JSON integer-to-float type transition")
	check(PackedFloat64Array([source.hashRegression.fraction, source.hashRegression.baked_like]).to_byte_array() == PackedFloat64Array([roundtrip.hashRegression.fraction, roundtrip.hashRegression.baked_like]).to_byte_array(), "Full-precision JSON roundtrip preserves fractional double values bit for bit")
	check(_hash(roundtrip) == source_hash, "Prepared source hash survives a full-precision JSON roundtrip")
	var coarse_roundtrip = JSON.parse_string(JSON.stringify(source))
	check(PackedFloat64Array([coarse_roundtrip.hashRegression.fraction]).to_byte_array() != PackedFloat64Array([source.hashRegression.fraction]).to_byte_array() and _hash(coarse_roundtrip) != source_hash, "Lossy fractional serialization changes source identity instead of hiding the data loss")
	var changed = source.duplicate(true)
	var adjacent = PackedFloat64Array([source.hashRegression.fraction]).to_byte_array()
	adjacent.encode_u64(0, adjacent.decode_u64(0) + 1)
	changed.hashRegression.fraction = adjacent.decode_double(0)
	check(PackedFloat64Array([changed.hashRegression.fraction]).to_byte_array() != PackedFloat64Array([source.hashRegression.fraction]).to_byte_array() and _hash(changed) != source_hash, "A representable fractional value change is preserved by the fingerprint")
	var reordered = source.duplicate(true)
	reordered.hashRegression = {"ordered":[1, 2, 3], "baked_like":24.625707626342773, "fraction":0.12000000000000455}
	check(_hash(reordered) == source_hash, "Dictionary insertion order and equivalent integer array values do not change identity")
	reordered.hashRegression.ordered.reverse()
	check(_hash(reordered) != source_hash, "Array order remains significant")
	var baked = Export.bake(source, {"clip_id":"clip:hash_regression", "name":"Hash_Regression", "duration_frames":4})
	check(baked.ok and baked.report.source_document_sha256 == source_hash and baked.report.source_document_hash_scheme == SCHEME and baked.clip.source.graphBake.sourceDocumentSha256 == source_hash and baked.clip.source.graphBake.sourceDocumentHashScheme == SCHEME, "Bake report and recipe preserve the exact prepared hash and its scheme")
	if not baked.ok: quit(1); return
	var imported = Model.preview_commands(source, [{"op":"asset_import_clip", "clip":baked.clip, "skeleton":baked.skeleton}])
	check(imported.ok, "Generated dense keys enter the real model before serialization")
	if not imported.ok: quit(1); return
	var dense = imported.document
	var dense_before = _precise_json(dense)
	var dense_hash = _hash(dense)
	var plain_json = JSON.parse_string(dense_before)
	print("RAW JSON HASH EQUAL: " + str(_hash(plain_json) == dense_hash) + " (plain JSON.parse is not the exact native session transport)")
	var writer = Controller.new()
	root.add_child(writer)
	writer.configure()
	writer.journal.configure(dense)
	var session_path = "user://source_hash_v03_session.json"
	check(writer.save_session(session_path).ok, "Actual Controller saves dense source with native precision transport")
	var reader = Controller.new()
	root.add_child(reader)
	reader.configure()
	var loaded = reader.load_session(session_path)
	check(loaded.ok, "Fresh Controller loads and validates the precision-preserving session")
	var dense_roundtrip = reader.journal.document
	check(loaded.ok and _hash(dense_roundtrip) == dense_hash, "Dense Bake frames, recipe counters and fractional keys retain source identity after actual session reload")
	var precise_values = PackedFloat64Array([dense_roundtrip.hashRegression.fraction, dense_roundtrip.hashRegression.baked_like]).to_byte_array() == PackedFloat64Array([dense.hashRegression.fraction, dense.hashRegression.baked_like]).to_byte_array()
	for track_id in baked.clip.tracks:
		var restored_keys = dense_roundtrip.animationLibrary.clips[baked.clip.id].tracks[track_id].keys
		for index in range(baked.clip.tracks[track_id].keys.size()):
			var expected_key = baked.clip.tracks[track_id].keys[index]
			var actual_key = restored_keys[index]
			precise_values = precise_values and PackedFloat64Array([expected_key.value, expected_key.inTangent, expected_key.outTangent]).to_byte_array() == PackedFloat64Array([actual_key.value, actual_key.inTangent, actual_key.outTangent]).to_byte_array()
	check(precise_values, "Session reload retains every dense scalar value and fractional probe bit for bit")
	var rebaked = Export.bake(dense_roundtrip, {"duration_frames":2})
	check(rebaked.ok and rebaked.report.source_document_sha256 == dense_hash and rebaked.clip.source.graphBake.sourceDocumentHashScheme == SCHEME, "Bake from the reloaded dense document preserves the stable source hash")
	var path = "user://source_hash_v03.tscn"
	var scene_result = Export.save_scene(dense_roundtrip, path, {"duration_frames":2, "name":"Hash_Scene"})
	check(scene_result.ok and scene_result.receipt.sourceDocumentSha256 == dense_hash and scene_result.receipt.sourceDocumentHashScheme == SCHEME and scene_result.report.saved_pose_verification.bone_samples == 51, "Scene receipt retains stable source identity while actual saved poses are verified")
	if scene_result.ok:
		var packed = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
		check(packed is PackedScene, "Hash regression reloads the actual saved native scene")
		if packed is PackedScene:
			var scene = packed.instantiate()
			var metadata = scene.get_meta("playforge_graph_bake", {})
			var animation: Animation = scene.get_node("AnimationPlayer").get_animation("Hash_Scene")
			var recipe = animation.get_meta("playforge_graph_recipe", {})
			check(metadata.get("source_document_sha256") == dense_hash and metadata.get("source_document_hash_scheme") == SCHEME and recipe.get("sourceDocumentSha256") == dense_hash and recipe.get("sourceDocumentHashScheme") == SCHEME, "Scene and Animation metadata retain the hash scheme after resource reload")
			scene.free()
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	check(_precise_json(source) == original and _precise_json(dense) == dense_before, "All prepare, Bake, save and reload checks leave source documents untouched")
	writer.free()
	reader.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(session_path))
	print("SOURCE HASH V03: %d passed, %d failed" % [passed, failed])
	quit(0 if failed == 0 else 1)
