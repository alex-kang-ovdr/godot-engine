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
	var _nodes_map: Dictionary
	var _inputs_map: Dictionary
	var _unbound_diags: Array
	var _hasher: Callable

	func _init(snapshot: Dictionary, output_id: String, source_hash: String, source_hash_scheme: String, evaluator: Callable, nodes_map: Dictionary = {}, inputs_map: Dictionary = {}, unbound_diags: Array = [], hasher: Callable = Callable()) -> void:
		_snapshot = snapshot
		_output_id = output_id
		_source_hash = source_hash
		_source_hash_scheme = source_hash_scheme
		_evaluator = evaluator
		_nodes_map = nodes_map
		_inputs_map = inputs_map
		_unbound_diags = unbound_diags
		_hasher = hasher

	func evaluate(seconds, parameters = {}, readonly_output: bool = false) -> Dictionary:
		return _evaluator.call(_snapshot, seconds, parameters, _output_id, _nodes_map, _inputs_map, _unbound_diags, readonly_output)

	func get_parameters() -> Dictionary:
		return _snapshot.defaultParameters.duplicate(true)

	func get_source_hash() -> String:
		if _source_hash.is_empty() and _hasher.is_valid():
			_source_hash = str(_hasher.call(_snapshot))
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

static func _compute_source_hash(source: Dictionary) -> String:
	var hash = HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	var canonical_json = JSON.stringify(_canonical_hash_value(source), "", true, true)
	hash.update((SOURCE_HASH_SCHEME + "\n" + canonical_json).to_utf8_buffer())
	return hash.finish().hex_encode()

static func prepare(document, output_id: String = "", compute_hash: bool = true, skip_validation: bool = false) -> Dictionary:
	if not skip_validation:
		var diagnostics = _document_diagnostics(document)
		if not diagnostics.is_empty(): return _failed(diagnostics, output_id)
	var source = document if skip_validation else document.duplicate(true)
	var outputs = []
	var nodes_map: Dictionary = {}
	var unbound_diags: Array = []
	for node in source.nodes:
		nodes_map[node.id] = node
		if node.type == "output": outputs.append(node.id)
		if node.type in ["clip", "layer"] and not node.has("clipAssetId"):
			unbound_diags.append({"level": "warning", "code": "UNBOUND_CLIP", "node_id": node.id, "message": "클립 에셋이 연결되지 않았습니다."})
	var inputs_map: Dictionary = {}
	for edge in source.edges:
		inputs_map[str(edge["to"]) + ":" + str(edge.port)] = edge["from"]
	if output_id.is_empty():
		if outputs.has("output"): output_id = "output"
		elif not outputs.is_empty(): output_id = str(outputs[0])
	var selected = nodes_map.get(output_id, {})
	if selected.is_empty() or selected.type == "param":
		return _failed([{"level":"error", "code":"MISSING_OUTPUT", "node_id":output_id, "message":"평가할 Pose 노드 또는 Output을 선택하세요."}], output_id)
	var source_hash := _compute_source_hash(source) if compute_hash else ""
	if not skip_validation:
		_freeze_json(source)
	return {"ok":true, "program":PreparedGraph.new(source, output_id, source_hash, SOURCE_HASH_SCHEME, _evaluate_validated, nodes_map, inputs_map, unbound_diags, _compute_source_hash), "diagnostics":[], "output_id":output_id, "source_document_sha256":source_hash, "source_document_hash_scheme":SOURCE_HASH_SCHEME}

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

static func _evaluate_validated(document: Dictionary, seconds, parameters, output_id: String, pre_nodes: Dictionary = {}, pre_inputs: Dictionary = {}, pre_unbound: Array = [], readonly_output: bool = false) -> Dictionary:
	var diagnostics: Array = []
	if not Model._num(seconds, 0, 1000000000) or not parameters is Dictionary:
		diagnostics.append({"level": "error", "code": "INVALID_INPUT", "node_id": "", "message": "시간은 0 이상의 유한한 초 단위 값, parameters는 객체여야 합니다."})
		return _failed(diagnostics, output_id)
	var settings = document.defaultParameters.duplicate(false)
	for key in parameters:
		var low := 0.0; var high := 1.0
		if key == "speed": low = 0.0; high = 6.0
		elif key == "turn": low = -1.0; high = 1.0
		elif key == "blend": low = 0.0; high = 1.0
		else:
			diagnostics.append({"level": "error", "code": "INVALID_PARAMETER", "node_id": "", "message": "speed 0–6 / turn -1–1 / blend 0–1 범위를 확인하세요."})
			return _failed(diagnostics, output_id)
		if not Model._num(parameters[key], low, high):
			diagnostics.append({"level": "error", "code": "INVALID_PARAMETER", "node_id": "", "message": "speed 0–6 / turn -1–1 / blend 0–1 범위를 확인하세요."})
			return _failed(diagnostics, output_id)
		settings[key] = parameters[key]
	var nodes_map: Dictionary = pre_nodes
	var inputs_map: Dictionary = pre_inputs
	if nodes_map.is_empty():
		nodes_map = {}
		inputs_map = {}
		var outputs = []
		for node in document.nodes:
			nodes_map[node.id] = node
			if node.type == "output": outputs.append(node.id)
			if node.type in ["clip", "layer"] and not node.has("clipAssetId"):
				diagnostics.append({"level": "warning", "code": "UNBOUND_CLIP", "node_id": node.id, "message": "클립 에셋이 연결되지 않았습니다."})
		for edge in document.edges: inputs_map[str(edge["to"]) + ":" + str(edge.port)] = edge["from"]
		if output_id.is_empty():
			if outputs.has("output"): output_id = "output"
			elif not outputs.is_empty(): output_id = str(outputs[0])
	else:
		if not pre_unbound.is_empty():
			diagnostics.append_array(pre_unbound)
	var state = {"document": document, "seconds": float(seconds), "parameters": settings, "nodes": nodes_map, "inputs": inputs_map, "cache": {}, "visiting": {}, "diagnostics": diagnostics, "weights": {}, "samples": {}, "ik": {}}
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
	var out_skeleton: Dictionary = pose.skeleton if readonly_output else pose.skeleton.duplicate(true)
	return {"ok": true, "world": world, "locals": pose.locals, "skeleton": out_skeleton, "root_delta": pose.root_delta, "diagnostics": diagnostics, "weights": state.weights, "samples": state.samples, "ik":state.ik, "output_id": output_id, "seconds": float(seconds), "parameters": settings}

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
	var sampled = Model.sample_pose(state.document, clip_id, frame, false, false)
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
	var result_locals: Dictionary = a.locals.duplicate(false)
	var result_root_delta: Vector3 = a.root_delta
	var selected = mask_descendants(a.skeleton, mask)
	for selected_id in selected:
		if not result_locals.has(selected_id):
			_diag(state, "INVALID_MASK", "Base 스켈레톤에 mask 본이 없습니다: " + str(selected_id), id)
			return {}
	for bone in a.skeleton.bones:
		var bid = bone.id
		if not selected.has(bid): continue
		var first: Dictionary = a.locals[bid]
		var second: Dictionary = b.locals[bid]
		var ft: Array = first.translation; var st: Array = second.translation
		var fr: Array = first.rotation; var sr: Array = second.rotation
		var fs: Array = first.scale; var ss: Array = second.scale
		var same_t: bool = (ft[0] == st[0] and ft[1] == st[1] and ft[2] == st[2])
		var same_r: bool = (fr[0] == sr[0] and fr[1] == sr[1] and fr[2] == sr[2])
		var same_s: bool = (fs[0] == ss[0] and fs[1] == ss[1] and fs[2] == ss[2])
		if not (same_t and same_r and same_s):
			var new_t: Array = ft if same_t else [lerpf(float(ft[0]), float(st[0]), weight), lerpf(float(ft[1]), float(st[1]), weight), lerpf(float(ft[2]), float(st[2]), weight)]
			var new_s: Array = fs if same_s else [lerpf(float(fs[0]), float(ss[0]), weight), lerpf(float(fs[1]), float(ss[1]), weight), lerpf(float(fs[2]), float(ss[2]), weight)]
			var new_r: Array = fr
			if not same_r:
				var qa := Basis.from_euler(Vector3(deg_to_rad(float(fr[0])), deg_to_rad(float(fr[1])), deg_to_rad(float(fr[2]))), EULER_ORDER_ZYX).get_rotation_quaternion().normalized()
				var qb := Basis.from_euler(Vector3(deg_to_rad(float(sr[0])), deg_to_rad(float(sr[1])), deg_to_rad(float(sr[2]))), EULER_ORDER_ZYX).get_rotation_quaternion().normalized()
				var e := Basis(qa.slerp(qb, weight).normalized()).get_euler(EULER_ORDER_ZYX)
				new_r = [rad_to_deg(e.x), rad_to_deg(e.y), rad_to_deg(e.z)]
			result_locals[bid] = {"translation": new_t, "rotation": new_r, "scale": new_s}
		if bone.parentId == null: result_root_delta = a.root_delta.lerp(b.root_delta, weight)
	return {"kind": "pose", "locals": result_locals, "skeleton": a.skeleton, "root_delta": result_root_delta}

static func world_from_locals(skeleton: Dictionary, locals: Dictionary) -> Dictionary:
	return Model.world_from_locals(skeleton, locals)
