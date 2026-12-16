@tool
class_name MotionStateMachineData
extends Resource

# Compiled MotionFlow v6 StateMachine binary resource (*.st.res, ResourceFormatBinary zstd).
# Pre-indexes states & transitions in transitionOrder for zero-parse runtime loading.

@export var format_version: int = 1
@export var st_id: String = ""
@export var st_name: String = ""
@export var initial_state: String = ""
@export var semantic_hash: String = ""

# Pre-indexed flat arrays
@export var state_ids: PackedStringArray = PackedStringArray()
@export var state_names: PackedStringArray = PackedStringArray()
@export var state_clips: PackedStringArray = PackedStringArray()
@export var trans_ids: PackedStringArray = PackedStringArray()
@export var trans_from_idx: PackedInt32Array = PackedInt32Array()
@export var trans_to_idx: PackedInt32Array = PackedInt32Array()
@export var trans_priority: PackedInt32Array = PackedInt32Array()
@export var trans_blend_ms: PackedInt32Array = PackedInt32Array()
@export var trans_when: PackedStringArray = PackedStringArray()
@export var trans_transition_clip: PackedStringArray = PackedStringArray()

# Full pre-normalized runtime graph dictionary ready for MotionGraph evaluator
@export var graph_payload: Dictionary = {}

func compile_from_v6(st_doc: Dictionary, char_doc: Dictionary = {}) -> void:
	const Codec = preload("res://addons/motion_studio/runtime/motion_v6_codec.gd")
	st_id = str(st_doc.get("id", ""))
	st_name = str(st_doc.get("name", ""))
	initial_state = str(st_doc.get("initial", ""))
	semantic_hash = Codec.compute_semantic_hash(st_doc)

	var s_ids := PackedStringArray()
	var s_names := PackedStringArray()
	var s_clips := PackedStringArray()
	var idx_map := {}
	var states: Dictionary = st_doc.get("states", {})
	var keys := states.keys()
	keys.sort()
	for i in keys.size():
		var sid := str(keys[i])
		var s: Dictionary = states[keys[i]]
		idx_map[sid] = i
		s_ids.append(sid)
		s_names.append(str(s.get("name", sid)))
		s_clips.append(str(s.get("clip", "")))
	state_ids = s_ids
	state_names = s_names
	state_clips = s_clips

	var t_ids := PackedStringArray()
	var t_from := PackedInt32Array()
	var t_to := PackedInt32Array()
	var t_prio := PackedInt32Array()
	var t_blend := PackedInt32Array()
	var t_when := PackedStringArray()
	var t_tclip := PackedStringArray()
	var trans: Dictionary = st_doc.get("transitions", {})
	for eid_v in st_doc.get("transitionOrder", []):
		var eid := str(eid_v)
		if not trans.has(eid):
			continue
		var tr: Dictionary = trans[eid]
		var f_s := str(tr.get("from", ""))
		var t_s := str(tr.get("to", ""))
		t_ids.append(eid)
		t_from.append(-1 if f_s == "*" else int(idx_map.get(f_s, -2)))
		t_to.append(int(idx_map.get(t_s, -2)))
		t_prio.append(int(tr.get("priority", 0)))
		t_blend.append(int(tr.get("blendMs", 150)))
		t_when.append(str(tr.get("when", "always")))
		t_tclip.append(str(tr.get("transitionClip", "")))
	trans_ids = t_ids
	trans_from_idx = t_from
	trans_to_idx = t_to
	trans_priority = t_prio
	trans_blend_ms = t_blend
	trans_when = t_when
	trans_transition_clip = t_tclip

	graph_payload = Codec.v6_st_and_layout_to_graph(st_doc, {}, char_doc)
	graph_payload.semantic_hash = semantic_hash
	graph_payload.st_id = st_id
