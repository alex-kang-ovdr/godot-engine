@tool
extends RefCounted
## Deterministic, stateless graph sampling. Time is elapsed seconds, not frames.

const Model = preload("res://addons/playforge_motion/core/motion_model.gd")
const AnalyticIK = preload("res://addons/playforge_motion/core/analytic_ik.gd")
const SOURCE_HASH_SCHEME = "playforge.motion-document/canonical-json-number-v1"
const MAX_EXACT_JSON_INTEGER = 9007199254740991

## One owned, recursively read-only document. Created only by prepare().
## Callers may change their source document and returned poses independently.
class PreparedGraph extends RefCounted:
	var _snapshot: Dictionary
	var _output_id: String
	var _source_hash: String
	var _source_hash_scheme: String
	var _evaluator: Callable

	func _init(snapshot: Dictionary, output_id: String, source_hash: String, source_hash_scheme: String, evaluator: Callable) -> void:
		_snapshot = snapshot
		_output_id = output_id
		_source_hash = source_hash
		_source_hash_scheme = source_hash_scheme
		_evaluator = evaluator

	func evaluate(seconds, parameters = {}) -> Dictionary:
		return _evaluator.call(_snapshot, seconds, parameters, _output_id)

	func get_parameters() -> Dictionary:
		return _snapshot.defaultParameters.duplicate(true)

	func get_source_hash() -> String:
		return _source_hash

	func get_source_hash_scheme() -> String:
		return _source_hash_scheme

	func get_output_id() -> String:
		return _output_id

static func _freeze_json(value) -> void:
	if value is Dictionary:
		for child in value.values(): _freeze_json(child)
		value.make_read_only()
	elif value is Array:
		for child in value: _freeze_json(child)
		value.make_read_only()

## JSON parsing changes ints to floats. Normalize only exactly integral finite
## numbers in the interoperable integer range; never round fractional values.
## Return fresh containers, preserve array order, and leave source values intact.
static func _canonical_hash_value(value):
	if value is Dictionary:
		var result = {}
		for key in value: result[key] = _canonical_hash_value(value[key])
		return result
	if value is Array:
		var result = []
		for child in value: result.append(_canonical_hash_value(child))
		return result
	if value is float and is_finite(value) and absf(value) <= MAX_EXACT_JSON_INTEGER and value == floorf(value):
		return int(value)
	return value

static func prepare(document, output_id: String = "") -> Dictionary:
	var diagnostics = _document_diagnostics(document)
	if not diagnostics.is_empty(): return _failed(diagnostics, output_id)
	var source = document.duplicate(true)
	var outputs = []
	for node in source.nodes:
		if node.type == "output": outputs.append(node.id)
	if output_id.is_empty():
		if outputs.has("output"): output_id = "output"
		elif not outputs.is_empty(): output_id = str(outputs[0])
	var selected = Model.entity(source.nodes, output_id)
	if selected.is_empty() or selected.type == "param":
		return _failed([{"level":"error", "code":"MISSING_OUTPUT", "node_id":output_id, "message":"평가할 Pose 노드 또는 Output을 선택하세요."}], output_id)
	var hash = HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	var canonical_json = JSON.stringify(_canonical_hash_value(source), "", true, true)
	hash.update((SOURCE_HASH_SCHEME + "\n" + canonical_json).to_utf8_buffer())
	var source_hash = hash.finish().hex_encode()
	_freeze_json(source)
	return {"ok":true, "program":PreparedGraph.new(source, output_id, source_hash, SOURCE_HASH_SCHEME, _evaluate_validated), "diagnostics":[], "output_id":output_id, "source_document_sha256":source_hash, "source_document_hash_scheme":SOURCE_HASH_SCHEME}

static func _document_diagnostics(document) -> Array:
	var diagnostics = []
	for issue in Model.validate_document(document):
		diagnostics.append({"level":"error", "code":issue.code, "node_id":"", "message":issue.message})
	return diagnostics

static func validate(document, output_id: String = "") -> Dictionary:
	var result = evaluate(document, 0.0, {}, output_id)
	return {"ok": result.ok, "diagnostics": result.diagnostics, "output_id": result.get("output_id", output_id)}

static func evaluate(document, seconds, parameters = {}, output_id: String = "") -> Dictionary:
	var diagnostics = _document_diagnostics(document)
	if not diagnostics.is_empty(): return _failed(diagnostics, output_id)
	return _evaluate_validated(document, seconds, parameters, output_id)

static func _evaluate_validated(document: Dictionary, seconds, parameters, output_id: String) -> Dictionary:
	var diagnostics = []
	if not Model._num(seconds, 0, 1000000000) or not parameters is Dictionary:
		diagnostics.append({"level": "error", "code": "INVALID_INPUT", "node_id": "", "message": "시간은 0 이상의 유한한 초 단위 값, parameters는 객체여야 합니다."})
		return _failed(diagnostics, output_id)
	var settings = document.defaultParameters.duplicate(true)
	for key in parameters:
		var bounds = {"speed": [0, 6], "turn": [-1, 1], "blend": [0, 1]}
		if not bounds.has(key) or not Model._num(parameters[key], bounds[key][0], bounds[key][1]):
			diagnostics.append({"level": "error", "code": "INVALID_PARAMETER", "node_id": "", "message": "speed 0–6 / turn -1–1 / blend 0–1 범위를 확인하세요."})
			return _failed(diagnostics, output_id)
		settings[key] = parameters[key]
	var state = {"document": document, "seconds": float(seconds), "parameters": settings, "nodes": {}, "inputs": {}, "cache": {}, "visiting": {}, "diagnostics": diagnostics, "weights": {}, "samples": {}, "ik": {}}
	var outputs = []
	for node in document.nodes:
		state.nodes[node.id] = node
		if node.type == "output": outputs.append(node.id)
		if node.type in ["clip", "layer"] and not node.has("clipAssetId"):
			_diag(state, "UNBOUND_CLIP", "클립 에셋이 연결되지 않았습니다.", node.id, "warning")
	for edge in document.edges: state.inputs[str(edge["to"]) + ":" + str(edge.port)] = edge["from"]
	if output_id.is_empty():
		if outputs.has("output"): output_id = "output"
		elif not outputs.is_empty(): output_id = str(outputs[0])
	if not state.nodes.has(output_id) or state.nodes[output_id].type == "param":
		_diag(state, "MISSING_OUTPUT", "평가할 Pose 노드 또는 Output을 선택하세요.", output_id)
		return _failed(diagnostics, output_id)
	var pose = _node(state, output_id)
	if pose.is_empty() or pose.get("kind") != "pose": return _failed(diagnostics, output_id)
	var world = world_from_locals(pose.skeleton, pose.locals)
	for transform in world.values():
		if not transform.origin.is_finite() or not transform.basis.is_finite():
			_diag(state, "NON_FINITE_POSE", "계산한 포즈가 유한하지 않습니다.", output_id)
			return _failed(diagnostics, output_id)
	return {"ok": true, "world": world, "locals": pose.locals, "skeleton": pose.skeleton.duplicate(true), "root_delta": pose.root_delta, "diagnostics": diagnostics, "weights": state.weights, "samples": state.samples, "ik":state.ik, "output_id": output_id, "seconds": float(seconds), "parameters": settings}

static func _failed(diagnostics: Array, output_id: String) -> Dictionary:
	var error = {"code": "GRAPH_FAILED", "message": "그래프 포즈를 계산할 수 없습니다."}
	for item in diagnostics:
		if item.get("level") == "error": error = item; break
	return {"ok": false, "world": {}, "locals": {}, "skeleton": {}, "root_delta": Vector3.ZERO, "diagnostics": diagnostics, "weights": {}, "samples": {}, "ik":{}, "output_id": output_id, "error": error}

static func _diag(state: Dictionary, code: String, message: String, node_id: String, level: String = "error") -> void:
	state.diagnostics.append({"level": level, "code": code, "node_id": node_id, "message": message})

static func _input(state: Dictionary, node_id: String, port: String, required: bool = true) -> Dictionary:
	var key = node_id + ":" + port
	if not state.inputs.has(key):
		if required: _diag(state, "MISSING_INPUT", "필수 입력이 연결되지 않았습니다: " + port, node_id)
		return {}
	return _node(state, state.inputs[key])

static func _node(state: Dictionary, id: String) -> Dictionary:
	if state.cache.has(id): return state.cache[id]
	if state.visiting.has(id):
		_diag(state, "NETWORK_CYCLE", "포즈 그래프에 순환이 있습니다.", id)
		return {}
	state.visiting[id] = true
	var node = state.nodes[id]
	var pose = {}
	var enabled = node.get("enabled", true)
	match node.type:
		"clip":
			pose = _sample(state, node, not enabled)
		"param":
			pose = {"kind": "float", "value": float(state.parameters[node.get("parameterName", "speed")]) if enabled else 0.0}
		"blend", "blend2":
			var value = 0.0
			var amounts = {"a": 1.0, "b": 0.0}
			if node.type == "blend":
				amounts["c"] = 0.0
				var input = _input(state, id, "speed", false)
				value = float(input.get("value", state.parameters.speed))
				var positions = node.get("blendPositions", [0.0, 2.2, 6.0])
				if enabled:
					if value <= positions[0]: pass
					elif value >= positions[2]: amounts = {"a": 0.0, "b": 0.0, "c": 1.0}
					elif value <= positions[1]:
						var weight = (value - positions[0]) / (positions[1] - positions[0])
						amounts = {"a": 1.0 - weight, "b": weight, "c": 0.0}
					else:
						var weight = (value - positions[1]) / (positions[2] - positions[1])
						amounts = {"a": 0.0, "b": 1.0 - weight, "c": weight}
			else:
				var input = _input(state, id, "weight", false)
				value = clampf(float(input.get("value", node.get("weight", state.parameters.blend))), 0.0, 1.0) if enabled else 0.0
				amounts = {"a": 1.0 - value, "b": value}
			state.weights[id] = amounts
			var accumulated = 0.0
			for port in amounts:
				if amounts[port] <= 0.0: continue
				var incoming = _input(state, id, port)
				if incoming.is_empty(): pose = {}; break
				if pose.is_empty(): pose = _copy_pose(incoming)
				else:
					pose = _blend(state, pose, incoming, amounts[port] / (accumulated + amounts[port]), id)
					if pose.is_empty(): break
				accumulated += amounts[port]
		"layer":
			pose = _input(state, id, "base")
			var weight = float(node.get("weight", state.parameters.blend)) if enabled else 0.0
			state.weights[id] = {"base": 1.0 - weight, "overlay": weight}
			if not pose.is_empty() and weight > 0.0:
				if not node.has("clipAssetId"):
					_diag(state, "LAYER_BYPASSED", "Layer 클립이 없어 Base 포즈를 통과시켰습니다.", id, "warning")
				else:
					var overlay = _sample(state, node)
					if overlay.is_empty(): pose = {}
					else: pose = _blend(state, pose, overlay, weight, id, node.get("maskBones", []))
		"ik":
			pose = _input(state, id, "pose")
			if enabled and not pose.is_empty():
				if not node.has("ikRootBone"):
					_diag(state, "IK_BYPASSED", "IK 체인과 Target/Pole을 설정하지 않아 입력 포즈를 통과시킵니다.", id, "warning")
				else:
					var solved = AnalyticIK.solve(pose.skeleton, pose.locals, node)
					for diagnostic in solved.get("diagnostics", []):
						_diag(state, diagnostic.code, diagnostic.message, id, diagnostic.get("level", "warning"))
					if not solved.ok:
						_diag(state, solved.error.code, solved.error.message, id)
						pose = {}
					else:
						pose = _copy_pose(pose)
						pose.locals = solved.locals
						state.ik[id] = solved.info
						state.weights[id] = {"influence": solved.info.weight}
		"output": pose = _input(state, id, "pose")
	state.visiting.erase(id)
	state.cache[id] = pose
	return pose

static func _sample(state: Dictionary, node: Dictionary, rest: bool = false) -> Dictionary:
	var clip_id = node.get("clipAssetId", "")
	var lib = state.document.animationLibrary
	if not lib.clips.has(clip_id):
		_diag(state, "MISSING_CLIP", "평가할 클립 에셋을 바인딩하세요.", node.id)
		return {}
	var clip = lib.clips[clip_id]
	var skeleton = lib.skeletons[clip.skeletonId]
	if rest:
		var locals = {}
		for bone in skeleton.bones: locals[bone.id] = {"translation": bone.translation.duplicate(), "rotation": bone.rotation.duplicate(), "scale": bone.scale.duplicate()}
		return {"kind": "pose", "locals": locals, "skeleton": skeleton, "root_delta": Vector3.ZERO}
	var span = float(clip.rangeEnd - clip.rangeStart)
	var elapsed = state.seconds * float(clip.fps) * float(node.get("playbackSpeed", 1.0)) + float(node.get("phaseOffset", 0.0)) * span
	var offset = fposmod(elapsed, span) if node.get("loop", clip.loop) else clampf(elapsed, 0.0, span)
	var frame = float(clip.rangeStart) + offset
	var sampled = Model.sample_pose(state.document, clip_id, frame)
	if not sampled.ok:
		_diag(state, "CLIP_SAMPLE_FAILED", "클립 포즈 샘플링에 실패했습니다.", node.id)
		return {}
	state.samples[node.id] = {"clip_id": clip_id, "frame": frame, "loop": node.get("loop", clip.loop), "playback_speed": node.get("playbackSpeed", 1.0)}
	return {"kind": "pose", "locals": sampled.preview_locals, "skeleton": skeleton, "root_delta": sampled.root_delta}

static func _copy_pose(pose: Dictionary) -> Dictionary:
	return {"kind": "pose", "locals": pose.locals.duplicate(true), "skeleton": pose.skeleton, "root_delta": pose.root_delta}

static func mask_descendants(skeleton: Dictionary, roots: Array) -> Dictionary:
	var selected = {}
	if roots.is_empty():
		for bone in skeleton.bones: selected[bone.id] = true
		return selected
	for root in roots: selected[root] = true
	for pass_index in range(skeleton.bones.size()):
		var added = false
		for bone in skeleton.bones:
			if selected.has(bone.parentId) and not selected.has(bone.id): selected[bone.id] = true; added = true
		if not added: break
	return selected

static func _blend(state: Dictionary, a: Dictionary, b: Dictionary, weight: float, id: String, mask: Array = []) -> Dictionary:
	if not Model.same_skeleton(a.skeleton, b.skeleton):
		_diag(state, "INCOMPATIBLE_SKELETON", "서로 다른 본 계층·기준 포즈의 클립은 혼합할 수 없습니다.", id)
		return {}
	var result = _copy_pose(a)
	var selected = mask_descendants(a.skeleton, mask)
	for selected_id in selected:
		if not result.locals.has(selected_id):
			_diag(state, "INVALID_MASK", "Base 스켈레톤에 mask 본이 없습니다: " + str(selected_id), id)
			return {}
	for bone in a.skeleton.bones:
		if not selected.has(bone.id): continue
		var first = a.locals[bone.id]; var second = b.locals[bone.id]
		var rotation_a = Model.local_transform(first).basis.orthonormalized().get_rotation_quaternion().normalized()
		var rotation_b = Model.local_transform(second).basis.orthonormalized().get_rotation_quaternion().normalized()
		var rotation = Basis(rotation_a.slerp(rotation_b, weight).normalized()).get_euler(EULER_ORDER_ZYX)
		var blended = result.locals[bone.id]
		for axis in range(3):
			blended.translation[axis] = lerpf(float(first.translation[axis]), float(second.translation[axis]), weight)
			blended.scale[axis] = lerpf(float(first.scale[axis]), float(second.scale[axis]), weight)
			blended.rotation[axis] = rad_to_deg(rotation[axis])
		if bone.parentId == null: result.root_delta = a.root_delta.lerp(b.root_delta, weight)
	return result

static func world_from_locals(skeleton: Dictionary, locals: Dictionary) -> Dictionary:
	var world = {}; var pending = skeleton.bones.duplicate()
	for pass_index in range(skeleton.bones.size()):
		var remaining = []
		for bone in pending:
			if bone.parentId == null: world[bone.id] = Model.local_transform(locals[bone.id])
			elif world.has(bone.parentId): world[bone.id] = world[bone.parentId] * Model.local_transform(locals[bone.id])
			else: remaining.append(bone)
		pending = remaining
		if pending.is_empty(): break
	return world
