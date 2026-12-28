class_name MotionStateBatch
extends RefCounted

## Group-shared state machine runtime ("ST batching") for crowds of identical actors.
##
## One MotionFlow v6 StateMachine graph is compiled once; any number of groups then run it.
## A group holds only (state, entered time, fact bits), so evaluating thousands of actors
## costs one transition check per group, not per actor. Members of a group share its state;
## who belongs to which group is up to the caller.
##
## Transition semantics match the Motion Studio Luau export (generated_luau/<ST>.lua):
##   - each state's outgoing edges are ordered by priority (high first), then transitionOrder;
##     edges with from = "*" apply to every state
##   - advance(now): skip a group while now < entered; otherwise the first edge with
##     now - entered >= after and (condition == "" or fact(condition) == expected) fires,
##     state = to, entered = now. At most one transition per group per advance call.
##   - an unknown or unset fact reads as false
##
## Edge fields: after (seconds, default 0), condition (fact name, "" = unconditional),
## expected (bool, default true). Documents without "condition" fall back to "when":
## "" or "always" = unconditional, anything else is treated as a fact name.

const NONE := -1
const MAX_FACTS := 63

var st_id := ""
var initial := 0
var state_names := PackedStringArray()
var fact_names := PackedStringArray()

# Edges in evaluation order, grouped per source state (CSR): state s owns
# [edge_begin[s], edge_begin[s + 1]).
var edge_begin := PackedInt32Array()
var edge_to := PackedInt32Array()
var edge_after := PackedFloat64Array()
var edge_fact := PackedInt32Array() # NONE = unconditional
var edge_expected := PackedByteArray()

# Groups, structure of arrays.
var group_state := PackedInt32Array()
var group_entered := PackedFloat64Array()
var group_facts := PackedInt64Array()

## Filled by advance(): groups that changed state this call and the state they left.
var changed := PackedInt32Array()
var changed_from := PackedInt32Array()


static func load_json(path: String) -> MotionStateBatch:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("MotionStateBatch: cannot read %s" % path)
		return null
	var doc: Variant = JSON.parse_string(text)
	if not doc is Dictionary:
		push_error("MotionStateBatch: %s is not a JSON object" % path)
		return null
	return from_st_doc(doc)


static func from_st_doc(doc: Dictionary) -> MotionStateBatch:
	var batch := MotionStateBatch.new()
	if not batch._compile(doc):
		return null
	return batch


func _compile(doc: Dictionary) -> bool:
	st_id = str(doc.get("id", ""))
	var states: Dictionary = doc.get("states", {})
	var order: Array = doc.get("stateOrder", [])
	if order.is_empty():
		order = states.keys()
		order.sort()
	var index := {}
	var state_ids := PackedStringArray()
	var state_groups := PackedStringArray()
	for sid_v in order:
		var sid := str(sid_v)
		if not states.has(sid) or index.has(sid):
			continue
		index[sid] = state_names.size()
		state_ids.append(sid)
		var st_d: Dictionary = states[sid] as Dictionary
		state_groups.append(str(st_d.get("group", "")))
		state_names.append(str(st_d.get("name", sid)))
	if state_names.is_empty():
		push_error("MotionStateBatch: ST has no states")
		return false
	initial = int(index.get(str(doc.get("initial", "")), 0))

	var trans: Dictionary = doc.get("transitions", {})
	var trans_order: Array = doc.get("transitionOrder", [])
	if trans_order.is_empty():
		trans_order = trans.keys()
		trans_order.sort()
	var fact_index := {}
	var edges: Array[Dictionary] = []
	for seq in trans_order.size():
		var tid := str(trans_order[seq])
		if not trans.has(tid):
			continue
		var tr: Dictionary = trans[tid]
		var from_s := str(tr.get("from", ""))
		var to_s := str(tr.get("to", ""))
		if not index.has(to_s) or (from_s != "*" and not index.has(from_s)):
			push_warning("MotionStateBatch: transition %s references a missing state, skipped" % tid)
			continue
		var cond := str(tr.get("condition", "")) if tr.has("condition") else str(tr.get("when", ""))
		if cond == "always":
			cond = ""
		var fact := NONE
		if cond != "":
			if not fact_index.has(cond):
				if fact_names.size() >= MAX_FACTS:
					push_error("MotionStateBatch: more than %d facts" % MAX_FACTS)
					return false
				fact_index[cond] = fact_names.size()
				fact_names.append(cond)
			fact = fact_index[cond]
		edges.append({
			"from": NONE if from_s == "*" else int(index[from_s]),
			"from_groups": tr.get("fromGroups", tr.get("from_groups", [])) if from_s == "*" else [],
			"exclude_from": tr.get("excludeFrom", tr.get("exclude_from", [])) if from_s == "*" else [],
			"to": int(index[to_s]),
			"after": float(tr.get("after", 0.0)),
			"fact": fact,
			"expected": bool(tr.get("expected", true)),
			"priority": int(tr.get("priority", 0)),
			"seq": seq,
		})

	edge_begin.resize(state_names.size() + 1)
	for s in state_names.size():
		edge_begin[s] = edge_to.size()
		var s_id: String = state_ids[s]
		var s_grp: String = state_groups[s]
		var mine: Array[Dictionary] = []
		for e in edges:
			if e.from == s:
				mine.append(e)
			elif e.from == NONE:
				var exs = e.exclude_from
				if exs is Array and s_id in exs:
					continue
				var fgs = e.from_groups
				if fgs is Array and not fgs.is_empty():
					var g_ok := false
					for fg_v in fgs:
						var fg := str(fg_v)
						if fg != "" and (s_grp == fg or s_grp.begins_with(fg + "/")):
							g_ok = true
							break
					if not g_ok:
						continue
				mine.append(e)
		mine.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return a.priority > b.priority if a.priority != b.priority else a.seq < b.seq)
		for e in mine:
			edge_to.append(e.to)
			edge_after.append(e.after)
			edge_fact.append(e.fact)
			edge_expected.append(1 if e.expected else 0)
	edge_begin[state_names.size()] = edge_to.size()
	return true


func state_index(state_name: String) -> int:
	return state_names.find(state_name)


func fact_index(fact_name: String) -> int:
	return fact_names.find(fact_name)


func group_count() -> int:
	return group_state.size()


## Adds count groups in the initial state, entered at start_time. Returns the first new id.
func add_groups(count: int, start_time: float = 0.0) -> int:
	var first := group_state.size()
	group_state.resize(first + count)
	group_entered.resize(first + count)
	group_facts.resize(first + count)
	for g in range(first, first + count):
		group_state[g] = initial
		group_entered[g] = start_time
		group_facts[g] = 0
	return first


func clear_groups() -> void:
	group_state.clear()
	group_entered.clear()
	group_facts.clear()
	changed.clear()
	changed_from.clear()


func state_of(group: int) -> int:
	return group_state[group]


func state_name_of(group: int) -> String:
	return state_names[group_state[group]]


func entered_at(group: int) -> float:
	return group_entered[group]


## Puts a group into a state directly (spawn, scripted events); no edge is evaluated.
func force_state(group: int, state: int, now: float) -> void:
	group_state[group] = state
	group_entered[group] = now


func set_fact(group: int, fact: int, value: bool) -> void:
	if fact < 0:
		return
	var bit := 1 << fact
	group_facts[group] = (group_facts[group] | bit) if value else (group_facts[group] & ~bit)


func get_fact(group: int, fact: int) -> bool:
	return fact >= 0 and (group_facts[group] >> fact) & 1 == 1


## Replaces all fact bits of a group (bit i = fact_names[i]).
func set_fact_mask(group: int, mask: int) -> void:
	group_facts[group] = mask


## Evaluates groups [from, to) once at time now (to = -1: all groups). Returns how many
## changed state; their ids and previous states are in changed / changed_from.
func advance(now: float, from: int = 0, to: int = -1) -> int:
	changed.clear()
	changed_from.clear()
	if to < 0:
		to = group_state.size()
	for g in range(from, to):
		var entered := group_entered[g]
		if now < entered:
			continue
		var s := group_state[g]
		var facts := group_facts[g]
		var age := now - entered
		for e in range(edge_begin[s], edge_begin[s + 1]):
			if age < edge_after[e]:
				continue
			var f := edge_fact[e]
			if f != NONE and (((facts >> f) & 1) == 1) != (edge_expected[e] == 1):
				continue
			group_state[g] = edge_to[e]
			group_entered[g] = now
			changed.append(g)
			changed_from.append(s)
			break
	return changed.size()
