@tool
extends RefCounted

# MotionStudio Behavior Graph Schema & Evaluator
# Preserves backward compatibility with v1 history graphs while supporting v6 authoring and runtime parity:
# - Typed Variables: bool, int, float (hkbVariableValueSet) + numeric comparisons (var_gt/gte/lt/lte/eq/neq)
# - Start State Modes: default, sync, random (hkbStateMachine::m_startStateMode)
# - Transition Flags: disabled, delay_state_change, uninterruptible, abut_end, allow_self
# - Self-Transition Modes: continue, reset, blend (hkbTransitionEffect::m_selfTransitionMode)
# - Trigger Intervals: [trigger_enter, trigger_exit] local time window (m_triggerInterval)
# - Event + Condition Conjunction (event_name + when)
# - Wildcard (*) lower tie-break priority than explicit state-to-state transitions
# - Return to Previous State & Random Transition events
# - State Enter / Exit Notify Events & Clip Triggers (cyclic / acyclic / relative_to_end)

const CONDITIONS = [
	"always", "idle", "walking", "running", "jumping", "landed", "grounded",
	"airborne", "finished", "speed_above", "event",
]
const BLEND_MODES = ["off", "speed", "direction", "var_1d", "var_2d"]
const VAR_OPS = ["var_eq", "var_neq", "var_gt", "var_gte", "var_lt", "var_lte"]
const START_MODES = ["default", "sync", "random"]
const SELF_MODES = ["continue", "reset", "blend"]
const VAR_TYPES = ["bool", "int", "float"]
const DEFAULTS = ["Idle", "Walk", "Run", "Jump"]
const VIEW = {
	"fixed": ["카메라 고정", 0.0, 0, 1],
	"yaw": ["시작 방위각 (°)", 0.0, -180, 180], "pitch": ["시작 고도각 (°)", 10.3132, -85, 85],
	"range": ["카메라 거리 (m)", 4.25, 1.7, 100], "height": ["주시 높이 (m)", 1.16, -10, 10],
	"angle": ["시야각 (°)", 45.0, 10, 120], "near": ["근거리 (m)", 0.05, 0.01, 5], "far": ["원거리 (m)", 4000.0, 10, 10000],
}
const KEYS = ["A","B","C","D","E","F","G","H","I","J","K","L","M","N","O","P","Q","R","S","T","U","V","W","X","Y","Z","0","1","2","3","4","5","6","7","8","9","Space","Shift","Ctrl","Alt","Left","Right","Up","Down","RMB"]
const ACTIONS = {"forward":"앞으로","back":"뒤로","left":"왼쪽","right":"오른쪽","jump":"점프 / 오르기","walk":"걷기","turn_left":"시점 왼쪽","turn_right":"시점 오른쪽","sprint":"질주","crouch":"앉기 / 구르기","ragdoll":"래그돌 / 기상","camera":"카메라 전환","aim":"조준","face_view":"시점 기준 회전","face_move":"이동 기준 회전"}
const BASIC = {"forward":["W"],"back":["S"],"left":["A"],"right":["D"],"walk":["Shift"],"jump":["Space"],"turn_left":["Left"],"turn_right":["Right"]}
const ADVANCED = {"forward":["W","Up"],"back":["S","Down"],"left":["A","Left"],"right":["D","Right"],"jump":["Space"],"sprint":["Shift"],"walk":["Ctrl"],"crouch":["Alt"],"ragdoll":["X"],"camera":["C"],"aim":["RMB"],"face_view":["1"],"face_move":["2"]}
const SETTINGS = {
	"double_tap":["두 번 누르기 (초)",0.3,0.05,1.0],"hold":["시점 길게 누르기 (초)",0.35,0.05,2.0],
	"reach":["장애물 탐지 거리 (m)",0.87,0.1,3.0],"low":["최소 높이 (m)",0.35,0.01,3.0],
	"split":["낮은 / 높은 턱 경계 (m)",1.35,0.1,4.0],"high":["최대 높이 (m)",2.35,0.2,5.0],
	"slope":["바닥 법선 Y 최솟값",0.8,0.1,1.0],"recovery":["기상 탐지 거리 (m)",0.96,0.1,3.0],
	"fov":["3인칭 시야각 (°)",56.0,25.0,120.0],"first_fov":["1인칭 시야각 (°)",68.0,25.0,120.0],
	"shoulder":["어깨 오프셋 (m)",0.42,0.0,1.5],"zoom":["조준 거리 (m)",1.7,0.3,8.0],
	"distance":["카메라 거리 (m)",4.5,1.7,9.0],"accel":["가속도 (m/s²)",30.0,0.1,100.0],
}
const PHYSICS_MODES = ["motion","launch","fall","ragdoll","recover","climb","roll","once","hang","custom"]
const SCRIPT_HOOKS = ["on_activate", "on_pre_update", "on_generate", "on_handle_event", "on_deactivate"]
static var _guard_ast_cache := {}

static func _guard_tokenize(expr: String) -> Dictionary:
	var tokens: Array = []
	var n := expr.length()
	var i := 0
	while i < n:
		var ch := expr[i]
		if ch == " " or ch == "\t" or ch == "\r" or ch == "\n":
			i += 1
			continue
		if ch == "(":
			tokens.append({"t": "LPAREN", "v": "("})
			i += 1
			continue
		if ch == ")":
			tokens.append({"t": "RPAREN", "v": ")"})
			i += 1
			continue
		if ch == ",":
			tokens.append({"t": "COMMA", "v": ","})
			i += 1
			continue
		if ch == "-" and i + 1 < n and expr[i + 1] >= "0" and expr[i + 1] <= "9":
			tokens.append({"t": "MINUS", "v": "-"})
			i += 1
			continue
		if i + 1 < n:
			var two := expr.substr(i, 2)
			if two in ["||", "&&", "==", "!=", "<=", ">="]:
				tokens.append({"t": "OP", "v": two})
				i += 2
				continue
		if ch in ["!", "<", ">"]:
			tokens.append({"t": "OP", "v": ch})
			i += 1
			continue
		if ch == "'" or ch == "\"":
			var quote := ch
			i += 1
			var s := ""
			var closed := false
			while i < n:
				var c := expr[i]
				if c == "\\" and i + 1 < n:
					i += 1
					s += expr[i]
				elif c == quote:
					closed = true
					i += 1
					break
				else:
					s += c
				i += 1
			if not closed:
				return {"ok": false, "error": "닫히지 않은 문자열 리터럴"}
			tokens.append({"t": "STR", "v": s})
			continue
		if ch >= "0" and ch <= "9":
			var start := i
			var has_dot := false
			while i < n:
				var c2 := expr[i]
				if c2 >= "0" and c2 <= "9":
					i += 1
				elif c2 == "." and not has_dot:
					has_dot = true
					i += 1
				else:
					break
			var num_s := expr.substr(start, i - start)
			tokens.append({"t": "NUM", "v": float(num_s)})
			continue
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or ch == "_":
			var start_id := i
			while i < n:
				var ci := expr[i]
				if (ci >= "a" and ci <= "z") or (ci >= "A" and ci <= "Z") or (ci >= "0" and ci <= "9") or ci == "_" or ci == ".":
					i += 1
				else:
					break
			var ident := expr.substr(start_id, i - start_id)
			match ident:
				"and": tokens.append({"t": "OP", "v": "&&"})
				"or": tokens.append({"t": "OP", "v": "||"})
				"not": tokens.append({"t": "OP", "v": "!"})
				"true": tokens.append({"t": "BOOL", "v": true})
				"false": tokens.append({"t": "BOOL", "v": false})
				_: tokens.append({"t": "IDENT", "v": ident})
			continue
		return {"ok": false, "error": "알 수 없는 문자: " + ch}
	return {"ok": true, "tokens": tokens}

static func _guard_peek(st: Dictionary) -> Dictionary:
	var toks: Array = st.tokens
	var p: int = int(st.pos)
	if p >= toks.size():
		return {}
	return toks[p]

static func _guard_parse_or(st: Dictionary) -> Dictionary:
	var left := _guard_parse_and(st)
	if left.has("err"):
		return left
	while true:
		var tk := _guard_peek(st)
		if tk.get("t", "") == "OP" and str(tk.get("v", "")) == "||":
			st.pos = int(st.pos) + 1
			var right := _guard_parse_and(st)
			if right.has("err"):
				return right
			left = {"k": "or", "a": left, "b": right}
		else:
			break
	return left

static func _guard_parse_and(st: Dictionary) -> Dictionary:
	var left := _guard_parse_not(st)
	if left.has("err"):
		return left
	while true:
		var tk := _guard_peek(st)
		if tk.get("t", "") == "OP" and str(tk.get("v", "")) == "&&":
			st.pos = int(st.pos) + 1
			var right := _guard_parse_not(st)
			if right.has("err"):
				return right
			left = {"k": "and", "a": left, "b": right}
		else:
			break
	return left

static func _guard_parse_not(st: Dictionary) -> Dictionary:
	var tk := _guard_peek(st)
	if tk.get("t", "") == "OP" and str(tk.get("v", "")) == "!":
		st.pos = int(st.pos) + 1
		var inner := _guard_parse_not(st)
		if inner.has("err"):
			return inner
		return {"k": "not", "a": inner}
	return _guard_parse_cmp(st)

static func _guard_parse_cmp(st: Dictionary) -> Dictionary:
	var left := _guard_parse_primary(st)
	if left.has("err"):
		return left
	var tk := _guard_peek(st)
	if tk.get("t", "") == "OP" and str(tk.get("v", "")) in ["==", "!=", "<=", ">=", "<", ">"]:
		var op := str(tk.v)
		st.pos = int(st.pos) + 1
		var right := _guard_parse_primary(st)
		if right.has("err"):
			return right
		return {"k": "cmp", "op": op, "a": left, "b": right}
	return left

static func _guard_parse_primary(st: Dictionary) -> Dictionary:
	var tk := _guard_peek(st)
	if tk.is_empty():
		return {"err": "예상치 못한 조건식 끝"}
	var tt := str(tk.t)
	if tt == "LPAREN":
		st.pos = int(st.pos) + 1
		var inner := _guard_parse_or(st)
		if inner.has("err"):
			return inner
		var end_tk := _guard_peek(st)
		if end_tk.get("t", "") != "RPAREN":
			return {"err": "닫는 괄호 ')'가 필요합니다."}
		st.pos = int(st.pos) + 1
		return inner
	if tt == "MINUS":
		st.pos = int(st.pos) + 1
		var nt := _guard_peek(st)
		if nt.get("t", "") != "NUM":
			return {"err": "'-' 뒤에 숫자가 필요합니다."}
		st.pos = int(st.pos) + 1
		return {"k": "lit", "v": -float(nt.v)}
	if tt == "NUM" or tt == "STR" or tt == "BOOL":
		st.pos = int(st.pos) + 1
		return {"k": "lit", "v": tk.v}
	if tt == "IDENT":
		var ident := str(tk.v)
		st.pos = int(st.pos) + 1
		var nxt := _guard_peek(st)
		if nxt.get("t", "") == "LPAREN":
			if ident not in ["tag", "has_tag", "in_group", "in_state"]:
				return {"err": "지원하지 않는 함수: " + ident}
			st.pos = int(st.pos) + 1
			var args: Array = []
			while true:
				var arg_tk := _guard_peek(st)
				if arg_tk.get("t", "") != "STR":
					return {"err": "%s() 인자는 문자열이어야 합니다." % ident}
				args.append(str(arg_tk.v))
				st.pos = int(st.pos) + 1
				var sep := _guard_peek(st)
				if sep.get("t", "") == "COMMA":
					st.pos = int(st.pos) + 1
					continue
				if sep.get("t", "") == "RPAREN":
					st.pos = int(st.pos) + 1
					break
				return {"err": "%s()에서 ',' 또는 ')'가 필요합니다." % ident}
			if args.is_empty():
				return {"err": "%s()는 최소 1개의 인자가 필요합니다." % ident}
			return {"k": "call", "fn": ident, "args": args}
		return {"k": "var", "name": ident}
	return {"err": "예상치 못한 토큰: " + str(tk.get("v", tt))}

static func _guard_compile(expr: String) -> Dictionary:
	var key := expr.strip_edges()
	if key == "":
		return {"ok": true, "ast": null}
	if _guard_ast_cache.has(key):
		return _guard_ast_cache[key]
	var res: Dictionary
	var tok_r := _guard_tokenize(key)
	if not bool(tok_r.get("ok", false)):
		res = {"ok": false, "error": str(tok_r.get("error", "토큰 오류"))}
	else:
		var st := {"tokens": tok_r.tokens, "pos": 0}
		var ast := _guard_parse_or(st)
		if ast.has("err"):
			res = {"ok": false, "error": str(ast.err)}
		elif int(st.pos) < (tok_r.tokens as Array).size():
			res = {"ok": false, "error": "조건식 끝에 불필요한 토큰이 있습니다."}
		else:
			res = {"ok": true, "ast": ast}
	if _guard_ast_cache.size() >= 512:
		_guard_ast_cache.clear()
	_guard_ast_cache[key] = res
	return res

static func validate_guard_expr(expr: String) -> String:
	var s := expr.strip_edges()
	if s == "":
		return ""
	if s.length() > 300 or "\n" in s:
		return "조건식은 300자 이하 한 줄이어야 합니다."
	var cr := _guard_compile(s)
	return "" if bool(cr.get("ok", false)) else str(cr.get("error", "조건식 오류"))

static func _guard_cmp_values(op: String, a, b) -> bool:
	if a is String or b is String:
		var sa := str(a)
		var sb := str(b)
		match op:
			"==": return sa == sb
			"!=": return sa != sb
			"<": return sa < sb
			"<=": return sa <= sb
			">": return sa > sb
			">=": return sa >= sb
		return false
	var fa := (1.0 if a else 0.0) if a is bool else float(a)
	var fb := (1.0 if b else 0.0) if b is bool else float(b)
	match op:
		"==": return absf(fa - fb) < 0.0001
		"!=": return absf(fa - fb) >= 0.0001
		"<": return fa < fb
		"<=": return fa <= fb
		">": return fa > fb
		">=": return fa >= fb
	return false

static func _guard_truthy(v) -> bool:
	if v == null:
		return false
	if v is bool:
		return v
	if v is int or v is float:
		return not is_zero_approx(float(v))
	if v is String:
		return v != ""
	return bool(v)

static func _guard_eval_call(doc: Dictionary, current: String, fn_name: String, args: Array) -> bool:
	var nd: Dictionary = doc.get("nodes", {}).get(current, {})
	match fn_name:
		"tag", "has_tag":
			var tags = nd.get("tags", [])
			if not (tags is Array):
				return false
			for arg in args:
				if str(arg) in tags:
					return true
			return false
		"in_group":
			var cur_g := str(nd.get("group", ""))
			for arg in args:
				if group_matches(cur_g, str(arg)):
					return true
			return false
		"in_state":
			for arg in args:
				if current == str(arg):
					return true
			return false
	return false

static func _guard_resolve_val(doc: Dictionary, current: String, facts: Dictionary, name: String):
	match name:
		"state": return current
		"group": return str(doc.get("nodes", {}).get(current, {}).get("group", ""))
		"speed": return float(facts.get("speed_above", 0.0))
		"state_time": return float(facts.get("__state_time", 0.0))
		"norm_time": return float(facts.get("__norm_time", 0.0))
	for pref: String in ["sensor", "held", "pressed", "released"]:
		var dot_p: String = pref + "."
		if name.begins_with(dot_p):
			return facts.get(pref + ":" + name.substr(dot_p.length()), false)
	if facts.has("var:" + name):
		return facts["var:" + name]
	if facts.has("flag:" + name):
		return facts["flag:" + name]
	return facts.get(name, false)

static func _guard_eval_node(node: Dictionary, doc: Dictionary, current: String, facts: Dictionary):
	match str(node.k):
		"lit": return node.v
		"var": return _guard_resolve_val(doc, current, facts, str(node.name))
		"call": return _guard_eval_call(doc, current, str(node.fn), node.args)
		"not": return not _guard_truthy(_guard_eval_node(node.a, doc, current, facts))
		"and":
			if not _guard_truthy(_guard_eval_node(node.a, doc, current, facts)):
				return false
			return _guard_truthy(_guard_eval_node(node.b, doc, current, facts))
		"or":
			if _guard_truthy(_guard_eval_node(node.a, doc, current, facts)):
				return true
			return _guard_truthy(_guard_eval_node(node.b, doc, current, facts))
		"cmp":
			var va = _guard_eval_node(node.a, doc, current, facts)
			var vb = _guard_eval_node(node.b, doc, current, facts)
			return _guard_cmp_values(str(node.op), va, vb)
	return false

static func eval_guard(doc: Dictionary, current: String, facts: Dictionary, expr: String) -> bool:
	var s := expr.strip_edges()
	if s == "":
		return true
	var cr := _guard_compile(s)
	if not bool(cr.get("ok", false)) or cr.ast == null:
		return false
	return _guard_truthy(_guard_eval_node(cr.ast, doc, current, facts))

static func _guard_static_val(node: Dictionary, doc: Dictionary, current: String) -> Dictionary:
	match str(node.k):
		"lit": return {"dyn": false, "v": node.v}
		"var":
			var nm := str(node.name)
			if nm == "state":
				return {"dyn": false, "v": current}
			if nm == "group":
				return {"dyn": false, "v": str(doc.get("nodes", {}).get(current, {}).get("group", ""))}
			return {"dyn": true}
		"call":
			return {"dyn": false, "v": _guard_eval_call(doc, current, str(node.fn), node.args)}
	return {"dyn": true}

static func _guard_static_eval_node(node: Dictionary, doc: Dictionary, current: String) -> int:
	match str(node.k):
		"lit": return 1 if _guard_truthy(node.v) else 0
		"var":
			var sv := _guard_static_val(node, doc, current)
			if bool(sv.dyn):
				return -1
			return 1 if _guard_truthy(sv.v) else 0
		"call":
			return 1 if _guard_eval_call(doc, current, str(node.fn), node.args) else 0
		"not":
			var r := _guard_static_eval_node(node.a, doc, current)
			return -1 if r == -1 else (0 if r == 1 else 1)
		"and":
			var ra := _guard_static_eval_node(node.a, doc, current)
			if ra == 0:
				return 0
			var rb := _guard_static_eval_node(node.b, doc, current)
			if rb == 0:
				return 0
			return 1 if (ra == 1 and rb == 1) else -1
		"or":
			var ra := _guard_static_eval_node(node.a, doc, current)
			if ra == 1:
				return 1
			var rb := _guard_static_eval_node(node.b, doc, current)
			if rb == 1:
				return 1
			return 0 if (ra == 0 and rb == 0) else -1
		"cmp":
			var va := _guard_static_val(node.a, doc, current)
			var vb := _guard_static_val(node.b, doc, current)
			if bool(va.dyn) or bool(vb.dyn):
				return -1
			return 1 if _guard_cmp_values(str(node.op), va.v, vb.v) else 0
	return -1

static func static_eval_guard(doc: Dictionary, current: String, expr: String) -> int:
	var s := expr.strip_edges()
	if s == "":
		return 1
	var cr := _guard_compile(s)
	if not bool(cr.get("ok", false)) or cr.ast == null:
		return 0
	return _guard_static_eval_node(cr.ast, doc, current)

static func edge_can_ever_match_source(doc: Dictionary, e: Dictionary, state_id: String) -> bool:
	if not edge_matches_source(doc, e, state_id):
		return false
	var g_expr := str(e.get("guard", "")).strip_edges()
	if g_expr != "" and static_eval_guard(doc, state_id, g_expr) == 0:
		return false
	return true

static func valid_script_path(path) -> bool:
	if not path is String:
		return false
	if path == "":
		return true
	return path.begins_with("res://scripts/") and path.ends_with(".gd") and not ".." in path and path.length() <= 160

static func valid_method_name(nm) -> bool:
	if not nm is String:
		return false
	if nm == "":
		return true
	return nm.length() <= 64 and nm.is_valid_ascii_identifier()

static func initial() -> Dictionary:
	var doc := {"version": 1, "revision": 0, "start": "Idle", "nodes": {}, "edges": {}, "variables": {}}
	for i in DEFAULTS.size():
		var key: String = DEFAULTS[i]
		doc.nodes[key] = {"name": key, "x": 40 + i % 2 * 250, "y": 50 + floori(i / 2.0) * 195}
		doc.edges["to" + key] = {"from": "*", "to": key, "when": ["idle", "walking", "running", "jumping"][i],
			"priority": 10 if i == 3 else 0, "blend": 0.08 if i == 3 else 0.15, "value": 0.0}
	return doc

static func valid_id(id) -> bool:
	return id is String and id.length() <= 60 and id.is_valid_ascii_identifier() and id not in ["Start", "End", "RESET"]

static func group_matches(state_group: String, scope_group: String) -> bool:
	if scope_group == "":
		return false
	return state_group == scope_group or state_group.begins_with(scope_group + "/")

static func edge_matches_source(doc: Dictionary, e: Dictionary, state_id: String) -> bool:
	var ef := str(e.get("from", ""))
	if ef != "*":
		return ef == state_id
	var excl = e.get("exclude_from", [])
	if excl is Array and state_id in excl:
		return false
	var fgroups = e.get("from_groups", [])
	if fgroups is Array and not fgroups.is_empty():
		var sgroup: String = str(doc.get("nodes", {}).get(state_id, {}).get("group", ""))
		for fg_v in fgroups:
			if group_matches(sgroup, str(fg_v)):
				return true
		return false
	return true

static func number(v, low, high) -> bool:
	return (v is int or v is float) and is_finite(v) and v >= low and v <= high

static func infer_var_type(v) -> String:
	if v is bool:
		return "bool"
	if v is int:
		return "int"
	return "float"

static func valid_var_value(v, vtype: String) -> bool:
	match vtype:
		"bool": return v is bool
		"int": return (v is int or (v is float and is_finite(v) and floor(v) == v)) and absf(float(v)) <= 1000000.0
		"float": return (v is int or v is float) and is_finite(v) and absf(float(v)) <= 1000000.0
	return false

static func coerce_var_value(v, vtype: String):
	match vtype:
		"bool": return bool(v)
		"int": return int(round(float(v)))
		"float": return float(v)
	return v

static func is_valid_condition(condition) -> bool:
	if not condition is String:
		return false
	if condition in CONDITIONS:
		return true
	if condition.begins_with("flag:") and valid_id(condition.trim_prefix("flag:")):
		return true
	if condition.begins_with("sensor:") and valid_id(condition.trim_prefix("sensor:")):
		return true
	var prefix: String = str(condition).get_slice(":", 0)
	if prefix in VAR_OPS and str(condition).count(":") == 1 and valid_id(str(condition).get_slice(":", 1)):
		return true
	if prefix in ["held", "pressed", "released"] and str(condition).count(":") == 1 and ACTIONS.has(str(condition).get_slice(":", 1)):
		return true
	return false

static func valid_edit(a: Dictionary) -> bool:
	var op = a.get("op")
	if op == "controls":
		if a.size() != 3 or not a.get("keys") is Dictionary or not a.get("settings") is Dictionary: return false
		var used := {}
		for action in a["keys"]:
			var pair = a["keys"][action]
			if not ACTIONS.has(action) or not pair is Array or pair.size() > 2: return false
			for key in pair:
				if key not in KEYS or used.has(key): return false
				used[key] = true
		if a.settings.is_empty(): return true
		var schema: Dictionary = VIEW if a.settings.has("yaw") else SETTINGS
		if a.settings.size() != schema.size(): return false
		for field in schema:
			if not number(a.settings.get(field), schema[field][2], schema[field][3]): return false
		if schema == VIEW: return a.settings.fixed == 0 or a.settings.fixed == 1
		return a.settings.low < a.settings.split and a.settings.split < a.settings.high
	if op == "bones":
		return a.size() == 2 and a.get("mapping") is Dictionary and a.mapping.size() <= 256 and a.mapping.keys().all(func(k): return k is String and a.mapping[k] is String and a.mapping[k].length() <= 120)
	if op == "clear": return a.size() == 1
	if op == "rig":
		if not ["left", "right", "torso"].all(func(k): return a.get(k) is String and a[k].length() <= 120): return false
		if not number(a.get("height"), 0, 0.5) or not number(a.get("weight"), 0, 1): return false
		for sk in ["look_bone", "front_left", "front_right", "back_left", "back_right", "hand_left", "hand_right", "twist_bone", "twist_axis"]:
			if a.has(sk) and (not a[sk] is String or a[sk].length() > 120): return false
		if a.has("aim_x_var") and a.aim_x_var != "" and not valid_id(a.aim_x_var): return false
		if a.has("aim_y_var") and a.aim_y_var != "" and not valid_id(a.aim_y_var): return false
		if a.has("aim_weight") and not number(a.aim_weight, 0, 1): return false
		if a.has("hand_weight") and not number(a.hand_weight, 0, 1): return false
		if a.has("world_gain") and not number(a.world_gain, 0, 5): return false
		if a.has("slope_align") and not a.slope_align is bool: return false
		if a.has("jiggler_bones") and not (a.jiggler_bones is Array and a.jiggler_bones.size() <= 32): return false
		if a.has("aim_max_yaw") and not number(a.aim_max_yaw, 1, 180): return false
		if a.has("aim_max_pitch") and not number(a.aim_max_pitch, 1, 90): return false
		for k in a.keys():
			if k not in ["op", "left", "right", "torso", "height", "weight", "look_bone", "aim_x_var", "aim_y_var", "aim_weight", "aim_max_yaw", "aim_max_pitch", "front_left", "front_right", "back_left", "back_right", "world_gain", "slope_align", "hand_left", "hand_right", "hand_weight", "jiggler_bones", "twist_bone", "twist_axis"]:
				return false
		return a.has("left") and a.has("right") and a.has("torso") and a.has("height") and a.has("weight")
	if op == "attachment":
		return valid_id(a.get("id")) and a.get("bone", "") is String
	if op == "anim_set":
		return a.get("sets", {}) is Dictionary
	if op == "anim_bundle":
		return a.get("bundles", {}) is Dictionary
	if op == "viewers":
		return a.get("enabled", []) is Array
	if op == "event_payload":
		return a.get("event", "") is String and a.event.strip_edges() != "" and a.get("kind", "int") in ["int", "real", "camera_shake", "particle"]
	if op == "curve":
		return valid_id(a.get("id")) and a.get("points", []) is Array
	if op == "impulse": return a.size() == 2 and number(a.get("value"), -10, 10)
	if op == "sm_config":
		if not a.get("start_mode", "default") in START_MODES: return false
		if a.has("sync_var") and a.sync_var != "" and not valid_id(a.sync_var): return false
		if a.has("return_prev_event") and not a.return_prev_event is String: return false
		if a.has("random_trans_event") and not a.random_trans_event is String: return false
		if a.has("first_person") and not a.first_person is bool: return false
		return true
	if op == "script_config":
		if not valid_script_path(a.get("path", "")): return false
		if a.has("enabled") and not a.enabled is bool: return false
		return a.keys().all(func(k): return k in ["op", "path", "enabled"])
	if op == "state_modifiers":
		return (a.get("id", "__global__") == "__global__" or valid_id(a.get("id"))) and a.get("items", []) is Array
	if op == "reorder_transitions":
		return a.get("order") is Array
	if not valid_id(a.get("id")): return false
	match op:
		"playback":
			if not (a.get("loop") is bool and number(a.get("speed"), -1, 100) and (a.speed == -1 or a.speed >= 0) and number(a.get("launch"), 0, 50)):
				return false
			if a.has("clip_speed") and not number(a.clip_speed, 0.05, 5.0): return false
			if a.has("speed_var") and a.speed_var != "" and not valid_id(a.speed_var): return false
			if a.has("mirror") and not a.mirror is bool: return false
			if a.has("phase_offset") and not number(a.phase_offset, 0.0, 1.0): return false
			return a.keys().all(func(k): return k in ["op", "id", "loop", "speed", "launch", "clip_speed", "speed_var", "mirror", "phase_offset"])
		"physics":
			if a.has("physics_root") and not (a.physics_root is String and str(a.physics_root).length() <= 64 and not "\n" in str(a.physics_root)):
				return false
			if a.has("ragdoll_controls"):
				if not (a.ragdoll_controls is Array) or a.ragdoll_controls.size() > 8:
					return false
				for rc in a.ragdoll_controls:
					if not (rc is Dictionary) or not (rc.get("bones") is Array):
						return false
			return a.size() == 6 + int(a.has("ccd")) + int(a.has("friction")) + int(a.has("drive")) + int(a.has("damping")) + int(a.has("keep_attachments")) + int(a.has("physics_root")) + int(a.has("ragdoll_controls")) and a.get("ccd", false) is bool and a.get("keep_attachments", false) is bool and a.get("mode") in PHYSICS_MODES and number(a.get("gravity"), 0.1, 100) and number(a.get("speed"), 0, 100) and number(a.get("launch"), 0, 50) and number(a.get("friction", 1.0), 0, 1) and number(a.get("drive", 0.0), 0, 3) and number(a.get("damping", 0.1), 0, 60)
		"variable":
			if not a.get("name") is String or a.name.strip_edges().is_empty() or a.name.length() > 60: return false
			var vtype: String = str(a.get("type", infer_var_type(a.get("value", false))))
			if vtype not in VAR_TYPES or not valid_var_value(a.get("value"), vtype): return false
			return a.size() >= 4 and a.size() <= 7
		"set_flag":
			return a.size() == 3 and (a.get("value") is bool or a.get("value") is int or (a.get("value") is float and is_finite(a.value)))
		"set_var":
			return a.size() == 3 and (a.get("value") is bool or a.get("value") is int or (a.get("value") is float and is_finite(a.value)))
		"erase_flag": return a.size() == 2
		"duplicate":
			return a.size() == 3 and valid_id(a.get("from")) and a.id != a.from
		"blend":
			var bmode = a.get("mode")
			if bmode not in BLEND_MODES or not a.get("clips") is Array: return false
			if bmode in ["off", "speed"]:
				if a.size() != 4 or a.clips.size() != {"off": 0, "speed": 2}[bmode]: return false
			elif bmode == "direction":
				if a.has("center_clip") and not valid_id(a.center_clip): return false
				if a.size() != 4 + int(a.has("center_clip")) or a.clips.size() != 4: return false
			elif bmode == "var_1d":
				if not valid_id(a.get("param_x")) or not number(a.get("min_x", 0.0), -100000, 100000) or not number(a.get("max_x", 1.0), -100000, 100000): return false
				if float(a.get("max_x", 1.0)) <= float(a.get("min_x", 0.0)) or a.clips.size() < 2 or a.clips.size() > 8: return false
			elif bmode == "var_2d":
				if not valid_id(a.get("param_x")) or not valid_id(a.get("param_y")): return false
				if not number(a.get("min_x", -1.0), -100000, 100000) or not number(a.get("max_x", 1.0), -100000, 100000): return false
				if not number(a.get("min_y", -1.0), -100000, 100000) or not number(a.get("max_y", 1.0), -100000, 100000): return false
				if float(a.get("max_x", 1.0)) <= float(a.get("min_x", -1.0)) or float(a.get("max_y", 1.0)) <= float(a.get("min_y", -1.0)) or a.clips.size() != 4: return false
			return a.clips.all(func(v): return valid_id(v))
		"selector":
			if not a.get("clips") is Array: return false
			if a.clips.is_empty(): return true
			if not valid_id(a.get("var_id")) or a.clips.size() > 16: return false
			return a.clips.all(func(v): return valid_id(v))
		"layer":
			if a.has("weight_var") and a.weight_var != "" and not valid_id(a.weight_var): return false
			if a.has("exclude_bones") and not (a.exclude_bones is Array): return false
			if a.has("bones") and not (a.bones is Array): return false
			if not a.keys().all(func(k): return k in ["op", "id", "clip", "bone", "weight", "additive", "weight_var", "exclude_bones", "bones"]): return false
			return valid_id(a.get("clip")) and a.get("bone") is String and a.bone.length() <= 120 and number(a.get("weight"), 0, 1) and a.get("additive") is bool
		"layers":
			return a.get("items") is Array and a.items.size() <= 16
		"generator":
			return a.get("kind", "clip") in ["clip", "blend", "selector", "sequence", "pose_matching", "docking", "parametric", "reference_pose", "pin_bones"] and a.get("clips", []) is Array
		"state_group":
			if a.has("behavior_ref") and not (a.behavior_ref is String and str(a.behavior_ref).length() <= 64 and not "\n" in str(a.behavior_ref)):
				return false
			return a.get("group", "") is String and str(a.get("group", "")).length() <= 60 and not "\n" in str(a.get("group", ""))
		"state_tags":
			if not (a.get("tags") is Array) or a.tags.size() > 16: return false
			for tg in a.tags:
				if not (tg is String) or tg.length() > 40 or not tg.is_valid_ascii_identifier(): return false
			return true
		"state_actions":
			for field in ["on_enter_set", "on_exit_set"]:
				if a.has(field):
					if not a[field] is Dictionary or a[field].size() > 32: return false
					for vk in a[field]:
						if not valid_id(vk): return false
						var vv = a[field][vk]
						if not (vv is bool or vv is int or (vv is float and is_finite(vv))): return false
			return true
		"state", "move":
			if not number(a.get("x"), -20000, 20000) or not number(a.get("y"), -20000, 20000): return false
			if op == "move": return a.size() == 4
			return a.size() == 5 and a.get("name") is String and not a.name.strip_edges().is_empty() and a.name.length() <= 60 and not "\n" in a.name
		"state_notify":
			return a.get("enter_event", "") is String and a.get("exit_event", "") is String
		"triggers":
			if not a.get("items") is Array or a.items.size() > 64: return false
			for t in a.items:
				if not t is Dictionary or not number(t.get("time"), 0.0, 600.0): return false
				if not t.get("event") is String or t.event.strip_edges().is_empty(): return false
				if not t.get("relative_to_end", false) is bool or not t.get("acyclic", false) is bool: return false
			return true
		"state_script":
			if not a.keys().all(func(k): return k == "op" or k == "id" or k in SCRIPT_HOOKS): return false
			for hk in SCRIPT_HOOKS:
				if a.has(hk) and not valid_method_name(a[hk]): return false
			return true
		"remove", "unlink", "start": return a.size() == 2
		"link":
			var condition = a.get("when")
			if a.has("key") and (condition != "event" or a.key not in KEYS): return false
			if not is_valid_condition(condition): return false
			if not (a.get("from") == "*" or valid_id(a.get("from"))) or not valid_id(a.get("to")): return false
			var allow_self: bool = bool(a.get("allow_self", false))
			if a.from == a.to and not allow_self: return false
			if not number(a.get("priority"), -999, 999) or a.priority != floor(a.priority): return false
			if not number(a.get("blend"), 0, 5) or not number(a.get("value"), -100000, 100000): return false
			if a.has("self_mode") and a.self_mode not in SELF_MODES: return false
			if a.has("trigger_enter") and not number(a.trigger_enter, 0.0, 600.0): return false
			if a.has("trigger_exit") and not number(a.trigger_exit, 0.0, 600.0): return false
			if a.has("trigger_normalized") and not a.trigger_normalized is bool: return false
			if a.has("event_name") and not a.event_name is String: return false
			if a.has("transition_clip") and not a.transition_clip is String: return false
			if a.has("from_groups"):
				if a.from != "*" or not (a.from_groups is Array) or a.from_groups.size() > 32: return false
				for fg in a.from_groups:
					if not (fg is String) or fg.strip_edges().is_empty() or fg.length() > 60 or "\n" in fg: return false
			if a.has("exclude_from"):
				if a.from != "*" or not (a.exclude_from is Array) or a.exclude_from.size() > 64: return false
				for ex in a.exclude_from:
					if not valid_id(ex): return false
			if a.has("guard"):
				if not (a.guard is String) or a.guard.length() > 300 or "\n" in a.guard: return false
				if a.guard.strip_edges() != "" and validate_guard_expr(a.guard) != "": return false
			return true
	return false

static func edit(doc: Dictionary, a: Dictionary) -> String:
	if not valid_edit(a): return "그래프 명령을 확인하세요."
	var id: String = a.get("id", "")
	var nodes: Dictionary = doc.nodes
	var edges: Dictionary = doc.edges
	match a.op:
		"controls":
			doc.controls = a["keys"].duplicate(true)
			doc.settings = a.settings.duplicate()
		"bones": doc.bones = a.mapping.duplicate()
		"sm_config":
			doc.start_mode = a.get("start_mode", "default")
			if a.has("sync_var"): doc.sync_var = a.sync_var
			if a.has("return_prev_event"): doc.return_prev_event = a.return_prev_event
			if a.has("random_trans_event"): doc.random_trans_event = a.random_trans_event
			if a.has("first_person"): doc.first_person = bool(a.first_person)
		"script_config":
			var spath: String = str(a.get("path", "")).strip_edges()
			if spath == "":
				doc.erase("script")
			else:
				doc.script = {"path": spath, "enabled": bool(a.get("enabled", true))}
		"playback":
			if not nodes.has(id): return "재생 설정을 적용할 상태를 선택하세요."
			var pb := {"loop": a.loop, "speed": a.speed, "launch": a.launch}
			if a.has("clip_speed"): pb.clip_speed = float(a.clip_speed)
			if a.has("speed_var") and str(a.speed_var) != "": pb.speed_var = str(a.speed_var)
			if a.get("mirror", false): pb.mirror = true
			if a.has("phase_offset") and float(a.phase_offset) > 0.0: pb.phase_offset = float(a.phase_offset)
			nodes[id].playback = pb
		"physics":
			if not nodes.has(id): return "물리 설정을 적용할 상태를 선택하세요."
			nodes[id].physics = {"mode": a.mode, "speed": float(a.speed), "launch": float(a.launch), "gravity": float(a.gravity)}
			if a.mode == "ragdoll":
				for field in ["friction", "drive", "damping", "ccd", "keep_attachments", "physics_root", "ragdoll_controls"]:
					if a.has(field):
						var fv = a[field]
						nodes[id].physics[field] = fv.duplicate(true) if (fv is Dictionary or fv is Array) else fv
		"variable":
			if not doc.has("variables"): doc.variables = {}
			if not doc.variables.has(id) and doc.variables.size() >= 128: return "변수는 128개까지 사용할 수 있습니다."
			var vtype: String = str(a.get("type", infer_var_type(a.value)))
			var vrec := {"name": a.name.strip_edges(), "value": coerce_var_value(a.value, vtype)}
			if vtype != "bool":
				vrec.type = vtype
			if a.has("min"): vrec.min = float(a.min)
			if a.has("max"): vrec.max = float(a.max)
			doc.variables[id] = vrec
		"erase_flag":
			if edges.values().any(func(e): return e.when.ends_with(":" + id) and (e.when.begins_with("flag:") or e.when.get_slice(":", 0) in VAR_OPS)):
				return "전이에서 참조 중인 변수입니다."
			if not doc.get("variables", {}).erase(id): return "변수가 없습니다."
		"set_flag", "set_var": return "플레이 중에만 값을 변경할 수 있습니다."
		"duplicate":
			if not nodes.has(a.from) or nodes.has(id) or nodes.size() >= 256: return "복제 대상이나 ID를 확인하세요."
			var copied: Dictionary = nodes[a.from].duplicate(true)
			copied.name = copied.name.left(55) + " 복제"
			copied.x = clampf(copied.x + 45, -20000, 20000)
			copied.y = clampf(copied.y + 100, -20000, 20000)
			nodes[id] = copied
		"rig": doc.rig = a.duplicate()
		"impulse": return "충격은 플레이 중에만 전달합니다."
		"blend":
			if not nodes.has(id) or not a.clips.all(func(k): return nodes.has(k)): return "블렌드 상태를 확인하세요."
			if a.mode == "off": nodes[id].erase("blend")
			else:
				var brec := {"mode": a.mode, "clips": a.clips.duplicate()}
				if a.mode == "direction" and a.has("center_clip") and str(a.center_clip) != "":
					brec.center_clip = str(a.center_clip)
				if a.mode == "var_1d":
					brec.param_x = a.param_x
					brec.min_x = float(a.get("min_x", 0.0))
					brec.max_x = float(a.get("max_x", 1.0))
				elif a.mode == "var_2d":
					brec.param_x = a.param_x
					brec.param_y = a.param_y
					brec.min_x = float(a.get("min_x", -1.0))
					brec.max_x = float(a.get("max_x", 1.0))
					brec.min_y = float(a.get("min_y", -1.0))
					brec.max_y = float(a.get("max_y", 1.0))
				nodes[id].blend = brec
		"selector":
			if not nodes.has(id) or not a.clips.all(func(k): return nodes.has(k)): return "셀렉터 상태를 확인하세요."
			if a.clips.is_empty(): nodes[id].erase("selector")
			else: nodes[id].selector = {"var_id": str(a.var_id), "clips": a.clips.duplicate()}
		"layer":
			if not nodes.has(id) or not nodes.has(a.clip): return "레이어 상태를 확인하세요."
			var wvar: String = str(a.get("weight_var", "")).strip_edges()
			if a.weight == 0 and wvar == "": nodes[id].erase("layer")
			else:
				var lrec := {"clip": a.clip, "bone": a.bone, "weight": float(a.weight), "additive": a.additive}
				if wvar != "": lrec.weight_var = wvar
				if a.get("exclude_bones") is Array and not (a.get("exclude_bones") as Array).is_empty():
					lrec.exclude_bones = (a.get("exclude_bones") as Array).duplicate()
				if a.get("bones") is Array and not (a.get("bones") as Array).is_empty():
					lrec.bones = (a.get("bones") as Array).duplicate()
				nodes[id].layer = lrec
		"layers":
			if not nodes.has(id): return "레이어 상태를 확인하세요."
			var items: Array = a.get("items", [])
			if items.is_empty():
				nodes[id].erase("layers")
			else:
				var cleaned := []
				for it in items:
					if it is Dictionary and nodes.has(str(it.get("clip", ""))):
						var rec := {
							"clip": str(it.clip),
							"bone": str(it.get("bone", "")),
							"weight": float(it.get("weight", 1.0)),
							"weight_var": str(it.get("weight_var", "")),
							"additive": bool(it.get("additive", false)),
							"partition": str(it.get("partition", "")),
						}
						if it.get("exclude_bones") is Array and not (it.get("exclude_bones") as Array).is_empty():
							rec.exclude_bones = (it.get("exclude_bones") as Array).duplicate()
						if it.get("bones") is Array and not (it.get("bones") as Array).is_empty():
							rec.bones = (it.get("bones") as Array).duplicate()
						cleaned.append(rec)
				if cleaned.is_empty(): nodes[id].erase("layers")
				else: nodes[id].layers = cleaned
		"generator":
			if not nodes.has(id): return "지정한 상태가 없습니다."
			if str(a.get("kind", "clip")) == "clip":
				nodes[id].erase("generator")
			else:
				nodes[id].generator = {
					"kind": str(a.kind),
					"clips": a.get("clips", []).duplicate(),
					"params": a.get("params", {}).duplicate(true) if a.get("params") is Dictionary else {},
				}
		"state_modifiers":
			var target_id: String = str(a.get("id", "__global__"))
			var mod_items: Array = a.get("items", [])
			if target_id == "__global__":
				if mod_items.is_empty(): doc.erase("modifiers")
				else: doc.modifiers = mod_items.duplicate(true)
			else:
				if not nodes.has(target_id): return "지정한 상태가 없습니다."
				if mod_items.is_empty(): nodes[target_id].erase("modifiers")
				else: nodes[target_id].modifiers = mod_items.duplicate(true)
		"attachment":
			if not doc.has("attachments"): doc.attachments = {}
			if bool(a.get("remove", false)):
				doc.attachments.erase(id)
				if doc.attachments.is_empty(): doc.erase("attachments")
			else:
				var arec := {
					"bone": str(a.get("bone", "")),
					"asset": str(a.get("asset", "")),
					"shape": str(a.get("shape", "sword")),
					"offset": a.get("offset", [0.0, 0.0, 0.0]),
					"rotation": a.get("rotation", [0.0, 0.0, 0.0]),
					"scale": float(a.get("scale", 1.0)),
					"ragdoll_detach": bool(a.get("ragdoll_detach", false)),
					"enabled_var": str(a.get("enabled_var", "")),
					"anim_clip": str(a.get("anim_clip", "")),
				}
				if str(a.get("inactive_bone", "")) != "":
					arec.inactive_bone = str(a.get("inactive_bone", ""))
					arec.inactive_offset = a.get("inactive_offset", arec.offset)
					arec.inactive_rotation = a.get("inactive_rotation", arec.rotation)
					arec.inactive_scale = float(a.get("inactive_scale", arec.scale))
				doc.attachments[id] = arec
		"anim_set":
			doc.animation_sets = a.get("sets", {}).duplicate(true)
			if a.has("active_set"): doc.active_anim_set = str(a.active_set)
		"anim_bundle":
			doc.animation_bundles = a.get("bundles", {}).duplicate(true)
			if a.has("active_bundle"): doc.active_anim_bundle = str(a.active_bundle)
		"viewers":
			doc.viewers = {"enabled": a.get("enabled", []).duplicate()}
		"event_payload":
			if not doc.has("event_payloads"): doc.event_payloads = {}
			doc.event_payloads[str(a.event)] = {
				"kind": str(a.get("kind", "int")),
				"value": float(a.get("value", 1.0)),
				"intensity": float(a.get("intensity", 0.35)),
				"duration": float(a.get("duration", 0.35)),
			}
		"curve":
			if not doc.has("curves"): doc.curves = {}
			doc.curves[id] = {
				"input_var": str(a.get("input_var", "")),
				"output_var": str(a.get("output_var", "")),
				"points": a.get("points", []).duplicate(true),
			}
		"state_group":
			if not nodes.has(id): return "지정한 상태가 없습니다."
			var grp: String = str(a.get("group", "")).strip_edges()
			if grp == "": nodes[id].erase("group")
			else: nodes[id].group = grp
			if a.has("behavior_ref"):
				var bref: String = str(a.get("behavior_ref", "")).strip_edges()
				if bref == "": nodes[id].erase("behavior_ref")
				else: nodes[id].behavior_ref = bref
		"state_tags":
			if not nodes.has(id): return "지정한 상태가 없습니다."
			var cleaned_tags := []
			for tg_v in a.get("tags", []):
				var tg := str(tg_v).strip_edges()
				if tg != "" and tg not in cleaned_tags:
					cleaned_tags.append(tg)
			if cleaned_tags.is_empty(): nodes[id].erase("tags")
			else: nodes[id].tags = cleaned_tags
		"state_actions":
			if not nodes.has(id): return "지정한 상태가 없습니다."
			var ent: Dictionary = a.get("on_enter_set", {})
			var ext: Dictionary = a.get("on_exit_set", {})
			if ent.is_empty(): nodes[id].erase("on_enter_set")
			else: nodes[id].on_enter_set = ent.duplicate(true)
			if ext.is_empty(): nodes[id].erase("on_exit_set")
			else: nodes[id].on_exit_set = ext.duplicate(true)
		"state_notify":
			if not nodes.has(id): return "지정한 상태가 없습니다."
			var en: String = str(a.get("enter_event", "")).strip_edges()
			var ex: String = str(a.get("exit_event", "")).strip_edges()
			if en == "": nodes[id].erase("enter_event")
			else: nodes[id].enter_event = en
			if ex == "": nodes[id].erase("exit_event")
			else: nodes[id].exit_event = ex
		"triggers":
			if not nodes.has(id): return "지정한 상태가 없습니다."
			if a.items.is_empty(): nodes[id].erase("triggers")
			else: nodes[id].triggers = a.items.duplicate(true)
		"state_script":
			if not nodes.has(id): return "지정한 상태가 없습니다."
			var srec := {}
			for hk in SCRIPT_HOOKS:
				var mname: String = str(a.get(hk, "")).strip_edges()
				if mname != "":
					srec[hk] = mname
			if srec.is_empty(): nodes[id].erase("script")
			else: nodes[id].script = srec
		"clear":
			nodes.clear()
			edges.clear()
			doc.erase("rig")
			doc.erase("script")
			for field in ["controls", "settings", "bones", "start_mode", "sync_var", "return_prev_event", "random_trans_event", "attachments", "animation_sets", "active_anim_set", "animation_bundles", "active_anim_bundle", "modifiers", "event_payloads", "curves", "viewers"]:
				doc.erase(field)
			doc.variables = {}
			doc.start = ""
		"state":
			if not nodes.has(id) and nodes.size() >= 256: return "상태는 최대 256개입니다."
			if not nodes.has(id): nodes[id] = {}
			nodes[id].merge({"name": a.name.strip_edges(), "x": float(a.x), "y": float(a.y)}, true)
			if not doc.start: doc.start = id
		"link":
			var pref: String = a.when.get_slice(":", 0)
			if (pref == "flag" or pref in VAR_OPS) and not doc.get("variables", {}).has(a.when.get_slice(":", 1)):
				return "연결할 변수가 없습니다."
			if not nodes.has(a.to) or (a.from != "*" and not nodes.has(a.from)): return "연결 대상이 없습니다."
			if not edges.has(id) and edges.size() >= 1024: return "전이는 최대 1,024개입니다."
			var rec := {"from": a.from, "to": a.to, "when": a.when, "priority": int(a.priority), "blend": float(a.blend), "value": float(a.value)}
			if a.has("key"): rec.key = a.key
			for opt in ["disabled", "delay_state_change", "uninterruptible", "abut_end", "allow_self"]:
				if a.get(opt, false): rec[opt] = true
			if a.has("self_mode") and a.self_mode != "continue": rec.self_mode = a.self_mode
			if a.get("trigger_enter", 0.0) > 0.0: rec.trigger_enter = float(a.trigger_enter)
			if a.get("trigger_exit", 0.0) > 0.0: rec.trigger_exit = float(a.trigger_exit)
			if bool(a.get("trigger_normalized", false)): rec.trigger_normalized = true
			if str(a.get("event_name", "")).strip_edges() != "": rec.event_name = str(a.event_name).strip_edges()
			if str(a.get("transition_clip", "")).strip_edges() != "": rec.transition_clip = str(a.transition_clip).strip_edges()
			if a.from == "*" and a.has("from_groups"):
				var fgs := []
				for fg_v in a.from_groups:
					var fg := str(fg_v).strip_edges()
					if fg != "" and fg not in fgs:
						fgs.append(fg)
				if not fgs.is_empty():
					rec.from_groups = fgs
			if a.from == "*" and a.has("exclude_from"):
				var exs := []
				for ex_v in a.exclude_from:
					var ex := str(ex_v)
					if not nodes.has(ex):
						return "제외할 상태가 없습니다."
					if ex not in exs:
						exs.append(ex)
				if not exs.is_empty():
					rec.exclude_from = exs
			var g_str := str(a.get("guard", "")).strip_edges()
			if g_str != "":
				rec.guard = g_str
			edges[id] = rec
			if doc.has("transitionOrder") and doc.transitionOrder is Array:
				if id not in doc.transitionOrder:
					doc.transitionOrder.append(id)
		"unlink":
			if not edges.erase(id): return "삭제할 전이가 없습니다."
			if doc.has("transitionOrder") and doc.transitionOrder is Array:
				doc.transitionOrder.erase(id)
		"reorder_transitions":
			var new_order: Array = a.get("order", [])
			if new_order.size() != edges.size():
				return "transitionOrder must list every transition id"
			var seen_ro := {}
			for eid_v in new_order:
				var eid := str(eid_v)
				if seen_ro.has(eid) or not edges.has(eid):
					return "invalid transition id in transitionOrder: " + eid
				seen_ro[eid] = true
			doc.transitionOrder = new_order.duplicate()
		_:
			if not nodes.has(id): return "지정한 상태가 없습니다."
			match a.op:
				"move":
					nodes[id].x = float(a.x)
					nodes[id].y = float(a.y)
				"start": doc.start = id
				"remove":
					for key in nodes:
						if key == id: continue
						if id in nodes[key].get("blend", {}).get("clips", []) or id in nodes[key].get("selector", {}).get("clips", []) or nodes[key].get("layer", {}).get("clip") == id:
							return "참조 중인 블렌드, 셀렉터 또는 레이어를 먼저 해제하세요."
					nodes.erase(id)
					for key in edges.keys():
						if edges[key].from == id or edges[key].to == id:
							edges.erase(key)
						elif edges[key].get("exclude_from") is Array and id in edges[key].exclude_from:
							var ex_arr: Array = edges[key].exclude_from
							ex_arr.erase(id)
							if ex_arr.is_empty():
								edges[key].erase("exclude_from")
					if doc.start == id: doc.start = "" if nodes.is_empty() else nodes.keys()[0]
	doc.revision += 1
	return ""

static func unreachable(doc: Dictionary) -> Array:
	var seen := {}
	var queue := []
	if doc.get("start", "") != "" and doc.nodes.has(doc.start):
		seen[doc.start] = true
		queue.append(doc.start)
	var mark_ref := func(sid: String):
		if sid != "" and doc.nodes.has(sid) and not seen.has(sid):
			seen[sid] = true
			queue.append(sid)
	while queue.size():
		var id = queue.pop_back()
		if doc.nodes.has(id):
			var n: Dictionary = doc.nodes[id]
			for c in n.get("blend", {}).get("clips", []):
				mark_ref.call(str(c))
			if n.get("blend") is Dictionary and str(n.blend.get("center_clip", "")) != "":
				mark_ref.call(str(n.blend.get("center_clip", "")))
			for c in n.get("selector", {}).get("clips", []):
				mark_ref.call(str(c))
			if n.has("layer"):
				mark_ref.call(str(n.layer.get("clip", "")))
			for ly in n.get("layers", []):
				if ly is Dictionary:
					mark_ref.call(str(ly.get("clip", "")))
			if n.has("generator"):
				for gc in n.generator.get("clips", []):
					mark_ref.call(str(gc))
		for e in doc.edges.values():
			if e.get("disabled", false): continue
			if edge_can_ever_match_source(doc, e, str(id)) and not seen.has(e.to):
				seen[e.to] = true
				queue.append(e.to)
	return doc.nodes.keys().filter(func(id): return not seen.has(id))

static func _eval_var_op(op: String, actual, expected: float) -> bool:
	if actual == null:
		return false
	var v: float = float(actual) if not actual is bool else (1.0 if actual else 0.0)
	match op:
		"var_eq": return absf(v - expected) < 0.0001
		"var_neq": return absf(v - expected) >= 0.0001
		"var_gt": return v > expected
		"var_gte": return v >= expected
		"var_lt": return v < expected
		"var_lte": return v <= expected
	return false

static func evaluate(doc: Dictionary, current: String, facts: Dictionary, trace: Variant = null) -> Dictionary:
	var best := {}
	var best_is_wildcard := true
	var state_time: float = float(facts.get("__state_time", 0.0))
	var active_event: String = str(facts.get("event", ""))
	var is_random_ev: bool = active_event != "" and (active_event == "__RANDOM_TRANS__" or active_event == str(doc.get("random_trans_event", "")))
	var random_candidates: Array = []

	var iter_ids: Array = []
	var t_order = doc.get("transitionOrder", [])
	if t_order is Array or t_order is PackedStringArray:
		var seen_order := {}
		for tid_v in t_order:
			var tid := str(tid_v)
			if doc.edges.has(tid) and not seen_order.has(tid):
				seen_order[tid] = true
				iter_ids.append(tid)
		for k in doc.edges:
			var ks := str(k)
			if not seen_order.has(ks):
				iter_ids.append(ks)
	else:
		iter_ids = doc.edges.keys()

	for id in iter_ids:
		var e: Dictionary = doc.edges[id]
		if e.get("disabled", false):
			continue
		if not edge_matches_source(doc, e, current):
			continue
		# Wildcard self-transition disabled by default unless allow_self is true (HAS p.46)
		if e.to == current and not e.get("allow_self", false):
			continue

		# HAS Trigger Interval check (m_triggerInterval, Manual p.39) — seconds or normalized u in [0, 1]
		var t_enter: float = float(e.get("trigger_enter", 0.0))
		var t_exit: float = float(e.get("trigger_exit", 0.0))
		var check_t: float = float(facts.get("__norm_time", 0.0)) if bool(e.get("trigger_normalized", false)) else state_time
		var in_interval := true
		if t_enter > 0.0 and check_t < t_enter:
			in_interval = false
		if t_exit > 0.0 and check_t > t_exit:
			in_interval = false

		var pref: String = e.when.get_slice(":", 0)
		var actual = facts.get(e.when)
		var passed := false
		if e.when == "speed_above":
			passed = actual != null and float(actual) > float(e.value)
		elif e.when == "event":
			var ev_match: bool = active_event == id or (e.has("event_name") and active_event == str(e.event_name)) or (e.has("key") and facts.has("key:" + e.key))
			passed = ev_match or is_random_ev
			if passed: actual = active_event if active_event != "" else id
		elif pref in VAR_OPS:
			var vid: String = e.when.get_slice(":", 1)
			actual = facts.get("var:" + vid, facts.get("flag:" + vid))
			passed = _eval_var_op(pref, actual, float(e.value))
		else:
			passed = actual is bool and actual

		# HAS Event + Condition Conjunction (Manual p.44)
		if e.when != "event" and e.has("event_name") and str(e.event_name) != "" and not is_random_ev:
			if active_event != str(e.event_name) and active_event != id:
				passed = false

		if not in_interval:
			passed = false

		var guard_expr := str(e.get("guard", "")).strip_edges()
		var guard_ok := true
		if guard_expr != "":
			guard_ok = eval_guard(doc, current, facts, guard_expr)
			if not guard_ok:
				passed = false

		if trace != null:
			var exp_val: Variant = e.value if (e.when == "speed_above" or pref in VAR_OPS) else (id if e.when == "event" else true)
			var trec := {"id": id, "condition": e.when, "actual": actual, "expected": exp_val, "passed": passed, "priority": e.priority, "target": e.to}
			if guard_expr != "":
				trec["guard"] = guard_expr
				trec["guard_ok"] = guard_ok
			trace.append(trec)

		if passed:
			var candidate := {
				"id": id, "to": e.to, "priority": int(e.priority), "blend": float(e.blend),
				"delay_state_change": bool(e.get("delay_state_change", false)),
				"uninterruptible": bool(e.get("uninterruptible", false)),
				"abut_end": bool(e.get("abut_end", false)),
				"self_mode": str(e.get("self_mode", "continue")),
				"allow_self": bool(e.get("allow_self", false)),
				"transition_clip": str(e.get("transition_clip", "")),
			}
			if is_random_ev:
				random_candidates.append(candidate)
			var is_wild: bool = (e.from == "*")
			# HAS Priority rule (p.38-39): higher priority wins; on tie, explicit state-to-state beats wildcard (*)
			if best.is_empty() or candidate.priority > best.priority or (candidate.priority == best.priority and best_is_wildcard and not is_wild):
				best = candidate
				best_is_wildcard = is_wild

	if is_random_ev and not random_candidates.is_empty():
		return random_candidates[randi() % random_candidates.size()]
	return best
