@tool
class_name MotionV6Codec
extends RefCounted

# MotionFlow v6 Canonical Codec, Duplicate-Key Pre-Validator, RFC 6902 Patcher,
# Script Contract Checker, and Lossless v3/v5 <-> v6 Bidirectional Converter.
# Pure Runtime RefCounted (ZERO Editor dependencies).

const FORMAT_ID := "MotionGraph"
const SCHEMA_VERSION := 1
const MAX_JSON_DEPTH := 32

const RAGDOLL_BODY_DEFAULTS := {
	"simulated": true,
	"ccd": true,
	"gravity": true,
	"linear_damping": 0.1,
	"angular_damping": 2.0,
	"friction": 0.7,
	"restitution": 0.05,
}

# --- 1. Pre-Parse Tokenizer: UTF-8 BOM, Duplicate Key, Depth > 32, Control Char Rejection ---

static func _parse_json_string_token(s: String, start_idx: int) -> Dictionary:
	var n := s.length()
	if start_idx >= n or s[start_idx] != "\"":
		return {"err": "expected quote at %d" % start_idx}
	var i := start_idx + 1
	var out := ""
	while i < n:
		var ch := s[i]
		var cp := s.unicode_at(i)
		if cp < 0x20:
			return {"err": "unescaped control character in string at %d" % i}
		if ch == "\"":
			return {"ok": true, "value": out, "next": i + 1}
		if ch == "\\":
			i += 1
			if i >= n:
				return {"err": "unterminated escape at %d" % i}
			var esc := s[i]
			match esc:
				"\"": out += "\""
				"\\": out += "\\"
				"/": out += "/"
				"b": out += "\b"
				"f": out += "\f"
				"n": out += "\n"
				"r": out += "\r"
				"t": out += "\t"
				"u":
					if i + 4 >= n:
						return {"err": "truncated unicode escape at %d" % i}
					var hex := s.substr(i + 1, 4)
					if not hex.is_valid_hex_number(false):
						return {"err": "invalid unicode escape \\u%s" % hex}
					out += char(hex.hex_to_int())
					i += 4
				_:
					return {"err": "invalid escape \\%s" % esc}
		else:
			out += ch
		i += 1
	return {"err": "unterminated string at %d" % start_idx}

static func validate_raw_json(text: String, strict_lf: bool = false) -> Dictionary:
	if text.begins_with("\ufeff"):
		return {"ok": false, "error": "UTF-8 BOM is forbidden"}
	if strict_lf:
		if "\r" in text:
			return {"ok": false, "error": "CRLF is forbidden in strict interchange mode"}
		if not text.ends_with("\n"):
			return {"ok": false, "error": "trailing LF required in strict interchange mode"}
		if text.ends_with("\n\n"):
			return {"ok": false, "error": "multiple trailing LF forbidden in strict interchange mode"}
	var n := text.length()
	var i := 0
	var stack: Array = [] # [{"kind": "{"|"[" , "keys": {}, "expect_key": bool, "expect_colon": bool}]
	var max_depth := 0
	while i < n:
		var ch := text[i]
		if ch == " " or ch == "\t" or ch == "\n" or ch == "\r":
			i += 1
			continue
		if ch == "{" or ch == "[":
			stack.append({"kind": ch, "keys": {}, "expect_key": ch == "{", "after_colon": false})
			max_depth = maxi(max_depth, stack.size())
			if max_depth > MAX_JSON_DEPTH:
				return {"ok": false, "error": "JSON nesting depth exceeds %d" % MAX_JSON_DEPTH}
			i += 1
			continue
		if ch == "}" or ch == "]":
			if stack.is_empty():
				return {"ok": false, "error": "unexpected closing bracket '%s' at %d" % [ch, i]}
			var top: Dictionary = stack.pop_back()
			if (ch == "}" and top.kind != "{") or (ch == "]" and top.kind != "["):
				return {"ok": false, "error": "mismatched bracket '%s' at %d" % [ch, i]}
			i += 1
			continue
		if ch == ",":
			if not stack.is_empty():
				var top: Dictionary = stack[stack.size() - 1]
				if top.kind == "{":
					top.expect_key = true
					top.after_colon = false
			i += 1
			continue
		if ch == ":":
			if not stack.is_empty():
				var top: Dictionary = stack[stack.size() - 1]
				if top.kind == "{":
					top.expect_key = false
					top.after_colon = true
			i += 1
			continue
		if ch == "\"":
			var sr := _parse_json_string_token(text, i)
			if not sr.get("ok", false):
				return {"ok": false, "error": str(sr.get("err", "string parse error"))}
			if not stack.is_empty():
				var top: Dictionary = stack[stack.size() - 1]
				if top.kind == "{" and bool(top.expect_key):
					var k: String = sr.value
					if top.keys.has(k):
						return {"ok": false, "error": "duplicate JSON object key '%s'" % k}
					top.keys[k] = true
					top.expect_key = false
			i = int(sr.next)
			continue
		i += 1
	var parsed = JSON.parse_string(text)
	if parsed == null:
		return {"ok": false, "error": "JSON syntax error"}
	return {"ok": true, "data": parsed, "depth": max_depth}

static func validate_raw_bytes(bytes: PackedByteArray, strict_lf: bool = false) -> Dictionary:
	if bytes.size() >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF:
		return {"ok": false, "error": "UTF-8 BOM is forbidden"}
	return validate_raw_json(bytes.get_string_from_utf8(), strict_lf)

# --- 2. Canonical Deterministic Serializer ---

static func _norm_float(v: float) -> float:
	var r := snappedf(v, 0.0001)
	if is_zero_approx(r) or r == -0.0:
		return 0.0
	return r

static func _escape_str(s: String) -> String:
	var out := "\""
	for idx in s.length():
		var ch := s[idx]
		var cp := s.unicode_at(idx)
		match ch:
			"\"": out += "\\\""
			"\\": out += "\\\\"
			"\b": out += "\\b"
			"\f": out += "\\f"
			"\n": out += "\\n"
			"\r": out += "\\r"
			"\t": out += "\\t"
			_:
				if cp < 0x20:
					out += "\\u%04x" % cp
				else:
					out += ch
	out += "\""
	return out

static func _serialize_value(val, indent: int) -> String:
	var t := typeof(val)
	if val == null:
		return "null"
	if t == TYPE_BOOL:
		return "true" if val else "false"
	if t == TYPE_INT:
		return str(int(val))
	if t == TYPE_FLOAT:
		var fv := _norm_float(float(val))
		if is_equal_approx(fv, roundf(fv)) and absf(fv) < 1e9:
			var s_int := str(int(roundi(fv)))
			return s_int
		var s := String.num(fv, 4)
		if "." in s:
			s = s.rstrip("0").rstrip(".")
		return "0" if s == "-0" or s == "" else s
	if t == TYPE_STRING or t == TYPE_STRING_NAME:
		return _escape_str(str(val))
	if t == TYPE_ARRAY or val is PackedStringArray or val is PackedInt32Array or val is PackedFloat32Array:
		var arr: Array = Array(val)
		if arr.is_empty():
			return "[]"
		var pad := "  ".repeat(indent)
		var cpad := "  ".repeat(indent + 1)
		var parts: PackedStringArray = []
		for item in arr:
			parts.append(cpad + _serialize_value(item, indent + 1))
		return "[\n" + ",\n".join(parts) + "\n" + pad + "]"
	if t == TYPE_DICTIONARY:
		var d: Dictionary = val
		if d.is_empty():
			return "{}"
		var keys: Array = []
		for k in d.keys():
			keys.append(str(k))
		keys.sort() # Ascending Unicode code point sort
		var pad := "  ".repeat(indent)
		var cpad := "  ".repeat(indent + 1)
		var parts: PackedStringArray = []
		for k in keys:
			var raw_v = d.get(k, d.get(StringName(k)))
			parts.append(cpad + _escape_str(k) + ": " + _serialize_value(raw_v, indent + 1))
		return "{\n" + ",\n".join(parts) + "\n" + pad + "}"
	return _escape_str(str(val))

static func stringify_canonical(val) -> String:
	return _serialize_value(val, 0) + "\n"

static func compute_sha256_bytes(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode()

static func compute_semantic_hash(doc: Dictionary) -> String:
	var clean := doc.duplicate(true)
	clean.erase("editorLayout")
	return compute_sha256_bytes(stringify_canonical(clean).to_utf8_buffer())

# --- 3. Two-Tier Validators (Syntax Blocks Save vs Semantic Blocks Cook/Run) ---

static func validate_st(doc: Variant, clips_available: Dictionary = {}) -> Dictionary:
	var syn: Array[String] = []
	var sem: Array[String] = []
	if not doc is Dictionary:
		syn.append("root must be Object")
		return {"ok": false, "syntax_errors": syn, "semantic_errors": sem}
	if str(doc.get("format", "")) != FORMAT_ID or str(doc.get("kind", "")) != "ST":
		syn.append("format='MotionGraph' and kind='ST' required")
	if int(doc.get("version", 0)) != SCHEMA_VERSION:
		syn.append("version must equal 1")
	if str(doc.get("id", "")).strip_edges() == "":
		syn.append("missing document id")
	if not doc.get("states") is Dictionary or doc.states.is_empty():
		syn.append("states must be non-empty Object")
	if not doc.get("transitions") is Dictionary:
		syn.append("transitions must be Object")
	if not doc.get("transitionOrder") is Array:
		syn.append("transitionOrder must be Array")
	if syn.is_empty():
		var states: Dictionary = doc.states
		var trans: Dictionary = doc.transitions
		var order: Array = doc.transitionOrder
		var init_id: String = str(doc.get("initial", ""))
		if not states.has(init_id):
			sem.append("initial state '%s' not found in states" % init_id)
		var seen_order := {}
		for tid_v in order:
			var tid := str(tid_v)
			if seen_order.has(tid):
				syn.append("duplicate id '%s' in transitionOrder" % tid)
			seen_order[tid] = true
			if not trans.has(tid):
				sem.append("transitionOrder references missing transition '%s'" % tid)
		for tid_k in trans:
			var tid := str(tid_k)
			if not seen_order.has(tid):
				sem.append("transition '%s' missing from transitionOrder" % tid)
			var t: Dictionary = trans[tid_k]
			var from_s := str(t.get("from", ""))
			var to_s := str(t.get("to", ""))
			if from_s != "*" and not states.has(from_s):
				sem.append("transition '%s' missing source state '%s'" % [tid, from_s])
			if not states.has(to_s):
				sem.append("transition '%s' missing target state '%s'" % [tid, to_s])
			if t.has("fromGroups"):
				if from_s != "*":
					sem.append("transition '%s' fromGroups requires from='*'" % tid)
				elif not (t.fromGroups is Array):
					syn.append("transition '%s' fromGroups must be Array" % tid)
				else:
					for fg_v in t.fromGroups:
						if not (fg_v is String) or str(fg_v).strip_edges().is_empty():
							syn.append("transition '%s' fromGroups entries must be non-empty strings" % tid)
							break
			if t.has("excludeFrom"):
				if from_s != "*":
					sem.append("transition '%s' excludeFrom requires from='*'" % tid)
				elif not (t.excludeFrom is Array):
					syn.append("transition '%s' excludeFrom must be Array" % tid)
				else:
					for ex_v in t.excludeFrom:
						var ex_s := str(ex_v)
						if not states.has(ex_s):
							sem.append("transition '%s' excludeFrom missing state '%s'" % [tid, ex_s])
			var prio = t.get("priority", 0)
			if typeof(prio) != TYPE_INT and not is_equal_approx(float(prio), roundf(float(prio))):
				syn.append("transition '%s' priority must be integer" % tid)
		if not clips_available.is_empty():
			for sid in states:
				var st: Dictionary = states[sid]
				var c := str(st.get("clip", ""))
				if c != "" and not clips_available.has(c) and not st.has("blend") and not st.has("selector"):
					sem.append("state '%s' clip '%s' not found in clips manifest" % [sid, c])
		var guard_mod := preload("res://addons/motion_studio/runtime/motion_graph.gd")
		for sid in states:
			var st_d: Dictionary = states[sid]
			if st_d.has("tags"):
				if not (st_d.tags is Array) or st_d.tags.size() > 16:
					syn.append("state '%s' tags must be Array (<=16)" % str(sid))
				else:
					for tg_v in st_d.tags:
						var tg_s := str(tg_v)
						if not (tg_v is String) or tg_s.length() > 40 or not tg_s.is_valid_ascii_identifier():
							syn.append("state '%s' invalid tag '%s'" % [str(sid), tg_s])
		for tid_k in trans:
			var t_g: Dictionary = trans[tid_k]
			if t_g.has("guard"):
				if not (t_g.guard is String) or str(t_g.guard).length() > 300 or "\n" in str(t_g.guard):
					syn.append("transition '%s' guard must be single-line string (<=300)" % str(tid_k))
				else:
					var g_err: String = guard_mod.validate_guard_expr(str(t_g.guard))
					if g_err != "":
						syn.append("transition '%s' invalid guard '%s': %s" % [str(tid_k), str(t_g.guard), g_err])
	return {"ok": syn.is_empty() and sem.is_empty(), "syntax_errors": syn, "semantic_errors": sem}

static func validate_character(doc: Variant, st_ids: Dictionary = {}, ragdoll_ids: Dictionary = {}) -> Dictionary:
	var syn: Array[String] = []
	var sem: Array[String] = []
	if not doc is Dictionary:
		syn.append("root must be Object")
		return {"ok": false, "syntax_errors": syn, "semantic_errors": sem}
	if str(doc.get("format", "")) != FORMAT_ID or str(doc.get("kind", "")) != "Character":
		syn.append("format='MotionGraph' and kind='Character' required")
	if int(doc.get("version", 0)) != SCHEMA_VERSION:
		syn.append("version must equal 1")
	for req in ["id", "skeleton", "st"]:
		if str(doc.get(req, "")).strip_edges() == "":
			syn.append("missing required field '%s'" % req)
	if syn.is_empty():
		var st_ref := str(doc.get("st", ""))
		if not st_ids.is_empty() and not st_ids.has(st_ref):
			sem.append("referenced ST '%s' not found" % st_ref)
		var rag_ref = doc.get("ragdoll", null)
		if rag_ref != null and str(rag_ref) != "" and not ragdoll_ids.is_empty() and not ragdoll_ids.has(str(rag_ref)):
			sem.append("referenced Ragdoll '%s' not found" % str(rag_ref))
	return {"ok": syn.is_empty() and sem.is_empty(), "syntax_errors": syn, "semantic_errors": sem}

static func validate_ragdoll(doc: Variant) -> Dictionary:
	var syn: Array[String] = []
	var sem: Array[String] = []
	if not doc is Dictionary:
		syn.append("root must be Object")
		return {"ok": false, "syntax_errors": syn, "semantic_errors": sem}
	if str(doc.get("format", "")) != FORMAT_ID or str(doc.get("kind", "")) != "Ragdoll":
		syn.append("format='MotionGraph' and kind='Ragdoll' required")
	if int(doc.get("version", 0)) != SCHEMA_VERSION:
		syn.append("version must equal 1")
	for req in ["id", "skeleton", "origin", "anchor", "bodies", "bodyOrder"]:
		if not doc.has(req):
			syn.append("missing required field '%s'" % req)
	if syn.is_empty():
		var bodies: Dictionary = doc.bodies
		var order: Array = doc.bodyOrder
		var seen := {}
		for b in order:
			var bn := str(b)
			if seen.has(bn):
				syn.append("duplicate body '%s' in bodyOrder" % bn)
			seen[bn] = true
			if not bodies.has(bn):
				sem.append("bodyOrder references missing body '%s'" % bn)
		for bk in bodies:
			if not seen.has(str(bk)):
				sem.append("body '%s' missing from bodyOrder" % str(bk))
		if not bodies.has(str(doc.origin)):
			sem.append("origin body '%s' missing" % str(doc.origin))
		if not bodies.has(str(doc.anchor)):
			sem.append("anchor body '%s' missing" % str(doc.anchor))
	return {"ok": syn.is_empty() and sem.is_empty(), "syntax_errors": syn, "semantic_errors": sem}

static func validate_layout(doc: Variant) -> Dictionary:
	var syn: Array[String] = []
	if not doc is Dictionary or str(doc.get("format", "")) != FORMAT_ID or str(doc.get("kind", "")) != "Layout":
		syn.append("format='MotionGraph' and kind='Layout' required")
	elif int(doc.get("version", 0)) != SCHEMA_VERSION or not doc.get("nodes") is Dictionary:
		syn.append("layout requires version=1 and nodes Object")
	return {"ok": syn.is_empty(), "syntax_errors": syn, "semantic_errors": []}

# D6=B: Script Contract Check (allows draft save, blocks Cook/Run if declared callbacks missing)
static func validate_script_contract(st_doc: Dictionary, script_path: String, char_doc: Dictionary = {}) -> Array[String]:
	var errs: Array[String] = []
	var sp := script_path.strip_edges()
	if sp == "":
		sp = str(char_doc.get("script", st_doc.get("script", {}).get("path", "")))
	if sp == "":
		return errs
	if not FileAccess.file_exists(sp):
		errs.append("script file missing: " + sp)
		return errs
	var scr := ResourceLoader.load(sp)
	if scr == null:
		errs.append("failed to load GDScript: " + sp)
		return errs
	var inst = scr.new() if scr.has_method("new") else null
	if inst == null:
		errs.append("failed to instantiate GDScript contract: " + sp)
		return errs
	var states: Dictionary = st_doc.get("states", {})
	for sid in states:
		var s: Dictionary = states[sid]
		var hooks: Dictionary = s.get("scriptHooks", {})
		for hk in hooks:
			var fn_name := str(hooks[hk])
			if fn_name != "" and not inst.has_method(fn_name):
				errs.append("state '%s' hook '%s' calls missing method '%s' on %s" % [sid, hk, fn_name, sp])
	var req_hooks: Array = st_doc.get("script", {}).get("hooks", [])
	for hn in req_hooks:
		if not inst.has_method(str(hn)):
			errs.append("required script hook '%s' missing on %s" % [str(hn), sp])
	return errs

# --- 4. RFC 6902 JSON Patch with Mandatory `test` & Whole-Array Order Protection ---

static func _ptr_parts(path: String) -> Array:
	if path == "" or not path.begins_with("/"):
		return []
	var raw := path.substr(1).split("/")
	var out := []
	for p in raw:
		out.append(p.replace("~1", "/").replace("~0", "~"))
	return out

static func _resolve_parent(root, parts: Array) -> Dictionary:
	var cur = root
	for i in parts.size() - 1:
		var key = parts[i]
		if cur is Dictionary and cur.has(key):
			cur = cur[key]
		elif cur is Array and str(key).is_valid_int():
			var idx := int(key)
			if idx < 0 or idx >= cur.size():
				return {"ok": false}
			cur = cur[idx]
		else:
			return {"ok": false}
	return {"ok": true, "parent": cur, "leaf": parts[parts.size() - 1]}

static func apply_json_patch(doc: Dictionary, ops: Array, expected_sha: String = "") -> Dictionary:
	if expected_sha != "" and compute_semantic_hash(doc) != expected_sha:
		return {"ok": false, "error": "SHA-256 mismatch (document changed on disk)"}
	var tested_paths := {}
	var work := doc.duplicate(true)
	for op_raw in ops:
		if not op_raw is Dictionary:
			return {"ok": false, "error": "patch op must be Object"}
		var op: String = str(op_raw.get("op", ""))
		var path: String = str(op_raw.get("path", ""))
		var parts := _ptr_parts(path)
		if parts.is_empty():
			return {"ok": false, "error": "invalid JSON pointer: " + path}
		# Protect order arrays from bare element-index patches (must replace full array after test)
		for idx in parts.size() - 1:
			if parts[idx] in ["transitionOrder", "bodyOrder", "children"]:
				return {"ok": false, "error": "order array '%s' requires whole-array test+replace, index patch forbidden" % parts[idx]}
		var res := _resolve_parent(work, parts)
		if not res.ok or not (res.parent is Dictionary):
			return {"ok": false, "error": "unresolvable path: " + path}
		var par: Dictionary = res.parent
		var leaf: String = str(res.leaf)
		match op:
			"test":
				if not par.has(leaf) or var_to_str(par[leaf]) != var_to_str(op_raw.get("value")):
					return {"ok": false, "error": "patch test precondition failed at " + path}
				tested_paths[path] = true
			"replace":
				if not tested_paths.has(path):
					return {"ok": false, "error": "replace requires preceding 'test' on " + path}
				if not par.has(leaf):
					return {"ok": false, "error": "replace target missing at " + path}
				par[leaf] = op_raw.get("value")
			"add":
				par[leaf] = op_raw.get("value")
			"remove":
				if not tested_paths.has(path):
					return {"ok": false, "error": "remove requires preceding 'test' on " + path}
				if not par.erase(leaf):
					return {"ok": false, "error": "remove target missing at " + path}
			_:
				return {"ok": false, "error": "unsupported patch op: " + op}
	return {"ok": true, "doc": work, "sha256": compute_semantic_hash(work)}

# --- 5. Lossless Bidirectional Converters (Legacy Runtime Graph <-> v6 ST + Layout, Physics v1 <-> v6 Ragdoll) ---

static func graph_to_v6_st_and_layout(graph: Dictionary, doc_id: String, doc_name: String) -> Dictionary:
	var states := {}
	var layout_nodes := {}
	var nodes: Dictionary = graph.get("nodes", {})
	var sorted_sids := nodes.keys()
	sorted_sids.sort()
	for sid_v in sorted_sids:
		var sid := str(sid_v)
		var nd: Dictionary = nodes[sid_v]
		var st := {
			"name": str(nd.get("name", sid)),
		}
		if nd.has("displayName") and str(nd.displayName) != str(st.name):
			st.displayName = str(nd.displayName)
		if nd.has("clip") and str(nd.clip) != "":
			st.clip = str(nd.clip)
		if nd.has("playback") and nd.playback is Dictionary and not nd.playback.is_empty():
			st.playback = nd.playback.duplicate(true)
		if nd.has("physics") and nd.physics is Dictionary and not nd.physics.is_empty():
			st.physics = nd.physics.duplicate(true)
			if st.physics.has("mode"):
				st.mode = str(st.physics.mode)
		for opt_key in ["blend", "selector", "layer", "layers", "generator", "modifiers", "triggers"]:
			if nd.has(opt_key):
				var v = nd[opt_key]
				if (v is Dictionary and not v.is_empty()) or (v is Array and not v.is_empty()):
					st[opt_key] = v.duplicate(true)
		if str(nd.get("enter_event", "")) != "": st.enterEvent = str(nd.get("enter_event", ""))
		if str(nd.get("exit_event", "")) != "": st.exitEvent = str(nd.get("exit_event", ""))
		var o_enter = nd.get("on_enter_set", {})
		if o_enter is Dictionary and not o_enter.is_empty(): st.onEnterSet = o_enter.duplicate(true)
		var o_exit = nd.get("on_exit_set", {})
		if o_exit is Dictionary and not o_exit.is_empty(): st.onExitSet = o_exit.duplicate(true)
		var o_hooks = nd.get("script_hooks", nd.get("scriptHooks", nd.get("script", {})))
		if o_hooks is Dictionary and not o_hooks.is_empty(): st.scriptHooks = o_hooks.duplicate(true)
		if str(nd.get("group", "")) != "": st.group = str(nd.get("group", ""))
		var st_tags = nd.get("tags", [])
		if st_tags is Array and not st_tags.is_empty(): st.tags = st_tags.duplicate()
		if str(nd.get("behavior_ref", "")) != "": st.behaviorRef = str(nd.get("behavior_ref", ""))
		# UE full-ragdoll EntrySpeed (cm/s along actor +Y), kept in UE units; omitted when 0.
		if absf(float(nd.get("entry_speed", 0.0))) > 0.0: st.entrySpeed = _norm_float(float(nd.entry_speed))
		states[sid] = st
		layout_nodes[sid] = {"x": _norm_float(float(nd.get("x", 0.0))), "y": _norm_float(float(nd.get("y", 0.0)))}

	var transitions := {}
	var t_order := []
	var edges: Dictionary = graph.get("edges", {})
	var raw_order: Array = graph.get("transitionOrder", edges.keys())
	for eid_v in raw_order:
		var eid := str(eid_v)
		if not edges.has(eid_v) and not edges.has(eid):
			continue
		t_order.append(eid)
		var e: Dictionary = edges.get(eid_v, edges.get(eid, {}))
		var td := {
			"from": str(e.get("from", "")),
			"to": str(e.get("to", "")),
			"when": str(e.get("when", "always")),
			"priority": int(e.get("priority", 0)),
			"blendMs": int(roundi(float(e.get("blend", 0.15)) * 1000.0)),
		}
		if not is_zero_approx(float(e.get("value", 0.0))):
			td.value = _norm_float(float(e.get("value", 0.0)))
		if e.has("key") and str(e.get("key", "")) != "": td.key = str(e.get("key", ""))
		for bf in [["disabled", "disabled"], ["delay_state_change", "delayStateChange"], ["uninterruptible", "uninterruptible"], ["abut_end", "abutEnd"], ["allow_self", "allowSelf"]]:
			if bool(e.get(bf[0], false)): td[bf[1]] = true
		if str(e.get("self_mode", "continue")) != "continue": td.selfMode = str(e.get("self_mode", "continue"))
		if bool(e.get("trigger_normalized", false)):
			td.triggerNormalized = true
			if float(e.get("trigger_enter", 0.0)) > 0.0: td.triggerEnter = _norm_float(float(e.get("trigger_enter", 0.0)))
			if float(e.get("trigger_exit", 0.0)) > 0.0: td.triggerExit = _norm_float(float(e.get("trigger_exit", 0.0)))
		else:
			if float(e.get("trigger_enter", 0.0)) > 0.0: td.triggerEnterMs = int(roundi(float(e.get("trigger_enter", 0.0)) * 1000.0))
			if float(e.get("trigger_exit", 0.0)) > 0.0: td.triggerExitMs = int(roundi(float(e.get("trigger_exit", 0.0)) * 1000.0))
		if str(e.get("event_name", "")) != "": td.eventName = str(e.get("event_name", ""))
		if str(e.get("transition_clip", "")) != "": td.transitionClip = str(e.get("transition_clip", ""))
		var fgs = e.get("from_groups", [])
		if fgs is Array and not fgs.is_empty():
			td.fromGroups = fgs.duplicate()
		var exs = e.get("exclude_from", [])
		if exs is Array and not exs.is_empty():
			td.excludeFrom = exs.duplicate()
		var g_expr := str(e.get("guard", "")).strip_edges()
		if g_expr != "":
			td.guard = g_expr
		transitions[eid] = td

	var inputs := {}
	var vars: Dictionary = graph.get("variables", {})
	for vk in vars:
		var vs = vars[vk]
		if vs is Dictionary:
			inputs[str(vk)] = str(vs.get("type", "bool"))
	var st_doc := {
		"format": FORMAT_ID,
		"kind": "ST",
		"version": SCHEMA_VERSION,
		"id": doc_id,
		"name": doc_name,
		"initial": str(graph.get("start", sorted_sids[0] if not sorted_sids.is_empty() else "Idle")),
		"inputs": inputs,
		"variables": vars.duplicate(true),
		"states": states,
		"transitions": transitions,
		"transitionOrder": t_order,
	}
	if graph.has("controls") and graph.controls is Dictionary and not graph.controls.is_empty(): st_doc.controls = graph.controls.duplicate(true)
	if graph.has("settings") and graph.settings is Dictionary and not graph.settings.is_empty(): st_doc.settings = graph.settings.duplicate(true)
	if str(graph.get("start_mode", "default")) != "default": st_doc.startMode = str(graph.get("start_mode", "default"))
	if str(graph.get("sync_var", "")) != "": st_doc.syncVar = str(graph.get("sync_var", ""))
	if str(graph.get("return_prev_event", "")) != "": st_doc.returnPrevEvent = str(graph.get("return_prev_event", ""))
	if str(graph.get("random_trans_event", "")) != "": st_doc.randomTransEvent = str(graph.get("random_trans_event", ""))
	if bool(graph.get("first_person", false)): st_doc.firstPerson = true
	if graph.has("script") and graph.script is Dictionary and not graph.script.is_empty(): st_doc.script = graph.script.duplicate(true)
	var g_mods = graph.get("modifiers", [])
	if g_mods is Array and not g_mods.is_empty(): st_doc.modifiers = g_mods.duplicate(true)
	var g_curves = graph.get("curves", {})
	if g_curves is Dictionary and not g_curves.is_empty(): st_doc.curves = g_curves.duplicate(true)
	var g_ep = graph.get("event_payloads", {})
	if g_ep is Dictionary and not g_ep.is_empty(): st_doc.eventPayloads = g_ep.duplicate(true)

	var layout_doc := {
		"format": FORMAT_ID,
		"kind": "Layout",
		"version": SCHEMA_VERSION,
		"graphId": doc_id,
		"nodes": layout_nodes,
	}
	return {"st": st_doc, "layout": layout_doc}

static func v6_st_and_layout_to_graph(st_doc: Dictionary, layout_doc: Dictionary = {}, char_doc: Dictionary = {}) -> Dictionary:
	var nodes := {}
	var lnodes: Dictionary = layout_doc.get("nodes", {})
	var st_states: Dictionary = st_doc.get("states", {})
	for sid_v in st_states:
		var sid := str(sid_v)
		var s: Dictionary = st_states[sid_v]
		var lpos: Dictionary = lnodes.get(sid, {"x": 0.0, "y": 0.0})
		var nd := {
			"name": str(s.get("name", sid)),
			"x": float(lpos.get("x", 0.0)),
			"y": float(lpos.get("y", 0.0)),
		}
		if s.has("displayName"): nd.displayName = str(s.displayName)
		if s.has("clip"): nd.clip = str(s.clip)
		if s.has("playback"): nd.playback = s.playback.duplicate(true)
		if s.has("physics"):
			nd.physics = s.physics.duplicate(true)
			if s.physics.has("physicsRoot") and not nd.physics.has("physics_root"):
				var p_pr := str(s.physics.physicsRoot)
				nd.physics["physics_root"] = "" if p_pr == "None" else p_pr
			if s.physics.has("ragdollControls") and not nd.physics.has("ragdoll_controls"):
				nd.physics["ragdoll_controls"] = s.physics.ragdollControls.duplicate(true)
		if s.has("physicsRoot") or s.has("ragdollControls"):
			if not nd.has("physics"):
				nd.physics = {"mode": str(s.get("mode", "ragdoll" if bool(s.get("simulate", false)) else "motion"))}
			if s.has("physicsRoot") and not nd.physics.has("physics_root"):
				var top_pr := str(s.physicsRoot)
				nd.physics["physics_root"] = "" if top_pr == "None" else top_pr
			if s.has("ragdollControls") and not nd.physics.has("ragdoll_controls"):
				nd.physics["ragdoll_controls"] = s.ragdollControls.duplicate(true)
		for opt_key in ["blend", "selector", "layer", "layers", "generator", "modifiers", "triggers"]:
			if s.has(opt_key): nd[opt_key] = s[opt_key].duplicate(true)
		if s.has("enterEvent"): nd.enter_event = str(s.enterEvent)
		if s.has("exitEvent"): nd.exit_event = str(s.exitEvent)
		if s.has("onEnterSet"): nd.on_enter_set = s.onEnterSet.duplicate(true)
		if s.has("onExitSet"): nd.on_exit_set = s.onExitSet.duplicate(true)
		if s.has("scriptHooks"): nd.script_hooks = s.scriptHooks.duplicate(true)
		if s.has("group"): nd.group = str(s.group)
		if s.has("tags") and s.tags is Array and not s.tags.is_empty(): nd.tags = s.tags.duplicate()
		if s.has("behaviorRef"): nd.behavior_ref = str(s.behaviorRef)
		if absf(float(s.get("entrySpeed", 0.0))) > 0.0: nd.entry_speed = float(s.entrySpeed)
		nodes[sid] = nd

	var edges := {}
	var t_order: Array = st_doc.get("transitionOrder", [])
	var st_trans: Dictionary = st_doc.get("transitions", {})
	var iter_ids: Array = t_order if not t_order.is_empty() else st_trans.keys()
	for eid_v in iter_ids:
		var eid := str(eid_v)
		if not st_trans.has(eid):
			continue
		var td: Dictionary = st_trans[eid]
		var ed := {
			"from": str(td.get("from", "")),
			"to": str(td.get("to", "")),
			"when": str(td.get("when", "always")),
			"priority": int(td.get("priority", 0)),
			"blend": float(td.get("blendMs", 150)) / 1000.0,
			"value": float(td.get("value", 0.0)),
		}
		if td.has("key"): ed.key = str(td.key)
		for bf in [["disabled", "disabled"], ["delay_state_change", "delayStateChange"], ["uninterruptible", "uninterruptible"], ["abut_end", "abutEnd"], ["allow_self", "allowSelf"]]:
			if bool(td.get(bf[1], false)): ed[bf[0]] = true
		if td.has("selfMode"): ed.self_mode = str(td.selfMode)
		if bool(td.get("triggerNormalized", false)):
			ed.trigger_normalized = true
			if td.has("triggerEnter"): ed.trigger_enter = float(td.triggerEnter)
			elif td.has("triggerEnterMs"): ed.trigger_enter = float(td.triggerEnterMs) / 1000.0
			if td.has("triggerExit"): ed.trigger_exit = float(td.triggerExit)
			elif td.has("triggerExitMs"): ed.trigger_exit = float(td.triggerExitMs) / 1000.0
		else:
			if td.has("triggerEnterMs"): ed.trigger_enter = float(td.triggerEnterMs) / 1000.0
			if td.has("triggerExitMs"): ed.trigger_exit = float(td.triggerExitMs) / 1000.0
		if td.has("eventName"): ed.event_name = str(td.eventName)
		if td.has("transitionClip"): ed.transition_clip = str(td.transitionClip)
		if td.has("fromGroups") and td.fromGroups is Array and not td.fromGroups.is_empty():
			ed.from_groups = td.fromGroups.duplicate()
		if td.has("excludeFrom") and td.excludeFrom is Array and not td.excludeFrom.is_empty():
			ed.exclude_from = td.excludeFrom.duplicate()
		if td.has("guard") and str(td.guard).strip_edges() != "":
			ed.guard = str(td.guard).strip_edges()
		edges[eid] = ed

	var graph := {
		"version": 1,
		"revision": 1,
		"start": str(st_doc.get("initial", "Idle")),
		"flags": {},
		"variables": st_doc.get("variables", {}).duplicate(true),
		"bones": {},
		"nodes": nodes,
		"edges": edges,
		"transitionOrder": PackedStringArray(iter_ids.map(func(x): return str(x))),
	}
	if st_doc.has("controls"): graph.controls = st_doc.controls.duplicate(true)
	if st_doc.has("settings"): graph.settings = st_doc.settings.duplicate(true)
	if st_doc.has("startMode"): graph.start_mode = str(st_doc.startMode)
	if st_doc.has("syncVar"): graph.sync_var = str(st_doc.syncVar)
	if st_doc.has("returnPrevEvent"): graph.return_prev_event = str(st_doc.returnPrevEvent)
	if st_doc.has("randomTransEvent"): graph.random_trans_event = str(st_doc.randomTransEvent)
	if st_doc.has("firstPerson"): graph.first_person = bool(st_doc.firstPerson)
	if st_doc.has("script"): graph.script = st_doc.script.duplicate(true)
	if st_doc.has("modifiers"): graph.modifiers = st_doc.modifiers.duplicate(true)
	if st_doc.has("curves"): graph.curves = st_doc.curves.duplicate(true)
	if st_doc.has("eventPayloads"): graph.event_payloads = st_doc.eventPayloads.duplicate(true)
	if not char_doc.is_empty():
		if char_doc.has("bones") and char_doc.bones is Dictionary: graph.bones = char_doc.bones.duplicate(true)
		if char_doc.has("rig") and char_doc.rig is Dictionary and not char_doc.rig.is_empty(): graph.rig = char_doc.rig.duplicate(true)
		if char_doc.has("attachments") and (char_doc.attachments is Dictionary or char_doc.attachments is Array) and not char_doc.attachments.is_empty(): graph.attachments = char_doc.attachments.duplicate(true)
		if char_doc.has("animationSets") and char_doc.animationSets is Dictionary and not char_doc.animationSets.is_empty(): graph.animation_sets = char_doc.animationSets.duplicate(true)
		if char_doc.has("animationBundles") and char_doc.animationBundles is Dictionary and not char_doc.animationBundles.is_empty(): graph.animation_bundles = char_doc.animationBundles.duplicate(true)
		if str(char_doc.get("activeAnimSet", "")) != "": graph.active_anim_set = str(char_doc.activeAnimSet)
		if str(char_doc.get("activeAnimBundle", "")) != "": graph.active_anim_bundle = str(char_doc.activeAnimBundle)
		if char_doc.has("viewers") and char_doc.viewers is Dictionary and not char_doc.viewers.is_empty(): graph.viewers = char_doc.viewers.duplicate(true)
		if str(char_doc.get("script", "")) != "" and not graph.has("script"):
			graph.script = {"path": str(char_doc.script), "enabled": true}
	return graph

static func physics_v1_to_v6_ragdoll(v1: Dictionary, doc_id: String, doc_name: String, skeleton_id: String) -> Dictionary:
	var bodies := {}
	var body_order := []
	var raw_bodies: Dictionary = v1.get("bodies", {})
	for bn_v in raw_bodies:
		var bn := str(bn_v)
		body_order.append(bn)
		var b: Dictionary = raw_bodies[bn_v]
		var out_b := {}
		for k in ["rest", "principal", "mass", "inertia", "shapes"]:
			if b.has(k):
				out_b[k] = b[k]
		for dk in RAGDOLL_BODY_DEFAULTS:
			if b.has(dk) and str(b[dk]) != str(RAGDOLL_BODY_DEFAULTS[dk]):
				out_b[dk] = b[dk]
		bodies[bn] = out_b
	return {
		"format": FORMAT_ID,
		"kind": "Ragdoll",
		"version": SCHEMA_VERSION,
		"id": doc_id,
		"name": doc_name,
		"skeleton": skeleton_id,
		"origin": str(v1.get("origin", "")),
		"anchor": str(v1.get("anchor", "")),
		"offset": _norm_float(float(v1.get("offset", 0.0))),
		"faceAxis": v1.get("face_axis", [0.0, 0.0, 1.0]),
		"driveSpeed": _norm_float(float(v1.get("drive_speed", 6.0))),
		"driveStiffness": _norm_float(float(v1.get("drive_stiffness", 110.0))),
		"gravityCutoff": _norm_float(float(v1.get("gravity_cutoff", 2.5))),
		"presets": v1.get("presets", {}).duplicate(true),
		"bodies": bodies,
		"bodyOrder": body_order,
		"joints": v1.get("joints", []).duplicate(true),
		"exclusions": v1.get("exclusions", []).duplicate(true),
	}

static func v6_ragdoll_to_physics_v1(rag_doc: Dictionary) -> Dictionary:
	if rag_doc.get("format", "") != FORMAT_ID or rag_doc.get("kind", "") != "Ragdoll":
		return rag_doc
	var bodies := {}
	var src_bodies: Dictionary = rag_doc.get("bodies", {})
	var order: Array = rag_doc.get("bodyOrder", src_bodies.keys())
	for bn_v in order:
		var bn := str(bn_v)
		if not src_bodies.has(bn):
			continue
		var b: Dictionary = src_bodies[bn]
		var full := b.duplicate(true)
		for dk in RAGDOLL_BODY_DEFAULTS:
			if not full.has(dk):
				full[dk] = RAGDOLL_BODY_DEFAULTS[dk]
		bodies[bn] = full
	return {
		"version": 1,
		"origin": str(rag_doc.get("origin", "")),
		"anchor": str(rag_doc.get("anchor", "")),
		"offset": float(rag_doc.get("offset", 0.0)),
		"face_axis": rag_doc.get("faceAxis", [0.0, 0.0, 1.0]),
		"drive_speed": float(rag_doc.get("driveSpeed", 6.0)),
		"drive_stiffness": float(rag_doc.get("driveStiffness", 110.0)),
		"gravity_cutoff": float(rag_doc.get("gravityCutoff", 2.5)),
		"presets": rag_doc.get("presets", {}).duplicate(true),
		"bodies": bodies,
		"joints": rag_doc.get("joints", []).duplicate(true),
		"exclusions": rag_doc.get("exclusions", []).duplicate(true),
	}


# --- 6. Unified Behavior Root (graph.behavior.json) & Interchange Space Helpers ---

const BEHAVIOR_ROOT_VERSION := 6
const DEFAULT_BEHAVIOR_ROOT_ID := "4d6f74696f6e53747564696f476f646f"


static func default_behavior_root() -> Dictionary:
	return {
		"version": BEHAVIOR_ROOT_VERSION,
		"kind": "Behavior",
		"id": DEFAULT_BEHAVIOR_ROOT_ID,
		"st": "StateMachines",
		"bt": null,
		"interchange": {
			"units": {"length": "m", "angle": "radian", "time": "second"},
			"coordinates": {"handedness": "right", "forward": "-Z", "up": "+Y"},
			"evaluation": {"fps": 60},
		},
	}


static func default_project_settings() -> Dictionary:
	return {
		"format": FORMAT_ID,
		"kind": "Behavior",
		"version": BEHAVIOR_ROOT_VERSION,
		"profile": "godot.motionflow/1",
		"units": {"length": "m", "angle": "radian", "time": "second"},
		"coordinates": {"handedness": "right", "forward": "-Z", "up": "+Y"},
		"evaluation": {"fps": 60},
	}


static func validate_space_block(block: Dictionary) -> Array:
	var errs: Array = []
	for k in block.keys():
		if not (str(k) in ["units", "coordinates", "evaluation"]):
			errs.append("space unexpected key: %s" % str(k))
	var units_v: Variant = block.get("units", null)
	if not (units_v is Dictionary):
		errs.append("units must be an object")
	else:
		var u: Dictionary = units_v
		var lu: String = str(u.get("length", ""))
		if lu == "custom":
			for uk in u.keys():
				if not (str(uk) in ["length", "angle", "time", "metersPerUnit"]):
					errs.append("units unexpected key: %s" % str(uk))
			var mpu_v: Variant = u.get("metersPerUnit", null)
			if not (mpu_v is int or mpu_v is float) or float(mpu_v) <= 0.0:
				errs.append("units.metersPerUnit must be > 0 for custom length")
		elif lu in ["m", "cm", "mm"]:
			for uk in u.keys():
				if not (str(uk) in ["length", "angle", "time"]):
					errs.append("units unexpected key for built-in length: %s" % str(uk))
		else:
			errs.append("units.length must be m, cm, mm, or custom")
		if not (str(u.get("angle", "")) in ["degree", "radian"]):
			errs.append("units.angle must be degree or radian")
		if not (str(u.get("time", "")) in ["second", "millisecond", "frame"]):
			errs.append("units.time must be second, millisecond, or frame")
	var coords_v: Variant = block.get("coordinates", null)
	if not (coords_v is Dictionary):
		errs.append("coordinates must be an object")
	else:
		var c: Dictionary = coords_v
		for ck in c.keys():
			if not (str(ck) in ["handedness", "forward", "up"]):
				errs.append("coordinates unexpected key: %s" % str(ck))
		if not (str(c.get("handedness", "")) in ["left", "right"]):
			errs.append("coordinates.handedness must be left or right")
		var fwd: String = str(c.get("forward", ""))
		var up: String = str(c.get("up", ""))
		var valid_axes: Array = ["+X", "-X", "+Y", "-Y", "+Z", "-Z"]
		if not (fwd in valid_axes):
			errs.append("coordinates.forward invalid: %s" % fwd)
		if not (up in valid_axes):
			errs.append("coordinates.up invalid: %s" % up)
		if fwd.length() == 2 and up.length() == 2 and fwd[1] == up[1]:
			errs.append("coordinates.forward (%s) and up (%s) must be orthogonal" % [fwd, up])
	var eval_v: Variant = block.get("evaluation", null)
	if not (eval_v is Dictionary):
		errs.append("evaluation must be an object")
	else:
		var ev: Dictionary = eval_v
		for ek in ev.keys():
			if str(ek) != "fps":
				errs.append("evaluation unexpected key: %s" % str(ek))
		var fps_v: Variant = ev.get("fps", 0)
		if not (fps_v is int or fps_v is float) or float(fps_v) <= 0.0:
			errs.append("evaluation.fps must be > 0")
	return errs


static func validate_interchange_block(ic: Dictionary) -> Array:
	var errs: Array = []
	for k in ic.keys():
		if not (str(k) in ["units", "coordinates", "evaluation", "import", "export"]):
			errs.append("interchange unexpected key: %s" % str(k))
	var sp_count := 0
	for sk in ["units", "coordinates", "evaluation"]:
		if ic.has(sk):
			sp_count += 1
	if sp_count > 0 and sp_count < 3:
		errs.append("interchange requires units, coordinates, evaluation together")
	elif sp_count == 3:
		errs.append_array(validate_space_block({
			"units": ic["units"],
			"coordinates": ic["coordinates"],
			"evaluation": ic["evaluation"],
		}))
	for dir_k in ["import", "export"]:
		if not ic.has(dir_k):
			continue
		var dv: Variant = ic[dir_k]
		if not (dv is Dictionary):
			errs.append("interchange.%s must be an object" % dir_k)
			continue
		var dd: Dictionary = dv
		for dk in dd.keys():
			if not (str(dk) in ["source", "target"]):
				errs.append("interchange.%s unexpected key: %s" % [dir_k, str(dk)])
		for ep in ["source", "target"]:
			if not dd.has(ep):
				continue
			var ev: Variant = dd[ep]
			if ev is String:
				if not (str(ev) in ["unreal", "godot"]):
					errs.append("interchange.%s.%s unknown preset: %s" % [dir_k, ep, str(ev)])
			elif ev is Dictionary:
				errs.append_array(validate_space_block(ev))
			else:
				errs.append("interchange.%s.%s must be preset string or space object" % [dir_k, ep])
	return errs


static func validate_behavior_root(doc: Dictionary) -> Array:
	var errs: Array = []
	var req := ["version", "kind", "id", "st", "bt", "interchange"]
	for rk in req:
		if not doc.has(rk):
			errs.append("Behavior missing key: %s" % rk)
	for k in doc.keys():
		if not (str(k) in req):
			errs.append("Behavior unexpected key: %s" % str(k))
	var ver_v: Variant = doc.get("version", null)
	if not (ver_v is int or ver_v is float) or int(ver_v) != BEHAVIOR_ROOT_VERSION or float(ver_v) != float(BEHAVIOR_ROOT_VERSION):
		errs.append("Behavior version must equal %d" % BEHAVIOR_ROOT_VERSION)
	if str(doc.get("kind", "")) != "Behavior":
		errs.append("Behavior kind must be 'Behavior'")
	if not (doc.get("id", null) is String) or str(doc.get("id", "")).strip_edges().is_empty():
		errs.append("Behavior id must be non-empty string")
	if not (doc.get("st", null) is String) or str(doc.get("st", "")).strip_edges().is_empty():
		errs.append("Behavior st must be non-empty string")
	var bt_v: Variant = doc.get("bt", null)
	if bt_v != null and (not (bt_v is String) or str(bt_v).strip_edges().is_empty()):
		errs.append("Behavior bt must be null or non-empty string")
	var ic_v: Variant = doc.get("interchange", null)
	if not (ic_v is Dictionary):
		errs.append("Behavior interchange must be an object")
	else:
		errs.append_array(validate_interchange_block(ic_v))
	return errs


static func load_behavior_root(root_dir: String = "res://") -> Dictionary:
	var p: String = root_dir.path_join("Content/graph.behavior.json")
	if not FileAccess.file_exists(p):
		return default_behavior_root()
	var parsed: Dictionary = validate_raw_bytes(FileAccess.get_file_as_bytes(p))
	if not bool(parsed.get("ok", false)) or not (parsed.get("data", null) is Dictionary):
		return {"ok": false, "error": str(parsed.get("error", "parse error"))}
	var doc: Dictionary = parsed.data
	var errs: Array = validate_behavior_root(doc)
	if not errs.is_empty():
		return {"ok": false, "error": "; ".join(errs), "errors": errs}
	return doc


static func load_project_settings(root_dir: String = "res://") -> Dictionary:
	var bdoc: Dictionary = load_behavior_root(root_dir)
	if bdoc.has("error"):
		return bdoc
	var ic: Dictionary = bdoc.get("interchange", {})
	var out: Dictionary = default_project_settings()
	if ic.has("units") and ic.has("coordinates") and ic.has("evaluation"):
		out["units"] = ic["units"]
		out["coordinates"] = ic["coordinates"]
		out["evaluation"] = ic["evaluation"]
	return out
