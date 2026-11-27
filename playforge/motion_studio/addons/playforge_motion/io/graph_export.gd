@tool
extends RefCounted
## Sample the actual graph evaluator into an independent clip and native scene.
## Parameters are fixed for a bake. This is not an AnimationTree compiler.

const Graph = preload("res://addons/playforge_motion/core/motion_graph.gd")
const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const IO = preload("res://addons/playforge_motion/io/motion_io.gd")
const MAX_KEYS = 100000
const EPSILON = 0.00002
const PROPERTIES = ["translation", "rotation", "scale"]
const AXES = ["x", "y", "z"]

static func _fail(code: String, message: String, diagnostics: Array = []) -> Dictionary:
	return {"ok": false, "error": {"code": code, "message": message}, "diagnostics": diagnostics}

static func _number(value, minimum: float, maximum: float, integer: bool = false) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) >= minimum and float(value) <= maximum and (not integer or floorf(float(value)) == float(value))

static func _id(value) -> bool:
	if not value is String: return false
	var pattern = RegEx.new()
	pattern.compile("^[A-Za-z0-9_.:-]{1,96}$")
	return pattern.search(value) != null

static func _hash(bytes: PackedByteArray) -> String:
	var hash = HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(bytes)
	return hash.finish().hex_encode()

static func _options(options: Dictionary) -> Dictionary:
	for key in options:
		if key not in ["fps", "duration_frames", "clip_id", "name", "parameters", "output_id", "start_seconds", "loop"]:
			return _fail("INVALID_OPTIONS", "지원하지 않는 Graph Bake 옵션: " + str(key))
	if not _number(options.get("fps", 30), 1, 120, true):
		return _fail("INVALID_FPS", "Bake FPS는 1–120 정수입니다.")
	if not _number(options.get("duration_frames", 60), 1, 4095, true):
		return _fail("INVALID_DURATION", "Bake 길이는 1–4095 프레임입니다.")
	if not _number(options.get("start_seconds", 0.0), 0.0, 36000.0):
		return _fail("INVALID_START", "시작 시간은 0–36000초의 유한한 수입니다.")
	if not _id(options.get("clip_id", "clip:graph_bake")) or not options.get("name", "Graph_Baked") is String or str(options.get("name", "Graph_Baked")).strip_edges().is_empty() or str(options.get("name", "Graph_Baked")).length() > 96:
		return _fail("INVALID_CLIP", "유효한 클립 ID와 1–96자 이름이 필요합니다.")
	if not options.get("parameters", {}) is Dictionary or not options.get("output_id", "") is String or not options.get("loop", false) is bool:
		return _fail("INVALID_OPTIONS", "parameters 객체, output_id 문자열, loop boolean을 확인하세요.")
	if options.get("output_id", "") != "" and not _id(options.output_id):
		return _fail("INVALID_OUTPUT", "유효한 output_id가 필요합니다.")
	return {"ok": true}

static func _append_diagnostics(target: Array, additions: Array) -> void:
	for diagnostic in additions:
		if not target.has(diagnostic): target.append(diagnostic.duplicate(true))

static func _valid_local(local) -> bool:
	if not local is Dictionary: return false
	for property in PROPERTIES:
		if not local.get(property) is Array or local[property].size() != 3: return false
		for value in local[property]:
			if not _number(value, 0.000001 if property == "scale" else -100000.0, 100000.0): return false
	return true

static func bake(document: Dictionary, options: Dictionary = {}) -> Dictionary:
	var option_check = _options(options)
	if not option_check.ok: return option_check
	var prepared = Graph.prepare(document, str(options.get("output_id", "")))
	if not prepared.ok: return prepared
	return _bake_prepared(prepared.program, options)

static func _bake_prepared(program, options: Dictionary) -> Dictionary:
	var fps = int(options.get("fps", 30))
	var frames = int(options.get("duration_frames", 60))
	var start = float(options.get("start_seconds", 0.0))
	var parameters = program.get_parameters()
	parameters.merge(options.get("parameters", {}), true)
	var output_id = program.get_output_id()
	var first = program.evaluate(start, parameters)
	if not first.get("ok", false): return first
	output_id = str(first.get("output_id", output_id))
	var skeleton: Dictionary = first.skeleton.duplicate(true)
	if skeleton.get("bones", []).is_empty() or skeleton.bones.size() > 128:
		return _fail("BONE_LIMIT", "Graph Bake는 1–128본을 지원합니다.")
	var key_count = (frames + 1) * skeleton.bones.size() * 9
	if key_count > MAX_KEYS:
		return _fail("BAKE_KEY_LIMIT", "Graph Bake 결과가 100,000개 scalar key 제한을 넘습니다. 길이·FPS를 줄이세요.")
	var clip = {"id": str(options.get("clip_id", "clip:graph_bake")), "name": str(options.get("name", "Graph_Baked")).strip_edges(), "skeletonId": skeleton.id, "fps": fps, "durationFrames": frames, "rangeStart": 0, "rangeEnd": frames, "loop": options.get("loop", false), "rootMotion": "preserve", "tracks": {}, "source": {"kind": "graph-bake", "fileName": null}}
	for index in range(skeleton.bones.size()):
		var bone = skeleton.bones[index]
		for property in PROPERTIES:
			for axis in AXES:
				var track_id = "graph_%d_%s_%s" % [index, property, axis]
				clip.tracks[track_id] = {"id": track_id, "boneId": bone.id, "property": property, "axis": axis, "keys": []}
	var diagnostics: Array = first.get("diagnostics", []).duplicate(true)
	var root_samples: Array = []
	for frame in range(frames + 1):
		var evaluated = first if frame == 0 else program.evaluate(start + float(frame) / fps, parameters)
		if not evaluated.get("ok", false):
			return _fail("GRAPH_SAMPLE_FAILED", "그래프 평가 실패: frame %d" % frame, evaluated.get("diagnostics", [evaluated.get("error", {})]))
		if evaluated.skeleton.id != skeleton.id or evaluated.skeleton.bones.size() != skeleton.bones.size():
			return _fail("CHANGING_SKELETON", "시간에 따라 스켈레톤 구조가 바뀌는 그래프는 Bake할 수 없습니다.")
		_append_diagnostics(diagnostics, evaluated.get("diagnostics", []))
		for track in clip.tracks.values():
			var local = evaluated.locals.get(track.boneId, {})
			if not _valid_local(local): return _fail("INVALID_GRAPH_POSE", "유한한 canonical TRS와 양수 scale이 필요합니다: " + str(track.boneId))
			var value = float(local[track.property][AXES.find(track.axis)])
			if track.property == "rotation" and not track["keys"].is_empty():
				var previous = float(track["keys"][-1].value)
				value = previous + wrapf(value - previous, -180.0, 180.0)
			track["keys"].append({"id": "key_%d" % frame, "frame": frame, "value": value, "interpolation": "linear", "inTangent": 0.0, "outTangent": 0.0})
		var delta = evaluated.get("root_delta", [0, 0, 0])
		root_samples.append({"frame": frame, "translation": [delta.x, delta.y, delta.z] if delta is Vector3 else delta.duplicate()})
	var recipe = {"method": "sampled-graph", "animationTreeCompiled": false, "outputId": output_id, "parameters": parameters, "startSeconds": start, "fps": fps, "durationFrames": frames, "sourceDocumentSha256": program.get_source_hash(), "sourceDocumentHashScheme":program.get_source_hash_scheme(), "rootMotion": "evaluated pose; preserve prevents applying source policies twice", "rootDeltaSamples": root_samples, "diagnostics": diagnostics}
	clip.source["graphBake"] = recipe
	var library = {"schema": Model.LIBRARY_SCHEMA, "clips": {clip.id: clip}, "skeletons": {skeleton.id: skeleton}}
	# Validate the resource itself; graph node references still point at source assets.
	var resource_issues = Model.validate_library(library)
	if not resource_issues.is_empty(): return _fail("BAKED_CLIP_INVALID", "Bake한 클립이 저작 데이터 계약을 만족하지 않습니다.", resource_issues)
	var report = {"method": "sampled-graph", "animation_tree_compiled": false, "output_id": output_id, "parameters": parameters, "fps": fps, "duration_frames": frames, "start_seconds": start, "bone_count": skeleton.bones.size(), "scalar_tracks": clip.tracks.size(), "scalar_keys": key_count, "source_document_sha256": recipe.sourceDocumentSha256, "source_document_hash_scheme":recipe.sourceDocumentHashScheme, "diagnostics": diagnostics, "warnings": ["파라미터는 Bake 시점의 값으로 고정됩니다. 생성 클립·씬은 AnimationTree가 아닌 프레임별 TRS 샘플을 재생합니다.", "샘플 프레임 사이에는 linear translation/scale 및 quaternion interpolation을 사용하므로 연속 그래프 결과와 미세하게 다를 수 있습니다."]}
	return {"ok": true, "clip": clip, "skeleton": skeleton, "report": report}

static func _vector(values: Array) -> Vector3:
	return Vector3(float(values[0]), float(values[1]), float(values[2]))

static func _verify_animation(animation: Animation, program, baked: Dictionary, options: Dictionary) -> Dictionary:
	var report = {"ok": true, "bone_samples": 0, "max_translation_m": 0.0, "max_basis_column_error": 0.0, "tolerance": EPSILON}
	if animation == null or animation.get_track_count() != baked.skeleton.bones.size() * 3:
		return _fail("SCENE_VERIFICATION", "저장한 Animation 트랙 수가 일치하지 않습니다.")
	for frame in range(int(baked.clip.durationFrames) + 1):
		var seconds = float(frame) / float(baked.clip.fps)
		var expected = program.evaluate(float(options.get("start_seconds", 0.0)) + seconds, baked.report.parameters)
		if not expected.get("ok", false): return _fail("SCENE_VERIFICATION", "원본 그래프 포즈를 다시 평가할 수 없습니다.")
		for index in range(baked.skeleton.bones.size()):
			var local = expected.locals[baked.skeleton.bones[index].id]
			var actual = Transform3D(Basis(animation.rotation_track_interpolate(index * 3 + 1, seconds)).scaled_local(animation.scale_track_interpolate(index * 3 + 2, seconds)), animation.position_track_interpolate(index * 3, seconds))
			var target = Transform3D(IO.rotation_basis(local.rotation).scaled_local(_vector(local.scale)), _vector(local.translation))
			report.max_translation_m = maxf(report.max_translation_m, target.origin.distance_to(actual.origin))
			for axis in range(3): report.max_basis_column_error = maxf(report.max_basis_column_error, (target.basis[axis] - actual.basis[axis]).length())
			report.bone_samples += 1
	if report.max_translation_m > EPSILON or report.max_basis_column_error > EPSILON:
		return _fail("SCENE_POSE_MISMATCH", "저장한 씬의 포즈가 원본 그래프와 허용 오차 내에서 일치하지 않습니다.", [report])
	return report

static func save_scene(document: Dictionary, path: String, options: Dictionary = {}) -> Dictionary:
	if path.get_extension().to_lower() not in ["tscn", "scn"]:
		return _fail("INVALID_EXTENSION", "Graph Scene은 .tscn 또는 .scn으로 저장하세요.")
	var option_check = _options(options)
	if not option_check.ok: return option_check
	var prepared = Graph.prepare(document, str(options.get("output_id", "")))
	if not prepared.ok: return prepared
	var baked = _bake_prepared(prepared.program, options)
	if not baked.ok: return baked
	var library = {"schema": Model.LIBRARY_SCHEMA, "clips": {baked.clip.id: baked.clip}, "skeletons": {baked.skeleton.id: baked.skeleton}}
	var scene = IO.build_preview_scene(library, baked.clip.id)
	if scene == null: return _fail("SCENE_BUILD_FAILED", "Graph Bake 프리뷰 씬을 만들 수 없습니다.")
	scene.name = "PlayForgeGraphBaked"
	scene.set_meta("playforge_graph_bake", baked.report)
	var player: AnimationPlayer = scene.get_node("AnimationPlayer")
	var animation: Animation = player.get_animation(player.get_animation_list()[0])
	animation.set_meta("playforge_graph_recipe", baked.clip.source.graphBake)
	var packed = PackedScene.new()
	var error = packed.pack(scene)
	if error == OK: error = ResourceSaver.save(packed, path)
	scene.free()
	if error != OK: return _fail("SCENE_SAVE_FAILED", error_string(error))
	var loaded = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	if not loaded is PackedScene: return _fail("SCENE_RELOAD_FAILED", "저장한 Graph Scene을 다시 읽을 수 없습니다.")
	var reloaded = loaded.instantiate()
	var saved_player: AnimationPlayer = reloaded.get_node_or_null("AnimationPlayer")
	if saved_player == null or saved_player.get_animation_list().is_empty():
		reloaded.free()
		return _fail("SCENE_RELOAD_FAILED", "저장한 AnimationPlayer를 찾을 수 없습니다.")
	var verification = _verify_animation(saved_player.get_animation(saved_player.get_animation_list()[0]), prepared.program, baked, options)
	reloaded.free()
	if not verification.ok: return verification
	var bytes = FileAccess.get_file_as_bytes(path)
	var receipt = {"kind": "graph-scene", "filename": path.get_file(), "bytes": bytes.size(), "sha256": _hash(bytes), "derivedClipId": baked.clip.id, "outputNodeId": baked.report.output_id, "profile": "Sampled Graph / Godot Skeleton3D + AnimationPlayer", "createdAt": Time.get_datetime_string_from_system(true) + "Z", "sourceDocumentSha256": baked.report.source_document_sha256, "sourceDocumentHashScheme":baked.report.source_document_hash_scheme}
	baked.report["saved_pose_verification"] = verification
	return {"ok": true, "path": path, "receipt": receipt, "report": baked.report}
