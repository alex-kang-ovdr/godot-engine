@tool
extends Node3D
## Standalone runtime player component for exported PlayForge Motion Runtime scenes
## and game characters. Runs PoseGraph + InertialBlender + RewindRecorder + Events
## directly on a child Skeleton3D without any editor or tooltime UI dependency.

const MotionRuntime = preload("res://addons/playforge_motion/runtime/motion_runtime.gd")
const PoseGraphModifier = preload("res://addons/playforge_motion/runtime/pose_graph_modifier.gd")

signal state_changed(from_state: String, to_state: String)
signal event_entered(event_id: String, frame: int)

@export_file("*.json") var document_path: String = ""
@export_multiline var document_json: String = ""
@export_range(0.0, 6.0, 0.1) var speed: float = 1.8
@export var playing: bool = true
@export var auto_speed_transitions: bool = true
@export var upper_layer_active: bool = false:
	set(v):
		if upper_layer_active != v:
			upper_layer_active = v
			_sync_layer_state()

var runtime: MotionRuntime = null
var _skeleton: Skeleton3D = null
var _modifier: PoseGraphModifier = null
var _last_state: String = ""
var _last_step: Dictionary = {}


func _ready() -> void:
	_skeleton = get_node_or_null("Skeleton3D") as Skeleton3D
	if _skeleton != null:
		for child in _skeleton.get_children():
			if child is SkeletonModifier3D and child.get_script() == PoseGraphModifier:
				_modifier = child as PoseGraphModifier
				break
	if not document_json.is_empty() or not document_path.is_empty():
		load_and_compile()


func load_and_compile() -> Dictionary:
	var text := document_json
	if text.is_empty() and not document_path.is_empty() and FileAccess.file_exists(document_path):
		text = FileAccess.get_file_as_string(document_path)
	if text.is_empty():
		return {"ok": false, "error": {"code": "NO_DOCUMENT", "message": "document_json 또는 document_path를 지정하세요."}}
	var parsed = JSON.parse_string(text)
	if not parsed is Dictionary:
		return {"ok": false, "error": {"code": "INVALID_JSON", "message": "유효한 Motion Document JSON이 필요합니다."}}
	return compile_from_document(parsed)


func compile_from_document(document: Dictionary) -> Dictionary:
	if runtime != null:
		runtime.dispose()
	runtime = MotionRuntime.new()
	var opts := {}
	if is_instance_valid(_skeleton):
		opts["skeleton"] = _skeleton
	var compiled := runtime.compile_document(document, opts)
	if not compiled.get("ok", false):
		return compiled
	if not is_instance_valid(_skeleton):
		_skeleton = runtime.get_skeleton()
	if is_instance_valid(_modifier):
		# Keep PoseGraphModifier wired so Skeleton3D modifier stack owns pose order if desired;
		# MotionRuntime drives PoseGraph + IK + Events + Rewind deterministically in _process.
		_modifier.graph = null
	_last_state = str(compiled.get("initial_state", ""))
	_sync_layer_state()
	return compiled


func _sync_layer_state() -> void:
	if runtime == null or not runtime.is_compiled():
		return
	if upper_layer_active:
		runtime.play_layer()
	else:
		runtime.cancel_layer(0.1)


func transition_to(state_id: String, duration: float = -1.0) -> Dictionary:
	if runtime == null or not runtime.is_compiled():
		return {"ok": false, "error": {"code": "NOT_COMPILED", "message": "Runtime이 컴파일되지 않았습니다."}}
	return runtime.transition_to(state_id, duration, true)


func step_runtime(delta: float) -> Dictionary:
	if runtime == null or not runtime.is_compiled():
		return {}
	_last_step = runtime.step(delta, {"speed": speed}, auto_speed_transitions)
	if _last_step.get("ok", false):
		var cur := str(_last_step.get("state", ""))
		if cur != _last_state:
			var prev := _last_state
			_last_state = cur
			state_changed.emit(prev, cur)
		var ev: Dictionary = _last_step.get("events", {})
		for eid in ev.get("entered_ids", []):
			event_entered.emit(str(eid), int(ev.get("frame", 0)))
	return _last_step


func _process(delta: float) -> void:
	if not playing or runtime == null or not runtime.is_compiled():
		return
	step_runtime(delta)


func _exit_tree() -> void:
	if runtime != null:
		runtime.dispose()
		runtime = null
