extends SceneTree

const Controller = preload("res://addons/playforge_motion/controller.gd")
const Precision = preload("res://addons/playforge_motion/io/session_precision.gd")
const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const HASH_SCHEME = "playforge.motion-document/canonical-json-number-v1"
var passed = 0
var failed = 0

func check(value: bool, label: String) -> void:
	if value: passed += 1; print("PASS: " + label)
	else: failed += 1; push_error("FAIL: " + label)

func bits(value: float) -> String:
	var bytes = PackedByteArray(); bytes.resize(8); bytes.encode_double(0, value)
	return bytes.hex_encode()

func from_bits(value: String) -> float:
	return value.hex_decode().decode_double(0)

func exact_numbers(a, b) -> bool:
	if a is int or a is float:
		return (b is int or b is float) and bits(float(a)) == bits(float(b))
	if a is Dictionary:
		if not b is Dictionary or a.size() != b.size(): return false
		for key in a:
			if not b.has(key) or not exact_numbers(a[key], b[key]): return false
		return true
	if a is Array:
		if not b is Array or a.size() != b.size(): return false
		for index in range(a.size()):
			if not exact_numbers(a[index], b[index]): return false
		return true
	return typeof(a) == typeof(b) and a == b

func with_entries(base: Dictionary, entries: Array) -> String:
	var copy = base.duplicate(true)
	copy[Precision.FIELD] = {"schema":Precision.SCHEMA, "entries":entries}
	return JSON.stringify(copy, "", true, true)

func write_text(path: String, content: String) -> void:
	var file = FileAccess.open(path, FileAccess.WRITE); file.store_string(content); file.close()

func create_controller():
	var controller = Controller.new(); root.add_child(controller); controller.configure()
	return controller

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	# This exact value arises in a real 60-frame graph Bake. The source-language
	# parser shares JSON's rounding, so construct its reference bits independently.
	var sensitive = from_bits("6400ac86d4cdf03f")
	var fixture = {"precise":20.000000000000057, "sensitive":sensitive, "array":[0, {"value":sensitive}], "negative_zero":from_bits("0000000000000080"), "boolean":true, "label":"value"}
	check(bits(JSON.parse_string(JSON.stringify(fixture.precise))) != bits(fixture.precise), "The authored 16-ULP probe detects default JSON serialization loss")
	check(bits(JSON.parse_string(JSON.stringify(sensitive, "", true, true))) != bits(sensitive), "The dense reference detects native JSON parser rounding after full-precision output")
	var before = fixture.duplicate(true)
	var packed = Precision.encode(fixture)
	check(packed.ok and packed.overlay_count == 3 and exact_numbers(fixture, before), "Encoding adds only three changed float representations and leaves the source untouched")
	var decoded = Precision.decode(packed.text)
	check(decoded.ok and decoded.overlay_count == 3 and exact_numbers(fixture, decoded.session) and not decoded.session.has(Precision.FIELD), "Decode restores every numeric bit including signed zero and removes transport metadata")
	check(Precision.decode('{"legacy":[1,2.5,true]}').ok, "Legacy JSON without precision metadata remains supported")
	check(not Precision.encode({Precision.FIELD:{}}).ok, "Callers cannot inject an overlay into the encoder input")
	var base = JSON.parse_string(packed.text); base.erase(Precision.FIELD)
	var valid = {"path":["sensitive"], "bits":bits(sensitive)}
	var malformed = [
		["empty path", {"path":[], "bits":bits(sensitive)}],
		["overdeep path", {"path":Array(range(33)), "bits":bits(sensitive)}],
		["extra entry field", {"path":["sensitive"], "bits":bits(sensitive), "execute":"unused"}],
		["object path segment", {"path":[{}], "bits":bits(sensitive)}],
		["numeric dictionary key", {"path":[0], "bits":bits(sensitive)}],
		["fractional array index", {"path":["array",0.5], "bits":bits(0.0)}],
		["negative array index", {"path":["array",-1], "bits":bits(0.0)}],
		["string array index", {"path":["array","0"], "bits":bits(0.0)}],
		["out-of-range index", {"path":["array",2], "bits":bits(0.0)}],
		["missing target", {"path":["absent"], "bits":bits(sensitive)}],
		["container target", {"path":["array"], "bits":bits(sensitive)}],
		["boolean target", {"path":["boolean"], "bits":bits(1.0)}],
		["string target", {"path":["label"], "bits":bits(1.0)}],
		["short hex", {"path":["sensitive"], "bits":"00"}],
		["non-hex text", {"path":["sensitive"], "bits":"z".repeat(16)}],
		["infinite decoded value", {"path":["sensitive"], "bits":"000000000000f07f"}],
		["NaN decoded value", {"path":["sensitive"], "bits":"000000000000f87f"}],
		["finite body mismatch", {"path":["sensitive"], "bits":bits(2.0)}],
	]
	for item in malformed:
		var rejected = Precision.decode(with_entries(base, [item[1]]))
		check(not rejected.ok and rejected.error.code == "INVALID_FLOAT_PRECISION", "Reject " + item[0])
	var duplicate_entries = [{"path":["array",0], "bits":bits(0.0)}, {"path":["array",0.0], "bits":bits(0.0)}]
	check(not Precision.decode(with_entries(base, duplicate_entries)).ok, "Integer and float spellings of an array index cannot bypass duplicate-path checks")
	check(not Precision.decode(with_entries(base, [valid, malformed[-1][1]])).ok, "A valid correction followed by an invalid one rejects the whole overlay")
	var wrong_schema = base.duplicate(true); wrong_schema[Precision.FIELD] = {"schema":"unknown", "entries":[]}
	check(not Precision.decode(JSON.stringify(wrong_schema)).ok, "Unknown precision schema is rejected")
	var wrong_envelope = base.duplicate(true); wrong_envelope[Precision.FIELD] = {"schema":Precision.SCHEMA, "entries":[], "extra":true}
	check(not Precision.decode(JSON.stringify(wrong_envelope)).ok, "Unexpected precision envelope fields are rejected")
	var too_many: Array = []; too_many.resize(Precision.MAX_ENTRIES + 1); too_many.fill(valid)
	check(not Precision.decode(with_entries(base, too_many)).ok, "Overlay entry count is bounded before processing paths")
	check(not Precision.decode(" ".repeat(Precision.MAX_BYTES + 1)).ok, "Oversized payload is rejected before parsing")

	var directory = "user://session_precision_v03_" + str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	var path = directory + "/session.json"
	var writer = create_controller()
	var authored = writer.apply([
		{"op":"asset_set_key", "clip_id":"clip:walk", "bone_id":"UpperLeg_L", "property":"rotation", "axis":"x", "frame":15, "value":fixture.precise},
		{"op":"set_parameters", "values":{"speed":1.0000000000000036}}
	], "High-precision authoring")
	check(authored.ok, "Precision probes are authored through ordinary semantic commands")
	var options = {"clip_id":"clip:dense_precision", "name":"Dense Precision", "duration_frames":60, "parameters":{"speed":3.4}}
	var baked = writer.bake_graph(options, "agent", writer.journal.revision, "dense-precision-request")
	check(baked.ok and baked.report.scalar_keys == 9333 and baked.report.source_document_hash_scheme == HASH_SCHEME, "Real 60-frame Bake records its explicit canonical source-hash scheme")
	var original_clip = writer.journal.document.animationLibrary.clips[options.clip_id].duplicate(true)
	var source_hash = Graph.prepare(writer.journal.document)
	check(writer.save_session(path).ok, "Controller writes an actual precision-preserving session file")
	var raw = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(raw.has(Precision.FIELD) and not exact_numbers(raw.commits[-1].snapshot.animationLibrary.clips[options.clip_id], original_clip), "Saved file carries corrections for real dense values that native JSON alone changes")
	var reader = create_controller()
	check(reader.load_session(path).ok, "Controller validates the overlay and full Journal before activation")
	check(exact_numbers(original_clip, reader.journal.document.animationLibrary.clips[options.clip_id]), "All 9,333 dense key values, tangents and provenance numbers survive bit-exactly")
	var old_source = writer.journal.snapshot("c001")
	var restored_source = reader.journal.snapshot("c001")
	check(exact_numbers(old_source, restored_source), "Authored multi-ULP values and their source snapshot are restored exactly")
	var restored_hash = Graph.prepare(reader.journal.document)
	check(source_hash.source_document_sha256 == restored_hash.source_document_sha256 and restored_hash.source_document_hash_scheme == HASH_SCHEME, "Dense source-document hash and scheme remain stable after actual session reload")
	var before_retry = reader.history_undo().get_history_count()
	var retry = reader.bake_graph(options, "agent", 1, "dense-precision-request")
	check(retry.ok and retry.duplicate and retry.report.source_document_hash_scheme == HASH_SCHEME and reader.history_undo().get_history_count() == before_retry, "Precision-preserving reload retains idempotent Bake acknowledgement without new Undo")
	var scene = writer.export_graph_scene(directory + "/graph.tscn", {"duration_frames":2})
	check(scene.ok and scene.receipt_recorded and scene.receipt.sourceDocumentHashScheme == HASH_SCHEME and scene.receipt.sourceDocumentSha256 == source_hash.source_document_sha256, "Graph Scene receipt propagates both canonical hash and explicit scheme")

	writer.apply([{"op":"set_parameters", "values":{"speed":3.8}}], "Unsaved current workspace")
	var active_journal = writer.journal
	var active_text = JSON.stringify(writer.journal.export_session(), "", true, true)
	var active_path = writer.saved_path
	var active_dirty = writer.is_dirty()
	var active_undo = writer.history_undo().get_history_count()
	var corrupted = raw.duplicate(true)
	corrupted[Precision.FIELD].entries.append({"path":["commits",0,"missing"], "bits":bits(1.0)})
	write_text(directory + "/corrupt.json", JSON.stringify(corrupted, "", true, true))
	var failed_load = writer.load_session(directory + "/corrupt.json")
	check(not failed_load.ok and failed_load.error.code == "INVALID_FLOAT_PRECISION", "A malformed correction is reported explicitly by Controller.load_session")
	check(writer.journal == active_journal and JSON.stringify(writer.journal.export_session(), "", true, true) == active_text and writer.saved_path == active_path and writer.is_dirty() == active_dirty and writer.history_undo().get_history_count() == active_undo, "Rejected overlay preserves active data, dirty state, path and Undo atomically")
	var invalid_model = writer.journal.export_session(); invalid_model.commits[-1].snapshot.defaultParameters.speed = 7.0
	var encoded_invalid = Precision.encode(invalid_model)
	write_text(directory + "/invalid_model.json", encoded_invalid.text)
	var model_failure = writer.load_session(directory + "/invalid_model.json")
	check(not model_failure.ok and model_failure.error.code != "INVALID_FLOAT_PRECISION" and writer.journal == active_journal and writer.history_undo().get_history_count() == active_undo, "A valid precision envelope never bypasses ordinary Journal/model validation")
	reader.free(); writer.free()
	for filename in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory + "/" + filename)
	DirAccess.remove_absolute(directory)
	print("SESSION PRECISION V03 RESULT: %d/%d passed" % [passed, passed + failed])
	quit(0 if failed == 0 else 1)
